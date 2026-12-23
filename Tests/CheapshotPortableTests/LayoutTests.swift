import XCTest
@testable import CheapshotPortable

final class LayoutTests: XCTestCase {
    /// A monospace line: 8 px per character, 16 px tall, top-left origin.
    func mono(_ text: String, x: CGFloat, y: CGFloat, cell: CGFloat = 8) -> OCRLine {
        OCRLine(text: text, bbox: CGRect(x: x, y: y, width: cell * CGFloat(text.count), height: 16), confidence: 0.95)
    }

    func testCellWidth() {
        XCTAssertEqual(Layout.cellWidth(mono("abcdefgh", x: 0, y: 0)), 8)
        XCTAssertNil(Layout.cellWidth(mono("ab", x: 0, y: 0)), "lines under 4 chars do not vote")
        XCTAssertNil(Layout.cellWidth(OCRLine(text: "abcd", bbox: .zero, confidence: 1)))
    }

    func testMonospaceBlockGetsIndentationAndFence() {
        let lines = [
            mono("def main():", x: 100, y: 0),
            mono("x = compute()", x: 132, y: 16),      // 4 cells in
            mono("return x", x: 132, y: 32),
            mono("print(main())", x: 100, y: 48),
        ]
        let r = Layout.render(lines)
        XCTAssertEqual(r.map(\.text), ["def main():", "    x = compute()", "    return x", "print(main())"])
        XCTAssertEqual(r.map(\.n), [1, 2, 3, 4])
        XCTAssertTrue(r.allSatisfy(\.fenced))
        XCTAssertEqual(Layout.text(r), "```\ndef main():\n    x = compute()\n    return x\nprint(main())\n```")
    }

    func testRunBoundsMatchFrozenMedianScan() {
        // A spread of 0.301 fails against 10 but passes against 10.2.
        // Exercise both median verdicts, a split and restart, and non-finite votes.
        // Boxes stay finite so the frozen geometry also applies off Apple platforms.
        let widths: [[CGFloat]] = [
            [10, 10.2, 10.301, 10, 10, 10, 10], [10, 10, 10.301, 10.4, 10.4],
            [10, 10.1, 10.2, 20, 20.1, 20.2, 10, 10, 10],
            [.infinity, .infinity, 8, 8, 8, .infinity],
            (0..<512).map { 8 + CGFloat(($0 * 97) % 101) / 1000 }
        ]
        for series in widths {
            let lines = series.enumerated().map { i, width in
                OCRLine(text: "line", bbox: CGRect(x: 0, y: CGFloat(i) * 16, width: 40, height: 16),
                        confidence: 1, cellWidth: width)
            }
            XCTAssertEqual(Layout.monospaceRuns(lines), LayoutMainCE8487D.monospaceRuns(lines))
        }
        // Positive width divided by four can round down to zero.
        let tiny = OCRLine(text: "line", bbox: CGRect(x: 0, y: 0, width: CGFloat.leastNonzeroMagnitude, height: 16),
                           confidence: 1)
        let small = Array(repeating: tiny, count: 4)
        XCTAssertEqual(Layout.monospaceRuns(small), LayoutMainCE8487D.monospaceRuns(small))
    }

    func testProportionalLinesAreNotFencedOrIndented() {
        // Widths vary far more than 8% per character.
        let lines = [
            OCRLine(text: "iiiiiiiiii", bbox: CGRect(x: 0, y: 0, width: 30, height: 16), confidence: 1),
            OCRLine(text: "WWWWWWWWWW", bbox: CGRect(x: 40, y: 16, width: 140, height: 16), confidence: 1),
            OCRLine(text: "Hello there", bbox: CGRect(x: 80, y: 32, width: 70, height: 16), confidence: 1),
        ]
        let r = Layout.render(lines)
        XCTAssertEqual(Layout.monospaceRuns(lines), [])
        XCTAssertEqual(r.map(\.text), ["iiiiiiiiii", "WWWWWWWWWW", "Hello there"])
        XCTAssertFalse(r.contains(where: \.fenced))
        XCTAssertEqual(Layout.text(r), "iiiiiiiiii\nWWWWWWWWWW\nHello there")
    }

    func testMixedProseThenCode() {
        let lines = [
            OCRLine(text: "Here is the fix:", bbox: CGRect(x: 0, y: 0, width: 90, height: 16), confidence: 1),
            OCRLine(text: "Apply it and rerun.", bbox: CGRect(x: 0, y: 16, width: 140, height: 16), confidence: 1),
            mono("$ swift test", x: 0, y: 40),
            mono("Executed 3 tests", x: 0, y: 56),
            mono("with 0 failures", x: 0, y: 72),
        ]
        let r = Layout.render(lines)
        XCTAssertEqual(Layout.monospaceRuns(Layout.sorted(lines)), [2..<5])
        XCTAssertEqual(r.map(\.fenced), [false, false, true, true, true])
        XCTAssertEqual(Layout.text(r), "Here is the fix:\nApply it and rerun.\n```\n$ swift test\nExecuted 3 tests\nwith 0 failures\n```")
    }

    func testShortLinesJoinARunWithoutVoting() {
        let lines = [
            mono("import Foundation", x: 0, y: 0),
            mono("}", x: 0, y: 16),
            mono("func a() {}", x: 0, y: 32),
            mono("func b() {}", x: 0, y: 48),
        ]
        XCTAssertEqual(Layout.monospaceRuns(lines), [0..<4])
    }

    func testTwoVotingLinesAreNotARun() {
        let lines = [mono("func a() {}", x: 0, y: 0), mono("func b() {}", x: 0, y: 16)]
        XCTAssertEqual(Layout.monospaceRuns(lines), [])
    }

    func testSortedTopToBottomThenLeftToRight() {
        let lines = [
            mono("third", x: 0, y: 40),
            mono("first-right", x: 200, y: 2),
            mono("first-left", x: 0, y: 0),
            mono("second", x: 0, y: 20),
        ]
        XCTAssertEqual(Layout.sorted(lines).map(\.text), ["first-left", "first-right", "second", "third"])
        XCTAssertEqual(Layout.render(lines).map(\.n), [1, 2, 3, 4])
    }

    func testIndentIsCapped() {
        let lines = [mono("aaaa", x: 0, y: 0), mono("bbbb", x: 8 * 100, y: 16), mono("cccc", x: 0, y: 32)]
        XCTAssertEqual(Layout.render(lines)[1].text, String(repeating: " ", count: 40) + "bbbb")
    }

