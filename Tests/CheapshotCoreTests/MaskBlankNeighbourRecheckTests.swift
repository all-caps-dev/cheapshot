// Swift. CS-48 re-check on origin/main: `Masker.flag` pairs neighbours with blank OCR lines
// taken out (CHE-71) and `renderedBoxes` reads the text output's fence lines (CHE-148). These
// tests probe shapes the CHE-71 tests did not: several blanks between the halves, blanks of
// mixed kinds, a blank at confidence 0 with the floor at 0, a blank next to a fence line, a
// blank at a column break, and a hit wrapped over three lines with blanks between each. Pure:
// no Vision, no images.
import XCTest
import CoreGraphics
@testable import CheapshotCore
@testable import CheapshotPortable

final class MaskBlankNeighbourRecheckTests: XCTestCase {
    typealias Line = (text: String, bbox: CGRect, confidence: Float)

    /// Fixtures are synthetic: the parts are joined with the marker and it is removed at
    /// runtime, so no secret-shaped string is written into this file.
    private static let joinMarker = "\u{27E6}\u{27E7}"
    private static func synthetic(_ parts: [String]) -> String {
        parts.joined(separator: joinMarker).replacingOccurrences(of: joinMarker, with: "")
    }
    private let hex = MaskBlankNeighbourRecheckTests.synthetic(["b1946ac924", "92d2347f2a"])

    /// One OCR line 30 px below the last, full confidence, so a box's minY names its line.
    private func rows(_ texts: [String]) -> [Line] {
        texts.enumerated().map { ($0.element, CGRect(x: 10, y: CGFloat($0.offset * 30), width: 200, height: 20), 1) }
    }

    /// Like `rows(_:)`, each line with its own confidence.
    private func rows(_ items: [(String, Float)]) -> [Line] {
        items.enumerated().map { ($0.element.0, CGRect(x: 10, y: CGFloat($0.offset * 30), width: 200, height: 20), $0.element.1) }
    }

    /// What the text output reads and redacts: `OCR.perform` drops every line under the floor
    /// (blank or not) and keeps every line at or above it (blank or not), before redaction.
    private func textOutput(_ lines: [Line], _ r: Redactor, floor: Float = 0.5) -> (page: String, redacted: String) {
        let page = lines.filter { $0.confidence >= floor }.map(\.text).joined(separator: "\n")
        return (page, r.redact(page).text)
    }

    /// A redactor built from a rules file, as `--rules` builds one (custom rules plus builtins).
    private func redactor(_ rules: [[String: Any]]) throws -> Redactor {
        Redactor(customRules: try RuleFile.parse(try JSONSerialization.data(withJSONObject: rules)))
    }

    /// The line indexes with a box of any reason: the masked copy hides those lines.
    private func boxedIndexes(_ lines: [Line], _ r: Redactor, floor: Float = 0.5) -> Set<Int> {
        let boxes = Masker.flag(lines, redactor: r, minConfidence: floor)
        return Set(lines.indices.filter { i in boxes.contains { $0.rect == lines[i].bbox } })
    }

    /// The line indexes painted as redacted only (the hit, not a faint line's own box).
    private func redactedIndexes(_ lines: [Line], _ r: Redactor, floor: Float = 0.5) -> Set<Int> {
        let boxes = Masker.flag(lines, redactor: r, minConfidence: floor).filter { $0.reason == .redacted }
        return Set(lines.indices.filter { i in boxes.contains { $0.rect == lines[i].bbox } })
    }

    /// The property the mask keeps against the text output: every line the text output reads
    /// (at or above the floor, blank or not) and the mask leaves showing is, whole and in
    /// order, a line of the redacted text output. Returns the showing lines that are not, so
    /// empty means it holds. Ported from MaskSpanTests.
    private func leaks(_ lines: [Line], _ r: Redactor, floor: Float = 0.5) -> [Int] {
        let (page, red) = textOutput(lines, r, floor: floor)
        if red == page { return [] }
        let after = red.utf8.split(separator: 0x0A, omittingEmptySubsequences: false).map { Array($0) }
        let boxes = Masker.flag(lines, redactor: r, minConfidence: floor)
        var j = 0
        var bad: [Int] = []
        for i in lines.indices where lines[i].confidence >= floor && !boxes.contains(where: { $0.rect == lines[i].bbox }) {
            let want = Array(lines[i].text.utf8)
            var k = j
            while k < after.count, after[k] != want { k += 1 }
            if k == after.count { bad.append(i) } else { j = k + 1 }
        }
        return bad
    }

