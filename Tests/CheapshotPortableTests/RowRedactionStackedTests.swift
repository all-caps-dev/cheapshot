// Swift. The stacked pass of `RowRedaction` (`stacked`, `stack`, `stackedHits`). A form sets a
// tall label (`Password:`) beside two short boxes, one over the other: a caption (`current`) and
// the value under it. `groups` chains the caption onto the label's row and leaves the value out,
// so no keyed rule read the value with its label. The pass reads a left-out box once more, as
// one line with the other left-out boxes on its line and the row boxes they sit beside.
//
// Secret-shaped values are joined from two halves at runtime, as in RowRedactionTests.
import XCTest
#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import CheapshotPortable

final class RowRedactionStackedTests: XCTestCase {
    static let value = "Xk9f2m" + "Lq8Zp7"
    let label = CGRect(x: 40, y: 84, width: 120, height: 36)
    let caption = CGRect(x: 180, y: 84, width: 90, height: 14)
    let under = CGRect(x: 180, y: 102, width: 120, height: 16)

    func read(_ lines: [String], _ boxes: [CGRect?]) -> (plain: RowRedaction.Reading, crossed: RowRedaction.Reading) {
        RowRedaction.readings(lines.joined(separator: "\n"), boxes: boxes, with: Redactor())
    }

    /// The shape itself: the caption is on the label's row, the value is not, and the pass
    /// names the value with the label alone (the caption sits over it, not beside it).
    func testTheValueUnderACaptionIsLeftOutOfTheRowAndFound() {
        let boxes: [CGRect?] = [label, caption, under]
        XCTAssertEqual(RowRedaction.groups(boxes).filter { $0.count > 1 }, [[0, 1]])
        XCTAssertEqual(RowRedaction.stacked(boxes), [RowRedaction.Stacked(line: [2], beside: [0], with: [0, 2])])
    }

    /// The value is hidden, counted once, and nothing else on the page moves. The reading that
    /// decisions are taken on (`plain`) is the page as it was read before this pass.
    func testTheValueIsHiddenAndThePlainReadingIsUnchanged() {
        let lines = ["Password:", "current", Self.value]
        let out = read(lines, [label, caption, under])
        XCTAssertEqual(out.crossed.text, "Password:\ncurrent\n[SECRET]")
        XCTAssertEqual(out.crossed.report.counts, ["SECRET": 1])
        XCTAssertEqual(out.plain.text, lines.joined(separator: "\n"))
        XCTAssertEqual(out.plain.report.counts, [:])
        // The same boxes with the pass's reach cut by a slot no box stands behind: as before.
        let cutOff = read(["Password:", "current", "", Self.value], [label, caption, nil, under])
        XCTAssertEqual(cutOff.crossed.text, "Password:\ncurrent\n\n" + Self.value)
    }

    /// The value's indent stays, and so do words after the value that the rule does not take.
    func testIndentAndTheRestOfTheLineStay() {
        let out = read(["Password:", "current", "  " + Self.value + " (copied)"],
                       [label, caption, CGRect(x: 180, y: 102, width: 200, height: 16)])
        XCTAssertEqual(out.crossed.text, "Password:\ncurrent\n  [SECRET] (copied)")
        XCTAssertEqual(out.crossed.report.counts, ["SECRET": 1])
    }

    /// Ordinary text in the value's place stays readable: a hint, a button, a note. Each of
    /// these reads the same right beside the label, where the rules already leave it alone.
    func testOrdinaryTextUnderTheCaptionStays() {
        for hint in ["At least 8 characters", "Must be 12 chars", "Show", "Change password", "Last changed 3 days ago",
                     "8+ characters", "required", "Never share this"] {
            let lines = ["Password:", "current", hint]
            let out = read(lines, [label, caption, CGRect(x: 180, y: 102, width: 220, height: 16)])
            XCTAssertEqual(out.crossed.text, lines.joined(separator: "\n"), hint)
            XCTAssertEqual(out.crossed.report.counts, [:], hint)
        }
        // A label no keyed rule knows: its value stays.
        let lines = ["Username:", "current", Self.value]
        XCTAssertEqual(read(lines, [label, caption, under]).crossed.text, lines.joined(separator: "\n"))
    }

