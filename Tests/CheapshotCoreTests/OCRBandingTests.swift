// Swift. Banded OCR on the four card shapes (CHE-133, CHE-203; plan 2 test 2, revised by 2R item 5),
// through the production readers. Vision: run under the lock, one test at a time.
//   - Precondition: the whole-image read alone is thin on the three tall fixtures, and on the
//     Menlo control it is not thin while its accurate-to-fast count ratio is under 0.85 (the case
//     the count rule refused and the coverage rule accepts). The control's precondition is a hard
//     assert. A tall fixture's whole read depends on the Vision it runs on (a virtualized CI runner
//     with no Neural Engine read the retina page 121 of 132 probe boxes, not thin), so there a
//     missed precondition is printed with its ratio and the banded assertions still run.
//   - Then: the banded read covers every drawn row, every token row and both rows of every
//     two-line pair (R1, R2), and the checked read the hook and mask use is not thin.
//   - Mask: on retina and Menlo every planted token's row is under paint, counted on the padded
//     rects `Masker.painted` blacks out, not the box edges (plan 2 test 3, here in core so the
//     painted boxes are visible); timings are printed, and a fixture over 60 s warm is reported.
//     On the two 1440 px pages the bar is real main's, on the same Vision in the same process
//     (`maskHoldsMainsBar`): where main's mask throws, mask throws; where main's returns, mask may
//     return or throw, and a returned copy paints every token row. On Apple-silicon Vision real
//     main 5b1767c refuses both pages with `blankRereadRefusal` (its unbanded read sees one line,
//     then reads the masked copy as blank), and mask's first phase is main's loop, whose throw
//     passes straight through (Ryan, 2026-11-30: "A. Expect main's refusal (Recommended)";
//     reading those pages is follow-up CHE-220). The CI runner's Vision reads them differently,
//     which is why the bar is main's answer there and not a fixed refusal.
// Exact token text is not asserted: Vision misreads some tokens at 15 px (CHE-207).
import XCTest
import CoreGraphics
import CryptoKit
@testable import CheapshotCore

final class OCRBandingTests: XCTestCase {
    static let floor: Float = 0.3
    /// These tests check what a banded read covers, not how fast it is, so each read gets a
    /// 100 s budget (the one before CHE-201), not `OCR.readBudget`'s 25 s. On the CI runner's
    /// virtualized Vision, with no Neural Engine, the 30-band 1440x9640 page needs more than 25 s
    /// (PR #109 CI: the banded read stopped at 25 s), where Apple-silicon Vision reads it in
    /// under 10. A production read of that page on such a machine is refused as out of time and
    /// told to crop, which is the CHE-201 design; `VisionGateTests` pins the 25 s itself.
    /// The iOS Simulator gets 300 s, as it gets no wall-clock limit in `RedactorTests` (CHE-129):
    /// its Vision is slower again, and the first real ios-slow-banding run (PR #113, run
    /// 47001733806) spent the 100 s budget on 1440x4840 and 1440x9640. Not more than 300: the
    /// budget is per read and the suite makes dozens, so a larger one could let a slow run reach
    /// the job's 60-minute cap and be cancelled instead of failing here with a named error. Each
    /// request still has `OCR.requestDeadline`, so a hung request fails as before.
    static func budget() -> ReadBudget {
        #if targetEnvironment(simulator)
        ReadBudget(total: 300)
        #else
        ReadBudget(total: 100)
        #endif
    }

    /// A request an earlier test abandoned (it "did not stop when cancelled") keeps the shared gate
    /// stuck until Vision finally answers, and a stuck gate refuses every new request at once. On
    /// the iOS Simulator the 1440x9640 mask left one, and the next test failed with "an earlier
    /// request never returned" (PR #113, run 47021695193). Wait for it here, up to 120 s, so each
    /// test starts on a free gate; past that the test runs and fails with the gate's own error.
    /// Where nothing is stuck (as on macOS) this returns at once.
    override func setUpWithError() throws {
        try super.setUpWithError()
        let t0 = Date()
        while VisionGate.shared.stuck > 0 && Date().timeIntervalSince(t0) < 120 {
            Thread.sleep(forTimeInterval: 0.5)
        }
    }

