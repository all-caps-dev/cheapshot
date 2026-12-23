import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// Swift. Boxes a row left out are read with the row boxes they sit beside.
//
// `groups` builds a row as a chain: a box joins when it shares the row with the box taken just
// before it. A form often sets a tall label (`Password:`) beside two short boxes, one over the
// other: a caption (`current`) and, under it, the value. The caption joins the label's row. The
// value shares no height with the caption, so the chain ends there, the value is a row of one,
// and no keyed rule ever reads it with its label: it printed bare, and `mask` left it unpainted.
//
// This file reads such a box once more, as one line: the left-out boxes that share its line,
// and the boxes of the row they sit beside, left to right. So a second line of a table beside a
// tall label (`Changed` | `2026-12-01`) reads as `Password: Changed 2026-12-01`, the way the
// same words on the label's own line read, and the date stays. `groups`, the row pass and every
// pass before this one are unchanged. Like the other passes after `plain` (the crossing pass,
// the partly-under sweep, the extension pass), the text half writes printed text only and only
// swaps more of a line for `[NAME]` tokens, and only when the piece lays over the line it
// replaces, so no line is emptied. It writes the left-out boxes. It writes a row box only when
// the left-out boxes brought the hit: the reading without them leaves that box as it is (a
// label left out under a caption, with its tall value in the row). A row box that the row's
// own boxes change in this join is left alone; the row pass read those together already.
// Only the keyed rules (`Keyed`) read the join, as in every pass here.
//
// Text under a caption is read as the label's value, as on one line: a date or one long word
// there is hidden as it is right beside the label, and a box that reads as a field label
// (`Username:`) is left alone, so an empty field does not take the next label for its value.
//
// Known limits: the reach is bounded (`stackReach`, `lineReach`, and a slot with no usable box
// ends it), a value in several boxes is read as the same text on one line is, and a stretch
// the page pass took a line break in gets no pass after `plain`. In each of those the page is
// read as it was before this pass, so a form may still show a value or part of one.
extension RowRedaction {

    /// How many slots before a row's first slot or after its last a left-out box may lie, in
    /// reading order (`besideBoxes` uses the same reach, so a box in another column is not taken).
    static let stackReach = 3

    /// How many slots each way a left-out box's own line is followed in reading order, so a box
    /// that stands between a label and that box is in the reading even past `stackReach`.
    static let lineReach = 16

    /// One line of left-out boxes and the row boxes it is read with.
    struct Stacked: Equatable {
        /// The left-out slots that share one line, left to right.
        var line: [Int]
        /// The row's slots beside that line, left to right.
        var beside: [Int]
        /// Both, left to right: the reading.
        var with: [Int]
    }

