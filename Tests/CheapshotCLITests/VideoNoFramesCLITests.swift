import XCTest
import CoreGraphics
@testable import CheapshotCLI
@testable import CheapshotCore

/// Rows 20 and 21 of docs/analysis/test-gaps-cli-runner.md: `--video` with a frame source that
/// yields nothing, and a `--video --json` emit failure. Both run through the transcriber seam, so
/// neither needs ffmpeg, a fixture clip or Vision.
final class VideoNoFramesCLITests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cheapshot-video-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    func json(_ s: String) throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any])
    }

    /// A real file on disk: runVideo refuses a missing path before it starts the transcriber.
    func makeVideo() throws -> URL {
        let url = tmp.appendingPathComponent("clip.mp4")
        try Data().write(to: url)
        return url
    }

    /// A frame source that finishes without yielding a frame.
    struct NoFrames: FrameSource {
        func frames(of video: URL, maxFrames: Int) throws -> AsyncThrowingStream<VideoFrame, Error> {
            AsyncThrowingStream { $0.finish() }
        }
    }

    /// One blank frame, enough for a transcript with a frame count so the run reaches the JSON emit.
    struct OneFrame: FrameSource {
        func frames(of video: URL, maxFrames: Int) throws -> AsyncThrowingStream<VideoFrame, Error> {
            AsyncThrowingStream { c in
                let ctx = CGContext(data: nil, width: 100, height: 50, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 100, height: 50))
                c.yield(VideoFrame(time: 0, image: ctx.makeImage()!))
                c.finish()
            }
        }
    }

    func runVideo(_ args: [String], source: FrameSource,
                  ocr: @escaping VideoTranscriber.OCRFunction = { _, _ in [] }) async throws
        -> (code: Int32, out: String, err: String) {
        final class Box { var out = "", err = "" }
        let box = Box()
        let video = try makeVideo()
        let opts = try Options.parse(args + ["--video", video.path])
        let io = CLIIO(out: { box.out += $0 }, err: { box.err += $0 }, readStdin: { "" },
                       environment: ["CHEAPSHOT_HOME": tmp.path], home: tmp.path)
        let code = await CLI.runVideo(opts, path: video.path, redactor: nil, io: io,
                                      transcriber: { o, r in
                                          VideoTranscriber(source: source, dedupe: o.dedupe, minConfidence: o.minConfidence,
                                                           redactor: r, ocr: ocr)
                                      })
        return (code, box.out, box.err)
    }

    /// A video whose extraction yields no frames is a failed input, not an empty transcript: exit 1,
    /// name the reason on stderr, and write no ledger line. --json carries the same reason.
    /// No --no-ledger here: the ledger is on (under `tmp`), so the no-ledger-line checks bite.
    func testVideoWithNoFramesExits1AndSaysNoFramesExtracted() async throws {
        let ledger = tmp.appendingPathComponent("ledger.jsonl").path
        let plain = try await runVideo([], source: NoFrames())
        XCTAssertEqual(plain.code, 1, plain.err)
        XCTAssertEqual(plain.err, "cheapshot: no frames extracted\n")
        XCTAssertEqual(plain.out, "", "no --json, no envelope")
        XCTAssertFalse(FileManager.default.fileExists(atPath: ledger), "a run with no frames must not record a saving")

        let j = try await runVideo(["--json"], source: NoFrames())
        XCTAssertEqual(j.code, 1, j.err)
        XCTAssertTrue(j.err.contains("cheapshot: no frames extracted"), j.err)
        let results = try XCTUnwrap(try json(j.out)["results"] as? [[String: Any]])
        XCTAssertEqual(results.count, 1)
        let r0 = try XCTUnwrap(results.first)
        XCTAssertEqual(r0["error"] as? String, "no frames extracted")
        XCTAssertNil(r0["text"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: ledger), "a run with no frames must not record a saving")
    }

    /// A --json payload the serializer refuses is a runtime failure: a message on stderr and exit 1,
    /// with nothing on stdout and no ledger line (the emit comes before the ledger write).
    /// stderr must be the emit failure alone: the error paths before it also emit, so a bare
    /// "contains injected" would pass if the transcriber threw or yielded no frames.
    func testVideoJSONEmitFailureExits1() async throws {
        let saved = Output.serialize
        defer { Output.serialize = saved }
        Output.serialize = { _ in throw OutputError(message: "injected") }

        let r = try await runVideo(["--json"], source: OneFrame(), ocr: { _, _ in
            [RenderedLine(n: 1, text: "screen", bbox: CGRect(x: 0, y: 0, width: 100, height: 10),
                          confidence: 1, fenced: false)]
        })
        XCTAssertEqual(r.code, 1, r.err)
        XCTAssertEqual(r.out, "", "the failed emit writes no envelope")
        XCTAssertEqual(r.err, "cheapshot: injected\n")
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("ledger.jsonl").path),
                       "a failed emit must not record a saving")
    }
}
