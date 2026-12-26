// Swift, macOS only. Helper processes that run Vision requests side by side.
//
// Inside one process Vision runs accurate requests one at a time, whatever thread they come from.
// Separate processes do not wait for each other, so a tall screenshot's bands are read by a few
// copies of this same binary (`cheapshot vision-helper`, hidden) while this process reads its share.
// The pages of a PDF are shared out the same way (`pages`).
//
// Only the CLI's `main` makes a pool. A library user, an app and the tests have none unless they
// ask for one, and then every request runs in-process as before.
//
// What crosses the pipes: the image's own pixel rows go to the helper's stdin, and the lines it read
// come back on its stdout. Nothing touches the disk. The lines are not redacted yet, like the ones
// Vision returns in this process; redaction runs here, on the finished page. A helper reads only
// what its parent sends, and shows nothing `cheapshot --raw` does not.
//
// Every failure is "no answer": a helper that cannot start, is another version, exits, sends
// something unreadable or takes longer than `patience` is killed and not used again, and the read
// makes that request itself.
#if os(macOS)
import Foundation
import CoreGraphics
import Vision

public final class VisionPool: @unchecked Sendable {
    /// The pool this process reads with; nil (every request in-process) unless `main` sets it.
    nonisolated(unsafe) public static var shared: VisionPool?
    /// The hidden subcommand a helper is started with.
    public static let subcommand = "vision-helper"
    /// Seconds a helper has for one answer, its own start included. A warm request takes 0.2 to
    /// 0.6 s; one past this is as slow as a cold start (`OCR.coldSeconds`), whose answers are not
    /// trusted to be complete.
    static let patience: TimeInterval = OCR.coldSeconds
    /// Seconds this process waits, once it has no request left to make, for a helper that has not
    /// proved itself. All it could still add is that one reading.
    static let grace: TimeInterval = 0.5

    /// The person's choice. The CLI sets it once, before the first read.
    public var setting = SpeedSetting.automatic
    private let executable: String
    private let machine: () -> SpeedSetting.Machine
    private let lock = NSLock()
    private var idle: [Helper] = []     // guarded by `lock`
    private var failed = false          // guarded by `lock`: one failure ends the pool's use
    private var served = 0              // guarded by `lock`

    /// How many answers came from helpers, for the tests.
    var helperAnswers: Int { lock.lock(); defer { lock.unlock() }; return served }

    public convenience init(executable: String) { self.init(executable: executable) { .current } }

    /// `machine` is asked again for every batch, so a Mac that runs short of memory gets no more helpers.
    init(executable: String, setting: SpeedSetting = .automatic, machine: @escaping () -> SpeedSetting.Machine) {
        self.executable = executable; self.setting = setting; self.machine = machine
    }

    private func take() -> Helper? {
        lock.lock(); defer { lock.unlock() }
        if failed { return nil }
        if let h = idle.popLast() { return h }
        guard let h = Helper(executable: executable) else { failed = true; return nil }
        return h
    }

    /// `stopped`: the helper was ended because the work ran out, which is no failure of the pool.
    private func give(_ h: Helper, ok: Bool, answers: Int, stopped: Bool = false) {
        if !ok { h.kill() }
        lock.lock(); defer { lock.unlock() }
        served += answers
        if ok { idle.append(h) } else if !stopped { failed = true }
    }

