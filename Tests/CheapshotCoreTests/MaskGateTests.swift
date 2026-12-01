// Swift. The CHE-24 mask gate (`Masker.refusesBlank`) as a pure decision, so no Vision call runs.
// These cases pin the boxes-not-lines rule and, since CHE-64, the retried-read rule. The CHE-133
// thin refusal runs through `Masker.mask` with a scripted `OCRSource`.
import XCTest
import CoreGraphics
@testable import CheapshotCore

final class MaskGateTests: XCTestCase {
    let oneBox = [MaskBox(rect: CGRect(x: 10, y: 10, width: 80, height: 20), reason: .lowConfidence)]

    /// Screenshot-like, checked read not ok after the retry, nothing painted: refuse.
    func testRefusesScreenshotLikeEmptyReadWithNoBoxes() {
        XCTAssertTrue(Masker.refusesBlank(screenshotLike: true, retried: false, status: .empty, boxes: []))
    }

    /// Faint or low-confidence text: the checked lines are empty (filtered at the floor), but the
    /// confidence-0 passes painted boxes, so mask it rather than refuse.
    func testMasksWhenBoxesExistEvenIfTheCheckedReadIsEmpty() {
        XCTAssertFalse(Masker.refusesBlank(screenshotLike: true, retried: false, status: .empty, boxes: oneBox))
    }

    /// A warm photo is not retried and not gated: an empty read there is an answer.
    func testNonScreenshotLikeImageIsNeverRefused() {
        XCTAssertFalse(Masker.refusesBlank(screenshotLike: false, retried: false, status: .empty, boxes: []))
        XCTAssertFalse(Masker.refusesBlank(screenshotLike: false, retried: false, status: .ok, boxes: []))
    }

    /// CHE-64: a read that was retried (a cold empty read, whatever the classifier said, CHE-34)
    /// and is still not ok, with nothing painted, refuses even when the image is not
    /// screenshot-like. The copy would be the original.
    func testRetriedEmptyReadWithNoBoxesRefusesWhateverTheClassifierSays() {
        XCTAssertTrue(Masker.refusesBlank(screenshotLike: false, retried: true, status: .empty, boxes: []))
        XCTAssertTrue(Masker.refusesBlank(screenshotLike: true, retried: true, status: .empty, boxes: []))
    }

    /// A retried read that painted something, or came back ok, still masks.
    func testRetriedReadWithBoxesOrOkIsNotRefused() {
        XCTAssertFalse(Masker.refusesBlank(screenshotLike: false, retried: true, status: .empty, boxes: oneBox))
        XCTAssertFalse(Masker.refusesBlank(screenshotLike: false, retried: true, status: .ok, boxes: []))
    }

    /// A confirmed read is never refused, boxes or not (a clean screenshot has nothing to paint).
    func testOkReadIsNeverRefused() {
        for retried in [false, true] {
            XCTAssertFalse(Masker.refusesBlank(screenshotLike: true, retried: retried, status: .ok, boxes: []))
            XCTAssertFalse(Masker.refusesBlank(screenshotLike: true, retried: retried, status: .ok, boxes: oneBox))
        }
    }

    /// Clean lines seen but zero boxes still refuses. Scenario: the checked read cold-failed (Vision
    /// not warm yet, so `.empty` even after the retry), then the warmer `findBoxes` passes saw only
    /// clean lines above the floor, so nothing was painted. The copy would be the original. A gate
    /// keyed on a line count from those passes would let it through; keying on boxes refuses it.
    func testCleanLinesButZeroBoxesAfterAColdCheckedReadStillRefuses() {
        XCTAssertTrue(Masker.refusesBlank(screenshotLike: true, retried: false, status: .empty, boxes: []),
                      "the gate keys on boxes, not lines")
    }

    /// The refusal never hands the model the allow command, and does not claim there was no text.
    func testRefusalWording() {
        XCTAssertFalse(Masker.blankRefusal.contains("cheapshot allow"))
        XCTAssertFalse(Masker.blankRefusal.contains("no text"))
        XCTAssertTrue(Masker.blankRefusal.contains("looks like a screenshot"))
        XCTAssertTrue(Masker.blankRefusal.contains("a person can approve the original from a terminal"))
    }

    // MARK: - Thin read (CHE-133, plan 2R)

    static let fakeToken = "ghp_" + "Fake1234Test5678" + "Demo9012Abcd"   // built from parts; not a credential

