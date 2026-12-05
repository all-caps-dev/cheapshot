// macOS only, like FFmpegFrameSource itself (it starts a child process).
#if os(macOS)
import XCTest
import Foundation
@testable import CheapshotCore

/// Pins the "N of M frames have no readable timestamp" warning. A fake ffmpeg (a shell script) writes
/// three frame files and prints fewer pts_time lines than that, so no real ffmpeg is needed.
final class FFmpegWarningSinkTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ffwarn-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { if let tmp = tmp { try? FileManager.default.removeItem(at: tmp) } }

    /// A stand-in ffmpeg: writes f_00001..f_00003.jpg next to the output pattern (its last
    /// argument) and prints `stamps` metadata lines on stdout.
    func fakeFFmpeg(stamps: Int) throws -> String {
        let lines = (0..<stamps).map { "echo \"frame:\($0)    pts:\($0)     pts_time:\($0).5\"" }.joined(separator: "\n")
        let script = """
        #!/bin/sh
        for last; do :; done
        dir=$(dirname "$last")
        : > "$dir/f_00001.jpg"; : > "$dir/f_00002.jpg"; : > "$dir/f_00003.jpg"
        \(lines)
        """
        let url = tmp.appendingPathComponent("ffmpeg-\(stamps)")
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url.path
    }

    /// Collects warnings from the sink; locked because the sink is @Sendable.
    final class Collector: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [String] = []
        func add(_ s: String) { lock.lock(); items.append(s); lock.unlock() }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return items }
    }

    func extract(stamps: Int, sink: Collector) throws -> [(TimeInterval, URL)] {
        let out = tmp.appendingPathComponent("out-\(stamps)")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let source = FFmpegFrameSource(tempBase: tmp, warn: { sink.add($0) })
        return try source.extract(ffmpeg: try fakeFFmpeg(stamps: stamps), video: tmp.appendingPathComponent("v.mp4"),
                                  into: out, maxFrames: 10)
    }

    func testShortTimestampListWarnsThroughTheSink() throws {
        let sink = Collector()
        let frames = try extract(stamps: 1, sink: sink)
        XCTAssertEqual(sink.all, ["cheapshot: 2 of 3 frames have no readable timestamp from ffmpeg; each takes the previous frame's time, or its index after the last timed frame"])
        XCTAssertEqual(frames.map(\.0), [0.5, 1, 2], "the first time is measured, the rest are the index")
    }

    func testFullTimestampListDoesNotWarn() throws {
        let sink = Collector()
        let frames = try extract(stamps: 3, sink: sink)
        XCTAssertEqual(sink.all, [])
        XCTAssertEqual(frames.map(\.0), [0.5, 1.5, 2.5])
    }

    /// The default sink writes exactly what main wrote: the message plus a newline, on stderr.
    func testDefaultSinkWritesTheLineToStandardError() throws {
        let capture = tmp.appendingPathComponent("stderr.txt")
        FileManager.default.createFile(atPath: capture.path, contents: nil)
        let handle = try FileHandle(forWritingTo: capture)
        let saved = dup(STDERR_FILENO)
        XCTAssertGreaterThanOrEqual(saved, 0)
        dup2(handle.fileDescriptor, STDERR_FILENO)
        FFmpegFrameSource.standardErrorWarning("cheapshot: test line")
        dup2(saved, STDERR_FILENO); close(saved)
        try handle.close()
        XCTAssertEqual(try String(contentsOf: capture, encoding: .utf8), "cheapshot: test line\n")
    }
}
#endif
