// Swift. Differential tests: the live `Layout` against main's frozen copy (`LayoutMainCE8487D`).
//
// CHE-140 changes where `columns` and `readingOrder` read a box's edges from: the stored
// origin and size instead of `CGRect.minX`/`maxX`/`minY`. On Apple platforms CoreGraphics
// already computes those edges the same way, so every output here must be *equal* to main's.
// Any difference is a loss: a line that moves can split a multi-line secret across a redaction.
//
// CHE-933, CHE-934 and CHE-935 add a second order, for the text shown to the model only
// (`Layout.shownColumns`, `Layout.shown`). Main's layout above it is unchanged and is what every
// redaction and mask caller reads, so it must still equal main on every page. The shown order
// must hold exactly the lines main renders: none lost, none duplicated, numbered 1...N.
//
// Seeded, so a failure reproduces. 5,000 pages by default (a few seconds in debug); 1,000,000 with
// CHEAPSHOT_LARGE_FUZZ=1 (the repo's switch for the big runs).
import XCTest
#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import CheapshotPortable

final class LayoutMainOracleTests: XCTestCase {

    // MARK: - Seeded generator

    /// SplitMix64: small, fast and the same on every platform, so a seed names one page set.
    struct Rng {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        /// 0 ..< n.
        mutating func int(_ n: Int) -> Int { Int(next() % UInt64(n)) }
        /// True one time in `n`.
        mutating func oneIn(_ n: Int) -> Bool { int(n) == 0 }
        /// A uniform value in 0 ..< 1.
        mutating func unit() -> CGFloat { CGFloat(next() >> 11) / CGFloat(1 << 53) }
    }

    /// The values a broken origin can carry: NaN, both infinities, 0.
    static let originSpecials: [CGFloat] = [.nan, .infinity, -.infinity, 0, -0.0]
    /// The values a broken size can carry: the same, plus negative sizes and a huge one.
    ///
    /// A huge value is kept to positive sizes on purpose. A finite edge past `Int.max` rows or
    /// cells (a top at y = 1e300, or a left edge at x = +-1e300 inside a fenced run) traps in
    /// main's `Int(_:)` conversions (`readingOrder`'s `row`, `render`'s indent): a crash on main
    /// itself, outside CHE-140, so the fuzz cannot compare outputs there. A size of 1e300 only
    /// ever lands in a right or bottom edge or a cell width, which never reach an `Int(_:)`.
    static let sizeSpecials: [CGFloat] = originSpecials + [-16, -300, 1e300]

    /// One page: 1 to 40 lines in one, two or three panes. Boxes come from a grid (row pitch,
    /// pane origin, indent in cells) with jitter that is sometimes whole pixels, so ties in row,
    /// left edge and top are common. One line in five gets a special value in x, y, width or
    /// height (see `sizeSpecials` for the one limit), and some lines repeat the previous line's origin with a different width.
    static func page(_ rng: inout Rng) -> [OCRLine] {
        let paneCount = 1 + rng.int(3)
        let paneX: [CGFloat] = [[0], [0, 700], [0, 500, 1000]][paneCount - 1]
        let pitch: CGFloat = [14, 16, 20][rng.int(3)]
        let count = 1 + rng.int(40)
        var lines: [OCRLine] = []
        for i in 0..<count {
            let pane = rng.int(paneCount)
            let cell: CGFloat = [7, 8, 9.6, 15][rng.int(4)]
            // Unique text so the order of `sorted` can be read back from the strings; the filler
            // length varies so `cellWidth` (width over character count) varies with it.
            let text = "\(i)#" + String(repeating: ["a", " ", "x"][rng.int(3)], count: rng.int(30))
            func jitter(_ scale: CGFloat) -> CGFloat {
                switch rng.int(3) {
                case 0: return 0
                case 1: return CGFloat(rng.int(5) - 2)              // whole pixels: ties stay ties
                default: return (rng.unit() - 0.5) * scale
                }
            }
            var x = paneX[pane] + CGFloat(rng.int(8)) * cell + jitter(cell)
            var y = CGFloat(rng.int(30)) * pitch + jitter(pitch)
            var w = cell * CGFloat(text.count) + jitter(cell * 2)
            var h = pitch + jitter(pitch / 2)
            // Same origin as the line before, different width.
            if let prev = lines.last, rng.oneIn(6) {
                x = prev.bbox.origin.x; y = prev.bbox.origin.y
                w = prev.bbox.size.width + CGFloat(1 + rng.int(200))
            }
            // One line in five is broken in one field.
            if rng.oneIn(5) {
                let o = originSpecials[rng.int(originSpecials.count)]
                let s = sizeSpecials[rng.int(sizeSpecials.count)]
                switch rng.int(4) {
                case 0: x = o
                case 1: y = o
                case 2: w = s
                default: h = s
                }
            }
            // Some lines carry Vision's word-box measurements, so votes and run splits happen.
            var cw: CGFloat?, cv: CGFloat?
            if rng.oneIn(2) { cw = cell; cv = [0.01, 0.05, 0.12, 0.2][rng.int(4)] }
            lines.append(OCRLine(text: text, bbox: CGRect(x: x, y: y, width: w, height: h),
                                 confidence: 0.9, cellWidth: cw, cellVariation: cv))
        }
        return lines
    }

