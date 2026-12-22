import Foundation
// CGRect and CGFloat come from CoreGraphics on Apple platforms and from Foundation itself on
// Windows and Linux (swift-corelibs-foundation), so the import is only needed where it exists.
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// One recognized line. `bbox` is in pixels (or PDF points) with a top-left origin.
public struct OCRLine: Equatable {
    public var text: String
    public var bbox: CGRect
    public var confidence: Float
    /// Median per-word cell width in pixels, measured from Vision's word boxes. Nil when the
    /// line had fewer than three measurable words, or when the source has no word boxes at all
    /// (a PDF page, a synthetic fixture).
    public var cellWidth: CGFloat?
    /// Coefficient of variation of those per-word cell widths; 0 is perfectly fixed-width.
    /// Nil under the same conditions as `cellWidth`.
    public var cellVariation: CGFloat?
    public init(text: String, bbox: CGRect, confidence: Float,
                cellWidth: CGFloat? = nil, cellVariation: CGFloat? = nil) {
        self.text = text; self.bbox = bbox; self.confidence = confidence
        self.cellWidth = cellWidth; self.cellVariation = cellVariation
    }
}

public struct OCRResult: Equatable {
    public var lines: [OCRLine]
    public var width: Int
    public var height: Int
    /// Readings a banded read set aside: a band line the whole pass covers with a different
    /// reading (`Bands.merge` rule 3), or the losing reading when two bands read one line
    /// differently (rule 4). Never part of the page text; mask paints each one as its own
    /// line, so a secret only the dropped reading spelled out is still masked. Empty for an
    /// unbanded read.
    public var alternates: [OCRLine]
    public init(lines: [OCRLine], width: Int, height: Int, alternates: [OCRLine] = []) {
        self.lines = lines; self.width = width; self.height = height; self.alternates = alternates
    }
}

/// A line after layout: numbered, indented, and flagged if it sits inside a code fence.
public struct RenderedLine: Equatable {
    public var n: Int
    public var text: String
    public var bbox: CGRect
    public var confidence: Float
    public var fenced: Bool
    public init(n: Int, text: String, bbox: CGRect, confidence: Float, fenced: Bool) {
        self.n = n; self.text = text; self.bbox = bbox; self.confidence = confidence; self.fenced = fenced
    }
}

/// Pure arithmetic on bounding boxes. Vision drops leading whitespace; a fixed-width font
/// has a constant per-character width, so runs of lines with the same cell width are code,
/// and their x offset divided by the cell width is the indentation.
public enum Layout {
    /// How tightly a run's cell widths must agree, measured as the spread of the run's voting
    /// lines (max minus min) over their median. Long proportional prose lines converge on the
    /// font's average character width: measured with CoreText at 14pt in a 460pt column,
    /// Helvetica spreads 7.4%, Times 9.5% and SF 9.5% across five or six lines, so anything
    /// near 8% fences whole paragraphs. Monospace text on tight boxes stays under 2%.
    /// Tuned separately against real captures; see the layout tuning card.
    public static let monospaceTolerance: CGFloat = 0.03
    /// How much a single line's own words may disagree before the line stops being evidence of
    /// a fixed-width font. Measured per line as the coefficient of variation of its per-word
    /// cell widths: on a real capture, monospace lines land at 1 to 8% and proportional lines
    /// at 9 to 21%. A line above this does not vote and cannot start a run.
    public static let maxWordVariation: CGFloat = 0.08
    /// How far apart two horizontal spans must sit, in median line heights, before they are two
    /// columns rather than one pane with a ragged right edge.
    public static let columnGap: CGFloat = 1.5
    /// How many voting lines a monospace run needs before it is a run.
    public static let minimumVotingLines = 3
    /// How many lines a span group needs before it is a column of its own. Set equal to
    /// `minimumVotingLines` today, but it is a different question (is this a pane?) from the
    /// run-voting one (is this block fixed-width?), so the two are tuned apart.
    public static let minimumColumnLines = 3
    public static let minimumVotingChars = 4
    public static let maxIndent = 40
    /// How tall an empty strip across the whole frame must be, in median line heights, before the
    /// lines above it and the lines below it are read as separate bands (CHE-933, display order only: `shown`). Two panels
    /// stacked one above the other, each with the same columns, otherwise read as one set of
    /// full-height columns that interleave the panels. Three line heights clears two blank lines
    /// in a code pane (about 2.9 line heights from one box to the next), so an editor beside a
    /// terminal is not cut in two at a blank stretch.
    public static let bandGap: CGFloat = 3
    /// How much of a band's width one line must cover before it may be read as a band of its own:
    /// a header or a nav bar that crosses the gutter between two columns (CHE-934).
    public static let bandLineShare: CGFloat = 0.5
    /// The largest row index `readingOrder` gives a finite row (2^62 on 64-bit, 2^30 on 32-bit:
    /// a power of two, so exact as a CGFloat and strictly inside the Int range). Past it every row
    /// ties, which no real page reaches; it keeps `Int(_:)` from trapping (CHE-179).
    static let rowLimit = CGFloat(1 << (Int.bitWidth - 2))

