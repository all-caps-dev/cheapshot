// Swift. Redact.pdf (CHE-79, CS-62; CLI parity plan section 4.2): a PDF's bytes in, a flattened
// redacted copy's bytes out (one JPEG per page, no text layer, nothing else), or a refusal that
// names the first page that could not be cleared.
//
// All or nothing: no page is written until every selected page has passed, and nothing partial
// is ever returned. Before any page is drawn: rules, size, parse, locked, page count, range,
// page cap. Then for each selected page:
//   1. Render the crop box, turned per `/Rotate`, at the DPI (`PDFSource.renderCropBox`). nil, or
//      a raster that is not the turned crop box at that scale, is a failure: never "nothing to paint".
//   2. Box the text layer's hits (`PDFLayerBoxes`). A hit with no box refuses the page.
//   3. Paint those boxes onto the raster, then hand the painted page to `Redact.image` as an
//      opaque PNG, with the PDF's floor, policy and JPEG quality. The layer boxes are painted
//      here and not passed to the engine as boxes: the engine's unread gate keys on "no boxes",
//      and boxes it did not find itself must not turn an unread page into a written one.
//   4. A refusal stops the document there. A written page's bytes are decoded and every layer
//      box is proved black in them (`Verify.unpaintedCount`), or the page is refused.
// Then the pages go to `FlatPDFWriter`, the file must pass `FlatPDFCheck`, and PDFKit must read
// it back with the same page count and sizes, no text and no annotations.
//
// Results and errors carry counts, page numbers and reason codes only, never recognized text.
import Foundation
import CoreGraphics
import ImageIO
import PDFKit
import CryptoKit
import UniformTypeIdentifiers
import CheapshotPortable

extension Redact {

    // MARK: - Options

    public struct PDFOptions: Equatable {
        /// The OCR confidence floor, as in `Options`: the engine can only raise it.
        public var minConfidence: Float = RedactDefaults.minConfidence
        /// The raster resolution. Must be in `PDFOptions.dpiRange`.
        public var dpi: Double = 144
        /// Each page's JPEG quality. Must be in `RedactDefaults.qualityRange`.
        public var quality: Double = 0.85
        /// The most pages one run may draw, counted over the selected pages.
        public var maxPages: Int = 200
        /// 1-based, inclusive. nil means every page.
        public var pages: ClosedRange<Int>?
        public var policy: RedactPolicy = .redact
        public init() {}

        public static let dpiRange: ClosedRange<Double> = 36...600
    }

    // MARK: - Results

    /// Status "failed": no bytes exist. Never carries recognized text.
    public enum PDFFailure: Error, Equatable, CustomStringConvertible {
        case missing, unreadable, tooLarge
        /// Read, but its bytes are not a PDF's (`pdfBytes`).
        case notPDF
        /// The document needs a password to open.
        case locked
        /// More selected pages than `maxPages`.
        case overPageCap(pages: Int, cap: Int)
        /// The asked range is not inside 1...count.
        case pageRange(ClosedRange<Int>, count: Int)
        /// The redactor has no rules, or a rule that did not compile.
        case unusableRules
        /// An option out of range (the option's name only).
        case badOption(String)
        /// The engine threw on this page.
        case page(Int, Redact.Failure)
        /// No raster for this page, or one that is not the crop box's size.
        case render(page: Int)
        /// The writer could not make the file.
        case write(String)
        /// The written file failed the allowlist check or the read-back.
        case check(String)

        public var reason: String {
            switch self {
            case .missing: return "missing"
            case .unreadable, .notPDF, .render: return "unreadable"
            case .tooLarge: return "too_large"
            case .locked: return "locked_pdf"
            case .overPageCap: return "over_page_cap"
            case .pageRange, .unusableRules, .badOption: return "usage"
            case .page(_, let failure): return failure.reason
            case .write, .check: return "encode"
            }
        }

        public var description: String {
            switch self {
            case .missing: return "no such file"
            case .unreadable, .notPDF: return "not a PDF this engine can read"
            case .tooLarge: return "the PDF is over the size limit (\(Redact.maxInputBytes / (1024 * 1024)) MB)"
            case .locked: return "the PDF is password protected"
            case .overPageCap(let pages, let cap):
                return "\(pages) pages is over the \(cap)-page limit; choose fewer with --pages"
            case .pageRange(let range, let count):
                return "pages \(range.lowerBound)-\(range.upperBound) are not in this \(count)-page PDF"
            case .unusableRules: return "the rules redact nothing (none given, or one did not compile), so no copy is made"
            case .badOption(let name): return "\(name) is out of range"
            case .page(let n, let failure): return "page \(n): \(failure.description)"
            case .render(let n): return "page \(n) could not be drawn"
            case .write(let why): return "could not write the PDF: \(why)"
            case .check(let why): return "the written PDF failed its check: \(why)"
            }
        }
    }

