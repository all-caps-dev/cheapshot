// Swift. The helper pool (VisionPool) and the answers a read keeps (ReadAhead). The last test
// and the one on re-reading a whole image run Vision; the rest use small programs that behave like
// a broken helper.
#if os(macOS)
import XCTest
import CoreGraphics
import CoreText
@testable import CheapshotCore

final class VisionPoolTests: XCTestCase {
    /// Swift: an image whose every pixel says where it is.
    static func image(_ w: Int, _ h: Int, space: CFString = CGColorSpace.sRGB) throws -> CGImage {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: XCTUnwrap(CGColorSpace(name: space)), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let p = try XCTUnwrap(ctx.data).bindMemory(to: UInt8.self, capacity: ctx.bytesPerRow * h)
        for y in 0..<h { for x in 0..<w {
            let i = y * ctx.bytesPerRow + x * 4
            p[i] = UInt8(x & 255); p[i + 1] = UInt8(y & 255); p[i + 2] = UInt8((x >> 8) << 4 | y >> 8); p[i + 3] = 255
        } }
        return try XCTUnwrap(ctx.makeImage())
    }

    static func rgb(_ image: CGImage) throws -> [UInt8] {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                          bytesPerRow: image.width * 4, space: XCTUnwrap(image.colorSpace),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Array(UnsafeRawBufferPointer(start: ctx.data, count: image.width * image.height * 4))
    }

    /// Swift: an executable shell script standing in for the helper.
    private func script(_ body: String) throws -> String {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cheapshot-pool-\(UUID().uuidString).sh")
        try "#!/bin/sh\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url.path
    }

    /// A pool that may start up to `size` helpers, whatever Mac runs the test.
    private func pool(_ path: String, _ size: Int, _ setting: SpeedSetting = .fastest) -> VisionPool {
        VisionPool(executable: path, setting: setting) { .init(cores: size * 3, memory: 64 << 30, pressure: 1) }
    }

    private func jobs(_ n: Int) -> [ReadAhead.Job] {
        (0..<n).map { ReadAhead.Job(CGRect(x: 0, y: $0 * 10, width: 300, height: 40), minConfidence: 0.3) }
    }

    func testRowsRebuildTheSamePixels() throws {
        // The last is the colour space a PDF page is drawn in.
        let device = try XCTUnwrap(CGColorSpaceCreateDeviceRGB().name)
        for space in [CGColorSpace.sRGB, CGColorSpace.displayP3, device] {
            let image = try Self.image(300, 700, space: space)
            let p = try XCTUnwrap(VisionPool.Pixels(image))
            for (y, h) in [(0, 700), (0, 512), (188, 512), (699, 1)] {
                let row = p.format.bytesPerRow, bytes = Data(p.bytes[(y * row)..<((y + h) * row)])
                let back = try XCTUnwrap(VisionPool.Pixels.image(p.format, rows: h, bytes: bytes))
                let cut = try XCTUnwrap(image.cropping(to: CGRect(x: 0, y: y, width: 300, height: h)))
                XCTAssertEqual(try Self.rgb(back), try Self.rgb(cut), "rows \(y)+\(h)")
                XCTAssertEqual(back.colorSpace, image.colorSpace)
                XCTAssertEqual(back.bitmapInfo, image.bitmapInfo)
            }
            XCTAssertNil(VisionPool.Pixels.image(p.format, rows: 2, bytes: Data(count: p.format.bytesPerRow)))
        }
    }

    /// An image whose bytes are not one block of whole rows is refused, not sent shifted.
    func testAnImageCutFromTheMiddleOfAnotherIsNotSent() throws {
        let cut = try XCTUnwrap(try Self.image(300, 100).cropping(to: CGRect(x: 40, y: 0, width: 200, height: 100)))
        XCTAssertNil(VisionPool.Pixels(cut))
    }

    /// Any first answer: these tests need one for a helper to be compared with.
    private func whole(_ image: CGImage) -> (job: ReadAhead.Job, lines: [OCRLine]) {
        let full = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        return (ReadAhead.Job(full, minConfidence: 0.3), [OCRLine(text: "first", bbox: full, confidence: 1)])
    }

