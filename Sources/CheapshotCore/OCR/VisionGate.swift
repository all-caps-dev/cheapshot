// Swift. A deadline around one blocking Vision request (CHE-135).
//
// `VNImageRequestHandler.perform` blocks its caller and has no time limit of its own. When Vision
// hangs, a read used to wait forever: the Claude Code hook gave up at its own 120 s limit and the
// Read then went ahead with the pixels. `VisionGate` runs the request on its own thread, waits a
// fixed time, cancels it, and fails the read when it still has no answer.
//
// A request that does not stop even when cancelled cannot be killed; its thread is abandoned and
// left to finish on its own, and it counts as stuck until it returns. Until CHE-815 the gate then
// started no new request at all until it did. On the mini's CI runners one TextRecognition request
// now and then went silent and never returned before the test process ended, and that one request
// failed every later read in the process (51 to 69 tests from one stall). Each request gets its own
// thread and its own handler, so one silent request need not mean a wedged Vision.
//
// So the gate now refuses a new request only when Vision looks wedged (`refusing`):
//   - the last `wedgeRun` (2) requests in a row were abandoned, with no answer in time between
//     them, and at least one of them is still out (a request that stops when cancelled is late,
//     not an answer in time, so it neither breaks nor extends a run); or
//   - `stuckCap` (4) abandoned requests are still running, however they were spread out, which
//     bounds the threads one process (a batch, a video, an app built on CheapshotCore) can leak.
// An answer in time (a value or the body's own error) ends the run of abandons; so does the last
// request of that run returning. Each run has its own number (epoch), kept in each request it
// abandons, so a request abandoned before the run (still out, or returning later) neither holds the
// run open nor ends it. A request that stops when cancelled is late but not stuck, and changes
// neither count. Every path that has no answer in time still fails the read with a timeout
// (`OCR.Failure.timedOut`), and a refusal keeps the words the Read hook matches ("an earlier request
// never returned, so no new one was started"), so nothing partial is ever returned. The cost of
// trying again after one abandon is at most one more deadline, after which the gate refuses.
//
// Foundation, Dispatch and CoreGraphics only, no Vision: the caller passes the cancel. Builds for iOS.
import Foundation
import Dispatch
import CoreGraphics

/// The slot one request's worker thread fills in. File scope because Swift does not allow a type
/// nested in a generic function.
private final class Box<T>: @unchecked Sendable {
    let lock = NSLock()
    let done = DispatchSemaphore(value: 0)
    var result: Result<T, Error>?      // guarded by `lock`
    var abandoned = false              // guarded by `lock`
    var epoch = 0                      // guarded by `lock`; the gate's run number when abandoned
}

final class VisionGate: @unchecked Sendable {
    /// The gate every product read goes through. Tests make their own, so a stuck test request
    /// cannot block the next test.
    static let shared = VisionGate()
    /// Seconds to wait after cancel() for the request to stop before it is abandoned.
    static let cancelGrace: TimeInterval = 2
    /// Abandoned requests in a row, with no answer in time between them, that make the gate take
    /// Vision as wedged and refuse (CHE-815). 1 would be the old latch.
    static let wedgeRun = 2
    /// Abandoned requests still running at which the gate refuses, however they were spread out
    /// (CHE-815): the most threads one process (a batch, a video, an app built on CheapshotCore)
    /// leaks to a Vision that keeps going silent.
    static let stuckCap = 4

    private let lock = NSLock()
    private var stuckCount = 0         // guarded by `lock`
    private var abandonedInARow = 0    // guarded by `lock`; abandons in the current run
    private var runOut = 0             // guarded by `lock`; the current run's abandons still out
    private var runEpoch = 0           // guarded by `lock`; the current run's number

    /// Requests that outlived their deadline and the cancel and have still not returned.
    var stuck: Int { lock.lock(); defer { lock.unlock() }; return stuckCount }

    /// True while the gate refuses new requests because Vision looks wedged: `wedgeRun` abandons
    /// in a row with one of them still out, or `stuckCap` abandoned requests still running
    /// (CHE-815). Tests that need a gate that starts requests wait on this, not on `stuck`.
    var refusing: Bool { lock.lock(); defer { lock.unlock() }; return refusalLocked() != nil }

    init() {}

    /// Ends the current run of abandons and starts a new, empty one. Call with `lock` held.
    /// Requests the old run abandoned keep its number, so when they return they change no run.
    private func endRunLocked() {
        abandonedInARow = 0
        runOut = 0
        runEpoch += 1
    }

