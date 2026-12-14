// Swift. Redact.image (CHE-68; redact engine plan, sections 3.10 and 4, fail-closed rules 1 to 9
// and 19 to 21): an image's bytes in, a redacted copy's bytes out, or a refusal with a reason.
//
// The engine loop, the only path that makes a `Redact.Image`:
//   0. A redactor with no rules, or a rule that did not compile, throws: it would make a raw copy.
//   1. Input. Over the byte limit, not an image, over the pixel limit, or a type the engine does
//      not know: throw `Failure`. Nothing is copied through. The bytes are read once; sniffing,
//      frame counting, metadata kinds and decoding all use that one buffer. First frame only,
//      composited onto opaque white, so OCR sees what a viewer sees and the copy has no alpha to
//      hide anything under.
//   2. OCR: the checked layout read (cold-start retry and the place-based thin check included),
//      the fast recognizer's lines, then the three-pass scan; a source with transparency is also
//      scanned over black and as its coverage. The facts start with all three gates false.
//      BlankCheck runs only when the picture has row 1's shape and the caller allows blank; a
//      blank picture is painted as one flat colour.
//   3. One early return, and it can only refuse (rule 2): a thin checked read or a failed fast
//      probe (`unread`), or `RedactOutcome.preflight`.
//   4. Up to `maxRounds` rounds: paint (zero boxes still redraws), encode (the encoder runs the
//      metadata allowlist and, for JPEG, its exit), then `Verify.encoded` on those exact bytes.
//      `.clean` sets the three gates and keeps those bytes; `.fresh` adds boxes and goes again;
//      anything else stops. A re-read that read nothing after preflight saw lines, or fewer than
//      half of the lines that still show, stops as `unread` (`rereadLostLines`), whatever Verify
//      called it.
//   5. A loop that ended without approved bytes is the refusal its end names. Approved bytes
//      set the three gates and go to `RedactOutcome.decide`; `.written` builds the `Image` from
//      those bytes (rule 3); anything else is a refusal and the bytes are dropped.
//
// Every outcome, `no_text`, `no_matches` and `blank` included, goes through steps 4 and 5: an
// earlier model-written attempt returned early on "no text" and skipped verify and the metadata
// check (trap T4). Results and errors carry counts, boxes and kind names only, never recognized
// text or a metadata value (rule 30).
//
// Core code: ImageIO, CoreGraphics and POSIX reads only, no AppKit, so it builds for iOS too.
import Foundation
import CoreGraphics
import ImageIO
import CryptoKit
import CheapshotPortable
#if canImport(Darwin)
import Darwin
#endif

extension Redact {

    // MARK: - Options

    /// Which container the copy is written in.
    public enum OutputFormat: Equatable {
        /// The source's own type, or PNG for a type the engine reads but cannot write (Q4).
        case sameAsSource
        /// This type, whatever the source was (the CLI passes what its output name says).
        case fixed(ImageFormat)
    }

    public struct Options: Equatable {
        /// The OCR confidence floor. It can only be raised: the engine clamps it to
        /// default...`Redact.maxFloor` (0.3 to 0.99), and NaN gives the default (`clampedFloor`).
        public var minConfidence: Float = RedactDefaults.minConfidence
        /// Lossy encode quality, clamped to `RedactDefaults.qualityRange` by the encoder.
        public var quality: Double = RedactDefaults.quality
        public var output: OutputFormat = .sameAsSource
        /// What may be written when OCR found nothing: `.redact` or `.mask`.
        public var policy: RedactPolicy = .redact
        /// Q4: what happens to WebP, HEIF, AVIF and JPEG XL sources.
        public var unwritable: UnwritableFormatPolicy = RedactDefaults.webP
        public init() {}
    }

    // MARK: - Results

    /// Status "failed": nothing about the content was decided, and no bytes exist.
    public enum Failure: Error, Equatable, CustomStringConvertible {
        case missing, unreadable, tooLarge
        /// The source type, as its extension when known, else its type identifier. Never content.
        case unsupportedType(String)
        /// The encoder could not make the file (not a metadata check: that is a refusal).
        case encode(String)
        /// Vision failed. The text is OCR's own error message, never recognized text.
        case ocr(String)
        /// The redactor has no rules, or a rule that did not compile: it would redact nothing
        /// (or less than asked), so a copy would be raw. A caller error, not about the image.
        case unusableRules

