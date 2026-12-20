import AppKit
import QuartzCore

/// A self-contained visual test surface used only when --demo-canvas is passed.
/// It sits at the normal window level below the overlay and gives screenshots a
/// repeatable, privacy-safe desktop with known window borders, text and shapes.
final class DemoCanvasWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(frame: NSRect) {
        super.init(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        isOpaque = true
        backgroundColor = NSColor(calibratedRed: 0.05, green: 0.07, blue: 0.11, alpha: 1)
        hasShadow = false
        ignoresMouseEvents = true
        canHide = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        // Directly below the overlay (floating = 3) but above ordinary app
        // windows, so an inactive background app cannot let a user window slip
        // through and contaminate a privacy-safe demo capture.
        level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        setFrame(frame, display: true)
    }
}

final class DemoCanvasController {
    let window: DemoCanvasWindow
    let view: DemoCanvasView
    let animated: Bool
    private var timer: Timer?
    private let startedAt = CACurrentMediaTime()

    init(frame: NSRect, animated: Bool = true) {
        self.animated = animated
        window = DemoCanvasWindow(frame: frame)
        view = DemoCanvasView(frame: NSRect(origin: .zero, size: frame.size))
        view.autoresizingMask = [.width, .height]
        window.contentView = view
        window.setFrame(frame, display: true)
    }

    func show() {
        window.orderFrontRegardless()
        guard animated else {
            view.setTime(0)
            PulseLog.shared.info("Demo canvas shown (static): window=\(window.windowNumber)")
            return
        }
        // 60 Hz position updates give the 30 FPS capture stream fresh content
        // on at least every other display refresh (avoiding beat-frequency
        // aliasing between 30 Hz producer and 30 Hz capture sampling).
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.view.setTime(CACurrentMediaTime() - self.startedAt)
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        PulseLog.shared.info("Demo canvas shown: window=\(window.windowNumber) frame=\(NSStringFromRect(window.frame))")
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        window.orderOut(nil)
        window.close()
    }
}

/// Container that separates the expensive static artwork from the small moving
/// card. Only the card's window-server position changes at 30 Hz; the full
/// canvas is drawn once. This keeps the controlled test surface light enough
/// that capture/render frame-rate measurements are not dominated by test UI.
final class DemoCanvasView: NSView {
    private let backgroundView: DemoCanvasBackgroundView
    private let movingCardView: DemoMovingCardView
    private var time: CFTimeInterval = 0

    override init(frame frameRect: NSRect) {
        backgroundView = DemoCanvasBackgroundView(frame: NSRect(origin: .zero, size: frameRect.size))
        movingCardView = DemoMovingCardView(frame: NSRect(x: 0, y: 0, width: 270, height: 170))
        super.init(frame: frameRect)
        autoresizingMask = [.width, .height]
        wantsLayer = true
        backgroundView.wantsLayer = true
        movingCardView.wantsLayer = true
        addSubview(backgroundView)
        addSubview(movingCardView)
        updateCardFrame()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("PulseEdge uses programmatic AppKit views only")
    }

    override func layout() {
        super.layout()
        backgroundView.frame = bounds
        updateCardFrame()
    }

    func setTime(_ newTime: CFTimeInterval) {
        time = newTime
        updateCardFrame()
    }

    private func updateCardFrame() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let width = bounds.width
        let height = bounds.height
        let margin: CGFloat = 96
        let gap: CGFloat = 42
        let panelW = (width - margin * 2 - gap * 2) / 3
        let panelY: CGFloat = height * 0.27
        let panelH: CGFloat = height * 0.56
        let movingRect = CGRect(x: margin + (panelW + gap) * 2, y: panelY, width: panelW, height: panelH)

        let travelX = movingRect.width - 300
        let travelY = movingRect.height - 380
        // Deliberately slow motion: it still produces fresh pixels every frame
        // for the 30 FPS capture stream, while keeping screenshot-time lag
        // between the live card and the captured glow layer small.
        let phase = CGFloat(time * 0.07)
        let nx = 0.5 - 0.5 * cos(phase * 2.0)
        let ny = 0.5 - 0.5 * cos(phase * 1.35 + 0.6)
        let frame = CGRect(
            x: movingRect.minX + 60 + nx * max(travelX - 120, 0),
            y: movingRect.minY + 80 + ny * max(travelY - 40, 0),
            width: 270,
            height: 170
        ).integral
        if movingCardView.frame != frame {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            movingCardView.frame = frame
            CATransaction.commit()
        }
    }
}

final class DemoCanvasBackgroundView: NSView {

    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let width = bounds.width
        let height = bounds.height

