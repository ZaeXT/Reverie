import AppKit
import QuartzCore
import ReverieCore

/// NSView whose backing layer is a CAMetalLayer. It owns a display link that
/// calls the render callback on the main run loop, synchronized to the display.
final class OverlayMetalView: NSView {
    let metalLayer = CAMetalLayer()
    var onDisplayLink: ((CFTimeInterval) -> Void)?
    var targetFramesPerSecond: Int = ReverieConstants.renderFramesPerSecond

    private var displayLink: CADisplayLink?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        autoresizingMask = [.width, .height]

        metalLayer.isOpaque = false
        metalLayer.framebufferOnly = true
        metalLayer.presentsWithTransaction = false
        metalLayer.contentsGravity = .resize
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metalLayer.actions = [
            "bounds": NSNull(),
            "position": NSNull(),
            "contents": NSNull(),
            "drawableSize": NSNull()
        ]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Reverie uses programmatic AppKit views only")
    }

    override var isOpaque: Bool { false }
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }

    override func makeBackingLayer() -> CALayer {
        metalLayer
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        syncDrawableSize()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        syncDrawableSize()
    }

    override func layout() {
        super.layout()
        syncDrawableSize()
    }

    func syncDrawableSize() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let backingSize = convertToBacking(bounds).size
        let scale = window?.backingScaleFactor ?? 1
        metalLayer.contentsScale = scale
        if metalLayer.drawableSize != backingSize {
            metalLayer.drawableSize = backingSize
        }
    }

    func startDisplayLink() {
        stopDisplayLink()
        let link = self.displayLink(target: self, selector: #selector(handleDisplayLink(_:)))
        let target = Float(targetFramesPerSecond)
        link.preferredFrameRateRange = CAFrameRateRange(minimum: target, maximum: target, preferred: target)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func handleDisplayLink(_ link: CADisplayLink) {
        onDisplayLink?(CACurrentMediaTime())
    }

    deinit {
        displayLink?.invalidate()
    }
}
