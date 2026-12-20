import AppKit
import CoreGraphics
import PulseEdgeCore

struct WindowInspection: Codable {
    let windowNumber: Int
    let level: Int
    let frame: [Double]
    let styleMaskRawValue: UInt
    let isOpaque: Bool
    let hasShadow: Bool
    let ignoresMouseEvents: Bool
    let canBecomeKey: Bool
    let canBecomeMain: Bool
    let collectionBehaviorRawValue: UInt
    let isVisible: Bool
    let isOnActiveSpace: Bool
    let backingLayerClass: String
    let isLayerOpaque: Bool
    let displayLinkAvailable: Bool
}

struct POC01Report: Codable {
    let stage: String
    let generatedAt: String
    let passed: Bool
    let bundleIdentifier: String
    let appVersion: String
    let host: HostDescription
    let displayName: String
    let displayID: UInt32
    let screenPointSize: [Int]
    let screenFrame: [Double]
    let backingScale: Double
    let nativePixelSize: PixelSize
    let capturePixelSize: PixelSize
    let refreshRate: Double
    let window: WindowInspection
    let render: RenderInspection
    let inputProbe: InputProbeInspection?
    let demoCanvasActive: Bool
    let notes: [String]
}

struct RenderInspection: Codable {
    let targetFPS: Int
    let displayLinkTicks: Int
    let framesPresented: Int
    let drawablesUnavailable: Int
    let elapsedSeconds: Double
    let activeRenderSeconds: Double
    let averageFPS: Double
    let drawableSize: [Double]
    let lastPulse: Double
    let observedPulseMinimum: Double
    let observedPulseMaximum: Double
}

struct InputProbeInspection: Codable {
    let requested: Bool
    let accessibilityTrusted: Bool
    let clicksPosted: Int
    let clicksDeliveredToUnderlyingWindow: Int
    let passed: Bool
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let options: CLIOptions
    private let log = PulseLog.shared

    private var geometry: ScreenGeometry?
    private var overlay: OverlayController?
    private var demoCanvas: DemoCanvasController?
    private var statusBar: StatusBarController?
    private var pumpItem: NSMenuItem?
    private var durationTimer: Timer?
    private var signalSources: [DispatchSourceSignal] = []
    private var clickThroughProbe: ClickThroughProbe?
    private var inputProbeInspection: InputProbeInspection?
    private var startedAt = Date()
    private var didWriteReport = false
    private var shutdownError: String?

