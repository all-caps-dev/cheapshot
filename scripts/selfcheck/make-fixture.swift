// Swift. Draws scripts/selfcheck/fixtures/aws-key.png, the synthetic image the live selfcheck
// sends through each client: one line "key <fake AWS access key id>" on white, 760x80 grayscale.
// The key is not a real credential; it is assembled from two halves so no whole key sits in this
// file. Run: swift scripts/selfcheck/make-fixture.swift scripts/selfcheck/fixtures/aws-key.png
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers
let w = 760, h = 80
let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
let font = CTFontCreateWithName("Menlo" as CFString, 32, nil)
let attrs: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)]
let text = "key " + "AKIA" + "ABCDEFGHIJKLMNOP"
let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
ctx.textPosition = CGPoint(x: 24, y: 28); CTLineDraw(line, ctx)
let url = URL(fileURLWithPath: CommandLine.arguments[1])
let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, ctx.makeImage()!, nil); CGImageDestinationFinalize(dest)
