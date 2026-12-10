// Swift. The `#pixels` prompt keyword: its grammar, and the finder for the image paths a prompt
// names. Typing `#pixels` in a prompt asks cheapshot for a masked copy of each image the prompt
// names (`#pixels raw` asks for the unmasked pixels). This file only reads the prompt text: it
// writes nothing, masks nothing and walks no folder. The one outside call it makes is the
// injected `fileExists` check, once per candidate path, so the whole thing is a pure function of
// (prompt, cwd, home, environment, fileExists) and tests need no disk.
//
// Foundation only, so it lives in CheapshotPortable and builds on Windows too (the Windows CI job
// compiles every file in this target). Nothing here uses Darwin calls.
import Foundation

/// What a prompt asked for.
public enum PixelsMode: String, Equatable {
    /// No `#pixels` keyword, or the prompt was skipped (see ``PixelsSkipReason``).
    case none
    /// `#pixels`: masked copies.
    case masked
    /// `#pixels raw`: the pixels without masking.
    case raw
}

/// Why a prompt was not looked at, whatever it says.
public enum PixelsSkipReason: String, Equatable {
    /// `CHEAPSHOT_NO_PIXELS=1` is set.
    case off
    /// The prompt's first word is `cheapshot` or `lastshot`: a prompt about cheapshot itself.
    case commandPrompt
}

/// The kind of file a candidate path names, from its extension.
public enum PixelsFileKind: String, Equatable {
    case image
    case pdf
}

/// What happened to one candidate path.
public enum PixelsPathStatus: String, Equatable {
    /// An image that exists, within the cap: the only status a caller may mask or show.
    case selected
    /// An image that exists, past the first ``PixelsPrompt/maxImages``: worth a note, not a copy.
    case overCap
    /// No file at the resolved path.
    case missing
    /// The path holds a control character or a bidi control; it was never checked on disk.
    case refused
    /// A PDF that exists. PDFs are never masked through `#pixels`.
    case pdfSkipped
}

/// One path the prompt named, resolved to an absolute, standardized path.
public struct PixelsCandidate: Equatable {
    public let path: String
    public let kind: PixelsFileKind
    public let status: PixelsPathStatus

    public init(path: String, kind: PixelsFileKind, status: PixelsPathStatus) {
        self.path = path
        self.kind = kind
        self.status = status
    }
}

/// The result of reading one prompt.
public struct PixelsRequest: Equatable {
    public let mode: PixelsMode
    /// Set when the prompt was skipped; `mode` is then `.none`.
    public let skipReason: PixelsSkipReason?
    /// Every candidate path, in prompt order, deduplicated. Empty when `mode` is `.none`.
    public let images: [PixelsCandidate]
    /// The prompt carries a pasted image (`[Image #` placeholder) and names no path: the pasted
    /// image already reached the model as pixels, so there is nothing to copy.
    public let pastedOnly: Bool

    public init(mode: PixelsMode, skipReason: PixelsSkipReason? = nil, images: [PixelsCandidate] = [],
                pastedOnly: Bool = false) {
        self.mode = mode
        self.skipReason = skipReason
        self.images = images
        self.pastedOnly = pastedOnly
    }
}

