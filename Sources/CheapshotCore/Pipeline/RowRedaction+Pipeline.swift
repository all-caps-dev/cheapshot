import Foundation
import CoreGraphics

// Swift. CHE-816: the text path's redaction, with boxes OCR split on one row read together.
// The work is `RowRedaction` (CheapshotPortable); these two wrappers only turn a screenshot's or
// a PDF's lines into the text and the per-line boxes it needs, and honour `.raw`.
extension Pipeline {

    /// The redacted `Layout.text(lines)`: the page pass, then the row pass, then (for a banded
    /// read) the alternates pass. `.raw` is the text as read with an empty report.
    static func redactRows(_ lines: [RenderedLine], alternates: [OCRLine] = [],
                           with redaction: Redaction) -> (text: String, report: RedactionReport) {
        switch redaction {
        case .raw: return (Layout.text(lines), RedactionReport())
        case .redact(let redactor): return RowRedaction.redact(lines, alternates: alternates, with: redactor)
        }
    }

    /// The redacted `PDFSource.text(of: document)`, with the row pass inside each page. A page
    /// marker, the blank line between pages and an empty page's one blank line have no box, so
    /// a row never runs across them.
    static func redactRows(document: PDFDocumentResult, with redaction: Redaction) -> (text: String, report: RedactionReport) {
        let text = PDFSource.text(of: document)
        guard case .redact(let redactor) = redaction else { return (text, RedactionReport()) }
        // One entry per line of `text`, in the order `PDFSource.text(of:)` writes them.
        var boxes: [CGRect?] = []
        for (i, page) in document.pages.enumerated() {
            if i > 0 { boxes.append(nil) }               // the blank line from "\n\n"
            boxes.append(nil)                            // "--- page N ---"
            let parts = Layout.textParts(page.lines)
            if parts.isEmpty { boxes.append(nil) }       // an empty page still prints one line
            boxes += parts.map { p in p.line.map { page.lines[$0].bbox } }
        }
        return RowRedaction.redact(text, boxes: boxes, with: redactor)
    }
}
