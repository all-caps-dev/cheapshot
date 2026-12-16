// Swift. CHE-837: a short read must not leave rows unpainted. Two layers, each driven here with a
// scripted `OCRSource`, so no Vision call runs:
// 1. Every line the fast probe read that the checked read left unread is painted, with no share
//    of slack (the 2026-12-12 leak: 4 of about 130 rows dropped, under `thin`'s 15%).
// 2. A degraded Vision (`OCRSource.health` reports a problem) refuses with the named
//    `Masker.degradedRefusal`, after the blank and thin gates.
import XCTest
import CoreGraphics
@testable import CheapshotCore

final class MaskShortReadTests: XCTestCase {
    static let fakeToken = "ghp_" + "Fake1234Test5678" + "Demo9012Abcd"   // built from parts; not a credential

    func blank(width: Int, height: Int) throws -> CGImage {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(ctx.makeImage())
    }

    /// `count` rows 18 px apart; the rows in `tokens` hold the fake token, the rest plain words.
    func rows(_ count: Int, tokens: Set<Int>) -> [OCRLine] {
        (0..<count).map { i in
            OCRLine(text: tokens.contains(i) ? "token " + Self.fakeToken : "plain words on row \(i) here",
                    bbox: CGRect(x: 10, y: 10 + 18 * CGFloat(i), width: 300, height: 14), confidence: 0.9)
        }
    }

    /// Every pass (checked, warm, banded, floor) reads `read`; the checked read's probe read
    /// `probe`; `health` is the Vision check's answer.
    func source(read: [OCRLine], probe: [OCRLine]?, thin: Bool = false, health: String? = nil) -> Masker.OCRSource {
        let rendered = Layout.render(read)
        var checked = OCR.CheckedLayout(lines: rendered, retried: false, screenshotLike: true, thin: thin)
        checked.probeLines = probe
        return Masker.OCRSource(
            checked: { _, _ in checked },
            layout: { _ in rendered }, plain: { _, _ in read },
            bandedLayout: { _ in rendered }, bandedPlain: { img, _ in OCRResult(lines: read, width: img.width, height: img.height) },
            floor: { _, _ in rendered }, mainFloor: { _, _ in rendered },
            health: { health.map { VisionCanary.Problem(detail: $0) } })
    }

    func painted(_ row: CGRect, _ r: MaskResult) -> Bool {
        r.boxes.contains { Masker.covered(row, by: $0.rect) }
    }

    /// The probe read a token row every accurate pass dropped, and the read is not thin: the row
    /// is painted anyway.
    func testAProbeRowTheReadMissedIsPainted() throws {
        let all = rows(10, tokens: [9])
        let read = Array(all.prefix(9))
        let r = try Masker.mask(try blank(width: 400, height: 220), redactor: Redactor(), minConfidence: 0.3,
                                ocr: source(read: read, probe: all))
        XCTAssertTrue(painted(all[9].bbox, r), "the dropped token row must be painted")
    }

    /// A dropped row with no secret on it is painted too: the read cannot know what it missed.
    func testADroppedPlainRowIsPaintedToo() throws {
        let all = rows(10, tokens: [])
        let r = try Masker.mask(try blank(width: 400, height: 220), redactor: Redactor(), minConfidence: 0.3,
                                ocr: source(read: Array(all.prefix(9)), probe: all))
        XCTAssertTrue(painted(all[9].bbox, r))
        XCTAssertFalse(painted(all[0].bbox, r), "a row the read saw clean stays unpainted")
    }

    /// The paint logic on the ticket's numbers: 4 token rows of 130 dropped (3%, so not thin), on a
    /// banded page, all painted when the probe read them. It does not show that the fast probe
    /// reads those rows on the real 2880x5800 fixture: the probe is one downscaled whole-image
    /// request and may miss small rows, and then only the check page refuses (bot review of #361).
    func testFourOfAHundredThirtyDroppedRowsAreAllPainted() throws {
        let dropped: Set<Int> = [0, 41, 87, 129]
        let all = rows(130, tokens: dropped)
        let read = all.enumerated().filter { !dropped.contains($0.offset) }.map(\.element)
        let image = try blank(width: 400, height: 2400)
        XCTAssertFalse(Bands.plan(height: image.height).isEmpty, "the page must take the banded path")
        let r = try Masker.mask(image, redactor: Redactor(), minConfidence: 0.3, ocr: source(read: read, probe: all))
        for i in dropped { XCTAssertTrue(painted(all[i].bbox, r), "row \(i) left unpainted") }
    }

    /// A token the accurate read garbled but the probe read whole is painted from the probe's text.
    func testATokenOnlyTheProbeReadIsPainted() throws {
        var read = rows(6, tokens: [])
        var probe = read
        probe[3] = OCRLine(text: "token " + Self.fakeToken, bbox: read[3].bbox, confidence: 0.9)
        read[3] = OCRLine(text: "token ghp", bbox: read[3].bbox, confidence: 0.9)
        let r = try Masker.mask(try blank(width: 400, height: 220), redactor: Redactor(), minConfidence: 0.3,
                                ocr: source(read: read, probe: probe))
        XCTAssertTrue(r.boxes.contains { $0.reason == .redacted && $0.rect.intersects(read[3].bbox) })
    }

