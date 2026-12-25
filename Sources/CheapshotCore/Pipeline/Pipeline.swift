// Swift. The read pipeline: image, PDF or text in; redacted text, redaction counts, token counts
// and ledger lines out. The CLI and the native app both call this, so the same input and the
// same rules give the same answer in both (native app plan, step 2: moved here unchanged from
// Sources/CheapshotCLI/Runner.swift at 1c0876a, v0.6.0).
//
// Nothing here prints, exits or decides an output format. Callers do that: the CLI turns these
// results into its text or --json output, the app into a window.
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

public enum Pipeline {

    // MARK: - which rules apply

    /// The rules file a run uses, and whether someone named it on purpose.
    public struct RulesSource: Equatable {
        public let url: URL
        /// True for a file passed explicitly (--rules) or through $CHEAPSHOT_RULES. A named file
        /// is read strictly: a missing file, an unknown preset or rule name is an error. The
        /// default file only warns on an unknown preset, rule name or key; one that cannot be
        /// read or parsed is an error too (see ``ruleSelection(rules:presetOverride:policy:warn:)``).
        public let named: Bool
        public init(url: URL, named: Bool) { self.url = url; self.named = named }
    }

    /// First match wins: `explicitPath`, then $CHEAPSHOT_RULES, then rules.json next to the
    /// ledger when that file exists. nil means built-in rules only.
    ///
    /// A `rules.json` that is a link to nothing (a rules file kept in a folder that was moved)
    /// counts as there: reading it then fails, and the error names it, where `fileExists`
    /// alone follows the link, says no, and the run went on without the custom rules.
    public static func rulesSource(explicitPath: String?, environment: [String: String], home: String) -> RulesSource? {
        if let p = explicitPath { return RulesSource(url: URL(fileURLWithPath: p), named: true) }
        if let p = environment["CHEAPSHOT_RULES"], !p.isEmpty { return RulesSource(url: URL(fileURLWithPath: p), named: true) }
        let fallback = Ledger.resolveURL(environment: environment, home: home)
            .deletingLastPathComponent().appendingPathComponent("rules.json")
        let fm = FileManager.default
        let there = fm.fileExists(atPath: fallback.path) || (try? fm.destinationOfSymbolicLink(atPath: fallback.path)) != nil
        return there ? RulesSource(url: fallback, named: false) : nil
    }

    /// Every built-in rule, plus the custom rules in `rules` placed first so they win. The file's
    /// `preset` and `disabled` list are ignored here (``RuleTogglePolicy/allRules``), so this
    /// entry point keeps its pre-v2 meaning and never returns a weakened redactor without a mark.
    /// A caller that honours switches uses ``ruleSelection(rules:presetOverride:policy:warn:)``
    /// and shows the marks itself.
    ///
    /// A file that cannot be read or parsed throws, named or default
    /// (``ruleSelection(rules:presetOverride:policy:warn:)`` says why the default file does too).
    public static func redactor(rules: RulesSource?, warn: (String) -> Void) throws -> Redactor {
        Redactor(selection: try ruleSelection(rules: rules, policy: .allRules, warn: warn))
    }

    /// The rules a run uses (rules file v2, NOV-156): the file's custom rules first, then the
    /// built-ins its preset and `disabled` list leave on, after `presetOverride` (--preset) and
    /// `policy` (``RuleTogglePolicy``) are applied.
    ///
    /// Failure direction is always toward more redaction. A named file is read strictly: a
    /// missing or broken file, a version above 2, an unknown preset or rule name all throw. The
    /// default file is read leniently in one way only: an unknown preset, rule name or top-level
    /// key inside it warns and is ignored. A default file that cannot be read or parsed (not
    /// JSON, a malformed object, a bad custom rule, a version this build does not know) throws
    /// too, as ``RuleFile/LoadError`` with a message that names the file and the reason
    /// (``RuleFile/LoadError/naming(file:)``). It used to warn and run the built-in rules alone, which
    /// dropped every custom rule of the user's with nothing shown where an agent reads: the Read
    /// hook and the MCP server keep stderr to themselves. Every caller that hands text or pixels
    /// to a model refuses on this error (both hooks deny on a line that starts
    /// `cheapshot: rules file` or `cheapshot: cannot read rules file`, the proxies and the paste
    /// plugin hold the request back, the MCP server fails the call), so the failure is a
    /// refusal that says what to fix, not a pass. A run that does not redact (`--raw`) never
    /// gets here. An unknown `presetOverride` throws either way.
    public static func ruleSelection(rules: RulesSource?, presetOverride: String? = nil,
                                     policy: RuleTogglePolicy = .honour,
                                     warn: (String) -> Void) throws -> RuleSelection {
        var contents: RuleFileContents? = nil
        if let rules = rules {
            if rules.named {
                contents = try RuleFile.loadContents(rules.url, strict: true, warn: warn)
            } else {
                do {
                    contents = try RuleFile.loadContents(rules.url, strict: false) { warn("\(rules.url.path): \($0)") }
                } catch let error as RuleFile.LoadError {
                    throw error.naming(file: rules.url.path)
                }
                // CHE-492: --preset names a built-in preset this default file also defined. The
                // file's version was dropped above; resolve runs everything rather than the
                // built-in, and says so here, the way the file's own `preset` key does.
                if let o = presetOverride, RuleSelection.overrideIsShadowed(o, in: contents) {
                    warn("\(rules.url.path): --preset \"\(o.lowercased())\" names the file's own preset, which was ignored, not the built-in one; using \(RuleCatalog.defaultPreset)")
                }
            }
        }
        return try RuleSelection.resolve(contents, presetOverride: presetOverride, policy: policy)
    }

    // MARK: - redaction

    /// Whether a read redacts, said out loud. Redaction off is `.raw` by name, never a missing
    /// redactor, so an app cannot turn redaction off by accident (Fable review of step 2, row 3).
    public enum Redaction {
        /// Redact with these rules. The normal case.
        case redact(Redactor)
        /// Leave the text unredacted: the CLI's --raw. Every result says `redacted: false`. An image
        /// read still shows its lines in display order (`shownPage`), with no line changed but the
        /// CHE-935 un-fencing.
        case raw

        public var isRedacting: Bool {
            if case .redact = self { return true }
            return false
        }
    }

    /// `text` redacted, or unchanged with an empty report for `.raw`.
    public static func redact(_ text: String, with redaction: Redaction) -> (text: String, report: RedactionReport) {
        switch redaction {
        case .redact(let redactor): return redactor.redact(text)
        case .raw: return (text, RedactionReport())
        }
    }

    /// What a line's text becomes when its page cannot be split back into its lines.
    public static let withheldLineText = "[REDACTED]"

    /// The same lines with their text redacted; number, box, confidence and fence unchanged.
    ///
    /// The lines are redacted joined and split back apart. This overload checks that the raw and
    /// the redacted split each give one text per line, and that no line ends in CR; it does not
    /// compare with a read's laid-out `text` (fences, page markers). `readImage` and `readPDF` use
    /// the checked overloads below, which also withhold when the lines cannot rebuild that `text`. When the split does not give one text per
    /// line (a rule's match ate a newline, or a line's own text holds one), no per-line text can
    /// be trusted: every line of that page keeps its number, box, confidence and fence, and its
    /// text becomes `withheldLineText`. Redacting each line on its own was the old fallback, and it
    /// left a multi-line rule's secret, and any hit that needs the line above, in the array
    /// (CHE-132). So a returned text is either the line of the joined redaction at the same index
    /// or the constant. `.raw` returns the lines unchanged.
    package static func redactLines(_ lines: [RenderedLine], with redaction: Redaction) -> [RenderedLine] {
        guard redaction.isRedacting else { return lines }
        // Split on the Character "\n": a "\r\n" is one Character and stays inside its line.
        // PDFSource.textLines split a page that way too before CHE-806, so a PDF line could hold
        // "\r\n"; it now ends a line at CRLF and lone CR, and no line it makes holds one. The split
        // and the CR guards stay as a backstop for lines from anywhere else. Foundation's
        // components(separatedBy:) would split inside a "\r\n", so such a line would be withheld.
        let raw = lines.map(\.text).joined(separator: "\n")
        // The raw lines must split back one part per line first (CHE-202): a line holding "\n"
        // adds a part and a line ending in CR joins the LF after it, so the two can cancel out and
        // leave the count right with every part shifted onto the wrong line.
        guard !endsInCR(lines), textLines(raw).count == lines.count else { return withheld(lines) }
        let joined = textLines(redact(raw, with: redaction).text)
        guard joined.count == lines.count else { return withheld(lines) }
        return zip(lines, joined).map { l, text in
            var out = l
            out.text = text
            return out
        }
    }

