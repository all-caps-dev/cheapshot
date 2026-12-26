import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// Swift. A form or a settings page sets a field's name and its value apart, with no colon.
//
// Two layouts: the name straight above the value (a sign-up form), and the name at the left with
// the value far to the right on the same row (a settings page). The keyed rules need `name: value`
// on one line, and `groups` joins neither: stacked boxes share no height, and a column of names
// beside a column of values is two columns, so a name and its value are many slots apart.
//
// This is the last step of the stacked pass (`stackPass`), so the text path and the painters
// (`mask`, `redact`) share it. A box that is only a field name the rules know (`fieldKey`) is read
// once with the nearest box to its right and once with the nearest box under it (`valueSlots`),
// each as `name: value`, by the same keyed rules every join uses. Like the passes around it, it
// only swaps printed text for a `[NAME]` token.
//
// The name can also be the heading of a column (`columnSlots`): when two values stand one right under the
// other beneath it, every cell of the column that reads as a value is hidden. A form sets a name, its value,
// the next name, its value, so a name over a form's fields takes only its own value.
//
// With no colon the name is weaker evidence than `password:` is, so the value must also look like
// one by itself (`looksGenerated`): a button, a date, a plan or a help sentence stays readable. The
// cost is that a value that reads like an ordinary word stays too.
extension RowRedaction {

    /// How far right of a field name its value may start, in line heights.
    static let valueReach: CGFloat = 60
    /// How far under a field name its value may start, in the value's line heights.
    static let valueDrop: CGFloat = 2
    /// How far apart two cells of one column may stand, in line heights (an empty cell between them).
    static let columnGap: CGFloat = 4

