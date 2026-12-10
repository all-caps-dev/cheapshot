import XCTest
import CoreGraphics
@testable import CheapshotCore

/// CHE-653: one retry when a read's first pass throws a cold-start Vision error. On an `aned`
/// compile Vision can throw `CRImageReaderError` 1 at about 25 s, before any cheapshot budget is
/// spent; by the time it throws the models are compiled, so a second pass in the same process is
/// warm. Driven through the `OCR.checked` stub seam (`run` stands in for the pass that reaches
/// `perform`), so no Vision call runs. A warm error, a timeout and a spent budget are the read's
/// answer: not retried.
final class OCRColdRetryTests: XCTestCase {
    /// Row `i`'s box, as in OCRRetryTests: pitch 20, ink 15, so coverage decides thinness.
    func row(_ i: Int) -> CGRect { CGRect(x: 60, y: 40 + CGFloat(i) * 20, width: 1200, height: 15) }
    func rows(_ n: Int) -> [CGRect] { (0..<n).map(row) }

    /// `n` read lines on rows 0..<n.
    func lines(_ n: Int) -> [RenderedLine] {
        (0..<n).map { RenderedLine(n: $0 + 1, text: "line \($0)", bbox: row($0), confidence: 1, fenced: false) }
    }

    /// One stubbed pass.
    enum Step {
        case lines(Int)
        case visionError          // what `perform` throws for a Vision failure: OCR.Failure, not timed out
        case failure(OCR.Failure)
        case other(Error)
    }

    struct StubError: Error {}

    /// Drives `OCR.checked` with one stub pass per entry, each taking its own seconds, and returns
    /// the result or the thrown error plus how many passes ran. `probe` answers every probe call.
    func drive(_ steps: [(Step, Double)], screenshotLike: Bool = true, probe: [CGRect]? = nil)
        -> (result: OCR.CheckedLayout?, error: Error?, runs: Int) {
        var runs = 0, clock = 0.0
        do {
            let result = try OCR.checked(screenshotLike: screenshotLike, run: {
                let (step, seconds) = steps[min(runs, steps.count - 1)]
                defer { runs += 1; clock += seconds }
                switch step {
                case .lines(let n): return lines(n)
                case .visionError: throw OCR.Failure(message: "vision: the reader failed (CRImageReaderError 1)", transient: true)
                case .failure(let f): throw f
                case .other(let e): throw e
                }
            }, probe: { probe }, now: { clock })
            return (result, nil, runs)
        } catch {
            return (nil, error, runs)
        }
    }

    /// The acceptance: a thrown cold-start error is retried exactly once, and the retry is kept.
    func testColdStartErrorIsRetriedOnceAndTheRetryIsKept() throws {
        let d = drive([(.visionError, 25), (.lines(40), 0.4)], probe: rows(40))
        XCTAssertNil(d.error, String(describing: d.error))
        XCTAssertEqual(d.runs, 2, "exactly one retry")
        let result = try XCTUnwrap(d.result)
        XCTAssertTrue(result.retried, "a second pass ran")
        XCTAssertEqual(result.lines.count, 40)
        XCTAssertEqual(result.status, .ok)
        XCTAssertFalse(result.thin)
    }

    /// Exactly at the cold threshold counts as cold, as `shouldRetry` does.
    func testColdStartErrorAtTheThresholdIsRetried() throws {
        let d = drive([(.visionError, OCR.coldSeconds), (.lines(40), 0.4)], probe: rows(40))
        XCTAssertNil(d.error)
        XCTAssertEqual(d.runs, 2)
        XCTAssertEqual(d.result?.lines.count, 40)
    }

    /// A warm error is the read's answer: the models were already compiled, so a retry would only
    /// repeat it.
    func testWarmErrorIsNotRetried() throws {
        let d = drive([(.visionError, OCR.coldSeconds - 0.1), (.lines(40), 0.4)], probe: rows(40))
        XCTAssertEqual(d.runs, 1, "a warm error is not retried")
        let f = try XCTUnwrap(d.error as? OCR.Failure)
        XCTAssertFalse(f.timedOut)
        XCTAssertFalse(f.outOfBudget)
    }

