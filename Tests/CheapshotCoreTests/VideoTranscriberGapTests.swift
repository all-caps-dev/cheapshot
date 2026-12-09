import XCTest
import CoreGraphics
@testable import CheapshotCore

/// Closes items 10, 11 and 14 under "Not covered" in docs/analysis/test-gaps-video.md. Vision
/// never sees these frames: the sources are fake and the OCR closure returns scripted text.
final class VideoTranscriberGapTests: XCTestCase {
    /// Records every `maxFrames` the transcriber hands the frame source, then yields the fixed
    /// frames. 30x25 is one image token per frame, matching VideoDedupeTests.
    final class RecordingSource: FrameSource {
        var seenMaxFrames: [Int] = []
        let times: [TimeInterval]

        init(times: [TimeInterval]) { self.times = times }

        func frames(of video: URL, maxFrames: Int) throws -> AsyncThrowingStream<VideoFrame, Error> {
            seenMaxFrames.append(maxFrames)
            return AsyncThrowingStream { c in
                let img = Self.image()
                for t in times.prefix(maxFrames) { c.yield(VideoFrame(time: t, image: img)) }
                c.finish()
            }
        }

        static func image() -> CGImage {
            let ctx = CGContext(data: nil, width: 30, height: 25, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: 30, height: 25))
            return ctx.makeImage()!
        }
    }

    static func line(_ s: String) -> RenderedLine {
        RenderedLine(n: 1, text: s, bbox: CGRect(x: 0, y: 0, width: 10, height: 5), confidence: 1, fenced: false)
    }

    /// Item 10: the transcriber forwards its `maxFrames` argument to the frame source unchanged,
    /// so the cap the CLI and the app ask for is the cap the source applies.
    func testMaxFramesIsPassedThroughToTheFrameSource() async throws {
        let source = RecordingSource(times: [0, 1])
        let ocr: VideoTranscriber.OCRFunction = { _, _ in [Self.line("a")] }
        let transcriber = VideoTranscriber(source: source, redactor: nil, ocr: ocr)

        _ = try await transcriber.transcribe(URL(fileURLWithPath: "/fake.mp4"), maxFrames: 7)
        _ = try await transcriber.transcribe(URL(fileURLWithPath: "/fake.mp4"), maxFrames: 2)

        XCTAssertEqual(source.seenMaxFrames, [7, 2], "the source must see each transcribe argument, not a default")
    }

    /// Item 11: a source that yields nothing returns an empty transcript. Only the all-failed case
    /// throws; no frames and no failures is a clean empty result.
    func testAnEmptyFrameStreamReturnsAnEmptyTranscriptWithoutThrowing() async throws {
        let source = RecordingSource(times: [])
        let ocr: VideoTranscriber.OCRFunction = { _, _ in
            XCTFail("an empty stream must not reach OCR")
            return []
        }

        let t = try await VideoTranscriber(source: source, redactor: nil, ocr: ocr)
            .transcribe(URL(fileURLWithPath: "/fake.mp4"), maxFrames: 10)

        XCTAssertEqual(t.segments, [])
        XCTAssertEqual(t.frameCount, 0)
        XCTAssertEqual(t.failedFrames, 0)
        XCTAssertEqual(t.imageTokens, 0)
        XCTAssertTrue(t.redactions.counts.isEmpty)
        XCTAssertEqual(source.seenMaxFrames, [10])
    }

    /// Item 14: two non-empty token sets with nothing in common score 0. VideoDedupeTests reaches
    /// this branch but never pins the value.
    func testSimilarityOfTwoDisjointNonEmptySetsIsZero() {
        XCTAssertEqual(VideoTranscriber.similarity("a", "b"), 0)
        XCTAssertEqual(VideoTranscriber.similarity("alpha beta", "gamma delta"), 0)
    }
}
