import Foundation
// CGRect and CGFloat come from CoreGraphics on Apple platforms and from Foundation itself on
// Windows and Linux, as in Layout.swift.
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// Swift. CHE-816: boxes OCR split on one text row are read together.
//
// The text path redacts `Layout.text`, one OCR box per line, and every built-in rule matches
// inside one line ("No rule spans a line" in the redaction docs). Vision often reads one row as
// two or more boxes (`export API_KEY=` and its value), so the key and the value land on two lines
// and no rule sees them together. This file adds three passes after the page pass, all of which
// only ever add redaction:
//
// 1. Row pass: consecutive slots whose boxes sit side by side on one row are joined left to right
//    with one space, redacted again, and the result cut back into one piece per box.
// 2. Alternates pass (banded reads only): each reading `Bands.merge` set aside is read on its own
//    and joined with the page boxes beside it on its row; a hit is written only into the page
//    boxes under the hidden text (Fable F3).
// 3. Crossing pass (CHE-864): a ``` fence line `Layout.textParts` puts between two boxes of one
//    row (`fenced` is decided per line, so a row whose boxes fall on both sides of a fenced run
//    gets one) ends the row in pass 1, and the value printed bare beside its key. After the two
//    passes above, the rows a fence slot sits inside are read again on the lines those passes
//    wrote; a piece is written into a box the alternates pass left alone, or into one it
//    changed when the piece is that box's line with only more text under tokens. Passes 1 and
//    2 run exactly as before CHE-864 (see `passes`), and `readings` hands back the text both
//    with and without pass 3: a caller that decides anything on the redacted text (which page
//    to print, which video frame to keep) decides on the text without it and prints the text
//    with it, so every decision is the one made before CHE-864 and pass 3 only adds tokens.
// 4. Extension pass (CHE-872/882, `extend`): a box under an alternate that an earlier pass
//    changed (`= [SECRET] cX1zLk`, a value OCR split at a space) has the rest of the alternate's
//    hidden run, found in the box as read (`place`), swapped for a token. Printed text only, like
//    pass 3: `plain` stops before it.
//    Before it, the partly-under sweep (CHE-865, `spill`) reads the boxes on an alternate's row
//    that are neither beside it nor half under it, which pass 2 never read.
// 5. Stacked pass (`stack`, RowRedaction+Stacked.swift): the boxes pass 1 left out of a row they
//    sit beside (a value under a caption, beside a tall label) are read as one line with the
//    row boxes beside them. Then a field name with no value on its line (`Wi-Fi password`) is
//    read with the box far to its right or straight under it (`fields`, RowRedaction+Labels.swift).
//    Printed text only, like passes 3 and 4.
//
// Joined text is read only with the key-word rules (`keyedRules`, Fable F2): a hit needs a word
// like `password` or `Bearer` in front of it, so a row of table cells (`398` | `612` | `3004`)
// never turns into a phone number or card. Shape rules and custom rules keep matching one box at
// a time, as before.
//
// The line count never changes: every slot keeps one line, so `--json` lines still line up with
// the text. When a hit takes the space between two boxes, its token prints in both boxes and is
// counted once (Fable F6), so no box is left as an empty line. No change to `Redactor`, `Layout`
// or the rules.
//
// Known limits, same as before this file: a key column beside a value column three or more rows
// tall is two columns (`Layout.columns`), not rows; a box split inside one word is not rejoined;
// a custom rule hit that takes a line break turns the passes off for the stretch it sits in (one
// PDF page, or the lines between two fences), and in the stretches it leaves on, a fence line
// still ends a row (no crossing pass runs there). A PDF page marker and the blank line between
// pages always end a row.
public enum RowRedaction {

    // MARK: - entry points

    /// One redacted text and the counts it wrote.
    public typealias Reading = (text: String, report: RedactionReport)

    /// The redacted text of rendered lines, as `Layout.text` lays them out, with the row pass,
    /// (for a banded read) the alternates pass, and the crossing pass after the page pass.
    public static func redact(_ lines: [RenderedLine], alternates: [OCRLine] = [],
                              with redactor: Redactor) -> Reading {
        readings(lines, alternates: alternates, with: redactor).crossed
    }

    /// Both readings of rendered lines (see the text form).
    public static func readings(_ lines: [RenderedLine], alternates: [OCRLine] = [],
                                with redactor: Redactor) -> (plain: Reading, crossed: Reading) {
        // One box per laid-out line; nil for the ``` fence lines `Layout.text` adds, and every
        // one of those is a fence slot (CHE-864).
        let parts = Layout.textParts(lines)
        return readings(parts.map(\.text).joined(separator: "\n"), boxes: parts.map { p in p.line.map { lines[$0].bbox } },
                        fences: Set(parts.indices.filter { parts[$0].line == nil }), alternates: alternates, with: redactor)
    }

    /// The same for any laid-out text whose lines are described by `boxes`: `boxes[k]` is the box
    /// of the text's line k, or nil for a line no box stands behind (a fence, a PDF page marker,
    /// the blank line between pages). A nil slot ends a row. `fences` names the nil slots that
    /// are ``` lines `Layout.textParts` added, and the crossing pass reads the rows they sit
    /// inside (CHE-864); none named is the behavior before CHE-864 for that pass.
    ///
    /// The page pass is `redactor.redact(text)`, exactly as before. When its result does not
    /// split into one line per slot (a custom rule's match took a line break), the passes run
    /// only on the stretches between nil slots that still line up (`stretches`); the rest is the
    /// page pass as it stands.
    public static func redact(_ text: String, boxes: [CGRect?], fences: Set<Int> = [], alternates: [OCRLine] = [],
                              with redactor: Redactor) -> Reading {
        readings(text, boxes: boxes, fences: fences, alternates: alternates, with: redactor).crossed
    }

    /// Both readings of the same text (CHE-864): `plain` stops before the crossing pass, so it is
    /// the text and counts from before CHE-864 byte for byte, and `crossed` adds that pass and the
    /// passes after it (the partly-under sweep, CHE-865, and the extension pass, CHE-872/882). They
    /// have the same lines, line for line, except that `crossed` may have swapped more text in a
    /// line for `[NAME]` tokens. Decide on `plain`, print `crossed`: a decision taken on the
    /// redacted text (`Pipeline.guardFlip` comparing two pages, the video dedupe comparing two
    /// frames) then comes out as it did before CHE-864, and what it prints hides at least as much.
    /// When the page pass took a line break, or no pass after `plain` changed a line, the two are
    /// the same. The stacked pass (RowRedaction+Stacked.swift) needs neither a fence nor an
    /// alternate, so the two can differ on any read with boxes.
    public static func readings(_ text: String, boxes: [CGRect?], fences: Set<Int> = [], alternates: [OCRLine] = [],
                                with redactor: Redactor) -> (plain: Reading, crossed: Reading) {
        let base = redactor.redact(text)
        let raw = textLines(text)
        guard raw.count == boxes.count else { return (base, base) }
        let names = Set(redactor.rules.map(\.name))
        var keyed = Keyed(redactor)
        var report = base.report
        let lines = textLines(base.text)
        // Nothing changed: the page pass byte for byte.
        func reading(_ out: String, _ report: RedactionReport) -> Reading { out == base.text ? base : (out, report) }
        guard lines.count == boxes.count else {
            // No crossing pass here: `stretches` names no fences, so a fence still ends a row.
            let out = stretches(base.text, raw: raw, boxes: boxes, alternates: alternates, redactor: redactor,
                                keyed: &keyed, names: names, report: &report)
            let one = reading(out, report)
            return (one, one)
        }
        var crossed = lines
        let done = passes(&crossed, raw: raw, boxes: boxes, fences: fences, alternates: alternates, redactor: redactor,
                          keyed: &keyed, names: names)
        var plainReport = report
        add(done.first.counts, to: &plainReport)
        let plainText = done.plain.joined(separator: "\n")
        let plain = reading(plainText, plainReport)
        // CHE-872/882: the extension pass runs with or without fences, so `crossed` is built
        // whenever the passes after `plain` changed a line.
        let crossedText = crossed.joined(separator: "\n")
        guard crossedText != plainText else { return (plain, plain) }
        add(done.first.counts, to: &report)
        add(done.crossing.counts, to: &report)
        return (plain, reading(crossedText, report))
    }

