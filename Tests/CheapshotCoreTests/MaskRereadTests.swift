// Swift. The mask's re-read path: CHE-150 (`flag` hands back line indexes through `flagged`, so no
// caller decodes a line from a rect) and CHE-152 (a re-read round that ends on a reading other
// than the masked copy's text output). The CHE-152 tests run `Masker.mask` with a scripted OCR
// that answers by pixel: a line is gone from a re-read once the pixel at its box centre is black.
import XCTest
import CoreGraphics
@testable import CheapshotCore
@testable import CheapshotPortable

final class MaskRereadTests: XCTestCase {
    private func redactor(_ rules: [[String: Any]]) throws -> Redactor {
        Redactor(customRules: try RuleFile.parse(try JSONSerialization.data(withJSONObject: rules)))
    }

    // MARK: - CHE-150

    /// `flag` is `flagged` with each entry given its own line's box, whatever the boxes are:
    /// duplicate, zero-size or all the same. `flagged` names each line at most once, in rising
    /// order. Before CHE-150 a caller with no real boxes put the line index in a fake rect and
    /// read it back from the returned box, which only held while `flag` never changed a rect.
    func testFlagIsFlaggedMappedToEachLinesOwnBox() throws {
        let words = ["alpha", "bravo", "charlie", "x", "", " ", "```", MaskDifferentialTests.password,
                     MaskDifferentialTests.mail, "header", "zz123", "clean"]
        let rules: [Redactor] = [Redactor(),
                                 try redactor([["name": "SPAN", "pattern": #"alpha\nbravo\ncharlie"#]]),
                                 try redactor([["name": "SPAN", "pattern": #"alpha\n[^\n]*\ncharlie"#]]),
                                 try redactor([["name": "FENCE", "pattern": "(?m)^```$"]])]
        let same = CGRect(x: 5, y: 5, width: 40, height: 16)
        var g = MaskDifferentialTests.LCG(s: 150)
        var checked = 0, withEntries = 0
        for _ in 0..<2000 {
            let n = 1 + g.below(8)
            let lines: [(text: String, bbox: CGRect, confidence: Float)] = (0..<n).map { k in
                // Boxes: all the same, zero, a duplicate of the line before, or the line's own.
                let box: CGRect
                switch g.below(4) {
                case 0: box = same
                case 1: box = .zero
                case 2: box = CGRect(x: 0, y: CGFloat(max(0, k - 1) * 20), width: 30, height: 16)
                default: box = CGRect(x: 0, y: CGFloat(k * 20), width: 30, height: 16)
                }
                return (g.pick(words), box, g.pick([Float(0.1), 0.5, 0.95]))
            }
            let r = g.pick(rules)
            let entries = Masker.flagged(lines.map { ($0.text, $0.confidence) }, redactor: r, minConfidence: 0.3)
            let indexes = entries.map(\.index)
            XCTAssertEqual(indexes, Array(Set(indexes)).sorted(), "at most one entry per line, rising: \(lines.map(\.text))")
            XCTAssertTrue(indexes.allSatisfy(lines.indices.contains))
            let flag = Masker.flag(lines, redactor: r, minConfidence: 0.3)
            XCTAssertEqual(flag, entries.map { MaskBox(rect: lines[$0.index].bbox, reason: $0.reason) }, "\(lines.map(\.text))")
            checked += 1
            if !entries.isEmpty { withEntries += 1 }
        }
        XCTAssertGreaterThan(withEntries, 500, "the pages must exercise flag: \(withEntries) of \(checked)")
    }

    // MARK: - CHE-152 fixtures

    private static let floor: Float = 0.3

    private func prose(_ text: String, row: Int, x: CGFloat = 10, pitch: CGFloat = 30, dy: CGFloat = 0,
                       confidence: Float = 0.95, width: CGFloat? = nil) -> OCRLine {
        OCRLine(text: text, bbox: CGRect(x: x, y: 10 + CGFloat(row) * pitch + dy, width: width ?? max(7, CGFloat(text.count) * 7.5), height: 16),
                confidence: confidence, cellWidth: 7, cellVariation: 0.2)
    }

    private func mono(_ text: String, row: Int, pitch: CGFloat = 30) -> OCRLine {
        OCRLine(text: text, bbox: CGRect(x: 10, y: 10 + CGFloat(row) * pitch, width: max(8, CGFloat(text.count) * 8), height: 16),
                confidence: 0.95, cellWidth: 8, cellVariation: 0.01)
    }

    /// The rule of the fixtures: it consumes the ``` line between `alpha` and the run that starts
    /// with `charlie1`, so it matches only on a page where that fence sits right after `alpha`.
    private func spanRule() throws -> Redactor { try redactor([["name": "SPAN", "pattern": #"alpha\n[^\n]*\ncharlie"#]]) }

    /// One column (the planner's probe, adapted). Round 0 matches neither with nor without fence
    /// lines: the two builtin-redacted prose lines sit between `alpha` and the run. Once they and
    /// the long monospace email line are painted, the masked copy's text output reads
    /// `alpha`, ```, `charlie1`, which the rule redacts. `phantom`: once the email line is
    /// painted, the confidence-0 passes also read a wide, non-voting line at confidence 0.1
    /// inside its box, which breaks the run there, so no fence follows `alpha`.
    private func oneColumn(phantom: Bool) -> MaskDifferentialTests.Script {
        let email = OCRLine(text: MaskDifferentialTests.mail + " and a long tail of words here",
                            bbox: CGRect(x: 10, y: 130, width: 54 * 8, height: 16), confidence: 0.95, cellWidth: 8, cellVariation: 0.01)
        let lines = [prose("alpha", row: 0), prose(MaskDifferentialTests.password, row: 1),
                     prose(MaskDifferentialTests.assemble("token: hunter3" + MaskDifferentialTests.m + "secret8x"), row: 2),
                     mono("charlie1", row: 3), email, mono("delta444", row: 5), mono("echo3333", row: 6), mono("foxtrot5", row: 7)]
        var script = MaskDifferentialTests.Script(lines: lines)
        if phantom {
            script.phantom = OCRLine(text: "zz zzz zz", bbox: email.bbox.insetBy(dx: 2, dy: 2), confidence: 0.1, cellWidth: 9, cellVariation: 0.5)
            script.phantomHome = email.bbox
        }
        return script
    }

    /// Two panes (the card's "faint gutter glyph"). A wide email line across the top joins the
    /// panes into one column on the original, so round 0 reads row by row: two right-pane lines
    /// sit between `alpha` and `charlie1` and nothing matches. Once that line is painted the
    /// panes split, and the masked copy's text output reads the left pane down: `alpha`, ```,
    /// `charlie1`. `phantom`: once the email line is painted, the confidence-0 passes also read a
    /// faint glyph in the gutter, inside its box, that joins the panes again.
    private func twoPanes(phantom: Bool) -> MaskDifferentialTests.Script {
        let wide = prose(MaskDifferentialTests.mail + " across both panes", row: 0, pitch: 60, width: 600)
        var lines = [wide, prose("alpha", row: 1, pitch: 60), mono("charlie1", row: 2, pitch: 60), mono("delta444", row: 3, pitch: 60),
                     mono("echo3333", row: 4, pitch: 60), mono("foxtrot5", row: 5, pitch: 60)]
        // The right pane: two lines under each left row, so they fall between left rows when
        // the panes are read as one column.
        for (k, word) in ["right one", "right two", "right three", "right four", "right five", "right six"].enumerated() {
            lines.append(prose(word, row: 1 + k / 2, x: 400, pitch: 60, dy: 20 + CGFloat(k % 2) * 20))
        }
        var script = MaskDifferentialTests.Script(lines: lines)
        if phantom {
            script.phantom = OCRLine(text: "~", bbox: CGRect(x: 60, y: wide.bbox.minY + 2, width: 360, height: 12),
                                     confidence: 0.1, cellWidth: 9, cellVariation: 0.5)
            script.phantomHome = wide.bbox
        }
        return script
    }

    /// The oracle, as MaskFenceLayoutTests.leaks (:232-252) builds it, on the masked copy itself:
    /// the masked copy's own text output (its lines at the floor, rendered by the real `Layout`,
    /// redacted by the real redactor). Every line it shows must come through the redaction whole
    /// and in order; the ones that do not are returned.
    private func leaks(_ script: MaskDifferentialTests.Script, _ masked: CGImage, _ r: Redactor) -> [String] {
        let shown = Layout.render(script.visible(masked, phantoms: false).filter { $0.confidence >= Self.floor })
        let after = r.redact(Layout.text(shown)).text.utf8.split(separator: 0x0A, omittingEmptySubsequences: false).map { Array($0) }
        var j = 0
        var bad: [String] = []
        for part in Layout.textParts(shown) where part.line != nil {
            let want = Array(part.text.utf8)
            var k = j
            while k < after.count, after[k] != want { k += 1 }
            if k == after.count { bad.append(part.text) } else { j = k + 1 }
        }
        return bad
    }

    private func run(_ script: MaskDifferentialTests.Script, _ r: Redactor) throws -> (result: MaskResult, showing: [String], leaks: [String]) {
        let image = MaskDifferentialTests.canvas(for: script.lines)
        let result = try Masker.mask(image, redactor: r, minConfidence: Self.floor, ocr: script.ocr)
        return (result, script.visible(result.image, phantoms: false).map(\.text), leaks(script, result.image, r))
    }

    // MARK: - CHE-152 red: a phantom inside paint must not end the loop

    func testAnUnderFloorLineInsidePaintDoesNotEndTheLoop() throws {
        let (result, showing, bad) = try run(oneColumn(phantom: true), try spanRule())
        XCTAssertFalse(showing.contains("alpha"), "rounds \(result.rounds), showing \(showing)")
        XCTAssertFalse(showing.contains("charlie1"), "rounds \(result.rounds), showing \(showing)")
        XCTAssertEqual(bad, [], "the masked copy's own text output redacts lines it still shows")
    }

    func testAFaintGutterGlyphInsidePaintDoesNotEndTheLoop() throws {
        let (result, showing, bad) = try run(twoPanes(phantom: true), try spanRule())
        XCTAssertFalse(showing.contains("alpha"), "rounds \(result.rounds), showing \(showing)")
        XCTAssertFalse(showing.contains("charlie1"), "rounds \(result.rounds), showing \(showing)")
        XCTAssertEqual(bad, [], "the masked copy's own text output redacts lines it still shows")
    }

    // MARK: - CHE-152 pins, green on main and after

    /// With no line under the floor, the confidence-0 layout pass of a re-read is the masked
    /// copy's text output page, so the loop itself paints the hit in round 1 and ends in round 2.
    func testAReReadWithNoUnderFloorLineReadsTheTextOutputPage() throws {
        for script in [oneColumn(phantom: false), twoPanes(phantom: false)] {
            let (result, showing, bad) = try run(script, try spanRule())
            XCTAssertEqual(result.rounds, 2, "showing \(showing)")
            XCTAssertFalse(showing.contains("alpha"), "showing \(showing)")
            XCTAssertFalse(showing.contains("charlie1"), "showing \(showing)")
            XCTAssertEqual(bad, [])
        }
    }

    /// The floor read costs nothing unless a round would end with a line under the floor in one
    /// of its passes: never on the pages above without a phantom, and once per such round with
    /// one (round 1, which then paints the hit, and round 2, which ends).
    func testNoFloorReadWithoutAnUnderFloorLine() throws {
        // A faint line on the original is painted in round 0, so the re-reads never see it.
        let faint = MaskDifferentialTests.Script(lines: [
            prose("alpha", row: 0), prose(MaskDifferentialTests.password, row: 1), prose(MaskDifferentialTests.mail, row: 2),
            mono("charlie1", row: 3), prose("zz wide faint line that runs far to the right of the block", row: 4, confidence: 0.1, width: 700),
            mono("delta444", row: 5), mono("echo3333", row: 6)])
        for script in [oneColumn(phantom: false), twoPanes(phantom: false), faint] {
            _ = try run(script, try spanRule())
            XCTAssertEqual(script.floorReads.n, 0, "\(script.lines.map(\.text))")
        }
        for script in [oneColumn(phantom: true), twoPanes(phantom: true)] {
            let (result, _, _) = try run(script, try spanRule())
            XCTAssertEqual(result.rounds, 2)
            XCTAssertEqual(script.floorReads.n, 2, "one floor read in each round that found nothing fresh with a phantom")
        }
    }

    // MARK: - CHE-64: an all-empty re-read proves nothing

    /// `script`'s OCR counted (and blanked) through `calls`, run through the live `mask`.
    private func runCounted(_ script: MaskDifferentialTests.Script, _ r: Redactor,
                            _ calls: MaskDifferentialTests.Calls) throws -> (result: MaskResult, showing: [String], leaks: [String]) {
        let image = MaskDifferentialTests.canvas(for: script.lines)
        let result = try Masker.mask(image, redactor: r, minConfidence: Self.floor,
                                     ocr: MaskDifferentialTests.counted(script.ocr, calls))
        return (result, script.visible(result.image, phantoms: false).map(\.text), leaks(script, result.image, r))
    }

    private func assertUnconfirmed(_ message: String, _ body: () throws -> Any, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try body(), file: file, line: line) { error in
            guard let f = error as? Masker.Failure else { return XCTFail("not a Masker.Failure: \(error)", file: file, line: line) }
            XCTAssertEqual(f.kind, .unconfirmed, file: file, line: line)
            XCTAssertEqual(f.message, message, file: file, line: line)
        }
    }

    /// Every re-read comes back empty while lines the first read saw sit outside paint: the round
    /// is re-run once, still empty, so `mask` throws. On main the empty round returned the copy
    /// with `alpha` and `charlie1` showing. Pins the bound: exactly one extra pass set (layout
    /// 3, plain 6 against main's 2 and 4), the checked read once, no floor read.
    func testAnAllEmptyReReadWithTextOutsidePaintIsReRunOnceThenRefused() throws {
        let calls = MaskDifferentialTests.Calls()
        calls.blankFrom = 1
        assertUnconfirmed(Masker.blankRereadRefusal) { try self.runCounted(self.oneColumn(phantom: false), try self.spanRule(), calls) }
        XCTAssertEqual(calls.checked, 1)
        XCTAssertEqual(calls.layout, 3, "the first read, the empty round, one re-run")
        XCTAssertEqual(calls.plain, 6)
        XCTAssertEqual(calls.floor, 0)
    }

    /// One empty re-read, then Vision answers again: the re-run's passes carry the round on, so
    /// the hit is painted and the loop ends a round later with nothing left showing. Main, on
    /// the same script, returns in round 1 with the hit still showing.
    func testOneEmptyReReadIsReRunAndTheRoundGoesOn() throws {
        let script = oneColumn(phantom: false)
        let calls = MaskDifferentialTests.Calls()
        calls.blank = [1]
        let (result, showing, bad) = try runCounted(script, try spanRule(), calls)
        XCTAssertEqual(result.rounds, 2, "showing \(showing)")
        XCTAssertFalse(showing.contains("alpha"), "showing \(showing)")
        XCTAssertFalse(showing.contains("charlie1"), "showing \(showing)")
        XCTAssertEqual(bad, [])
        XCTAssertEqual(calls.checked, 1)
        XCTAssertEqual(calls.layout, 4, "the first read, the empty round, its re-run, round 2")

        let mainCalls = MaskDifferentialTests.Calls()
        mainCalls.blank = [1]
        let image = MaskDifferentialTests.canvas(for: script.lines)
        let main = try MaskerMainCE8487D.mask(image, redactor: try spanRule(), minConfidence: Self.floor,
                                              ocr: MaskDifferentialTests.counted(script.ocr, mainCalls))
        XCTAssertEqual(main.rounds, 1)
        XCTAssertTrue(script.visible(main.image, phantoms: false).map(\.text).contains("alpha"), "main took the empty round as an answer")
    }

    /// The re-run is once per `mask` call, not once per round: a second empty round later in the
    /// same call, with text still outside paint, throws without another re-run.
    func testTheReRunIsOncePerMaskCallNotPerRound() throws {
        let calls = MaskDifferentialTests.Calls()
        calls.blank = [1, 3]
        assertUnconfirmed(Masker.blankRereadRefusal) { try self.runCounted(self.oneColumn(phantom: false), try self.spanRule(), calls) }
        XCTAssertEqual(calls.checked, 1)
        XCTAssertEqual(calls.layout, 4, "the first read, round 1 and its one re-run, round 2 with no re-run")
        XCTAssertEqual(calls.plain, 8)
    }

    /// Every line the first read saw was painted, so an empty re-read is the answer: `mask`
    /// returns in round 1 with no re-run, as on main.
    func testAnEmptyReReadAfterEverythingWasPaintedReturns() throws {
        let script = MaskDifferentialTests.Script(lines: [prose(MaskDifferentialTests.password, row: 0),
                                                          prose(MaskDifferentialTests.mail, row: 1)])
        for blankFrom in [nil, 1] as [Int?] {
            let calls = MaskDifferentialTests.Calls()
            calls.blankFrom = blankFrom
            let (result, showing, bad) = try runCounted(script, Redactor(), calls)
            XCTAssertEqual(result.rounds, 1)
            XCTAssertEqual(result.boxes.count, 2)
            XCTAssertEqual(showing, []); XCTAssertEqual(bad, [])
            XCTAssertEqual(calls.checked, 1); XCTAssertEqual(calls.layout, 2, "no re-run"); XCTAssertEqual(calls.plain, 4)
        }
    }

    // MARK: - CHE-64: a blank first read proves nothing either (Neon N1-1)

    /// Every line above the floor is a secret, so the checked read's own lines paint all of them,
    /// and a faint line sits under the floor, where only the confidence-0 passes see it.
    private func secretsAndFaint() -> MaskDifferentialTests.Script {
        MaskDifferentialTests.Script(lines: [prose(MaskDifferentialTests.password, row: 0), prose(MaskDifferentialTests.mail, row: 1),
                                             prose("faint words under the floor", row: 2, confidence: 0.1)])
    }

    /// Every confidence-0 pass set comes back blank, the first one on the original included.
    /// The checked read saw two lines and nothing has been painted yet, so the blank first read
    /// proves nothing: it is re-run once, still blank, so `mask` throws before any paint. On main
    /// (and before this fix) the checked lines were painted, the blank re-read found them all
    /// covered, and the copy came back with the faint line showing, though no confidence-0 pass
    /// ever succeeded.
    func testABlankFirstReadWithCheckedTextIsReRunOnceThenRefused() throws {
        let script = secretsAndFaint()
        let calls = MaskDifferentialTests.Calls()
        calls.blankFrom = 0
        assertUnconfirmed(Masker.blankFirstReadRefusal) { try self.runCounted(script, Redactor(), calls) }
        XCTAssertEqual([calls.checked, calls.layout, calls.plain, calls.floor], [1, 2, 4, 0], "the first read and its one re-run")

        let mainCalls = MaskDifferentialTests.Calls()
        mainCalls.blankFrom = 0
        let image = MaskDifferentialTests.canvas(for: script.lines)
        let main = try MaskerMainCE8487D.mask(image, redactor: Redactor(), minConfidence: Self.floor,
                                              ocr: MaskDifferentialTests.counted(script.ocr, mainCalls))
        XCTAssertTrue(script.visible(main.image, phantoms: false).map(\.text).contains("faint words under the floor"),
                      "main returned a copy with the faint line showing")
    }

    /// Only the first pass set is blank: its re-run reads the original in full, so the faint line
    /// is painted in round 0 and the copy returns in round 1 with nothing showing.
    func testABlankFirstReadIsReRunAndTheFaintLineIsPainted() throws {
        let calls = MaskDifferentialTests.Calls()
        calls.blank = [0]
        let (result, showing, bad) = try runCounted(secretsAndFaint(), Redactor(), calls)
        XCTAssertEqual(result.rounds, 1)
        XCTAssertEqual(showing, []); XCTAssertEqual(bad, [])
        XCTAssertEqual(result.boxes.filter { $0.reason == .lowConfidence }.count, 1, "the faint line")
        XCTAssertEqual(calls.layout, 3, "the first read, its re-run, round 1")
    }

    /// The re-run budget is shared: a blank first read spends it, so a later blank re-read with
    /// text still outside paint throws without another re-run.
    func testABlankFirstReadSpendsTheOncePerCallReRun() throws {
        let calls = MaskDifferentialTests.Calls()
        calls.blank = [0, 2]
        assertUnconfirmed(Masker.blankRereadRefusal) { try self.runCounted(self.oneColumn(phantom: false), try self.spanRule(), calls) }
        XCTAssertEqual(calls.layout, 3, "the first read, its re-run, round 1 with no re-run")
    }

    // MARK: - rereadProvesNothing, pinned directly (Neon N1-2)

    /// The all-empty rule from CHE-64 holds at both call sites, unchanged by CHE-209.
    func testRereadProvesNothingPins() {
        let line = CGRect(x: 10, y: 10, width: 80, height: 16)
        let paint = line.insetBy(dx: -4, dy: -4)
        let someLayout = Layout.render([OCRLine(text: "x", bbox: line, confidence: 0.9)])
        let someLine = [OCRLine(text: "x", bbox: line, confidence: 0.9)]
        for site in [Masker.ReadSite.first, .reread] {
            func fires(_ layout: [RenderedLine], _ plain: [[OCRLine]], _ seen: [CGRect], _ painted: [CGRect]) -> Bool {
                Masker.rereadProvesNothing(layout: layout, plain: plain, seen: seen, painted: painted, site: site)
            }
            // Blank passes, a seen line outside every painted rect: proves nothing.
            XCTAssertTrue(fires([], [[], []], [line], []), "\(site)")
            XCTAssertTrue(fires([], [[], []], [line], [CGRect(x: 0, y: 0, width: 5, height: 5)]), "\(site)")
            // Blank passes, every seen line painted, or nothing seen: the blank read is an answer.
            XCTAssertFalse(fires([], [[], []], [line], [paint]), "\(site)")
            XCTAssertFalse(fires([], [[], []], [], []), "\(site)")
            // A zero-size or empty seen rect never trips it, painted rects or not.
            for degenerate in [CGRect.zero, CGRect(x: 30, y: 30, width: 0, height: 16), CGRect(x: 30, y: 30, width: 40, height: 0)] {
                XCTAssertFalse(fires([], [[], []], [degenerate], []), "\(site) \(degenerate)")
                XCTAssertFalse(fires([], [[], []], [degenerate], [paint]), "\(site) \(degenerate)")
            }
            XCTAssertTrue(fires([], [[], []], [.zero, line], []), "\(site)")
            // A line in any pass that lands on the one seen line: it proves something.
            XCTAssertFalse(fires(someLayout, [[], []], [line], []), "\(site)")
            XCTAssertFalse(fires([], [[], someLine], [line], []), "\(site)")
            XCTAssertFalse(fires([], [someLine, []], [line], []), "\(site)")
        }
    }

    // MARK: - CHE-220: a seen box that pokes past the image edge

    /// Vision can hand back a box that starts a few pixels outside the image (the 240 px
    /// headline on the 1440 px tall pages read x = -2.66). Its paint is clipped to the image, so
    /// the part outside has no pixels and cannot still show: clipped to `bounds`, the line is
    /// painted, and a blank read is an answer. Inside the image nothing changes: a box that
    /// sticks out of its paint there is still unpainted, and a blank read still proves nothing.
    func testASeenBoxPastTheImageEdgeIsClippedBeforeTheCoverageTest() {
        let bounds = CGRect(x: 0, y: 0, width: 200, height: 100)
        let pastLeft = CGRect(x: -2.66, y: 10, width: 120, height: 40)
        let paint = Masker.painted(pastLeft, width: Int(bounds.width), height: Int(bounds.height))
        XCTAssertEqual(paint.minX, 0, "the paint is clipped to the image")
        XCTAssertFalse(Masker.covered(pastLeft, by: paint), "unclipped, the box is not covered: the CHE-220 refusal")
        for site in [Masker.ReadSite.first, .reread] {
            XCTAssertFalse(Masker.rereadProvesNothing(layout: [], plain: [[], []], seen: [pastLeft], painted: [paint],
                                                      site: site, bounds: bounds), "\(site)")
            // A box wholly outside the image, or only touching its edge, is not clipped away: it
            // can only come from a coordinate bug (a band offset, a normalized box), so it stays
            // unpainted and a blank read still proves nothing (fails closed, as before CHE-220).
            for outside in [CGRect(x: -50, y: 10, width: 40, height: 16), CGRect(x: -40, y: 10, width: 40, height: 16),
                            CGRect(x: 20, y: 140, width: 60, height: 16)] {
                XCTAssertTrue(Masker.rereadProvesNothing(layout: [], plain: [[], []], seen: [outside], painted: [],
                                                         site: site, bounds: bounds), "\(site) \(outside)")
                XCTAssertTrue(Masker.rereadProvesNothing(layout: [], plain: [[], []], seen: [pastLeft, outside], painted: [paint],
                                                         site: site, bounds: bounds), "\(site) \(outside) beside a clipped line")
            }
            // Inside the image the rule is unchanged: a line sticking out of its paint by a
            // pixel, or not painted at all, still makes a blank read prove nothing.
            let inside = CGRect(x: 20, y: 10, width: 120, height: 40)
            let short = CGRect(x: inside.minX, y: inside.minY, width: inside.width - 1.5, height: inside.height)
            XCTAssertTrue(Masker.rereadProvesNothing(layout: [], plain: [[], []], seen: [inside], painted: [short],
                                                     site: site, bounds: bounds), "\(site)")
            XCTAssertTrue(Masker.rereadProvesNothing(layout: [], plain: [[], []], seen: [pastLeft, inside], painted: [paint],
                                                     site: site, bounds: bounds), "\(site)")
            // The same box past the edge on the right and the bottom.
            let pastCorner = CGRect(x: 150, y: 70, width: 53, height: 33)
            let cornerPaint = Masker.painted(pastCorner, width: Int(bounds.width), height: Int(bounds.height))
            XCTAssertFalse(Masker.rereadProvesNothing(layout: [], plain: [[], []], seen: [pastCorner], painted: [cornerPaint],
                                                      site: site, bounds: bounds), "\(site)")
        }
    }

    /// CHE-353: a seen rect with a NaN or infinite coordinate or size is not clipped (a NaN x
    /// clipped to a full-width strip, which full-image paint then covered) and is never dropped
    /// as zero-size (NaN compares false): it stays unpainted, so a blank read proves nothing,
    /// even when the whole image is painted. Vision is not known to return one; like a box
    /// wholly outside the image it can only come from a bug, so it fails closed.
    func testANonFiniteSeenBoxStaysUnpainted() {
        let bounds = CGRect(x: 0, y: 0, width: 200, height: 100)
        let line = CGRect(x: 20, y: 10, width: 120, height: 16)
        let nonFinite = [CGRect(x: CGFloat.nan, y: 10, width: 120, height: 16), CGRect(x: 20, y: CGFloat.nan, width: 120, height: 16),
                         CGRect(x: 20, y: 10, width: CGFloat.nan, height: 16), CGRect(x: 20, y: 10, width: 120, height: CGFloat.nan),
                         CGRect(x: -CGFloat.infinity, y: 10, width: 120, height: 16), CGRect(x: 20, y: 10, width: CGFloat.infinity, height: 16),
                         // CoreGraphics calls these two null (isNull, == .null) though they have a size.
                         CGRect(x: CGFloat.infinity, y: 10, width: 120, height: 16), CGRect(x: 20, y: CGFloat.infinity, width: 120, height: 16),
                         // Finite sentinel fields; clipped, it was the whole image (Neon N1-1).
                         CGRect.infinite]
        for site in [Masker.ReadSite.first, .reread] {
            for r in nonFinite {
                XCTAssertTrue(Masker.rereadProvesNothing(layout: [], plain: [[], []], seen: [r], painted: [bounds],
                                                         site: site, bounds: bounds), "\(site) \(r)")
                // No image bounds: the same rule (Neon N1-4).
                XCTAssertTrue(Masker.rereadProvesNothing(layout: [], plain: [[], []], seen: [r], painted: [bounds],
                                                         site: site), "\(site) \(r) without bounds")
                XCTAssertTrue(Masker.rereadProvesNothing(layout: [], plain: [[], []], seen: [line, r], painted: [bounds],
                                                         site: site, bounds: bounds), "\(site) \(r) beside a painted line")
            }
            // A finite line under the same paint is still painted: the blank read is an answer.
            XCTAssertFalse(Masker.rereadProvesNothing(layout: [], plain: [[], []], seen: [line], painted: [bounds],
                                                      site: site, bounds: bounds), "\(site)")
            // The null rect is empty, and an empty seen rect never trips it (unchanged).
            XCTAssertFalse(Masker.rereadProvesNothing(layout: [], plain: [[], []], seen: [.null], painted: [],
                                                      site: site, bounds: bounds), "\(site)")
        }
        // At the re-read site a non-blank read counts each non-finite rect as one line not back:
        // alone, a read of a real line elsewhere brings none of one back; beside an unpainted
        // line the read brings back, it is one of two, and exactly half is trusted, as for any
        // dropped line. The first-read site keeps only the all-empty rule.
        let other = CGRect(x: 20, y: 60, width: 120, height: 16)
        let readOther = [[OCRLine(text: "x", bbox: other, confidence: 0.9)]]
        for r in nonFinite {
            XCTAssertTrue(Masker.rereadProvesNothing(layout: [], plain: readOther, seen: [r], painted: [], site: .reread,
                                                     bounds: bounds), "\(r)")
            XCTAssertFalse(Masker.rereadProvesNothing(layout: [], plain: readOther, seen: [other, r], painted: [], site: .reread,
                                                      bounds: bounds), "\(r) beside a line read back")
            XCTAssertFalse(Masker.rereadProvesNothing(layout: [], plain: readOther, seen: [r], painted: [], site: .first,
                                                      bounds: bounds), "\(r) at the first read")
            // A read box with the same bad geometry does not bring the unpainted line back (Neon N1-2).
            let readBad = [[OCRLine(text: "x", bbox: other, confidence: 0.9), OCRLine(text: "y", bbox: r, confidence: 0.9)]]
            XCTAssertTrue(Masker.rereadProvesNothing(layout: [], plain: readBad, seen: [CGRect(x: 20, y: 30, width: 120, height: 16)],
                                                     painted: [], site: .reread, bounds: bounds), "read box \(r)")
        }
    }

    /// End to end, with the scripted OCR: one email line whose box starts 3 px left of the
    /// image. Before CHE-220 the blank re-read of the masked copy was refused; now the copy
    /// comes back with the line painted.
    func testAPaintedLinePastTheLeftEdgeIsNotRefused() throws {
        let mail = OCRLine(text: MaskDifferentialTests.mail, bbox: CGRect(x: -3, y: 10, width: 200, height: 16),
                           confidence: 0.95, cellWidth: 7, cellVariation: 0.2)
        let script = MaskDifferentialTests.Script(lines: [mail])
        let (result, showing, bad) = try run(script, Redactor())
        XCTAssertEqual(showing, [], "the email line is painted")
        XCTAssertEqual(bad, [])
        XCTAssertEqual(result.boxes.map(\.reason), [.redacted])
    }

    // MARK: - CHE-351: the same clip in settle's `freshBoxes` and phase 2's `added` filter

    /// The email line 3 px left of the image, and once it is painted a faint read inside its
    /// paint that also starts left of the image (Vision reading the black bar). Clipped to the
    /// image, the faint box lies inside the paint, so it is not fresh: one box, one round.
    /// Before CHE-351 `freshBoxes` compared it unclipped, so every round painted it again (a
    /// duplicate box) until `maxRounds` ran out and `mask` refused.
    func testAFaintReadPastTheLeftEdgeInsidePaintIsNotFresh() throws {
        let mail = OCRLine(text: MaskDifferentialTests.mail, bbox: CGRect(x: -3, y: 10, width: 200, height: 16),
                           confidence: 0.95, cellWidth: 7, cellVariation: 0.2)
        var script = MaskDifferentialTests.Script(lines: [mail])
        script.phantom = OCRLine(text: "zz zzz zz", bbox: CGRect(x: -2, y: 12, width: 150, height: 12),
                                 confidence: 0.1, cellWidth: 9, cellVariation: 0.5)
        script.phantomHome = mail.bbox
        let (result, showing, bad) = try run(script, Redactor())
        XCTAssertEqual(showing, []); XCTAssertEqual(bad, [])
        XCTAssertEqual(result.boxes.map(\.reason), [.redacted], "no duplicate box for the faint read")
        XCTAssertEqual(result.rounds, 1, "no extra round")
    }

    /// The same email line on a page taller than one band, so `mask` runs phase 2. The banded
    /// passes read the line phase 1 already painted; clipped to the image, its box lies inside
    /// that paint, so phase 2 adds nothing. Before CHE-351 the `added` filter compared it
    /// unclipped and painted it a second time.
    func testPhaseTwoDoesNotAddALinePastTheLeftEdgeAgain() throws {
        let mail = OCRLine(text: MaskDifferentialTests.mail, bbox: CGRect(x: -3, y: 10, width: 200, height: 16),
                           confidence: 0.95, cellWidth: 7, cellVariation: 0.2)
        let script = MaskDifferentialTests.Script(lines: [mail, prose("plain words far down", row: 0, dy: CGFloat(Bands.height) + 40)])
        let image = MaskDifferentialTests.canvas(for: script.lines)
        XCTAssertFalse(Bands.plan(height: image.height).isEmpty, "the page must be banded to reach phase 2")
        let (result, showing, bad) = try run(script, Redactor())
        XCTAssertEqual(showing, ["plain words far down"]); XCTAssertEqual(bad, [])
        XCTAssertEqual(result.boxes.map(\.reason), [.redacted], "no duplicate box from phase 2")
        XCTAssertEqual(result.rounds, 2, "one round in each phase")
    }

    /// End to end through `mask`: once the email line is painted, every re-read sees a faint box
    /// wholly left of the image. Clipping keeps it as it is (no area inside), so it is never
    /// covered by paint, stays fresh every round, and `mask` refuses rather than return.
    func testAFaintReadWhollyPastTheLeftEdgeStillFailsClosed() throws {
        let mail = OCRLine(text: MaskDifferentialTests.mail, bbox: CGRect(x: -3, y: 10, width: 200, height: 16),
                           confidence: 0.95, cellWidth: 7, cellVariation: 0.2)
        var script = MaskDifferentialTests.Script(lines: [mail])
        script.phantom = OCRLine(text: "zz zzz zz", bbox: CGRect(x: -50, y: 12, width: 40, height: 12),
                                 confidence: 0.1, cellWidth: 9, cellVariation: 0.5)
        script.phantomHome = mail.bbox
        assertUnconfirmed("the masked copy still showed risky text after \(Masker.maxRounds) rounds; nothing was written") {
            try run(script, Redactor())
        }
    }

    /// CHE-353, second review: the same with a phantom whose box has a NaN height, on an image
    /// with no bands (phase 1 only). `covered`'s size guard passes NaN, so before the fix the box
    /// was dropped as painted and the copy was written; now it stays fresh and `mask` refuses.
    func testANonFiniteFreshBoxStillFailsClosed() throws {
        let mail = OCRLine(text: MaskDifferentialTests.mail, bbox: CGRect(x: 10, y: 10, width: 200, height: 16),
                           confidence: 0.95, cellWidth: 7, cellVariation: 0.2)
        for bad in [CGRect(x: 20, y: 40, width: 40, height: CGFloat.nan), CGRect(x: CGFloat.nan, y: 40, width: 40, height: 12)] {
            var script = MaskDifferentialTests.Script(lines: [mail])
            script.phantom = OCRLine(text: "zz zzz zz", bbox: bad, confidence: 0.1, cellWidth: 9, cellVariation: 0.5)
            script.phantomHome = mail.bbox
            // The box stays fresh and is painted; the next re-read cannot bring its line back, so
            // that read proves nothing and `mask` refuses (either refusal fails closed).
            XCTAssertThrowsError(try run(script, Redactor()), "\(bad)") { error in
                XCTAssertEqual((error as? Masker.Failure)?.kind, .unconfirmed, "\(bad): \(error)")
            }
        }
    }

    /// Clipped exactly as `rereadProvesNothing` clips (CHE-220): a fresh box with no area inside
    /// the image is kept as it is, so it reads as unpainted and is painted (fails closed).
    func testClippedToImageKeepsABoxWithNoAreaInside() {
        let bounds = CGRect(x: 0, y: 0, width: 200, height: 100)
        XCTAssertEqual(Masker.clipped(CGRect(x: -2.66, y: 10, width: 120, height: 40), to: bounds),
                       CGRect(x: 0, y: 10, width: 117.34, height: 40))
        for outside in [CGRect(x: -50, y: 10, width: 40, height: 16), CGRect(x: -40, y: 10, width: 40, height: 16),
                        CGRect(x: 20, y: 140, width: 60, height: 16)] {
            XCTAssertEqual(Masker.clipped(outside, to: bounds), outside)
        }
        let inside = CGRect(x: 20, y: 10, width: 120, height: 40)
        XCTAssertEqual(Masker.clipped(inside, to: bounds), inside)
        XCTAssertEqual(Masker.clipped(inside, to: .infinite), inside)
    }

    // MARK: - CHE-209: under half the distinct unpainted lines back, at the re-read site

    /// Four unpainted lines, one under the other, and reads that land on some of them.
    private let fourLines = (0..<4).map { CGRect(x: 10, y: 10 + CGFloat($0) * 30, width: 120, height: 16) }
    private func onLines(_ rects: [CGRect]) -> [OCRLine] {
        rects.map { OCRLine(text: "x", bbox: $0.insetBy(dx: 20, dy: 3).offsetBy(dx: 5, dy: 1), confidence: 0.9) }
    }
    private let speck = [OCRLine(text: ".", bbox: CGRect(x: 600, y: 600, width: 3, height: 3), confidence: 0.2)]

    /// A speck read: one stray box that lands on none of the four lines. Main took it as an
    /// answer, since it was not all empty; at the re-read site it now proves nothing.
    func testASpeckReReadProvesNothing() {
        XCTAssertTrue(Masker.rereadProvesNothing(layout: [], plain: [speck], seen: fourLines, painted: [], site: .reread))
        XCTAssertTrue(Masker.rereadProvesNothing(layout: Layout.render(speck), plain: [speck], seen: fourLines, painted: [], site: .reread))
    }

    /// One of four distinct lines back is under half: proves nothing. Two of four is exactly
    /// half: trusted. Three and four of four: trusted.
    func testUnderHalfOfTheDistinctLinesBackFiresAndHalfDoesNot() {
        for back in 0...4 {
            let read = onLines(Array(fourLines.prefix(back))) + speck
            let fires = Masker.rereadProvesNothing(layout: [], plain: [read], seen: fourLines, painted: [], site: .reread)
            XCTAssertEqual(fires, back < 2, "\(back) of 4 back")
            // The same read split across the layout pass and a plain pass counts the same.
            let split = Masker.rereadProvesNothing(layout: Layout.render(Array(read.prefix(1))), plain: [[], Array(read.dropFirst())],
                                                   seen: fourLines, painted: [], site: .reread)
            XCTAssertEqual(split, back < 2, "\(back) of 4 back, split across passes")
        }
        // The Retina measurement's shape: one of two distinct lines back, so exactly half: trusted.
        let two = Array(fourLines.prefix(2))
        XCTAssertFalse(Masker.rereadProvesNothing(layout: [], plain: [onLines([two[0]])], seen: two, painted: [], site: .reread))
        // One line seen and missed: none of one back, under half.
        XCTAssertTrue(Masker.rereadProvesNothing(layout: [], plain: [speck], seen: [two[0]], painted: [], site: .reread))
    }

    /// Painted lines and degenerate rects are not counted: two of four seen lines painted, and
    /// one of the two left back, is half.
    func testOnlyUnpaintedLinesAreCounted() {
        let painted = [fourLines[2], fourLines[3]].map { $0.insetBy(dx: -4, dy: -4) }
        XCTAssertFalse(Masker.rereadProvesNothing(layout: [], plain: [onLines([fourLines[0]])], seen: fourLines + [.zero],
                                                  painted: painted, site: .reread))
        XCTAssertTrue(Masker.rereadProvesNothing(layout: [], plain: [speck], seen: fourLines + [.zero], painted: painted, site: .reread))
    }

    /// `seen` gathers boxes from every pass and every round, so one line shows up many times,
    /// exactly or a pixel off. A line counts once however often it was seen, so duplicates
    /// cannot outvote the distinct lines either way.
    func testDuplicatesInSeenDoNotChangeTheAnswer() {
        let a = fourLines[0], b = fourLines[1]
        func nudged(_ r: CGRect) -> CGRect { CGRect(x: r.minX + 1, y: r.minY - 1, width: r.width - 1, height: r.height + 1) }
        // Two of four back (b, c), with the missed `a` seen five times, twice a pixel off.
        // Counted per entry it would be two of eight back and fire; per line it is half.
        let missedRepeated = fourLines + [a, a, nudged(a), a, nudged(a)]
        let twoBack = onLines([fourLines[1], fourLines[2]])
        XCTAssertFalse(Masker.rereadProvesNothing(layout: [], plain: [twoBack], seen: missedRepeated, painted: [], site: .reread))
        XCTAssertEqual(Masker.distinctLines(missedRepeated).count, 4)
        // One of four back (b), with `b` seen five times. Per entry it would be five of nine
        // back and pass; per line it is one of four and fires.
        let backRepeated = fourLines + [b, nudged(b), b, b, nudged(b)]
        XCTAssertTrue(Masker.rereadProvesNothing(layout: [], plain: [onLines([b])], seen: backRepeated, painted: [], site: .reread))
        XCTAssertEqual(Masker.distinctLines(backRepeated).count, 4)
        // A word box inside its line is that line (PR #121 review); two lines that share only
        // half their height or less are distinct.
        let word = CGRect(x: a.minX, y: a.minY, width: 30, height: a.height)
        XCTAssertEqual(Masker.distinctLines([a, word]).count, 1)
        XCTAssertEqual(Masker.distinctLines([word, a]).count, 1)
        XCTAssertEqual(Masker.distinctLines([a, a.offsetBy(dx: 0, dy: 8)]).count, 2)
        // Order of `seen` does not change the count for exact and one-pixel duplicates.
        XCTAssertEqual(Masker.distinctLines(missedRepeated.reversed()).count, 4)
    }

    /// PR #121 review: a neighbour's box that only grazes a line (ascenders and descenders make
    /// tightly set line boxes overlap by a few pixels) does not bring that line back. Top, secret
    /// and bottom overlap by 2 px each; a re-read of top alone is one of three, not two.
    func testANeighboursSliverDoesNotBringALineBack() {
        let top = CGRect(x: 10, y: 0, width: 120, height: 20)
        let secret = CGRect(x: 10, y: 18, width: 120, height: 20)
        let bottom = CGRect(x: 10, y: 36, width: 120, height: 20)
        let seen = [top, secret, bottom]
        func line(_ r: CGRect) -> OCRLine { OCRLine(text: "x", bbox: r, confidence: 0.9) }
        XCTAssertEqual(Masker.distinctLines(seen).count, 3)
        XCTAssertTrue(Masker.rereadProvesNothing(layout: [], plain: [[line(top)]], seen: seen, painted: [], site: .reread),
                      "top alone is one of three lines back")
        XCTAssertTrue(Masker.rereadProvesNothing(layout: Layout.render([line(top)]), plain: [[line(top)], [line(top)]], seen: seen,
                                                 painted: [], site: .reread),
                      "top on every pass is still one line back")
        XCTAssertFalse(Masker.rereadProvesNothing(layout: [], plain: [[line(top), line(bottom)]], seen: seen, painted: [], site: .reread),
                       "top and bottom are two of three back")
        // A word box inside the secret's row brings the secret back.
        let word = CGRect(x: 40, y: 19, width: 30, height: 18)
        XCTAssertFalse(Masker.rereadProvesNothing(layout: [], plain: [[line(top), line(word)]], seen: seen, painted: [], site: .reread))
        // One tall box over all three rows is no one row's line: it vouches for none of them.
        let tall = CGRect(x: 10, y: 0, width: 120, height: 56)
        XCTAssertTrue(Masker.rereadProvesNothing(layout: [], plain: [[line(tall)]], seen: seen, painted: [], site: .reread))
    }

    /// PR #121 second review: a box from the next column that touches a line by a pixel or two on
    /// the same row does not bring that line back. Seen: a label L, the secret field S beside it
    /// (2 px shared), and two lines below. A re-read of L alone is one of four, so it proves
    /// nothing; a word box inside S, the same line read a few pixels off, or one box over both
    /// cells still brings S back.
    func testABoxFromTheNextColumnDoesNotBringALineBack() {
        let label = CGRect(x: 0, y: 0, width: 200, height: 20)
        let field = CGRect(x: 198, y: 0, width: 202, height: 20)
        let a = CGRect(x: 0, y: 40, width: 200, height: 20)
        let b = CGRect(x: 0, y: 80, width: 200, height: 20)
        let seen = [label, field, a, b]
        func line(_ r: CGRect) -> OCRLine { OCRLine(text: "x", bbox: r, confidence: 0.9) }
        func proves(_ read: [CGRect]) -> Bool {
            Masker.rereadProvesNothing(layout: [], plain: [read.map(line)], seen: seen, painted: [], site: .reread)
        }
        XCTAssertEqual(Masker.distinctLines(seen).count, 4)
        XCTAssertTrue(proves([label]), "the label touches the field by 2 px: one of four lines back")
        XCTAssertTrue(proves([field]), "the field touches the label by 2 px: one of four lines back")
        XCTAssertFalse(proves([label, CGRect(x: 260, y: 1, width: 60, height: 18)]), "a word box inside the field brings it back")
        XCTAssertFalse(proves([label, field.offsetBy(dx: 3, dy: 1)]), "the field read a few pixels off brings it back")
        XCTAssertFalse(proves([label.union(field)]), "one box over both cells brings both back")
    }

    /// PR #121 review: a line seen once as a line box and again as word boxes inside it counts as
    /// one line, so one re-read box over it cannot bring back several "lines" at once. Seen: the
    /// four lines plus two word boxes inside the first; a re-read of the first alone is one of
    /// four, whichever order `seen` lists them in.
    func testWordBoxesInSeenCountAsTheirLine() {
        let a = fourLines[0]
        let words = [CGRect(x: a.minX, y: a.minY, width: 40, height: a.height),
                     CGRect(x: a.minX + 50, y: a.minY + 1, width: 40, height: a.height - 2)]
        for seen in [fourLines + words, words + fourLines, words.reversed() + fourLines.reversed()] {
            XCTAssertEqual(Masker.distinctLines(seen).count, 4, "\(seen)")
            XCTAssertTrue(Masker.rereadProvesNothing(layout: [], plain: [onLines([a])], seen: seen, painted: [], site: .reread), "\(seen)")
            XCTAssertFalse(Masker.rereadProvesNothing(layout: [], plain: [onLines([a, fourLines[2]])], seen: seen, painted: [],
                                                      site: .reread), "\(seen)")
        }
    }

    /// The first read of the original keeps main's rule: a speck, or one of four lines, is an
    /// answer there, as before.
    func testTheFirstReadSiteIsUnchanged() {
        XCTAssertFalse(Masker.rereadProvesNothing(layout: [], plain: [speck], seen: fourLines, painted: [], site: .first))
        XCTAssertFalse(Masker.rereadProvesNothing(layout: [], plain: [onLines([fourLines[0]])], seen: fourLines, painted: [], site: .first))
        XCTAssertTrue(Masker.rereadProvesNothing(layout: [], plain: [[]], seen: fourLines, painted: [], site: .first))
    }

    /// Never hides less: on random pages, whenever main's rule (the first-read site, which keeps
    /// it) fires, the re-read rule fires too; and the first-read site matches main's formula.
    func testTheReReadRuleIsStrictlyStricterThanMains() {
        var g = MaskDifferentialTests.LCG(s: 209)
        var mainFired = 0, onlyNew = 0
        for _ in 0..<5000 {
            func rect() -> CGRect {
                switch g.below(6) {
                case 0: return .zero
                case 1: return CGRect(x: CGFloat(g.below(200)), y: CGFloat(g.below(200)), width: 0, height: 16)
                default: return CGRect(x: CGFloat(g.below(200)), y: CGFloat(g.below(200)), width: CGFloat(1 + g.below(120)), height: CGFloat(1 + g.below(30)))
                }
            }
            let seen = (0..<g.below(7)).map { _ in rect() }
            let painted = (0..<g.below(3)).map { _ in rect().insetBy(dx: -CGFloat(g.below(60)), dy: -CGFloat(g.below(20))) }
            let lines = { (0..<(g.below(3) == 0 ? 0 : g.below(4))).map { _ in OCRLine(text: "x", bbox: rect(), confidence: 0.5) } }
            let layout = Layout.render(lines()), plain = [lines(), lines()]
            let main = layout.isEmpty && plain.allSatisfy(\.isEmpty)
                && seen.contains { r in r.width > 0 && r.height > 0 && !painted.contains { Masker.covered(r, by: $0) } }
            let first = Masker.rereadProvesNothing(layout: layout, plain: plain, seen: seen, painted: painted, site: .first)
            let reread = Masker.rereadProvesNothing(layout: layout, plain: plain, seen: seen, painted: painted, site: .reread)
            XCTAssertEqual(first, main, "the first-read site keeps main's rule")
            if main { XCTAssertTrue(reread, "the re-read rule must fire wherever main's does"); mainFired += 1 }
            if reread && !main { onlyNew += 1 }
        }
        XCTAssertGreaterThan(mainFired, 200, "the pages must exercise main's rule")
        XCTAssertGreaterThan(onlyNew, 200, "the pages must exercise the new rule")
    }

    // MARK: - CHE-209 through mask: the re-read site re-runs a partial read, the first read does not

    /// Round 1's re-read comes back with one stray speck and nothing else, while `alpha` and
    /// the monospace run still show: on main the speck made the read "not blank", so the round
    /// ended with them unread. Now it is re-run once, and the re-run carries the round on.
    func testASpeckOnlyReReadIsReRunAndTheRoundGoesOn() throws {
        let calls = MaskDifferentialTests.Calls()
        calls.speck = [1]
        let (result, showing, bad) = try runCounted(oneColumn(phantom: false), try spanRule(), calls)
        XCTAssertEqual(result.rounds, 2, "showing \(showing)")
        XCTAssertFalse(showing.contains("alpha"), "showing \(showing)")
        XCTAssertEqual(bad, [])
        XCTAssertEqual(calls.layout, 4, "the first read, the speck round, its re-run, round 2")
    }

    /// A speck again after the re-run: refused, as an all-empty read is.
    func testASpeckOnlyReReadTwiceIsRefused() throws {
        let calls = MaskDifferentialTests.Calls()
        calls.speck = [1, 2]
        assertUnconfirmed(Masker.blankRereadRefusal) { try self.runCounted(self.oneColumn(phantom: false), try self.spanRule(), calls) }
        XCTAssertEqual(calls.layout, 3, "the first read, the speck round, one re-run")
    }

    /// After round 0 paints the three secrets, five lines still show: `alpha`, `charlie1`,
    /// `delta444`, `echo3333`, `foxtrot5`. A re-read that keeps two of them (under half) is
    /// re-run, then refused; one that keeps three (over half) is trusted with no re-run.
    func testAReReadThatKeepsUnderHalfIsRefusedAndOverHalfIsTrusted() throws {
        let underHalf = MaskDifferentialTests.Calls()
        underHalf.keep = [1: { $0.minY < 110 }, 2: { $0.minY < 110 }]
        assertUnconfirmed(Masker.blankRereadRefusal) { try self.runCounted(self.oneColumn(phantom: false), try self.spanRule(), underHalf) }
        XCTAssertEqual(underHalf.layout, 3, "the first read, the partial round, one re-run")

        // Over half: no re-run, so the run makes exactly the calls frozen main makes, which never
        // re-runs a read that is not all empty, and ends the same way.
        let script = oneColumn(phantom: false)
        let image = MaskDifferentialTests.canvas(for: script.lines)
        let live = MaskDifferentialTests.Calls(), main = MaskDifferentialTests.Calls()
        live.keep = [1: { $0.minY < 170 }]; main.keep = live.keep
        let a = MaskDifferentialTests.run { try Masker.mask(image, redactor: try self.spanRule(), minConfidence: Self.floor,
                                                            ocr: MaskDifferentialTests.counted(script.ocr, live)) }
        let b = MaskDifferentialTests.run { try MaskerMainCE8487D.mask(image, redactor: try self.spanRule(), minConfidence: Self.floor,
                                                                       ocr: MaskDifferentialTests.counted(script.ocr, main)) }
        XCTAssertEqual(a, b)
        XCTAssertEqual([live.checked, live.layout, live.plain, live.floor], [main.checked, main.layout, main.plain, main.floor],
                       "three of five back is trusted: no re-run")
    }

    /// The first read of the original returns only a speck: main's rule there takes it as an
    /// answer, with no re-run, as before CHE-209.
    func testASpeckOnlyFirstReadIsNotReRun() throws {
        for (label, script, rule) in [("secretsAndFaint", secretsAndFaint(), Redactor()),
                                      ("oneColumn", oneColumn(phantom: false), try spanRule())] {
            let live = MaskDifferentialTests.Calls(), main = MaskDifferentialTests.Calls()
            live.speck = [0]; main.speck = [0]
            let image = MaskDifferentialTests.canvas(for: script.lines)
            let a = MaskDifferentialTests.run { try Masker.mask(image, redactor: rule, minConfidence: Self.floor,
                                                                ocr: MaskDifferentialTests.counted(script.ocr, live)) }
            let b = MaskDifferentialTests.run { try MaskerMainCE8487D.mask(image, redactor: rule, minConfidence: Self.floor,
                                                                           ocr: MaskDifferentialTests.counted(script.ocr, main)) }
            XCTAssertEqual(a, b, label)
            XCTAssertEqual([live.checked, live.layout, live.plain, live.floor], [main.checked, main.layout, main.plain, main.floor], label)
        }
    }

    /// The first-read refusal never hands the model the allow command and says nothing was written.
    func testFirstReadRefusalWording() {
        XCTAssertFalse(Masker.blankFirstReadRefusal.contains("cheapshot allow"))
        XCTAssertTrue(Masker.blankFirstReadRefusal.contains("nothing was masked or written"))
        XCTAssertTrue(Masker.blankFirstReadRefusal.contains("a person can approve the original from a terminal"))
    }

    /// An OCR source that reads nothing anywhere, with the checked read's flags as given.
    private func blankSource(retried: Bool, screenshotLike: Bool) -> Masker.OCRSource {
        Masker.OCRSource(checked: { _, _ in OCR.CheckedLayout(lines: [], retried: retried, screenshotLike: screenshotLike, thin: false) },
                         layout: { _ in [] }, plain: { _, _ in [] },
                         // Never read: these images are under one band (CHE-133).
                         bandedLayout: { _ in [] }, bandedPlain: { img, _ in OCRResult(lines: [], width: img.width, height: img.height) },
                         floor: { _, _ in [] }, mainFloor: { _, _ in [] })
    }

    /// A blank image read warm, not screenshot-like: the first read saw nothing, so the empty
    /// round is an answer. The branch returns and makes exactly the calls main makes.
    func testABlankWarmImageMakesExactlyMainsCalls() throws {
        let image = MaskDifferentialTests.canvas(for: [])
        let live = MaskDifferentialTests.Calls(), main = MaskDifferentialTests.Calls()
        let a = try Masker.mask(image, redactor: Redactor(), minConfidence: Self.floor,
                                ocr: MaskDifferentialTests.counted(blankSource(retried: false, screenshotLike: false), live))
        let b = try MaskerMainCE8487D.mask(image, redactor: Redactor(), minConfidence: Self.floor,
                                           ocr: MaskDifferentialTests.counted(blankSource(retried: false, screenshotLike: false), main))
        XCTAssertEqual(a.rounds, 1); XCTAssertEqual(a.boxes, []); XCTAssertEqual(a.rounds, b.rounds)
        XCTAssertEqual([live.checked, live.layout, live.plain, live.floor], [main.checked, main.layout, main.plain, main.floor])
        XCTAssertEqual([live.checked, live.layout, live.plain, live.floor], [1, 2, 4, 0])
    }

    /// CHE-34 plus CHE-64 at the gate: a cold empty read that was retried and is still empty,
    /// on an image that is not screenshot-like, refuses before any paint. Main returned the
    /// original as the copy. One checked read and one pass set, then the throw.
    func testAColdBlankNonScreenshotImageIsRefusedAtTheGate() throws {
        let image = MaskDifferentialTests.canvas(for: [])
        let calls = MaskDifferentialTests.Calls()
        let ocr = MaskDifferentialTests.counted(blankSource(retried: true, screenshotLike: false), calls)
        assertUnconfirmed(Masker.blankRefusal) { try Masker.mask(image, redactor: Redactor(), minConfidence: Self.floor, ocr: ocr) }
        XCTAssertEqual([calls.checked, calls.layout, calls.plain, calls.floor], [1, 1, 2, 0])
        XCTAssertNoThrow(try MaskerMainCE8487D.mask(image, redactor: Redactor(), minConfidence: Self.floor,
                                                    ocr: blankSource(retried: true, screenshotLike: false)),
                         "main let it through")
    }

    /// The re-read refusal never hands the model the allow command and says nothing was written.
    func testRereadRefusalWording() {
        XCTAssertFalse(Masker.blankRereadRefusal.contains("cheapshot allow"))
        XCTAssertTrue(Masker.blankRereadRefusal.contains("nothing was written"))
        XCTAssertTrue(Masker.blankRereadRefusal.contains("a person can approve the original from a terminal"))
    }

    // MARK: - CHE-726: a refused re-read's boxes are kept

    private func lateScript(_ late: OCRLine, extra: [OCRLine] = []) -> (script: MaskDifferentialTests.Script, image: CGImage) {
        var script = MaskDifferentialTests.Script(lines: [prose(MaskDifferentialTests.mail, row: 0), prose("alpha words", row: 1),
                                                          prose("bravo words", row: 2)] + extra)
        script.phantom = late
        script.phantomHome = script.lines[0].bbox
        return (script, MaskDifferentialTests.canvas(for: script.lines + [late]))
    }
    private var cleanTail: [OCRLine] { [prose("charlie words", row: 3), prose("delta words", row: 4)] }

    func testARefusedReReadsFlaggedLineIsStillPainted() throws {
        let late = prose(MaskDifferentialTests.password, row: 5, x: 300)
        let (script, image) = lateScript(late, extra: cleanTail)
        let calls = MaskDifferentialTests.Calls(), mainCalls = MaskDifferentialTests.Calls()
        calls.keep = [1: { $0.minY < 60 || $0.minY > 150 }, 2: { $0.minY < 90 }]
        mainCalls.keep = calls.keep
        let result = try Masker.mask(image, redactor: Redactor(), minConfidence: Self.floor, ocr: MaskDifferentialTests.counted(script.ocr, calls))
        let main = try MaskerMainCE8487D.mask(image, redactor: Redactor(), minConfidence: Self.floor,
                                              ocr: MaskDifferentialTests.counted(script.ocr, mainCalls))
        XCTAssertTrue(main.boxes.contains(MaskBox(rect: late.bbox, reason: .redacted)), "main paints it: \(main.boxes)")
        XCTAssertTrue(result.boxes.contains(MaskBox(rect: late.bbox, reason: .redacted)), "\(result.boxes)")
        XCTAssertTrue(script.pixels.isBlack(result.image, at: late.bbox))
        XCTAssertEqual(MaskDifferentialTests.losses(main: main.boxes, branch: result.boxes), 0)
        XCTAssertEqual(result.rounds, 2)
        XCTAssertEqual([calls.checked, calls.layout, calls.plain, calls.floor], [1, 4, 8, 0])
    }

    func testARefusedReReadWithAFlaggedLineStillThrowsWhenTheReRunIsRefused() throws {
        let late = prose(MaskDifferentialTests.password, row: 5, x: 300)
        let (script, image) = lateScript(late, extra: cleanTail)
        let calls = MaskDifferentialTests.Calls()
        calls.keep = [1: { $0.minY < 60 || $0.minY > 150 }, 2: { $0.minY < 60 || $0.minY > 150 }]
        assertUnconfirmed(Masker.blankRereadRefusal) {
            try Masker.mask(image, redactor: Redactor(), minConfidence: Self.floor, ocr: MaskDifferentialTests.counted(script.ocr, calls))
        }
        XCTAssertEqual(calls.layout, 3)
    }

    func testARefusedReReadsLinesJoinSeen() throws {
        let late = prose("late words", row: 5, x: 300)
        let (script, image) = lateScript(late, extra: [prose("faint words", row: 3, confidence: 0.1)])
        let calls = MaskDifferentialTests.Calls()
        calls.keep = [0: { $0.minY < 90 }, 1: { $0.minY > 150 },
                      2: { (30..<60).contains($0.minY) || (90..<120).contains($0.minY) }, 3: { (30..<60).contains($0.minY) }]
        assertUnconfirmed(Masker.blankRereadRefusal) {
            try Masker.mask(image, redactor: Redactor(), minConfidence: Self.floor, ocr: MaskDifferentialTests.counted(script.ocr, calls))
        }
        XCTAssertEqual(calls.layout, 4)
    }

    /// CHE-726: a clean line only the refused read saw must not help a later partial read reach
    /// half. Round 1's read (set 1) holds only `late`, so it is refused; its re-run (set 2) brings
    /// back two of three and paints the faint line. Round 2's read (set 3) brings back `alpha` and
    /// `late`: one of three against the lines the trusted reads saw (refused, the re-run is
    /// spent), two of four once `late` counts. The stricter answer wins, as on 0.7.0.
    func testARefusedReReadsCleanLineDoesNotLoosenALaterShare() throws {
        let late = prose("late words", row: 5, x: 300)
        let (script, image) = lateScript(late, extra: [prose("charlie words", row: 3), prose("faint words", row: 4, confidence: 0.1)])
        let calls = MaskDifferentialTests.Calls()
        calls.keep = [0: { $0.minY < 120 }, 1: { $0.minY > 150 },
                      2: { (30..<90).contains($0.minY) || (120..<150).contains($0.minY) },
                      3: { (30..<60).contains($0.minY) || $0.minY > 150 }]
        assertUnconfirmed(Masker.blankRereadRefusal) {
            try Masker.mask(image, redactor: Redactor(), minConfidence: Self.floor, ocr: MaskDifferentialTests.counted(script.ocr, calls))
        }
        XCTAssertEqual([calls.checked, calls.layout, calls.plain, calls.floor], [1, 4, 8, 0],
                       "the first read, the refused read, its re-run, round 2's read; no floor read")
    }

    func testARefusedReReadsUnderFloorLineBuysTheFloorRead() throws {
        let mailBox = prose(MaskDifferentialTests.mail, row: 0).bbox
        let faint = OCRLine(text: "zz zzz zz", bbox: mailBox.insetBy(dx: 2, dy: 2), confidence: 0.1, cellWidth: 9, cellVariation: 0.5)
        let (script, image) = lateScript(faint, extra: cleanTail)
        let calls = MaskDifferentialTests.Calls()
        calls.keep = [1: { $0.minY < 60 }, 2: { (30..<90).contains($0.minY) }]
        let result = try Masker.mask(image, redactor: Redactor(), minConfidence: Self.floor, ocr: MaskDifferentialTests.counted(script.ocr, calls))
        XCTAssertEqual(result.rounds, 1)
        XCTAssertEqual(result.boxes.count, 1)
        XCTAssertEqual([calls.layout, calls.floor], [3, 1])
    }

    // MARK: - CHE-726: settle with scripted reads (Neon review N1-1, N1-2)

    /// Swift: an OCR source that answers each read from a script, one entry per pass set (the
    /// layout call opens it, the plain calls repeat it), main's and the banded set apart. Past
    /// the end of a script the last entry repeats. Checked and floor reads see nothing.
    private final class ScriptedReads {
        var main: [[OCRLine]] = [], banded: [[OCRLine]] = []
        var mainSet = -1, bandedSet = -1
        private func at(_ s: [[OCRLine]], _ i: Int) -> [OCRLine] { s.isEmpty ? [] : s[min(i, s.count - 1)] }
        var source: Masker.OCRSource {
            Masker.OCRSource(checked: { _, _ in OCR.CheckedLayout(lines: [], retried: false, screenshotLike: true, thin: false) },
                             layout: { _ in self.mainSet += 1; return Layout.render(self.at(self.main, self.mainSet)) },
                             plain: { _, _ in self.at(self.main, self.mainSet) },
                             bandedLayout: { _ in self.bandedSet += 1; return Layout.render(self.at(self.banded, self.bandedSet)) },
                             bandedPlain: { img, _ in OCRResult(lines: self.at(self.banded, self.bandedSet), width: img.width, height: img.height) },
                             floor: { _, _ in [] }, mainFloor: { _, _ in [] })
        }
    }

    /// A white canvas taller than one band, so `.all` reads the banded set too (CHE-133).
    private func tallCanvas() -> CGImage {
        let h = Bands.height + 200
        let ctx = CGContext(data: nil, width: 720, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 720, height: h))
        let image = ctx.makeImage()!
        XCTAssertFalse(Bands.plan(height: image.height).isEmpty)
        return image
    }

    private func settle(_ image: CGImage, _ reads: ScriptedReads, start: [MaskBox], seen: [CGRect], refusedSeen: [CGRect] = [],
                        kind: Masker.PassKind, rerunLeft: Bool = true) throws -> (boxes: [MaskBox], masked: CGImage, rounds: Int) {
        var seen = seen, refusedSeen = refusedSeen, rerunLeft = rerunLeft
        return try Masker.settle(image, boxes: start, seen: &seen, refusedSeen: &refusedSeen, kind: kind, rerunLeft: &rerunLeft,
                                 ocr: reads.source, redactor: Redactor(), minConfidence: Self.floor,
                                 floor: { _ in [] }, extra: { _ in [] })
    }

    private var clean: [OCRLine] { [prose("alpha words", row: 1), prose("bravo words", row: 2), prose("charlie words", row: 3),
                                    prose("delta words", row: 4)] }

    /// N1-1: both reads hold a fresh box for the same line, the refused read's wider. The re-run's
    /// narrow box must survive beside it: a refused box never makes `dedupe` drop a box of the
    /// read the round trusted.
    func testARefusedWideBoxKeepsTheReRunsNarrowBox() throws {
        let mail = prose(MaskDifferentialTests.mail, row: 0), wide = prose(MaskDifferentialTests.password, row: 5, x: 300)
        let narrow = OCRLine(text: MaskDifferentialTests.password, bbox: wide.bbox.insetBy(dx: 6, dy: 2), confidence: 0.95,
                             cellWidth: 7, cellVariation: 0.2)
        let reads = ScriptedReads()
        // Round 1: one of four clean lines back (refused), then two of four (trusted); round 2: all four.
        reads.main = [[wide, clean[0]], [clean[0], clean[1], narrow], clean]
        let result = try settle(MaskDifferentialTests.canvas(for: [mail] + clean + [wide]), reads,
                                start: [MaskBox(rect: mail.bbox, reason: .redacted)], seen: ([mail] + clean).map(\.bbox), kind: .main)
        XCTAssertTrue(result.boxes.contains(MaskBox(rect: narrow.bbox, reason: .redacted)), "\(result.boxes)")
        XCTAssertTrue(result.boxes.contains(MaskBox(rect: wide.bbox, reason: .redacted)), "\(result.boxes)")
        XCTAssertEqual(result.rounds, 2)
    }

    /// N1-1: the re-run's box is low confidence and lies inside the refused read's redacted box.
    /// `dedupe` would put the redacted box first and drop it; the round keeps every box of the
    /// read it trusted.
    func testARefusedRedactedBoxKeepsTheReRunsLowConfidenceBox() throws {
        let mail = prose(MaskDifferentialTests.mail, row: 0), wide = prose(MaskDifferentialTests.password, row: 5, x: 300)
        let faint = OCRLine(text: "faint words", bbox: wide.bbox.insetBy(dx: 6, dy: 2), confidence: 0.1, cellWidth: 7, cellVariation: 0.2)
        let reads = ScriptedReads()
        reads.main = [[wide, clean[0]], [clean[0], clean[1], faint], clean]
        let result = try settle(MaskDifferentialTests.canvas(for: [mail] + clean + [wide]), reads,
                                start: [MaskBox(rect: mail.bbox, reason: .redacted)], seen: ([mail] + clean).map(\.bbox), kind: .main)
        XCTAssertTrue(result.boxes.contains(MaskBox(rect: faint.bbox, reason: .lowConfidence)), "\(result.boxes)")
        XCTAssertTrue(result.boxes.contains(MaskBox(rect: wide.bbox, reason: .redacted)), "\(result.boxes)")
        XCTAssertEqual(result.rounds, 2)
    }

    /// N1-1, the other way round: a refused box inside one of the trusted read's boxes adds
    /// nothing, so the line is painted once.
    func testARefusedNarrowBoxInsideTheReRunsBoxIsNotAdded() throws {
        let mail = prose(MaskDifferentialTests.mail, row: 0), wide = prose(MaskDifferentialTests.password, row: 5, x: 300)
        let narrow = OCRLine(text: MaskDifferentialTests.password, bbox: wide.bbox.insetBy(dx: 6, dy: 2), confidence: 0.95,
                             cellWidth: 7, cellVariation: 0.2)
        let reads = ScriptedReads()
        reads.main = [[narrow, clean[0]], [clean[0], clean[1], wide], clean]
        let result = try settle(MaskDifferentialTests.canvas(for: [mail] + clean + [wide]), reads,
                                start: [MaskBox(rect: mail.bbox, reason: .redacted)], seen: ([mail] + clean).map(\.bbox), kind: .main)
        XCTAssertTrue(result.boxes.contains(MaskBox(rect: wide.bbox, reason: .redacted)), "\(result.boxes)")
        XCTAssertFalse(result.boxes.contains { $0.rect == narrow.bbox }, "\(result.boxes)")
        XCTAssertEqual(result.rounds, 2)
    }

    /// N1-2: a phase 2 (`.all`) round on a banded image whose read is refused because its banded
    /// set is blank while main's set holds a fresh flagged line. The re-run brings back half the
    /// lines in both sets and misses the line; the refused read's two sets still paint it.
    func testARefusedTwoSetReadOnABandedImageStillPaintsItsLine() throws {
        let image = tallCanvas()
        let alpha = prose("alpha words", row: 1), bravo = prose("bravo words", row: 2)
        let flagged = prose(MaskDifferentialTests.password, row: 5, x: 300)
        let reads = ScriptedReads()
        reads.main = [[flagged, alpha], [alpha], [alpha, bravo]]
        reads.banded = [[], [alpha], [alpha, bravo]]
        let result = try settle(image, reads, start: [], seen: [alpha.bbox, bravo.bbox], kind: .all)
        XCTAssertTrue(result.boxes.contains(MaskBox(rect: flagged.bbox, reason: .redacted)), "\(result.boxes)")
        XCTAssertEqual(result.rounds, 2)
        XCTAssertEqual([reads.mainSet, reads.bandedSet], [2, 2], "refused read, its re-run, round 2's read")
    }

    /// N1-2: lines a refused read saw in phase 1 reach phase 2's `settle` as `refusedSeen`. A
    /// two-set read that brings back one of the lines it knows, but only one of three once those
    /// lines count, is refused (the re-run already spent); with nothing carried over it returns.
    func testRefusedSeenCarriedIntoABandedRoundStillRefuses() throws {
        let image = tallCanvas()
        let alpha = prose("alpha words", row: 1)
        let lost = [prose("lost words", row: 3), prose("gone words", row: 4)].map(\.bbox)
        let control = ScriptedReads()
        control.main = [[alpha]]; control.banded = [[alpha]]
        XCTAssertEqual(try settle(image, control, start: [], seen: [alpha.bbox], kind: .all, rerunLeft: false).rounds, 1)
        let reads = ScriptedReads()
        reads.main = [[alpha]]; reads.banded = [[alpha]]
        assertUnconfirmed(Masker.blankRereadRefusal) {
            try self.settle(image, reads, start: [], seen: [alpha.bbox], refusedSeen: lost, kind: .all, rerunLeft: false)
        }
    }

    // MARK: - CHE-726: bot review of #257

    /// Bot review: a phantom line only the refused read saw (Vision noise outside the paint)
    /// stays in `refusedSeen` with the re-run already spent. Round 1's read holds the phantom and
    /// one of four clean lines (refused); its re-run holds two of four and a flagged line
    /// (trusted, painted). Round 2 brings back two of four: trusted without the phantom, one
    /// short of half once it counts, so the call exits 1. Intended: it fails closed, and the
    /// control without the phantom returns.
    func testAPhantomLineOnlyTheRefusedReadSawRefusesALaterHalfRead() throws {
        let mail = prose(MaskDifferentialTests.mail, row: 0), flagged = prose(MaskDifferentialTests.password, row: 5, x: 300)
        let phantom = prose("noise words", row: 6, x: 300)
        let canvas = MaskDifferentialTests.canvas(for: [mail] + clean + [flagged, phantom])
        func run(_ refused: [OCRLine]) throws -> (boxes: [MaskBox], masked: CGImage, rounds: Int) {
            let reads = ScriptedReads()
            reads.main = [refused, [clean[0], clean[1], flagged], [clean[0], clean[1]]]
            return try settle(canvas, reads, start: [MaskBox(rect: mail.bbox, reason: .redacted)],
                              seen: ([mail] + clean).map(\.bbox), kind: .main)
        }
        XCTAssertEqual(try run([clean[0]]).rounds, 2, "control: no phantom, the copy returns")
        assertUnconfirmed(Masker.blankRereadRefusal) { try run([phantom, clean[0]]) }
    }

    /// Bot review: a refused/re-run pair in the last round (`maxRounds`). The refused read's
    /// flagged line is fresh, so the round paints it and, with no round left to re-read that
    /// paint, refuses ("still showed risky text"). Main dropped the refused read and returned
    /// with the line showing. The control, whose refused read holds no flagged line, returns.
    func testARefusedReadsFreshBoxInTheLastRoundRefuses() throws {
        let mail = prose(MaskDifferentialTests.mail, row: 0)
        let f1 = prose(MaskDifferentialTests.password, row: 5, x: 300), f2 = prose(MaskDifferentialTests.password, row: 6, x: 300)
        let f3 = prose(MaskDifferentialTests.password, row: 7, x: 300)
        let canvas = MaskDifferentialTests.canvas(for: [mail] + clean + [f1, f2, f3])
        func run(_ refused: [OCRLine]) throws -> (boxes: [MaskBox], masked: CGImage, rounds: Int) {
            let reads = ScriptedReads()
            reads.main = [clean + [f1], clean + [f2], refused, [clean[0], clean[1]]]
            return try settle(canvas, reads, start: [MaskBox(rect: mail.bbox, reason: .redacted)],
                              seen: ([mail] + clean).map(\.bbox), kind: .main)
        }
        XCTAssertEqual(try run([clean[0]]).rounds, Masker.maxRounds, "control: nothing fresh in the last round")
        assertUnconfirmed("the masked copy still showed risky text after \(Masker.maxRounds) rounds; nothing was written") {
            try run([f3, clean[0]])
        }
    }

    // MARK: - Unread boxes (CHE-71, CS-48)

    /// A box Vision found and could not read (empty text, confidence 0, `OCR.observationLine`)
    /// is painted as low confidence by the confidence-0 passes, and a read line beside it that
    /// matches nothing is not.
    func testAnUnreadBoxIsPaintedAsLowConfidence() {
        let unread = OCRLine(text: "", bbox: CGRect(x: 10, y: 40, width: 120, height: 16), confidence: 0)
        let plainLine = OCRLine(text: "hello there", bbox: CGRect(x: 10, y: 10, width: 120, height: 16), confidence: 0.9)
        let boxes = Masker.boxes(layout: [], plain: [[plainLine, unread]], redactor: Redactor(), minConfidence: 0.3)
        XCTAssertEqual(boxes, [MaskBox(rect: unread.bbox, reason: .lowConfidence)])
        // At `--min-confidence 0` nothing is under the floor, and the unread box is still painted:
        // the re-read counts it as seen, so an unpainted one would refuse the image.
        let atZero = Masker.boxes(layout: [], plain: [[plainLine, unread]], redactor: Redactor(), minConfidence: 0)
        XCTAssertEqual(atZero, [MaskBox(rect: unread.bbox, reason: .lowConfidence)])
        // An empty line Vision read at a real confidence is not unread: unpainted at floor 0.
        let blank = OCRLine(text: "", bbox: unread.bbox, confidence: 0.1)
        XCTAssertEqual(Masker.boxes(layout: [], plain: [[plainLine, blank]], redactor: Redactor(), minConfidence: 0), [])
    }

    /// `oneColumn`'s script at `floor`, counted.
    private func runAt(_ floor: Float, _ script: MaskDifferentialTests.Script, _ r: Redactor,
                       _ calls: MaskDifferentialTests.Calls) throws -> MaskResult {
        try Masker.mask(MaskDifferentialTests.canvas(for: script.lines), redactor: r, minConfidence: floor,
                        ocr: MaskDifferentialTests.counted(script.ocr, calls))
    }

    /// `oneColumn` with an unread box (no text, confidence 0) that shows only once the email
    /// line is painted, at `box`.
    private func unreadPhantom(at box: CGRect?) throws -> MaskDifferentialTests.Script {
        var script = oneColumn(phantom: true)
        let home = try XCTUnwrap(script.phantom).bbox
        script.phantom = OCRLine(text: "", bbox: box ?? home, confidence: 0)
        return script
    }

    /// CHE-71, PR #204 review: an unread box that shows only on the masked copy, inside paint.
    /// It is never fresh, so the boxes and rounds match the run without it at the floor and at
    /// 0. Its cost: at the floor it is a line under the floor, so it buys the CHE-152 floor read
    /// on a round that would otherwise end without one; at 0 it is not under the floor and buys
    /// nothing.
    func testAnUnreadBoxOnlyOnTheMaskedCopyInsidePaintSettles() throws {
        let r = try spanRule()
        for floor in [Self.floor, 0] {
            let baseCalls = MaskDifferentialTests.Calls(), calls = MaskDifferentialTests.Calls()
            let base = try runAt(floor, oneColumn(phantom: false), r, baseCalls)
            let script = try unreadPhantom(at: nil)
            let got = try runAt(floor, script, r, calls)
            XCTAssertEqual(got.boxes.count, base.boxes.count, "floor \(floor)")
            XCTAssertTrue(base.boxes.allSatisfy(got.boxes.contains), "floor \(floor): \(got.boxes)")
            XCTAssertEqual(got.rounds, base.rounds, "floor \(floor)")
            XCTAssertEqual(leaks(script, got.image, r), [], "floor \(floor)")
            XCTAssertEqual(calls.layout, baseCalls.layout, "floor \(floor): no extra pass set")
            XCTAssertEqual(calls.floor, baseCalls.floor + (floor > 0 ? 1 : 0),
                           "floor \(floor): base \(baseCalls.floor), got \(calls.floor)")
        }
    }

    /// The same box outside paint: it is fresh once and painted. Known limit (CHANGELOG): a box Vision keeps finding just outside paint on
    /// every masked copy is fresh every round, runs `settle` to `maxRounds` and refuses the image
    /// (`.unconfirmed`, nothing written), where main wrote a copy. Fails closed; the script here
    /// shows the box once, which is the case this pins.
    func testAnUnreadBoxOnlyOnTheMaskedCopyOutsidePaintIsPaintedOnce() throws {
        let r = try spanRule()
        let outside = CGRect(x: 560, y: 40, width: 60, height: 16)   // on the canvas, clear of every line
        for floor in [Self.floor, 0] {
            let base = try runAt(floor, oneColumn(phantom: false), r, MaskDifferentialTests.Calls())
            let script = try unreadPhantom(at: outside)
            let got = try runAt(floor, script, r, MaskDifferentialTests.Calls())
            // Painted; the reason may be `.redacted` when that round's reading paints every line
            // fail closed, so only the box is pinned.
            XCTAssertTrue(got.boxes.contains { $0.rect == outside }, "floor \(floor): \(got.boxes)")
            XCTAssertTrue(base.boxes.allSatisfy(got.boxes.contains), "floor \(floor)")
            // It shows on the same re-read as the span hit, so it is painted in that round.
            XCTAssertEqual(got.rounds, base.rounds, "floor \(floor)")
            XCTAssertEqual(leaks(script, got.image, r), [], "floor \(floor)")
        }
    }

    /// An unread box is no evidence that a pass read anything: a pass set holding only unread
    /// boxes proves nothing, exactly as a blank one did before CHE-71, and an unread box does not
    /// count as reading a line back on a re-read.
    func testAnUnreadBoxIsNotEvidenceOfARead() {
        let line = CGRect(x: 10, y: 10, width: 80, height: 16)
        let unread = OCRLine(text: "", bbox: line, confidence: 0)
        for site in [Masker.ReadSite.first, .reread] {
            XCTAssertTrue(Masker.rereadProvesNothing(layout: [], plain: [[unread], []], seen: [line], painted: [], site: site),
                          "\(site)")
        }
        let other = CGRect(x: 10, y: 40, width: 80, height: 16)
        let read = OCRLine(text: "x", bbox: other, confidence: 0.9)
        XCTAssertTrue(Masker.rereadProvesNothing(layout: [], plain: [[unread, read]], seen: [line, other, CGRect(x: 10, y: 70, width: 80, height: 16)],
                                                 painted: [], site: .reread),
                      "one of three lines read back is under half; the unread box on the first does not count")
    }

    // MARK: - CHE-728: a refused first read's unread boxes are kept

    /// Swift: an OCR source for `Masker.mask` whose checked page and floor pages are fixed and
    /// whose confidence-0 pass sets answer from a script, one entry per pass set (the layout call
    /// opens it, the plain calls repeat it), main's and the banded set apart. Past the end of a
    /// script the last entry repeats. The layout pass lays out only read lines, as
    /// `OCR.recognizeLayout` does, so an unread box (CHE-71) shows only in the plain passes.
    private final class FirstReads {
        var checked: [OCRLine] = [], mainFloor: [OCRLine]? = nil
        var main: [[OCRLine]] = [], banded: [[OCRLine]] = []
        var mainSet = -1, bandedSet = -1
        private func at(_ s: [[OCRLine]], _ i: Int) -> [OCRLine] { s.isEmpty ? [] : s[min(i, s.count - 1)] }
        var source: Masker.OCRSource {
            Masker.OCRSource(checked: { _, _ in OCR.CheckedLayout(lines: Layout.render(self.checked), retried: false, screenshotLike: true, thin: false) },
                             layout: { _ in self.mainSet += 1; return Layout.render(OCR.readLines(self.at(self.main, self.mainSet))) },
                             plain: { _, _ in self.at(self.main, self.mainSet) },
                             bandedLayout: { _ in self.bandedSet += 1; return Layout.render(OCR.readLines(self.at(self.banded, self.bandedSet))) },
                             bandedPlain: { img, _ in OCRResult(lines: self.at(self.banded, self.bandedSet), width: img.width, height: img.height) },
                             floor: { _, _ in Layout.render(self.checked) },
                             mainFloor: { _, _ in Layout.render(self.mainFloor ?? self.checked) })
        }
    }

    /// A white canvas shorter than one band, so `mask` runs phase 1 alone.
    private func shortCanvas() -> CGImage {
        let ctx = CGContext(data: nil, width: 720, height: 300, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 720, height: 300))
        let image = ctx.makeImage()!
        XCTAssertTrue(Bands.plan(height: image.height).isEmpty)
        return image
    }

    /// A box Vision found and could not read (CHE-71): no text, confidence 0.
    private func unreadBox(row: Int) -> OCRLine {
        OCRLine(text: "", bbox: CGRect(x: 300, y: 10 + CGFloat(row) * 30, width: 120, height: 16), confidence: 0)
    }

    /// Phase 1: the first read of the original holds only an unread box, so it proves nothing
    /// against the checked line (CHE-64) and is re-run. The re-run reads the clean line and misses
    /// the box, and is trusted. Before CHE-728 the round kept the re-run's sets only, so the
    /// unread box was never painted and the copy came back with it showing.
    func testARefusedFirstReadsUnreadBoxIsPainted() throws {
        let alpha = prose("alpha words", row: 1), unread = unreadBox(row: 4)
        let reads = FirstReads()
        reads.checked = [alpha]
        reads.main = [[unread], [alpha]]
        let result = try Masker.mask(shortCanvas(), redactor: Redactor(), minConfidence: Self.floor, ocr: reads.source)
        XCTAssertTrue(result.boxes.contains(MaskBox(rect: unread.bbox, reason: .lowConfidence)), "\(result.boxes)")
        XCTAssertEqual(result.rounds, 1)
        XCTAssertEqual(reads.mainSet, 2, "the first read, its re-run, round 1")
    }

    /// Phase 2: main's loop settles with nothing to paint, then the first banded read of the
    /// original holds only an unread box. It proves nothing against the checked (banded) line and
    /// is re-run; the re-run is trusted and misses the box. Before CHE-728 phase 2 added the
    /// re-run's boxes only.
    func testARefusedFirstBandedReadsUnreadBoxIsPainted() throws {
        let alpha = prose("alpha words", row: 1), unread = unreadBox(row: 5)
        let reads = FirstReads()
        reads.checked = [alpha]
        reads.main = [[alpha]]
        reads.banded = [[unread], [alpha]]
        let result = try Masker.mask(tallCanvas(), redactor: Redactor(), minConfidence: Self.floor, ocr: reads.source)
        XCTAssertTrue(result.boxes.contains(MaskBox(rect: unread.bbox, reason: .lowConfidence)), "\(result.boxes)")
        XCTAssertEqual(reads.bandedSet, 2, "the first banded read, its re-run, phase 2's round 1")
        XCTAssertEqual(result.rounds, 2, "phase 1's round 1 and phase 2's round 1")
    }

    /// The blank gate (CHE-24) is held to the read the run trusted: a refused first read's
    /// unread box never lets through an image the gate refused before CHE-728. On a banded image
    /// whose checked (banded) page is blank while main's page holds a line, the first read is
    /// refused, its re-run finds nothing to paint, and the gate still refuses.
    func testARefusedFirstReadsBoxDoesNotOpenTheBlankGate() throws {
        let alpha = prose("alpha words", row: 1), unread = unreadBox(row: 5)
        let reads = FirstReads()
        reads.checked = []
        reads.mainFloor = [alpha]
        reads.main = [[unread], [alpha]]
        assertUnconfirmed(Masker.blankRefusal) {
            try Masker.mask(self.tallCanvas(), redactor: Redactor(), minConfidence: Self.floor, ocr: reads.source)
        }
        XCTAssertEqual(reads.mainSet, 1, "the first read and its re-run, then the gate")
    }

    /// A refused first read's box that a box of the trusted read already covers adds nothing
    /// (the CHE-726 rule, shared with `settle`).
    func testARefusedFirstReadsBoxInsideATrustedBoxIsNotAdded() throws {
        let alpha = prose("alpha words", row: 1)
        let faint = prose("faint words that run wide", row: 4, x: 290, confidence: 0.1, width: 160)
        let unread = OCRLine(text: "", bbox: faint.bbox.insetBy(dx: 8, dy: 2), confidence: 0)
        let reads = FirstReads()
        reads.checked = [alpha]
        reads.main = [[unread], [alpha, faint], [alpha]]
        let result = try Masker.mask(shortCanvas(), redactor: Redactor(), minConfidence: Self.floor, ocr: reads.source)
        XCTAssertTrue(result.boxes.contains(MaskBox(rect: faint.bbox, reason: .lowConfidence)), "\(result.boxes)")
        XCTAssertFalse(result.boxes.contains { $0.rect == unread.bbox }, "\(result.boxes)")
    }

    /// The lines a refused first read saw start `refusedSeen` (Fable review). Its only box lies
    /// wholly past the image's right edge, so no paint can cover it (CHE-220); the re-run reads
    /// the faint line, which is painted. The re-run is spent, and round 1 comes back blank: blank
    /// against the trusted lines alone it would return a copy, but the refused read's box still
    /// shows, so it refuses. Fails closed; 0.7.0 returned a copy.
    func testARefusedFirstReadsBoxesAreHeldAgainstLaterReads() throws {
        let faint = prose("alpha words", row: 1, confidence: 0.1)
        let outside = OCRLine(text: "", bbox: CGRect(x: 800, y: 130, width: 60, height: 16), confidence: 0)
        let reads = FirstReads()
        reads.checked = [faint]
        reads.main = [[outside], [faint], []]
        assertUnconfirmed(Masker.blankRereadRefusal) {
            try Masker.mask(self.shortCanvas(), redactor: Redactor(), minConfidence: Self.floor, ocr: reads.source)
        }
        let control = FirstReads()
        control.checked = [faint]
        control.main = [[faint], []]
        XCTAssertEqual(try Masker.mask(shortCanvas(), redactor: Redactor(), minConfidence: Self.floor, ocr: control.source).rounds, 1)
    }

    /// The same for phase 2's first banded read: its refused read's box past the edge reaches
    /// phase 2's `settle` through `refusedSeen`, so the blank round there refuses.
    func testARefusedFirstBandedReadsBoxesAreHeldAgainstLaterReads() throws {
        let faint = prose("alpha words", row: 1, confidence: 0.1)
        let outside = OCRLine(text: "", bbox: CGRect(x: 800, y: 130, width: 60, height: 16), confidence: 0)
        let reads = FirstReads()
        reads.checked = [faint]
        reads.main = [[faint], []]
        reads.banded = [[outside], [faint], []]
        assertUnconfirmed(Masker.blankRereadRefusal) {
            try Masker.mask(self.tallCanvas(), redactor: Redactor(), minConfidence: Self.floor, ocr: reads.source)
        }
        let control = FirstReads()
        control.checked = [faint]
        control.main = [[faint], []]
        control.banded = [[faint], []]
        XCTAssertEqual(try Masker.mask(tallCanvas(), redactor: Redactor(), minConfidence: Self.floor, ocr: control.source).rounds, 2)
    }

    /// Fable review: a refused first read that boxes a line without reading it gets that box
    /// painted even when the re-run reads the same line clean. The safe direction, and how a
    /// trusted read treats an unread box; 0.7.0 left the line showing.
    func testARefusedFirstReadsUnreadBoxOverACleanLineIsPainted() throws {
        let alpha = prose("alpha words", row: 1)
        let unread = OCRLine(text: "", bbox: alpha.bbox, confidence: 0)
        let reads = FirstReads()
        reads.checked = [alpha]
        reads.main = [[unread], [alpha]]
        let result = try Masker.mask(shortCanvas(), redactor: Redactor(), minConfidence: Self.floor, ocr: reads.source)
        XCTAssertEqual(result.boxes, [MaskBox(rect: alpha.bbox, reason: .lowConfidence)])
        XCTAssertEqual(result.rounds, 1)
    }

    /// Neon N1-1 on CHE-728: a refused read's box with a NaN or infinite coordinate or size is
    /// never taken as covered by a trusted box (CHE-353): `covered`'s size guard passes NaN, so it
    /// was dropped whenever the trusted read had any box. A finite box inside a trusted one is
    /// still dropped.
    func testWithRefusedKeepsANonFiniteRefusedBox() {
        let trusted = MaskBox(rect: CGRect(x: 0, y: 0, width: 400, height: 200), reason: .lowConfidence)
        for bad in [CGRect(x: 20, y: 40, width: 40, height: CGFloat.nan), CGRect(x: CGFloat.nan, y: 40, width: 40, height: 12),
                    CGRect.infinite] {
            let refused = MaskBox(rect: bad, reason: .lowConfidence)
            XCTAssertEqual(Masker.withRefused([trusted], [refused]).count, 2, "\(bad)")
        }
        let inside = MaskBox(rect: CGRect(x: 20, y: 40, width: 40, height: 12), reason: .lowConfidence)
        XCTAssertEqual(Masker.withRefused([trusted], [inside]), [trusted])
    }
}