    struct Read {
        var whole: [OCRLine], probe: [CGRect]?, banded: OCRResult, checked: OCR.CheckedLayout
        var seconds: Double
    }

    /// The whole pass, the probe, the banded read and the checked read for one fixture.
    func read(_ fx: BandingFixture) throws -> Read {
        let img = fx.image
        // Warm Vision on this image first, so the printed timing holds no cold compile.
        _ = try OCR.recognize(image: img, minConfidence: Self.floor, banded: false, budget: Self.budget())
        let whole = try OCR.recognize(image: img, minConfidence: Self.floor, banded: false, budget: Self.budget()).lines
        let probe = try OCR.fastBoxes(image: img, minConfidence: Self.floor, budget: Self.budget())
        let t0 = Date()
        let banded = try OCR.recognize(image: img, minConfidence: Self.floor, banded: true, budget: Self.budget())
        let seconds = Date().timeIntervalSince(t0)
        let checked = try OCR.recognizeLayoutChecked(image: img, minConfidence: Self.floor, banded: true, budget: Self.budget())
        return Read(whole: whole, probe: probe, banded: banded, checked: checked, seconds: seconds)
    }

    /// Rows the read leaves unread, named, for a failure message.
    func unread(_ fx: BandingFixture, _ boxes: [CGRect]) -> [String] {
        var out: [String] = []
        let drawn = fx.rows + (fx.headline.map { [$0.row] } ?? [])
        for r in ReadCoverage.unread(probe: drawn, read: boxes) { out.append("row y=\(Int(r.minY)) h=\(Int(r.height))") }
        for t in fx.tokens where !ReadCoverage.unread(probe: [t.row], read: boxes).isEmpty { out.append("token row y=\(Int(t.row.minY))") }
        for p in fx.pairs {
            for (label, r) in [("top", p.rows.0), ("bottom", p.rows.1)] where !ReadCoverage.unread(probe: [r], read: boxes).isEmpty {
                out.append("pair \(label) row y=\(Int(r.minY))")
            }
        }
        return out
    }

    func check(_ spec: BandingFixtures.Spec) throws {
        let fx = BandingFixtures.make(spec)
        let r: Read
        do {
            r = try read(fx)
        } catch let e as OCR.Failure where e.outOfBudget && Self.simulatorMayRefuse(spec) {
            // On the iOS Simulator a tall page may be refused as out of time, the answer a slow
            // machine gets by design (CHE-201: refused and told to crop). Its 1440x9640 read spent
            // the whole 300 s budget (PR #113, run 47021695193). The coverage this test checks is
            // pinned on macOS, where the read finishes; here the refusal is printed and accepted.
            print("banding \(fx.name): refused as out of time on the Simulator (allowed): \(e)")
            return
        }
        let wholeThin = ReadCoverage.isThin(probe: r.probe, read: r.whole.map(\.bbox))
        let probeCount = r.probe?.count ?? 0
        let ratio = probeCount == 0 ? 0 : Double(r.whole.count) / Double(probeCount)
        print(String(format: "banding %@: whole %d lines vs %d probe boxes (ratio %.2f, thin %@), banded %d lines in %.1fs over %d bands, checked thin %@",
                     fx.name, r.whole.count, probeCount, ratio, wholeThin ? "yes" : "no", r.banded.lines.count, r.seconds,
                     Bands.plan(height: fx.image.height).count, r.checked.thin ? "yes" : "no"))
        // Precondition. A tall fixture's depends on this machine's Vision: when it does not hold,
        // say so with the ratio and still check the banded read (it must read every row anyway).
        if spec.wholeThin {
            if !wholeThin {
                print(String(format: "banding %@: precondition not met on this Vision: the whole read is not thin (ratio %.2f); "
                             + "the banded assertions still run", fx.name, ratio))
            }
        } else {
            XCTAssertFalse(wholeThin, "\(fx.name): the control's whole read is complete")
            XCTAssertLessThan(ratio, 0.85, "\(fx.name): the control must be one the count rule would refuse")
        }
        // Banded: every drawn row read, and not thin.
        let misses = unread(fx, r.banded.lines.map(\.bbox))
        XCTAssertEqual(misses, [], "\(fx.name): banded read left rows unread")
        XCTAssertFalse(ReadCoverage.isThin(probe: r.probe, read: r.banded.lines.map(\.bbox)), "\(fx.name)")
        XCTAssertFalse(r.checked.thin, "\(fx.name): the checked read must not be refused as thin")
        XCTAssertEqual(r.checked.status, .ok, fx.name)
    }