    /// The lines rows left out. For every row of `groups(boxes)`, a seed: a usable box that is
    /// not in the row, lies between the row's first and last slot or at most `stackReach` slots
    /// outside them with no nil or unusable slot in between, and shares the row with (`sameRow`)
    /// and is apart from at least one box of the row. The seed's line is the seed and every
    /// usable box outside the row within `lineReach` slots of it (again with no nil or unusable
    /// slot in between) that shares the seed's row and is apart from the boxes already taken.
    /// `beside` is the row boxes that share the row with a box of the line and are apart from
    /// all of them: the row as that line sees it, without the boxes stacked over or under it.
    /// A reading with a box of the seed's line past `lineReach` that stands between its boxes
    /// (left of the rightmost, right of the leftmost) is dropped: read without that box, a word
    /// that keeps a value readable on one line would be missing (Astra review).
    /// A line is named once per row. A box that has a row of its own is read with another row's
    /// boxes too when it sits beside them.
    static func stacked(_ boxes: [CGRect?]) -> [Stacked] {
        func box(_ k: Int) -> CGRect? { boxes[k].flatMap { usable($0) ? $0 : nil } }
        var out: [Stacked] = []
        for g in groups(boxes) {
            guard let lo = g.min(), let hi = g.max() else { continue }
            let inRow = Set(g)
            var from = lo, to = hi
            while from > 0, lo - from < stackReach, box(from - 1) != nil { from -= 1 }
            while to + 1 < boxes.count, to - hi < stackReach, box(to + 1) != nil { to += 1 }
            var taken = Set<Int>()
            for v in from ... to where !inRow.contains(v) && !taken.contains(v) {
                guard let seed = box(v),
                      g.contains(where: { sameRow(boxes[$0]!, seed) && apart(boxes[$0]!, seed) }) else { continue }
                var line = [v]
                // Nearest first on each side, so a box that overlaps a nearer one is the one left out.
                var far: [Int] = []
                var k = v - 1
                while k >= 0, let b = box(k) {
                    if !inRow.contains(k), sameRow(seed, b), line.allSatisfy({ apart(boxes[$0]!, b) }) {
                        if v - k <= lineReach { line.append(k) } else { far.append(k) }
                    }
                    k -= 1
                }
                k = v + 1
                while k < boxes.count, let b = box(k) {
                    if !inRow.contains(k), sameRow(seed, b), line.allSatisfy({ apart(boxes[$0]!, b) }) {
                        if k - v <= lineReach { line.append(k) } else { far.append(k) }
                    }
                    k += 1
                }
                let beside = g.filter { r in
                    line.contains { sameRow(boxes[r]!, boxes[$0]!) } && line.allSatisfy { apart(boxes[r]!, boxes[$0]!) }
                }
                guard !beside.isEmpty else { continue }
                let read = (beside + line).map { boxes[$0]! }
                let left = read.map(\.minX).min()!, right = read.map(\.maxX).max()!
                guard !far.contains(where: { boxes[$0]!.midX > left && boxes[$0]!.midX < right }) else { continue }
                taken.formUnion(line)
                func leftToRight(_ slots: [Int]) -> [Int] { slots.sorted { boxes[$0]!.minX < boxes[$1]!.minX } }
                out.append(Stacked(line: leftToRight(line), beside: leftToRight(beside), with: leftToRight(beside + line)))
            }
        }
        return out
    }

    /// What one reading of a stacked line found.
    enum StackedRead {
        /// No hit, or none this pass may act on.
        case none
        /// A hit that cannot be cut back into one piece per box.
        case uncut
        /// The positions in `with` whose piece changed, with the texts read (`cur`), the pieces,
        /// and the join before and after the keyed rules.
        case changed([Int], cur: [String], pieces: [String], joined: String, out: String)
    }

    /// Reads one stacked line as `rows` reads a row: `text` gives each slot's current line, the
    /// indents are dropped, one space goes between, the keyed rules read the join and `cut`
    /// gives one piece per box. A row box counts as changed only when the same reading without
    /// the left-out boxes leaves it as it is, so the hit is one the left-out boxes brought.
    static func read(_ s: Stacked, text: (Int) -> String, keyed: inout Keyed, names: Set<String>) -> StackedRead {
        let cur = s.with.map { k -> String in let t = text(k); return String(t.dropFirst(indent(t).count)) }
        let joined = cur.joined(separator: " ")
        let out = keyed.redact(joined)
        guard out != joined else { return .none }
        guard !out.contains("\n") else { return .uncut }
        let pieces = cut(out, like: cur, names: names).map(\.text)
        guard pieces.count == cur.count else { return .uncut }
        var changed = cur.indices.filter { pieces[$0] != cur[$0] }
        guard !changed.isEmpty else { return .uncut }
        // A box that is a field label is the next field's label, not this one's value: with
        // the first field empty the join is `Password: Username: alice`, where the rule takes
        // the label (Astra review: whichever of the two parts the label is in).
        changed.removeAll { isFieldLabel(cur[$0]) }
        guard !changed.isEmpty else { return .none }
        let line = Set(s.line)
        let rowAt = s.with.indices.filter { !line.contains(s.with[$0]) }
        if changed.contains(where: { rowAt.contains($0) }) {
            // The row's boxes of this reading on their own.
            let rowCur = rowAt.map { cur[$0] }
            let rowJoined = rowCur.joined(separator: " ")
            let rowOut = keyed.redact(rowJoined)
            var alone: [Int: String] = [:]
            if rowOut == rowJoined {
                for p in rowAt { alone[p] = cur[p] }
            } else if !rowOut.contains("\n") {
                let rowPieces = cut(rowOut, like: rowCur, names: names).map(\.text)
                if rowPieces.count == rowCur.count { for (j, p) in rowAt.enumerated() { alone[p] = rowPieces[j] } }
            }
            changed.removeAll { rowAt.contains($0) && alone[$0] != cur[$0] }
            guard !changed.isEmpty else { return .none }
        }
        return .changed(changed, cur: cur, pieces: pieces, joined: joined, out: out)
    }