    /// The value over the caption: the row pass reads it with the label, as it always did, and
    /// the caption, now the left-out box, stays.
    func testTheValueOverTheCaptionIsTheRowPassAndTheCaptionStays() {
        let out = read(["Password:", Self.value, "current"], [label, caption, under])
        XCTAssertEqual(out.crossed.text, "Password:\n[SECRET]\ncurrent")
        XCTAssertEqual(out.crossed.report.counts, ["SECRET": 1])
        XCTAssertEqual(out.plain.text, out.crossed.text, "the row pass did it, so both readings hold it")
    }

    /// Reach: a box more than `stackReach` slots from the row in reading order is not read with
    /// it, a slot with no box ends the reach, and a box that shares no height with any row box
    /// is not beside the row.
    func testReachEndsAtThreeSlotsANilSlotAndAnotherLine() {
        func other(_ k: Int) -> CGRect { CGRect(x: 40, y: 300 + CGFloat(k) * 40, width: 80, height: 16) }
        XCTAssertEqual(RowRedaction.stackReach, 3)
        let near: [CGRect?] = [label, caption, other(0), other(1), under]
        XCTAssertEqual(RowRedaction.stacked(near), [RowRedaction.Stacked(line: [4], beside: [0], with: [0, 4])])
        let far: [CGRect?] = [label, caption, other(0), other(1), other(2), other(3), under]
        XCTAssertTrue(RowRedaction.stacked(far).isEmpty, "\(RowRedaction.stacked(far))")
        XCTAssertTrue(RowRedaction.stacked([label, caption, nil, under]).isEmpty)
        let below = CGRect(x: 180, y: 140, width: 120, height: 16)
        XCTAssertTrue(RowRedaction.stacked([label, caption, below]).isEmpty)
        // Far in reading order: the value prints as it did.
        let lines = ["Password:", "current", "a", "b", "c", "d", Self.value]
        XCTAssertEqual(read(lines, far).crossed.text, lines.joined(separator: "\n"))
    }

    /// `cheapshot mask` paints the value's box, and paints nothing for a hint.
    func testMaskHitsMarkTheValueBoxOnly() {
        let boxes: [CGRect?] = [label, caption, under]
        XCTAssertEqual(RowRedaction.rowHits(["Password:", "current", Self.value], boxes: boxes, with: Redactor()), [2])
        XCTAssertEqual(RowRedaction.rowHits(["Password:", "current", "At least 8 characters"], boxes: boxes, with: Redactor()), [])
        // The value over the caption: the row's own reading marks it, as before this pass.
        XCTAssertTrue(RowRedaction.rowHits(["Password:", Self.value, "current"], boxes: boxes, with: Redactor()).contains(1))
    }

    /// Two fields, one under the other, each with a caption: each value is read with its own
    /// label, and a value under a label no keyed rule knows stays.
    func testTwoStackedFieldsEachReadWithTheirOwnLabel() {
        func down(_ r: CGRect) -> CGRect { r.offsetBy(dx: 0, dy: 60) }
        let lines = ["Username:", "login", "alice", "Password:", "current", Self.value]
        let out = read(lines, [label, caption, under, down(label), down(caption), down(under)])
        XCTAssertEqual(out.crossed.text, "Username:\nlogin\nalice\nPassword:\ncurrent\n[SECRET]")
        XCTAssertEqual(out.crossed.report.counts, ["SECRET": 1])
    }

    // MARK: - one line, read whole (Opus review of the first draft)

    /// The second line of a table beside a tall label is read as a line, so the box that stands
    /// between the label and a date keeps the date readable, as the same words on one line do.
    /// Read with the label alone, each of these last boxes would be hidden.
    func testASecondTableLineBesideATallLabelIsReadWhole() {
        func cell(_ col: Int, _ row: Int) -> CGRect {
            CGRect(x: 180 + CGFloat(col) * 80, y: row == 0 ? 84 : 102, width: col == 0 ? 70 : 110, height: row == 0 ? 14 : 16)
        }
        let boxes: [CGRect?] = [label, cell(0, 0), cell(1, 0), cell(0, 1), cell(1, 1)]
        for lines in [["Password:", "Status", "Active", "Changed", "2026-12-01"],
                      ["Tokens:", "Input", "12,400", "Model", "claude-opus-5"],
                      ["Credentials:", "User", "alice", "Host", "db-prod-01"]] {
            let found = RowRedaction.stacked(boxes).filter { $0.beside == [0] }
            XCTAssertEqual(found, [RowRedaction.Stacked(line: [3, 4], beside: [0], with: [0, 3, 4])])
            let out = read(lines, boxes)
            XCTAssertEqual(out.crossed.text, lines.joined(separator: "\n"), lines[0])
            XCTAssertEqual(out.crossed.report.counts, [:], lines[0])
            XCTAssertEqual(RowRedaction.rowHits(lines, boxes: boxes, with: Redactor()), [], lines[0])
            // The last box right beside the label, as a row of two: the rules do hide it there.
            let alone = read([lines[0], lines[4]], [label, CGRect(x: 180, y: 94, width: 110, height: 16)])
            XCTAssertEqual(alone.crossed.text, lines[0] + "\n[SECRET]", lines[0])
        }
    }

