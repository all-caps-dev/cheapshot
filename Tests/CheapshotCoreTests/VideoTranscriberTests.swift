import XCTest
@testable import CheapshotCore

final class VideoTranscriberTests: XCTestCase {
    struct Blank: FrameSource {
        func frames(of video: URL, maxFrames: Int) throws -> AsyncThrowingStream<VideoFrame, Error> {
            AsyncThrowingStream { c in
                let ctx = CGContext(data: nil, width: 300, height: 150, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 300, height: 150))
                let img = ctx.makeImage()!
                for t in [0.0, 2.0, 3.0] { c.yield(VideoFrame(time: t, image: img)) }
                c.finish()
            }
        }
    }

    struct OCRFailed: Error {}

    /// Fake OCR keyed on frame time: the transcriber hands the closure the image, and the image
    /// is the same for every frame, so the fake counts calls instead.
    final class Counter { var n = 0 }

    static func line(_ s: String) -> RenderedLine {
        RenderedLine(n: 1, text: s, bbox: CGRect(x: 0, y: 0, width: 100, height: 10), confidence: 1, fenced: false)
    }

    func testBlankFramesCountTokensButYieldNoSegments() async throws {
        let t = try await VideoTranscriber(source: Blank()).transcribe(URL(fileURLWithPath: "/x.mp4"), maxFrames: 10)
        XCTAssertEqual(t.frameCount, 3)
        XCTAssertEqual(t.imageTokens, 3 * 66)   // ceil(300/28) * ceil(150/28) = 11 * 6 each
        XCTAssertEqual(t.segments, [])
        XCTAssertEqual(t.failedFrames, 0)
    }

    func testFailedFramesAreCountedAndPartialFailureStillSucceeds() async throws {
        let calls = Counter()
        let ocr: VideoTranscriber.OCRFunction = { _, _ in
            calls.n += 1
            if calls.n == 2 { throw OCRFailed() }
            return [Self.line("call \(calls.n)")]
        }
        let t = try await VideoTranscriber(source: Blank(), redactor: nil, ocr: ocr).transcribe(URL(fileURLWithPath: "/x.mp4"), maxFrames: 10)
        // The failed frame is not read: it is out of frameCount and its 66 image tokens are not "saved".
        XCTAssertEqual(t.frameCount, 2)
        XCTAssertEqual(t.failedFrames, 1)
        XCTAssertEqual(t.imageTokens, 2 * 66)
        XCTAssertEqual(t.segments.map(\.text), ["call 1", "call 3"])
    }

    func testAllFramesFailingThrows() async throws {
        let ocr: VideoTranscriber.OCRFunction = { _, _ in throw OCRFailed() }
        do {
            _ = try await VideoTranscriber(source: Blank(), redactor: nil, ocr: ocr).transcribe(URL(fileURLWithPath: "/x.mp4"), maxFrames: 10)
            XCTFail("expected a throw when every frame fails OCR")
        } catch let e as VideoTranscriber.Failure {
            XCTAssertTrue(e.description.contains("3"), "message should name the frame count: \(e)")
        }
    }

    /// CHE-135: a Vision timeout is not one bad frame. A stuck request would make the stuck guard
    /// refuse every later frame (a near-empty transcript, exit 0), and a slow one would spend a
    /// deadline per frame, so the first timeout fails the whole transcription.
    func testATimedOutFrameFailsTheTranscription() async throws {
        let calls = Counter()
        let ocr: VideoTranscriber.OCRFunction = { _, _ in
            calls.n += 1
            if calls.n == 2 { throw OCR.Failure(message: "vision: no answer after 50 s", timedOut: true) }
            return [Self.line("call \(calls.n)")]
        }
        do {
            let t = try await VideoTranscriber(source: Blank(), redactor: nil, ocr: ocr).transcribe(URL(fileURLWithPath: "/x.mp4"), maxFrames: 10)
            XCTFail("a timed-out frame must fail the transcription, got \(t.frameCount) frames, \(t.failedFrames) failed")
        } catch let e as OCR.Failure {
            XCTAssertTrue(e.timedOut, "the timeout itself comes back: \(e)")
        }
        XCTAssertEqual(calls.n, 2, "no frame after the timeout is read")
    }

    func testAnOrdinaryOCRFailureStillCountsAsOneFailedFrame() async throws {
        let calls = Counter()
        let ocr: VideoTranscriber.OCRFunction = { _, _ in
            calls.n += 1
            if calls.n == 2 { throw OCR.Failure(message: "vision: other") }
            return [Self.line("call \(calls.n)")]
        }
        let t = try await VideoTranscriber(source: Blank(), redactor: nil, ocr: ocr).transcribe(URL(fileURLWithPath: "/x.mp4"), maxFrames: 10)
        XCTAssertEqual(t.frameCount, 2)
        XCTAssertEqual(t.failedFrames, 1)
    }

    func testRedactionsCountOnlyKeptFrames() async throws {
        // Three frames of the same screen: one segment survives dedupe, so the report must say one
        // email was redacted, not three. The ledger and the stats line both read this total.
        let ocr: VideoTranscriber.OCRFunction = { _, _ in [Self.line("mail me at ryan@example.com today")] }
        let t = try await VideoTranscriber(source: Blank(), ocr: ocr).transcribe(URL(fileURLWithPath: "/x.mp4"), maxFrames: 10)
        XCTAssertEqual(t.segments.count, 1)
        XCTAssertEqual(t.segments.first?.text, "mail me at [EMAIL] today")
        XCTAssertEqual(t.redactions.counts, ["EMAIL": 1])
    }

    func testSimilarityAndStamp() {
        XCTAssertEqual(VideoTranscriber.similarity("a b c", "a b c"), 1)
        XCTAssertEqual(VideoTranscriber.similarity("a b c d", "a b"), 0.5)
        XCTAssertEqual(VideoTranscriber.similarity("", ""), 1)
        XCTAssertEqual(VideoTranscriber.similarity("a", ""), 0)
        XCTAssertEqual(VideoTranscriber.stamp(75.4), "01:15")
        XCTAssertEqual(VideoTranscriber.stamp(0), "00:00")
    }

    /// CHE-412: a time with no Int value (NaN, an infinity, a finite value past the Int range)
    /// stamps as "--:--" instead of trapping in Int(_:).
    func testStampOfNonFiniteOrHugeTimeDoesNotTrap() {
        XCTAssertEqual(VideoTranscriber.stamp(.nan), "--:--")
        XCTAssertEqual(VideoTranscriber.stamp(.infinity), "--:--")
        XCTAssertEqual(VideoTranscriber.stamp(-.infinity), "--:--")
        XCTAssertEqual(VideoTranscriber.stamp(1e300), "--:--")
        XCTAssertEqual(VideoTranscriber.stamp(3725), "62:05")
    }

    /// CHE-816: a frame whose OCR read a key and its value as two boxes on one row. The frame's
    /// text is redacted with the row pass, so the value does not reach the transcript.
    func testRowSplitSecretInAFrameIsRedacted() async throws {
        let pw = "hunter" + "2xyz"
        let ocr: VideoTranscriber.OCRFunction = { _, _ in
            [RenderedLine(n: 1, text: "password:", bbox: CGRect(x: 10, y: 40, width: 90, height: 16), confidence: 1, fenced: false),
             RenderedLine(n: 2, text: pw, bbox: CGRect(x: 110, y: 41, width: 100, height: 16), confidence: 1, fenced: false)]
        }
        let t = try await VideoTranscriber(source: Blank(), ocr: ocr).transcribe(URL(fileURLWithPath: "/x.mp4"), maxFrames: 10)
        XCTAssertEqual(t.segments.map(\.text), ["password:\n[SECRET]"])
        XCTAssertEqual(t.redactions.counts, ["SECRET": 1])
    }
}
