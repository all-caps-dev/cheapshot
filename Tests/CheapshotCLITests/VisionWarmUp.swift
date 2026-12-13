// Swift. One Vision warm-up per CheapshotCLITests process, before the first real read.
//
// A cold macOS 27 Vision takes 27 to 52 s to answer its first request (CHE-361), longer than a
// user read's 25 s budget (`OCR.readBudget`) and request deadline (`OCR.requestDeadline`). On the
// mini's self-hosted runner, PR #213's test-core run had PipelineParityTests'
// testUnknownNamesStillReadImagesByTheirBytes stopped at 24.9 s ("did not stop when cancelled"),
// and the abandoned request left `VisionGate` stuck, so 63 later CLI tests failed with "an earlier
// request never returned". check-mask.sh warms with `cheapshot warm` and OCRBandingTests gives its
// requests the whole budget for the same reason; the CLI tests read through the product's 25 s
// budget, which stays as it is, so they warm first instead.
//
// `ensure()` waits for a free gate, runs `WarmUp.run()` once per process, on the warm-up's own 60 s budget
// (`OCR.warmBudget`, built-in image only), then waits up to 120 s while the gate refuses, as
// OCRBandingTests' setUp does, so each test starts on a gate that takes requests. Since CHE-815 the
// gate refuses only when Vision looks wedged (two abandoned requests in a row, or four still
// running), not on one abandoned request, so the waits follow `VisionGate.refusing`, not `stuck`.
// A warm-up that fails is not a test failure: the tests then run and fail with their own errors.
//
// After a 120 s wait times out, later setUps stop waiting while the gate stays stuck (CHE-738),
// as CheapshotCoreTests/VisionWarmUp.swift does. Without that, one wedged request cost every later
// test class's tests 240 s each in setUp: on PR #264's test-core run 48186555023 a request
// abandoned at 23:47Z (2026-12-08) made 8 PipelineParityTests take 240 s each, one that passed
// among them, and the 106 tests after RedactCommandTests would have waited about 7 hours, so the
// job hit its 90-minute limit with xctest asleep at 0% CPU.
import Foundation
@testable import CheapshotCore

enum VisionWarmUp {
    /// Evaluated once, on first use (Swift statics are lazy and thread-safe).
    private static let warmed: Void = {
        let t0 = Date()
        do {
            try WarmUp.run()
            print(String(format: "VisionWarmUp: Vision warmed in %.1f s", Date().timeIntervalSince(t0)))
        } catch {
            // The error text stays out of the format string: a % in it would read a missing argument.
            let secs = String(format: "%.1f", Date().timeIntervalSince(t0))
            print("VisionWarmUp: warm-up failed after \(secs) s: \(error)")
        }
    }()

    /// Call from setUp of a test class whose tests reach real Vision through the CLI.
    static func ensure() {
        waitForFreeGate()  // a stuck gate refuses the warm-up, which would spend its one try
        _ = warmed
        waitForFreeGate()  // a warm-up that outran its own budget leaves its request behind
    }

    /// Set once a wait times out: while the gate stays stuck, later setUps skip the wait and their
    /// tests fail at once with the gate's own error, not after 240 s each. Cleared as soon as the
    /// gate is seen free, so a request abandoned later still gets its wait.
    /// Test setUp runs on one thread, so the plain flag is safe.
    nonisolated(unsafe) private static var gaveUp = false

    /// Waits while the gate refuses (CHE-815), not while any request is stuck: since CHE-815 one
    /// abandoned request no longer stops the gate, and waiting on `stuck` would sit out 120 s on a
    /// gate that already accepts reads.
    private static func waitForFreeGate() {
        if !VisionGate.shared.refusing { gaveUp = false; return }
        guard !gaveUp else { return }
        let t0 = Date()
        while VisionGate.shared.refusing {
            if Date().timeIntervalSince(t0) >= 120 { gaveUp = true; return }
            Thread.sleep(forTimeInterval: 0.5)
        }
    }
}
