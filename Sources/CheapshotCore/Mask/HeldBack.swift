// Swift. CHE-903: what `#originals` lists for one image: the types of thing the masker held
// back, by name and count, never a value.
import CoreGraphics
import CheapshotPortable

public struct HeldBack: Equatable {
    /// The text output's counts (`MaskResult.report.counts`).
    public var counts: [String: Int]
    /// Names some reading of the masker fired (another pass, a re-read of its own copy, a row
    /// join) that the counts do not hold. A re-read can name a fragment differently, so this may
    /// name one type too many, never one too few.
    public var alsoFound: Set<String>
    /// Lines painted only because OCR's confidence was under the floor.
    public var lowConfidenceLines: Int
    /// Every painted line, whatever the reason.
    public var hiddenLines: Int
    /// Nothing named and nothing painted.
    public var isEmpty: Bool { counts.isEmpty && alsoFound.isEmpty && lowConfidenceLines == 0 && hiddenLines == 0 }

    public init(counts: [String: Int], alsoFound: Set<String>, lowConfidenceLines: Int, hiddenLines: Int) {
        self.counts = counts; self.alsoFound = alsoFound
        self.lowConfidenceLines = lowConfidenceLines; self.hiddenLines = hiddenLines
    }
}

extension Masker {
    /// Runs `mask` once with a fresh ``RuleTally`` on a copy of `redactor`, so the list names
    /// every rule any of its readings fired. A refusal still throws (`Failure`, `.unconfirmed`):
    /// the caller lists the image as unchecked, never as clean.
    public static func heldBack(in image: CGImage, redactor: Redactor, minConfidence: Float) throws -> HeldBack {
        try heldBack(in: image, redactor: redactor, minConfidence: minConfidence, ocr: .vision)
    }

    static func heldBack(in image: CGImage, redactor: Redactor, minConfidence: Float, ocr: OCRSource) throws -> HeldBack {
        var r = redactor
        let tally = RuleTally()
        r.tally = tally
        let result = try mask(image, redactor: r, minConfidence: minConfidence, ocr: ocr)
        let counts = result.report.counts.filter { $0.value > 0 }
        let redacted = result.boxes.filter { $0.reason == .redacted }.map(\.rect)
        // A low-confidence line is counted only when no redacted box is the same line.
        let low = distinctLines(result.boxes.filter { $0.reason == .lowConfidence }.map(\.rect))
            .filter { l in !redacted.contains { sameLine($0, l) } }
        return HeldBack(counts: counts,
                        alsoFound: tally.names.subtracting(counts.keys),
                        lowConfidenceLines: low.count,
                        hiddenLines: distinctLines(result.boxes.map(\.rect)).count)
    }
}