    /// True only on the iOS Simulator and only for a tall fixture (one whose whole read is expected
    /// thin); the Menlo control and every macOS run keep the full check.
    static func simulatorMayRefuse(_ spec: BandingFixtures.Spec) -> Bool {
        #if targetEnvironment(simulator)
        spec.wholeThin
        #else
        false
        #endif
    }

    func testRetina2880x5800() throws { try check(BandingFixtures.specs[0]) }
    func testPage1440x4840() throws { try check(BandingFixtures.specs[1]) }
    func testPage1440x9640() throws { try check(BandingFixtures.specs[2]) }
    func testMenlo1920x1080() throws { try check(BandingFixtures.specs[3]) }

    // MARK: - mask

    /// `Masker.OCRSource.vision` with each read on `budget()` (100 s, 300 s on the Simulator)
    /// instead of 25 s, for the same reason as the coverage reads: these tests check what mask
    /// paints, not how fast. On the CI
    /// runner the 1920x1080 and 2880x5800 masks ran past 25 s (PR #109 CI, run 46848924597).
    /// Each closure starts a fresh budget, as `.vision` does with `ReadBudget()`.
    static let visionSource = Masker.OCRSource(
        checked: { try OCR.recognizeLayoutChecked(image: $0, minConfidence: $1, banded: true, budget: budget()) },
        layout: { try OCR.recognizeLayout(image: $0, minConfidence: 0, banded: false, budget: budget()) },
        plain: { try OCR.recognize(image: $0, minConfidence: 0, languageCorrection: $1, banded: false, budget: budget()).lines },
        bandedLayout: { try OCR.recognizeLayout(image: $0, minConfidence: 0, banded: true, budget: budget()) },
        bandedPlain: { try OCR.recognize(image: $0, minConfidence: 0, languageCorrection: $1, banded: true, budget: budget()) },
        floor: { try OCR.recognizeLayout(image: $0, minConfidence: $1, banded: true, budget: budget()) },
        mainFloor: { try OCR.recognizeLayout(image: $0, minConfidence: $1, banded: false, budget: budget()) })

    /// Mask paints over every planted token's row (at least half the row under paint) and the copy
    /// is not refused. Paint is what `Masker.paint` blacks out: each box padded by `Masker.pad`.
    func maskCheck(_ spec: BandingFixtures.Spec) throws {
        let fx = BandingFixtures.make(spec)
        _ = try OCR.recognize(image: fx.image, minConfidence: Self.floor, banded: false, budget: Self.budget())   // warm
        let t0 = Date()
        let result = try Masker.mask(fx.image, redactor: Redactor(), minConfidence: Self.floor, ocr: Self.visionSource)
        let seconds = Date().timeIntervalSince(t0)
        let paint = result.boxes.map { Masker.painted($0.rect, width: fx.image.width, height: fx.image.height) }
        let unpainted = fx.tokens.filter { !ReadCoverage.unread(probe: [$0.row], read: paint).isEmpty }
        print(String(format: "banding mask %@: %d boxes, %d rounds, %d/%d token rows painted, %.1fs%@",
                     fx.name, result.boxes.count, result.rounds, fx.tokens.count - unpainted.count, fx.tokens.count, seconds,
                     seconds > 60 ? " (over 60 s warm: report)" : ""))
        XCTAssertEqual(unpainted.map { "token row y=\(Int($0.row.minY))" }, [], "\(fx.name): token rows left unpainted")
    }

