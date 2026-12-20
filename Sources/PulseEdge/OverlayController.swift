import AppKit
import CoreGraphics
import Metal
import PulseEdgeCore

private enum OverlayPulseSource {
    case internalClock
    case constant(Double)
    case external
}

final class OverlayController {
    let geometry: ScreenGeometry
    let window: OverlayWindow
    let view: OverlayMetalView
    let renderer: OverlayRenderer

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
    private(set) var effectsEnabled = true
    private(set) var renderedPulses: [Double] = []

    init(geometry: ScreenGeometry, stage: Int) throws {
        self.geometry = geometry
        switch stage {
        case ...2:
            self.pulseSource = .internalClock
        case 3:
            // POC-03 is a static edge-visualisation stage; pulsing arrives in POC-04.
            self.pulseSource = .constant(0.80)
        case 4:
            self.pulseSource = .internalClock
        default:
            self.pulseSource = .external
        }
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw RendererError.missingDevice
        }
        let frame = NSRect(origin: .zero, size: geometry.frame.size)
        let window = OverlayWindow(frame: geometry.frame)
        let view = OverlayMetalView(frame: frame)
        window.contentView = view
        window.setFrame(geometry.frame, display: true)

        let renderer = try OverlayRenderer(
            device: device,
            layer: view.metalLayer,
            edgeSize: geometry.capturePixelSize
        )
        self.window = window
        self.view = view
        self.renderer = renderer
        self.displayLinkTickInterval = geometry.refreshRate > 1 ? 1.0 / geometry.refreshRate : 1.0 / 60.0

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
        log.info("Overlay shown: window=\(window.windowNumber) frame=\(NSStringFromRect(window.frame)) level=\(window.level.rawValue) drawable=\(view.metalLayer.drawableSize) scale=\(view.metalLayer.contentsScale)")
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

    func triggerInternalPulseNow() {
        guard case .internalClock = pulseSource else { return }
        pulseClock.reset()
    }

    /// Called from the audio analysis queue once POC-05 is active. The value is
    /// clamped and read on the render thread under a short lock; only the most
    /// recent pulse matters, so no queue is needed.
    func setExternalPulse(_ value: Double) {
        let clamped = min(max(value.isFinite ? value : 0, 0), 1)
        externalPulseLock.lock()
        externalPulse = clamped
        externalPulseLock.unlock()
    }

    private func displayLinkFired(at timestamp: CFTimeInterval) {
        guard effectsEnabled else { return }
        let deltaTime: CFTimeInterval
        if let lastTickTime {
            deltaTime = min(max(timestamp - lastTickTime, 1.0 / 240.0), 0.1)
        } else {
            deltaTime = displayLinkTickInterval
        }
        lastTickTime = timestamp

        let pulse: Double
        switch pulseSource {
        case .constant(let value):
            pulse = value
        case .internalClock:
            let tick = pulseClock.step(deltaTime: deltaTime)
            if tick.triggered {
                log.info("Internal pulse trigger")
            }
            pulse = tick.pulse
        case .external:
            externalPulseLock.lock()
            pulse = externalPulse
            externalPulseLock.unlock()
        }
        render(pulse: pulse, timestamp: timestamp)
    }

    private func render(pulse: Double, timestamp: CFTimeInterval) {
        renderer.render(pulse: pulse, at: timestamp)
        if renderedPulses.count < 10_000 {
            renderedPulses.append(pulse)
        }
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