    func page() throws -> CGImage {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 200))
        return try XCTUnwrap(ctx.makeImage())
    }

    /// A scripted source: the checked read and every warm pass see `lines`; `thin` is the
    /// checked read's verdict.
    func source(_ lines: [OCRLine], thin: Bool) -> Masker.OCRSource {
        let rendered = Layout.render(lines)
        return Masker.OCRSource(
            checked: { _, _ in OCR.CheckedLayout(lines: rendered, retried: true, screenshotLike: true, thin: thin) },
            layout: { _ in rendered }, plain: { _, _ in lines },
            bandedLayout: { _ in rendered }, bandedPlain: { img, _ in OCRResult(lines: lines, width: img.width, height: img.height) },
            floor: { _, _ in [] }, mainFloor: { _, _ in rendered })
    }

    func refusal(_ ocr: Masker.OCRSource) throws -> Masker.Failure? {
        do { _ = try Masker.mask(try page(), redactor: Redactor(), minConfidence: 0.3, ocr: ocr); return nil }
        catch let f as Masker.Failure { return f }
    }

    var secretLine: [OCRLine] {
        [OCRLine(text: "token " + Self.fakeToken, bbox: CGRect(x: 10, y: 20, width: 300, height: 16), confidence: 0.9)]
    }

    /// A thin read is refused even though its passes found a secret and would paint it: the
    /// rows the read missed were never flagged, so they would show.
    func testThinReadWithBoxesIsRefused() throws {
        let f = try XCTUnwrap(try refusal(source(secretLine, thin: true)), "a thin read must not be masked")
        XCTAssertEqual(f.message, Masker.thinRefusal)
        XCTAssertEqual(f.kind, .unconfirmed)
    }

    /// The control: the same read, not thin, is masked.
    func testTheSameReadNotThinIsMasked() throws {
        let r = try Masker.mask(try page(), redactor: Redactor(), minConfidence: 0.3, ocr: source(secretLine, thin: false))
        XCTAssertFalse(r.boxes.isEmpty)
    }

    /// Both gates fire (an empty checked read with no boxes is also thin): the blank refusal runs
    /// first and its text is unchanged.
    func testBlankRefusalWinsWhenBothFire() throws {
        let f = try XCTUnwrap(try refusal(source([], thin: true)))
        XCTAssertEqual(f.message, Masker.blankRefusal)
        XCTAssertEqual(f.kind, .unconfirmed)
    }

    /// The thin refusal keeps the allow command out of what the model reads, like the blank one.
    func testThinRefusalWording() {
        XCTAssertFalse(Masker.thinRefusal.contains("cheapshot allow"))
        XCTAssertTrue(Masker.thinRefusal.contains("a person can approve the original from a terminal"))
        XCTAssertNotEqual(Masker.thinRefusal, Masker.blankRefusal)
    }

    // MARK: - Main's text page on a banded image (CHE-133, second review S2)

    /// Taller than one band, so `mask` reads the banded passes and main's unbanded page.
    func tallPage() throws -> CGImage {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 400, height: 1200, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 1200))
        return try XCTUnwrap(ctx.makeImage())
    }

    var cleanLine: [OCRLine] {
        [OCRLine(text: "nothing to see here", bbox: CGRect(x: 10, y: 900, width: 200, height: 16), confidence: 0.9)]
    }

    /// Main painted every hit on its unbanded floor page (its text output page). On a banded image
    /// `checked` and `floor` are banded pages, so `mask`'s first phase, main's own loop, starts from
    /// main's page: a hit only it holds is still painted. The control, the same source with main's
    /// page clean, paints nothing.
    func testAHitOnlyOnMainsUnbandedPageIsPaintedOnABandedImage() throws {
        var ocr = source(cleanLine, thin: false)
        let control = try Masker.mask(try tallPage(), redactor: Redactor(), minConfidence: 0.3, ocr: ocr)
        XCTAssertTrue(control.boxes.isEmpty)
        let secret = secretLine
        ocr.mainFloor = { _, f in
            XCTAssertEqual(f, 0.3)
            return Layout.render(secret)
        }
        let r = try Masker.mask(try tallPage(), redactor: Redactor(), minConfidence: 0.3, ocr: ocr)
        XCTAssertTrue(r.boxes.contains { $0.rect.intersects(secret[0].bbox) }, "main's page held the hit")
    }

    /// An image no taller than one band reads exactly main's passes: main's page is not read again.
    func testMainsPageIsNotReadAgainOnAnUnbandedImage() throws {
        var ocr = source(secretLine, thin: false)
        ocr.mainFloor = { _, _ in XCTFail("an unbanded image already reads main's page as `checked`"); return [] }
        XCTAssertFalse(try Masker.mask(try page(), redactor: Redactor(), minConfidence: 0.3, ocr: ocr).boxes.isEmpty)
    }

    /// The CHE-152 re-read round reads main's page of the masked copy (the first phase's floor, and
    /// beside the banded one in the second), as main did: a faint line inside paint sends the round to the floor read, and the hit main's
    /// page of the masked copy holds is painted before the round may end.
    func testTheFloorRoundAlsoReadsMainsPageOfTheMaskedCopy() throws {
        let faint = OCRLine(text: "faint", bbox: CGRect(x: 10, y: 600, width: 60, height: 16), confidence: 0.1)
        var ocr = source(cleanLine + [faint], thin: false)
        let secret = secretLine
        var calls = 0
        ocr.mainFloor = { _, _ in
            calls += 1
            // Clean on the original; the masked copy's page shows the hit (the faint line reordered it).
            return calls == 1 ? Layout.render(self.cleanLine) : Layout.render(secret)
        }
        let r = try Masker.mask(try tallPage(), redactor: Redactor(), minConfidence: 0.3, ocr: ocr)
        XCTAssertGreaterThanOrEqual(calls, 2, "the floor round read main's page of the masked copy")
        XCTAssertTrue(r.boxes.contains { $0.rect.intersects(secret[0].bbox) })
    }
}