    /// Real main 5b1767c's `mask` on this Vision, as an `OCRSource` for the live `Masker.mask`.
    ///
    /// Main read everything unbanded, so every reader here is unbanded: `layout`, `plain` and the
    /// floor reads are the unbanded production readers (main's own; the unbanded read is byte for
    /// byte main's, `OCR.recognize`). `checked` is main's checked read: one unbanded layout pass,
    /// retried once only when main's frozen trigger (`ShouldRetryMain5B1767C`, fed the fast
    /// recognizer's count) says so, keeping the longer pass, and never thin (main had no thin
    /// gate). Main's mask used its checked page as its text output page, so `mainFloor` answers the
    /// original with that same page. With these, mask's phase 1 is main's loop step for step: the
    /// same first read and CHE-64 check against main's page, main's blank gate (twice on one page),
    /// no thin refusal, and main's re-read rounds with main's floor read; a throw passes through.
    ///
    /// Phase 2 cannot be switched off on a tall image, so it is made a replay: from the first
    /// banded call on, every reader answers an image it already read with its last phase-1 answer
    /// (keyed by the pixels), and the banded readers give the unbanded answers. Phase 2 then reads
    /// the original as phase 1's first read did, adds nothing, paints phase 1's boxes again (the
    /// same pixels as phase 1's last copy) and reads phase 1's last round back, so it returns
    /// phase 1's boxes. The result is main's, on this Vision.
    final class MainModel {
        var replay = false
        var answers: [String: Any] = [:]

        static func key(_ img: CGImage, _ what: String) -> String {
            let bytes = img.dataProvider?.data.map { Data(referencing: $0 as NSData) } ?? Data()
            return "\(img.width)x\(img.height):\(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()):\(what)"
        }

        /// Phase 1 asks Vision and records the answer; the replay returns the last one recorded.
        func answer<T>(_ img: CGImage, _ what: String, _ read: () throws -> T) rethrows -> T {
            let k = Self.key(img, what)
            if replay, let a = answers[k] as? T { return a }
            let a = try read()
            answers[k] = a
            return a
        }

        var source: Masker.OCRSource {
            Masker.OCRSource(
                checked: { [unowned self] img, f in
                    let shot = OCR.isScreenshotLike(img)
                    let budget = ReadBudget()
                    let run = { try OCR.recognizeLayout(image: img, minConfidence: f, banded: false, budget: budget) }
                    let t0 = Date()
                    let first = try run()
                    let elapsed = Date().timeIntervalSince(t0)
                    var lines = first, retried = false
                    if try ShouldRetryMain5B1767C.shouldRetry(firstCount: first.count, elapsed: elapsed, screenshotLike: shot,
                                                             probe: { try OCR.fastBoxes(image: img, minConfidence: f, budget: budget)?.count }) {
                        let second: [RenderedLine]
                        do { second = try run() } catch let e as OCR.Failure where e.outOfBudget { throw e } catch { second = [] }
                        lines = second.count > first.count ? second : first
                        retried = true
                    }
                    self.answers[Self.key(img, "floor \(f)")] = lines
                    return OCR.CheckedLayout(lines: lines, retried: retried, screenshotLike: shot, thin: false)
                },
                layout: { [unowned self] img in
                    try self.answer(img, "layout") { try OCR.recognizeLayout(image: img, minConfidence: 0, banded: false) }
                },
                plain: { [unowned self] img, c in
                    try self.answer(img, "plain \(c)") {
                        try OCR.recognize(image: img, minConfidence: 0, languageCorrection: c, banded: false).lines
                    }
                },
                bandedLayout: { [unowned self] img in
                    self.replay = true
                    return try self.answer(img, "layout") { try OCR.recognizeLayout(image: img, minConfidence: 0, banded: false) }
                },
                bandedPlain: { [unowned self] img, c in
                    self.replay = true
                    let lines = try self.answer(img, "plain \(c)") {
                        try OCR.recognize(image: img, minConfidence: 0, languageCorrection: c, banded: false).lines
                    }
                    return OCRResult(lines: lines, width: img.width, height: img.height)
                },
                floor: { [unowned self] img, f in
                    try self.answer(img, "floor \(f)") { try OCR.recognizeLayout(image: img, minConfidence: f, banded: false) }
                },
                mainFloor: { [unowned self] img, f in
                    try self.answer(img, "floor \(f)") { try OCR.recognizeLayout(image: img, minConfidence: f, banded: false) }
                })
        }
    }

