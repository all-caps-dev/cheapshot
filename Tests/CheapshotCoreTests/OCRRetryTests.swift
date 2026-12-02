import XCTest
import CoreGraphics
@testable import CheapshotCore

/// The cold-start retry and the thin check in `OCR.checked`, driven with stub passes so no Vision
/// call runs, and the screenshot heuristic on synthetic bitmaps. Lines and probe boxes sit on real
/// rows (pitch 20, ink 15, as in ReadCoverageTests) so coverage, not count, decides thinness.
final class OCRRetryTests: XCTestCase {
    /// Row `i`'s box: x 60, y 40 + 20 i, 1200 x 15.
    func row(_ i: Int) -> CGRect { CGRect(x: 60, y: 40 + CGFloat(i) * 20, width: 1200, height: 15) }
    func rows(_ n: Int) -> [CGRect] { (0..<n).map(row) }

    /// `n` read lines on rows 0..<n.
    func lines(_ n: Int) -> [RenderedLine] {
        (0..<n).map { RenderedLine(n: $0 + 1, text: "line \($0)", bbox: row($0), confidence: 1, fenced: false) }
    }

    /// Runs `checked` with passes that return the given passes in order and take `seconds` each.
    /// `whole`, when given, is the banded read's whole-image request (count, seconds) on the first run.
    func drive(_ passes: [[RenderedLine]], seconds: Double = 0.4, screenshotLike: Bool = true, whole: OCR.WholeRead? = nil,
               probe: [CGRect]?) throws -> (result: OCR.CheckedLayout, runs: Int, probes: Int) {
        var runs = 0, probes = 0, clock = 0.0
        let r = try OCR.checked(screenshotLike: screenshotLike,
                                run: { defer { runs += 1; clock += seconds }; return passes[min(runs, passes.count - 1)] },
                                whole: { whole },
                                probe: { probes += 1; return probe },
                                now: { clock })
        return (r, runs, probes)
    }

    /// Counts as line passes on rows 0..<count.
    func drive(_ counts: [Int], seconds: Double = 0.4, screenshotLike: Bool = true, whole: OCR.WholeRead? = nil,
               probe: [CGRect]?) throws -> (result: OCR.CheckedLayout, runs: Int, probes: Int) {
        try drive(counts.map(lines), seconds: seconds, screenshotLike: screenshotLike, whole: whole, probe: probe)
    }

    /// The probe runs once on every read now (plan 2R); a complete warm read is still read once.
    func testWarmCompletePassRunsOnceAndProbesOnce() throws {
        let d = try drive([40], probe: rows(40))
        XCTAssertEqual(d.runs, 1); XCTAssertEqual(d.probes, 1, "the thin check needs the probe on every read")
        XCTAssertFalse(d.result.retried); XCTAssertFalse(d.result.thin); XCTAssertEqual(d.result.status, .ok)
    }

    /// CHE-227: the text path can emit main's unbanded page instead of the checked lines, and
    /// `thin` must describe the page it emits: measured against the same probe, not inherited.
    func testThinIsMeasuredOnTheEmittedPage() throws {
        let d = try drive([40], probe: rows(40))
        XCTAssertFalse(d.result.thin(emitting: nil), "the checked lines themselves read in full")
        XCTAssertTrue(d.result.thin(emitting: lines(2)), "main's page read 2 of 40 probe rows")
        XCTAssertFalse(d.result.thin(emitting: lines(40)))
        let failed = try drive([40], probe: nil)
        XCTAssertTrue(failed.result.thin(emitting: lines(40)), "a failed probe vouches for no page")
        // A stub that ran no probe keeps the flag it was given.
        let stub = OCR.CheckedLayout(lines: lines(40), retried: false, screenshotLike: true, thin: false)
        XCTAssertFalse(stub.thin(emitting: lines(2)))
    }

    func testEmptyScreenshotIsRetriedAndTheRetryWins() throws {
        let d = try drive([0, 40], probe: rows(40))
        XCTAssertEqual(d.runs, 2); XCTAssertTrue(d.result.retried)
        XCTAssertEqual(d.result.lines.count, 40); XCTAssertEqual(d.result.status, .ok); XCTAssertFalse(d.result.thin)
    }

