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

    // MARK: - CHE-816: a key and its value read as two boxes on one row, across bands

    /// Swift: a 16 px box in full-image pixels.
    func box(_ text: String, x: CGFloat, y: CGFloat, w: CGFloat) -> OCRLine {
        OCRLine(text: text, bbox: CGRect(x: x, y: y, width: w, height: 16), confidence: 1)
    }

    /// The banded text path from merge to redacted text, as `Pipeline.readImage` runs it: merge
    /// (no whole-pass lines, as on a capture whose small text only the bands read), layout, then
    /// the row and alternates passes.
    func bandedText(_ bands: [[OCRLine]]) throws -> (text: String, report: RedactionReport) {
        let tops = Bands.plan(height: 3 * Bands.height)
        XCTAssertEqual(Array(tops.prefix(2)), [0, 320], "fixture: band tops")
        let merged = Bands.merge(whole: [], bands: zip(tops, bands).map { ($0, $1) }, imageHeight: 3 * Bands.height)
        let redaction = Pipeline.Redaction.redact(try Pipeline.redactor(rules: nil, warn: { _ in }))
        return Pipeline.redactRows(Layout.render(merged.lines), alternates: merged.alternates, with: redaction)
    }

    static let value = "Zq7mW2" + "xK9pLt"

    /// The CHE-479 card layout. Band 0 reads `export API_KEY=` and the value as two boxes; band 1
    /// reads `export` and `API_KEY=<value>`. Which band's reading reaches the page depends on the
    /// tops, and before CHE-816 the first pair printed `export | <value>`: the key was only in an
    /// alternate. CHE-816 reads the alternate with the page boxes beside it, so each pair hides
    /// the value once. CHE-479 decides the row once, so the key prints once too: band 0's reading
    /// whole unless both of band 1's readings beat it (the third pair).
    func testCardLayoutCrossBand() throws {
        let keyed = box("export API_KEY=", x: 40, y: 408, w: 220), value = box(Self.value, x: 270, y: 408, w: 120)
        let cases: [(CGFloat, CGFloat, [String])] = [
            (409, 407, ["export API_KEY=", "[SECRET]"]),
            (407, 409, ["export API_KEY=", "[SECRET]"]),
            (410, 409, ["export", "API_KEY=[SECRET]"]),
        ]
        for (ey, jy, want) in cases {
            let export = box("export", x: 40, y: ey, w: 120), joined = box("API_KEY=" + Self.value, x: 170, y: jy, w: 220)
            let out = try bandedText([[keyed, value], [export, joined]])
            XCTAssertEqual(out.text.split(separator: "\n").map(String.init), want, "export y \(ey), joined y \(jy)")
            XCTAssertEqual(out.report.counts, ["SECRET": 1], "export y \(ey), joined y \(jy)")
            XCTAssertFalse(out.text.contains(Self.value))
        }
    }

    /// A row two bands split at different words, where the winning band cuts the key
    /// (`passwor` | `d: <value> user: bob`) and the losing band reads `password:` | `<value> ...`
    /// (fuzz of the stacked text path). The losing row, joined as one alternate, hides the value.
    func testALosingRowReadWholeHidesAValueTheWinnerCutTheKeyOff() throws {
        let pw = "hunter" + "2xyz"
        let out = try bandedText([[box("passwor", x: 38, y: 407, w: 57), box("d: \(pw) user: bob", x: 94, y: 409, w: 186)],
                                  [box("password:", x: 38, y: 407, w: 75), box("\(pw) user: bob", x: 119, y: 409, w: 161)]])
        XCTAssertFalse(out.text.contains("2xyz"), out.text)
        XCTAssertEqual(out.report.counts, ["SECRET": 1], out.text)
    }

    /// Fable re-review of CHE-479: the same row where band 1 reads the value taller than its key
    /// (y 400 to 431 beside y 407 to 422), so its two pieces are not on each other's rows and
    /// cannot join into one alternate. The row is then not decided once: each piece is decided
    /// against the line it half-overlaps, as on main, and the value stays hidden.
    func testALosingRowWhosePiecesAreNotOnOneRowIsNotDecidedOnce() throws {
        let pw = "hunter" + "2xyz"
        let tall = OCRLine(text: "\(pw) user: bob", bbox: CGRect(x: 119, y: 400, width: 161, height: 31), confidence: 1)
        let out = try bandedText([[box("passwor", x: 38, y: 407, w: 57), box("d: \(pw) user: bob", x: 94, y: 409, w: 186)],
                                  [OCRLine(text: "password:", bbox: CGRect(x: 38, y: 407, width: 75, height: 15), confidence: 1), tall]])
        XCTAssertFalse(out.text.contains("2xyz"), out.text)
    }

    /// PR #294 bot review: when the CHE-133 guard flips to main's page, that page gets the
    /// alternates pass too. Main reads `export` and the value apart (the key only in an
    /// alternate), and a main-only hit elsewhere forces the flip; the value must stay hidden.
    func testGuardFlipKeepsAlternatesHiding() throws {
        let keyed = box("export API_KEY=", x: 40, y: 408, w: 220), value = box(Self.value, x: 270, y: 408, w: 120)
        let export = box("export", x: 40, y: 409, w: 120), joined = box("API_KEY=" + Self.value, x: 170, y: 407, w: 220)
        let tops = Bands.plan(height: 3 * Bands.height)
        let merged = Bands.merge(whole: [], bands: zip(tops, [[keyed, value], [export, joined]]).map { ($0, $1) },
                                 imageHeight: 3 * Bands.height)
        let redaction = Pipeline.Redaction.redact(try Pipeline.redactor(rules: nil, warn: { _ in }))
        let banded = Layout.render(merged.lines)
        let bandedOut = Pipeline.redactRows(banded, alternates: merged.alternates, with: redaction)
        let main = Layout.render([box("export", x: 40, y: 408, w: 120), value,
                                  box("password: hunter2hunter2", x: 40, y: 700, w: 300)])
        let flip = try XCTUnwrap(Pipeline.guardFlip(main: main, alternates: merged.alternates, banded: banded,
                                                    bandedRedacted: bandedOut.text, redaction: redaction),
                                 "fixture: the main-only hit forces the guard to emit main's page")
        XCTAssertFalse(flip.text.contains(Self.value), flip.text)
        // Without the alternates, main's page alone prints the value: the case this pins.
        XCTAssertTrue(Pipeline.redactRows(main, with: redaction).text.contains(Self.value))
    }

    /// Band 0's own reading alone: the row pass joins the two boxes.
    func testBandZeroOwnReading() throws {
        let out = try bandedText([[box("export API_KEY=", x: 40, y: 408, w: 220), box(Self.value, x: 270, y: 408, w: 120)], []])
        XCTAssertEqual(out.text, "export API_KEY=\n[SECRET]")
        XCTAssertEqual(out.report.counts, ["SECRET": 1])
    }

    /// Band 0 reads the row as three pieces, band 1 whole; the whole reading is on the page and
    /// already redacted. The pieces, read as alternates, add nothing and count nothing.
    func testAlternateOverRedactedPieces() throws {
        let pw = "hunter" + "2xyz"
        let out = try bandedText([[box("user: bob", x: 40, y: 408, w: 90), box("password:", x: 140, y: 408, w: 90),
                                   box(pw, x: 240, y: 408, w: 100)],
                                  [box("user: bob password: " + pw, x: 40, y: 409, w: 300)]])
        XCTAssertEqual(out.text, "user: bob password: [SECRET]")
        XCTAssertEqual(out.report.counts, ["SECRET": 1])
    }

    /// `.raw` leaves the laid-out text as read, alternates or not.
    func testRawRowsAreVerbatim() throws {
        let lines = Layout.render([box("password:", x: 40, y: 100, w: 100), box("hunter" + "2xyz", x: 150, y: 100, w: 120)])
        let out = Pipeline.redactRows(lines, alternates: [box("x", x: 0, y: 100, w: 10)], with: .raw)
        XCTAssertEqual(out.text, Layout.text(lines))
        XCTAssertEqual(out.report, RedactionReport())
    }

    // MARK: - CHE-816: the alternates pass leaves innocent neighbours alone (Fable F3)

    /// The banded text path with whole-pass lines too, and main's text for the same page lines
    /// (the page pass alone, no alternates).
    func bandedText(whole: [OCRLine], _ bands: [[OCRLine]]) -> (text: String, report: RedactionReport, main: (text: String, report: RedactionReport)) {
        let tops = Bands.plan(height: 3 * Bands.height)
        let merged = Bands.merge(whole: whole, bands: zip(tops, bands).map { ($0, $1) }, imageHeight: 3 * Bands.height)
        let out = Pipeline.redactRows(Layout.render(merged.lines), alternates: merged.alternates, with: .redact(Redactor()))
        return (out.text, out.report, Redactor().redact(Layout.text(Layout.render(merged.lines))))
    }

    /// The whole pass reads two boxes; a band reads the row as one box with `Narne`. The email
    /// is the alternate's only hit and sits over the second box, so the first box prints as read.
    func testAlternateHitLeavesOtherCell() {
        let o = bandedText(whole: [box("Name: Bob Smith", x: 40, y: 408, w: 150), box("email: alice@example.com", x: 200, y: 408, w: 240)],
                           [[box("Narne: Bob Smith email: alice@example.com", x: 40, y: 408, w: 400)], []])
        XCTAssertEqual(o.text, o.main.text)
        XCTAssertEqual(o.report, o.main.report)
    }

    /// Three cells and a band's one-box reading with a misread `1l82`: the card is the hit, and
    /// `Order 1182` and `Ship to Queens` are left as read.
    func testAlternateHitLeavesMisreadCell() {
        let o = bandedText(whole: [box("Order 1182", x: 40, y: 408, w: 100), box("Ship to Queens", x: 160, y: 408, w: 130),
                                   box("card 4111 1111 1111 1111", x: 320, y: 408, w: 240)],
                           [[box("Order 1l82 Ship to Queens card 4111 1111 1111 1111", x: 40, y: 408, w: 520)], []])
        XCTAssertEqual(o.text, o.main.text)
        XCTAssertEqual(o.report, o.main.report)
    }

    /// An alternate two rows tall with a hit at its end lies over two rows of prose that hold
    /// nothing of the hit: neither row is its own row, and both print as read.
    func testTallAlternateLeavesProseRows() {
        let tok = "Qw8rT5" + "yU3iOp"
        let o = bandedText(whole: [box("Hello world this is a row", x: 40, y: 400, w: 300), box("another row of prose", x: 40, y: 418, w: 300)],
                           [[OCRLine(text: "He11o world this is a row token: " + tok, bbox: CGRect(x: 40, y: 400, width: 300, height: 34), confidence: 1)], []])
        XCTAssertEqual(o.text, o.main.text)
        XCTAssertEqual(o.report, o.main.report)
    }

    // MARK: - CHE-933, CHE-934: the shown page is the redacted page, reordered

    /// A header across two side-by-side columns of labels and values, `password:` and its value
    /// on the second row. Redaction reads main's order, where the header merges the columns and
    /// each label sits next to its value, so the value is caught. Only then does `shownPage` show
    /// the labels column before the values column: the value stays hidden, every line is shown
    /// once, and the text is the shown lines' own text.
    func testShownPageIsTheRedactedPageReordered() throws {
        let value = "hunter" + "2xyz"
        let header = box("Account settings for this device", x: 0, y: 0, w: 400)
        let labels = ["user:", "password:", "host:"].enumerated().map { box($1, x: 40, y: 40 + CGFloat($0) * 20, w: 100) }
        let values = ["alice", value, "db1"].enumerated().map { box($1, x: 180, y: 40 + CGFloat($0) * 20, w: 120) }
        let rendered = Layout.render([header] + labels + values)
        let redaction = Pipeline.Redaction.redact(try Pipeline.redactor(rules: nil, warn: { _ in }))
        let text = Pipeline.redactRowsReadings(rendered, with: redaction).crossed.text
        XCTAssertFalse(text.contains(value), "precondition: main's order redacts the value: \(text)")
        let lines = Pipeline.redactLines(rendered, matching: text, with: redaction)
        let page = Pipeline.shownPage(lines, text: text, redaction: redaction)
        XCTAssertFalse(page.text.contains(value), page.text)
        XCTAssertEqual(page.text, Layout.text(page.lines))
        XCTAssertEqual(page.lines.map(\.text).sorted(), lines.map(\.text).sorted(), "a line was lost or repeated")
        XCTAssertEqual(page.lines.map(\.text).prefix(4), [header.text, "user:", "password:", "host:"],
                       "the labels column was not shown before the values column")
    }

    /// Lines that do not rebuild the redacted text (a withheld page) keep main's page unchanged.
    func testShownPageKeepsMainsPageWhenWithheld() {
        let rendered = Layout.render([box("a", x: 0, y: 0, w: 50), box("b", x: 0, y: 20, w: 50)])
        let page = Pipeline.shownPage(rendered, text: "[withheld]", redaction: .raw)
        XCTAssertEqual(page.text, "[withheld]")
        XCTAssertEqual(page.lines, rendered)
    }

    /// A rule that spans a line break and matches only in the shown order (its cue and value are
    /// adjacent there, not in main's order) keeps main's page (PR #384 bot review).
    func testShownPageKeepsMainsPageWhenTheReorderMakesANewMatch() {
        let value = "k3y" + "V4lue"
        let header = box("Account settings for this device", x: 0, y: 0, w: 400)
        let left = ["API key:", value, "note"].enumerated().map { box($1, x: 40, y: 40 + CGFloat($0) * 20, w: 100) }
        let right = ["alpha", "beta", "gamma"].enumerated().map { box($1, x: 180, y: 40 + CGFloat($0) * 20, w: 120) }
        let rendered = Layout.render([header] + left + right)
        let redaction = Pipeline.Redaction.redact(Redactor(rules: [Rule(name: "APIKEY", pattern: #"API key:\n[0-9A-Za-z]{8}"#, options: [])]))
        let text = Pipeline.redact(Layout.text(rendered), with: redaction).text
        XCTAssertEqual(text, Layout.text(rendered), "precondition: main's order does not match the rule")
        XCTAssertTrue(Layout.text(Layout.shown(rendered)).contains("API key:\n" + value),
                      "precondition: the shown order puts the cue above its value")
        let page = Pipeline.shownPage(rendered, text: text, redaction: redaction)
        XCTAssertEqual(page.text, text)
        XCTAssertEqual(page.lines, rendered)
    }
}
