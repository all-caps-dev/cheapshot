// macOS only: it starts ffmpeg as a child process (Foundation's Process), which iOS does not
// allow and does not have. The rest of Core builds on iOS without it.
#if os(macOS)
import Foundation
import CoreGraphics
import ImageIO

/// CLI frame source. Runs ffmpeg once with scene detection into a temp directory this source
/// owns, then streams the JPEGs as CGImages one at a time and deletes the directory when the
/// stream ends. Not sandbox-safe; the app uses AVFoundation (later phase).
public struct FFmpegFrameSource: FrameSource {
    public struct Failure: Error, CustomStringConvertible {
        public let message: String
        public var description: String { message }
    }

    /// Owns one extraction directory. The stream's cursor holds the only reference, so the
    /// directory is removed when the stream is drained (the cursor drops it) or when a consumer
    /// stops early and the stream is released (deinit). Sendable: the URL is immutable.
    final class TempDir: Sendable {
        let url: URL
        init(base: URL) throws {
            url = base.appendingPathComponent("cheapshot-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        deinit { try? FileManager.default.removeItem(at: url) }
    }

    /// The unfolding closure's only mutable state, behind a lock so the closure captures a
    /// Sendable reference instead of mutating vars from concurrently-executing code.
    final class Cursor: @unchecked Sendable {
        private let lock = NSLock()
        private var pending: ArraySlice<(TimeInterval, URL)>
        private var dir: TempDir?
        init(_ frames: [(TimeInterval, URL)], dir: TempDir) { pending = frames[...]; self.dir = dir }

        func next() -> VideoFrame? {
            lock.lock(); defer { lock.unlock() }
            while let (t, url) = pending.popFirst() {
                if let image = FFmpegFrameSource.loadJPEG(url) { return VideoFrame(time: t, image: image) }
            }
            dir = nil   // drained: delete now rather than when the stream is eventually released
            return nil
        }
    }

    public let ffmpegPath: String?
    public let sceneThreshold: Double
    public let tempBase: URL
    /// When set, ffmpeg seeks to these seconds instead of running scene detection. One frame per
    /// timestamp, reported at the time that was asked for rather than the container's pts.
    public let times: [TimeInterval]?
    /// Where a warning line goes (no trailing newline). The default writes it to stderr with a
    /// newline; a test passes its own sink to read what was said.
    public let warn: @Sendable (String) -> Void

    public init(ffmpegPath: String? = nil, sceneThreshold: Double = 0.25,
                times: [TimeInterval]? = nil,
                tempBase: URL = FFmpegFrameSource.defaultTempBase(),
                warn: @escaping @Sendable (String) -> Void = FFmpegFrameSource.standardErrorWarning) {
        self.ffmpegPath = ffmpegPath; self.sceneThreshold = sceneThreshold
        self.times = times.map { Array(Set($0)).sorted() }
        self.tempBase = tempBase
        self.warn = warn
    }

    /// Where the frame folder goes by default: $TMPDIR when it is set and not empty, else the user
    /// temp folder (CHE-232). NSTemporaryDirectory() ignores TMPDIR on macOS, so it is read here,
    /// as the CLI already does for masked copies. The MCP server gives each run a private TMPDIR
    /// and removes it after the run, which is what cleans up after a run stopped by SIGKILL.
    public static func defaultTempBase(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let t = environment["TMPDIR"], !t.isEmpty { return URL(fileURLWithPath: t) }
        return URL(fileURLWithPath: NSTemporaryDirectory())
    }

    /// The default warning sink: the line plus a newline, on stderr.
    @Sendable public static func standardErrorWarning(_ line: String) {
        FileHandle.standardError.write(Data((line + "\n").utf8))
    }

    /// The user's PATH first; then the usual install locations.
    public static func findFFmpeg(environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        let fm = FileManager.default
        for dir in (environment["PATH"] ?? "").split(separator: ":") {
            let c = String(dir) + "/ffmpeg"
            if fm.isExecutableFile(atPath: c) { return c }
        }
        for c in ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", NSHomeDirectory() + "/.local/bin/ffmpeg", "/usr/bin/ffmpeg"]
        where fm.isExecutableFile(atPath: c) { return c }
        return nil
    }

    /// fps=4 cuts filter work about 15x on 60 fps captures; mpdecimate drops static stretches
    /// before the scene metric runs; select keeps frame 0 plus every scene change.
    public static func filterChain(threshold: Double) -> String {
        "fps=4,mpdecimate=hi=64*12:lo=64*5:frac=0.1,select=eq(n\\,0)+gt(scene\\,\(threshold)),metadata=print:file=-"
    }

    public func frames(of video: URL, maxFrames: Int) throws -> AsyncThrowingStream<VideoFrame, Error> {
        guard let ff = ffmpegPath ?? Self.findFFmpeg(), FileManager.default.isExecutableFile(atPath: ff) else {
            throw Failure(message: "ffmpeg not found on PATH, /opt/homebrew/bin, /usr/local/bin, ~/.local/bin, /usr/bin")
        }
        guard FileManager.default.fileExists(atPath: video.path) else { throw Failure(message: "no such video \(video.path)") }
        // On a throw below, `dir` is released on the way out and deinit removes the directory.
        let dir = try TempDir(base: tempBase)
        let extracted = try times.map { try seek(ffmpeg: ff, video: video, into: dir.url, times: $0) }
            ?? extract(ffmpeg: ff, video: video, into: dir.url, maxFrames: maxFrames)

        // Unfolding streams load one JPEG per pull, so a 200-frame 1440p recording is never all in memory.
        let cursor = Cursor(extracted, dir: dir)
        return AsyncThrowingStream(unfolding: { cursor.next() })
    }

    func extract(ffmpeg: String, video: URL, into dir: URL, maxFrames: Int) throws -> [(TimeInterval, URL)] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: ffmpeg)
        p.arguments = ["-hide_banner", "-nostdin", "-loglevel", "error", "-i", video.path,
                       "-an", "-sn",
                       "-vf", Self.filterChain(threshold: sceneThreshold),
                       "-fps_mode", "vfr",
                       "-frames:v", "\(maxFrames)",
                       "-q:v", "2",
                       dir.appendingPathComponent("f_%05d.jpg").path]
        let out = Pipe(), err = Pipe()
        p.standardOutput = out; p.standardError = err
        do { try p.run() } catch { throw Failure(message: "could not launch \(ffmpeg): \(error.localizedDescription)") }
        // Both pipes drain concurrently so neither can fill and stall ffmpeg. stderr is read on a
        // background queue into a locked buffer; stdout is read here, so no captured var is mutated.
        let errBuf = PipeBuffer()
        let g = DispatchGroup()
        g.enter(); DispatchQueue.global().async { errBuf.set(err.fileHandleForReading.readDataToEndOfFile()); g.leave() }
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit(); g.wait()
        if p.terminationStatus != 0 {
            let tail = (String(data: errBuf.get(), encoding: .utf8) ?? "").split(separator: "\n").suffix(6).joined(separator: "\n")
            throw Failure(message: "ffmpeg exited \(p.terminationStatus)\n\(tail)")
        }

