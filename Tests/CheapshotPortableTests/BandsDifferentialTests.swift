// Swift. Seeded fuzz for `Bands.merge` against a scripted "Vision" (CHE-133, CHE-203; plan 2
// "Differential"). Each page is a ground truth of non-overlapping lines; the whole pass drops the
// small ones, each band returns the lines it holds (a line across a band edge comes back as a
// clipped fragment), and one band in ten misreads a line. Asserts:
// 1. the merged page starts with the whole pass, verbatim and in order (rule 1);
// 2. every ground-truth line under the seam bound (`overlap - 2 * edge`) is on the page exactly
//    once, with its own box, and its true text is the kept reading or an alternate whenever some
//    band read it right;
// 3. a line over the bound that the whole pass dropped is on the page once when some band holds
//    it uncut, and is otherwise covered by confidence-0 fragments with no full-confidence copy;
// 4. a page at or under one band height has no bands and merges to the whole pass;
// 5. a single-line rule redacts every line main's page redacted on the merged page too (rule 1);
//    the pages where a cross-line rule needs the text path guard are counted and printed.
// 3,000 pages by default; 20,000 with CHEAPSHOT_LARGE_FUZZ=1.
import XCTest
@testable import CheapshotPortable
#if canImport(CoreGraphics)
import CoreGraphics
#endif

final class BandsDifferentialTests: XCTestCase {
    private static var pages: Int { ProcessInfo.processInfo.environment["CHEAPSHOT_LARGE_FUZZ"] == "1" ? 20_000 : 3_000 }
    let h = Bands.height
    let bound = CGFloat(Bands.overlap) - 2 * Bands.edge

    struct LCG {
        var s: UInt64
        mutating func next() -> UInt64 { s = s &* 6364136223846793005 &+ 1442695040888963407; return s >> 33 }
        mutating func below(_ n: Int) -> Int { Int(next() % UInt64(n)) }
        mutating func chance(_ k: Int) -> Bool { below(k) == 0 }
    }

    /// Ground truth: lines stacked down the page with gaps, mostly 10 to 20 px, some 30 to 60, a
    /// few taller than the overlap. Every fourth holds a fake token.
    func truth(_ g: inout LCG) -> (lines: [OCRLine], height: Int) {
        let height = g.chance(8) ? 100 + g.below(h - 99) : h + 1 + g.below(3 * h)
        var lines: [OCRLine] = []
        var y = CGFloat(g.below(12))
        var k = 0
        while true {
            let lh: CGFloat = g.chance(25) ? CGFloat(200 + g.below(160)) : g.chance(6) ? CGFloat(30 + g.below(31)) : CGFloat(10 + g.below(11))
            guard y + lh <= CGFloat(height) else { break }
            let text = k % 4 == 0 ? "row \(k) tok SECRET\(k)" : "row \(k) words"
            lines.append(OCRLine(text: text, bbox: CGRect(x: 30, y: y, width: 400 + CGFloat(g.below(800)), height: lh), confidence: 0.9))
            y += lh + CGFloat(2 + g.below(14))
            k += 1
        }
        return (lines, height)
    }

    /// The whole pass: drops every line under 30 px (Vision's floor scales with the image) and
    /// one taller line in twenty.
    func wholePass(_ t: [OCRLine], _ g: inout LCG) -> [OCRLine] {
        t.filter { $0.bbox.height >= 30 && !g.chance(20) }
    }

    /// One band's reading: lines it holds whole, and a clipped fragment of a line across its
    /// edge (text cut short). A misreading band changes the first held line's text.
    func bandPass(_ t: [OCRLine], top: Int, misread: Bool) -> (lines: [OCRLine], misreadText: String?) {
        let t0 = CGFloat(top), t1 = CGFloat(top + h)
        var out: [OCRLine] = []
        var misreadText: String?
        for line in t {
            let b = line.bbox
            if b.minY >= t0 && b.maxY <= t1 {
                var l = line
                if misread && misreadText == nil { l.text = "~" + line.text; misreadText = line.text }
                out.append(l)
            } else if b.maxY > t0 && b.minY < t1 {
                let clip = CGRect(x: b.minX, y: max(b.minY, t0), width: b.width, height: min(b.maxY, t1) - max(b.minY, t0))
                out.append(OCRLine(text: String(line.text.prefix(4)), bbox: clip, confidence: 0.6))
            }
        }
        return (out, misreadText)
    }