    /// The line's per-character cell width. Vision's word boxes give a far better estimate than
    /// the whole-line width over the string length, which is skewed by inserted spaces,
    /// corrected tokens and ink-fit boxes, so the measured field wins whenever it is present.
    public static func cellWidth(_ line: OCRLine) -> CGFloat? {
        let n = line.text.count
        guard n >= minimumVotingChars else { return nil }
        if let measured = line.cellWidth, measured > 0 { return measured }
        guard line.bbox.width > 0 else { return nil }
        return line.bbox.width / CGFloat(n)
    }

    /// The cell width a line contributes to a run's verdict, or nil if it is not evidence:
    /// too short to measure, or its own words disagree by more than `maxWordVariation`.
    /// A line with no word-box measurement at all keeps the pre-measurement behaviour.
    static func vote(_ line: OCRLine) -> CGFloat? {
        if let v = line.cellVariation, v > maxWordVariation { return nil }
        return cellWidth(line)
    }

    /// The typical line height, used to quantize rows. Falls back to 1 for empty or degenerate input.
    static func rowPitch(_ lines: [OCRLine]) -> CGFloat {
        let heights = lines.map(\.bbox.height).filter { $0 > 0 }
        guard !heights.isEmpty else { return 1 }
        let m = median(heights)
        return m > 0 ? m : 1
    }

    /// A box's left, right and top edges, as CoreGraphics' `minX`, `maxX` and `minY`.
    ///
    /// Swift. Where CoreGraphics exists (macOS, iOS) this returns exactly those three, so Apple
    /// output is main's by construction. That matters because CoreGraphics itself differs between
    /// platforms: on the iOS simulator a rect with an infinite field reads infinite on every edge,
    /// while macOS keeps the finite ones (CI on #77), so no hand-written formula matches both.
    ///
    /// Elsewhere (swift-corelibs-foundation on Windows and Linux) `minX` turns a finite left edge
    /// into NaN when the width is NaN, which moves the line in the reading order and shifts a
    /// fenced run's indents (CHE-140). Every edge `Layout` reads comes from here: `columns` and
    /// `readingOrder` (spans, rows, left edges), `monospaceRuns` (the voters' span and the
    /// passenger checks against it) and `render` (the block's left edge and each indent). There
    /// the edges are read from the stored origin and size the way macOS CoreGraphics computes
    /// them: standardize a negative size first, then add. `(x + w) + (-w)` is not always `x` in
    /// floating point; it is what CoreGraphics returns, so it is kept as written.
    ///
    /// Internal rather than private only so `@testable` tests can pin it; nothing else calls it.
    static func edges(_ b: CGRect) -> (lo: CGFloat, hi: CGFloat, top: CGFloat) {
        #if canImport(CoreGraphics)
        return (b.minX, b.maxX, b.minY)
        #else
        return storedEdges(b)
        #endif
    }

    /// The stored-field form of `edges`, used where CoreGraphics is absent. Internal so macOS
    /// tests can check it against CoreGraphics (`LayoutMainOracleTests.testEdgesAreCoreGraphicsEdges`, macOS only).
    static func storedEdges(_ b: CGRect) -> (lo: CGFloat, hi: CGFloat, top: CGFloat) {
        let x = b.origin.x, w = b.size.width
        let y = b.origin.y, h = b.size.height
        let lo = w < 0 ? x + w : x
        let hi = w < 0 ? (x + w) + (-w) : x + w
        let top = h < 0 ? y + h : y
        return (lo, hi, top)
    }

