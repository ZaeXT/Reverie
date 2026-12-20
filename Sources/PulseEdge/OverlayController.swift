import AppKit
import CoreGraphics
import Metal
import PulseEdgeCore

final class OverlayController {
    let geometry: ScreenGeometry
    let window: OverlayWindow
    let view: OverlayMetalView
    let renderer: OverlayRenderer

    private let log = PulseLog.shared
    private let startedAt = CACurrentMediaTime()
    private var lastTickTime: CFTimeInterval?
    private let displayLinkTickInterval: CFTimeInterval
    private var pulseClock = InternalPulseClock(
        interval: 0.8,
        holdSeconds: 0.035,
        envelope: PulseEnvelope()
    )
    private(set) var effectsEnabled = true
    private(set) var renderedPulses: [Double] = []

    init(geometry: ScreenGeometry) throws {
        self.geometry = geometry
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw RendererError.missingDevice
        }
        let frame = NSRect(origin: .zero, size: geometry.frame.size)
        let window = OverlayWindow(frame: geometry.frame)
        let view = OverlayMetalView(frame: frame)
        window.contentView = view
        window.setFrame(geometry.frame, display: true)

        let renderer = try OverlayRenderer(device: device, layer: view.metalLayer)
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
        pulseClock.reset()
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

        let tick = pulseClock.step(deltaTime: deltaTime)
        if tick.triggered {
            log.info("Internal pulse trigger")
        }
        render(pulse: tick.pulse, timestamp: timestamp)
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