        /// What the CLI prints in its `reason` field.
        public var reason: String {
            switch self {
            case .missing: return "missing"
            case .unreadable, .unsupportedType, .ocr: return "unreadable"
            case .tooLarge: return "too_large"
            case .encode: return "encode"
            case .unusableRules: return "usage"
            }
        }

        public var description: String {
            switch self {
            case .missing: return "no such file"
            case .unreadable: return "not an image this engine can read"
            case .tooLarge: return "the image is over the size limit (\(Redact.maxInputBytes / (1024 * 1024)) MB, \(Redact.maxPixels / 1_000_000) megapixels)"
            case .unsupportedType(let type): return "\(type) images cannot be redacted"
            case .encode(let why): return "could not encode the copy: \(why)"
            case .ocr(let why): return "OCR failed: \(why)"
            case .unusableRules: return "the rules redact nothing (none given, or one did not compile), so no copy is made"
            }
        }
    }

    /// A written copy. Made in exactly one place, after `decide` returned `.written`, so holding one
    /// means every gate passed for `data`.
    public struct Image {
        /// The verified bytes, and the only copy: the exact `Data` Verify returned `.clean` for.
        public let data: Data
        public let reason: WrittenReason
        /// The container written, the source's type as an extension ("png", "webp"), and whether
        /// the two differ.
        public let format: ImageFormat, sourceFormat: String, converted: Bool
        public let width: Int, height: Int
        /// How many frames the source had; only the first was written.
        public let frames: Int
        /// Unpadded boxes in source pixels; callers print `Masker.painted(...)` for what was painted.
        public let boxes: [MaskBox]
        /// The same counts `cheapshot --json` reports for the source.
        public let report: RedactionReport
        public let ocrStatus: OCR.Status, retried: Bool, screenshotLike: Bool, rounds: Int
        /// Kinds of metadata the source held ("gps", "exif", ...). Never a value.
        public let metadataFound: [String]

        /// SHA-256 of `data`, lowercase hex.
        public var sha256: String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

        // fileprivate: only `Redact.image` in this file can make one (rule 3).
        fileprivate init(data: Data, reason: WrittenReason, format: ImageFormat, sourceFormat: String, converted: Bool,
                         width: Int, height: Int, frames: Int, boxes: [MaskBox], report: RedactionReport,
                         ocrStatus: OCR.Status, retried: Bool, screenshotLike: Bool, rounds: Int, metadataFound: [String]) {
            self.data = data; self.reason = reason
            self.format = format; self.sourceFormat = sourceFormat; self.converted = converted
            self.width = width; self.height = height; self.frames = frames
            self.boxes = boxes; self.report = report
            self.ocrStatus = ocrStatus; self.retried = retried; self.screenshotLike = screenshotLike; self.rounds = rounds
            self.metadataFound = metadataFound
        }
    }

    /// Why nothing was written, and what OCR said about the picture.
    public struct Refusal: Equatable {
        public let reason: RefusedReason
        public let retried: Bool, screenshotLike: Bool
        /// Rounds of paint, encode and verify that ran (0 when preflight refused).
        public let rounds: Int
    }

    public enum Result { case written(Image), refused(Refusal) }

    // MARK: - Limits

    public static let maxInputBytes = 256 * 1024 * 1024
    public static let maxPixels = 120_000_000
    /// Rounds of "paint, encode, re-read the bytes" before new risky text means `unstable_mask`.
    public static let maxRounds = 3
    /// The highest confidence floor the engine uses, however high a caller asks. At 1.0 every
    /// line is at or under the floor, and confident reads would be painted as if Vision were
    /// unsure of them.
    static let maxFloor: Float = 0.99
    //
    // Accepted costs that fail closed (re-probes of the first build, f21a1f3 and fb9a8f5):
    //   - Painting at or under the floor also paints lines Vision reads at 0.3 that were right
    //     (about 2% of lines measured).
    //   - Pale-yellow lines on a transparent background, written as JPEG, are refused after two
    //     rounds.
    //
    // Known limits that can fail OPEN (the copy is written with the text readable):
    //   - A confident misread that keeps the line count: every accurate pass reads the token row
    //     as other words at full confidence, no rule matches, and the line is where a line is
    //     expected. The rules also run over the fast recognizer's text (`fastBoxes`), which
    //     caught the measured case (1920x1080, Menlo 13 px); a row both recognizers misread still
    //     leaks. Redaction is only as good as the OCR read.
    //   - Text a few levels off its background on an opaque picture (grey 250 or 252 on white)
    //     that no pass reads; a levels stretch would show it. Pre-existing.
    //   - A crafted transparent picture whose background itself is half transparent white, with
    //     a token at alpha 3/255: the coverage picture is all black, so it shows nothing.