    /// The lines grouped into columns, each group already in reading order and the groups left to
    /// right: the whole reading order, as indices into the input.
    ///
    /// A screenshot is rarely one column. Ordering a whole frame by row interleaves an editor, a
    /// browser pane and a sidebar line by line, and `monospaceRuns` only sees consecutive indices,
    /// so a real code block never gets three voters in a row while unrelated panes get swept into
    /// the same run. Columns are the lines' horizontal spans, merged where they overlap at all or
    /// sit closer than `columnGap` line heights apart, so a ragged right edge stays one pane and
    /// chat bubbles that overlap horizontally stay one transcript in row order.
    ///
    /// A span group is only a column once `minimumColumnLines` lines agree on it. A far-left "OK"
    /// status label, one lone indented line or a single right-aligned word is not a pane: it
    /// merges into the column nearest it horizontally and keeps its place in that column's row
    /// order. Fewer than two real columns means the frame is one column, and then the order is
    /// exactly the old whole-frame row sort.
    static func columns(_ lines: [OCRLine]) -> [[Int]] {
        guard !lines.isEmpty else { return [] }
        let gap = columnGap * rowPitch(lines)
        // A non-finite box has no span to place with. Those lines ride along with the rightmost
        // column and take their row position there; within the row a line with a finite left edge
        // sorts by it, and one without sorts last (`readingOrder`). A non-finite row parks at the
        // end besides.
        var spans: [(i: Int, lo: CGFloat, hi: CGFloat)] = []
        var unplaced: [Int] = []
        for (i, l) in lines.enumerated() {
            let (lo, hi, _) = edges(l.bbox)                          // not minX/maxX: CHE-140
            if lo.isFinite, hi.isFinite, hi >= lo { spans.append((i, lo, hi)) } else { unplaced.append(i) }
        }
        var groups: [(idx: [Int], lo: CGFloat, hi: CGFloat)] = []
        // Sorted by left edge, so `s.lo - last.hi` is the gap to the group so far; a negative
        // value is an overlap.
        for s in spans.sorted(by: { $0.lo != $1.lo ? $0.lo < $1.lo : $0.hi < $1.hi }) {
            if var last = groups.last, s.lo - last.hi < gap {
                last.idx.append(s.i); last.hi = max(last.hi, s.hi)
                groups[groups.count - 1] = last
            } else {
                groups.append(([s.i], s.lo, s.hi))
            }
        }
        let real = groups.indices.filter { groups[$0].idx.count >= minimumColumnLines }
        guard real.count >= 2 else { return [readingOrder(Array(lines.indices), in: lines)] }
        let isColumn = Set(real)
        var buckets: [[Int]] = real.map { groups[$0].idx }       // already left to right
        for (g, group) in groups.enumerated() where !isColumn.contains(g) {
            var best = 0
            var bestDistance = CGFloat.infinity
            // Strictly closer wins, so a group exactly as far from two columns merges into the
            // leftmost of them: `real` is already left to right.
            for (k, c) in real.enumerated() {
                let d = max(0, max(groups[c].lo - group.hi, group.lo - groups[c].hi))
                if d < bestDistance { bestDistance = d; best = k }
            }
            buckets[best].append(contentsOf: group.idx)
        }
        buckets[buckets.count - 1].append(contentsOf: unplaced)
        return buckets.map { readingOrder($0, in: lines) }
    }

    /// Column-major: the columns left to right, each one in its own reading order.
    package static func sorted(_ lines: [OCRLine]) -> [OCRLine] {
        columns(lines).flatMap { $0.map { lines[$0] } }
    }

    // MARK: - Display order (CHE-933, CHE-934, CHE-935)
    //
    // Everything above is main's layout, and every caller that decides what is a secret or which
    // pixels to paint reads it: `sorted`, `columns`, `monospaceRuns`, `render`. Changing that order
    // changes which lines a cross-line rule sees as neighbours, so a label and its value could part
    // and leave the value unredacted. The order below is only for the text shown to the model, and
    // it is applied to lines that were already redacted in main's order (`shown`).

    /// The display order: `columns`, except that the frame is first cut into horizontal bands
    /// (`bands`) and each band is grouped into columns on its own, top to bottom. Where `bands`
    /// finds nothing to cut, this is exactly `columns`.
    static func shownColumns(_ lines: [OCRLine]) -> [[Int]] {
        guard !lines.isEmpty else { return [] }
        guard let bands = bands(lines) else { return columns(lines) }
        return shownColumns(lines, bands: bands)
    }

    /// `shownColumns` for bands already computed by `bands(lines)`, so `shown` cuts the page once.
    static func shownColumns(_ lines: [OCRLine], bands: [[Int]]) -> [[Int]] {
        let gap = columnGap * rowPitch(lines)
        let (_, unplaced) = placement(lines)
        // Each band read on its own, top to bottom; the unplaced lines go with the last band.
        return bands.enumerated().flatMap { k, band in
            group(band, riders: k == bands.count - 1 ? unplaced : [], in: lines, gap: gap)
        }
    }

    /// Rendered lines, already redacted and in main's order, put in display order: renumbered
    /// 1...N, nothing added, dropped or rewritten except the CHE-935 un-fencing below. A caller
    /// shows `text(shown(lines))`.
    ///
    /// CHE-935: a fenced stretch where at least half the lines sit at `maxIndent` spaces of indent
    /// (the cap) is scattered captions that shared a cell width (indents 0, 40, 40), not a code
    /// block: it is un-fenced and its indents removed. A real block with one far line (indents
    /// 0, 0, 40) keeps main's fence and capped indents.
    public static func shown(_ lines: [RenderedLine]) -> [RenderedLine] {
        var out = lines
        var i = 0
        while i < out.count {
            guard out[i].fenced else { i += 1; continue }
            var end = i
            while end < out.count, out[end].fenced { end += 1 }
            let near = out[i..<end].filter { $0.text.prefix(while: { $0 == " " }).count < maxIndent }.count
            if near <= (end - i) - near {
                for k in i..<end {
                    out[k].fenced = false
                    out[k].text = String(out[k].text.drop(while: { $0 == " " }))
                }
            }
            i = end
        }
        let boxes = out.map { OCRLine(text: $0.text, bbox: $0.bbox, confidence: $0.confidence) }
        if let bands = bands(boxes) {
            out = shownColumns(boxes, bands: bands).flatMap { $0.map { out[$0] } }
        }
        for k in out.indices { out[k].n = k + 1 }
        return out
    }