    /// What happened on one written page. Counts and codes only.
    public struct PDFPageReport: Equatable {
        /// 1-based page number in the source.
        public let n: Int
        /// Every box painted on the page: the engine's plus the text layer's.
        public let boxCount: Int
        /// Boxes from the text layer alone.
        public let layerBoxes: Int
        public let reason: WrittenReason
        public let ocrStatus: OCR.Status
        public let rounds: Int
        public var blank: Bool { reason == .blank }
    }

    /// A written copy. Made in one place, after every page and the file checks passed.
    public struct PDFCopy {
        public let data: Data
        /// Pages in the source.
        public let pageCount: Int
        /// The source page numbers the copy holds, in order.
        public let pagesWritten: [Int]
        public let dpi: Double
        public let pages: [PDFPageReport]
        public var sha256: String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

        fileprivate init(data: Data, pageCount: Int, pagesWritten: [Int], dpi: Double, pages: [PDFPageReport]) {
            self.data = data; self.pageCount = pageCount; self.pagesWritten = pagesWritten
            self.dpi = dpi; self.pages = pages
        }
    }

    /// Nothing was written: `page` is the first page that could not be cleared.
    public struct PDFRefusal: Equatable {
        public let page: Int
        public let reason: RefusedReason
        public let pageCount: Int
    }

    public enum PDFResult { case written(PDFCopy), refused(PDFRefusal) }

    // MARK: - Seams

    /// The text-layer boxer. A test seam, swapped and restored; production never sets it.
    nonisolated(unsafe) static var layerBoxer: (PDFPage, CGFloat, Redactor) -> PDFLayerBoxes.Result = {
        PDFLayerBoxes.boxes(page: $0, dpi: $1, redactor: $2)
    }

    /// The file writer. A test seam, swapped and restored; production never sets it.
    nonisolated(unsafe) static var pdfWriter: ([FlatPDFWriter.Page]) throws -> Data = {
        try FlatPDFWriter.write(pages: $0)
    }

    // MARK: - Entry points

    /// `progress` is called with (pages done, pages selected) after each page passes.
    public static func pdf(data: Data, redactor: Redactor, options: PDFOptions = PDFOptions(),
                           progress: ((Int, Int) -> Void)? = nil) throws -> PDFResult {
        try pdf(data: data, redactor: redactor, options: options, ocr: { _ in .live }, limits: .standard, progress: progress)
    }

    /// Reads the file once (a regular file, size checked first), then runs `pdf(data:)`.
    public static func pdf(url: URL, redactor: Redactor, options: PDFOptions = PDFOptions(),
                           progress: ((Int, Int) -> Void)? = nil) throws -> PDFResult {
        guard !redactor.rules.isEmpty, redactor.compileFailures.isEmpty else { throw PDFFailure.unusableRules }
        return try pdf(data: try readPDF(url), redactor: redactor, options: options, progress: progress)
    }

    private static func readPDF(_ url: URL) throws -> Data {
        do {
            return try readFile(url, limit: Limits.standard.maxInputBytes)
        } catch let failure as Failure {
            switch failure {
            case .missing: throw PDFFailure.missing
            case .tooLarge: throw PDFFailure.tooLarge
            default: throw PDFFailure.unreadable
            }
        }
    }

    /// The file's bytes, read once and unchanged, when they are a PDF: what `cheapshot allow` copies.
    /// A PDF may have a few bytes before its header, which ImageIO then gives no type, so the header
    /// is looked for in the first 1,024. An image under a `.pdf` name is refused, since a whole copy
    /// would keep its location and camera metadata.
    public static func pdfBytes(path: String) throws -> Data {
        let data = try readPDF(URL(fileURLWithPath: path))
        let type = CGImageSourceCreateWithData(data as CFData, nil).flatMap(CGImageSourceGetType).map { $0 as String }
        guard data.prefix(1024).range(of: Data("%PDF-".utf8)) != nil,
              type == nil || type == ImageLoader.pdfTypeIdentifier else { throw PDFFailure.notPDF }
        return data
    }

