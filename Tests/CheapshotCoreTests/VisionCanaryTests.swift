// Swift. CHE-837: mask's built-in Vision check (`VisionCanary`). The decision, the cache and the
// production wiring run with a stub reader and a fake clock (no Vision); `VisionCanaryLiveTests`
// reads the page for real.
import XCTest
import CoreGraphics
@testable import CheapshotCore

final class VisionCanaryTests: XCTestCase {
    override func setUp() { super.setUp(); VisionCanary.reset() }
    override func tearDown() { VisionCanary.reset(); super.tearDown() }

    func page() throws -> VisionCanary.Page { try XCTUnwrap(VisionCanary.page()) }

    /// Every region read in full: what a healthy Vision returns.
    func healthy(_ rows: [CGRect]) -> [VisionCanary.Read] {
        VisionCanary.regions().map { region in (region.name, region.rect, .success(rows.filter { region.rect.intersects($0) })) }
    }

    /// The page: the banding fixture's width and row size, taller than one band, every row clear
    /// of every band edge and inside at least one band whole, and nothing on it a rule would redact.
    func testThePageIsBandedAtTheFixtureWidthCutsNoRowAndHoldsNoSecret() throws {
        XCTAssertEqual(VisionCanary.width, 2880, "the 2880x5800 banding fixture's width (bot review of #361)")
        let p = try page()
        XCTAssertEqual(p.rows.count, VisionCanary.sizes.count, "every row fits")
        XCTAssertEqual(p.texts.count, p.rows.count)
        let tops = Bands.plan(height: p.image.height)
        XCTAssertGreaterThanOrEqual(tops.count, 2)
        for (a, b) in zip(p.rows, p.rows.dropFirst()) { XCTAssertLessThan(a.maxY, b.minY, "rows sit apart") }
        for (i, r) in p.rows.enumerated() {
            XCTAssertGreaterThan(r.height, 8, "row \(i) drew")
            for e in VisionCanary.bandEdges() {
                XCTAssertFalse(r.minY - Bands.edge <= e && e <= r.maxY + Bands.edge, "row \(i) \(r) is within Bands.edge of \(e)")
            }
            let whole = tops.filter { CGRect(x: 0, y: $0, width: VisionCanary.width, height: Bands.height).contains(r) }
            XCTAssertFalse(whole.isEmpty, "row \(i) is inside no band whole")
        }
        let redactor = Redactor()
        for t in p.texts { XCTAssertEqual(redactor.redact(t).text, t, "a rule matched \(t)") }
    }

    func testEveryRegionReadInFullIsHealthy() throws {
        XCTAssertNil(VisionCanary.verdict(rows: try page().rows, reads: healthy(try page().rows)))
    }

    /// Kind A of 2026-12-12, on the whole read: fewer lines, no error.
    func testAShortWholeReadIsAProblem() throws {
        let rows = try page().rows
        var reads = healthy(rows)
        reads[0].result = .success(Array(rows.dropLast(2)))
        XCTAssertEqual(VisionCanary.verdict(rows: rows, reads: reads)?.detail, "the whole page read left 2 of \(rows.count) rows unread")
    }

    /// A band that reads short is caught even though the whole read covers every row: each read
    /// is judged alone, so the merge cannot fill one in from the other.
    func testAShortBandReadIsAProblemWhenTheWholeReadIsFull() throws {
        let rows = try page().rows
        var reads = healthy(rows)
        let last = reads.count - 1
        guard case .success(let inBand) = reads[last].result else { return XCTFail() }
        reads[last].result = .success(Array(inBand.dropFirst()))
        let p = try XCTUnwrap(VisionCanary.verdict(rows: rows, reads: reads)?.detail)
        XCTAssertTrue(p.hasPrefix("the band \(last) read left 1 of "), p)
    }

    func testAnEmptyReadIsAProblem() throws {
        let rows = try page().rows
        var reads = healthy(rows)
        reads[0].result = .success([])
        XCTAssertEqual(VisionCanary.verdict(rows: rows, reads: reads)?.detail, "the whole page read left \(rows.count) of \(rows.count) rows unread")
        XCTAssertEqual(VisionCanary.verdict(rows: rows, reads: [])?.detail, "nothing was read")
    }

    /// Kind B: CRImageReaderError, or a timeout.
    func testAFailedReadIsAProblemAndNamesTheError() throws {
        let rows = try page().rows
        var reads = healthy(rows)
        reads[1].result = .failure(OCR.Failure(message: "CRImageReaderError 1"))
        let p = try XCTUnwrap(VisionCanary.verdict(rows: rows, reads: reads)?.detail)
        XCTAssertTrue(p.hasPrefix("the band 1 read failed ("), p)
        XCTAssertTrue(p.contains("CRImageReaderError 1"), p)
        XCTAssertEqual(VisionCanary.verdict(rows: rows, reads: reads)?.timedOut, false)
    }

    /// A request that ran out of time (or that VisionGate refused) is a timeout, not a misread.
    func testATimedOutReadIsMarkedAsATimeout() throws {
        let rows = try page().rows
        var reads = healthy(rows)
        reads[0].result = .failure(OCR.Failure(message: "vision: no answer after 25 s", timedOut: true))
        let p = try XCTUnwrap(VisionCanary.verdict(rows: rows, reads: reads))
        XCTAssertTrue(p.timedOut)
        XCTAssertTrue(p.detail.hasPrefix("the whole page read timed out ("), p.detail)
    }

