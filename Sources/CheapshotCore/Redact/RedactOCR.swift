// Swift. The OCR seam the redact engine reads through (engine plan P7). Live code uses `.live`
// (Vision); tests pass a scripted source, so the verify logic runs without Vision.
import CoreGraphics
import CheapshotPortable

struct RedactOCR {
    /// The checked layout read at the floor: the page the text output shows (engine preflight).
    var checked: (CGImage, Float) throws -> OCR.CheckedLayout
    /// Masker's three passes over an image: risky boxes plus the most lines one pass saw.
    var scan: (CGImage, Redactor, Float) throws -> Masker.Scan

    static let live = RedactOCR(
        checked: { try OCR.recognizeLayoutChecked(image: $0, minConfidence: $1) },
        scan: { try Masker.scan(in: $0, redactor: $1, minConfidence: $2) })
}