    // MARK: - Comparison

    /// Two floats are the same when their bits are (NaN payloads and the sign of zero included):
    /// the boxes are copied through, never computed, so nothing less than bit equality is right.
    static func same(_ a: CGFloat, _ b: CGFloat) -> Bool { Double(a).bitPattern == Double(b).bitPattern }

    /// `RenderedLine`'s `==` says a NaN box is never equal to itself, so compare field by field.
    static func same(_ a: RenderedLine, _ b: RenderedLine) -> Bool {
        a.n == b.n && a.text == b.text && a.confidence == b.confidence && a.fenced == b.fenced
            && same(a.bbox.origin.x, b.bbox.origin.x) && same(a.bbox.origin.y, b.bbox.origin.y)
            && same(a.bbox.size.width, b.bbox.size.width) && same(a.bbox.size.height, b.bbox.size.height)
    }

    /// Runs `pages` seeded pages through both and returns how many differ, per output.
    static func differences(seed: UInt64, pages: Int) -> (pages: Int, lines: Int, nonFinite: Int,
                                                          columns: Int, sorted: Int, runs: Int, render: Int, text: Int,
                                                          reordered: Int, lost: Int) {
        var rng = Rng(state: seed)
        var lineCount = 0, nonFinite = 0
        var columns = 0, sorted = 0, runs = 0, render = 0, text = 0, reordered = 0, lost = 0
        for _ in 0..<pages {
            let lines = page(&rng)
            lineCount += lines.count
            nonFinite += lines.filter {
                ![$0.bbox.origin.x, $0.bbox.origin.y, $0.bbox.size.width, $0.bbox.size.height].allSatisfy(\.isFinite)
            }.count

            if Layout.columns(lines) != LayoutMainCE8487D.columns(lines) { columns += 1 }
            // The text is unique per line, so the strings are the index order.
            let live = Layout.sorted(lines), main = LayoutMainCE8487D.sorted(lines)
            if live.map(\.text) != main.map(\.text) { sorted += 1 }
            if Layout.monospaceRuns(live) != LayoutMainCE8487D.monospaceRuns(main) { runs += 1 }
            let r1 = Layout.render(lines), r2 = LayoutMainCE8487D.render(lines)
            if r1.count != r2.count || !zip(r1, r2).allSatisfy({ same($0, $1) }) { render += 1 }
            if Layout.text(r1) != LayoutMainCE8487D.text(r2) { text += 1 }

            // The shown order: the same lines as main's render, each once, numbered 1...N. Only
            // indent spaces may go (CHE-935 un-fencing), so texts compare without leading spaces.
            let cols = Layout.shownColumns(lines).flatMap { $0 }
            let shown = Layout.shown(r1)
            func bare(_ t: String) -> String { String(t.drop(while: { $0 == " " })) }
            let sameLines = cols.sorted() == Array(lines.indices) && shown.count == r1.count
            let numbered = shown.map(\.n) == r1.indices.map { $0 + 1 }
            let sameTexts = shown.map { bare($0.text) }.sorted() == r1.map { bare($0.text) }.sorted()
            if !(sameLines && numbered && sameTexts) { lost += 1 }
            if shown.map(\.text) != r1.map(\.text) { reordered += 1 }
        }
        return (pages, lineCount, nonFinite, columns, sorted, runs, render, text, reordered, lost)
    }

