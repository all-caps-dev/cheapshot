// Swift. `cheapshot mask`: a copy of a screenshot with opaque black boxes over every line whose
// text a redaction rule changed, and over every line Vision was unsure of (NOV-95).
//
// Why: the Read hook keeps raw pixels away from the model because the pixels would show the very
// secret the text redaction hid. A masked copy keeps the layout (what is where, colours, icons)
// and paints over the risky lines, so an agent can look at it without a person approving raw access.
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Why a box was painted.
public enum MaskReason: String, Equatable {
    case redacted       // a redaction rule changed this line's text
    case lowConfidence  // Vision's confidence was under the floor, so the text check cannot be trusted
}

public struct MaskBox: Equatable {
    /// Pixels, top-left origin, before padding. Same space as the `bbox` in `cheapshot --json`.
    public var rect: CGRect
    public var reason: MaskReason
    public init(rect: CGRect, reason: MaskReason) { self.rect = rect; self.reason = reason }
}

public struct MaskResult {
    public var image: CGImage
    public var boxes: [MaskBox]
    /// The redaction counts of the original image, as `cheapshot --json` would report them.
    public var report: RedactionReport
    /// How many OCR rounds it took until a re-read of the masked copy found nothing new to cover.
    public var rounds: Int
}

public enum Masker {
    public struct Failure: Error, CustomStringConvertible {
        /// Why `mask` gave up, so a caller can pick an exit code without matching message text.
        public enum Kind: Equatable {
            /// OCR could not prove the copy safe: the blank-screenshot gate (`blankRefusal`), a
            /// blank first read or re-read (`blankFirstReadRefusal`, `blankRereadRefusal`), a thin
            /// read (`thinRefusal`, CHE-133), a degraded Vision (`degradedRefusal`, CHE-837, with
            /// `visionDegraded` set), a check page that did not answer (`checkTimeoutRefusal`, with
            /// `checkTimedOut` set), or risky text still showing after `maxRounds`. Often a
            /// cold start, so a retry may work.
            case unconfirmed
            /// Anything else: a canvas, render, encode or decode failure. A retry will not help.
            case error
        }
        public let message: String
        public let kind: Kind
        /// CHE-837: true for `degradedRefusal`, Vision misreading the built-in check page, so a
        /// caller can name it without matching message text. `mask` sets it with `.unconfirmed`.
        public let visionDegraded: Bool
        /// CHE-837: true for `checkTimeoutRefusal`, a check page request that ran out of time or
        /// was refused by `VisionGate`, so a caller can name it apart from a degraded Vision.
        public let checkTimedOut: Bool
        public init(message: String, kind: Kind = .error, visionDegraded: Bool = false, checkTimedOut: Bool = false) {
            self.message = message; self.kind = kind; self.visionDegraded = visionDegraded; self.checkTimedOut = checkTimedOut
        }
        public var description: String { message }
    }

    /// Give up after this many rounds of "mask, re-read the masked copy, mask what it still finds".
    public static let maxRounds = 3

    /// The pixels of `path`, upright, as PNG bytes with no metadata: what `cheapshot allow`
    /// hands an agent in place of the original file (NOV-117). Drawn into a fresh 8-bit sRGB
    /// canvas (`paint` with no boxes), so even a camera's own colour profile does not come along.
    /// Only the first frame is kept; `frames` says how many the file had (an animated GIF, a
    /// multi-page TIFF) so the caller can say so.
    /// The file decodes through `ImageLoader.decodeFile`, the read path's decode (CHE-65).
    public static func strippedPNG(path: String) throws -> (data: Data, width: Int, height: Int, frames: Int) {
        guard let decoded = ImageLoader.decodeFile(path: path) else { throw Failure(message: "cannot read image \(path)") }
        let image = try paint(decoded.image, boxes: [])
        return (try pngData(image), image.width, image.height, decoded.frames)
    }

    /// `image` as the PNG `pngData` writes, with nothing painted and no metadata: what `#pixels` and
    /// `--clipboard-out` give while `cheapshot redaction off` is on (RedactionSwitch).
    public static func unmaskedPNG(_ image: CGImage) throws -> Data {
        try pngData(paint(image, boxes: []))
    }

    /// The OCR `mask` runs, as one value so a test can hand `mask` lines of its own and pin what
    /// it passes on (MaskFenceLayoutTests), with no Vision call. `checked` is the read path's
    /// checked read at the floor; `layout` and `plain` are read at confidence 0. `floor` is the
    /// text output's read at the floor with no cold-start retry: `mask` uses it on a re-read
    /// round only, and only when that round would otherwise end with a line under the floor
    /// inside paint (CHE-152). Not `checked`, whose retry would run twice on a fully painted
    /// page. Required, with no default, so a new source cannot drop the CHE-152 check by leaving it
    /// out (PR #78 review); a test that wants main's loop passes `{ _, _ in [] }` on purpose. An
    /// empty floor read ends the round as main does: right for a fully painted page, and accepted
    /// for a thin read, which is unlikely here because Vision is already warm from the passes.
    ///
    /// CHE-133: `layout` and `plain` are main's unbanded passes, unchanged. `bandedLayout` and
    /// `bandedPlain` are the same passes banded; `passes` adds them only for an image taller than
    /// one band, so mask reads a superset of main's passes. `bandedPlain` returns the whole
    /// `OCRResult`, so the readings `Bands.merge` set aside reach mask too. `checked` and `floor`
    /// are banded (the public readers' default). `mainFloor` is main's unbanded page at the floor,
    /// read only on an image taller than one band: there `checked` and `floor` are banded pages, so
    /// `mask`'s first phase, main's own loop, starts from this page and reads it as its floor read,
    /// and the second phase reads it in each floor round too (second review S2). It has no
    /// cold-start retry: Vision is warm by then, after the checked read. No defaults, so a
    /// scripted source states all seven.
    struct OCRSource {
        var checked: (CGImage, Float) throws -> OCR.CheckedLayout
        var layout: (CGImage) throws -> [RenderedLine]
        var plain: (CGImage, Bool) throws -> [OCRLine]
        var bandedLayout: (CGImage) throws -> [RenderedLine]
        var bandedPlain: (CGImage, Bool) throws -> OCRResult
        var floor: (CGImage, Float) throws -> [RenderedLine]
        var mainFloor: (CGImage, Float) throws -> [RenderedLine]
        /// CHE-837: whether Vision itself is reading whole pages: nil when it is, else why not
        /// (`VisionCanary`). Scripted sources keep the default, a healthy Vision.
        var health: () -> VisionCanary.Problem? = { nil }
        static let vision = OCRSource(
            checked: { try OCR.recognizeLayoutChecked(image: $0, minConfidence: $1) },
            layout: { try OCR.recognizeLayout(image: $0, minConfidence: 0, banded: false) },
            plain: { try OCR.recognize(image: $0, minConfidence: 0, languageCorrection: $1, banded: false).lines },
            bandedLayout: { try OCR.recognizeLayout(image: $0, minConfidence: 0) },
            bandedPlain: { try OCR.recognize(image: $0, minConfidence: 0, languageCorrection: $1) },
            floor: { try OCR.recognizeLayout(image: $0, minConfidence: $1) },
            mainFloor: { try OCR.recognizeLayout(image: $0, minConfidence: $1, banded: false) },
            health: { VisionCanary.problem() })
    }

    /// Test switches for the pure half: the span attribution, and whether the backstop runs.
    /// Production always uses `.standard`; a fuzz turns the backstop off to check the line-up
    /// on its own against the real text output (MaskFenceLayoutTests).
    struct FlagOptions {
        var attribute: ([String], String) -> Set<Int> = spanLines
        var backstop = true
        static let standard = FlagOptions()
    }

    /// Every line any of three OCR passes finds risky. Each pass sees the text differently: the
    /// layout pass (what the hook shows), plain recognition with language correction, and without
    /// it (correction can turn a token into words a rule no longer matches). Taking all three
    /// catches more secrets than any one. The confidence floor is applied here, not in Vision,
    /// so the lines under it come back with their boxes and get painted. `textOutput`, when
    /// given, is the text output's own read of the same image (`mask` passes the checked read).
    public static func findBoxes(in image: CGImage, redactor: Redactor, minConfidence: Float,
                                 textOutput: [RenderedLine] = []) throws -> [MaskBox] {
        try findBoxes(in: image, redactor: redactor, minConfidence: minConfidence, textOutput: textOutput, ocr: .vision)
    }

    static func findBoxes(in image: CGImage, redactor: Redactor, minConfidence: Float,
                          textOutput: [RenderedLine], ocr: OCRSource) throws -> [MaskBox] {
        let sets = try passes(image, ocr: ocr)
        return union(sets, textOutput: textOutput, redactor: redactor, minConfidence: minConfidence)
    }

    /// `findBoxes`' boxes plus how much text the passes saw (CHE-67): `lineCount` is the most
    /// lines any one pass returned, so a caller can tell a re-read that saw the page from one
    /// that came back blank.
    public struct Scan: Equatable {
        public var boxes: [MaskBox]
        public var lineCount: Int
        public init(boxes: [MaskBox], lineCount: Int) { self.boxes = boxes; self.lineCount = lineCount }
    }

    /// The same passes and union as `findBoxes`, with the line count. With `floorRead` false,
    /// `boxes` equals what `findBoxes` returns for the same image and source.
    ///
    /// `floorRead` (Verify, CHE-67) adds the read `settle` makes before a round may end (CHE-152):
    /// when a pass holds a line under the floor, that line can reorder the page or break a run at
    /// confidence 0, so the image's text output page is read at the floor and the same passes are
    /// read again with it, plus main's unbanded page on an image taller than one band (as mask's
    /// second phase does). It only adds boxes.
    public static func scan(in image: CGImage, redactor: Redactor, minConfidence: Float, floorRead: Bool = false) throws -> Scan {
        try scan(in: image, redactor: redactor, minConfidence: minConfidence, ocr: .vision, floorRead: floorRead)
    }

    static func scan(in image: CGImage, redactor: Redactor, minConfidence: Float, ocr: OCRSource,
                     floorRead: Bool = false) throws -> Scan {
        let sets = try passes(image, ocr: ocr)
        let counts = sets.flatMap { [$0.layout.count] + $0.plain.map(\.count) }
        var boxes = union(sets, textOutput: [], redactor: redactor, minConfidence: minConfidence)
        if floorRead, sets.contains(where: { set in
            set.layout.contains(where: { $0.confidence < minConfidence })
                || set.plain.contains(where: { $0.contains { $0.confidence < minConfidence } }) }) {
            let read = union(sets, textOutput: try ocr.floor(image, minConfidence), redactor: redactor, minConfidence: minConfidence)
            let extra = Bands.plan(height: image.height).isEmpty ? []
                : renderedBoxes(try ocr.mainFloor(image, minConfidence), redactor: redactor, minConfidence: minConfidence)
            // Added to the plain union, never in place of it, so the floor read only adds boxes.
            boxes = dedupe(boxes + read + extra)
        }
        return Scan(boxes: boxes, lineCount: counts.max() ?? 0)
    }