    /// A read's lines with each text taken from the read's redacted `text`, which was built from
    /// these lines by `Layout.text`. Each line keeps its number, box, confidence and fence, and its
    /// text becomes the line of `text` at the slot it had in the laid-out text; the ``` fence
    /// slots `Layout.text` inserts are skipped (CHE-142 item 1). So every kept line text is a
    /// whole line of `text`, and a line never shows what `text` hides (CHE-132), with no second
    /// redaction that could disagree with the first: a rule keyed on, or rewriting, a fence line
    /// no longer withholds the image. When `text` does not split into exactly as many lines as the
    /// laid-out text had (a rule's match ate a newline, or a line's own text holds one), no slot
    /// can be trusted and every line is withheld. A line whose text ends in CR is withheld the same
    /// way: CR and the LF after it are one Character, so that line break does not split.
    /// `.raw` returns the lines unchanged.
    ///
    /// The two cases cannot cancel out: a line holding a newline or ending in CR fails the raw
    /// check below before `text` is looked at, and a redaction token holds no newline, so
    /// redacting can only remove line breaks, never add one back.
    static func redactLines(_ lines: [RenderedLine], matching text: String, with redaction: Redaction) -> [RenderedLine] {
        guard redaction.isRedacting else { return lines }
        let slots = Layout.textParts(lines).map(\.line)
        // The slots must describe the raw laid-out text line for line; a line holding a newline,
        // or ending in CR, breaks that, and then nothing is kept.
        guard !endsInCR(lines), textLines(Layout.text(lines)).count == max(slots.count, 1) else { return withheld(lines) }
        return fill(lines, slots: slots, from: textLines(text)[...]) ?? withheld(lines)
    }

    /// The same for a PDF: `PDFSource.text` lays out each page as its `--- page N ---` marker and
    /// its lines (with fences), pages joined by a blank line, and each line's text is taken from the
    /// redacted document `text` at its slot. When the whole document lines up, every page is kept,
    /// even when a rule rewrote a marker, a fence or a separator (CHE-142 items 1 and 4). When it
    /// does not, each page is tried on its own (item 2): a page is kept only when its marker and
    /// the next page's marker (or the end of `text`, for the last page) are found in `text` as
    /// written, each on its own line after a blank one and in page order, and the lines between
    /// them line up with the page's slots. Any other page is withheld. A rule that eats a marker
    /// or crosses a page break so withholds the pages it touches, not the document.
    ///
    /// The per-page step trusts a marker in `text` only because no raw line reads as one: when any
    /// line's text equals a marker of this document, every page is withheld instead, since such a
    /// line could stand in for the real marker and place one page's text in another page's lines.
    /// (Redaction always leaves a token, so a line of `text` that equals a marker is either a real
    /// marker or an unchanged raw line.) The first page's marker is only taken at the top of `text`.
    static func redactPages(_ document: PDFDocumentResult, matching text: String, with redaction: Redaction) -> PDFDocumentResult {
        guard redaction.isRedacting else { return document }
        var out = document
        let all = textLines(text)
        // Each page's slots after its marker. A page with no lines still writes one empty line.
        let pageSlots = document.pages.map { page -> [Int?] in
            let parts = Layout.textParts(page.lines).map(\.line)
            return parts.isEmpty ? [nil] : parts
        }
        let expected = pageSlots.reduce(0) { $0 + 1 + $1.count } + max(document.pages.count - 1, 0)
        // The slots must describe the raw document text line for line, or nothing is kept.
        let rawLines = document.pages.flatMap(\.lines)
        guard !endsInCR(rawLines), textLines(PDFSource.text(of: document)).count == expected else { return withheldPages(document) }
        if all.count == expected {
            var at = 0
            for (i, slots) in pageSlots.enumerated() {
                at += i == 0 ? 1 : 2   // the marker, and the blank line before every later one
                out.pages[i].lines = fill(document.pages[i].lines, slots: slots, from: all[at ..< at + slots.count])!
                at += slots.count
            }
            return out
        }
        // Per page: find each marker as written, in order. A raw line that reads as a marker could
        // be taken for one, so then nothing is placed per page.
        let markers = Set(document.pages.map { "--- page \($0.n) ---" })
        guard !rawLines.contains(where: { markers.contains($0.text) }) else { return withheldPages(document) }
        var markerAt: [Int?] = []
        var from = 0
        for page in document.pages {
            let marker = "--- page \(page.n) ---"
            let hit = all.indices[from...].first { j in
                all[j] == marker && (markerAt.isEmpty ? j == 0 : j > 0 && all[j - 1] == "")
            }
            markerAt.append(hit)
            if let hit { from = hit + 1 }
        }
        for i in document.pages.indices {
            let kept: [RenderedLine]?
            if let start = markerAt[i] {
                let end: Int? = i + 1 < document.pages.count ? markerAt[i + 1].map { $0 - 1 } : all.count
                kept = end.flatMap { end in
                    end > start ? fill(document.pages[i].lines, slots: pageSlots[i], from: all[(start + 1) ..< end]) : nil
                }
            } else {
                kept = nil
            }
            out.pages[i].lines = kept ?? withheld(document.pages[i].lines)
        }
        return out
    }

    /// True when a line's text ends in CR, which would join the LF written after it.
    static func endsInCR(_ lines: [RenderedLine]) -> Bool { lines.contains { $0.text.unicodeScalars.last == "\r" } }

    /// `text` split on the Character "\n": a "\r\n" is one Character and stays inside its line.
    /// `PDFSource.textLines` split a page the same way before CHE-806, so a PDF line could hold
    /// "\r\n"; it no longer can, and this split and the CR guards stay as a backstop.
    static func textLines(_ text: String) -> [String] {
        text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }

    /// `lines` with each text taken from `texts` at its slot (`slots[k]` is the index in `lines` of
    /// the line at `texts[k]`, or nil for a fence, marker or blank slot). Nil when `texts` does not
    /// hold exactly one entry per slot.
    static func fill(_ lines: [RenderedLine], slots: [Int?], from texts: ArraySlice<String>) -> [RenderedLine]? {
        guard texts.count == slots.count else { return nil }
        var out = lines
        for (slot, text) in zip(slots, texts) {
            if let i = slot { out[i].text = text }
        }
        return out
    }

    /// Every page's lines withheld.
    static func withheldPages(_ document: PDFDocumentResult) -> PDFDocumentResult {
        var out = document
        for i in out.pages.indices { out.pages[i].lines = withheld(document.pages[i].lines) }
        return out
    }

    /// The lines with number, box, confidence and fence kept and the text withheld.
    static func withheld(_ lines: [RenderedLine]) -> [RenderedLine] {
        lines.map { l in var out = l; out.text = withheldLineText; return out }
    }

    // MARK: - text

    public struct TextRead {
        public var text: String
        public var report: RedactionReport
        public var textTokens: Int
        /// False only for a `.raw` read: then `text` is exactly what was read.
        public var redacted: Bool
    }

    /// Redacts plain text. CRLF and lone CR line ends are turned into LF first (`LineEnds.lf`,
    /// CHE-806; `LineEnds.lfRTF` for RTF, which also keeps each `\binN` count true to its data,
    /// CHE-843): the redactor treats CR as an ordinary character, so a custom rule written with a
    /// bare `\n` never matched a file saved on Windows. The output therefore uses LF. Then one
    /// trailing newline is dropped, so text read from a file or a pipe ends where its last line
    /// ends (a trailing CRLF counts, since it is an LF by then). Inline
    /// `data:image/...;base64,...` URIs are stripped to `[IMAGE]` before redaction (CHE-809) so
    /// embedded image blobs never flood output or trigger false-positive token hits.
    ///
    /// `markup` names the source format of a file whose name says it is RTF, HTML or XML
    /// (``markupFormat(ofPath:)``). Its decoded views are redacted too, and a view that holds a
    /// secret the source hid behind an escape or markup replaces the output
    /// (`Redactor.redactMarkup(_:format:)`, CHE-254). With nothing hidden the output is the
    /// source, redacted, as for any text. `.raw` reads stay verbatim either way, line ends
    /// included.
    public static func readText(_ raw: String, redaction: Redaction, markup: MarkupDecode.Format? = nil) -> TextRead {
        // Line ends first, so the trim below and every rule see LF only. Normalising after the
        // redaction would bring the CHE-806 leak back. RTF keeps each `\binN` count true to its
        // data (CHE-843), so the RTF views skip only the data.
        let lf = redaction.isRedacting ? (markup == .rtf ? LineEnds.lfRTF(raw) : LineEnds.lf(raw)) : raw
        let trimmed = lf.hasSuffix("\n") ? String(lf.dropLast()) : lf
        let input = redaction.isRedacting ? DataURIStrip.stripBase64Images(trimmed) : trimmed
        let (text, report): (String, RedactionReport)
        if let markup, case .redact(let redactor) = redaction {
            (text, report) = redactor.redactMarkup(input, format: markup)
        } else {
            (text, report) = redact(input, with: redaction)
        }
        return TextRead(text: text, report: report, textTokens: Tokens.text(text), redacted: redaction.isRedacting)
    }

