import AppKit
import CoreGraphics
import Metal
import ReverieCore

private enum OverlayPulseSource {
    case internalClock
    case constant(Double)
    case fixedBeat
    case external
}

struct PulseTraceSample {
    let timeSeconds: Double
    let pulse: Double
}

struct PulseDynamicsInspection: Codable {
    let sourceMode: String
    let traceSamples: Int
    let renderedPulseMinimum: Double
    let renderedPulseMaximum: Double
    let renderedPulseFinal: Double
    let triggerCount: Int
    let triggerTimesSeconds: [Double]
    let averageTriggerIntervalMs: Double?
    let tuning: AudioResponseTuning
}

final class OverlayController {
    let geometry: ScreenGeometry
    let window: OverlayWindow
    let view: OverlayMetalView
    let renderer: OverlayRenderer
    let renderTargetFPS: Int

    private let log = PulseLog.shared
    private let startedAt = CACurrentMediaTime()
    private var lastTickTime: CFTimeInterval?
    private let displayLinkTickInterval: CFTimeInterval
    private let pulseSource: OverlayPulseSource
    private let externalPulseLock = NSLock()
    private var externalPulse: Double = 0
    private var pulseClock = InternalPulseClock(
        interval: 0.8,
        holdSeconds: 0.035,
        envelope: PulseEnvelope()
    )
    private var fixedBeatSource: FixedBeatPulseSource
    private(set) var audioTuning: AudioResponseTuning
    private(set) var effectsEnabled = true
    private(set) var renderedPulses: [Double] = []
    private(set) var pulseTrace: [PulseTraceSample] = []
    private var triggerTimes: [CFTimeInterval] = []
    private var traceOrigin: CFTimeInterval?
    private let triggerLock = NSLock()
    private let pulseOverrideLock = NSLock()
    private var pulseOverride: Double?

    init(
        geometry: ScreenGeometry,
        stage: Int,
        tuning: AudioResponseTuning = AudioResponseTuning(),
        hdrEnabled: Bool = false
    ) throws {
        self.geometry = geometry
        self.audioTuning = tuning.clamped()
        let renderTargetFPS = ReverieConstants.renderTargetFPS(displayRefreshRate: geometry.refreshRate)
        self.renderTargetFPS = renderTargetFPS
        switch stage {
        case ...2:
            self.pulseSource = .internalClock
        case 3:
            // POC-03 is a static FX stage; beat-driven pulse arrives in POC-04.
            self.pulseSource = .constant(0.80)
        case 4:
            self.pulseSource = .fixedBeat
        default:
            self.pulseSource = .external
        }
        self.fixedBeatSource = FixedBeatPulseSource(
            intervalSeconds: 0.5,
            tuning: audioTuning,
            triggerImmediately: stage == 4
        )

        guard let device = MTLCreateSystemDefaultDevice() else {
            throw RendererError.missingDevice
        }
        let frame = NSRect(origin: .zero, size: geometry.frame.size)
        let window = OverlayWindow(frame: geometry.frame)
        let view = OverlayMetalView(frame: frame)
        view.targetFramesPerSecond = renderTargetFPS
        window.contentView = view
        window.setFrame(geometry.frame, display: true)

        let renderer = try OverlayRenderer(
            device: device,
            layer: view.metalLayer,
            edgeSize: geometry.capturePixelSize,
            hdrEnabled: hdrEnabled
        )
        self.window = window
        self.view = view
        self.renderer = renderer
        self.displayLinkTickInterval = 1.0 / Double(renderTargetFPS)

        view.onDisplayLink = { [weak self] timestamp in
            self?.displayLinkFired(at: timestamp)
        }
    }

    func show() {
        view.syncDrawableSize()
        window.orderFrontRegardless()
        view.startDisplayLink()
        effectsEnabled = true
        lastTickTime = nil
        log.info("Overlay shown: window=\(window.windowNumber) frame=\(NSStringFromRect(window.frame)) level=\(window.level.rawValue) drawable=\(view.metalLayer.drawableSize) scale=\(view.metalLayer.contentsScale) pulseSource=\(sourceModeName)")
    }

    func setEffectsEnabled(_ enabled: Bool) {
        guard enabled != effectsEnabled else { return }
        effectsEnabled = enabled
        if enabled {
            view.syncDrawableSize()
            window.orderFrontRegardless()
            lastTickTime = nil
            view.startDisplayLink()
            log.info("Overlay effects enabled")
        } else {
            view.stopDisplayLink()
            window.orderOut(nil)
            log.info("Overlay effects disabled (window ordered out)")
        }
    }

    func toggleEffects() -> Bool {
        setEffectsEnabled(!effectsEnabled)
        return effectsEnabled
    }

    /// Runtime adjustment for menu/CLI. The audio analyzer is updated by its own
    /// owner; this also updates the deterministic fixed-beat simulator.
    func updateAudioTuning(_ tuning: AudioResponseTuning) {
        audioTuning = tuning.clamped()
        fixedBeatSource.updateTuning(audioTuning)
    }

    /// Menu "Trigger Test Pulse" for POC-04.
    func triggerInternalPulseNow() {
        switch pulseSource {
        case .internalClock:
            pulseClock.reset()
        case .fixedBeat:
            fixedBeatSource.triggerNow()
            recordTrigger(at: CACurrentMediaTime())
            log.info("Fixed beat manual trigger")
        case .constant, .external:
            break
        }
    }

