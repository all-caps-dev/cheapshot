// macOS only, like FFmpegFrameSource itself (it starts a child process).
#if os(macOS)
import XCTest
@testable import CheapshotCore

/// Runs `extract` against a stub shell script standing in for ffmpeg, so the argument list,
/// the pts parsing and the stderr tail are checked without a real binary or a video file.
final class FFmpegExtractStubTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ffstub-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { if let tmp = tmp { try? FileManager.default.removeItem(at: tmp) } }

    /// Writes a stub into its own directory and marks it executable, like a real ffmpeg on PATH.
    func makeStub(_ body: String) throws -> URL {
        let dir = tmp.appendingPathComponent("stub-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("ffmpeg")
        try body.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    /// Records its argv, then writes three JPEGs plus a decoy text file into the directory named
    /// by its last argument and prints two metadata lines. Frame 1 has no timestamp line, so the
    /// third frame exercises the index-seconds fallback.
    static let frameStub = """
    #!/bin/sh
    out=$(dirname "$0")
    printf '%s\\n' "$@" > "$out/args.txt"
    for last; do :; done
    d=$(dirname "$last")
    : > "$d/f_00001.jpg"
    : > "$d/f_00002.jpg"
    : > "$d/f_00003.jpg"
    : > "$d/notes.txt"
    printf 'frame:0 pts:0 pts_time:0\\n'
    printf 'frame:1 pts:6 pts_time:1.5\\n'
    """

    func testExtractArgsTimesAndFiles() throws {
        let stub = try makeStub(Self.frameStub)
        let source = FFmpegFrameSource(sceneThreshold: 0.3)
        let frames = try source.extract(ffmpeg: stub.path, video: URL(fileURLWithPath: "/v.mp4"),
                                        into: tmp, maxFrames: 7)

        XCTAssertEqual(frames.map { $0.0 }, [0, 1.5, 2],
                       "two pts lines plus the index-seconds fallback for the third frame")
        XCTAssertEqual(frames.map { $0.1.lastPathComponent }, ["f_00001.jpg", "f_00002.jpg", "f_00003.jpg"],
                       "notes.txt is not a frame")

        let first = try XCTUnwrap(frames.first, "extract returned no frames")
        let dir = first.1.deletingLastPathComponent().path
        let expected = ["-hide_banner", "-nostdin", "-loglevel", "error", "-i", "/v.mp4",
                        "-an", "-sn",
                        "-vf", FFmpegFrameSource.filterChain(threshold: 0.3),
                        "-fps_mode", "vfr",
                        "-frames:v", "7",
                        "-q:v", "2",
                        dir + "/f_%05d.jpg"]
        let argsURL = stub.deletingLastPathComponent().appendingPathComponent("args.txt")
        let recorded = try String(contentsOf: argsURL, encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .dropLast()   // the trailing newline leaves one empty element
            .map(String.init)
        XCTAssertEqual(recorded, expected)
    }

    /// CHE-412: `Double("nan")` and `Double("inf")` parse, so a `pts_time:nan` or `inf` line used
    /// to become a frame time that trapped `VideoTranscriber.stamp`. A non-finite pts is dropped
    /// like an unparseable one (`N/A`), and the index-seconds fallback covers its frame.
    func testNonFinitePtsTimeIsRejected() throws {
        let stub = try makeStub("""
        #!/bin/sh
        for last; do :; done
        d=$(dirname "$last")
        : > "$d/f_00001.jpg"
        : > "$d/f_00002.jpg"
        : > "$d/f_00003.jpg"
        printf 'frame:0 pts:0 pts_time:0\\n'
        printf 'frame:1 pts:0 pts_time:nan\\n'
        printf 'frame:2 pts:0 pts_time:inf\\n'
        printf 'frame:3 pts:0 pts_time:-inf\\n'
        """)
        let source = FFmpegFrameSource(sceneThreshold: 0.3, warn: { _ in })
        let frames = try source.extract(ffmpeg: stub.path, video: URL(fileURLWithPath: "/v.mp4"),
                                        into: tmp, maxFrames: 7)
        XCTAssertEqual(frames.map { $0.0 }, [0, 1, 2])
        XCTAssertTrue(frames.allSatisfy { $0.0.isFinite })
    }

    /// A bad pts line in the middle keeps its slot, so later frames keep their own measured
    /// times instead of shifting onto a neighbour's (CHE-412 pre-push review). The gap takes the
    /// previous measured time, so times never run backwards (frames are picked by scene change,
    /// so an index is not seconds); a leading gap takes 0.
    func testBadPtsInMiddleKeepsLaterFramesAligned() throws {
        let stub = try makeStub("""
        #!/bin/sh
        for last; do :; done
        d=$(dirname "$last")
        : > "$d/f_00001.jpg"
        : > "$d/f_00002.jpg"
        : > "$d/f_00003.jpg"
        : > "$d/f_00004.jpg"
        : > "$d/f_00005.jpg"
        printf 'frame:0 pts:0 pts_time:N/A\\n'
        printf 'frame:1 pts:0 pts_time:10\\n'
        printf 'frame:2 pts:0 pts_time:40\\n'
        printf 'frame:3 pts:0 pts_time:nan\\n'
        printf 'frame:4 pts:0 pts_time:90\\n'
        """)
        var warnings: [String] = []
        let source = FFmpegFrameSource(sceneThreshold: 0.3, warn: { warnings.append($0) })
        let frames = try source.extract(ffmpeg: stub.path, video: URL(fileURLWithPath: "/v.mp4"),
                                        into: tmp, maxFrames: 7)
        XCTAssertEqual(frames.map { $0.0 }, [0, 10, 40, 40, 90])
        XCTAssertEqual(warnings, ["cheapshot: 2 of 5 frames have no readable timestamp from ffmpeg; each takes the previous frame's time, or its index after the last timed frame"])
    }

    /// Frames after the last measured pts fall back to their index, but never earlier than the
    /// last measured time (CHE-412 second review): `10, 40` over four files used to give
    /// `[10, 40, 2, 3]`.
    func testTrailingFramesNeverRunBackwards() throws {
        let stub = try makeStub("""
        #!/bin/sh
        for last; do :; done
        d=$(dirname "$last")
        : > "$d/f_00001.jpg"
        : > "$d/f_00002.jpg"
        : > "$d/f_00003.jpg"
        : > "$d/f_00004.jpg"
        printf 'frame:0 pts:0 pts_time:10\\n'
        printf 'frame:1 pts:0 pts_time:40\\n'
        """)
        let source = FFmpegFrameSource(sceneThreshold: 0.3, warn: { _ in })
        let frames = try source.extract(ffmpeg: stub.path, video: URL(fileURLWithPath: "/v.mp4"),
                                        into: tmp, maxFrames: 7)
        XCTAssertEqual(frames.map { $0.0 }, [10, 40, 40, 40])
    }

    func testNonZeroExitKeepsLastSixStderrLines() throws {
        let stub = try makeStub("""
        #!/bin/sh
        printf 'e1\\ne2\\ne3\\ne4\\ne5\\ne6\\ne7\\ne8\\n' >&2
        exit 3
        """)
        XCTAssertThrowsError(try FFmpegFrameSource().extract(ffmpeg: stub.path, video: URL(fileURLWithPath: "/v.mp4"),
                                                             into: tmp, maxFrames: 7)) { error in
            let message = (error as? FFmpegFrameSource.Failure)?.message ?? "\(error)"
            XCTAssertEqual(message, "ffmpeg exited 3\ne3\ne4\ne5\ne6\ne7\ne8")
        }
    }

    func testMissingBinaryReportsLaunchPrefix() {
        let missing = "/nonexistent/ffmpeg-\(UUID().uuidString)"
        XCTAssertThrowsError(try FFmpegFrameSource().extract(ffmpeg: missing, video: URL(fileURLWithPath: "/v.mp4"),
                                                             into: tmp, maxFrames: 7)) { error in
            let message = (error as? FFmpegFrameSource.Failure)?.message ?? "\(error)"
            XCTAssertTrue(message.hasPrefix("could not launch \(missing): "), message)
        }
    }
}
#endif
