// Swift. Strictness fuzz for ReadCoverage (CHE-133, CHE-203; plan 2R "Strictness proof").
// 1. Against the old count rule (thin when reads < 0.85 x probe boxes, at 5 or more boxes): on
//    every page where no read box touches two or more probe boxes, old thin implies new thin
//    (each covered probe box then has a read box of its own, so covered <= reads). Every page the
//    new rule accepts and the old refused has a read box over two or more probe boxes and a
//    covered share of at least 0.85: the fast pass split lines the read covers.
// 2. Monotonicity: adding read boxes never adds an unread box, and never makes a read thin, so a
//    banded read (which holds the whole pass, merge rule 1) is never thinner than the whole pass.
// Seeded; 3,000 pages by default and 20,000 with CHEAPSHOT_LARGE_FUZZ=1.
import XCTest
@testable import CheapshotPortable
#if canImport(CoreGraphics)
import CoreGraphics
#endif

final class ReadCoverageDifferentialTests: XCTestCase {
    private static var pages: Int { ProcessInfo.processInfo.environment["CHEAPSHOT_LARGE_FUZZ"] == "1" ? 20_000 : 3_000 }

    struct LCG {
        var s: UInt64
        mutating func next() -> UInt64 { s = s &* 6364136223846793005 &+ 1442695040888963407; return s >> 33 }
        mutating func below(_ n: Int) -> Int { Int(next() % UInt64(n)) }
        mutating func chance(_ k: Int) -> Bool { below(k) == 0 }
        mutating func unit() -> CGFloat { CGFloat(below(1_000_001)) / 1_000_000 }
    }

    /// One page: probe boxes on rows (one or two panes, rows sometimes split into fragments, a few
    /// strays), and read boxes over a random subset of the rows, padded or shifted, sometimes
    /// merged over two rows, sometimes in the wrong place, with the odd degenerate box.
    func page(_ g: inout LCG) -> (probe: [CGRect], read: [CGRect]) {
        let rows = g.below(45)
        let pitch = CGFloat(14 + g.below(20)), ink = CGFloat(8 + g.below(Int(pitch) - 7))
        let panes: [(x: CGFloat, w: CGFloat)] = g.chance(3) ? [(40, 500), (700, 500)] : [(40, CGFloat(300 + g.below(900)))]
        var probe: [CGRect] = [], read: [CGRect] = []
        for pane in panes {
            let readShare = g.unit()
            for i in 0..<rows {
                let r = CGRect(x: pane.x, y: 20 + CGFloat(i) * pitch, width: pane.w, height: ink)
                let k = g.chance(3) ? 1 + g.below(6) : 1
                for j in 0..<k {
                    probe.append(CGRect(x: r.minX + r.width * CGFloat(j) / CGFloat(k), y: r.minY, width: r.width / CGFloat(k), height: ink))
                }
                guard g.unit() < readShare else { continue }
                let pad = CGFloat(g.below(5))
                var box = r.insetBy(dx: -pad, dy: -pad)
                if g.chance(8) { box = box.offsetBy(dx: 0, dy: (g.unit() - 0.5) * pitch) }                 // drifted
                if g.chance(10) { box.size.height += pitch }                                                // merged with the next row
                if g.chance(12) { box.size.width *= g.unit() }                                              // read only part of the row
                read.append(box)
            }
        }
        for _ in 0..<g.below(4) {
            probe.append(CGRect(x: g.unit() * 1200, y: g.unit() * 900, width: 10 + g.unit() * 200, height: 6 + g.unit() * 20))
        }
        if g.chance(6) {                                                                                     // the wrong place
            read += (0..<g.below(30)).map { CGRect(x: 40, y: 2000 + CGFloat($0) * 20, width: 900, height: 15) }
        }
        if g.chance(15) { read += [.zero, .null, CGRect(x: CGFloat.nan, y: 0, width: 5, height: 5)] }
        return (probe, read)
    }

    func oldThin(probe: [CGRect], read: [CGRect]) -> Bool {
        probe.count >= ReadCoverage.minProbe && Double(read.count) < ReadCoverage.minShare * Double(probe.count)
    }

    func touches(_ a: CGRect, _ b: CGRect) -> Bool {
        let i = a.intersection(b)
        return !i.isNull && i.width > 0 && i.height > 0
    }

    func testTheOldCountRuleImpliesTheNewOneWhereNoReadBoxSpansTwoProbeBoxes() {
        var g = LCG(s: 0xC0FFEE_133)
        var eligible = 0, bothThin = 0, newOnly = 0, oldOnly = 0
        for n in 0..<Self.pages {
            let (probe, rawRead) = page(&g)
            // The old rule counted lines; degenerate read boxes are not lines either side ever reads.
            let read = rawRead.compactMap(ReadCoverage.usable)
            let new = ReadCoverage.isThin(probe: probe, read: read)
            let old = oldThin(probe: probe, read: read)
            let spans = read.contains { r in probe.filter { touches(r, $0) }.count >= 2 }
            if !spans {
                eligible += 1
                if old && !new { return XCTFail("page \(n): old thin, new not, and no read box spans two probe boxes") }
            }
            if old && new { bothThin += 1 }
            if new && !old { newOnly += 1 }
            if old && !new {
                oldOnly += 1
                XCTAssertTrue(spans, "page \(n): accepted only because of a read box over two probe boxes")
                let covered = probe.count - ReadCoverage.unread(probe: probe, read: read).count
                XCTAssertGreaterThanOrEqual(Double(covered), ReadCoverage.minShare * Double(probe.count), "page \(n)")
            }
        }
        print("coverage vs count: \(Self.pages) pages, \(eligible) with no spanning read box, both thin \(bothThin), "
              + "new only \(newOnly), old only (split lines read) \(oldOnly)")
        XCTAssertGreaterThan(newOnly, 0, "the fuzz must reach the wrong-place case")
        XCTAssertGreaterThan(oldOnly, 0, "the fuzz must reach the split-line case")
    }

    func testAddingReadBoxesNeverMakesAReadThinner() {
        var g = LCG(s: 0xBA4D_203)
        var thinBefore = 0, rescued = 0
        for n in 0..<Self.pages {
            let (probe, whole) = page(&g)
            // The "bands": more read boxes, some new rows, some repeats of whole-pass boxes.
            var extra: [CGRect] = []
            for _ in 0..<g.below(20) {
                if !whole.isEmpty && g.chance(3) { extra.append(whole[g.below(whole.count)]) }
                else if !probe.isEmpty { extra.append(probe[g.below(probe.count)].insetBy(dx: -CGFloat(g.below(4)), dy: 0)) }
            }
            let banded = whole + extra
            let before = Set(ReadCoverage.unread(probe: probe, read: whole).map { "\($0)" })
            let after = ReadCoverage.unread(probe: probe, read: banded).map { "\($0)" }
            guard after.allSatisfy(before.contains) else { return XCTFail("page \(n): a band added an unread box") }
            let t0 = ReadCoverage.isThin(probe: probe, read: whole), t1 = ReadCoverage.isThin(probe: probe, read: banded)
            if t1 && !t0 { return XCTFail("page \(n): more read boxes made the read thin") }
            if t0 { thinBefore += 1 }
            if t0 && !t1 { rescued += 1 }
        }
        print("monotonicity: \(Self.pages) pages, whole pass thin \(thinBefore), rescued by more boxes \(rescued)")
        XCTAssertGreaterThan(rescued, 0)
    }
}