public enum PixelsPrompt {
    /// The most images one prompt selects. The rest are reported `.overCap`.
    public static let maxImages = 4
    /// The environment switch that turns `#pixels` off. Only the exact value "1" counts.
    public static let offSwitch = "CHEAPSHOT_NO_PIXELS"

    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "webp", "gif"]
    static let pdfExtension = "pdf"
    static let keyword = Array("#pixels".unicodeScalars)
    static let rawWord = Array("raw".unicodeScalars)
    static let commandWords = ["cheapshot", "lastshot"].map { Array($0.unicodeScalars) }
    static let attachmentStart = Array("[Attached image ".unicodeScalars)
    static let attachmentSavedAt = Array(" is saved at: ".unicodeScalars)
    static let pastedPlaceholder = "[Image #"

    /// Reads `prompt`. `cwd` resolves relative paths, `home` expands `~/`, `environment` carries
    /// the off switch, and `fileExists` is asked once per usable candidate (never for a refused
    /// path). The default `fileExists` in production should say yes only for a non-directory.
    public static func parse(_ prompt: String, cwd: String, home: String,
                             environment: [String: String],
                             fileExists: (String) -> Bool) -> PixelsRequest {
        if environment[offSwitch] == "1" { return PixelsRequest(mode: .none, skipReason: .off) }
        // Newlines are folded to spaces first, so `#pixels\nraw` reads as `#pixels raw`.
        let folded = Array(fold(prompt).unicodeScalars)
        if startsWithCommandWord(folded) { return PixelsRequest(mode: .none, skipReason: .commandPrompt) }
        let mode = keywordMode(folded)
        guard mode != .none else { return PixelsRequest(mode: .none) }

        let images = resolve(candidates(in: folded), cwd: cwd, home: home, fileExists: fileExists)
        let pastedOnly = images.isEmpty && prompt.contains(pastedPlaceholder)
        return PixelsRequest(mode: mode, images: images, pastedOnly: pastedOnly)
    }

    // MARK: grammar

    /// CR and LF (and the other line breaks Unicode lists) become plain spaces.
    static func fold(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { isLineBreak($0) ? " " : $0 }))
    }

    static func isLineBreak(_ s: Unicode.Scalar) -> Bool {
        switch s.value {
        case 0x0A, 0x0B, 0x0C, 0x0D, 0x85, 0x2028, 0x2029: return true
        default: return false
        }
    }

    /// A letter, digit or underscore: the characters that may not follow `#pixels` or `raw`.
    /// Unicode letters and digits count, as `\w` does in a Unicode regex.
    static func isWordScalar(_ s: Unicode.Scalar) -> Bool {
        s == "_" || s.properties.isAlphabetic || s.properties.numericType != nil
    }

    static func isSpace(_ s: Unicode.Scalar) -> Bool { s.properties.isWhitespace }

    /// ASCII-only case folding: `#PIXELS` matches, a look-alike such as U+017F (long s) does not.
    static func lowerASCII(_ s: Unicode.Scalar) -> Unicode.Scalar {
        (0x41...0x5A).contains(s.value) ? Unicode.Scalar(s.value + 0x20)! : s
    }

    /// True when `word` (lower case) sits at `at` in `text`, ignoring ASCII case, and the next
    /// scalar (if any) is not a word character.
    static func matchesWord(_ text: [Unicode.Scalar], at: Int, _ word: [Unicode.Scalar]) -> Bool {
        guard at >= 0, at + word.count <= text.count else { return false }
        for (i, w) in word.enumerated() where lowerASCII(text[at + i]) != w { return false }
        let next = at + word.count
        return next == text.count || !isWordScalar(text[next])
    }

    /// The prompt's first word, after leading whitespace, is `cheapshot` or `lastshot`.
    static func startsWithCommandWord(_ text: [Unicode.Scalar]) -> Bool {
        guard let first = text.firstIndex(where: { !isSpace($0) }) else { return false }
        return commandWords.contains { matchesWord(text, at: first, $0) }
    }

    /// The mode of the first `#pixels` that starts the prompt or follows whitespace and is not
    /// followed by a word character. `raw`, after one or more spaces, makes it `.raw`.
    static func keywordMode(_ text: [Unicode.Scalar]) -> PixelsMode {
        for i in text.indices where text[i] == "#" {
            guard i == 0 || isSpace(text[i - 1]), matchesWord(text, at: i, keyword) else { continue }
            var j = i + keyword.count
            let afterKeyword = j
            while j < text.count, isSpace(text[j]) { j += 1 }
            return j > afterKeyword && matchesWord(text, at: j, rawWord) ? .raw : .masked
        }
        return .none
    }

    // MARK: candidates

    /// A path as written in the prompt, with where it started (for prompt order).
    struct RawCandidate {
        let text: String
        let offset: Int
    }

    /// Every path-like string in the prompt whose extension is an image or PDF, in prompt order.
    /// Sources: T3 attachment lines, quoted strings, and whitespace-separated words (with `\ `
    /// joining a word across a space).
    static func candidates(in folded: [Unicode.Scalar]) -> [RawCandidate] {
        var text = folded
        var found: [RawCandidate] = []

        // 1. T3 attachment lines: `[Attached image "<name>" is saved at: <path>]`. The name is
        // skipped (it may be quoted plainly or as \"...\" depending on the transport); the path
        // runs from after "is saved at: " to the first "]". The whole span is then blanked, so
        // the quoted name is not read again below as a cwd-relative path.
        var i = 0
        while let start = find(attachmentStart, in: text, from: i) {
            guard let savedAt = find(attachmentSavedAt, in: text, from: start + attachmentStart.count) else { break }
            let pathStart = savedAt + attachmentSavedAt.count
            guard let close = text[pathStart...].firstIndex(of: "]") else { break }
            found.append(RawCandidate(text: string(text[pathStart..<close]), offset: start))
            for k in start...close { text[k] = " " }
            i = close + 1
        }

        // 2. Quoted strings and plain words, left to right.
        i = 0
        while i < text.count {
            let c = text[i]
            if isSpace(c) { i += 1; continue }
            // A quote opens a quoted path only at the start of a word, and only when the quoted
            // text has an extension we care about; otherwise the quote is an ordinary character
            // (so "it's" or a quoted sentence does not swallow the paths around it).
            if c == "\"" || c == "'", i == 0 || isSpace(text[i - 1]) || "([{<:=`".unicodeScalars.contains(text[i - 1]),
               let close = text[(i + 1)...].firstIndex(of: c) {
                let inner = string(text[(i + 1)..<close])
                if kind(of: inner) != nil {
                    found.append(RawCandidate(text: inner, offset: i))
                    i = close + 1
                    continue
                }
            }
            // A plain word: up to the next unescaped space. `\ ` stands for a space in the path.
            var word = String.UnicodeScalarView()
            let start = i
            while i < text.count {
                if text[i] == "\\", i + 1 < text.count, text[i + 1] == " " {
                    word.append(" ")
                    i += 2
                    continue
                }
                if isSpace(text[i]) { break }
                word.append(text[i])
                i += 1
            }
            let trimmed = trimPunctuation(String(word))
            if kind(of: trimmed) != nil { found.append(RawCandidate(text: trimmed, offset: start)) }
        }
        return found.sorted { $0.offset < $1.offset }
    }

    /// Strips wrapping punctuation that prose puts around a path: backticks, quotes and brackets
    /// on either side, and sentence punctuation at the end.
    static func trimPunctuation(_ word: String) -> String {
        let leading: Set<Character> = ["`", "\"", "'", "(", "[", "{", "<"]
        let trailing: Set<Character> = ["`", "\"", "'", ")", "]", "}", ">", ".", ",", ";", ":", "!", "?"]
        var s = Substring(word)
        while let f = s.first, leading.contains(f) { s = s.dropFirst() }
        while let l = s.last, trailing.contains(l) { s = s.dropLast() }
        return String(s)
    }

    /// The file kind for a path-like string, from its last extension; nil for anything else,
    /// including URLs (anything with "://"), which are never local paths.
    static func kind(of path: String) -> PixelsFileKind? {
        guard !path.contains("://") else { return nil }
        let name = path.split(separator: "/", omittingEmptySubsequences: false).last.map(String.init) ?? path
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return nil }
        let ext = name[name.index(after: dot)...].lowercased()
        if imageExtensions.contains(ext) { return .image }
        if ext == pdfExtension { return .pdf }
        return nil
    }

    static func find(_ needle: [Unicode.Scalar], in text: [Unicode.Scalar], from: Int) -> Int? {
        guard !needle.isEmpty, from >= 0, text.count >= needle.count, from <= text.count - needle.count else { return nil }
        for i in from...(text.count - needle.count) where text[i..<(i + needle.count)].elementsEqual(needle) {
            return i
        }
        return nil
    }

    static func string(_ scalars: ArraySlice<Unicode.Scalar>) -> String {
        String(String.UnicodeScalarView(scalars))
    }

    // MARK: resolving

    /// Resolves, refuses, deduplicates, checks existence and applies the cap, in prompt order.
    static func resolve(_ raw: [RawCandidate], cwd: String, home: String,
                        fileExists: (String) -> Bool) -> [PixelsCandidate] {
        var seen = Set<String>()
        var out: [PixelsCandidate] = []
        var selected = 0
        for candidate in raw {
            guard let kind = kind(of: candidate.text) else { continue }
            let path = PixelsPaths.absolute(candidate.text, cwd: cwd, home: home)
            guard seen.insert(path).inserted else { continue }
            // Checked on the resolved path, so a control character in cwd or home is caught too.
            if PixelsPaths.containsRefusedCharacter(path) {
                out.append(PixelsCandidate(path: path, kind: kind, status: .refused))
                continue
            }
            guard fileExists(path) else {
                out.append(PixelsCandidate(path: path, kind: kind, status: .missing))
                continue
            }
            switch kind {
            case .pdf:
                out.append(PixelsCandidate(path: path, kind: .pdf, status: .pdfSkipped))
            case .image:
                let status: PixelsPathStatus = selected < maxImages ? .selected : .overCap
                if status == .selected { selected += 1 }
                out.append(PixelsCandidate(path: path, kind: .image, status: status))
            }
        }
        return out
    }
}