    /// Text under a caption reads as it does right beside the label, word for word: a hint
    /// stays, and a date or one long word is hidden in both places (a stated limit).
    func testTextUnderACaptionReadsAsItDoesBesideTheLabel() {
        let wide = CGRect(x: 180, y: 102, width: 220, height: 16)
        let expected = ["12/03/2026": "[SECRET]", "alphanumeric characters": "[SECRET] characters",
                        "At least 8 characters": "At least 8 characters", "required": "required"]
        for (text, piece) in expected {
            let beside = read(["Password:", text], [label, CGRect(x: 180, y: 94, width: 220, height: 16)])
            let stacked = read(["Password:", "current", text], [label, caption, wide])
            XCTAssertEqual(beside.crossed.text, "Password:\n" + piece, text)
            XCTAssertEqual(stacked.crossed.text, "Password:\ncurrent\n" + piece, text)
        }
    }

    /// A value in two boxes under the caption is read as one line: its first box is hidden and
    /// its second prints, as two boxes right beside the label do (a stated limit). A join of
    /// boxes is read without the value-with-spaces reading (`AddedReadings.joined`), which
    /// hides both halves when they stand on one line of text.
    func testAValueInTwoBoxesHidesItsFirstBox() {
        let halves = [String(Self.value.prefix(6)), String(Self.value.suffix(6))]
        let boxes: [CGRect?] = [label, caption, CGRect(x: 180, y: 102, width: 56, height: 16),
                                CGRect(x: 244, y: 102, width: 56, height: 16)]
        let lines = ["Password:", "current"] + halves
        XCTAssertEqual(RowRedaction.stacked(boxes).filter { $0.beside == [0] },
                       [RowRedaction.Stacked(line: [2, 3], beside: [0], with: [0, 2, 3])])
        let out = read(lines, boxes)
        XCTAssertEqual(out.crossed.text, "Password:\ncurrent\n[SECRET]\n" + halves[1])
        XCTAssertEqual(out.crossed.report.counts, ["SECRET": 1])
        XCTAssertEqual(RowRedaction.rowHits(lines, boxes: boxes, with: Redactor()), [2])
        let oneLine = "Password: " + halves.joined(separator: " ")
        XCTAssertEqual(AddedReadings.$joined.withValue(true) { Redactor().redact(oneLine).text }, "Password: [SECRET] " + halves[1])
        XCTAssertEqual(Redactor().redact(oneLine).text, "Password: [SECRET]")
    }

    /// Two fields side by side, a value under each caption: the line of values is read between
    /// the two labels, so the first value is hidden and the second label, its caption and its
    /// value stay, in the text and for `cheapshot mask`.
    func testTwoFieldsSideBySideKeepTheSecondLabel() {
        func right(_ r: CGRect) -> CGRect { r.offsetBy(dx: 300, dy: 0) }
        let boxes: [CGRect?] = [label, caption, right(label), right(caption), under,
                                CGRect(x: 480, y: 102, width: 60, height: 16)]
        let lines = ["Password:", "current", "Username:", "login", Self.value, "alice"]
        XCTAssertEqual(RowRedaction.groups(boxes).filter { $0.count > 2 }, [[0, 1, 2, 3]])
        XCTAssertEqual(RowRedaction.stacked(boxes).filter { $0.beside == [0, 2] },
                       [RowRedaction.Stacked(line: [4, 5], beside: [0, 2], with: [0, 4, 2, 5])])
        let out = read(lines, boxes)
        XCTAssertEqual(out.crossed.text, "Password:\ncurrent\nUsername:\nlogin\n[SECRET]\nalice")
        XCTAssertEqual(out.crossed.report.counts, ["SECRET": 1])
        XCTAssertEqual(RowRedaction.rowHits(lines, boxes: boxes, with: Redactor()), [4])
        // The first field empty: the join is `Password: Username: alice`, where the rule takes
        // the second label. The row's own boxes read that way without the left-out box too, so
        // nothing is written and nothing is painted.
        let empty: [CGRect?] = [label, caption, right(label), right(caption), CGRect(x: 480, y: 102, width: 60, height: 16)]
        let emptyLines = ["Password:", "current", "Username:", "login", "alice"]
        XCTAssertEqual(read(emptyLines, empty).crossed.text, emptyLines.joined(separator: "\n"))
        XCTAssertEqual(RowRedaction.rowHits(emptyLines, boxes: empty, with: Redactor()), [])
    }

