import AppKit
import CoreGraphics
import ReverieCore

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

struct ReverieReport: Codable {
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
    let audioAnalyzer: AudioAnalyzerSnapshot?
    let performance: PerformanceSummary?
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
    private var fxConfiguration: PulseFXConfiguration
    private var visualSettingsWindowController: VisualSettingsWindowController?
    private var audioTuning: AudioResponseTuning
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
    private var audioAnalyzer: AudioReactiveAnalyzer?
    private var silenceFeederTimer: Timer?
    private let audioCallbackLock = NSLock()
    private var lastAudioCallbackTime: CFTimeInterval?
    private var lastSilenceFeedTime: CFTimeInterval?
    private var performanceMonitor: PerformanceMonitor?
    private var finalPerformanceSummary: PerformanceSummary?

    private var usesDemoCanvas: Bool {
        options.demoCanvas || options.demoCanvasStatic || options.exclusionProbe || options.effectsOff
    }

    init(options: CLIOptions, fxConfiguration: PulseFXConfiguration, audioTuning: AudioResponseTuning) {
        self.options = options
        self.fxConfiguration = fxConfiguration
        self.audioTuning = audioTuning.clamped()
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        startedAt = Date()
        log.info("Reverie stage \(options.stage) launching; bundle=\(Bundle.main.bundleIdentifier ?? "none") pid=\(getpid())")

        do {
            let geometry = try ScreenGeometry.primaryDisplay(captureFraction: options.captureScale)
            self.geometry = geometry
            log.info("Primary display: id=\(geometry.displayID) name=\(geometry.localizedName) points=\(geometry.pointSize.width)x\(geometry.pointSize.height) frame=\(NSStringFromRect(geometry.frame)) scale=\(geometry.backingScale) native=\(geometry.nativePixelSize.width)x\(geometry.nativePixelSize.height) capture=\(geometry.capturePixelSize.width)x\(geometry.capturePixelSize.height) refresh=\(geometry.refreshRate)Hz")

            if options.effectsOff {
                // Quality-test baseline: controlled canvas only, no overlay and
                // no ScreenCaptureKit capture.
                let canvas = DemoCanvasController(frame: geometry.frame, animated: !options.demoCanvasStatic)
                canvas.show()
                self.demoCanvas = canvas
                installSignalHandlers()
                scheduleDurationTimerIfNeeded()
                log.info("Effects OFF baseline mode: overlay and capture disabled")
                return
            }

            let hdrRequested = fxConfiguration.hdr.enabled
            let hdrActive = hdrRequested
                && options.stage >= 3
                && !options.postProcess
                && !options.exclusionProbe
                && options.debugView == nil
            if hdrRequested && !hdrActive {
                log.warn("HDR requested but not active for this launch (stage < 3, --post-process, --debug-view or --exclusion-probe); using SDR output")
            }
            if hdrActive {
                let maxEDR = NSScreen.main?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1
                log.info("HDR EDR output enabled: rgba16Float extendedLinearSRGB peakGain=\(fxConfiguration.hdr.clampedPeakGain()) displayMaxEDR=\(maxEDR)")
            }
            let overlay = try OverlayController(
                geometry: geometry,
                stage: options.stage,
                tuning: audioTuning,
                hdrEnabled: hdrActive
            )
            self.overlay = overlay
            if let pulseOverride = options.pulseOverride {
                overlay.setPulseOverride(pulseOverride)
            }
            if usesDemoCanvas {
                let canvas = DemoCanvasController(frame: geometry.frame, animated: !options.demoCanvasStatic)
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
            if let debugViewName = options.debugView, let debugView = FXDebugView(cliName: debugViewName) {
                overlay.renderer.debugView = debugView
            }

            let statusBar = StatusBarController(
                stage: options.stage,
                includePulseAction: options.stage == 4,
                includeScreenRecordingSettings: options.stage >= 2,
                onToggle: { [weak overlay] in
                    overlay?.toggleEffects() ?? false
                },
                onPulse: { [weak overlay] in
                    overlay?.triggerInternalPulseNow()
                },
                onOpenSettings: { [weak self] in
                    self?.openScreenRecordingSettings()
                },
                onOpenSettingsWindow: { [weak self] in
                    self?.showVisualSettings()
                },
                onQuit: {
                    NSApp.terminate(nil)
                }
            )
            self.statusBar = statusBar

            overlay.show()
            statusBar.updateEffectsEnabled(overlay.effectsEnabled)
            if options.startEffectsOff {
                overlay.setEffectsEnabled(false)
                statusBar.updateEffectsEnabled(false)
                log.info("Effects start OFF: overlay hidden, screen capture/audio analysis still running")
            }
            if options.openVisualSettings {
                showVisualSettings()
            }

            if options.stage >= 2 {
                startScreenCapture(
                    overlay: overlay,
                    geometry: geometry,
                    exceptionWindowNumbers: Set([demoCanvas?.window.windowNumber].compactMap { $0 })
                )
            }
            if options.stage >= 6, let handoff = frameHandoff {
                startPerformanceMonitor(overlay: overlay, handoff: handoff)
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
            if options.tuningProbe && options.stage >= 5 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
                    self?.adjustAudioTuning(.sensitivity(0.10))
                    self?.adjustAudioTuning(.attackMs(-5))
                    self?.adjustAudioTuning(.releaseMs(-20))
                }
            }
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
            excludingApplicationNames: options.excludedAudioAppNames,
            outputWidth: geometry.capturePixelSize.width,
            outputHeight: geometry.capturePixelSize.height,
            framesPerSecond: options.captureFPS,
            capturesAudio: options.stage >= 5,
            queueDepth: 2
        )
        let controller = ScreenCaptureController(configuration: configuration)
        controller.onVideoFrame = { [weak handoff, weak diagnostics] pixelBuffer, presentationTime, sourceDisplayTime, dirtyRects in
            handoff?.submit(
                pixelBuffer: pixelBuffer,
                presentationTime: presentationTime,
                sourceDisplayTime: sourceDisplayTime,
                dirtyRects: dirtyRects
            )
            diagnostics?.observe(pixelBuffer: pixelBuffer, presentationTime: presentationTime)
        }
        controller.onUnexpectedStop = { [weak self] message in
            self?.captureUnexpectedStopError = message
            self?.log.error("Screen capture stopped unexpectedly: \(message)")
        }
        if options.stage >= 5 {
            let analyzer = AudioReactiveAnalyzer(
                sampleRate: Double(configuration.sampleRate),
                tuning: audioTuning
            )
            self.audioAnalyzer = analyzer
            controller.onAudioSamples = { [weak self, weak overlay, weak analyzer] samples, sampleRate in
                guard let analyzer, let overlay else { return }
                self?.noteAudioCallback(at: CACurrentMediaTime())
                let frames = analyzer.process(samples: samples)
                guard let latest = frames.last else { return }
                let now = CACurrentMediaTime()
                for frame in frames where frame.triggered {
                    overlay.recordExternalTrigger(at: now)
                    PulseLog.shared.info(
                        String(
                            format: "Audio trigger #%d: bandRMS=%.4f threshold=%.4f excess=%.2f pulse=%.3f inputRate=%.0f",
                            frame.triggerCount, frame.bandRMS, frame.dynamicThreshold,
                            frame.transientExcess, frame.pulse, sampleRate
                        )
                    )
                }
                overlay.setExternalPulse(latest.pulse)
            }
            lastSilenceFeedTime = CACurrentMediaTime()
            let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
                self?.feedSilenceIfAudioStopped()
            }
            RunLoop.main.add(timer, forMode: .common)
            silenceFeederTimer = timer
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
                if !CGPreflightScreenCaptureAccess() {
                    self.statusBar?.updateStatusTitle("Reverie · Screen Recording permission required")
                    let immediatelyGranted = CGRequestScreenCaptureAccess()
                    self.log.info("Requested Screen Recording permission (immediatelyGranted=\(immediatelyGranted)). Enable Reverie in System Settings → Privacy & Security → Screen & System Audio Recording, then relaunch.")
                }
            }
        }
    }

    private static func describe(_ error: Error) -> String {
        let nsError = error as NSError
        return "\(error.localizedDescription) [\(nsError.domain) \(nsError.code)]"
    }

    /// Open (or re-focus) the live visual configuration window. The window sits
    /// one level above the floating overlay so controls remain clickable.
    private func showVisualSettings() {
        guard let overlay else { return }
        if visualSettingsWindowController == nil {
            visualSettingsWindowController = VisualSettingsWindowController(
                configuration: fxConfiguration,
                audioTuning: audioTuning,
                captureSettings: CaptureSettings(captureFPS: options.captureFPS, captureScale: options.captureScale),
                nativePixelSize: geometry?.nativePixelSize ?? PixelSize(width: 3008, height: 1692),
                displayRefreshRate: geometry?.refreshRate ?? 0,
                debugView: overlay.renderer.debugView,
                onApply: { [weak self] configuration in
                    self?.applyVisualConfigurationFromUI(configuration)
                },
                onDebugViewChanged: { [weak overlay] view in
                    overlay?.renderer.debugView = view
                },
                onAudioTuningChanged: { [weak self] tuning in
                    self?.applyAudioTuningFromUI(tuning)
                }
            )
        }
        visualSettingsWindowController?.showWindow()
    }

    /// Called on the main thread by every settings-window edit. Updating the
    /// renderer's configuration is safe between display-link ticks; the renderer
    /// keeps its pulse-mapper state when only modules/parameters changed.
    private func applyVisualConfigurationFromUI(_ configuration: PulseFXConfiguration) {
        fxConfiguration = configuration
        overlay?.renderer.fxConfiguration = configuration
        log.info("Applied visual settings from UI: schema=\(configuration.schemaVersion) ambient=\(configuration.ambient.enabled) localAdaptation=\(configuration.localAdaptation.enabled) modules(h/e/b/g/edge/ca)=\(configuration.highlightExtraction.enabled ? 1 : 0)/\(configuration.audioReactiveExposure.enabled ? 1 : 0)/\(configuration.multiScaleBloom.enabled ? 1 : 0)/\(configuration.dynamicColorGrading.enabled ? 1 : 0)/\(configuration.sourceColorAwareEdgeGlow.enabled ? 1 : 0)/\(configuration.chromaticAberration.enabled ? 1 : 0)")
    }

    func applicationWillTerminate(_ notification: Notification) {
        log.info("Reverie terminating")
        durationTimer?.invalidate()
        durationTimer = nil
        silenceFeederTimer?.invalidate()
        silenceFeederTimer = nil
        signalSources.forEach { $0.cancel() }
        signalSources.removeAll()
        clickThroughProbe?.cancel()
        clickThroughProbe = nil

        if let captureController {
            let stop = captureController.stop()
            captureStopOutcome = CaptureStopOutcome(cleanly: stop.cleanly, timedOut: stop.timedOut, error: stop.error)
        }
        captureDiagnostics?.waitForPendingAnalysis()
        if let performanceMonitor {
            finalPerformanceSummary = performanceMonitor.stop()
            self.performanceMonitor = nil
            if let summary = finalPerformanceSummary {
                log.info(
                    String(
                        format: "Performance summary: samples=%d avgRenderFPS=%.2f minRenderFPS=%.2f avgCaptureFPS=%.2f avgCPUoneCore=%.1f%% peakCPU=%.1f%% avgFootprint=%.1fMB peakFootprint=%.1fMB avgSystemGPU=%.1f%% avgGPUCommand=%.2fms",
                        summary.sampleCount, summary.averageRenderFPS, summary.minRenderFPS,
                        summary.averageCaptureFPS, summary.averageCPUPercentOfOneCore,
                        summary.peakCPUPercentOfOneCore, summary.averagePhysicalFootprintMB,
                        summary.peakPhysicalFootprintMB,
                        summary.averageSystemGPUDeviceUtilizationPercent ?? -1,
                        summary.averageGPUTimePerCommandBufferMs ?? -1
                    )
                )
            }
        }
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
        } else if let reportPath = options.reportPath, !didWriteReport, !options.effectsOff {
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
        audioAnalyzer = nil
        log.info("Reverie cleanup complete")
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

    private func applyAudioTuning(_ tuning: AudioResponseTuning, reason: String) {
        let clamped = tuning.clamped()
        audioTuning = clamped
        audioAnalyzer?.updateTuning(clamped)
        overlay?.updateAudioTuning(clamped)
        visualSettingsWindowController?.refreshAudioTuning(clamped)
        let detail = String(
            format: "sensitivity=%.2f attack=%.0fms release=%.0fms band=%.0f-%.0fHz rms=%.0fms",
            clamped.sensitivity, clamped.attackMs, clamped.releaseMs,
            clamped.lowCutHz, clamped.highCutHz, clamped.rmsWindowMs
        )
        log.info("\(reason): \(detail)")
    }

    private func adjustAudioTuning(_ adjustment: AudioTuningAdjustment) {
        var tuning = audioTuning
        switch adjustment {
        case .sensitivity(let delta): tuning.sensitivity += delta
        case .attackMs(let delta): tuning.attackMs += delta
        case .releaseMs(let delta): tuning.releaseMs += delta
        case .reset: tuning = AudioResponseTuning()
        }
        applyAudioTuning(tuning, reason: "Audio tuning updated")
    }

    private func applyAudioTuningFromUI(_ tuning: AudioResponseTuning) {
        applyAudioTuning(tuning, reason: "Audio tuning updated from UI")
    }

    private func startPerformanceMonitor(overlay: OverlayController, handoff: CaptureFrameHandoff) {
        let monitor = PerformanceMonitor(interval: 1.0) { [weak overlay] in
            let rendererStats = overlay?.renderer.statistics
            let gpuTiming = overlay?.renderer.gpuTimingSnapshot() ?? (samples: 0, totalMs: 0)
            return PerformanceContext(
                framesPresented: rendererStats?.framesPresented ?? 0,
                activeRenderTicks: rendererStats?.activeDisplayLinkTicks ?? 0,
                captureSubmitted: handoff.snapshot().submitted,
                fxSourceUpdates: rendererStats?.fxSourceUpdates ?? 0,
                fxCompositeFrames: rendererStats?.fxCompositeFrames ?? 0,
                gpuTimeSamples: gpuTiming.samples,
                gpuTimeTotalMs: gpuTiming.totalMs
            )
        }
        performanceMonitor = monitor
        monitor.start()
        log.info("Performance monitor started (1 Hz samples; stage 6)")
    }

    private func openScreenRecordingSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") else { return }
        log.info("Opening System Settings → Screen Recording")
        NSWorkspace.shared.open(url)
    }

    private func noteAudioCallback(at timestamp: CFTimeInterval) {
        audioCallbackLock.lock()
        lastAudioCallbackTime = timestamp
        audioCallbackLock.unlock()
    }

    /// ScreenCaptureKit may stop delivering audio buffers when all apps go
    /// silent. Feeding digital silence keeps the analyzer clock and envelope
    /// running so the overlay fades out smoothly instead of freezing at its last
    /// sample.
    private func feedSilenceIfAudioStopped() {
        guard options.stage >= 5, let analyzer = audioAnalyzer else { return }
        let now = CACurrentMediaTime()
        audioCallbackLock.lock()
        let lastCallback = lastAudioCallbackTime
        audioCallbackLock.unlock()
        if let lastCallback, now - lastCallback < 0.08 {
            return
        }
        let previousFeed = lastSilenceFeedTime ?? now
        let delta = min(max(now - previousFeed, 1.0 / 240.0), 0.05)
        lastSilenceFeedTime = now
        let count = max(1, Int(analyzer.sampleRate * delta))
        let frames = analyzer.process(samples: [Float](repeating: 0, count: count))
        if let last = frames.last {
            overlay?.setExternalPulse(last.pulse)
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

    private func makeReport(overlay: OverlayController, inspection: WindowInspection) -> ReverieReport {
        let geometry = self.geometry!
        let stats = overlay.renderer.statistics
        let elapsed = max(Date().timeIntervalSince(startedAt), 0.001)
        let activeRenderSeconds: Double
        if let first = stats.firstFrameTime, stats.lastFrameTime >= first {
            let nominalInterval = 1.0 / Double(max(overlay.renderTargetFPS, 1))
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
            && Bundle.main.bundleIdentifier == ReverieConstants.bundleIdentifier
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
                "CVPixelBuffer frames cross a one-slot lock-protected handoff to the display-synchronized (up to 120 Hz) render loop and are wrapped by CVMetalTextureCache without a CPU pixel copy.",
                "Capture diagnostics sample only the first frame for the exclusion probe and optional PNG dump; the live render path stays on the GPU."
            ]
            if let captureInspection {
                let exclusion = captureInspection.configuration?.exclusion
                let exclusionIsEnforced: Bool
                switch exclusion?.strategy {
                case "excludingWindows":
                    exclusionIsEnforced = exclusion?.excludedWindowMatchedOverlayNumber == true
                        && exclusion?.includedWindowsContainExcludedOverlay == false
                case "excludingApplications":
                    exclusionIsEnforced = exclusion?.includedApplicationsContainOwnApplication == false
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
                    && captureInspection.configuration?.minimumFrameIntervalSeconds == 1.0 / Double(options.captureFPS)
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
                notes.append("POC-03 runs the feature extract + 3-level bloom chain only when a new captured frame is consumed; the display-synchronized composite pass reuses the cached light textures between source frames.")
                notes.append("Default mode is a transparent overlay: source pixels are never re-displayed and dynamic grading affects only generated light. --post-process is an independent full-frame opt-in mode and is labelled separately.")
                notes.append("All six FX modules have independent JSON parameters. The same pulse envelope scales edge/highlight activity, exposure, dynamic grading and optional chromatic aberration.")
            }
        }

        let fxInspection: FXRenderInspection? = options.stage >= 3 ? overlay.renderer.fxInspection() : nil
        let pulseDynamics: PulseDynamicsInspection? = options.stage >= 3 ? overlay.pulseDynamicsInspection() : nil
        let audioSnapshot: AudioAnalyzerSnapshot? = options.stage >= 5 ? audioAnalyzer?.snapshot() : nil
        let performanceSummary = finalPerformanceSummary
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
        if options.stage >= 5 {
            let audioCapture = captureInspection?.audio
            notes.append("POC-05 captures system audio through ScreenCaptureKit (48 kHz stereo, current-process audio excluded), converts it to mono, runs a configurable 60–110 Hz 4th-order band-pass, 30 ms sliding RMS, adaptive baseline/noise floor, dynamic transient threshold, confirmation + refractory guard, and the same TransientPulseEnvelope (30 ms attack / 220 ms release / 45 ms alignment delay).")
            notes.append("Sensitivity, Attack and Release remain adjustable at runtime from Settings → 音频响应; the audio path never uses full-band volume or a hard-coded BPM.")
            let audioOK: Bool
            if let audioCapture, let audioSnapshot {
                audioOK = audioCapture.requested
                    && audioCapture.callbacks > 0
                    && audioCapture.decodedBuffers > 0
                    && audioCapture.samplesDelivered > 0
                    && audioCapture.decodeFailures == 0
                    && audioCapture.sampleRate == Double(ReverieConstants.audioSampleRate)
                    && audioSnapshot.framesEmitted > 0
                    && audioSnapshot.samplesProcessed > 0
                    && audioSnapshot.triggerCount >= 2
                    && audioSnapshot.maxPulse > 0.5
                    && audioSnapshot.lastPulse < 0.30
                    && pulseDynamics?.sourceMode == "externalAudio"
                    && (pulseDynamics?.triggerCount ?? 0) >= 2
                    && (!options.tuningProbe
                        || (abs(audioSnapshot.tuning.sensitivity - 1.10) < 0.001
                            && abs(audioSnapshot.tuning.attackMs - 25) < 0.001
                            && abs(audioSnapshot.tuning.releaseMs - 200) < 0.001))
            } else {
                audioOK = false
            }
            passed = passed && audioOK
        }
        if options.stage >= 6 {
            notes.append("POC-06 samples proc_pid_rusage CPU/memory, IOKit IOAccelerator system-wide GPU utilization, app Metal command-buffer GPU time, and per-interval presented/captured/composited FPS at 1 Hz. System-wide GPU includes WindowServer and other apps.")
            let performanceOK: Bool
            if let performanceSummary {
                performanceOK = performanceSummary.sampleCount >= 3
                    && performanceSummary.averageActiveRenderFPS >= 45
                    && performanceSummary.averageCaptureFPS >= 20
                    && (fxInspection?.gpuCommandErrors ?? 1) == 0
            } else {
                performanceOK = false
            }
            passed = passed && performanceOK
        }

        if let shutdownError {
            notes.append("Shutdown error: \(shutdownError)")
        }
        if let captureStartError {
            notes.append("Capture start error: \(captureStartError)")
        }

        return ReverieReport(
            stage: stageName,
            generatedAt: ISO8601DateFormatter().string(from: Date()),
            passed: passed,
            bundleIdentifier: Bundle.main.bundleIdentifier ?? "none",
            appVersion: ReverieConstants.version,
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
                targetFPS: overlay.renderTargetFPS,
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
            audioAnalyzer: audioSnapshot,
            performance: performanceSummary,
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