    /// Called with the exact facts handed to `RedactOutcome.decide`, just before the call. A test
    /// seam only (it reads, never changes anything): tests set it to check what the decision
    /// sees, then put back nil. Production code never sets it.
    nonisolated(unsafe) static var decideObserver: ((RedactFacts) -> Void)?

    /// The encoder call the engine makes. A test seam, swapped and restored like
    /// `ImageEncoder.rawEncoder`: tests wrap it to record the quality the engine passed.
    nonisolated(unsafe) static var encoder: (CGImage, ImageFormat, Double) throws -> Data = {
        try ImageEncoder.encode($0, as: $1, quality: $2)
    }

    /// The two input limits, as a value so a test can shrink them instead of building a 256 MB
    /// file. Production code always uses `.standard`.
    struct Limits: Equatable {
        var maxInputBytes: Int
        var maxPixels: Int
        static let standard = Limits(maxInputBytes: Redact.maxInputBytes, maxPixels: Redact.maxPixels)
    }

    // MARK: - Entry points

    /// No `Pipeline.Redaction` parameter: there is no way to ask for a raw copy (rule 6).
    public static func image(data: Data, redactor: Redactor, options: Options = Options()) throws -> Result {
        try image(data: data, redactor: redactor, options: options, ocr: .live, limits: .standard)
    }

    /// Reads the file once (a regular file, size checked first), then runs `image(data:)`.
    public static func image(url: URL, redactor: Redactor, options: Options = Options()) throws -> Result {
        try image(url: url, redactor: redactor, options: options, ocr: .live, limits: .standard)
    }

    static func image(url: URL, redactor: Redactor, options: Options, ocr: RedactOCR, limits: Limits) throws -> Result {
        try image(data: try readFile(url, limit: limits.maxInputBytes), redactor: redactor, options: options, ocr: ocr, limits: limits)
    }