    /// One set of confidence-0 passes: the layout pass, then plain recognition with and without
    /// language correction.
    struct PassSet {
        var layout: [RenderedLine]
        var plain: [[OCRLine]]
    }

    /// Which pass sets `passes` reads (CHE-133). `.main` is main's unbanded set alone, the one
    /// main's loop reads; `.banded` is the banded set alone, only on an image taller than one band;
    /// `.all` is both, main's first.
    enum PassKind { case main, banded, all }

    /// The pass sets `findBoxes` reads: main's unbanded set first, always, and the banded set too
    /// when the image is taller than one band (CHE-133). In the banded set each alternate reading
    /// is its own one-line plain page, so a secret only that reading spelled out is still flagged.
    /// `kind` narrows it to one set; `.banded` on an image with no bands reads nothing.
    static func passes(_ image: CGImage, ocr: OCRSource, kind: PassKind = .all) throws -> [PassSet] {
        var sets: [PassSet] = []
        if kind != .banded {
            let layout = try ocr.layout(image)
            var plain: [[OCRLine]] = []
            for correction in [true, false] { plain.append(try ocr.plain(image, correction)) }
            sets.append(PassSet(layout: layout, plain: plain))
        }
        guard kind != .main, !Bands.plan(height: image.height).isEmpty else { return sets }
        var banded = PassSet(layout: try ocr.bandedLayout(image), plain: [])
        for correction in [true, false] {
            let read = try ocr.bandedPlain(image, correction)
            banded.plain.append(read.lines)
            // CHE-817: each alternate read with the page lines beside it on its row (and on its own line).
            banded.plain += read.alternates.flatMap { RowRedaction.rowPages(of: $0, in: read.lines) }
        }
        return sets + [banded]
    }

    /// `boxes` over every pass set, the text output's lines read once (with main's set). One set
    /// is exactly main's `boxes` call; two are their union, deduped.
    static func union(_ sets: [PassSet], textOutput: [RenderedLine], redactor: Redactor, minConfidence: Float) -> [MaskBox] {
        let each = sets.enumerated().map { i, set in
            boxes(layout: set.layout, plain: set.plain, textOutput: i == 0 ? textOutput : [],
                  redactor: redactor, minConfidence: minConfidence)
        }
        return each.count == 1 ? each[0] : dedupe(each.flatMap { $0 })
    }

    /// The pure half of `findBoxes`, Vision taken out: the layout pass (already rendered) and
    /// the plain passes (unsorted, as Vision returns them), all read at confidence 0, and the
    /// text output's own lines (read at the floor, in its order), if any.
    ///
    /// A line under the floor changes more than which lines `flag` reads: it changes their
    /// order. The text output sorts its lines with the faint ones already dropped (`OCR.perform`,
    /// then `Layout.sorted`); these passes sort with them in, and a faint glyph in the gutter
    /// between two panes can merge the panes into one column (`Layout.columns`), so a hit read
    /// down one pane is read row by row here. So each pass that has a line under the floor is
    /// also read sorted without those lines, and the text output's own lines are read as they
    /// are. Every reading only adds boxes.
    ///
    /// CHE-148: a rendered pass (the layout pass, the text output's lines) is read with the ```
    /// fence lines `Layout.text` puts around a monospace run (`readRendered`), so the text
    /// output's reading is its page exactly, and a rule that consumes or names a fence line, or
    /// starts or ends with a newline at a fence edge, is painted as it is redacted.
    static func boxes(layout: [RenderedLine], plain: [[OCRLine]], textOutput: [RenderedLine] = [],
                      redactor: Redactor, minConfidence: Float, options: FlagOptions = .standard) -> [MaskBox] {
        func read(_ lines: [(text: String, bbox: CGRect, confidence: Float)]) -> [MaskBox] {
            flag(lines, redactor: redactor, minConfidence: minConfidence, options: options)
        }
        func readSorted(_ lines: [OCRLine]) -> [MaskBox] { read(Layout.sorted(lines).map { ($0.text, $0.bbox, $0.confidence) }) }
        func readRendered(_ lines: [RenderedLine]) -> [MaskBox] {
            renderedBoxes(lines, redactor: redactor, minConfidence: minConfidence, options: options)
        }
        var boxes = readRendered(layout)
        // The layout pass sorted again without its faint lines; its text keeps the indents its
        // render gave it (the text output's own render is read below).
        if layout.contains(where: { $0.confidence < minConfidence }) {
            boxes += readSorted(layout.filter { $0.confidence >= minConfidence }
                .map { OCRLine(text: $0.text, bbox: $0.bbox, confidence: $0.confidence) })
        }
        for pass in plain {
            boxes += readSorted(pass)
            // CHE-71: an unread box (`OCR.isUnread`) has no text but still takes part in
            // `Layout.sorted`'s row pitch and column split, so a pass that holds one is also read
            // sorted without it. At a floor above 0 the faint-line read below already drops it.
            if pass.contains(where: { $0.confidence < minConfidence }) {
                boxes += readSorted(pass.filter { $0.confidence >= minConfidence })
            } else if pass.contains(where: OCR.isUnread) {
                boxes += readSorted(OCR.readLines(pass))
            }
        }
        if !textOutput.isEmpty { boxes += readRendered(textOutput) }
        return dedupe(boxes)
    }

    /// A rendered pass read as `Layout.text` prints it: its lines and the ``` fence lines
    /// between them (`Layout.textParts`). Only the `textOutput` pass, handed the checked read's
    /// own lines, reads the text output's page exactly: those fences are the ones `Layout.text`
    /// puts on the page the text output redacts. The layout pass is rendered at confidence 0, so
    /// its fences come from a render that keeps the faint lines; a fenced run made only of lines
    /// under the floor leaves an empty ``` pair in `flag`'s `shown` reading (fence entries carry
    /// confidence 1, so they stay), which the text output's render (faint lines dropped before
    /// sorting) does not have. Keep the `textOutput` read: it is the only
    /// reading that matches the page whose redaction the counts describe.
    ///
    /// A re-read round in `mask` has no `textOutput` (CHE-152), and it does not need one while
    /// its passes hold no line under the floor: then the confidence-0 layout pass *is* the masked
    /// copy's text output page. A faint line that shows changes nothing either: it becomes a
    /// low-confidence box outside paint, so the round paints it and the next round reads
    /// without it. What is left is a line under the floor wholly inside paint: its box is already
    /// covered, so the round would end, while at confidence 0 it can still break a monospace run
    /// or join two panes. Only then does `mask` read the masked copy at the floor and hand that
    /// to `boxes` as `textOutput` before it lets the round end.
    ///
    /// A fence line has no box of its own: when a hit touches one, the boxed lines next to it,
    /// on both sides, are painted, and so is the nearest line at or above `minConfidence` on each
    /// side (fail closed: a hit wholly in a fence line still paints the lines it sits between).
    /// `flagged` hands back each hit's index in `parts`, mapped to its line here (CHE-150).
    static func renderedBoxes(_ lines: [RenderedLine], redactor: Redactor, minConfidence: Float,
                              options: FlagOptions = .standard) -> [MaskBox] {
        let parts = Layout.textParts(lines)
        guard parts.contains(where: { $0.line == nil }) else {
            return flag(lines.map { ($0.text, $0.bbox, $0.confidence) }, redactor: redactor,
                        minConfidence: minConfidence, options: options)
        }
        // Every part, fence lines included, in page order. A fence line carries confidence 1,
        // so it is never a low-confidence entry of its own.
        let probe = parts.map { p in (text: p.text, confidence: p.line.map { lines[$0].confidence } ?? Float(1)) }
        // The nearest boxed line on one side of part `k`, optionally only one at or above the
        // floor. Returns its index in `lines`.
        func nearestPart(_ k: Int, before: Bool, floorOnly: Bool) -> Int? {
            var j = before ? k - 1 : k + 1
            while j >= 0 && j < parts.count {
                if let i = parts[j].line, !floorOnly || lines[i].confidence >= minConfidence { return i }
                j += before ? -1 : 1
            }
            return nil
        }
        var out: [MaskBox] = []
        let rowBoxes = parts.map { p in p.line.map { lines[$0].bbox } }   // a fence line has no box: it ends a row
        for (k, reason) in flagged(probe, rowBoxes: rowBoxes, redactor: redactor, minConfidence: minConfidence,
                                   options: options) {
            if let i = parts[k].line {
                out.append(MaskBox(rect: lines[i].bbox, reason: reason))
                continue
            }
            // A fence line: the nearest boxed line before it and after it, whatever its
            // confidence, and also the nearest line at or above `minConfidence` on each side.
            // The layout pass reads at confidence 0, so the line against a fence there can be
            // faint, while the text output (faint lines dropped before sorting) puts the next
            // at-or-above-floor line against that fence. The first round's `textOutput` pass
            // paints that line exactly; a re-read round reads only this pass, so paint it here
            // too. Both are painted, so nothing is painted less than before.
            // This is a heuristic for the common case (same order, same monospace runs, faint
            // lines dropped), not an exact model of the text output's page: the text output
            // re-sorts and re-detects monospace runs without the faint lines, so a faint gutter
            // glyph that merges columns, or a faint line that decides whether a run is
            // monospace, can put a different line against a fence, or remove the fence, there.
            // `mask`'s loop closes that case, not this heuristic (CHE-152): a faint line that
            // shows is a box outside paint, so it is painted and the next round reads without
            // it; one wholly inside paint makes `mask` read the masked copy's own text output
            // before the round may end.
            for floorOnly in [false, true] {
                for before in [true, false] {
                    if let i = nearestPart(k, before: before, floorOnly: floorOnly) {
                        out.append(MaskBox(rect: lines[i].bbox, reason: .redacted))
                    }
                }
            }
        }
        return out
    }