    /// The lines split by whether their horizontal span is usable: `placed` have a finite left and
    /// right edge, `unplaced` do not. Both lists keep input order.
    static func placement(_ lines: [OCRLine]) -> (placed: [Int], unplaced: [Int]) {
        var placed: [Int] = [], unplaced: [Int] = []
        for (i, l) in lines.enumerated() {
            let (lo, hi, _) = edges(l.bbox)                          // not minX/maxX: CHE-140
            if lo.isFinite, hi.isFinite, hi >= lo { placed.append(i) } else { unplaced.append(i) }
        }
        return (placed, unplaced)
    }

    /// The lines' horizontal spans, merged where they overlap at all or sit closer than `gap`.
    /// `idx` must hold placed lines only (see `placement`).
    static func spanGroups(_ idx: [Int], in lines: [OCRLine], gap: CGFloat) -> [(idx: [Int], lo: CGFloat, hi: CGFloat)] {
        let spans = idx.map { i -> (i: Int, lo: CGFloat, hi: CGFloat) in
            let e = edges(lines[i].bbox)                             // not minX/maxX: CHE-140
            return (i, e.lo, e.hi)
        }
        var groups: [(idx: [Int], lo: CGFloat, hi: CGFloat)] = []
        // Sorted by left edge, so `s.lo - last.hi` is the gap to the group so far; a negative
        // value is an overlap.
        for s in spans.sorted(by: { $0.lo != $1.lo ? $0.lo < $1.lo : $0.hi < $1.hi }) {
            if var last = groups.last, s.lo - last.hi < gap {
                last.idx.append(s.i); last.hi = max(last.hi, s.hi)
                groups[groups.count - 1] = last
            } else {
                groups.append(([s.i], s.lo, s.hi))
            }
        }
        return groups
    }

    /// How many span groups among `idx` hold at least `minimumColumnLines` lines: real columns.
    static func realColumnCount(_ idx: [Int], in lines: [OCRLine], gap: CGFloat) -> Int {
        spanGroups(idx, in: lines, gap: gap).filter { $0.idx.count >= minimumColumnLines }.count
    }

    /// One band's lines grouped into columns, left to right, each in its own reading order.
    ///
    /// A screenshot is rarely one column. Ordering a whole frame by row interleaves an editor, a
    /// browser pane and a sidebar line by line, and `monospaceRuns` only sees consecutive indices,
    /// so a real code block never gets three voters in a row while unrelated panes get swept into
    /// the same run. Columns are the lines' horizontal spans, merged where they overlap at all or
    /// sit closer than `columnGap` line heights apart, so a ragged right edge stays one pane and
    /// chat bubbles that overlap horizontally stay one transcript in row order.
    ///
    /// A span group is only a column once `minimumColumnLines` lines agree on it. A far-left "OK"
    /// status label, one lone indented line or a single right-aligned word is not a pane: it
    /// merges into the column nearest it horizontally and keeps its place in that column's row
    /// order. Fewer than two real columns means the band is one column, and then the order is
    /// exactly the old whole-frame row sort.
    ///
    /// `riders` have no span to place with (see `placement`). They ride along with the rightmost
    /// column and take their row position there; within the row a line with a finite left edge
    /// sorts by it, and one without sorts last (`readingOrder`). A non-finite row parks at the
    /// end besides.
    static func group(_ idx: [Int], riders: [Int], in lines: [OCRLine], gap: CGFloat) -> [[Int]] {
        let groups = spanGroups(idx, in: lines, gap: gap)
        let real = groups.indices.filter { groups[$0].idx.count >= minimumColumnLines }
        guard real.count >= 2 else { return [readingOrder((idx + riders).sorted(), in: lines)] }
        let isColumn = Set(real)
        var buckets: [[Int]] = real.map { groups[$0].idx }       // already left to right
        for (g, group) in groups.enumerated() where !isColumn.contains(g) {
            var best = 0
            var bestDistance = CGFloat.infinity
            // Strictly closer wins, so a group exactly as far from two columns merges into the
            // leftmost of them: `real` is already left to right.
            for (k, c) in real.enumerated() {
                let d = max(0, max(groups[c].lo - group.hi, group.lo - groups[c].hi))
                if d < bestDistance { bestDistance = d; best = k }
            }
            buckets[best].append(contentsOf: group.idx)
        }
        buckets[buckets.count - 1].append(contentsOf: riders)
        return buckets.map { readingOrder($0, in: lines) }
    }

