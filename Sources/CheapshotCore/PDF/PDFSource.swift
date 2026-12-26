import Foundation
import PDFKit
import CryptoKit
import CoreGraphics
// The text layer's fonts are NSFont on macOS and UIFont on iOS; isFixedPitch() below hides the split.
#if os(macOS)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

public enum PDFLane: String, Codable { case text, scan }

public struct PDFPageResult {
    public var n: Int
    public var lane: PDFLane
    public var lines: [RenderedLine]
    public var width: Int      // rendered pixel size at 2x
    public var height: Int
    /// The page's checked OCR pass (`OCR.recognizeLayoutChecked`, CHE-41), which both lanes are
    /// judged by: "empty" when that pass read no lines, even after its retry. On a text-lane page
    /// it describes the OCR, not the layer lines the page returns, so a caller that reads "empty" as a
    /// likely OCR failure checks `lane == .scan` first. nil only on a page built by hand rather than
    /// read by `PDFSource`.
    public var ocrStatus: OCR.Status? = nil
    /// True when the checked pass ran a second time (a cold or empty first pass, or a thin one).
    public var retried = false
    /// The kept pass still left the fast probe's text unread (`OCR.CheckedLayout.thin`).
    public var thin = false
    /// What sending this page as a PDF would cost: `Tokens.pdfPage` of its size and its own text
    /// layer, whichever lane it took (the API sends the layer either way). 0 only on a page built
    /// by hand. A count, never the layer's text, which is not redacted.
    public var costTokens = 0
}

public struct PDFDocumentResult {
    public var path: String
    public var sha256: String
    public var pageCount: Int
    public var pages: [PDFPageResult]
}

/// Two lanes per page. Text lane: PDFKit's text layer, with fonts, so fixed-pitch fonts fence
/// for free. Scan lane: render at 2x and run the same Vision path as screenshots.
///
/// Every page is rendered and OCR'd, and the text layer is kept only when it accounts for what
/// the page shows. Having a layer was not enough: an OCR'd scan can carry a layer of `! " % &`
/// or one that silently leaves lines out, and both used to come out as the page's text. A page
/// takes the scan lane when its layer has under 20 non-whitespace characters, when any OCR line
/// is one the layer lacks (`layerMisses`), or when the caller forces OCR. The OCR is the same
/// pass the scan lane returns, so a page that falls back is not read twice. That pass is the
/// checked one (`OCR.recognizeLayoutChecked`, unbanded), so a cold start that reads a page empty
/// or short is retried in process, and each page reports the result (CHE-41).
public enum PDFSource {
    public struct Failure: Error, CustomStringConvertible {
        public let message: String
        public var description: String { message }
    }

    public static let scanLaneThreshold = 20
    public static let renderScale: CGFloat = 2
    /// An OCR line is judged only when it has at least this many word pairs (four words), so a
    /// heading, a page number, a code line or a table cell never counts against the layer.
    public static let minimumLinePairs = 3
    /// An OCR line is missing from the layer when more than this share of its word pairs are.
    /// Measured on the four papers reported 2026-09-29 with Vision's accurate pass: every line
    /// of the good control scored 0.4 or less (all but one scored 0), and the lines a layer had
    /// really dropped scored 0.7 to 1.0. Word pairs, not single words, because the common words
    /// of a dropped line ("the", "that", "with") are nearly always elsewhere on the page.
    public static let missingLineShare = 0.5

