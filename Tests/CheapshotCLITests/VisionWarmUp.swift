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
// (`OCR.warmBudget`, built-in image only), then waits up to 120 s for any request an earlier test
// abandoned, as OCRBandingTests' setUp does, so each test starts on a free gate. A warm-up that
// fails is not a test failure: the tests then run and fail with their own errors.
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
            print(String(format: "VisionWarmUp: warm-up failed after %.1f s: \(error)", Date().timeIntervalSince(t0)))
        }
    }()

    /// Call from setUp of a test class whose tests reach real Vision through the CLI.
    static func ensure() {
        waitForFreeGate()  // a stuck gate refuses the warm-up, which would spend its one try
        _ = warmed
        waitForFreeGate()  // a warm-up that outran its own budget leaves its request behind
    }

    private static func waitForFreeGate() {
        let t0 = Date()
        while VisionGate.shared.stuck > 0 && Date().timeIntervalSince(t0) < 120 {
            Thread.sleep(forTimeInterval: 0.5)
        }
    }
}
