// Swift. The text output over a banded read (CHE-223 second review), with a stub in place of
// Vision: the band lines go through `OCR.readBands` (the crop and merge the production read
// runs), then the layout `OCR.recognizeLayout` builds and the redaction `Pipeline.readImage`
// applies, with the built-in rules. The whole-image pass reads nothing, as on a tall capture
// whose small text only the bands read, so the text path guard emits the banded page.
import XCTest
import CoreGraphics
@testable import CheapshotCore

final class BandsTextPathTests: XCTestCase {
    func blank(width: Int, height: Int) throws -> CGImage {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try XCTUnwrap(ctx.makeImage())
    }

    /// Band 0 reads `user=alice` and a bare `hunter2` on the next row; band 1 reads one tall box
    /// over both rows and `password=hunter2` on the second row, farther from its edges than band
    /// 0's `hunter2`. The redacted text must not show `hunter2`: the bare value with its key on
    /// no page line is what no rule can catch.
    func testTheRedactedTextMasksAValueATallBoxSpans() throws {
        let image = try blank(width: 600, height: 3 * Bands.height)
        let tops = Bands.plan(height: image.height)
        XCTAssertEqual(Array(tops.prefix(2)), [0, 320])
        func l(_ text: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat = 16) -> OCRLine {
            OCRLine(text: text, bbox: CGRect(x: x, y: y, width: w, height: h), confidence: 0.9)
        }
        let value = "hunter" + "2"
        // Boxes in each band's own pixels, as Vision returns them on the crop.
        let reads: [[OCRLine]] = [
            [l("user=alice", 40, 372, 300), l(value, 340, 452, 220)],
            [l("user=alice password=" + value, 40, 52, 520, 96), l("password=" + value, 40, 132, 520)],
        ]
        var k = 0
        let read = try OCR.readBands(image, tops: tops, whole: [], minConfidence: 0.3) { _ in
            defer { k += 1 }
            return k < reads.count ? reads[k] : []
        }
        let sorted = Layout.sorted(read.lines)
        let runs = Layout.monospaceRuns(sorted)
        XCTAssertEqual(runs.count, 0, "no monospace run, so recognizeLayout re-reads nothing")
        let rendered = Layout.render(sorted, runs: runs)
        let redaction = Pipeline.Redaction.redact(try Pipeline.redactor(rules: nil, warn: { _ in }))
        let (text, _) = Pipeline.redact(Layout.text(rendered), with: redaction)
        XCTAssertFalse(text.contains(value), text)
        XCTAssertTrue(text.contains("password="), "the key's line is on the page, its value redacted: \(text)")
        // Main's unbanded page is empty here, so the guard emits this banded text.
        XCTAssertFalse(Pipeline.bandsShow(main: [], mainRedacted: "", banded: rendered, bandedRedacted: text,
                                          redaction: redaction))
        // Mask still sees every reading: the page lines and the alternates hold all four.
        XCTAssertEqual(read.lines.count + read.alternates.count, 4)
    }
}
