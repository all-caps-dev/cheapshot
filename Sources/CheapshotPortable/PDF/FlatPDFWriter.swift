// Swift. Image-only PDF writer (CHE-54, CS-23a). Foundation only, so it builds on Windows.
//
// The output holds a catalog, a page tree and, per page, a page object, a one-line content
// stream and one DCTDecode image XObject, then a classic xref table and a trailer. Nothing else:
// no /Info, /Metadata, /ID, annotations, forms, fonts, actions or object streams, so the PDF has
// no text layer and no metadata. The same input always gives the same bytes.
//
// Fail closed: every page JPEG goes through MetadataScrubJPEG.strip(keepingICC: false) first, so
// Exif, XMP, thumbnails and any ICC profile from the encoder never land in the PDF (CHE-425), and
// a JPEG the scrubber does not fully understand is refused. Every page is checked before a byte is written, so a refusal never
// leaves a partial document.
import Foundation

public enum FlatPDFWriter {
    /// One output page: a JPEG and its page size in PDF points (1/72 inch).
    public typealias Page = (jpeg: Data, widthPt: Double, heightPt: Double)

    /// Smallest and largest page side the writer accepts, in points. 3 to 14 400 is the range
    /// the PDF specification gives viewers (ISO 32000-1, Annex C.2).
    public static let pageSideRange: ClosedRange<Double> = 3...14_400

    public enum WriteError: Error, Equatable, CustomStringConvertible {
        case emptyDocument
        case invalidPageSize(page: Int)
        case badJPEG(page: Int, MetadataScrubJPEG.ScrubError)
        case unsupportedComponents(page: Int, Int)
        case unsupportedColourTransform(page: Int)

        // `page` is the 0-based index into `pages`; the text numbers pages from 1, as the CLI does.
        // Page numbers and kinds only: never a byte of image content.
        public var description: String {
            switch self {
            case .emptyDocument: return "no pages"
            case .invalidPageSize(let p): return "page \(p + 1): size outside 3 to 14400 points"
            case .badJPEG(let p, let e): return "page \(p + 1): \(e)"
            case .unsupportedComponents(let p, let n): return "page \(p + 1): \(n) colour components (only 1 or 3)"
            case .unsupportedColourTransform(let p): return "page \(p + 1): colour stored as RGB, not YCbCr"
            }
        }
    }

    /// Builds the PDF. Throws `WriteError` for an empty list, a page size outside
    /// `pageSideRange`, a JPEG the scrubber refuses, a JPEG that is not grey or YCbCr colour.
    public static func write(pages: [Page]) throws -> Data {
        guard !pages.isEmpty else { throw WriteError.emptyDocument }

        // Check and prepare every page before writing anything.
        var prepared: [(jpeg: Data, frame: Frame, width: String, height: String)] = []
        for (index, page) in pages.enumerated() {
            guard let width = number(page.widthPt), let height = number(page.heightPt) else {
                throw WriteError.invalidPageSize(page: index)
            }
            let clean: Data
            // keepingICC: false (CHE-425): the one whole ICC profile plain strip keeps is up to
            // 8,192 bytes checked only for a size field and "acsp", so it would be a free channel
            // into the PDF. The image is DeviceRGB or DeviceGray, so the profile was never used.
            do { clean = try MetadataScrubJPEG.strip(page.jpeg, keepingICC: false) } catch let e as MetadataScrubJPEG.ScrubError {
                throw WriteError.badJPEG(page: index, e)
            }
            guard let frame = frameHeader(clean) else { throw WriteError.badJPEG(page: index, .missingFrame) }
            guard frame.components == 1 || frame.components == 3 else {
                // 4 components means CMYK, whose Adobe APP14 the scrubber drops: it would print wrong.
                throw WriteError.unsupportedComponents(page: index, frame.components)
            }
            if frame.components == 3, storesRGB(page.jpeg, frameIDs: frame.ids) {
                // The scrubber drops the Adobe APP14 that says "no YCbCr transform", so a viewer
                // would convert RGB samples as if they were YCbCr and print the wrong colours.
                throw WriteError.unsupportedColourTransform(page: index)
            }
            prepared.append((clean, frame, width, height))
        }

        // Object numbers: 1 catalog, 2 page tree, then per page: page, content, image.
        let objectCount = 2 + pages.count * 3
        var out = Data()
        var offsets: [Int] = []
        func text(_ s: String) { out.append(contentsOf: Array(s.utf8)) }
        func object(_ number: Int, _ body: () -> Void) {
            offsets.append(out.count)
            text("\(number) 0 obj\n")
            body()
            text("endobj\n")
        }

        // Header, then the comment with four high bytes that marks the file as binary.
        text("%PDF-1.4\n")
        out.append(contentsOf: [0x25, 0xE2, 0xE3, 0xCF, 0xD3, 0x0A])

        let pageNumbers = (0..<pages.count).map { 3 + $0 * 3 }
        object(1) { text("<< /Type /Catalog /Pages 2 0 R >>\n") }
        object(2) {
            let kids = pageNumbers.map { "\($0) 0 R" }.joined(separator: " ")
            text("<< /Type /Pages /Kids [\(kids)] /Count \(pages.count) >>\n")
        }
        for (index, page) in prepared.enumerated() {
            let n = pageNumbers[index]
            object(n) {
                text("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 \(page.width) \(page.height)] "
                     + "/Resources << /XObject << /Im1 \(n + 2) 0 R >> >> /Contents \(n + 1) 0 R >>\n")
            }
            // One line: scale the unit image square to the page box and draw it.
            let content = "q \(page.width) 0 0 \(page.height) 0 0 cm /Im1 Do Q\n"
            object(n + 1) {
                text("<< /Length \(content.utf8.count) >>\nstream\n\(content)endstream\n")
            }
            object(n + 2) {
                let colour = page.frame.components == 1 ? "DeviceGray" : "DeviceRGB"
                text("<< /Type /XObject /Subtype /Image /Width \(page.frame.width) /Height \(page.frame.height) "
                     + "/ColorSpace /\(colour) /BitsPerComponent 8 /Filter /DCTDecode /Length \(page.jpeg.count) >>\nstream\n")
                out.append(page.jpeg)
                text("\nendstream\n")
            }
        }

        // Classic xref: the free head entry, then one 20-byte entry per object.
        let xref = out.count
        text("xref\n0 \(objectCount + 1)\n0000000000 65535 f \n")
        for offset in offsets { text(pad10(offset) + " 00000 n \n") }
        text("trailer\n<< /Size \(objectCount + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n")
        return out
    }