    /// Real main's mask on `img`, through `MainModel`.
    static func mainMask(_ img: CGImage) -> Result<MaskResult, Error> {
        let model = MainModel()
        return Result { try Masker.mask(img, redactor: Redactor(), minConfidence: floor, ocr: model.source) }
    }

    /// Token rows the paint of `result` leaves showing (padded, as `Masker.paint` blacks out).
    func unpaintedTokens(_ fx: BandingFixture, _ result: MaskResult) -> [String] {
        let paint = result.boxes.map { Masker.painted($0.rect, width: fx.image.width, height: fx.image.height) }
        return fx.tokens.filter { !ReadCoverage.unread(probe: [$0.row], read: paint).isEmpty }.map { "token row y=\(Int($0.row.minY))" }
    }

    static func describe(_ r: Result<MaskResult, Error>, _ fx: BandingFixture, unpainted: (MaskResult) -> [String]) -> String {
        switch r {
        case .success(let m): return "returned, \(m.boxes.count) boxes, \(fx.tokens.count - unpainted(m).count)/\(fx.tokens.count) token rows painted"
        case .failure(let e): return "threw: \((e as? Masker.Failure)?.message ?? String(describing: e))"
        }
    }

    /// Real main's bar on this Vision: where main's mask throws, mask throws; where main's returns,
    /// mask may return or throw, and a returned copy paints every token row.
    func maskHoldsMainsBar(_ spec: BandingFixtures.Spec) throws {
        let fx = BandingFixtures.make(spec)
        _ = try OCR.recognize(image: fx.image, minConfidence: Self.floor, banded: false)   // warm
        let t0 = Date()
        let main = Self.mainMask(fx.image)
        let mainSeconds = Date().timeIntervalSince(t0)
        let t1 = Date()
        let branch = Result { try Masker.mask(fx.image, redactor: Redactor(), minConfidence: Self.floor) }
        let branchSeconds = Date().timeIntervalSince(t1)
        let which: String
        switch (main, branch) {
        case (.failure, .failure): which = "main threw, mask threw"
        case (.failure, .success): which = "main threw, mask returned: FAIL"
        case (.success, .failure): which = "main returned, mask threw (allowed)"
        case (.success, .success): which = "main returned, mask returned"
        }
        print(String(format: "banding mask vs main %@: %@; main %@ (%.1fs); mask %@ (%.1fs)", fx.name, which,
                     Self.describe(main, fx) { self.unpaintedTokens(fx, $0) }, mainSeconds,
                     Self.describe(branch, fx) { self.unpaintedTokens(fx, $0) }, branchSeconds))
        if case .failure = main {
            if case .success = branch { XCTFail("\(fx.name): real main's mask throws on this page and mask returned a copy") }
        }
        if case .success(let m) = branch {
            XCTAssertEqual(unpaintedTokens(fx, m), [], "\(fx.name): token rows left unpainted")
        }
    }

    func testMaskRetina2880x5800() throws { try maskCheck(BandingFixtures.specs[0]) }
    func testMaskPage1440x4840() throws { try maskHoldsMainsBar(BandingFixtures.specs[1]) }
    func testMaskPage1440x9640() throws { try maskHoldsMainsBar(BandingFixtures.specs[2]) }
    func testMaskMenlo1920x1080() throws { try maskCheck(BandingFixtures.specs[3]) }
}