    /// Probe boxes never open the blank gate: an empty read with a probe full of text still refuses.
    func testProbeLinesAloneDoNotOpenTheBlankGate() throws {
        let f = try refusal(source(read: [], probe: rows(8, tokens: [2])))
        XCTAssertEqual(f?.message, Masker.blankRefusal)
    }

    /// No probe lines (a stub, or a probe that failed and left the read thin) changes nothing.
    func testNoProbeLinesPaintsWhatItDidBefore() throws {
        let read = rows(6, tokens: [2])
        let image = try blank(width: 400, height: 220)
        let a = try Masker.mask(image, redactor: Redactor(), minConfidence: 0.3, ocr: source(read: read, probe: nil))
        let b = try Masker.mask(image, redactor: Redactor(), minConfidence: 0.3, ocr: source(read: read, probe: read))
        XCTAssertEqual(a.boxes.map(\.rect), b.boxes.map(\.rect))
    }

    // MARK: - Degraded Vision

    func refusal(_ ocr: Masker.OCRSource, height: Int = 220) throws -> Masker.Failure? {
        do { _ = try Masker.mask(try blank(width: 400, height: height), redactor: Redactor(), minConfidence: 0.3, ocr: ocr); return nil }
        catch let f as Masker.Failure { return f }
    }

    /// The 2026-12-12 failure: the image's own reads agree (so nothing is thin), but Vision
    /// misreads the check page. Mask refuses by name and returns nothing.
    func testADegradedVisionRefusesWithTheNamedError() throws {
        let read = rows(6, tokens: [2])
        let problem = "2 of 12 rows came back unread"
        let f = try XCTUnwrap(try refusal(source(read: read, probe: read, health: problem)), "a degraded Vision must not mask")
        XCTAssertTrue(f.visionDegraded)
        XCTAssertEqual(f.kind, .unconfirmed)
        XCTAssertEqual(f.message, Masker.degradedRefusal(problem))
        XCTAssertTrue(f.message.hasPrefix("Vision degraded on this Mac"), f.message)
        XCTAssertTrue(f.message.contains(problem), f.message)
    }

    /// The banded path refuses the same way.
    func testADegradedVisionRefusesOnABandedPage() throws {
        let read = rows(100, tokens: [5])
        let f = try XCTUnwrap(try refusal(source(read: read, probe: read, health: "the read failed (x)"), height: 2000))
        XCTAssertTrue(f.visionDegraded)
    }

    /// The control: the same read on a healthy Vision masks.
    func testAHealthyVisionMasks() throws {
        let read = rows(6, tokens: [2])
        XCTAssertNil(try refusal(source(read: read, probe: read, health: nil)))
    }

    /// A check that ran out of time refuses as a timeout: its own text, no degraded flag.
    func testACheckTimeoutRefusesAsATimeout() throws {
        let read = rows(6, tokens: [2])
        var src = source(read: read, probe: read)
        src.health = { VisionCanary.Problem(detail: "the band 1 read timed out (x)", timedOut: true) }
        let f = try XCTUnwrap(try refusal(src))
        XCTAssertFalse(f.visionDegraded)
        XCTAssertTrue(f.checkTimedOut)
        XCTAssertEqual(f.kind, .unconfirmed)
        XCTAssertEqual(f.message, Masker.checkTimeoutRefusal("the band 1 read timed out (x)"))
        XCTAssertFalse(f.message.contains("cheapshot allow"))
    }

    /// The older gates run first and keep their texts when both fire.
    func testBlankAndThinRefusalsStillWin() throws {
        let blankF = try refusal(source(read: [], probe: nil, health: "x"))
        XCTAssertEqual(blankF?.message, Masker.blankRefusal)
        XCTAssertEqual(blankF?.visionDegraded, false)
        let thinF = try refusal(source(read: rows(6, tokens: [2]), probe: nil, thin: true, health: "x"))
        XCTAssertEqual(thinF?.message, Masker.thinRefusal)
    }

    /// The refusal never hands the model the allow command, and names the fix.
    func testDegradedRefusalWording() {
        let m = Masker.degradedRefusal("1 of 12 rows came back unread")
        XCTAssertFalse(m.contains("cheapshot allow"))
        XCTAssertTrue(m.contains("a person can approve the original from a terminal"))
        XCTAssertTrue(m.contains("free disk space or restart"))
        XCTAssertNotEqual(m, Masker.thinRefusal)
    }

    /// Other failures are not marked degraded.
    func testOtherFailuresAreNotMarkedDegraded() {
        XCTAssertFalse(Masker.Failure(message: "x", kind: .unconfirmed).visionDegraded)
        XCTAssertFalse(Masker.Failure(message: "x").visionDegraded)
    }
}
