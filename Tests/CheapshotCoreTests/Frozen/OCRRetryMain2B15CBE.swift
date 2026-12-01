// Swift. Frozen oracle for the CHE-34 and CHE-64 differential (OCRRetryDifferentialTests): main's
// two retry and gate decisions copied verbatim from origin/main 2b15cbe, so the branch can be
// compared against what shipped. Copied: `OCR.shouldRetry` (Sources/CheapshotCore/OCR/OCR.swift
// :165-170) and `Masker.refusesBlank` (Sources/CheapshotCore/Mask/Masker.swift:649-651). The
// constants stay the live ones, reached through the shims at the top. NEVER EDIT the copied
// bodies: they are the record of main's behaviour. Delete this file when the code it mirrors is
// next rewritten.
import Foundation
@testable import CheapshotCore

enum OCRRetryMain2B15CBE {
    // MARK: - shims to the live code (not copied)

    static var coldSeconds: Double { OCR.coldSeconds }
    static var shortRatio: Double { OCR.shortRatio }
    static var minProbeLines: Int { OCR.minProbeLines }

    // MARK: - verbatim from 2b15cbe OCR.swift:165-170

    static func shouldRetry(firstCount: Int, elapsed: Double, screenshotLike: Bool, probe: () throws -> Int?) throws -> Bool {
        guard screenshotLike else { return false }
        if firstCount == 0 { return true }
        guard elapsed >= coldSeconds, let p = try probe(), p >= minProbeLines else { return false }
        return Double(firstCount) < shortRatio * Double(p)
    }

    // MARK: - verbatim from 2b15cbe Masker.swift:649-651

    static func refusesBlank(screenshotLike: Bool, status: OCR.Status, boxes: [MaskBox]) -> Bool {
        screenshotLike && status != .ok && boxes.isEmpty
    }
}