    func testEmpty() {
        XCTAssertEqual(Layout.render([]), [])
        XCTAssertEqual(Layout.text([]), "")
    }

    // MARK: - Fix round 1: proportional prose, sort order, trailing short lines

    /// A proportional line: `cell` is the font's measured average character width.
    func prose(_ cell: CGFloat, x: CGFloat, y: CGFloat, chars: Int = 64) -> OCRLine {
        OCRLine(text: String(repeating: "a", count: chars),
                bbox: CGRect(x: x, y: y, width: cell * CGFloat(chars), height: 16),
                confidence: 1)
    }

    /// Per-line cell widths measured with CoreText at 14pt in a 460pt column. Long prose lines
    /// converge on the font's average character width, so a loose tolerance fences paragraphs.
    func column(_ cells: [CGFloat], x: CGFloat = 0) -> [OCRLine] {
        cells.enumerated().map { i, c in prose(c, x: x, y: CGFloat(i) * 16) }
    }

    func testRealProseIsNotFenced() {
        for (font, cells) in [("Helvetica", [6.48, 6.22, 6.25, 6.03, 6.10] as [CGFloat]),
                              ("SF", [6.76, 6.55, 6.37, 6.59, 6.44, 6.17]),
                              ("Times", [5.93, 5.58, 5.70, 5.41, 5.72])] {
            let lines = column(cells)
            XCTAssertEqual(Layout.monospaceRuns(lines), [], "\(font) prose was read as a monospace run")
            XCTAssertFalse(Layout.text(Layout.render(lines)).contains("```"), "\(font) prose was fenced")
        }
    }

    func testStaggeredChatLinesAreNotIndented() {
        let cells: [CGFloat] = [6.11, 6.56, 6.20]
        let xs: [CGFloat] = [320, 360, 330]
        let lines = (0..<3).map { prose(cells[$0], x: xs[$0], y: CGFloat($0) * 16) }
        let r = Layout.render(lines)
        XCTAssertFalse(r.contains(where: \.fenced))
        XCTAssertFalse(r.contains { $0.text.hasPrefix(" ") }, "proportional UI text got spurious indentation")
        XCTAssertEqual(r.map(\.text), lines.map(\.text))
    }