    /// CHE-817: the box of every line the text output's own redaction changed. `redacted` is
    /// `Layout.text(lines)` as the text output redacted it (`Pipeline.redactRows`, or
    /// `Pipeline.guardFlip`'s page): the page pass, the row pass and, on a banded read, the
    /// alternates pass. `mask` paints these on top of its own readings, so it never has to
    /// re-derive which boxes the text output joined (Fable final review, findings 1 to 3): a line
    /// the text output changed is painted whole, wherever its hit came from.
    ///
    /// Lines are matched to `redacted` slot for slot over `Layout.textParts`, the slots
    /// `Pipeline.redactLines` fills the `--json` lines from; when a multi-line hit took a line
    /// break, `spanLines` lines them up as `flagged` does (CHE-139). A changed ``` fence line paints
    /// the boxed line on each side of it, as `renderedBoxes` does. Fail closed: when a line's text
    /// holds a line break (no slot can be trusted) or the match cannot account for the change
    /// (`unaccounted`, `flagged`'s backstop), every line with text on it is painted.
    static func outputBoxes(_ lines: [RenderedLine], redacted: String, redactor: Redactor) -> [MaskBox] {
        let parts = Layout.textParts(lines)
        let texts = parts.map(\.text)
        guard texts.joined(separator: "\n") != redacted else { return [] }
        let everyLine = lines.filter { !isBlank($0.text) }.map { MaskBox(rect: $0.bbox, reason: .redacted) }
        // A line holding "\n" would shift every slot after it. Scalars, not Characters: "\r\n" is
        // one Character, which `contains("\n")` would miss. A lone "\r" is safe: `spanLines` splits
        // with `components(separatedBy:)`, which keeps it inside its line.
        guard !texts.contains(where: { $0.unicodeScalars.contains("\n") }) else { return everyLine }
        let touched = spanLines(texts, redacted)
        if unaccounted(texts, marked: touched, redactor: redactor, redacted: redacted) { return everyLine }
        var out: [MaskBox] = []
        for k in touched.sorted() {
            if let i = parts[k].line {
                out.append(MaskBox(rect: lines[i].bbox, reason: .redacted))
                continue
            }
            // A fence line: the nearest boxed line before it and after it.
            if let j = parts[..<k].last(where: { $0.line != nil })?.line { out.append(MaskBox(rect: lines[j].bbox, reason: .redacted)) }
            if let j = parts[(k + 1)...].first(where: { $0.line != nil })?.line { out.append(MaskBox(rect: lines[j].bbox, reason: .redacted)) }
        }
        return out
    }

    /// CHE-817 (Astra review of #328): the boxes of the checked read's alternates that the text
    /// output's alternates pass may have used. `outputBoxes` paints page boxes only, and an
    /// alternate can be wider than the page box its hit was written into (the page read part of
    /// a value as noise; the alternate reads all of it), so the alternate's own box is painted
    /// too. Only when the text output changed something (`paint` is the `outputBoxes` result):
    /// - each alternate whose box meets a box in `paint` (the page box under it, or every line
    ///   when `outputBoxes` failed closed);
    /// - each alternate read with the page boxes on its row (`RowRedaction.rowPages`, as the
    ///   banded passes read their own alternates) whose reading flags it: a hit written only into
    ///   a box beside it.
    /// Paints more, never less. The alternates share the page's pixel space, so on a guard flip
    /// the same boxes hold for main's page.
    static func alternateBoxes(_ alternates: [OCRLine], lines: [RenderedLine], paint: [MaskBox],
                               redactor: Redactor, minConfidence: Float) -> [MaskBox] {
        guard !paint.isEmpty, !alternates.isEmpty else { return [] }
        let usable = alternates.filter { a in [a.bbox.minX, a.bbox.minY, a.bbox.width, a.bbox.height].allSatisfy(\.isFinite) }
        var out = usable.filter { a in paint.contains { $0.rect.intersects(a.bbox) } }
            .map { MaskBox(rect: $0.bbox, reason: .redacted) }
        let page = lines.filter { !isBlank($0.text) }.map {
            OCRLine(text: $0.text.trimmingCharacters(in: .whitespaces), bbox: $0.bbox, confidence: $0.confidence)
        }
        let pages = usable.flatMap { RowRedaction.rowPages(of: $0, in: page) }
        let flagged = boxes(layout: [], plain: pages, redactor: redactor, minConfidence: minConfidence)
        out += usable.filter { a in flagged.contains { $0.rect == a.bbox } }.map { MaskBox(rect: $0.bbox, reason: .redacted) }
        return out
    }

    /// The pure half of `findBoxes`: which lines to paint, given their text, box and confidence
    /// in reading order. A line is redacted when a rule changes it on its own, or as part of the
    /// whole page, or together with the next line (a rule whose pattern spans a newline), or as
    /// part of a match over three or more lines (CHE-139). Lines are also paired and lined up
    /// with blank OCR lines taken out (CHE-71), and with the lines under `minConfidence` taken
    /// out, as the text output reads the page (`OCR.perform` drops them before redaction), so a
    /// secret split by a blank or a faint line is still found. Fail closed: when a reading
    /// redacts but no line can be shown to hold the hit, every non-blank line is painted.
    static func flag(_ lines: [(text: String, bbox: CGRect, confidence: Float)], redactor: Redactor,
                     minConfidence: Float) -> [MaskBox] {
        flag(lines, redactor: redactor, minConfidence: minConfidence, options: .standard)
    }

    /// The body of `flag`, with the span attribution passed in: a test hands it one that misses
    /// a hit, to show the backstop still paints the page (MaskSpanTests).
    static func flag(_ lines: [(text: String, bbox: CGRect, confidence: Float)], redactor: Redactor,
                     minConfidence: Float, attribute: @escaping ([String], String) -> Set<Int>) -> [MaskBox] {
        flag(lines, redactor: redactor, minConfidence: minConfidence, options: FlagOptions(attribute: attribute))
    }

    /// `flag` with its test switches (`FlagOptions`): `flagged`, each entry given its own line's box.
    static func flag(_ lines: [(text: String, bbox: CGRect, confidence: Float)], redactor: Redactor,
                     minConfidence: Float, options: FlagOptions) -> [MaskBox] {
        flagged(lines.map { ($0.text, $0.confidence) }, rowBoxes: lines.map { Optional($0.bbox) }, redactor: redactor,
                minConfidence: minConfidence, options: options)
            .map { MaskBox(rect: lines[$0.index].bbox, reason: $0.reason) }
    }

    /// The body of `flag`: which lines to paint, as indexes into `lines` with the reason, at most
    /// one entry per line, indexes rising. No box goes in and none comes out, so a caller that
    /// reads lines `flag` cannot box (the ``` fence lines in `renderedBoxes`, a PDF text layer)
    /// gets each hit's line back as a number, never decoded from a rect (CHE-150).
    ///
    /// `rowBoxes` (CHE-817), one per line or empty: each line's box, nil for a line with none.
    /// With them, the boxes OCR read side by side on one row are also read together, keyed rules
    /// only (`RowRedaction.rowHits`), in every reading below, so a key and its value split into
    /// two boxes are both painted, as the text output hides them (CHE-816). Without them (a PDF
    /// text layer) nothing changes.
    static func flagged(_ lines: [(text: String, confidence: Float)], rowBoxes: [CGRect?] = [], redactor: Redactor,
                        minConfidence: Float, options: FlagOptions = .standard) -> [(index: Int, reason: MaskReason)] {
        let attribute = options.attribute
        let texts = lines.map(\.text)
        let single = texts.map { redactor.redact($0).text }
        var hit = zip(texts, single).map { $0 != $1 }
        // The whole page at once, when the redacted page still splits into the same lines.
        let page = texts.joined(separator: "\n")
        let redactedPage = redactor.redact(page).text
        let joined = redactedPage.components(separatedBy: "\n")
        if joined.count == texts.count {
            for i in texts.indices where joined[i] != texts[i] { hit[i] = true }
        }
        // Each pair of neighbours: if the pair redacts differently from its two halves, a rule
        // matched across the line break, so both lines hold part of the secret.
        if texts.count >= 2 {
            for i in 0..<(texts.count - 1) {
                let pair = redactor.redact(texts[i] + "\n" + texts[i + 1]).text
                if pair != single[i] + "\n" + single[i + 1] { hit[i] = true; hit[i + 1] = true }
            }
        }
        // A rule that reads past a code-fence line (the Redactor's fence-free reading, CS-05
        // gap 4): when OCR reads a fence line (```), the lines on either side of the fence run
        // are read together with it, so a hit across the fence is painted, not only counted.
        var i = 0
        while i < texts.count {
            guard Redactor.isCodeFenceLine(texts[i]) else { i += 1; continue }
            var end = i
            while end + 1 < texts.count, Redactor.isCodeFenceLine(texts[end + 1]) { end += 1 }
            if i > 0, end + 1 < texts.count {
                let window = (i - 1)...(end + 1)
                let together = redactor.redact(window.map { texts[$0] }.joined(separator: "\n")).text
                if together != window.map({ single[$0] }).joined(separator: "\n") {
                    for j in window { hit[j] = true }
                }
            }
            i = end + 1
        }
        // Readings with lines taken out, each lined up and paired like the real page (below).
        // `nonBlank` (CHE-71, CS-48): a two-line secret with a blank OCR line (empty or
        // whitespace only) between its halves: the pair check above never saw the halves
        // together. `shown` (PR #66 review): the lines the text output keeps, in this pass's
        // order. `OCR.perform` drops every observation under `minConfidence` before redaction,
        // blank or not, and keeps every one at or above it, blank or not; `findBoxes` reads at 0
        // so the lines under the floor come back here, between the lines the text output joins.
        // So a hit the text output finds across a faint line (`creds-begin`, `~~` at 0.2, the
        // hex) is found here too. The order and the text can still differ from the text
        // output's (a faint line can change how `Layout.sorted` groups columns, and the render
        // adds ``` lines): `boxes` covers the order by reading each pass sorted without its
        // faint lines and the text output's own lines, and the fence lines by reading each
        // rendered pass with them in (`renderedBoxes`, CHE-148). `shownNonBlank`: both taken
        // out, for a blank line the text output's pass may
        // not have (the reason `nonBlank` exists) next to a faint one. Each is an extra reading,
        // not a replacement: a rule can name a blank line (`a\n\nb`, `\n\s*\n`) or a faint
        // one, so the real page, every line in it, is read too. A reading the same as another
        // (no blank lines, nothing under the floor) is read once.
        let nonBlank = texts.indices.filter { !isBlank(texts[$0]) }
        let shown = texts.indices.filter { lines[$0].confidence >= minConfidence }
        let shownNonBlank = shown.filter { !isBlank(texts[$0]) }
        var readings: [[Int]] = [Array(texts.indices)]
        for r in [nonBlank, shown, shownNonBlank] where !readings.contains(r) { readings.append(r) }
        // A pair that only meets across lines a reading took out is checked here (the loop
        // above already checked every pair with nothing between), and a hit paints both halves
        // and the lines between. Each such pair once, whichever readings share it.
        var gapPairs = Set<[Int]>()
        for r in readings.dropFirst() {
            for (a, b) in zip(r, r.dropFirst()) where b - a > 1 && gapPairs.insert([a, b]).inserted {
                let pair = redactor.redact(texts[a] + "\n" + texts[b]).text
                if pair != single[a] + "\n" + single[b] { for j in a...b { hit[j] = true } }
            }
        }
        // CHE-817: the boxes on one row read together, in each reading (a faint or blank box
        // between a key and its value is taken out in `shown` and `nonBlank`). Only adds hits.
        if rowBoxes.count == texts.count {
            for r in readings {
                // The only lines here with no box are the ``` lines of a rendered pass (`renderedBoxes`).
                let row = RowRedaction.rowHits(r.map { single[$0] }, boxes: r.map { rowBoxes[$0] },
                                               fences: Set(r.indices.filter { rowBoxes[r[$0]] == nil }), with: redactor)
                for k in row { hit[r[k]] = true }
                // A line this reading took out (faint or blank) between two of its row hits, on
                // their row, is inside the hit: painted too, as `use.md` promises (Neon N1-2).
                for k in row where row.contains(k + 1) && r[k + 1] - r[k] > 1 {
                    for j in (r[k] + 1) ..< r[k + 1]
                    where RowRedaction.onRow(rowBoxes[j], rowBoxes[r[k]]) || RowRedaction.onRow(rowBoxes[j], rowBoxes[r[k + 1]]) {
                        hit[j] = true
                    }
                }
            }
        }
        // CHE-139: a match over three or more lines (a custom rule) collapses into one token, so
        // the page has fewer lines and the whole-page check above is skipped, and no pair holds
        // all of it. Line each redacted reading up against the lines it came from (`spanLines`)
        // and paint every line that did not come through unchanged. Two hits far apart paint
        // their own lines, not everything between them. Every reading is lined up: the real
        // page (a rule that names a blank or faint line, or a match another reading loses to
        // another rule across the gap, is found), the page the text output reads, and the
        // blank-free pages (a wrapped secret that only matches with the blank line taken out).
        struct Reading { let idx: [Int]; let texts: [String]; let redacted: String; let lost: Bool }
        var changed: [Reading] = []
        for r in readings {
            let rTexts = r.map { texts[$0] }
            let rPage = r.count == texts.count ? page : rTexts.joined(separator: "\n")
            let rRedacted = r.count == texts.count ? redactedPage : redactor.redact(rPage).text
            guard rRedacted != rPage else { continue }
            let touched = attribute(rTexts, rRedacted).filter { rTexts.indices.contains($0) }.sorted()
            for k in touched { hit[r[k]] = true }
            // Two touched lines in a row (in this reading): the lines taken out between them
            // are part of the same hit.
            for (x, y) in zip(touched, touched.dropFirst()) where y == x + 1 {
                for j in r[x]...r[y] { hit[j] = true }
            }
            changed.append(Reading(idx: r, texts: rTexts, redacted: rRedacted,
                                   lost: rRedacted.components(separatedBy: "\n").count != rTexts.count))
        }
        if !changed.isEmpty {
            // A line that holds a placeholder the redaction writes (`[SPAN]`) can line up with
            // that placeholder while its own text was part of the match. This can only happen
            // on a page that lost lines (one that kept its line count is compared one to one),
            // so only there is such a line painted, and only next to a line a hit painted: it
            // does not spread from one placeholder line to the next, so a screenshot of
            // redacted output keeps its clean lines. "Next to" is next to as non-blank lines,
            // and next to in each reading that lost lines (a faint line between the placeholder
            // line and the painted line is not in the text output's reading). One pass per
            // reading over one snapshot: linear in lines times readings.
            let lost = changed.filter(\.lost)
            if !lost.isEmpty {
                let names = redactor.rules.map { "[\($0.name)]" }
                let fired = names.filter { t in lost.contains { $0.redacted.contains(t) } }
                let byHit = hit
                func next(_ order: [Int], _ tokens: [String]) {
                    for (k, i) in order.enumerated() where !byHit[i] && tokens.contains(where: { texts[i].contains($0) }) {
                        if (k > 0 && byHit[order[k - 1]]) || (k + 1 < order.count && byHit[order[k + 1]]) { hit[i] = true }
                    }
                }
                next(nonBlank, fired)
                for c in lost { next(c.idx.filter { !isBlank(texts[$0]) }, names.filter { c.redacted.contains($0) }) }
            }
            // The backstop, on each reading that changed: if what is painted cannot account for
            // its redaction, paint every line with text on it, every confidence (a faint line is
            // painted anyway; it is painted as redacted here).
            if options.backstop, changed.contains(where: { c in
                unaccounted(c.texts, marked: Set(c.idx.indices.filter { hit[c.idx[$0]] }), redactor: redactor, redacted: c.redacted)
            }) {
                for j in nonBlank { hit[j] = true }
            }
        }
        var out: [(index: Int, reason: MaskReason)] = []
        for (i, l) in lines.enumerated() {
            if hit[i] { out.append((i, .redacted)) }
            // An unread box (CHE-71: no text, confidence 0) is painted at every floor, 0 included:
            // the re-read counts it as seen, so leaving it unpainted would refuse the image.
            else if l.confidence < minConfidence || (l.text.isEmpty && l.confidence == 0) { out.append((i, .lowConfidence)) }
        }
        return out
    }

