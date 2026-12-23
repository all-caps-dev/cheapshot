// Swift. `cheapshot redaction off` (RedactionSwitch): the command, that off beats the rules file and
// its flags, that anything but a record in the form the command writes leaves redaction on, and each place that
// says so. Every test has its own $CHEAPSHOT_HOME and a synthetic key. No Vision call here.
import XCTest
import CoreGraphics
import ImageIO
@testable import CheapshotCLI
@testable import CheapshotCore

final class RedactionSwitchTests: XCTestCase {
    var home: URL!
    let fakeKey = "AKIAIOSFODNN7EXAMPLE"
    private let fm = FileManager.default

    override func setUpWithError() throws {
        home = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cheapshot-switch-\(UUID().uuidString)")
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? fm.removeItem(at: home) }

    final class Box { var out = "", err = "" }

    func io(_ box: Box, stdin: String, interactive: Bool = false, answer: String? = nil) -> CLIIO {
        CLIIO(out: { box.out += $0 }, err: { box.err += $0 }, readStdin: { stdin },
              environment: ["CHEAPSHOT_HOME": home.path, "TMPDIR": home.path], home: home.path,
              isInteractive: interactive, readLine: { answer })
    }

    func run(_ args: [String], stdin: String = "", interactive: Bool = false, answer: String? = nil) async -> (code: Int32, out: String, err: String) {
        let box = Box()
        let code = await CLI.run(arguments: args, io: io(box, stdin: stdin, interactive: interactive, answer: answer))
        return (code, box.out, box.err)
    }

    var record: URL { home.appendingPathComponent("grants/redaction-off") }

    func turnOff() async {
        let r = await run(["redaction", "off"], interactive: true, answer: "off")
        XCTAssertEqual(r.code, 0, r.err)
    }

    /// True when a plain --text read still hides the key.
    func redacts() async -> Bool {
        let r = await run(["--text", "-"], stdin: "key \(fakeKey)")
        XCTAssertEqual(r.err.contains("redaction is OFF"), r.out.contains(fakeKey), "the notice and the text disagree")
        return !r.out.contains(fakeKey)
    }