    /// The placed lines cut into horizontal bands, top to bottom, each band's indices ascending;
    /// nil when the frame is one band, or when cutting it would not change how any part of it
    /// splits into columns (then `shownColumns` is exactly `columns`).
    ///
    /// Two cuts, in this order:
    ///
    /// 1. **An empty strip** across the whole frame (no line covers that height) taller than
    ///    `bandGap` line heights (CHE-933). A band with fewer than `minimumColumnLines` lines is
    ///    not a band of its own, as a span group is not a column of its own: it joins the nearer
    ///    band above or below, the one below on a tie (a panel's title sits above its panel).
    /// 2. **A line that crosses the gutter** (CHE-934). Inside a band, a line wider than
    ///    `bandLineShare` of the band that overlaps two or more real columns of the rest of the
    ///    band is a header or a bar, not part of any column. Left in, it merges every column into
    ///    one span and the columns read line by line across the gutter. It becomes a band of its
    ///    own, and the band's other lines go above or below it by their top edge.
    ///
    /// Internal so tests can see whether a frame was banded; `shownColumns` and `shown` call it.
    static func bands(_ lines: [OCRLine]) -> [[Int]]? {
        let pitch = rowPitch(lines)
        let gap = columnGap * pitch
        let (placed, _) = placement(lines)
        // A line's vertical extent. A line with no finite top has no place in the strips: it
        // joins the last band, where it sorts last in its column as before.
        var rows: [(i: Int, top: CGFloat, bottom: CGFloat)] = []
        var floating: [Int] = []
        for i in placed {
            let top = edges(lines[i].bbox).top                       // not minY: CHE-140
            let h = lines[i].bbox.size.height
            if top.isFinite { rows.append((i, top, top + (h.isFinite ? abs(h) : 0))) } else { floating.append(i) }
        }
        rows.sort { $0.top != $1.top ? $0.top < $1.top : $0.i < $1.i }

        // Cut 1: empty strips. `bottom` is the lowest edge seen so far, so a tall line keeps the
        // band open until the lines beside it have passed it.
        var strips: [(idx: [Int], top: CGFloat, bottom: CGFloat)] = []
        for r in rows {
            if var last = strips.last, r.top - last.bottom <= bandGap * pitch {
                last.idx.append(r.i); last.bottom = max(last.bottom, r.bottom)
                strips[strips.count - 1] = last
            } else {
                strips.append(([r.i], r.top, r.bottom))
            }
        }
        // A band too small to be one joins its nearer neighbour, one at a time from the top.
        while strips.count > 1, let k = strips.firstIndex(where: { $0.idx.count < minimumColumnLines }) {
            let above = k > 0 ? strips[k].top - strips[k - 1].bottom : .infinity
            let below = k < strips.count - 1 ? strips[k + 1].top - strips[k].bottom : .infinity
            // By index first at either end: two distances can both overflow to infinity on huge
            // boxes, and a tie must never pick a neighbour that does not exist.
            let into = k == 0 ? 1 : k == strips.count - 1 ? k - 1 : (below <= above ? k + 1 : k - 1)
            let (a, b) = (min(k, into), max(k, into))
            strips[a] = (strips[a].idx + strips[b].idx, min(strips[a].top, strips[b].top),
                         max(strips[a].bottom, strips[b].bottom))
            strips.remove(at: b)
        }

        // Cut 2: lines that cross the gutter.
        var out: [[Int]] = []
        for strip in strips { out += splitAtCrossingLines(strip.idx, in: lines, gap: gap) }
        if out.isEmpty { return nil }
        out[out.count - 1] += floating
        guard out.count >= 2 else { return nil }
        // Bands only matter where columns do. A one-column document with a wide gap or a long
        // line in it keeps the old order, row pitch and all.
        let matters = realColumnCount(placed, in: lines, gap: gap) >= 2
            || out.contains { realColumnCount($0, in: lines, gap: gap) >= 2 }
        return matters ? out.map { $0.sorted() } : nil
    }

