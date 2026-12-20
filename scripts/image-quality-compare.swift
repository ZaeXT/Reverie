import AppKit
import CoreGraphics
import Foundation

struct LoadedImage {
    let width: Int
    let height: Int
    let pixels: [UInt8]
}

func load(_ path: String) -> LoadedImage {
    let url = URL(fileURLWithPath: path) as CFURL
    guard let source = CGImageSourceCreateWithURL(url, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        FileHandle.standardError.write(Data("Cannot load image: \(path)\n".utf8))
        exit(2)
    }
    let width = image.width
    let height = image.height
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let context = CGContext(
        data: &pixels,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        FileHandle.standardError.write(Data("Cannot create bitmap context\n".utf8))
        exit(2)
    }
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return LoadedImage(width: width, height: height, pixels: pixels)
}

func luma(_ image: LoadedImage, x: Int, y: Int) -> Double {
    let index = (y * image.width + x) * 4
    let r = Double(image.pixels[index])
    let g = Double(image.pixels[index + 1])
    let b = Double(image.pixels[index + 2])
    return 0.2126 * r + 0.7152 * g + 0.0722 * b
}

func main() {
    let args = CommandLine.arguments
    guard args.count >= 4 else {
        FileHandle.standardError.write(Data("usage: image-quality-compare.swift OFF.png ON.png MODE [REPORT.json]\n".utf8))
        exit(2)
    }
    let off = load(args[1])
    let on = load(args[2])
    let mode = args[3]
    guard off.width == on.width, off.height == on.height else {
        FileHandle.standardError.write(Data("Image sizes differ\n".utf8))
        exit(2)
    }

    // Interior crop: avoids menu-bar clock/title and any transient notifications
    // at the top/right. It still contains all three controlled-canvas panels.
    let x0 = Int(Double(off.width) * 0.02)
    let y0 = Int(Double(off.height) * 0.12)
    let x1 = Int(Double(off.width) * 0.70)
    let y1 = Int(Double(off.height) * 0.80)

    var channelSum = 0.0
    var channelMax = 0
    var pixelsOver1 = 0
    var pixelsOver2 = 0
    var lumaDeltaSum = 0.0
    var lumaDeltaMin = Double.greatestFiniteMagnitude
    var lumaDeltaMax = -Double.greatestFiniteMagnitude
    var offLuma = 0.0
    var onLuma = 0.0
    var pixelCount = 0

    for y in y0..<y1 {
        for x in x0..<x1 {
            let index = (y * off.width + x) * 4
            var pixelMax = 0
            for channel in 0..<3 {
                let difference = abs(Int(off.pixels[index + channel]) - Int(on.pixels[index + channel]))
                channelSum += Double(difference)
                channelMax = max(channelMax, difference)
                pixelMax = max(pixelMax, difference)
            }
            if pixelMax > 1 { pixelsOver1 += 1 }
            if pixelMax > 2 { pixelsOver2 += 1 }
            let lOff = luma(off, x: x, y: y)
            let lOn = luma(on, x: x, y: y)
            let delta = lOn - lOff
            lumaDeltaSum += delta
            lumaDeltaMin = min(lumaDeltaMin, delta)
            lumaDeltaMax = max(lumaDeltaMax, delta)
            offLuma += lOff
            onLuma += lOn
            pixelCount += 1
        }
    }

    func scharrEnergy(_ image: LoadedImage) -> Double {
        var total = 0.0
        var count = 0
        for y in (y0 + 1)..<(y1 - 1) {
            for x in (x0 + 1)..<(x1 - 1) {
                let tl = luma(image, x: x - 1, y: y - 1)
                let tc = luma(image, x: x, y: y - 1)
                let tr = luma(image, x: x + 1, y: y - 1)
                let ml = luma(image, x: x - 1, y: y)
                let mr = luma(image, x: x + 1, y: y)
                let bl = luma(image, x: x - 1, y: y + 1)
                let bc = luma(image, x: x, y: y + 1)
                let br = luma(image, x: x + 1, y: y + 1)
                let gx = 3 * (tr - tl) + 10 * (mr - ml) + 3 * (br - bl)
                let gy = 3 * (bl - tl) + 10 * (bc - tc) + 3 * (br - tr)
                total += sqrt(gx * gx + gy * gy) / 16.0
                count += 1
            }
        }
        return total / Double(max(count, 1))
    }

    let offEnergy = scharrEnergy(off)
    let onEnergy = scharrEnergy(on)
    let sharpnessRatio = offEnergy > 1e-9 ? onEnergy / offEnergy : 0
    let meanAbsDiff = channelSum / Double(max(pixelCount * 3, 1))
    let meanLumaDelta = lumaDeltaSum / Double(max(pixelCount, 1))
    let changedFraction = Double(pixelsOver2) / Double(max(pixelCount, 1))
    let passed: Bool
    if mode == "zero" {
        // CoreGraphics color-manages both screenshots through sRGB when loading;
        // a 1-level PNG difference can round to a few levels at a tiny number
        // of pixels. Require the visible result to be unchanged: >99.95% of
        // pixels identical within 2/255 and mean absolute difference < 0.01.
        passed = changedFraction <= 0.0005
            && meanAbsDiff <= 0.01
            && abs(meanLumaDelta) <= 0.05
    } else {
        passed = meanLumaDelta >= 0
            && lumaDeltaMin >= -0.045 * 255.0
            && sharpnessRatio >= 0.98
            && changedFraction > 0.005
    }

    let report: [String: Any] = [
        "mode": mode,
        "passed": passed,
        "offImage": URL(fileURLWithPath: args[1]).lastPathComponent,
        "onImage": URL(fileURLWithPath: args[2]).lastPathComponent,
        "width": off.width,
        "height": off.height,
        "cropFraction": [0.02, 0.12, 0.70, 0.80],
        "comparedPixels": pixelCount,
        "maxChannelDifference": channelMax,
        "meanAbsoluteChannelDifference": meanAbsDiff,
        "pixelsDifferentOver1": pixelsOver1,
        "pixelsDifferentOver2": pixelsOver2,
        "changedFractionOver2": changedFraction,
        "meanLumaDelta": meanLumaDelta,
        "minLumaDelta": lumaDeltaMin,
        "maxLumaDelta": lumaDeltaMax,
        "offMeanLuma": offLuma / Double(max(pixelCount, 1)),
        "onMeanLuma": onLuma / Double(max(pixelCount, 1)),
        "scharrEnergyOff": offEnergy,
        "scharrEnergyOn": onEnergy,
        "sharpnessRatioOnOverOff": sharpnessRatio
    ]
    let data = try! JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
    if args.count >= 5 {
        try! data.write(to: URL(fileURLWithPath: args[4]), options: .atomic)
    }
    print(String(decoding: data, as: UTF8.self))
    exit(passed ? 0 : 1)
}

main()
