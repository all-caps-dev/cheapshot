import Foundation
import PDFKit
import CoreGraphics

/// Boxes from a PDF's text layer for every line a redaction rule would change, in the raster
/// pixel space of `PDFSource.renderCropBox`: top-left origin, `dpi / 72` scale, upright per
/// `/Rotate`. Vision misses pale or tiny text that the layer still holds, so the flattened-PDF
/// painter uses these beside its OCR boxes.
///
/// Boxes are unpadded: `Masker.paint` is the painter and adds the padding (`Masker.painted`), so
/// padding here would pad twice. Text in annotations and form fields is drawn by `renderCropBox`
/// but is not in `page.string`, so only OCR can box it. A line outside the crop box gives a box
/// outside the raster, which the painter clips.
enum PDFLayerBoxes {
    struct Result: Equatable {
        /// Unpadded, top-left origin, in the pixel space of PDFSource.renderCropBox at the same dpi.
        /// Reason is always .redacted. Paint with Masker.paint, which pads (Masker.painted).
        var boxes: [MaskBox]
        /// Hits that could not be given a box: a flagged line with empty or non-finite bounds, or a
        /// page whose text a rule changes while no line accounts for it. When this is above 0 a
        /// caller must refuse the page or paint all of it. 0 means every hit was given a box, not
        /// that the box covers the ink: bounds come from font metrics, so a Type3 font with a bad
        /// FontMatrix, glyphs drawn past their metrics or `Tz`/`Tc` scaling can put ink outside it.
        /// The flattened-PDF caller must still OCR-check the painted raster.
        var unplaced: Int
        /// Text-layer lines seen. 0 means no text layer (or none that could be selected), or bad
        /// input: a dpi that is not positive and finite, or an empty crop box, in which case the
        /// layer is not read at all. Either way a hit in `page.string` is counted in `unplaced`; a hit in
        /// annotation or form-field text never reaches this check, so only OCR can catch it.
        var layerLines: Int
    }

    /// Every text-layer line whose text a rule changes, alone, with its neighbours or as part of
    /// a span, as an unpadded box in `renderCropBox` pixels. See `Result` for what a caller must
    /// do with `unplaced` and `layerLines`.
    static func boxes(page: PDFPage, dpi: CGFloat, redactor: Redactor) -> Result {
        let string = page.string ?? ""
        var lines: [(text: String, rect: CGRect)] = []
        let crop = page.bounds(for: .cropBox)
        if dpi > 0, dpi.isFinite, crop.width > 0, crop.height > 0,
           let whole = page.selection(for: NSRange(location: 0, length: (string as NSString).length)) {
            let scale = dpi / 72
            let rotation = (((page.rotation % 360) + 360) % 360)
            for selection in whole.selectionsByLine() {
                // A line break inside a layer line is kept: `flagged` reads each piece between
                // breaks as a line of its own and boxes the whole layer line for a hit in any.
                let text = selection.string ?? ""
                guard text.contains(where: { !$0.isWhitespace }) else { continue }
                let b = selection.bounds(for: page)
                let usable = b.width > 0 && b.height > 0
                    && b.origin.x.isFinite && b.origin.y.isFinite && b.width.isFinite && b.height.isFinite
                // .zero marks "no usable bounds"; flagged counts such a line as unplaced if it is hit.
                lines.append((text, usable ? pixelRect(b, crop: crop, rotation: rotation, scale: scale) : .zero))
            }
        }
        return flagged(lines, pageString: string, redactor: redactor)
    }

