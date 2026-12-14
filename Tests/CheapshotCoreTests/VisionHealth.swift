// Swift. A Vision health check for the slow suites that need full Vision reads (CHE-393).
//
// On 2026-12-12 the mini's disk filled to 98%, macOS's cache purge kept deleting the Neural
// Engine's compiled text-recognition models, and Vision degraded for every user on the machine.
// It failed two ways. Some reads came back short with no error: OCRBandingTests and the mask
// tests failed 7 of 12 with "rows unread", and a mask left four token rows unpainted. Others
// failed with CRImageReaderError, after which every request failed. Either way the suites
// reported scattered coverage failures that looked like banding bugs and named nothing about
// the machine. scripts/check-vision-disk.sh now stops a CI step on a nearly full disk; this
// check covers whatever else degrades Vision.
//
// Once per process, before the first test of a calling class, it warms Vision (with retries)
// and reads a small, easy page
// (`spec`: 24 px Helvetica, about a dozen rows, no band edges) with one whole-image accurate
// pass, not the banded read under test, so a banding regression cannot trip it. A working
// Vision reads every row of that page. When the read fails or leaves a row unread, every test in
// the calling classes fails at setUp with one message, "Vision degraded on this machine: ...",
// in place of the coverage failures. No assertion is relaxed: a healthy Vision makes the check
// pass and the tests run exactly as before.
import Foundation
import CoreGraphics
@testable import CheapshotCore

enum VisionHealth {
    /// The health page: large text, wide line pitch, 1200x600, so even the iOS Simulator's
    /// slower Vision reads it whole when it works.
    static let spec = BandingFixtures.Spec(name: "vision-health-1200x600-24px", width: 1200, height: 600,
                                           font: "Helvetica", px: 24, pitch: 40, margin: 40, wholeThin: false)

    /// LocalizedError so XCTest prints the message: a plain Swift error thrown from setUpWithError
    /// bridges to NSError, and its localizedDescription would not carry the text (Neon review).
    struct Degraded: LocalizedError, CustomStringConvertible {
        let description: String
        var errorDescription: String? { description }
    }

    /// nil when the health read read every row, else the message the calling tests fail with.
    /// Evaluated once, on first use (Swift statics are lazy and thread-safe).
    static let problem: String? = {
        let fx = BandingFixtures.make(spec, edgeHeights: [], pairEdges: [])
        let t0 = Date()
        // A cold Vision start can throw CRImageReaderError 1 on a healthy machine while `aned`
        // compiles (CHE-653), and the calling class may not have warmed Vision yet
        // (RedactLargePageTests has no class warm-up). So warm first, with OCRBandingTests'
        // retries, and give the read itself the one retry `OCR.checked` gives a transient
        // failure. A timeout is the read's answer, as in `checked`; a second failure is degraded.
        _ = OCRBandingTests.warmUpRetrying({ try WarmUp.run() }, delay: OCRBandingTests.warmUpRetryDelay)
        let recognize = {
            try OCR.recognize(image: fx.image, minConfidence: OCRBandingTests.floor, banded: false,
                              budget: OCRBandingTests.budget()).lines.map(\.bbox)
        }
        var read = Result { try recognize() }
        if case .failure(let f as OCR.Failure) = read, f.transient, !f.timedOut {
            print("VisionHealth: the health read failed (\(f)); retrying once")
            read = Result { try recognize() }
        }
        let p = verdict(rows: fx.rows, read: read)
        let secs = String(format: "%.1f", Date().timeIntervalSince(t0))
        let healthy = "Vision read all \(fx.rows.count) rows of \(spec.name)"
        print("VisionHealth: \(p ?? healthy) (\(secs) s)")
        return p
    }()

    /// The decision with Vision taken out: `rows` are the drawn rows, `read` the read's line
    /// boxes or its error. Tests pass stubs.
    static func verdict(rows: [CGRect], read: Result<[CGRect], Error>) -> String? {
        // The read goes through product code (the whole-image OCR.recognize, ReadCoverage.unread,
        // BandingFixtures), so the message must not rule out a code regression (bot review on #316).
        let fix = "Free disk space (macOS purges Vision's compiled models on a nearly full disk) or reboot, then rerun."
            + " If the disk has room and a reboot does not clear it, suspect a regression in the whole-image read"
            + " (OCR.recognize banded: false, ReadCoverage.unread) or BandingFixtures, the path mask uses (CHE-393)."
        switch read {
        case .failure(let error):
            return "Vision degraded on this machine: the health read of \(spec.name) failed (\(error)). " + fix
        case .success(let boxes):
            let missed = ReadCoverage.unread(probe: rows, read: boxes)
            guard !missed.isEmpty else { return nil }
            return "Vision degraded on this machine: the health read of \(spec.name) left \(missed.count) of \(rows.count)"
                + " rows unread (\(boxes.count) lines read). " + fix
        }
    }

    /// Call from setUpWithError of a test class whose tests depend on full Vision reads.
    static func require() throws {
        if let problem { throw Degraded(description: problem) }
    }
}