    /// Cut 2 of `bands` on one band: each line that crosses the gutter between real columns of
    /// the rest of the band becomes a band of its own. Returns `[idx]` when nothing crosses.
    static func splitAtCrossingLines(_ idx: [Int], in lines: [OCRLine], gap: CGFloat) -> [[Int]] {
        let spans = idx.map { i -> (i: Int, lo: CGFloat, hi: CGFloat, top: CGFloat) in
            let e = edges(lines[i].bbox)
            return (i, e.lo, e.hi, e.top)
        }
        guard let lo = spans.map(\.lo).min(), let hi = spans.map(\.hi).max() else { return [idx] }
        // Candidates: lines wider than `bandLineShare` of the band with no other line beside them
        // on their row. The rest are grouped without them, so a header cannot merge the columns it
        // is being tested against. A wide line with a neighbour to its left or right on the same
        // row is a line of a wide column (an article beside a sidebar) and stays as evidence.
        func vertical(_ i: Int) -> (top: CGFloat, bottom: CGFloat) {
            let top = edges(lines[i].bbox).top, h = lines[i].bbox.size.height   // not minY: CHE-140
            return (top, top + (h.isFinite ? abs(h) : 0))
        }
        func hasRowNeighbour(_ w: (i: Int, lo: CGFloat, hi: CGFloat, top: CGFloat)) -> Bool {
            let v = vertical(w.i)
            return spans.contains { s in
                guard s.i != w.i, s.hi <= w.lo || s.lo >= w.hi else { return false }
                let u = vertical(s.i)
                return u.top < v.bottom && v.top < u.bottom
            }
        }
        let wide = spans.filter { $0.hi - $0.lo > bandLineShare * (hi - lo) && !hasRowNeighbour($0) }
        guard !wide.isEmpty else { return [idx] }
        let wideSet = Set(wide.map(\.i))
        let columns = spanGroups(idx.filter { !wideSet.contains($0) }, in: lines, gap: gap)
            .filter { $0.idx.count >= minimumColumnLines }
        guard columns.count >= 2 else { return [idx] }
        // A wide line that overlaps two or more of those columns crosses a gutter, but only when
        // the columns it overlaps sit side by side: at least `minimumColumnLines` of their lines
        // share a row with a line of another of them. A chat transcript's left and right bubbles
        // never share a row, so a long message across both is no crossing and the transcript
        // keeps its row order; a sidebar beside it cannot lend it rows, since only the columns
        // the wide line itself overlaps count.
        func rows(_ c: [Int]) -> [(top: CGFloat, bottom: CGFloat)] {
            c.map { i in
                let top = edges(lines[i].bbox).top, h = lines[i].bbox.size.height  // not minY: CHE-140
                return (top, top + (h.isFinite ? abs(h) : 0))
            }
        }
        let colRows = columns.map { rows($0.idx) }
        func sideBySide(_ cols: [Int]) -> Bool {
            var paired = 0
            for k in cols {
                for r in colRows[k] where cols.contains(where: { j in
                    j != k && colRows[j].contains { $0.top < r.bottom && r.top < $0.bottom }
                }) {
                    paired += 1
                    if paired >= minimumColumnLines { return true }
                }
            }
            return false
        }
        let crossing = wide.filter { w in
            let over = columns.indices.filter { w.lo < columns[$0].hi && w.hi > columns[$0].lo }
            return over.count >= 2 && sideBySide(over)
        }.sorted { $0.top != $1.top ? $0.top < $1.top : $0.i < $1.i }
        guard !crossing.isEmpty else { return [idx] }
        // Every other line goes in the stretch between the crossing lines its top falls in: a
        // line level with a crossing line reads before it.
        let crossingSet = Set(crossing.map(\.i))
        var stretches = Array(repeating: [Int](), count: crossing.count + 1)
        for s in spans where !crossingSet.contains(s.i) {
            stretches[crossing.filter { $0.top < s.top }.count].append(s.i)
        }
        var out: [[Int]] = []
        for (k, stretch) in stretches.enumerated() {
            if !stretch.isEmpty { out.append(stretch) }
            if k < crossing.count { out.append([crossing[k].i]) }
        }
        return out
    }

    /// One column's indices, top to bottom then left to right. Rows are quantized to a multiple of
    /// that column's median line height first, so the comparison is a total order on
    /// `(row, minX, minY)`. Comparing raw `minY` against a tolerance is not transitive (a and b
    /// within half a line, b and c within half a line, a and c not), which lets the result depend
    /// on the input order: dense pages came back reversed and rows offset by half a line
    /// interleaved wrongly. Quantizing per column keeps a sidebar set in 11pt from being rowed off
    /// an editor's 14pt. A non-finite `minX` sorts last in its row and a non-finite row last of
    /// all, so the order stays total instead of leaning on the sort's stability: `<` on a NaN is
    /// never true, and a comparator that read it raw would leave the line's place to chance.
    static func readingOrder(_ idx: [Int], in lines: [OCRLine]) -> [Int] {
        let pitch = rowPitch(idx.map { lines[$0] })
        // `Int(_:)` traps on a non-finite value, so a NaN box would crash the sort. Park those
        // rows at the end instead. It traps on a finite value past the Int range too (CHE-179),
        // so a finite row is clamped to +/-rowLimit first: still ahead of the non-finite rows at
        // `Int.max`, and still in order against every row a real page has. The test is on `y`,
        // not the quotient: with a pitch under 1, a finite y can divide out to +/-infinity, and
        // that row still belongs at its end of the page, which the clamp gives it.
        func row(_ y: CGFloat) -> Int {
            guard y.isFinite else { return Int.max }
            let r = (y / pitch).rounded()
            guard !r.isNaN else { return Int.max }
            return Int(min(max(r, -rowLimit), rowLimit))
        }
        func left(_ x: CGFloat) -> CGFloat { x.isFinite ? x : .infinity }
        return idx.sorted { a, b in
            // Edges from the stored fields, not minX/minY (CHE-140; see `edges`).
            let (p, q) = (edges(lines[a].bbox), edges(lines[b].bbox))
            let ra = row(p.top)
            let rb = row(q.top)
            if ra != rb { return ra < rb }
            let (xa, xb) = (left(p.lo), left(q.lo))
            if xa != xb { return xa < xb }
            return p.top < q.top
        }
    }