    init(options: CLIOptions) {
        self.options = options
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        startedAt = Date()
        log.info("PulseEdge stage \(options.stage) launching; bundle=\(Bundle.main.bundleIdentifier ?? "none") pid=\(getpid())")

        do {
            let geometry = try ScreenGeometry.primaryDisplay()
            self.geometry = geometry
            log.info("Primary display: id=\(geometry.displayID) name=\(geometry.localizedName) points=\(geometry.pointSize.width)x\(geometry.pointSize.height) frame=\(NSStringFromRect(geometry.frame)) scale=\(geometry.backingScale) native=\(geometry.nativePixelSize.width)x\(geometry.nativePixelSize.height) capture=\(geometry.capturePixelSize.width)x\(geometry.capturePixelSize.height) refresh=\(geometry.refreshRate)Hz")

            let overlay = try OverlayController(geometry: geometry)
            self.overlay = overlay
            if options.demoCanvas {
                let canvas = DemoCanvasController(frame: geometry.frame)
                canvas.show()
                self.demoCanvas = canvas
            }

            let statusBar = StatusBarController(
                stage: options.stage,
                onToggle: { [weak overlay] in
                    overlay?.toggleEffects() ?? false
                },
                onQuit: {
                    NSApp.terminate(nil)
                }
            )
            self.statusBar = statusBar

            overlay.show()
            statusBar.updateEffectsEnabled(overlay.effectsEnabled)
            if options.inputProbe {
                let probe = ClickThroughProbe(overlayWindow: overlay.window) { [weak self] result in
                    self?.inputProbeInspection = result
                    self?.log.info("Input pass-through probe: trusted=\(result.accessibilityTrusted) posted=\(result.clicksPosted) delivered=\(result.clicksDeliveredToUnderlyingWindow) passed=\(result.passed)")
                }
                self.clickThroughProbe = probe
                probe.start()
            }
            installSignalHandlers()
            scheduleDurationTimerIfNeeded()
        } catch {
            shutdownError = error.localizedDescription
            log.error("Startup failed: \(error.localizedDescription)")
            // Allow applicationWillTerminate to write a failing report, then exit.
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        log.info("PulseEdge terminating")
        durationTimer?.invalidate()
        durationTimer = nil
        signalSources.forEach { $0.cancel() }
        signalSources.removeAll()
        clickThroughProbe?.cancel()
        clickThroughProbe = nil
        demoCanvas?.stop()
        demoCanvas = nil

        if let overlay {
            let inspection = inspectWindow(overlay)
            let report = makeReport(overlay: overlay, inspection: inspection)
            if let reportPath = options.reportPath {
                do {
                    try ReportWriter.write(report, to: reportPath)
                    log.info("Wrote report to \(reportPath) (passed=\(report.passed))")
                } catch {
                    log.error("Unable to write report: \(error.localizedDescription)")
                }
            } else {
                log.info("Self-check passed=\(report.passed) frames=\(report.render.framesPresented) fps=\(String(format: "%.2f", report.render.averageFPS))")
            }
            overlay.teardown()
            self.overlay = nil
        } else if let reportPath = options.reportPath, !didWriteReport {
            let notes = [shutdownError ?? "No overlay was created"]
            let notesData = try? JSONSerialization.data(withJSONObject: ["stage": "POC-01", "passed": false, "notes": notes], options: [.prettyPrinted, .sortedKeys])
            if let notesData {
                let url = URL(fileURLWithPath: reportPath)
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? notesData.write(to: url, options: .atomic)
            }
        }

        statusBar?.remove()
        statusBar = nil
        log.info("PulseEdge cleanup complete")
    }

    private func installSignalHandlers() {
        for signalNumber in [SIGTERM, SIGINT] {
            signal(signalNumber, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: .main)
            source.setEventHandler {
                PulseLog.shared.info("Received signal \(signalNumber); requesting termination")
                NSApp.terminate(nil)
            }
            source.resume()
            signalSources.append(source)
        }
    }

    private func scheduleDurationTimerIfNeeded() {
        guard let duration = options.duration else { return }
        let timer = Timer(timeInterval: duration, repeats: false) { [weak self] _ in
            self?.log.info("Configured duration elapsed; requesting termination")
            NSApp.terminate(nil)
        }
        RunLoop.main.add(timer, forMode: .common)
        durationTimer = timer
    }

    private func inspectWindow(_ overlay: OverlayController) -> WindowInspection {
        let window = overlay.window
        let layer = overlay.view.metalLayer
        return WindowInspection(
            windowNumber: window.windowNumber,
            level: window.level.rawValue,
            frame: [window.frame.origin.x, window.frame.origin.y, window.frame.width, window.frame.height],
            styleMaskRawValue: window.styleMask.rawValue,
            isOpaque: window.isOpaque,
            hasShadow: window.hasShadow,
            ignoresMouseEvents: window.ignoresMouseEvents,
            canBecomeKey: window.canBecomeKey,
            canBecomeMain: window.canBecomeMain,
            collectionBehaviorRawValue: window.collectionBehavior.rawValue,
            isVisible: window.isVisible,
            isOnActiveSpace: window.isOnActiveSpace,
            backingLayerClass: String(describing: type(of: overlay.view.layer!)).replacingOccurrences(of: "CAMetalLayer", with: "CAMetalLayer"),
            isLayerOpaque: layer.isOpaque,
            displayLinkAvailable: overlay.view.onDisplayLink != nil
        )
    }

    private func makeReport(overlay: OverlayController, inspection: WindowInspection) -> POC01Report {
        let geometry = self.geometry!
        let stats = overlay.renderer.statistics
        let elapsed = max(Date().timeIntervalSince(startedAt), 0.001)
        let activeRenderSeconds: Double
        if let first = stats.firstFrameTime, stats.lastFrameTime >= first {
            let nominalInterval = 1.0 / Double(max(PulseEdgeConstants.renderFramesPerSecond, 1))
            activeRenderSeconds = max(stats.lastFrameTime - first + nominalInterval, nominalInterval)
        } else {
            activeRenderSeconds = 0
        }
        let averageFPS = activeRenderSeconds > 0 ? Double(stats.framesPresented) / activeRenderSeconds : 0
        let pulses = overlay.renderedPulses
        let notes = [
            "Mouse pass-through is asserted from NSWindow.ignoresMouseEvents and the fact that the window never becomes key or main.",
            "Display link drives rendering on the main run loop at the display refresh rate.",
            "POC-01 uses a synthetic cyan guide pattern; real capture starts in POC-02."
        ]

        let expectedFrame = geometry.frame
        let frameMatches = abs(inspection.frame[0] - expectedFrame.origin.x) < 0.5
            && abs(inspection.frame[1] - expectedFrame.origin.y) < 0.5
            && abs(inspection.frame[2] - expectedFrame.width) < 0.5
            && abs(inspection.frame[3] - expectedFrame.height) < 0.5
        let passed = shutdownError == nil
            && Bundle.main.bundleIdentifier == PulseEdgeConstants.bundleIdentifier
            && frameMatches
            && inspection.ignoresMouseEvents
            && !inspection.canBecomeKey
            && !inspection.canBecomeMain
            && !inspection.isOpaque
            && !inspection.hasShadow
            && inspection.backingLayerClass == "CAMetalLayer"
            && !inspection.isLayerOpaque
            && inspection.displayLinkAvailable
            && stats.framesPresented > 0
            && (options.inputProbe ? (inputProbeInspection?.passed ?? false) : true)

        return POC01Report(
            stage: "POC-01",
            generatedAt: ISO8601DateFormatter().string(from: Date()),
            passed: passed,
            bundleIdentifier: Bundle.main.bundleIdentifier ?? "none",
            appVersion: PulseEdgeConstants.version,
            host: HostDescription.current(),
            displayName: geometry.localizedName,
            displayID: geometry.displayID,
            screenPointSize: [geometry.pointSize.width, geometry.pointSize.height],
            screenFrame: [geometry.frame.origin.x, geometry.frame.origin.y, geometry.frame.width, geometry.frame.height],
            backingScale: Double(geometry.backingScale),
            nativePixelSize: geometry.nativePixelSize,
            capturePixelSize: geometry.capturePixelSize,
            refreshRate: geometry.refreshRate,
            window: inspection,
            render: RenderInspection(
                targetFPS: PulseEdgeConstants.renderFramesPerSecond,
                displayLinkTicks: stats.displayLinkTicks,
                framesPresented: stats.framesPresented,
                drawablesUnavailable: stats.drawablesUnavailable,
                elapsedSeconds: elapsed,
                activeRenderSeconds: activeRenderSeconds,
                averageFPS: averageFPS,
                drawableSize: [Double(stats.lastDrawableSize.width), Double(stats.lastDrawableSize.height)],
                lastPulse: stats.lastPulse,
                observedPulseMinimum: pulses.min() ?? 0,
                observedPulseMaximum: pulses.max() ?? 0
            ),
            inputProbe: inputProbeInspection,
            demoCanvasActive: options.demoCanvas,
            notes: notes + (shutdownError.map { ["Shutdown error: \($0)"] } ?? [])
        )
    }
}
