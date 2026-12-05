// Swift. CHE-139 and CHE-71 (CS-48) on the mask path: `Masker.flag` paints every line of a
// custom-rule hit that spans three or more OCR lines, and a two-line hit split by a blank OCR
// line, so the masked copy hides what the text redaction hides. Pure: no Vision, no images.
import XCTest
import CoreGraphics
@testable import CheapshotCore
@testable import CheapshotPortable

final class MaskSpanTests: XCTestCase {
    typealias Line = (text: String, bbox: CGRect, confidence: Float)

    /// One OCR line 30 px below the last, full confidence, so a box's minY names its line.
    private func rows(_ texts: [String]) -> [Line] {
        texts.enumerated().map { ($0.element, CGRect(x: 10, y: CGFloat($0.offset * 30), width: 200, height: 20), 1) }
    }

    /// Like `rows(_:)`, each line with its own confidence (the floor in `painted` is 0.5).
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

    /// The line indexes painted as redacted (minY / 30).
    private func painted(_ lines: [Line], _ r: Redactor) -> Set<Int> {
        Set(Masker.flag(lines, redactor: r, minConfidence: 0.5)
            .filter { $0.reason == .redacted }.map { Int($0.rect.minY) / 30 })
    }

    private let hex = "b1946ac924" + "92d2347f2a"

    // MARK: - CHE-139: a custom rule whose match spans 3 or more lines