    /// Deterministic shuffle, so a failure is reproducible.
    struct LCG: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state
        }
    }

    func testSortedIsATotalOrderOnDenseInput() {
        // Rows 7 px apart with a 16 px line height: under half a line, which the old
        // tolerance-based comparator could not order transitively.
        let lines = (0..<200).map { i in
            OCRLine(text: "line \(i)",
                    bbox: CGRect(x: 1000 - CGFloat(i), y: CGFloat(i) * 7, width: 48, height: 16),
                    confidence: 1)
        }
        var outputs: [[CGFloat]] = []
        for seed in [1, 99, 123_456] as [UInt64] {
            var g = LCG(state: seed)
            let s = Layout.sorted(lines.shuffled(using: &g))
            let rows = s.map { Int(($0.bbox.minY / 16).rounded()) }
            XCTAssertEqual(rows, rows.sorted(), "quantized rows came back out of order for seed \(seed)")
            for (a, b) in zip(s, s.dropFirst()) {
                XCTAssertGreaterThanOrEqual(b.bbox.minY, a.bbox.minY - 16, "dropped more than one row backwards")
            }
            outputs.append(s.map(\.bbox.minY))
        }
        XCTAssertEqual(outputs[0], outputs[1], "sort order depends on input order")
        XCTAssertEqual(outputs[1], outputs[2], "sort order depends on input order")
    }

    /// Two genuine columns, 280 px of white space apart and offset by half a line. They are two
    /// panes, so they read column-major: the whole left column, then the whole right one. The
    /// row-quantization guard this case used to carry now lives in the overlapping variant below,
    /// where the spans really are one column.
    func testTwoColumnsOffsetByHalfALine() {
        let pitch: CGFloat = 18
        let a = [0, 18, 36, 54].map { y in
            OCRLine(text: "A\(y)", bbox: CGRect(x: 0, y: CGFloat(y), width: 120, height: pitch), confidence: 1)
        }
        let b = [9, 27, 45].map { y in
            OCRLine(text: "B\(y)", bbox: CGRect(x: 400, y: CGFloat(y), width: 120, height: pitch), confidence: 1)
        }
        let s = Layout.sorted(a + b)
        XCTAssertEqual(s.map(\.text), ["A0", "A18", "A36", "A54", "B9", "B27", "B45"],
                       "two disjoint columns did not read column-major")
    }

    /// The same fixture with the right block moved inside the left block's span: one column, so
    /// the rows interleave and the quantized total order still has to hold.
    func testOverlappingColumnsKeepRowQuantization() {
        let pitch: CGFloat = 18
        let a = [0, 18, 36, 54].map { y in
            OCRLine(text: "A\(y)", bbox: CGRect(x: 0, y: CGFloat(y), width: 120, height: pitch), confidence: 1)
        }
        let b = [9, 27, 45].map { y in
            OCRLine(text: "B\(y)", bbox: CGRect(x: 100, y: CGFloat(y), width: 120, height: pitch), confidence: 1)
        }
        XCTAssertEqual(Layout.columns(a + b).count, 1, "overlapping spans were split into columns")
        let s = Layout.sorted(a + b)
        let rows = s.map { Int(($0.bbox.minY / pitch).rounded()) }
        XCTAssertEqual(rows, rows.sorted(), "the two blocks did not group by quantized row")
        for i in s.indices {
            for j in s.indices where j > i {
                XCTAssertGreaterThanOrEqual(s[j].bbox.minY, s[i].bbox.minY - pitch,
                                            "line \(s[j].text) came more than one row above \(s[i].text)")
            }
        }
    }

    func testTrailingFarLeftLabelStaysOutOfTheRun() {
        let lines = [
            mono("let a = compute()", x: 200, y: 0),
            mono("let b = a + 1", x: 200, y: 16),
            mono("return b", x: 200, y: 32),
            mono("OK", x: 0, y: 48),
        ]
        XCTAssertEqual(Layout.monospaceRuns(lines), [0..<3])
        let r = Layout.render(lines)
        XCTAssertEqual(r.map(\.text), ["let a = compute()", "let b = a + 1", "return b", "OK"])
        XCTAssertEqual(r.map(\.fenced), [true, true, true, false])
    }

    func testTrailingAlignedBraceJoinsTheRun() {
        let lines = [
            mono("func f() {", x: 200, y: 0),
            mono("let x = 1", x: 200, y: 16),
            mono("return x", x: 200, y: 32),
            mono("}", x: 200, y: 48),
        ]
        XCTAssertEqual(Layout.monospaceRuns(lines), [0..<4])
        let r = Layout.render(lines)
        XCTAssertTrue(r.allSatisfy(\.fenced))
        XCTAssertEqual(r.map(\.text), ["func f() {", "let x = 1", "return x", "}"])
    }

    func testGutterDigitsDoNotShiftIndent() {
        var lines: [OCRLine] = []
        for (i, code) in ["let a = 1", "let b = 2", "let c = 3"].enumerated() {
            let y = CGFloat(i) * 16
            lines.append(mono("\(i + 1)", x: 0, y: y))
            lines.append(mono(code, x: 30, y: y))
        }
        XCTAssertEqual(Layout.monospaceRuns(Layout.sorted(lines)), [1..<6],
                       "a gutter digit left of the code split the run instead of riding along")
        let r = Layout.render(lines)
        let code = r.filter { $0.text.contains("let") }
        XCTAssertEqual(code.map(\.text), ["let a = 1", "let b = 2", "let c = 3"])
        XCTAssertFalse(r.contains { $0.text.hasPrefix(" ") }, "gutter digits shifted the block")
        // The run opens at its first voter, so only the leading digit stays outside it; the
        // interleaved digits are fenced with the code they number.
        XCTAssertEqual(r.map(\.fenced), [false, true, true, true, true, true],
                       "an interleaved gutter digit was not fenced with its code")
        XCTAssertEqual(Layout.text(r).components(separatedBy: "```").count - 1, 2,
                       "expected one fenced block over the whole numbered listing")
    }

    func testNonFiniteBoxDoesNotTrapTheSort() {
        let lines = [
            OCRLine(text: "nan box", bbox: CGRect(x: 0, y: CGFloat.nan, width: CGFloat.nan, height: CGFloat.nan), confidence: 0.9),
            mono("second line", x: 0, y: 0),
        ]
        XCTAssertEqual(Layout.render(lines).first?.text, "second line", "a non-finite row sorts last")
    }

    /// A finite coordinate past the Int range used to trap the same way a NaN did (CHE-179):
    /// `(y / pitch).rounded()` is finite, so the NaN guard let it through to `Int(_:)`. Such a row
    /// now sorts after every in-range row (or before, when it is that far up) and still ahead of
    /// a non-finite row, so the order stays total.
    func testFiniteRowPastIntRangeDoesNotTrapTheSort() {
        let lines = [
            OCRLine(text: "far below", bbox: CGRect(x: 0, y: 1e300, width: 40, height: 16), confidence: 0.9),
            OCRLine(text: "nan box", bbox: CGRect(x: 0, y: CGFloat.nan, width: CGFloat.nan, height: CGFloat.nan), confidence: 0.9),
            OCRLine(text: "top", bbox: CGRect(x: 0, y: 0, width: 24, height: 16), confidence: 0.9),
            OCRLine(text: "far above", bbox: CGRect(x: 0, y: -1e300, width: 40, height: 16), confidence: 0.9),
        ]
        XCTAssertEqual(Layout.render(lines).map(\.text), ["far above", "top", "far below", "nan box"])
    }

    /// The indent had the same trap (CHE-179): a left edge so far right that the cell count is
    /// past the Int range is finite, so it reached `Int(_:)`. It now caps at `maxIndent` like any
    /// other deep indent.
    func testFiniteIndentPastIntRangeDoesNotTrap() {
        let far = OCRLine(text: "far right", bbox: CGRect(x: 1e300, y: 32, width: 72, height: 16), confidence: 0.95)
        let lines = [
            mono("def main():", x: 0, y: 0),
            mono("x = compute()", x: 0, y: 16),
            far,
            mono("print(main())", x: 0, y: 48),
        ]
        let r = Layout.render(lines, runs: [0..<4])
        XCTAssertEqual(r.map { $0.text.trimmingCharacters(in: .whitespaces) },
                       ["def main():", "x = compute()", "far right", "print(main())"])
        XCTAssertEqual(r[2].text, String(repeating: " ", count: Layout.maxIndent) + "far right",
                       "an indent past the Int range caps at maxIndent")
    }

    /// A finite row can divide out to infinity when the pitch is under 1 (Neon on #99): such a
    /// row still sorts at its end of the page, not with the NaN rows.
    func testFiniteRowThatOverflowsTheDivisionKeepsItsEnd() {
        let lines = [
            OCRLine(text: "nan box", bbox: CGRect(x: 0, y: CGFloat.nan, width: CGFloat.nan, height: CGFloat.nan), confidence: 0.9),
            OCRLine(text: "far below", bbox: CGRect(x: 10, y: 1e308, width: 40, height: 0.5), confidence: 0.9),
            OCRLine(text: "top", bbox: CGRect(x: 0, y: 0, width: 24, height: 0.5), confidence: 0.9),
            OCRLine(text: "far above", bbox: CGRect(x: 0, y: -1e308, width: 40, height: 0.5), confidence: 0.9),
        ]
        XCTAssertEqual(Layout.render(lines).map(\.text), ["far above", "top", "far below", "nan box"])
    }

    /// Two finite edges far enough apart overflow the cell count to infinity (Neon on #99). The
    /// far line still caps at maxIndent instead of dropping to no indent.
    func testFiniteIndentThatOverflowsCapsAtMaxIndent() {
        let far = OCRLine(text: "far right", bbox: CGRect(x: 1e308, y: 32, width: 72, height: 16), confidence: 0.95)
        let lines = [
            mono("def main():", x: -1e308, y: 0),
            mono("x = compute()", x: 0, y: 16),
            far,
            mono("print(main())", x: 0, y: 48),
        ]
        let r = Layout.render(lines, runs: [0..<4])
        XCTAssertEqual(r[2].text, String(repeating: " ", count: Layout.maxIndent) + "far right",
                       "an indent that overflows to infinity caps at maxIndent")
    }

    /// A non-finite origin on a line the run holds used to trap: `Int(_:)` on a NaN indent is a
    /// crash, not a wrong number. The line rides along with no indent.
    func testNonFiniteOriginInsideARunIndentsAtZero() {
        let lines = [
            mono("def main():", x: 0, y: 0),
            mono("x = compute()", x: 0, y: 16),
            OCRLine(text: "nan origin", bbox: CGRect(x: CGFloat.nan, y: 32, width: CGFloat.nan, height: 16), confidence: 0.9),
            mono("print(main())", x: 0, y: 48),
        ]
        let r = Layout.render(lines)
        XCTAssertEqual(r.map(\.text), ["def main():", "x = compute()", "nan origin", "print(main())"])
        XCTAssertTrue(r.allSatisfy(\.fenced), "the non-finite line sits inside the run")
    }

    /// The run's left edge comes from its voters, and a voter with a non-finite left edge must
    /// not poison it: `[CGFloat].min()` keeps a leading NaN, and then every indent in the run
    /// divides by NaN and lands at zero. The block's real lines keep their indentation; only the
    /// broken line rides at zero.
    func testNonFiniteVoterDoesNotZeroTheRunsIndent() {
        let lines = [
            OCRLine(text: "nan voter", bbox: CGRect(x: CGFloat.nan, y: 0, width: 72, height: 16),
                    confidence: 0.9, cellWidth: 8),
            mono("def main():", x: 100, y: 16),
            mono("x = compute()", x: 132, y: 32),      // 4 cells in
            mono("return x", x: 132, y: 48),
        ]
        XCTAssertNotNil(Layout.vote(lines[0]), "precondition: the non-finite line votes")
        XCTAssertEqual(Layout.monospaceRuns(Layout.sorted(lines)), [0..<4], "precondition: one run over all four")
        let r = Layout.render(lines)
        XCTAssertEqual(r.map(\.text), ["nan voter", "def main():", "    x = compute()", "    return x"],
                       "a NaN voter's left edge zeroed the whole run's indentation")
        XCTAssertTrue(r.allSatisfy(\.fenced))
    }

    /// When every voter has a non-finite left edge the run has no usable origin at all, and then
    /// no line in it gets an indent: a finite interior line must not be measured from x = 0 and
    /// handed minX / cell spaces. It stays fenced, at zero.
    func testRunWithNoFiniteVoterEdgeIndentsNothing() {
        func nanVoter(_ y: CGFloat) -> OCRLine {
            OCRLine(text: "nan voter", bbox: CGRect(x: CGFloat.nan, y: y, width: 72, height: 16),
                    confidence: 0.9, cellWidth: 8)
        }
        let lines = [nanVoter(0), nanVoter(16), mono("}", x: 100, y: 32), nanVoter(48)]
        XCTAssertEqual(Layout.monospaceRuns(Layout.sorted(lines)), [0..<4], "precondition: one run over all four")
        let r = Layout.render(lines)
        XCTAssertEqual(r.map(\.text), ["nan voter", "nan voter", "}", "nan voter"],
                       "a finite line inside a run with no finite voter edge was indented from x = 0")
        XCTAssertTrue(r.allSatisfy(\.fenced))
    }

    func testRenderWithExplicitRunsIgnoresDetection() {
        // Proportional-looking widths: monospaceRuns would find nothing here.
        let lines = [
            OCRLine(text: "a heading in prose", bbox: CGRect(x: 0, y: 0, width: 140, height: 16), confidence: 0.9),
            OCRLine(text: "func f() {", bbox: CGRect(x: 40, y: 16, width: 96, height: 16), confidence: 0.9),
            OCRLine(text: "return 1", bbox: CGRect(x: 56, y: 32, width: 61, height: 16), confidence: 0.9),
            OCRLine(text: "}", bbox: CGRect(x: 40, y: 48, width: 8, height: 16), confidence: 0.9),
            OCRLine(text: "more prose after it", bbox: CGRect(x: 0, y: 64, width: 210, height: 16), confidence: 0.9),
        ]
        XCTAssertEqual(Layout.monospaceRuns(lines), [], "precondition: detection finds no run here")
        let r = Layout.render(lines, runs: [1..<4])
        XCTAssertEqual(r.map(\.fenced), [false, true, true, true, false])
        XCTAssertEqual(r.map(\.n), [1, 2, 3, 4, 5])
        XCTAssertEqual(r[2].text, "  return 1", "indent still comes from the run's own cell width")
    }

    // MARK: - Task 10b: monospace evidence from Vision word boxes

    /// A line carrying word-box evidence: `cell` is both the box's width/count cell and the
    /// measured median per-word cell, `cv` the coefficient of variation across its words.
    func measured(_ text: String, x: CGFloat, y: CGFloat, cell: CGFloat = 8, cv: CGFloat) -> OCRLine {
        OCRLine(text: text, bbox: CGRect(x: x, y: y, width: cell * CGFloat(text.count), height: 16),
                confidence: 0.95, cellWidth: cell, cellVariation: cv)
    }

    func testWordVariationVetoesAVote() {
        let text = String(repeating: "a", count: 20)
        func varying(_ cvs: [CGFloat]) -> [OCRLine] {
            cvs.enumerated().map { i, cv in measured(text, x: 0, y: CGFloat(i) * 16, cv: cv) }
        }
        XCTAssertEqual(Layout.monospaceRuns(varying([0.02, 0.20, 0.02])), [],
                       "a line whose words vary too much must not vote, leaving two voters")
        XCTAssertEqual(Layout.monospaceRuns(varying([0.02, 0.05, 0.02])), [0..<3])
    }

    func testCellWidthFieldWins() {
        let text = String(repeating: "a", count: 20)
        let box = CGRect(x: 0, y: 0, width: 200, height: 16)
        XCTAssertEqual(Layout.cellWidth(OCRLine(text: text, bbox: box, confidence: 1, cellWidth: 8.0)), 8.0,
                       "the measured per-word cell beats the naive width/count estimate")
        XCTAssertEqual(Layout.cellWidth(OCRLine(text: text, bbox: box, confidence: 1)), 10)
        XCTAssertNil(Layout.cellWidth(OCRLine(text: "ab", bbox: box, confidence: 1, cellWidth: 8.0)),
                     "lines under 4 chars still do not vote")
    }

    func testProseWithHighVariationNeverFences() {
        // Naive cells within 1.3% of each other: tight enough for any tolerance on its own.
        let cells: [CGFloat] = [6.40, 6.44, 6.48, 6.45, 6.42]
        let cvs: [CGFloat] = [0.12, 0.15, 0.18, 0.13, 0.16]
        let text = String(repeating: "a", count: 60)
        let lines: [OCRLine] = (0..<5).map { (i: Int) -> OCRLine in
            let y: CGFloat = CGFloat(i) * 16
            let w: CGFloat = cells[i] * 60
            let box = CGRect(x: CGFloat(0), y: y, width: w, height: CGFloat(16))
            return OCRLine(text: text, bbox: box, confidence: 1, cellWidth: cells[i], cellVariation: cvs[i])
        }
        XCTAssertEqual(Layout.monospaceRuns(lines), [], "proportional words must not form a run")
        XCTAssertFalse(Layout.text(Layout.render(lines)).contains("```"), "prose was fenced")
    }

    func testNilFieldsKeepOldBehaviour() {
        let lines = [
            mono("def main():", x: 100, y: 0),
            mono("x = compute()", x: 132, y: 16),      // 4 cells in
            mono("return x", x: 132, y: 32),
            mono("print(main())", x: 100, y: 48),
        ]
        XCTAssertTrue(lines.allSatisfy { $0.cellWidth == nil && $0.cellVariation == nil })
        let r = Layout.render(lines)
        XCTAssertEqual(r.map(\.text), ["def main():", "    x = compute()", "    return x", "print(main())"])
        XCTAssertTrue(r.allSatisfy(\.fenced))
        XCTAssertEqual(Layout.text(r), "```\ndef main():\n    x = compute()\n    return x\nprint(main())\n```")
    }

    // MARK: - Fix round 2: column-aware reading order

    /// A line with an explicit horizontal span, so a fixture can place panes precisely. Passing
    /// `cv` also gives the line word-box evidence, with the box's own width/count as the cell.
    func pane(_ text: String, x: CGFloat, width: CGFloat, y: CGFloat, cv: CGFloat? = nil) -> OCRLine {
        OCRLine(text: text, bbox: CGRect(x: x, y: y, width: width, height: 16), confidence: 1,
                cellWidth: cv == nil ? nil : width / CGFloat(text.count), cellVariation: cv)
    }

    func testDisjointColumnsReadColumnMajor() {
        // Two panes 300 px apart. A's cell is 15 px, B's 20 px, so the two blocks are also two
        // separate runs once the order stops interleaving them.
        let a = (0..<4).map { i in pane(String(repeating: "a", count: 20), x: 0, width: 300, y: CGFloat(i) * 16) }
        let b = (0..<4).map { i in pane(String(repeating: "b", count: 15), x: 600, width: 300, y: CGFloat(i) * 16) }
        var interleaved: [OCRLine] = []
        for i in 0..<4 { interleaved.append(a[i]); interleaved.append(b[i]) }
        let s = Layout.sorted(interleaved)
        XCTAssertEqual(s.map { $0.bbox.minX }, [0, 0, 0, 0, 600, 600, 600, 600],
                       "columns did not read left to right, whole column first")
        XCTAssertEqual(s.map { $0.bbox.minY }, [0, 16, 32, 48, 0, 16, 32, 48],
                       "rows inside a column came back out of order")
        XCTAssertEqual(Layout.monospaceRuns(s), [0..<4, 4..<8])
    }

    func testOverlappingSpansKeepRowOrder() {
        // Chat bubbles: the right bubble starts inside the left bubble's span, so this is one
        // column and the transcript keeps its row order.
        let lines = [
            pane("left one", x: 0, width: 500, y: 0),
            pane("right one", x: 300, width: 500, y: 20),
            pane("left two", x: 0, width: 500, y: 40),
        ]
        XCTAssertEqual(Layout.columns(lines).count, 1, "overlapping bubbles split into columns")
        XCTAssertEqual(Layout.sorted(lines).map(\.text), ["left one", "right one", "left two"])
    }

    func testRaggedRightEdgeDoesNotSplitAPane() {
        let widths: [CGFloat] = [100, 400, 180, 320, 140]
        let lines = widths.enumerated().map { i, w in pane("line \(i)", x: 50, width: w, y: CGFloat(i) * 16) }
        XCTAssertEqual(Layout.columns(lines).count, 1, "a ragged right edge split one pane into columns")
        XCTAssertEqual(Layout.sorted(lines).map(\.text), lines.map(\.text))
    }

    func testThreePanesWithProseBetween() {
        // The shape of a real three-pane capture: code left, prose in the middle, code right.
        let a = (0..<5).map { i in pane(String(repeating: "a", count: 20), x: 60, width: 640, y: CGFloat(i) * 22, cv: 0.03) }
        let b = (0..<4).map { i in pane(String(repeating: "b", count: 40), x: 900, width: 500, y: CGFloat(i) * 22 + 8, cv: 0.15) }
        let c = (0..<4).map { i in pane(String(repeating: "c", count: 22), x: 1850, width: 550, y: CGFloat(i) * 22 + 4, cv: 0.04) }
        let s = Layout.sorted(a + b + c)
        XCTAssertEqual(s.map { $0.bbox.minX }, [60, 60, 60, 60, 60, 900, 900, 900, 900, 1850, 1850, 1850, 1850])
        XCTAssertEqual(Layout.monospaceRuns(s), [0..<5, 9..<13], "the middle prose pane was swept into a run")
        let text = Layout.text(Layout.render(s))
        XCTAssertEqual(text.components(separatedBy: "```").count - 1, 4, "expected exactly two fenced blocks")
    }

    /// The column threshold is its own constant, tunable apart from the run-voting minimum. Two
    /// span groups with exactly `minimumColumnLines` lines each are two columns; one line fewer
    /// on either side collapses the frame to a single column in row order.
    func testMinimumColumnLinesIsTheColumnThreshold() {
        func frame(left: Int, right: Int) -> [OCRLine] {
            (0..<left).map { i in pane("left \(i)", x: 0, width: 300, y: CGFloat(i) * 16) }
                + (0..<right).map { i in pane("right \(i)", x: 800, width: 300, y: CGFloat(i) * 16) }
        }
        let n = Layout.minimumColumnLines
        XCTAssertEqual(Layout.columns(frame(left: n, right: n)).count, 2,
                       "two groups of minimumColumnLines lines did not become two columns")
        XCTAssertEqual(Layout.columns(frame(left: n, right: n - 1)).count, 1,
                       "a group one short of minimumColumnLines opened a column")
        XCTAssertEqual(Layout.sorted(frame(left: n, right: n - 1)).map(\.text),
                       ["left 0", "right 0", "left 1", "right 1", "left 2"],
                       "a single-column frame did not keep whole-frame row order")
    }

    /// A span group needs `minimumColumnLines` lines before it is a column of its own. One
    /// far-left status label beside a code pane is not a second column: it merges into the pane
    /// it sits nearest and keeps its place in the row order, which is what leaves the trailing
    /// absorb rule to decide whether it belongs to the run.
    func testLoneFarLeftLabelIsNotItsOwnColumn() {
        let lines = [
            mono("let a = compute()", x: 200, y: 0),
            mono("let b = a + 1", x: 200, y: 16),
            mono("let c = b * 2", x: 200, y: 32),
            mono("return c", x: 200, y: 48),
            mono("OK", x: 0, y: 64),
        ]
        XCTAssertEqual(Layout.columns(lines).count, 1, "a lone far-left label became its own column")
        XCTAssertEqual(Layout.sorted(lines).map(\.text),
                       ["let a = compute()", "let b = a + 1", "let c = b * 2", "return c", "OK"])
        XCTAssertEqual(Layout.monospaceRuns(Layout.sorted(lines)), [0..<4])
    }

    // MARK: - Fix round 2: the small-group merge, and interior passengers

    /// Two real panes with one stray line between them, closer to the right pane. The stray is
    /// too small to be a column of its own, so it merges into the nearest one and takes its place
    /// in that column's row order rather than opening a third column.
    func testStrayLineJoinsTheNearestColumn() {
        let left = (0..<3).map { i in pane("left \(i)", x: 0, width: 300, y: CGFloat(i) * 16) }
        let right = (0..<3).map { i in pane("right \(i)", x: 800, width: 300, y: CGFloat(i) * 16) }
        let stray = pane("stray", x: 600, width: 100, y: 16)      // 300 px from left, 100 from right
        let cols = Layout.columns(left + [stray] + right)
        XCTAssertEqual(cols.count, 2, "the stray opened a column of its own")
        XCTAssertEqual(cols[0].count, 3, "the stray was merged into the left column")
        XCTAssertEqual(cols[1].count, 4, "the stray did not reach the nearer right column")
        XCTAssertEqual(Layout.sorted(left + [stray] + right).map(\.text),
                       ["left 0", "left 1", "left 2", "right 0", "stray", "right 1", "right 2"],
                       "the stray did not land in the right column's row order")
    }

    /// A line whose span is not a number cannot be placed in any column. It rides with the last
    /// one and takes its row position there, and nothing traps on the way.
    ///
    /// `CGRect(width: .nan)` leaves `minX` finite and `maxX` NaN, so `readingOrder` still reads a
    /// finite row for it and still compares its left edge: the line lands in its own row, ahead of
    /// that row's other lines because its left edge is furthest left. The NaN row sits at y = 16,
    /// not at the bottom, so the assertion fails if the line is ever parked at the end instead.
    func testNonFiniteSpanRidesWithTheLastColumn() {
        let left = (0..<3).map { i in pane("left \(i)", x: 0, width: 300, y: CGFloat(i) * 16) }
        let right = (0..<3).map { i in pane("right \(i)", x: 800, width: 300, y: CGFloat(i) * 16) }
        let nan = OCRLine(text: "nan box",
                          bbox: CGRect(x: 0, y: 16, width: CGFloat.nan, height: 16), confidence: 1)
        let lines = left + [nan] + right
        XCTAssertEqual(Layout.columns(lines).count, 2, "a non-finite span opened a column")
        XCTAssertEqual(Layout.columns(lines)[1].count, 4, "the non-finite line did not ride with the last column")
        XCTAssertEqual(Layout.sorted(lines).map(\.text),
                       ["left 0", "left 1", "left 2", "right 0", "nan box", "right 1", "right 2"],
                       "a non-finite span did not take its row position in the last column")
        XCTAssertEqual(Layout.render(lines).count, 7)
    }

    /// A line with a finite row but no usable left edge (`minX` NaN) sorts last in its row, after
    /// every line with a real left edge, whatever order the lines arrive in. A NaN compared with
    /// `<` is never less and never greater, so a comparator that reads it raw treats the line as
    /// equivalent to its row-mates and a stable sort leaves it wherever the input put it. On the
    /// two-column path `columns()` appends unplaced lines after the placed ones, which hides that
    /// by accident; the single-column path sorts the input as given, so a shuffle exposes it.
    func testUnplacedFiniteRowLineSortsLastInItsRow() {
        let column = (0..<30).map { i in pane("line \(i)", x: 0, width: 300, y: CGFloat(i) * 16) }
        let nan = OCRLine(text: "nan x", bbox: CGRect(x: CGFloat.nan, y: 16 * 16, width: 100, height: 16), confidence: 1)
        var expected = column.map(\.text)
        expected.insert("nan x", at: 17)                          // after "line 16", before "line 17"
        XCTAssertEqual(Layout.columns(column + [nan]).count, 1, "precondition: one column")
        XCTAssertEqual(Layout.sorted(column + [nan]).map(\.text), expected)
        for seed in 1...24 as ClosedRange<UInt64> {
            var g = LCG(state: seed)
            XCTAssertEqual(Layout.sorted((column + [nan]).shuffled(using: &g)).map(\.text), expected,
                           "the unplaced line's row position depended on input order (seed \(seed))")
        }
    }

    /// A small group exactly as far from two columns merges into the leftmost of them: the search
    /// keeps the first column at a given distance, and the columns are already left to right.
    func testEquidistantStrayJoinsTheLeftmostColumn() {
        let left = (0..<3).map { i in pane("left \(i)", x: 0, width: 300, y: CGFloat(i) * 16) }
        let right = (0..<3).map { i in pane("right \(i)", x: 800, width: 300, y: CGFloat(i) * 16) }
        let stray = pane("stray", x: 500, width: 100, y: 16)      // 200 px from each column
        let cols = Layout.columns(left + [stray] + right)
        XCTAssertEqual(cols.count, 2)
        XCTAssertEqual(cols[0].count, 4, "an equidistant stray did not merge into the leftmost column")
        XCTAssertEqual(Layout.sorted(left + [stray] + right).map(\.text),
                       ["left 0", "left 1", "stray", "left 2", "right 0", "right 1", "right 2"])
    }

    /// A foreign pane's prose wedged between two voters is not a passenger. The run splits at it,
    /// and each side survives only where it still has `minimumVotingLines` voters of its own.
    func testForeignPaneLineSplitsTheRun() {
        func code(_ i: Int) -> OCRLine {
            pane(String(repeating: "a", count: 20), x: 0, width: 300, y: CGFloat(i) * 16)
        }
        var lines = (0..<3).map(code)
        lines.append(pane(String(repeating: "b", count: 40), x: 400, width: 500, y: 48, cv: 0.15))
        lines.append(contentsOf: (4..<7).map(code))
        XCTAssertNil(Layout.vote(lines[3]), "precondition: the foreign line does not vote")
        XCTAssertEqual(Layout.monospaceRuns(lines), [0..<3, 4..<7],
                       "a foreign pane's line rode inside the run as an interior passenger")
        XCTAssertEqual(Layout.render(lines, runs: Layout.monospaceRuns(lines)).map(\.fenced),
                       [true, true, true, false, true, true, true])
    }

    /// The interior check uses the run's whole voter span, not the part of it seen so far: a wide
    /// non-voter that precedes the run's widest voter stays in the run.
    func testWideNonVoterStaysInsideTheRunsFullSpan() {
        let lines = [
            pane(String(repeating: "a", count: 20), x: 0, width: 300, y: 0),     // cell 15
            pane(String(repeating: "a", count: 20), x: 0, width: 300, y: 16),
            pane("end", x: 0, width: 420, y: 32),                                // 3 chars: no vote
            pane(String(repeating: "a", count: 30), x: 0, width: 450, y: 48),    // cell 15, and wider
            pane(String(repeating: "a", count: 30), x: 0, width: 450, y: 64),
        ]
        XCTAssertNil(Layout.vote(lines[2]), "precondition: a 3-character line does not vote")
        XCTAssertEqual(Layout.monospaceRuns(lines), [0..<5],
                       "a non-voter wider than the voters before it was thrown out of its own run")
    }

    // MARK: - CHE-140: edges from the stored fields

    /// `columns`, `readingOrder`, `monospaceRuns` and `render` take a box's edges from its stored
    /// origin and size (off Apple; on Apple, CoreGraphics' own), the way
    /// CoreGraphics does, not from `CGRect.minX`/`maxX`/`minY`, which swift-corelibs-foundation
    /// computes differently for a NaN width (the Windows failure in
    /// `testNonFiniteSpanRidesWithTheLastColumn`). A NaN width keeps its finite left edge; a
    /// negative size is standardized first.
    func testEdgesReadTheStoredFields() {
        let nanWidth = Layout.storedEdges(CGRect(x: 0, y: 16, width: CGFloat.nan, height: 16))
        XCTAssertEqual(nanWidth.lo, 0, "a NaN width lost its finite left edge")
        XCTAssertTrue(nanWidth.hi.isNaN, "a NaN width gave a right edge of \(nanWidth.hi)")
        XCTAssertEqual(nanWidth.top, 16, "a NaN width moved the top")

        let negative = Layout.storedEdges(CGRect(x: 10, y: 5, width: -4, height: -2))
        XCTAssertEqual(negative.lo, 6, "a negative width was not standardized on the left")
        XCTAssertEqual(negative.hi, 10, "a negative width was not standardized on the right")
        XCTAssertEqual(negative.top, 3, "a negative height was not standardized on the top")
    }

    /// `monospaceRuns` and `render` read edges through `Layout.edges` too, so a fenced run's
    /// indentation is macOS's on every platform. A NaN-width line with a Vision cell width still
    /// votes, and macOS keeps its finite left edge, one cell left of the block: it sets the
    /// block's left edge and every other line indents one cell further. swift-corelibs reads that
    /// line's `minX` as NaN, and before the fix the block's left edge fell back to x = 100,
    /// dropping one space from every indent (103 of 20,000 fuzz pages differed on Windows).
    func testNaNWidthVoterSetsTheRunsLeftEdgeAsOnMacOS() {
        let lines = [
            OCRLine(text: "nan width", bbox: CGRect(x: 92, y: 0, width: CGFloat.nan, height: 16),
                    confidence: 0.9, cellWidth: 8),
            mono("def main():", x: 100, y: 16),
            mono("x = compute()", x: 132, y: 32),
            mono("return x", x: 132, y: 48),
        ]
        XCTAssertNotNil(Layout.vote(lines[0]), "precondition: the NaN-width line votes")
        XCTAssertEqual(Layout.monospaceRuns(Layout.sorted(lines)), [0..<4], "precondition: one run over all four")
        let r = Layout.render(lines)
        XCTAssertEqual(r.map(\.text), ["nan width", " def main():", "     x = compute()", "     return x"],
                       "the NaN-width voter's finite left edge did not set the run's left edge")
        XCTAssertTrue(r.allSatisfy(\.fenced))
        XCTAssertEqual(Layout.text(r), "```\nnan width\n def main():\n     x = compute()\n     return x\n```")
    }

    // MARK: - Display order: bands and the fence guard (CHE-933, CHE-934, CHE-935)

    /// The text shown to the model for these lines: main's render, then `Layout.shown`.
    func shownTexts(_ lines: [OCRLine]) -> [String] { Layout.shown(Layout.render(lines)).map(\.text) }

    /// Three columns of `rows` lines each, 16 px tall on a 20 px pitch, starting at `y`. A gap
    /// after row `breakAfter` pushes the rest of the rows down by `breakGap` px.
    func panel(_ name: String, y: CGFloat, rows: Int = 4, breakAfter: Int? = nil, breakGap: CGFloat = 0) -> [OCRLine] {
        (0..<3).flatMap { c in
            (0..<rows).map { r in
                let push = breakAfter.map { r > $0 ? breakGap : 0 } ?? 0
                return pane("\(name) c\(c) r\(r)", x: CGFloat(c) * 400, width: 300, y: y + CGFloat(r) * 20 + push)
            }
        }
    }

    /// CHE-933: two panels stacked one above the other, each with the same three columns, are
    /// shown panel by panel, not as three full-height columns that interleave them.
    func testStackedPanelsReadBandByBand() {
        let before = panel("before", y: 0), after = panel("after", y: 200)   // 124 px of empty strip
        XCTAssertEqual(shownTexts(after + before), before.map(\.text) + after.map(\.text), "the panels interleaved")
    }

    /// CHE-933 guard: one three-column page with an ordinary paragraph break across all three
    /// columns (under `bandGap` line heights) is still shown column by column.
    func testSingleThreeColumnPageStillReadsColumnByColumn() {
        let lines = panel("page", y: 0, rows: 6, breakAfter: 2, breakGap: 20)   // 24 px strip
        XCTAssertNil(Layout.bands(lines), "a paragraph break cut the page into bands")
        XCTAssertEqual(Layout.sorted(lines).map(\.text), lines.map(\.text), "precondition: main reads column by column")
        XCTAssertEqual(shownTexts(lines), Layout.render(lines).map(\.text), "the shown page is not main's")
    }

    /// CHE-934: two prose columns under a full-width header are shown header, then the whole
    /// left column, then the whole right one. The header merges them into one span in main's order.
    func testProseColumnsUnderAFullWidthLineReadLeftThenRight() {
        let header = pane("header across the page", x: 92, width: 1812, y: 0)
        let left = (0..<5).map { pane("left \($0)", x: 317, width: 593, y: 40 + CGFloat($0) * 20) }
        let right = (0..<5).map { pane("right \($0)", x: 1032, width: 645, y: 40 + CGFloat($0) * 20) }
        XCTAssertEqual(shownTexts(right + [header] + left), [header.text] + left.map(\.text) + right.map(\.text),
                       "the columns interleaved")
        // A main column wider than half the page beside a narrow one: its lines have a neighbour
        // on their row, so they are column lines, not crossings.
        let wideHeader = pane("header", x: 0, width: 1000, y: 0)
        let article = (0..<5).map { pane("article \($0)", x: 0, width: 600, y: 40 + CGFloat($0) * 20) }
        let sidebar = (0..<5).map { pane("sidebar \($0)", x: 650, width: 350, y: 40 + CGFloat($0) * 20) }
        XCTAssertEqual(shownTexts(sidebar + [wideHeader] + article),
                       [wideHeader.text] + article.map(\.text) + sidebar.map(\.text), "unequal columns interleaved")
    }

    /// CHE-934 guard (the card's): one paragraph with a ragged right edge, some lines over half
    /// its width, is not cut at its long lines: there are no two columns for them to cross.
    func testOneWideParagraphIsNotSplit() {
        let lines = (0..<6).map { pane("line \($0)", x: 0, width: $0 % 2 == 0 ? 900 : 400, y: CGFloat($0) * 20) }
        XCTAssertNil(Layout.bands(lines), "a long line in one paragraph became a band")
        XCTAssertEqual(shownTexts(lines), lines.map(\.text))
    }

    /// CHE-934 guard: a chat transcript whose long message spans both sides is not cut at it.
    /// Its short left and right bubbles form two span groups, but they never share a row, so
    /// they are not side-by-side columns for the long message to cross.
    func testLongMessageInATranscriptIsNotACrossingLine() {
        var lines: [OCRLine] = []
        for i in 0..<4 {
            lines.append(pane("left \(i)", x: 0, width: 200, y: CGFloat(2 * i) * 20))
            lines.append(pane("right \(i)", x: 800, width: 200, y: CGFloat(2 * i + 1) * 20))
        }
        lines.append(pane("long message", x: 0, width: 900, y: 160))
        lines.append(pane("left after", x: 0, width: 200, y: 180))
        XCTAssertNil(Layout.bands(lines), "a long chat message became a band")
        XCTAssertEqual(shownTexts(lines), lines.map(\.text), "the transcript left row order")
    }

    /// CHE-934 guard: a sidebar whose rows line up with the left bubbles cannot lend a transcript
    /// the shared rows a crossing needs. Only the columns the long message overlaps count.
    func testSidebarDoesNotMakeATranscriptSideBySide() {
        var lines: [OCRLine] = []
        for i in 0..<3 {
            lines.append(pane("left \(i)", x: 0, width: 150, y: CGFloat(2 * i) * 20))
            lines.append(pane("right \(i)", x: 550, width: 150, y: CGFloat(2 * i + 1) * 20))
            lines.append(pane("side \(i)", x: 900, width: 100, y: CGFloat(2 * i) * 20))
        }
        lines.append(pane("long message", x: 0, width: 700, y: 120))
        XCTAssertNil(Layout.bands(lines), "the sidebar made the transcript a pair of columns")
        XCTAssertEqual(shownTexts(lines), Layout.sorted(lines).map(\.text))
    }

    /// Boxes at the ends of the float range do not trap the band merge: two distances overflow
    /// to infinity and tie, and the merge must not pick a strip past the end.
    func testHugeBoxesDoNotTrapTheBandMerge() {
        let lines = (0..<3).map { pane("low \($0)", x: CGFloat($0) * 400, width: 300, y: -1.5e308) }
            + [pane("high", x: 0, width: 300, y: 1.5e308)]
        XCTAssertEqual(Layout.shownColumns(lines).flatMap { $0 }.sorted(), Array(lines.indices))
        XCTAssertEqual(Layout.shown(Layout.render(lines)).count, 4)
    }

    /// CHE-935: captions under scattered thumbnails share a cell width, so main's render fences
    /// them with up to `maxIndent` spaces; the shown text has no fence and no indent.
    func testScatteredCaptionsAreNotFenced() {
        let lines = [mono("Learned", x: 0, y: 0), mono("Clickbal", x: 8 * 60, y: 16),
                     mono("Became Engaged to", x: 8 * 120, y: 32)]
        XCTAssertTrue(Layout.render(lines).allSatisfy(\.fenced), "precondition: main's render fences them")
        let shown = Layout.shown(Layout.render(lines))
        XCTAssertFalse(shown.contains(where: \.fenced))
        XCTAssertEqual(shown.map(\.text), lines.map(\.text))
    }

    /// CHE-935 guard: a code block indented right up to `maxIndent` cells stays one fenced block.
    func testIndentedCodeBlockStaysFenced() {
        let lines = [mono("func a() {", x: 0, y: 0), mono("let b = 1", x: 8 * 4, y: 16),
                     mono("deeply.nested()", x: 8 * CGFloat(Layout.maxIndent), y: 32), mono("}", x: 0, y: 48)]
        let shown = Layout.shown(Layout.render(lines))
        XCTAssertTrue(shown.allSatisfy(\.fenced))
        XCTAssertEqual(shown[2].text, String(repeating: " ", count: Layout.maxIndent) + "deeply.nested()")
    }

    /// CHE-935 guard: one far line that shares the block's cell width does not unfence the
    /// block. All nine lines stay fenced with main's indents.
    func testOneFarVoterKeepsTheCodeBlockFenced() {
        var lines = (0..<8).map { mono("let v\($0) = \($0)", x: CGFloat($0 % 3) * 32, y: CGFloat($0) * 16) }
        lines.insert(mono("far = 1", x: 8 * 60, y: 4 * 16 + 8), at: 4)
        let main = Layout.render(lines)
        XCTAssertTrue(main.allSatisfy(\.fenced), "precondition: main fences all nine")
        let shown = Layout.shown(main)
        XCTAssertTrue(shown.allSatisfy(\.fenced))
        XCTAssertEqual(shown.map(\.text), main.map(\.text))
        // The smallest block: two lines at the margin, one at the cap.
        let small = Layout.render([mono("x = compute()", x: 0, y: 0), mono("y = other()", x: 0, y: 16),
                                   mono("# trailing note", x: 8 * 45, y: 32)])
        XCTAssertTrue(small.allSatisfy(\.fenced), "precondition: main fences all three")
        XCTAssertEqual(Layout.shown(small).map(\.text), small.map(\.text))
        XCTAssertTrue(Layout.shown(small).allSatisfy(\.fenced))
    }
}