    func testEmptyAfterRetryReportsEmptyAndRetried() throws {
        let d = try drive([0, 0], probe: rows(40))
        XCTAssertTrue(d.result.retried); XCTAssertEqual(d.result.status, .empty)
        XCTAssertTrue(d.result.screenshotLike); XCTAssertTrue(d.result.thin)
    }

    /// A warm empty read of an image that does not look like a screenshot (a photo) is an
    /// answer: not retried, so fast warm reads cost what they did. The probe finds under
    /// `minProbe` boxes, so nothing is thin either. The probe itself runs once (plan 2R).
    func testWarmEmptyPhotoIsNotRetried() throws {
        let d = try drive([0, 40], screenshotLike: false, probe: rows(2))
        XCTAssertEqual(d.runs, 1); XCTAssertFalse(d.result.retried); XCTAssertEqual(d.result.status, .empty)
        XCTAssertFalse(d.result.thin)
        XCTAssertEqual(d.probes, 1, "the thin check needs the probe on every read")
    }

    /// CHE-34: a cold empty read is retried whatever the classifier says. A wide strip or a
    /// terminal over a busy wallpaper is not screenshot-like, and a cold start that drops every
    /// line there used to come back `empty`, `retried` false: the hook passed it as pixels.
    /// The probe sees under `minProbe` boxes, so the retry is CHE-34's, not the thin check's.
    func testColdEmptyPhotoIsRetried() throws {
        let d = try drive([0, 40], seconds: 40, screenshotLike: false, probe: rows(2))
        XCTAssertEqual(d.runs, 2); XCTAssertTrue(d.result.retried); XCTAssertFalse(d.result.screenshotLike)
        XCTAssertEqual(d.result.lines.count, 40); XCTAssertEqual(d.result.status, .ok)
        XCTAssertEqual(d.probes, 1, "the probe runs once on every read, retried or not")
    }

    /// The bound: one retry, never a third pass. Still empty after it is `empty` with `retried`
    /// true, which the hook denies and `mask` refuses.
    func testColdEmptyPhotoRetriesOnceAndReportsRetried() throws {
        let d = try drive([0, 0, 0, 40], seconds: 40, screenshotLike: false, probe: rows(2))
        XCTAssertEqual(d.runs, 2, "exactly one retry")
        XCTAssertTrue(d.result.retried); XCTAssertEqual(d.result.status, .empty)
        XCTAssertFalse(d.result.screenshotLike)
    }

    /// The same bound for a screenshot-like image, warm or cold, thin or not.
    func testEmptyScreenshotRetriesOnce() throws {
        for seconds in [0.4, 40] {
            for probe in [rows(2), rows(40)] {
                let d = try drive([0, 0, 0, 40], seconds: seconds, probe: probe)
                XCTAssertEqual(d.runs, 2, "exactly one retry at \(seconds) s, probe \(probe.count)")
                XCTAssertTrue(d.result.retried); XCTAssertEqual(d.result.status, .empty)
            }
        }
    }

    /// Exactly at the cold threshold counts as cold, as for the short-pass probe.
    func testEmptyPhotoAtTheColdThresholdIsRetried() throws {
        XCTAssertTrue(try drive([0, 0], seconds: OCR.coldSeconds, screenshotLike: false, probe: rows(2)).result.retried)
        XCTAssertFalse(try drive([0, 0], seconds: OCR.coldSeconds - 0.1, screenshotLike: false, probe: rows(2)).result.retried)
    }

    /// The thin check has no classifier input: a "photo" whose probe found 40 rows the read
    /// missed is retried, and still thin when the retry finds nothing either.
    func testThinIsJudgedWhateverTheClassifierSays() throws {
        let d = try drive([0], screenshotLike: false, probe: rows(40))
        XCTAssertEqual(d.runs, 2); XCTAssertTrue(d.result.retried); XCTAssertTrue(d.result.thin)
    }

    /// The measured failure: a cold run (41 s) that dropped 8 of 40 lines.
    func testColdShortPassIsRetried() throws {
        let d = try drive([32, 40], seconds: 41, probe: rows(40))
        XCTAssertEqual(d.runs, 2); XCTAssertEqual(d.probes, 1)
        XCTAssertTrue(d.result.retried); XCTAssertEqual(d.result.lines.count, 40); XCTAssertFalse(d.result.thin)
    }

