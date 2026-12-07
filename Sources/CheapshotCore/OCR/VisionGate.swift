// Swift. A deadline around one blocking Vision request (CHE-135).
//
// `VNImageRequestHandler.perform` blocks its caller and has no time limit of its own. When Vision
// hangs, a read used to wait forever: the Claude Code hook gave up at its own 120 s limit and the
// Read then went ahead with the pixels. `VisionGate` runs the request on its own thread, waits a
// fixed time, cancels it, and fails the read when it still has no answer.
//
// A request that does not stop even when cancelled cannot be killed; its thread is abandoned and
// left to finish on its own (one thread per wedge in a long-lived app). While one is abandoned,
// the gate starts no new request: Vision is wedged, so each would only wait out its own deadline.
// The count clears itself when the abandoned request finally returns.
//
// Foundation and Dispatch only, no Vision: the caller passes the cancel. Builds for iOS.
import Foundation
import Dispatch

/// The slot one request's worker thread fills in. File scope because Swift does not allow a type
/// nested in a generic function.
private final class Box<T>: @unchecked Sendable {
    let lock = NSLock()
    let done = DispatchSemaphore(value: 0)
    var result: Result<T, Error>?      // guarded by `lock`
    var abandoned = false              // guarded by `lock`
}

final class VisionGate: @unchecked Sendable {
    /// The gate every product read goes through. Tests make their own, so a stuck test request
    /// cannot block the next test.
    static let shared = VisionGate()
    /// Seconds to wait after cancel() for the request to stop before it is abandoned.
    static let cancelGrace: TimeInterval = 2

    private let lock = NSLock()
    private var stuckCount = 0         // guarded by `lock`

    /// Requests that outlived their deadline and the cancel and have still not returned.
    var stuck: Int { lock.lock(); defer { lock.unlock() }; return stuckCount }

    init() {}

    /// Runs `body` on its own thread and waits at most `deadline` seconds, then calls `cancel()`
    /// once and waits `grace` more. Returns the value or rethrows the body's own error when it
    /// finished in time. Otherwise throws OCR.Failure with timedOut == true.
    func run<T>(deadline: TimeInterval, grace: TimeInterval = VisionGate.cancelGrace,
                cancel: @escaping () -> Void, _ body: @escaping () throws -> T) throws -> T {
        guard stuck == 0 else {
            throw OCR.Failure(message: "vision: an earlier request never returned, so no new one was started", timedOut: true)
        }
        let box = Box<T>()
        // Lock order, here and below: the box, then the gate. Exactly one side sees the other's
        // write: the worker stores its result, or the caller marks the box abandoned first.
        let worker = Thread { [self] in
            let result = Result { try body() }
            box.lock.lock()
            box.result = result
            let abandoned = box.abandoned
            box.lock.unlock()
            if abandoned { lock.lock(); stuckCount -= 1; lock.unlock() }
            box.done.signal()
        }
        worker.name = "cheapshot.ocr"          // shows up by name in a `sample` of a hung process
        worker.qualityOfService = .userInitiated
        worker.stackSize = 8 << 20
        worker.start()

        if box.done.wait(timeout: .now() + deadline) == .success {
            box.lock.lock(); defer { box.lock.unlock() }
            return try box.result!.get()      // set before `done` was signalled
        }
        cancel()
        let seconds = String(format: "%g", deadline)
        let stopped = OCR.Failure(message: "vision: no answer after \(seconds) s, so the read was stopped (the request stopped when cancelled)", timedOut: true)
        // A value that arrives during the grace is discarded: the read is already late.
        if box.done.wait(timeout: .now() + grace) == .success { throw stopped }
        box.lock.lock()
        if box.result != nil { box.lock.unlock(); throw stopped }   // finished between the wait and the lock
        box.abandoned = true
        lock.lock(); stuckCount += 1; lock.unlock()
        box.lock.unlock()
        throw OCR.Failure(message: "vision: no answer after \(seconds) s, so the read was stopped (the request did not stop when cancelled)", timedOut: true)
    }
}

/// The clock for one OCR read of one image (CHE-135). Every Vision request in the read (first
/// pass, region passes, probe, retry and its region passes) takes its deadline from the same
/// budget, so a slow Vision whose requests each stay under `OCR.requestDeadline` still cannot
/// make the read outlast the hook. Made fresh per read, never shared between reads.
final class ReadBudget: @unchecked Sendable {
    let total: TimeInterval
    /// The most one request in this read may take before the cut to `remaining`. A user read
    /// keeps `OCR.requestDeadline` unless a valid `CHEAPSHOT_READ_BUDGET` raises it to the
    /// raised total (`OCR.userReadBudget`); the warm-up's budget (`WarmUp.budget()`) also raises it.
    let requestDeadline: TimeInterval
    private let now: () -> Double
    private let start: Double

    /// `now` is a monotonic clock in seconds (uptime, so a wall-clock change cannot stretch the
    /// budget). Tests pass a fake one.
    /// A nil `total` means a user read: `OCR.userReadBudget(environment:)`, which is
    /// `OCR.readBudget` unless `CHEAPSHOT_READ_BUDGET` raises it. A raised total also raises a nil
    /// `requestDeadline` to match (`OCR.requestDeadline` equals `OCR.readBudget`); a named one is
    /// kept. `environment` is the process's own unless a test passes one, so tests never `setenv`.
    init(total: TimeInterval? = nil, requestDeadline: TimeInterval? = nil,
         environment: [String: String] = ProcessInfo.processInfo.environment,
         now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        // Only a call that names no total is a user read; explicit totals (warm-up, tests) keep
        // the old defaults whatever the environment says.
        let user = total == nil ? OCR.userReadBudget(environment: environment) : OCR.readBudget
        self.total = total ?? user
        self.requestDeadline = requestDeadline ?? (user > OCR.readBudget ? user : OCR.requestDeadline)
        self.now = now
        self.start = now()
    }

    /// A request's deadline: the one it asked for, or this read's default.
    func deadline(for requested: TimeInterval?) -> TimeInterval { requested ?? requestDeadline }

    /// Seconds left; zero or less once the budget is spent.
    var remaining: TimeInterval { total - (now() - start) }
}
