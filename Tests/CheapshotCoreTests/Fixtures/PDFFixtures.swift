// Swift. CHE-80 (CS-63): PDF fixtures for the Redact.pdf tests that are awkward to build inline.
//
//   picture(_:widthPt:heightPt:)  a bitmap of a line of text, so a page can carry a key with no
//                                 text layer (only OCR could find it).
//   cardPage(in:)                 the card's page: ordinary lines, a layer key, a pale layer key
//                                 and a picture-only key, written by CoreGraphics.
//   carryOverCanaryPDF()          a hand-written PDF whose source holds an embedded file (an
//                                 attachment annotation and the EmbeddedFiles name tree), document
//                                 JavaScript, an /OpenAction script, a form field and an Info
//                                 dictionary, each carrying a canary string. PDFKit cannot add
//                                 most of these, so the bytes are written out by hand.
//
// The fake key is built from parts and is not a real credential. Canary strings are made up.
import XCTest
import CoreGraphics
import CoreText
@testable import CheapshotCore

enum PDFFixtures {
    typealias T = RedactPDFTests

    /// A bitmap of `text` (Menlo, black on white, 2 px per point) and its glyph bounds in bitmap
    /// pixels, bottom-left origin.
    static func picture(_ text: String, widthPt: CGFloat, heightPt: CGFloat) throws -> (image: CGImage, ink: CGRect) {
        let w = Int(widthPt * 2), h = Int(heightPt * 2)
        let ctx = try RedactEngineTests.context(w, h)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let font = CTFontCreateWithName("Menlo" as CFString, 24, nil)
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: text, attributes: [kCTFontAttributeName as NSAttributedString.Key: font]))
        let origin = CGPoint(x: 12, y: 18)
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.textPosition = origin
        CTLineDraw(line, ctx)
        let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds).offsetBy(dx: origin.x, dy: origin.y)
        return (try XCTUnwrap(ctx.makeImage()), ink)
    }

    /// The card's page, as `cardPage` builds it, and where each key sits in page space.
    struct Card {
        var data: Data
        var media: CGRect
        var layerKey: T.Line
        var paleKey: T.Line
        /// The token part of the picture-only key's ink in page points (the words before it may be
        /// left alone).
        var pictureToken: CGRect
    }

    /// One US Letter page: the two ordinary lines, a key in the text layer, a key in pale grey
    /// (0.85, faint enough that OCR may miss it, still in the text layer), and a key drawn only as
    /// a picture (no text layer, so only OCR can find it).
    static func cardPage(in dir: URL) throws -> Card {
        let layerKey = T.keyLine(y: 640)
        let paleKey = T.keyLine(y: 600, grey: 0.85)
        let pictureRect = CGRect(x: 72, y: 520, width: 468, height: 30)
        let pic = try picture("token " + T.key, widthPt: pictureRect.width, heightPt: pictureRect.height)

        let url = dir.appendingPathComponent("card-\(UUID().uuidString).pdf")
        var media = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &media, nil))
        ctx.beginPDFPage(nil)
        for line in T.normalLines + [layerKey, paleKey] {
            let font = CTFontCreateWithName("Helvetica" as CFString, line.size, nil)
            // CoreText draws in its own foreground colour (black) unless told to use the context's,
            // so without this the pale key would be drawn black.
            let attr = NSAttributedString(string: line.text, attributes: [kCTFontAttributeName as NSAttributedString.Key: font,
                                                                          kCTForegroundColorFromContextAttributeName as NSAttributedString.Key: true])
            ctx.setFillColor(CGColor(gray: line.grey, alpha: 1))
            ctx.textPosition = CGPoint(x: line.x, y: line.y)
            CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
        }
        ctx.draw(pic.image, in: pictureRect)
        ctx.endPDFPage()
        ctx.closePDF()

        // The picture's ink, bitmap pixels (2 per point) to page points; the token is its right
        // two thirds.
        let ink = CGRect(x: pictureRect.minX + pic.ink.minX / 2, y: pictureRect.minY + pic.ink.minY / 2,
                         width: pic.ink.width / 2, height: pic.ink.height / 2)
        let token = CGRect(x: ink.minX + ink.width / 3, y: ink.minY, width: ink.width * 2 / 3, height: ink.height)
        return Card(data: try Data(contentsOf: url), media: media, layerKey: layerKey, paleKey: paleKey, pictureToken: token)
    }

    /// Every string the carry-over fixture plants. None may appear in a redacted copy's bytes.
    static let carryOverCanaries = [
        "CanaryAttachNoteXq", "canary-attach-xq.txt", "CanaryAttachmentBodyXq",   // attachment
        "CanaryScriptXq", "CanaryOpenXq", "CanaryJSNameXq",                       // JavaScript
        "CanaryFieldXq", "CanaryValueXq",                                         // form field
        "CanaryTitleXq", "CanaryProducerXq",                                      // Info
    ]

    /// PDF names whose presence in a copy would mean a source structure came through.
    static let carryOverNames = ["/EmbeddedFile", "/FileAttachment", "/JavaScript", "/JS", "/OpenAction",
                                 "/AcroForm", "/Widget", "/AA", "/Names"]

    /// `data` with every stream body (the bytes between `stream` and `endstream`) left out, so a
    /// search for a short name looks only at the PDF's objects, not at binary image data.
    static func outsideStreams(_ data: Data) -> Data {
        let open = Data("stream".utf8), close = Data("endstream".utf8)
        var out = Data()
        var at = data.startIndex
        while at < data.endIndex, let start = data.range(of: open, in: at..<data.endIndex) {
            // "endstream" also ends in "stream": a match that is the tail of one is not an opener.
            if start.lowerBound - data.startIndex >= 3, data[(start.lowerBound - 3)..<start.lowerBound] == Data("end".utf8) {
                out.append(data[at..<start.upperBound]); at = start.upperBound; continue
            }
            out.append(data[at..<start.upperBound])
            guard let end = data.range(of: close, in: start.upperBound..<data.endIndex) else { return out }
            at = end.lowerBound
        }
        out.append(data[at..<data.endIndex])
        return out
    }

    /// A one-page PDF 1.7, written byte by byte, with a real text layer (Helvetica, the two
    /// ordinary lines) and every structure in `carryOverCanaries`. The xref offsets are computed,
    /// so PDFKit opens it without repair.
    static func carryOverCanaryPDF() -> Data {
        let content = """
        BT /F1 14 Tf 72 720 Td (Quarterly revenue grew twelve percent) Tj ET
        BT /F1 14 Tf 72 690 Td (Operating costs fell by three percent) Tj ET
        """
        let attachment = "CanaryAttachmentBodyXq"
        let objects = [
            // 1 Catalog: the EmbeddedFiles and JavaScript name trees, an /OpenAction script, a form.
            "<< /Type /Catalog /Pages 2 0 R /Names << /EmbeddedFiles << /Names [(canary-attach-xq.txt) 7 0 R] >>"
                + " /JavaScript << /Names [(CanaryJSNameXq) 9 0 R] >> >> /OpenAction 12 0 R"
                + " /AcroForm << /Fields [10 0 R] >> >>",
            // 2 Pages
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            // 3 Page: an attachment annotation, a form widget, and a page-open script (/AA /O).
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 4 0 R >> >>"
                + " /Contents 5 0 R /Annots [6 0 R 10 0 R] /AA << /O 9 0 R >> >>",
            // 4 Font
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
            // 5 Contents
            "<< /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream",
            // 6 FileAttachment annotation
            "<< /Type /Annot /Subtype /FileAttachment /Rect [72 500 92 520] /FS 7 0 R /Contents (CanaryAttachNoteXq) >>",
            // 7 File specification
            "<< /Type /Filespec /F (canary-attach-xq.txt) /UF (canary-attach-xq.txt) /EF << /F 8 0 R >> >>",
            // 8 Embedded file
            "<< /Type /EmbeddedFile /Length \(attachment.utf8.count) >>\nstream\n\(attachment)\nendstream",
            // 9 Document and page-open JavaScript
            "<< /Type /Action /S /JavaScript /JS (app.alert\\('CanaryScriptXq'\\)) >>",
            // 10 Text field widget
            "<< /Type /Annot /Subtype /Widget /FT /Tx /T (CanaryFieldXq) /V (CanaryValueXq) /Rect [72 400 272 424] /P 3 0 R >>",
            // 11 Info
            "<< /Title (CanaryTitleXq) /Producer (CanaryProducerXq) >>",
            // 12 Open action script
            "<< /Type /Action /S /JavaScript /JS (app.alert\\('CanaryOpenXq'\\)) >>",
        ]
        var out = "%PDF-1.7\n"
        var offsets: [Int] = []
        for (i, body) in objects.enumerated() {
            offsets.append(out.utf8.count)
            out += "\(i + 1) 0 obj\n\(body)\nendobj\n"
        }
        let xref = out.utf8.count
        out += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for o in offsets { out += String(format: "%010d 00000 n \n", o) }
        out += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R /Info 11 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
        return Data(out.utf8)
    }
}