    func testCustomRuleAcrossThreeLinesIsPainted() throws {
        let r = try redactor([["name": "SPAN", "pattern": #"alpha\nbravo\ncharlie"#]])
        let lines = rows(["clean top", "x alpha", "bravo", "charlie y", "clean bottom"])
        // The text path redacts it, and the page loses two lines doing so.
        XCTAssertEqual(r.redact(lines.map(\.text).joined(separator: "\n")).text, "clean top\nx [SPAN] y\nclean bottom")
        XCTAssertEqual(painted(lines, r), [1, 2, 3], "all three lines of the hit, and no clean line")
    }

    func testCustomRuleAcrossFourLinesIsPainted() throws {
        let r = try redactor([["name": "SPAN", "pattern": #"alpha\nbravo\ncharlie\ndelta"#]])
        let lines = rows(["clean top", "alpha", "bravo", "charlie", "delta tail", "clean bottom"])
        XCTAssertEqual(painted(lines, r), [1, 2, 3, 4])
    }

    func testCustomRuleOverTheWholePageIsPainted() throws {
        let r = try redactor([["name": "SPAN", "pattern": #"first\nsecond\nthird\nfourth"#]])
        let lines = rows(["first", "second", "third", "fourth"])
        XCTAssertEqual(r.redact(lines.map(\.text).joined(separator: "\n")).text, "[SPAN]")
        XCTAssertEqual(painted(lines, r), [0, 1, 2, 3])
    }

    func testTwoSeparateMultiLineHitsLeaveTheCleanLinesBetween() throws {
        let r = try redactor([["name": "SPAN", "pattern": #"alpha\nbravo\ncharlie"#]])
        let lines = rows(["clean 0", "alpha", "bravo", "charlie", "clean 4", "alpha", "bravo", "charlie", "clean 8"])
        XCTAssertEqual(painted(lines, r), [1, 2, 3, 5, 6, 7], "the clean lines between and around stay unpainted")
    }

    // MARK: - CHE-71 (CS-48): a two-line hit with a blank OCR line between its halves

    func testHitSplitByAnEmptyOCRLineIsPainted() throws {
        let r = try redactor([["name": "MYCREDS", "pattern": #"creds-begin\n[0-9a-f]{20}"#]])
        let lines = rows(["intro", "creds-begin", "", hex, "outro"])
        XCTAssertEqual(painted(lines, r), [1, 2, 3], "both halves and the blank line between them")
    }

    func testHitSplitByAWhitespaceOnlyOCRLineIsPainted() throws {
        let r = try redactor([["name": "MYCREDS", "pattern": #"creds-begin\n[0-9a-f]{20}"#]])
        let lines = rows(["intro", "creds-begin", "   ", hex, "outro"])
        XCTAssertEqual(painted(lines, r), [1, 2, 3])
    }

    /// A pair that meets only across a blank line is checked on its own, as a pair with
    /// nothing between already is: a rule anchored to the start and end of its input matches
    /// the two lines alone but not the page (no span on the page), and the pair is painted
    /// either way.
    func testBlankGapPairIsCheckedLikeAnAdjacentPair() throws {
        let r = try redactor([["name": "ANCHORED", "pattern": #"\Acreds-begin\n[0-9a-f]{20}\z"#]])
        XCTAssertEqual(painted(rows(["intro", "creds-begin", hex]), r), [1, 2], "adjacent: painted before this fix too")
        XCTAssertEqual(painted(rows(["intro", "creds-begin", "", hex]), r), [1, 2, 3], "across a blank line")
    }

    func testBlankLinesBetweenCleanLinesPaintNothing() throws {
        let r = try redactor([["name": "MYCREDS", "pattern": #"creds-begin\n[0-9a-f]{20}"#]])
        XCTAssertEqual(painted(rows(["intro", "", "middle", "   ", "outro"]), r), [])
    }

    func testBlankLineInsideAThreeLineHitIsPainted() throws {
        let r = try redactor([["name": "SPAN", "pattern": #"alpha\nbravo\ncharlie"#]])
        XCTAssertEqual(painted(rows(["clean", "alpha", "", "bravo", "charlie", "after"]), r), [1, 2, 3, 4])
    }

    func testAllBlankPagePaintsNothing() throws {
        let r = try redactor([["name": "SPAN", "pattern": #"alpha\nbravo\ncharlie"#]])
        XCTAssertEqual(painted(rows(["", "  ", ""]), r), [])
        XCTAssertEqual(painted([], r), [])
    }

    // MARK: - a line under the confidence floor between the lines of a hit (PR #66 review)

    /// The text output never sees a line under the floor, so a two-line rule matches across it
    /// there; the mask must paint both halves, not only the faint line (as `.lowConfidence`).
    func testTwoLineHitSplitByASubFloorLineIsPainted() throws {
        let r = try redactor([["name": "MYCREDS", "pattern": #"creds-begin\n[0-9a-f]{20}"#]])
        let lines = rows([("intro", 0.9), ("creds-begin", 0.9), ("~~", 0.2), (hex, 0.9), ("outro", 0.9)])
        XCTAssertEqual(textOutput(lines, r).redacted, "intro\n[MYCREDS]\noutro")
        XCTAssertEqual(painted(lines, r), [1, 2, 3], "both halves and the faint line between them")
    }

    /// Three-line rule with a faint line inside it, in each gap of the match.
    func testThreeLineHitWithASubFloorLineInsideIsPainted() throws {
        let r = try redactor([["name": "SPAN", "pattern": #"alpha\nbravo\ncharlie"#]])
        let first = rows([("clean", 1), ("alpha", 1), ("~~", 0.2), ("bravo", 1), ("charlie", 1), ("after", 1)])
        XCTAssertEqual(textOutput(first, r).redacted, "clean\n[SPAN]\nafter")
        XCTAssertEqual(painted(first, r), [1, 2, 3, 4])
        let second = rows([("clean", 1), ("alpha", 1), ("bravo", 1), ("|", 0.1), ("charlie", 1), ("after", 1)])
        XCTAssertEqual(textOutput(second, r).redacted, "clean\n[SPAN]\nafter")
        XCTAssertEqual(painted(second, r), [1, 2, 3, 4])
        // A faint line and a blank line under the floor in the same gap.
        let both = rows([("clean", 1), ("alpha", 1), ("", 0.1), ("~~", 0.2), ("bravo", 1), ("charlie", 1), ("after", 1)])
        XCTAssertEqual(textOutput(both, r).redacted, "clean\n[SPAN]\nafter")
        XCTAssertEqual(painted(both, r), [1, 2, 3, 4, 5])
    }

    /// A line exactly at the floor stays in the text output (`>=`), so it is not read past.
    func testALineAtTheFloorIsNotReadPast() throws {
        let r = try redactor([["name": "MYCREDS", "pattern": #"creds-begin\n[0-9a-f]{20}"#]])
        let lines = rows([("intro", 0.9), ("creds-begin", 0.9), ("~~", 0.5), (hex, 0.9), ("outro", 0.9)])
        XCTAssertEqual(textOutput(lines, r).redacted, textOutput(lines, r).page, "the text output hides nothing")
        XCTAssertEqual(painted(lines, r), [])
    }

    /// The backstop on the page the text output reads: only there does the 3-line hit match
    /// (the faint line breaks it on the real page), so a mapping that finds nothing paints
    /// every non-blank line, the faint one included.
    func testBackstopOnTheTextOutputPageWhenOnlyItRedacts() throws {
        let r = try redactor([["name": "SPAN", "pattern": #"alpha\nbravo\ncharlie"#]])
        let lines = rows([("clean", 1), ("alpha", 1), ("~~", 0.2), ("bravo", 1), ("charlie", 1), ("", 1), ("end", 1)])
        let real = lines.map(\.text).joined(separator: "\n")
        XCTAssertEqual(r.redact(real).text, real)
        XCTAssertEqual(textOutput(lines, r).redacted, "clean\n[SPAN]\n\nend")
        let ys = Set(Masker.flag(lines, redactor: r, minConfidence: 0.5, attribute: { _, _ in [] })
            .filter { $0.reason == .redacted }.map { Int($0.rect.minY) / 30 })
        XCTAssertEqual(ys, [0, 1, 2, 3, 4, 6])
    }

    // MARK: - a line under the floor that changes the reading order (PR #66 review, round 2)

    /// Two panes side by side, and one faint glyph (`||` at 0.1) in the gutter between them.
    /// The text output drops it before sorting, so the panes stay two columns and it reads
    /// `alpha\nbravo\ncharlie` down the left pane. The mask's passes read at 0, so the glyph
    /// bridges the gutter, `Layout.sorted` merges the panes into one column and reads row by
    /// row (`alpha`, `right pane one`, `bravo`, ...): no reading of those lines holds the hit
    /// unless the passes are also sorted without the faint line, or the text output's own
    /// lines are read.
    private let twoPanes: (all: [OCRLine], shown: [OCRLine]) = {
        func line(_ t: String, x: CGFloat, y: CGFloat, w: CGFloat, c: Float = 0.9) -> OCRLine {
            OCRLine(text: t, bbox: CGRect(x: x, y: y, width: w, height: 20), confidence: c)
        }
        let left = ["alpha", "bravo", "charlie", "left pane four"]
        let right = ["right pane one", "right pane two", "right pane three", "right pane four"]
        var all: [OCRLine] = []
        for i in 0..<4 {
            all.append(line(left[i], x: 10, y: CGFloat(i * 30), w: 390))
            all.append(line(right[i], x: 520, y: CGFloat(i * 30), w: 300))
        }
        all.append(line("||", x: 420, y: 200, w: 80, c: 0.1))
        return (all, all.filter { $0.confidence >= 0.3 })
    }()

    private func paintedTexts(_ boxes: [MaskBox], _ lines: [OCRLine]) -> Set<String> {
        Set(lines.filter { l in boxes.contains { $0.reason == .redacted && $0.rect == l.bbox } }.map(\.text))
    }

    func testFaintGlyphInTheGutterDoesNotHideAHitDownOnePane() throws {
        let r = try redactor([["name": "SPAN", "pattern": #"alpha\nbravo\ncharlie"#]])
        let (all, shown) = twoPanes
        // The geometry does what the test is about: the faint glyph merges the columns.
        XCTAssertEqual(Layout.sorted(shown).prefix(3).map(\.text), ["alpha", "bravo", "charlie"])
        XCTAssertEqual(Layout.sorted(all).prefix(3).map(\.text), ["alpha", "right pane one", "bravo"])
        XCTAssertFalse(r.redact(Layout.text(Layout.render(shown))).text.contains("bravo"), "the text output hides it")
        let boxes = Masker.boxes(layout: Layout.render(all), plain: [all, all], redactor: r, minConfidence: 0.3)
        XCTAssertTrue(paintedTexts(boxes, all).isSuperset(of: ["alpha", "bravo", "charlie"]), "\(paintedTexts(boxes, all).sorted())")
    }

    /// CHE-71: an unread box (empty text at confidence 0) in the gutter bridges the panes the
    /// same way, and at `--min-confidence 0` it is not under the floor, so the faint-line read
    /// never drops it. A plain pass that holds one is also read sorted without it.
    func testUnreadBoxInTheGutterDoesNotHideAHitDownOnePaneAtFloorZero() throws {
        let r = try redactor([["name": "SPAN", "pattern": #"alpha\nbravo\ncharlie"#]])
        let read = twoPanes.shown
        let unread = OCRLine(text: "", bbox: CGRect(x: 420, y: 200, width: 80, height: 20), confidence: 0)
        let all = read + [unread]
        XCTAssertEqual(Layout.sorted(all).prefix(3).map(\.text), ["alpha", "right pane one", "bravo"], "the box merges the panes")
        let boxes = Masker.boxes(layout: [], plain: [all], redactor: r, minConfidence: 0)
        XCTAssertTrue(paintedTexts(boxes, all).isSuperset(of: ["alpha", "bravo", "charlie"]), "\(paintedTexts(boxes, all).sorted())")
        XCTAssertTrue(boxes.contains(MaskBox(rect: unread.bbox, reason: .lowConfidence)), "the unread box is still painted")
    }

    /// Each fix on its own: the plain passes sorted without the faint line, the layout pass
    /// sorted without it, and the text output's own lines (`mask` hands `checked.lines` in).
    func testEachReadingOfTheTwoPanesFindsTheHitOnItsOwn() throws {
        let r = try redactor([["name": "SPAN", "pattern": #"alpha\nbravo\ncharlie"#]])
        let (all, shown) = twoPanes
        let want: Set<String> = ["alpha", "bravo", "charlie"]
        let plainOnly = Masker.boxes(layout: [], plain: [all], redactor: r, minConfidence: 0.3)
        XCTAssertTrue(paintedTexts(plainOnly, all).isSuperset(of: want), "plain: \(paintedTexts(plainOnly, all).sorted())")
        let layoutOnly = Masker.boxes(layout: Layout.render(all), plain: [], redactor: r, minConfidence: 0.3)
        XCTAssertTrue(paintedTexts(layoutOnly, all).isSuperset(of: want), "layout: \(paintedTexts(layoutOnly, all).sorted())")
        let textOnly = Masker.boxes(layout: [], plain: [], textOutput: Layout.render(shown), redactor: r, minConfidence: 0.3)
        XCTAssertTrue(paintedTexts(textOnly, all).isSuperset(of: want), "text output: \(paintedTexts(textOnly, all).sorted())")
    }

    /// The `shown` reading alone finds this one: the text output reads `header`, the blank line
    /// at the floor and the second `zz123`, so the lookbehind takes that `zz123`; with the
    /// faint first `zz123` in, or the blank line out, it takes nothing or the faint one.
    func testShownReadingFindsALookbehindAcrossAFaintLine() throws {
        let r = try redactor([["name": "TOK", "pattern": #"(?<=header\n\n)zz\d+"#]])
        let lines = rows([("header", 1), ("", 0.5), ("zz123", 0.2), ("zz123", 0.5)])
        XCTAssertEqual(textOutput(lines, r).redacted, "header\n\n[TOK]")
        XCTAssertTrue(painted(lines, r).contains(3), "\(painted(lines, r).sorted())")
    }

    /// The `shownNonBlank` reading alone finds this one. A blank OCR line in the mask's pass is
    /// not proof the text output's pass has it (it is a different Vision run, and Vision tends
    /// to score blank observations low), which is why the blank-free reading exists; with a
    /// faint line in the same gap, only the reading with both taken out puts the halves
    /// together. The text output of this exact pass would not redact it: over-paint, the safe
    /// direction, as with the blank-free reading.
    func testShownNonBlankReadingJoinsHalvesAcrossABlankAndAFaintLine() throws {
        let r = try redactor([["name": "MYCREDS", "pattern": #"creds-begin\n[0-9a-f]{20}"#]])
        let lines = rows([("intro", 1), ("creds-begin", 1), ("", 1), ("~~", 0.2), (hex, 1), ("outro", 1)])
        XCTAssertEqual(painted(lines, r), [1, 2, 3, 4])
    }

    /// The placeholder-line rule looks at neighbours in each reading that lost lines: here the
    /// hit's first line reads like its placeholder and a faint line sits after it, so in the
    /// text output's reading its neighbour is the painted `bravo`.
    func testPlaceholderLineNextToAHitAcrossAFaintLineIsPainted() throws {
        let r = try redactor([["name": "SPAN", "pattern": #"\[SPAN\]\nbravo\ncharlie"#]])
        let lines = rows([("[SPAN]", 1), ("~~", 0.2), ("bravo", 1), ("charlie", 1), ("tail", 1)])
        XCTAssertEqual(textOutput(lines, r).redacted, "[SPAN]\ntail")
        XCTAssertTrue(painted(lines, r).isSuperset(of: [0, 2, 3]), "\(painted(lines, r).sorted())")
        XCTAssertFalse(painted(lines, r).contains(4))
    }

    // MARK: - lining the redacted page up (spanLines)

    /// The same line above and below a hit, and the redacted page holds it once: it could be
    /// either one, so both are painted rather than trusting one guess.
    func testARepeatedLineNextToAHitIsPaintedWhicheverEndTheHitIsOn() throws {
        let tail = try redactor([["name": "SPAN", "pattern": #"alpha\nbravo\nxx"#]])
        let head = try redactor([["name": "SPAN", "pattern": #"xx\nalpha\nbravo"#]])
        let lines = rows(["xx", "alpha", "bravo", "xx"])
        XCTAssertTrue(painted(lines, tail).isSuperset(of: [1, 2, 3]), "the hit ends on the last xx")
        XCTAssertTrue(painted(lines, head).isSuperset(of: [0, 1, 2]), "the hit starts on the first xx")
    }

    /// The same line twice between the first and last change, the redacted page holding it
    /// once: it lines up either way, so both copies are painted, whichever one the hit took.
    func testARepeatedLineBetweenTwoHitsIsPaintedWhicheverCopyTheHitTook() throws {
        let three = { (n: String, a: String, b: String, c: String) -> [String: Any] in
            ["name": n, "pattern": a + #"\n"# + b + #"\n"# + c] }
        let lastCopy = try redactor([three("H1", "h1a", "h1b", "h1c"), three("SPAN", "alpha", "bravo", "xx"), three("Z", "z1", "z2", "z3")])
        let firstCopy = try redactor([three("H1", "h1a", "h1b", "h1c"), three("SPAN", "xx", "alpha", "bravo"), three("Z", "z1", "z2", "z3")])
        let texts = ["h1a", "h1b", "h1c", "xx", "alpha", "bravo", "xx", "z1", "z2", "z3"]
        XCTAssertEqual(lastCopy.redact(texts.joined(separator: "\n")).text, "[H1]\nxx\n[SPAN]\n[Z]")
        XCTAssertEqual(firstCopy.redact(texts.joined(separator: "\n")).text, "[H1]\n[SPAN]\nxx\n[Z]")
        XCTAssertTrue(painted(rows(texts), lastCopy).isSuperset(of: [4, 5, 6]), "\(painted(rows(texts), lastCopy).sorted())")
        XCTAssertTrue(painted(rows(texts), firstCopy).isSuperset(of: [3, 4, 5]), "\(painted(rows(texts), firstCopy).sorted())")
        XCTAssertEqual(leaks(texts, lastCopy), []); XCTAssertEqual(leaks(texts, firstCopy), [])
    }

    func testSpanLinesMarksOnlyTheChangedLines() {
        XCTAssertEqual(Masker.spanLines(["a", "b", "c", "d", "e"], "a\n[X]\ne"), [1, 2, 3])
        XCTAssertEqual(Masker.spanLines(["a", "b"], "a\nb"), [])
        XCTAssertEqual(Masker.spanLines(["a", "b", "c"], "[X]"), [0, 1, 2])
        // Same line count: line i is compared with line i, whatever the page size.
        XCTAssertEqual(Masker.spanLines(["a", "b", "c"], "a\n[X]\nc"), [1])
        XCTAssertEqual(Masker.spanLines(["x", "a", "x"], "x\n[X]\nx"), [1])
        let big = (0..<2001).map { "line \($0)" }
        XCTAssertEqual(Masker.spanLines(big, big.joined(separator: "\n")), [])
        // Fewer lines: the unchanged head is not lined up, only the rest.
        XCTAssertEqual(Masker.spanLines(big, big.dropLast().joined(separator: "\n")), [2000])
        XCTAssertEqual(Masker.spanLines(big, big.dropFirst().joined(separator: "\n")), [0], "the unchanged tail too")
        // Fewer lines, first and last changed, too big to line up (2001 x 2000 cells): every
        // line counts as touched.
        let wide = (["[X]"] + big[1...1998] + ["[Y]"]).joined(separator: "\n")
        XCTAssertEqual(Masker.spanLines(big, wide).count, 2001)
        // NFC and NFD twins are different lines.
        XCTAssertEqual(Masker.spanLines(["caf\u{00E9}", "b"], "cafe\u{0301}\nb"), [0])
        XCTAssertEqual(Masker.spanLines(["caf\u{00E9}", "b", "c"], "cafe\u{0301}\nb"), [0, 2])
    }

    /// The backstop's text comparison when the line count is unchanged: line for line.
    func testUnaccountedComparesLineForLineWhenTheCountIsUnchanged() throws {
        let r = try redactor([["name": "SPAN", "pattern": #"alpha\nbravo\ncharlie"#]])
        XCTAssertTrue(Masker.unaccounted(["a", "b", "c"], marked: [0], redactor: r, redacted: "[X]\nB\nc"),
                      "b is left showing but the redacted page has B there")
        XCTAssertFalse(Masker.unaccounted(["a", "b", "c"], marked: [0], redactor: r, redacted: "[X]\nb\nc"))
        // Same lines in a different order would pass a subsequence check from the wrong place.
        XCTAssertTrue(Masker.unaccounted(["a", "b", "c"], marked: [1], redactor: r, redacted: "c\n[X]\na"))
    }

    // MARK: - the backstop

    /// A span mapping that accounts for no line: the page still redacts, so every non-blank
    /// line is painted (and the blank one is not).
    func testBackstopPaintsEveryLineWhenTheMappingFindsNothing() throws {
        let r = try redactor([["name": "SPAN", "pattern": #"alpha\nbravo\ncharlie"#]])
        let lines = rows(["clean top", "alpha", "bravo", "charlie", "", "clean bottom"])
        let ys = Set(Masker.flag(lines, redactor: r, minConfidence: 0.5, attribute: { _, _ in [] })
            .filter { $0.reason == .redacted }.map { Int($0.rect.minY) / 30 })
        XCTAssertEqual(ys, [0, 1, 2, 3, 5])
    }

    /// The backstop on the blank-free page: a 3-line hit split by a blank line matches only
    /// there (the real page does not redact), so only that page's backstop can catch a mapping
    /// that finds nothing.
    func testBackstopOnTheBlankFreePageWhenOnlyItRedacts() throws {
        let r = try redactor([["name": "SPAN", "pattern": #"alpha\nbravo\ncharlie"#]])
        let lines = rows(["clean", "alpha", "", "bravo", "charlie", "end"])
        XCTAssertEqual(r.redact(lines.map(\.text).joined(separator: "\n")).text, lines.map(\.text).joined(separator: "\n"))
        let ys = Set(Masker.flag(lines, redactor: r, minConfidence: 0.5, attribute: { _, _ in [] })
            .filter { $0.reason == .redacted }.map { Int($0.rect.minY) / 30 })
        XCTAssertEqual(ys, [0, 1, 3, 4, 5])
    }

    /// The backstop on the real page: a rule that names the blank line matches only there (the
    /// blank-free page does not redact), so only that page's backstop can catch it.
    func testBackstopOnTheRealPageWhenOnlyItRedacts() throws {
        let r = try redactor([["name": "MYCREDS", "pattern": #"creds-begin\n\n[0-9a-f]{20}"#]])
        let lines = rows(["intro", "creds-begin", "", hex, "outro"])
        let blankFree = ["intro", "creds-begin", hex, "outro"].joined(separator: "\n")
        XCTAssertEqual(r.redact(blankFree).text, blankFree)
        let ys = Set(Masker.flag(lines, redactor: r, minConfidence: 0.5, attribute: { _, _ in [] })
            .filter { $0.reason == .redacted }.map { Int($0.rect.minY) / 30 })
        XCTAssertEqual(ys, [0, 1, 3, 4])
    }

    /// A span mapping that accounts for part of the hit: a rule still matches the lines left
    /// showing, so every non-blank line is painted.
    func testBackstopPaintsEveryLineWhenTheMappingMissesPartOfAHit() throws {
        let r = try redactor([["name": "SPAN", "pattern": #"alpha\nbravo\ncharlie"#]])
        let lines = rows(["clean top", "alpha", "bravo", "charlie", "clean bottom"])
        let ys = Set(Masker.flag(lines, redactor: r, minConfidence: 0.5, attribute: { _, _ in [2] })
            .filter { $0.reason == .redacted }.map { Int($0.rect.minY) / 30 })
        XCTAssertEqual(ys, [0, 1, 2, 3, 4])
    }

    func testUnaccountedComparesTextsNotCounts() throws {
        let r = try redactor([["name": "SPAN", "pattern": #"alpha\nbravo\ncharlie"#]])
        let lines = ["key", "alpha", "bravo", "charlie", "end"]
        let redacted = r.redact(lines.joined(separator: "\n")).text
        XCTAssertEqual(redacted, "key\n[SPAN]\nend")
        func check(_ marked: Set<Int>) -> Bool { Masker.unaccounted(lines, marked: marked, redactor: r, redacted: redacted) }
        XCTAssertTrue(check([]), "nothing marked")
        XCTAssertTrue(check([0]), "the whole hit still shows")
        // Part of the hit marked: the same one SPAN count either way, and blanking any line of
        // the span breaks the match, so only the text comparison sees that bravo still shows.
        XCTAssertTrue(check([1, 3]), "bravo is not in the redacted page")
        XCTAssertTrue(check([2]), "alpha and charlie are not in the redacted page")
        XCTAssertFalse(check([1, 2, 3]))
        XCTAssertFalse(check([0, 1, 2, 3]), "painting a clean line too is fine")
    }

    /// The first check: nothing marked, yet the page redacts differently. Here the redacted
    /// page holds every line plus one more, so the other two checks pass; only this one fires.
    func testUnaccountedWhenNothingIsMarked() throws {
        let r = try redactor([["name": "SPAN", "pattern": #"alpha\nbravo\ncharlie"#]])
        XCTAssertTrue(Masker.unaccounted(["a", "b"], marked: [], redactor: r, redacted: "a\nb\nc"))
        XCTAssertFalse(Masker.unaccounted(["a", "b"], marked: [1], redactor: r, redacted: "a\nb\nc"))
    }

    /// The third check: a line left showing that a rule matches on its own, with the marked
    /// lines blanked (here the mapping marks the wrong line for a single-line hit).
    func testUnaccountedCatchesARuleStillMatchingTheShowingLines() throws {
        let r = try redactor([["name": "WORD", "pattern": #"(?m)^zzsecret$"#]])
        let lines = ["zzsecret", "zzsecret"]
        // Redacted page as if only the second were hit: the first comes through "unchanged".
        XCTAssertTrue(Masker.unaccounted(lines, marked: [1], redactor: r, redacted: "zzsecret\n[WORD]"))
    }

    // MARK: - hits that need a blank OCR line (Fable review of the first fix)

    /// The property the mask keeps against the text output: every line the text output reads
    /// (at or above the floor, blank or not, as `OCR.perform` keeps them) and the mask leaves
    /// showing is, whole and in order, a line of the redacted text output. Returns the showing
    /// lines that are not, so empty means it holds. Built from the text output's own page
    /// (`textOutput`), not from the lines `flag` reads, so a line under the floor between the
    /// halves of a hit is read past here as the text output reads past it. Painted means any
    /// box, as the copy shows it. Compared on UTF-8 bytes, split on the "\n" byte, so NFC and
    /// NFD twins do not hide a difference. Ported from the review probe.
    private func leaks(_ lines: [Line], _ r: Redactor) -> [Int] {
        let (page, red) = textOutput(lines, r)
        if red == page { return [] }
        let after = red.utf8.split(separator: 0x0A, omittingEmptySubsequences: false).map { Array($0) }
        let p = Set(Masker.flag(lines, redactor: r, minConfidence: 0.5).map { Int($0.rect.minY) / 30 })
        var j = 0
        var bad: [Int] = []
        for i in lines.indices where lines[i].confidence >= 0.5 && !p.contains(i) {
            let want = Array(lines[i].text.utf8)
            var k = j
            while k < after.count, after[k] != want { k += 1 }
            if k == after.count { bad.append(i) } else { j = k + 1 }
        }
        return bad
    }

    private func leaks(_ texts: [String], _ r: Redactor) -> [Int] { leaks(rows(texts), r) }

    func testRuleThatNamesTheBlankLineIsPainted() throws {
        let r = try redactor([["name": "MYCREDS", "pattern": #"creds-begin\n\n[0-9a-f]{20}"#]])
        let texts = ["intro", "creds-begin", "", hex, "outro"]
        XCTAssertEqual(r.redact(texts.joined(separator: "\n")).text, "intro\n[MYCREDS]\noutro")
        XCTAssertTrue(painted(rows(texts), r).isSuperset(of: [1, 3]), "\(painted(rows(texts), r).sorted())")
        XCTAssertEqual(leaks(texts, r), [])
    }

    func testRuleOverAWhitespaceOnlyLineIsPainted() throws {
        let r = try redactor([["name": "MYCREDS", "pattern": #"creds-begin\n[ \t]*\n[0-9a-f]{20}"#]])
        let texts = ["intro", "creds-begin", "   ", hex, "outro"]
        XCTAssertEqual(r.redact(texts.joined(separator: "\n")).text, "intro\n[MYCREDS]\noutro")
        XCTAssertTrue(painted(rows(texts), r).isSuperset(of: [1, 3]), "\(painted(rows(texts), r).sorted())")
    }

    func testRuleOverOtherBlankKindsIsPainted() throws {
        let r = try redactor([["name": "MYCREDS", "pattern": #"creds-begin\n[\s 　]*\n[0-9a-f]{20}"#]])
        for (label, blank) in [("nbsp", "\u{00A0}"), ("ideographic", "\u{3000}"), ("tab", "\t"), ("cr", "\r")] {
            let texts = ["intro", "creds-begin", blank, hex, "outro"]
            XCTAssertNotEqual(r.redact(texts.joined(separator: "\n")).text, texts.joined(separator: "\n"), label)
            XCTAssertEqual(leaks(texts, r), [], "\(label): painted \(painted(rows(texts), r).sorted())")
        }
    }

    func testThreeLineRuleWithBlankLinesInThePatternIsPainted() throws {
        let r = try redactor([["name": "SPAN", "pattern": #"alpha\n\nbravo\n\ncharlie"#]])
        let texts = ["clean", "alpha", "", "bravo", "", "charlie", "after"]
        XCTAssertEqual(r.redact(texts.joined(separator: "\n")).text, "clean\n[SPAN]\nafter")
        XCTAssertTrue(painted(rows(texts), r).isSuperset(of: [1, 3, 5]), "\(painted(rows(texts), r).sorted())")
        XCTAssertFalse(painted(rows(texts), r).contains(0)); XCTAssertFalse(painted(rows(texts), r).contains(6))
    }

    func testRuleEndingOrStartingWithANewlineNextToABlankLineIsPainted() throws {
        let r = try redactor([["name": "SPAN", "pattern": #"alpha\nbravo\ncharlie\n"#]])
        let texts = ["top", "alpha", "bravo", "charlie", ""]
        XCTAssertEqual(r.redact(texts.joined(separator: "\n")).text, "top\n[SPAN]")
        XCTAssertTrue(painted(rows(texts), r).isSuperset(of: [1, 2, 3]), "\(painted(rows(texts), r).sorted())")
        let lead = try redactor([["name": "SPAN", "pattern": #"\nalpha\nbravo\ncharlie"#]])
        let led = ["", "alpha", "bravo", "charlie", "end"]
        XCTAssertEqual(lead.redact(led.joined(separator: "\n")).text, "[SPAN]\nend")
        XCTAssertTrue(painted(rows(led), lead).isSuperset(of: [1, 2, 3]), "\(painted(rows(led), lead).sorted())")
    }

    /// A one-line hit that looks back across a blank line, on a page another hit collapses (so
    /// the same-count whole-page check is skipped).
    func testLookbehindAcrossABlankLineOnACollapsedPageIsPainted() throws {
        let r = try redactor([["name": "SPAN", "pattern": #"alpha\nbravo\ncharlie"#],
                              ["name": "TOK", "pattern": #"(?<=header\n\n)zz\d+"#]])
        let texts = ["alpha", "bravo", "charlie", "mid", "header", "", "zz123"]
        XCTAssertEqual(r.redact(texts.joined(separator: "\n")).text, "[SPAN]\nmid\nheader\n\n[TOK]")
        XCTAssertEqual(painted(rows(texts), r).intersection([0, 1, 2, 6]), [0, 1, 2, 6], "\(painted(rows(texts), r).sorted())")
        XCTAssertFalse(painted(rows(texts), r).contains(3), "mid stays showing")
    }

    /// With the blank line taken out, an earlier rule matches across the gap and takes the later
    /// rule's first line; the real page has the three-line hit.
    func testHitOnTheRealPageThatTheBlankFreePageHidesIsPainted() throws {
        let r = try redactor([["name": "R1", "pattern": #"x\nalpha"#],
                              ["name": "SPAN", "pattern": #"alpha\nbravo\ncharlie"#]])
        let texts = ["x", "", "alpha", "bravo", "charlie", "end"]
        XCTAssertEqual(r.redact(texts.joined(separator: "\n")).text, "x\n\n[SPAN]\nend")
        XCTAssertTrue(painted(rows(texts), r).isSuperset(of: [2, 3, 4]), "\(painted(rows(texts), r).sorted())")
        XCTAssertFalse(painted(rows(texts), r).contains(5))
    }

    /// A hit line that reads exactly like the placeholder its match becomes.
    func testHitLineThatReadsLikeThePlaceholderIsPainted() throws {
        let r = try redactor([["name": "SPAN", "pattern": #"\[SPAN\]\nbravo\ncharlie"#]])
        let texts = ["[SPAN]", "bravo", "charlie", "tail"]
        XCTAssertEqual(r.redact(texts.joined(separator: "\n")).text, "[SPAN]\ntail")
        XCTAssertEqual(painted(rows(texts), r), [0, 1, 2])
    }

    /// A screenshot of output that already shows placeholders: the page keeps its line count,
    /// so lines are compared one to one and only the real hit is painted (as on main).
    func testPictureOfRedactedOutputPaintsOnlyTheRealHit() throws {
        let r = Redactor()
        var texts = (0..<12).map { "row \($0): user [EMAIL] signed in from [IPV4]" }
        texts[6] = "row 6: user bob@example.com signed in"
        XCTAssertEqual(painted(rows(texts), r), [6])
    }

    /// On a page that lost lines, a placeholder-looking line counts only next to a line a real
    /// hit painted: it does not spread from one placeholder line to the next.
    func testPlaceholderLinesDoNotChain() throws {
        let r = try redactor([["name": "SPAN", "pattern": #"alpha\nbravo\ncharlie"#]])
        let texts = ["row: [EMAIL]", "row: [EMAIL]", "alpha", "bravo", "charlie", "row: [EMAIL]", "row: [EMAIL]"]
        XCTAssertEqual(painted(rows(texts), r), [1, 2, 3, 4, 5])
    }

    /// Backstop check 3 marks the painted lines with a sentinel, not a blank line: a rule that
    /// tolerates whitespace would match across a blank line the real page never had.
    func testBackstopDoesNotInventAMatchAcrossAPaintedLine() throws {
        let r = try redactor([["name": "SPAN", "pattern": #"alpha\s+bravo\s+charlie"#]])
        let texts = ["alpha", "password: hunter2secret9", "bravo", "charlie", "clean"]
        XCTAssertEqual(painted(rows(texts), r), [1])
        XCTAssertFalse(Masker.unaccounted(["alpha", "x", "bravo", "charlie"], marked: [1], redactor: r,
                                          redacted: "alpha\n[X]\nbravo\ncharlie"))
        // A rule that really still matches the lines left showing still fires.
        XCTAssertTrue(Masker.unaccounted(["alpha", "bravo", "charlie", "x"], marked: [3], redactor: r,
                                         redacted: "alpha\nbravo\ncharlie\n[X]"))
        let gap = try redactor([["name": "GAP", "pattern": #"start\n\s*\nend"#]])
        XCTAssertFalse(Masker.unaccounted(["start", "x", "end"], marked: [1], redactor: gap, redacted: "start\n[X]\nend"))
    }

    // MARK: - property fuzz (ported from the review probe)

    private struct LCG {
        var s: UInt64
        mutating func next() -> UInt64 { s = s &* 6364136223846793005 &+ 1442695040888963407; return s >> 33 }
        mutating func pick<T>(_ a: [T]) -> T { a[Int(next() % UInt64(a.count))] }
    }

    private static let vocab = ["alpha", "bravo", "charlie", "delta", "x", "xx", "x", "ALPHA", "Bravo", "tail alpha",
                                "bravo head", "[SPAN]", "[R2]", "caf\u{00E9}", "cafe\u{0301}", "\u{200B}", "```", "~~~",
                                "password: hunter2secret9", "mail bob@example.com now", "header", "zz123", "clean"]
    private static let blanks = ["", "", " ", "\t", "\u{00A0}", "\r"]
    private static let patterns = [
        #"alpha\nbravo\ncharlie"#, #"alpha\nbravo"#, #"x\nalpha"#, #"bravo\n"#, #"\nbravo\ncharlie\n"#,
        #"(?s)alpha.*?charlie"#, #"(?m)^x$\n^xx$"#, #"xx\n(?:[^\n]*\n){1,3}?delta"#, #"alpha\s+bravo\s+charlie"#,
        #"x\nx"#, #"\[SPAN\]\nbravo\ncharlie"#, #"café\nalpha"#, #"(?<=header\n)zz\d+"#, #"delta\n(?=x)"#,
        #"clean\nclean\nclean"#, #"a\nb"#, #"password[^\n]*\nalpha\nbravo"#, #"(?-i)alpha\nbravo\ncharlie"#,
    ]
    /// Patterns that name a blank line.
    private static let blankPatterns = [
        #"alpha\n\nbravo"#, #"alpha\n\s*\nbravo\ncharlie"#, #"(?<=header\n\n)zz\d+"#, #"x\n[ \t]*\nxx\n[ \t]*\ndelta"#,
    ]

    /// Random pages under one or two random custom rules (plus the builtins); returns every page
    /// where `leaks` finds a showing line the text output hides. `faintOneIn` > 0 gives about
    /// one line in that many a confidence under the floor (the text output drops it, the mask
    /// reads it); the others land at, just above, or well above the floor.
    private func fuzz(seed: UInt64, cases: Int, withBlanks: Bool, patterns pool: [String],
                      words: [String] = MaskSpanTests.vocab, blankOneIn: Int = 4,
                      faintOneIn: Int = 0) throws -> [(texts: [String], conf: [Float], rules: [String], bad: [Int])] {
        var g = LCG(s: seed)
        var failures: [(texts: [String], conf: [Float], rules: [String], bad: [Int])] = []
        for _ in 0..<cases {
            let n = 1 + Int(g.next() % 9)
            var texts: [String] = []
            var conf: [Float] = []
            for _ in 0..<n {
                if withBlanks, g.next() % UInt64(blankOneIn) == 0 { texts.append(g.pick(Self.blanks)) } else { texts.append(g.pick(words)) }
                // No draw at all when faintOneIn is 0, so the older seeds make the same pages.
                if faintOneIn > 0, g.next() % UInt64(faintOneIn) == 0 { conf.append(g.pick([0, 0.2, 0.49])) }
                else if faintOneIn > 0 { conf.append(g.pick([0.5, 0.7, 1])) }
                else { conf.append(1) }
            }
            var pats = [g.pick(pool)]
            if g.next() % 2 == 0 { let p = g.pick(pool); if p != pats[0] { pats.append(p) } }
            let r = try redactor(pats.enumerated().map { ["name": $0.offset == 0 ? "SPAN" : "R2", "pattern": $0.element] })
            let bad = leaks(rows(Array(zip(texts, conf))), r)
            if !bad.isEmpty { failures.append((texts, conf, pats, bad)) }
        }
        return failures
    }

    func testFuzzPagesWithoutBlankLinesLeakNothing() throws {
        let f = try fuzz(seed: 139, cases: 2000, withBlanks: false, patterns: Self.patterns)
        for x in f.prefix(5) { print("leak: \(x.texts) conf \(x.conf) rules \(x.rules) showing \(x.bad)") }
        XCTAssertEqual(f.count, 0)
    }

    func testFuzzPagesWithBlankLinesLeakNothing() throws {
        let f = try fuzz(seed: 71, cases: 6000, withBlanks: true, patterns: Self.patterns)
        for x in f.prefix(5) { print("leak: \(x.texts) conf \(x.conf) rules \(x.rules) showing \(x.bad)") }
        XCTAssertEqual(f.count, 0)
    }

    func testFuzzRulesThatNameABlankLineLeakNothing() throws {
        let small = ["alpha", "bravo", "charlie", "x", "xx", "delta", "header", "zz123"]
        let pool = Self.blankPatterns + [#"alpha\nbravo\ncharlie"#, #"x\nalpha"#, #"alpha\nbravo\ncharlie\n"#, #"\nbravo\ncharlie\n"#,
                                         #"alpha\s+bravo\s+charlie"#, #"(?s)alpha.*?charlie"#, #"x\nxx\ndelta"#]
        let f = try fuzz(seed: 7139, cases: 3000, withBlanks: true, patterns: pool, words: small, blankOneIn: 3)
        for x in f.prefix(5) { print("leak: \(x.texts) conf \(x.conf) rules \(x.rules) showing \(x.bad)") }
        XCTAssertEqual(f.count, 0)
    }

    /// Lines under the confidence floor mixed in (PR #66 review): the oracle reads the page the
    /// text output reads, with those lines dropped, so a hit that only matches across a faint
    /// line is a leak unless the mask paints its lines.
    func testFuzzPagesWithLinesUnderTheFloorLeakNothing() throws {
        let small = ["alpha", "bravo", "charlie", "x", "xx", "delta", "header", "zz123", "~~", "clean"]
        var f = try fuzz(seed: 3066, cases: 4000, withBlanks: true, patterns: Self.patterns, faintOneIn: 3)
        f += try fuzz(seed: 6630, cases: 3000, withBlanks: true, patterns: Self.patterns + Self.blankPatterns,
                      words: small, blankOneIn: 4, faintOneIn: 3)
        f += try fuzz(seed: 139066, cases: 2000, withBlanks: false, patterns: Self.patterns, words: small, faintOneIn: 4)
        for x in f.prefix(5) { print("leak: \(x.texts) conf \(x.conf) rules \(x.rules) showing \(x.bad)") }
        XCTAssertEqual(f.count, 0)
    }
}