    /// True for an OCR line with nothing on it but whitespace (or nothing at all). Vision can
    /// hand one back: `OCR.perform` keeps every observation with a top candidate.
    static func isBlank(_ text: String) -> Bool { text.allSatisfy(\.isWhitespace) }

    /// The lines of `original` (in order) that `redacted`, the page they make redacted, does not
    /// hold unchanged: the lines a hit touched (CHE-139).
    ///
    /// When the redacted page has as many lines as the original, line i is line i: no rule
    /// writes a newline (a token is `[NAME]`, or `[NAME]` per line for a hit across a fence), so
    /// a page that kept its line count lost no newline, and each line is compared with its
    /// twin. Otherwise a longest-common-subsequence match of whole lines: a line a rule left
    /// alone comes through whole and in order, so it lines up; a line any part of a hit covers
    /// does not. A line can match more than one way (`x` above a hit and `x` below it, with the
    /// redacted page holding one `x`), so the matching is done twice, once favouring the
    /// earliest lines and once the latest, and a line counts as unchanged only when both match
    /// it. Known limit: with byte-identical copies of a line around a hit (three or more, or two
    /// when a line of the hit reads like the rule's placeholder, which the head trim then skips), the
    /// copy painted can be a different one from the copy the hit took; what shows is then byte
    /// for byte what the text output shows, so nothing is revealed, but it may be the wrong
    /// copy of it. Lines are compared as UTF-8 bytes, so an NFC line never matches its NFD twin. When
    /// the stretch between the unchanged head and tail is too big to line up (`maxCells`),
    /// every line in it counts as touched, the safe direction.
    static func spanLines(_ original: [String], _ redacted: String) -> Set<Int> {
        let after = redacted.components(separatedBy: "\n")
        if after.count == original.count {
            return Set(original.indices.filter { !original[$0].utf8.elementsEqual(after[$0].utf8) })
        }
        // The unchanged head and tail need no table: before the first line a hit touches, the
        // redacted page is the page itself, line for line; the first touched line becomes a
        // line holding a `[NAME]` token, so it can only equal its original when the original
        // already reads like a placeholder (the placeholder-line rule in `flag` covers that).
        // The same holds from the end. Only the stretch between is lined up.
        let (a, b) = interned(original, after)
        var top = 0
        while top < min(a.count, b.count), a[top] == b[top] { top += 1 }
        var bottom = 0
        while bottom < min(a.count, b.count) - top, a[a.count - 1 - bottom] == b[b.count - 1 - bottom] { bottom += 1 }
        let midA = Array(a[top..<(a.count - bottom)]), midB = Array(b[top..<(b.count - bottom)])
        guard midA.count * midB.count <= maxCells else { return Set(top..<(a.count - bottom)) }
        let forward = matchedLines(midA, midB)
        let n = midA.count
        let backward = Set(matchedLines(midA.reversed(), midB.reversed()).map { n - 1 - $0 })
        let unchanged = forward.intersection(backward)
        return Set((0..<n).filter { !unchanged.contains($0) }.map { $0 + top })
    }

    /// Past this many cells (lines times redacted lines, between the unchanged head and tail)
    /// `spanLines` does not line the page up.
    /// An OCR'd screenshot has a few hundred lines at most; 2,000 by 2,000 is 16 MB of table.
    static let maxCells = 4_000_000

    /// Swift: each line as a small number, equal numbers for byte-equal lines (UTF-8), so the
    /// table below compares integers and never treats canonically equivalent strings as equal.
    static func interned(_ a: [String], _ b: [String]) -> ([Int32], [Int32]) {
        var ids: [[UInt8]: Int32] = [:]
        func id(_ s: String) -> Int32 {
            let key = Array(s.utf8)
            if let v = ids[key] { return v }
            let v = Int32(ids.count)
            ids[key] = v
            return v
        }
        return (a.map(id), b.map(id))
    }

