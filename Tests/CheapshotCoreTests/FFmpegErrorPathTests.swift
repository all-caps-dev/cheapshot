// macOS only, like FFmpegFrameSource itself (it starts a child process).
#if os(macOS)
import XCTest
import CoreGraphics
import ImageIO
@testable import CheapshotCore

/// Drives the ffmpeg frame source's error and cleanup branches against stub "ffmpeg" shell
/// scripts, so none of these need a real binary or a video file. Covers items 1 to 3 under
/// "Not covered" in docs/analysis/test-gaps-video.md.
final class FFmpegErrorPathTests: XCTestCase {
    var tmp: URL!
    var dir: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("fferr-\(UUID().uuidString)")
        dir = tmp.appendingPathComponent("frames")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { if let tmp = tmp { try? FileManager.default.removeItem(at: tmp) } }

    /// Writes the stub into its own directory and marks it executable, like a real ffmpeg on PATH.
    func makeStub(_ body: String) throws -> URL {
        let stubDir = tmp.appendingPathComponent("stub-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: stubDir, withIntermediateDirectories: true)
        let url = stubDir.appendingPathComponent("ffmpeg")
        try body.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    /// An empty file standing in for a video: the source only checks that it exists.
    func makeVideo() throws -> URL {
        let video = tmp.appendingPathComponent("clip.mp4")
        try Data().write(to: video)
        return video
    }

    /// A 4x4 JPEG ImageIO can decode, so a frame file built from it is a real frame rather than
    /// an unreadable placeholder.
    func makeValidJPEG(at url: URL) throws {
        let space = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let image = ctx.makeImage() else {
            return XCTFail("could not build a test image")
        }
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil) else {
            return XCTFail("could not open \(url.path) for writing")
        }
        CGImageDestinationAddImage(dest, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest), "could not encode the test JPEG")
    }

    func leftoverDirs() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: tmp.path).filter { $0.hasPrefix("cheapshot-") }
    }

    // MARK: item 1: seek launch failure

    /// seek() starts one ffmpeg per timestamp. Users do not reach this catch through frames(of:),
    /// which refuses a path that is not an executable file before any seek (FFmpegFrameSource's
    /// isExecutableFile guard); it fires only when the internal seek() is handed a path that
    /// cannot be exec'd. It must then report the same "could not launch" Failure that extract()
    /// gives, not fail silently or hang.
    func testSeekLaunchFailureReportsCouldNotLaunch() throws {
        let missing = "/nonexistent/ffmpeg-\(UUID().uuidString)"
        let video = URL(fileURLWithPath: "/v.mp4")
        XCTAssertThrowsError(try FFmpegFrameSource().seek(ffmpeg: missing, video: video, into: dir, times: [1])) { error in
            let message = (error as? FFmpegFrameSource.Failure)?.message ?? "\(error)"
            XCTAssertTrue(message.hasPrefix("could not launch \(missing): "), message)
        }
    }

    // MARK: item 2: temp-dir cleanup when extract throws inside frames()

    /// frames() owns a temp directory and promises deinit removes it when the run throws. A stub
    /// that exits non-zero must leave no cheapshot- directory behind in the temp base.
    func testFramesThrowRemovesTempDir() throws {
        // The stub logs the frame directory it was handed (the last argument's folder) outside
        // that directory, so the test can prove one was made in the temp base and then removed.
        let made = tmp.appendingPathComponent("made.txt")
        let stub = try makeStub("""
        #!/bin/sh
        for last; do :; done
        dirname "$last" > '\(made.path)'
        printf 'boom\\n' >&2
        exit 3
        """)
        let video = try makeVideo()
        let source = FFmpegFrameSource(ffmpegPath: stub.path, tempBase: tmp)

        XCTAssertThrowsError(try source.frames(of: video, maxFrames: 5)) { error in
            let message = (error as? FFmpegFrameSource.Failure)?.message ?? "\(error)"
            XCTAssertEqual(message, "ffmpeg exited 3\nboom")
        }
        let used = try String(contentsOf: made, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertTrue(used.hasPrefix(tmp.appendingPathComponent("cheapshot-").path), "ffmpeg ran in the temp base: \(used)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: used), "that temp dir must be removed when extract throws")
        XCTAssertEqual(try leftoverDirs(), [], "temp dir must be removed when extract throws")
    }

    // MARK: item 3: an undecodable frame file is skipped

    /// Cursor.next() skips a frame file whose loadJPEG returns nil and keeps pulling. The stub
    /// writes a zero-byte f_00001.jpg and a decodable f_00002.jpg, so only the second frame may
    /// be yielded, reported at its own pts.
    func testCursorSkipsUndecodableFrameFile() async throws {
        let valid = tmp.appendingPathComponent("valid.jpg")
        try makeValidJPEG(at: valid)
        XCTAssertNotNil(FFmpegFrameSource.loadJPEG(valid), "the fixture JPEG must decode")

        let stub = try makeStub("""
        #!/bin/sh
        for last; do :; done
        d=$(dirname "$last")
        : > "$d/f_00001.jpg"
        cp '\(valid.path)' "$d/f_00002.jpg"
        printf 'frame:0 pts:0 pts_time:0\\n'
        printf 'frame:1 pts:6 pts_time:1\\n'
        """)
        let video = try makeVideo()
        let source = FFmpegFrameSource(ffmpegPath: stub.path, tempBase: tmp)

        var frames: [VideoFrame] = []
        for try await frame in try source.frames(of: video, maxFrames: 5) { frames.append(frame) }

        XCTAssertEqual(frames.map { $0.time }, [1], "the unreadable first frame must be skipped, not yielded")
        XCTAssertEqual(frames.count, 1)
        XCTAssertEqual(frames.first?.image.width, 4)
        XCTAssertEqual(try leftoverDirs(), [], "temp dir must be removed when the stream drains")
    }
}
#endif
