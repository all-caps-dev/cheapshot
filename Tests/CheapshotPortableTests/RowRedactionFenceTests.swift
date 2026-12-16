// Swift. CHE-864: a ``` fence line that `Layout.textParts` puts between two boxes of one row
// used to end the row, so the key stayed on one side of the fence and the value printed bare on
// the other. The three pages here are the ones the 160k differential fuzz found leaking more on
// the stack 5 branch than on main (fix-worseclass.log, 2026-12-13): each band's readings exactly
// as logged, merged by `Bands.merge`, laid out by `Layout.render`, then `RowRedaction.redact`.
//
// Secret-shaped values are joined from two halves at runtime (as in RowRedactionTests), so no
// whole fake secret sits in this file.
import XCTest
#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import CheapshotPortable

final class RowRedactionFenceTests: XCTestCase {
    static let apiValue = "Zq7mW2" + "xK9pLt"
    static let password = "hunter" + "2xyz"
    static let secretValue = "Mn4bV7" + "cX1zLk"

    /// One band reading: text, left and right edge, top, height (as the fuzz log prints them).
    func R(_ t: String, _ x0: CGFloat, _ x1: CGFloat, _ y: CGFloat, _ h: CGFloat) -> OCRLine {
        OCRLine(text: t, bbox: CGRect(x: x0, y: y, width: x1 - x0, height: h), confidence: 0.9)
    }

    /// The fuzz page: three bands' worth of height, every planned band top, the logged readings
    /// in the logged order; merged, laid out and redacted as the text path does.
    func redacted(_ given: [Int: [OCRLine]]) -> (text: String, rendered: [RenderedLine]) {
        let H = 3 * Bands.height
        let bands = Bands.plan(height: H).map { top in (top: top, lines: given[top] ?? []) }
        let m = Bands.merge(whole: [], bands: bands, imageHeight: H)
        let rendered = Layout.render(m.lines)
        return (RowRedaction.redact(rendered, alternates: m.alternates, with: Redactor()).text, rendered)
    }

    /// Longest run of `secret`'s characters still readable in `text` (the fuzz's measure).
    func visible(_ secret: String, in text: String) -> Int {
        let a = Array(secret), b = Array(text)
        var best = 0, prev = Array(repeating: 0, count: b.count + 1)
        for i in a.indices {
            var cur = Array(repeating: 0, count: b.count + 1)
            for j in b.indices where a[i] == b[j] { cur[j + 1] = prev[j] + 1; best = max(best, cur[j + 1]) }
            prev = cur
        }
        return best
    }

