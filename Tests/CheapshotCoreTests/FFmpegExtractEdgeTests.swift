// macOS only, like FFmpegFrameSource itself (it starts a child process).
#if os(macOS)
import XCTest
@testable import CheapshotCore

/// Edge cases from docs/analysis/test-gaps-video.md items 5, 6, 7 and 15: a temp base that
/// cannot be created, stdout that is not UTF-8 or carries noise lines, an ffmpeg run that
/// writes no JPEGs, and a failed run with nothing on stderr. Stub scripts stand in for ffmpeg,
/// matching FFmpegExtractStubTests, so no real binary or video file is needed.
final class FFmpegExtractEdgeTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ffedge-\(UUID().uuidString)")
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

    /// A fresh frame directory beside the stub directories, so `extract` lists only what the
    /// stub wrote there.
    func makeOut() throws -> URL {
        let out = tmp.appendingPathComponent("out-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        return out
    }

    /// Collects warnings from the sink; locked because the sink is @Sendable, as in
    /// FFmpegWarningSinkTests.
    final class Collector: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [String] = []
        func add(_ s: String) { lock.lock(); items.append(s); lock.unlock() }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return items }
    }

    /// Item 5: TempDir.init's createDirectory failure. A temp base that is an existing regular
    /// file makes the extraction directory impossible to create, so frames() throws the file
    /// system error before ffmpeg is launched, and the base is left as it was.
    func testTempBaseThatIsAFileThrowsAndLeavesNothingBehind() throws {
        let ran = tmp.appendingPathComponent("ran")
        let stub = try makeStub("#!/bin/sh\n: > '\(ran.path)'\nexit 0\n")
        let base = tmp.appendingPathComponent("not-a-directory")
        try Data("keep".utf8).write(to: base)
        let video = tmp.appendingPathComponent("v.mp4")
        try Data().write(to: video)

        let source = FFmpegFrameSource(ffmpegPath: stub.path, tempBase: base)
        XCTAssertThrowsError(try source.frames(of: video, maxFrames: 3)) { error in
            XCTAssertNil(error as? FFmpegFrameSource.Failure,
                         "the createDirectory error surfaces as is, not as an ffmpeg Failure: \(error)")
        }

        XCTAssertFalse(FileManager.default.fileExists(atPath: ran.path), "ffmpeg must never be launched")
        var isDir: ObjCBool = true
        XCTAssertTrue(FileManager.default.fileExists(atPath: base.path, isDirectory: &isDir))
        XCTAssertFalse(isDir.boolValue, "the base is still a plain file")
        XCTAssertEqual(try Data(contentsOf: base), Data("keep".utf8), "the base file itself is untouched")
    }

    /// Item 6, first half: stdout with an invalid UTF-8 byte makes the whole buffer undecodable,
    /// so the pts line beside it is lost and the frame falls back to its index with a warning.
    func testInvalidUTF8StdoutParsesNoTimes() throws {
        let stub = try makeStub("""
        #!/bin/sh
        for last; do :; done
        d=$(dirname "$last")
        : > "$d/f_00001.jpg"
        printf 'frame:0 pts:0 pts_time:2.5\\n\\377\\n'
        """)
        let sink = Collector()
        let source = FFmpegFrameSource(sceneThreshold: 0.3, warn: { sink.add($0) })
        let frames = try source.extract(ffmpeg: stub.path, video: URL(fileURLWithPath: "/v.mp4"),
                                        into: try makeOut(), maxFrames: 7)

        XCTAssertEqual(frames.map { $0.0 }, [0],
                       "the invalid byte drops the whole buffer, so no pts time is parsed")
        XCTAssertEqual(sink.all.count, 1, "the guessed timestamp is reported")
        XCTAssertTrue(sink.all.first?.contains("1 of 1 frames have no readable timestamp") ?? false,
                      sink.all.first ?? "no warning")
    }

    /// Item 6, second half: a stdout line without pts_time: (real ffmpeg emits lavfi.scene_score=
    /// lines) is skipped, and the valid pts lines around it are still parsed. Noise comes first,
    /// between and last, so a noise line that took a time slot would shift both frames off their
    /// own pts and raise the missing-timestamp warning.
    func testNoiseStdoutLineWithoutPtsIsSkipped() throws {
        let stub = try makeStub("""
        #!/bin/sh
        for last; do :; done
        d=$(dirname "$last")
        : > "$d/f_00001.jpg"
        : > "$d/f_00002.jpg"
        printf 'lavfi.scene_score=0.500000\\n'
        printf 'frame:0 pts:0 pts_time:2.5\\n'
        printf 'lavfi.scene_score=0.700000\\n'
        printf 'frame:1 pts:0 pts_time:4\\n'
        printf 'lavfi.scene_score=0.900000\\n'
        """)
        let sink = Collector()
        let source = FFmpegFrameSource(sceneThreshold: 0.3, warn: { sink.add($0) })
        let frames = try source.extract(ffmpeg: stub.path, video: URL(fileURLWithPath: "/v.mp4"),
                                        into: try makeOut(), maxFrames: 7)

        XCTAssertEqual(frames.map { $0.0 }, [2.5, 4], "the noise lines are skipped, the pts lines parsed")
        XCTAssertEqual(frames.map { $0.1.lastPathComponent }, ["f_00001.jpg", "f_00002.jpg"])
        XCTAssertEqual(sink.all, [], "every frame has a readable timestamp")
    }

    /// Item 7: a run that writes no .jpg files returns an empty result, and no timestamp
    /// warning is emitted because there is nothing to pair times with.
    func testNoJPEGFilesGivesEmptyResultAndNoWarning() throws {
        let stub = try makeStub("""
        #!/bin/sh
        for last; do :; done
        d=$(dirname "$last")
        : > "$d/notes.txt"
        """)
        let sink = Collector()
        let source = FFmpegFrameSource(sceneThreshold: 0.3, warn: { sink.add($0) })
        let out = try makeOut()
        let frames = try source.extract(ffmpeg: stub.path, video: URL(fileURLWithPath: "/v.mp4"),
                                        into: out, maxFrames: 7)

        XCTAssertTrue(FileManager.default.fileExists(atPath: out.appendingPathComponent("notes.txt").path),
                      "the stub must have written into the frame directory, or this test proves nothing")
        XCTAssertEqual(frames.count, 0)
        XCTAssertEqual(sink.all, [], "no frames means no missing timestamps")
    }

    /// Item 15: a non-zero exit with nothing on stderr leaves an empty tail, so the message is
    /// the exit line and one trailing newline, exactly.
    func testNonZeroExitWithEmptyStderr() throws {
        let stub = try makeStub("#!/bin/sh\nexit 3\n")
        let out = try makeOut()
        XCTAssertThrowsError(try FFmpegFrameSource().extract(ffmpeg: stub.path, video: URL(fileURLWithPath: "/v.mp4"),
                                                             into: out, maxFrames: 7)) { error in
            let message = (error as? FFmpegFrameSource.Failure)?.message ?? "\(error)"
            XCTAssertEqual(message, "ffmpeg exited 3\n")
        }
    }
}
#endif