    package static func median(_ xs: [CGFloat]) -> CGFloat {
        let s = xs.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }

    /// True when a set of cell widths is tight enough to be one fixed-width font: the whole
    /// spread, not just the newest line against the running median, has to fit the tolerance.
    /// Comparing only against the running median lets a run drift arbitrarily far over many
    /// lines, which is how proportional paragraphs slipped through.
    static func isTight(_ widths: [CGFloat]) -> Bool {
        guard let lo = widths.min(), let hi = widths.max() else { return true }
        let m = median(widths)
        guard m > 0 else { return false }
        return (hi - lo) / m <= monospaceTolerance
    }

    /// Runs of consecutive lines (in the given order) whose voting lines' cell widths stay within
    /// `monospaceTolerance`. A run needs at least `minimumVotingLines` voters and spans from its
    /// first voter to its last.
    ///
    /// A non-voting line the run would hold is judged against the run's whole voter span,
    /// `minX - 0.5 * cell ... maxX + 0.5 * cell`, and the span is the run's final one rather than
    /// the part of it seen so far, so a long line with too few measurable words to vote is not
    /// thrown out merely for preceding the widest voter.
    ///
    /// The two ends of that span do not mean the same thing, so a line *inside* the run is only
    /// thrown out for overrunning the **right** edge. A line reaching past the right of everything
    /// the run voted on is a neighbouring pane's prose, and letting it in fences a whole other
    /// column; a line that only sits further **left** is part of the same block's furniture, and
    /// the commonest one is an editor's line-number gutter, which Vision emits as its own line on
    /// every row. Splitting there would leave one- and two-voter pieces and unfence the listing
    /// entirely, so a gutter digit stays a passenger. It cannot drag the indentation with it:
    /// `render` takes the left edge from voters only.
    ///
    /// The *trailing* line is still held to both edges, because there the left edge is the only
    /// evidence there is: a run has to stop somewhere, and a far-left status label under a code
    /// block ("OK") is not the block's last line.
    ///
    /// An interior line that fails splits the run at that line, and each side is then judged the
    /// same way on its own narrower span, so a run may split more than once; a side survives only
    /// while it still has `minimumVotingLines` voters.
    public static func monospaceRuns(_ lines: [OCRLine]) -> [Range<Int>] {
        var runs: [Range<Int>] = []
        var voters: [(i: Int, cell: CGFloat, lo: CGFloat, hi: CGFloat)] = []

        /// One stretch of mutually tight voters, emitted as a run once every non-voter it would
        /// hold sits within the voters' span: interior lines only have to stay inside the right
        /// edge, a trailing line has to stay inside both. `limit` is the first index the run may
        /// not reach.
        func emit(_ v: ArraySlice<(i: Int, cell: CGFloat, lo: CGFloat, hi: CGFloat)>, upTo limit: Int) {
            guard v.count >= minimumVotingLines, let first = v.first, let last = v.last else { return }
            let cell = median(v.map(\.cell))
            let minX = v.map(\.lo).min() ?? 0
            let maxX = v.map(\.hi).max() ?? 0
            /// Within half a cell of the voters' span at both ends: the test a trailing line has
            /// to pass before the run grows over it.
            func inside(_ i: Int) -> Bool {
                let e = edges(lines[i].bbox)                          // not minX/maxX: CHE-140
                return e.lo >= minX - 0.5 * cell && e.hi <= maxX + 0.5 * cell
            }
            /// Reaches past the right of every voter: another pane, not this block's furniture.
            /// The only test an interior line has to fail before it splits the run.
            func overrunsRight(_ i: Int) -> Bool { edges(lines[i].bbox).hi > maxX + 0.5 * cell }
            for i in (first.i + 1)..<last.i where vote(lines[i]) == nil && overrunsRight(i) {
                emit(v.prefix { $0.i < i }, upTo: i)                  // the prefix stops short of it
                emit(v.drop { $0.i < i }, upTo: limit)
                return
            }
            var end = last.i + 1
            while end < limit, vote(lines[end]) == nil, inside(end) { end += 1 }
            runs.append(first.i..<end)
        }

        var minimum = CGFloat.infinity, maximum: CGFloat = 0
        for (i, line) in lines.enumerated() {
            guard let cell = vote(line) else { continue }             // no evidence: may join, does not vote
            let e = edges(line.bbox)                                  // not minX/maxX: CHE-140
            minimum = min(minimum, cell)
            maximum = max(maximum, cell)
            // The median is at least the minimum, so this quotient bounds the
            // spread from above. Only accept on that bound. Near the cutoff,
            // or for zero and infinite widths, use the original median test.
            let tight = minimum > 0 && maximum.isFinite && (maximum - minimum) / minimum <= monospaceTolerance
            if !voters.isEmpty && !tight && !isTight(voters.map(\.cell) + [cell]) {
                emit(voters[...], upTo: i)
                voters.removeAll(keepingCapacity: true)
                minimum = cell
                maximum = cell
            }
            voters.append((i, cell, e.lo, e.hi))
        }
        emit(voters[...], upTo: lines.count)
        return runs
    }