    /// The cold-start retry: a transient failure once the check has run `OCR.coldSeconds`, timed
    /// from the check's start, not from the failed request's (a later request can fail fast after
    /// an earlier one ran cold). A quick transient failure, a timeout or a short read is the answer.
    func testOnlyACheckThatRanColdIsRetried() throws {
        let rows = try page().rows
        var reads = healthy(rows)
        reads[1].result = .failure(OCR.Failure(message: "CRImageReaderError 1", transient: true))
        XCTAssertTrue(VisionCanary.retriesCold(reads, elapsed: OCR.coldSeconds))
        XCTAssertFalse(VisionCanary.retriesCold(reads, elapsed: OCR.coldSeconds - 0.1))
        reads[1].result = .failure(OCR.Failure(message: "vision: no answer", timedOut: true, transient: true))
        XCTAssertFalse(VisionCanary.retriesCold(reads, elapsed: 30), "a timeout is not retried")
        XCTAssertFalse(VisionCanary.retriesCold(healthy(rows), elapsed: 30))
    }

    /// A healthy verdict is kept for `healthyFor` seconds, then the page is read again.
    func testAHealthyVerdictIsCachedForItsWindowOnly() throws {
        var reads = 0
        var clock = 100.0
        let rows = try page().rows
        let read: (CGImage) -> [VisionCanary.Read] = { _ in reads += 1; return self.healthy(rows) }
        XCTAssertNil(VisionCanary.problem(read: read, now: { clock }))
        clock += VisionCanary.healthyFor - 1
        XCTAssertNil(VisionCanary.problem(read: read, now: { clock }))
        XCTAssertEqual(reads, 1)
        clock += 2
        XCTAssertNil(VisionCanary.problem(read: read, now: { clock }))
        XCTAssertEqual(reads, 2)
    }

    /// A degraded verdict is never kept: every mask asks again, and a later healthy read clears it.
    func testADegradedVerdictIsNotCached() throws {
        var reads = 0
        var healthy = false
        let rows = try page().rows
        let read: (CGImage) -> [VisionCanary.Read] = { _ in
            reads += 1
            var r = self.healthy(rows)
            if !healthy { r[0].result = .success(Array(rows.prefix(3))) }
            return r
        }
        XCTAssertNotNil(VisionCanary.problem(read: read, now: { 5 }))
        XCTAssertNotNil(VisionCanary.problem(read: read, now: { 6 }))
        XCTAssertEqual(reads, 2)
        healthy = true
        XCTAssertNil(VisionCanary.problem(read: read, now: { 7 }))
        XCTAssertEqual(reads, 3)
    }

    /// A clock that went backwards does not stretch the window.
    func testAClockThatWentBackReadsAgain() throws {
        var reads = 0
        let rows = try page().rows
        let read: (CGImage) -> [VisionCanary.Read] = { _ in reads += 1; return self.healthy(rows) }
        XCTAssertNil(VisionCanary.problem(read: read, now: { 100 }))
        XCTAssertNil(VisionCanary.problem(read: read, now: { 50 }))
        XCTAssertEqual(reads, 2)
    }

    /// Production mask asks the check: `OCRSource.vision.health` goes through `VisionCanary`'s
    /// reader, so a degraded reader makes it report the problem.
    func testTheVisionSourceAsksTheCheck() throws {
        let saved = VisionCanary.reader
        defer { VisionCanary.reader = saved }
        let rows = try page().rows
        VisionCanary.reader = { _ in
            var r = self.healthy(rows)
            r[0].result = .success([])
            return r
        }
        let p = try XCTUnwrap(Masker.OCRSource.vision.health()?.detail)
        XCTAssertTrue(p.hasPrefix("the whole page read left"), p)
    }

    /// A scripted source with no `health` stands for a healthy Vision.
    func testAScriptedSourceDefaultsToHealthy() {
        let stub = Masker.OCRSource(checked: { _, _ in OCR.CheckedLayout(lines: [], retried: false, screenshotLike: false, thin: false) },
                                    layout: { _ in [] }, plain: { _, _ in [] }, bandedLayout: { _ in [] },
                                    bandedPlain: { i, _ in OCRResult(lines: [], width: i.width, height: i.height) },
                                    floor: { _, _ in [] }, mainFloor: { _, _ in [] })
        XCTAssertNil(stub.health())
    }
}

/// The real read of the check page. Needs a working Vision, like the rest of test-core's reads.
final class VisionCanaryLiveTests: XCTestCase {
    func testAHealthyVisionReadsEveryRowOfTheCheckPage() throws {
        let page = try XCTUnwrap(VisionCanary.page())
        // Warm first, as a mask's earlier passes do before it asks.
        _ = VisionCanary.liveReads(page.image)
        let t0 = Date()
        let reads = VisionCanary.liveReads(page.image)
        let secs = Date().timeIntervalSince(t0)
        print("VisionCanary: warm check of \(reads.count) requests took \(String(format: "%.2f", secs)) s")
        XCTAssertEqual(reads.count, VisionCanary.regions().count)
        XCTAssertNil(VisionCanary.verdict(rows: page.rows, reads: reads))
        // A warm check is a small part of a mask (several seconds on a tall page); 5 s would mean
        // something is wrong with the check, not just a slow Mac.
        XCTAssertLessThan(secs, 5)
    }
}
