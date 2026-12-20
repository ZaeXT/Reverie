import AppKit
import ApplicationServices
import CoreGraphics

/// POC-01 diagnostic. A small target window sits directly below the overlay.
/// A synthetic left click is posted to the window server at the target's
/// center. If the overlay correctly ignores mouse events, the click reaches
/// the target window instead of being swallowed by the overlay.
final class ClickThroughProbe {
    typealias Completion = (InputProbeInspection) -> Void

    private let overlayWindow: NSWindow
    private let completion: Completion
    private let log = PulseLog.shared
    private var targetWindow: NSWindow?
    private var targetView: ClickTargetView?
    private var timers: [Timer] = []
    private var cancelled = false

    init(overlayWindow: NSWindow, completion: @escaping Completion) {
        self.overlayWindow = overlayWindow
        self.completion = completion
    }

    func start() {
        let size = NSSize(width: 520, height: 260)
        let origin = NSPoint(
            x: overlayWindow.frame.midX - size.width / 2,
            y: overlayWindow.frame.midY - size.height / 2
        )
        let window = NSWindow(
            contentRect: NSRect(origin: origin, size: size),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "PulseEdge Click-Through Probe Target"
        window.level = NSWindow.Level(rawValue: overlayWindow.level.rawValue - 1)
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.backgroundColor = .white
        let target = ClickTargetView(frame: NSRect(origin: .zero, size: size))
        target.autoresizingMask = [.width, .height]
        window.contentView = target
        window.orderFrontRegardless()
        targetWindow = window
        targetView = target

        schedule(after: 0.8) { [weak self] in
            self?.postClick()
        }
        schedule(after: 1.6) { [weak self] in
            self?.finish()
        }
        log.info("Input probe target window=\(window.windowNumber) level=\(window.level.rawValue) frame=\(NSStringFromRect(window.frame))")
    }

    func cancel() {
        cancelled = true
        timers.forEach { $0.invalidate() }
        timers.removeAll()
        targetWindow?.orderOut(nil)
        targetWindow?.close()
        targetWindow = nil
    }

    private func schedule(after delay: TimeInterval, _ block: @escaping () -> Void) {
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            guard self?.cancelled == false else { return }
            block()
        }
        RunLoop.main.add(timer, forMode: .common)
        timers.append(timer)
    }

    private func postClick() {
        guard !cancelled, let window = targetWindow else { return }
        let trusted = AXIsProcessTrusted()
        let frame = window.frame
        let displayHeight = overlayWindow.screen?.frame.height ?? window.screen?.frame.height ?? frame.maxY
        // CGEvent uses global display coordinates with a top-left origin; NSWindow
        // frame coordinates use a bottom-left origin.
        let point = CGPoint(x: frame.midX, y: displayHeight - frame.midY)
        let source = CGEventSource(stateID: .hidSystemState)
        let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left)
        let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left)
        down?.post(tap: .cghidEventTap)
        usleep(20_000)
        up?.post(tap: .cghidEventTap)
        log.info("Input probe posted synthetic click at (\(Int(point.x)), \(Int(point.y))) trusted=\(trusted)")
    }

    private func finish() {
        guard let targetView else { return }
        let trusted = AXIsProcessTrusted()
        let delivered = targetView.mouseDownCount
        let result = InputProbeInspection(
            requested: true,
            accessibilityTrusted: trusted,
            clicksPosted: 1,
            clicksDeliveredToUnderlyingWindow: delivered,
            passed: delivered > 0
        )
        completion(result)
        targetWindow?.orderOut(nil)
        targetWindow?.close()
        targetWindow = nil
    }
}

final class ClickTargetView: NSView {
    private(set) var mouseDownCount = 0

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedRed: 0.06, green: 0.09, blue: 0.13, alpha: 1).setFill()
        bounds.fill()
        let title = "PulseEdge click-through target"
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 24, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        title.draw(at: NSPoint(x: 28, y: bounds.height - 56), withAttributes: attributes)
        let subtitle = "A click at the center should reach this window, not the overlay."
        subtitle.draw(
            at: NSPoint(x: 28, y: bounds.height - 92),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: 15),
                .foregroundColor: NSColor(calibratedWhite: 0.8, alpha: 1)
            ]
        )
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownCount += 1
        PulseLog.shared.info("Input probe target received mouseDown (count=\(mouseDownCount))")
    }
}