    func testColdFullPassIsKept() throws {
        // 81 accurate lines against 94 fast ones on the dense image: 0.86, not short.
        let d = try drive([81], seconds: 29, probe: rows(94))
        XCTAssertEqual(d.runs, 1); XCTAssertFalse(d.result.retried); XCTAssertFalse(d.result.thin)
    }

    func testColdPassWithTooFewProbeLinesIsKept() throws {
        let d = try drive([1, 4], seconds: 29, probe: rows(4))
        XCTAssertFalse(d.result.retried); XCTAssertFalse(d.result.thin)
    }

    /// Flipped from main's `testWarmShortPassIsNotProbed`: a warm pass that read 10 of 40 rows is
    /// probed, retried, and thin when the retry reads no more.
    func testWarmShortPassIsProbedAndRetried() throws {
        let d = try drive([10], seconds: 0.5, probe: rows(40))
        XCTAssertEqual(d.probes, 1); XCTAssertEqual(d.runs, 2)
        XCTAssertTrue(d.result.retried); XCTAssertTrue(d.result.thin)
    }

    func testRetryThatFindsLessKeepsTheFirstPass() throws {
        let d = try drive([32, 20], seconds: 41, probe: rows(40))
        XCTAssertTrue(d.result.retried); XCTAssertEqual(d.result.lines.count, 32)
        XCTAssertTrue(d.result.thin, "32 of 40 rows is under 0.85")
    }

    func testRetryThatThrowsKeepsTheFirstPass() throws {
        var runs = 0, clock = 0.0
        struct Boom: Error {}
        let r = try OCR.checked(screenshotLike: true,
                                run: { runs += 1; clock += 41; if runs == 2 { throw Boom() }; return lines(32) },
                                probe: { rows(40) }, now: { clock })
        XCTAssertTrue(r.retried); XCTAssertEqual(r.lines.count, 32); XCTAssertTrue(r.thin)
    }

    // MARK: - Thin read (plan 2R)

    /// The fast pass splits each of 40 rows into 3 boxes (120 boxes): the count ratio is 0.33,
    /// but every box lies under a read line, so the read is complete and not retried.
    func testSplitProbeOfACompleteReadIsNotThin() throws {
        let split = rows(40).flatMap { r in (0..<3).map { k in
            CGRect(x: r.minX + CGFloat(k) * 400, y: r.minY, width: 400, height: r.height)
        } }
        let d = try drive([40], probe: split)
        XCTAssertEqual(d.runs, 1); XCTAssertFalse(d.result.retried); XCTAssertFalse(d.result.thin)
    }

    /// 40 lines read in the top half against 40 probe rows over the whole page: the count is
    /// full and the place is wrong.
    func testFullCountInTheWrongPlaceIsThin() throws {
        let probe = (0..<40).map { CGRect(x: 60, y: 40 + CGFloat($0) * 40, width: 1200, height: 15) }
        let d = try drive([40], probe: probe)
        XCTAssertEqual(d.runs, 2); XCTAssertTrue(d.result.retried); XCTAssertTrue(d.result.thin)
    }

    /// A probe that failed is nil: the read is retried and stays thin, however complete it looks.
    func testProbeFailureIsThin() throws {
        let d = try drive([40], probe: nil)
        XCTAssertEqual(d.runs, 2); XCTAssertTrue(d.result.retried); XCTAssertTrue(d.result.thin)
    }

    /// Thin is judged on the pass kept (the one with more lines), not on the first: a thin first
    /// pass rescued by the retry is not thin, and a retry with more lines in the wrong place is.
    func testThinIsJudgedOnTheKeptPass() throws {
        let rescued = try drive([10, 40], probe: rows(40))
        XCTAssertTrue(rescued.result.retried); XCTAssertEqual(rescued.result.lines.count, 40)
        XCTAssertFalse(rescued.result.thin)
        let elsewhere = (0..<20).map {
            RenderedLine(n: $0 + 1, text: "x \($0)", bbox: row(60 + $0), confidence: 1, fenced: false)
        }
        let wrong = try drive([lines(10), elsewhere], probe: rows(40))
        XCTAssertEqual(wrong.result.lines.count, 20, "the retry has more lines, so it is kept")
        XCTAssertTrue(wrong.result.thin, "the kept pass covers none of the probe rows")
    }