    /// The engine. Tests inject stub OCR and smaller limits here.
    static func image(data: Data, redactor: Redactor, options: Options, ocr: RedactOCR, limits: Limits = .standard) throws -> Result {
        // 0. A redactor with no rules, or with one that did not compile, would make a raw copy
        // (rule 6). Refused before anything is read.
        guard !redactor.rules.isEmpty, redactor.compileFailures.isEmpty else { throw Failure.unusableRules }

        // 1. Input (rules 7 to 9). The upright first frame, flattened onto opaque white.
        let input = try load(data, options: options, limits: limits)
        let image = input.image, width = image.width, height = image.height
        // The checked read keeps lines at or above `floor`, as the text output does. Everything
        // that paints (the scans, the fast lines' rules, Verify) runs at the next Float up, so
        // Masker's "under the floor" paints a line read at exactly the floor too (0.3 counts as
        // unsure), with Masker itself unchanged. The fast read is asked at `floor` itself: for it
        // the value is a keep filter (OCR drops lines under it), not a paint threshold, so asking
        // at the next Float up would drop a fast line read at exactly the floor before it could be
        // painted. The checked read's own thin probe keeps those lines at `floor` too.
        let floor = clampedFloor(options.minConfidence)
        let paintFloor = floor.nextUp
        let quality = ImageEncoder.clamped(options.quality)   // clamped once; the encoder sees exactly this value
        let policy = options.policy

        // 2. OCR, and the facts with every gate still false.
        let checked = try ocrCall { try ocr.checked(image, floor) }
        let fastRead = try ocrCall { try ocr.fast(image, floor) }
        let first = try ocrCall { try ocr.scan(image, redactor, paintFloor) }
        // A source with transparency is also scanned over black and as its coverage (every pixel
        // with alpha above 0 drawn black on white): text a few levels off white, or drawn at a
        // tiny alpha, vanishes on the white composite but not on those. Their boxes are painted
        // onto the white canvas that is encoded.
        // The fast lines are a second look, used two ways:
        //   - a fast line the checked read leaves unread (`ReadCoverage.unread`, the thin check's
        //     own measure) is a line the accurate read missed: painted as low confidence;
        //   - the rules run over the fast lines' own text too, so a token the accurate passes
        //     misread with full confidence but the fast pass read right is painted.
        // Merged after every scan (the alternates included), and skipped only while #29's unread
        // gate is still shut: the checked read empty on a screenshot-like or retried image and no
        // scan box at all (row 1, `RedactOutcome.unreadShape`, retried included since CHE-214).
        // Boxes from the fast read alone must not turn that into a written copy. Once a scan box
        // has opened the gate the copy may be written anyway, and skipping would only drop paint.
        var boxes = first.boxes
        var anyPass = max(checked.lines.count, first.lineCount)
        // What the re-reads are measured against (`rereadLostLines`): the white composite's own
        // reads, the picture that is encoded. The alternates over black and coverage are not.
        let preflightLines = anyPass
        if input.hasAlpha {
            for alternate in [try onBlack(input.decoded), try coverage(input.decoded)] {
                let extra = try ocrCall { try ocr.scan(alternate, redactor, paintFloor) }
                boxes = Masker.dedupe(boxes + extra.boxes)
                anyPass = max(anyPass, extra.lineCount)
            }
        }
        let unreadGateShut = (checked.screenshotLike || checked.retried) && checked.lines.isEmpty && boxes.isEmpty
        if let fastRead, !unreadGateShut {
            boxes = Masker.dedupe(boxes + fastBoxes(fastRead, checked: checked.lines, redactor: redactor, floor: paintFloor,
                                                    width: width, height: height))
        }
        // CHE-817 (Fable review 2, finding 1): the text output's own redaction of the checked page
        // (page pass, row pass, alternates pass) is what the report counts, so every line it
        // changed is painted whole, on top of the scans and the fast read, as `mask` does
        // (`Masker.outputBoxes`; it fails closed to every line with text). Redact has no banded
        // guard flip: its report is always the checked page's. Added after the dedupes, through
        // `withRefused`, so a non-finite box is kept and nothing already here is dropped. Empty
        // when the checked read is, so #29's unread gate above is unchanged.
        let output = Pipeline.redactRows(checked.lines, alternates: checked.alternates, with: .redact(redactor))
        // Astra review of #328: an alternate the alternates pass used is painted whole too
        // (`Masker.alternateBoxes`), since it can be wider than the page box its hit went into.
        let outputPaint = Masker.outputBoxes(checked.lines, redacted: output.text, redactor: redactor)
        boxes = Masker.withRefused(boxes, outputPaint + Masker.alternateBoxes(checked.alternates, lines: checked.lines,
                                                                             paint: outputPaint, redactor: redactor,
                                                                             minConfidence: paintFloor))
        var facts = RedactFacts(checkedLineCount: checked.lines.count, anyPassLineCount: anyPass,
                                retried: checked.retried, screenshotLike: checked.screenshotLike, blank: false,
                                boxCount: boxes.count, roundsSettled: false, verifyClean: false, metadataClean: false)
        // Row 1's shape (RedactOutcome.unreadShape, retried included since CHE-214) and a caller
        // that allows blank: only then is BlankCheck asked.
        if (facts.screenshotLike || facts.retried) && facts.checkedLineCount == 0 && facts.boxCount == 0
            && policy.blankScreenshot == .write {
            facts.blank = isUniform(image)
        }

        // 3. The only early return, and it can only refuse (rule 2): a thin checked read (Vision's
        // accurate pass leaving the fast probe's text unread, `checked.thin`), a fast probe that
        // failed (nil: the second look cannot vouch for anything), or preflight's rows.
        let unread = checked.thin || fastRead == nil
        if let early = unread ? RefusedReason.unread : RedactOutcome.preflight(facts, policy: policy) {
            return .refused(Refusal(reason: early, retried: checked.retried, screenshotLike: checked.screenshotLike, rounds: 0))
        }

        // A uniform picture is written as one flat colour, so nothing under BlankCheck's
        // tolerance (text one level off the background) is carried into the copy.
        let base = facts.blank ? try flat(like: image) : image

        // 4. Paint, encode, verify the encoded bytes, until they settle or the rounds run out.
        var end = LoopEnd.ranOutOfRounds
        var rounds = 0
        rounds: for round in 1...maxRounds {
            rounds = round
            let canvas: CGImage
            do { canvas = try Masker.paint(base, boxes: boxes) } catch { throw Failure.encode(String(describing: error)) }
            let bytes: Data
            do {
                bytes = try encoder(canvas, input.format, quality)
            } catch ImageEncoder.Failure.metadataCheck {
                end = .metadataFailed
                break rounds
            } catch {
                throw Failure.encode(String(describing: error))
            }
            let call = VerifyCall(bytes: bytes, format: input.format, width: width, height: height,
                                  painted: boxes, minConfidence: paintFloor)
            let verdict = try ocrCall { try verifier(call, redactor, ocr) }
            let next = step(for: verdict)
            // A re-read that lost the lines preflight saw proves nothing, clean or not: a cold or
            // failed Vision request reads a blank page as clean (Verify's known gap, CHE-67).
            let reread: Int?
            switch next {
            case .approve(let n), .again(_, let n): reread = n
            case .verifyFailed: reread = nil
            }
            if let n = reread,
               rereadLostLines(lineCount: n, preflight: preflightLines, seen: checked.lines.map(\.bbox),
                               painted: boxes, width: width, height: height) {
                facts.anyPassLineCount = max(facts.anyPassLineCount, n)
                end = .reReadUnread
                break rounds
            }
            switch next {
            case .approve(let lineCount):
                facts.anyPassLineCount = max(facts.anyPassLineCount, lineCount)
                end = .approved(bytes)   // these exact bytes, and no others, may be written
                break rounds
            case .again(let new, let lineCount):
                facts.anyPassLineCount = max(facts.anyPassLineCount, lineCount)
                boxes += new             // paint them too; after the last round this is unstable_mask
            case .verifyFailed:
                end = .verifyFailed
                break rounds
            }
        }
        facts.boxCount = boxes.count

        // 5. A loop that did not approve bytes is a refusal named by how it ended. Only approved
        // bytes reach the one decision, and only there are the three gates set.
        guard case .approved(let bytes) = end else {
            let reason = refusal(for: end) ?? .verifyFailed   // nil only for .approved, excluded here
            return .refused(Refusal(reason: reason, retried: checked.retried, screenshotLike: checked.screenshotLike, rounds: rounds))
        }
        facts.roundsSettled = true; facts.verifyClean = true; facts.metadataClean = true
        decideObserver?(facts)
        switch RedactOutcome.decide(facts, policy: policy) {
        case .written(let reason):
            // The one call site of Image.init (rule 3).
            return .written(Image(data: bytes, reason: reason, format: input.format, sourceFormat: input.sourceFormat,
                                  converted: input.converted, width: width, height: height, frames: input.frames,
                                  boxes: boxes, report: output.report,
                                  ocrStatus: checked.status, retried: checked.retried, screenshotLike: checked.screenshotLike,
                                  rounds: rounds, metadataFound: input.metadataFound))
        case .refused(let reason):
            return .refused(Refusal(reason: reason, retried: checked.retried, screenshotLike: checked.screenshotLike, rounds: rounds))
        }
    }