    /// Helpers that cannot start, exit, answer nonsense or hang give no answer, do not hold the read
    /// much longer than `grace` once its own work is done, and are not tried again. What this process read itself is kept.
    func testABrokenHelperGivesNoAnswer() throws {
        let image = try Self.image(300, 1800)            // tall enough for two helpers
        let broken = ["missing": "/nonexistent/cheapshot", "exits": "/usr/bin/false",
                      "nonsense": try script("head -c 64 /dev/zero; sleep 1"),
                      "echo": "/bin/cat", "hangs": try script("exec sleep 30")]
        for (name, path) in broken {
            let pool = self.pool(path, 2)
            let ahead = ReadAhead(image: image, guarded: false, pool: pool)
            ahead.whole = whole(image)
            let jobs = jobs(6), t0 = ProcessInfo.processInfo.systemUptime
            let own = OCRLine(text: "own", bbox: .zero, confidence: 1)
            ahead.fetch(jobs, budget: ReadBudget(total: 60)) { _ in usleep(20_000); return [own] }
            XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - t0, VisionPool.grace + 1.5, name)
            let got = jobs.compactMap(ahead.lines)
            XCTAssertEqual(got.count, 6, "\(name): a helper that never proved itself is given no job")
            XCTAssertTrue(got.allSatisfy { $0 == [own] }, name)
            XCTAssertEqual(pool.helperAnswers, 0, name)
            // The pool is given up, so a second round is read here alone and nothing is lost.
            let again = ReadAhead(image: image, guarded: false, pool: pool)
            again.whole = whole(image)
            again.fetch(jobs, budget: ReadBudget(total: 60)) { _ in [own] }
            XCTAssertEqual(jobs.compactMap(again.lines).count, 6, name)
        }
    }

    /// A helper counts as reading like this process only with the same text in the same places.
    func testTheSameLinesInOtherPlacesAreNotTheSame() {
        let box = CGRect(x: 10, y: 20, width: 100, height: 12)
        func line(_ text: String, _ b: CGRect) -> [OCRLine] { [OCRLine(text: text, bbox: b, confidence: 1)] }
        let own = line("a", box)
        XCTAssertTrue(VisionPool.same(own, line("a", box.offsetBy(dx: 0.4, dy: -0.4))))
        XCTAssertFalse(VisionPool.same(own, line("b", box)))
        XCTAssertFalse(VisionPool.same(own, line("a", box.offsetBy(dx: 1, dy: 0))))
        XCTAssertFalse(VisionPool.same(own, line("a", box.offsetBy(dx: 0, dy: 1))))
        XCTAssertFalse(VisionPool.same(own, line("a", box.insetBy(dx: -1, dy: 0))))
        XCTAssertFalse(VisionPool.same(own, own + own))
        XCTAssertFalse(VisionPool.same(own, []))
    }

    /// A helper that is let go, idle or stopped, does not stay as a zombie in a process that lives on.
    func testHelpersThatAreLetGoAreCollected() throws {
        func children() -> Set<pid_t> {
            var pids = [pid_t](repeating: 0, count: 4096)
            let n = proc_listchildpids(getpid(), &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
            return Set(pids.prefix(max(0, Int(n))).filter { $0 > 0 })
        }
        let before = children()
        for stop in [false, true, false, true] {
            let helper = try XCTUnwrap(VisionPool.Helper(executable: "/bin/cat"))
            XCTAssertFalse(children().subtracting(before).isEmpty, "the helper is a child")
            if stop { helper.kill() }
        }
        let end = Date() + 5
        while !children().subtracting(before).isEmpty, Date() < end { usleep(50_000) }
        XCTAssertEqual(children().subtracting(before), [])
    }

    /// A short image starts fewer helpers than the pool may have: one for every three bands.
    func testAShortImageStartsFewerHelpers() throws {
        for (height, started) in [(900, 1), (1800, 2), (3000, 3), (9640, 3)] {
            let log = FileManager.default.temporaryDirectory.appendingPathComponent("cheapshot-pool-\(UUID().uuidString).log")
            addTeardownBlock { try? FileManager.default.removeItem(at: log) }
            // Each stand-in helper writes one line when it starts and never answers.
            let pool = self.pool(try script("echo started >> '\(log.path)'; exec sleep 1"), 3)
            let image = try Self.image(300, height), ahead = ReadAhead(image: image, guarded: false, pool: pool)
            ahead.whole = whole(image)
            ahead.fetch(jobs(12), budget: ReadBudget(total: 60)) { _ in usleep(50_000); return [] }
            XCTAssertEqual(try String(contentsOf: log, encoding: .utf8).split(separator: "\n").count, started, "\(height) px")
        }
    }

    /// The number of helpers each value of the setting gives.
    func testTheSettingPicksTheNumberOfHelpers() {
        func count(_ s: SpeedSetting, _ height: Int, cores: Int = 12, gb: UInt64 = 24, pressure: Int32 = 1) -> Int {
            s.helpers(on: .init(cores: cores, memory: gb << 30, pressure: pressure), height: height)
        }
        XCTAssertEqual([513, 900, 1800, 9640].map { count(.automatic, $0) }, [1, 1, 1, 1], "by height")
        XCTAssertEqual([4, 8, 16, 64].map { count(.automatic, 9640, gb: $0) }, [0, 1, 1, 1], "by memory")
        XCTAssertEqual([2, 8, 32].map { count(.automatic, 9640, cores: $0) }, [0, 1, 1], "by cores")
        XCTAssertEqual([1, 2, 4].map { count(.automatic, 9640, pressure: $0) }, [1, 1, 0], "by memory pressure")
        XCTAssertEqual([1, 2, 4].map { count(.lowMemory, 9640, pressure: $0) }, [0, 0, 0])
        XCTAssertEqual([513, 900, 1152, 1153, 1800, 2112, 2113, 9640].map { count(.fastest, $0) }, [1, 1, 1, 2, 2, 2, 3, 4], "by height")
        XCTAssertEqual([2, 8, 12, 32].map { count(.fastest, 9640, cores: $0, gb: 8, pressure: 4) }, [1, 2, 4, 10], "by cores")
    }

    /// The same for a PDF, by the pages left once one was read.
    func testTheSettingPicksTheNumberOfHelpersForAPDF() {
        func count(_ s: SpeedSetting, _ pages: Int, cores: Int = 12, gb: UInt64 = 24, pressure: Int32 = 1) -> Int {
            s.helpers(on: .init(cores: cores, memory: gb << 30, pressure: pressure), pages: pages)
        }
        XCTAssertEqual([0, 2, 3, 4, 100].map { count(.automatic, $0) }, [0, 0, 1, 2, 2], "by pages")
        XCTAssertEqual([4, 8, 16].map { count(.automatic, 15, gb: $0) }, [0, 1, 2], "by memory")
        XCTAssertEqual([1, 2, 4].map { count(.automatic, 15, pressure: $0) }, [2, 2, 0], "by memory pressure")
        XCTAssertEqual(count(.lowMemory, 100), 0)
        XCTAssertEqual([2, 3, 4, 15, 100].map { count(.fastest, $0) }, [0, 1, 2, 3, 4])
    }

    /// Swift: page `n` as a stub reads it, one line that says which page it is.
    private func stub(_ n: Int, _ text: String = "page") -> VisionPool.PageRead {
        let lines = [RenderedLine(n: 1, text: "\(text) \(n)", bbox: .zero, confidence: 1, fenced: false)]
        return .init(page: PDFPageResult(n: n, lane: .scan, lines: lines, width: 1, height: 1, ocrStatus: .ok), seen: lines)
    }

    /// A helper that misreads the page every reader is checked on, or gets it right only after a retry or
    /// with text left unread, is given no page. One that fails, or reads a page badly, later loses
    /// nothing: that page is read again here, and the helper gets no other. A page that reads no better
    /// here ("blank") does not count against the helper. The pages are the ones read alone, in order.
    func testAPDFLosesNothingToABadHelper() throws {
        for (bad, used) in [("misreads", false), ("proof thin", false), ("proof retried", false), ("fails", true), ("thin", true), ("blank", true)] {
            let pool = self.pool("/bin/cat", 2), lock = NSLock()
            var helped = Set<Int>(), alone = Set<Int>()
            let pages = try pool.pages(1...12) { n, helper in
                usleep(helper == nil && n > 1 ? 50_000 : 5_000)         // so the helpers get pages
                lock.lock()
                if helper == nil { alone.insert(n) } else { helped.insert(n) }
                lock.unlock()
                if bad == "blank", n > 1 { var one = self.stub(n); one.page.thin = true; return one }
                guard helper != nil else { return self.stub(n) }
                if bad == "misreads" { return self.stub(n, "pagc") }
                var one = self.stub(n)
                if bad == "proof thin" { one.page.thin = true }
                if bad == "proof retried" { one.page.retried = true }
                guard n > 1, used else { return one }
                if bad == "fails" { throw OCR.Failure(message: "gone", outOfBudget: true) }
                one = self.stub(n, "short")
                one.page.thin = true
                return one
            }
            XCTAssertEqual(pages.map { $0.lines.map(\.text) }, (1...12).map { ["page \($0)"] }, bad)
            XCTAssertEqual(pages.map(\.n), Array(1...12), bad)
            XCTAssertTrue(helped.contains(1), "\(bad): no helper was tried")
            let later = helped.subtracting([1])
            XCTAssertEqual(!later.isEmpty, used, "\(bad): \(later)")
            XCTAssertTrue(later.isSubset(of: alone), "\(bad): \(later) not read again here")
            if bad == "blank" { XCTAssertGreaterThan(later.count, 2, bad) } else { XCTAssertLessThanOrEqual(later.count, 2, bad) }
        }
    }

    /// A helper stopped because a short PDF was done before it was checked is no failure: the next PDF
    /// gets helpers.
    func testAShortPDFLeavesHelpersForTheNext() throws {
        let pool = self.pool("/bin/cat", 2), lock = NSLock()
        var helped = Set<Int>()
        _ = try pool.pages(1...5) { n, helper in
            if helper != nil { usleep(300_000) }                    // still at its check page when the PDF is done
            return self.stub(n)
        }
        _ = try pool.pages(1...12) { n, helper in
            usleep(helper == nil && n > 1 ? 50_000 : 5_000)
            if helper != nil { lock.lock(); helped.insert(n); lock.unlock() }
            return self.stub(n)
        }
        XCTAssertFalse(helped.subtracting([1]).isEmpty, "no helper was used for the second PDF")
    }

    /// A page this process can't read fails the PDF with that page's own error, asked for once.
    func testAPDFFailsAsItDoesReadAlone() throws {
        var asked = 0
        XCTAssertThrowsError(try pool("/bin/cat", 2).pages(1...12) { n, helper in
            if n == 5, helper == nil { asked += 1 }
            if n == 5 { throw OCR.Failure(message: "page 5") }
            return self.stub(n)
        }) { XCTAssertEqual(($0 as? OCR.Failure)?.message, "page 5") }
        XCTAssertEqual(asked, 1)
    }

    /// Two pages can't be read, and a helper meets the later one first: the PDF fails with the earlier
    /// page's error, and stops there instead of reading on to the end.
    func testAPDFWithTwoBadPagesNamesTheFirstAndStops() throws {
        let lock = NSLock()
        var asked = Set<Int>()
        XCTAssertThrowsError(try pool("/bin/cat", 2).pages(1...40) { n, helper in
            lock.lock(); asked.insert(n); lock.unlock()
            if n == 9 { throw OCR.Failure(message: "page 9") }
            if n == 5 { usleep(100_000); throw OCR.Failure(message: "page 5") }
            usleep(helper == nil && n > 1 ? 200_000 : 10_000)       // so the helpers get the bad pages
            return self.stub(n)
        }) { XCTAssertEqual(($0 as? OCR.Failure)?.message, "page 5") }
        XCTAssertTrue(asked.contains(9))
        XCTAssertLessThan(asked.max() ?? 0, 40, "read on after a page failed")
    }

    /// The fast check of what was read stays in this process, also for a page a helper reads.
    func testTheFastCheckNeverGoesToAHelper() throws {
        let image = try Self.image(300, 200), budget = ReadBudget(total: 60), lock = NSLock()
        var sent: [ReadAhead.Job] = []
        budget.remote = { job, _ in
            lock.lock(); sent.append(job); lock.unlock()
            return [OCRLine(text: "from the helper", bbox: CGRect(x: 10, y: 10, width: 200, height: 20), confidence: 1)]
        }
        let read = try OCR.recognizeLayoutChecked(image: image, minConfidence: 0.3, banded: false, budget: budget)
        XCTAssertEqual(read.lines.map(\.text), ["from the helper"])
        XCTAssertTrue(read.probed)
        XCTAssertFalse(sent.isEmpty)
        XCTAssertTrue(sent.allSatisfy { !$0.fast }, "a helper judged its own reading")
    }

    /// The setting is read from the environment, then settings.json, and a bad one is `automatic`.
    func testWhereTheSettingComesFrom() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("cheapshot-speed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        func load(_ env: String?, file: String?) throws -> (SpeedSetting, Int) {
            let url = home.appendingPathComponent(SpeedSetting.fileName)
            try? FileManager.default.removeItem(at: url)
            if let file { try file.write(to: url, atomically: true, encoding: .utf8) }
            var e = ["CHEAPSHOT_HOME": home.path], warnings = 0
            e[SpeedSetting.environmentKey] = env
            return (SpeedSetting.load(environment: e, home: "/nonexistent") { _ in warnings += 1 }, warnings)
        }
        for (env, file, want, warnings) in [(nil, nil, .automatic, 0), (nil, #"{"speed":"low-memory","other":1}"#, .lowMemory, 0),
                                            ("Fastest", #"{"speed":"low-memory"}"#, .fastest, 0), ("", #"{"speed":"fastest"}"#, .fastest, 0),
                                            (nil, #"{"other":1}"#, .automatic, 0), ("turbo", #"{"speed":"fastest"}"#, .automatic, 1),
                                            (nil, #"{"speed":3}"#, .automatic, 1), (nil, "not json", .automatic, 1)]
                as [(String?, String?, SpeedSetting, Int)] {
            let got = try load(env, file: file)
            XCTAssertEqual(got.0, want, "\(env ?? "-") \(file ?? "-")")
            XCTAssertEqual(got.1, warnings, "\(env ?? "-") \(file ?? "-")")
        }
    }

    /// After a whole-image request that was cold or found nothing, nothing is sent or kept, by the
    /// bands or by the code re-reads: such a read takes as long as it always did, which is how
    /// `OCR.checked` decides whether to retry it.
    func testAColdOrEmptyStartSendsNothing() throws {
        let image = try Self.image(300, 1800), budget = ReadBudget(total: 60)
        for (lines, elapsed) in [(whole(image).lines, OCR.coldSeconds), ([], 0.5)] as [([OCRLine], Double)] {
            let ahead = ReadAhead(image: image, guarded: true, pool: self.pool("/bin/cat", 2))
            OCR.readAhead(ahead, whole: lines, elapsed: elapsed, tops: Bands.plan(height: 1800), minConfidence: 0.3, budget: budget)
            ahead.fetch(jobs(4), budget: budget) { _ in XCTFail("ran a request"); return [] }
            XCTAssertEqual(jobs(4).compactMap(ahead.lines).count, 0)
        }
    }

    /// The budget holds inside the pool: a spent one starts nothing.
    func testASpentBudgetStartsNothing() throws {
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("cheapshot-pool-\(UUID().uuidString).log")
        addTeardownBlock { try? FileManager.default.removeItem(at: log) }
        let image = try Self.image(300, 200)
        let ahead = ReadAhead(image: image, guarded: false, pool: self.pool(try script("echo started >> '\(log.path)'"), 2))
        ahead.whole = whole(image)
        ahead.fetch(jobs(4), budget: ReadBudget(total: 0)) { _ in XCTFail("ran a request"); return [] }
        XCTAssertEqual(jobs(4).compactMap(ahead.lines).count, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: log.path), "a helper was started")
    }

    /// A failure in this process ends its share, and the read meets it once, where it asks.
    func testAFailedJobHasNoAnswer() throws {
        let image = try Self.image(300, 200), ahead = ReadAhead(image: image, guarded: false, pool: self.pool("/usr/bin/false", 1))
        ahead.whole = whole(image)
        ahead.fetch(jobs(3), budget: ReadBudget(total: 60)) { _ in throw OCR.Failure(message: "no") }
        XCTAssertEqual(jobs(3).compactMap(ahead.lines).count, 0)
        let budget = ReadBudget(total: 60); budget.ahead = ahead
        XCTAssertThrowsError(try OCR.perform(jobs(3)[0], on: image, known: true, budget: budget)) {
            XCTAssertEqual(($0 as? OCR.Failure)?.message, "no")
        }
        XCTAssertNil(ahead.failure(jobs(3)[0]), "asked again, it is a new request")
    }

    /// A code re-read whose crop is the whole image gets the same `CGImage` back. Its lines must not
    /// replace the whole-image answer the CHE-133 guard uses.
    func testARereadOfTheWholeImageKeepsTheFirstAnswer() throws {
        let image = try Self.image(300, 700), full = CGRect(x: 0, y: 0, width: 300, height: 700)
        XCTAssertTrue(image.cropping(to: full) === image, "the case this test is about")
        let budget = ReadBudget(total: 60), ahead = ReadAhead(image: image, guarded: true, pool: nil)
        budget.ahead = ahead
        let first = ReadAhead.Job(full, minConfidence: 0.3), line = OCRLine(text: "first", bbox: full, confidence: 1)
        ahead.keep(first, [line])
        _ = try OCR.regionRead(image, region: full, minConfidence: 0.3, budget: budget)
        XCTAssertEqual(ahead.lines(first), [line])
    }

    func testAnswersBelongToOneImageAndEndWithARetry() throws {
        let image = try Self.image(300, 200), other = try Self.image(300, 200)
        let ahead = ReadAhead(image: image, guarded: true, pool: nil)
        XCTAssertEqual(ahead.frame(of: image), CGRect(x: 0, y: 0, width: 300, height: 200))
        XCTAssertNil(ahead.frame(of: other))
        let job = ReadAhead.Job(CGRect(x: 0, y: 0, width: 300, height: 200), minConfidence: 0.3)
        ahead.keep(job, [])
        XCTAssertEqual(ahead.lines(job), [])
        var differs = job; differs.correction = false
        XCTAssertNil(ahead.lines(differs), "another request on the same part is another job")
        ahead.close()
        XCTAssertNil(ahead.lines(job))
        ahead.keep(job, [])
        XCTAssertNil(ahead.lines(job), "nothing is kept after a retry")
    }

    /// A line crosses the pipe exactly, and a frame's length is checked.
    func testTheWireKeepsEveryField() throws {
        let job = ReadAhead.Job(CGRect(x: 1, y: 2, width: 3, height: 4), fast: true, correction: false, minConfidence: 0.1,
                                roi: CGRect(x: 0.1, y: 1.0 / 3, width: 0.2, height: 0.7))
        let lines = [OCRLine(text: "a\u{0}é\u{1F511}\n", bbox: CGRect(x: 1.0 / 3, y: .pi, width: 1e-9, height: 7), confidence: 0.3),
                     OCRLine(text: "", bbox: .zero, confidence: 0, cellWidth: 1.0 / 7, cellVariation: 0.1)]
        let f = try VisionPool.frame(VisionPool.Answer(version: "v", job: job, lines: lines.map(VisionPool.Line.init)))
        XCTAssertEqual(VisionPool.length(f.prefix(4)), f.count - 4)
        let back = try PropertyListDecoder().decode(VisionPool.Answer.self, from: f.dropFirst(4))
        XCTAssertEqual(back.job, job)
        XCTAssertEqual(back.lines.map(\.line), lines)
        XCTAssertNil(VisionPool.length(Data([0, 0, 0, 0])))
        XCTAssertNil(VisionPool.length(Data([255, 0, 0, 0])))
        XCTAssertNil(VisionPool.length(Data([0, 0, 1])))
    }

    /// The built binary, ready to be started as a helper.
    private func helperBinary() throws -> String {
        let built = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("cheapshot")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: built.path), "no cheapshot binary beside the test bundle")
        // macOS keeps compiled Vision models per program name (~/Library/Caches/<name>), and two different
        // builds using one name at once fail each other's reads. So the helpers run as a copy with a name
        // of its own, away from an installed cheapshot.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cheapshot-pool-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let copy = folder.appendingPathComponent("cheapshot-pool-test")
        try FileManager.default.copyItem(at: built, to: copy)
        // Under a new name macOS prepares its models again, and a helper is given up after 3 seconds.
        let warm = try Process.run(copy, arguments: ["warm"])
        warm.waitUntilExit()
        XCTAssertEqual(warm.terminationStatus, 0, "cheapshot warm")
        return copy.path
    }

    /// A whole PDF, through the built binary's helpers and without them: the same document and redactions,
    /// a private key that runs over each page break included.
    func testAPooledPDFReadIsTheSerialRead() throws {
        let binary = try helperBinary()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cheapshot-pool-\(UUID().uuidString).pdf")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        let key = ["MIIEvQIB", "ADANBgkq", "hkiG9w0B", "AQEFAASC", "BKcwggSj", "AgEAAoIB"].joined()
        for n in 1...8 {
            var lines = n > 1 ? [key + "\(n)", "-----END PRIVATE " + "KEY-----"] : []
            lines += (1...12).map { "Line \($0) of page \(n) tells how the office kept its records" }
            lines += ["Password: Hq7rtv\(n)92!xk"]
            if n < 8 { lines += ["-----BEGIN PRIVATE " + "KEY-----", key + "0\(n)"] }
            ctx.beginPDFPage(nil)
            for (i, line) in lines.enumerated() {
                let font = CTFontCreateWithName("Menlo" as CFString, 11, nil)
                ctx.textPosition = CGPoint(x: 54, y: 720 - 20 * CGFloat(i))
                CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(
                    string: line, attributes: [kCTFontAttributeName as NSAttributedString.Key: font])), ctx)
            }
            ctx.endPDFPage()
        }
        ctx.closePDF()
        let shared = VisionPool.shared
        defer { VisionPool.shared = shared }
        for ocr in [false, true] {                          // the text layer, then every page as a scan
            func read(_ pool: VisionPool?) throws -> Pipeline.PDFRead {
                VisionPool.shared = pool
                return try Pipeline.readPDF(url: url, pages: nil, minConfidence: 0.3, forceOCR: ocr, redaction: .redact(Redactor()))
            }
            let serial = try read(nil)
            XCTAssertFalse(serial.text.contains("MIIEvQ"), "the key is hidden on both sides of a page break")
            for (path, helped) in [(binary, true), ("/usr/bin/false", false)] {
                let pool = self.pool(path, 3), got = try read(pool)
                XCTAssertEqual(got.text, serial.text)
                XCTAssertEqual(got.report, serial.report)
                XCTAssertEqual(got.document.pages.map(\.lines), serial.document.pages.map(\.lines))
                XCTAssertEqual(got.document.pages.map(\.lane), serial.document.pages.map(\.lane))
                XCTAssertEqual(pool.helperAnswers > 0, helped, "\(path): \(pool.helperAnswers) pages")
            }
        }
    }

    /// The whole read, through the built binary's helpers and without them: the same text, lines and
    /// redactions for every value of the setting.
    func testAPooledReadIsTheSerialRead() throws {
        let binary = try helperBinary()
        let shared = VisionPool.shared
        defer { VisionPool.shared = shared }
        func read(_ image: CGImage, _ pool: VisionPool?) throws -> Pipeline.ImageRead {
            VisionPool.shared = pool
            return try Pipeline.readImage(image, redaction: .redact(Redactor()), minConfidence: 0.3)
        }
        let prose = BandingFixtures.Spec(name: "page-1440x1900", width: 1440, height: 1900, font: "Helvetica", px: 24, pitch: 40, margin: 60)
        for spec in [prose] + BandingFixtures.specs.filter(\.code) {
            let fx = BandingFixtures.make(spec)
            let serial = try read(fx.image, nil)
            let pools = SpeedSetting.allCases.map { ($0.rawValue, self.pool(binary, 4, $0)) }
            let helped = [SpeedSetting.automatic, .fastest].map(\.rawValue)
            for (name, pool) in pools + [("broken helpers", self.pool("/usr/bin/false", 3))] {
                let got = try read(fx.image, pool)
                XCTAssertEqual(got.text, serial.text, "\(spec.name), \(name)")
                XCTAssertEqual(got.lines, serial.lines, "\(spec.name), \(name)")
                XCTAssertEqual(got.report, serial.report, "\(spec.name), \(name)")
                XCTAssertFalse(got.thin, "\(spec.name), \(name)")
                XCTAssertEqual(got.retried, serial.retried, "\(spec.name), \(name)")
                XCTAssertEqual(pool.helperAnswers > 0, helped.contains(name), "\(spec.name), \(name): \(pool.helperAnswers) answers")
            }
            // A helper that reads the whole image differently is not used, and the read loses nothing.
            let pool = self.pool(binary, 2), ahead = ReadAhead(image: fx.image, guarded: false, pool: pool)
            ahead.whole = whole(fx.image)
            ahead.fetch(jobs(4), budget: ReadBudget(total: 60)) { _ in [] }
            XCTAssertEqual(pool.helperAnswers, 0, spec.name)
            XCTAssertEqual(jobs(4).compactMap(ahead.lines).count, 4, spec.name)
            XCTAssertGreaterThan(serial.report.total, 0, "\(spec.name): nothing was redacted, so the comparison shows too little")
        }
    }
}
#endif
