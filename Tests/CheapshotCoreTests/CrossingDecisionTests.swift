// Swift. CHE-864 review: the crossing pass (RowRedaction) may only add tokens to what is printed,
// never change a decision taken on the redacted text. Two places decide on it: the CHE-133 guard
// (`Pipeline.guardFlip`, which page of a banded image to print) and the video dedupe (which frame
// to keep). Both decide on the text without the crossing pass and print the text with it. No
// Vision here: the lines are written by hand, and the video OCR is a script.
//
// Secret-shaped values are joined from two halves at runtime, so no whole fake value sits in
// this file.
import XCTest
import CoreGraphics
@testable import CheapshotCore

final class CrossingDecisionTests: XCTestCase {
    static let value = "hunter" + "2xyz"
    static let misread = "hunter" + "2abc"

    static func line(_ n: Int, _ text: String, x: CGFloat, y: CGFloat, w: CGFloat, fenced: Bool = false) -> RenderedLine {
        RenderedLine(n: n, text: text, bbox: CGRect(x: x, y: y, width: w, height: 16), confidence: 0.9, fenced: fenced)
    }

    /// The reviewer's page. Main's unbanded read: `password:` (monospaced, so fenced) beside its
    /// value on one row, and a second row whose key OCR misread as `passw0rd:`. The banded read
    /// got both rows whole. Before CHE-864 main's redaction changed nothing, so the guard kept
    /// the banded page, which hides both values. Deciding on the crossing output would see main
    /// hide the first value, find no such line on the banded page and print main's page, with
    /// the misread row's value bare.
    func testGuardDecidesWithoutCrossingAndPrintsBandedPage() {
        let main = [Self.line(1, "password:", x: 40, y: 100, w: 74, fenced: true),
                    Self.line(2, Self.value, x: 121, y: 100, w: 80),
                    Self.line(3, "passw0rd: " + Self.misread, x: 40, y: 130, w: 160)]
        let banded = [Self.line(1, "password: " + Self.value, x: 40, y: 100, w: 161),
                      Self.line(2, "password: " + Self.misread, x: 40, y: 130, w: 161)]
        let redaction = Pipeline.Redaction.redact(Redactor())
        let bandedOut = Pipeline.redactRows(banded, with: redaction)
        XCTAssertFalse(bandedOut.text.contains(Self.value), "fixture: the banded page hides the first value")
        XCTAssertFalse(bandedOut.text.contains(Self.misread), "fixture: the banded page hides the second value")
        // Fixture: the crossing pass is what hides the first value on main's page.
        let mainReadings = Pipeline.redactRowsReadings(main, with: redaction)
        XCTAssertTrue(mainReadings.plain.text.contains(Self.value))
        XCTAssertFalse(mainReadings.crossed.text.contains(Self.value))

        let flip = Pipeline.guardFlip(main: main, alternates: [], banded: banded,
                                      bandedRedacted: Pipeline.redactRowsReadings(banded, with: redaction).plain.text,
                                      redaction: redaction)
        XCTAssertNil(flip, "the guard keeps the banded page, as before CHE-864")
    }

    /// When the guard does flip, the page it prints is main's with the crossing pass: the value
    /// beside a fenced key is hidden there too.
    func testGuardFlipPrintsMainsPageWithCrossing() {
        let main = [Self.line(1, "password:", x: 40, y: 100, w: 74, fenced: true),
                    Self.line(2, Self.value, x: 121, y: 100, w: 80),
                    Self.line(3, "token=" + Self.misread, x: 40, y: 130, w: 160)]
        // The banded page left the second row as read, so main's page must be printed.
        let banded = [Self.line(1, "password: " + Self.value, x: 40, y: 100, w: 161),
                      Self.line(2, "tok en=" + Self.misread, x: 40, y: 130, w: 161)]
        let redaction = Pipeline.Redaction.redact(Redactor())
        let bandedRedacted = Pipeline.redactRowsReadings(banded, with: redaction).plain.text
        guard let flip = Pipeline.guardFlip(main: main, alternates: [], banded: banded, bandedRedacted: bandedRedacted,
                                            redaction: redaction) else { return XCTFail("fixture: the guard flips") }
        XCTAssertFalse(flip.text.contains(Self.value), flip.text)
        XCTAssertFalse(flip.text.contains(Self.misread), flip.text)
    }

    /// A settings page: the only reading of a field's name on main's page is a slip, and the bands
    /// read it right. `value` is what stands far to its right. Another row makes the guard print main's page.
    func settingsFlip(_ value: String) throws -> (text: String, report: RedactionReport) {
        let slip = Self.line(1, "wir passwore", x: 283, y: 1153, w: 104)
        let rest = [Self.line(3, value, x: 759, y: 1150, w: 108), Self.line(4, "Language", x: 283, y: 1190, w: 64),
                    Self.line(5, "English (US)", x: 759, y: 1190, w: 84)]
        let main = [slip] + rest + [Self.line(6, "token=" + Self.misread, x: 283, y: 1230, w: 160)]
        let banded = [slip, Self.line(2, "Wi-Fi password", x: 283, y: 1150, w: 106)] + rest
            + [Self.line(6, "tok en=" + Self.misread, x: 283, y: 1230, w: 160)]
        let redaction = Pipeline.Redaction.redact(Redactor())
        let bandedRedacted = Pipeline.redactRowsReadings(banded, with: redaction).plain.text
        return try XCTUnwrap(Pipeline.guardFlip(main: main, alternates: [], banded: banded, bandedRedacted: bandedRedacted,
                                                redaction: redaction), "fixture: the guard flips")
    }

