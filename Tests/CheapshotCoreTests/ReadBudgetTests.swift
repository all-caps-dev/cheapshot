// Swift. The whole-read budget (CHE-135, PR #58 review): one OCR read of one image, every Vision
// request in it (first pass, region passes, probe, retry and its region passes), shares one clock.
// Driven with stub requests and a fake clock through `OCR.bounded`, the seam `OCR.perform` uses,
// so no test waits on real Vision. Only the last tests make Vision types, and a spent budget stops
// each before a request starts.
import XCTest
import CoreGraphics
import Vision
@testable import CheapshotCore

final class ReadBudgetTests: XCTestCase {
    /// A fake clock the stub requests move forward. Locked: a stub runs on the gate's thread.
    final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var t = 0.0
        var now: Double { lock.lock(); defer { lock.unlock() }; return t }
        func advance(_ s: Double) { lock.lock(); t += s; lock.unlock() }
    }

    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        func bump() { lock.lock(); n += 1; lock.unlock() }
        var value: Int { lock.lock(); defer { lock.unlock() }; return n }
    }

    func budget(_ clock: Clock, total: TimeInterval = 100) -> ReadBudget {
        ReadBudget(total: total, now: { clock.now })
    }

    /// One stub Vision request that "takes" `seconds` on the fake clock and returns `value`.
    func request<T>(_ b: ReadBudget, _ clock: Clock, takes seconds: Double, gate: VisionGate = VisionGate(),
                    ran: Counter? = nil, returning value: T) throws -> T {
        try OCR.bounded(budget: b, deadline: OCR.requestDeadline, gate: gate, cancel: {}) {
            ran?.bump(); clock.advance(seconds); return value
        }
    }

    func assertOutOfBudget(_ error: Error, file: StaticString = #filePath, line: UInt = #line) {
        guard let f = error as? OCR.Failure else { return XCTFail("expected OCR.Failure, got \(error)", file: file, line: line) }
        XCTAssertTrue(f.timedOut, "a spent budget is a timeout to every caller: \(f)", file: file, line: line)
        XCTAssertTrue(f.outOfBudget, f.message, file: file, line: line)
        XCTAssertTrue(f.message.contains("budget"), f.message, file: file, line: line)
    }

    func lines(_ n: Int) -> [RenderedLine] {
        (0..<n).map { RenderedLine(n: $0 + 1, text: "line \($0)", bbox: .zero, confidence: 1, fenced: false) }
    }

    func testAFastReadIsUnchanged() throws {
        let clock = Clock(), b = budget(clock)
        for i in 0..<5 { XCTAssertEqual(try request(b, clock, takes: 0.3, returning: i), i) }
        XCTAssertEqual(b.remaining, 98.5, accuracy: 1e-9)
    }

    func testSlowRequestsEachUnderTheDeadlineThatTogetherPassTheBudgetFailTheRead() throws {
        // 40 s each: none comes near the 50 s request deadline, but the third ends at 120 s.
        let clock = Clock(), b = budget(clock), ran = Counter()
        XCTAssertEqual(try request(b, clock, takes: 40, ran: ran, returning: 1), 1)
        XCTAssertEqual(try request(b, clock, takes: 40, ran: ran, returning: 2), 2)
        XCTAssertThrowsError(try request(b, clock, takes: 40, ran: ran, returning: 3)) { assertOutOfBudget($0) }
        // And nothing new starts once it is spent.
        XCTAssertThrowsError(try request(b, clock, takes: 0.1, ran: ran, returning: 4)) { assertOutOfBudget($0) }
        XCTAssertEqual(ran.value, 3, "a spent budget starts no request")
    }

    func testASpentBudgetStartsNoRequestAndCancelsNothing() {
        let clock = Clock(), b = budget(clock)
        clock.advance(100)
        let ran = Counter(), cancels = Counter()
        XCTAssertThrowsError(try OCR.bounded(budget: b, deadline: 50, gate: VisionGate(), cancel: { cancels.bump() }) { ran.bump(); return 0 }) {
            assertOutOfBudget($0)
        }
        XCTAssertEqual(ran.value, 0); XCTAssertEqual(cancels.value, 0)
    }

    func testASpentBudgetSaysTheImageTookTooLongAndHowToRecover() {
        // CHE-201: the message keeps the words the Claude Code hook matches (said_out_of_time in
        // plugin/hooks/cheapshot-read.sh, up to "so it was stopped"), then tells a person at a
        // terminal what to do. The real budget, so the number in the message is the shipped one.
        let clock = Clock(), b = budget(clock, total: OCR.readBudget)
        clock.advance(OCR.readBudget)
        XCTAssertThrowsError(try OCR.bounded(budget: b, deadline: OCR.requestDeadline, gate: VisionGate(), cancel: {}) { 0 }) {
            let m = ($0 as? OCR.Failure)?.message ?? ""
            XCTAssertTrue(m.hasPrefix("vision: the read used up its 25 s budget, so it was stopped"), m)
            XCTAssertTrue(m.hasSuffix(": the image took too long to read; retry, or crop it"), m)
        }
    }

    func testTheRequestDeadlineIsCutToWhatIsLeftOfTheBudget() {
        // Real clock: 0.3 s of budget left and a 50 s request deadline. The request blocks until it
        // is cancelled, so it must be cancelled at the budget, not at 50 s.
        let b = ReadBudget(total: 0.3)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let cancels = Counter()
        let t0 = Date()
        XCTAssertThrowsError(try OCR.bounded(budget: b, deadline: 50, gate: VisionGate(), cancel: { cancels.bump(); release.signal() }) { () -> Int in
            release.wait(); return 0
        }) { assertOutOfBudget($0) }
        let elapsed = Date().timeIntervalSince(t0)
        XCTAssertGreaterThanOrEqual(elapsed, 0.3)
        XCTAssertLessThan(elapsed, 5, "cut at the budget, not at the 50 s request deadline")
        XCTAssertEqual(cancels.value, 1)
    }

    func testAnOrdinaryRequestTimeoutWithBudgetLeftIsNotOutOfBudget() {
        // The request deadline (0.2 s here) fires long before the 100 s budget: a plain timeout,
        // which the retry and the probe may still swallow.
        let b = ReadBudget(total: 100)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        XCTAssertThrowsError(try OCR.bounded(budget: b, deadline: 0.2, gate: VisionGate(), cancel: { release.signal() }) { () -> Int in
            release.wait(); return 0
        }) { error in
            let f = error as? OCR.Failure
            XCTAssertEqual(f?.timedOut, true); XCTAssertEqual(f?.outOfBudget, false, f?.message ?? "")
        }
    }

    // The reviewer's case: a slow, not hung, cold read. 41 s first pass that reads blank, 30 s
    // region pass, then the retry's 41 s first pass: no request passes 50 s, the read passes 100 s.
    func testABudgetSpentInTheRetryFailsTheReadInsteadOfKeepingTheFirstAnswer() {
        let clock = Clock(), b = budget(clock)
        var runs = 0
        XCTAssertThrowsError(try OCR.checked(screenshotLike: true, run: {
            defer { runs += 1 }
            let first: [RenderedLine] = try request(b, clock, takes: 41, returning: runs == 0 ? [] : lines(20))
            _ = try request(b, clock, takes: 30, returning: 0)            // a region pass
            return first
        }, probe: { nil }, now: { clock.now })) { assertOutOfBudget($0) }
        XCTAssertEqual(runs, 2, "the retry ran and spent the budget")
    }

    func testABudgetSpentInTheProbeFailsTheRead() {
        // A cold first pass (60 s) with text, so the probe runs; the probe spends the rest.
        let clock = Clock(), b = budget(clock)
        XCTAssertThrowsError(try OCR.checked(screenshotLike: true,
                                             run: { try request(b, clock, takes: 60, returning: lines(10)) },
                                             probe: { try request(b, clock, takes: 45, returning: [CGRect]?.some([])) },
                                             now: { clock.now })) { assertOutOfBudget($0) }
    }

    func testARetryWithinTheBudgetStillWorks() throws {
        // A blank 41 s cold pass and a warm 1 s retry: 42 s, well inside the budget.
        let clock = Clock(), b = budget(clock)
        var runs = 0
        let r = try OCR.checked(screenshotLike: true, run: {
            defer { runs += 1 }
            let out: [RenderedLine] = try request(b, clock, takes: runs == 0 ? 41 : 1, returning: runs == 0 ? [] : lines(20)); return out
        }, probe: { nil }, now: { clock.now })
        XCTAssertTrue(r.retried); XCTAssertEqual(r.lines.count, 20); XCTAssertEqual(r.status, .ok)
    }

    // MARK: - The budget reaches every Vision entry point (a spent one stops each before Vision runs)

    /// A budget already used up. The clock moves after the budget is made: it starts counting
    /// at creation, so a clock moved first would leave the whole budget.
    func spent() -> ReadBudget {
        let clock = Clock()
        let b = ReadBudget(total: 100, now: { clock.now })
        clock.advance(1000)
        XCTAssertLessThanOrEqual(b.remaining, 0)
        return b
    }

    func tiny() throws -> CGImage {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try XCTUnwrap(ctx.makeImage())
    }

    func testPerformChecksTheBudgetBeforeStartingVision() throws {
        let image = try tiny()
        XCTAssertThrowsError(try OCR.perform(VNRecognizeTextRequest(), on: image, minConfidence: 0, roi: nil,
                                             gate: VisionGate(), budget: spent())) { assertOutOfBudget($0) }
    }

    func testEveryReadEntryPointTakesTheBudget() throws {
        let image = try tiny()
        for banded in [false, true] {
            XCTAssertThrowsError(try OCR.recognize(image: image, minConfidence: 0, banded: banded, budget: spent())) { assertOutOfBudget($0) }
            XCTAssertThrowsError(try OCR.recognizeLayout(image: image, minConfidence: 0, banded: banded, budget: spent())) { assertOutOfBudget($0) }
            XCTAssertThrowsError(try OCR.recognizeLayoutChecked(image: image, minConfidence: 0, banded: banded, budget: spent())) {
                assertOutOfBudget($0)
            }
        }
        XCTAssertThrowsError(try OCR.fastBoxes(image: image, minConfidence: 0, budget: spent()),
                             "the probe must not swallow a spent budget") { assertOutOfBudget($0) }
    }

    // MARK: - Banded reads fail whole (CHE-133)

    func tall(_ height: Int) throws -> CGImage {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 64, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try XCTUnwrap(ctx.makeImage())
    }

    /// A spent budget stops a banded read of a tall image before its first request, as any read.
    func testABandedReadOfATallImageTakesTheBudget() throws {
        let image = try tall(3 * Bands.height)
        XCTAssertThrowsError(try OCR.recognize(image: image, minConfidence: 0, banded: true, budget: spent())) { assertOutOfBudget($0) }
    }

    /// One band that fails fails the read: no partial page, whatever the failure.
    func testABandFailureFailsTheRead() throws {
        let image = try tall(3 * Bands.height)
        let tops = Bands.plan(height: image.height)
        XCTAssertGreaterThan(tops.count, 2)
        for failing in tops.indices {
            for error: Error in [OCR.Failure(message: "vision: band"), OCR.Failure(message: "x", timedOut: true),
                                 OCR.Failure(message: "x", outOfBudget: true)] {
                var calls = 0
                XCTAssertThrowsError(try OCR.readBands(image, tops: tops, whole: [], minConfidence: 0) { _ in
                    defer { calls += 1 }
                    if calls == failing { throw error }
                    return [OCRLine(text: "band \(calls)", bbox: CGRect(x: 4, y: 100, width: 40, height: 16), confidence: 1)]
                }) { XCTAssertEqual(($0 as? OCR.Failure)?.message, (error as? OCR.Failure)?.message) }
                XCTAssertEqual(calls, failing + 1, "no band runs after the one that failed")
            }
        }
    }

    /// Each band is cropped full width and full height, and its boxes come back in image pixels.
    func testBandsAreFullWidthCropsMovedBackIntoTheImage() throws {
        let image = try tall(3 * Bands.height)
        let tops = Bands.plan(height: image.height)
        var k = 0
        let r = try OCR.readBands(image, tops: tops, whole: [], minConfidence: 0) { crop in
            XCTAssertEqual(crop.width, image.width); XCTAssertEqual(crop.height, Bands.height)
            defer { k += 1 }
            return [OCRLine(text: "band \(k)", bbox: CGRect(x: 4, y: 100, width: 40, height: 16), confidence: 1)]
        }
        XCTAssertEqual(r.lines.map(\.bbox.minY), tops.map { CGFloat($0 + 100) })
        XCTAssertEqual(r.width, image.width); XCTAssertEqual(r.height, image.height)
    }

    /// Merge rule 5: a fragment cut in every band that holds it, with no kept line over it, comes
    /// back at confidence 0. A read at a floor above 0 drops it (the text output and the thin
    /// check); a read at 0 keeps it (mask's banded passes paint it).
    func testACutFragmentIsDroppedAtTheFloorAndKeptAtZero() throws {
        let image = try tall(3 * Bands.height)
        let tops = Bands.plan(height: image.height)
        // Band 0 sees a line ending 1 px above its bottom edge (an interior edge), so it is cut;
        // no other band returns it, so nothing covers the fragment.
        let fragment = OCRLine(text: "sliced", bbox: CGRect(x: 4, y: CGFloat(Bands.height) - 12, width: 40, height: 11), confidence: 0.9)
        func read(_ floor: Float) throws -> OCRResult {
            var k = 0
            return try OCR.readBands(image, tops: tops, whole: [], minConfidence: floor) { _ in
                defer { k += 1 }
                return k == 0 ? [fragment] : []
            }
        }
        let atZero = try read(0)
        XCTAssertEqual(atZero.lines.map(\.text), ["sliced"])
        XCTAssertEqual(atZero.lines.map(\.confidence), [0])
        XCTAssertEqual(try read(0.3).lines, [], "the text path drops the fragment at the floor")
    }

    /// Over `maxBands` is refused before any request runs: a fresh budget, and still no Vision.
    func testOverMaxBandsIsRefusedBeforeAnyRequest() throws {
        let tallest = Bands.height + (Bands.maxBands - 1) * Bands.stride
        let image = try tall(tallest + 1)
        XCTAssertThrowsError(try OCR.recognize(image: image, minConfidence: 0, banded: true, budget: spent())) { error in
            let f = error as? OCR.Failure
            XCTAssertEqual(f?.outOfBudget, false, "refused for its height, before the budget is even asked")
            XCTAssertTrue(f?.message.contains("band limit") ?? false, f?.message ?? "")
        }
    }
}