        // Background gradient.
        let colors = [
            NSColor(calibratedRed: 0.035, green: 0.055, blue: 0.095, alpha: 1).cgColor,
            NSColor(calibratedRed: 0.07, green: 0.11, blue: 0.16, alpha: 1).cgColor
        ] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
            context.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: height),
                end: CGPoint(x: width, y: 0),
                options: []
            )
        }

        drawText(
            "PulseEdge Visual Acceptance Canvas",
            at: CGPoint(x: 96, y: height - 138),
            size: 56,
            weight: .bold,
            color: NSColor(calibratedRed: 0.92, green: 0.97, blue: 1.0, alpha: 1)
        )
        drawText(
            "Controlled desktop · window borders, text, shapes and a moving card · overlay is composited by macOS",
            at: CGPoint(x: 98, y: height - 190),
            size: 24,
            weight: .regular,
            color: NSColor(calibratedWhite: 0.70, alpha: 1)
        )

        let panelY: CGFloat = height * 0.27
        let panelH: CGFloat = height * 0.56
        let margin: CGFloat = 96
        let gap: CGFloat = 42
        let panelW = (width - margin * 2 - gap * 2) / 3

        // Left: window-like document panel.
        let docRect = CGRect(x: margin, y: panelY, width: panelW, height: panelH)
        drawCard(docRect, fill: NSColor(calibratedRed: 0.11, green: 0.16, blue: 0.22, alpha: 1), border: NSColor(calibratedWhite: 0.55, alpha: 1), radius: 38, lineWidth: 4)
        drawTrafficLights(in: docRect)
        drawText("Window border test", at: CGPoint(x: docRect.minX + 44, y: docRect.maxY - 135), size: 38, weight: .semibold, color: .white)
        drawText("Finder  ·  Notes  ·  Music", at: CGPoint(x: docRect.minX + 44, y: docRect.maxY - 180), size: 22, weight: .medium, color: NSColor(calibratedRed: 0.25, green: 0.88, blue: 1, alpha: 1))
        for row in 0..<5 {
            let y = docRect.maxY - 248 - CGFloat(row) * 76
            let barWidth = docRect.width - 96 - CGFloat((row * 47) % 170)
            rounded(CGRect(x: docRect.minX + 44, y: y, width: barWidth, height: 20), radius: 10, fill: NSColor(calibratedWhite: 0.45, alpha: 0.60), stroke: nil)
            rounded(CGRect(x: docRect.minX + 44, y: y - 28, width: barWidth * 0.88, height: 12), radius: 6, fill: NSColor(calibratedWhite: 0.31, alpha: 0.70), stroke: nil)
        }
        let swatchY = docRect.minY + 64
        for index in 0..<5 {
            let color = NSColor(calibratedHue: CGFloat(index) / 5.0, saturation: 0.72, brightness: 0.95, alpha: 1)
            rounded(CGRect(x: docRect.minX + 44 + CGFloat(index) * 82, y: swatchY, width: 62, height: 62), radius: 16, fill: color, stroke: NSColor.white.withAlphaComponent(0.55), lineWidth: 2)
        }

        // Middle: geometric outlines and readable typography.
        let geoRect = CGRect(x: margin + panelW + gap, y: panelY, width: panelW, height: panelH)
        drawCard(geoRect, fill: NSColor(calibratedRed: 0.065, green: 0.10, blue: 0.145, alpha: 1), border: NSColor(calibratedWhite: 0.50, alpha: 1), radius: 38, lineWidth: 4)
        drawText("Text & geometry", at: CGPoint(x: geoRect.minX + 44, y: geoRect.maxY - 135), size: 38, weight: .semibold, color: .white)

        let circleDiameter: CGFloat = 250
        let circleRect = CGRect(
            x: geoRect.minX + 62,
            y: geoRect.midY - 70,
            width: circleDiameter,
            height: circleDiameter
        )
        rounded(circleRect, radius: circleDiameter / 2, fill: NSColor(calibratedRed: 0.05, green: 0.32, blue: 0.44, alpha: 0.85), stroke: NSColor.white, lineWidth: 6)

        let squareRect = CGRect(
            x: geoRect.midX + 42,
            y: geoRect.midY - 35,
            width: 205,
            height: 205
        )
        rounded(squareRect, radius: 28, fill: NSColor(calibratedRed: 0.45, green: 0.16, blue: 0.12, alpha: 0.88), stroke: NSColor.white, lineWidth: 6)

        // Triangle path.
        let triangle = NSBezierPath()
        triangle.move(to: CGPoint(x: geoRect.midX + 64, y: geoRect.minY + 92))
        triangle.line(to: CGPoint(x: geoRect.midX + 152, y: geoRect.minY + 285))
        triangle.line(to: CGPoint(x: geoRect.midX + 242, y: geoRect.minY + 92))
        triangle.close()
        NSColor(calibratedRed: 0.15, green: 0.40, blue: 0.22, alpha: 0.9).setFill()
        triangle.fill()
        NSColor.white.setStroke()
        triangle.lineWidth = 6
        triangle.lineJoinStyle = .round
        triangle.stroke()

        drawText("0123456789", at: CGPoint(x: geoRect.minX + 44, y: geoRect.minY + 48), size: 36, weight: .medium, color: NSColor(calibratedWhite: 0.92, alpha: 1))
        drawText("Ag  ·  边界与控制", at: CGPoint(x: geoRect.minX + 44, y: geoRect.maxY - 206), size: 30, weight: .medium, color: NSColor(calibratedRed: 0.55, green: 0.92, blue: 1.0, alpha: 1))

        // Right: a moving card is layered above this static panel by
        // DemoCanvasView; its header is drawn here.
        let movingRect = CGRect(x: margin + (panelW + gap) * 2, y: panelY, width: panelW, height: panelH)
        drawCard(movingRect, fill: NSColor(calibratedRed: 0.08, green: 0.105, blue: 0.15, alpha: 1), border: NSColor(calibratedWhite: 0.45, alpha: 1), radius: 38, lineWidth: 4)
        drawText("Moving window test", at: CGPoint(x: movingRect.minX + 44, y: movingRect.maxY - 135), size: 38, weight: .semibold, color: .white)
        drawText("Edges should follow this card in real time", at: CGPoint(x: movingRect.minX + 44, y: movingRect.maxY - 180), size: 21, weight: .regular, color: NSColor(calibratedWhite: 0.65, alpha: 1))

        drawText("PulseEdge PoC  ·  controlled visual test surface", at: CGPoint(x: 98, y: 58), size: 21, weight: .medium, color: NSColor(calibratedWhite: 0.56, alpha: 1))
    }

    private func drawTrafficLights(in rect: CGRect) {
        let colors: [NSColor] = [.systemRed, .systemYellow, .systemGreen]
        for (index, color) in colors.enumerated() {
            let dot = CGRect(x: rect.minX + 44 + CGFloat(index) * 34, y: rect.maxY - 58, width: 20, height: 20)
            rounded(dot, radius: 10, fill: color, stroke: nil)
        }
    }

    private func drawCard(_ rect: CGRect, fill: NSColor, border: NSColor, radius: CGFloat, lineWidth: CGFloat) {
        rounded(rect, radius: radius, fill: fill, stroke: border, lineWidth: lineWidth)
    }

    private func rounded(_ rect: CGRect, radius: CGFloat, fill: NSColor?, stroke: NSColor?, lineWidth: CGFloat = 1) {
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        if let fill {
            fill.setFill()
            path.fill()
        }
        if let stroke {
            stroke.setStroke()
            path.lineWidth = lineWidth
            path.stroke()
        }
    }

    private func drawText(
        _ text: String,
        at origin: CGPoint,
        size: CGFloat,
        weight: NSFont.Weight,
        color: NSColor
    ) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: size, weight: weight),
            .foregroundColor: color
        ]
        (text as NSString).draw(at: origin, withAttributes: attributes)
    }
}

final class DemoMovingCardView: NSView {
    override var isOpaque: Bool { false }
    override var acceptsFirstResponder: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        let card = bounds.insetBy(dx: 3, dy: 3)
        let path = NSBezierPath(roundedRect: card, xRadius: 26, yRadius: 26)
        NSColor(calibratedRed: 0.08, green: 0.40, blue: 0.48, alpha: 0.98).setFill()
        path.fill()
        NSColor.white.setStroke()
        path.lineWidth = 6
        path.stroke()

        let titleAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 25, weight: .bold),
            .foregroundColor: NSColor.white
        ]
        ("MOVING CARD" as NSString).draw(
            at: CGPoint(x: bounds.minX + 26, y: bounds.maxY - 68),
            withAttributes: titleAttributes
        )
        let subtitleAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 19, weight: .medium),
            .foregroundColor: NSColor(calibratedWhite: 0.88, alpha: 1)
        ]
        ("follow the outline" as NSString).draw(
            at: CGPoint(x: bounds.minX + 26, y: bounds.minY + 38),
            withAttributes: subtitleAttributes
        )
    }
}
