// Swift. Native app plan, step 2: the image, PDF and text pipeline moved out of the CLI into
// CheapshotCore. These tests prove the move changed no CLI output.
//
// How: every case runs twice in the same process, on the same fixture files, with the same home
// directory, once through LegacyCLI (a frozen copy of the CLI at origin/main 1c0876a, v0.6.0, with its
// NSImage loader) and once through today's CLI.run. Stdout, stderr, exit code and the ledger
// lines (minus their timestamp) must be byte-identical. Comparing inside one run means Vision's
// output can drift between macOS versions without breaking the test: both sides read the same
// pixels on the same OS.
//
// Fixtures are synthetic, drawn here with CoreText. The fake secrets are built from parts so no
// whole token sits in one literal; none is a real credential.
import XCTest
import ImageIO
import CoreGraphics
import CoreText
import UniformTypeIdentifiers
@testable import CheapshotCLI
@testable import CheapshotCore

final class PipelineParityTests: XCTestCase {
    var tmp: URL!
    var home: URL!

    override func setUpWithError() throws {
        VisionWarmUp.ensure()  // cold macOS 27 Vision outlasts the 25 s read budget (CHE-361)
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cheapshot-parity-\(UUID().uuidString)")
        home = tmp.appendingPathComponent("home")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    static let fakeKey = "AKIA" + "IOSFODNN7" + "EXAMPLE"
    static let fakeMail = "jane.doe" + "@example.com"
    static let lines = [
        "Deploy log for the staging host",
        "contact \(fakeMail) for access",
        "server 10.20.30.40 port 8443",
        "key \(fakeKey) rotated",
        "acct 12345678 billing",
    ]

    // MARK: - fixtures

    /// Text drawn black on white, one string per row, at `scale` pixels per point.
    func textImage(_ rows: [String], scale: CGFloat = 2) throws -> CGImage {
        let wPt: CGFloat = 900, rowPt: CGFloat = 50
        let w = Int(wPt * scale), h = Int((CGFloat(rows.count) * rowPt + 40) * scale)
        let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let font = CTFontCreateWithName("Helvetica" as CFString, 22 * scale, nil)
        for (i, s) in rows.enumerated() {
            let attr = NSAttributedString(string: s, attributes: [kCTFontAttributeName as NSAttributedString.Key: font])
            ctx.textPosition = CGPoint(x: 30 * scale, y: CGFloat(h) - (CGFloat(i) * rowPt + 45) * scale)   // CG is bottom-left
            CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
        }
        return try XCTUnwrap(ctx.makeImage())
    }

    func write(_ image: CGImage, _ name: String, _ type: UTType, _ props: [CFString: Any] = [:]) throws -> String {
        let url = tmp.appendingPathComponent(name)
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return url.path
    }

    /// A @2x screenshot: 144 DPI, the way macOS writes Retina captures.
    func screenshot() throws -> String {
        try write(try textImage(Self.lines), "shot@2x.png", .png, [kCGImagePropertyDPIWidth: 144, kCGImagePropertyDPIHeight: 144])
    }

    /// A phone-style JPEG: the pixels are stored turned a quarter, with EXIF orientation 6 to
    /// turn them back. Orientation 8's drawing is the inverse of 6's, so it makes the stored copy.
    func rotatedPhoto() throws -> String {
        let upright = try textImage(Array(Self.lines.prefix(3)))
        let stored = try XCTUnwrap(ImageLoader.upright(upright, orientation: 8))
        let path = try write(stored, "photo.jpg", .jpeg, [kCGImagePropertyOrientation: 6])
        XCTAssertEqual(ImageLoader.pixelSize(path: path)?.width, upright.width, "fixture is not stored rotated")
        return path
    }

    func blankPNG() throws -> String {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        return try write(try XCTUnwrap(ctx.makeImage()), "blank.png", .png)
    }

    /// Two pages with a real text layer (the text lane), secrets on both.
    func textPDF() throws -> String {
        let url = tmp.appendingPathComponent("doc.pdf")
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        for page in [Array(Self.lines.prefix(3)), Array(Self.lines.suffix(2))] {
            ctx.beginPDFPage(nil)
            for (i, s) in page.enumerated() {
                let font = CTFontCreateWithName((i == 1 ? "Menlo" : "Helvetica") as CFString, 12, nil)
                let attr = NSAttributedString(string: s, attributes: [kCTFontAttributeName as NSAttributedString.Key: font])
                ctx.textPosition = CGPoint(x: 72, y: 700 - CGFloat(i) * 20)
                CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
            }
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return url.path
    }

    func file(_ name: String, _ body: String) throws -> String {
        let url = tmp.appendingPathComponent(name)
        try body.write(to: url, atomically: true, encoding: .utf8)
        return url.path
    }

    // MARK: - the comparison

    struct Outcome: Equatable {
        var code: Int32, out: String, err: String, ledger: [String]
    }

    /// One run through `body`, with the ledger file read back (timestamps blanked) and removed,
    /// so the next run starts from the same empty home. A run that passes `deadline` (default
    /// TestWatchdog.parityRunSeconds) calls `onHang` with `label`; the default ends the test process
    /// with the label in the log (CHE-135).
    func capture(_ label: String, env: [String: String], stdin: String,
                 deadline: TimeInterval = TestWatchdog.parityRunSeconds,
                 onHang: @escaping (String) -> Void = TestWatchdog.endProcess,
                 _ body: (CLIIO) async -> Int32) async throws -> Outcome {
        final class Box { var out = "", err = "" }
        let box = Box()
        var env = env
        env["CHEAPSHOT_HOME"] = env["CHEAPSHOT_HOME"] ?? home.path
        let io = CLIIO(out: { box.out += $0 }, err: { box.err += $0 }, readStdin: { stdin },
                       environment: env, home: home.path, isInteractive: false)
        let dog = TestWatchdog(seconds: deadline, label: label, fire: onHang)
        defer { dog.cancel() }
        let code = await body(io)
        let ledgerURL = Ledger.resolveURL(environment: env, home: home.path)
        let body = (try? String(contentsOf: ledgerURL, encoding: .utf8)) ?? ""
        try? FileManager.default.removeItem(at: ledgerURL)
        let ledger = body.split(separator: "\n").map {
            $0.replacingOccurrences(of: #""ts":"[^"]*""#, with: #""ts":"-""#, options: .regularExpression)
        }
        return Outcome(code: code, out: box.out, err: box.err, ledger: ledger)
    }

    /// Runs `args` through the frozen CLI and today's CLI and fails on any byte of difference.
    @discardableResult
    func assertSame(_ args: [String], env: [String: String] = [:], stdin: String = "",
                    file: StaticString = #filePath, line: UInt = #line) async throws -> Outcome {
        let before = try await capture("\(file):\(line) frozen CLI \(args)", env: env, stdin: stdin) { LegacyCLI.run(arguments: args, io: $0) }
        let after = try await capture("\(file):\(line) current CLI \(args)", env: env, stdin: stdin) { await CLI.run(arguments: args, io: $0) }
        XCTAssertEqual(after.code, before.code, "exit code for \(args)", file: file, line: line)
        let (flagOld, flagNew) = try Self.withoutRedactedFlag(args, before.out, after.out, file: file, line: line)
        let (oldOut, newOut) = try withoutFalseThin(flagOld, flagNew, file: file, line: line)
        XCTAssertEqual(newOut, oldOut, "stdout for \(args)", file: file, line: line)
        XCTAssertEqual(after.err, before.err, "stderr for \(args)", file: file, line: line)
        XCTAssertEqual(after.ledger, before.ledger, "ledger for \(args)", file: file, line: line)
        return after
    }

    /// Swift. Same as assertSame, for a run where today's CLI withholds line text (CHE-132) and the
    /// frozen CLI still redacts each line on its own. Exit code, stderr and ledger must be equal.
    /// Stdout must be equal once every lines[].text is blanked on both sides, and before blanking
    /// every one of today's line texts must be the withheld constant. Only for a run where every
    /// page takes the withheld path (each page has 2 or more lines and the rule eats a newline),
    /// so a revert on one input kind (image or PDF) alone fails.
    func assertSameExceptWithheldLines(_ args: [String], env: [String: String] = [:],
                                       file: StaticString = #filePath, line: UInt = #line) async throws {
        let before = try await capture("\(file):\(line) frozen CLI \(args)", env: env, stdin: "") { LegacyCLI.run(arguments: args, io: $0) }
        let after = try await capture("\(file):\(line) current CLI \(args)", env: env, stdin: "") { await CLI.run(arguments: args, io: $0) }
        XCTAssertEqual(after.code, before.code, "exit code for \(args)", file: file, line: line)
        XCTAssertEqual(after.err, before.err, "stderr for \(args)", file: file, line: line)
        XCTAssertEqual(after.ledger, before.ledger, "ledger for \(args)", file: file, line: line)
        let (flagOld, flagNew) = try Self.withoutRedactedFlag(args, before.out, after.out, file: file, line: line)
        let (oldOut, newOut) = try withoutFalseThin(flagOld, flagNew, file: file, line: line)
        let (oldTexts, oldBlank) = try blankLineTexts(oldOut, file: file, line: line)
        let (newTexts, newBlank) = try blankLineTexts(newOut, file: file, line: line)
        XCTAssertEqual(newTexts.count, oldTexts.count, "line objects for \(args)", file: file, line: line)
        XCTAssertFalse(newTexts.isEmpty, "no line objects for \(args)", file: file, line: line)
        for (i, new) in newTexts.enumerated() where new != Pipeline.withheldLineText {
            XCTFail("line \(i) for \(args) is not withheld: \(new)", file: file, line: line)
        }
        XCTAssertEqual(newBlank, oldBlank, "stdout with lines[].text blanked for \(args)", file: file, line: line)
    }

    /// Swift. CHE-487 added a top-level `redacted` to every --json read payload; the frozen CLI
    /// predates it. When today's stdout carries it, require it to be false exactly when `args`
    /// has --raw before any "--", drop it, and re-serialize both sides the way withoutFalseThin
    /// does, so the rest still compares byte for byte. A read envelope (one with `results`) that
    /// lacks the flag, or carries a non-Boolean one, fails (CHE-879), so dropping or retyping it
    /// cannot pass parity. Static so ParityRedactedFlagTests can check it without Vision.
    static func withoutRedactedFlag(_ args: [String], _ before: String, _ after: String,
                                    file: StaticString, line: UInt) throws -> (String, String) {
        guard var root = try? JSONSerialization.jsonObject(with: Data(after.utf8)) as? [String: Any] else { return (before, after) }
        guard let flag = root["redacted"] else {
            // A read envelope is CLI.payload's: `results` and no `command` (`redact --json` has both
            // and never carries the flag).
            if root["results"] != nil, root["command"] == nil { XCTFail("no redacted flag for \(args)", file: file, line: line) }
            return (before, after)
        }
        // JSONSerialization bridges 0, 1 and 1.0 to NSNumber, which `is Bool` and `as? Bool`
        // accept: only a CFBoolean is a JSON true or false.
        let flags = args.firstIndex(of: "--").map { Array(args[..<$0]) } ?? args
        if CFGetTypeID(flag as CFTypeRef) != CFBooleanGetTypeID() {
            XCTFail("redacted is not a Boolean for \(args): \(flag)", file: file, line: line)
        } else {
            XCTAssertEqual(flag as? Bool, !flags.contains("--raw"), "redacted for \(args)", file: file, line: line)
        }
        root["redacted"] = nil
        func serialize(_ object: Any) throws -> String {
            let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
            return String(decoding: data, as: UTF8.self)
        }
        // Output.json ends stdout with "\n" and serialize does not: carry each side's text after
        // its closing brace over verbatim, so a dropped or doubled newline still fails the byte
        // comparison for payloads without `thin`. Image payloads go on to withoutFalseThin, which
        // re-serializes them without it, as on main.
        func tail(_ s: String) -> String { s.lastIndex(of: "}").map { String(s[s.index(after: $0)...]) } ?? "" }
        let old = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(before.utf8)), file: file, line: line)
        return (try serialize(old) + tail(before), try serialize(root) + tail(after))
    }

    /// Swift. CHE-227 added `thin` to each --json image result; the frozen CLI predates it. When
    /// today's stdout carries the key, drop every `thin: false` from it and re-serialize both
    /// sides with Output.swift's options, so the rest still compares byte for byte. A `thin: true`
    /// stays and fails the comparison: a parity fixture must read in full.
    func withoutFalseThin(_ before: String, _ after: String, file: StaticString, line: UInt) throws -> (String, String) {
        guard after.contains("\"thin\""),
              var root = try? JSONSerialization.jsonObject(with: Data(after.utf8)) as? [String: Any],
              var results = root["results"] as? [[String: Any]] else { return (before, after) }
        for r in results.indices where results[r]["thin"] as? Bool == false { results[r]["thin"] = nil }
        root["results"] = results
        func serialize(_ object: Any) throws -> String {
            let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
            return String(decoding: data, as: UTF8.self)
        }
        let old = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(before.utf8)), file: file, line: line)
        return (try serialize(old), try serialize(root))
    }

    /// Every line text of a --json stdout, in order (`results[].lines[]` for images,
    /// `results[].pages[].lines[]` for PDFs), and the stdout re-serialized with those texts set
    /// to "" (same options as Output.swift).
    func blankLineTexts(_ stdout: String, file: StaticString, line: UInt) throws -> (texts: [String], blanked: String) {
        var root = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(stdout.utf8)) as? [String: Any], file: file, line: line)
        var results = try XCTUnwrap(root["results"] as? [[String: Any]], file: file, line: line)
        var texts: [String] = []
        func blank(_ lines: Any?) throws -> [[String: Any]]? {
            guard let lines else { return nil }
            let array = try XCTUnwrap(lines as? [[String: Any]], file: file, line: line)
            return try array.map { l in
                var l = l
                texts.append(try XCTUnwrap(l["text"] as? String, file: file, line: line))
                l["text"] = ""
                return l
            }
        }
        for r in results.indices {
            if let lines = try blank(results[r]["lines"]) { results[r]["lines"] = lines }
            if let pages = results[r]["pages"] {
                var pages = try XCTUnwrap(pages as? [[String: Any]], file: file, line: line)
                for p in pages.indices { if let lines = try blank(pages[p]["lines"]) { pages[p]["lines"] = lines } }
                results[r]["pages"] = pages
            }
        }
        root["results"] = results
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        return (texts, String(decoding: data, as: UTF8.self))
    }

    // MARK: - cases

    /// CHE-135: a run that outlives its deadline is reported with the label naming it, and a run
    /// that ends in time is not.
    func testCaptureReportsARunThatOutlivesItsDeadline() async throws {
        final class Seen {
            let lock = NSLock(); var labels: [String] = []
            var count: Int { lock.lock(); defer { lock.unlock() }; return labels.count }
        }
        let seen = Seen()
        let record: (String) -> Void = { l in seen.lock.lock(); seen.labels.append(l); seen.lock.unlock() }
        // The stalled body ends only once the hang has been reported (or after 10 s), so a busy
        // global queue cannot let capture cancel the watchdog before it fires.
        _ = try await capture("stalled run", env: [:], stdin: "", deadline: 0.05, onHang: record) { _ in
            for _ in 0..<1000 where seen.count == 0 {
                try? await Task.sleep(nanoseconds: 10_000_000)
            }
            return 0
        }
        _ = try await capture("quick run", env: [:], stdin: "", deadline: 5, onHang: record) { _ in 0 }
        seen.lock.lock(); defer { seen.lock.unlock() }
        XCTAssertEqual(seen.labels, ["stalled run"])
    }

    func testImageRunsAreByteIdentical() async throws {
        let shot = try screenshot()
        let plain = try await assertSame([shot])
        // Guard against a vacuous pass: the fixture must really be read and redacted.
        XCTAssertTrue(plain.out.contains("[EMAIL]"), plain.out)
        XCTAssertFalse(plain.out.contains(Self.fakeMail), plain.out)
        try await assertSame(["--json", shot])
        try await assertSame(["--stats", shot])
        try await assertSame(["--json", "--stats", "--no-ledger", shot])
        try await assertSame(["--min-conf", "0.9", "--json", shot])
    }

    func testMinConfFloorReachesTheReadAndIsByteIdentical() async throws {
        // Vision scores the symbols line 0.5 (see PipelineTests.lowRow), so --min-conf 0.6 must
        // drop it in today's CLI exactly as in the frozen one, and --min-conf 0 must keep it.
        let path = try write(try textImage(["normal reference line here", "% $ # @ ! & * ( ) _ + ="]), "low.png", .png)
        let kept = try await assertSame(["--min-conf", "0", path])
        XCTAssertTrue(kept.out.contains("#"), "fixture: the symbols line should be read with no floor: \(kept.out)")
        let dropped = try await assertSame(["--min-conf", "0.6", "--json", path])
        XCTAssertFalse(dropped.out.contains("#"), "under-floor line kept: \(dropped.out)")
        XCTAssertTrue(dropped.out.contains("normal reference line here"), dropped.out)
    }

    func testRawRunsAreByteIdenticalAndMarkedRaw() async throws {
        let shot = try screenshot()
        let raw = try await assertSame(["--raw", "--json", "--stats", shot])
        XCTAssertTrue(raw.ledger.first?.contains(#""raw":true"#) ?? false, raw.ledger.description)
    }

    func testRotatedPhotoIsByteIdentical() async throws {
        let photo = try rotatedPhoto()
        let r = try await assertSame(["--json", photo])
        XCTAssertTrue(r.out.contains("[EMAIL]"), "the upright text was not read: \(r.out)")
    }

    func testPDFRunsAreByteIdentical() async throws {
        let pdf = try textPDF()
        let r = try await assertSame(["--json", pdf])
        XCTAssertTrue(r.out.contains("[BANK_ACCT]"), r.out)
        try await assertSame([pdf])
        try await assertSame(["--stats", "--pages", "2", pdf])
        try await assertSame(["--json", "--force-ocr", pdf])
        try await assertSame(["--json", "--pages", "3", pdf])
    }

    func testMixedRunWithFailuresIsByteIdentical() async throws {
        let junk = try file("junk.png", "not an image")
        let missing = tmp.appendingPathComponent("missing.png").path
        let args = [try screenshot(), try blankPNG(), try textPDF(), missing, junk]
        let r = try await assertSame(["--json", "--stats"] + args)
        XCTAssertEqual(r.code, 1)
        XCTAssertEqual(r.ledger.count, 2, "one pdf line and one image line")
        try await assertSame(args)
        try await assertSame(["--pages", "1"] + args)   // usage error: --pages with an image
    }

    func testNewestIsByteIdentical() async throws {
        _ = try screenshot(); _ = try blankPNG()
        try await assertSame(["--newest", tmp.path, "2", "--json"])
        try await assertSame(["--newest", tmp.appendingPathComponent("nope").path, "--json"])
        let empty = tmp.appendingPathComponent("empty")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        try await assertSame(["--newest", empty.path, "--json"])
    }

    func testRulesFilesAreByteIdentical() async throws {
        let shot = try screenshot(), pdf = try textPDF()
        // A rule that eats every newline, so the page no longer splits into its lines. Today's CLI
        // withholds lines[].text there (CHE-132); the frozen CLI still redacts each line alone.
        let newline = try file("newline.json", #"[{"name":"nl","pattern":"\\n"}]"#)
        try await assertSameExceptWithheldLines(["--json", "--rules", newline, shot, pdf])
        let ticket = try file("ticket.json", #"[{"name":"host","pattern":"staging host"}]"#)
        try await assertSame(["--json", shot], env: ["CHEAPSHOT_RULES": ticket])
        try await assertSame(["--rules", tmp.appendingPathComponent("missing.json").path, shot])
        // A broken default rules.json next to the ledger warns and keeps the built-in rules.
        try "not json".write(to: home.appendingPathComponent("rules.json"), atomically: true, encoding: .utf8)
        let broken = try await assertSame(["--json", shot])
        XCTAssertTrue(broken.err.contains("warning: ignoring"), broken.err)
    }

    func testARuleThatSpansTwoLinesIsByteIdentical() async throws {
        // A rule that needs the line above to fire. Redacting the lines joined catches it;
        // redacting each line alone would leave the token in the clear in the per-line JSON.
        let rows = ["Authorization: Bearer", "tok" + "en0123456789abcdef"]
        let rules = try file("bearer.json", #"[{"name":"bearer","pattern":"(?<=Authorization: Bearer\\n)\\S+"}]"#)
        let url = tmp.appendingPathComponent("auth.pdf")
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        for (i, s) in rows.enumerated() {
            let attr = NSAttributedString(string: s, attributes: [kCTFontAttributeName as NSAttributedString.Key:
                                                                     CTFontCreateWithName("Helvetica" as CFString, 12, nil)])
            ctx.textPosition = CGPoint(x: 72, y: 700 - CGFloat(i) * 20)
            CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
        }
        ctx.endPDFPage()
        ctx.closePDF()
        let shot = try write(try textImage(rows), "auth.png", .png)
        let r = try await assertSame(["--json", "--rules", rules, url.path, shot])
        XCTAssertFalse(r.out.contains(rows[1]), "the token must be redacted in the text and in every line: \(r.out)")
        XCTAssertTrue(r.out.contains("[BEARER]"), r.out)
    }

    /// CS-13: the dispatcher picks the reader by name, but a name it does not know (none, or an
    /// extension the system has no type for) still goes to the image decoder, which reads the
    /// bytes, as the frozen CLI does. An image saved without an extension must still be read,
    /// and a junk file with an unknown name must fail exactly as it did.
    func testUnknownNamesStillReadImagesByTheirBytes() async throws {
        let bare = try write(try textImage(Self.lines), "capture", .png)
        let odd = try write(try textImage(Self.lines), "capture.jfif", .jpeg)
        let r = try await assertSame(["--json", bare, odd])
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertTrue(r.out.contains("[EMAIL]"), r.out)
        try await assertSame([bare])
        let junk = try file("blob.bin", "acct 12345678\n")
        let noext = try file("notes", "acct 12345678\n")
        let failed = try await assertSame(["--json", "--stats", junk, noext])
        XCTAssertEqual(failed.code, 1)
        XCTAssertFalse(failed.out.contains("12345678"), "an unknown type is never read as text: \(failed.out)")
        try await assertSame([junk])
        // An image under a text name still reads by its bytes, as it always has here.
        let misnamed = try write(try textImage(Self.lines), "shot.txt", .png)
        let m = try await assertSame(["--json", misnamed])
        XCTAssertEqual(m.code, 0, m.err)
        XCTAssertTrue(m.out.contains("[EMAIL]"), m.out)
    }

    func testTextRunsAreByteIdentical() async throws {
        let input = Self.lines.joined(separator: "\n") + "\n"
        try await assertSame(["--text", "-"], stdin: input)
        try await assertSame(["--text", "-", "--json", "--stats"], stdin: input)
        try await assertSame(["--text", "-", "--raw"], stdin: input)
        try await assertSame(["--text", try file("in.txt", input + "\n"), "--json"])
        try await assertSame(["--text", tmp.appendingPathComponent("missing.txt").path, "--json"])
    }
}
