// Swift. Orientation fixtures for the redact path (CHE-69, CS-45): one upright design, stored
// under each of the eight EXIF orientations in PNG, JPEG and HEIC, so 24 files whose correct
// upright reading is always the same picture.
//
// The stored pixels are built by index arithmetic from the EXIF definitions, not by
// `ImageLoader.upright`, so a wrong turn or mirror in the loader cannot also bend the fixture and
// cancel itself out. `RedactOrientationTests` also checks each fixture against ImageIO's own
// transform before trusting it.
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import CheapshotCore

enum OrientationFixtures {
    /// The upright design: wider than tall, so a quarter turn that is not undone shows in the size.
    static let width = 240, height = 120
    /// Red block in the upright top-left corner: lands somewhere else when the turn is wrong.
    static let marker = CGRect(x: 0, y: 0, width: 24, height: 16)
    /// The "secret" line: mid-grey, the box the test paints.
    static let key = CGRect(x: 40, y: 30, width: 120, height: 20)
    /// A normal line, never painted: must come out as it went in.
    static let normal = CGRect(x: 40, y: 80, width: 120, height: 14)

    static let white: [UInt8] = [255, 255, 255, 255]
    static let red: [UInt8] = [255, 0, 0, 255]
    static let grey: [UInt8] = [150, 150, 150, 255]
    static let blue: [UInt8] = [0, 0, 255, 255]

    static let formats: [(ImageFormat, UTType)] = [(.png, .png), (.jpeg, .jpeg), (.heic, .heic)]

    /// The upright design as RGBA bytes, row 0 at the top.
    static func upright() -> [UInt8] {
        var px = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let p = CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(y) + 0.5)
                let c = marker.contains(p) ? red : key.contains(p) ? grey : normal.contains(p) ? blue : white
                px.replaceSubrange((y * width + x) * 4..<(y * width + x) * 4 + 4, with: c)
            }
        }
        return px
    }

    /// The stored coordinate that EXIF `orientation` shows at upright (x, y). The stored image is
    /// `sw` by `sh`; orientations 5 to 8 swap the two. Each case is the EXIF definition of where the
    /// stored row 0 and column 0 end up (6: row 0 on the right, 8: row 0 on the left, and so on).
    static func storedPoint(x: Int, y: Int, orientation o: Int, sw: Int, sh: Int) -> (Int, Int) {
        switch o {
        case 2: return (sw - 1 - x, y)
        case 3: return (sw - 1 - x, sh - 1 - y)
        case 4: return (x, sh - 1 - y)
        case 5: return (y, x)
        case 6: return (y, sh - 1 - x)
        case 7: return (sw - 1 - y, sh - 1 - x)
        case 8: return (sw - 1 - y, x)
        default: return (x, y)
        }
    }

    /// The stored pixels for `orientation`: shown with that orientation they are the upright design.
    static func stored(orientation o: Int) -> CGImage? {
        let (sw, sh) = o >= 5 ? (height, width) : (width, height)
        let up = upright()
        var px = [UInt8](repeating: 0, count: sw * sh * 4)
        for y in 0..<height {
            for x in 0..<width {
                let (sx, sy) = storedPoint(x: x, y: y, orientation: o, sw: sw, sh: sh)
                let from = (y * width + x) * 4, to = (sy * sw + sx) * 4
                px.replaceSubrange(to..<to + 4, with: up[from..<from + 4])
            }
        }
        guard let provider = CGDataProvider(data: Data(px) as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: sw, height: sh, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: sw * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// Writes the stored pixels for `orientation` as `type` with that EXIF tag, at full quality so
    /// the lossy formats keep the flat colours close.
    static func write(_ type: UTType, orientation o: Int, to url: URL) -> Bool {
        guard let image = stored(orientation: o),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { return false }
        let props: [CFString: Any] = [kCGImagePropertyOrientation: o, kCGImageDestinationLossyCompressionQuality: 1.0]
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        return CGImageDestinationFinalize(dest)
    }

    /// Every pixel of `image` as 8-bit sRGB RGBA, row 0 at the top.
    static func rgba(_ image: CGImage) -> [UInt8]? {
        var buf = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let ok: Bool = buf.withUnsafeMutableBytes { raw in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(data: raw.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: image.width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        return ok ? buf : nil
    }

    /// The largest per-channel gap between `px` and `colour` over every pixel inside `rect`
    /// shrunk by `inset` (lossy edges stay out of the sample).
    static func worstGap(_ px: [UInt8], width w: Int, in rect: CGRect, inset: CGFloat, to colour: [UInt8]) -> Int {
        let r = rect.insetBy(dx: inset, dy: inset).integral
        var worst = 0
        for y in Int(r.minY)..<Int(r.maxY) {
            for x in Int(r.minX)..<Int(r.maxX) {
                for c in 0..<3 { worst = max(worst, abs(Int(px[(y * w + x) * 4 + c]) - Int(colour[c]))) }
            }
        }
        return worst
    }
}
