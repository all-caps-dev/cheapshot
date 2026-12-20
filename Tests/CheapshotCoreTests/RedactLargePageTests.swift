// Swift. The large-page `Redact.image` test, in a class of its own so CI runs it in the
// test-slow-redact job and test-core skips it (PR #185): on the GitHub runner's Vision it takes
// about 18 minutes, which pushed test-core toward its 60-minute limit. The fixtures and helpers
// stay in RedactImageTests. Every test here calls Vision: run it under the Vision lock.
import XCTest
import UniformTypeIdentifiers
@testable import CheapshotCore

final class RedactLargePageTests: XCTestCase {

    /// The Vision health check (CHE-393): on a machine whose Vision returns short reads, the test
    /// fails here with one "Vision degraded on this machine" message, not with an unpainted row.
    override func setUpWithError() throws {
        try super.setUpWithError()
        try VisionHealth.require()
    }

    /// Finding 1, live, on the banded read (CHE-133, CHE-203). On the old branch these four
    /// large captures were refused as `unread`: Vision's whole-image accurate pass returned far
    /// fewer lines than the fast probe and the token went unread. The checked read is banded now,
    /// so the same captures are read in full: the token is counted and painted, and the written
    /// copy has the token row black. The thin gate itself (a thin checked read or a failed probe
    /// is `unread`, never written) is pinned with stub OCR in
    /// `RedactEngineTests.testThinCheckedReadOrFailedFastProbeIsUnread`, because no live fixture
    /// reads thin through the banded read. Every screen, large or not, must come out masked with
    /// the token row black; none may be written with the token readable.
    ///
    /// The engine's reads run on `RedactImageTests.coverageOCR` (100 s per read), not the 25 s
    /// production budget: this test checks what the engine paints on large pages, not how fast it
    /// reads them. On the CI runner's virtualized Vision, with no Neural Engine, the first read of
    /// the 2880x5800 page spent the whole 25 s (PR #185, run 47512829633, attempt 1, 27 s into the
    /// test), where Apple-silicon Vision takes 3 to 5 s per read. `OCRBandingTests.budget()` has
    /// the same reason and numbers; `VisionGateTests` pins the 25 s itself.
    func testLargeCapturesAndScreensAreMaskedWithTheTokenRowBlack() throws {
        typealias T = RedactImageTests
        // (name, width, rows, body px, heading px, row px, heading every, font)
        let allPages: [(String, Int, Int, CGFloat, CGFloat, Int, Int, String)] = [
            ("retina full page 2880x5800", 2880, 120, 30, 72, 48, 12, "Helvetica"),
            ("1x full page 1440x4840", 1440, 200, 15, 36, 24, 12, "Helvetica"),
            ("1x full page 1440x9640", 1440, 400, 15, 36, 24, 12, "Helvetica"),
            ("1x screen 1920x1080 Menlo 13", 1920, 52, 13, 13, 20, 100000, "Menlo"),
            ("retina screen Menlo", 2880, 44, 26, 26, 40, 100000, "Menlo"),
            ("retina screen Helvetica", 2880, 44, 26, 26, 40, 100000, "Helvetica"),
            ("1x screen Helvetica 13", 1920, 52, 13, 13, 20, 100000, "Helvetica"),
            ("1x QHD screen Helvetica 14", 2560, 63, 14, 14, 22, 100000, "Helvetica"),
        ]
        #if targetEnvironment(simulator)
        // CHE-393: the iOS Simulator leaves the 1440x9640 page out. Its Vision reads that page about
        // 30 times slower than macOS and leaves rows unread (OCRBandingTests.simulatorSkipReason),
        // and with it this test ran past the ios-slow-redact job's 60 minutes in 5 of 7 runs.
        // macOS keeps all 8 pages on every PR.
        let pages = allPages.filter { $0.0 != "1x full page 1440x9640" }
        XCTAssertEqual(pages.count, allPages.count - 1, "the Simulator filter must drop the 1440x9640 page; was it renamed?")
        #else
        let pages = allPages
        #endif
        for (name, w, rows, body, head, row, every, font) in pages {
            // Named before the work starts too, so a job cancelled mid-page still shows which page.
            print("RedactLargePageTests: \(name) started")
            let started = Date()
            defer { print(String(format: "RedactLargePageTests: %@ took %.1f s", name, Date().timeIntervalSince(started))) }
            let (img, ink) = try T.page(w: w, rows: rows, bodyPx: body, headPx: head, rowPx: row, every: every, font: font)
            let source = try T.file([img], type: UTType.png.identifier)
            let result = try Redact.image(data: source, redactor: Redactor(), options: Redact.Options(), ocr: T.coverageOCR)
            guard case .written(let image) = result else {
                XCTFail("\(name): expected written, got \(result)")
                continue
            }
            XCTAssertEqual(image.reason, .masked, name)
            // CHE-924: macOS 27.3 reads the retina full page's token row as "TOKEN=ahp Fake1234...",
            // so the TOKEN rule hides it and GITHUB_PAT does not fire; on that page either name
            // counts the secret, as in MaskTests. Every other page still counts GITHUB_PAT alone.
            // The row-black check below still holds the paint.
            let pat = image.report.counts["GITHUB_PAT"] ?? 0
            let counted = name.hasPrefix("retina full page") ? pat + (image.report.counts["TOKEN"] ?? 0) : pat
            XCTAssertGreaterThanOrEqual(counted, 1, "\(name): the checked read counted the token: \(image.report.counts)")
            let p = try T.pixels(try T.decode(image.data))
            XCTAssertEqual(T.brightest(p, ink, inset: 0), 0, "\(name): token row not black")
        }
    }
}