    /// The page printed hides the value the banded page hides, and counts it once.
    func testGuardFlipReadsTheBandedPagesFieldNames() throws {
        let flip = try settingsFlip("Lantern" + "x7Kq2m")
        XCTAssertEqual(flip.text, "wir passwore\n[SECRET]\nLanguage\nEnglish (US)\ntoken=[SECRET]")
        XCTAssertEqual(flip.report.counts, ["SECRET": 2])
    }

    /// The other way round: the banded page is printed, and only main's page read the name right.
    func testTheBandedPageReadsMainsFieldNames() {
        let value = Self.line(2, "Lantern" + "x7Kq2m", x: 759, y: 1150, w: 108)
        let main = [Self.line(1, "Wi-Fi password", x: 283, y: 1150, w: 106), value]
        let banded = [Self.line(1, "wir passwore", x: 283, y: 1153, w: 104), value]
        let redaction = Pipeline.Redaction.redact(Redactor())
        let page = Pipeline.printedPage(main: main, alternates: [], banded: banded,
                                        readings: Pipeline.redactRowsReadings(banded, with: redaction), redaction: redaction)
        XCTAssertFalse(page.isMain)
        XCTAssertEqual(page.text, "wir passwore\n[SECRET]")
        XCTAssertEqual(page.report.counts, ["SECRET": 1])
    }

    /// Main's page holds only the end of a value, in a box of its own; the banded page read it whole and hid it.
    func testGuardFlipHidesAPieceOfWhatTheBandedPageHides() throws {
        let groups = ["BCDFG", "HJKMN", "PQRT2", "7W4XY", "BHKMQ"]
        let whole = groups.joined(separator: "-"), piece = groups.suffix(2).joined(separator: "-")
        let rest = [Self.line(2, "Your product key", x: 40, y: 76, w: 110)]
        let main = [Self.line(1, piece, x: 192, y: 100, w: 101)] + rest + [Self.line(3, "token=" + Self.misread, x: 40, y: 130, w: 160)]
        let banded = [Self.line(1, whole, x: 40, y: 101, w: 252)] + rest + [Self.line(3, "tok en=" + Self.misread, x: 40, y: 130, w: 160)]
        let redaction = Pipeline.Redaction.redact(Redactor())
        let flip = try XCTUnwrap(Pipeline.guardFlip(main: main, alternates: [], banded: banded,
                                                    bandedRedacted: Pipeline.redactRowsReadings(banded, with: redaction).plain.text,
                                                    redaction: redaction), "fixture: the guard flips")
        XCTAssertEqual(flip.text, "[PRODUCT_KEY]\nYour product key\ntoken=[SECRET]")
    }

    func testGuardFlipKeepsHarmlessSettings() throws {
        for value in ["On", "Never", "Change...", "November 2, 2026", "2026-12-01", "Oskar Bellweather"] {
            XCTAssertEqual(try settingsFlip(value).text, "wir passwore\n\(value)\nLanguage\nEnglish (US)\ntoken=[SECRET]")
        }
    }

    // MARK: - video dedupe

    struct FakeFrames: FrameSource {
        let count: Int
        func frames(of video: URL, maxFrames: Int) throws -> AsyncThrowingStream<VideoFrame, Error> {
            AsyncThrowingStream { c in
                let ctx = CGContext(data: nil, width: 30, height: 25, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                let img = ctx.makeImage()!
                for t in 0..<min(count, maxFrames) { c.yield(VideoFrame(time: TimeInterval(t), image: img)) }
                c.finish()
            }
        }
    }

    final class Script {
        private var n = 0
        func next(_ frames: [[RenderedLine]]) -> [RenderedLine] {
            defer { n += 1 }
            return n < frames.count ? frames[n] : []
        }
    }

    /// Frame 0: a fenced `password:` beside its value, which the crossing pass hides. Frame 1: the
    /// same words with the value on a row of its own (so no pass joins it, before or after
    /// CHE-864), plus a misread row. Before CHE-864 frame 1 is a near copy of frame 0 (20 of 22
    /// words) and is dropped. Comparing the crossing output instead, frame 0 holds `[SECRET]`
    /// where frame 1 holds the value, the overlap falls under the cut, and frame 1 would be kept
    /// with the misread row's value bare. The dedupe compares the text without the crossing pass.
    func testDedupeDecidesWithoutCrossing() async throws {
        let filler = (1...17).map { "word\($0)" }.joined(separator: " ")
        let frame0 = [Self.line(1, "password:", x: 40, y: 100, w: 74, fenced: true),
                      Self.line(2, Self.value, x: 121, y: 100, w: 80),
                      Self.line(3, filler, x: 40, y: 200, w: 400)]
        let frame1 = [Self.line(1, "password:", x: 40, y: 100, w: 74, fenced: true),
                      Self.line(2, Self.value, x: 121, y: 160, w: 80),
                      Self.line(3, filler, x: 40, y: 200, w: 400),
                      Self.line(4, "passw0rd: " + Self.misread, x: 40, y: 240, w: 160)]
        let seq = Script()
        let t = try await VideoTranscriber(source: FakeFrames(count: 2), redactor: Redactor(),
                                           ocr: { _, _ in seq.next([frame0, frame1]) })
            .transcribe(URL(fileURLWithPath: "/fake.mp4"), maxFrames: 10)
        XCTAssertEqual(t.segments.map(\.time), [0], "frame 1 is dropped as a near copy, as before CHE-864")
        let all = t.segments.map(\.text).joined(separator: "\n")
        XCTAssertFalse(all.contains(Self.value), all)
        XCTAssertFalse(all.contains(Self.misread), all)
    }
}