    /// A failure `perform` did not throw (here, a band that could not be cut after a cold whole
    /// pass) fails the same way again, so it is the read's answer even when it lands after the cold
    /// threshold (Claude bot review of PR #263).
    func testDeterministicFailureAfterTheColdThresholdIsNotRetried() throws {
        let cut = OCR.Failure(message: "vision: could not cut the band at y = 1200, so the image was not read")
        XCTAssertFalse(cut.transient)
        let d = drive([(.failure(cut), 25), (.lines(40), 0.4)], probe: rows(40))
        XCTAssertEqual(d.runs, 1, "a deterministic failure is not retried")
        XCTAssertEqual((d.error as? OCR.Failure)?.message, cut.message, "the real cause is kept")
    }

    /// A first-pass timeout fails the read as before (CHE-201): the retry would cost a second
    /// deadline.
    func testTimeoutIsNotRetried() throws {
        let d = drive([(.failure(OCR.Failure(message: "vision: stopped", timedOut: true)), 40), (.lines(40), 0.4)],
                      probe: rows(40))
        XCTAssertEqual(d.runs, 1, "a timeout is not retried")
        let f = try XCTUnwrap(d.error as? OCR.Failure)
        XCTAssertTrue(f.timedOut)
    }

    /// A spent read budget fails the read as before (CHE-201): nothing starts once the budget is
    /// gone, so a retry would only throw the same stop.
    func testBudgetStopIsNotRetried() throws {
        let d = drive([(.failure(OCR.Failure(message: "vision: used up its budget", outOfBudget: true)), 40),
                       (.lines(40), 0.4)], probe: rows(40))
        XCTAssertEqual(d.runs, 1, "a budget stop is not retried")
        let f = try XCTUnwrap(d.error as? OCR.Failure)
        XCTAssertTrue(f.outOfBudget)
    }

    /// The bound: one retry on the thrown error, never a second. A retry that throws again fails
    /// the read.
    func testARetryThatThrowsAgainFailsTheRead() throws {
        let d = drive([(.visionError, 25), (.visionError, 0.4)], probe: rows(40))
        XCTAssertEqual(d.runs, 2, "exactly one retry")
        XCTAssertNotNil(d.error)
        XCTAssertNil(d.result)
    }

    /// The retry is timed on its own: the failed pass's seconds do not make a warm retry look cold,
    /// which would turn its short count against a split probe into a third pass. 40 lines over 120
    /// probe boxes is 0.33 by count but complete by coverage, so only a cold clock would retry it.
    func testTheRetryIsTimedOnItsOwn() throws {
        let split = rows(40).flatMap { r in (0..<3).map { k in
            CGRect(x: r.minX + CGFloat(k) * 400, y: r.minY, width: 400, height: r.height)
        } }
        XCTAssertEqual(split.count, 120)
        let d = drive([(.visionError, 40), (.lines(40), 0.4)], probe: split)
        XCTAssertNil(d.error)
        XCTAssertEqual(d.runs, 2, "the warm retry is not judged on the failed pass's 40 s")
        let result = try XCTUnwrap(d.result)
        XCTAssertEqual(result.lines.count, 40)
        XCTAssertFalse(result.thin)
    }

    /// The bound on passes: after a cold-error retry, the thin check may still run its own one
    /// retry (the re-run left 30 of 40 probe rows unread), and nothing runs after that. Three
    /// passes in all; a fourth stub entry is there so a loop would show as a fourth run.
    func testAThinRetryAfterAColdErrorRetryIsTheLastPass() throws {
        let d = drive([(.visionError, 25), (.lines(10), 0.4), (.lines(40), 0.4), (.lines(40), 0.4)],
                      probe: rows(40))
        XCTAssertNil(d.error, String(describing: d.error))
        XCTAssertEqual(d.runs, 3, "the cold-error retry, then at most the thin check's one retry")
        let result = try XCTUnwrap(d.result)
        XCTAssertTrue(result.retried)
        XCTAssertEqual(result.lines.count, 40, "the complete third pass is kept")
        XCTAssertFalse(result.thin)
    }

    /// Only a Vision `Failure` is a cold-start candidate: a cold throw of anything else is a
    /// programmer error and is not retried.
    func testANonVisionColdErrorIsNotRetried() throws {
        let d = drive([(.other(StubError()), 40), (.lines(40), 0.4)], probe: rows(40))
        XCTAssertEqual(d.runs, 1)
        XCTAssertNotNil(d.error as? StubError)
    }
}
