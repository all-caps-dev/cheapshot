// Swift. #pixels PR 2: `cheapshot prompt-pixels`, `cheapshot mask --redeem`, and the ticket a
// person's own `cheapshot mask` writes in a terminal. Every test works in its own temp folder
// ($CHEAPSHOT_HOME and $TMPDIR both point there) with synthetic files it writes itself. The masker
// and the warm-up are stubbed, so nothing here needs Vision; one test runs the real masking path
// with `CLI.maskForFile` swapped, to prove prompt-pixels reaches the code `mask` uses.
import XCTest
import CoreGraphics
import ImageIO
import CryptoKit
@testable import CheapshotCLI
@testable import CheapshotCore

final class PromptPixelsTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("prompt-pixels-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    // MARK: helpers

    struct Run { var code: Int32; var out: String; var err: String }

    func io(stdin: String = "", env extra: [String: String] = [:], interactive: Bool = false,
            box: OutputBox) -> CLIIO {
        var env = ["CHEAPSHOT_HOME": tmp.path, "TMPDIR": tmp.path]
        env.merge(extra) { $1 }
        return CLIIO(out: { box.out += $0 }, err: { box.err += $0 }, readStdin: { stdin },
                     environment: env, home: tmp.path, isInteractive: interactive)
    }

    final class OutputBox { var out = "", err = "" }

    /// The whole CLI, as the hooks will call it.
    func cli(_ args: [String], stdin: String = "", env: [String: String] = [:], interactive: Bool = false) async -> Run {
        let box = OutputBox()
        let code = await CLI.run(arguments: args, io: io(stdin: stdin, env: env, interactive: interactive, box: box))
        return Run(code: code, out: box.out, err: box.err)
    }

    /// prompt-pixels with a stub warm-up and masker, and a budget a test can shrink.
    func promptPixels(_ prompt: String, tool: String = "Read", session: String? = nil, env: [String: String] = [:],
                      budget: TimeInterval = 40, warm: @escaping () throws -> Void = {},
                      mask: @escaping (String) -> Result<Data, CLI.MaskFailure> = { _ in .success(Data("masked-png".utf8)) }) -> Run {
        let box = OutputBox()
        var deps = PromptPixels.Dependencies()
        deps.warm = warm
        deps.mask = mask
        deps.budget = budget
        let code = PromptPixels.run(cwd: tmp.path, tool: tool, session: session,
                                    io: io(stdin: prompt, env: env, box: box), deps: deps)
        return Run(code: code, out: box.out, err: box.err)
    }

    /// A file whose bytes only matter for the ticket's hash: prompt-pixels checks existence only.
    @discardableResult
    func file(_ name: String, _ body: String = "original pixels") throws -> String {
        let url = tmp.appendingPathComponent(name)
        try Data(body.utf8).write(to: url)
        return url.path
    }

    /// A real, decodable PNG (white), for the tests that go through the real decode.
    func realPNG(_ name: String) throws -> String {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
        let url = tmp.appendingPathComponent(name)
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, try XCTUnwrap(ctx.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return url.path
    }

    /// The path as prompt-pixels prints it (absolute, standardized the way the finder does it).
    func shown(_ path: String) -> String { PixelsPaths.absolute(path, cwd: tmp.path, home: tmp.path) }

    func json(_ s: String) throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any], s)
    }

    func images(_ object: [String: Any]) throws -> [[String: Any]] {
        try XCTUnwrap(object["images"] as? [[String: Any]])
    }

    var ticketsFolder: URL { tmp.appendingPathComponent("tickets") }
    var allowURL: URL { tmp.appendingPathComponent("grants/allow") }
    var ledgerURL: URL { tmp.appendingPathComponent("ledger.jsonl") }

    func tickets() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: ticketsFolder.path)) ?? []).filter { $0.hasSuffix(".ticket") }
    }

    func maskedCopies() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: tmp.appendingPathComponent("cheapshot-masked").path)) ?? []
    }

    func ledgerLines() throws -> [[String: Any]] {
        guard let body = try? String(contentsOf: ledgerURL, encoding: .utf8) else { return [] }
        return try body.split(separator: "\n").map { try json(String($0)) }
    }

    /// Invariant 1 (plan section 10): prompt-pixels and the redeem never write the allow file.
    func assertNoAllowFile(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(FileManager.default.fileExists(atPath: allowURL.path), "the allow file must not be written", file: file, line: line)
    }

    // MARK: - prompt-pixels: when nothing happens

    func testNoKeywordWritesNothing() async throws {
        let shot = try file("shot.png")
        let r = await cli(["prompt-pixels", "--cwd", tmp.path], stdin: "look at \(shot) please")
        XCTAssertEqual(r.code, 0, r.err)
        let o = try json(r.out)
        XCTAssertEqual(o["mode"] as? String, "none")
        XCTAssertNil(o["skip"])
        XCTAssertEqual(try images(o).count, 0)
        XCTAssertEqual(o["context"] as? String, "")
        XCTAssertEqual(o["notice"] as? String, "")
        XCTAssertFalse(FileManager.default.fileExists(atPath: ticketsFolder.path), "no ticket folder, no ticket")
        XCTAssertEqual(maskedCopies(), [])
        assertNoAllowFile()
    }

    func testOffSwitchWritesNothing() async throws {
        let shot = try file("shot.png")
        let r = await cli(["prompt-pixels", "--cwd", tmp.path], stdin: "#pixels \(shot)", env: ["CHEAPSHOT_NO_PIXELS": "1"])
        XCTAssertEqual(r.code, 0, r.err)
        let o = try json(r.out)
        XCTAssertEqual(o["mode"] as? String, "none")
        XCTAssertEqual(o["skip"] as? String, "off")
        XCTAssertEqual(try images(o).count, 0)
        XCTAssertEqual(tickets(), [])
        XCTAssertEqual(maskedCopies(), [])
        assertNoAllowFile()
    }

    /// Only the exact value "1" is off; anything else leaves #pixels on.
    func testOffSwitchIsExactlyOne() throws {
        let shot = try file("shot.png")
        let r = promptPixels("#pixels \(shot)", env: ["CHEAPSHOT_NO_PIXELS": "true"])
        XCTAssertEqual(try json(r.out)["mode"] as? String, "masked")
        XCTAssertEqual(tickets().count, 1)
    }

    func testSkipPrefixesWriteNothing() throws {
        let shot = try file("shot.png")
        for prompt in ["cheapshot #pixels \(shot)", "lastshot #pixels \(shot)"] {
            var masks = 0
            let r = promptPixels(prompt, mask: { _ in masks += 1; return .success(Data()) })
            XCTAssertEqual(r.code, 0)
            let o = try json(r.out)
            XCTAssertEqual(o["mode"] as? String, "none", prompt)
            XCTAssertEqual(o["skip"] as? String, "command_prompt", prompt)
            XCTAssertEqual(masks, 0)
        }
        XCTAssertEqual(tickets(), [])
        assertNoAllowFile()
    }

    /// A prompt over the 1 MiB read cap counts as one with no keyword.
    func testOverLongPromptIsNone() throws {
        let shot = try file("shot.png")
        let prompt = "#pixels \(shot) " + String(repeating: "a", count: PromptPixels.maxPromptBytes)
        let r = promptPixels(prompt)
        XCTAssertEqual(try json(r.out)["mode"] as? String, "none")
        XCTAssertEqual(tickets(), [])
    }

    /// The capped reader is used when the IO has one, and asked for one byte past the cap.
    func testCappedStdinReaderIsUsed() throws {
        let shot = try file("shot.png")
        var asked = 0
        let box = OutputBox()
        var io = self.io(stdin: "", box: box)
        io.readStdinPrefix = { limit in asked = limit; return Data("#pixels \(shot)".utf8) }
        XCTAssertEqual(PromptPixels.readPrompt(io), "#pixels \(shot)")
        XCTAssertEqual(asked, PromptPixels.maxPromptBytes + 1)
        io.readStdinPrefix = { limit in Data(repeating: 0x61, count: limit) }
        XCTAssertEqual(PromptPixels.readPrompt(io), "")
    }

    // MARK: - prompt-pixels: masked copies and tickets

    func testMaskedImagesGetOneTicketEachAndTheRedeemOpensThem() async throws {
        let a = try file("a.png", "pixels a"), b = try file("b.png", "pixels b")
        var order: [String] = []
        let r = promptPixels("#pixels compare \(a) with \(b)", tool: "view_image", session: "S1",
                             mask: { order.append($0); return .success(Data("copy of \($0)".utf8)) })
        XCTAssertEqual(r.code, 0, r.err)
        let o = try json(r.out)
        XCTAssertEqual(o["mode"] as? String, "masked")
        let imgs = try images(o)
        XCTAssertEqual(imgs.map { $0["status"] as? String }, ["masked", "masked"])
        XCTAssertEqual(imgs.map { $0["source"] as? String }, [shown(a), shown(b)])
        XCTAssertEqual(order, [shown(a), shown(b)], "masked in prompt order")
        XCTAssertEqual(tickets().count, 2)
        XCTAssertEqual(maskedCopies().count, 2)
        let copyA = try XCTUnwrap(imgs[0]["masked"] as? String)
        XCTAssertTrue(copyA.hasPrefix(tmp.appendingPathComponent("cheapshot-masked").path), copyA)
        XCTAssertEqual(try String(contentsOfFile: copyA, encoding: .utf8), "copy of \(shown(a))")
        let attrs = try FileManager.default.attributesOfItem(atPath: copyA)
        XCTAssertEqual((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        let context = try XCTUnwrap(o["context"] as? String)
        XCTAssertTrue(context.contains("use the view_image tool on \(copyA)"), context)
        assertNoAllowFile()

        // The ticket carries the session: the redeem opens it by the original's path, once.
        let redeemed = await cli(["mask", "--redeem", a, "--via", "read_hook", "--session", "S1"])
        XCTAssertEqual(redeemed.code, 0, redeemed.err)
        XCTAssertEqual(redeemed.out, copyA + "\n")
        XCTAssertEqual(tickets().count, 1)
        assertNoAllowFile()
    }

    func testRawNoticeCarriesTheAllowLineAndGrantsNothing() throws {
        let shot = try file("it's a shot.png")
        let r = promptPixels("#pixels raw \"\(shot)\"")
        XCTAssertEqual(r.code, 0, r.err)
        let o = try json(r.out)
        XCTAssertEqual(o["mode"] as? String, "raw")
        XCTAssertEqual(try images(o).first?["status"] as? String, "masked")
        XCTAssertEqual(tickets().count, 1, "raw writes the same ticket for the masked copy")
        let notice = try XCTUnwrap(o["notice"] as? String)
        let quoted = "'" + shown(shot).replacingOccurrences(of: "'", with: "'\\''") + "'"
        XCTAssertTrue(notice.contains("run in a terminal: cheapshot allow \(quoted)"), notice)
        let context = try XCTUnwrap(o["context"] as? String)
        XCTAssertTrue(context.contains("ask the person to run cheapshot allow"), context)
        XCTAssertTrue(context.contains("Nothing raw was granted"), context)
        assertNoAllowFile()
    }

    func testFiveImagesGiveFourTicketsAndAnOverCapNote() throws {
        let paths = try (1...5).map { try file("s\($0).png", "pixels \($0)") }
        let r = promptPixels("#pixels " + paths.joined(separator: " "))
        let o = try json(r.out)
        let imgs = try images(o)
        XCTAssertEqual(imgs.map { $0["status"] as? String }, ["masked", "masked", "masked", "masked", "over_cap"])
        XCTAssertTrue(imgs[4]["masked"] is NSNull)
        XCTAssertEqual(tickets().count, 4)
        XCTAssertEqual(maskedCopies().count, 4)
        XCTAssertTrue((o["context"] as? String ?? "").contains("Not masked: \(shown(paths[4])). #pixels masks at most 4 images per prompt."))
        XCTAssertTrue((o["notice"] as? String ?? "").contains("masks at most 4 images per prompt"))
    }

    func testPDFIsLeftAlone() throws {
        let pdf = try file("doc.pdf", "%PDF-1.4")
        var masks = 0
        let r = promptPixels("#pixels \(pdf)", mask: { _ in masks += 1; return .success(Data()) })
        let o = try json(r.out)
        XCTAssertEqual(try images(o).map { $0["status"] as? String }, ["pdf_skipped"])
        XCTAssertEqual(masks, 0)
        XCTAssertEqual(tickets(), [])
        XCTAssertTrue((o["context"] as? String ?? "").contains("PDFs are never masked"))
        XCTAssertTrue((o["notice"] as? String ?? "").contains("PDFs are never masked"))
    }

    func testPastedOnlyPromptSaysTheKeywordDoesNothing() throws {
        var masks = 0
        let r = promptPixels("[Image #1] #pixels what is this", mask: { _ in masks += 1; return .success(Data()) })
        let o = try json(r.out)
        XCTAssertEqual(o["mode"] as? String, "masked")
        XCTAssertEqual(try images(o).count, 0)
        XCTAssertEqual(masks, 0)
        XCTAssertTrue((o["context"] as? String ?? "").contains("already reached you as pixels"))
        XCTAssertTrue((o["notice"] as? String ?? "").contains("already went to the model as pixels"))
        XCTAssertEqual(tickets(), [])
    }

    func testKeywordWithNoPathSaysSo() throws {
        let r = promptPixels("#pixels what is on screen")
        let o = try json(r.out)
        XCTAssertEqual(try images(o).count, 0)
        XCTAssertTrue((o["notice"] as? String ?? "").contains("no image file path found"))
    }

    func testMissingFileIsReportedNotMasked() throws {
        let gone = tmp.appendingPathComponent("gone.png").path
        let r = promptPixels("#pixels \(gone)")
        let o = try json(r.out)
        XCTAssertEqual(try images(o).map { $0["status"] as? String }, ["missing"])
        XCTAssertEqual(tickets(), [])
    }

    func testFailingMaskGetsNoTicket() throws {
        let a = try file("a.png"), b = try file("b.png", "other")
        let r = promptPixels("#pixels \(a) \(b)", mask: { path in
            path.hasSuffix("a.png") ? .failure(CLI.MaskFailure(message: "boom")) : .success(Data("ok".utf8))
        })
        XCTAssertEqual(r.code, 0)
        let imgs = try images(try json(r.out))
        XCTAssertEqual(imgs.map { $0["status"] as? String }, ["failed", "masked"])
        XCTAssertTrue(imgs[0]["masked"] is NSNull)
        XCTAssertEqual(tickets().count, 1, "only the image that masked has a ticket")
        XCTAssertEqual(maskedCopies().count, 1)
        XCTAssertTrue(r.err.contains("boom"), r.err)
    }

    /// CHE-837: a mask refused for a degraded Vision tells the person why and what fixes it (the
    /// hook drops stderr); another failure keeps the plain line.
    func testDegradedVisionFailureNamesItForThePerson() throws {
        let a = try file("a.png"), b = try file("b.png", "other")
        let r = promptPixels("#pixels \(a) \(b)", mask: { path in
            .failure(CLI.MaskFailure(message: "Vision degraded on this Mac: x", visionDegraded: path.hasSuffix("a.png")))
        })
        XCTAssertEqual(r.code, 0)
        let o = try json(r.out)
        XCTAssertEqual(try images(o).map { $0["status"] as? String }, ["failed", "failed"])
        let notice = try XCTUnwrap(o["notice"] as? String)
        XCTAssertTrue(notice.contains("masking \(a) failed: Vision is degraded on this Mac (free disk space or restart, then retry)"), notice)
        XCTAssertTrue(notice.contains("masking \(b) failed; the model gets its text instead."), notice)
        XCTAssertEqual(tickets(), [])
    }

    /// CHE-837: a check page that did not answer in time reads as running out of time.
    func testCheckTimeoutFailureSaysItRanOutOfTime() throws {
        let a = try file("a.png")
        let r = promptPixels("#pixels \(a)", mask: { _ in
            .failure(CLI.MaskFailure(message: "Vision did not answer a built-in check in time (x)", checkTimedOut: true))
        })
        XCTAssertEqual(r.code, 0)
        let o = try json(r.out)
        XCTAssertEqual(try images(o).map { $0["status"] as? String }, ["failed"])
        let notice = try XCTUnwrap(o["notice"] as? String)
        XCTAssertTrue(notice.contains("masking \(a) failed: Vision did not answer its built-in check in time (retry)"), notice)
        XCTAssertFalse(notice.contains("degraded"), notice)
        XCTAssertEqual(tickets(), [])
    }

    /// A mask still running at the deadline is a timeout: no copy and no ticket, even after it
    /// finishes late, and the image after it is not started.
    func testMaskPastTheBudgetGetsNoTicket() throws {
        let a = try file("a.png"), b = try file("b.png", "other")
        let calls = NSLock()
        var started: [String] = []
        let r = promptPixels("#pixels \(a) \(b)", budget: 0.3, mask: { path in
            calls.lock(); started.append(path); calls.unlock()
            Thread.sleep(forTimeInterval: 1.0)
            return .success(Data("late".utf8))
        })
        XCTAssertEqual(r.code, 0)
        let imgs = try images(try json(r.out))
        XCTAssertEqual(imgs.map { $0["status"] as? String }, ["timeout", "timeout"])
        // Let the abandoned worker finish, then check it left nothing behind.
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertEqual(tickets(), [])
        XCTAssertEqual(maskedCopies(), [])
        calls.lock(); XCTAssertEqual(started, [shown(a)], "no mask starts after the budget is gone"); calls.unlock()
        assertNoAllowFile()
    }

    /// A warm-up that outlives the budget means Vision is stuck: nothing is masked.
    func testWarmUpPastTheBudgetTimesEverythingOut() throws {
        let a = try file("a.png")
        var masks = 0
        let r = promptPixels("#pixels \(a)", budget: 0.2, warm: { Thread.sleep(forTimeInterval: 0.8) },
                             mask: { _ in masks += 1; return .success(Data()) })
        XCTAssertEqual(try images(try json(r.out)).map { $0["status"] as? String }, ["timeout"])
        XCTAssertEqual(masks, 0)
        XCTAssertEqual(tickets(), [])
    }

    /// A warm-up that fails does not stop the masks.
    func testFailedWarmUpStillMasks() throws {
        struct WarmFailed: Error {}
        let a = try file("a.png")
        let r = promptPixels("#pixels \(a)", warm: { throw WarmFailed() })
        XCTAssertEqual(try images(try json(r.out)).map { $0["status"] as? String }, ["masked"])
    }

    func testRefusedPathIsNeverPrinted() throws {
        let odd = "/tmp/odd\u{202E}gnp.png"
        let r = promptPixels("#pixels \(odd)")
        XCTAssertEqual(r.code, 0)
        XCTAssertFalse(r.out.contains("odd"), r.out)
        XCTAssertFalse(r.out.contains("\u{202E}"), r.out)
        XCTAssertFalse(r.out.contains("\\u202e"), r.out)
        XCTAssertFalse(r.err.contains("odd"), r.err)
        let imgs = try images(try json(r.out))
        XCTAssertEqual(imgs.map { $0["status"] as? String }, ["refused"])
        XCTAssertTrue(imgs[0]["source"] is NSNull)
        XCTAssertEqual(tickets(), [])
    }

    /// The JSON shape the adapters read: one line, these keys and no others.
    func testJSONShapeIsPinned() throws {
        let a = try file("a.png")
        let r = promptPixels("#pixels \(a)")
        XCTAssertTrue(r.out.hasSuffix("}\n"))
        XCTAssertEqual(r.out.filter { $0 == "\n" }.count, 1, "one line")
        let o = try json(r.out)
        XCTAssertEqual(Set(o.keys), ["mode", "images", "context", "notice"])
        XCTAssertEqual(Set(try images(o)[0].keys), ["source", "masked", "status"])
        XCTAssertFalse(r.out.contains("\\/"), "slashes are not escaped")

        let skipped = promptPixels("#pixels \(a)", env: ["CHEAPSHOT_NO_PIXELS": "1"])
        XCTAssertEqual(Set(try json(skipped.out).keys), ["mode", "skip", "images", "context", "notice"])
    }

    /// Every status the JSON can carry has a fixed name.
    func testStatusNamesArePinned() {
        let names = ["masked", "failed", "timeout", "over_cap", "missing", "refused", "pdf_skipped"]
        XCTAssertEqual(names.compactMap { PromptPixels.Outcome.Status(rawValue: $0)?.rawValue }, names)
    }

    /// prompt-pixels through the real masking path (`CLI.computeMask`, `CLI.maskForFile`), with
    /// the masker swapped so no Vision call runs: the copy is a real PNG of the masked image.
    func testRealMaskingPathWritesAPNGCopyAndATicket() throws {
        let shot = try realPNG("real.png")
        let saved = CLI.maskForFile
        defer { CLI.maskForFile = saved }
        var calls = 0
        CLI.maskForFile = { image, _, _ in
            calls += 1
            return MaskResult(image: image, boxes: [], report: RedactionReport(), rounds: 1)
        }
        let box = OutputBox()
        var deps = PromptPixels.Dependencies()
        deps.warm = {}
        let code = PromptPixels.run(cwd: tmp.path, tool: "Read", session: nil, io: io(stdin: "#pixels \(shot)", box: box), deps: deps)
        XCTAssertEqual(code, 0, box.err)
        XCTAssertEqual(calls, 1)
        let imgs = try images(try json(box.out))
        XCTAssertEqual(imgs.map { $0["status"] as? String }, ["masked"], box.err)
        let copy = try XCTUnwrap(imgs[0]["masked"] as? String)
        XCTAssertNotNil(ImageLoader.decodeFile(path: copy)?.image, "the copy is a decodable PNG")
        XCTAssertEqual(tickets().count, 1)
        assertNoAllowFile()
    }

    /// CHE-802: a real PDF renamed to `shot.png` goes through the real masking path and is refused
    /// by its bytes: `failed`, no masked copy, no ticket, no allow entry, and the masker never runs.
    func testRealMaskingPathFailsARenamedPDFByContent() throws {
        let shot = tmp.appendingPathComponent("shot.png")
        var mediaBox = CGRect(x: 0, y: 0, width: 200, height: 100)
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw XCTSkip("Core Graphics could not make a PDF context")
        }
        ctx.beginPDFPage(nil)
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fill(CGRect(x: 10, y: 10, width: 50, height: 20))
        ctx.endPDFPage()
        ctx.closePDF()
        try (data as Data).write(to: shot)

        let saved = CLI.maskForFile
        defer { CLI.maskForFile = saved }
        var calls = 0
        CLI.maskForFile = { image, _, _ in
            calls += 1
            return MaskResult(image: image, boxes: [], report: RedactionReport(), rounds: 1)
        }
        let box = OutputBox()
        var deps = PromptPixels.Dependencies()
        deps.warm = {}
        let code = PromptPixels.run(cwd: tmp.path, tool: "Read", session: nil, io: io(stdin: "#pixels \(shot.path)", box: box), deps: deps)
        XCTAssertEqual(code, 0, box.err)
        XCTAssertEqual(calls, 0, "the masker never sees a PDF")
        let imgs = try images(try json(box.out))
        XCTAssertEqual(imgs.map { $0["status"] as? String }, ["failed"], box.err)
        XCTAssertTrue(imgs[0]["masked"] is NSNull)
        XCTAssertEqual(tickets(), [])
        XCTAssertEqual(maskedCopies(), [])
        assertNoAllowFile()
    }

    /// Runs prompt-pixels through the real masker (`realMasker`), with `CLI.maskForFile` swapped
    /// so no Vision call runs, and returns the run plus the rule names of each redactor it got.
    func realMaskerRun(_ prompt: String, env: [String: String] = [:]) throws -> (run: Run, ruleNames: [Set<String>]) {
        let saved = CLI.maskForFile
        defer { CLI.maskForFile = saved }
        var seen: [Set<String>] = []
        CLI.maskForFile = { image, redactor, _ in
            seen.append(Set(redactor.rules.map(\.name)))
            return MaskResult(image: image, boxes: [], report: RedactionReport(), rounds: 1)
        }
        let box = OutputBox()
        var deps = PromptPixels.Dependencies()
        deps.warm = {}
        let code = PromptPixels.run(cwd: tmp.path, tool: "Read", session: nil,
                                    io: io(stdin: prompt, env: env, box: box), deps: deps)
        return (Run(code: code, out: box.out, err: box.err), seen)
    }

    /// The masker gets every built-in rule even when the person's rules file switches some off:
    /// the copy is for an agent to look at (CLI.togglePolicy).
    func testRealMaskerIgnoresARulesFileThatSwitchesRulesOff() throws {
        let shot = try realPNG("real.png")
        let baseline = try realMaskerRun("#pixels \(shot)")
        XCTAssertEqual(baseline.ruleNames.count, 1, baseline.run.err)
        let all = try XCTUnwrap(baseline.ruleNames.first)
        XCTAssertTrue(all.contains("IPV4") && all.contains("EMAIL"), "\(all)")

        try Data(#"{"version": 2, "preset": "secrets-only", "disabled": ["IPV4", "EMAIL"]}"#.utf8)
            .write(to: tmp.appendingPathComponent("rules.json"))
        let weakened = try realMaskerRun("#pixels \(shot)")
        XCTAssertEqual(weakened.run.code, 0, weakened.run.err)
        XCTAssertEqual(try images(try json(weakened.run.out)).map { $0["status"] as? String }, ["masked"])
        XCTAssertEqual(weakened.ruleNames, [all], "the rules file switched nothing off for the masker")
    }

    /// CHE-821: a default rules file with a misspelt `rules` key masks with the built-in rules
    /// only. That is said in the person's notice (the key escaped to ASCII, so it stays one line),
    /// carried in the ticket, and put on the `masked` ledger line the redeem writes as
    /// `rules_ignored_keys`. The model's context says nothing about the rules file.
    func testMisspeltRulesKeyIsMarkedInTheNoticeTicketAndMaskedLine() async throws {
        let shot = try realPNG("real.png")
        try Data(#"{"version": 2, "Rules": [{"name": "acme", "pattern": "acme-[0-9]{6}"}], "x\u2028y": 1}"#.utf8)
            .write(to: tmp.appendingPathComponent("rules.json"))
        let r = try realMaskerRun("#pixels \(shot)")
        XCTAssertEqual(r.run.code, 0, r.run.err)
        let object = try json(r.run.out)
        XCTAssertEqual(try images(object).map { $0["status"] as? String }, ["masked"], r.run.err)
        let notice = try XCTUnwrap(object["notice"] as? String)
        XCTAssertTrue(notice.contains(#"cheapshot #pixels: custom rules may be missing: rules file keys "Rules", "x\u{2028}y" were ignored"#), notice)
        XCTAssertFalse(notice.contains("\u{2028}"), "the key is escaped, so the notice keeps its lines")
        let context = try XCTUnwrap(object["context"] as? String)
        XCTAssertFalse(context.contains("rules"), "the model is not told about the rules file: \(context)")

        let redeemed = await cli(["mask", "--redeem", shot, "--via", "read_hook"])
        XCTAssertEqual(redeemed.code, 0, redeemed.err)
        let lines = try ledgerLines()
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines[0]["passthrough_reason"] as? String, "masked")
        XCTAssertEqual(lines[0]["rules_ignored_keys"] as? Int, 2)
    }

    /// A clean rules file adds nothing: no notice line and no `rules_ignored_keys` on the line.
    func testCleanRulesFileLeavesNoMark() async throws {
        let shot = try realPNG("real.png")
        try Data(#"{"version": 2, "rules": [{"name": "acme", "pattern": "acme-[0-9]{6}"}]}"#.utf8)
            .write(to: tmp.appendingPathComponent("rules.json"))
        let r = try realMaskerRun("#pixels \(shot)")
        XCTAssertEqual(r.run.code, 0, r.run.err)
        let notice = try XCTUnwrap(try json(r.run.out)["notice"] as? String)
        XCTAssertFalse(notice.contains("custom rules may be missing"), notice)
        _ = await cli(["mask", "--redeem", shot])
        let lines = try ledgerLines()
        XCTAssertEqual(lines.count, 1)
        XCTAssertNil(lines[0]["rules_ignored_keys"])
    }

    /// A rules file that cannot be loaded fails every image, and the run still prints its JSON
    /// and exits 0 (a hook must never be blocked by it).
    func testBrokenRulesFileFailsEveryImageWithExitZero() throws {
        let a = try realPNG("a.png"), b = try realPNG("b.png")
        let broken = tmp.appendingPathComponent("broken.json")
        try Data(#"{"version": 3"#.utf8).write(to: broken)
        let r = try realMaskerRun("#pixels \(a) \(b)", env: ["CHEAPSHOT_RULES": broken.path])
        XCTAssertEqual(r.run.code, 0, r.run.err)
        XCTAssertEqual(try images(try json(r.run.out)).map { $0["status"] as? String }, ["failed", "failed"])
        XCTAssertEqual(r.ruleNames, [], "nothing was masked")
        XCTAssertEqual(tickets(), [])
        XCTAssertEqual(maskedCopies(), [])
    }

    /// A tickets folder with the wrong mode is refused: the image fails and its masked copy is
    /// removed, since no ticket could ever open it.
    func testWrongModeTicketsFolderFailsTheImageAndLeavesNoCopy() throws {
        let a = try file("a.png")
        try FileManager.default.createDirectory(at: ticketsFolder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o755])
        let r = promptPixels("#pixels \(a)")
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertEqual(try images(try json(r.out)).map { $0["status"] as? String }, ["failed"])
        XCTAssertTrue(r.err.contains("not 700"), r.err)
        XCTAssertEqual(maskedCopies(), [])
        XCTAssertEqual(tickets(), [])
    }

    /// Past the deadline, runBefore starts no work at all.
    func testRunBeforeAnExpiredDeadlineNeverStartsTheWork() {
        let lock = NSLock()
        var ran = false
        let result: Int? = PromptPixels.runBefore(Date(timeIntervalSinceNow: -1)) {
            lock.lock(); ran = true; lock.unlock()
            return 1
        }
        XCTAssertNil(result)
        Thread.sleep(forTimeInterval: 0.2)
        lock.lock(); XCTAssertFalse(ran, "the work must not start after the deadline"); lock.unlock()
    }

    /// A zero budget: neither the warm-up nor the masker is started.
    func testZeroBudgetStartsNothing() throws {
        let a = try file("a.png")
        let lock = NSLock()
        var warmed = 0, masks = 0
        let r = promptPixels("#pixels \(a)", budget: 0, warm: { lock.lock(); warmed += 1; lock.unlock() },
                             mask: { _ in lock.lock(); masks += 1; lock.unlock(); return .success(Data()) })
        XCTAssertEqual(try images(try json(r.out)).map { $0["status"] as? String }, ["timeout"])
        Thread.sleep(forTimeInterval: 0.2)
        lock.lock(); XCTAssertEqual(warmed, 0); XCTAssertEqual(masks, 0); lock.unlock()
    }

    // MARK: - prompt-pixels: --cwd

    /// Runs `body` with the process's cwd set to `dir`, then puts it back.
    func inDirectory<T>(_ dir: URL, _ body: () throws -> T) rethrows -> T {
        let fm = FileManager.default
        let saved = fm.currentDirectoryPath
        XCTAssertTrue(fm.changeCurrentDirectoryPath(dir.path))
        defer { fm.changeCurrentDirectoryPath(saved) }
        return try body()
    }

    func testEmptyCwdIsUnsetAndUsesTheProcessCwd() throws {
        XCTAssertEqual(try Options.parse(["prompt-pixels", "--cwd", ""]).command, .promptPixels(cwd: nil, tool: "Read"))
        try file("shot.png")
        let box = OutputBox()
        var deps = PromptPixels.Dependencies()
        deps.warm = {}
        deps.mask = { _ in .success(Data("masked".utf8)) }
        let code = inDirectory(tmp) {
            PromptPixels.run(cwd: "", tool: "Read", session: nil, io: io(stdin: "#pixels shot.png", box: box), deps: deps)
        }
        XCTAssertEqual(code, 0, box.err)
        let imgs = try images(try json(box.out))
        XCTAssertEqual(imgs.map { $0["status"] as? String }, ["masked"], box.out)
        XCTAssertTrue((imgs[0]["source"] as? String ?? "").hasSuffix(tmp.lastPathComponent + "/shot.png"), box.out)
    }

    func testRelativeCwdResolvesAgainstTheProcessCwd() throws {
        let sub = tmp.appendingPathComponent("sub")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: false)
        try Data("pixels".utf8).write(to: sub.appendingPathComponent("shot.png"))
        let box = OutputBox()
        var deps = PromptPixels.Dependencies()
        deps.warm = {}
        deps.mask = { _ in .success(Data("masked".utf8)) }
        let (code, here) = inDirectory(tmp) {
            (PromptPixels.run(cwd: "sub", tool: "Read", session: nil, io: io(stdin: "#pixels shot.png", box: box), deps: deps),
             FileManager.default.currentDirectoryPath)
        }
        XCTAssertEqual(code, 0, box.err)
        let imgs = try images(try json(box.out))
        XCTAssertEqual(imgs.map { $0["status"] as? String }, ["masked"], box.out)
        XCTAssertEqual(imgs[0]["source"] as? String, PixelsPaths.standardize(here + "/sub/shot.png"))
        XCTAssertEqual(inDirectory(tmp) { PromptPixels.resolveCwd("sub") }, PixelsPaths.standardize(here + "/sub"))
        XCTAssertEqual(inDirectory(tmp) { PromptPixels.resolveCwd(nil) }, here)
    }

    // MARK: - prompt-pixels: usage

    func testUsageErrors() async throws {
        for args in [["prompt-pixels", "--tool", "bad tool"], ["prompt-pixels", "--tool", "Read;rm"],
                     ["prompt-pixels", "--tool", String(repeating: "a", count: 33)], ["prompt-pixels", "--tool"],
                     ["prompt-pixels", "--cwd"], ["prompt-pixels", "--bogus"], ["prompt-pixels", "shot.png"],
                     ["prompt-pixels", "--session", ""]] {
            let r = await cli(args, stdin: "#pixels x.png")
            XCTAssertEqual(r.code, 2, "\(args): \(r.out)")
            XCTAssertEqual(r.out, "", "\(args)")
        }
        let ok = await cli(["prompt-pixels", "--tool", "view_image", "--session", "S1", "--cwd", tmp.path], stdin: "hi")
        XCTAssertEqual(ok.code, 0, ok.err)
        XCTAssertEqual(try Options.parse(["prompt-pixels"]).command, .promptPixels(cwd: nil, tool: "Read"))
        XCTAssertNil(try Options.parse(["prompt-pixels"]).session)
        XCTAssertEqual(try Options.parse(["prompt-pixels", "--session", "S1"]).session, "S1")
    }

    // MARK: - mask --redeem

    func writeTicket(_ original: String, session: String? = nil) throws -> String {
        let copy = try file("copy-\(UUID().uuidString).png", "masked pixels")
        try PixelsTicketStore(folder: ticketsFolder).write(original: original, copy: copy, session: session)
        return shown(copy)
    }

    func testRedeemPrintsTheCopyAndWritesOneMaskedLine() async throws {
        let shot = try file("shot.png")
        let copy = try writeTicket(shot, session: "S1")
        let r = await cli(["mask", "--redeem", shot, "--via", "read_hook", "--session", "S1"])
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertEqual(r.out, copy + "\n")
        XCTAssertEqual(r.err, "")
        let lines = try ledgerLines()
        XCTAssertEqual(lines.count, 1)

        // The same line `--note-passthrough masked --via read_hook --session S1` writes, ts aside.
        let note = await cli(["--note-passthrough", "masked", "--via", "read_hook", "--session", "S1"])
        XCTAssertEqual(note.code, 0)
        var both = try ledgerLines()
        XCTAssertEqual(both.count, 2)
        both = both.map { var l = $0; l["ts"] = nil; return l }
        XCTAssertEqual(both[0] as NSDictionary, both[1] as NSDictionary)
        XCTAssertEqual(both[0]["passthrough_reason"] as? String, "masked")
        XCTAssertEqual(both[0]["via"] as? String, "read_hook")
        XCTAssertEqual(both[0]["session"] as? String, "S1")
        assertNoAllowFile()
    }

    /// CHE-916: with --sha256 the redeem prints the ticket's hash of the copy as a second line,
    /// which the Read hook compares with its own private copy.
    func testRedeemWithSHA256PrintsTheTicketsHash() async throws {
        let shot = try file("shot.png")
        let copy = try writeTicket(shot, session: "S1")
        let want = SHA256.hash(data: Data("masked pixels".utf8)).map { String(format: "%02x", $0) }.joined()
        let r = await cli(["mask", "--redeem", shot, "--via", "read_hook", "--session", "S1", "--sha256", "--sealed"])
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertEqual(r.out, copy + "\n" + want + "\n")
    }

    func testSecondRedeemIsRefusedWithNoSecondLine() async throws {
        let shot = try file("shot.png")
        _ = try writeTicket(shot)
        let first = await cli(["mask", "--redeem", shot, "--via", "mcp"])
        XCTAssertEqual(first.code, 0, first.err)
        let second = await cli(["mask", "--redeem", shot, "--via", "mcp"])
        XCTAssertEqual(second.code, 1)
        XCTAssertEqual(second.out, "")
        XCTAssertEqual(second.err, "cheapshot: mask --redeem: refused: no ticket for this image\n")
        XCTAssertEqual(try ledgerLines().count, 1)
    }

    func testRedeemWithNoTicketFails() async throws {
        let shot = try file("shot.png")
        let r = await cli(["mask", "--redeem", shot])
        XCTAssertEqual(r.code, 1)
        XCTAssertEqual(r.out, "")
        XCTAssertEqual(r.err.filter { $0 == "\n" }.count, 1, "one stderr line")
        XCTAssertEqual(try ledgerLines().count, 0)
    }

    func testRedeemFromTheWrongSessionLeavesTheTicket() async throws {
        let shot = try file("shot.png")
        let copy = try writeTicket(shot, session: "mine")
        let wrong = await cli(["mask", "--redeem", shot, "--session", "theirs"])
        XCTAssertEqual(wrong.code, 1)
        XCTAssertTrue(wrong.err.contains("another session"), wrong.err)
        XCTAssertEqual(try ledgerLines().count, 0)
        let right = await cli(["mask", "--redeem", shot, "--session", "mine"])
        XCTAssertEqual(right.out, copy + "\n")
    }

    func testRedeemWithTheOffSwitchRefusesAndLeavesTheTicket() async throws {
        let shot = try file("shot.png")
        let copy = try writeTicket(shot)
        let off = await cli(["mask", "--redeem", shot], env: ["CHEAPSHOT_NO_PIXELS": "1"])
        XCTAssertEqual(off.code, 1)
        XCTAssertEqual(off.out, "")
        XCTAssertTrue(off.err.contains("CHEAPSHOT_NO_PIXELS=1"), off.err)
        XCTAssertEqual(try ledgerLines().count, 0)
        XCTAssertEqual(tickets().count, 1, "the ticket is left alone")
        let on = await cli(["mask", "--redeem", shot])
        XCTAssertEqual(on.out, copy + "\n")
    }

    func testRedeemUsageErrors() async throws {
        let shot = try file("shot.png")
        _ = try writeTicket(shot)
        for args in [["mask", "--redeem", shot, "--out", tmp.appendingPathComponent("o.png").path],
                     ["mask", "--redeem", shot, shot], ["mask", shot, "--redeem", shot],
                     ["mask", "--redeem", shot, "--json"], ["mask", "--redeem", shot, "--min-conf", "0.5"],
                     ["mask", "--redeem", shot, "--via", "nowhere"], ["mask", "--redeem"],
                     ["mask", "--redeem", "/tmp/odd\u{202E}.png"],
                     ["mask", shot, "--via", "read_hook"], ["mask", shot, "--session", "S1"],
                     // An empty session would drop the session check: a usage error, not unset.
                     ["mask", "--redeem", shot, "--session", ""], ["mask", shot, "--session", ""],
                     // CHE-916: --sha256 only goes with --redeem, and so does --sealed.
                     ["mask", shot, "--sha256"], ["mask", shot, "--sealed"]] {
            let r = await cli(args)
            XCTAssertEqual(r.code, 2, "\(args): \(r.err)")
            XCTAssertEqual(r.out, "", "\(args)")
        }
        XCTAssertEqual(tickets().count, 1, "no usage error touches the ticket")
        XCTAssertEqual(try ledgerLines().count, 0)
        XCTAssertEqual(try Options.parse(["mask", "--redeem", "a.png", "--via", "cli", "--session", "x"]).command, .redeem(path: "a.png"))
    }

    // MARK: - cheapshot mask in a terminal

    /// Runs `mask` on a real PNG with the masker swapped (no Vision).
    func maskRun(_ shot: String, interactive: Bool, env: [String: String] = [:]) async -> Run {
        let saved = CLI.maskForFile
        defer { CLI.maskForFile = saved }
        CLI.maskForFile = { image, _, _ in MaskResult(image: image, boxes: [], report: RedactionReport(), rounds: 1) }
        return await cli(["mask", shot], env: env, interactive: interactive)
    }

    func allowEntries() -> [[String]] {
        let body = (try? String(contentsOf: allowURL, encoding: .utf8)) ?? ""
        return body.split(separator: "\n").map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
    }

    func testTerminalMaskWritesATicketAndTheSameAllowEntry() async throws {
        let shot = try realPNG("shot.png")
        let r = await maskRun(shot, interactive: true)
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertEqual(r.err, "")
        XCTAssertEqual(tickets().count, 1)
        let entries = allowEntries()
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].count, 3, "mask still writes its old 3-field entry")
        let copy = entries[0][1]
        XCTAssertTrue(r.out.hasPrefix("masked: \(copy)\n"), r.out)
        // The ticket opens the copy, with no session.
        let redeemed = await cli(["mask", "--redeem", shot, "--session", "any"])
        XCTAssertEqual(redeemed.out, shown(copy) + "\n")
    }

    /// CHE-821: a terminal `mask` with a misspelt key in the default rules.json carries the count
    /// on its ticket, so the redeem's `masked` line says custom rules may be missing.
    func testTerminalMaskCarriesTheRulesMarkToTheMaskedLine() async throws {
        let shot = try realPNG("shot.png")
        try Data(#"{"version": 2, "Rules": [{"name": "acme", "pattern": "acme-[0-9]{6}"}]}"#.utf8)
            .write(to: tmp.appendingPathComponent("rules.json"))
        let r = await maskRun(shot, interactive: true)
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertEqual(tickets().count, 1)
        let redeemed = await cli(["mask", "--redeem", shot, "--via", "read_hook"])
        XCTAssertEqual(redeemed.code, 0, redeemed.err)
        let lines = try ledgerLines().filter { $0["passthrough_reason"] as? String == "masked" }
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines[0]["rules_ignored_keys"] as? Int, 1)
    }

    /// The terminal ticket keeps the original as typed: a /private/... path is not shortened to
    /// /var/... (NSString.standardizingPath does that), so a redeem of the same path matches.
    func testTerminalTicketKeepsAPrivatePrefixAsTyped() async throws {
        let shot = try realPNG("shot.png")
        let real = PixelsPaths.standardize(shot)
        // NSTemporaryDirectory is under /var/folders, a symlink to /private/var/folders.
        let typed = real.hasPrefix("/private/") ? real : "/private" + real
        XCTAssertTrue(FileManager.default.fileExists(atPath: typed), typed)
        let r = await maskRun(typed, interactive: true)
        XCTAssertEqual(r.code, 0, r.err)
        let names = tickets()
        XCTAssertEqual(names.count, 1)
        let ticket = try json(String(contentsOf: ticketsFolder.appendingPathComponent(names[0]), encoding: .utf8))
        XCTAssertEqual(ticket["originalPath"] as? String, typed)
        let redeemed = await cli(["mask", "--redeem", typed])
        XCTAssertEqual(redeemed.code, 0, redeemed.err)
    }

    func testNonInteractiveMaskWritesNoTicketAndPrintsTheSame() async throws {
        let shot = try realPNG("shot.png")
        let plain = await maskRun(shot, interactive: false)
        XCTAssertEqual(plain.code, 0, plain.err)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ticketsFolder.path))
        let terminal = await maskRun(shot, interactive: true)
        // Same stdout, line for line, apart from the copy's random name.
        let strip = { (s: String) in s.split(separator: "\n").map { $0.hasPrefix("masked: ") ? "masked:" : String($0) } }
        XCTAssertEqual(strip(plain.out), strip(terminal.out))
        XCTAssertEqual(allowEntries().map(\.count), [3, 3])
    }

    func testTerminalMaskWithTheOffSwitchWritesNoTicket() async throws {
        let shot = try realPNG("shot.png")
        let r = await maskRun(shot, interactive: true, env: ["CHEAPSHOT_NO_PIXELS": "1"])
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertEqual(tickets(), [])
        XCTAssertEqual(allowEntries().count, 1)
    }

    /// A ticket that cannot be written never fails the mask: one stderr note, same stdout, exit 0.
    func testTicketWriteFailureDoesNotFailTheMask() async throws {
        let shot = try realPNG("shot.png")
        try FileManager.default.createDirectory(at: ticketsFolder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o755])
        let r = await maskRun(shot, interactive: true)
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertTrue(r.err.contains("no #pixels ticket was written"), r.err)
        XCTAssertTrue(r.err.contains("not 700"), r.err)
        XCTAssertTrue(r.out.hasPrefix("masked: "), r.out)
        XCTAssertEqual(allowEntries().count, 1)
    }

    // MARK: - invariant 1, in the source

    /// Nothing in the #pixels code writes the allow file or sets the pass-through switch. The
    /// behaviour tests above check the file is absent; this keeps a later edit from adding a call.
    func testPromptPixelsSourceNeverTouchesTheAllowFile() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = try String(contentsOf: root.appendingPathComponent("Sources/CheapshotCLI/PromptPixels.swift"), encoding: .utf8)
        // Code only: the header comment names what the file never does.
        let source = file.split(separator: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
        for banned in ["writeAllowEntry", "allowFile", "runAllow", "cheapshot-allow", "AllowGrants", "grantsFolder", "allowLockPath", "setenv", "CHEAPSHOT_PASSTHROUGH"] {
            XCTAssertFalse(source.contains(banned), "PromptPixels.swift mentions \(banned)")
        }
    }
}
