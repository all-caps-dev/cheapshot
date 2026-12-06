// Swift. CHE-67 (CS-43): verify the bytes that will be written, not the canvas they came from.
//
// Fail-closed rules from the redact engine plan:
//   19. Verify decodes the encoded bytes. A painted rectangle that is not black in those bytes is
//       verify_failed at once, before any OCR.
//   20. A re-read hit counts as covered only by a rectangle that passed that pixel proof.
//       The re-read is Masker's passes plus its CHE-152 floor read (`RedactOCR.live`), so a faint
//       line inside paint cannot hide a hit the text output page would show.
//   21. The decoded image must be the canvas size, with exactly one frame.
//
// A re-read that comes back blank (a cold Vision) returns `.clean(lineCount: 0)`. Verify alone
// cannot tell that from a clean page, so the engine never trusts `.clean` on its own: it checks the
// line count against preflight first (`Redact.rereadLostLines`, which refuses as re_read_unread).
import CoreGraphics
import Foundation
import ImageIO
import CheapshotPortable

enum Verify {
    enum Result: Equatable {
        /// These exact bytes may be written.
        case clean(lineCount: Int)
        /// New risky text outside every painted rectangle: paint it and go round again.
        case fresh([MaskBox], lineCount: Int)
        /// This many painted rectangles are not opaque black in the bytes: verify_failed.
        case unpainted(count: Int)
        /// The bytes do not decode, decode at another size, or hold more than one frame: verify_failed.
        case undecodable, wrongSize, extraFrames

        /// No new risky text and every rectangle proven. Not enough on its own for
        /// `RedactFacts.verifyClean`: a blank re-read is also `.clean`, so the engine first rules it
        /// out with `Redact.rereadLostLines`.
        var isClean: Bool { if case .clean = self { return true } else { return false } }
    }

    /// The brightest channel a lossy format may leave inside paint, and how far in from the
    /// painted edge the proof starts (paint padding is at least 4, `Masker.pad`). Measured by
    /// VerifyTests.testPaintSurvivesEveryFormatAtLowestQuality at quality 0.5, black on white and
    /// on red: see the CHE-67 report for the figures.
    static let lossyBlackCeiling: UInt8 = 48
    static let lossyEdgeInset = 2
    /// GIF quantises to a palette, which may not hold pure black.
    static let gifBlackCeiling: UInt8 = 8

    static func blackCeiling(for format: ImageFormat) -> UInt8 {
        switch format {
        case .jpeg, .heic: return lossyBlackCeiling
        case .gif: return gifBlackCeiling
        case .png, .tiff, .bmp: return 0
        }
    }

    static func edgeInset(for format: ImageFormat) -> CGFloat {
        format.isLossy ? CGFloat(lossyEdgeInset) : 0
    }

    struct Decoded { var image: CGImage?; var failure: Result? }

