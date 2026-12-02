// Swift. Draws plugin/hooks/warm-up.png, the small image the warm-up hook reads: one line of
// text on white, 240x40 grayscale. Run: swift scripts/make-warm-up-png.swift plugin/hooks/warm-up.png
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers
let w = 240, h = 40
let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
let font = CTFontCreateWithName("Menlo" as CFString, 16, nil)
let attrs: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)]
let line = CTLineCreateWithAttributedString(NSAttributedString(string: "cheapshot warm-up", attributes: attrs))
ctx.textPosition = CGPoint(x: 12, y: 13); CTLineDraw(line, ctx)
let url = URL(fileURLWithPath: CommandLine.arguments[1])
let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, ctx.makeImage()!, nil); CGImageDestinationFinalize(dest)
