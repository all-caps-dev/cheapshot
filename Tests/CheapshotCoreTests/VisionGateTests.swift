// Swift. The per-request Vision deadline (CHE-135): `VisionGate` driven with stub bodies, and the
// OCR error policies around it. No committed test here starts a Vision request: only test 7 makes
// a Vision type, and it goes through a gate that refuses to start one (two abandons in a row,
// CHE-815). The whole-read budget that caps all the requests of one read together is in
// ReadBudgetTests.
import XCTest
import CoreGraphics
import Vision
@testable import CheapshotCore

final class VisionGateTests: XCTestCase {
    struct StubError: Error, Equatable {}

    /// A thread-safe counter, for closures the gate may call from its worker thread.
    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        func bump() { lock.lock(); n += 1; lock.unlock() }
        var value: Int { lock.lock(); defer { lock.unlock() }; return n }
    }

    func seconds(since t0: Date) -> TimeInterval { Date().timeIntervalSince(t0) }

    /// The gate's error as an `OCR.Failure`, or a test failure when it threw something else.
    func failure(_ error: Error, file: StaticString = #filePath, line: UInt = #line) -> OCR.Failure? {
        guard let f = error as? OCR.Failure else {
            XCTFail("expected OCR.Failure, got \(error)", file: file, line: line); return nil
        }
        return f
    }

    /// Leaves `gate` with one more stuck request: a body that ignores cancel, abandoned after a
    /// 0.2 s grace. Returns the semaphore that lets that body finish; the caller signals it (in a
    /// defer). Called again on the same gate it adds one more (CHE-815).
    func makeStuck(_ gate: VisionGate, file: StaticString = #filePath, line: UInt = #line) -> DispatchSemaphore {
        let release = DispatchSemaphore(value: 0)
        let before = gate.stuck
        XCTAssertThrowsError(try gate.run(deadline: 0.2, grace: 0.2, cancel: {}, { release.wait(); return 0 }),
                             file: file, line: line) { error in
            XCTAssertTrue((error as? OCR.Failure)?.message.contains("did not stop when cancelled") ?? false,
                          "the request should have run and been abandoned, not refused: \(error)", file: file, line: line)
        }
        XCTAssertEqual(gate.stuck, before + 1, "the abandoned request should count as stuck", file: file, line: line)
        return release
    }

    /// Polls up to `limit` seconds for the gate's stuck count to drop back to 0.
    func waitUntilUnstuck(_ gate: VisionGate, limit: TimeInterval = 5) -> Bool {
        let t0 = Date()
        while gate.stuck > 0 {
            if seconds(since: t0) > limit { return false }
            Thread.sleep(forTimeInterval: 0.02)
        }
        return true
    }

    // 1
    func testFastWorkReturnsItsValueAndNeverCancels() throws {
        let gate = VisionGate()
        let cancels = Counter()
        let v = try gate.run(deadline: 5, cancel: { cancels.bump() }) { 42 }
        XCTAssertEqual(v, 42)
        XCTAssertEqual(cancels.value, 0, "a request that finished in time must not be cancelled")
        XCTAssertEqual(gate.stuck, 0)
    }

    // 2
    func testWorkThatThrowsRethrowsItsOwnError() {
        let gate = VisionGate()
        XCTAssertThrowsError(try gate.run(deadline: 5, cancel: {}) { () throws -> Int in throw StubError() }) { error in
            XCTAssertEqual(error as? StubError, StubError(), "the body's own error must come back unchanged")
            XCTAssertFalse((error as? OCR.Failure)?.timedOut ?? false)
        }
        XCTAssertEqual(gate.stuck, 0)
    }

    // 3
    func testSlowWorkTimesOutAndIsCancelled() {
        let gate = VisionGate()
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let cancels = Counter()
        let t0 = Date()
        XCTAssertThrowsError(try gate.run(deadline: 0.2, cancel: { cancels.bump(); release.signal() }) { () -> Int in
            release.wait(); return 7
        }) { error in
            guard let f = failure(error) else { return }
            XCTAssertTrue(f.timedOut)
            XCTAssertTrue(f.message.contains("stopped when cancelled"), f.message)
            XCTAssertFalse(f.message.contains("did not stop"), f.message)
        }
        XCTAssertGreaterThanOrEqual(seconds(since: t0), 0.2, "it must wait the whole deadline first")
        XCTAssertEqual(cancels.value, 1, "cancel is called exactly once")
        XCTAssertEqual(gate.stuck, 0, "a request that stopped when cancelled is not stuck")
    }

    // 4
    func testWorkThatIgnoresCancelIsAbandonedAfterTheGrace() {
        let gate = VisionGate()
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let cancels = Counter()
        XCTAssertThrowsError(try gate.run(deadline: 0.2, grace: 0.2, cancel: { cancels.bump() }) { () -> Int in
            release.wait(); return 7
        }) { error in
            guard let f = failure(error) else { return }
            XCTAssertTrue(f.timedOut)
            XCTAssertTrue(f.message.contains("did not stop when cancelled"), f.message)
        }
        XCTAssertEqual(cancels.value, 1)
        XCTAssertEqual(gate.stuck, 1)
        release.signal()
        XCTAssertTrue(waitUntilUnstuck(gate), "the stuck count clears when the request finally returns")
    }

    // 5
    /// CHE-815: one abandoned request no longer stops the gate. On the mini's CI runners one
    /// TextRecognition request now and then went silent and never returned before the test process
    /// ended, and the old latch failed every later read in that process (51 to 69 tests from one
    /// stall). Each request gets its own thread and handler, so the next one is tried.
    func testOneAbandonedRequestDoesNotRefuseTheNext() throws {
        let gate = VisionGate()
        let release = makeStuck(gate)
        defer { release.signal() }
        XCTAssertFalse(gate.refusing, "one abandoned request is not a wedged Vision")
        let ran = Counter()
        XCTAssertEqual(try gate.run(deadline: 5, cancel: {}) { () -> Int in ran.bump(); return 1 }, 1)
        XCTAssertEqual(ran.value, 1, "the next request starts while the abandoned one is still out")
        XCTAssertEqual(gate.stuck, 1, "the abandoned thread is still counted until it returns")
        release.signal()
        XCTAssertTrue(waitUntilUnstuck(gate))
    }

    // 5b
    /// CHE-815: Vision is taken as wedged when `VisionGate.wedgeRun` (2) requests in a row were
    /// abandoned. The gate then refuses at once, starts nothing, and the refusal is a timeout
    /// failure with the wording the Read hook matches ("an earlier request never returned").
    func testAbandonsInARowRefuseAtOnce() throws {
        XCTAssertEqual(VisionGate.wedgeRun, 2)
        let gate = VisionGate()
        let first = makeStuck(gate)
        defer { first.signal() }
        let second = makeStuck(gate)
        defer { second.signal() }
        XCTAssertTrue(gate.refusing)
        let ran = Counter()
        let t0 = Date()
        XCTAssertThrowsError(try gate.run(deadline: 10, cancel: {}) { () -> Int in ran.bump(); return 1 }) { error in
            guard let f = failure(error) else { return }
            XCTAssertTrue(f.timedOut, "a refusal is a timeout, so the hook denies the read")
            XCTAssertFalse(f.outOfBudget)
            XCTAssertTrue(f.message.hasPrefix("vision: an earlier request never returned, so no new one was started"), f.message)
        }
        XCTAssertLessThan(seconds(since: t0), 2, "a refusing gate must refuse at once, not wait its deadline")
        XCTAssertEqual(ran.value, 0, "no new request starts while Vision looks wedged")
    }

    // 5c
    /// CHE-815: an answer in time between two abandons breaks the run, so the gate still accepts.
    func testAnAnswerInTimeResetsTheRunOfAbandons() throws {
        let gate = VisionGate()
        let first = makeStuck(gate)
        defer { first.signal() }
        XCTAssertEqual(try gate.run(deadline: 5, cancel: {}) { 2 }, 2)
        let second = makeStuck(gate)
        defer { second.signal() }
        XCTAssertEqual(gate.stuck, 2)
        XCTAssertFalse(gate.refusing, "the answer in between reset the run of abandons")
        XCTAssertEqual(try gate.run(deadline: 5, cancel: {}) { 3 }, 3)
    }

    // 5c2
    /// CHE-815: an answer that is the body's own error counts as an answer in time too: Vision came
    /// back, so it breaks the run between two abandons.
    func testAnErrorInTimeResetsTheRunOfAbandons() throws {
        let gate = VisionGate()
        let first = makeStuck(gate)
        defer { first.signal() }
        XCTAssertThrowsError(try gate.run(deadline: 5, cancel: {}) { () throws -> Int in throw StubError() }) { error in
            XCTAssertEqual(error as? StubError, StubError())
        }
        let second = makeStuck(gate)
        defer { second.signal() }
        XCTAssertEqual(gate.stuck, 2)
        XCTAssertFalse(gate.refusing, "the error in time between the two abandons reset the run")
    }

    // 5c3
    /// CHE-815: a request that stops when cancelled (late, inside the grace) is not an answer in
    /// time, so it neither breaks nor extends a run: abandon, late stop, abandon still refuses.
    /// Fails closed on purpose (PR #313 bot review).
    func testALateStopNeitherBreaksNorExtendsTheRunOfAbandons() throws {
        let gate = VisionGate()
        let first = makeStuck(gate)
        defer { first.signal() }
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        XCTAssertThrowsError(try gate.run(deadline: 0.2, grace: 2, cancel: { release.signal() }) { () -> Int in
            release.wait(); return 7
        }) { error in
            guard let f = failure(error) else { return }
            XCTAssertTrue(f.timedOut)
            XCTAssertTrue(f.message.contains("the request stopped when cancelled"), f.message)
        }
        XCTAssertEqual(gate.stuck, 1, "the late stop is not stuck")
        XCTAssertFalse(gate.refusing, "one abandon, and the late stop did not extend the run")
        let second = makeStuck(gate)
        defer { second.signal() }
        XCTAssertTrue(gate.refusing, "the late stop did not break the run, so two abandons refuse")
    }

    // 5d
    /// CHE-815: however the abandons are spread out, at most `VisionGate.stuckCap` (4) abandoned
    /// threads may be alive at once, so one process (a batch, a video, an app built on
    /// CheapshotCore) cannot leak one thread per wedge without limit. When one of them returns, the gate accepts again.
    func testTheCapOnLiveAbandonedThreadsRefuses() throws {
        XCTAssertEqual(VisionGate.stuckCap, 4)
        let gate = VisionGate()
        var releases: [DispatchSemaphore] = []
        defer { releases.forEach { $0.signal() } }
        for i in 0..<VisionGate.stuckCap {
            releases.append(makeStuck(gate))
            if i < VisionGate.stuckCap - 1 {
                XCTAssertFalse(gate.refusing, "under the cap with \(i + 1) abandoned")
                XCTAssertEqual(try gate.run(deadline: 5, cancel: {}) { 1 }, 1)   // breaks the run each time
            }
        }
        XCTAssertEqual(gate.stuck, VisionGate.stuckCap)
        XCTAssertTrue(gate.refusing)
        let ran = Counter()
        XCTAssertThrowsError(try gate.run(deadline: 10, cancel: {}) { () -> Int in ran.bump(); return 1 }) { error in
            guard let f = failure(error) else { return }
            XCTAssertTrue(f.timedOut)
            XCTAssertTrue(f.message.hasPrefix("vision: an earlier request never returned, so no new one was started"), f.message)
        }
        XCTAssertEqual(ran.value, 0)
        releases[0].signal()
        let t0 = Date()
        while gate.stuck >= VisionGate.stuckCap && seconds(since: t0) < 5 { Thread.sleep(forTimeInterval: 0.02) }
        XCTAssertEqual(gate.stuck, VisionGate.stuckCap - 1, "the returned request lowers the live count")
        XCTAssertFalse(gate.refusing)
        XCTAssertEqual(try gate.run(deadline: 5, cancel: {}) { 4 }, 4, "under the cap again, the gate accepts")
    }

    // 5e
    /// CHE-815: a gate refusing after abandons in a row accepts again once every abandoned request
    /// has returned.
    func testAbandonedRequestsThatReturnLetTheGateAcceptAgain() throws {
        let gate = VisionGate()
        let first = makeStuck(gate)
        defer { first.signal() }
        let second = makeStuck(gate)
        defer { second.signal() }
        XCTAssertTrue(gate.refusing)
        first.signal()
        let t0 = Date()
        while gate.stuck > 1 && seconds(since: t0) < 5 { Thread.sleep(forTimeInterval: 0.02) }
        XCTAssertEqual(gate.stuck, 1)
        XCTAssertTrue(gate.refusing, "one of the run is still out, so Vision still looks wedged")
        second.signal()
        XCTAssertTrue(waitUntilUnstuck(gate))
        XCTAssertFalse(gate.refusing)
        XCTAssertEqual(try gate.run(deadline: 5, cancel: {}) { 3 }, 3, "once the abandoned requests return, the gate works again")
    }

    // 5f
    /// CHE-815 review: a run of abandons is over once its own requests have all returned, even
    /// while an older abandoned request from before the run is still out. Without that, the run
    /// stayed at 2 with nothing left to reset it (a refusing gate starts nothing), and the gate
    /// refused for the rest of the process.
    func testARunEndsWhenItsOwnRequestsReturnWhileAnOlderOneIsStillOut() throws {
        let gate = VisionGate()
        let older = makeStuck(gate)                               // A: never returns in this test
        defer { older.signal() }
        XCTAssertEqual(try gate.run(deadline: 5, cancel: {}) { 1 }, 1)   // an answer in time: run 0
        let b = makeStuck(gate)
        defer { b.signal() }
        let c = makeStuck(gate)
        defer { c.signal() }
        XCTAssertEqual(gate.stuck, 3)
        XCTAssertTrue(gate.refusing, "B and C in a row: Vision looks wedged")
        b.signal()
        c.signal()
        let t0 = Date()
        while gate.stuck > 1 && seconds(since: t0) < 5 { Thread.sleep(forTimeInterval: 0.02) }
        XCTAssertEqual(gate.stuck, 1, "only A is still out")
        XCTAssertFalse(gate.refusing, "the run of B and C ended when both returned; A alone does not refuse")
        XCTAssertEqual(try gate.run(deadline: 5, cancel: {}) { 2 }, 2, "the gate starts requests again")
    }

    // 6
    func testSeparateGatesDoNotShareState() throws {
        let a = VisionGate(), b = VisionGate()
        let release = makeStuck(a)
        defer { release.signal() }
        XCTAssertEqual(try b.run(deadline: 5, cancel: {}) { 9 }, 9, "one stuck gate must not stop another")
        XCTAssertEqual(b.stuck, 0)
        release.signal()
        XCTAssertTrue(waitUntilUnstuck(a))
    }

    // 7
    func testPerformFailsAtOnceThroughARefusingGate() throws {
        let gate = VisionGate()
        let release = makeStuck(gate)
        defer { release.signal() }
        let second = makeStuck(gate)      // two in a row: the gate refuses (CHE-815)
        defer { second.signal() }
        XCTAssertTrue(gate.refusing, "this test must never start a real Vision request")
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(ctx.makeImage())
        let t0 = Date()
        XCTAssertThrowsError(try OCR.perform(VNRecognizeTextRequest(), on: image, minConfidence: 0, roi: nil, gate: gate, budget: ReadBudget())) { error in
            XCTAssertTrue(failure(error)?.timedOut ?? false, "perform must go through the gate")
        }
        XCTAssertLessThan(seconds(since: t0), 2)
        release.signal()
        second.signal()
        XCTAssertTrue(waitUntilUnstuck(gate))
    }

    // 8
    func testATimeoutInTheRegionPassIsRethrown() throws {
        XCTAssertNil(try OCR.regionLines { throw StubError() }, "an ordinary failure keeps the first-pass lines")
        XCTAssertNil(try OCR.regionLines { throw OCR.Failure(message: "vision: other") })
        XCTAssertThrowsError(try OCR.regionLines { throw OCR.Failure(message: "x", timedOut: true) }) { error in
            XCTAssertTrue((error as? OCR.Failure)?.timedOut ?? false, "a timeout must end the read")
        }
        let lines = [OCRLine(text: "a", bbox: .zero, confidence: 1)]
        XCTAssertEqual(try OCR.regionLines { lines }, lines)
    }

    // 9
    func testAFirstPassTimeoutIsAFailureNotAnEmptyRead() {
        XCTAssertThrowsError(try OCR.checked(screenshotLike: true,
                                             run: { throw OCR.Failure(message: "x", timedOut: true) },
                                             probe: { nil }, now: { 0 })) { error in
            XCTAssertTrue((error as? OCR.Failure)?.timedOut ?? false)
        }
    }

    // 10
    func testATimedOutRetryKeepsTheFirstAnswer() throws {
        var runs = 0
        let r = try OCR.checked(screenshotLike: true,
                                run: {
                                    defer { runs += 1 }
                                    if runs == 0 { return [] }
                                    throw OCR.Failure(message: "x", timedOut: true)
                                },
                                probe: { nil }, now: { 0 })
        XCTAssertEqual(runs, 2)
        XCTAssertTrue(r.retried)
        XCTAssertEqual(r.status, .empty, "a blank screenshot after a timed-out retry is the shape the hook denies")
    }

    // 11
    /// The Read hook's `timeout` in plugin/hooks/hooks.json, found from this file's path.
    func hookTimeout() throws -> Double {
        let root = URL(fileURLWithPath: #filePath)       // Tests/CheapshotCoreTests/VisionGateTests.swift
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("plugin/hooks/hooks.json"))
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let entries = try XCTUnwrap((json["hooks"] as? [String: Any])?["PreToolUse"] as? [[String: Any]])
        let read = try XCTUnwrap(entries.first { $0["matcher"] as? String == "Read" }, "no PreToolUse Read entry")
        let hooks = try XCTUnwrap(read["hooks"] as? [[String: Any]])
        let cmd = try XCTUnwrap(hooks.first { ($0["command"] as? String)?.contains("cheapshot-read.sh") == true },
                                "no cheapshot-read.sh hook")
        return try XCTUnwrap((cmd["timeout"] as? NSNumber)?.doubleValue, "the hook has no numeric timeout")
    }

    /// The hook script's own budget, the `budget=` line of plugin/hooks/cheapshot-read.sh: the
    /// watchdog that stops the binary before Claude Code's hook timeout does.
    func hookScriptBudget() throws -> Double {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent("plugin/hooks/cheapshot-read.sh"), encoding: .utf8)
        let line = try XCTUnwrap(text.split(separator: "\n").first { $0.hasPrefix("budget=") }, "no budget= line in cheapshot-read.sh")
        return try XCTUnwrap(Double(line.dropFirst("budget=".count)), "budget= is not a number: \(line)")
    }

    func testTheReadBudgetFitsUnderTheHookTimeout() throws {
        // Three clocks, nested (CHE-201). The binary's read budget (OCR.readBudget) plus one cancel
        // grace is the latest a read can end: every Vision request in one read shares the budget,
        // each request's deadline is cut to what is left of it, and only the last request can wait
        // its grace past the budget. That must end before the hook script's watchdog (`budget=` in
        // cheapshot-read.sh) stops the binary, so the binary's own "used up its budget" message
        // reaches the hook and the user gets the timeout remedy, not a bare kill. The watchdog must
        // in turn fire before Claude Code's hook timeout (hooks.json), because a hook that times out
        // lets the Read go ahead with the pixels. Raising the budget or the grace, or lowering either
        // hook number, turns this red.
        let hook = try hookTimeout()
        let watchdog = try hookScriptBudget()
        XCTAssertLessThan(OCR.readBudget + VisionGate.cancelGrace, watchdog,
                          "the read must end before the hook's \(watchdog) s watchdog")
        XCTAssertLessThan(watchdog, hook, "the watchdog must fire before the \(hook) s hooks.json timeout")
        // A request deadline never exceeds the read's budget.
        XCTAssertLessThanOrEqual(OCR.requestDeadline, OCR.readBudget)
    }
}