    /// One frame at `width` x `height`, or the failure that says why not.
    static func decode(_ bytes: Data, width: Int, height: Int) -> Decoded {
        guard !bytes.isEmpty, let source = CGImageSourceCreateWithData(bytes as CFData, nil) else {
            return Decoded(image: nil, failure: .undecodable)
        }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return Decoded(image: nil, failure: .undecodable) }
        guard count == 1 else { return Decoded(image: nil, failure: .extraFrames) }
        guard CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return Decoded(image: nil, failure: .undecodable)
        }
        guard image.width == width, image.height == height else { return Decoded(image: nil, failure: .wrongSize) }
        return Decoded(image: image, failure: nil)
    }

    /// Decodes `bytes`, proves every painted rectangle black, then re-reads the decoded image and
    /// returns the risky boxes no proven rectangle covers.
    static func encoded(_ bytes: Data, format: ImageFormat, width: Int, height: Int, painted: [MaskBox],
                        redactor: Redactor, minConfidence: Float, ocr: RedactOCR = .live) throws -> Result {
        guard endsWhole(bytes, format: format) else { return .undecodable }
        let decoded = decode(bytes, width: width, height: height)
        guard let image = decoded.image else { return decoded.failure ?? .undecodable }
        let unpainted = unpaintedCount(in: image, painted: painted, format: format)
        guard unpainted == 0 else { return .unpainted(count: unpainted) }
        let scan = try ocr.scan(image, redactor, minConfidence)
        // Rule 20: only the area the pixel proof checked counts as cover. For a lossy format that
        // is the inset `proofArea`, not the full painted rectangle, whose rim was never checked.
        let proven = painted.compactMap { proofArea($0, width: width, height: height, format: format) }
        let fresh = scan.boxes.filter { box in !proven.contains { Masker.covered(box.rect, by: $0) } }
        return fresh.isEmpty ? .clean(lineCount: scan.lineCount) : .fresh(fresh, lineCount: scan.lineCount)
    }

    /// False when bytes in a format with a fixed ending stop short of it. ImageIO decodes a cut
    /// PNG, JPEG or BMP as complete (status complete, the missing rows blank), so the decode alone
    /// cannot tell. PNG must end with its IEND chunk, JPEG with EOI, and a BMP's header size must
    /// match the byte count. GIF, TIFF and HEIC have no fixed ending this checks; ImageIO refuses
    /// most cuts of those, and the pixel proof and re-read still run.
    static func endsWhole(_ bytes: Data, format: ImageFormat) -> Bool {
        let b = [UInt8](bytes)
        switch format {
        case .png:
            let iend: [UInt8] = [0, 0, 0, 0, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82]
            return b.count >= iend.count && Array(b.suffix(iend.count)) == iend
        case .jpeg:
            return b.count >= 2 && b[b.count - 2] == 0xFF && b[b.count - 1] == 0xD9
        case .bmp:
            guard b.count >= 6 else { return false }
            let size = Int(b[2]) | Int(b[3]) << 8 | Int(b[4]) << 16 | Int(b[5]) << 24
            return size == b.count
        case .gif, .tiff, .heic:
            return true
        }
    }

    /// The pixel area proved for one box: the painted rectangle, inset for lossy formats.
    /// Nil when the box is off the image (nothing was painted, nothing to prove).
    static func proofArea(_ box: MaskBox, width: Int, height: Int, format: ImageFormat) -> CGRect? {
        let r = Masker.painted(box.rect, width: width, height: height)
        guard !r.isEmpty else { return nil }
        let inset = edgeInset(for: format)
        // An inset that would swallow a thin clipped sliver keeps its centre row and column.
        let dx = min(inset, max(0, (r.width - 1) / 2).rounded(.down))
        let dy = min(inset, max(0, (r.height - 1) / 2).rounded(.down))
        // Lossy rim bleed comes from the neighbouring pixels, so a side `Masker.painted` clipped to
        // the image edge has none and keeps its full width: a re-read box flush with the edge
        // (text flush left, a full-width box) can still be covered there.
        let left = r.minX <= 0 ? 0 : dx, right = r.maxX >= CGFloat(width) ? 0 : dx
        let top = r.minY <= 0 ? 0 : dy, bottom = r.maxY >= CGFloat(height) ? 0 : dy
        return CGRect(x: r.minX + left, y: r.minY + top,
                      width: r.width - left - right, height: r.height - top - bottom)
    }

    /// The number of painted rectangles with any pixel that is not opaque, or brighter than the
    /// format's ceiling in any channel. A bitmap that cannot be drawn counts every rectangle.
    static func unpaintedCount(in decoded: CGImage, painted: [MaskBox], format: ImageFormat) -> Int {
        guard !painted.isEmpty else { return 0 }
        let w = decoded.width, h = decoded.height
        guard let bytes = ImageEncoder.premultipliedBytes(decoded) else { return painted.count }
        let ceiling = blackCeiling(for: format)
        return painted.filter { box in
            guard let area = proofArea(box, width: w, height: h, format: format) else { return false }
            return brightest(bytes, width: w, in: area) > ceiling
        }.count
    }

    /// The brightest channel inside every box's proof area, counting a pixel that is not opaque
    /// as 255. Test evidence for the ceilings.
    static func brightest(in decoded: CGImage, painted: [MaskBox], format: ImageFormat) -> UInt8 {
        let w = decoded.width, h = decoded.height
        guard let bytes = ImageEncoder.premultipliedBytes(decoded) else { return 255 }
        return painted.compactMap { proofArea($0, width: w, height: h, format: format) }
            .map { brightest(bytes, width: w, in: $0) }.max() ?? 0
    }

    /// Rows of `bytes` (tightly packed RGBA, top row first) inside `area`, top-left origin.
    static func brightest(_ bytes: [UInt8], width w: Int, in area: CGRect) -> UInt8 {
        var worst: UInt8 = 0
        for y in Int(area.minY)..<Int(area.maxY) {
            for x in Int(area.minX)..<Int(area.maxX) {
                let i = (y * w + x) * 4
                if bytes[i + 3] != 255 { return 255 }
                worst = max(worst, bytes[i], bytes[i + 1], bytes[i + 2])
            }
        }
        return worst
    }
}