        // metadata=print emits "frame:N  pts:... pts_time:SECONDS" per kept frame, frame 0 included.
        // Double() also parses "nan" and "inf"; a non-finite time counts as unreadable like "N/A"
        // (CHE-412). An unreadable time keeps its slot as nil so later frames stay paired with
        // their own line instead of shifting onto a neighbour's time.
        var times: [TimeInterval?] = []
        for line in (String(data: outData, encoding: .utf8) ?? "").split(separator: "\n") {
            guard let r = line.range(of: "pts_time:") else { continue }
            let t = Double(line[r.upperBound...].prefix(while: { $0 != " " }))
            times.append(t.flatMap { $0.isFinite ? $0 : nil })
        }
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
            .filter { $0.hasSuffix(".jpg") }.sorted()
        // Frames are picked by scene change, so an index is not seconds. A frame with no readable
        // time takes the previous measured time (0 before the first), so times never run
        // backwards; frames after the last measured one fall back to their index, never below the
        // last measured time (CHE-412 second review). Say how many were guessed rather than handing back times nobody can tell from measured ones.
        let lastMeasured = times.lastIndex { $0 != nil }
        var previous: TimeInterval = 0
        var missing = 0
        var result: [(TimeInterval, URL)] = []
        for (i, f) in files.enumerated() {
            let t: TimeInterval
            if i < times.count, let measured = times[i] {
                t = measured; previous = measured
            } else {
                missing += 1
                t = (lastMeasured.map { i < $0 } ?? false) ? previous : max(previous, TimeInterval(i))
            }
            result.append((t, dir.appendingPathComponent(f)))
        }
        if missing > 0 {
            warn("cheapshot: \(missing) of \(files.count) frames have no readable timestamp from ffmpeg; each takes the previous frame's time, or its index after the last timed frame")
        }
        return result
    }

    /// One ffmpeg run per requested second: `-ss` before `-i` is an input seek, which jumps
    /// straight to the nearest keyframe instead of decoding the whole file for each frame. A
    /// timestamp past the end writes nothing and is dropped, so one bad entry cannot fail a batch.
    func seek(ffmpeg: String, video: URL, into dir: URL, times: [TimeInterval]) throws -> [(TimeInterval, URL)] {
        var out: [(TimeInterval, URL)] = []
        for (i, t) in times.enumerated() {
            let file = dir.appendingPathComponent(String(format: "s_%05d.jpg", i))
            let p = Process()
            p.executableURL = URL(fileURLWithPath: ffmpeg)
            p.arguments = ["-hide_banner", "-nostdin", "-loglevel", "error",
                           "-ss", String(format: "%.3f", t), "-i", video.path,
                           "-an", "-sn", "-frames:v", "1", "-q:v", "2", file.path]
            p.standardOutput = FileHandle.nullDevice
            let err = Pipe(); p.standardError = err
            do { try p.run() } catch { throw Failure(message: "could not launch \(ffmpeg): \(error.localizedDescription)") }
            _ = err.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            if p.terminationStatus == 0, FileManager.default.fileExists(atPath: file.path) { out.append((t, file)) }
        }
        return out
    }

    /// One pipe's bytes, written from the reader queue and read after the group completes.
    final class PipeBuffer: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        func set(_ d: Data) { lock.lock(); data = d; lock.unlock() }
        func get() -> Data { lock.lock(); defer { lock.unlock() }; return data }
    }

    static func loadJPEG(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
    }
}
#endif