    public static func render(_ lines: [OCRLine]) -> [RenderedLine] {
        let s = sorted(lines)
        return render(s, runs: monospaceRuns(s))
    }

    /// The render half on its own, for a caller that already sorted the lines and already knows
    /// the runs. `lines` is taken as sorted and `runs` verbatim: nothing is re-sorted and nothing
    /// is re-detected, so a caller that rewrote the text of a run (the uncorrected second OCR
    /// pass) still gets the fences it asked for rather than a fresh verdict on different strings.
    public static func render(_ s: [OCRLine], runs: [Range<Int>]) -> [RenderedLine] {
        var out = s.enumerated().map { i, l in
            RenderedLine(n: i + 1, text: l.text, bbox: l.bbox, confidence: l.confidence, fenced: false)
        }
        for run in runs where run.lowerBound >= 0 && run.upperBound <= s.count {
            // Only voting lines set the cell width and the left edge; a non-voting line inside the
            // run that starts further left than the block would otherwise shift every indent right.
            var voting = run.compactMap { i in vote(s[i]).map { (i, $0) } }
            // A caller that asked for this run gets it fenced even if none of the lines it holds
            // now is evidence on its own: the second OCR pass rewrites a run's text, and the
            // verdict was taken once, on the first pass, deliberately.
            if voting.isEmpty { voting = run.compactMap { i in cellWidth(s[i]).map { (i, $0) } } }
            guard !voting.isEmpty else { continue }
            let cell = median(voting.map(\.1))
            // Only finite left edges set the block's left edge. `min()` keeps a leading NaN, and a
            // NaN left edge would zero every indent in the run, not just the broken line's. No
            // finite voter edge at all is no origin, and then nothing in the run is indented:
            // a NaN origin makes every `cells` below non-finite. Edges, not minX (CHE-140): on
            // corelibs a NaN-width voter's minX is NaN, which would drop its finite left edge here.
            let minX = voting.map { edges(s[$0.0].bbox).lo }.filter(\.isFinite).min() ?? .nan
            for i in run {
                // `Int(_:)` traps on a non-finite value, so a NaN origin on a line the run holds
                // would crash rather than measure wrong. No usable origin means no indent.
                let lo = edges(s[i].bbox).lo
                let cells = (lo - minX) / cell
                // Clamped as a float before the conversion: a finite count past the Int range
                // traps `Int(_:)` as surely as a NaN does (CHE-179). The test is on the edges,
                // not the count: two finite edges far apart can subtract or divide out to
                // infinity, and that line still caps at maxIndent, which the clamp gives it.
                let usable = lo.isFinite && minX.isFinite && !cells.isNaN
                let indent = usable ? Int(min(CGFloat(maxIndent), max(0, cells.rounded()))) : 0
                out[i].text = String(repeating: " ", count: indent) + s[i].text
                out[i].fenced = true
            }
        }
        return out
    }

    /// Joins lines, wrapping each fenced stretch in ``` fences.
    public static func text(_ lines: [RenderedLine]) -> String {
        textParts(lines).map(\.text).joined(separator: "\n")
    }

    /// The lines of ``text(_:)``, in order: each rendered line with its index in `lines`, and
    /// each ``` fence line this adds with `line` nil. `text` is these joined with "\n", so a
    /// caller that reads these reads exactly the text output (`Masker` paints from them).
    public static func textParts(_ lines: [RenderedLine]) -> [(text: String, line: Int?)] {
        var parts: [(text: String, line: Int?)] = []
        var open = false
        for (i, l) in lines.enumerated() {
            if l.fenced && !open { parts.append(("```", nil)); open = true }
            if !l.fenced && open { parts.append(("```", nil)); open = false }
            parts.append((l.text, i))
        }
        if open { parts.append(("```", nil)) }
        return parts
    }
}