    /// Main's cold count trigger survives: 30 cold lines against a probe of 40 boxes retries even
    /// though the 30 read lines cover all 40 boxes (the fast pass boxed 10 rows twice).
    func testColdCountShortStillRetriesWhenCoverageIsFull() throws {
        // Probe: rows 0..<30, plus a second, narrower box on rows 0..<10. 30 / 40 = 0.75 < 0.85.
        var probe = rows(30)
        for i in 0..<10 { probe.append(row(i).insetBy(dx: 100, dy: 0)) }
        XCTAssertEqual(probe.count, 40)
        XCTAssertFalse(ReadCoverage.isThin(probe: probe, read: lines(30).map(\.bbox)), "coverage is full")
        let d = try drive([30, 30], seconds: 41, probe: probe)
        XCTAssertEqual(d.runs, 2, "main's cold short-count trigger still retries")
        XCTAssertTrue(d.result.retried); XCTAssertFalse(d.result.thin)
    }

    /// A banded read is one long `run`: 40 s for a tall capture is its duration, not a cold
    /// start. With a full count and full coverage it is read once and not thin (plan 2 test 4).
    func testATiledReadOf40SecondsWithAFullCountIsNotRetried() throws {
        let d = try drive([40], seconds: 40, probe: rows(40))
        XCTAssertEqual(d.runs, 1); XCTAssertFalse(d.result.retried); XCTAssertFalse(d.result.thin)
    }

    /// Neon N1-4, R2-2: a warm banded read of a tall capture (41 s for all its requests) whose
    /// fast probe split rows (30 read lines, 40 probe boxes, every box covered) is not retried:
    /// main's count trigger reads the whole-image request, which ran warm (1.2 s). The same read
    /// with a cold whole request (30 s) and the same count retries, as main did.
    func testABandedReadsCountTriggerReadsTheWholeRequest() throws {
        var probe = rows(30)
        for i in 0..<10 { probe.append(row(i).insetBy(dx: 100, dy: 0)) }
        XCTAssertFalse(ReadCoverage.isThin(probe: probe, read: lines(30).map(\.bbox)), "coverage is full")
        let warm = try drive([30, 30], seconds: 41, whole: OCR.WholeRead(count: 30, elapsed: 1.2), probe: probe)
        XCTAssertEqual(warm.runs, 1); XCTAssertFalse(warm.result.retried); XCTAssertFalse(warm.result.thin)
        let cold = try drive([30, 30], seconds: 41, whole: OCR.WholeRead(count: 30, elapsed: 30), probe: probe)
        XCTAssertEqual(cold.runs, 2); XCTAssertTrue(cold.result.retried)
    }

    /// R2-2: 40 bands, the whole request cold (30 s) and short (2 lines) against a 300-box probe;
    /// the full banded pass reads 290 lines in 50 s and clears the thin check. Main's trigger on
    /// the whole request retries, so this retries. Failed on 950a15a, where the threshold was 3 s
    /// per request (123 s here) and the count came from the banded pass.
    func testA40BandReadWithAColdShortWholePassRetries() throws {
        XCTAssertEqual(Bands.plan(height: Bands.height + 39 * Bands.stride).count, 40)
        XCTAssertFalse(ReadCoverage.isThin(probe: rows(300), read: lines(290).map(\.bbox)), "coverage clears the thin check")
        let d = try drive([290, 290], seconds: 50, whole: OCR.WholeRead(count: 2, elapsed: 30), probe: rows(300))
        XCTAssertEqual(d.runs, 2, "main's cold short whole pass retries"); XCTAssertTrue(d.result.retried)
    }

    /// The empty branch reads the full pass, and the thin check is unchanged: an empty banded
    /// pass and a thin one retry whatever the whole request said.
    func testABandedReadStillRetriesWhenEmptyOrThin() throws {
        let empty = try drive([0, 0], seconds: OCR.coldSeconds, screenshotLike: false, whole: OCR.WholeRead(count: 0, elapsed: 0.4),
                              probe: nil)
        XCTAssertEqual(empty.runs, 2, "a cold empty pass, timed over the whole read")
        let thin = try drive([10, 10], seconds: 0.4, whole: OCR.WholeRead(count: 10, elapsed: 0.1), probe: rows(40))
        XCTAssertEqual(thin.runs, 2); XCTAssertTrue(thin.result.retried); XCTAssertTrue(thin.result.thin)
    }

