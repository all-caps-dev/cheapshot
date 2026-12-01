// Swift. Frozen oracle for the thin-retry differential (OCRRetryDifferentialTests): main's
// `OCR.shouldRetry` copied verbatim from origin/main 5b1767c (PR B, CHE-34),
// `Sources/CheapshotCore/OCR/OCR.swift` (:172-177), with its three constants written in as
// literals (`coldSeconds` 3, `minProbeLines` 5, `shortRatio` 0.85, :119-125) so a later change to
// the live constants cannot move the oracle. NEVER EDIT the copied body. Delete this file when
// the code it mirrors is next rewritten.
enum ShouldRetryMain5B1767C {
    static func shouldRetry(firstCount: Int, elapsed: Double, screenshotLike: Bool, probe: () throws -> Int?) throws -> Bool {
        if firstCount == 0 { return screenshotLike || elapsed >= 3 }
        guard screenshotLike else { return false }
        guard elapsed >= 3, let p = try probe(), p >= 5 else { return false }
        return Double(firstCount) < 0.85 * Double(p)
    }
}