    /// The pure half, no PDFKit. `rect` is already in raster pixels; `.zero` marks a line with no usable bounds.
    ///
    /// Line ends are read as ``LineEnds/lf(_:)`` reads text (CHE-842): `pageString` is folded to
    /// LF, and a layer line that holds a line break (PDFKit keeps a CR or LF that a font maps a
    /// glyph to) is read as its pieces between breaks, each its own line, as `PDFSource.textLines`
    /// splits the text it reads. A rule with a bare `\n` then matches across that break on both
    /// sides, where a break read as a space (or a CR kept) hid the value from the page and the
    /// layer alike, so the backstop saw no disagreement and nothing was boxed. A hit in any piece
    /// boxes the whole layer line once, and counts it once when it has no usable bounds.
    ///
    /// The break can sit where the page draws a space (a font maps its space glyph to CR LF), so
    /// a rule that stays on one line (`token: <hex>`, BEARER's `[ \t]+`) matched the line as
    /// drawn and no piece. When a layer line holds a break, the lines as drawn, each break read as
    /// a space as before CHE-842, are checked too and their hits added (Fable review).
    static func flagged(_ lines: [(text: String, rect: CGRect)], pageString: String, redactor: Redactor) -> Result {
        let pageString = LineEnds.lf(pageString)
        // Each piece's text and the layer line it came from; blank pieces are left out, as
        // `boxes` leaves out blank lines.
        var pieces: [(text: String, line: Int)] = []
        for (k, line) in lines.enumerated() {
            for piece in LineEnds.lf(line.text).split(separator: "\n", omittingEmptySubsequences: true)
            where piece.contains(where: { !$0.isWhitespace }) {
                pieces.append((String(piece), k))
            }
        }
        let texts = pieces.map(\.text)
        // 1. Masker.flag's checks (each line, the whole page, each neighbour pair, the code-fence
        // window), reused rather than copied. `flagged` returns line indexes directly (CHE-150),
        // so no index is read back from a rect. Confidence 1 with floor 0 never yields a
        // low-confidence entry, and only .redacted entries are kept anyway.
        let probe = texts.map { (text: $0, confidence: Float(1)) }
        var hit = Set(Masker.flagged(probe, redactor: redactor, minConfidence: 0)
            .filter { $0.reason == .redacted }.map(\.index))
        // 2. A rule that changes the line count (a match over 3 or more lines collapses into one
        // token), which flag skips: box every line between the unchanged head and tail. Between
        // two far-apart multi-line hits this over-covers, the safe direction.
        func countChangingHits(_ texts: [String], redacted: String) -> Set<Int> {
            let after = redacted.components(separatedBy: "\n")
            guard after.count != texts.count else { return [] }
            var top = 0
            while top < min(texts.count, after.count), texts[top] == after[top] { top += 1 }
            var bottom = 0
            let tailLimit = min(texts.count, after.count) - top
            while bottom < tailLimit, texts[texts.count - 1 - bottom] == after[after.count - 1 - bottom] { bottom += 1 }
            let last = texts.count - 1 - bottom
            return top <= last ? Set(top...last) : Set(texts.indices)
        }
        let layer = redactor.redact(texts.joined(separator: "\n"))
        hit.formUnion(countChangingHits(texts, redacted: layer.text))

        // Hits on the lines as drawn, by layer line, when any line holds a break: steps 1 and 2
        // again, so a rule of 3 or more lines across a break drawn as a space is boxed as it was
        // before CHE-842 (Neon review).
        var drawnHit = Set<Int>()
        if pieces.count != lines.count || lines.contains(where: { $0.text.contains(where: \.isNewline) }) {
            let drawn = lines.map { LineEnds.lf($0.text).replacingOccurrences(of: "\n", with: " ") }
            drawnHit = Set(Masker.flagged(drawn.map { (text: $0, confidence: Float(1)) }, redactor: redactor, minConfidence: 0)
                .filter { $0.reason == .redacted }.map(\.index))
            drawnHit.formUnion(countChangingHits(drawn, redacted: redactor.redact(drawn.joined(separator: "\n")).text))
        }

        // 3. A hit line with usable bounds gets a box; one without is counted, never dropped.
        // Hits so far are piece indexes; each layer line with a hit piece is boxed once.
        var boxes: [MaskBox] = []
        var unplaced = 0
        for i in Set(hit.map { pieces[$0].line }).union(drawnHit).sorted() {
            let r = lines[i].rect
            if r != .zero, r.width > 0, r.height > 0,
               r.origin.x.isFinite, r.origin.y.isFinite, r.width.isFinite, r.height.isFinite {
                boxes.append(MaskBox(rect: r, reason: .redacted))
            } else {
                unplaced += 1
            }
        }

        // 4. Backstop: the page text holds a hit the layer lines do not account for (the selection
        // disagrees with page.string, or holds less of it). Nothing can be boxed, so it counts.
        // Every hit in the joined layer text has hit a line in steps 1 and 2, so when either
        // text has a hit, the two redacted texts must agree once whitespace is removed. This
        // catches a page hit with no line hit, a second page hit beside a boxed one, and a hit
        // only partly boxed, where equal per-rule counts would hide it: a token whole in
        // page.string but split over two layer lines, or a two-line rule that pairs its cue with
        // a different line in the layer. A page whose layer reads in a different order than
        // page.string is refused only when it holds a hit, the safe direction.
        let page = redactor.redact(pageString)
        let anyHit = page.text != pageString || layer.text != texts.joined(separator: "\n")
        if anyHit, Self.withoutWhitespace(page.text) != Self.withoutWhitespace(layer.text) { unplaced += 1 }

        return Result(boxes: boxes, unplaced: unplaced, layerLines: lines.count)
    }

    /// The text with every whitespace character removed, so a line break in one text and a
    /// space (or nothing) in the other compare equal.
    static func withoutWhitespace(_ s: String) -> String {
        String(String.UnicodeScalarView(s.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }))
    }

    /// Maps a page-space rect (bottom-left origin, as PDFKit reports selection bounds) onto the
    /// raster `renderCropBox` produces: crop-box relative, top-left origin, scaled, and turned
    /// clockwise by `/Rotate`. A quarter turn swaps the axes, as `renderCropBox` sizes its
    /// bitmap from the turned crop box.
    static func pixelRect(_ rect: CGRect, crop: CGRect, rotation: Int, scale: CGFloat) -> CGRect {
        let x0 = rect.minX - crop.minX, x1 = rect.maxX - crop.minX
        let y0 = rect.minY - crop.minY, y1 = rect.maxY - crop.minY
        let w = crop.width, h = crop.height
        func map(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            switch rotation {
            case 90:  return CGPoint(x: y * scale, y: x * scale)
            case 180: return CGPoint(x: (w - x) * scale, y: y * scale)
            case 270: return CGPoint(x: (h - y) * scale, y: (w - x) * scale)
            default:  return CGPoint(x: x * scale, y: (h - y) * scale)
            }
        }
        let corners = [map(x0, y0), map(x0, y1), map(x1, y0), map(x1, y1)]
        let xs = corners.map(\.x), ys = corners.map(\.y)
        return CGRect(x: xs.min() ?? 0, y: ys.min() ?? 0,
                      width: (xs.max() ?? 0) - (xs.min() ?? 0),
                      height: (ys.max() ?? 0) - (ys.min() ?? 0))
    }
}