    /// Called for each detected audio transient in POC-05 (already on the audio
    /// queue; timestamps are converted to trace-relative seconds under a lock).
    func recordExternalTrigger(at timestamp: CFTimeInterval) {
        triggerLock.lock()
        let origin = traceOrigin ?? timestamp
        triggerTimes.append(max(0, timestamp - origin))
        triggerLock.unlock()
    }

    /// Called from the audio analysis queue for POC-05. The value is clamped and
    /// read on the render thread under a short lock; only the newest pulse matters.
    func setExternalPulse(_ value: Double) {
        let clamped = min(max(value.isFinite ? value : 0, 0), 1)
        externalPulseLock.lock()
        externalPulse = clamped
        externalPulseLock.unlock()
    }

    /// Quality-test hook: force the rendered pulse to a fixed value. It does
    /// not alter the audio analyzer or its envelope; only the value handed to
    /// the GPU composite is replaced.
    func setPulseOverride(_ value: Double?) {
        pulseOverrideLock.lock()
        pulseOverride = value.map { min(max($0.isFinite ? $0 : 0, 0), 1) }
        pulseOverrideLock.unlock()
    }

    private var sourceModeName: String {
        switch pulseSource {
        case .internalClock: return "internalClock"
        case .constant: return "constant"
        case .fixedBeat: return "fixedBeat"
        case .external: return "externalAudio"
        }
    }

    private func displayLinkFired(at timestamp: CFTimeInterval) {
        guard effectsEnabled else { return }
        triggerLock.lock()
        if traceOrigin == nil { traceOrigin = timestamp }
        triggerLock.unlock()
        let deltaTime: CFTimeInterval
        if let lastTickTime {
            deltaTime = min(max(timestamp - lastTickTime, 1.0 / 240.0), 0.1)
        } else {
            deltaTime = displayLinkTickInterval
        }
        lastTickTime = timestamp

        let computedPulse: Double
        switch pulseSource {
        case .constant(let value):
            computedPulse = value
        case .internalClock:
            let tick = pulseClock.step(deltaTime: deltaTime)
            if tick.triggered {
                recordTrigger(at: timestamp)
                log.info("Internal pulse trigger")
            }
            computedPulse = tick.pulse
        case .fixedBeat:
            let tick = fixedBeatSource.step(deltaTime: deltaTime)
            if tick.triggered {
                recordTrigger(at: timestamp)
                log.info("Fixed beat trigger #\(fixedBeatSource.beatCount)")
            }
            computedPulse = tick.pulse
        case .external:
            externalPulseLock.lock()
            computedPulse = externalPulse
            externalPulseLock.unlock()
        }
        pulseOverrideLock.lock()
        let forcedPulse = pulseOverride
        pulseOverrideLock.unlock()
        let pulse = forcedPulse ?? computedPulse
        render(pulse: pulse, timestamp: timestamp)
    }

    private func recordTrigger(at timestamp: CFTimeInterval) {
        triggerLock.lock()
        if traceOrigin == nil { traceOrigin = timestamp }
        let origin = traceOrigin ?? timestamp
        triggerTimes.append(max(0, timestamp - origin))
        triggerLock.unlock()
    }

    private func render(pulse: Double, timestamp: CFTimeInterval) {
        renderer.render(pulse: pulse, at: timestamp)
        if renderedPulses.count < 100_000 {
            renderedPulses.append(pulse)
        }
        if pulseTrace.count < 120_000 {
            pulseTrace.append(
                PulseTraceSample(
                    timeSeconds: timestamp - (traceOrigin ?? timestamp),
                    pulse: min(max(pulse, 0), 1)
                )
            )
        }
    }

    func pulseDynamicsInspection() -> PulseDynamicsInspection {
        let pulses = pulseTrace.map(\.pulse)
        triggerLock.lock()
        let timesCopy = triggerTimes
        triggerLock.unlock()
        let triggerCount = timesCopy.count
        let averageIntervalMs: Double?
        if timesCopy.count >= 2 {
            let intervals = zip(timesCopy.dropFirst(), timesCopy).map { $0 - $1 }
            averageIntervalMs = (intervals.reduce(0, +) / Double(intervals.count)) * 1000.0
        } else {
            averageIntervalMs = nil
        }
        return PulseDynamicsInspection(
            sourceMode: sourceModeName,
            traceSamples: pulseTrace.count,
            renderedPulseMinimum: pulses.min() ?? 0,
            renderedPulseMaximum: pulses.max() ?? 0,
            renderedPulseFinal: pulses.last ?? 0,
            triggerCount: triggerCount,
            triggerTimesSeconds: timesCopy.map { ($0 * 1000).rounded() / 1000 },
            averageTriggerIntervalMs: averageIntervalMs,
            tuning: audioTuning
        )
    }

    func teardown() {
        view.stopDisplayLink()
        view.onDisplayLink = nil
        view.isHidden = true
        window.orderOut(nil)
        renderer.waitUntilIdle()
        view.removeFromSuperview()
        window.contentView = nil
        window.close()
        log.info("Overlay torn down; display link stopped and window closed")
    }
}