    /// The composition. Tests inject stub OCR (per 1-based page number) and smaller limits here.
    static func pdf(data: Data, redactor: Redactor, options: PDFOptions, ocr: (Int) -> RedactOCR,
                    limits: Limits = .standard, progress: ((Int, Int) -> Void)? = nil) throws -> PDFResult {
        // Before anything is drawn, in this order.
        guard !redactor.rules.isEmpty, redactor.compileFailures.isEmpty else { throw PDFFailure.unusableRules }
        guard options.dpi.isFinite, PDFOptions.dpiRange.contains(options.dpi) else { throw PDFFailure.badOption("dpi") }
        guard options.quality.isFinite, RedactDefaults.qualityRange.contains(options.quality) else {
            throw PDFFailure.badOption("quality")
        }
        guard options.maxPages > 0 else { throw PDFFailure.badOption("maxPages") }
        guard data.count <= limits.maxInputBytes else { throw PDFFailure.tooLarge }
        guard !data.isEmpty, let doc = PDFDocument(data: data) else { throw PDFFailure.unreadable }
        guard !doc.isLocked else { throw PDFFailure.locked }
        let count = doc.pageCount
        guard count > 0 else { throw PDFFailure.unreadable }
        let range = options.pages ?? 1...count
        guard range.lowerBound >= 1, range.upperBound <= count else { throw PDFFailure.pageRange(range, count: count) }
        guard range.count <= options.maxPages else { throw PDFFailure.overPageCap(pages: range.count, cap: options.maxPages) }

        let dpi = CGFloat(options.dpi)
        let scale = dpi / 72
        var engineOptions = Options()
        engineOptions.minConfidence = options.minConfidence
        engineOptions.quality = options.quality
        engineOptions.output = .fixed(.jpeg)
        engineOptions.policy = options.policy

        var written: [FlatPDFWriter.Page] = []
        var reports: [PDFPageReport] = []
        for n in range {
            guard let page = doc.page(at: n - 1) else { throw PDFFailure.render(page: n) }

            // 1. The crop box, turned, at the DPI. The size gate is the crop box's own arithmetic,
            // so a raster of any other box (the media box, an unturned page) fails here.
            let crop = page.bounds(for: .cropBox)
            let quarterTurned = (((page.rotation % 360) + 360) % 360) % 180 == 90
            let widthPt = Double(quarterTurned ? crop.height : crop.width)
            let heightPt = Double(quarterTurned ? crop.width : crop.height)
            guard let raster = PDFSource.renderCropBox(page: page, dpi: dpi),
                  raster.width == Int((CGFloat(widthPt) * scale).rounded()),
                  raster.height == Int((CGFloat(heightPt) * scale).rounded()) else {
                throw PDFFailure.render(page: n)
            }

            // 2. The text layer's hits. One the boxer could not place refuses the page.
            let layer = layerBoxer(page, dpi, redactor)
            guard layer.unplaced == 0 else {
                return .refused(PDFRefusal(page: n, reason: .verifyFailed, pageCount: count))
            }

            // 3. Paint them, then let the engine read, paint and verify the rest.
            let source: Data
            do {
                source = try opaquePNG(try Masker.paint(raster, boxes: layer.boxes))
            } catch {
                throw PDFFailure.render(page: n)
            }
            let result: Result
            do {
                result = try image(data: source, redactor: redactor, options: engineOptions, ocr: ocr(n), limits: limits)
            } catch let failure as Failure {
                throw PDFFailure.page(n, failure)
            }

            // The layer boxes that land on the raster. A hit outside the crop box is clipped away
            // by the painter and is not counted as painted.
            let painted = layer.boxes.filter { !Masker.painted($0.rect, width: raster.width, height: raster.height).isEmpty }

            // 4. A refusal stops the document, with one exception below. A written page proves the
            // layer paint survived encoding.
            let out: (data: Data, engineBoxes: Int, reason: WrittenReason, ocrStatus: OCR.Status, rounds: Int)
            switch result {
            case .refused(let refusal):
                // A page whose only text was layer hits reaches the engine as black bars on a plain
                // page, which reads nothing: row 1, unread. It is written only when everything
                // outside the painted boxes is one colour, and then drawn from scratch.
                guard refusal.reason == .unread, !painted.isEmpty else {
                    return .refused(PDFRefusal(page: n, reason: refusal.reason, pageCount: count))
                }
                let drawn: Data?
                do {
                    drawn = try hitsOnly(raster, painted: painted, quality: ImageEncoder.clamped(options.quality))
                } catch ImageEncoder.Failure.metadataCheck {
                    return .refused(PDFRefusal(page: n, reason: .metadataCheckFailed, pageCount: count))
                } catch {
                    throw PDFFailure.page(n, .encode(String(describing: error)))
                }
                guard let drawn else { return .refused(PDFRefusal(page: n, reason: refusal.reason, pageCount: count)) }
                out = (drawn, 0, .masked, .empty, 1)
            case .written(let copy):
                guard copy.format == .jpeg, copy.width == raster.width, copy.height == raster.height else {
                    return .refused(PDFRefusal(page: n, reason: .verifyFailed, pageCount: count))
                }
                out = (copy.data, copy.boxes.count, painted.isEmpty ? copy.reason : .masked, copy.ocrStatus, copy.rounds)
            }
            guard let decoded = Verify.decode(out.data, width: raster.width, height: raster.height).image,
                  Verify.unpaintedCount(in: decoded, painted: painted, format: .jpeg) == 0 else {
                return .refused(PDFRefusal(page: n, reason: .verifyFailed, pageCount: count))
            }
            written.append((jpeg: out.data, widthPt: widthPt, heightPt: heightPt))
            reports.append(PDFPageReport(n: n, boxCount: out.engineBoxes + painted.count, layerBoxes: painted.count,
                                         reason: out.reason, ocrStatus: out.ocrStatus, rounds: out.rounds))
            progress?(reports.count, range.count)
        }

        // The file: written, allowlist-checked, read back.
        let bytes: Data
        do {
            bytes = try pdfWriter(written)
        } catch {
            throw PDFFailure.write(String(describing: error))
        }
        if let violation = FlatPDFCheck.check(bytes).first { throw PDFFailure.check(violation.description) }
        try readBack(bytes, sizes: written.map { ($0.widthPt, $0.heightPt) })
        return .written(PDFCopy(data: bytes, pageCount: count, pagesWritten: Array(range), dpi: options.dpi, pages: reports))
    }