    // MARK: - JPEG frame header

    struct Frame: Equatable { let width: Int; let height: Int; let components: Int; let ids: [UInt8] }

    /// Reads the SOF0 or SOF2 header from scrubbed JPEG bytes (the only frame types the scrubber
    /// keeps). Returns nil for anything else; the caller refuses the page.
    static func frameHeader(_ data: Data) -> Frame? {
        let b = [UInt8](data)
        var i = 2
        while i + 3 < b.count, b[i] == 0xFF {
            let marker = b[i + 1]
            if marker == 0xDA || marker == 0xD9 { return nil }
            let length = Int(b[i + 2]) << 8 | Int(b[i + 3])
            guard length >= 2, i + 2 + length <= b.count else { return nil }
            if marker == 0xC0 || marker == 0xC2 {
                // Payload: precision (1), height (2), width (2), component count (1).
                // Precision must be 8: the image dictionary says /BitsPerComponent 8.
                guard length >= 8, b[i + 4] == 8 else { return nil }
                let height = Int(b[i + 5]) << 8 | Int(b[i + 6])
                let width = Int(b[i + 7]) << 8 | Int(b[i + 8])
                let n = Int(b[i + 9])
                guard width > 0, height > 0, length >= 8 + 3 * n else { return nil }
                let ids = (0..<n).map { b[i + 10 + 3 * $0] }
                return Frame(width: width, height: height, components: n, ids: ids)
            }
            i += 2 + length
        }
        return nil
    }

    /// True when a 3-component JPEG holds RGB samples rather than YCbCr: its original bytes carry
    /// an Adobe APP14 whose transform flag is not 1 (YCbCr), or its components are named 'R',
    /// 'G', 'B'. Reads the input before scrubbing, because the scrubber drops APP14.
    /// Walks the segments the way the scrubber does (fill bytes skipped one at a time), and
    /// answers true (refuse) if the walk cannot reach the scan.
    static func storesRGB(_ original: Data, frameIDs: [UInt8]) -> Bool {
        if frameIDs == Array("RGB".utf8) { return true }
        let b = [UInt8](original)
        let adobe = Array("Adobe".utf8)
        var i = 2
        while i < b.count, b[i] == 0xFF {
            // Any number of FF fill bytes may come before the marker code (T.81 B.1.1.2).
            var m = i + 1
            while m < b.count && b[m] == 0xFF { m += 1 }
            guard m + 2 < b.count else { return true }
            let marker = b[m]
            if marker == 0xDA || marker == 0xD9 { return false }   // reached the scan: no RGB APP14
            let length = Int(b[m + 1]) << 8 | Int(b[m + 2])
            let end = m + 1 + length   // one past the segment
            guard length >= 2, end <= b.count else { return true }
            // APP14 payload (from m + 3): "Adobe", version (2), flags0 (2), flags1 (2), transform (1).
            if marker == 0xEE, length >= 2 + 12, Array(b[(m + 3)..<(m + 8)]) == adobe, b[m + 3 + 11] != 1 {
                return true
            }
            i = end
        }
        return true   // the walk stopped before the scan: cannot vouch for the colour, so refuse
    }

    // MARK: - Numbers

    /// A page side as a PDF number: at most four decimals, trailing zeros trimmed, never an
    /// exponent, and the same text in every locale (integer arithmetic, no formatter).
    /// Nil when the value is not finite or falls outside `pageSideRange`.
    static func number(_ value: Double) -> String? {
        guard value.isFinite, pageSideRange.contains(value) else { return nil }
        let scaled = Int((value * 10_000).rounded())
        var fraction = String(scaled % 10_000)
        fraction = String(repeating: "0", count: 4 - fraction.count) + fraction
        while fraction.hasSuffix("0") { fraction.removeLast() }
        return fraction.isEmpty ? "\(scaled / 10_000)" : "\(scaled / 10_000).\(fraction)"
    }

    private static func pad10(_ n: Int) -> String {
        let s = String(n)
        return String(repeating: "0", count: max(0, 10 - s.count)) + s
    }
}