    /// A field name that ends in one of SECRET's key words. A bare `pass` is left out, as in
    /// `PassPhrase` (`Boarding pass`), and so is a key word inside a longer word (`Compass`).
    private static let secretName = try! NSRegularExpression(
        pattern: #"(?<![a-z])(?!pass$)"# + Rule.secretKeywords + "$", options: [.caseInsensitive])

    /// The names of a US routing number (`Routing number`, `ABA routing no`). The name is the evidence: 8 or 9
    /// digits under or beside it are hidden with no check digit, which a digit read wrong would break.
    private static let routingName = try! NSRegularExpression(
        pattern: #"^(?:bank )?(?:aba|rtn|(?:aba )?routing(?: transit)?(?: (?:number|no|code))?)$"#, options: [.caseInsensitive])

    /// The key the rules read for a box that is only a field name: letters with spaces, `-`, `_`,
    /// `'` or `/` between them, 40 characters and 5 words at most, less a closing `:` or `*` and a
    /// closing note in parentheses (`API token (optional)`). nil for any other text, and for a
    /// name no keyed rule knows. SECRET's key words hold no space (`api_key`), so a name that
    /// ends in one is read with `_` for its spaces; a name with an account word is read as it is.
    static func fieldKey(_ text: String) -> (key: String, secret: Bool)? {
        guard text.utf16.count <= 80 else { return nil }
        var t = Substring(text.trimmingCharacters(in: .whitespaces))
        func dropMarks() { while let last = t.last, " *:".contains(last) { t.removeLast() } }
        dropMarks()
        if t.hasSuffix(")"), let open = t.lastIndex(of: "(") { t = t[..<open]; dropMarks() }
        guard t.count >= 3, t.count <= 40, t.first!.isLetter,
              t.allSatisfy({ $0.isLetter || " -_'/’".contains($0) }) else { return nil }
        let words = t.split(separator: " ")
        guard words.count <= 5 else { return nil }
        let key = words.joined(separator: "_")
        func has(_ r: NSRegularExpression, _ s: String) -> Bool {
            r.firstMatch(in: s, range: NSRange(s.startIndex ..< s.endIndex, in: s)) != nil
        }
        if has(secretName, key) { return (key, true) }
        let plain = words.joined(separator: " ")
        return has(bankCue, plain) || has(routingName, plain) ? (plain, false) : nil
    }

    private static func hasRouting(_ s: String) -> Bool {
        routingName.firstMatch(in: s, range: NSRange(s.startIndex ..< s.endIndex, in: s)) != nil
    }

    /// Whether a value under or beside a name with no colon looks made up rather than written: the
    /// prose rule's own bar (8 or more characters, a letter and a digit, no technical word), six or
    /// more digits, or, with no digit, 8 or more characters with a symbol or with capitals
    /// starting in two places after a lowercase letter (`JavaScript` has one).
    static func looksGenerated(_ word: String) -> Bool {
        if word.count >= 6, word.allSatisfy({ $0.isASCII && $0.isNumber }) { return true }
        if Validators.proseSecretValue(word) { return true }
        let core = word.trimmingCharacters(in: .punctuationCharacters)
        guard core.count >= 8, !core.contains(where: \.isNumber), !core.contains("/") else { return false }
        if word.contains(where: { "!@#$%^*+=?~".contains($0) }) { return true }
        return zip(core, core.dropFirst()).filter { $0.isLowercase && $1.isUppercase }.count >= 2
    }

    /// The slots that may hold the value of the field name at slot `k`, on its page (a nil slot that
    /// is not one of `fences` ends a page): the nearest box to its right on its row, and the nearest box
    /// under it that starts about where it does (a value sits a little inside its field). Each comes with
    /// every other box in its place: a tall picture is read whole and again in bands, and a value whose
    /// second box is loose around the first stays on the page twice (`Bands.merge`).
    static func valueSlots(_ k: Int, boxes: [CGRect?], fences: Set<Int>) -> [[Int]] {
        guard let name = boxes[k], usable(name) else { return [] }
        var right: (slot: Int, x: CGFloat)?, under: (slot: Int, y: CGFloat)?
        func onPage(_ j: Int) -> Bool { boxes[j] != nil || fences.contains(j) }
        var from = k, to = k
        while from > 0, onPage(from - 1) { from -= 1 }
        while to + 1 < boxes.count, onPage(to + 1) { to += 1 }
        for j in from ... to where j != k {
            guard let b = boxes[j], usable(b) else { continue }
            if sameRow(name, b) {
                if apart(name, b), b.midX > name.midX, b.minX - name.maxX <= valueReach * name.height,
                   b.minX < right?.x ?? .infinity { right = (j, b.minX) }
            } else if b.midY > name.midY, b.minY - name.maxY <= valueDrop * b.height,
                      b.minX >= name.minX - name.height, b.minX <= name.minX + 3 * name.height,
                      b.minY < under?.y ?? .infinity { under = (j, b.minY) }
        }
        return [right?.slot, under?.slot].compactMap { $0 }.map { v in
            [v] + (from ... to).filter { j in
                j != v && j != k && boxes[j].map { usable($0) && Bands.overlapsHalf($0, boxes[v]!) } ?? false
            }
        }
    }

    /// The boxes under the name at slot `k` on its page, top to bottom, while each starts about where the name
    /// does or lies half under it, and at most `columnGap` line heights under the one before (the name's height when
    /// the box is lower, as a dash in an empty cell is).
    static func columnSlots(_ k: Int, boxes: [CGRect?], fences: Set<Int>) -> [Int] {
        guard let name = boxes[k], usable(name) else { return [] }
        var from = k, to = k
        while from > 0, boxes[from - 1] != nil || fences.contains(from - 1) { from -= 1 }
        while to + 1 < boxes.count, boxes[to + 1] != nil || fences.contains(to + 1) { to += 1 }
        let under = (from ... to).filter { j in
            guard j != k, let b = boxes[j], usable(b), b.midY > name.midY, !sameRow(name, b) else { return false }
            let shared = min(b.maxX, name.maxX) - max(b.minX, name.minX)
            return abs(b.minX - name.minX) <= name.height || shared * 2 >= min(b.width, name.width)
        }.sorted { boxes[$0]!.midY < boxes[$1]!.midY }
        var out: [Int] = [], end = name.maxY
        for j in under {
            guard boxes[j]!.minY - end <= columnGap * max(boxes[j]!.height, name.height) else { break }
            out.append(j); end = max(end, boxes[j]!.maxY)
        }
        return out
    }

    /// Reads every field name with the boxes that may hold its value, then as the heading of a column, and reads the value
    /// by its first word (an account number by all its digits). A hit takes the whole box and every other
    /// box in its place, so the text shows no more than a painted picture. A box that is a field name itself
    /// is never taken for a value: it is the next field's name, read as such in its turn. Returns the counts
    /// and the slots written.
    static func fields(_ lines: inout [String], boxes: [CGRect?], fences: Set<Int>, keyed: inout Keyed, names: Set<String>)
        -> (report: RedactionReport, marked: Set<Int>) {
        var report = RedactionReport()
        var marked = Set<Int>()
        let keys = lines.indices.map { boxes[$0] == nil ? nil : fieldKey(lines[$0]) }
        guard keys.contains(where: { $0 != nil }) else { return (report, marked) }
        typealias Field = (key: String, secret: Bool)
        /// The word of a slot that is judged, and whether it is a number: one may be printed in groups, so its digits
        /// are read as one under an account name.
        func value(_ slot: Int, secret: Bool) -> (word: String, number: Bool) {
            let body = lines[slot].dropFirst(indent(lines[slot]).count), digits = body.filter { !$0.isWhitespace }
            let number = !secret && digits.allSatisfy { $0.isASCII && $0.isNumber }
            return (number ? digits : String(body.prefix { !$0.isWhitespace }), number)
        }
        func made(_ word: String) -> Bool { looksGenerated(word) && tokenTexts(word, names: names).isEmpty }
        func token(_ slot: Int, _ field: Field) -> String? {
            let (word, number) = value(slot, secret: field.secret)
            guard made(word) else { return nil }
            if !field.secret, hasRouting(field.key) {
                return names.contains("ROUTING") && (8 ... 9).contains(word.count) && number ? "[ROUTING]" : nil
            }
            // In quotes a value is read to its end, whatever `,` `;` or `&` it holds.
            let quote = field.secret && !word.contains("\"") ? "\"" : ""
            return tokenTexts(keyed.redact(field.key + ": " + quote + word + quote), names: names).first
        }
        /// The first token of a slot that shows nothing beside its tokens.
        func hidden(_ slot: Int) -> String? {
            let parts = pieces(lines[slot], names: names)
            guard parts.allSatisfy({ $0.literal.allSatisfy(\.isWhitespace) }) else { return nil }
            return parts.lazy.compactMap(\.token).first.map { "[\($0)]" }
        }
        func write(_ found: String, _ slots: [Int]) {
            for slot in slots {
                let lead = indent(lines[slot]), body = String(lines[slot].dropFirst(lead.count))
                // A reading that already shows only tokens stays as it is.
                guard !body.allSatisfy(\.isWhitespace), hidden(slot) == nil else { continue }
                // The whole box, as the painters hide it: a value can hold a space. A token already in
                // the box stays, so the counts still match the text.
                lines[slot] = lead + ([found] + tokenTexts(body, names: names)).joined(separator: " ")
                report.counts[String(found.dropFirst().dropLast()), default: 0] += 1
                marked.insert(slot)
            }
        }
        // A line of more than three words under a secret's name is not a cell of a column but a log or a listing,
        // under a `Password:` prompt.
        let long = lines.map { $0.split(separator: " ").count > 3 }
        for k in lines.indices {
            guard let field = keys[k] else { continue }
            for place in valueSlots(k, boxes: boxes, fences: fences) where keys[place[0]] == nil {
                let slots = place.filter { keys[$0] == nil }
                var found: String?
                for slot in slots where found == nil { found = token(slot, field) }
                // A reading an earlier pass hid whole is a hit too.
                for slot in slots where found == nil { found = hidden(slot) }
                if let found { write(found, slots) }
            }
        }
        // A heading over a column: every cell under it that reads as a value. The lowest heading goes first, so its
        // values get its own token. One above it then reads on over them: a name can also be a cell (`No account`),
        // so it never ends a list. Cells hidden by then cost it nothing: what a slot shows is looked up, not read again.
        var done = lines.indices.map { hidden($0) }
        var likely: [Bool: [Int: Bool]] = [:]
        for k in lines.indices.reversed() {
            guard let field = keys[k] else { continue }
            let cells = columnSlots(k, boxes: boxes, fences: fences)
            /// Whether a cell may be a hit, without the rules: most columns end here.
            func may(_ c: Int) -> Bool {
                if keys[c] != nil || field.secret && long[c] { return false }
                if done[c] != nil { return true }
                if let known = likely[field.secret]?[c] { return known }
                let generated = made(value(c, secret: field.secret).word)
                likely[field.secret, default: [:]][c] = generated
                return generated
            }
            func hit(_ c: Int) -> String? { may(c) ? done[c] ?? token(c, field) : nil }
            // A form sets name, value, name, value: two values in a row make a column. A page can hold two readings
            // of one place, so the second value must stand on a line of its own.
            func next(_ i: Int) -> Int? { cells.indices[(i + 1)...].first { !sameRow(boxes[cells[i]]!, boxes[cells[$0]]!) } }
            var pair: String?
            for i in cells.indices where pair == nil && may(cells[i]) {
                if let n = next(i), may(cells[n]), hit(cells[n]) != nil { pair = hit(cells[i]) }
            }
            guard let first = pair else { continue }
            /// The token of a cell hidden already that is another reading of the place of cell `i`. The cells stand top to
            /// bottom, so it is a neighbour on the same row.
            func twin(_ i: Int) -> String? {
                let box = boxes[cells[i]]!
                func find(_ near: some Sequence<Int>) -> String? {
                    for j in near {
                        guard sameRow(boxes[cells[j]]!, box) else { return nil }
                        if let token = done[cells[j]], Bands.overlapsHalf(boxes[cells[j]]!, box) { return token }
                    }
                    return nil
                }
                return find(cells.indices[..<i].reversed()) ?? find(cells.indices[(i + 1)...])
            }
            for (i, c) in cells.enumerated() where keys[c] == nil && done[c] == nil {
                // In a column of numbers, one that lost digits in the reading, or whose last digits were read as
                // letters, is still one.
                func short() -> Bool {
                    let body = lines[c].filter { !$0.isWhitespace }, rest = body.drop { $0.isASCII && $0.isNumber }
                    return !field.secret && ["[BANK_ACCT]", "[ROUTING]"].contains(first)
                        && body.count - rest.count >= 6 && rest.count <= 5 && rest.allSatisfy(\.isLetter)
                }
                guard let found = hit(c) ?? twin(i) ?? (short() ? first : nil) else { continue }
                // Every reading of the place goes, as above.
                let slots = [c] + cells.filter { $0 != c && keys[$0] == nil && Bands.overlapsHalf(boxes[$0]!, boxes[c]!) }
                write(found, slots)
                for slot in slots { done[slot] = hidden(slot) }
            }
        }
        return (report, marked)
    }

    /// `page`, the redacted text of `lines`, read once more beside a second reading of the same picture
    /// (`other`, its redacted text `otherText`): a tall picture is read whole and in bands and only one of the
    /// two is printed, so a value the other one hides must not stand here. First each line of `other` is
    /// taken as an alternate reading of its place (`apply`): a piece of what it hides goes. Then the two are read
    /// as one page for field names (`fields`): a name or a value spelled wrong on one may be right on the other.
    /// Both steps only swap more of `page` for tokens. A text that does not line up with its lines is left as it is.
    public static func beside(_ page: Reading, _ lines: [RenderedLine], other: [RenderedLine], otherText: String,
                              with redactor: Redactor) -> Reading {
        let mine = Layout.textParts(lines), parts = mine + Layout.textParts(other)
        var own = textLines(page.text), report = page.report
        let others = textLines(otherText)
        guard own.count == mine.count, own.count + others.count == parts.count else { return page }
        let boxes = parts.enumerated().map { k, p in p.line.map { (k < mine.count ? lines : other)[$0].bbox } }
        let names = Set(redactor.rules.map(\.name))
        var keyed = Keyed(redactor)
        let alternates = other.map { OCRLine(text: $0.text.trimmingCharacters(in: .whitespaces), bbox: $0.bbox, confidence: $0.confidence) }
        add(apply(alternates: alternates, to: &own, raw: mine.map(\.text), boxes: Array(boxes[..<mine.count]), redactor: redactor,
                  keyed: &keyed, names: names).report.counts, to: &report)
        var all = own + others
        _ = fields(&all, boxes: boxes, fences: Set(parts.indices.filter { parts[$0].line == nil }), keyed: &keyed, names: names)
        for (old, new) in zip(own, all) { add(gained(from: old, to: new, names: names), to: &report) }
        return (all.prefix(own.count).joined(separator: "\n"), report)
    }
}
