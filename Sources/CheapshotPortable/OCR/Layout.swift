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

        for (i, line) in lines.enumerated() {
            guard let cell = vote(line) else { continue }             // no evidence: may join, does not vote
            let e = edges(line.bbox)                                  // not minX/maxX: CHE-140
            let v = (i: i, cell: cell, lo: e.lo, hi: e.hi)
            if voters.isEmpty {
                voters = [v]                                          // a run starts at its first voter
            } else if isTight(voters.map(\.cell) + [cell]) {
                voters.append(v)
            } else {
                emit(voters[...], upTo: i)
                voters = [v]
            }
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