    // MARK: - Screenshot heuristic

    func bitmap(_ w: Int, _ h: Int, _ paint: (CGContext) -> Void) throws -> CGImage {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        paint(ctx)
        return try XCTUnwrap(ctx.makeImage())
    }

    /// White page with dark text bars: the shape of a terminal or settings screenshot.
    func testUIShapedImageIsScreenshotLike() throws {
        let img = try bitmap(800, 600) { ctx in
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 800, height: 600))
            ctx.setFillColor(CGColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1))
            for y in stride(from: 20, to: 580, by: 30) { ctx.fill(CGRect(x: 20, y: y, width: 500, height: 12)) }
        }
        XCTAssertTrue(OCR.isScreenshotLike(img))
    }

    /// Per-pixel noise: the colour spread of a photo.
    func testNoisyImageIsNotScreenshotLike() throws {
        var rng = SystemRandomNumberGenerator()
        let img = try bitmap(400, 400) { ctx in
            for y in stride(from: 0, to: 400, by: 4) {
                for x in stride(from: 0, to: 400, by: 4) {
                    ctx.setFillColor(CGColor(red: .random(in: 0...1, using: &rng), green: .random(in: 0...1, using: &rng),
                                             blue: .random(in: 0...1, using: &rng), alpha: 1))
                    ctx.fill(CGRect(x: x, y: y, width: 4, height: 4))
                }
            }
        }
        XCTAssertLessThan(OCR.flatColorShare(img), 0.5)
        XCTAssertFalse(OCR.isScreenshotLike(img))
    }

    /// CHE-34's two real shapes, through the real classifier: neither is screenshot-like, and a
    /// stubbed cold empty first pass on each is retried. (A real cold start cannot be forced.)
    func testColdEmptyReadOfANonScreenshotFixtureIsRetried() throws {
        // A 1200 x 150 strip: a banner or one line of a terminal. Under 200 px tall, so the
        // classifier says no whatever its colours.
        let strip = try bitmap(1200, 150) { ctx in
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 1200, height: 150))
            ctx.setFillColor(CGColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1))
            ctx.fill(CGRect(x: 20, y: 60, width: 900, height: 24))
        }
        // A dark terminal panel with text bars over a noisy wallpaper: the noise spreads the
        // colours, so the 4 most common cover far less than half.
        var rng = SystemRandomNumberGenerator()
        let panel = try bitmap(800, 600) { ctx in
            for y in stride(from: 0, to: 600, by: 4) {
                for x in stride(from: 0, to: 800, by: 4) {
                    ctx.setFillColor(CGColor(red: .random(in: 0...1, using: &rng), green: .random(in: 0...1, using: &rng),
                                             blue: .random(in: 0...1, using: &rng), alpha: 1))
                    ctx.fill(CGRect(x: x, y: y, width: 4, height: 4))
                }
            }
            ctx.setFillColor(CGColor(red: 0.05, green: 0.05, blue: 0.05, alpha: 1)); ctx.fill(CGRect(x: 200, y: 150, width: 360, height: 240))
            ctx.setFillColor(CGColor(red: 0.8, green: 0.8, blue: 0.8, alpha: 1))
            for y in stride(from: 170, to: 370, by: 24) { ctx.fill(CGRect(x: 216, y: y, width: 300, height: 10)) }
        }
        for (name, img) in [("strip", strip), ("terminal over wallpaper", panel)] {
            let shot = OCR.isScreenshotLike(img)
            XCTAssertFalse(shot, "\(name) must not be screenshot-like or this test proves nothing")
            let d = try drive([0, 12], seconds: 40, screenshotLike: shot, probe: rows(2))
            XCTAssertTrue(d.result.retried, name); XCTAssertEqual(d.runs, 2, name)
            XCTAssertEqual(d.result.status, .ok, name)
        }
    }

    func testSmallImageIsNeverScreenshotLike() throws {
        let img = try bitmap(199, 800) { ctx in
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 199, height: 800))
        }
        XCTAssertEqual(OCR.flatColorShare(img), 1, accuracy: 1e-9)
        XCTAssertFalse(OCR.isScreenshotLike(img), "under 200 px on a side is an icon or a crop, not a screenshot")
    }
}