/// Path helpers shared by the prompt finder and the ticket store (CheapshotCore), so both
/// resolve a path to the same string.
public enum PixelsPaths {
    /// The absolute, standardized form of `path`: `~/` expands with `home`, a relative path joins
    /// `cwd`, then ``standardize(_:)``. Nothing is read from disk.
    public static func absolute(_ path: String, cwd: String, home: String = "") -> String {
        let joined: String
        if path.hasPrefix("/") {
            joined = path
        } else if path.hasPrefix("~/") {
            joined = home + "/" + path.dropFirst(2)
        } else {
            joined = cwd + "/" + path
        }
        return standardize(joined)
    }

    /// Lexical standardizing of an absolute path: empty and `.` parts dropped, `..` removes the
    /// part before it (never above `/`), no trailing slash. Unlike NSString.standardizingPath it
    /// never consults the file system (that one drops a leading /private when the result exists),
    /// so the result depends on the string alone. Symlinks are not resolved.
    public static func standardize(_ path: String) -> String {
        var parts: [Substring] = []
        for part in path.split(separator: "/", omittingEmptySubsequences: true) {
            switch part {
            case ".": continue
            case "..": if !parts.isEmpty { parts.removeLast() }
            default: parts.append(part)
            }
        }
        return "/" + parts.joined(separator: "/")
    }

    /// True when `path` holds a character that must never reach a file call or a note: the set
    /// `OutputNaming.containsRefusedCharacter` refuses (C0, DEL, C1, bidi overrides and isolates,
    /// tag characters, stray variation selectors) plus the three bidi marks it leaves alone:
    /// U+200E LEFT-TO-RIGHT MARK, U+200F RIGHT-TO-LEFT MARK and U+061C ARABIC LETTER MARK.
    public static func containsRefusedCharacter(_ path: String) -> Bool {
        OutputNaming.containsRefusedScalar(path) { [0x200E, 0x200F, 0x061C].contains($0.value) }
    }
}