    /// The mirrored form: a caption over the label, a tall value beside both. The label is the
    /// left-out box and the value is in the row; the value is hidden in the text and for
    /// `cheapshot mask`, and an ordinary word in its place stays.
    func testALabelUnderACaptionHidesTheTallValueBesideIt() {
        let over = CGRect(x: 40, y: 84, width: 90, height: 14), key = CGRect(x: 40, y: 102, width: 90, height: 16)
        let tall = CGRect(x: 180, y: 84, width: 140, height: 36)
        let boxes: [CGRect?] = [over, tall, key]
        XCTAssertEqual(RowRedaction.groups(boxes).filter { $0.count > 1 }, [[0, 1]])
        XCTAssertEqual(RowRedaction.stacked(boxes), [RowRedaction.Stacked(line: [2], beside: [1], with: [2, 1])])
        let lines = ["Database", Self.value, "password:"]
        let out = read(lines, boxes)
        XCTAssertEqual(out.crossed.text, "Database\n[SECRET]\npassword:")
        XCTAssertEqual(out.crossed.report.counts, ["SECRET": 1])
        XCTAssertEqual(out.plain.text, lines.joined(separator: "\n"))
        XCTAssertEqual(RowRedaction.rowHits(lines, boxes: boxes, with: Redactor()), [1])
        let plainLines = ["Database", "required", "password:"]
        XCTAssertEqual(read(plainLines, boxes).crossed.text, plainLines.joined(separator: "\n"))
        XCTAssertEqual(RowRedaction.rowHits(plainLines, boxes: boxes, with: Redactor()), [])
    }

    /// `cheapshot mask` reads the row as the row pass left it, as the text path does: a second
    /// number under a caption is hidden in the text only once the first is under its token,
    /// and the painter marks the same box.
    func testMaskReadsTheRowWithItsOwnHitsInPlace() {
        let first = CGRect(x: 150, y: 84, width: 100, height: 36), cap = CGRect(x: 270, y: 84, width: 70, height: 14)
        let second = CGRect(x: 270, y: 102, width: 100, height: 16)
        let boxes: [CGRect?] = [CGRect(x: 40, y: 84, width: 90, height: 36), first, cap, second]
        let lines = ["Account", "1234" + "5678", "Backup", "9876" + "5432"]
        XCTAssertEqual(RowRedaction.groups(boxes).filter { $0.count > 1 }, [[0, 1, 2]])
        let out = read(lines, boxes)
        XCTAssertEqual(out.plain.text, "Account\n[BANK_ACCT]\nBackup\n" + lines[3])
        XCTAssertEqual(out.crossed.text, "Account\n[BANK_ACCT]\nBackup\n[BANK_ACCT]")
        XCTAssertEqual(out.crossed.report.counts, ["BANK_ACCT": 2])
        let hits = RowRedaction.rowHits(lines, boxes: boxes, with: Redactor())
        XCTAssertTrue(hits.contains(1) && hits.contains(3), "\(hits)")
        XCTAssertFalse(hits.contains(2), "\(hits)")
    }

