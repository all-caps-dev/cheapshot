// Swift. A deadline on one test run (CHE-135).
//
// Twice on 2026-11-28 a PipelineParityTests run sat 33 minutes on a Vision request until it was
// killed by hand. #58 bounds every Vision request (50 s) and every read (100 s) in the product,
// but that bound holds only if Vision's cancel returns (docs/analysis/review-PR-58.md:12-13), and
// a hung synchronous call cannot be interrupted from Swift. So the test does not try to unblock the
// run: when the deadline passes, the watchdog ends the xctest process with a message naming the
// run. A crashed xctest is a failed `swift test` with the cause in the log, not a silent hang that
// holds the runner (CI) or the shared test lock (local lanes) until someone notices.
import Foundation

final class TestWatchdog {
    /// The bound PipelineParityTests puts on each single run (frozen or current CLI). Above the
    /// product's bound for a run of a few reads (100 s each plus grace), and well inside the CI
    /// job's 60 minutes, so the job log names the run instead of GitHub cancelling the whole job.
    static let parityRunSeconds: TimeInterval = 600

    private let item: DispatchWorkItem

    /// Starts the clock. `fire` runs once, on a background queue, if `cancel()` is not called
    /// within `seconds`. The default action ends the process (see the file comment).
    init(seconds: TimeInterval, label: String,
         fire: @escaping (String) -> Void = TestWatchdog.endProcess) {
        item = DispatchWorkItem { fire(label) }
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds, execute: item)
    }

    /// The run ended in time: the action never fires.
    func cancel() { item.cancel() }

    /// Prints the hung run to stderr (where `swift test` shows it) and ends the process.
    static func endProcess(_ label: String) {
        FileHandle.standardError.write(Data("TestWatchdog: \(label) passed its deadline; ending the test process (CHE-135)\n".utf8))
        fatalError("TestWatchdog: \(label) hung (CHE-135)")
    }
}