    /// The row pass, then the alternates pass, then (with `fences` named) the crossing pass, then
    /// the extension pass (CHE-872/882) and the stacked pass, on lines that line up with `raw` and `boxes`. Returns
    /// the counts of the first two passes, the counts of the passes after them (`crossing`), and
    /// `plain`, the lines before those later passes.
    ///
    /// Invariant (CHE-864): the row pass and the alternates pass run exactly as before CHE-864,
    /// on the same lines, so after them `lines` are the lines main writes. The crossing pass then
    /// only replaces a line with a piece of the keyed redaction of those already-redacted lines
    /// (a line the alternates pass changed only when the piece lays over it with more text under
    /// tokens). The keyed rules only swap text for `[NAME]` tokens, so
    /// each stretch of a piece between spaces and tokens is text some box already shows on its
    /// own line after the first two passes: no character they hid comes back.
    static func passes(_ lines: inout [String], raw: [String], boxes: [CGRect?], fences: Set<Int> = [], alternates: [OCRLine],
                       redactor: Redactor, keyed: inout Keyed, names: Set<String>, printing: Bool = true)
        -> (first: RedactionReport, crossing: RedactionReport, plain: [String]) {
        var report = rows(&lines, boxes: boxes, keyed: &keyed, names: names)
        let rowed = lines
        let alt = apply(alternates: alternates, to: &lines, raw: raw, boxes: boxes, redactor: redactor, keyed: &keyed, names: names)
        add(alt.report.counts, to: &report)
        let plain = lines
        var after = RedactionReport()
        // `stretches` keeps `plain` only, so it skips the passes after it.
        guard printing else { return (report, after, plain) }
        if !fences.isEmpty {
            // The boxes the alternates pass left as the row pass wrote them.
            let left = Set(lines.indices.filter { lines[$0] == rowed[$0] })
            after = crossing(&lines, boxes: boxes, fences: fences, left: left, keyed: &keyed, names: names)
        }
        // One set for both, so a run is counted once whichever writes it first (Fable review F3).
        var counted = Set<Int>()
        add(spill(&lines, raw: raw, boxes: boxes, partly: alt.partly, names: names, counted: &counted).counts, to: &after)
        add(extend(&lines, raw: raw, spans: alt.spans, names: names, counted: &counted).counts, to: &after)
        // Last: boxes a row left out, read with the row boxes beside them (RowRedaction+Stacked.swift).
        add(stack(&lines, boxes: boxes, fences: fences, keyed: &keyed, names: names).counts, to: &after)
        return (report, after, plain)
    }

    /// Fable F4: the page pass took a line break somewhere (a custom rule's cross-line hit), so
    /// its lines no longer line up with the slots. Each stretch of slots between two nil slots is
    /// redacted on its own; where that gives exactly the text the page pass wrote right after the
    /// nil slot's line (a fence, a page marker, a blank), the stretch lines up and gets the
    /// passes. A stretch the hit touched redacts differently on its own, is not found, and keeps
    /// the page pass's text. So one custom hit turns the passes off for its own stretch only (a
    /// PDF page, or the lines between two fences), not for the whole page or document.
    static func stretches(_ base: String, raw: [String], boxes: [CGRect?], alternates: [OCRLine], redactor: Redactor,
                          keyed: inout Keyed, names: Set<String>, report: inout RedactionReport) -> String {
        var edits: [(range: Range<String.Index>, text: String)] = []
        var cursor = base.startIndex
        var a = 0
        while a < boxes.count {
            // The stretch [a, b): slots with a box, up to the next nil slot.
            guard boxes[a] != nil else { a += 1; continue }
            var b = a
            while b < boxes.count, boxes[b] != nil { b += 1 }
            defer { a = b }
            let own = redactor.redact(raw[a ..< b].joined(separator: "\n")).text
            var lines = textLines(own)
            guard lines.count == b - a else { continue }
            // Where it stands in the page pass's text: between the nil slot's line before it (or
            // the very start) and the nil slot's line after it (or the very end), both ends
            // anchored (Neon N1-3), so a stretch the hit skipped earlier on, with the same text,
            // is never taken for this one.
            let lead = a > 0 ? raw[a - 1] + "\n" : ""
            let tail = b < boxes.count ? "\n" + raw[b] : ""
            var found: Range<String.Index>?
            var from = cursor
            while found == nil, let r = base.range(of: lead + own + tail, range: from ..< base.endIndex) {
                let startsLine = r.lowerBound == base.startIndex || base[base.index(before: r.lowerBound)] == "\n"
                let endsLine = r.upperBound == base.endIndex || base[r.upperBound] == "\n"
                if startsLine && endsLine && (a > 0 || r.lowerBound == base.startIndex)
                    && (b < boxes.count || r.upperBound == base.endIndex) { found = r }
                else { from = base.index(after: r.lowerBound) }
            }
            guard let r = found else { continue }
            // The stretch's own lines, without the two anchor lines.
            let at = base.index(r.lowerBound, offsetBy: lead.count) ..< base.index(r.upperBound, offsetBy: -tail.count)
            cursor = at.upperBound
            let done = passes(&lines, raw: Array(raw[a ..< b]), boxes: Array(boxes[a ..< b]), alternates: alternates,
                              redactor: redactor, keyed: &keyed, names: names, printing: false)
            add(done.first.counts, to: &report)
            // The lines before the extension pass (CHE-872/882): a stretch keeps the first two
            // passes only, as it has no crossing pass either.
            let text = done.plain.joined(separator: "\n")
            if text != own { edits.append((at, text)) }
        }
        var out = base
        for e in edits.reversed() { out.replaceSubrange(e.range, with: e.text) }
        return out
    }

    // MARK: - which rules may fire across boxes (Fable F2)

    /// Rules whose hit needs a key the rule itself names: `password:`, `token=`, `--password`,
    /// `Authorization:`, `Cookie:` (SECRET), the word `Bearer` (BEARER), the word `Basic`
    /// (BASIC_AUTH), and the key word before an `sk-` key (OPENAI_KEY's second form; its plain
    /// form needs no neighbour, so a box alone already showed it to the page pass and a join can
    /// add nothing there). A key and its value split into two boxes is exactly what a join
    /// fixes. Every other rule matches a shape (digits, an address, a key prefix), and a shape
    /// joined across table cells is mostly cells that happen to line up: `398 | 612 | 3004`
    /// reads as a phone number and four 4-digit cells as a card. Those rules see each box alone,
    /// in the page pass, as on main. Custom rules too: a user's pattern may be any shape.
    static let keyedRules: Set<String> = ["SECRET", "BEARER", "BASIC_AUTH", "OPENAI_KEY"]

    /// Name and pattern of each builtin a join may read with. A custom rule can take a builtin's
    /// name (`RuleFile` checks names only among custom entries), so a rule joins boxes only when
    /// both its name and its pattern are the builtin's: custom rules never join boxes.
    static let keyedBuiltins: Set<String> = Set(Rule.builtin.filter { keyedRules.contains($0.name) }.map(builtinKey))
    static let bankBuiltins: Set<String> = Set(Rule.builtin.filter { $0.name == "BANK_ACCT" }.map(builtinKey))
    static func builtinKey(_ r: Rule) -> String { r.name + "\u{0}" + r.pattern }