    /// Runs each job once: this process takes the first and works on through `own`, and up to
    /// the setting's number of helpers (`SpeedSetting.helpers`) take the next job as they come free.
    /// For each `read`, a helper first reads the whole image. Its lines must be the ones this process read (`whole`),
    /// text and place, or it is not used: a process whose Vision is not ready can drop lines without an error. That
    /// reading is an answer too, the second whole-image request a redacted read makes anyway. A helper still at it
    /// `grace` seconds after this process ran out of work is stopped. One past it, on a request the read needs,
    /// is waited for, up to `patience`.
    /// `answer` is called with each result, from any lane. A failed job gets no call.
    func run(_ jobs: [ReadAhead.Job], of image: CGImage, read: UUID, whole: (job: ReadAhead.Job, lines: [OCRLine]),
             budget: ReadBudget, own: @escaping (ReadAhead.Job) throws -> [OCRLine],
             answer: @escaping (ReadAhead.Job, [OCRLine]) -> Void) {
        let helpers = setting.helpers(on: machine(), height: image.height)
        guard helpers > 0, jobs.count > 1, budget.remaining > 0, let pixels = Pixels(image) else { return }
        let state = NSLock()
        var next = 1                                        // guarded by `state`; 0 is this process's
        var proving: [Helper] = [], stopped = false         // guarded by `state`
        func pull() -> ReadAhead.Job? {
            state.lock(); defer { state.unlock() }
            guard next < jobs.count, budget.remaining > 0 else { return nil }
            defer { next += 1 }
            return jobs[next]
        }
        let lanes = DispatchGroup()
        for _ in 0..<min(helpers, jobs.count - 1) {
            let t = Thread { [self] in
                defer { lanes.leave() }
                guard let h = take() else { return }
                var ok = true, answers = 0
                func ask(_ job: ReadAhead.Job) -> [OCRLine]? {
                    h.read(job, pixels, until: ProcessInfo.processInfo.systemUptime + min(Self.patience, budget.remaining))
                }
                if h.proven != read {
                    state.lock()
                    let late = stopped
                    if !late { proving.append(h) }
                    state.unlock()
                    let lines = late ? nil : ask(whole.job)
                    state.lock()
                    let killed = stopped                    // maybe just after it answered: the answer stands, the helper is gone
                    proving.removeAll { $0 === h }
                    state.unlock()
                    if let lines, Self.same(lines, whole.lines) {
                        h.proven = read; answer(whole.job, lines); answers += 1; ok = !killed
                    } else { ok = false }
                }
                while ok, let job = pull() {
                    if let lines = ask(job) { answer(job, lines); answers += 1 } else { ok = false }
                }
                give(h, ok: ok, answers: answers)
            }
            t.name = "cheapshot.pool"; t.qualityOfService = .userInitiated
            lanes.enter(); t.start()
        }
        // A failure here ends this process's share: `ReadAhead` keeps it for the read to meet.
        var mine: ReadAhead.Job? = jobs[0]
        while let job = mine { do { answer(job, try own(job)) } catch { break }; mine = pull() }
        if lanes.wait(timeout: .now() + Self.grace) == .timedOut {
            state.lock(); stopped = true; proving.forEach { $0.kill() }; state.unlock()
            lanes.wait()                                    // a proven helper has a request the read needs
        }
    }

    /// One page of a PDF as it was read, and the lines Vision gave for it: on a page that keeps its text
    /// layer the page's own lines are the layer's and say nothing about Vision.
    struct PageRead {
        var page: PDFPageResult, seen: [RenderedLine]
        /// Read in full at the first try. Any other page a helper read is read again in this process.
        var clean: Bool { !seen.isEmpty && !page.retried && !page.thin }
    }