    /// The secret shows fewer than 4 characters in a row, and the join across the fence moved
    /// nothing: same line count as the raw layout, the ``` lines where the layout put them.
    func assertHidden(_ secret: String, _ out: (text: String, rendered: [RenderedLine]), file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(out.rendered.contains { $0.fenced } && out.rendered.contains { !$0.fenced },
                      "fixture: the page has a fence boundary", file: file, line: line)
        func split(_ t: String) -> [String] { t.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) }
        let raw = split(Layout.text(out.rendered)), got = split(out.text)
        XCTAssertEqual(got.count, raw.count, file: file, line: line)
        XCTAssertEqual(got.indices.filter { got[$0] == "```" }, raw.indices.filter { raw[$0] == "```" }, file: file, line: line)
        XCTAssertLessThan(visible(secret, in: out.text), 4, out.text.replacingOccurrences(of: "\n", with: " | "), file: file, line: line)
    }

    /// The text form: a key box, a fence slot and its value box on one row. Named as a fence,
    /// the slot is stepped over, the value is hidden and the hit counts once; not named (main's
    /// behavior, and every caller that passes no fences), the slot still ends the row.
    func testNamedFenceSlotIsSteppedOverAndCountsOnce() {
        let text = "password:\n```\n" + Self.password
        let boxes: [CGRect?] = [CGRect(x: 40, y: 100, width: 74, height: 16), nil,
                                CGRect(x: 121, y: 100, width: 80, height: 16)]
        let fenced = RowRedaction.redact(text, boxes: boxes, fences: [1], with: Redactor())
        XCTAssertEqual(fenced.text, "password:\n```\n[SECRET]")
        XCTAssertEqual(fenced.report.counts["SECRET"], 1)
        let plain = RowRedaction.redact(text, boxes: boxes, with: Redactor())
        XCTAssertEqual(plain.text, text)
        XCTAssertNil(plain.report.counts["SECRET"])
    }

    /// "SPACES ONLY + a band misses a piece": the fence closes between `secret` and
    /// `= <value> #` on the third row.
    func testFenceClosesInsideSecretRow() {
        let out = redacted([
            320: [R("export API_KEY=" + Self.apiValue, 40, 257, 661, 16), R("# prod", 262, 313, 661, 17),
                  R("ssh -i", 40, 89, 682, 15), R("key -p 22 root@host", 98, 249, 683, 15),
                  R("secret", 42, 90, 703, 15), R("= " + Self.secretValue + " #", 98, 223, 701, 16), R("dev key", 230, 290, 705, 17)],
            640: [R("export API_KEY=" + Self.apiValue, 42, 256, 657, 17), R("# prod", 263, 314, 658, 15),
                  R("ssh", 38, 62, 682, 17), R("-i key", 71, 121, 683, 17), R("-p 22 root@host", 127, 247, 684, 15),
                  R("secret", 38, 87, 704, 15), R("=", 96, 106, 703, 17), R(Self.secretValue, 111, 209, 703, 17),
                  R("# dev key", 215, 290, 705, 16)],
        ])
        assertHidden(Self.secretValue, out)
        assertHidden(Self.apiValue, out)
    }

    /// "clean": the fence closes between `password:` and `hunter2xyz user:` on the last row.
    func testFenceClosesInsidePasswordRow() {
        let out = redacted([
            320: [R("k=", 41, 57, 734, 16), R("v9x8", 56, 86, 731, 16), R("id=77", 96, 135, 730, 15), R("pw=zz1", 146, 194, 733, 16),
                  R("ssh -i", 41, 87, 751, 15), R("key -p", 98, 145, 753, 15), R("22 root@host", 151, 248, 752, 17),
                  R("password:", 40, 114, 773, 17), R(Self.password + " user:", 121, 248, 773, 15), R("bob", 254, 280, 773, 15)],
            640: [R("k=v9x8 id=77", 40, 138, 733, 17), R("pw=zz1", 144, 193, 730, 15),
                  R("ssh", 40, 66, 749, 17), R("-i key", 72, 122, 752, 15), R("-p 22 root@host", 128, 250, 751, 15),
                  R("password:", 40, 114, 770, 17), R(Self.password + " user:", 121, 250, 773, 17), R("bob", 256, 281, 770, 15)],
        ])
        assertHidden(Self.password, out)
    }

    /// "big jitter": the fence opens between `secret` and `= <value> # dev key` on the second row.
    func testFenceOpensInsideSecretRow() {
        let out = redacted([
            640: [R("password: " + Self.password + " user: b", 39, 266, 1002, 16), R("secret", 42, 87, 1025, 16),
                  R("= " + Self.secretValue + " # dev key", 95, 288, 1025, 17), R("ssh -i key", 39, 119, 1048, 16),
                  R("-p 22 root@host", 127, 249, 1049, 17)],
            960: [R("password: " + Self.password + " user: bob", 38, 280, 1004, 15), R("s", 42, 50, 1022, 16),
                  R("ret = " + Self.secretValue + " # dev", 65, 258, 1021, 16), R("key", 264, 286, 1023, 17),
                  R("ssh -i", 39, 85, 1048, 17), R("k", 97, 101, 1049, 16), R("ey -p 22 root@hos", 104, 241, 1045, 17),
                  R("t", 239, 249, 1047, 15)],
            1024: [R("ssh -i key -p 22 root@host", 40, 246, 1045, 17)],
        ])
        assertHidden(Self.secretValue, out)
        assertHidden(Self.password, out)
    }

    /// A PDF's page marker and the blank line between pages still end a row: only a fence line
    /// is stepped over. Two boxes at the same place on two pages are never one row.
    func testPageBreakStillEndsRow() {
        let k = CGRect(x: 40, y: 100, width: 100, height: 16), v = CGRect(x: 150, y: 100, width: 120, height: 16)
        let text = "--- page 1 ---\npassword:\n\n--- page 2 ---\n" + Self.password
        let out = RowRedaction.redact(text, boxes: [nil, k, nil, nil, v], with: Redactor())
        XCTAssertEqual(out.text, text, "no fence slots named: every nil slot ends a row, as before")
        let fenced = RowRedaction.redact("password:\n```\n" + Self.password, boxes: [k, nil, v], fences: [1], with: Redactor())
        XCTAssertFalse(fenced.text.contains(Self.password), "a named fence slot is stepped over")
    }

    /// Review of 05352aa, finding 1: OCR put a space inside the value (`= Mn4bV7 cX1zLk`) and a
    /// banded read set aside an alternate that reads it whole. A row joined across the fence
    /// would hide only the first half (a SECRET value stops at a space). The alternates pass
    /// runs before the crossing pass, on the box as read, and hides the whole box, so the
    /// crossing pass leaves that box alone. Without the fence (an ordinary row) the row pass
    /// hides the first half and the alternates pass keeps that box's text, so the second half
    /// showed on main; the extension pass (CHE-882) finds the alternate's hidden run in the box
    /// as read and hides the rest of it.
    func testRowPassHalfHitStillCoveredByAlternate() {
        let half1 = "Mn4bV7", half2 = "cX1zLk"
        let k1 = CGRect(x: 42, y: 703, width: 48, height: 16), k2 = CGRect(x: 98, y: 703, width: 125, height: 16)
        let alt = OCRLine(text: "= " + half1 + half2, bbox: CGRect(x: 98, y: 702, width: 118, height: 17), confidence: 0.9)
        let fenced = RowRedaction.redact("secret\n```\n= " + half1 + " " + half2, boxes: [k1, nil, k2], fences: [1],
                                         alternates: [alt], with: Redactor())
        XCTAssertFalse(fenced.text.contains(half2), fenced.text)
        XCTAssertFalse(fenced.text.contains(half1), fenced.text)
        let plain = RowRedaction.redact("secret\n= " + half1 + " " + half2, boxes: [k1, k2], alternates: [alt], with: Redactor())
        XCTAssertEqual(plain.text, "secret\n= [SECRET]")
        XCTAssertEqual(plain.report.counts, ["SECRET": 1])
    }

    /// The crossing pass counts only the tokens it writes. A Bearer hit takes the space between
    /// the key box and the value box, so its token belongs in both. With both boxes written the
    /// value box's copy repeats the key box's and counts once. With the key box changed by the
    /// alternates pass, its piece (`Authorization: [BEARER]`) still lays over its line with only
    /// more text under a token, so it is merged and written too (Astra review of f4e15ae), and
    /// the token still counts once.
    func testCrossingCountsOnceWhetherTheBoxBeforeIsLeftOrChanged() {
        let token = "eyJhbGciOiJIUzI1" + "NiJ9.abcDEF123456"
        let boxes: [CGRect?] = [CGRect(x: 40, y: 100, width: 140, height: 16), nil,
                                CGRect(x: 190, y: 100, width: 200, height: 16)]
        let names = Set(Redactor().rules.map(\.name))
        for (left, key) in [(Set([0, 2]), "Authorization: [BEARER]"), (Set([2]), "Authorization: [BEARER]")] {
            var lines = ["Authorization: Bearer", "```", token]
            var keyed = RowRedaction.Keyed(Redactor())
            let report = RowRedaction.crossing(&lines, boxes: boxes, fences: [1], left: left, keyed: &keyed, names: names)
            XCTAssertEqual(lines, [key, "```", "[BEARER]"], "left \(left.sorted())")
            XCTAssertEqual(report.counts, ["BEARER": 1], "left \(left.sorted())")
        }
    }

    /// Review of 5a2d1e5, finding 1: the alternate misreads one glyph (`1` as `l`), so no word
    /// of the box sits inside its run. With the fence ending the row (before CHE-864) the
    /// alternates pass fails closed and the whole box becomes a token; the row that now crosses
    /// the fence must not leave `cX1zLk` showing. The same row with no fence showed it on main
    /// too; the extension pass (CHE-872) places the misread run in the box as read.
    func testFenceRowWithMisreadAlternateHidesWholeValue() {
        let half1 = "Mn4bV7", half2 = "cX1zLk"
        let k1 = CGRect(x: 42, y: 703, width: 48, height: 16), k2 = CGRect(x: 98, y: 703, width: 125, height: 16)
        let alt = OCRLine(text: "= " + half1 + "cXlzLk", bbox: CGRect(x: 98, y: 702, width: 118, height: 17), confidence: 0.9)
        let text = "secret\n```\n= " + half1 + " " + half2
        let ended = RowRedaction.redact(text, boxes: [k1, nil, k2], alternates: [alt], with: Redactor())
        let fenced = RowRedaction.redact(text, boxes: [k1, nil, k2], fences: [1], alternates: [alt], with: Redactor())
        XCTAssertEqual(ended.text, "secret\n```\n[SECRET]")
        XCTAssertFalse(fenced.text.contains(half2), fenced.text)
        XCTAssertFalse(fenced.text.contains(half1), fenced.text)
        XCTAssertEqual(fenced.text.components(separatedBy: "\n").count, 3)
        let plain = RowRedaction.redact("secret\n= " + half1 + " " + half2, boxes: [k1, k2], alternates: [alt], with: Redactor())
        XCTAssertEqual(plain.text, "secret\n= [SECRET]")
        XCTAssertEqual(plain.report.counts, ["SECRET": 1])
    }

    /// Fuzz of 05352aa ("clean+tall+whole"): with the fence simply stepped over, the tall box
    /// `password: export AP` before the fence took `hunter2xyz user: bob` into its own row, so
    /// the `password:` box beside the value (the row main joins) never met it. Main's rows come
    /// first now, so the value is hidden as on main.
    func testFenceStepDoesNotStealMainsRow() {
        let out = redacted([
            640: [R("password: export AP", 38, 113, 985, 34), R("password:", 41, 112, 984, 17),
                  R(Self.password + " user: bob", 122, 280, 985, 17), R("export API_KEY=Zq7mW2xK9p", 42, 239, 1006, 15),
                  R("Lt # prod", 242, 312, 1002, 16)],
            960: [R("password:", 39, 113, 985, 17), R(Self.password + " user: bob", 122, 278, 987, 17),
                  R("export API_K", 39, 138, 1002, 16), R("EY=Zq7mW2xK9pLt", 135, 258, 1002, 16), R("# prod", 265, 310, 1002, 16)],
        ])
        assertHidden(Self.password, out)
    }

    /// Review of 69847d7 (try 4), B1: a tall alternate (`Basic <value>`, 40 px over a 16 px box,
    /// so not on that box's line) over a box that reads `x9Basic <value>`, with `password:` across
    /// the fence. Try 4 let the row that crosses the fence rewrite the box first, and the value
    /// showed. The alternates pass now reads the lines main reads, so it hides the value as main
    /// does, and the crossing pass leaves the box it changed alone.
    func testTallOffLineAlternateAcrossFenceHidesValue() {
        let v = "dXNlcjpw" + "YXNz"
        let text = "password:\n```\nx9Basic " + v
        let k1 = CGRect(x: 40, y: 100, width: 80, height: 16), k2 = CGRect(x: 130, y: 100, width: 170, height: 16)
        let alt = OCRLine(text: "Basic " + v, bbox: CGRect(x: 140, y: 88, width: 150, height: 40), confidence: 0.9)
        let main = RowRedaction.redact(text, boxes: [k1, nil, k2], alternates: [alt], with: Redactor())
        let fenced = RowRedaction.redact(text, boxes: [k1, nil, k2], fences: [1], alternates: [alt], with: Redactor())
        XCTAssertFalse(fenced.text.contains(v), fenced.text)
        XCTAssertLessThanOrEqual(visible(v, in: fenced.text), visible(v, in: main.text), "hides at least what main hides")
        XCTAssertEqual(fenced.text.components(separatedBy: "\n").count, 3)
    }

    /// Review of 69847d7 (try 4), B2: two alternates, one a whole-row reading with a misread key
    /// (`secrct`) and one that misreads a glyph of the value, over `= Mn4bV7 cX1zLk` with
    /// `secret` across the fence. Neither half of the value may show, and the page hides at least
    /// what main hides.
    func testTwoAlternatesWithMisreadsAcrossFenceHideValue() {
        let half1 = "Mn4bV7", half2 = "cX1zLk"
        let text = "secret\n```\n= " + half1 + " " + half2
        let k1 = CGRect(x: 42, y: 703, width: 48, height: 16), k2 = CGRect(x: 98, y: 703, width: 125, height: 16)
        let first = OCRLine(text: "secrct = " + half1 + " " + half2 + " password=Qw3=rty9z",
                            bbox: CGRect(x: 42, y: 702, width: 300, height: 17), confidence: 0.9)
        let alt = OCRLine(text: "= " + half1 + "cXlzLk", bbox: CGRect(x: 98, y: 702, width: 118, height: 17), confidence: 0.9)
        let main = RowRedaction.redact(text, boxes: [k1, nil, k2], alternates: [first, alt], with: Redactor())
        let fenced = RowRedaction.redact(text, boxes: [k1, nil, k2], fences: [1], alternates: [first, alt], with: Redactor())
        XCTAssertFalse(fenced.text.contains(half2), fenced.text)
        XCTAssertFalse(fenced.text.contains(half1), fenced.text)
        for secret in [half1, half2, half1 + half2] {
            XCTAssertLessThanOrEqual(visible(secret, in: fenced.text), visible(secret, in: main.text), "hides at least what main hides")
        }
    }

    /// Review of f4e15ae, finding 1 (bot and Astra): a key in a written box must reach a value
    /// in a box the alternates pass changed. The value box holds `hunter2xyz [EMAIL]` from that
    /// pass; the crossing pass's `[SECRET]` lays over that line with only more text under
    /// tokens, so it merges in and the `[EMAIL]` that pass wrote stays.
    func testCrossingMergesIntoABoxTheAlternatesPassChanged() {
        let password = "hunter" + "2xyz"
        let boxes: [CGRect?] = [CGRect(x: 40, y: 100, width: 74, height: 16), nil,
                                CGRect(x: 121, y: 100, width: 150, height: 16)]
        var lines = ["password:", "```", password + " [EMAIL]"]
        let names = Set(Redactor().rules.map(\.name))
        var keyed = RowRedaction.Keyed(Redactor())
        let report = RowRedaction.crossing(&lines, boxes: boxes, fences: [1], left: [0], keyed: &keyed, names: names)
        XCTAssertEqual(lines, ["password:", "```", "[SECRET] [EMAIL]"])
        XCTAssertEqual(report.counts, ["SECRET": 1])
    }

    /// Astra review of f4e15ae (HIGH): `testTallOffLineAlternateAcrossFenceHidesValue` with a
    /// password in front of the Basic value. The Basic alternate rewrites only the value's end of
    /// the box, so the box is no longer as the row pass wrote it; the password beside the fenced
    /// `password:` must still be hidden, and so must the Basic value.
    func testPasswordBeforeAlternateValueAcrossFenceIsHidden() {
        let v = "dXNlcjpw" + "YXNz"
        let text = "password:\n```\n" + Self.password + " x9Basic " + v
        let k1 = CGRect(x: 40, y: 100, width: 80, height: 16), k2 = CGRect(x: 130, y: 100, width: 250, height: 16)
        let alt = OCRLine(text: "Basic " + v, bbox: CGRect(x: 220, y: 88, width: 150, height: 40), confidence: 0.9)
        let main = RowRedaction.redact(text, boxes: [k1, nil, k2], alternates: [alt], with: Redactor())
        let fenced = RowRedaction.redact(text, boxes: [k1, nil, k2], fences: [1], alternates: [alt], with: Redactor())
        XCTAssertNotEqual(main.text.components(separatedBy: "\n")[2], Self.password + " x9Basic " + v,
                          "the alternates pass changed the value box")
        XCTAssertFalse(fenced.text.contains(Self.password), fenced.text)
        XCTAssertFalse(fenced.text.contains(v), fenced.text)
        for secret in [Self.password, v] {
            XCTAssertLessThanOrEqual(visible(secret, in: fenced.text), visible(secret, in: main.text), "hides at least what main hides")
        }
        XCTAssertEqual(fenced.text.components(separatedBy: "\n").count, 3)
    }

    /// A box the alternates pass changed whose piece cannot be laid over its line (here the cut
    /// moved the key's text into it) keeps the line that pass wrote, as main prints it.
    func testCrossingLeavesAChangedBoxWhosePieceDoesNotLayOver() {
        let boxes: [CGRect?] = [CGRect(x: 40, y: 100, width: 74, height: 16), nil,
                                CGRect(x: 121, y: 100, width: 150, height: 16)]
        let names = Set(Redactor().rules.map(\.name))
        var lines = ["password:", "```", "[EMAIL] hunter" + "2xyz"]
        var keyed = RowRedaction.Keyed(Redactor())
        let before = lines
        _ = RowRedaction.crossing(&lines, boxes: boxes, fences: [1], left: [0], keyed: &keyed, names: names)
        // Whatever the cut gives, the changed box either keeps its line or only gains tokens.
        XCTAssertNotNil(RowRedaction.hiddenRuns(raw: before[2], redacted: lines[2], names: names), lines[2])
        XCTAssertTrue(lines[2].contains("[EMAIL]"), lines[2])
    }

    /// Astra review of f4e15ae (MED): every row's span is checked against the fence slots by
    /// binary search, not by a scan of every fence. 30,000 rows, each split by its own fence
    /// (a 3,000-page PDF at 10 rows a page), pick out their crossers in well under a second;
    /// the scan took about 30,000 x 30,000 steps here.
    func testCrossingScalesWithManyFences() {
        let rowsCount = 30_000
        var boxes: [CGRect?] = [], lines: [String] = [], fences = Set<Int>()
        for r in 0 ..< rowsCount {
            let y = CGFloat(r) * 20
            fences.insert(boxes.count + 1)
            boxes += [CGRect(x: 40, y: y, width: 74, height: 16), nil, CGRect(x: 121, y: y, width: 150, height: 16)]
            lines += ["note \(r)", "```", "plain text \(r)"]
        }
        let names = Set(Redactor().rules.map(\.name))
        var keyed = RowRedaction.Keyed(Redactor())
        let before = lines
        let start = Date()
        let report = RowRedaction.crossing(&lines, boxes: boxes, fences: fences, left: [], keyed: &keyed, names: names)
        let took = Date().timeIntervalSince(start)
        XCTAssertEqual(lines, before)
        XCTAssertEqual(report.counts, [:])
        XCTAssertEqual(RowRedaction.groups(boxes, fences: fences).count, rowsCount)
        XCTAssertLessThan(took, 10, "crossing over \(rowsCount) fenced rows took \(took)s")
    }
}
