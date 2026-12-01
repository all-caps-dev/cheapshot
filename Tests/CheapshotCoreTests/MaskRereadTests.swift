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

    func testRereadProvesNothingPins() {
        let line = CGRect(x: 10, y: 10, width: 80, height: 16)
        let paint = line.insetBy(dx: -4, dy: -4)
        let someLayout = Layout.render([OCRLine(text: "x", bbox: line, confidence: 0.9)])
        let someLine = [OCRLine(text: "x", bbox: line, confidence: 0.9)]
        // Blank passes, a seen line outside every painted rect: proves nothing.
        XCTAssertTrue(Masker.rereadProvesNothing(layout: [], plain: [[], []], seen: [line], painted: []))
        XCTAssertTrue(Masker.rereadProvesNothing(layout: [], plain: [[], []], seen: [line], painted: [CGRect(x: 0, y: 0, width: 5, height: 5)]))
        // Blank passes, every seen line painted, or nothing seen: the blank read is an answer.
        XCTAssertFalse(Masker.rereadProvesNothing(layout: [], plain: [[], []], seen: [line], painted: [paint]))
        XCTAssertFalse(Masker.rereadProvesNothing(layout: [], plain: [[], []], seen: [], painted: []))
        // A zero-size or empty seen rect never trips it, painted rects or not.
        for degenerate in [CGRect.zero, CGRect(x: 30, y: 30, width: 0, height: 16), CGRect(x: 30, y: 30, width: 40, height: 0)] {
            XCTAssertFalse(Masker.rereadProvesNothing(layout: [], plain: [[], []], seen: [degenerate], painted: []), "\(degenerate)")
            XCTAssertFalse(Masker.rereadProvesNothing(layout: [], plain: [[], []], seen: [degenerate], painted: [paint]), "\(degenerate)")
        }
        XCTAssertTrue(Masker.rereadProvesNothing(layout: [], plain: [[], []], seen: [.zero, line], painted: []))
        // Any line in any pass: not blank, so it proves something.
        XCTAssertFalse(Masker.rereadProvesNothing(layout: someLayout, plain: [[], []], seen: [line], painted: []))
        XCTAssertFalse(Masker.rereadProvesNothing(layout: [], plain: [[], someLine], seen: [line], painted: []))
        XCTAssertFalse(Masker.rereadProvesNothing(layout: [], plain: [someLine, []], seen: [line], painted: []))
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
}
