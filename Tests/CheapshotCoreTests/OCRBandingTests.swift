// Swift. Banded OCR on the four card shapes (CHE-133, CHE-203; plan 2 test 2, revised by 2R item 5),
// through the production readers. Vision: run under the lock, one test at a time.
//   - Precondition: the whole-image read alone is thin on the three tall fixtures ("or this test
//     proves nothing"), and on the Menlo control it is not thin while its accurate-to-fast count
//     ratio is under 0.85 (the case the count rule refused and the coverage rule accepts).
//   - Then: the banded read covers every drawn row, every token row and both rows of every
//     two-line pair (R1, R2), and the checked read the hook and mask use is not thin.
//   - Mask: every planted token's row is painted on all four (plan 2 test 3, here in core so the
//     painted boxes are visible); timings are printed, and a fixture over 60 s warm is reported.
// Exact token text is not asserted: Vision misreads some tokens at 15 px (CHE-207).
import XCTest
import CoreGraphics
@testable import CheapshotCore

final class OCRBandingTests: XCTestCase {
    static let floor: Float = 0.3

    struct Read {
        var whole: [OCRLine], probe: [CGRect]?, banded: OCRResult, checked: OCR.CheckedLayout
        var seconds: Double
    }

    /// The whole pass, the probe, the banded read and the checked read for one fixture.
    func read(_ fx: BandingFixture) throws -> Read {
        let img = fx.image
        // Warm Vision on this image first, so the printed timing holds no cold compile.
        _ = try OCR.recognize(image: img, minConfidence: Self.floor, banded: false)
        let whole = try OCR.recognize(image: img, minConfidence: Self.floor, banded: false).lines
        let probe = try OCR.fastBoxes(image: img, minConfidence: Self.floor, budget: ReadBudget())
        let t0 = Date()
        let banded = try OCR.recognize(image: img, minConfidence: Self.floor)
        let seconds = Date().timeIntervalSince(t0)
        let checked = try OCR.recognizeLayoutChecked(image: img, minConfidence: Self.floor)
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
        let r = try read(fx)
        let wholeThin = ReadCoverage.isThin(probe: r.probe, read: r.whole.map(\.bbox))
        let probeCount = r.probe?.count ?? 0
        let ratio = probeCount == 0 ? 0 : Double(r.whole.count) / Double(probeCount)
        print(String(format: "banding %@: whole %d lines vs %d probe boxes (ratio %.2f, thin %@), banded %d lines in %.1fs over %d bands, checked thin %@",
                     fx.name, r.whole.count, probeCount, ratio, wholeThin ? "yes" : "no", r.banded.lines.count, r.seconds,
                     Bands.plan(height: fx.image.height).count, r.checked.thin ? "yes" : "no"))
        // Precondition.
        if spec.wholeThin {
            XCTAssertTrue(wholeThin, "\(fx.name): the whole read alone must be thin, or this test proves nothing")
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

    func testRetina2880x5800() throws { try check(BandingFixtures.specs[0]) }
    func testPage1440x4840() throws { try check(BandingFixtures.specs[1]) }
    func testPage1440x9640() throws { try check(BandingFixtures.specs[2]) }
    func testMenlo1920x1080() throws { try check(BandingFixtures.specs[3]) }

    // MARK: - mask

    /// Mask paints a box over every planted token's row (at least half the row's ink under paint)
    /// and the copy is not refused.
    func maskCheck(_ spec: BandingFixtures.Spec) throws {
        let fx = BandingFixtures.make(spec)
        _ = try OCR.recognize(image: fx.image, minConfidence: Self.floor, banded: false)   // warm
        let t0 = Date()
        let result = try Masker.mask(fx.image, redactor: Redactor(), minConfidence: Self.floor)
        let seconds = Date().timeIntervalSince(t0)
        let paint = result.boxes.map(\.rect)
        let unpainted = fx.tokens.filter { !ReadCoverage.unread(probe: [$0.row], read: paint).isEmpty }
        print(String(format: "banding mask %@: %d boxes, %d rounds, %d/%d token rows painted, %.1fs%@",
                     fx.name, result.boxes.count, result.rounds, fx.tokens.count - unpainted.count, fx.tokens.count, seconds,
                     seconds > 60 ? " (over 60 s warm: report)" : ""))
        XCTAssertEqual(unpainted.map { "token row y=\(Int($0.row.minY))" }, [], "\(fx.name): token rows left unpainted")
    }

    func testMaskRetina2880x5800() throws { try maskCheck(BandingFixtures.specs[0]) }
    func testMaskPage1440x4840() throws { try maskCheck(BandingFixtures.specs[1]) }
    func testMaskPage1440x9640() throws { try maskCheck(BandingFixtures.specs[2]) }
    func testMaskMenlo1920x1080() throws { try maskCheck(BandingFixtures.specs[3]) }
}