    /// Reads the pages of a PDF side by side and gives them in order, or throws what reading them one by
    /// one would throw first. `read` reads one page: in this process (nil), or with a helper making its
    /// accurate requests. Everything else about a page happens in this process either way.
    ///
    /// This process reads alone until a page came back warm and in full. Each helper then reads that page
    /// too, and is used only when it read it in full as well and every line is exactly the same. A page a helper did not read in full
    /// is read again here, so a helper that fails costs time and never text.
    func pages(_ numbers: ClosedRange<Int>, read: @escaping (Int, Helper?) throws -> PageRead) throws -> [PDFPageResult] {
        let state = NSLock()
        var next = numbers.lowerBound                       // this and the rest are guarded by `state`
        var done: [Int: PDFPageResult] = [:], errors: [Int: Error] = [:]
        var proving: [Helper] = [], over = false
        func locked<T>(_ body: () -> T) -> T { state.lock(); defer { state.unlock() }; return body() }
        func pull() -> Int? {
            locked {
                guard errors.isEmpty, next <= numbers.upperBound else { return nil }
                defer { next += 1 }
                return next
            }
        }
        @discardableResult func alone(_ n: Int) -> PageRead? {
            do { let one = try read(n, nil); locked { done[n] = one.page }; return one } catch { locked { errors[n] = error }; return nil }
        }
        var proof: PageRead? = nil
        while proof == nil, let n = pull() {
            let t0 = ProcessInfo.processInfo.systemUptime
            let one = try read(n, nil)
            done[n] = one.page
            if one.clean, ProcessInfo.processInfo.systemUptime - t0 < OCR.coldSeconds { proof = one }
        }
        let helpers = setting.helpers(on: machine(), pages: numbers.upperBound - next + 1)
        let lanes = DispatchGroup()
        if let proof, helpers > 0 {
            for _ in 0..<helpers {
                let t = Thread { [self] in
                    defer { lanes.leave() }
                    guard let h = take() else { return }
                    var ok = false, answers = 0, stopped = true
                    if locked({ if !over { proving.append(h) }; return !over }) {
                        let one = try? read(proof.page.n, h), same = one.map { $0.clean && $0.seen == proof.seen } ?? false
                        ok = locked { proving.removeAll { $0 === h }; stopped = over; return same && !over }
                    }
                    while ok, let n = pull() {
                        do {
                            let one = try read(n, h)
                            if one.clean { locked { done[n] = one.page }; answers += 1; continue }
                            // Read again here. A page that is no better here, a blank one say, tells nothing
                            // about the helper; one that is means the helper has gone bad.
                            ok = alone(n).map { !$0.clean } ?? false
                        } catch {
                            // No answer, or a page that can't be read. Read here at once, it is saved, or its own
                            // error is known and no lane starts another page.
                            alone(n); ok = false
                        }
                    }
                    give(h, ok: ok, answers: answers, stopped: stopped)
                }
                t.name = "cheapshot.pages"; t.qualityOfService = .userInitiated
                lanes.enter(); t.start()
            }
        }
        while let n = pull() { alone(n) }
        // A helper that has not proved itself by now has nothing left to read.
        locked { over = true; proving.forEach { $0.kill() } }
        lanes.wait()
        return try numbers.map { n in
            if let page = done[n] { return page }
            if let error = errors[n] { throw error }
            return try read(n, nil).page
        }
    }

    /// The same lines, in the same places to half a pixel.
    static func same(_ a: [OCRLine], _ b: [OCRLine]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { x, y in
            x.text == y.text && abs(x.bbox.minX - y.bbox.minX) <= 0.5 && abs(x.bbox.minY - y.bbox.minY) <= 0.5
                && abs(x.bbox.maxX - y.bbox.maxX) <= 0.5 && abs(x.bbox.maxY - y.bbox.maxY) <= 0.5
        }
    }

    // MARK: - Pixels

    /// The image's own bytes and everything needed to rebuild the same `CGImage` from some of its
    /// rows. Nil for an image that could not be rebuilt exactly; it is then read in-process.
    struct Pixels {
        struct Format: Codable, Equatable {
            var width: Int, bitsPerComponent: Int, bitsPerPixel: Int, bytesPerRow: Int, bitmapInfo: UInt32
            var interpolate: Bool, intent: Int32
            var space: Data
        }
        let format: Format
        let bytes: Data

        init?(_ image: CGImage) {
            guard !image.isMask, image.decode == nil,
                  let space = image.colorSpace,
                  let plist = CFEqual(space, CGColorSpaceCreateDeviceRGB()) ? Self.deviceRGB as CFString : space.copyPropertyList(),
                  let packed = try? PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0),
                  let back = Self.space(packed), CFEqual(back, space),
                  let data = image.dataProvider?.data as Data?, data.count == image.bytesPerRow * image.height else { return nil }
            bytes = data
            format = Format(width: image.width, bitsPerComponent: image.bitsPerComponent, bitsPerPixel: image.bitsPerPixel,
                            bytesPerRow: image.bytesPerRow, bitmapInfo: image.bitmapInfo.rawValue,
                            interpolate: image.shouldInterpolate, intent: image.renderingIntent.rawValue, space: packed)
        }