    /// Why the gate refuses now, or nil. Call with `lock` held.
    private func refusalLocked() -> String? {
        if stuckCount >= Self.stuckCap { return "\(stuckCount) abandoned requests are still running" }
        if abandonedInARow >= Self.wedgeRun { return "the last \(abandonedInARow) requests in a row did not stop when cancelled" }
        return nil
    }

    /// Runs `body` on its own thread and waits at most `deadline` seconds, then calls `cancel()`
    /// once and waits `grace` more. Returns the value or rethrows the body's own error when it
    /// finished in time. Otherwise throws OCR.Failure with timedOut == true. While `refusing`, it
    /// starts nothing and throws that timeout at once.
    func run<T>(deadline: TimeInterval, grace: TimeInterval = VisionGate.cancelGrace,
                cancel: @escaping () -> Void, _ body: @escaping () throws -> T) throws -> T {
        lock.lock()
        let refusal = refusalLocked()
        lock.unlock()
        if let refusal {
            // The Read hook matches the words up to "so no new one was started" (cheapshot-read.sh,
            // said_out_of_time); the reason in brackets after them is for a person reading it.
            throw OCR.Failure(message: "vision: an earlier request never returned, so no new one was started (\(refusal))", timedOut: true)
        }
        // The check above and the abandon below take the gate lock separately, so callers that run
        // at the same moment can each start a request past it, as before CHE-815: the cap can be
        // passed by at most the number of reads running at once. The reads here are one at a time
        // per process (the CLI, each MCP call, each test), or a few PDF pages (`VisionPool.pages`),
        // so this is not made atomic.
        let box = Box<T>()
        // Lock order, here and below: the box, then the gate. Exactly one side sees the other's
        // write: the worker stores its result, or the caller marks the box abandoned first. So a
        // request is counted stuck only when its worker will see `abandoned` and take it off the
        // count, and the counts never go below 0.
        let worker = Thread { [self] in
            let result = Result { try body() }
            box.lock.lock()
            box.result = result
            let abandoned = box.abandoned
            let epoch = box.epoch
            box.lock.unlock()
            if abandoned {
                lock.lock()
                stuckCount -= 1
                // The last request of the current run came back, so Vision answers again: end the
                // run (CHE-815). A request from an earlier run changes no run: it was not counted in
                // this one, and an older stuck request must not hold this run open for good.
                if epoch == runEpoch {
                    runOut -= 1
                    if runOut == 0 { endRunLocked() }
                }
                lock.unlock()
            }
            box.done.signal()
        }
        worker.name = "cheapshot.ocr"          // shows up by name in a `sample` of a hung process
        worker.qualityOfService = .userInitiated
        worker.stackSize = 8 << 20
        worker.start()

        if box.done.wait(timeout: .now() + deadline) == .success {
            // An answer in time, a value or the body's own error: Vision is not wedged, so the run
            // of abandons is over (CHE-815). The gate lock alone, not nested in the box lock.
            lock.lock(); endRunLocked(); lock.unlock()
            box.lock.lock(); defer { box.lock.unlock() }
            return try box.result!.get()      // set before `done` was signalled
        }
        cancel()
        let seconds = String(format: "%g", deadline)
        let stopped = OCR.Failure(message: "vision: no answer after \(seconds) s, so the read was stopped (the request stopped when cancelled)", timedOut: true)
        // A value that arrives during the grace is discarded: the read is already late. It is not
        // an answer in time, so it leaves the run of abandons as it was.
        if box.done.wait(timeout: .now() + grace) == .success { throw stopped }
        box.lock.lock()
        if box.result != nil { box.lock.unlock(); throw stopped }   // finished between the wait and the lock
        box.abandoned = true
        lock.lock()
        box.epoch = runEpoch           // under both locks; the worker reads it with `abandoned`
        stuckCount += 1; abandonedInARow += 1; runOut += 1
        lock.unlock()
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
    /// The answers this read already has; nil (every request runs) unless the read sets it.
    var ahead: ReadAhead? = nil
    /// Makes this read's accurate requests somewhere else than in this process: a PDF page read with a
    /// helper (`VisionPool.pages`). The fast probe that checks what was read never goes there. Nil for
    /// every other read. It throws `outOfBudget` when it has no answer, which nothing in a read swallows.
    var remote: ((ReadAhead.Job, CGImage) throws -> [OCRLine])? = nil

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