    /// A left-out box that sorts before its row is read too, and a line is followed past the
    /// reach: a value with other words between it and the label stays, as on one line.
    func testABoxBeforeTheRowAndALongLine() {
        let before = read([Self.value, "current", "Password:"], [under, caption, label])
        XCTAssertEqual(before.crossed.text, "[SECRET]\ncurrent\nPassword:")
        XCTAssertEqual(before.crossed.report.counts, ["SECRET": 1])
        // Six boxes on the lower line, sorted before the label's row; the value is the fourth.
        func low(_ k: Int) -> CGRect { CGRect(x: 180 + CGFloat(k) * 70, y: 102, width: 60, height: 16) }
        let boxes: [CGRect?] = (0 ..< 6).map(low) + [caption, label]
        let lines = ["see", "the", "doc", Self.value, "for", "more", "current", "Password:"]
        XCTAssertEqual(RowRedaction.stacked(boxes).filter { $0.beside == [7] },
                       [RowRedaction.Stacked(line: [0, 1, 2, 3, 4, 5], beside: [7], with: [7, 0, 1, 2, 3, 4, 5])])
        XCTAssertEqual(read(lines, boxes).crossed.text, lines.joined(separator: "\n"))
        XCTAssertEqual(Redactor().redact("Password: see the doc " + Self.value + " for more").report.counts, [:])
    }

    /// A slot whose box cannot be placed ends the reach like a slot with no box: no height, or
    /// an edge that is not a number. The same slot with a box that can be placed is stepped
    /// over, and the value is read (Astra review: each barrier beside the reading it stops).
    func testBadBoxesEndTheReach() {
        let lines = ["Password:", "current", "x", Self.value]
        let bad = [CGRect(x: 180, y: 100, width: 50, height: 0),
                   CGRect(x: CGFloat.nan, y: 100, width: 50, height: 16),
                   CGRect(x: 180, y: CGFloat.infinity, width: 50, height: 16),
                   CGRect(x: 180, y: 100, width: 50, height: CGFloat.nan),
                   CGRect(x: 180, y: 100, width: CGFloat.infinity, height: 16)]
        for box in bad {
            XCTAssertTrue(RowRedaction.stacked([label, caption, box, under]).isEmpty, "\(box)")
            XCTAssertEqual(read(lines, [label, caption, box, under]).crossed.text, lines.joined(separator: "\n"), "\(box)")
            XCTAssertEqual(RowRedaction.rowHits(lines, boxes: [label, caption, box, under], with: Redactor()), [], "\(box)")
        }
        let placed = CGRect(x: 40, y: 300, width: 50, height: 16)
        XCTAssertEqual(RowRedaction.stacked([label, caption, placed, under]),
                       [RowRedaction.Stacked(line: [3], beside: [0], with: [0, 3])])
        XCTAssertEqual(read(lines, [label, caption, placed, under]).crossed.text, "Password:\ncurrent\nx\n[SECRET]")
        XCTAssertEqual(RowRedaction.rowHits(lines, boxes: [label, caption, placed, under], with: Redactor()), [3])
    }

    // MARK: - Astra review of the second draft

    /// Two cues under one caption, two tall numbers beside all three. The first cue's reading
    /// hides the first number; the second cue's then reads `Account [BANK_ACCT] <number>` and
    /// hides the second. The painter runs the readings in the same order on the same text, so
    /// it marks both boxes.
    func testTheSecondReadingSeesWhatTheFirstWroteInTextAndMask() {
        let over = CGRect(x: 40, y: 84, width: 90, height: 14)
        let cue1 = CGRect(x: 40, y: 102, width: 90, height: 16), cue2 = CGRect(x: 40, y: 122, width: 90, height: 16)
        let tallA = CGRect(x: 180, y: 84, width: 100, height: 56), tallB = CGRect(x: 300, y: 84, width: 100, height: 56)
        let boxes: [CGRect?] = [over, tallA, tallB, cue1, cue2]
        let lines = ["Database", "1234" + "5678", "9876" + "5432", "Account", "Account"]
        XCTAssertEqual(RowRedaction.groups(boxes).filter { $0.count > 1 }, [[0, 1, 2]])
        XCTAssertEqual(RowRedaction.stacked(boxes), [RowRedaction.Stacked(line: [3], beside: [1, 2], with: [3, 1, 2]),
                                                     RowRedaction.Stacked(line: [4], beside: [1, 2], with: [4, 1, 2])])
        let out = read(lines, boxes)
        XCTAssertEqual(out.plain.text, lines.joined(separator: "\n"))
        XCTAssertEqual(out.crossed.text, "Database\n[BANK_ACCT]\n[BANK_ACCT]\nAccount\nAccount")
        XCTAssertEqual(out.crossed.report.counts, ["BANK_ACCT": 2])
        XCTAssertEqual(RowRedaction.rowHits(lines, boxes: boxes, with: Redactor()), [1, 2])
        // One cue: one number, in both.
        let one: [CGRect?] = [over, tallA, tallB, cue1]
        XCTAssertEqual(read(Array(lines.prefix(4)), one).crossed.text, "Database\n[BANK_ACCT]\n" + lines[2] + "\nAccount")
        XCTAssertEqual(RowRedaction.rowHits(Array(lines.prefix(4)), boxes: one, with: Redactor()), [1])
    }