    /// The refusal for a loop that ended without approved bytes; nil for `.approved`. Every end is
    /// listed by name, with no default, so a new one does not compile until it is given a reason.
    static func refusal(for end: LoopEnd) -> RefusedReason? {
        switch end {
        case .approved: return nil
        case .ranOutOfRounds: return .unstableMask
        case .verifyFailed: return .verifyFailed
        case .metadataFailed: return .metadataCheckFailed
        case .reReadUnread: return .unread
        }
    }

    /// CHE-68: whether a re-read of the encoded bytes read too little to vouch for them, so the
    /// loop refuses as `unread` instead of trusting `.clean` (or acting on `.fresh`). Pure, so a
    /// test can pin it. Two rules, either one refuses:
    ///   1. `preflight` (the most lines the checked read or the first scan saw on the white
    ///      composite) is above 0 and the re-read read 0 lines. This is the minimum, and it holds
    ///      even when every seen line was painted: an all-black copy of a page that had text is
    ///      refused, where `mask` would write it. Fail closed: a blank re-read is what a cold or
    ///      failed Vision request returns, and nothing here can tell the two apart.
    ///   2. Fewer than half of the lines that still show came back: `lineCount * 2 <` the
    ///      distinct checked lines (`Masker.distinctLines`, each clipped to the image) that no
    ///      painted rect covers. Mask's CHE-209 re-read rule, counted on line counts (not on
    ///      where the read boxes are, which `Verify.Result` does not carry) and refused here,
    ///      never re-run. Exactly half is trusted: real Vision drops a whole line on good pictures
    ///      (a two-line page read one of two), and `lineCount` is the most lines one pass read,
    ///      so jitter between passes can only raise it. A line count kept by misreading other
    ///      lines still passes; rule 2 is a floor, not a proof.
    /// `anyPassLineCount` stays the most lines any pass saw (c9ab69ae) and is never lowered; this
    /// is a separate refusal, so `RedactOutcome` rows that read it are unchanged.
    static func rereadLostLines(lineCount: Int, preflight: Int, seen: [CGRect], painted: [MaskBox],
                                width: Int, height: Int) -> Bool {
        if preflight > 0 && lineCount == 0 { return true }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let paint = painted.map { Masker.painted($0.rect, width: width, height: height) }
        let showing = seen.map { r -> CGRect in
            // Only the overshoot is clipped (CHE-220); a box with no area inside the image stays
            // as it is, unpainted, so a coordinate bug fails closed.
            let clipped = r.intersection(bounds)
            return clipped.isNull || clipped.width <= 0 || clipped.height <= 0 ? r : clipped
        }
        .filter { r in !r.isNull && r.width > 0 && r.height > 0 && !paint.contains { Masker.covered(r, by: $0) } }
        return lineCount * 2 < Masker.distinctLines(showing).count
    }

