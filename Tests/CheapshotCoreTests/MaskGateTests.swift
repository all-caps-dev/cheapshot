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
        // CHE-217: a retried read of a non-screenshot is refused too, so the text names no image kind.
        XCTAssertFalse(Masker.blankRefusal.contains("screenshot"))
        XCTAssertTrue(Masker.blankRefusal.contains("a complete read of this image"))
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

    func refusal(_ ocr: Masker.OCRSource, image: CGImage? = nil) throws -> Masker.Failure? {
        do { _ = try Masker.mask(try image ?? page(), redactor: Redactor(), minConfidence: 0.3, ocr: ocr); return nil }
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

    // MARK: - A blank banded re-read beside main's (CHE-133, Neon N1-3)

    /// Phase 2 re-reads with both pass sets. Main's set still sees the one big headline, but the
    /// banded set, the only one that sees small text, comes back empty on the re-read and again on
    /// its re-run: main's line must not vouch for it, so the copy is refused. The control, a
    /// banded set that answers on the re-read, returns a copy.
    func testABlankBandedRereadBesideMainsHeadlineIsRefused() throws {
        let headline = [OCRLine(text: "Quarterly summary", bbox: CGRect(x: 10, y: 40, width: 300, height: 40), confidence: 0.9)]
        func ocr(bandedAnswersAfterTheOriginal: Bool) -> Masker.OCRSource {
            var o = source(headline, thin: false)
            let rendered = Layout.render(headline)
            var bandedReads = 0
            o.bandedLayout = { _ in
                bandedReads += 1
                return bandedReads == 1 || bandedAnswersAfterTheOriginal ? rendered : []
            }
            o.bandedPlain = { img, _ in
                OCRResult(lines: bandedReads == 1 || bandedAnswersAfterTheOriginal ? headline : [], width: img.width, height: img.height)
            }
            return o
        }
        XCTAssertNoThrow(try Masker.mask(try tallPage(), redactor: Redactor(), minConfidence: 0.3,
                                         ocr: ocr(bandedAnswersAfterTheOriginal: true)))
        let f = try XCTUnwrap(try refusal(ocr(bandedAnswersAfterTheOriginal: false), image: try tallPage()))
        XCTAssertEqual(f.message, Masker.blankRereadRefusal)
        XCTAssertEqual(f.kind, .unconfirmed)
    }

    // MARK: - Phase 1's re-reads of a banded image (CHE-924)

    /// On macOS 27.3 main's unbanded set read a different few lines of each masked copy of the
    /// 2880x5800 retina page, under half of those it had seen, and CHE-209's share rule refused a
    /// correct copy in phase 1. There phase 1's re-reads keep the all-empty rule only, and phase 2
    /// holds both sets to the share rule on every line seen and, on its own, on each `seen` a phase
    /// 1 re-read was not held to. Here main's set brings back one of four clean lines on every
    /// re-read. With a banded set that reads every line, the copy is returned with the secret
    /// painted. It is refused in phase 2 when the banded set comes back short too; when it brings
    /// back only rows main never saw; and when main's re-read and phase 2 both bring back new rows
    /// in place of the four (both would pass a share over every line at 5 of 8; Astra review). On
    /// an image with no bands, where phase 1 is the whole loop, it is refused as before.
    func testAShortMainRereadIsLeftToPhaseTwoOnABandedImage() throws {
        func row(_ y: Int, _ text: String) -> OCRLine {
            OCRLine(text: "\(text) \(y)", bbox: CGRect(x: 10, y: y, width: 250, height: 16), confidence: 0.9)
        }
        let clean = [50, 80, 110, 140].map { row($0, "plain words on row") }
        let bandOnly = [170, 200, 230, 260].map { row($0, "small print on row") }
        let newRows = [290, 320, 350, 380].map { row($0, "late words on row") }
        let all = secretLine + clean
        /// What each set reads on the original and on every masked copy.
        struct Case { var bandedOriginal: [OCRLine], mainReread: [OCRLine], bandedReread: [OCRLine] }
        func ocr(_ c: Case) -> Masker.OCRSource {
            var o = source(all, thin: false)
            // The first call of each pass reads the original (plain runs twice per set); every
            // later call reads a masked copy.
            var layoutCalls = 0, plainCalls = 0, bandedLayoutCalls = 0, bandedPlainCalls = 0
            o.checked = { _, _ in OCR.CheckedLayout(lines: Layout.render(c.bandedOriginal), retried: true, screenshotLike: true, thin: false) }
            o.layout = { _ in layoutCalls += 1; return Layout.render(layoutCalls == 1 ? all : c.mainReread) }
            o.plain = { _, _ in plainCalls += 1; return plainCalls <= 2 ? all : c.mainReread }
            o.bandedLayout = { _ in bandedLayoutCalls += 1; return Layout.render(bandedLayoutCalls == 1 ? c.bandedOriginal : c.bandedReread) }
            o.bandedPlain = { img, _ in
                bandedPlainCalls += 1
                return OCRResult(lines: bandedPlainCalls <= 2 ? c.bandedOriginal : c.bandedReread, width: img.width, height: img.height)
            }
            return o
        }
        let good = Case(bandedOriginal: all, mainReread: [clean[0]], bandedReread: all)
        let r = try Masker.mask(try tallPage(), redactor: Redactor(), minConfidence: 0.3, ocr: ocr(good))
        XCTAssertTrue(r.boxes.contains { $0.rect.intersects(secretLine[0].bbox) }, "the secret is painted")
        let refused: [(Case, String)] = [
            (Case(bandedOriginal: all, mainReread: [clean[0]], bandedReread: [clean[0]]), "the banded set short too"),
            (Case(bandedOriginal: all + bandOnly, mainReread: [clean[0]], bandedReread: [clean[0]] + bandOnly),
             "only rows main never saw came back"),
            (Case(bandedOriginal: all, mainReread: [clean[0]] + newRows, bandedReread: [clean[0]] + newRows),
             "only rows a phase 1 re-read added came back"),
        ]
        for (c, why) in refused {
            let f = try XCTUnwrap(try refusal(ocr(c), image: try tallPage()), "phase 2 refuses: \(why)")
            XCTAssertEqual(f.message, Masker.blankRereadRefusal, why)
        }
        let unbanded = try XCTUnwrap(try refusal(ocr(good)), "no bands: phase 1 keeps the share rule")
        XCTAssertEqual(unbanded.message, Masker.blankRereadRefusal)
    }

    // MARK: - A band reading the whole pass covers (CHE-133, Neon N1-1)

    /// The downscaled whole pass misreads a row (`passw0rd`, no rule fires) and covers the band's
    /// line, so merge rule 3 keeps the whole reading on the page. The native-scale band spelled the
    /// row right: that reading goes to `alternates`, so mask still paints the row. The banded
    /// passes here come from `Bands.merge` itself. The control, a band that misread it too, paints
    /// nothing, so the misread alone matches no rule.
    func testABandReadingOnlyItSpellsIsPaintedWhenTheWholePassCoversIt() throws {
        let box = CGRect(x: 10, y: 700, width: 300, height: 16)
        let misread = OCRLine(text: "passw0rd: " + "hunter" + "22", bbox: box, confidence: 0.4)
        let bandRight = OCRLine(text: "pass" + "word: " + "hunter" + "22", bbox: box.offsetBy(dx: 0, dy: 1), confidence: 0.9)
        func ocr(band: OCRLine) -> Masker.OCRSource {
            var o = source([misread], thin: false)
            o.bandedPlain = { img, _ in
                // The band whose middle holds the row: rule 2 does not cut it.
                let top = Bands.plan(height: img.height).first { $0 + 100 < Int(box.minY) && Int(box.maxY) + 100 < $0 + Bands.height }!
                let m = Bands.merge(whole: [misread], bands: [(top: top, lines: [band])], imageHeight: img.height)
                return OCRResult(lines: m.lines, width: img.width, height: img.height, alternates: m.alternates)
            }
            return o
        }
        let control = try Masker.mask(try tallPage(), redactor: Redactor(), minConfidence: 0.3,
                                      ocr: ocr(band: OCRLine(text: misread.text, bbox: bandRight.bbox, confidence: 0.9)))
        XCTAssertTrue(control.boxes.isEmpty, "the misread matches no rule")
        let r = try Masker.mask(try tallPage(), redactor: Redactor(), minConfidence: 0.3, ocr: ocr(band: bandRight))
        XCTAssertTrue(r.boxes.contains { $0.rect.intersects(box) && $0.reason == .redacted },
                      "the band's reading spelled the secret, so the row is painted")
    }
}
