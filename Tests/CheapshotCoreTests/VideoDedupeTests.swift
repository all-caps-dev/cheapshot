import XCTest
import CoreGraphics
@testable import CheapshotCore

/// Pins the dedupe path (a frame similar to the last kept one is dropped), the segment times it
/// keeps, the stamp past an hour and the token-set similarity. Vision never sees these frames:
/// the source yields a real bitmap and the OCR closure returns scripted text.
final class VideoDedupeTests: XCTestCase {
    /// Frames at fixed times from one 30x25 bitmap. ceil(30/28) * ceil(25/28) is two image tokens per frame.
    struct FakeFrames: FrameSource {
        let times: [TimeInterval]

        func frames(of video: URL, maxFrames: Int) throws -> AsyncThrowingStream<VideoFrame, Error> {
            AsyncThrowingStream { c in
                let ctx = CGContext(data: nil, width: 30, height: 25, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
                ctx.fill(CGRect(x: 0, y: 0, width: 30, height: 25))
                let img = ctx.makeImage()!
                for t in times.prefix(maxFrames) { c.yield(VideoFrame(time: t, image: img)) }
                c.finish()
            }
        }
    }

    static func line(_ s: String) -> RenderedLine {
        RenderedLine(n: 1, text: s, bbox: CGRect(x: 0, y: 0, width: 10, height: 5), confidence: 1, fenced: false)
    }

    /// Fake OCR that hands back the scripted text for each frame in arrival order.
    final class Script {
        private var n = 0
        func next(_ texts: [String]) -> String {
            defer { n += 1 }
            return n < texts.count ? texts[n] : ""
        }
    }

    static func ocr(_ texts: [String]) -> VideoTranscriber.OCRFunction {
        let seq = Script()
        return { _, _ in [line(seq.next(texts))] }
    }

    /// Frames 1 repeats frame 0, so dedupe drops it. The new screen at 2 and the return to the
    /// first screen at 3 are both kept: the drop only compares against the last kept frame.
    func testDedupeKeepsTheFirstScreenTheNewScreenAndTheReturn() async throws {
        let texts = ["alpha beta gamma delta", "alpha beta gamma delta", "zeta eta theta iota", "alpha beta gamma delta"]
        let t = try await VideoTranscriber(source: FakeFrames(times: [0, 1, 2, 3]), redactor: nil, ocr: Self.ocr(texts))
            .transcribe(URL(fileURLWithPath: "/fake.mp4"), maxFrames: 10)
        XCTAssertEqual(t.segments.map(\.time), [0, 2, 3])
        XCTAssertEqual(t.segments.map(\.text), ["alpha beta gamma delta", "zeta eta theta iota", "alpha beta gamma delta"])
        XCTAssertEqual(t.frameCount, 4)
        XCTAssertEqual(t.imageTokens, 8)
        XCTAssertEqual(t.failedFrames, 0)
    }

    /// Dedupe 1.0 still drops a reordered duplicate: the similarity is over the token set, not the
    /// order. The frame that adds a token is kept.
    func testDedupeOneDropsAReorderedDuplicateAndKeepsTheNewTokenSet() async throws {
        let texts = ["a b", "b a", "a b c"]
        let t = try await VideoTranscriber(source: FakeFrames(times: [0, 5, 9]), dedupe: 1.0, redactor: nil, ocr: Self.ocr(texts))
            .transcribe(URL(fileURLWithPath: "/fake.mp4"), maxFrames: 10)
        XCTAssertEqual(t.segments.map(\.time), [0, 9])
        XCTAssertEqual(t.segments.map(\.text), ["a b", "a b c"])
        XCTAssertEqual(t.frameCount, 3)
        XCTAssertEqual(t.imageTokens, 6)
    }

    /// Kept text is trimmed; a whitespace-only frame is OCR'd and counted but makes no segment.
    func testPaddedTextIsTrimmedAndABlankFrameIsDropped() async throws {
        let texts = ["  padded text  ", "   ", "next screen"]
        let t = try await VideoTranscriber(source: FakeFrames(times: [0, 1, 2]), dedupe: 1.0, redactor: nil, ocr: Self.ocr(texts))
            .transcribe(URL(fileURLWithPath: "/fake.mp4"), maxFrames: 10)
        XCTAssertEqual(t.segments.map(\.text), ["padded text", "next screen"])
        XCTAssertEqual(t.segments.map(\.time), [0, 2])
        XCTAssertEqual(t.frameCount, 3)
        XCTAssertEqual(t.imageTokens, 6)
    }

    /// A stamp past an hour keeps the minute count over 60 rather than rolling into hours. Rounding
    /// is half up: 59.5 s is 60 s, so 01:00.
    func testStampPastAnHourAndAtTheMinuteBoundary() {
        XCTAssertEqual(VideoTranscriber.stamp(3725), "62:05")
        XCTAssertEqual(VideoTranscriber.stamp(59.5), "01:00")
        XCTAssertEqual(VideoTranscriber.stamp(59.4), "00:59")
    }

    /// Similarity is the token-set overlap, so line breaks and word order do not matter and
    /// repeated words count once.
    func testSimilarityIgnoresOrderWhitespaceAndRepetition() {
        XCTAssertEqual(VideoTranscriber.similarity("a  b\nc", "c b a"), 1)
        XCTAssertEqual(VideoTranscriber.similarity("a a a b", "a b"), 1)
    }
}