    public static func sha256(of url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// `forceOCR` sends every page to the scan lane, text layer or not.
    public static func pages(of url: URL, range: ClosedRange<Int>?, minConfidence: Float,
                             forceOCR: Bool = false) throws -> PDFDocumentResult {
        #if os(macOS)
        if let pool = VisionPool.shared {
            return try pages(of: url, range: range, minConfidence: minConfidence, forceOCR: forceOCR, pool: pool)
        }
        #endif
        return try pages(of: url, range: range, minConfidence: minConfidence, forceOCR: forceOCR, ocr: checkedOCR)
    }

    #if os(macOS)
    /// The same read with helper processes (`VisionPool.pages`). The document stays in this process, and so
    /// do the text layer, the choice of lane and all redaction: a helper gets a page's pixels and gives
    /// lines back.
    static func pages(of url: URL, range: ClosedRange<Int>?, minConfidence: Float, forceOCR: Bool,
                      pool: VisionPool) throws -> PDFDocumentResult {
        let (doc, r) = try openChecked(url, range: range)
        // PDFKit is used by one lane at a time. A lane lets go only while Vision reads its page.
        let kit = NSLock()
        let pages = try pool.pages(r) { n, helper in
            kit.lock(); defer { kit.unlock() }
            return try autoreleasepool {                    // emptied before the lock is let go
                guard let page = doc.page(at: n - 1) else {
                    throw Failure(message: "cannot read page \(n) of \(url.lastPathComponent)")
                }
                var seen: [RenderedLine] = []
                let result = try process(page, n: n, minConfidence: minConfidence, forceOCR: forceOCR) { image, floor in
                    kit.unlock(); defer { kit.lock() }
                    let budget = ReadBudget()
                    if let helper { budget.remote = try helper.reader(of: image, budget: budget) }
                    let read = try OCR.recognizeLayoutChecked(image: image, minConfidence: floor, banded: false, budget: budget)
                    seen = read.lines
                    return read
                }
                return VisionPool.PageRead(page: result, seen: seen)
            }
        }
        return PDFDocumentResult(path: url.path, sha256: try sha256(of: url), pageCount: doc.pageCount, pages: pages)
    }
    #endif

    /// The checked read every page gets: unbanded, as the scan lane has always read, with the
    /// cold-start retry and thin check that image reads have (CHE-41).
    static let checkedOCR: (CGImage, Float) throws -> OCR.CheckedLayout = {
        try OCR.recognizeLayoutChecked(image: $0, minConfidence: $1, banded: false)
    }

    /// `ocr` reads each rendered page; tests pass a scripted reader in place of Vision.
    static func pages(of url: URL, range: ClosedRange<Int>?, minConfidence: Float, forceOCR: Bool = false,
                      ocr: (CGImage, Float) throws -> OCR.CheckedLayout) throws -> PDFDocumentResult {
        let (doc, r) = try openChecked(url, range: range)
        let count = doc.pageCount
        var pages: [PDFPageResult] = []
        for n in r {
            guard let page = doc.page(at: n - 1) else {
                throw Failure(message: "cannot read page \(n) of \(url.lastPathComponent)")
            }
            pages.append(try process(page, n: n, minConfidence: minConfidence, forceOCR: forceOCR, ocr: ocr))
        }
        return PDFDocumentResult(path: url.path, sha256: try sha256(of: url), pageCount: count, pages: pages)
    }

    /// Opens a PDF for reading and checks the page range: the one set of refusals that both the
    /// read (`pages(of:...)`) and the cost alone (`costTokens(of:range:)`) give, with
    /// the same messages. `range` nil means every page.
    static func openChecked(_ url: URL, range: ClosedRange<Int>?) throws -> (PDFDocument, ClosedRange<Int>) {
        guard let doc = PDFDocument(url: url) else { throw Failure(message: "cannot open PDF \(url.path)") }
        // A locked document still opens, still reports its page count, and still hands back pages
        // whose `string` is nil and whose render is blank. Left alone it sails through the scan
        // lane and reports a saving on text nobody read.
        guard !doc.isLocked else { throw Failure(message: "\(url.lastPathComponent) is password-protected") }
        let count = doc.pageCount
        // plugin/hooks/cheapshot-read.sh (CHE-835) denies a pages Read on this line, matching
        // "has no pages" at the end: change the hook with this message.
        guard count > 0 else { throw Failure(message: "\(url.path) has no pages") }
        let r = range ?? 1...count
        guard r.lowerBound >= 1, r.upperBound <= count else {
            throw Failure(message: "--pages \(r.lowerBound)-\(r.upperBound) is outside 1-\(count) for \(url.lastPathComponent)")
        }
        return (doc, r)
    }

    /// What sending the chosen pages as a PDF would cost: the sum of the same per-page figure a
    /// read bills (``PDFPageResult/costTokens``), from each page's media box and text layer.
    /// Nothing is rendered or OCR'd, so a long document takes well under a second, not minutes.
    /// `cheapshot --text --cost-of` records it. The refusals match the read's:
    /// a locked or empty document, a range outside the document, and a page with no usable size
    /// (an invalid or absurd media box) all throw, so a cost is never given for a page a read
    /// would refuse.
    public static func costTokens(of url: URL, range: ClosedRange<Int>?) throws -> Int {
        let (doc, r) = try openChecked(url, range: range)
        return try r.reduce(0) { total, n in
            guard let page = doc.page(at: n - 1) else {
                throw Failure(message: "cannot read page \(n) of \(url.lastPathComponent)")
            }
            guard let size = pixelSize(page) else {
                throw Failure(message: "page \(n) has a media box too large or invalid to render")
            }
            return total + Tokens.pdfPage(width: size.width, height: size.height, text: page.string)
        }
    }

    /// Plain payload with page separators.
    public static func text(of result: PDFDocumentResult) -> String {
        result.pages.map { "--- page \($0.n) ---\n" + Layout.text($0.lines) }.joined(separator: "\n\n")
    }

    /// The page's size in rendered pixels at `renderScale`. `bounds(for:)` reports the media box
    /// as written, ignoring `/Rotate`, but `draw(with:to:)` applies the rotation, so a quarter-turn
    /// page draws landscape into a portrait bitmap and comes back blank. Swap the axes here and the
    /// bitmap matches what is drawn into it.
    ///
    /// The media box is the document's, so a crafted page (`[0 0 1e20 1e20]`) can make these
    /// products too big for Int (`Int(_:)` traps). They are checked as floats first, against
    /// `renderCropBox`'s side cap, and an absurd box is a refusal (nil), as there. Not a clamp:
    /// `render` draws at `renderScale`, so a smaller bitmap would silently crop the page and its
    /// text would go unread. No area cap: the largest page the spec allows (14,400 pt a side)
    /// stays under the side cap at `renderScale`, so every spec-conforming page main read is
    /// still read, and a bitmap too big to allocate already fails in `render`. A non-conforming
    /// page over 16,384 pt a side (a CAD or plotter page, or one using `/UserUnit`) that main
    /// rasterised is now refused, and because `process` throws and the document loop rethrows,
    /// the whole document read fails (fail closed: nothing is returned for any page).
    static func pixelSize(_ page: PDFPage) -> (width: Int, height: Int)? {
        let bounds = page.bounds(for: .mediaBox)
        let quarterTurned = (((page.rotation % 360) + 360) % 360) % 180 == 90
        let w = quarterTurned ? bounds.height : bounds.width
        let h = quarterTurned ? bounds.width : bounds.height
        let pw = (w * renderScale).rounded(), ph = (h * renderScale).rounded()
        // An empty, negative or non-finite side, or a side over the cap: no usable size.
        guard pw.isFinite, ph.isFinite, pw > 0, ph > 0, pw <= Self.maxCropRenderSide,
              ph <= Self.maxCropRenderSide else { return nil }
        return (Int(pw), Int(ph))
    }

    static func process(_ page: PDFPage, n: Int, minConfidence: Float, forceOCR: Bool = false,
                        ocr: (CGImage, Float) throws -> OCR.CheckedLayout = checkedOCR) throws -> PDFPageResult {
        // A media box with no usable raster size fails the whole document read (fail closed, CHE-143).
        guard let size = pixelSize(page) else {
            throw Failure(message: "page \(n) has a media box too large or invalid to render")
        }
        let (w, h) = size
        let string = page.string ?? ""
        let image = try render(page, width: w, height: h)
        // The checked pass: a cold start that drops every line, or some, is read again before
        // the layer is judged against it, so a page is not sent to either lane on a failed read.
        let read = try ocr(image, minConfidence)
        let lines = read.lines
        var result = PDFPageResult(n: n, lane: .scan, lines: lines, width: w, height: h,
                                   ocrStatus: read.status, retried: read.retried, thin: read.thin,
                                   costTokens: Tokens.pdfPage(width: w, height: h, text: string))
        if !forceOCR, string.filter({ !$0.isWhitespace }).count >= scanLaneThreshold,
           layerMisses(layer: string, ocrLines: lines.map(\.text)) == 0 {
            let bounds = page.bounds(for: .mediaBox)
            result.lane = .text
            result.lines = textLines(page, string: string, bounds: bounds)
        }
        return result
    }

    /// How many OCR lines the text layer does not account for. A line counts when it has at
    /// least `minimumLinePairs` word pairs and more than `missingLineShare` of them appear
    /// nowhere in the layer. The two sides pair words differently. Each OCR line makes its own
    /// pairs, so no OCR pair spans two lines. The layer is one word stream: its lines are joined
    /// in layer order, so its pairs also span each line break (last word of one line, first word
    /// of the next). Each OCR pair is looked up anywhere in that set, so the layer's line order
    /// (two columns, reading order) only adds or drops those few boundary pairs, and one
    /// misread word costs at most two pairs, which a line of ordinary length absorbs.
    static func layerMisses(layer: String, ocrLines: [String]) -> Int {
        let known = Set(wordPairs(layer.split(whereSeparator: \.isNewline).flatMap { words(String($0)) }))
        return ocrLines.filter { line in
            let pairs = wordPairs(words(line))
            guard pairs.count >= minimumLinePairs else { return false }
            let missing = pairs.filter { !known.contains($0) }.count
            return Double(missing) / Double(pairs.count) > missingLineShare
        }.count
    }

    /// The word-like tokens of one line, normalised so the layer and OCR spell a word the same
    /// way: compatibility-decomposed (so a "ﬁ" ligature is "fi" and an accent drops away),
    /// lowercased, letters only. A token is word-like when it has two or more letters and letters
    /// are at least half of it, so `! " % &` and bare numbers contribute nothing.
    static func words(_ line: String) -> [String] {
        line.decomposedStringWithCompatibilityMapping.lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .compactMap { token -> String? in
                let letters = token.filter(\.isLetter)
                return letters.count >= 2 && letters.count * 2 >= token.count ? String(letters) : nil
            }
    }

    static func wordPairs(_ words: [String]) -> [String] {
        words.count < 2 ? [] : (1..<words.count).map { words[$0 - 1] + " " + words[$0] }
    }

    /// One RenderedLine per non-blank line of the text layer, with its selection bounds
    /// converted to a top-left origin and `fenced` set when the first glyph's font is fixed pitch.
    ///
    /// A line ends at a CRLF, an LF or a lone CR (CHE-806), so no line's text holds a line break.
    /// The split was on the Character "\n" before, which a "\r\n" is not, so a page whose text
    /// layer used CRLF came out as one line with the breaks inside it, and a custom rule written
    /// with a bare `\n` never matched there. The string is walked in UTF-16 units, the index
    /// space `page.selection(for:)` and the attributed string use, and each line's range leaves
    /// its break out. A string with no CR splits exactly as it did.
    ///
    /// The fonts come from one attributed string for the whole page rather than one per line:
    /// PDFKit logs a diagnostic to stderr for every attributed string it builds, so building one
    /// per line made the noise scale with the page. Its index space is only used when its length
    /// agrees with `page.string`; otherwise no line is fenced, which is the safe direction.
    static func textLines(_ page: PDFPage, string: String, bounds: CGRect) -> [RenderedLine] {
        var out: [RenderedLine] = []
        var location = 0
        let attributed = page.attributedString
        let ns = string as NSString
        let fontsAreAddressable = attributed?.length == ns.length
        let cr: unichar = 0x0D, lf: unichar = 0x0A
        // Each line's range in UTF-16 units, its break left out. The last line runs to the end,
        // so a string that ends in a break still gives one empty last line, as the split did.
        var ranges: [NSRange] = []
        var at = 0
        while at < ns.length {
            let unit = ns.character(at: at)
            if unit == lf || unit == cr {
                ranges.append(NSRange(location: location, length: at - location))
                // A CRLF is one break: step over both units.
                at += unit == cr && at + 1 < ns.length && ns.character(at: at + 1) == lf ? 2 : 1
                location = at
            } else {
                at += 1
            }
        }
        ranges.append(NSRange(location: location, length: ns.length - location))
        for range in ranges {
            let raw = ns.substring(with: range)
            let text = raw.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
            if text.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            var bbox = CGRect.zero
            var mono = false
            if let sel = page.selection(for: range) {
                let b = sel.bounds(for: page)
                // An empty selection reports CGRect.null (infinite origin), so the box stays .zero
                // rather than carrying a non-finite origin into the output.
                if !b.isNull {
                    bbox = CGRect(x: b.minX - bounds.minX, y: bounds.maxY - b.maxY, width: b.width, height: b.height)
                }
            }
            if fontsAreAddressable, let attr = attributed, range.length > 0, range.location < attr.length,
               let font = attr.attribute(.font, at: range.location, effectiveRange: nil) {
                mono = Self.isFixedPitch(font)
            }
            out.append(RenderedLine(n: out.count + 1, text: text, bbox: bbox, confidence: 1.0, fenced: mono))
        }
        return out
    }

    /// True when a text-layer font attribute is a fixed-pitch (monospaced) font. PDFKit hands
    /// back NSFont on macOS and UIFont on iOS; anything else is not a font and counts as false.
    static func isFixedPitch(_ font: Any) -> Bool {
        #if os(macOS)
        return (font as? NSFont)?.isFixedPitch ?? false
        #elseif canImport(UIKit)
        return (font as? UIFont)?.fontDescriptor.symbolicTraits.contains(.traitMonoSpace) ?? false
        #else
        return false
        #endif
    }

    /// Largest side `renderCropBox` will raster, in pixels: 32,768 is about 227 inches at 144 DPI,
    /// far past any real page. Stops the Int conversion trapping on an absurd box.
    static let maxCropRenderSide: CGFloat = 32_768
    /// Largest pixel count `renderCropBox` will raster: 100 megapixels is 400 MB of RGBA, still a
    /// 69 x 69 inch page at 144 DPI. The side cap alone lets a square box ask for 4 GiB, which
    /// the white fill then writes in full (jetsam on iOS), so the area is capped too.
    static let maxCropRenderPixels: CGFloat = 100_000_000

    /// What a viewer actually shows: the crop box at `dpi`, upright per /Rotate. This is separate
    /// from the OCR render above, which reads the media box at `renderScale`; the flattened-PDF
    /// redaction needs the viewer's frame, not the author's. As with `render`, `draw(with:to:)`
    /// maps the box onto the current transform itself, origin and rotation included, so the only
    /// transform added here is the scale. Returns nil for an empty box, a non-positive or non-finite
    /// DPI, a raster wider or taller than `maxCropRenderSide` or over `maxCropRenderPixels` in all
    /// (a document-controlled box can be absurd), or an unallocatable bitmap. nil means there is
    /// no raster: a caller must refuse the page, never treat it as nothing to paint.
    static func renderCropBox(page: PDFPage, dpi: CGFloat) -> CGImage? {
        let crop = page.bounds(for: .cropBox)
        guard crop.width > 0, crop.height > 0, dpi > 0, dpi.isFinite else { return nil }
        let scale = dpi / 72
        let quarterTurned = (((page.rotation % 360) + 360) % 360) % 180 == 90
        let w = quarterTurned ? crop.height : crop.width
        let h = quarterTurned ? crop.width : crop.height
        // The crop box comes from the document, so a crafted page (`[0 0 1e20 1e20]`) can make
        // these products too big for Int, and Int(_:) traps. Check them as floats first, and cap
        // each side and the area, so an absurd box is a refusal (nil), not a crash or a huge allocation.
        let pw = (w * scale).rounded(), ph = (h * scale).rounded()
        guard pw.isFinite, ph.isFinite, pw <= Self.maxCropRenderSide, ph <= Self.maxCropRenderSide,
              pw * ph <= Self.maxCropRenderPixels else { return nil }
        let width = Int(pw)
        let height = Int(ph)
        guard width > 0, height > 0,
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.scaleBy(x: scale, y: scale)
        page.draw(with: .cropBox, to: ctx)
        return ctx.makeImage()
    }

    /// The page on a white bitmap at `renderScale`. `draw(with:to:)` maps the media box onto the
    /// current transform itself, origin and rotation included, so the only transform this adds is
    /// the scale; translating by the box origin as well would shift a non-zero-origin page twice.
    static func render(_ page: PDFPage, width: Int, height: Int) throws -> CGImage {
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw Failure(message: "cannot allocate a \(width)x\(height) bitmap")
        }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.scaleBy(x: renderScale, y: renderScale)
        page.draw(with: .mediaBox, to: ctx)
        guard let image = ctx.makeImage() else { throw Failure(message: "cannot render page") }
        return image
    }
}
