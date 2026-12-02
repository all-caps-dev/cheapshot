// Swift. The per-request Vision deadline (CHE-135): `VisionGate` driven with stub bodies, and the
// OCR error policies around it. No committed test here starts a Vision request: only test 7 makes
// a Vision type, and it goes through a gate that refuses to start one. The whole-read budget that
// caps all the requests of one read together is in ReadBudgetTests.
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

    /// Leaves `gate` with one stuck request: a body that ignores cancel, abandoned after a 0.2 s
    /// grace. Returns the semaphore that lets that body finish; the caller signals it (in a defer).
    func makeStuck(_ gate: VisionGate, file: StaticString = #filePath, line: UInt = #line) -> DispatchSemaphore {
        let release = DispatchSemaphore(value: 0)
        XCTAssertThrowsError(try gate.run(deadline: 0.2, grace: 0.2, cancel: {}, { release.wait(); return 0 }),
                             file: file, line: line)
        XCTAssertEqual(gate.stuck, 1, "the abandoned request should count as stuck", file: file, line: line)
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
    func testNoNewRequestStartsWhileOneIsStuck() throws {
        let gate = VisionGate()
        let release = makeStuck(gate)
        defer { release.signal() }
        let ran = Counter()
        let t0 = Date()
        XCTAssertThrowsError(try gate.run(deadline: 10, cancel: {}) { () -> Int in ran.bump(); return 1 }) { error in
            guard let f = failure(error) else { return }
            XCTAssertTrue(f.timedOut)
            XCTAssertTrue(f.message.contains("never returned"), f.message)
        }
        XCTAssertLessThan(seconds(since: t0), 2, "a stuck gate must refuse at once, not wait its deadline")
        XCTAssertEqual(ran.value, 0, "no new request starts while one is stuck")
        release.signal()
        XCTAssertTrue(waitUntilUnstuck(gate))
        XCTAssertEqual(try gate.run(deadline: 5, cancel: {}) { 3 }, 3, "once the stuck request returns, the gate works again")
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
    func testPerformFailsAtOnceThroughAStuckGate() throws {
        let gate = VisionGate()
        let release = makeStuck(gate)
        defer { release.signal() }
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