    /// Asserts every output matched and prints the counts, so a run can be quoted.
    func assertIdentity(seed: UInt64, pages: Int, file: StaticString = #filePath, line: UInt = #line) {
        let d = Self.differences(seed: seed, pages: pages)
        print("LAYOUT_IDENTITY seed \(seed): pages \(d.pages), lines \(d.lines), non-finite boxes \(d.nonFinite); "
              + "differences columns \(d.columns), sorted \(d.sorted), monospaceRuns \(d.runs), "
              + "render \(d.render), text \(d.text); shown order differs on \(d.reordered) pages, "
              + "loses or repeats a line on \(d.lost)")
        XCTAssertEqual(d.lost, 0, "the shown order lost or repeated a line", file: file, line: line)
        XCTAssertEqual(d.columns, 0, "columns differ from main", file: file, line: line)
        XCTAssertEqual(d.sorted, 0, "reading order differs from main", file: file, line: line)
        XCTAssertEqual(d.runs, 0, "monospace runs differ from main", file: file, line: line)
        XCTAssertEqual(d.render, 0, "rendered lines differ from main", file: file, line: line)
        XCTAssertEqual(d.text, 0, "text output differs from main", file: file, line: line)
    }

    // MARK: - Tests

    #if canImport(CoreGraphics)
    /// `Layout.edges` (and, on macOS, `Layout.storedEdges`) equals CoreGraphics' own `minX`, `maxX` and `minY` on 200,000 seeded rects
    /// with NaN, infinities, signed zeros, huge values and negative sizes: the reason the change
    /// is an identity on Apple platforms. (The card comment's `hi = w < 0 ? x : x + w` is not:
    /// CoreGraphics standardizes, then adds, and `(x + w) + (-w)` is not always `x`.)
    func testEdgesAreCoreGraphicsEdges() {
        func same(_ a: CGFloat, _ b: CGFloat) -> Bool { (a.isNaN && b.isNaN) || a == b }
        let specials: [CGFloat] = [0, -0.0, .infinity, -.infinity, .nan, 1e300, -1e300, .leastNonzeroMagnitude]
        var rng = Rng(state: 140)
        func value() -> CGFloat {
            let k = rng.int(16)
            if k < 3 { return specials[rng.int(specials.count)] }
            let v = CGFloat(rng.int(2_000_000)) / 977 - 1000
            return k < 6 ? v.rounded() : v                       // whole values make exact ties
        }
        var mismatches = 0
        for _ in 0..<200_000 {
            let rect = CGRect(x: value(), y: value(), width: value(), height: value())
            // `edges` is CoreGraphics itself on every Apple platform.
            var checks = [Layout.edges(rect)]
            #if os(macOS)
            // The stored-field form (used off Apple) matches macOS CoreGraphics. Not iOS: there a
            // rect with an infinite field reads infinite on every edge (CI on #77).
            checks.append(Layout.storedEdges(rect))
            #endif
            for e in checks where !(same(e.lo, rect.minX) && same(e.hi, rect.maxX) && same(e.top, rect.minY)) {
                mismatches += 1
                if mismatches <= 5 { print("EDGES MISMATCH \(rect): \(e) vs \(rect.minX) \(rect.maxX) \(rect.minY)") }
            }
        }
        XCTAssertEqual(mismatches, 0, "Layout.edges disagrees with CoreGraphics")
    }
    #endif

    /// The live `Layout` equals main's on 5,000 pages (1,000,000 with CHEAPSHOT_LARGE_FUZZ=1).
    /// Apple platforms only: on swift-corelibs-foundation (Windows, Linux) the fix is meant to
    /// change the order of a NaN-width box, so there main is not the oracle.
    func testLayoutIsIdenticalToMain() throws {
        #if canImport(CoreGraphics)
        let large = ProcessInfo.processInfo.environment["CHEAPSHOT_LARGE_FUZZ"] == "1"
        assertIdentity(seed: 140, pages: large ? 1_000_000 : 5_000)
        #else
        throw XCTSkip("identity with main holds only where CGRect is CoreGraphics'")
        #endif
    }
}
