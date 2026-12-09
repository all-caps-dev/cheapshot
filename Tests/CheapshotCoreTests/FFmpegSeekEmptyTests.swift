// macOS only, like FFmpegFrameSource itself (it starts a child process).
#if os(macOS)
import XCTest
@testable import CheapshotCore

/// Items 8 and 9 of docs/analysis/test-gaps-video.md: the empty seek run (`times: []`) and the
/// all-past-the-end seek run. Both go through `frames(of:maxFrames:)`, so each test can assert
/// that the temp dir it creates is gone once the empty stream ends.
///
/// The stub "ffmpeg" exits 0 without writing a frame, which is how a real ffmpeg behaves for a
/// timestamp past the end. It appends every `-ss` value to ss.txt next to the stub itself, outside
/// the temp dir, so the log survives the temp dir's deletion and proves whether a seek ran.
final class FFmpegSeekEmptyTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ffseekempty-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { if let tmp = tmp { try? FileManager.default.removeItem(at: tmp) } }

    /// Writes the stub to tmp/ffmpeg and returns its path. `dirname "$0"` keeps the log beside the
    /// stub, not inside the frame directory the source owns.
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
            printf '%s\\n' "$ss" >> "$(dirname "$0")/ss.txt"
            dirname "$last" >> "$(dirname "$0")/dirs.txt"
            exit 0
            """
        try script.write(to: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path.path)
        return path.path
    }

    /// A file that only has to exist: the stub never reads it, and frames() checks existence only.
    func makeVideo() throws -> URL {
        let video = tmp.appendingPathComponent("clip.mp4")
        try Data("not a real clip".utf8).write(to: video)
        return video
    }

    func leftoverDirs() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: tmp.path).filter { $0.hasPrefix("cheapshot-") }
    }

    func ssLog() -> URL { tmp.appendingPathComponent("ss.txt") }

    // MARK: item 8: frames(times: [])

    /// An empty times list yields zero frames and removes the temp dir. ffmpeg is never launched,
    /// so no ss.txt appears, which pins that the empty seek run skips the loop entirely.
    func testEmptyTimesYieldsNoFramesAndRemovesTempDir() async throws {
        let stub = try makeStub()
        let video = try makeVideo()
        let source = FFmpegFrameSource(ffmpegPath: stub, times: [], tempBase: tmp)

        var times: [TimeInterval] = []
        for try await frame in try source.frames(of: video, maxFrames: 10) { times.append(frame.time) }

        XCTAssertEqual(times, [], "an empty times list must yield no frames")
        XCTAssertEqual(try leftoverDirs(), [], "temp dir must be deleted when the empty stream finishes")
        XCTAssertFalse(FileManager.default.fileExists(atPath: ssLog().path),
                       "an empty times list must not run ffmpeg at all")
    }

    // MARK: item 9: every timestamp past the end

    /// A single timestamp past the end yields zero frames and removes the temp dir. ss.txt proves
    /// the seek did reach ffmpeg with 99.000, so the empty result comes from the past-the-end
    /// drop, not from a seek that never ran.
    func testEveryTimePastTheEndYieldsNoFramesAndRemovesTempDir() async throws {
        let stub = try makeStub()
        let video = try makeVideo()
        let source = FFmpegFrameSource(ffmpegPath: stub, times: [99], tempBase: tmp)

        var times: [TimeInterval] = []
        for try await frame in try source.frames(of: video, maxFrames: 10) { times.append(frame.time) }

        XCTAssertEqual(times, [], "a timestamp past the end must yield no frame")
        XCTAssertEqual(try leftoverDirs(), [], "temp dir must be deleted when the empty stream finishes")
        let log = try String(contentsOf: ssLog(), encoding: .utf8)
        XCTAssertEqual(log, "99.000\n", "the seek must have reached ffmpeg and been dropped")
        // dirs.txt proves the seek wrote into a cheapshot- dir under the temp base, now removed.
        let used = try String(contentsOf: tmp.appendingPathComponent("dirs.txt"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertTrue(used.hasPrefix(tmp.appendingPathComponent("cheapshot-").path), "seek ran in the temp base: \(used)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: used), "that temp dir must be removed")
    }
}
#endif