    /// Boxes from the fast recognizer's lines: every line the checked read leaves unread
    /// (`ReadCoverage.unread`, low confidence), and every line the rules match in the fast read
    /// (redacted). A line with no letter or digit (a photo read as "*") holds nothing a rule could
    /// match and is left alone. Only ever adds boxes.
    static func fastBoxes(_ fast: [OCRLine], checked: [RenderedLine], redactor: Redactor, floor: Float,
                          width: Int, height: Int) -> [MaskBox] {
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let read = checked.map(\.bbox)
        var out: [MaskBox] = []
        for line in fast where line.text.contains(where: { $0.isLetter || $0.isNumber }) {
            let probe = line.bbox.intersection(bounds)
            guard !probe.isNull, probe.width > 0, probe.height > 0 else { continue }   // nothing of it shows
            if !ReadCoverage.unread(probe: [probe], read: read).isEmpty {
                out.append(MaskBox(rect: line.bbox, reason: .lowConfidence))
            }
        }
        let sorted = Layout.sorted(fast).map { ($0.text, $0.bbox, $0.confidence) }
        out += Masker.flag(sorted, redactor: redactor, minConfidence: floor).filter { $0.reason == .redacted }
        return out
    }

    /// A canvas of `image`'s size filled with its first pixel's colour, opaque.
    static func flat(like image: CGImage) throws -> CGImage {
        guard let c = ImageEncoder.premultipliedBytes(image), c.count >= 4,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw Failure.encode("cannot make the blank canvas")
        }
        ctx.setFillColor(CGColor(colorSpace: space, components: [CGFloat(c[0]) / 255, CGFloat(c[1]) / 255, CGFloat(c[2]) / 255, 1])
                         ?? CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let out = ctx.makeImage() else { throw Failure.encode("cannot make the blank canvas") }
        return out
    }

    /// One Verify request: the bytes just encoded and what they must be checked against.
    struct VerifyCall {
        let bytes: Data
        let format: ImageFormat
        let width: Int, height: Int
        let painted: [MaskBox]
        let minConfidence: Float
    }

    /// The Verify call the engine makes. A test seam, swapped and restored like
    /// `ImageEncoder.rawEncoder`: tests wrap it to record what the engine asked. Production code
    /// never changes it.
    nonisolated(unsafe) static var verifier: (VerifyCall, Redactor, RedactOCR) throws -> Verify.Result = { call, redactor, ocr in
        try Verify.encoded(call.bytes, format: call.format, width: call.width, height: call.height,
                           painted: call.painted, redactor: redactor, minConfidence: call.minConfidence, ocr: ocr)
    }

    /// How the paint, encode and verify loop ended.
    enum LoopEnd: Equatable {
        case approved(Data), ranOutOfRounds, verifyFailed, metadataFailed
        /// A re-read read too little to vouch for the bytes (`rereadLostLines`).
        case reReadUnread
    }

    // MARK: - Step 1: input

    /// The decoded first frame and what the result reports about the source.
    struct Input {
        /// The upright first frame on opaque white: what OCR reads and the copy is made from.
        let image: CGImage
        /// The upright first frame as decoded, alpha kept, for the extra scans.
        let decoded: CGImage
        /// True when some pixel of the first frame has alpha under 255.
        let hasAlpha: Bool
        let frames: Int
        let sourceFormat: String
        let format: ImageFormat
        let converted: Bool
        let metadataFound: [String]
    }