    /// A field label: letters, with spaces, `_` or `-` between them, then a colon, 40
    /// characters at most (`Username:`, `Confirm password:`).
    static func isFieldLabel(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard t.count >= 2, t.count <= 40, t.hasSuffix(":"), t.unicodeScalars.first!.properties.isAlphabetic else { return false }
        return t.dropLast().unicodeScalars.allSatisfy { $0.properties.isAlphabetic || $0 == " " || $0 == "_" || $0 == "-" }
    }

    /// The stacked pass of the text path: each line of `stacked` is read (`read`) on the current
    /// lines, and each changed box is written when its piece is its current line with more of
    /// the text under tokens (`hiddenRuns` lays the piece over the line end to end), as the
    /// crossing pass writes a box an earlier pass changed. A hit that cannot be cut back into
    /// pieces writes nothing.
    ///
    /// Counts are the tokens the written boxes gained (`gained`), each name capped at the hits
    /// the joined reading added: one hit can print its token in two boxes, and a piece can hold
    /// a token `cut` moved over from a box that still shows it and was counted when written.
    /// `fences`: the nil slots that are ``` lines inside a page; any other nil slot ends a page.
    static func stack(_ lines: inout [String], boxes: [CGRect?], fences: Set<Int> = [], keyed: inout Keyed,
                      names: Set<String>) -> RedactionReport {
        stackPass(&lines, boxes: boxes, fences: fences, keyed: &keyed, names: names).report
    }

    /// The pass itself, for the text path and the painter alike: the readings run in order on
    /// `lines`, each on what the ones before it wrote, so a number a first reading hides can
    /// be the cue's first number for a second (Astra review: the painter read every line from
    /// the same text and missed the second). `marked` is every slot a reading changed, written
    /// or not, and every slot of a reading that could not be cut back into pieces.
    /// Last, each field name with no value on its line is read with the box beside or under it
    /// (`fields`, RowRedaction+Labels.swift).
    static func stackPass(_ lines: inout [String], boxes: [CGRect?], fences: Set<Int> = [], keyed: inout Keyed, names: Set<String>)
        -> (report: RedactionReport, marked: Set<Int>) {
        var report = RedactionReport()
        var marked = Set<Int>()
        for s in stacked(boxes) {
            let found = read(s, text: { lines[$0] }, keyed: &keyed, names: names)
            if case .uncut = found { marked.formUnion(s.with) }
            guard case let .changed(changed, cur, pieces, joined, out) = found else { continue }
            var fresh = gained(from: joined, to: out, names: names)
            for p in changed {
                let slot = s.with[p], piece = pieces[p]
                marked.insert(slot)
                guard !piece.isEmpty, hiddenRuns(raw: cur[p], redacted: piece, names: names) != nil else { continue }
                let new = indent(lines[slot]) + piece
                for (n, c) in gained(from: lines[slot], to: new, names: names) {
                    let add = min(c, fresh[n] ?? 0)
                    guard add > 0 else { continue }
                    report.counts[n, default: 0] += add
                    fresh[n] = (fresh[n] ?? 0) - add
                }
                lines[slot] = new
            }
        }
        let read = fields(&lines, boxes: boxes, fences: fences, keyed: &keyed, names: names)
        add(read.report.counts, to: &report)
        return (report, marked.union(read.marked))
    }

    /// The same pass for a painter (`rowHits`): the slots it marks. `settled[k]` is slot k's
    /// text as `rowHits` left it: redacted on its own, then with its row's hits in place, which
    /// is what the text path's stacked pass starts from. The pass runs on a copy, each reading
    /// on what the ones before it wrote, as in the text path. A hit that cannot be cut back
    /// into pieces marks every slot of the reading (fail closed).
    static func stackedHits(_ settled: [String], boxes: [CGRect?], fences: Set<Int> = [], keyed: inout Keyed,
                            names: Set<String>) -> Set<Int> {
        var lines = settled
        return stackPass(&lines, boxes: boxes, fences: fences, keyed: &keyed, names: names).marked
    }
}
