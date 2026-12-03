// macOS only, like FFmpegFrameSource itself (it starts a child process).
#if os(macOS)
import XCTest
@testable import CheapshotCore

/// Pins seek, init(times:), findFFmpeg and loadJPEG against a stub "ffmpeg" shell script, so
/// none of these need a real binary or a video file. The stub records each -ss value it is given
/// and writes its output file only when the value is under 10, which is how a real ffmpeg
/// behaves for a timestamp past the end: it exits without producing a frame.
final class FFmpegSeekStubTests: XCTestCase {
    var tmp: URL!
    var dir: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ffseek-\(UUID().uuidString)")
        dir = tmp.appendingPathComponent("frames")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { if let tmp = tmp { try? FileManager.default.removeItem(at: tmp) } }

    /// Writes the stub to tmp/ffmpeg and returns its path. It finds the -ss value, appends it
    /// to ss.txt beside the output file, and touches the output file only when that value is under
    /// 10. From 5 up to 10 it writes the file and then exits 1, a failed run that left a file
    /// behind. `dirname` keeps the log next to the frames seek() was told to write.
    @discardableResult
    func makeStub() throws -> String {
        let path = tmp.appendingPathComponent("ffmpeg")
        let script = """
            #!/bin/sh
            ss=""
            prev=""
            last=""
            for a in "$@"; do
              if [ "$prev" = "-ss" ]; then ss="$a"; fi
              prev="$a"
              last="$a"
            done
            printf '%s\\n' "$ss" >> "$(dirname "$last")/ss.txt"
            if awk -v s="$ss" 'BEGIN{exit !(s<10)}'; then
              : > "$last"
            fi
            if awk -v s="$ss" 'BEGIN{exit !(s>=5 && s<10)}'; then
              exit 1
            fi
            """
        try script.write(to: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path.path)
        return path.path
    }

    // MARK: init(times:)

    func testTimesAreDedupedAndSorted() {
        XCTAssertEqual(FFmpegFrameSource(times: [12, 2.5, 2.5, 0.5]).times, [0.5, 2.5, 12])
    }

    func testTimesDefaultToNil() {
        XCTAssertNil(FFmpegFrameSource().times)
    }

    func testEmptyTimesStaysEmpty() {
        XCTAssertEqual(FFmpegFrameSource(times: []).times, [])
    }

    // MARK: seek

    /// The stub exits 0 without writing for 12, so seek drops that entry and keeps the two frames
    /// it did write, in request order. ss.txt proves every requested second reached ffmpeg.
    func testSeekDropsPastTheEndAndKeepsWrittenFrames() throws {
        let stub = try makeStub()
        let video = tmp.appendingPathComponent("clip.mp4")
        let source = FFmpegFrameSource(ffmpegPath: stub, tempBase: tmp)

        let frames = try source.seek(ffmpeg: stub, video: video, into: dir, times: [0.5, 2.5, 12])

        XCTAssertEqual(frames.map { $0.0 }, [0.5, 2.5])
        XCTAssertEqual(frames.map { $0.1.lastPathComponent }, ["s_00000.jpg", "s_00001.jpg"])
        guard frames.count >= 2 else { return XCTFail("expected 2 frames, got \(frames.count)") }
        XCTAssertTrue(FileManager.default.fileExists(atPath: frames[0].1.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: frames[1].1.path))
        let log = try String(contentsOf: dir.appendingPathComponent("ss.txt"), encoding: .utf8)
        XCTAssertEqual(log, "0.500\n2.500\n12.000\n")
    }

    /// A non-zero exit drops the entry even when ffmpeg left a file: the stub writes s_00001.jpg
    /// for 7 and exits 1, so only the exit status keeps it out of the result.
    func testSeekDropsNonZeroExitEvenWhenAFileWasWritten() throws {
        let stub = try makeStub()
        let video = tmp.appendingPathComponent("clip.mp4")
        let source = FFmpegFrameSource(ffmpegPath: stub, tempBase: tmp)

        let frames = try source.seek(ffmpeg: stub, video: video, into: dir, times: [0.5, 7, 2.5])

        XCTAssertEqual(frames.map { $0.0 }, [0.5, 2.5])
        XCTAssertEqual(frames.map { $0.1.lastPathComponent }, ["s_00000.jpg", "s_00002.jpg"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("s_00001.jpg").path),
                      "the stub must have written the file, or this test does not reach the exit check")
    }

    // MARK: findFFmpeg

    func testFindFFmpegPrefersStubOnPath() throws {
        let stub = try makeStub()
        XCTAssertEqual(FFmpegFrameSource.findFFmpeg(environment: ["PATH": "/nonexistent:" + tmp.path]), stub)
    }

    // MARK: loadJPEG

    func testLoadJPEGOnPlainTextReturnsNil() throws {
        let text = dir.appendingPathComponent("note.txt")
        try "not a jpeg".write(to: text, atomically: true, encoding: .utf8)
        XCTAssertNil(FFmpegFrameSource.loadJPEG(text))
    }
}
#endif
