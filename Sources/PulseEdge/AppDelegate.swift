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

struct PulseEdgeReport: Codable {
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
    let capture: CaptureInspection?
    let captureDiagnostics: CaptureDiagnosticsInspection?
    let textureBridge: CaptureTextureBridgeInspection?
    let fxRender: FXRenderInspection?
    let pulseDynamics: PulseDynamicsInspection?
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
    let captureFramesConsumed: Int
    let lastSourceSequence: UInt64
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
    private let fxConfiguration: PulseFXConfiguration
    private let log = PulseLog.shared

    private var geometry: ScreenGeometry?
    private var overlay: OverlayController?
    private var demoCanvas: DemoCanvasController?
    private var statusBar: StatusBarController?
    private var durationTimer: Timer?
    private var signalSources: [DispatchSourceSignal] = []
    private var clickThroughProbe: ClickThroughProbe?
    private var inputProbeInspection: InputProbeInspection?
    private var startedAt = Date()
    private var didWriteReport = false
    private var shutdownError: String?

    private var captureController: ScreenCaptureController?
    private var frameHandoff: CaptureFrameHandoff?
    private var captureDiagnostics: CaptureDiagnosticsCollector?
    private var captureStartSummary: CaptureStartSummary?
    private var captureStartError: String?
    private var captureUnexpectedStopError: String?
    private var captureStopOutcome = CaptureStopOutcome(cleanly: true, timedOut: false, error: nil)

    private var usesDemoCanvas: Bool {
        options.demoCanvas || options.exclusionProbe
    }

