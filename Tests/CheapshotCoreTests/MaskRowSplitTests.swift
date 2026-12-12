// Swift. CHE-817: `cheapshot mask` painted nothing when OCR read a key and its value as two boxes
// on one row (`export API_KEY=` | `Zq7mW2xK9pLt`): `Masker.flagged` joined lines only with a
// newline, and every built-in rule matches inside one line. Since CHE-816 the text output hides
// such a value, so the masked copy showed what the text hid. `flagged` now reads each row's boxes
// together with the keyed rules (`RowRedaction.rowHits`) and paints both halves.
//
// Secret-shaped values are joined from two halves at runtime, so no whole fake secret sits here.
import XCTest
import CoreGraphics
@testable import CheapshotCore
@testable import CheapshotPortable

final class MaskRowSplitTests: XCTestCase {
    static let apiValue = "Zq7mW2" + "xK9pLt"
    static let password = "hunter" + "2xyz"

    /// One OCR box on the row at `y`, 16 px tall.
    func L(_ t: String, _ x: CGFloat, _ w: CGFloat, y: CGFloat = 408, c: Float = 1) -> OCRLine {
        OCRLine(text: t, bbox: CGRect(x: x, y: y, width: w, height: 16), confidence: c)
    }

    /// The texts of the boxes `Masker.boxes` paints, reading the page the way `findBoxes` does
    /// (layout pass, two plain passes, the text output's lines).
    func painted(_ page: [OCRLine], plain extra: [[OCRLine]] = [], redactor: Redactor = Redactor()) -> [String] {
        let rendered = Layout.render(page)
        let b = Masker.boxes(layout: rendered, plain: [page, page] + extra, textOutput: rendered,
                             redactor: redactor, minConfidence: 0.3)
        return (page + extra.flatMap { $0 }).filter { l in b.contains { $0.rect == l.bbox } }.map(\.text)
            .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
    }

    func testTheCardsRepros() {
        XCTAssertEqual(painted([L("export API_KEY=", 40, 220), L(Self.apiValue, 270, 120)]),
                       ["export API_KEY=", Self.apiValue])
        XCTAssertEqual(painted([L("password:", 40, 90), L(Self.password, 140, 100)]), ["password:", Self.password])
        XCTAssertEqual(painted([L("export API_KEY=" + Self.apiValue, 40, 350)]), ["export API_KEY=" + Self.apiValue])
    }

    func testAFaintBoxBetweenKeyAndValueStillPaintsBoth() {
        let page = [L("password:", 40, 90), L("~", 132, 6, c: 0.1), L(Self.password, 140, 100)]
        XCTAssertEqual(painted(page), ["password:", "~", Self.password], "the faint box inside the hit is painted (Neon N1-2)")
    }

    func testAFencedRunAboveASplitRowStillPaintsTheRow() {
        let mono = (0..<4).map { i in
            OCRLine(text: "let x\(i) = call(\(i))", bbox: CGRect(x: 40, y: 100 + CGFloat(i) * 20, width: 200, height: 16),
                    confidence: 1, cellWidth: 9.6, cellVariation: 0.01)
        }
        let out = painted(mono + [L("password:", 40, 90, y: 300), L(Self.password, 140, 100, y: 300)])
        XCTAssertEqual(out, ["password:", Self.password])
    }

    func testNoNewPaintOnCellsRowsApartOrACustomRuleAcrossBoxes() throws {
        XCTAssertEqual(painted([L("398", 40, 40), L("612", 100, 40), L("3004", 160, 50)]), [])
        XCTAssertEqual(painted([L("password:", 40, 90), L(Self.password, 140, 100, y: 440)]), [])
        let custom = Redactor(rules: Redactor().rules + [try Rule(name: "CUST", pattern: "alpha bravo")])
        XCTAssertEqual(painted([L("alpha", 40, 50), L("bravo", 100, 50)], redactor: custom), [])
        XCTAssertEqual(painted([L("Name", 40, 40), L("password:", 100, 90), L(Self.password, 200, 100),
                                L("398", 320, 40), L("612", 380, 40)]), ["password:", Self.password])
    }

    /// A banded read's set-aside reading is read with the page boxes beside it (`rowPage`), so
    /// whichever half only the alternate spelled out, both boxes are painted.
    func testABandedAlternateIsReadWithThePageBoxesBesideIt() {
        func run(_ lines: [OCRLine], _ alts: [OCRLine]) -> [String] {
            let pages = alts.map { RowRedaction.rowPage(of: $0, in: lines) }
            let b = Masker.boxes(layout: Layout.render(lines), plain: [lines] + pages, redactor: Redactor(), minConfidence: 0.3)
            return (lines + alts).filter { l in b.contains { $0.rect == l.bbox } }.map(\.text)
        }
        // The alternate is the key; the page misread it.
        XCTAssertEqual(Set(run([L("exp0rt APl KEY", 40, 220), L(Self.apiValue, 270, 120)], [L("export API_KEY=", 41, 219)])),
                       ["export API_KEY=", Self.apiValue])
        // The alternate is the value; the page cut it short.
        XCTAssertEqual(Set(run([L("export API_KEY=", 40, 220), L("Zq7", 270, 30)], [L(Self.apiValue, 270, 120)])),
                       ["export API_KEY=", Self.apiValue])
        // A clean alternate paints nothing.
        XCTAssertEqual(run([L("hello", 40, 60), L("world", 110, 60)], [L("he11o", 40, 60)]), [])
    }

