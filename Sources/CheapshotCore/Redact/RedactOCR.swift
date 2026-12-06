// Swift. The OCR seam the redact engine reads through (engine plan P7). Live code uses `.live`
// (Vision); tests pass a scripted source, so the verify logic runs without Vision.
import CoreGraphics
import CheapshotPortable

struct RedactOCR {
    /// The checked layout read at the floor: the page the text output shows (engine preflight).
    var checked: (CGImage, Float) throws -> OCR.CheckedLayout
    /// Masker's three passes over an image, with the CHE-152 floor read: risky boxes plus the
    /// most lines one pass saw.
    var scan: (CGImage, Redactor, Float) throws -> Masker.Scan
    /// The fast recognizer's lines with their text (`OCR.fastLines`), for the engine's second
    /// look (CHE-68): nil when the probe failed. The default answers nil, which the engine refuses
    /// as unread, so a source that does not state it can never write a copy. Verify never calls it.
    var fast: (CGImage, Float) throws -> [OCRLine]? = { _, _ in nil }

    /// `checked` reuses Masker's Vision source, so it adds no row to the OCR caller table
    /// (OCRCallerPinTests); `fast` is the one new row, "RedactOCR.swift fastLines fast". Each
    /// read takes its own `ReadBudget`, as OCR's own wrappers do.
    static let live = RedactOCR(
        checked: Masker.OCRSource.vision.checked,
        scan: { try Masker.scan(in: $0, redactor: $1, minConfidence: $2, floorRead: true) },
        fast: { try OCR.fastLines(image: $0, minConfidence: $1, budget: ReadBudget()) })
}
