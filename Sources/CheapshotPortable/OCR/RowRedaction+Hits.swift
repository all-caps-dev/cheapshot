import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// Swift. CHE-817: the row pass for a painter. `cheapshot mask` paints boxes, not text, so it
// needs to know which boxes on one row a keyed hit touches, not the redacted text. Same scope as
// the text path's row pass (CHE-816, `rows`): rows come from `groups`, and only the keyed rules
// (`Keyed`) read a joined row, so table cells, shapes cut across boxes and custom rules never
// paint more than they did. Kept in its own file so CHE-816's RowRedaction.swift is unchanged.
extension RowRedaction {

    /// The slots a joined-row hit touches. `redacted[k]` is slot k's text already redacted on its
    /// own, `boxes[k]` its box (nil ends a row), in reading order. A hit marks every slot whose
    /// piece changed plus the slots between it and the key that makes it, on whichever side the
    /// key sits; a hit that cannot be cut back, or whose key cannot be placed, marks the row from
    /// its start to the hit (fail closed). The row is read again with its hits written in until
    /// nothing changes, as the text path's alternates pass reads a row the row pass already wrote
    /// (a BANK_ACCT cue then reaches the next number: Fable F2). A row still changing after
    /// `rounds` reads is marked whole (fail closed): the cap paints more, never less.
    /// `fences`: the nil slots that are ``` lines inside a page. They still end a row; only the
    /// reading of field names (`fields`) looks across them, as it does in the text path.
    public static func rowHits(_ redacted: [String], boxes: [CGRect?], fences: Set<Int> = [], with redactor: Redactor, rounds: Int = 4) -> Set<Int> {
        guard redacted.count == boxes.count else { return [] }
        let names = Set(redactor.rules.map(\.name))
        var keyed = Keyed(redactor)
        var out = Set<Int>()
        // Each slot's text with its row's hits in place, for the stacked reading below.
        var settledText = redacted
        for g in groups(boxes) {
            // The row's texts without their indent, joined with a space, as `rows` reads them.
            var cur = g.map { String(redacted[$0].dropFirst(indent(redacted[$0]).count)) }
            defer { for (j, k) in g.enumerated() { settledText[k] = cur[j] } }
            var settled = false
            for _ in 0 ..< rounds {   // a few re-reads; each must add a token or the loop ends
                let joined = cur.joined(separator: " ")
                let all = keyed.redact(joined)
                guard all != joined else { settled = true; break }
                guard !all.contains("\n") else { out.formUnion(g); settled = true; break }
                let pieces = cut(all, like: cur, names: names)
                let changed = cur.indices.filter { pieces[$0].text != cur[$0] }
                guard !changed.isEmpty else { out.formUnion(g); settled = true; break }
                for p in changed { out.insert(g[p]) }
                // Each run of changed slots shares one key: place it once per run.
                for p in changed where p == 0 || !changed.contains(p - 1) {
                    var e = p
                    while changed.contains(e + 1) { e += 1 }
                    // Does reading cur[a...b] on its own change slot p?
                    func reproduces(_ a: Int, _ b: Int) -> Bool {
                        let window = Array(cur[a ... b]), text = window.joined(separator: " ")
                        let read = keyed.redact(text)
                        return read != text && !read.contains("\n")
                            && cut(read, like: window, names: names)[p - a].text != cur[p]
                    }
                    // The key on the left (or inside the run itself, as `Bearer` and `Basic` are),
                    // else on the right (an account word after the number), else the row's start.
                    if let a = stride(from: p, through: 0, by: -1).first(where: { reproduces($0, e) }) {
                        for q in a ... e { out.insert(g[q]) }
                    } else if let b = (e + 1 ..< cur.count).first(where: { reproduces(p, $0) }) {
                        for q in p ... b { out.insert(g[q]) }
                    } else {
                        for q in 0 ... e { out.insert(g[q]) }
                    }
                }
                // Read the row again with this reading's pieces in place.
                let next = pieces.map(\.text)
                guard next != cur else { settled = true; break }
                cur = next
            }
            // The cap ran out with the row still changing: a further read could find more.
            if !settled { out.formUnion(g) }
        }
        // Boxes a row left out, read with the row boxes beside them (RowRedaction+Stacked.swift).
        out.formUnion(stackedHits(settledText, boxes: boxes, fences: fences, keyed: &keyed, names: names))
        return out
    }

    /// Whether two boxes sit on one text row (`sameRow`, both usable): `Masker.flagged` paints a
    /// faint or blank box that sits between two row hits only when it is on their row.
    public static func onRow(_ a: CGRect?, _ b: CGRect?) -> Bool {
        guard let a, let b, usable(a), usable(b) else { return false }
        return sameRow(a, b)
    }

    /// A reading the band merge set aside, with every page line on its row and apart from it,
    /// left to right: `mask` reads it as its own plain page (sorted, and again without its faint
    /// lines), so a key in one and its value in the other are read as one row. Every line on the
    /// row, not `besideBoxes`' nearest three slots: the page lines come in merge order, not
    /// reading order (Fable F1), and the nearest may be a faint line the text output drops
    /// (Fable F3). A page line over the alternate's own place is another reading of it and is
    /// left out. An alternate with no usable box is read alone, as before.
    public static func rowPage(of alternate: OCRLine, in lines: [OCRLine]) -> [OCRLine] {
        guard usable(alternate.bbox) else { return [alternate] }
        let beside = lines.filter { usable($0.bbox) && sameRow($0.bbox, alternate.bbox) && apart($0.bbox, alternate.bbox) }
        return ([alternate] + beside).sorted { $0.bbox.minX < $1.bbox.minX }
    }

    /// The pages `mask` reads an alternate on, each its own plain page; a hit on any of them is
    /// painted, more paint and never less:
    /// 1. `rowPage`, the whole row;
    /// 2. when a box on the row is not on the alternate's own line (`sameLine`: a box two rows
    ///    tall), the alternate with only the boxes that are;
    /// 3. the alternate with the slots the text output's alternates pass joins it with:
    ///    `besideBoxes` over these lines laid out as `Layout.text` lays them out. It takes slots
    ///    near each other in laid-out order, so it can step over a box that sorts into another
    ///    row and join a key with a value the whole row keeps apart.
    /// The text output lays out only the lines at or above `--min-conf`; page 3 lays out every
    /// line given, so with a faint line on the row its slots can differ (pages 1 and 2 stand).
    public static func rowPages(of alternate: OCRLine, in lines: [OCRLine]) -> [[OCRLine]] {
        let page = rowPage(of: alternate, in: lines)
        var pages = [page]
        let own = page.filter { sameLine($0.bbox, alternate.bbox) }
        if own.count != page.count, own.count > 1 { pages.append(own) }
        if usable(alternate.bbox) {
            let rendered = Layout.render(lines)
            let parts = Layout.textParts(rendered)
            let beside = besideBoxes(alternate.bbox, parts.map { p in p.line.map { rendered[$0].bbox } })
            let joined = ([alternate] + beside.compactMap { k in parts[k].line.map { r in
                OCRLine(text: rendered[r].text.trimmingCharacters(in: .whitespaces), bbox: rendered[r].bbox,
                        confidence: rendered[r].confidence)
            } }).sorted { $0.bbox.minX < $1.bbox.minX }
            if joined.count > 1, !pages.contains(where: { $0.map(\.text) == joined.map(\.text) && $0.map(\.bbox) == joined.map(\.bbox) }) {
                pages.append(joined)
            }
        }
        return pages
    }
}