    /// A field label is never hidden by this pass, whichever part of the reading it is in: the
    /// second line of a table that starts a field of its own (`Username:` | `alice`) beside a
    /// tall `Password:` reads `Password: Username: alice`, where the rule takes the label on one
    /// line. Here the lower line stays as it was, in the text and for `cheapshot mask`.
    func testAFieldLabelOnTheLeftOutLineStays() {
        func cell(_ col: Int, _ row: Int) -> CGRect {
            CGRect(x: 180 + CGFloat(col) * 80, y: row == 0 ? 84 : 102, width: col == 0 ? 70 : 110, height: row == 0 ? 14 : 16)
        }
        let boxes: [CGRect?] = [label, cell(0, 0), cell(1, 0), cell(0, 1), cell(1, 1)]
        for lower in [["Username:", "alice"], ["Confirm password:", "alice"], ["Host:", "db-prod-01"]] {
            let lines = ["Password:", "Status", "Active"] + lower
            XCTAssertEqual(RowRedaction.stacked(boxes).filter { $0.beside == [0] },
                           [RowRedaction.Stacked(line: [3, 4], beside: [0], with: [0, 3, 4])])
            XCTAssertEqual(read(lines, boxes).crossed.text, lines.joined(separator: "\n"), lower[0])
            XCTAssertEqual(RowRedaction.rowHits(lines, boxes: boxes, with: Redactor()), [], lower[0])
        }
        // The label in the row and the key left out under a caption: the same.
        let over = CGRect(x: 40, y: 84, width: 90, height: 14), key = CGRect(x: 40, y: 102, width: 90, height: 16)
        let tall = CGRect(x: 180, y: 84, width: 140, height: 36)
        let mirrored = ["Database", "Username:", "password:"]
        XCTAssertEqual(read(mirrored, [over, tall, key]).crossed.text, mirrored.joined(separator: "\n"))
        XCTAssertEqual(RowRedaction.rowHits(mirrored, boxes: [over, tall, key], with: Redactor()), [])
        // What counts as a label, and what does not: a value in that place is still hidden.
        for (text, isLabel) in [("Username:", true), ("Confirm password:", true), ("e-mail:", true), ("  Name:", true),
                                (Self.value, false), (Self.value + ":", false), ("abc123:", false), (":", false),
                                ("Username: alice", false), ("", false)] {
            XCTAssertEqual(RowRedaction.isFieldLabel(text), isLabel, text)
        }
        let value = ["Password:", "Status", "Active", Self.value + ":", "alice"]
        XCTAssertEqual(read(value, boxes).crossed.text, "Password:\nStatus\nActive\n[SECRET]\nalice")
    }

