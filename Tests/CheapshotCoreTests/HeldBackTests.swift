// Swift. CHE-903: `Masker.heldBack` names what the masker held back, with a scripted OCR source
// (no Vision call), as MaskGateTests does.
import XCTest
import CoreGraphics
@testable import CheapshotCore
@testable import CheapshotPortable

final class HeldBackTests: XCTestCase {
    // Built from parts; not credentials.
    static let awsKey = "AKIA" + "ABCDEFGH" + "IJKLMNOP"
    static let ip = "10.20" + ".30.40"

    func page() throws -> CGImage {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 200))
        return try XCTUnwrap(ctx.makeImage())
    }

    /// The checked read (the text output) sees `shown`; the plain passes see `plain`.
    func source(shown: [OCRLine], plain: [OCRLine], thin: Bool = false, retried: Bool = false) -> Masker.OCRSource {
        let rendered = Layout.render(shown)
        return Masker.OCRSource(
            checked: { _, _ in OCR.CheckedLayout(lines: rendered, retried: retried, screenshotLike: true, thin: thin) },
            layout: { _ in rendered }, plain: { _, _ in plain },
            bandedLayout: { _ in rendered }, bandedPlain: { img, _ in OCRResult(lines: plain, width: img.width, height: img.height) },
            floor: { _, _ in [] }, mainFloor: { _, _ in rendered })
    }

    func line(_ text: String, y: CGFloat, confidence: Float = 0.9) -> OCRLine {
        OCRLine(text: text, bbox: CGRect(x: 10, y: y, width: 300, height: 16), confidence: confidence)
    }

    /// The text output counts the IP; only the plain pass reads the key. The key is still named.
    func testAKeyOnlyTheUncorrectedPassReadsIsNamed() throws {
        let ipLine = line("host " + Self.ip, y: 20)
        let keyLine = line("key " + Self.awsKey, y: 60)
        let h = try Masker.heldBack(in: try page(), redactor: Redactor(), minConfidence: 0.3,
                                    ocr: source(shown: [ipLine], plain: [ipLine, keyLine]))
        XCTAssertEqual(h.counts, ["IPV4": 1])
        XCTAssertTrue(h.alsoFound.contains("AWS_KEY"), "\(h.alsoFound)")
        XCTAssertEqual(h.hiddenLines, 2)
        XCTAssertFalse(h.isEmpty)
    }

    /// A clean page is empty, so the hook can say nothing was held back.
    func testACleanPageIsEmpty() throws {
        let clean = [line("nothing to see here", y: 20)]
        let h = try Masker.heldBack(in: try page(), redactor: Redactor(), minConfidence: 0.3,
                                    ocr: source(shown: clean, plain: clean))
        XCTAssertTrue(h.isEmpty, "\(h)")
    }

    /// The failure this guards: a refusal throws, so the image is listed unchecked, never clean.
    func testARefusalThrows() throws {
        do {
            _ = try Masker.heldBack(in: try page(), redactor: Redactor(), minConfidence: 0.3,
                                    ocr: source(shown: [], plain: [], thin: true, retried: true))
            XCTFail("a blank read must throw")
        } catch let f as Masker.Failure {
            XCTAssertEqual(f.kind, .unconfirmed)
        }
    }
}