    /// The whole `mask` loop, scripted: both halves painted, and the report counts the row hit
    /// once, as the text output does, so `--json` never shows paint beside `redactions: {}`.
    func testTheMaskLoopPaintsBothHalvesAndCountsTheHit() throws {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 200))
        let image = try XCTUnwrap(ctx.makeImage())
        let lines = [OCRLine(text: "password:", bbox: CGRect(x: 10, y: 20, width: 90, height: 16), confidence: 0.9),
                     OCRLine(text: Self.password, bbox: CGRect(x: 110, y: 20, width: 100, height: 16), confidence: 0.9),
                     OCRLine(text: "398", bbox: CGRect(x: 10, y: 60, width: 30, height: 16), confidence: 0.9),
                     OCRLine(text: "612", bbox: CGRect(x: 60, y: 60, width: 30, height: 16), confidence: 0.9)]
        let rendered = Layout.render(lines)
        let ocr = Masker.OCRSource(
            checked: { _, _ in OCR.CheckedLayout(lines: rendered, retried: false, screenshotLike: true, thin: false) },
            layout: { _ in rendered }, plain: { _, _ in lines },
            bandedLayout: { _ in rendered },
            bandedPlain: { img, _ in OCRResult(lines: lines, width: img.width, height: img.height) },
            floor: { _, _ in [] }, mainFloor: { _, _ in rendered })
        let result = try Masker.mask(image, redactor: Redactor(), minConfidence: 0.3, ocr: ocr)
        XCTAssertEqual(Set(result.boxes.map(\.rect)), [lines[0].bbox, lines[1].bbox])
        XCTAssertEqual(result.report.counts, ["SECRET": 1])
    }

    /// On a banded image whose text path guard flips to main's page, mask counts main's page with
    /// the banded read's alternates, as `Pipeline.guardFlip` does: main reads `export` and the
    /// value apart (the key only in an alternate), and a main-only hit forces the flip
    /// (the fixture of BandsTextPathTests.testGuardFlipKeepsAlternatesHiding).
    func testABandedFlipCountsTheAlternatesAsTheTextOutputDoes() throws {
        let height = 3 * Bands.height
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 600, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 600, height: height))
        let image = try XCTUnwrap(ctx.makeImage())
        let keyed = L("export API_KEY=", 40, 220), value = L(Self.apiValue, 270, 120)
        let export = L("export", 40, 120, y: 409), joined = L("API_KEY=" + Self.apiValue, 170, 220, y: 407)
        let tops = Bands.plan(height: height)
        let merged = Bands.merge(whole: [], bands: zip(tops, [[keyed, value], [export, joined]]).map { ($0, $1) },
                                 imageHeight: height)
        XCTAssertFalse(merged.alternates.isEmpty, "fixture: the merge sets a reading aside")
        let banded = Layout.render(merged.lines)
        let mainLines = [L("export", 40, 120), value, L("password: " + Self.password + Self.password, 40, 300, y: 700)]
        let main = Layout.render(mainLines)
        var checked = OCR.CheckedLayout(lines: banded, retried: false, screenshotLike: true, thin: false)
        checked.alternates = merged.alternates
        let redaction = Pipeline.Redaction.redact(Redactor())
        let bandedOut = Pipeline.redactRows(banded, alternates: merged.alternates, with: redaction)
        let flip = try XCTUnwrap(Pipeline.guardFlip(main: main, alternates: merged.alternates, banded: banded,
                                                    bandedRedacted: bandedOut.text, redaction: redaction),
                                 "fixture: the main-only hit forces the guard to emit main's page")
        let ocr = Masker.OCRSource(
            checked: { _, _ in checked },
            layout: { _ in main }, plain: { _, _ in mainLines },
            bandedLayout: { _ in banded },
            bandedPlain: { img, _ in OCRResult(lines: merged.lines, width: img.width, height: img.height,
                                               alternates: merged.alternates) },
            floor: { _, _ in [] }, mainFloor: { _, _ in main })
        let result = try Masker.mask(image, redactor: Redactor(), minConfidence: 0.3, ocr: ocr)
        XCTAssertEqual(result.report.counts, flip.report.counts)
        // Without the alternates main's page counts the password line alone: the case this pins.
        XCTAssertNotEqual(Pipeline.redactRows(main, with: redaction).report.counts, flip.report.counts)
        let paint = result.boxes.map { Masker.painted($0.rect, width: image.width, height: image.height) }
        XCTAssertTrue(Masker.coveredByPaint(value.bbox, painted: paint), "\(result.boxes)")
    }

    /// Fable F1 and F3: the page lines in merge order (key first, rows below, a band-added box
    /// last), and a faint box next to the alternate. Both halves are painted.
    func testAnAlternateInMergeOrderOrBesideAFaintBoxIsStillPainted() {
        let key = L("export API_KEY=", 40, 220), garbled = L("Zq7", 270, 30), tail = L("# prod", 420, 60)
        let below = (0..<4).map { L("row \($0)", 40, 220, y: 440 + CGFloat($0) * 30) }
        let alt = L(Self.apiValue, 270, 120, c: 0.5)
        let lines = [key, garbled] + below + [tail]
        let b = Masker.boxes(layout: Layout.render(lines), plain: [lines, RowRedaction.rowPage(of: alt, in: lines)],
                             redactor: Redactor(), minConfidence: 0.3)
        XCTAssertTrue(b.contains { $0.rect == key.bbox } && b.contains { $0.rect == alt.bbox }, "\(b)")
        // F3: the page's nearest box to the alternate is faint; the value beyond it still joins.
        let pass = L("pass", 40, 80), faint = L("hu", 128, 30, c: 0.1), value = L(Self.password, 170, 100)
        let alt2 = L("password:", 40, 82, c: 0.5)
        let page = [pass, faint, value]
        let b2 = Masker.boxes(layout: Layout.render(page), plain: [page, RowRedaction.rowPage(of: alt2, in: page)],
                              redactor: Redactor(), minConfidence: 0.3)
        XCTAssertTrue(b2.contains { $0.rect == value.bbox }, "\(b2)")
    }

    /// Fuzz on 5b02c29: a box two rows tall sits between the key and a banded alternate that
    /// reads the value. The text output joins the row without it and hides the value; mask reads
    /// the alternate's own line too (`rowPages`) and paints the page box under the alternate.
    func testATallBoxBetweenKeyAndAlternateStillPaintsTheValue() {
        let lines = [L("612", 40, 27, y: 139), L("export API_KEY=", 92, 135, y: 141),
                     OCRLine(text: "12345678" + "901", bbox: CGRect(x: 242, y: 128, width: 99, height: 36), confidence: 1),
                     L("bob:" + Self.password, 358, 126, y: 138), L("=", 504, 9, y: 142)]
        let alt = L(Self.password, 356, 126, y: 137, c: 0.9)
        let rendered = Layout.render(lines)
        XCTAssertTrue(RowRedaction.redact(rendered, alternates: [alt], with: Redactor()).text.contains("bob:[SECRET]"))
        let b = Masker.boxes(layout: rendered, plain: [lines] + RowRedaction.rowPages(of: alt, in: lines),
                             textOutput: rendered, redactor: Redactor(), minConfidence: 0.3)
        let paint = b.map { Masker.painted($0.rect, width: 4000, height: 4000) }
        XCTAssertTrue(Masker.coveredByPaint(lines[3].bbox, painted: paint), "\(b)")
    }

    /// Fuzz on the rowPages fix: the text output joins the alternate with the slots `besideBoxes`
    /// picks in laid-out order, which can skip a box between; mask reads that join too.
    func testTheTextOutputsBesideJoinIsPaintedToo() {
        func T(_ t: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, c: Float = 1) -> OCRLine {
            OCRLine(text: t, bbox: CGRect(x: x, y: y, width: w, height: h), confidence: c)
        }
        let lines = [T("Name", 40, 90, 36, 36), T("12345678" + "901", 92, 99, 99, 16), T("~", 40, 141, 9, 16),
                     T("Authorization:", 53, 138, 126, 16), T("abcdef" + "123456", 193, 140, 108, 16),
                     T("pass" + "word", 324, 128, 72, 36), T("next line", 412, 131, 81, 36)]
        let alt = T(Self.password, 412, 132, 81, 36, c: 0.9)
        let rendered = Layout.render(lines)
        XCTAssertTrue(RowRedaction.redact(rendered, alternates: [alt], with: Redactor()).text.contains("[SECRET]"))
        let b = Masker.boxes(layout: rendered, plain: [lines] + RowRedaction.rowPages(of: alt, in: lines),
                             textOutput: rendered, redactor: Redactor(), minConfidence: 0.3)
        let paint = b.map { Masker.painted($0.rect, width: 4000, height: 4000) }
        XCTAssertTrue(Masker.coveredByPaint(lines[6].bbox, painted: paint), "\(b)")
    }
}