    /// A line is followed sixteen slots each way. A box of the line past that, standing
    /// between the boxes read, means a word is missing from the reading, so there is none: the
    /// date beside `Password:` stays whether `Changed` is sixteen slots away or seventeen. A box
    /// past the reach that stands after the boxes read takes nothing from the reading.
    func testALineCutShortByTheReachIsNotRead() {
        XCTAssertEqual(RowRedaction.lineReach, 16)
        func filler(_ k: Int) -> CGRect { CGRect(x: 40, y: 300 + CGFloat(k) * 40, width: 80, height: 16) }
        let date = CGRect(x: 300, y: 102, width: 110, height: 16), changed = CGRect(x: 180, y: 102, width: 70, height: 16)
        for distance in [16, 17] {
            let boxes: [CGRect?] = [label, caption, date] + (0 ..< distance - 1).map(filler) + [changed]
            let lines = ["Password:", "current", "2026-12-01"] + (0 ..< distance - 1).map { "row \($0)" } + ["Changed"]
            let found = RowRedaction.stacked(boxes).filter { $0.beside == [0] }
            XCTAssertEqual(found, distance == 16 ? [RowRedaction.Stacked(line: [18, 2], beside: [0], with: [0, 18, 2])] : [], "\(distance)")
            XCTAssertEqual(read(lines, boxes).crossed.text, lines.joined(separator: "\n"), "\(distance)")
            XCTAssertEqual(RowRedaction.rowHits(lines, boxes: boxes, with: Redactor()), [], "\(distance)")
        }
        // Without `Changed` the date is read with the label alone and hidden (a stated limit),
        // so the seventeen-slot case above is the reading being dropped, not the date being safe.
        let alone: [CGRect?] = [label, caption, date] + (0 ..< 16).map(filler)
        let aloneLines = ["Password:", "current", "2026-12-01"] + (0 ..< 16).map { "row \($0)" }
        XCTAssertEqual(read(aloneLines, alone).crossed.text.split(separator: "\n")[2], "[SECRET]")
        // Seventeen slots away and after the value, not between: the value is read and hidden.
        let after = CGRect(x: 440, y: 102, width: 70, height: 16)
        let boxes: [CGRect?] = [label, caption, under] + (0 ..< 16).map(filler) + [after]
        let lines = ["Password:", "current", Self.value] + (0 ..< 16).map { "row \($0)" } + ["copied"]
        XCTAssertEqual(RowRedaction.stacked(boxes).filter { $0.beside == [0] }, [RowRedaction.Stacked(line: [2], beside: [0], with: [0, 2])])
        XCTAssertEqual(read(lines, boxes).crossed.text.split(separator: "\n")[2], "[SECRET]")
    }

    // MARK: - Astra's read after the Neon round

    /// A tall label the row left out, with its value beside its lower half and a row box
    /// beside its upper half: the label is the left-out box here, and the value is hidden,
    /// in the text and for `cheapshot mask` (Astra's fixture: a small mark before the label
    /// keeps it out of the row).
    func testATallLeftOutLabelStillHidesTheValueBesideIt() {
        let boxes: [CGRect?] = [CGRect(x: 40, y: 84, width: 100, height: 14), CGRect(x: 145, y: 84, width: 10, height: 8),
                                CGRect(x: 160, y: 90, width: 90, height: 30), CGRect(x: 270, y: 84, width: 110, height: 6),
                                CGRect(x: 270, y: 102, width: 110, height: 16)]
        let lines = ["Section", "*", "Password:", "current", Self.value]
        XCTAssertEqual(RowRedaction.groups(boxes), [[0, 1, 3]])
        XCTAssertEqual(RowRedaction.stacked(boxes), [RowRedaction.Stacked(line: [2, 4], beside: [0], with: [0, 2, 4])])
        XCTAssertEqual(read(lines, boxes).crossed.text, "Section\n*\nPassword:\ncurrent\n[SECRET]")
        XCTAssertEqual(read(lines, boxes).crossed.report.counts, ["SECRET": 1])
        XCTAssertEqual(RowRedaction.rowHits(lines, boxes: boxes, with: Redactor()), [4])
        // The value in the row and a box of the other line left out with the label: the same.
        let row: [CGRect?] = [CGRect(x: 0, y: 84, width: 140, height: 14), CGRect(x: 270, y: 84, width: 110, height: 14),
                              CGRect(x: 400, y: 84, width: 10, height: 8), CGRect(x: 160, y: 90, width: 90, height: 30),
                              CGRect(x: 420, y: 84, width: 10, height: 6), CGRect(x: 80, y: 102, width: 60, height: 16)]
        let rowLines = ["Details", Self.value, "*", "Password:", "*", "Section"]
        XCTAssertEqual(RowRedaction.groups(row), [[0, 1, 2, 4]])
        XCTAssertEqual(RowRedaction.stacked(row), [RowRedaction.Stacked(line: [5, 3], beside: [1], with: [5, 3, 1])])
        XCTAssertEqual(read(rowLines, row).crossed.text, "Details\n[SECRET]\n*\nPassword:\n*\nSection")
        XCTAssertEqual(RowRedaction.rowHits(rowLines, boxes: row, with: Redactor()), [1])
    }
}