    /// One ImageIO source over the one buffer: size, type, pixel count, metadata kinds, then the
    /// upright first frame. Every failure throws before any pixel is decoded or any OCR runs.
    static func load(_ data: Data, options: Options, limits: Limits) throws -> Input {
        guard data.count <= limits.maxInputBytes else { throw Failure.tooLarge }
        guard !data.isEmpty, let src = CGImageSourceCreateWithData(data as CFData, nil) else { throw Failure.unreadable }
        let frames = CGImageSourceGetCount(src)
        guard frames >= 1, let uti = CGImageSourceGetType(src).map({ $0 as String }) else { throw Failure.unreadable }

        // The container decides the type, never a file name. A type outside the table throws.
        guard let ext = sourceExtension(forType: uti) else { throw Failure.unsupportedType(uti) }
        // `ImageFormat.output` is the only reader of the Q4 policy: nil means this run cannot
        // write that type (WebP under `.refuse`).
        guard let natural = ImageFormat.output(forSourceExtension: ext, policy: options.unwritable) else {
            throw Failure.unsupportedType(ext)
        }
        let format: ImageFormat
        switch options.output {
        case .sameAsSource: format = natural.format
        case .fixed(let f): format = f
        }

        // The pixel count from the header, before decoding, so a small file that claims a huge
        // picture is refused without allocating it.
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        guard let w = (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let h = (props?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue, w > 0, h > 0 else { throw Failure.unreadable }
        let (pixels, overflow) = w.multipliedReportingOverflow(by: h)
        guard !overflow, pixels <= limits.maxPixels else { throw Failure.tooLarge }

        // ImageIO only (no AppKit fallback), EXIF orientation applied, first frame.
        // Known limit: a file cut off in the middle of its pixel data (PNG, JPEG, BMP) still
        // decodes, with the missing part filled in by ImageIO; it then goes through every gate
        // like any picture. Nothing hidden survives that way, so there is no truncation detector.
        guard let decoded = ImageLoader.decode(src) else { throw Failure.unreadable }
        let (decodedPixels, overflow2) = decoded.width.multipliedReportingOverflow(by: decoded.height)
        guard !overflow2, decodedPixels <= limits.maxPixels else { throw Failure.tooLarge }
        let image = try onWhite(decoded)

        return Input(image: image, decoded: decoded, hasAlpha: hasTransparency(decoded),
                     frames: frames, sourceFormat: ext, format: format,
                     converted: natural.converted || format != natural.format,
                     metadataFound: ImageMetadata.kinds(in: src))
    }

    /// `image` composited onto `colour` (opaque) in a fresh 8-bit sRGB canvas of the same size.
    static func composite(_ image: CGImage, onto colour: CGColor) throws -> CGImage {
        let w = image.width, h = image.height
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw Failure.unreadable }
        ctx.interpolationQuality = .none   // same size: a composite, not a resample
        ctx.setFillColor(colour)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let out = ctx.makeImage() else { throw Failure.unreadable }
        return out
    }

    /// `image` composited onto opaque white. Vision reads transparent pixels as black, so dark
    /// text on a transparent background is invisible to every pass while a viewer on a light page
    /// sees it; and a pixel's colour can hide under a low alpha. After this every later step (OCR,
    /// BlankCheck, paint, encode, Verify) sees the same opaque picture, and the copy has alpha 255
    /// everywhere.
    static func onWhite(_ image: CGImage) throws -> CGImage {
        try composite(image, onto: CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    }

    /// `image` composited onto opaque black: light text on transparency shows here.
    static func onBlack(_ image: CGImage) throws -> CGImage {
        try composite(image, onto: CGColor(red: 0, green: 0, blue: 0, alpha: 1))
    }

    /// True when the image has an alpha channel and some pixel's alpha is under 255. When the
    /// pixels cannot be read, true: the extra scans run.
    static func hasTransparency(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return false
        default: break
        }
        guard let rgba = ImageEncoder.premultipliedBytes(image) else { return true }
        return stride(from: 3, to: rgba.count, by: 4).contains { rgba[$0] < 255 }
    }

    /// The coverage picture: every pixel with alpha above 0 black, every fully transparent pixel
    /// white. A mark drawn at alpha 3/255 is invisible over black and three levels off white, but
    /// black here.
    static func coverage(_ image: CGImage) throws -> CGImage {
        guard let source = ImageEncoder.premultipliedBytes(image), let space = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw Failure.unreadable
        }
        var rgba = [UInt8](repeating: 255, count: source.count)
        for i in stride(from: 0, to: rgba.count, by: 4) where source[i + 3] > 0 {
            rgba[i] = 0; rgba[i + 1] = 0; rgba[i + 2] = 0
        }
        guard let provider = CGDataProvider(data: Data(rgba) as CFData),
              let out = CGImage(width: image.width, height: image.height, bitsPerComponent: 8, bitsPerPixel: 32,
                                bytesPerRow: image.width * 4, space: space,
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else {
            throw Failure.unreadable
        }
        return out
    }

    /// The file extension the engine uses for a container type, or nil for a type it does not
    /// handle. An explicit table, so what is accepted does not depend on the system's type database.
    static func sourceExtension(forType uti: String) -> String? {
        switch uti {
        case "public.png": return "png"
        case "public.jpeg": return "jpeg"
        case "public.heic": return "heic"
        case "public.tiff": return "tiff"
        case "com.compuserve.gif": return "gif"
        case "com.microsoft.bmp": return "bmp"
        case "org.webmproject.webp": return "webp"
        case "public.heif": return "heif"
        case "public.avif": return "avif"
        case "public.jpeg-xl": return "jxl"
        default: return nil
        }
    }

    /// Reads a regular file into memory once. The size is checked on the open descriptor before
    /// reading and again while reading, so a file that grows cannot get past the limit.
    static func readFile(_ url: URL, limit: Int) throws -> Data {
        guard url.isFileURL else { throw Failure.unreadable }
        // O_NONBLOCK: opening a FIFO must not hang waiting for a writer. It changes nothing for a
        // regular file, and anything else is refused below.
        let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw errno == ENOENT ? Failure.missing : Failure.unreadable }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { throw Failure.unreadable }
        guard st.st_size <= off_t(limit) else { throw Failure.tooLarge }
        var data = Data(capacity: Int(st.st_size))
        var chunk = [UInt8](repeating: 0, count: 1 << 20)
        while true {
            let n = chunk.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            if n < 0 {
                if errno == EINTR { continue }
                throw Failure.unreadable
            }
            if n == 0 { break }
            data.append(contentsOf: chunk[0..<n])
            guard data.count <= limit else { throw Failure.tooLarge }
        }
        return data
    }