    // MARK: - images

    public enum ReadError: Error, Equatable, CustomStringConvertible {
        /// The file or bytes are not an image ImageLoader can decode.
        case unreadableImage
        /// ``kind(ofPath:)`` found no content type it reads and the image decoder could not open
        /// the file either (``read(path:redaction:minConfidence:pages:forceOCR:)``).
        case unknownType
        /// A text-typed file that is neither NUL-free UTF-8 nor UTF-16 with a byte order mark.
        case unreadableText
        /// A text-typed file bigger than ``Pipeline/textFileLimit``. `bytes` is the size from the
        /// file's attributes, refused before any read; nil when only the bounded read found it
        /// over the cap, so the size is unknown (CHE-354).
        case textTooLarge(bytes: Int?)
        /// A text-typed name that is a FIFO or a socket (or a link to one), refused before it is
        /// opened, since opening it waits for a writer. Also thrown by the image lane for a FIFO
        /// or socket path (CHE-355).
        case notAFile
        public var description: String {
            switch self {
            case .unreadableImage: return "cannot read image"
            case .unknownType: return "unknown file type"
            case .unreadableText: return "cannot read text"
            case .notAFile: return "not a regular file (a FIFO or socket)"
            case .textTooLarge(let bytes):
                // Rounded up, so a file just over the cap never reads as the cap's own size.
                let unit = 1024 * 1024
                let mb = { (n: Int) in n / unit + (n % unit > 0 ? 1 : 0) }
                let limit = mb(Pipeline.textFileLimit)
                let over = bytes.map { "\(mb($0)) MB, limit \(limit) MB" } ?? "over the \(limit) MB limit"
                return "text file too large (\(over)); use cheapshot --text"
            }
        }
    }

    public struct ImageRead {
        /// The recognized text, laid out (columns, fences for monospaced runs) and redacted.
        public var text: String
        public var report: RedactionReport
        /// One entry per recognized line, with its text redacted the same way as ``text``, or every
        /// text withheld when the lines cannot rebuild ``text`` (`redactLines(_:matching:with:)`).
        /// Boxes are in pixels with a top-left origin.
        public var lines: [RenderedLine]
        /// The pixel size the token cost is based on.
        public var width: Int
        public var height: Int
        /// What the image would cost an agent to look at, and what the text costs instead.
        public var imageTokens: Int
        public var textTokens: Int
        /// False only for a `.raw` read: then `text` and `lines` hold what OCR read, unredacted, in
        /// display order (`shownPage`).
        public var redacted: Bool
        /// The cold-start check (v0.6.0, OCR.recognizeLayoutChecked): `retried` is true when a
        /// second OCR pass ran; `screenshotLike` is the image heuristic most retries are gated on.
        /// `status` `.empty` with `retried` is a screenshot-like image, or any image read cold
        /// (CHE-34), that still read blank, a likely OCR failure, not a photo. Callers must not
        /// treat the two alike.
        public var retried: Bool
        public var screenshotLike: Bool
        /// The checked read was still thin after its retry (`OCR.CheckedLayout.thin`): the fast
        /// recognizer saw text the kept pass left unread, so lines may be missing. `retried` alone
        /// cannot say this: a retry also runs for a cold or short pass that then read in full
        /// (CHE-227). Mask refuses such a read; the text path returns it and says so.
        public var thin: Bool
        public var status: OCR.Status { lines.isEmpty ? .empty : .ok }
    }

    /// Reads an image file: decode upright, OCR with layout (one in-process retry on a cold start),
    /// redact, count.
    /// Throws ``ReadError/unreadableImage`` when the file cannot be decoded, ``ReadError/notAFile``
    /// when it is a FIFO or socket, and passes OCR errors through unchanged.
    ///
    /// The first frame only, as before: a caller that goes on to use the first frame's pixels
    /// (the clipboard read, which masks them) gets the read of those pixels.
    public static func readImage(path: String, redaction: Redaction, minConfidence: Float) throws -> ImageRead {
        try readImage(path: path, redaction: redaction, minConfidence: minConfidence, laterFrames: false)
    }