    // MARK: - Helpers

    /// The copy of a page whose only content is its painted text-layer hits, or nil when anything
    /// else is on it. Every pixel outside the painted boxes must pass BlankCheck; the copy is then
    /// drawn from scratch, that one colour plus opaque black boxes, so no source pixel reaches it
    /// and no OCR read has to vouch for it (text a level off the background, under BlankCheck's
    /// tolerance, is not carried either). Encoded through the engine's encoder seam, which runs the
    /// metadata check.
    static func hitsOnly(_ raster: CGImage, painted: [MaskBox], quality: Double) throws -> Data? {
        let w = raster.width, h = raster.height
        // Padded and clipped, top-left origin, as Masker paints and Verify proves them.
        let areas = painted.map { Masker.painted($0.rect, width: w, height: h) }.filter { !$0.isEmpty }
        guard !areas.isEmpty, var rgba = ImageEncoder.premultipliedBytes(raster), rgba.count == w * h * 4 else { return nil }
        var inside = [Bool](repeating: false, count: w * h)
        for a in areas {
            for y in Int(a.minY)..<Int(a.maxY) {
                for x in Int(a.minX)..<Int(a.maxX) { inside[y * w + x] = true }
            }
        }
        // The background is the first pixel outside every box; a page that is all boxes has none.
        guard let first = inside.firstIndex(of: false) else { return nil }
        let bg = Array(rgba[(first * 4)..<(first * 4 + 4)])
        for i in 0..<(w * h) where inside[i] { rgba.replaceSubrange((i * 4)..<(i * 4 + 4), with: bg) }
        guard BlankCheck.isBlank(rgba: rgba, width: w, height: h) else { return nil }

        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw Failure.encode("cannot create a \(w)x\(h) canvas")
        }
        ctx.setFillColor(CGColor(colorSpace: space, components: [CGFloat(bg[0]) / 255, CGFloat(bg[1]) / 255, CGFloat(bg[2]) / 255, 1])
                         ?? CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        guard let plain = ctx.makeImage() else { throw Failure.encode("cannot make the page image") }
        return try encoder(try Masker.paint(plain, boxes: painted), .jpeg, quality)
    }

    /// An opaque 8-bit sRGB PNG of `image`, no metadata: the engine's input, so it sees no alpha
    /// and runs no transparency passes. ImageIO directly, not the encoder seam.
    static func opaquePNG(_ image: CGImage) throws -> Data {
        let w = image.width, h = image.height
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw Failure.encode("cannot create a \(w)x\(h) canvas")
        }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .none
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let out = NSMutableData()
        guard let flat = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else {
            throw Failure.encode("cannot make the page image")
        }
        CGImageDestinationAddImage(dest, flat, nil)
        guard CGImageDestinationFinalize(dest) else { throw Failure.encode("cannot make the page image") }
        return out as Data
    }

    /// PDFKit's read of the written file: same pages and sizes, no text, no annotations.
    static func readBack(_ bytes: Data, sizes: [(Double, Double)]) throws {
        guard let doc = PDFDocument(data: bytes), !doc.isLocked else { throw PDFFailure.check("PDFKit cannot read it back") }
        guard doc.pageCount == sizes.count else { throw PDFFailure.check("page count changed") }
        for (i, size) in sizes.enumerated() {
            guard let page = doc.page(at: i) else { throw PDFFailure.check("page \(i + 1) missing") }
            guard (page.string ?? "").isEmpty else { throw PDFFailure.check("page \(i + 1) has text") }
            guard page.annotations.isEmpty else { throw PDFFailure.check("page \(i + 1) has annotations") }
            let box = page.bounds(for: .mediaBox)
            guard page.rotation == 0, abs(Double(box.width) - size.0) < 0.01, abs(Double(box.height) - size.1) < 0.01 else {
                throw PDFFailure.check("page \(i + 1) size changed")
            }
        }
    }
}