    /// BANK_ACCT's word cues. Its other cue, a `[ROUTING]` token, is the page pass's token in the
    /// next cell on a row of numbers far more often than a cheque line, so BANK_ACCT joins boxes
    /// only on a row that holds one of these words.
    static let bankCue = try! NSRegularExpression(pattern: #"\b(?:acct|account|a/c|micr)\b"#, options: [.caseInsensitive])

    /// The redactor a join reads with: the caller's own rules, cut to `keyedRules` (plus
    /// BANK_ACCT on a row with a `bankCue` word), in the caller's order. Each is built once, on
    /// the first row that needs it.
    struct Keyed {
        let full: Redactor
        private var plain: Redactor?
        private var bank: Redactor?
        init(_ full: Redactor) { self.full = full }

        mutating func redact(_ text: String) -> String {
            let range = NSRange(text.startIndex ..< text.endIndex, in: text)
            if RowRedaction.bankCue.firstMatch(in: text, options: [], range: range) != nil {
                if bank == nil {
                    bank = Redactor(rules: full.rules.filter { keyedBuiltins.contains(builtinKey($0)) || bankBuiltins.contains(builtinKey($0)) })
                    bank!.tally = full.tally   // CHE-903: a join's hits are named too
                }
                return AddedReadings.$joined.withValue(true) { bank!.redact(text).text }
            }
            if plain == nil {
                plain = Redactor(rules: full.rules.filter { keyedBuiltins.contains(builtinKey($0)) })
                plain!.tally = full.tally
            }
            return AddedReadings.$joined.withValue(true) { plain!.redact(text).text }
        }
    }

    // MARK: - geometry

    /// A box the passes can place: finite edges and a positive, finite height.
    static func usable(_ b: CGRect) -> Bool {
        b.minX.isFinite && b.maxX.isFinite && b.minY.isFinite && b.height.isFinite && b.height > 0
    }

    /// The height two boxes share (negative when there is a gap between them).
    static func sharedHeight(_ a: CGRect, _ b: CGRect) -> CGFloat { min(a.maxY, b.maxY) - max(a.minY, b.minY) }

    /// Same row: the shared height is more than half of the smaller box, so a 36 px label and
    /// the 16 px value beside it are one row (Fable F5). Not `Layout.readingOrder`'s quantized
    /// row: boxes at y 407 and 409 can round into two rows and still be one text row.
    static func sameRow(_ a: CGRect, _ b: CGRect) -> Bool { sharedHeight(a, b) * 2 > min(a.height, b.height) }

    /// The stricter test: the shared height is more than half of each box, so a box two rows
    /// tall is on neither row. The alternates pass writes into a box it covers only on this.
    static func sameLine(_ a: CGRect, _ b: CGRect) -> Bool {
        let h = sharedHeight(a, b)
        return h * 2 > a.height && h * 2 > b.height
    }

    /// Side by side: they share at most a sliver of width, a quarter of the smaller height and a
    /// quarter of the narrower box (OCR boxes of neighbouring words often overlap by a pixel or
    /// two). Two readings of one place share far more and are not neighbours.
    static func apart(_ a: CGRect, _ b: CGRect) -> Bool {
        let overlap = min(a.maxX, b.maxX) - max(a.minX, b.minX)
        return overlap <= min(min(a.height, b.height), min(a.width, b.width)) / 4
    }

    /// Rows of two or more slots, each sorted left to right. A row starts at a slot and takes
    /// the slots after it in reading order while each shares the row with the box taken before
    /// it (a chain, so a tilted row whose ends share almost no height still holds together),
    /// has some height in common with the row's first box (so a tall box cannot chain one text
    /// row onto the next), and is apart from every box already taken. A box that does none of
    /// that but overlaps the last taken box in height is a neighbouring line's box that sorted in
    /// between (`readingOrder` rounds y 393 and 407 into one row and 409 into the next): up to
    /// two of those are stepped over. Anything else ends the row, and so does a nil or unusable
    /// box, so a fence, a page marker or a blank never sits inside one. Two columns
    /// (`Layout.columns`) are never joined: the first box of the next column sits rows above
    /// the last box of the one before and shares no height with it.
    ///
    /// A fence slot named in `fences` is the one nil slot stepped over, without counting as a
    /// step (CHE-864): it is never taken into the row, so it keeps its text. Only the crossing
    /// pass names fences; with none named (the row pass) the grouping is the one before CHE-864.
    static func groups(_ boxes: [CGRect?], fences: Set<Int> = []) -> [[Int]] {
        func box(_ k: Int) -> CGRect? { boxes[k].flatMap { usable($0) ? $0 : nil } }
        var out: [[Int]] = []
        var used = Array(repeating: false, count: boxes.count)
        for s in boxes.indices where !used[s] {
            guard let first = box(s) else { continue }
            var row = [s], last = first, k = s + 1, stepped = 0
            while k < boxes.count {
                // A fence line between two boxes of one row is not a box: step over it.
                if boxes[k] == nil, fences.contains(k) { k += 1; continue }
                guard let b = box(k) else { break }
                if !used[k], sameRow(last, b), sharedHeight(first, b) > 0, row.allSatisfy({ apart(boxes[$0]!, b) }) {
                    row.append(k); last = b; stepped = 0
                } else if stepped < 2, sharedHeight(last, b) > 0 {
                    stepped += 1
                } else {
                    break
                }
                k += 1
            }
            guard row.count > 1 else { continue }
            for k in row { used[k] = true }
            out.append(row.sorted { boxes[$0]!.minX < boxes[$1]!.minX })
        }
        return out
    }

    // MARK: - row pass

    /// Joins each row's current (already redacted) lines with one space, reads that with the
    /// keyed rules (`Keyed`), and writes each box's piece back (`cut`). One space, not a tab: the
    /// SECRET rule reads a lone tab as a separator. Each line's leading spaces (a fenced indent,
    /// which can be wider than a rule's gap) stay on the line and out of the join. Counts are the
    /// `[NAME]` tokens each line gained, less a token repeated from the box before, so a token
    /// the page pass already wrote or one hit printed in two boxes is never counted twice.
    static func rows(_ lines: inout [String], boxes: [CGRect?], keyed: inout Keyed, names: Set<String>) -> RedactionReport {
        var report = RedactionReport()
        for g in groups(boxes) {
            let lead = g.map { indent(lines[$0]) }
            let cur = zip(g, lead).map { String(lines[$0].dropFirst($1.count)) }
            let joined = cur.joined(separator: " ")
            let out = keyed.redact(joined)
            guard out != joined, !out.contains("\n") else { continue }
            let pieces = cut(out, like: cur, names: names)
            for (i, k) in g.enumerated() {
                let new = lead[i] + pieces[i].text
                add(gained(from: lines[k], to: lead[i] + String(pieces[i].text.dropFirst(pieces[i].repeated)), names: names),
                    to: &report)
                lines[k] = new
            }
        }
        return report
    }

    /// `out`, the redaction of `parts` joined by one space, cut back into one piece per part.
    ///
    /// The separators the redaction kept are the cut points, found by diffing the two strings.
    /// Any cut is safe: every piece is text of `out`, so a cut in the wrong place moves redacted
    /// text between boxes and never shows raw text. A separator a hit took out joins its two
    /// parts: their text goes to the first of them and the later one is empty (`cut` then fills
    /// it).
    ///
    /// Unicode scalars, not Characters: a part that starts with a combining mark would fuse with
    /// the space before it into one Character and shift every cut after it.
    static func split(_ out: String, like parts: [String]) -> [String] {
        let c = cuts(out, like: parts)
        // Should never happen (the scalars line up by construction), but if the cut count is off,
        // keep every slot and put the whole redacted row in the first: nothing raw is shown.
        guard c.cuts.count == max(parts.count - 1, 0) else { return [out] + Array(repeating: "", count: max(parts.count - 1, 0)) }
        var pieces: [String?] = []
        var start = 0
        for cut in c.cuts {
            if let p = cut.at { pieces.append(text(c.new, start ..< p)); start = p + 1 } else { pieces.append(nil) }
        }
        pieces.append(text(c.new, min(start, c.new.count) ..< c.new.count))
        // A run of nil pieces: their text ran on into the next real piece; move it to the first.
        var result: [String] = []
        var i = 0
        while i < pieces.count {
            guard pieces[i] == nil else { result.append(pieces[i]!); i += 1; continue }
            var e = i
            while pieces[e] == nil { e += 1 }                 // the last piece is never nil
            result.append(pieces[e]!)
            result += Array(repeating: "", count: e - i)
            i = e + 1
        }
        return result
    }

    /// `split`, with no box left empty (Fable F6): where a hit took the separator between two
    /// parts, the token that covers that separator closes the earlier part's piece and opens the
    /// later part's, so the token prints in both boxes. `repeated` is how many Characters at the
    /// start of a piece repeat a token the piece before already holds (counted there, not here).
    /// An empty line would lay over nothing in the banded-read guard (`Pipeline.hiddenSpans`),
    /// which then took the banded page's own lines away.
    static func cut(_ out: String, like parts: [String], names: Set<String>) -> [(text: String, repeated: Int)] {
        let c = cuts(out, like: parts)
        guard c.cuts.count == max(parts.count - 1, 0), c.cuts.contains(where: { $0.at == nil }) else {
            return split(out, like: parts).map { ($0, 0) }
        }
        // Each token in `out`, as a range of scalars.
        let tokens = tokenRanges(c.new, names: names)
        // The token that covers separator s: the one around the place it was taken from, else
        // the last one before that place, else the first one after it.
        func token(_ s: Int) -> Range<Int>? {
            let j = c.cuts[s].from
            return tokens.first { $0.lowerBound <= j && j <= $0.upperBound } ?? tokens.last { $0.upperBound <= j } ?? tokens.first
        }
        // Where each piece starts and ends in `out`, and the repeated token it starts with.
        var result: [(text: String, repeated: Int)] = []
        var start = 0
        for i in parts.indices {
            var end = c.new.count
            if i < c.cuts.count {
                if let p = c.cuts[i].at { end = p } else if let t = token(i) { end = max(t.upperBound, start) } else { end = start }
            }
            var from = start, repeated = 0
            if i > 0, c.cuts[i - 1].at == nil, let t = token(i - 1), t.lowerBound <= end {
                from = min(t.lowerBound, end)
                repeated = text(c.new, t).count
            }
            result.append((text(c.new, from ..< max(end, from)), repeated))
            // The next piece starts after this cut's separator, or at this piece's end.
            if i < c.cuts.count { start = c.cuts[i].at.map { $0 + 1 } ?? end }
        }
        return result
    }

    /// The diff behind `split` and `cut`: `out` as scalars, and for each separator between the
    /// parts, where it sits in `out` (`at`, nil when the redaction took it) and the place in
    /// `out` it was taken from (`from`).
    static func cuts(_ out: String, like parts: [String]) -> (new: [Unicode.Scalar], cuts: [(at: Int?, from: Int)]) {
        let old = Array(parts.joined(separator: " ").unicodeScalars), new = Array(out.unicodeScalars)
        // Which old scalars the redaction removed, and which new scalars it inserted.
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in new.difference(from: old) {
            switch change {
            case .remove(let o, _, _): removed.insert(o)
            case .insert(let o, _, _): inserted.insert(o)
            }
        }
        // The old index of each separator.
        var seps: [Int] = []
        var at = -1
        for p in parts.dropLast() { at += p.unicodeScalars.count + 1; seps.append(at) }
        // Walk the old scalars that survived, in step with the new scalars that are not inserted,
        // to find where each separator sits in `out`.
        var cuts: [(at: Int?, from: Int)] = []
        var j = 0, s = 0
        for i in old.indices {
            let isSep = s < seps.count && seps[s] == i
            if removed.contains(i) {
                if isSep { cuts.append((nil, j)); s += 1 }
                continue
            }
            while inserted.contains(j) { j += 1 }
            if isSep { cuts.append((j, j)); s += 1 }
            j += 1
        }
        return (new, cuts)
    }

    /// The text of some of `scalars`.
    static func text(_ scalars: [Unicode.Scalar], _ r: Range<Int>) -> String {
        var v = String.UnicodeScalarView()
        v.append(contentsOf: scalars[r])
        return String(v)
    }

    /// Every `[NAME]` token whose name is in `names`, as a range of scalars, left to right.
    static func tokenRanges(_ s: [Unicode.Scalar], names: Set<String>) -> [Range<Int>] {
        var out: [Range<Int>] = []
        var i = 0
        while i < s.count {
            if s[i] == "[", let close = s[(i + 1)...].firstIndex(of: "]"), names.contains(text(s, (i + 1) ..< close)) {
                out.append(i ..< close + 1)
                i = close + 1
            } else {
                i += 1
            }
        }
        return out
    }

    // MARK: - crossing pass (CHE-864)

    /// The rows a ``` fence slot sits inside (`groups` with `fences` stepped over, kept only when
    /// some fence slot lies between the row's first and last slot), read after the alternates
    /// pass as `rows` reads a row: the current lines joined with one space (indents kept out),
    /// the keyed rules, and `cut` back into one piece per box. A box in `left` (one the
    /// alternates pass did not change) gets its piece. A box that pass changed gets its piece
    /// only when the piece is its current line with more of its text swapped for tokens
    /// (`hiddenRuns` lays the piece over the line end to end), so the hit merges into what that
    /// pass already hid and nothing it hid comes back (Astra review of f4e15ae: `hunter2xyz
    /// x9[BASIC_AUTH]` beside a fenced `password:` kept the password bare). When the piece cannot
    /// be laid over the line, the box keeps its line, as main prints it.
    ///
    /// Counts are the tokens written, as `rows` counts them (`gained` of each written box, a
    /// token repeated from the box before dropped when that box is written too, since it counted
    /// it). When the box before was not written, a repeated token is the first copy written and
    /// counts here. Each name's count is capped at the hits the row's redaction added
    /// (`gained` of the joined row): a piece can hold a token `cut` moved over from a box that
    /// was not written, which that box still shows and was counted when it was first written.
    ///
    /// Each row's span is checked against the fence slots sorted once, by binary search, so a
    /// long PDF with a fence on every page stays linear in its rows (Astra review, MED).
    static func crossing(_ lines: inout [String], boxes: [CGRect?], fences: Set<Int>, left: Set<Int>,
                         keyed: inout Keyed, names: Set<String>) -> RedactionReport {
        var report = RedactionReport()
        let sorted = fences.sorted()
        // Whether a fence slot lies strictly between `lo` and `hi`: the first fence after `lo`.
        func fenced(_ lo: Int, _ hi: Int) -> Bool {
            var a = 0, b = sorted.count
            while a < b { let m = (a + b) / 2; if sorted[m] <= lo { a = m + 1 } else { b = m } }
            return a < sorted.count && sorted[a] < hi
        }
        let crossers = groups(boxes, fences: fences).filter { g in
            let lo = g.min()!, hi = g.max()!
            return hi - lo > 1 && fenced(lo, hi)
        }
        for g in crossers {
            let lead = g.map { indent(lines[$0]) }
            let cur = zip(g, lead).map { String(lines[$0].dropFirst($1.count)) }
            let joined = cur.joined(separator: " ")
            let out = keyed.redact(joined)
            guard out != joined, !out.contains("\n") else { continue }
            let pieces = cut(out, like: cur, names: names)
            // The boxes written: every box the alternates pass left alone, and a box it changed
            // whose piece lays over its line with only more text under tokens.
            let write = g.indices.map { i in
                left.contains(g[i]) || pieces[i].text == cur[i]
                    || (!pieces[i].text.isEmpty && hiddenRuns(raw: cur[i], redacted: pieces[i].text, names: names) != nil)
            }
            guard write.contains(true) else { continue }
            // A piece can come back empty: `split`'s fallback puts the whole row in the first
            // piece, and a hit that takes a separator moves text to the first box of the run.
            // Never let it empty a written box over text the box had (Fable F6: an empty line
            // lays over nothing in the banded-read guard, which then took the banded page's own
            // lines away). Skip the row and leave it as it is.
            guard g.indices.allSatisfy({ !write[$0] || !pieces[$0].text.isEmpty || cur[$0].isEmpty }) else { continue }
            let fresh = gained(from: joined, to: out, names: names)
            var counts: [String: Int] = [:]
            for (i, k) in g.enumerated() where write[i] {
                // The token this piece shares with the piece before is counted there when that
                // box is written too, and here when it is not.
                let shared = i > 0 && write[i - 1]
                let counted = shared ? String(pieces[i].text.dropFirst(pieces[i].repeated)) : pieces[i].text
                for (n, c) in gained(from: lines[k], to: lead[i] + counted, names: names) { counts[n, default: 0] += c }
                lines[k] = lead[i] + pieces[i].text
            }
            for (n, c) in counts { report.counts[n, default: 0] += min(c, fresh[n] ?? 0) }
        }
        return report
    }

    // MARK: - alternates pass

    /// Each alternate (a reading a banded read set aside) is first redacted alone with every
    /// rule, as the page pass reads a page box, then joined with the page boxes beside it on its
    /// row and read with the keyed rules (`Keyed`, as the row pass); a hit is written into the
    /// page:
    ///
    /// - a page box beside it whose piece changed gets that piece;
    /// - when the alternate's own piece changed, the page boxes under it (`Bands.overlapsHalf`)
    ///   are its other readings of the same place. Each hidden run's place in the page is
    ///   estimated from where it sits in the alternate's text (its share of the alternate's
    ///   width, one character of slack each side), and only a box under that place is touched
    ///   (Fable F3: a hit at one end of a long alternate no longer reaches a cell at the other):
    ///   1. a box that holds such a run as read gets that run replaced by the token that hid it
    ///      (a run of 6 or more characters wherever it sits under the alternate, Neon N1-2);
    ///   2. a box left as read, on the alternate's own line (`sameLine`), that is a fragment of
    ///      such a run becomes that run's token;
    ///   3. a box left as read, on the alternate's own line, whose text the alternate's
    ///      redaction does not hold becomes those runs' tokens (fail closed: it may be a
    ///      misreading of the hidden part);
    ///   4. a box an earlier pass already altered keeps its text (beyond step 1): it was redacted
    ///      on its own reading, and flattening `API_KEY=[SECRET]` to `[SECRET]` hides nothing more.
    ///
    /// The cross-band repro needs this: the page shows `export` and a bare value, and the key
    /// sits only in an alternate (`API_KEY=<value>`), so no page line alone can match.
    /// The beside boxes are `besideBoxes`. When the alternate's kept text cannot be laid over
    /// its own text (`hiddenRuns` is nil), the boxes of step 3 get the redaction's tokens (fail
    /// closed). Counts are one per hit written to the page: a hit printed in two boxes, or in a
    /// beside box and a box under the alternate, counts once.
    ///
    /// It also hands back `spans` (CHE-872/882): for each box under an alternate, each hidden run
    /// step 1 would look for there, for the extension pass (`extend`) to find in the box's own
    /// reading. It writes nothing for them itself.
    static func apply(alternates: [OCRLine], to lines: inout [String], raw: [String], boxes: [CGRect?],
                      redactor: Redactor, keyed: inout Keyed, names: Set<String>)
        -> (report: RedactionReport, spans: [Span], partly: [Partly]) {
        var report = RedactionReport()
        var spans: [Span] = []
        var partly: [Partly] = []
        var nextKey = 0
        for a in alternates where usable(a.bbox) && !a.text.contains("\n") && !a.text.contains("\r") {
            // The alternate alone, every rule.
            let alone = redactor.redact(a.text).text
            guard !alone.contains("\n") else { continue }
            let beside = besideBoxes(a.bbox, boxes)
            let under = boxes.indices.filter { k in boxes[k].map { usable($0) && Bands.overlapsHalf($0, a.bbox) } ?? false }
            // The parts left to right; nil stands for the alternate itself.
            let order: [Int?] = (beside.map { Optional($0) } + [nil]).sorted { x, y in
                (x.map { boxes[$0]!.minX } ?? a.bbox.minX) < (y.map { boxes[$0]!.minX } ?? a.bbox.minX)
            }
            let lead = order.map { o in o.map { indent(lines[$0]) } ?? "" }
            let cur = zip(order, lead).map { o, l in o.map { String(lines[$0].dropFirst(l.count)) } ?? alone }
            let joined = cur.joined(separator: " ")
            // The join, keyed rules only.
            let out = beside.isEmpty ? joined : keyed.redact(joined)
            guard !out.contains("\n"), out != joined || alone != a.text else { continue }
            let pieces = out == joined ? cur.map { ($0, 0) } : cut(out, like: cur, names: names)
            let me = order.firstIndex { $0 == nil }!
            let own = pieces[me].text
            var touched: [Int: String] = [:]
            var counts: [String: Int] = [:]
            func count(_ tokens: String) { for t in tokenTexts(tokens, names: names) { counts[String(t.dropFirst().dropLast()), default: 0] += 1 } }
            // Neon N1-4: one hit that took the separator between the alternate and a beside box
            // prints in both; it is counted once, where it is first written to the page.
            let sharedBefore = me > 0 && pieces[me].repeated > 0   // with the beside box before it
            let sharedAfter = me + 1 < order.count && pieces[me + 1].repeated > 0
            var lastRunWritten = false
            if own != a.text {
                if let runs = hiddenRuns(raw: a.text, redacted: own, names: names)?.filter({ !$0.run.isEmpty }) {
                    // What the alternate's redaction hid, each run with the token text that hid
                    // it and the stretch of page width it is estimated to cover.
                    let n = CGFloat(max(a.text.count, 1)), w = a.bbox.width / n
                    func covers(_ r: (run: String, token: String, start: Int, end: Int), _ b: CGRect) -> Bool {
                        let lo = a.bbox.minX + w * CGFloat(r.start - 1), hi = a.bbox.minX + w * CGFloat(r.end + 1)
                        return b.maxX > lo && b.minX < hi
                    }
                    var written = Set<Int>()   // runs written into some page box
                    for k in under where touched[k] == nil {
                        let line = lines[k], shown = line.trimmingCharacters(in: .whitespaces)
                        guard !shown.isEmpty else { continue }
                        let over = runs.indices.filter { covers(runs[$0], boxes[k]!) }
                        // Step 1, verbatim: a run under the box by the estimate, or any run of 6
                        // or more characters wherever it sits under the alternate (Neon N1-2: the
                        // estimate assumes even character widths, and wide gaps between columns
                        // break that). A run that long is the hidden value itself, not a common
                        // word, so finding it as read in a box under the alternate is safe.
                        var replaced = line, hit: [Int] = []
                        for r in runs.indices where (over.contains(r) || runs[r].run.count >= 6) && replaced.contains(runs[r].run) {
                            replaced = replaced.replacingOccurrences(of: runs[r].run, with: runs[r].token)
                            hit.append(r)
                        }
                        if !hit.isEmpty { touched[k] = replaced; written.formUnion(hit); continue }
                        // Steps 2 and 3 only on a box under a run by the estimate, on the
                        // alternate's own line, that no pass has altered yet (step 4).
                        guard !over.isEmpty, line == raw[k], sameLine(boxes[k]!, a.bbox) else { continue }
                        if let r = over.first(where: { runs[$0].run.contains(shown) }) {
                            touched[k] = indent(line) + runs[r].token
                            written.insert(r)
                        } else if !own.contains(shown) {
                            touched[k] = indent(line) + over.map { runs[$0].token }.joined(separator: " ")
                            written.formUnion(over)
                        }
                    }
                    for r in written where !(sharedBefore && runs[r].start == 0) { count(runs[r].token) }
                    lastRunWritten = written.contains { runs[$0].end == a.text.count }
                    // CHE-872/882: the runs step 1 looks for in each box under the alternate, as
                    // spans for `extend`. A run is already counted when it was written to the page
                    // here or prints in a beside box with the token it shares with that box.
                    for k in under {
                        for r in runs.indices where covers(runs[r], boxes[k]!) || runs[r].run.count >= 6 {
                            let counted = written.contains(r) || (sharedBefore && runs[r].start == 0)
                                || (sharedAfter && runs[r].end == a.text.count)
                            spans.append(Span(box: k, run: runs[r].run, token: runs[r].token, key: nextKey + r, counted: counted))
                        }
                    }
                    // CHE-865: the boxes on the alternate's row that are neither beside it nor half
                    // under it, for the partly-under sweep (`spill`).
                    let edge = boxes.indices.filter { k in
                        boxes[k].map { usable($0) && sameRow($0, a.bbox) && !apart($0, a.bbox) && !Bands.overlapsHalf($0, a.bbox) } ?? false
                    }
                    for k in edge {
                        let rs = runs.indices.map { r in
                            Partly.Run(run: runs[r].run, token: runs[r].token, covers: covers(runs[r], boxes[k]!), key: nextKey + r,
                                       counted: written.contains(r) || (sharedBefore && runs[r].start == 0)
                                           || (sharedAfter && runs[r].end == a.text.count))
                        }
                        partly.append(Partly(box: k, alt: a.bbox, charWidth: w, own: own, runs: rs))
                    }
                    nextKey += runs.count
                } else {
                    // Neon N1-1: the kept text cannot be laid over the alternate's text, so where
                    // the hidden part sits is unknown. Fail closed: a box under the alternate, on
                    // its own line and left as read, that the redaction does not hold becomes the
                    // redaction's tokens.
                    let tokens = tokenTexts(own, names: names).joined(separator: " ")
                    var wrote = false
                    for k in under where touched[k] == nil {
                        let line = lines[k], shown = line.trimmingCharacters(in: .whitespaces)
                        guard !shown.isEmpty, !tokens.isEmpty, line == raw[k], sameLine(boxes[k]!, a.bbox), !own.contains(shown) else { continue }
                        touched[k] = indent(line) + tokens
                        wrote = true
                    }
                    if wrote {
                        count(sharedBefore ? tokenTexts(own, names: names).dropFirst().joined() : tokens)
                        lastRunWritten = sharedAfter
                    }
                }
            }
            // The beside boxes whose piece changed get that piece. A piece that starts with the
            // token of the hit before it does not count that token again when the part before
            // it already wrote it to the page.
            for (i, o) in order.enumerated() {
                guard let k = o, pieces[i].text != cur[i] else { continue }
                let before = i > 0 && (order[i - 1].map { touched[$0] != nil } ?? lastRunWritten)
                let counted = before ? String(pieces[i].text.dropFirst(pieces[i].repeated)) : pieces[i].text
                for (n, c) in gained(from: cur[i], to: counted, names: names) { counts[n, default: 0] += c }
                touched[k] = lead[i] + pieces[i].text
            }
            for (k, new) in touched { lines[k] = new }
            add(counts, to: &report)
        }
        return (report, spans, partly)
    }

    // MARK: - partly-under sweep (CHE-865)

    /// A page box on an alternate's row that is neither beside it (`apart`) nor half under it
    /// (`Bands.overlapsHalf`), with that alternate's hidden runs (`apply`). `covers`: the run's
    /// estimated place reaches the box; `key` and `counted` as in `Span`.
    struct Partly {
        struct Run { let run: String; let token: String; let covers: Bool; let key: Int; let counted: Bool }
        let box: Int; let alt: CGRect; let charWidth: CGFloat; let own: String; let runs: [Run]
    }

    /// The partly-under sweep (CHE-865), on the printed lines only (after the crossing pass, never
    /// in `plain`). The alternates pass reads the page boxes beside an alternate and the ones at
    /// least half under it; a box that overlaps it by less than half and so is not beside it
    /// either fell through both: `export API_KEY=Zq` | `7mW2xK9pLt # prod` under the alternate
    /// `export API_KEY=Zq7mW2xK9pLt` printed `7mW2xK9pLt`. For each such box, the first that applies:
    /// 1. a hidden run found as read in it is swapped for its token (step 1 of `apply`, with its
    ///    gate: a run whose place reaches the box, or one of 6 or more characters);
    /// 2. a box on the alternate's own line that starts inside it and runs past its right edge,
    ///    and starts with the end of a run, has that start become the token; mirrored on the left
    ///    (a box that ends inside it and starts before it, ending with a run's start). At least 6
    ///    characters, or 3 when the run's place reaches the box and the box sits at least one of
    ///    the alternate's characters under it;
    /// 3 and 4 only on a box left as read, on the alternate's own line, at least half its width
    ///    under the alternate (Fable review F1: a cell that only grazes it, such as `2`, is never
    ///    flattened because its text happens to sit in the run):
    /// 3. a fragment of a run whose place reaches it becomes that run's token (step 2 of `apply`);
    /// 4. one whose text the alternate's redaction does not hold becomes the tokens of the runs
    ///    whose place reaches it (step 3 of `apply`: fail closed).
    /// It only swaps text of the line for tokens, so every stretch printed is one the passes
    /// before printed too. A run is counted once, and not when the alternates pass counted it.
    /// `counted`: the (alternate, run) keys a pass after `plain` already counted, shared with
    /// `extend`.
    static func spill(_ lines: inout [String], raw: [String], boxes: [CGRect?], partly: [Partly], names: Set<String>,
                      counted: inout Set<Int>) -> RedactionReport {
        var report = RedactionReport()
        func count(_ r: Partly.Run) {
            guard !r.counted, counted.insert(r.key).inserted else { return }
            for t in tokenTexts(r.token, names: names) { report.counts[String(t.dropFirst().dropLast()), default: 0] += 1 }
        }
        for p in partly {
            let k = p.box, b = boxes[k]!
            let line = lines[k], shown = line.trimmingCharacters(in: .whitespaces)
            guard !shown.isEmpty else { continue }
            let gated = p.runs.filter { $0.covers || $0.run.count >= 6 }
            // 1. Verbatim.
            var replaced = line, hit: [Partly.Run] = []
            for r in gated where replaced.contains(r.run) {
                replaced = replaced.replacingOccurrences(of: r.run, with: r.token)
                hit.append(r)
            }
            if !hit.isEmpty { lines[k] = replaced; hit.forEach(count); continue }
            // 2. A run spilling over the alternate's edge into the box (Fable review F2: only from
            // inside the alternate, on its own line, and 3 characters only with a character's
            // width of it under the alternate).
            let lead = indent(line), body = Array(line.dropFirst(lead.count))
            let overlap = min(b.maxX, p.alt.maxX) - max(b.minX, p.alt.minX)
            let onLine = sameLine(b, p.alt)
            var spilled = false
            for r in gated where onLine {
                let run = Array(r.run), least = r.covers && overlap >= p.charWidth ? 3 : 6
                if b.maxX > p.alt.maxX, b.minX >= p.alt.minX {
                    // The longest start of the box that is an end of the run.
                    if let n = stride(from: min(body.count, run.count - 1), through: least, by: -1)
                        .first(where: { body[..<$0].elementsEqual(run[(run.count - $0)...]) }) {
                        lines[k] = lead + r.token + String(body[n...]); count(r); spilled = true; break
                    }
                }
                if b.minX < p.alt.minX, b.maxX <= p.alt.maxX {
                    // The longest end of the box that is a start of the run.
                    if let n = stride(from: min(body.count, run.count - 1), through: least, by: -1)
                        .first(where: { body[(body.count - $0)...].elementsEqual(run[..<$0]) }) {
                        lines[k] = lead + String(body[..<(body.count - n)]) + r.token; count(r); spilled = true; break
                    }
                }
            }
            if spilled { continue }
            // 3 and 4 only on a box left as read, on the alternate's own line, at least half its
            // width under the alternate.
            let over = p.runs.filter(\.covers)
            guard !over.isEmpty, line == raw[k], onLine, overlap * 2 >= b.width else { continue }
            if let r = over.first(where: { $0.run.contains(shown) }) {
                lines[k] = lead + r.token; count(r)
            } else if !p.own.contains(shown) {
                lines[k] = lead + over.map(\.token).joined(separator: " "); over.forEach(count)
            }
        }
        return report
    }

    // MARK: - extension pass (CHE-872/882)

    /// A hidden run of an alternate over a page box under it (`apply`): `key` names the
    /// (alternate, run) pair, so a token written for it counts once however many boxes print it;
    /// `counted` is true when the alternates pass already counted it.
    struct Span { let box: Int; let run: String; let token: String; let key: Int; let counted: Bool }

    /// The extension pass (CHE-872/882), on the printed lines only (after the crossing pass, never
    /// in `plain`). The row pass or the page pass may change a box before the alternates pass
    /// reads it: `secret` | `= Mn4bV7 cX1zLk` (OCR put a space inside the value) becomes
    /// `= [SECRET] cX1zLk`, since a SECRET value stops at a space. The alternates pass then keeps
    /// that box's text (step 4), and its alternate's hidden run `Mn4bV7cX1zLk` (or a misread of
    /// it, `Mn4bV7cXlzLk`) is not in the box as read, so `cX1zLk` printed. Here each span of a box
    /// some pass changed is found in that box's raw text (`place`: spaces ignored, a glyph or two
    /// misread), and what the line still shows of that stretch is swapped for a token: merged into
    /// a token already there, or the run's token once. Only literal text of the line goes, so
    /// every stretch printed is one the passes before printed too. A box left as read, or whose
    /// line does not lay over its raw text (`hiddenRuns` is nil), is left alone.
    /// `counted`: the (alternate, run) keys a pass after `plain` already counted.
    static func extend(_ lines: inout [String], raw: [String], spans: [Span], names: Set<String>,
                       counted: inout Set<Int>) -> RedactionReport {
        var report = RedactionReport()
        for s in spans where lines[s.box] != raw[s.box] {
            let chars = Array(raw[s.box])
            guard let range = place(of: s.run, in: chars),
                  let mine = hiddenRuns(raw: raw[s.box], redacted: lines[s.box], names: names) else { continue }
            // The line as segments over the raw text: kept literal text and the token runs.
            var segs: [(lo: Int, hi: Int, text: String, token: Bool)] = []
            var c = 0
            for r in mine {
                if r.start > c { segs.append((c, r.start, String(chars[c ..< r.start]), false)) }
                segs.append((r.start, r.end, r.token, true))
                c = r.end
            }
            if c < chars.count { segs.append((c, chars.count, String(chars[c...]), false)) }
            func inside(_ g: (lo: Int, hi: Int, text: String, token: Bool)) -> Bool {
                g.lo < range.upperBound && g.hi > range.lowerBound
            }
            // Merge into a token the range holds whole, or one of the run's own name the range
            // clips (the row pass's token over the value's first half); a token of another name
            // the range only clips is another hit, kept beside it (Fable review of CHE-872, 2).
            let hasToken = segs.contains { g in
                g.token && inside(g) && ((g.lo >= range.lowerBound && g.hi <= range.upperBound) || s.token.contains(g.text))
            }
            let shows = segs.contains { g in
                !g.token && inside(g) && chars[max(g.lo, range.lowerBound) ..< min(g.hi, range.upperBound)].contains { $0 != " " }
            }
            guard shows else { continue }
            var out = "", placed = hasToken
            for g in segs {
                if g.token || !inside(g) { out += g.text; continue }
                if g.lo < range.lowerBound { out += String(chars[g.lo ..< range.lowerBound]) }
                if !placed { out += s.token; placed = true }
                if g.hi > range.upperBound { out += String(chars[range.upperBound ..< g.hi]) }
            }
            lines[s.box] = out
            // Merged into a token already there: that hit was counted when it was written.
            if !hasToken, !s.counted, counted.insert(s.key).inserted {
                for t in tokenTexts(s.token, names: names) { report.counts[String(t.dropFirst().dropLast()), default: 0] += 1 }
            }
        }
        return report
    }

    /// Where `raw` (a box's text as read, in Characters) holds `run`, spaces ignored on both sides
    /// and within a few edits (Sellers' approximate substring match: the whole run against any
    /// stretch of `raw`): OCR may put a space inside a value, and a banded read may misread a
    /// glyph (`1` as `l`). A run under 6 characters (spaces left out) is never placed: a short
    /// run may be a common word. One edit is allowed for 6 to 9 characters, two from 10. A match
    /// holding more than two spaces is refused (a row of words, not a split value). Of the
    /// matches, the one with the fewest edits wins, then one that ends at a word's end, starts at
    /// a word's start, holds fewer spaces, is longest, starts first; then a first fragment before
    /// a space is dropped when the rest matches with no more edits. nil for none, or for an input
    /// too long to search (run x text over 100,000 characters).
    static func place(of run: String, in raw: [Character]) -> Range<Int>? {
        let p = run.filter { $0 != " " }.map { $0 }
        let idx = raw.indices.filter { raw[$0] != " " }
        let t = idx.map { raw[$0] }
        let m = p.count, n = t.count
        guard m >= 6, n > 0, m * n <= 100_000 else { return nil }
        let limit = m < 10 ? 1 : 2
        // d[j]: fewest edits matching p[..<i] against a stretch of t ending at j; st[j]: where
        // that stretch starts (the earliest on a tie). Row 0: an empty run matches anywhere.
        var d = Array(0 ... n).map { _ in 0 }, st = Array(0 ... n)
        for i in 1 ... m {
            var nd = [Int](repeating: 0, count: n + 1), ns = [Int](repeating: 0, count: n + 1)
            nd[0] = i; ns[0] = 0
            for j in 1 ... n {
                var cost = d[j - 1] + (p[i - 1] == t[j - 1] ? 0 : 1), from = st[j - 1]
                if d[j] + 1 < cost || (d[j] + 1 == cost && st[j] < from) { cost = d[j] + 1; from = st[j] }
                if nd[j - 1] + 1 < cost || (nd[j - 1] + 1 == cost && ns[j - 1] < from) { cost = nd[j - 1] + 1; from = ns[j - 1] }
                nd[j] = cost; ns[j] = from
            }
            d = nd; st = ns
        }
        var found: (key: (Int, Int, Int, Int, Int, Int), range: Range<Int>, edits: Int, from: Int, to: Int)?
        for j in 1 ... n where d[j] <= limit && st[j] < j {
            let a = idx[st[j]], b = idx[j - 1] + 1
            let spaces = raw[a ..< b].filter { $0 == " " }.count
            guard spaces <= 2 else { continue }
            let endsWord = b == raw.count || raw[b] == " ", startsWord = a == 0 || raw[a - 1] == " "
            // Fewer spaces before longer (Fable review of CHE-872, 2): a stray glyph at the end of
            // the alternate's run must not buy the short word after the value.
            let key = (d[j], endsWord ? 0 : 1, startsWord ? 0 : 1, spaces, a - b, a)
            if found == nil || key < found!.key { found = (key, a ..< b, d[j], st[j], j) }
        }
        guard let f = found else { return nil }
        // The left edge: the earliest start wins a tie in the table, so a stray glyph at the
        // start of the run may take the word before the value (`=` in `= Mn4bV7 cX1zLk`). Drop
        // a first fragment that sits before a space inside the match when the run matches the
        // rest with no more edits.
        if let gap = (f.from ..< f.to - 1).first(where: { idx[$0 + 1] > idx[$0] + 1 }),
           edits(p, Array(t[(gap + 1) ..< f.to])) <= f.edits {
            return idx[gap + 1] ..< f.range.upperBound
        }
        return f.range
    }

    /// Levenshtein distance of two Character arrays, two rows.
    static func edits(_ a: [Character], _ b: [Character]) -> Int {
        guard !a.isEmpty, !b.isEmpty else { return max(a.count, b.count) }
        var prev = Array(0 ... b.count)
        for i in 1 ... a.count {
            var cur = [i] + [Int](repeating: 0, count: b.count)
            for j in 1 ... b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            prev = cur
        }
        return prev[b.count]
    }

    /// The page boxes an alternate is read with (Neon N1-5): boxes on its row and apart from it,
    /// taken outward from it on each side, nearest first, while each shares the row with the box
    /// taken before it (a chain, as `groups`), is apart from every box already taken, and is
    /// within three slots of one already taken in reading order (so a box in another column is
    /// not taken). Of two stacked boxes the same distance away, the one nearer the alternate's
    /// middle wins and the other, not apart from it, is left out. A fence slot does not end the
    /// row here, unlike `groups`: an alternate is a banded read of one place, and the 100k fuzz
    /// hid fewer secrets when a fence slot cut its neighbours off.
    static func besideBoxes(_ a: CGRect, _ boxes: [CGRect?]) -> [Int] {
        let near = boxes.indices.filter { k in boxes[k].map { usable($0) && sameRow($0, a) && apart($0, a) } ?? false }
        func dy(_ k: Int) -> CGFloat { abs(boxes[k]!.midY - a.midY) }
        var taken: [Int] = []
        func fits(_ k: Int, _ last: CGRect) -> Bool {
            let b = boxes[k]!
            return sameRow(last, b) && taken.allSatisfy { apart(boxes[$0]!, b) }
                && (taken.isEmpty || taken.contains { abs($0 - k) <= 3 })
        }
        var last = a
        for k in near.filter({ boxes[$0]!.midX > a.midX })
            .sorted(by: { (boxes[$0]!.minX, dy($0)) < (boxes[$1]!.minX, dy($1)) }) where fits(k, last) {
            taken.append(k); last = boxes[k]!
        }
        last = a
        for k in near.filter({ boxes[$0]!.midX <= a.midX })
            .sorted(by: { (-boxes[$0]!.maxX, dy($0)) < (-boxes[$1]!.maxX, dy($1)) }) where fits(k, last) {
            taken.append(k); last = boxes[k]!
        }
        return taken
    }

    /// The raw text each run of tokens in `redacted` stands for, with that token text and where
    /// the run sits in `raw` (Characters, end exclusive): the kept literal pieces of `redacted`
    /// are laid over `raw` in order and whatever lies between them under a token is the hidden
    /// run. Tokens side by side make one run. nil when the kept pieces cannot be laid over `raw`
    /// end to end. The same reading as `Pipeline.hiddenSpans`, kept here because that one lives
    /// in CheapshotCore.
    static func hiddenRuns(raw: String, redacted: String, names: Set<String>) -> [(run: String, token: String, start: Int, end: Int)]? {
        let ps = pieces(redacted, names: names)
        let chars = Array(raw)
        var runs: [(run: String, token: String, start: Int, end: Int)] = []
        // Neon N1-1: a kept piece after a token can also occur inside the hidden text
        // (`API_KEY=[IPV4].` over `10.0.0.1.`), so each place it occurs is tried in turn, and
        // the last piece must end the text. `dead` remembers (piece, place) pairs that cannot
        // finish, so no pair is tried twice.
        var dead = Set<[Int]>()
        func token(_ i: Int) -> String { ps[i].token.map { "[\($0)]" } ?? "" }
        // Lay pieces i... over chars c..., with `pending` the token text of a hidden run that
        // starts at c (empty when none is open).
        func lay(_ i: Int, _ c: Int, _ pending: String) -> Bool {
            if i == ps.count {
                if pending.isEmpty { return c == chars.count }
                guard c < chars.count else { return false }
                runs.append((String(chars[c...]), pending, c, chars.count))
                return true
            }
            if dead.contains([i, c]) { return false }
            let lit = Array(ps[i].literal)
            if lit.isEmpty {
                if lay(i + 1, c, pending + token(i)) { return true }
            } else if pending.isEmpty {
                if chars[c...].starts(with: lit), lay(i + 1, c + lit.count, token(i)) { return true }
            } else {
                // A token hides at least one character.
                var p = c + 1
                while p + lit.count <= chars.count {
                    if chars[p ..< p + lit.count].elementsEqual(lit) {
                        runs.append((String(chars[c ..< p]), pending, c, p))
                        if lay(i + 1, p + lit.count, token(i)) { return true }
                        runs.removeLast()
                    }
                    p += 1
                }
            }
            dead.insert([i, c])
            return false
        }
        return lay(0, 0, "") ? runs : nil
    }

    /// A redacted line cut into the literal text it kept and the `[NAME]` tokens it wrote, left
    /// to right; a bracketed word that names no rule stays literal (as `Pipeline.pieces`).
    static func pieces(_ line: String, names: Set<String>) -> [(literal: String, token: String?)] {
        var out: [(literal: String, token: String?)] = []
        var literal = "", i = line.startIndex
        while i < line.endIndex {
            if line[i] == "[", let close = line[i...].firstIndex(of: "]"),
               names.contains(String(line[line.index(after: i) ..< close])) {
                out.append((literal, String(line[line.index(after: i) ..< close])))
                literal = ""
                i = line.index(after: close)
            } else {
                literal.append(line[i])
                i = line.index(after: i)
            }
        }
        out.append((literal, nil))
        return out
    }

    /// Every `[NAME]` token in a redacted line, in order, as written.
    static func tokenTexts(_ line: String, names: Set<String>) -> [String] {
        pieces(line, names: names).compactMap { $0.token.map { "[\($0)]" } }
    }

    // MARK: - small helpers

    /// `text` split on the Character "\n", as `Pipeline.textLines` splits it: a "\r\n" is one
    /// Character and stays inside its line. A PDF line could hold one before CHE-806, when
    /// `PDFSource.textLines` still split that way; it no longer can, and this stays as a backstop.
    static func textLines(_ text: String) -> [String] {
        text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }

    /// A line's leading spaces: a fenced line's indent.
    static func indent(_ line: String) -> String { String(line.prefix { $0 == " " }) }

    /// How many more `[NAME]` tokens of each name `new` holds than `old`; names that lost tokens
    /// (two hits merged into one) count nothing.
    static func gained(from old: String, to new: String, names: Set<String>) -> [String: Int] {
        var n: [String: Int] = [:]
        for t in tokenTexts(new, names: names) { n[t, default: 0] += 1 }
        for t in tokenTexts(old, names: names) { n[t, default: 0] -= 1 }
        var out: [String: Int] = [:]
        for (t, c) in n where c > 0 { out[String(t.dropFirst().dropLast()), default: 0] += c }
        return out
    }

    static func add(_ counts: [String: Int], to report: inout RedactionReport) {
        for (n, c) in counts { report.counts[n, default: 0] += c }
    }
}