    func json(_ s: String) throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any])
    }

    // MARK: the command

    func testOffThenOn() async throws {
        let on = await run(["redaction"])
        XCTAssertEqual(on.out, "redaction is on (cheapshot folder \(home.path))\n")
        let off = await run(["redaction", "off"], interactive: true, answer: "off")
        XCTAssertEqual(off.code, 0, off.err)
        XCTAssertTrue(off.out.contains("#pixels and --clipboard-out will also show secrets in the picture.\n"), off.out)
        let status = await run(["redaction"])
        XCTAssertTrue(status.out.hasPrefix("redaction is OFF (cheapshot folder \(home.path)), since 20"), status.out)
        var hidden = await redacts()
        XCTAssertFalse(hidden)
        let back = await run(["redaction", "on"])
        XCTAssertEqual(back.code, 0, back.err)
        hidden = await redacts()
        XCTAssertTrue(hidden)
    }

    func testOffNeedsATerminalAndTheTypedWord() async {
        let agent = await run(["redaction", "off"], answer: "off")
        XCTAssertEqual(agent.code, 2)
        let unsure = await run(["redaction", "off"], interactive: true, answer: "")
        XCTAssertEqual(unsure.code, 1)
        XCTAssertFalse(fm.fileExists(atPath: record.path))
    }

    /// `off` refuses a relative $CHEAPSHOT_HOME, so `on` must not report success for one.
    func testOnRefusesARelativeHome() {
        XCTAssertThrowsError(try RedactionSwitch.turnOn(environment: ["CHEAPSHOT_HOME": "relative"], home: home.path))
    }

    // MARK: off beats the config

    func testOffBeatsTheRulesFileAndItsFlags() async throws {
        let rules = home.appendingPathComponent("my-rules.json")
        try Data(#"[{"name": "WORD", "pattern": "plainword"}]"#.utf8).write(to: rules)
        try fm.copyItem(at: rules, to: home.appendingPathComponent("rules.json"))
        await turnOff()
        for flags in [[], ["--rules", rules.path], ["--preset", "secrets-only"], ["--all-rules"]] {
            let r = await run(flags + ["--json", "--text", "-"], stdin: "plainword \(fakeKey)")
            XCTAssertEqual(r.code, 0, r.err)
            let p = try json(r.out)
            XCTAssertEqual(p["redacted"] as? Bool, false)
            XCTAssertEqual(p["redaction_switch"] as? String, "off")
            XCTAssertEqual((p["results"] as? [[String: Any]])?.first?["text"] as? String, "plainword \(fakeKey)")
        }
    }

    func testRawAloneIsNotTheSwitch() async throws {
        let p = try json(await run(["--raw", "--json", "--text", "-"], stdin: "x").out)
        XCTAssertEqual(p["redacted"] as? Bool, false)
        XCTAssertNil(p["redaction_switch"])
    }

    // MARK: fails closed

    func testABadRecordLeavesRedactionOn() async throws {
        await turnOff()
        let good = try Data(contentsOf: record)
        // Same bytes, written by hand: no seal.
        try fm.removeItem(at: record)
        XCTAssertTrue(fm.createFile(atPath: record.path, contents: good, attributes: [.posixPermissions: 0o600]))
        var hidden = await redacts()
        XCTAssertTrue(hidden, "unsealed")
        let status = await run(["redaction"])
        XCTAssertTrue(status.out.hasPrefix("redaction is on"), status.out)
        XCTAssertTrue(status.err.contains("ignored"), status.err)
        // `off` replaces it with a real one; a changed byte then breaks the seal.
        await turnOff()
        let h = try FileHandle(forWritingTo: record)
        try h.seekToEnd(); try h.write(contentsOf: Data("x".utf8)); try h.close()
        hidden = await redacts()
        XCTAssertTrue(hidden, "changed")
        // A loose folder.
        await turnOff()
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: record.deletingLastPathComponent().path)
        hidden = await redacts()
        XCTAssertTrue(hidden, "folder others can read")
    }

    // MARK: what else follows it, and what does not

    /// `--cost-of` writes a ledger line without any OCR.
    func testTheLedgerLineIsMarkedRaw() async throws {
        await turnOff()
        let shot = try png()
        let r = await run(["--text", "-", "--cost-of", shot.path], stdin: "key \(fakeKey)")
        XCTAssertEqual(r.code, 0, r.err)
        let totals = try json(await run(["--ledger", "--json"]).out)
        XCTAssertEqual(totals["raw_runs"] as? Int, 1)
    }

    /// The masker gets every rule, switch or not.
    func testMaskStillHides() async throws {
        await turnOff()
        let saved = CLI.maskForFile
        defer { CLI.maskForFile = saved }
        var seen: String?
        CLI.maskForFile = { image, redactor, _ in
            seen = redactor.redact("key \(self.fakeKey)").text
            return MaskResult(image: image, boxes: [], report: RedactionReport(), rounds: 1)
        }
        let r = await run(["mask", try png().path])
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertEqual(seen, "key [AWS_KEY]")
    }

    /// #pixels: neither Vision nor the masker runs, nothing says masked, and the copy opens by its
    /// ticket only while redaction is still off.
    func testPixelsCopyIsUnpaintedAndSaysSo() async throws {
        let saved = CLI.maskForFile
        defer { CLI.maskForFile = saved }
        CLI.maskForFile = { _, _, _ in throw Masker.Failure(message: "the masker ran") }
        var deps = PromptPixels.Dependencies()
        deps.warm = { XCTFail("Vision was warmed up") }
        await turnOff()
        let box = Box()
        let shot = try png()
        let code = PromptPixels.run(cwd: home.path, tool: "Read", session: nil, switchedOff: true,
                                    io: io(box, stdin: "#pixels \(shot.path)"), deps: deps)
        XCTAssertEqual(code, 0, box.err)
        let p = try json(box.out)
        XCTAssertEqual(p["redaction_switch"] as? String, "off")
        let image = try XCTUnwrap((p["images"] as? [[String: Any]])?.first)
        XCTAssertEqual(image["status"] as? String, "masked", box.err)
        let copy = try XCTUnwrap(image["masked"] as? String)
        let name = URL(fileURLWithPath: copy).lastPathComponent
        XCTAssertTrue(name.contains("unredacted") && !name.contains("masked"), name)
        for key in ["context", "notice"] {
            let text = try XCTUnwrap(p[key] as? String)
            XCTAssertFalse(text.contains("painted black"), text)
            XCTAssertTrue(text.contains("hidden"), text)
        }
        let redeemed = await run(["mask", "--redeem", shot.path])
        XCTAssertEqual(redeemed.out, "\(copy)\n", redeemed.err)
        // The Read hook looks for this start of the line, so it is pinned here.
        XCTAssertTrue(PromptPixels.unpaintedLine.hasPrefix("cheapshot: mask --redeem: nothing is hidden "))
        XCTAssertTrue(redeemed.err.contains(PromptPixels.unpaintedLine), redeemed.err)
        let line = try json(String(decoding: Data(contentsOf: home.appendingPathComponent("ledger.jsonl")), as: UTF8.self))
        XCTAssertEqual(line["raw"] as? Bool, true)
        let totals = try json(await run(["--ledger", "--json"]).out)
        XCTAssertEqual(totals["masked_images"] as? Int, 0)
        // A second copy, then redaction back on: its ticket opens nothing.
        let again = PromptPixels.run(cwd: home.path, tool: "Read", session: nil, switchedOff: true,
                                     io: io(Box(), stdin: "#pixels \(shot.path)"), deps: deps)
        XCTAssertEqual(again, 0)
        let on = await run(["redaction", "on"])
        XCTAssertEqual(on.code, 0, on.err)
        let refused = await run(["mask", "--redeem", shot.path])
        XCTAssertEqual(refused.code, 1)
        XCTAssertEqual(refused.out, "")
        XCTAssertTrue(refused.err.contains("redaction is on"), refused.err)
    }

    private func png() throws -> URL {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        let url = home.appendingPathComponent("shot.png")
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, try XCTUnwrap(ctx.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return url
    }
}