    // MARK: - the mask path with fence lines (as MaskFenceLayoutTests builds it)

    private func mono(_ text: String, row: Int, confidence: Float = 0.95) -> OCRLine {
        OCRLine(text: text, bbox: CGRect(x: 0, y: CGFloat(row * 20), width: max(8, CGFloat(text.count) * 8), height: 16),
                confidence: confidence, cellWidth: 8, cellVariation: 0.01)
    }

    /// The mask's boxes for these lines, read the way `mask` reads them: the layout pass and both
    /// plain passes at confidence 0, and the text output's own lines.
    private func maskBoxes(_ lines: [OCRLine], _ r: Redactor, floor: Float = 0.3) -> [MaskBox] {
        Masker.boxes(layout: Layout.render(lines), plain: [lines, lines],
                     textOutput: Layout.render(lines.filter { $0.confidence >= floor }),
                     redactor: r, minConfidence: floor)
    }

    private func boxedLines(_ boxes: [MaskBox], _ lines: [OCRLine]) -> Set<Int> {
        Set(lines.indices.filter { i in boxes.contains { Masker.covered(lines[i].bbox, by: $0.rect) } })
    }

    // MARK: - two or more blanks between the halves

    func testTwoEmptyBlanksBetweenHalvesArePainted() throws {
        let r = try redactor([["name": "MYCREDS", "pattern": #"creds-begin\n[0-9a-f]{20}"#]])
        let lines = rows(["intro", "creds-begin", "", "", hex, "outro"])
        XCTAssertEqual(redactedIndexes(lines, r), [1, 2, 3, 4], "both halves and both blank lines")
        XCTAssertEqual(boxedIndexes(lines, r), [1, 2, 3, 4], "nothing clean is painted")
    }

    /// The shape that is a real fail-open: Vision scores blank lines low, so the text output
    /// drops them and its page holds the two halves next to each other. The halves must be
    /// redacted boxes, not only the blanks' own low-confidence ones.
    func testTwoFaintBlanksBetweenHalvesArePaintedWhereTheTextOutputDropsThem() throws {
        let r = try redactor([["name": "MYCREDS", "pattern": #"creds-begin\n[0-9a-f]{20}"#]])
        let lines = rows([("intro", 1), ("creds-begin", 1), ("", 0.2), ("  ", 0.2), (hex, 1), ("outro", 1)])
        XCTAssertEqual(textOutput(lines, r).redacted, "intro\n[MYCREDS]\noutro", "the text output hides the hit")
        XCTAssertEqual(redactedIndexes(lines, r), [1, 2, 3, 4])
        XCTAssertEqual(leaks(lines, r), [])
    }

    /// Two blanks of different kinds, both at full confidence: the mask's page keeps them, so
    /// the text output does not redact here; the mask still paints the halves and every blank
    /// between them (the CHE-71 promise, the safe direction).
    func testMixedBlankKindsBetweenHalvesArePainted() throws {
        let r = try redactor([["name": "MYCREDS", "pattern": #"creds-begin\n[0-9a-f]{20}"#]])
        let blanks = ["", "   ", "\t", "\u{00A0}", "\u{3000}", "\r"]
        let texts = ["intro", "creds-begin"] + blanks + [hex, "outro"]
        let lines = rows(texts)
        // Intro at 0, the first half at 1, the blanks, the second half, then the outro.
        let want = Set(1...(2 + blanks.count))
        XCTAssertEqual(redactedIndexes(lines, r), want, "both halves and every blank kind between them")
        XCTAssertEqual(boxedIndexes(lines, r), want)
        // No `leaks` check here: the blanks are at full confidence, so the text output does not
        // redact and `leaks` would return [] before reading the mask. The equalities pin it.
    }

    // MARK: - a blank line at confidence 0 with the floor at 0 (the CS-48 hold)

    /// The held build ran the mask at floor 0. A blank line scored 0 is at the floor, so it is
    /// kept by `OCR.perform` and by `shown`; the blank-free reading is the only one that joins
    /// the halves, and it must still paint them.
    func testBlankLineAtConfidenceZeroAtFloorZeroIsPainted() throws {
        let r = try redactor([["name": "MYCREDS", "pattern": #"creds-begin\n[0-9a-f]{20}"#]])
        let lines = rows([("intro", 1), ("creds-begin", 1), ("", 0), (hex, 1), ("outro", 1)])
        XCTAssertEqual(redactedIndexes(lines, r, floor: 0), [1, 2, 3], "both halves and the blank between them")
    }

    /// The same floor, with a rule that names the blank line: the text output keeps the line at
    /// confidence 0 (0 is not under the floor), matches it, and the mask must paint it too.
    func testBlankLineAtConfidenceZeroAtFloorZeroWithARuleThatNamesItIsPainted() throws {
        let r = try redactor([["name": "MYCREDS", "pattern": #"creds-begin\n\n[0-9a-f]{20}"#]])
        let lines = rows([("intro", 1), ("creds-begin", 1), ("", 0), (hex, 1), ("outro", 1)])
        XCTAssertEqual(textOutput(lines, r, floor: 0).redacted, "intro\n[MYCREDS]\noutro", "the text output hides it")
        XCTAssertEqual(redactedIndexes(lines, r, floor: 0), [1, 2, 3])
        XCTAssertEqual(leaks(lines, r, floor: 0), [])
    }

    // MARK: - a blank next to a fence line (CHE-148)

    /// A secret wrapped over a blank line inside a fenced (monospace) run, so the first half
    /// sits right after the opening ``` line. `Layout.text` prints the fences, the rule consumes
    /// the blank, the text output redacts, and the mask must paint both halves and the blank.
    func testHitSplitByABlankInsideAFencedRunIsPainted() throws {
        let r = try redactor([["name": "MYCREDS", "pattern": #"creds-begin\n[^\n]*\n[0-9a-f]{20}"#]])
        let lines = [mono("creds-begin", row: 0), mono("", row: 1), mono(hex, row: 2), mono("tail99", row: 3)]
        // The text output's own render: `Layout.text` wraps the run in fence lines.
        let page = Layout.text(Layout.render(lines.filter { $0.confidence >= 0.3 }))
        let red = r.redact(page).text
        XCTAssertEqual(page, "```\ncreds-begin\n\n\(hex)\ntail99\n```", "the geometry fences the run")
        XCTAssertEqual(red, "```\n[MYCREDS]\ntail99\n```")
        XCTAssertEqual(boxedLines(maskBoxes(lines, r), lines), [0, 1, 2], "both halves and the blank, not the tail")
    }

    /// The same fenced run, with the blank under the floor: the text output drops it, its page
    /// holds the halves next to each other, and a plain two-line rule matches there. The mask
    /// must paint both halves, not only the blank's own low-confidence box.
    func testFaintBlankInsideAFencedRunIsPaintedWhereTheTextOutputDropsIt() throws {
        let r = try redactor([["name": "MYCREDS", "pattern": #"creds-begin\n[0-9a-f]{20}"#]])
        let lines = [mono("creds-begin", row: 0), mono("", row: 1, confidence: 0.2),
                     mono(hex, row: 2), mono("tail99", row: 3)]
        let page = Layout.text(Layout.render(lines.filter { $0.confidence >= 0.3 }))
        let red = r.redact(page).text
        XCTAssertEqual(page, "```\ncreds-begin\n\(hex)\ntail99\n```", "the text output drops the faint blank")
        XCTAssertEqual(red, "```\n[MYCREDS]\ntail99\n```")
        XCTAssertEqual(boxedLines(maskBoxes(lines, r), lines), [0, 1, 2], "both halves and the blank, not the tail")
    }

    // MARK: - a blank at a column break (two-pane layout)

    /// Two real columns. The left pane's last line is a blank, the right pane's first line is
    /// the second half: reading order puts the blank between the halves, and the rule names it.
    func testHitSplitByABlankAtAColumnBreakIsPainted() throws {
        let r = try redactor([["name": "MYCREDS", "pattern": #"creds-begin\n\n[0-9a-f]{20}"#]])
        func line(_ t: String, x: CGFloat, y: CGFloat, w: CGFloat) -> OCRLine {
            OCRLine(text: t, bbox: CGRect(x: x, y: y, width: w, height: 20), confidence: 0.95)
        }
        let lines: [OCRLine] = [
            line("left one", x: 10, y: 0, w: 200),
            line("creds-begin", x: 10, y: 30, w: 200),
            line("", x: 10, y: 60, w: 200),
            line(hex, x: 600, y: 0, w: 160),
            line("right two", x: 600, y: 30, w: 200),
            line("right three", x: 600, y: 60, w: 200),
        ]
        let sorted = Layout.sorted(lines)
        XCTAssertEqual(sorted.map(\.text).prefix(4), ["left one", "creds-begin", "", hex], "the blank sits at the break")
        let asRows: [Line] = sorted.map { ($0.text, $0.bbox, $0.confidence) }
        XCTAssertEqual(textOutput(asRows, r).redacted, "left one\n[MYCREDS]\nright two\nright three", "the text output hides it")
        XCTAssertEqual(redactedIndexes(asRows, r), [1, 2, 3], "both halves and the blank at the break")
        XCTAssertEqual(leaks(asRows, r), [])
        // Through the production pass too (its own sort and column split), as the faint-blank
        // variant below does, so a change to `readSorted` or the split fails here as well.
        let boxes = Masker.boxes(layout: [], plain: [lines], redactor: r, minConfidence: 0.5)
        let boxed = Set(lines.indices.filter { i in boxes.contains { Masker.covered(lines[i].bbox, by: $0.rect) } })
        XCTAssertEqual(boxed, [1, 2, 3], "both halves and the blank at the break, through Masker.boxes")
    }

    /// The same two panes, with the blank at the break under the floor: the text output drops
    /// it and sorts the left column's three remaining lines before the right column's, so its
    /// page holds the halves next to each other and a plain two-line rule redacts. The mask
    /// reads the page at 0.5 the same way and must paint both halves.
    func testFaintBlankAtAColumnBreakIsPaintedWhereTheTextOutputDropsIt() throws {
        let r = try redactor([["name": "MYCREDS", "pattern": #"creds-begin\n[0-9a-f]{20}"#]])
        func line(_ t: String, x: CGFloat, y: CGFloat, w: CGFloat, c: Float = 0.95) -> OCRLine {
            OCRLine(text: t, bbox: CGRect(x: x, y: y, width: w, height: 20), confidence: c)
        }
        let lines: [OCRLine] = [
            line("left one", x: 10, y: 0, w: 200),
            line("left two", x: 10, y: 30, w: 200),
            line("creds-begin", x: 10, y: 60, w: 200),
            line("", x: 10, y: 90, w: 200, c: 0.2),
            line(hex, x: 600, y: 0, w: 160),
            line("right two", x: 600, y: 30, w: 200),
            line("right three", x: 600, y: 60, w: 200),
        ]
        let shown = Layout.sorted(lines.filter { $0.confidence >= 0.5 })
        let page = shown.map(\.text).joined(separator: "\n")
        XCTAssertEqual(page, "left one\nleft two\ncreds-begin\n\(hex)\nright two\nright three",
                       "the blank was the left column's last line")
        XCTAssertEqual(r.redact(page).text, "left one\nleft two\n[MYCREDS]\nright two\nright three",
                       "the text output hides the hit")
        let boxes = Masker.boxes(layout: [], plain: [lines], redactor: r, minConfidence: 0.5)
        let boxed = Set(lines.indices.filter { i in boxes.contains { Masker.covered(lines[i].bbox, by: $0.rect) } })
        XCTAssertEqual(boxed, [2, 3, 4], "both halves and the blank at the break")
    }

    // MARK: - a hit wrapped over three lines with blanks between each

    func testThreeLineHitWithABlankBetweenEachLineIsPainted() throws {
        let r = try redactor([["name": "SPAN", "pattern": #"alpha\nbravo\ncharlie"#]])
        let lines = rows(["clean", "alpha", "", "bravo", "  ", "charlie", "after"])
        XCTAssertEqual(redactedIndexes(lines, r), [1, 2, 3, 4, 5], "every line of the hit and every blank")
        XCTAssertEqual(boxedIndexes(lines, r), [1, 2, 3, 4, 5], "the clean lines stay showing")
    }

    /// The same three-line hit with the blanks under the floor: the text output drops them and
    /// redacts; every line of the hit must be a redacted box, not only the blanks' own.
    func testThreeLineHitWithFaintBlanksBetweenEachLineIsPainted() throws {
        let r = try redactor([["name": "SPAN", "pattern": #"alpha\nbravo\ncharlie"#]])
        let lines = rows([("clean", 1), ("alpha", 1), ("", 0.2), ("bravo", 1), ("  ", 0.2), ("charlie", 1), ("after", 1)])
        XCTAssertEqual(textOutput(lines, r).redacted, "clean\n[SPAN]\nafter", "the text output hides the hit")
        XCTAssertEqual(redactedIndexes(lines, r), [1, 2, 3, 4, 5], "every line of the hit and every faint blank")
        XCTAssertEqual(boxedIndexes(lines, r), [1, 2, 3, 4, 5], "the clean lines stay showing")
        XCTAssertEqual(leaks(lines, r), [])
    }
}