    // MARK: - Steps 2 and 4: helpers

    /// The confidence floor the engine uses: the caller's value only when it is a number above the
    /// default (rule 6). NaN, negatives and anything under 0.3 become 0.3; anything over
    /// `maxFloor`, `+infinity` included, becomes `maxFloor` (CHE-818: infinity used to give the
    /// default, a looser floor than asked). NaN is checked first and explicitly: as written,
    /// `max(default, NaN)` happens to give the default, but only because of the argument order
    /// (`max(NaN, default)` would pass the NaN on). `-infinity` is under 0.3 like any negative.
    static func clampedFloor(_ asked: Float) -> Float {
        guard !asked.isNaN else { return RedactDefaults.minConfidence }
        return min(maxFloor, max(RedactDefaults.minConfidence, asked))
    }

    /// Runs an OCR call. Its error becomes `.ocr` with OCR's own message, never anything read.
    static func ocrCall<T>(_ body: () throws -> T) throws -> T {
        do { return try body() } catch let failure as OCR.Failure {
            throw Failure.ocr(failure.message)
        } catch {
            throw Failure.ocr("OCR failed")
        }
    }

    /// BlankCheck on the decoded pixels: true only when every pixel is the same colour.
    static func isUniform(_ image: CGImage) -> Bool {
        guard let rgba = ImageEncoder.premultipliedBytes(image) else { return false }
        return BlankCheck.isBlank(rgba: rgba, width: image.width, height: image.height)
    }

    /// What one Verify verdict means for the loop: write these bytes, paint more and go again,
    /// or stop with verify_failed.
    enum RoundStep: Equatable {
        case approve(lineCount: Int)
        case again([MaskBox], lineCount: Int)
        case verifyFailed
    }

    /// Every `Verify.Result` case is listed by name, with no `default`: a case added to Verify
    /// later stops this file compiling until someone decides what it means here (and
    /// RedactEngineTests.testEveryVerifyResultIsMapped lists them again).
    static func step(for verdict: Verify.Result) -> RoundStep {
        switch verdict {
        case .clean(let lineCount): return .approve(lineCount: lineCount)
        case .fresh(let boxes, let lineCount): return .again(boxes, lineCount: lineCount)
        case .unpainted, .undecodable, .wrongSize, .extraFrames: return .verifyFailed
        }
    }
}
