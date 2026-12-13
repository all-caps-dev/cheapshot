// Swift. One Vision warm-up per CheapshotCoreTests process, before the first real read (CHE-737).
//
// The core target's copy of CheapshotCLITests/VisionWarmUp.swift (CHE-361); SwiftPM test targets
// cannot share a source file, so keep the two in step. Both keep the error text out of the
// failure line's format string and, after a 120 s wait times out, stop waiting while the gate
// stays stuck (the CLI copy since CHE-738). A cold macOS 27 Vision has to compile its
// models before it answers: on the mini on 2026-12-08 that took 25 s (three model bundles written
// to ~/Library/Caches/com.apple.dt.xctest.tool/com.apple.e5rt.e5bundlecache, 16:32:24 to
// 16:32:49 EST), the whole of a user read's 25 s budget (`OCR.readBudget`). macOS empties that
// cache when the disk runs low (`com.apple.cache_delete.CriticalPurge` ran every 5.5 min that day
// with the disk 97% full), so PDFSourceTests' first real read, testFaithfulTextLayerStaysOnTheTextLane,
// timed out on every run, and a process that ends at the timeout never finishes the compile, so
// the next run was cold again.
//
// `ensure()` waits for a free gate, runs `WarmUp.run()` once per process, on the warm-up's own 60 s
// budget (`OCR.warmBudget`, built-in image only), then waits up to 120 s while the gate refuses,
// so each test starts on a gate that takes requests. Since CHE-815 that follows
// `VisionGate.refusing`, not `stuck`, as the CLI copy does. A warm-up that fails is not a test
// failure: the tests then run and fail with their own errors.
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

    /// Call from setUp of a test class whose tests reach real Vision on a user read's budget.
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
