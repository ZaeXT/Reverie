import AppKit
import CoreGraphics
import PulseEdgeCore

struct ScreenGeometry {
    let screen: NSScreen
    let displayID: CGDirectDisplayID
    let frame: NSRect
    let backingScale: CGFloat
    let nativePixelSize: PixelSize
    let capturePixelSize: PixelSize
    let refreshRate: Double
    let localizedName: String

    var pointSize: PixelSize {
        PixelSize(width: Int(frame.width.rounded()), height: Int(frame.height.rounded()))
    }

    static func primaryDisplay(
        captureFraction: Double = PulseEdgeConstants.captureResolutionFraction
    ) throws -> ScreenGeometry {
        let mainID = CGMainDisplayID()
        let screenNumberKey = NSDeviceDescriptionKey("NSScreenNumber")
        let screen = NSScreen.screens.first(where: {
            (($0.deviceDescription[screenNumberKey] as? NSNumber)?.uint32Value ?? 0) == mainID
        }) ?? NSScreen.main ?? NSScreen.screens.first

        guard let screen else {
            throw GeometryError.noDisplay
        }

        let displayID = (screen.deviceDescription[screenNumberKey] as? NSNumber)?.uint32Value ?? mainID
        let mode = CGDisplayCopyDisplayMode(displayID)
        let scale = screen.backingScaleFactor
        let nativeWidth = mode?.pixelWidth ?? Int((screen.frame.width * scale).rounded())
        let nativeHeight = mode?.pixelHeight ?? Int((screen.frame.height * scale).rounded())
        let native = PixelSize(width: nativeWidth, height: nativeHeight)
        let capture = DisplayGeometry.captureSize(
            nativeWidth: nativeWidth,
            nativeHeight: nativeHeight,
            fraction: captureFraction
        )

        return ScreenGeometry(
            screen: screen,
            displayID: displayID,
            frame: screen.frame,
            backingScale: scale,
            nativePixelSize: native,
            capturePixelSize: capture,
            refreshRate: mode?.refreshRate ?? 0,
            localizedName: screen.localizedName
        )
    }
}

enum GeometryError: LocalizedError {
    case noDisplay

    var errorDescription: String? {
        switch self {
        case .noDisplay: return "No active display is available for PulseEdge"
        }
    }
}