        /// The device's own RGB, which a PDF page is drawn in, goes by this name: its property list
        /// would come back as sRGB, another colour space.
        private static let deviceRGB = "DeviceRGB"

        static func space(_ packed: Data) -> CGColorSpace? {
            guard let plist = try? PropertyListSerialization.propertyList(from: packed, format: nil) else { return nil }
            if plist as? String == deviceRGB { return CGColorSpaceCreateDeviceRGB() }
            return CGColorSpace(propertyListPlist: plist as CFPropertyList)
        }

        /// The image made of `rows` whole rows.
        static func image(_ f: Format, rows: Int, bytes: Data) -> CGImage? {
            guard rows > 0, bytes.count == rows * f.bytesPerRow, let space = space(f.space),
                  let provider = CGDataProvider(data: bytes as CFData) else { return nil }
            return CGImage(width: f.width, height: rows, bitsPerComponent: f.bitsPerComponent, bitsPerPixel: f.bitsPerPixel,
                           bytesPerRow: f.bytesPerRow, space: space, bitmapInfo: CGBitmapInfo(rawValue: f.bitmapInfo),
                           provider: provider, decode: nil, shouldInterpolate: f.interpolate,
                           intent: CGColorRenderingIntent(rawValue: f.intent) ?? .defaultIntent)
        }
    }

    // MARK: - The wire: a 4-byte length, a binary plist, then the pixels its header counts

    struct Request: Codable { var version: String, job: ReadAhead.Job, format: Pixels.Format }
    struct Line: Codable {
        var text: String, bbox: CGRect, confidence: Float, cellWidth: CGFloat?, cellVariation: CGFloat?
        init(_ l: OCRLine) {
            (text, bbox, confidence, cellWidth, cellVariation) = (l.text, l.bbox, l.confidence, l.cellWidth, l.cellVariation)
        }
        var line: OCRLine {
            OCRLine(text: text, bbox: bbox, confidence: confidence, cellWidth: cellWidth, cellVariation: cellVariation)
        }
    }
    struct Answer: Codable { var version: String, job: ReadAhead.Job, lines: [Line] }
    /// The most a frame's plist may take: a full page of lines is far under this.
    static let maxFrame = 16 << 20

    static func frame<T: Encodable>(_ value: T) throws -> Data {
        let e = PropertyListEncoder(); e.outputFormat = .binary
        let body = try e.encode(value)
        return withUnsafeBytes(of: UInt32(body.count).bigEndian) { Data($0) } + body
    }
    static func length(_ head: Data) -> Int? {
        guard head.count == 4 else { return nil }
        let n = head.reduce(0) { $0 << 8 | Int($1) }
        return n > 0 && n <= maxFrame ? n : nil
    }

    /// Moves bytes until `count` are through, the pipe closes or `end` (uptime) passes.
    static func write(_ data: Data, to fd: Int32, until end: Double) -> Bool {
        data.withUnsafeBytes { raw in
            var at = 0
            while at < raw.count {
                guard ready(fd, POLLOUT, until: end) else { return false }
                let n = Darwin.write(fd, raw.baseAddress! + at, raw.count - at)
                if n > 0 { at += n } else if n < 0, errno == EINTR || errno == EAGAIN { continue } else { return false }
            }
            return true
        }
    }
    static func read(_ count: Int, from fd: Int32, until end: Double) -> Data? {
        var out = Data(count: count)
        let ok = out.withUnsafeMutableBytes { raw -> Bool in
            var at = 0
            while at < count {
                guard ready(fd, POLLIN, until: end) else { return false }
                let n = Darwin.read(fd, raw.baseAddress! + at, count - at)
                if n > 0 { at += n } else if n < 0, errno == EINTR || errno == EAGAIN { continue } else { return false }
            }
            return true
        }
        return ok ? out : nil
    }
    private static func ready(_ fd: Int32, _ events: Int32, until end: Double) -> Bool {
        while true {
            let left = end - ProcessInfo.processInfo.systemUptime
            guard left > 0 else { return false }
            var p = pollfd(fd: fd, events: Int16(events), revents: 0)
            let n = poll(&p, 1, Int32(min(left * 1000 + 1, 60_000)))
            if n > 0 { return true }                       // a closed pipe shows up in read or write
            if n < 0, errno != EINTR { return false }
        }
    }

    // MARK: - Parent side

    /// One helper process. Used by one lane at a time.
    final class Helper {
        private let pid: pid_t, input: Int32, output: Int32
        /// The read (`ReadAhead.id`) whose whole image it last read the way this process did.
        var proven: UUID? = nil

        init?(executable: String) {
            var a: [Int32] = [-1, -1], b: [Int32] = [-1, -1]
            guard pipe(&a) == 0 else { return nil }
            guard pipe(&b) == 0 else { close(a[0]); close(a[1]); return nil }
            var actions: posix_spawn_file_actions_t?, attr: posix_spawnattr_t?
            let made = [posix_spawn_file_actions_init(&actions), posix_spawnattr_init(&attr)]
            defer { posix_spawn_file_actions_destroy(&actions); posix_spawnattr_destroy(&attr) }
            let set = made + [posix_spawn_file_actions_adddup2(&actions, a[0], 0),
                              posix_spawn_file_actions_adddup2(&actions, b[1], 1),
                              posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0),
                              // Every other descriptor of ours stays out of the helper, the image file's included.
                              posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT)),
                              // On the pipe, so before there is a helper: a write to a dead one is an error, not a signal.
                              fcntl(a[1], F_SETNOSIGPIPE, 1), fcntl(a[1], F_SETFL, O_NONBLOCK), fcntl(b[0], F_SETFL, O_NONBLOCK),
                              fcntl(a[1], F_SETFD, FD_CLOEXEC), fcntl(b[0], F_SETFD, FD_CLOEXEC)]
            guard set.allSatisfy({ $0 == 0 }) else { (a + b).forEach { close($0) }; return nil }
            var argv: [UnsafeMutablePointer<CChar>?] = [strdup(executable), strdup(VisionPool.subcommand), nil]
            defer { argv.forEach { free($0) } }
            var child: pid_t = 0
            let rc = posix_spawn(&child, executable, &actions, &attr, &argv, environ)
            close(a[0]); close(b[1])
            guard rc == 0 else { close(a[1]); close(b[0]); return nil }
            (pid, input, output) = (child, a[1], b[0])
        }

        func read(_ job: ReadAhead.Job, _ p: Pixels, until end: Double) -> [OCRLine]? {
            let row = p.format.bytesPerRow, start = p.bytes.startIndex
            guard job.y >= 0, job.height > 0, (job.y + job.height) * row <= p.bytes.count,
                  let head = try? VisionPool.frame(Request(version: cheapshotVersion, job: job, format: p.format)),
                  VisionPool.write(head, to: input, until: end),
                  VisionPool.write(p.bytes[(start + job.y * row)..<(start + (job.y + job.height) * row)], to: input, until: end),
                  let size = VisionPool.read(4, from: output, until: end).flatMap(VisionPool.length),
                  let body = VisionPool.read(size, from: output, until: end),
                  let answer = try? PropertyListDecoder().decode(Answer.self, from: body),
                  answer.version == cheapshotVersion, answer.job == job,
                  ProcessInfo.processInfo.systemUptime < end else { return nil }
            return answer.lines.map(\.line)
        }

        /// Makes one image's accurate requests here instead of in the parent (`ReadBudget.remote`). No
        /// answer ends the read of that image: `outOfBudget` is the failure no part of a read swallows.
        func reader(of image: CGImage, budget: ReadBudget) throws -> (ReadAhead.Job, CGImage) throws -> [OCRLine] {
            let gone = OCR.Failure(message: "vision: a helper gave no answer", outOfBudget: true)
            guard let pixels = Pixels(image) else { throw gone }
            let full = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            return { [unowned budget] job, part in
                // An unbanded read asks about the whole image only, with or without a region of it.
                let whole = ReadAhead.Job(full, fast: job.fast, correction: job.correction, minConfidence: job.minConfidence, roi: job.roi)
                let end = ProcessInfo.processInfo.systemUptime + min(VisionPool.patience, budget.remaining)
                guard part === image, let lines = self.read(whole, pixels, until: end) else { throw gone }
                return lines
            }
        }

        /// Safe until `deinit`: the pid is not collected, so it cannot belong to another process.
        func kill() { Darwin.kill(pid, SIGKILL) }
        /// Ends the helper and collects its exit status on another thread, so none is left as a zombie
        /// in a process that lives on, and nothing waits for it here.
        deinit {
            close(input); close(output); kill()
            DispatchQueue.global(qos: .utility).async { [pid] in
                var s: Int32 = 0
                while waitpid(pid, &s, 0) < 0, errno == EINTR {}
            }
        }
    }

    // MARK: - Helper side

    /// `cheapshot vision-helper`: answers requests on stdin until it closes. Exits without an answer
    /// on anything unexpected, a Vision error included; the parent then asks Vision itself.
    public static func serve() -> Int32 {
        // The parent can die while Vision is busy; the blocked read below would not see it.
        let parent = getppid()
        let gone = DispatchSource.makeProcessSource(identifier: parent, eventMask: .exit, queue: .global())
        gone.setEventHandler { _exit(0) }
        gone.resume()
        defer { gone.cancel() }                 // also keeps it alive while the loop runs
        guard getppid() == parent, parent != 1 else { return 0 }
        let never = Double.greatestFiniteMagnitude
        while let head = read(4, from: 0, until: never) {
            guard let size = length(head), let body = read(size, from: 0, until: never),
                  let r = try? PropertyListDecoder().decode(Request.self, from: body), r.version == cheapshotVersion,
                  r.job.height > 0, r.format.bytesPerRow > 0, r.job.height <= Int.max / r.format.bytesPerRow,
                  let bytes = read(r.job.height * r.format.bytesPerRow, from: 0, until: never),
                  let lines = autoreleasepool(invoking: { answer(r.job, r.format, bytes) }),
                  let reply = try? frame(Answer(version: cheapshotVersion, job: r.job, lines: lines.map(Line.init))),
                  write(reply, to: 1, until: never) else { return 1 }
        }
        return 0
    }

    private static func answer(_ job: ReadAhead.Job, _ format: Pixels.Format, _ bytes: Data) -> [OCRLine]? {
        guard let rows = Pixels.image(format, rows: job.height, bytes: bytes) else { return nil }
        let part = CGRect(x: job.x, y: 0, width: job.width, height: job.height)
        guard let image = job.x == 0 && job.width == rows.width ? rows : rows.cropping(to: part),
              image.width == job.width, image.height == job.height else { return nil }
        return try? OCR.performUnbounded(OCR.request(job), on: image, minConfidence: job.minConfidence, roi: job.roi)
    }
}
#else
import Foundation
import CoreGraphics

/// iOS has no child processes, so every request runs in-process.
final class VisionPool: Sendable {
    static let shared: VisionPool? = nil
    func run(_ jobs: [ReadAhead.Job], of image: CGImage, read: UUID, whole: (job: ReadAhead.Job, lines: [OCRLine]),
             budget: ReadBudget, own: @escaping (ReadAhead.Job) throws -> [OCRLine],
             answer: @escaping (ReadAhead.Job, [OCRLine]) -> Void) {}
}
#endif
