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
//   - Mask: on every fixture mask returns a copy and every planted token's row is under paint,
//     counted on the padded rects `Masker.painted` blacks out, not the box edges (plan 2 test 3,
//     here in core so the painted boxes are visible); timings are printed, and a fixture over
//     60 s warm is reported. Tokens whose row crosses an interior edge of the production band plan
//     (`Bands.plan`) are counted apart: each banded fixture must hold some, and every one, like the
//     headline, must be fully under paint (CHE-220: a secret on a band seam is still found and
//     masked, all of it).
//   - The two 1440 px pages: real main 5b1767c refused both with `blankRereadRefusal` on
//     Apple-silicon Vision, and until CHE-220 so did mask (Ryan, 2026-11-30: "A. Expect main's
//     refusal (Recommended)"). The cause was not the read: Vision boxed the headline from x=-2.66,
//     `Masker.painted` clips paint to the image, so the painted headline counted as unpainted and
//     the correct blank re-read was refused. `Masker.rereadProvesNothing` now clips seen boxes to
//     the image first (`MaskRereadTests`, CHE-220), and both pages return with every token row
//     painted, so they take the same bar as retina and Menlo. The CI runner's Vision never hit
//     that refusal: there main returned painting 2 of 83 and 2 of 169 token rows, and mask
//     returned with all of them painted when its reads had time (runs 46796724423, 46811762426);
//     on the 25 s production budget its reads run out and mask refuses the page as too slow
//     (run 46997269080), the CHE-201 design, which is why `maskCheck` reads on `budget()`.
// Exact token text is not asserted: Vision misreads some tokens at 15 px (CHE-207).
import XCTest
import CoreGraphics
@testable import CheapshotCore
@testable import CheapshotPortable

final class OCRBandingTests: XCTestCase {
    static let floor: Float = 0.3
    /// These tests check what a banded read covers, not how fast it is, so each read gets a
    /// 100 s budget (the one before CHE-201), not `OCR.readBudget`'s 25 s. On the CI runner's
    /// virtualized Vision, with no Neural Engine, the 30-band 1440x9640 page needs more than 25 s
    /// (PR #109 CI: the banded read stopped at 25 s), where Apple-silicon Vision reads it in
    /// under 10. A production read of that page on such a machine is refused as out of time and
    /// told to crop, which is the CHE-201 design; `VisionGateTests` pins the 25 s itself.
    static func budget() -> ReadBudget { ReadBudget(total: 100) }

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
        let r = try read(fx)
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

    func testRetina2880x5800() throws { try check(BandingFixtures.specs[0]) }
    func testPage1440x4840() throws { try check(BandingFixtures.specs[1]) }
    func testPage1440x9640() throws { try check(BandingFixtures.specs[2]) }
    func testMenlo1920x1080() throws { try check(BandingFixtures.specs[3]) }

    // MARK: - mask