    /// ``readImage(path:redaction:minConfidence:)`` with a say over the later frames. With
    /// `laterFrames`, when the first frame reads blank, the file's later frames are read too
    /// (``readFrames(first:source:pixelSize:redaction:minConfidence:)``). The file read
    /// (``read(path:redaction:minConfidence:pages:forceOCR:textFiles:)``) asks for it.
    public static func readImage(path: String, redaction: Redaction, minConfidence: Float,
                                 laterFrames: Bool) throws -> ImageRead {
        // The decoder opens the path itself, so the FIFO check happens on our own non-blocking
        // open first: a text-named FIFO under --no-text-files reaches here and the decoder used to
        // hang on it (CHE-355). ImageIO then reads the checked descriptor, so for a file ImageIO
        // decodes, a path swapped to a FIFO after the check cannot be the one it opens. The path
        // fallback below still opens by name, so a swap in that narrower window can still block.
        guard let fd = try openNonBlocking(path: path) else { throw ReadError.unreadableImage }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw ReadError.unreadableImage }
        // A regular file is decoded through the checked descriptor with ImageLoader's own decode,
        // so orientation and size are the path loader's. A device or directory is left to the
        // loader, as before. The path loader is also the fallback for what ImageIO cannot decode
        // (an SVG, through AppKit), so that rarer case still opens by path.
        let src = (info.st_mode & S_IFMT) == S_IFREG ? imageSource(fd: fd, size: info.st_size) : nil
        // Image and size come from the same source: a size read from the descriptor never pairs
        // with an image the path loader decoded, and the path is reopened only on that fallback.
        let image: CGImage
        let size: (width: Int, height: Int)?
        var frames: CGImageSource? = nil
        if let src, let decoded = ImageLoader.decode(src) {
            image = decoded
            size = ImageLoader.orientedSize(src) ?? (decoded.width, decoded.height)
            frames = src
        } else if let loaded = ImageLoader.load(path: path) {
            image = loaded
            size = ImageLoader.pixelSize(path: path)
            // The source still says how many frames the file holds: a blank picture from the
            // path loader is not the answer for a file with more of them (Astra review).
            frames = src
        } else {
            throw ReadError.unreadableImage
        }
        return try readFrames(first: image, source: laterFrames ? frames : nil, pixelSize: size,
                              redaction: redaction, minConfidence: minConfidence)
    }

    /// Reads an image held in memory (a paste or a drop), so its pixels never touch disk.
    public static func readImage(data: Data, redaction: Redaction, minConfidence: Float) throws -> ImageRead {
        guard let image = ImageLoader.load(data: data) else { throw ReadError.unreadableImage }
        return try readImage(image, pixelSize: ImageLoader.pixelSize(data: data), redaction: redaction, minConfidence: minConfidence)
    }

    /// The most frames of one file read one after the other (``readFrames(first:source:pixelSize:redaction:minConfidence:)``).
    static let frameLimit = 16

    /// The read of a file's first frame, or, when that frame reads blank and the file holds
    /// more (an animated GIF, a multi-page TIFF), of its first later frame with text on it.
    ///
    /// A blank read tells a caller the picture holds no text, and the Read hook lets some
    /// blank images through to the model as pixels. A file whose first frame is blank and
    /// whose second shows a key read blank before, since only the first frame was ever read.
    /// So a blank first frame is not the answer for the file until every frame has read
    /// blank. The frames share the one budget of the read, so a file that takes too long
    /// fails as out of time, as any slow read does. A file with more than ``frameLimit``
    /// frames, or with a frame that cannot be decoded, cannot be called blank and fails with
    /// an error instead: the read stays quick, and a caller never takes it for a blank image.
    ///
    /// The frame returned is read like any image, with its own size and token cost, so the
    /// boxes of its lines lie inside the size the read reports (Opus review). A first frame
    /// with text on it is the read, as before: the later frames are then not read, and no
    /// caller shows them.
    ///
    /// When every frame reads blank the result is the first frame's read, with `retried`,
    /// `screenshotLike` and `thin` true when any frame's were: a caller that lets a plain
    /// blank photo through must not take a later frame that looked like a failed read of a
    /// screenshot for one (Opus review).
    static func readFrames(first: CGImage, source: CGImageSource?, pixelSize: (width: Int, height: Int)?,
                           redaction: Redaction, minConfidence: Float) throws -> ImageRead {
        let budget = ReadBudget()
        let read = try readImage(first, pixelSize: pixelSize, redaction: redaction, minConfidence: minConfidence, budget: budget)
        guard read.status == .empty, let source else { return read }
        let count = CGImageSourceGetCount(source)
        guard count > 1 else { return read }
        guard count <= frameLimit else {
            throw OCR.Failure(message: "the first of \(count) frames reads blank and the others were not read "
                              + "(at most \(frameLimit) are), so this is not reported as a blank image")
        }
        var blank = read
        for frame in 1 ..< count {
            guard let image = ImageLoader.decode(source, frame: frame) else {
                throw OCR.Failure(message: "frame \(frame + 1) of \(count) cannot be decoded and the frames before it read blank, "
                                  + "so this is not reported as a blank image")
            }
            let next = try readImage(image, pixelSize: nil, redaction: redaction, minConfidence: minConfidence, budget: budget)
            if next.status != .empty { return next }
            blank.retried = blank.retried || next.retried
            blank.screenshotLike = blank.screenshotLike || next.screenshotLike
            blank.thin = blank.thin || next.thin
        }
        return blank
    }

    /// Reads decoded pixels. `pixelSize` is the size to bill tokens for; it defaults to the
    /// image's own size, and differs only for a file whose reader reports another size (an SVG).
    public static func readImage(_ image: CGImage, pixelSize: (width: Int, height: Int)? = nil,
                                 redaction: Redaction, minConfidence: Float) throws -> ImageRead {
        try readImage(image, pixelSize: pixelSize, redaction: redaction, minConfidence: minConfidence, budget: ReadBudget())
    }

    /// ``readImage(_:pixelSize:redaction:minConfidence:)`` under a budget the caller holds, so
    /// the frames of one file are one read.
    static func readImage(_ image: CGImage, pixelSize: (width: Int, height: Int)?,
                          redaction: Redaction, minConfidence: Float, budget: ReadBudget) throws -> ImageRead {
        // One read, one budget: the checked banded read and, on a banded image, the guard's
        // unbanded layout read below.
        // Each frame of a file gets its own, so an answer never outlives the pixels it is about.
        budget.ahead = ReadAhead(image: image, guarded: redaction.isRedacting, pool: VisionPool.shared)
        let checked = try OCR.recognizeLayoutChecked(image: image, minConfidence: minConfidence, banded: true, budget: budget)
        var rendered = checked.lines
        var mainEmitted: [RenderedLine]? = nil
        let bandedReadings = redactRowsReadings(rendered, alternates: checked.alternates, with: redaction)
        var (text, report) = bandedReadings.crossed
        // CHE-133 text path guard: a line the bands added can sit between two lines a cross-line
        // rule matched on main's unbanded page and break the match. So on a banded image, main's
        // page is read and redacted too, and main's output is emitted instead when the banded
        // output may show what main's hid (`bandsShow`). The guard compares both pages without
        // the CHE-864 crossing pass (`guardFlip`), and the page it picks is printed with it.
        if redaction.isRedacting, !Bands.plan(height: image.height).isEmpty {
            let main = try OCR.recognizeLayout(image: image, minConfidence: minConfidence, banded: false, budget: budget)
            let printed = printedPage(main: main, alternates: checked.alternates, banded: rendered, readings: bandedReadings,
                                      redaction: redaction)
            (text, report) = (printed.text, printed.report)
            if printed.isMain {
                rendered = main
                mainEmitted = main
            }
        }
        let size = pixelSize ?? (image.width, image.height)
        // Redaction is done, in main's order. Only now are the lines put in display order.
        let page = shownPage(redactLines(rendered, matching: text, with: redaction), text: text, redaction: redaction)
        return ImageRead(text: page.text, report: report, lines: page.lines,
                         width: size.width, height: size.height,
                         imageTokens: Tokens.image(width: size.width, height: size.height),
                         textTokens: Tokens.text(page.text), redacted: redaction.isRedacting,
                         retried: checked.retried, screenshotLike: checked.screenshotLike,
                         // CHE-227: `thin` describes the page emitted, so main's page is measured
                         // against the same probe when the guard picks it.
                         thin: checked.thin(emitting: mainEmitted))
    }

    /// The page shown to the model (CHE-933, CHE-934, CHE-935): the redacted lines put in display
    /// order (`Layout.shown`) and the text rebuilt from them. Redaction has already run on main's
    /// order, so this only moves lines that are already redacted. When the lines do not rebuild
    /// `text` exactly (a withheld page, or a rule that rewrote a fence line), main's page is
    /// returned unchanged, so nothing is shown that `text` did not already show.
    ///
    /// The reorder can make two lines adjacent that were not adjacent in main's order, so a rule
    /// that spans a line break (a custom `API key:\n(\S+)`) could match there and not in main's
    /// order. The shown text is redacted once more, and when that changes anything main's page is
    /// returned instead (PR #384 bot review). That includes a placeholder the rules match again
    /// even with no new adjacency (golden case 65's cookie does): such a page keeps main's order.
    /// That fails safe and costs only the display order.
    static func shownPage(_ lines: [RenderedLine], text: String, redaction: Redaction) -> (text: String, lines: [RenderedLine]) {
        guard Layout.text(lines) == text else { return (text, lines) }
        let shown = Layout.shown(lines)
        let shownText = Layout.text(shown)
        guard redact(shownText, with: redaction).text == shownText else { return (text, lines) }
        return (shownText, shown)
    }

    /// True when main's page must be emitted; in doubt it is. The string checks below first, then
    /// the spatial one (Neon N1-2): placeholder counts alone can be met by unrelated band-only
    /// secrets that redact to the same text, so every line main's redaction altered must lie
    /// under banded lines, each overlapping it by at least half the smaller box, that the banded
    /// redaction altered too. A main line with no such banded line, an overlapping banded line
    /// left as read, or either page's lines failing to rebuild its redacted text (`redactLines`
    /// would withhold them, so no line can be matched) emits main's page. So does a row whose
    /// banded lines were altered but did not hide the same spans (`spansShow`, CHE-227): fewer
    /// tokens of a name than main wrote there, or a span main hid still standing as read. Main's redaction
    /// altering nothing never does: main's page then hides nothing.
    /// The CHE-133 guard's decision: main's redacted page when it must be emitted in place of the
    /// banded one, else nil. The alternates share main's pixel space, so main's page gets the same
    /// extra hiding: a flip never drops what the alternates pass hid (PR #294 bot review).
    ///
    /// CHE-864: the decision is taken on both pages without the crossing pass, so
    /// `bandedRedacted` is the banded page's `plain` reading (`redactRowsReadings`) and main's
    /// page is compared the same way; it is the decision from before CHE-864. The page returned
    /// is main's with the crossing pass and the passes after it (CHE-865, CHE-872/882), then read
    /// beside the banded page (`RowRedaction.beside`); all of these only add tokens to it. Deciding on the crossing
    /// output instead could flip to main's page on a value only that pass hid, and print a row
    /// main's page shows bare that the banded page hid.
    static func guardFlip(main: [RenderedLine], alternates: [OCRLine], banded: [RenderedLine], bandedRedacted: String,
                          redaction: Redaction) -> (text: String, report: RedactionReport)? {
        let mainRedacted = redactRowsReadings(main, alternates: alternates, with: redaction)
        guard bandsShow(main: main, mainRedacted: mainRedacted.plain.text, banded: banded, bandedRedacted: bandedRedacted,
                        redaction: redaction) else { return nil }
        guard case .redact(let redactor) = redaction else { return mainRedacted.crossed }
        // What the banded page hides is hidden on main's page too.
        return RowRedaction.beside(mainRedacted.crossed, main, other: banded, otherText: bandedRedacted, with: redactor)
    }

    /// The page of a banded image that is printed: main's when the guard picks it, else the banded one. Either
    /// way it is read once more beside the other page (`RowRedaction.beside`), which only adds tokens to it.
    static func printedPage(main: [RenderedLine], alternates: [OCRLine], banded: [RenderedLine],
                            readings: (plain: RowRedaction.Reading, crossed: RowRedaction.Reading),
                            redaction: Redaction) -> (text: String, report: RedactionReport, isMain: Bool) {
        if let flip = guardFlip(main: main, alternates: alternates, banded: banded, bandedRedacted: readings.plain.text,
                                redaction: redaction) { return (flip.text, flip.report, true) }
        guard case .redact(let redactor) = redaction else { return (readings.crossed.text, readings.crossed.report, false) }
        let page = RowRedaction.beside(readings.crossed, banded, other: main, otherText: redactor.redact(Layout.text(main)).text,
                                       with: redactor)
        return (page.text, page.report, false)
    }

    static func bandsShow(main: [RenderedLine], mainRedacted: String, banded: [RenderedLine], bandedRedacted: String,
                          redaction: Redaction) -> Bool {
        let mainRaw = Layout.text(main)
        if bandsShow(mainRaw: mainRaw, mainRedacted: mainRedacted, bandedRedacted: bandedRedacted) { return true }
        guard mainRaw != mainRedacted else { return false }
        let mainOut = redactLines(main, matching: mainRedacted, with: redaction)
        let bandedOut = redactLines(banded, matching: bandedRedacted, with: redaction)
        guard Layout.text(mainOut) == mainRedacted, Layout.text(bandedOut) == bandedRedacted else { return true }
        let names = placeholderNames(redaction)
        let bandedTexts = bandedOut.map(\.text)
        var supply = bandedTexts.map { tokenCounts($0, names: names) }
        for (line, out) in zip(main, mainOut) where line.text != out.text {
            let over = banded.indices.filter { overlapsHalf(banded[$0].bbox, line.bbox) }
            if over.isEmpty || over.contains(where: { banded[$0].text == bandedOut[$0].text }) { return true }
            // CHE-227: altered is not enough; the banded lines must hide what main hid on this row.
            if spansShow(mainRaw: line.text, mainOut: out.text, bandedOuts: bandedTexts, over: over,
                         supply: &supply, names: names) { return true }
        }
        return false
    }

    // MARK: - CHE-227: the same spans hidden

    /// The names a redaction writes as `[NAME]`: every rule of its redactor. Empty for `.raw`.
    static func placeholderNames(_ redaction: Redaction) -> Set<String> {
        if case .redact(let r) = redaction { return Set(r.rules.map(\.name)) }
        return []
    }

    /// A redacted line cut into the literal text it kept and the `[NAME]` tokens it wrote, left to
    /// right. At each place the longest token whose name is in `names` wins; anything else is
    /// literal, so a raw `[X]` that names no rule stays literal.
    static func pieces(_ line: String, names: Set<String>) -> [(literal: String, token: String?)] {
        var out: [(literal: String, token: String?)] = []
        var literal = "", i = line.startIndex
        while i < line.endIndex {
            if line[i] == "[", let close = line[i...].firstIndex(of: "]"),
               names.contains(String(line[line.index(after: i)..<close])) {
                out.append((literal, String(line[line.index(after: i)..<close])))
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

    /// How many `[NAME]` tokens of each name a redacted line holds.
    static func tokenCounts(_ line: String, names: Set<String>) -> [String: Int] {
        var n: [String: Int] = [:]
        for p in pieces(line, names: names) { if let t = p.token { n[t, default: 0] += 1 } }
        return n
    }

    /// The raw text each token of `redacted` stands for: the raw line between the literal pieces
    /// the redacted line kept, each found at its first place after the one before. nil when the
    /// kept pieces cannot be laid over `raw` in order, end to end; the caller then trusts no span.
    /// Two tokens side by side give one span (the text under both); an empty span is dropped.
    static func hiddenSpans(raw: String, redacted: String, names: Set<String>) -> [String]? {
        var spans: [String] = []
        var cursor = raw.startIndex
        var afterToken = false
        for p in pieces(redacted, names: names) {
            if !p.literal.isEmpty {
                if afterToken {
                    guard let r = raw.range(of: p.literal, range: cursor..<raw.endIndex) else { return nil }
                    spans.append(String(raw[cursor..<r.lowerBound]))
                    cursor = r.upperBound
                } else {
                    guard raw[cursor...].hasPrefix(p.literal) else { return nil }
                    cursor = raw.index(cursor, offsetBy: p.literal.count)
                }
                afterToken = false
            }
            if p.token != nil { afterToken = true }
        }
        if afterToken { spans.append(String(raw[cursor...])); cursor = raw.endIndex }
        guard cursor == raw.endIndex else { return nil }
        return spans.filter { !$0.isEmpty }
    }

    /// Whitespace runs collapsed to one space and the ends trimmed (see the string checks).
    static func squeeze(_ line: String) -> String { line.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    /// The line with every whitespace character removed.
    static func unspaced(_ s: some StringProtocol) -> String { String(s.filter { !$0.isWhitespace }) }

    /// The window, in characters, slid over each kept word and compared against the hidden spans.
    /// Shorter words ("id", "of") sit inside too many values by chance; a leaked tail that short
    /// carries little of a secret. A window, not the whole word, so punctuation stuck to a leaked
    /// tail ("secret99,") cannot hide it.
    static let shortestKeptWord = 4

    /// Every `shortestKeptWord`-long run of characters in `word`, or none when it is shorter.
    static func windows(_ word: some StringProtocol) -> [String] {
        let c = Array(word)
        guard c.count >= shortestKeptWord else { return [] }
        return (0...(c.count - shortestKeptWord)).map { String(c[$0..<($0 + shortestKeptWord)]) }
    }

    /// True when the banded lines over one of main's altered rows may show what main hid there:
    /// they hold fewer `[NAME]` tokens of some name than main's redacted row (a span main hid
    /// that they left, a misread one included), a raw span main hid stands in one of them as
    /// read with all whitespace removed, or any `shortestKeptWord` characters in a row of a word
    /// the banded line kept are part of a span main hid: the banded read split a value and a rule
    /// fired on one piece only. `supply` is each banded line's tokens not yet spent on an
    /// earlier row, so one banded line over two rows cannot pay for both. `over` indexes `bandedOuts`.
    static func spansShow(mainRaw: String, mainOut: String, bandedOuts: [String], over: [Int],
                          supply: inout [[String: Int]], names: Set<String>) -> Bool {
        var need = tokenCounts(mainOut, names: names)
        for i in over {
            for (name, n) in need where n > 0 {
                let take = min(n, supply[i][name] ?? 0)
                need[name] = n - take
                supply[i][name, default: 0] -= take
            }
        }
        if need.values.contains(where: { $0 > 0 }) { return true }
        guard let hidden = hiddenSpans(raw: mainRaw, redacted: mainOut, names: names) else { return true }
        let spans = hidden.map(unspaced).filter { !$0.isEmpty }
        let shown = over.map { unspaced(bandedOuts[$0]) }
        if spans.contains(where: { s in shown.contains { $0.contains(s) } }) { return true }
        let kept = over.flatMap { i in
            pieces(bandedOuts[i], names: names).flatMap { $0.literal.split(whereSeparator: \.isWhitespace) }
        }
        return kept.contains { w in windows(w).contains { piece in spans.contains { $0.contains(piece) } } }
    }

    /// One row against banded lines that all overlap it, nothing spent yet.
    static func spansShow(mainRaw: String, mainOut: String, bandedOuts: [String], names: Set<String>) -> Bool {
        var supply = bandedOuts.map { tokenCounts($0, names: names) }
        return spansShow(mainRaw: mainRaw, mainOut: mainOut, bandedOuts: bandedOuts, over: Array(bandedOuts.indices),
                         supply: &supply, names: names)
    }

    /// Two boxes whose intersection is at least half the smaller one's area (`Bands.overlapsHalf`).
    static func overlapsHalf(_ a: CGRect, _ b: CGRect) -> Bool {
        let i = a.intersection(b)
        guard !i.isNull, i.width > 0, i.height > 0 else { return false }
        return i.width * i.height >= 0.5 * min(a.width * a.height, b.width * b.height)
    }

    /// The string checks: a line main's redaction altered appears as a line of the banded
    /// redacted text, or a line main's redaction wrote appears in it fewer times than it stands
    /// in main's whole redacted page (second review S1: the pages are separate reads, so the
    /// banded page can spell an altered line one glyph differently and dodge the first check; a
    /// page that redacted what main redacted carries the same written lines. Neon N1-2: counted
    /// over the whole page, not only the lines main changed, so a line that already read like a
    /// placeholder on main's page cannot stand in for one main wrote). Lines are compared with whitespace
    /// runs collapsed and the ends trimmed: inside a monospace run the
    /// render indents each line from the run's own left edge and cell width, and the bands can
    /// add a line that moves both, so the same row can carry a different indent on each page.
    /// Altered lines are found index by index when main's raw and redacted pages have the same
    /// line count. Otherwise (a rule that ate a newline) they are the raw lines that occur more
    /// often in the raw page than in the redacted one, counted as a multiset, so a line altered in
    /// one place and left as it was in another still counts; the written lines are the surplus the
    /// other way. Lines split on the Character "\n", as `redactLines` does.
    static func bandsShow(mainRaw: String, mainRedacted: String, bandedRedacted: String) -> Bool {
        func split(_ s: String) -> [String] { s.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) }
        let raw = split(mainRaw), red = split(mainRedacted)
        let altered: Set<String>
        var written: [String: Int] = [:]   // each line main's redaction wrote, squeezed, and how often
        if raw.count == red.count {
            let pairs = zip(raw, red).filter { $0 != $1 }
            altered = Set(pairs.map(\.0))
            for (_, line) in pairs { written[squeeze(line), default: 0] += 1 }
        } else {
            var left: [String: Int] = [:]
            for line in raw { left[line, default: 0] += 1 }
            for line in red { left[line, default: 0] -= 1 }
            altered = Set(left.filter { $0.value > 0 }.map(\.key))
            for (line, n) in left where n < 0 { written[squeeze(line), default: 0] += -n }
        }
        guard !altered.isEmpty || !written.isEmpty else { return false }
        var onPage: [String: Int] = [:]
        for line in red { onPage[squeeze(line), default: 0] += 1 }
        for line in written.keys { written[line] = onPage[line] ?? 0 }
        let shown = Set(altered.map(squeeze))
        let banded = split(bandedRedacted).map(squeeze)
        if banded.contains(where: { shown.contains($0) }) { return true }
        // Every written line must appear in the banded page at least as often as main's page holds it.
        for line in banded where written[line] != nil { written[line]! -= 1 }
        return written.values.contains { $0 > 0 }
    }

    // MARK: - PDFs

    public struct PDFRead {
        /// The document as PDFSource read it, with each page's lines taken from ``text``; a page
        /// whose lines cannot be placed in ``text`` has every line withheld, and when the pages
        /// as read do not lay out line for line, every page is (`redactPages`).
        public var document: PDFDocumentResult
        /// All pages' text, with page markers, redacted.
        public var text: String
        public var report: RedactionReport
        /// What sending these pages to Claude as a PDF would have cost, each page's image plus its
        /// extracted text (``Tokens/pdfPage(width:height:text:)``): an estimate, not a measurement.
        public var imageTokens: Int
        public var textTokens: Int
        /// False only for a `.raw` read: then `text` and every page's lines are exactly as read.
        public var redacted: Bool
    }

    /// Reads a PDF (text lane or scan lane per page), redacts, counts. PDFSource errors pass
    /// through unchanged. Every page is OCR'd with the checked read, cold-start retry included,
    /// and carries its `ocrStatus`, `retried` and `thin` in ``PDFRead/document`` (CHE-41); the
    /// CLI's PDF payload does not print them.
    public static func readPDF(url: URL, pages: ClosedRange<Int>?, minConfidence: Float, forceOCR: Bool,
                               redaction: Redaction) throws -> PDFRead {
        let read = try PDFSource.pages(of: url, range: pages, minConfidence: minConfidence, forceOCR: forceOCR)
        let (text, report) = redactRows(document: read, with: redaction)
        let it = read.pages.reduce(0) { $0 + $1.costTokens }
        let doc = redactPages(read, matching: text, with: redaction)
        return PDFRead(document: doc, text: text, report: report, imageTokens: it, textTokens: Tokens.text(text),
                       redacted: redaction.isRedacting)
    }

    // MARK: - image cost without a read

    /// What a file would have cost to send as it is, with no OCR: the ledger mode it counts under
    /// ("pdf" or "image") and the image tokens a real read of it would bill.
    public struct ImageCost: Equatable {
        public var mode: String
        public var imageTokens: Int
        public init(mode: String, imageTokens: Int) { self.mode = mode; self.imageTokens = imageTokens }
    }

    /// Why ``imageCost(ofPath:pages:)`` gave no cost.
    public enum ImageCostError: Error, Equatable, CustomStringConvertible {
        /// A text name (a .md), or a name typed as neither text, PDF nor image (no type, a
        /// .docx) whose size the image decoder cannot read.
        case notImageOrPDF
        /// An image-typed name whose size the decoder cannot read.
        case unreadableImage
        /// Missing, or not a regular file (a folder, a FIFO, a socket).
        case notAFile
        /// The PDF read's own refusal (locked, no pages, range outside it, a page with no usable size).
        case pdf(String)
        public var description: String {
            switch self {
            case .notImageOrPDF: return "not an image or PDF"
            case .unreadableImage: return "cannot read image size"
            case .notAFile: return "no such file, or not a regular file"
            case .pdf(let message): return message
            }
        }
    }

    /// The image tokens a read of `path` would bill, with nothing rendered or OCR'd, for
    /// `cheapshot --text --cost-of`: text already pulled out of a file some faster way (pdftotext)
    /// is redacted by `--text`, and this says what the file itself would have cost.
    ///
    /// - A PDF (by name, as ``kind(ofPath:)`` types it) is "pdf": ``PDFSource/costTokens(of:range:)``,
    ///   each chosen page's image plus its text layer, the sum
    ///   ``readPDF(url:pages:minConfidence:forceOCR:redaction:)`` bills. `pages` nil means every page.
    /// - An image is "image": ``Tokens/image(width:height:)`` of its upright pixel size, read from
    ///   the file's metadata (``ImageLoader/pixelSize(path:)``), the size
    ///   ``readImage(path:redaction:minConfidence:)`` bills. Any other name (no type, a .docx) is
    ///   offered to the same size read, as the file lane offers it to the image decoder, and is
    ///   ``ImageCostError/notImageOrPDF`` when that read finds no size.
    /// - A text name is ``ImageCostError/notImageOrPDF``. `pages` on a non-PDF
    ///   is the caller's to refuse (the CLI makes it a usage error, as for a file read).
    ///
    /// The path must be a regular file (after links): a FIFO named here is refused before anything
    /// opens it. The decoders then open the path again by name, so a file swapped for a FIFO
    /// between the check and the open is not covered (it needs a local writer racing the run).
    /// The formula lives in ``Tokens`` only.
    public static func imageCost(ofPath path: String, pages: ClosedRange<Int>?) throws -> ImageCost {
        var info = stat()
        guard stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw ImageCostError.notAFile }
        switch kind(ofPath: path) {
        case .pdf:
            do { return ImageCost(mode: "pdf", imageTokens: try PDFSource.costTokens(of: URL(fileURLWithPath: path), range: pages)) }
            catch { throw ImageCostError.pdf("\(error)") }
        case .image:
            guard let size = ImageLoader.pixelSize(path: path) else { throw ImageCostError.unreadableImage }
            return ImageCost(mode: "image", imageTokens: Tokens.image(width: size.width, height: size.height))
        case nil:
            guard let size = ImageLoader.pixelSize(path: path) else { throw ImageCostError.notImageOrPDF }
            return ImageCost(mode: "image", imageTokens: Tokens.image(width: size.width, height: size.height))
        case .text:
            throw ImageCostError.notImageOrPDF
        }
    }

    // MARK: - one entry point: which reader

    /// What a path holds, from its content type. This is the CLI's rule in one place: a `.pdf`
    /// name is a PDF, an image type is an image, a text type is text (the CLI's --text lane), and
    /// anything else is unknown.
    ///
    /// The type comes from the name, not from sniffing the bytes, which is what the CLI has always
    /// done (its file lane chose PDFs by `.pdf`). A file with no extension, or one whose extension
    /// the system does not know, is nil here; ``read(path:redaction:minConfidence:pages:forceOCR:)``
    /// still offers it to the image decoder, as the CLI did, and calls it unknown only when that
    /// fails. A text name whose bytes are not UTF-8 is offered to the decoder the same way. A name that says image stays an image read even when the bytes are not one: that
    /// read then fails with ``ReadError/unreadableImage`` instead of falling through to text,
    /// which is how a junk.png has always failed.
    public enum InputKind: Equatable {
        case image, pdf, text
    }

    /// A symlink is typed by what it points at, through any chain of links (CHE-253): the link's
    /// own name says nothing about the file, so `shot.png -> notes.txt` is text. Only a path that
    /// is itself a link is resolved: any other path, existing or not, goes by its own name, so a
    /// dot path (`docs.md/.`) never borrows the name of the folder it points into. A dangling
    /// link cannot be resolved and also goes by its own name; the read then fails as not found.
    public static func kind(ofPath path: String) -> InputKind? {
        let ext = (typedName(ofPath: path) as NSString).pathExtension.lowercased()
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else { return nil }
        if type.conforms(to: .pdf) { return .pdf }
        if type.conforms(to: .image) { return .image }
        if type.conforms(to: .text) { return .text }
        return nil
    }

    /// The name a path is typed by: the end of its link chain when the path is itself a link,
    /// otherwise the path as given (see ``kind(ofPath:)``). A dangling link resolves to itself.
    static func typedName(ofPath path: String) -> String {
        // attributesOfItem does not follow a final link, so this asks about the path itself.
        if (try? FileManager.default.attributesOfItem(atPath: path))?[.type] as? FileAttributeType == .typeSymbolicLink {
            return URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        }
        return path
    }

    /// The markup a text-typed name holds, by its content type: RTF, or HTML and the XML family
    /// (XHTML, storyboards, RSS and the rest that conform to public.xml). Nil for every other
    /// name, which reads as plain text (CHE-254). A link is decoded when any name in its chain
    /// says markup: the final target's format first, then each link from the one named outward
    /// (CHE-463). `notes.txt -> page.html` takes the target's, which the link's name used to skip,
    /// printing an escaped secret; `a.txt -> b.html -> c.txt` takes the middle link's; and
    /// `page.html -> blobs/3f9a1c` keeps the decode its own name gave. Decoding plain text by
    /// mistake only adds a view to redact, so any name in the chain is enough. In the file lane
    /// the path is still typed by its target (``kind(ofPath:)``), so a link whose target is not
    /// typed as text (an extensionless blob, a `.bak`) goes to the image decoder and fails as
    /// ``ReadError/unknownType``; this decode reaches it only through `--text <file>`.
    public static func markupFormat(ofPath path: String) -> MarkupDecode.Format? {
        let target = typedName(ofPath: path)
        if let format = markupFormat(ofName: target) { return format }
        for name in linkChain(ofPath: path) where name != target {
            if let format = markupFormat(ofName: name) { return format }
        }
        return nil
    }

    /// The path and every link it passes through, in order, ending before the first name that is
    /// not a link (or a dangling one). Relative destinations resolve against their link's folder.
    /// Capped at 40 hops, above the kernel's own link limit, so a loop ends.
    static func linkChain(ofPath path: String) -> [String] {
        var chain = [path]
        var current = path
        for _ in 0..<40 {
            guard (try? FileManager.default.attributesOfItem(atPath: current))?[.type] as? FileAttributeType == .typeSymbolicLink,
                  let dest = try? FileManager.default.destinationOfSymbolicLink(atPath: current) else { break }
            current = dest.hasPrefix("/") ? dest
                : ((current as NSString).deletingLastPathComponent as NSString).appendingPathComponent(dest)
            chain.append(current)
        }
        return chain
    }

    /// The markup format one name's extension gives, with no link resolution.
    private static func markupFormat(ofName name: String) -> MarkupDecode.Format? {
        let ext = (name as NSString).pathExtension.lowercased()
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else { return nil }
        if type.conforms(to: .rtf) { return .rtf }
        if type.conforms(to: .html) || type.conforms(to: .xml) { return .markup }
        return nil
    }

    /// What ``read(path:redaction:minConfidence:pages:forceOCR:)`` read.
    public enum ReadResult {
        case image(ImageRead)
        case pdf(PDFRead)
        case text(TextRead)
    }

    /// The one entry point: reads `path` with the reader its content type calls for, so a caller
    /// cannot pick the wrong one and the apps cannot drift from the CLI. A name with no known type
    /// that the image decoder cannot open either throws ``ReadError/unknownType``; it is never read
    /// as text just because nothing else fit.
    ///
    /// `pages` and `forceOCR` apply to a PDF and are ignored for the other kinds, the way the CLI
    /// refuses `--pages` on anything else before it gets here.
    ///
    /// `textFiles: false` takes the text reader out (the CLI's `--no-text-files`, which the MCP
    /// server always passes): a text name then goes to the image decoder like a name with no
    /// type, as every read did before CS-13, so a model's tool call cannot read source or config.
    public static func read(path: String, redaction: Redaction, minConfidence: Float,
                            pages: ClosedRange<Int>? = nil, forceOCR: Bool = false,
                            textFiles: Bool = true) throws -> ReadResult {
        var kind = kind(ofPath: path)
        if kind == .text && !textFiles { kind = nil }
        switch kind {
        case .image:
            return .image(try readImage(path: path, redaction: redaction, minConfidence: minConfidence, laterFrames: true))
        case .pdf:
            return .pdf(try readPDF(url: URL(fileURLWithPath: path), pages: pages,
                                    minConfidence: minConfidence, forceOCR: forceOCR, redaction: redaction))
        case .text:
            // An image saved under a text name (shot.txt) has always read by its bytes in the CLI,
            // so bytes that are neither NUL-free UTF-8 nor BOM-marked UTF-16 go to the image decoder before
            // the read gives up. Both readers redact; the text error stands when the decoder
            // cannot open them either.
            do { return .text(try readTextFile(path: path, redaction: redaction)) }
            catch ReadError.unreadableText {
                do { return .image(try readImage(path: path, redaction: redaction, minConfidence: minConfidence, laterFrames: true)) }
                catch ReadError.unreadableImage { throw ReadError.unreadableText }
            }
        case nil:
            // The CLI has always handed a name that is not a PDF to the image decoder, which goes
            // by the bytes, so an image saved with no extension (or one the system has no type
            // for) still reads. Anything the decoder cannot open is unknown: it is never read as
            // text just because nothing else fit.
            do { return .image(try readImage(path: path, redaction: redaction, minConfidence: minConfidence, laterFrames: true)) }
            catch ReadError.unreadableImage { throw ReadError.unknownType }
        }
    }

    /// The largest text file the file lane reads: 50 MB (CHE-252, Ryan's pick). Far above any
    /// paste-sized text; it bounds memory and redaction time.
    public static let textFileLimit = 50 * 1024 * 1024

    /// Redacts a text file, or throws ``ReadError/unreadableText`` when it is not text and
    /// ``ReadError/textTooLarge(bytes:)`` when it is over ``textFileLimit``. UTF-8 is the
    /// default; a file that opens with a UTF-16 byte order mark (FF FE little-endian, FE FF
    /// big-endian, as Windows tools write) is decoded as UTF-16 (CHE-255). UTF-16 with no mark is
    /// not guessed at: unmarked bytes holding any NUL are refused, since unmarked UTF-16 reads as
    /// UTF-8 with NULs between its letters, which no rule matches (CHE-480). The CLI's --text lane decodes a file the same way, through
    /// ``decodeText(_:)``, and has no size cap.
    public static func readTextFile(path: String, redaction: Redaction) throws -> TextRead {
        // Open first and judge that descriptor: a stat-then-open by path let a path swapped to a
        // FIFO between the two block forever in open (CHE-355). O_NONBLOCK returns at once, fstat
        // refuses the FIFO or socket, and the bytes read come from the descriptor that was checked.
        guard let fd = try openNonBlocking(path: path) else { throw ReadError.unreadableText }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        defer { try? handle.close() }
        // A file the size check already sees as too big is refused without a read (CHE-252). The
        // size comes from the same descriptor, so it is the link target's and no second stat can
        // disagree with what is read.
        var info = stat()
        if fstat(fd, &info) == 0, info.st_size > off_t(textFileLimit) {
            throw ReadError.textTooLarge(bytes: Int(info.st_size))
        }
        // The read itself is bounded too, so a file that grows after the check or a link to a
        // device (sizes the check sees as small or 0) still stops one byte past the cap.
        guard let data = try? handle.read(upToCount: textFileLimit + 1) ?? Data() else { throw ReadError.unreadableText }
        if data.count > textFileLimit { throw ReadError.textTooLarge(bytes: nil) }
        guard let raw = decodeText(data) else { throw ReadError.unreadableText }
        return readText(raw, redaction: redaction, markup: markupFormat(ofPath: path))
    }

    // MARK: - file descriptors

    /// Opens `path` read-only without waiting for a writer, then judges the descriptor it opened.
    /// O_NONBLOCK returns at once for a FIFO, and fstat refuses a FIFO or socket before a byte is
    /// read, so a path swapped between a stat and an open can no longer block in open (CHE-355).
    /// Nil when the path cannot be opened at all; the caller turns that into its own error. A
    /// character device is allowed (the CLI reads /dev/zero through a .txt link) and the caller's
    /// bounded read stops it.
    private static func openNonBlocking(path: String) throws -> Int32? {
        // A FIFO or socket the path already names is refused before any open, as before CHE-355:
        // opening a FIFO, even non-blocking, completes a writer waiting in open, and closing it
        // straight away leaves that writer with no reader (EPIPE or SIGPIPE on its first write).
        // stat(2) follows links and never blocks; the fstat below still covers a later swap.
        var pre = stat()
        if stat(path, &pre) == 0, [S_IFIFO, S_IFSOCK].contains(pre.st_mode & S_IFMT) { throw ReadError.notAFile }
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else {
            // A socket refuses the open (EOPNOTSUPP on macOS, ENXIO on Linux), so the errno is
            // not trusted and the path is looked at. The open already returned, so this second
            // look cannot hang.
            var info = stat()
            if stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFSOCK { throw ReadError.notAFile }
            return nil
        }
        var info = stat()
        guard fstat(fd, &info) == 0 else { close(fd); return nil }
        let kind = info.st_mode & S_IFMT
        guard kind != S_IFIFO && kind != S_IFSOCK else { close(fd); throw ReadError.notAFile }
        // O_NONBLOCK changes nothing for a regular file; clearing it lets a device read at its own
        // pace under the bounded read that follows.
        let flags = fcntl(fd, F_GETFL, 0)
        if flags >= 0 { _ = fcntl(fd, F_SETFL, flags & ~O_NONBLOCK) }
        return fd
    }

    /// Owns a duplicate of a checked descriptor for as long as ImageIO holds the data provider
    /// that reads it, since a decoded image may read its bytes lazily after the caller is done.
    private final class DescriptorBox {
        let fd: Int32
        init(_ fd: Int32) { self.fd = fd }
        deinit { close(fd) }
    }

    /// An ImageIO source over a descriptor already checked as a regular file. It reads only the
    /// bytes the decoder asks for, at their offsets, the way a source made from the path does, and
    /// never past `size` (fstat's), so a huge non-image costs a header read, not a copy of the
    /// file, and a file that grows while it is read still ends. Internal so tests can compare its
    /// decode with ``ImageLoader/load(path:)``.
    static func imageSource(fd: Int32, size: off_t) -> CGImageSource? {
        let copy = fcntl(fd, F_DUPFD_CLOEXEC, 0)   // close-on-exec, like the descriptor it copies
        guard copy >= 0 else { return nil }
        let info = Unmanaged.passRetained(DescriptorBox(copy)).toOpaque()
        var callbacks = CGDataProviderDirectCallbacks(
            version: 0, getBytePointer: nil, releaseBytePointer: nil,
            getBytesAtPosition: { info, buffer, position, count in
                guard let info else { return 0 }
                let fd = Unmanaged<DescriptorBox>.fromOpaque(info).takeUnretainedValue().fd
                var done = 0
                while done < count {
                    let n = pread(fd, buffer + done, count - done, position + off_t(done))
                    if n < 0, errno == EINTR { continue }
                    if n <= 0 { break }
                    done += n
                }
                return done
            },
            releaseInfo: { info in
                if let info { Unmanaged<DescriptorBox>.fromOpaque(info).release() }
            })
        guard let provider = CGDataProvider(directInfo: info, size: size, callbacks: &callbacks) else {
            Unmanaged<DescriptorBox>.fromOpaque(info).release()   // no provider owns it: close the copy here
            return nil
        }
        return CGImageSourceCreateWithDataProvider(provider, nil)
    }

    /// Decode marked UTF-16 or unmarked UTF-8. Both must be well-formed and free of NUL scalars.
    public static func decodeText(_ data: Data) -> String? {
        // A UTF-32LE mark (FF FE 00 00) opens with the UTF-16LE one; read as UTF-16 it would be
        // NUL-interleaved text that redaction patterns cannot match, so it is refused.
        if data.starts(with: [0xff, 0xfe, 0x00, 0x00]) { return nil }
        let marks: [([UInt8], Bool)] = [([0xff, 0xfe], true), ([0xfe, 0xff], false)]
        for (mark, littleEndian) in marks where data.starts(with: mark) {
            let body = Array(data.dropFirst(mark.count))
            // An odd tail is not UTF-16; fall through to UTF-8, which rejects a leading FF or FE.
            guard body.count % 2 == 0 else { break }
            let units = stride(from: 0, to: body.count, by: 2).map { i -> UInt16 in
                littleEndian ? UInt16(body[i]) | UInt16(body[i + 1]) << 8
                             : UInt16(body[i]) << 8 | UInt16(body[i + 1])
            }
            // Decode by hand so a lone surrogate fails on every platform instead of turning
            // into U+FFFD, which some Foundation builds do.
            var scalars = String.UnicodeScalarView()
            var parser = Unicode.UTF16.ForwardParser()
            var iterator = units.makeIterator()
            while true {
                switch parser.parseScalar(from: &iterator) {
                case .valid(let encoded):
                    let scalar = Unicode.UTF16.decode(encoded)
                    guard scalar.value != 0 else { return nil }
                    scalars.append(scalar)
                case .emptyInput: return String(scalars)
                case .error: return nil
                }
            }
        }
        guard !data.contains(0) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    // MARK: - totals and the ledger

    /// One kind of input's running totals. PDFs and images are counted apart because they mean
    /// different things in the ledger: an image line is a measured saving, a PDF line is an
    /// estimate of what sending the pages as a PDF would have cost.
    public struct Totals: Equatable {
        public var inputs = 0, imageTokens = 0, textTokens = 0, redactions = 0
        public init(inputs: Int = 0, imageTokens: Int = 0, textTokens: Int = 0, redactions: Int = 0) {
            self.inputs = inputs; self.imageTokens = imageTokens; self.textTokens = textTokens; self.redactions = redactions
        }
        public mutating func add(imageTokens it: Int, textTokens tt: Int, redactions r: Int) {
            inputs += 1; imageTokens += it; textTokens += tt; redactions += r
        }
    }

    /// The ledger lines for a run: one per kind present, "pdf" before "image", so a PDF run never
    /// reports itself as measured image savings. Empty when nothing was read.
    public static func ledgerEntries(pdfs: Totals, images: Totals, redacted: Bool) -> [LedgerEntry] {
        [("pdf", pdfs), ("image", images)].filter { $0.1.inputs > 0 }.map { mode, t in
            ledgerEntry(LedgerEntry(mode: mode, inputs: t.inputs, imageTokens: t.imageTokens,
                                    textTokens: t.textTokens, redactions: t.redactions), redacted: redacted)
        }
    }

    /// `entry` marked raw when redaction was off, so a raw run is visible in the ledger.
    public static func ledgerEntry(_ entry: LedgerEntry, redacted: Bool) -> LedgerEntry {
        var entry = entry
        if !redacted { entry.raw = true }
        return entry
    }

    /// Tokens not spent by reading text instead of the image, floored at zero, and that as a
    /// truncated percent of the image cost. Zero image tokens is zero saved, not a division.
    public static func savings(imageTokens: Int, textTokens: Int) -> (saved: Int, pct: Int) {
        let saved = max(0, imageTokens - textTokens)
        let pct = imageTokens > 0 ? Int(Double(saved) / Double(imageTokens) * 100) : 0
        return (saved, pct)
    }
}