    init(options: CLIOptions, fxConfiguration: PulseFXConfiguration) {
        self.options = options
        self.fxConfiguration = fxConfiguration
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        startedAt = Date()
        log.info("PulseEdge stage \(options.stage) launching; bundle=\(Bundle.main.bundleIdentifier ?? "none") pid=\(getpid())")

        do {
            let geometry = try ScreenGeometry.primaryDisplay()
            self.geometry = geometry
            log.info("Primary display: id=\(geometry.displayID) name=\(geometry.localizedName) points=\(geometry.pointSize.width)x\(geometry.pointSize.height) frame=\(NSStringFromRect(geometry.frame)) scale=\(geometry.backingScale) native=\(geometry.nativePixelSize.width)x\(geometry.nativePixelSize.height) capture=\(geometry.capturePixelSize.width)x\(geometry.capturePixelSize.height) refresh=\(geometry.refreshRate)Hz")

            let overlay = try OverlayController(geometry: geometry, stage: options.stage)
            self.overlay = overlay
            if usesDemoCanvas {
                let canvas = DemoCanvasController(frame: geometry.frame)
                canvas.show()
                self.demoCanvas = canvas
            }
            if options.exclusionProbe {
                overlay.renderer.renderMode = .exclusionProbeMagenta
            } else if options.stage >= 3 {
                overlay.renderer.renderMode = .edgeDetection
            }
            overlay.renderer.fxConfiguration = fxConfiguration
            overlay.renderer.postProcessMode = options.postProcess && options.stage >= 3 && !options.exclusionProbe

            let statusBar = StatusBarController(
                stage: options.stage,
                includePulseAction: options.stage == 4,
                onToggle: { [weak overlay] in
                    overlay?.toggleEffects() ?? false
                },
                onPulse: { [weak overlay] in
                    overlay?.triggerInternalPulseNow()
                },
                onQuit: {
                    NSApp.terminate(nil)
                }
            )
            self.statusBar = statusBar

            overlay.show()
            statusBar.updateEffectsEnabled(overlay.effectsEnabled)

            if options.stage >= 2 {
                startScreenCapture(
                    overlay: overlay,
                    geometry: geometry,
                    exceptionWindowNumbers: Set([demoCanvas?.window.windowNumber].compactMap { $0 })
                )
            }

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

    private func startScreenCapture(overlay: OverlayController, geometry: ScreenGeometry, exceptionWindowNumbers: Set<Int>) {
        let handoff = CaptureFrameHandoff()
        self.frameHandoff = handoff
        overlay.renderer.frameHandoff = handoff

        let diagnostics = CaptureDiagnosticsCollector(
            dumpPath: options.captureDumpPath,
            exclusionProbeEnabled: options.exclusionProbe
        )
        self.captureDiagnostics = diagnostics

        let configuration = CaptureConfiguration(
            displayID: geometry.displayID,
            excludingWindowNumbers: [overlay.window.windowNumber],
            exceptionWindowNumbers: exceptionWindowNumbers,
            outputWidth: geometry.capturePixelSize.width,
            outputHeight: geometry.capturePixelSize.height,
            framesPerSecond: PulseEdgeConstants.captureFramesPerSecond,
            capturesAudio: false
        )
        let controller = ScreenCaptureController(configuration: configuration)
        controller.onVideoFrame = { [weak handoff, weak diagnostics] pixelBuffer, presentationTime, sourceDisplayTime in
            handoff?.submit(
                pixelBuffer: pixelBuffer,
                presentationTime: presentationTime,
                sourceDisplayTime: sourceDisplayTime
            )
            diagnostics?.observe(pixelBuffer: pixelBuffer, presentationTime: presentationTime)
        }
        controller.onUnexpectedStop = { [weak self] message in
            self?.captureUnexpectedStopError = message
            self?.log.error("Screen capture stopped unexpectedly: \(message)")
        }
        self.captureController = controller
        log.info("Starting ScreenCaptureKit stream with \(configuration.outputWidth)x\(configuration.outputHeight)@\(configuration.framesPerSecond), excluding windows \(configuration.excludingWindowNumbers.sorted())")

        controller.start { [weak self, weak overlay] result in
            guard let self else { return }
            switch result {
            case .success(let summary):
                self.captureStartSummary = summary
                self.captureStartError = nil
                self.log.info("Capture ready: output=\(summary.outputWidth)x\(summary.outputHeight)@\(summary.framesPerSecond) pixelFormat=\(summary.pixelFormat) cursor=\(summary.showsCursor) exclusionMatched=\(summary.exclusion.matchingWindowsFound) includedContainsOverlay=\(String(describing: summary.exclusion.includedWindowsContainExcludedOverlay)) startLatency=\(String(format: "%.3f", summary.startLatencySeconds))s")
            case .failure(let error):
                let description = Self.describe(error)
                self.captureStartError = description
                self.log.error("Screen capture failed to start: \(description)")
                // In capture-dependent stages, do not leave a misleading
                // synthetic guide overlay on screen when capture is unavailable.
                overlay?.setEffectsEnabled(false)
                self.statusBar?.updateEffectsEnabled(false)
            }
        }
    }

    private static func describe(_ error: Error) -> String {
        let nsError = error as NSError
        return "\(error.localizedDescription) [\(nsError.domain) \(nsError.code)]"
    }

    func applicationWillTerminate(_ notification: Notification) {
        log.info("PulseEdge terminating")
        durationTimer?.invalidate()
        durationTimer = nil
        signalSources.forEach { $0.cancel() }
        signalSources.removeAll()
        clickThroughProbe?.cancel()
        clickThroughProbe = nil

        if let captureController {
            let stop = captureController.stop()
            captureStopOutcome = CaptureStopOutcome(cleanly: stop.cleanly, timedOut: stop.timedOut, error: stop.error)
        }
        captureDiagnostics?.waitForPendingAnalysis()
        demoCanvas?.stop()
        demoCanvas = nil

        if let overlay {
            let inspection = inspectWindow(overlay)
            let report = makeReport(overlay: overlay, inspection: inspection)
            writePulseTraceIfNeeded(overlay: overlay)
            if let reportPath = options.reportPath {
                do {
                    try ReportWriter.write(report, to: reportPath)
                    didWriteReport = true
                    log.info("Wrote report to \(reportPath) (passed=\(report.passed))")
                } catch {
                    log.error("Unable to write report: \(error.localizedDescription)")
                }
            } else {
                log.info("Self-check passed=\(report.passed) stage=\(report.stage) frames=\(report.render.framesPresented) renderFPS=\(String(format: "%.2f", report.render.averageFPS)) captureFPS=\(String(format: "%.2f", report.capture?.measuredFPS ?? 0))")
            }
            overlay.teardown()
            self.overlay = nil
        } else if let reportPath = options.reportPath, !didWriteReport {
            let notes = [shutdownError ?? "No overlay was created"]
            let notesData = try? JSONSerialization.data(
                withJSONObject: ["stage": stageName, "passed": false, "notes": notes],
                options: [.prettyPrinted, .sortedKeys]
            )
            if let notesData {
                let url = URL(fileURLWithPath: reportPath)
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? notesData.write(to: url, options: .atomic)
            }
        }

        statusBar?.remove()
        statusBar = nil
        captureController = nil
        frameHandoff = nil
        captureDiagnostics = nil
        log.info("PulseEdge cleanup complete")
    }

    private var stageName: String {
        String(format: "POC-%02d", options.stage)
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
            backingLayerClass: String(describing: type(of: overlay.view.layer!)),
            isLayerOpaque: layer.isOpaque,
            displayLinkAvailable: overlay.view.onDisplayLink != nil
        )
    }

    private func makeCaptureInspection(overlay: OverlayController) -> CaptureInspection? {
        guard options.stage >= 2 else { return nil }
        let handoff = frameHandoff?.snapshot() ?? CaptureHandoffSnapshot(
            submitted: 0,
            replacedPending: 0,
            consumedByRenderer: 0,
            lastSubmittedSequence: 0,
            lastConsumedSequence: 0,
            hasPendingFrame: false
        )
        return captureController?.inspection(
            started: captureStartSummary != nil,
            startError: captureStartError ?? captureUnexpectedStopError,
            summary: captureStartSummary,
            handoff: handoff,
            textureBridge: overlay.renderer.textureBridgeInspection(),
            stopResult: captureStopOutcome
        )
    }

    private func makeReport(overlay: OverlayController, inspection: WindowInspection) -> PulseEdgeReport {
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
        let captureInspection = makeCaptureInspection(overlay: overlay)
        let diagnosticsInspection = captureDiagnostics?.inspection()
        let bridgeInspection = overlay.renderer.textureBridgeInspection()

        let expectedFrame = geometry.frame
        let frameMatches = abs(inspection.frame[0] - expectedFrame.origin.x) < 0.5
            && abs(inspection.frame[1] - expectedFrame.origin.y) < 0.5
            && abs(inspection.frame[2] - expectedFrame.width) < 0.5
            && abs(inspection.frame[3] - expectedFrame.height) < 0.5

        var passed = shutdownError == nil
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
            && stats.lastDrawableSize.width == CGFloat(geometry.nativePixelSize.width)
            && stats.lastDrawableSize.height == CGFloat(geometry.nativePixelSize.height)
            && (options.inputProbe ? (inputProbeInspection?.passed ?? false) : true)

        var notes: [String]
        if options.stage == 1 {
            notes = [
                "Mouse pass-through is asserted from NSWindow.ignoresMouseEvents and the fact that the window never becomes key or main.",
                "Display link drives rendering on the main run loop at the display refresh rate.",
                "POC-01 uses a synthetic cyan guide pattern; real capture starts in POC-02."
            ]
        } else {
            notes = [
                "ScreenCaptureKit captures only the selected SCDisplay; the overlay window is passed to SCContentFilter(excludingWindows:).",
                "showsCursor and showMouseClicks are disabled; width/height are half of the native display mode rounded to an even size.",
                "CVPixelBuffer frames cross a one-slot lock-protected handoff to the 60 Hz render loop and are wrapped by CVMetalTextureCache without a CPU pixel copy.",
                "Capture diagnostics sample only the first frame for the exclusion probe and optional PNG dump; the live render path stays on the GPU."
            ]
            if let captureInspection {
                let exclusion = captureInspection.configuration?.exclusion
                let exclusionIsEnforced: Bool
                switch exclusion?.strategy {
                case "excludingWindows":
                    exclusionIsEnforced = exclusion?.excludedWindowMatchedOverlayNumber == true
                        && exclusion?.includedWindowsContainExcludedOverlay == false
                case "excludingApplicationExceptingWindows":
                    exclusionIsEnforced = exclusion?.includedApplicationsContainOwnApplication == false
                default:
                    exclusionIsEnforced = false
                }
                passed = passed
                    && captureStartError == nil
                    && captureUnexpectedStopError == nil
                    && captureInspection.started
                    && captureInspection.statusCounts.complete >= 3
                    && captureInspection.lastFrameWidth == geometry.capturePixelSize.width
                    && captureInspection.lastFrameHeight == geometry.capturePixelSize.height
                    && captureInspection.configuration?.outputWidth == geometry.capturePixelSize.width
                    && captureInspection.configuration?.outputHeight == geometry.capturePixelSize.height
                    && captureInspection.configuration?.showsCursor == false
                    && captureInspection.configuration?.minimumFrameIntervalSeconds == 1.0 / Double(PulseEdgeConstants.captureFramesPerSecond)
                    && exclusionIsEnforced
                    && exclusion?.cgWindowListShowsOverlayOnScreen == true
                    && captureInspection.textureBridgeCreations > 0
                    && captureInspection.textureBridgeFailures == 0
                    && captureInspection.handoff.consumedByRenderer > 0
                    && captureInspection.stoppedCleanly
                    && !captureInspection.stopTimedOut
                    && (diagnosticsInspection?.dump.requested == true ? diagnosticsInspection?.dump.written == true : true)
                    && (options.exclusionProbe ? (diagnosticsInspection?.exclusionProbe.passed ?? false) : true)
            } else {
                passed = false
            }
            if options.stage >= 3 {
                notes.append("POC-03 runs the feature extract + 3-level bloom chain only when a new captured frame is consumed; the 60 Hz composite pass reuses the cached light textures between source frames.")
                notes.append("Default mode is a transparent overlay: source pixels are never re-displayed and dynamic grading affects only generated light. --post-process is an independent full-frame opt-in mode and is labelled separately.")
                notes.append("All six FX modules have independent JSON parameters. The same pulse envelope scales edge/highlight activity, exposure, dynamic grading and optional chromatic aberration.")
            }
        }

        let fxInspection: FXRenderInspection? = options.stage >= 3 ? overlay.renderer.fxInspection() : nil
        let pulseDynamics: PulseDynamicsInspection? = options.stage >= 3 ? overlay.pulseDynamicsInspection() : nil
        if let fxInspection {
            passed = passed
                && fxInspection.sourceUpdates > 0
                && fxInspection.compositeFrames > 0
                && fxInspection.gpuCommandErrors == 0
                && fxInspection.featureWidth == geometry.capturePixelSize.width
                && fxInspection.featureHeight == geometry.capturePixelSize.height
                && fxInspection.captureToSubmitLatency.samples > 0
        }
        if options.stage == 4, let pulseDynamics {
            notes.append("POC-04 uses a deterministic 2 Hz fixed-beat simulator routed through the same TransientPulseEnvelope (delay, attack, release) that POC-05 feeds from audio transients.")
            let interval = pulseDynamics.averageTriggerIntervalMs ?? 0
            passed = passed
                && pulseDynamics.sourceMode == "fixedBeat"
                && pulseDynamics.triggerCount >= 3
                && pulseDynamics.renderedPulseMaximum >= 0.85
                && pulseDynamics.renderedPulseMinimum <= 0.55
                && interval >= 450 && interval <= 550
        }

        if let shutdownError {
            notes.append("Shutdown error: \(shutdownError)")
        }
        if let captureStartError {
            notes.append("Capture start error: \(captureStartError)")
        }

        return PulseEdgeReport(
            stage: stageName,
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
                observedPulseMaximum: pulses.max() ?? 0,
                captureFramesConsumed: stats.captureFramesConsumed,
                lastSourceSequence: stats.lastSourceSequence
            ),
            inputProbe: inputProbeInspection,
            demoCanvasActive: usesDemoCanvas,
            capture: captureInspection,
            captureDiagnostics: diagnosticsInspection,
            textureBridge: bridgeInspection,
            fxRender: fxInspection,
            pulseDynamics: pulseDynamics,
            notes: notes
        )
    }

    private func writePulseTraceIfNeeded(overlay: OverlayController) {
        guard let path = options.pulseTracePath else { return }
        var csv = "time_seconds,pulse\n"
        csv.reserveCapacity(overlay.pulseTrace.count * 24)
        for sample in overlay.pulseTrace {
            csv += String(format: "%.6f,%.6f\n", sample.timeSeconds, sample.pulse)
        }
        let url = URL(fileURLWithPath: path)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(csv.utf8).write(to: url, options: .atomic)
            log.info("Wrote \(overlay.pulseTrace.count) pulse samples to \(path)")
        } catch {
            log.error("Unable to write pulse trace: \(error.localizedDescription)")
        }
    }
}