    /// `Masker.OCRSource.vision` with each read on `budget()` (100 s) instead of 25 s, for the same
    /// reason as the coverage reads: these tests check what mask paints, not how fast. On the CI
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
        // CHE-220: the headline and the tokens on a band seam must be fully under paint, not
        // just half (`ReadCoverage.boxShare`): half a row painted can leave half the secret
        // showing. The headline is the secret every band cuts (240 px ink, 192 px overlap); the
        // fixture plants a token on every row that crosses a band edge for each height in
        // `edgeHeights`, and these are the rows that cross an edge of the plan production uses,
        // the ones a band read sees cut. Measured on Apple-silicon Vision, every one is 1.00.
        // CHE-353: every mask fixture draws a headline; one without it fails here, so the check
        // cannot be skipped by a Spec that leaves `headline` false.
        let headline = try XCTUnwrap(fx.headline, "\(fx.name): no headline drawn, so the headline paint check never ran")
        XCTAssertGreaterThanOrEqual(try Self.paintedShare(headline.row, paint), Self.fullShare, "\(fx.name): the headline secret not fully painted")
        let seams = Self.seamEdges(height: fx.image.height)
        guard !seams.isEmpty else { return }
        let onSeam = fx.tokens.filter { t in seams.contains { CGFloat($0) > t.row.minY && CGFloat($0) < t.row.maxY } }
        let seamShort = try onSeam.filter { try Self.paintedShare($0.row, paint) < Self.fullShare }
        print("banding mask \(fx.name): \(onSeam.count - seamShort.count)/\(onSeam.count) seam token rows fully painted")
        XCTAssertFalse(onSeam.isEmpty, "\(fx.name): no planted token crosses a band edge, so the seam case is untested")
        XCTAssertEqual(try seamShort.map { String(format: "seam token row y=%d painted %.2f", Int($0.row.minY), try Self.paintedShare($0.row, paint)) }, [],
                       "\(fx.name): a token on a band seam not fully painted")
    }

    /// The share a row must have under paint to count as fully painted: 1 less rounding.
    static let fullShare: CGFloat = 0.99

    /// A row `paintedShare` cannot measure: no area, or a NaN or infinite one.
    struct NoArea: Error, CustomStringConvertible {
        let row: CGRect
        var description: String { "row \(row) has no finite area, so its painted share is not a number" }
    }

    /// The share of `row`'s area under the union of `paint`. Throws `NoArea` for a row with zero,
    /// negative or non-finite area (CHE-353): the share would be NaN, and NaN compares false, so a
    /// `< fullShare` filter would pass the row as fully painted.
    static func paintedShare(_ row: CGRect, _ paint: [CGRect]) throws -> CGFloat {
        let area = row.width * row.height
        guard !row.isNull, area.isFinite, area > 0 else { throw NoArea(row: row) }
        let parts = paint.compactMap { p -> CGRect? in
            let i = p.intersection(row)
            return i.isNull || i.width <= 0 || i.height <= 0 ? nil : i
        }
        return ReadCoverage.unionArea(parts) / area
    }

    /// CHE-353: a row with no area is an error, not a NaN share; a real row still measures.
    /// No Vision: this one runs in milliseconds.
    func testPaintedShareRefusesARowWithNoArea() throws {
        let paint = [CGRect(x: 0, y: 0, width: 100, height: 100)]
        for row in [CGRect(x: 10, y: 10, width: 50, height: 0), CGRect(x: 10, y: 10, width: 0, height: 20),
                    CGRect(x: 10, y: 10, width: CGFloat.nan, height: 20), CGRect(x: 10, y: 10, width: CGFloat.infinity, height: 20),
                    CGRect.null] {
            XCTAssertThrowsError(try Self.paintedShare(row, paint), "\(row)") { XCTAssertTrue($0 is NoArea, "\(row): \($0)") }
        }
        XCTAssertEqual(try Self.paintedShare(CGRect(x: 10, y: 10, width: 50, height: 20), paint), 1, accuracy: 1e-9)
        XCTAssertEqual(try Self.paintedShare(CGRect(x: 50, y: 90, width: 100, height: 20), paint), 0.25, accuracy: 1e-9)
    }

    /// Interior edges of the production band plan for an image `height` tall: each band's top
    /// (bar the first) and each band's bottom (bar the last). Empty when the image is one band.
    static func seamEdges(height: Int) -> [Int] {
        let tops = Bands.plan(height: height)
        guard tops.count > 1 else { return [] }
        return tops.dropFirst() + tops.dropLast().map { $0 + Bands.height }
    }

    func testMaskRetina2880x5800() throws { try maskCheck(BandingFixtures.specs[0]) }
    func testMaskPage1440x4840() throws { try maskCheck(BandingFixtures.specs[1]) }
    func testMaskPage1440x9640() throws { try maskCheck(BandingFixtures.specs[2]) }
    func testMaskMenlo1920x1080() throws { try maskCheck(BandingFixtures.specs[3]) }
}
