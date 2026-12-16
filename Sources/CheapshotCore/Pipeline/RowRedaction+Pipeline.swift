import Foundation
import CoreGraphics

// Swift. CHE-816: the text path's redaction, with boxes OCR split on one row read together.
// The work is `RowRedaction` (CheapshotPortable); these two wrappers only turn a screenshot's or
// a PDF's lines into the text and the per-line boxes it needs, and honour `.raw`.
extension Pipeline {

    /// The redacted `Layout.text(lines)`: the page pass, then the row pass, then (for a banded
    /// read) the alternates pass, then the rows a ``` fence line sits inside (CHE-864). `.raw` is
    /// the text as read with an empty report.
    static func redactRows(_ lines: [RenderedLine], alternates: [OCRLine] = [],
                           with redaction: Redaction) -> (text: String, report: RedactionReport) {
        redactRowsReadings(lines, alternates: alternates, with: redaction).crossed
    }

    /// The same, as both readings (`RowRedaction.readings`): `plain` without the crossing pass and
    /// the passes after it (CHE-865, CHE-872/882), for a caller to decide on, and `crossed`, to
    /// print. `.raw` gives the text as read twice.
    static func redactRowsReadings(_ lines: [RenderedLine], alternates: [OCRLine] = [], with redaction: Redaction)
        -> (plain: RowRedaction.Reading, crossed: RowRedaction.Reading) {
        switch redaction {
        case .raw:
            let raw = (text: Layout.text(lines), report: RedactionReport())
            return (raw, raw)
        case .redact(let redactor): return RowRedaction.readings(lines, alternates: alternates, with: redactor)
        }
    }

    /// The redacted `PDFSource.text(of: document)`, with the row pass inside each page. A page
    /// marker, the blank line between pages and an empty page's one blank line have no box, so
    /// a row never runs across them. A ``` fence line inside a page has no box either, but it is
    /// named as a fence, so a row on its page is also read across it (CHE-864).
    static func redactRows(document: PDFDocumentResult, with redaction: Redaction) -> (text: String, report: RedactionReport) {
        let text = PDFSource.text(of: document)
        guard case .redact(let redactor) = redaction else { return (text, RedactionReport()) }
        // One entry per line of `text`, in the order `PDFSource.text(of:)` writes them.
        var boxes: [CGRect?] = []
        var fences = Set<Int>()
        for (i, page) in document.pages.enumerated() {
            if i > 0 { boxes.append(nil) }               // the blank line from "\n\n"
            boxes.append(nil)                            // "--- page N ---"
            let parts = Layout.textParts(page.lines)
            if parts.isEmpty { boxes.append(nil) }       // an empty page still prints one line
            for p in parts {
                if p.line == nil { fences.insert(boxes.count) }
                boxes.append(p.line.map { page.lines[$0].bbox })
            }
        }
        return RowRedaction.redact(text, boxes: boxes, fences: fences, with: redactor)
    }
}