    /// Swift: the indexes of `a` in one longest common subsequence of `a` and `b`, favouring the
    /// earliest elements of `a`. `table` holds, for each (i, j), the length of the longest common
    /// subsequence of a[i...] and b[j...], flat, row i at i * (m + 1).
    static func matchedLines(_ a: [Int32], _ b: [Int32]) -> Set<Int> {
        let n = a.count, m = b.count
        guard n > 0, m > 0 else { return [] }
        var table = [Int32](repeating: 0, count: (n + 1) * (m + 1))
        let w = m + 1
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                table[i * w + j] = a[i] == b[j] ? table[(i + 1) * w + j + 1] + 1
                    : max(table[(i + 1) * w + j], table[i * w + j + 1])
            }
        }
        var out = Set<Int>()
        var i = 0, j = 0
        while i < n, j < m {
            if a[i] == b[j] { out.insert(i); i += 1; j += 1 }
            else if table[i * w + j + 1] >= table[(i + 1) * w + j] { j += 1 }
            else { i += 1 }
        }
        return out
    }

    /// The backstop (fail closed, CHE-139), compared on texts, never on counts: equal per-rule
    /// counts can hide a hit only partly covered (PR #59 review). `lines` are the lines of a
    /// page that redacts to `redacted`, which differs from it; `marked` are the lines about to
    /// be painted. True, so paint every line with text, when
    /// 1. nothing is marked, so no line accounts for the change;
    /// 2. the lines left showing do not all come through the redaction unchanged and in order
    ///    (they are not a subsequence of the redacted page's lines, compared as UTF-8 bytes;
    ///    line for line when the line count is unchanged): some part of a hit would still
    ///    show, however the counts compare; or
    /// 3. the page with every marked line replaced by a sentinel still redacts differently from
    ///    itself: a rule still finds something in the lines left showing.
    /// With `spanLines`, 2 cannot fire (every line it leaves unmarked lined up) and 1 fires only
    /// when the redacted page holds every line plus more; both guard against a mapping that is
    /// wrong, and 3 against a showing line that only matches a redacted line by coincidence.
    static func unaccounted(_ lines: [String], marked: Set<Int>, redactor: Redactor, redacted: String) -> Bool {
        if marked.isEmpty { return true }
        let after = redacted.components(separatedBy: "\n")
        let showing = lines.indices.filter { !marked.contains($0) }
        if after.count == lines.count {
            if showing.contains(where: { !lines[$0].utf8.elementsEqual(after[$0].utf8) }) { return true }
        } else {
            // A subsequence test: taking the earliest equal line each time is exact.
            var j = 0
            for i in showing {
                while j < after.count, !after[j].utf8.elementsEqual(lines[i].utf8) { j += 1 }
                if j == after.count { return true }
                j += 1
            }
        }
        // Each marked line becomes one private-use scalar, not a blank line: a blank line the
        // real page never had would let a rule that tolerates whitespace (`a\s+b`, `\n\s*\n`)
        // match across it and paint the whole page for nothing. A rule that matches any
        // character (`.+`, `\S+`) also matches the sentinel and paints the page: over-painting,
        // the safe direction.
        let blanked = lines.indices.map { marked.contains($0) ? "\u{E000}" : lines[$0] }.joined(separator: "\n")
        return redactor.redact(blanked).text != blanked
    }

    /// Drops only a box that lies entirely inside another box, so three passes over the same line
    /// paint and count it once. A partly covered box is always kept: if the layout pass saw a
    /// token as x 100-1450 and the plain pass as x 100-1600, dropping the second would leave the
    /// last characters visible. Dropping a fully contained box is safe because the padding grows
    /// with height, so the padded inner box stays inside the padded outer one. A redacted box
    /// wins over a low-confidence one.
    static func dedupe(_ boxes: [MaskBox]) -> [MaskBox] {
        let ordered = boxes.filter { $0.reason == .redacted } + boxes.filter { $0.reason == .lowConfidence }
        var kept: [MaskBox] = []
        for b in ordered where !kept.contains(where: { covered(b.rect, by: $0.rect) }) { kept.append(b) }
        return kept
    }

    /// True when all of `r` lies inside `by` (half a pixel of slack for rounding). Anything less
    /// counts as not covered, so the part that sticks out still gets painted.
    static func covered(_ r: CGRect, by: CGRect) -> Bool {
        guard r.width > 0, r.height > 0 else { return true }
        return by.insetBy(dx: -0.5, dy: -0.5).contains(r)
    }

    /// True when the union of `painted` covers all of `r` (CHE-216), with `covered`'s half pixel of
    /// slack taken once, off `r`'s outer edge, never per painted rect: a 1 px gap between two
    /// rects is unpainted pixels, so it still counts as uncovered. Paint is the union of every painted rect, so a box that two
    /// overlapping or abutting rects cover together shows nothing, though neither holds it alone;
    /// `covered` alone took it for unpainted, so a correct blank re-read of such a line was refused
    /// and a fresh box there was painted again every round. A zero-size box is covered, as in
    /// `covered`; a non-finite box (`nonFinite`, CHE-353) never is. Works by cutting each painted
    /// rect out of `r` and checking that nothing with area is left. `dedupe` keeps the one-rect
    /// test: its padding argument holds for one outer box only.
    static func coveredByPaint(_ r: CGRect, painted: [CGRect]) -> Bool {
        if nonFinite(r) { return false }
        guard r.width > 0, r.height > 0 else { return true }
        let box = r.standardized
        // Per axis, the part paint must cover: the box inset by half a pixel when it is over 1 px
        // across ([min + 0.5, max - 0.5], `covered`'s slack), and the whole box when it is thinner,
        // as a box clipped to an image edge can be. Never anything outside the box: paint is
        // clipped to the image, so a span past an image edge could never be covered. The span is
        // the center plus or minus |extent - 1| / 2 (1e-6 at least, so it cannot vanish at exactly
        // 1 px or in rounding), clamped to the box. For a box under 1 px that asks for slightly more
        // paint than `covered` with one rect, never less.
        let halfW = max(abs(box.width - 1) / 2, 1e-6), halfH = max(abs(box.height - 1) / 2, 1e-6)
        let x0 = max(box.midX - halfW, box.minX), x1 = min(box.midX + halfW, box.maxX)
        let y0 = max(box.midY - halfH, box.minY), y1 = min(box.midY + halfH, box.maxY)
        var left = [CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)]
        for p in painted where !nonFinite(p) && !p.isNull {
            left = left.flatMap { minus($0, p) }
            if left.isEmpty { return true }
        }
        return false
    }

    /// The parts of `a` outside `b`: up to four rects (the bands above and below `b`, then the
    /// pieces left and right of it), none with zero area.
    static func minus(_ a: CGRect, _ b: CGRect) -> [CGRect] {
        let i = a.intersection(b)
        guard !i.isNull, i.width > 0, i.height > 0 else { return [a] }
        let parts = [
            CGRect(x: a.minX, y: a.minY, width: a.width, height: i.minY - a.minY),
            CGRect(x: a.minX, y: i.maxY, width: a.width, height: a.maxY - i.maxY),
            CGRect(x: a.minX, y: i.minY, width: i.minX - a.minX, height: i.height),
            CGRect(x: i.maxX, y: i.minY, width: a.maxX - i.maxX, height: i.height),
        ]
        return parts.filter { $0.width > 0 && $0.height > 0 }
    }

    /// The padding around a box: at least 4 px, and a fifth of the line height on taller text,
    /// since Vision's boxes hug the glyphs and descenders or antialiasing can poke out.
    public static func pad(for r: CGRect) -> CGFloat { max(4, (r.height * 0.2).rounded(.up)) }

    /// The padded rectangle actually painted, clipped to the image.
    public static func painted(_ r: CGRect, width: Int, height: Int) -> CGRect {
        let p = pad(for: r)
        return r.insetBy(dx: -p, dy: -p).integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
    }

    /// Draws `image` into a fresh 8-bit RGBA canvas of the same pixel size and fills each padded
    /// box with opaque black. Boxes are top-left origin; CoreGraphics is bottom-left, so y flips.
    public static func paint(_ image: CGImage, boxes: [MaskBox]) throws -> CGImage {
        let w = image.width, h = image.height
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw Failure(message: "cannot create a \(w)x\(h) canvas")
        }
        ctx.interpolationQuality = .none
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        for b in boxes {
            let r = painted(b.rect, width: w, height: h)
            guard !r.isEmpty else { continue }
            ctx.fill(CGRect(x: r.minX, y: CGFloat(h) - r.maxY, width: r.width, height: r.height))
        }
        guard let out = ctx.makeImage() else { throw Failure(message: "cannot render the masked image") }
        return out
    }

    /// The refusal `mask` throws when `refusesBlank` says no. True whether the warm passes saw no
    /// text at all or saw clean text that produced no box, and never names the allow command.
    static let blankRefusal = "OCR could not confirm a complete read of this image, even after a retry, so nothing was masked or written; a person can approve the original from a terminal"

    /// The refusal `mask` throws when the checked read is thin (`OCR.CheckedLayout.thin`): the
    /// fast probe found text the read did not cover, even after a retry. Checked after
    /// `refusesBlank`, so when both fire the blank refusal's text wins. Never names the allow
    /// command.
    static let thinRefusal = "OCR could not confirm it read all the text in this image, even after a retry, so nothing was masked or written; a person can approve the original from a terminal"

    /// CHE-837: the refusal `mask` throws when Vision misreads `VisionCanary`'s built-in check page
    /// (`problem` says how), after the blank and thin gates. Never names the allow command.
    static func degradedRefusal(_ problem: String) -> String {
        "Vision degraded on this Mac: a built-in check page did not read in full (\(problem)), so rows of this image "
            + "may be missing from the read and nothing was masked or written; free disk space or restart, then retry, "
            + "or a person can approve the original from a terminal"
    }

    /// CHE-837: the refusal `mask` throws when a request of the check page ran out of time or
    /// was refused by `VisionGate`. Never names the allow command.
    static func checkTimeoutRefusal(_ problem: String) -> String {
        "Vision did not answer a built-in check in time (\(problem)), so nothing was masked or written; "
            + "retry, or a person can approve the original from a terminal"
    }

    /// The CHE-24 gate, pure so it can be unit-tested without Vision (MaskGateTests).
    ///
    /// A screenshot-like image whose checked read was not `.ok`, after the retry, is a likely OCR
    /// failure, not a text-free image: masking on would paint nothing and allow a copy that is the
    /// original, so the model would get the raw pixels the mask was meant to keep from it. Fail
    /// closed instead: no copy, no allow entry. The same holds for any read that was `retried`
    /// (CHE-64): since CHE-34 a cold empty read is retried whatever the classifier says, so a
    /// retried read still not `.ok` is a likely cold-start failure on a photo too. A warm read of a
    /// non-screenshot-like image (a photo) is not retried and not gated: an empty read there is an
    /// answer, not a failure.
    ///
    /// Keyed on `screenshotLike` and "anything but .ok" rather than `retried && .empty`, so a future
    /// status or a change to when the retry runs still fails closed here. The checked lines are
    /// filtered at the floor, so faint text alone also reads as empty there; the confidence-0 passes
    /// in `findBoxes` still see it and paint it as low-confidence, so `boxes` is non-empty and this
    /// lets it through. It keys on boxes, not lines: if the checked read cold-failed and a warmer
    /// pass saw only clean lines above the floor, there is nothing to paint and the copy would be
    /// the original, so that still refuses.
    static func refusesBlank(screenshotLike: Bool, retried: Bool, status: OCR.Status, boxes: [MaskBox]) -> Bool {
        (screenshotLike || retried) && status != .ok && boxes.isEmpty
    }

    /// The refusal `mask` throws when a re-read of the masked copy comes back blank, or with under
    /// half of the unpainted lines, after its one re-run (CHE-64, CHE-209). Never names the allow
    /// command.
    static let blankRereadRefusal = "OCR read the masked copy as blank, even after a re-read, though an earlier read saw text outside the painted boxes, so nothing was written; a person can approve the original from a terminal"

    /// The refusal `mask` throws when its first confidence-0 read of the original comes back
    /// blank after its one re-run, though the checked read saw text (CHE-64). Never names the
    /// allow command.
    static let blankFirstReadRefusal = "OCR's full read of the image came back blank, even after a re-read, though the checked read saw text, so nothing was masked or written; a person can approve the original from a terminal"

    /// Where a confidence-0 read is checked (CHE-209): the first read of the original, before
    /// anything is painted, or a re-read of a masked copy in `settle`. Phase 1's re-reads of a
    /// banded image are checked as `.first` (all-empty rule only, CHE-924: `settle`'s `shareRule`).
    enum ReadSite { case first, reread }

    /// The share of a line two boxes must overlap to count as one line in `distinctLines`:
    /// intersection over union at or above this. Exact duplicates score 1, and a box a pixel or
    /// two off on a text line still scores well above it (a 120x16 line nudged by a pixel on each
    /// edge scores about 0.93). A word box inside its line, or a neighbouring line that shares
    /// only part of its height, scores far below it, so those stay separate lines.
    static let sameLineOverlap: CGFloat = 0.8

    /// `rects` with each line counted once (CHE-209). `seen` gathers boxes from every pass of
    /// every read, so one line shows up many times: once per layout and plain pass, again each
    /// round, often a pixel or two apart, and sometimes as word or fragment boxes inside its line
    /// box. Two boxes are the same line when their intersection over union is at least
    /// `sameLineOverlap`, or when they sit in one text row (`sameRow`) and the narrower one lies
    /// at least `sameLineOverlap` of its width inside the wider one (a word box inside its line,
    /// PR #121 review). Greedy, largest area first (ties in input order), so a line box is kept
    /// before the word boxes inside it and the count does not depend on the order of `seen`. A
    /// chain of boxes that each drift a little (A like B, B like C, A not like C) can keep both A
    /// and C; that only happens to boxes that are not near-identical, which are fairly counted as
    /// more than one line. Two word boxes side by side with no line box over them stay two.
    /// Zero-size and empty rects are dropped.
    static func distinctLines(_ rects: [CGRect]) -> [CGRect] {
        let sized = rects.enumerated().filter { $0.element.width > 0 && $0.element.height > 0 }
        let ordered = sized.sorted { a, b in
            let (x, y) = (a.element.width * a.element.height, b.element.width * b.element.height)
            return x != y ? x > y : a.offset < b.offset
        }.map(\.element)
        var kept: [CGRect] = []
        for r in ordered where !kept.contains(where: { sameLine(r, $0) }) {
            kept.append(r)
        }
        return kept
    }

    /// Whether two boxes are one line for `distinctLines`: near-identical, or one row with the
    /// narrower box inside the wider one.
    static func sameLine(_ a: CGRect, _ b: CGRect) -> Bool {
        if overlapShare(a, b) >= sameLineOverlap { return true }
        guard sameRow(a, b) else { return false }
        let i = a.intersection(b)
        return i.width >= sameLineOverlap * min(a.width, b.width)
    }

    /// Whether two boxes sit in one text row (CHE-209, PR #121 review): they overlap
    /// horizontally, and their shared height is more than half of each box's height. A
    /// neighbouring line that grazes this one by a few pixels of ascender or descender shares
    /// far less, and a tall box spanning several rows shares under half of its own height with
    /// any one of them, so neither counts. A word box inside its line, or the same line read a
    /// few pixels off, shares nearly all of it.
    static func sameRow(_ a: CGRect, _ b: CGRect) -> Bool {
        let i = a.intersection(b)
        guard !i.isNull, i.width > 0, i.height > 0 else { return false }
        return i.height * 2 > a.height && i.height * 2 > b.height
    }

    /// Whether read box `r` reads `line` for the re-read count (CHE-209, PR #121 second review):
    /// the two sit in one text row (`sameRow`), and more than half the narrower box's width lies
    /// inside the other. A box from the next column or table cell that touches the line by a
    /// pixel or two shares far less, so it does not bring the line back. A word box inside the
    /// line, the line read a few pixels off, or one box over the line and its neighbour all pass.
    static func readsLine(_ r: CGRect, _ line: CGRect) -> Bool {
        guard sameRow(r, line) else { return false }
        return r.intersection(line).width * 2 > min(r.width, line.width)
    }

    /// Intersection over union of two boxes, 0 when they share no area.
    static func overlapShare(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let i = a.intersection(b)
        guard !i.isNull, i.width > 0, i.height > 0 else { return 0 }
        let inter = i.width * i.height
        return inter / (a.width * a.height + b.width * b.height - inter)
    }

    /// `r` with only its overshoot past `bounds` (the image) cut off (CHE-220, CHE-351). `painted`
    /// clips its paint to the image, so a box Vision starts a few pixels outside the image must be
    /// clipped the same way before `covered` compares it with paint, or a fully painted line reads
    /// as unpainted. A box with no area inside `bounds` (wholly outside, or only touching the edge)
    /// is returned as it is, so it stays unpainted and fails closed: such a box can only come from
    /// a coordinate bug. A box with a NaN or infinite coordinate or size (`nonFinite`) is returned
    /// as it is too (CHE-353): intersected, a NaN x became a full-width strip. Infinite `bounds`
    /// returns `r` unchanged, bit for bit.
    static func clipped(_ r: CGRect, to bounds: CGRect) -> CGRect {
        guard !bounds.isInfinite, !nonFinite(r) else { return r }
        let c = r.intersection(bounds)
        return c.isNull || c.width <= 0 || c.height <= 0 ? r : c
    }

    /// A box with a NaN or infinite coordinate or size, other than the null rect (CHE-353), or
    /// `CGRect.infinite`, whose fields are finite sentinels (Neon N1-1): clipped, it became the
    /// whole image, which full-image paint covered. Its geometry means nothing: NaN compares
    /// false, so size and coverage tests pass it either way.
    static func nonFinite(_ r: CGRect) -> Bool {
        !isNullRect(r) && (r.isInfinite || ![r.origin.x, r.origin.y, r.size.width, r.size.height].allSatisfy(\.isFinite))
    }

    /// `CGRect.null` exactly: origin (+inf, +inf), size zero. Not `isNull` or `== .null`, which
    /// are true for any rect with a +infinity x or y (CHE-353).
    static func isNullRect(_ r: CGRect) -> Bool {
        r.origin.x == .infinity && r.origin.y == .infinity && r.size == .zero
    }

    /// CHE-64 and CHE-209: when a confidence-0 read proves nothing, so it must be re-run, then
    /// refused. A line an earlier read saw that the painted rects together do not cover (`coveredByPaint`, CHE-216) was not painted,
    /// so it still shows; a read that misses it is a failed or degraded Vision request, not a
    /// clean copy. Pure, so a test can pin it. A zero-size or empty seen rect is skipped, so it
    /// never trips this.
    ///
    /// At both sites (CHE-64): a read whose layout and plain passes are all empty proves nothing
    /// while any such unpainted line exists.
    ///
    /// At the re-read site only (CHE-209): the unpainted lines are counted once each
    /// (`distinctLines`), and a line is back when some box of the read, from any layout or plain
    /// pass, reads it (`readsLine`): a neighbour's box that only grazes it, from the row above or
    /// below or the next column, does not count (PR #121 reviews). The read proves nothing when fewer than half of the distinct
    /// unpainted lines are back: a speck read, or one of four lines. Exactly half is trusted,
    /// since real Vision drops a whole unpainted line on good images (a two-line Retina page
    /// read one of two). A read that keeps at least half and drops the rest still passes, so a
    /// secret on a dropped line can stay readable when the re-reads keep missing it.
    ///
    /// At the first read of the original only the all-empty rule applies, as before CHE-209:
    /// the checked read's lines and the confidence-0 passes see different boxes there, so a
    /// partial first read is common on good images. Both rules together fire wherever the
    /// all-empty rule alone fires, so the re-read site never trusts a read the old rule refused,
    /// counted on the same seen boxes (since CHE-220 those are clipped to the image, below).
    ///
    /// CHE-220: each seen rect is clipped to `bounds` (the image) first. Vision can return a box
    /// that starts a few pixels outside the image, while `painted` clips its paint to the image,
    /// so unclipped, a fully painted line read as unpainted and a correct blank re-read was
    /// refused (the 1440 px tall pages). The part outside the image has no pixels, so it cannot
    /// still show; inside the image the coverage test is unchanged. Only the overshoot is
    /// clipped: a seen rect with no area inside the image (wholly outside, or only touching the
    /// edge) is kept as it is, so it stays unpainted and a blank read still proves nothing. Such
    /// a box can only come from a coordinate bug (a band offset, a normalized or point-space
    /// box), and that has to fail closed.
    ///
    /// CHE-353: the same holds for a seen rect with a NaN or infinite coordinate or size. It is
    /// not clipped (a NaN x clipped to a full-width strip, which full-image paint covered) and
    /// not dropped as zero-size (NaN compares false): it always counts as unpainted. The null
    /// rect itself is empty and still never trips the rule; a box with a +infinity x or y and a
    /// real size, which CoreGraphics also calls null (`isNull`, and `== .null`), does.
    static func rereadProvesNothing(layout: [RenderedLine], plain: [[OCRLine]], seen: [CGRect], painted: [CGRect],
                                    site: ReadSite, bounds: CGRect = .infinite) -> Bool {
        // A non-finite rect fails closed with or without image bounds (Neon N1-4).
        let unpainted = seen.map { clipped($0, to: bounds) }
        .filter { r in
            nonFinite(r) || (!r.isNull && r.width > 0 && r.height > 0 && !coveredByPaint(r, painted: painted))
        }
        guard !unpainted.isEmpty else { return false }
        // CHE-71: a box Vision found and could not read (`OCR.isUnread`) is painted, but it is no
        // evidence that the pass read anything, so it counts neither against the all-empty rule
        // nor as a line read back. The layout passes never hold one (`recognizeLayout` lays out
        // `OCR.readLines` only).
        let plain = plain.map(OCR.readLines)
        if layout.isEmpty && plain.allSatisfy(\.isEmpty) { return true }
        guard site == .reread else { return false }
        // CHE-353: a non-finite rect is one line that never comes back; its NaN geometry is kept
        // out of `distinctLines` and `readsLine`, where it would merge with or match anything.
        let missed = unpainted.filter(nonFinite).count
        let lines = distinctLines(unpainted.filter { !nonFinite($0) })
        // A non-finite read box is not a line read back either (Neon N1-2): NaN geometry in
        // `readsLine` would match or miss anything.
        let read = (layout.map(\.bbox) + plain.flatMap { $0.map(\.bbox) }).filter { !nonFinite($0) }
        let back = lines.filter { line in read.contains { readsLine($0, line) } }.count
        return back * 2 < lines.count + missed
    }

    /// One round's confidence-0 passes on `image`: the first read of the original (nothing
    /// painted yet, `site` = `.first`, `refusal` = `blankFirstReadRefusal`) or a re-read of a
    /// masked copy (`site` = `.reread`). A read that proves nothing (`rereadProvesNothing`) is
    /// re-run once per `mask` call (`rerunLeft`, shared by every round, the first included); still
    /// proving nothing, or proving nothing again after the re-run is spent, throws `.unconfirmed`
    /// with `refusal`. The bound: at most one extra pass set per `mask` call. On the first read
    /// only an all-empty read is re-run; on a re-read, also one that brings back under half of
    /// the distinct unpainted lines (CHE-209), except phase 1's re-reads of a banded image, which
    /// `settle` checks at `.first` (CHE-924). `kind` picks the pass sets (`passes`); with more
    /// than one (`.all` on a banded image), the read proves nothing when every set together
    /// does, or when the banded set alone is empty (Neon N1-3): merge rule 1 makes the banded
    /// read a superset of main's, so a blank banded set beside a non-blank main set is a failed
    /// banded request, and main's set, which cannot see small text, must not vouch for it. The
    /// banded set alone is held to the all-empty rule only, not the CHE-209 share. Main's set
    /// alone reading blank is not checked: on some tall pages it legitimately does.
    ///
    /// CHE-726: the re-run decides only whether the round is confirmed. When it is trusted, the
    /// read it replaced comes back as `refused` beside it (otherwise `refused` is empty), each
    /// array one read's sets, main's first, so `sets[1]` keeps meaning the banded set. A refused
    /// partial re-read can hold a line the re-run misses; `settle` paints it. Lines only a
    /// refused read saw come in as `alsoSeen`: a read proves nothing when it does against `seen`
    /// alone (what the run would have seen without CHE-726) or against `seen + alsoSeen`, so
    /// those lines only ever add refusals (Fable final review: in the share check a line a later
    /// read brings back raises both counts, which alone could trust a read main refused). The
    /// `.first` callers in `mask` paint `refused` too (CHE-728): at that site only the all-empty
    /// rule refuses, so a refused first read holds nothing but unread boxes (CHE-71).
    ///
    /// CHE-924: each non-empty set in `heldTo` is further lines the read is held to on its own
    /// (phase 2 passes the `seen` each phase 1 re-read was not held to), so lines another set or a
    /// later read alone sees cannot make up for those lines not coming back.
    static func confirmedPasses(_ image: CGImage, ocr: OCRSource, kind: PassKind, site: ReadSite, seen: [CGRect],
                                alsoSeen: [CGRect] = [], heldTo: [[CGRect]] = [], painted: [CGRect], rerunLeft: inout Bool,
                                refusal: String) throws -> (sets: [PassSet], refused: [PassSet]) {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        func provesNothing(_ sets: [PassSet], seen: [CGRect]) -> Bool {
            rereadProvesNothing(layout: sets.flatMap(\.layout), plain: sets.flatMap(\.plain), seen: seen, painted: painted, site: site,
                                bounds: bounds)
                || (kind == .all && sets.count > 1
                    && rereadProvesNothing(layout: sets[1].layout, plain: sets[1].plain, seen: seen, painted: painted, site: .first,
                                           bounds: bounds))
        }
        func provesNothing(_ sets: [PassSet]) -> Bool {
            provesNothing(sets, seen: seen) || (!alsoSeen.isEmpty && provesNothing(sets, seen: seen + alsoSeen))
                || heldTo.contains { !$0.isEmpty && provesNothing(sets, seen: $0) }
        }
        let read = try passes(image, ocr: ocr, kind: kind)
        guard provesNothing(read) else { return (read, []) }
        guard rerunLeft else { throw Failure(message: refusal, kind: .unconfirmed) }
        rerunLeft = false
        let again = try passes(image, ocr: ocr, kind: kind)
        guard provesNothing(again) else { return (again, read) }
        throw Failure(message: refusal, kind: .unconfirmed)
    }

    /// `base` plus each of a refused read's boxes that no box of `base` covers (CHE-726, CHE-728),
    /// so a refused box never makes `dedupe` drop a box of the read the round trusted (Fable final
    /// review of #257). A non-finite box is never covered (CHE-353; Neon N1-1 on CHE-728):
    /// `covered`'s size guard passes NaN, so without the check it was dropped beside any box.
    static func withRefused(_ base: [MaskBox], _ refused: [MaskBox]) -> [MaskBox] {
        base + refused.filter { r in nonFinite(r.rect) || !base.contains { covered(r.rect, by: $0.rect) } }
    }

    /// Every box a pass set holds, for CHE-64's `seen`.
    static func bboxes(_ sets: [PassSet]) -> [CGRect] {
        sets.flatMap { $0.layout.map(\.bbox) + $0.plain.flatMap { $0.map(\.bbox) } }
    }

    /// Mask, then OCR the masked copy again: anything it still flags outside the painted area is
    /// added and painted too, up to `maxRounds`. If the last re-read still finds something new,
    /// this throws rather than hand back a copy that may still show a secret. A read that comes
    /// back all blank while unpainted text was seen (the first read included, against the checked
    /// read's lines), or a re-read that brings back under half of the distinct unpainted lines,
    /// is re-run once per call, then refused (CHE-64, CHE-209; on a banded image phase 1's
    /// re-reads are held to the all-empty rule only, CHE-924, below). When the re-run of a re-read is
    /// trusted, the round still paints what the refused read found (CHE-726), and so does the
    /// first read of the original and phase 2's first banded read (CHE-728). The blank gate is
    /// still held to the trusted read's boxes alone, so a refused read never opens it.
    ///
    /// CHE-133: on an image taller than one band this runs in two phases. Phase 1 is main's own
    /// loop: main's unbanded passes only, from main's unbanded page, with main's floor read, so it
    /// paints what main paints in main's order, except that its re-reads, main's thin read of a
    /// tall page, are not held to CHE-209's share (CHE-924, `settle`'s `shareRule`). Which boxes a
    /// re-read finds depends on what is already painted (a painted line can join its neighbours
    /// into a new hit), so the banded passes wait until main's loop has settled or thrown; a throw
    /// passes straight through.
    /// Phase 2 then reads the banded passes and the banded page of the original, adds what they
    /// flag on top of phase 1's boxes, and re-reads every pass set, main's page included, until a
    /// read finds nothing new, with its own `maxRounds`, each re-read held to the share rule.
    /// `rounds` is both phases' sum. An image
    /// with no bands runs phase 1 alone, which is main's loop exactly.
    public static func mask(_ image: CGImage, redactor: Redactor, minConfidence: Float) throws -> MaskResult {
        try mask(image, redactor: redactor, minConfidence: minConfidence, ocr: .vision)
    }

    static func mask(_ image: CGImage, redactor: Redactor, minConfidence: Float, ocr: OCRSource) throws -> MaskResult {
        // The same checked OCR the read path uses, cold-start retry included (CHE-24).
        let checked = try ocr.checked(image, minConfidence)
        let banded = !Bands.plan(height: image.height).isEmpty
        // Phase 1's text output page is main's: the checked read on an image with no bands (a
        // banded read there is the unbanded one), main's unbanded page at the floor on a taller
        // image, where `checked` is the banded page and its extra lines would change main's hits.
        let mainShown = banded ? try ocr.mainFloor(image, minConfidence) : checked.lines
        // The first read is checked too: when the page saw text and nothing is painted yet, a
        // blank pass set proves nothing (Neon N1-1). It shares the call's one re-run. The text
        // output's own lines are read too: same lines, same order, same indents and the same ```
        // fence lines as the text the read path redacts (a faint line in the warm passes can
        // reorder them).
        var rerunLeft = true
        let (firstSets, firstRefused) = try confirmedPasses(image, ocr: ocr, kind: .main, site: .first, seen: mainShown.map(\.bbox),
                                                            painted: [], rerunLeft: &rerunLeft, refusal: blankFirstReadRefusal)
        let trustedBoxes = union(firstSets, textOutput: mainShown, redactor: redactor, minConfidence: minConfidence)
        // The blank gate on both pages: the checked one, and main's (the same page with no bands).
        // It reads the trusted read's boxes only (CHE-728): a refused read's boxes only ever add
        // paint, never let through an image the gate refused.
        let mainStatus: OCR.Status = mainShown.isEmpty ? .empty : .ok
        if refusesBlank(screenshotLike: checked.screenshotLike, retried: checked.retried, status: checked.status, boxes: trustedBoxes)
            || refusesBlank(screenshotLike: checked.screenshotLike, retried: checked.retried, status: mainStatus, boxes: trustedBoxes) {
            throw Failure(message: blankRefusal, kind: .unconfirmed)
        }
        // CHE-728: a refused first read's boxes are painted too, as `settle` paints a refused
        // re-read's (CHE-726). Only the all-empty rule refuses here, so they are unread boxes
        // (CHE-71) the trusted re-run missed.
        let firstBoxes = withRefused(trustedBoxes, union(firstRefused, textOutput: [], redactor: redactor, minConfidence: minConfidence))
        // CHE-133 (plan 2R): a read that leaves too much of the fast probe's text unread is
        // refused whatever the boxes: the unread rows were never flagged, so they would show.
        if checked.thin { throw Failure(message: thinRefusal, kind: .unconfirmed) }
        // CHE-837: a degraded Vision can drop rows from every read of this image, the probe
        // included, with no error. Read a page whose rows are known; any row unread refuses.
        // After the gates above, so Vision is warm and their texts keep precedence.
        if let problem = ocr.health() {
            // A check that ran out of time says Vision is slow or stuck, not that it misreads: it
            // still refuses, with the timeout's text and no degraded flag (bot review of #361).
            if problem.timedOut { throw Failure(message: checkTimeoutRefusal(problem.detail), kind: .unconfirmed, checkTimedOut: true) }
            throw Failure(message: degradedRefusal(problem.detail), kind: .unconfirmed, visionDegraded: true)
        }
        // The counts the user sees, from the page a plain `cheapshot --json` run of the same image
        // prints: the checked page, or on a banded image main's page when the text path guard
        // picks it (`Pipeline.bandsShow`, bot review of #95). `mainShown` is the page that guard
        // reads: main's unbanded layout at the floor.
        // CHE-817: counted the way the text output counts, row hits included (CHE-816).
        // The guard decides on the `plain` reading, as `Pipeline.readImage` does (CHE-864): the
        // crossing and extension passes only add tokens, and deciding on them could flip to
        // main's page and count what main's page counts (Fable review of CHE-872).
        let checkedReadings = Pipeline.redactRowsReadings(checked.lines, alternates: checked.alternates, with: .redact(redactor))
        let checkedReport = checkedReadings.crossed
        var report = checkedReport.report
        // CHE-817 (Fable final review): every line the text output's own redaction changed is
        // painted, on top of what mask's readings find, so mask never re-derives the text
        // output's row or alternate joins. The checked page always; on a flip, main's page too.
        var outputPaint = outputBoxes(checked.lines, redacted: checkedReport.text, redactor: redactor)
        // Main's page is redacted with the banded read's alternates too, as the text path does.
        if banded {
            let printed = Pipeline.printedPage(main: mainShown, alternates: checked.alternates, banded: checked.lines,
                                               readings: checkedReadings, redaction: .redact(redactor))
            report = printed.report
            outputPaint += outputBoxes(printed.isMain ? mainShown : checked.lines, redacted: printed.text, redactor: redactor)
        }
        // Astra review of #328: the alternates the text output may have used, painted whole.
        outputPaint += alternateBoxes(checked.alternates, lines: checked.lines, paint: outputPaint,
                                      redactor: redactor, minConfidence: minConfidence)
        // CHE-837: every line the fast probe read that the checked read left unread is painted,
        // with no share of slack (`thin` allows 15%), and every rule hit in the probe's text, as
        // the redact engine already does (`Redact.fastBoxes`). Only ever adds paint, after the
        // blank gate, so probe boxes alone never let a blank read through.
        if let probe = checked.probeLines {
            outputPaint += Redact.fastBoxes(probe, checked: checked.lines, redactor: redactor, floor: minConfidence,
                                            width: image.width, height: image.height)
        }

        // CHE-64: every line any read has seen (the first page, then each round's passes).
        var seen = mainShown.map(\.bbox) + bboxes(firstSets)
        // CHE-726: lines only a refused read saw; later reads are held to them too. CHE-728: a
        // refused first read's boxes start it.
        var refusedSeen: [CGRect] = bboxes(firstRefused)
        // With no bands the checked page is main's page, so its paint starts phase 1. On a banded
        // image it waits for phase 2, which adds the banded read's boxes, so phase 1 stays main's
        // own loop. `withRefused` adds each box no box already there covers, a non-finite one always.
        let oneStart = banded ? firstBoxes : withRefused(firstBoxes, outputPaint)
        // CHE-924: on a banded image phase 1's re-reads are main's unbanded set alone, which is
        // thin on a tall page by design, so they keep the all-empty rule only (`shareRule`):
        // phase 2 re-reads the same masked copy with both sets under the CHE-209 share rule.
        var skippedShare: [[CGRect]] = []
        let one = try settle(image, boxes: oneStart, seen: &seen, refusedSeen: &refusedSeen, kind: .main, rerunLeft: &rerunLeft, ocr: ocr,
                             redactor: redactor, minConfidence: minConfidence, shareRule: !banded,
                             skippedShare: { skippedShare.append($0) },
                             floor: { try banded ? ocr.mainFloor($0, minConfidence) : ocr.floor($0, minConfidence) },
                             extra: { _ in [] })
        guard banded else { return MaskResult(image: one.masked, boxes: one.boxes, report: report, rounds: one.rounds) }

        // Phase 2: the banded passes and the banded page, read on the original as main's set was.
        seen += checked.lines.map(\.bbox)
        let (bandSets, bandRefused) = try confirmedPasses(image, ocr: ocr, kind: .banded, site: .first, seen: checked.lines.map(\.bbox),
                                                          painted: [], rerunLeft: &rerunLeft, refusal: blankFirstReadRefusal)
        seen += bboxes(bandSets)
        refusedSeen += bboxes(bandRefused)
        let onePainted = one.boxes.map { painted($0.rect, width: image.width, height: image.height) }
        // Clipped to the image as phase 1's paint is (CHE-351), so a line Vision boxed from just
        // left of the image is not added a second time.
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        // CHE-728: a refused first banded read's boxes are added too, as in phase 1. CHE-817: and
        // the text output's changed lines (`outputPaint`), held to the same clip-and-cover test.
        let added = withRefused(withRefused(union(bandSets, textOutput: checked.lines, redactor: redactor, minConfidence: minConfidence),
                                            union(bandRefused, textOutput: [], redactor: redactor, minConfidence: minConfidence)),
                                outputPaint)
            // A non-finite box is never covered (CHE-353): `covered`'s size guard passes NaN.
            .filter { b in nonFinite(b.rect) || !coveredByPaint(clipped(b.rect, to: bounds), painted: onePainted) }
        // Main's page of each masked copy is read in the floor round too, as phase 1 read it.
        func mainPage(_ img: CGImage) throws -> [MaskBox] {
            renderedBoxes(try ocr.mainFloor(img, minConfidence), redactor: redactor, minConfidence: minConfidence)
        }
        let two = try settle(image, boxes: one.boxes + added, seen: &seen, refusedSeen: &refusedSeen,
                             // CHE-924: every share phase 1's re-reads were not held to, each on its own.
                             heldTo: skippedShare,
                             kind: .all, rerunLeft: &rerunLeft, ocr: ocr,
                             redactor: redactor, minConfidence: minConfidence,
                             floor: { try ocr.floor($0, minConfidence) }, extra: mainPage)
        return MaskResult(image: two.masked, boxes: two.boxes, report: report, rounds: one.rounds + two.rounds)
    }

    /// Main's re-read loop from `start`: paint, re-read the masked copy with `kind`'s pass sets,
    /// paint what is new, until a read finds nothing new (returns that round's number) or
    /// `maxRounds` run out (throws `.unconfirmed`). CHE-152: a round that would end with a line
    /// under the floor reads `floor`'s page of the masked copy first, with `extra`'s boxes added.
    /// CHE-726: when a round's read was refused and its re-run trusted, the round paints both
    /// reads' boxes, and either read's under-floor line buys the floor read when nothing is
    /// fresh, so the run never paints less than when that read was accepted. The refused read's
    /// lines go to `refusedSeen`, not `seen`: later reads are checked against both
    /// (`confirmedPasses`' `alsoSeen`), so they only add refusals.
    ///
    /// CHE-924: `shareRule` false holds each re-read to the all-empty rule only (the `.first`
    /// site's rule), not CHE-209's share of unpainted lines. Only phase 1 of a banded image passes
    /// false: there every read is main's unbanded set of a page taller than one band, which reads
    /// a few lines of it by design (`OCRBandingTests`' retina page: 3 of 132 on macOS 27.2, 13 on 27.3), and on
    /// macOS 27.3 a different few on each masked copy, so the share rule refused correct copies.
    /// Phase 2 always follows and re-reads the masked copy with both sets under the share rule,
    /// held to it on every line seen and, on its own, on each `seen` a phase 1 re-read was not held
    /// to (`skippedShare` hands them to `mask`, which passes them as `heldTo`): lines only the
    /// banded set or a later read sees cannot outvote lines that stopped coming back (Astra review).
    static func settle(_ image: CGImage, boxes start: [MaskBox], seen: inout [CGRect], refusedSeen: inout [CGRect],
                       heldTo: [[CGRect]] = [], kind: PassKind,
                       rerunLeft: inout Bool, ocr: OCRSource, redactor: Redactor, minConfidence: Float, shareRule: Bool = true,
                       skippedShare: ([CGRect]) -> Void = { _ in },
                       floor: (CGImage) throws -> [RenderedLine],
                       extra: (CGImage) throws -> [MaskBox]) throws -> (boxes: [MaskBox], masked: CGImage, rounds: Int) {
        var boxes = start
        var masked = try paint(image, boxes: boxes)
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        for round in 1...maxRounds {
            let paintedRects = boxes.map { painted($0.rect, width: image.width, height: image.height) }
            // The share this re-read would have been held to: on `seen`, and on `seen + refusedSeen`.
            if !shareRule {
                skippedShare(seen)
                if !refusedSeen.isEmpty { skippedShare(seen + refusedSeen) }
            }
            let (sets, refused) = try confirmedPasses(masked, ocr: ocr, kind: kind, site: shareRule ? .reread : .first, seen: seen,
                                                      alsoSeen: refusedSeen, heldTo: heldTo,
                                                      painted: paintedRects, rerunLeft: &rerunLeft, refusal: blankRereadRefusal)
            seen += bboxes(sets)
            refusedSeen += bboxes(refused)
            let refusedBoxes = union(refused, textOutput: [], redactor: redactor, minConfidence: minConfidence)
            func freshBoxes(textOutput: [RenderedLine], extra: [MaskBox] = []) -> [MaskBox] {
                let read = union(sets, textOutput: textOutput, redactor: redactor, minConfidence: minConfidence)
                let base = extra.isEmpty ? read : dedupe(read + extra)
                // A refused read's box is added only where no box of this read covers it, so
                // it never makes `dedupe` drop one of this read's boxes (Fable final review).
                return withRefused(base, refusedBoxes)
                    // Clipped to the image as the paint is (CHE-351): a box that starts past the
                    // edge is otherwise never covered, so it is painted again every round until
                    // `maxRounds` refuses. A non-finite box is never covered (CHE-353): `covered`'s
                    // size guard passes NaN, so it stays fresh and `maxRounds` refuses.
                    .filter { b in nonFinite(b.rect) || !coveredByPaint(clipped(b.rect, to: bounds), painted: paintedRects) }
            }
            var fresh = freshBoxes(textOutput: [])
            // CHE-152: nothing fresh, but a pass held a line under the floor. Every such line
            // that shows would have been a fresh low-confidence box, so it lies inside paint, and
            // at confidence 0 it can still reorder the page or break a run, so these passes may
            // not be the masked copy's text output page. Read that page at the floor and read
            // the same passes again with it before the round may end; anything it finds is
            // painted like any other round's boxes. No extra read on any other round.
            if fresh.isEmpty, (sets + refused).contains(where: { set in
                set.layout.contains(where: { $0.confidence < minConfidence })
                    || set.plain.contains(where: { $0.contains { $0.confidence < minConfidence } }) }) {
                fresh = freshBoxes(textOutput: try floor(masked), extra: try extra(masked))
            }
            if fresh.isEmpty { return (boxes, masked, round) }
            boxes += fresh
            masked = try paint(image, boxes: boxes)
        }
        throw Failure(message: "the masked copy still showed risky text after \(maxRounds) rounds; nothing was written",
                      kind: .unconfirmed)
    }

    /// PNG bytes, lossless, so a box stays exactly black (a JPEG would smear the edges).
    /// A CGImage holds pixels and a colour space only, so no GPS, camera or date metadata can
    /// come from the source. ImageIO still writes an eXIf chunk of its own (colour space and
    /// pixel size), so the text and EXIF chunks are dropped after encoding: the file holds
    /// only image and colour chunks (NOV-117, StripMetadataTests walks the chunks).
    public static func pngData(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw Failure(message: "cannot create a PNG encoder")
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw Failure(message: "cannot encode the PNG") }
        return try dropMetadataChunks(data as Data)
    }

    /// PNG chunks that hold metadata rather than pixels: EXIF, the three text kinds (XMP lives
    /// in iTXt) and the modification time.
    static let metadataChunks: Set<String> = ["eXIf", "tEXt", "zTXt", "iTXt", "tIME"]

    /// Copies a PNG chunk by chunk, leaving out `metadataChunks`. A PNG is an 8-byte signature,
    /// then chunks of [4-byte big-endian length][4-byte type][data][4-byte CRC]. Each chunk's CRC
    /// covers only itself, so dropping whole chunks leaves the rest valid.
    static func dropMetadataChunks(_ png: Data) throws -> Data {
        let bytes = [UInt8](png)
        guard bytes.count >= 8, bytes[0..<8].elementsEqual([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) else {
            throw Failure(message: "the PNG encoder wrote something that is not a PNG")
        }
        var out = Data(bytes[0..<8])
        var i = 8
        while i + 12 <= bytes.count {
            let length = bytes[i..<i + 4].reduce(0) { $0 << 8 | Int($1) }
            let end = i + 12 + length
            guard end <= bytes.count else { throw Failure(message: "the PNG encoder wrote a truncated chunk") }
            let type = String(decoding: bytes[i + 4..<i + 8], as: UTF8.self)
            if !metadataChunks.contains(type) { out.append(contentsOf: bytes[i..<end]) }
            i = end
        }
        guard i == bytes.count else { throw Failure(message: "the PNG encoder wrote trailing bytes") }
        return out
    }
}