    func testMergeAgainstAScriptedVision() throws {
        let single = Redactor(customRules: try RuleFile.parse(try JSONSerialization.data(withJSONObject: [
            ["name": "TOK", "pattern": #"SECRET\d+"#]])))
        let cross = Redactor(customRules: try RuleFile.parse(try JSONSerialization.data(withJSONObject: [
            ["name": "PAIR", "pattern": #"words\nrow \d+ tok"#]])))
        var g = LCG(s: 0x5EA4_0133)
        var banded = 0, added = 0, alternates = 0, fragments = 0, tallWhole = 0, guardNeeded = 0, identity = 0
        for n in 0..<Self.pages {
            let (t, height) = truth(&g)
            let whole = wholePass(t, &g)
            let tops = Bands.plan(height: height)
            var bands: [(top: Int, lines: [OCRLine])] = []
            var wrong: [String: Set<Int>] = [:]          // truth text (unique per page) -> bands that misread it; not keyed by CGRect, Hashable only from macOS 15
            for (k, top) in tops.enumerated() {
                let r = bandPass(t, top: top, misread: g.chance(10))
                if let m = r.misreadText { wrong[m, default: []].insert(k) }
                bands.append((top, r.lines))
            }
            let merged = Bands.merge(whole: whole, bands: bands, imageHeight: height)
            guard Array(merged.lines.prefix(whole.count)) == whole else { return XCTFail("page \(n): rule 1 broken") }
            if tops.isEmpty {
                identity += 1
                XCTAssertEqual(merged, Bands.Merged(lines: whole, alternates: []), "page \(n)")
                continue
            }
            banded += 1
            added += merged.lines.count - whole.count
            alternates += merged.alternates.count
            for line in t {
                let over = merged.lines.filter { $0.confidence > 0 && Bands.overlapsHalf($0.bbox, line.bbox) }
                if line.bbox.height <= bound || whole.contains(line) {
                    guard over.count == 1, over[0].bbox == line.bbox else {
                        return XCTFail("page \(n): \(line.text) at y=\(line.bbox.minY) h=\(line.bbox.height) is on the page \(over.count) times")
                    }
                    // Which bands hold it uncut, and did any read it right?
                    let held = tops.indices.filter {
                        CGFloat(tops[$0]) <= line.bbox.minY && line.bbox.maxY <= CGFloat(tops[$0] + h)
                            && !Bands.isCut(line.bbox, top: tops[$0], bandHeight: h, imageHeight: height)
                    }
                    let rightSomewhere = whole.contains(line) || held.contains { !(wrong[line.text]?.contains($0) ?? false) }
                    if rightSomewhere {
                        XCTAssertTrue(over[0].text == line.text || merged.alternates.contains { $0.text == line.text },
                                      "page \(n): the true reading of \(line.text) was lost")
                    }
                } else {
                    // Taller than the seam bound and missing from the whole pass. The bound only
                    // promises an uncut copy for shorter lines; a taller one may still sit whole in
                    // some band. Either it is on the page once with its own box, or no band held it
                    // uncut and confidence-0 fragments cover it.
                    let uncut = tops.indices.contains {
                        CGFloat(tops[$0]) <= line.bbox.minY && line.bbox.maxY <= CGFloat(tops[$0] + h)
                            && !Bands.isCut(line.bbox, top: tops[$0], bandHeight: h, imageHeight: height)
                    }
                    if uncut {
                        XCTAssertTrue(over.count == 1 && over[0].bbox == line.bbox,
                                      "page \(n): tall line \(line.text) held uncut is on the page \(over.count) times")
                        tallWhole += 1
                    } else {
                        XCTAssertTrue(over.isEmpty, "page \(n): tall line \(line.text) cut everywhere has a full-confidence copy")
                        let frags = merged.lines.filter { $0.confidence == 0 && $0.bbox.intersects(line.bbox) }
                        XCTAssertFalse(frags.isEmpty, "page \(n): tall line \(line.text) has no fragment")
                        XCTAssertGreaterThanOrEqual(Bands.coveredShare(line.bbox, by: frags.map(\.bbox)), 0.99, "page \(n)")
                        fragments += frags.count
                    }
                }
            }
            // Rule 1 keeps main's lines verbatim, so a single-line rule redacts each of them alike.
            let mainPage = Layout.text(Layout.render(whole)), mergedPage = Layout.text(Layout.render(merged.lines))
            let mainRed = single.redact(mainPage).text.split(separator: "\n").map(String.init)
            let altered = Set(zip(mainPage.split(separator: "\n").map(String.init), mainRed).filter { $0 != $1 }.map(\.0))
            let mergedRed = single.redact(mergedPage).text.split(separator: "\n").map(String.init)
            XCTAssertTrue(altered.isDisjoint(with: mergedRed), "page \(n): a line main redacted shows on the merged page")
            // A cross-line rule can lose its match when a band line lands between its two lines.
            let mainCross = cross.redact(mainPage).text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            let mainLines = mainPage.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            if mainCross.count == mainLines.count {
                let crossAltered = Set(zip(mainLines, mainCross).filter { $0 != $1 }.map(\.0))
                let mergedCross = cross.redact(mergedPage).text.split(separator: "\n").map(String.init)
                if !crossAltered.isDisjoint(with: mergedCross) { guardNeeded += 1 }
            }
        }
        print("bands differential: \(Self.pages) pages, \(banded) banded, \(identity) unbanded, \(added) lines added, "
              + "\(alternates) alternates, \(tallWhole) tall lines read whole, \(fragments) tall-line fragments, "
              + "cross-line guard needed on \(guardNeeded)")
        XCTAssertGreaterThan(added, 0); XCTAssertGreaterThan(alternates, 0); XCTAssertGreaterThan(fragments, 0); XCTAssertGreaterThan(tallWhole, 0)
        XCTAssertGreaterThan(identity, 0)
    }
}
