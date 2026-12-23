import XCTest
import ImageIO
import CoreGraphics
import CoreText
import CryptoKit
import PDFKit
@testable import CheapshotCLI
@testable import CheapshotCore

/// Captures everything the runner writes so tests never touch the real stdout or the real home.
struct Capture {
    var out = "", err = ""
    var stdin = ""
    var environment: [String: String] = [:]
    var home: String

    init(home: String) { self.home = home }
}

final class RunnerTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        VisionWarmUp.ensure()  // cold macOS 27 Vision outlasts the 25 s read budget (CHE-361)
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cheapshot-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    func run(_ args: [String], stdin: String = "", env: [String: String] = [:],
             interactive: Bool = false) async -> (code: Int32, out: String, err: String) {
        final class Box { var out = "", err = "" }
        let box = Box()
        var env = env
        env["CHEAPSHOT_HOME"] = env["CHEAPSHOT_HOME"] ?? tmp.path   // never write the real ledger
        let io = CLIIO(out: { box.out += $0 }, err: { box.err += $0 }, readStdin: { stdin },
                       environment: env, home: tmp.path, isInteractive: interactive)
        let code = await CLI.run(arguments: args, io: io)
        return (code, box.out, box.err)
    }

    func json(_ s: String) throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any])
    }

    /// Every ledger line this run wrote, in order.
    func ledgerEntries() throws -> [[String: Any]] {
        let url = tmp.appendingPathComponent("ledger.jsonl")
        guard let body = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return try body.split(separator: "\n").map { try json(String($0)) }
    }

    /// A one-page PDF with a real text layer, so it takes the text lane.
    func makeTextPDF(name: String) throws -> URL {
        let url = tmp.appendingPathComponent(name)
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        let font = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
        let attr = NSAttributedString(string: "a page with plenty of readable text on it",
                                      attributes: [kCTFontAttributeName as NSAttributedString.Key: font])
        ctx.textPosition = CGPoint(x: 72, y: 700)
        CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
        ctx.endPDFPage()
        ctx.closePDF()
        return url
    }

    /// A blank white PNG: a real image input with no text in it.
    func makeBlankPNG(name: String) throws -> URL {
        let png = tmp.appendingPathComponent(name)
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        let img = try XCTUnwrap(ctx.makeImage())
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(png as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, img, nil); XCTAssertTrue(CGImageDestinationFinalize(dest))
        return png
    }

    // MARK: - text files in the file lane (CS-13)

    static let fakeMail = "jane.doe" + "@example.com"

    /// A text file named on the command line is read as text now, and goes through the same
    /// redaction as --text: the secret never reaches stdout.
    func testTextFileInTheFileLaneIsRedacted() async throws {
        let url = tmp.appendingPathComponent("notes.txt")
        try "mail \(Self.fakeMail)\nacct 12345678\n".write(to: url, atomically: true, encoding: .utf8)
        let r = await run([url.path])
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertEqual(r.out, "mail [EMAIL]\nacct [BANK_ACCT]\n")
        XCTAssertFalse(r.out.contains(Self.fakeMail))
        XCTAssertTrue(try ledgerEntries().isEmpty, "text has no ledger mode, as --text writes none")
    }

    /// The --json entry has the --text shape, and its redaction counts are the --text lane's.
    func testTextFileInTheFileLaneMatchesTheTextLaneJSON() async throws {
        let url = tmp.appendingPathComponent("notes.md")
        try "mail \(Self.fakeMail)\n".write(to: url, atomically: true, encoding: .utf8)
        let lane = try json(await run(["--json", url.path]).out)
        let text = try json(await run(["--json", "--text", url.path]).out)
        let a = try XCTUnwrap((lane["results"] as? [[String: Any]])?.first)
        let b = try XCTUnwrap((text["results"] as? [[String: Any]])?.first)
        XCTAssertEqual(a["text"] as? String, b["text"] as? String)
        XCTAssertEqual(a["redactions"] as? [String: Int], b["redactions"] as? [String: Int])
        XCTAssertEqual(a["text_tokens"] as? Int, b["text_tokens"] as? Int)
        XCTAssertEqual(lane["text_tokens"] as? Int, text["text_tokens"] as? Int)
    }

    /// --raw is the only way to see the text as written, the same as for an image.
    func testTextFileInTheFileLaneRawIsVerbatim() async throws {
        let url = tmp.appendingPathComponent("notes.txt")
        try "mail \(Self.fakeMail)\n".write(to: url, atomically: true, encoding: .utf8)
        let r = await run(["--raw", url.path])
        XCTAssertEqual(r.out, "mail \(Self.fakeMail)\n")
    }

    /// A text file that is not UTF-8 fails as one input: exit 1, an error entry, nothing printed.
    func testNonUTF8TextFileInTheFileLaneIsAnErrorEntry() async throws {
        let url = tmp.appendingPathComponent("bad.txt")
        // Not UTF-8 and no UTF-16 mark (ff fe 41 00 is now UTF-16 "A", CHE-255).
        try Data([0x41, 0xff, 0x80, 0x41]).write(to: url)
        let r = await run(["--json", url.path])
        XCTAssertEqual(r.code, 1)
        let entry = try XCTUnwrap((try json(r.out)["results"] as? [[String: Any]])?.first)
        XCTAssertEqual(entry["error"] as? String, "cannot read text")
    }

    /// A text file over the 50 MB cap is an error entry with exit 1, and the message points at
    /// --text (CHE-252).
    func testTextFileOverTheCapIsAnErrorEntry() async throws {
        let url = tmp.appendingPathComponent("big.txt")
        XCTAssertTrue(FileManager.default.createFile(atPath: url.path, contents: nil))
        let h = try FileHandle(forWritingTo: url)
        try h.truncate(atOffset: UInt64(Pipeline.textFileLimit + 1))
        try h.close()
        let r = await run(["--json", "--no-ledger", url.path])
        XCTAssertEqual(r.code, 1)
        let entry = try XCTUnwrap((try json(r.out)["results"] as? [[String: Any]])?.first)
        let error = try XCTUnwrap(entry["error"] as? String)
        XCTAssertTrue(error.hasPrefix("text file too large"), error)
        XCTAssertTrue(r.err.contains("--text"), r.err)
    }

    /// A UTF-16 file with a byte order mark reads in the file lane like UTF-8 text (CHE-255),
    /// with the mark dropped.
    func testUTF16TextFileInTheFileLaneIsDecoded() async throws {
        let txt = tmp.appendingPathComponent("export.txt")
        try (Data([0xff, 0xfe]) + XCTUnwrap("mail \(Self.fakeMail)\r\n".data(using: .utf16LittleEndian))).write(to: txt)
        let r = await run(["--json", txt.path])
        XCTAssertEqual(r.code, 0, r.err)
        let entry = try XCTUnwrap((try json(r.out)["results"] as? [[String: Any]])?.first)
        XCTAssertNil(entry["error"])
        XCTAssertEqual((entry["text"] as? String)?.hasPrefix("mail [EMAIL]"), true, "\(entry)")
        XCTAssertFalse(r.out.contains(Self.fakeMail), r.out)
    }

    /// --text <file> reads the same bytes as the file lane, so a UTF-16 file with a mark that macOS
    /// does not type as text (a `.ts` file) still has a lane (CHE-255 bot review). Stdin stays UTF-8.
    func testUTF16FileInTheTextLaneIsDecoded() async throws {
        let ts = tmp.appendingPathComponent("config.ts")
        try (Data([0xfe, 0xff]) + XCTUnwrap("mail \(Self.fakeMail)\n".data(using: .utf16BigEndian))).write(to: ts)
        let r = await run(["--json", "--text", ts.path])
        XCTAssertEqual(r.code, 0, r.err)
        let entry = try XCTUnwrap((try json(r.out)["results"] as? [[String: Any]])?.first)
        XCTAssertEqual(entry["text"] as? String, "mail [EMAIL]")
        XCTAssertFalse(r.out.contains(Self.fakeMail), r.out)
    }

    /// The MCP server passes --no-text-files (PR #116 review): a model's tool call must not turn
    /// cheapshot into a reader for every text file it can open. A text name then goes to the image
    /// decoder as it did before CS-13, and fails as an image the decoder could not open.
    func testNoTextFilesKeepsTextOutOfTheFileLane() async throws {
        let url = tmp.appendingPathComponent("credentials.json")
        try "{\"mail\": \"\(Self.fakeMail)\"}\n".write(to: url, atomically: true, encoding: .utf8)
        let r = await run(["--json", "--no-text-files", url.path])
        XCTAssertEqual(r.code, 1)
        XCTAssertFalse(r.out.contains("mail"), r.out)
        let entry = try XCTUnwrap((try json(r.out)["results"] as? [[String: Any]])?.first)
        XCTAssertEqual(entry["error"] as? String, "cannot read image")
        XCTAssertNil(entry["text"])
        let plain = await run(["--no-text-files", url.path])
        XCTAssertEqual(plain.code, 1)
        XCTAssertEqual(plain.out, "")
        XCTAssertTrue(plain.err.contains("cannot read \(url.path)"), plain.err)
    }

    /// An image saved under a text name still reads by its bytes with --no-text-files, so the MCP
    /// loses nothing it could read before.
    func testNoTextFilesStillReadsAnImageUnderATextName() async throws {
        let png = try makeBlankPNG(name: "b.png")
        let shot = tmp.appendingPathComponent("shot.txt")
        try FileManager.default.copyItem(at: png, to: shot)
        let r = await run(["--json", "--no-text-files", "--no-ledger", shot.path])
        XCTAssertEqual(r.code, 0, r.err)
        let entry = try XCTUnwrap((try json(r.out)["results"] as? [[String: Any]])?.first)
        XCTAssertNotNil(entry["ocr_status"], "an image entry, not a text one")
        XCTAssertNil(entry["error"])
    }

    /// With --no-text-files a text name counts as an image in the --stats noun, since that is the
    /// reader it gets.
    func testNoTextFilesStatsNounCountsTextNamesAsImages() async throws {
        let txt = tmp.appendingPathComponent("a.txt")
        try "hello\n".write(to: txt, atomically: true, encoding: .utf8)
        let r = await run(["--stats", "--no-ledger", "--no-text-files", txt.path])
        XCTAssertTrue(r.err.contains(" image(s) "), r.err)
    }

    /// --stats names the kinds it was given.
    func testStatsNounForTextAndMixedRuns() async throws {
        let txt = tmp.appendingPathComponent("a.txt")
        try "hello\n".write(to: txt, atomically: true, encoding: .utf8)
        let one = await run(["--stats", txt.path])
        XCTAssertTrue(one.err.contains(" text(s) "), one.err)
        let png = try makeBlankPNG(name: "b.png")
        let mixed = await run(["--stats", "--no-ledger", txt.path, png.path])
        XCTAssertTrue(mixed.err.contains(" input(s) "), mixed.err)
        // A name with no type is read as an image, so it counts as one in the noun.
        let bare = tmp.appendingPathComponent("capture")
        try FileManager.default.copyItem(at: png, to: bare)
        let unknown = await run(["--stats", "--no-ledger", bare.path, txt.path])
        XCTAssertTrue(unknown.err.contains(" input(s) "), unknown.err)
    }

    /// The --stats savings line measures what OCR saved, as the ledger does: a text file has no
    /// image cost, so its tokens never eat into the images' savings.
    func testStatsSavingsLeaveTextFilesOut() async throws {
        let txt = tmp.appendingPathComponent("a.txt")
        try "hello there, a few words of plain text\n".write(to: txt, atomically: true, encoding: .utf8)
        let png = try makeBlankPNG(name: "b.png")
        func tokens(_ err: String) -> String? {
            guard let m = err.firstMatch(of: #/(\d+) image tokens -> (\d+) text tokens/#) else { return nil }
            return "\(m.1) -> \(m.2)"
        }
        let alone = await run(["--stats", "--no-ledger", png.path])
        let mixed = await run(["--stats", "--no-ledger", png.path, txt.path])
        XCTAssertNotNil(tokens(alone.err), alone.err)
        XCTAssertEqual(tokens(mixed.err), tokens(alone.err), mixed.err)
    }

    /// The two totals mean different things on purpose (CHE-256): the --json run totals are the
    /// sum of every result, text files included, while the --stats token figures above leave text
    /// files out, as the ledger does. The --stats input count still includes text files; the
    /// ledger records no line for one.
    func testJSONRunTotalsSumEveryResultIncludingTextFiles() async throws {
        let txt = tmp.appendingPathComponent("a.txt")
        try "hello there, a few words of plain text\n".write(to: txt, atomically: true, encoding: .utf8)
        let png = try makeBlankPNG(name: "b.png")
        let r = await run(["--json", "--no-ledger", png.path, txt.path])
        XCTAssertEqual(r.code, 0, r.err)
        let payload = try json(r.out)
        let results = try XCTUnwrap(payload["results"] as? [[String: Any]])
        XCTAssertEqual(results.count, 2)
        // Every result carries both fields; a missing one fails here rather than counting as 0.
        let textSum = try results.map { try XCTUnwrap($0["text_tokens"] as? Int) }.reduce(0, +)
        let imageSum = try results.map { try XCTUnwrap($0["image_tokens"] as? Int) }.reduce(0, +)
        let fileText = try XCTUnwrap(results.first { ($0["file"] as? String) == txt.path }?["text_tokens"] as? Int)
        let pngImage = try XCTUnwrap(results.first { ($0["file"] as? String) == png.path }?["image_tokens"] as? Int)
        XCTAssertGreaterThan(fileText, 0)
        XCTAssertGreaterThan(pngImage, 0)
        XCTAssertEqual(payload["text_tokens"] as? Int, textSum)
        XCTAssertEqual(payload["image_tokens"] as? Int, imageSum)
    }

    func testMissingFileIsAnErrorEntryAndExit1() async throws {
        let r = await run(["--json", "missing.png"])
        XCTAssertEqual(r.code, 1)
        let payload = try json(r.out)
        let results = try XCTUnwrap(payload["results"] as? [[String: Any]])
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results[0]["file"] as? String, "missing.png")
        XCTAssertNotNil(results[0]["error"] as? String)
        XCTAssertEqual(payload["version"] as? String, cheapshotVersionForTests)
    }

    func testMissingFileWithoutJSONStillExit1() async {
        let r = await run(["missing.png"])
        XCTAssertEqual(r.code, 1)
        XCTAssertTrue(r.err.contains("missing.png"))
    }

    func testUnknownFlagExit2() async {
        let r = await run(["--bogus"])
        XCTAssertEqual(r.code, 2)
        XCTAssertTrue(r.err.contains("unknown option --bogus"))
    }

    func testMinConfWithoutValueExit2() async {
        let r = await run(["--min-conf", "shot.png"])
        XCTAssertEqual(r.code, 2)
        XCTAssertTrue(r.err.contains("--min-conf"))
    }

    func testTextStdinRedactsWithContextCueOnly() async {
        let r = await run(["--text", "-"], stdin: "acct 12345678\n1694563200\nCleanShot 2026 @2x.png\n")
        XCTAssertEqual(r.code, 0)
        XCTAssertEqual(r.out, "acct [BANK_ACCT]\n1694563200\nCleanShot 2026 @2x.png\n")
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("ledger.jsonl").path), "--text must not write the ledger")
    }

    func testTextFileAndJSON() async throws {
        let f = tmp.appendingPathComponent("in.txt")
        try "key AKIAIOSFODNN7EXAMPLE".write(to: f, atomically: true, encoding: .utf8)
        let r = await run(["--text", f.path, "--json"])
        XCTAssertEqual(r.code, 0)
        let results = try XCTUnwrap(try json(r.out)["results"] as? [[String: Any]])
        XCTAssertEqual(results[0]["text"] as? String, "key [AWS_KEY]")
        XCTAssertEqual((results[0]["redactions"] as? [String: Int])?["AWS_KEY"], 1)
        XCTAssertEqual(results[0]["image_tokens"] as? Int, 0)
    }

    /// CHE-254: an HTML file whose key is written with a character reference. Both lanes that
    /// read it by name (the file lane and --text <file>) must mask the decoded key.
    func testEscapedKeyInAnHTMLFileIsMaskedInBothLanes() async throws {
        let f = tmp.appendingPathComponent("page.html")
        try "<p>key &#65;KIA\("IOSF")\("ODNN7EXAMPLE")</p>\n".write(to: f, atomically: true, encoding: .utf8)
        for args in [[f.path], ["--text", f.path], ["--json", f.path], ["--json", "--text", f.path]] {
            let r = await run(args)
            XCTAssertEqual(r.code, 0, "\(args): \(r.err)")
            XCTAssertFalse(r.out.contains("ODNN7EXAMPLE"), "\(args) leaks the key:\n\(r.out)")
            XCTAssertTrue(r.out.contains("[AWS_KEY]"), "\(args):\n\(r.out)")
        }
    }

    /// CHE-463: a .txt-named link to an HTML file is decoded by its target in both lanes, so a
    /// key written with a character reference is masked, not printed.
    func testEscapedKeyBehindALinkIsMaskedInBothLanes() async throws {
        let f = tmp.appendingPathComponent("page.html")
        try "<p>key &#65;KIA\("IOSF")\("ODNN7EXAMPLE")</p>\n".write(to: f, atomically: true, encoding: .utf8)
        let link = tmp.appendingPathComponent("notes.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: f)
        for args in [[link.path], ["--text", link.path], ["--json", link.path], ["--json", "--text", link.path]] {
            let r = await run(args)
            XCTAssertEqual(r.code, 0, "\(args): \(r.err)")
            XCTAssertFalse(r.out.contains("ODNN7EXAMPLE"), "\(args) leaks the key:\n\(r.out)")
            XCTAssertTrue(r.out.contains("[AWS_KEY]"), "\(args):\n\(r.out)")
        }
    }

    func testTextRawSkipsRedaction() async {
        let r = await run(["--text", "-", "--raw"], stdin: "ryan@example.com")
        XCTAssertEqual(r.out, "ryan@example.com\n")
    }

    /// CHE-487: every --json read payload says whether it was redacted, so a consumer can tell
    /// --raw output from redacted output: false for --raw, true otherwise, the failed-input
    /// payload included.
    func testJSONPayloadSaysWhetherItWasRedacted() async throws {
        func payload(_ args: [String]) async throws -> [String: Any] {
            let r = await run(args, stdin: "ryan@example.com")
            let p = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(r.out.utf8)) as? [String: Any], "\(args): \(r.out) \(r.err)")
            // `as? Bool` also accepts 0 and 1; only a CFBoolean is a JSON true or false (CHE-879).
            let flag = try XCTUnwrap(p["redacted"], "no redacted flag for \(args)")
            XCTAssertEqual(CFGetTypeID(flag as CFTypeRef), CFBooleanGetTypeID(), "redacted is not a Boolean for \(args): \(flag)")
            return p
        }
        func text(_ p: [String: Any]) -> String? { (p["results"] as? [[String: Any]])?.first?["text"] as? String }

        let raw = try await payload(["--raw", "--json", "--text", "-"])
        XCTAssertEqual(raw["redacted"] as? Bool, false)
        XCTAssertEqual(text(raw), "ryan@example.com")
        let red = try await payload(["--json", "--text", "-"])
        XCTAssertEqual(red["redacted"] as? Bool, true)
        XCTAssertEqual(text(red), "[EMAIL]")

        let missing = tmp.appendingPathComponent("missing.txt").path
        let rawFailed = try await payload(["--raw", "--json", "--text", missing])
        XCTAssertEqual(rawFailed["redacted"] as? Bool, false)
        let failed = try await payload(["--json", "--text", missing])
        XCTAssertEqual(failed["redacted"] as? Bool, true)
    }

    func testRulesFileApplies() async throws {
        let rules = tmp.appendingPathComponent("rules.json")
        try #"[{"name":"ticket","pattern":"\\bINT-\\d{6}\\b"}]"#.write(to: rules, atomically: true, encoding: .utf8)
        let r = await run(["--rules", rules.path, "--text", "-"], stdin: "INT-123456 ryan@example.com")
        XCTAssertEqual(r.out, "[TICKET] [EMAIL]\n")
    }

    // MARK: - CRLF text and a bare-newline rule (CHE-806)

    static let crlfHex = "b1946ac924" + "92d2347f2a"
    /// The F1 bytes: a two-line custom-rule hit with Windows line ends.
    static let crlfCreds = "creds-begin\r\n\(crlfHex)\r\n"

    /// A rules file whose one rule spans two lines with a bare `\n`.
    func bareNewlineRules() throws -> URL {
        let rules = tmp.appendingPathComponent("crlf-rules.json")
        try #"[{"name":"MYCREDS","pattern":"creds-begin\\n[0-9a-f]{20}"}]"#.write(to: rules, atomically: true, encoding: .utf8)
        return rules
    }

    /// --text <file>: a CRLF file is redacted by a rule written with `\n`. The hit takes the line
    /// break, so it prints as one `[MYCREDS]`, as the LF file does.
    func testTextLaneRedactsABareNewlineRuleOnACRLFFile() async throws {
        let f = tmp.appendingPathComponent("creds.txt")
        try Data(Self.crlfCreds.utf8).write(to: f)
        let r = await run(["--rules", try bareNewlineRules().path, "--text", f.path])
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertEqual(r.out, "[MYCREDS]\n")
        XCTAssertFalse(r.out.contains(Self.crlfHex), r.out)
    }

    /// The file lane reads the same file the same way, with the count in --json.
    func testFileLaneRedactsABareNewlineRuleOnACRLFFile() async throws {
        let f = tmp.appendingPathComponent("creds.txt")
        try Data(Self.crlfCreds.utf8).write(to: f)
        let r = await run(["--json", "--rules", try bareNewlineRules().path, f.path])
        XCTAssertEqual(r.code, 0, r.err)
        let entry = try XCTUnwrap((try json(r.out)["results"] as? [[String: Any]])?.first)
        XCTAssertEqual(entry["text"] as? String, "[MYCREDS]")
        XCTAssertEqual((entry["redactions"] as? [String: Int])?["MYCREDS"], 1)
        XCTAssertFalse(r.out.contains(Self.crlfHex), r.out)
    }

    /// F2: CRLF on stdin, through both stdin branches of --text -: the String reader and the
    /// byte reader that decodes like a file.
    func testStdinCRLFIsRedacted() async throws {
        let rules = try bareNewlineRules().path
        let text = await run(["--rules", rules, "--text", "-"], stdin: Self.crlfCreds)
        XCTAssertEqual(text.code, 0, text.err)
        XCTAssertEqual(text.out, "[MYCREDS]\n")

        final class Box { var out = "", err = "" }
        let box = Box()
        let io = CLIIO(out: { box.out += $0 }, err: { box.err += $0 }, readStdin: { "" },
                       environment: ["CHEAPSHOT_HOME": tmp.path], home: tmp.path,
                       readStdinData: { Data(Self.crlfCreds.utf8) })
        let code = await CLI.run(arguments: ["--rules", rules, "--text", "-"], io: io)
        XCTAssertEqual(code, 0, box.err)
        XCTAssertEqual(box.out, "[MYCREDS]\n")
        XCTAssertFalse(box.out.contains(Self.crlfHex), box.out)
    }

    func testBadRulesFileExit2() async {
        let r = await run(["--rules", "/nonexistent.json", "--text", "-"], stdin: "x")
        XCTAssertEqual(r.code, 2)
        XCTAssertTrue(r.err.contains("rules"))
    }

    func testLedgerJSONOnEmptyLedger() async throws {
        let r = await run(["--ledger", "--json"])
        XCTAssertEqual(r.code, 0)
        let s = try json(r.out)
        XCTAssertEqual(s["runs"] as? Int, 0)
        XCTAssertEqual(s["saved"] as? Int, 0)
    }

    func testFailedRunWritesNoLedgerLine() async {
        _ = await run(["missing.png"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("ledger.jsonl").path))
    }

    func testLedgerMigrateReportsCount() async throws {
        let tsv = tmp.appendingPathComponent(".claude/cheapshot-ledger")
        try FileManager.default.createDirectory(at: tsv, withIntermediateDirectories: true)
        try "2026-09-08T01:05:35Z\timage\t1\t1550\t54\t1496\t10\n".write(to: tsv.appendingPathComponent("20260908.tsv"), atomically: true, encoding: .utf8)
        let r = await run(["--ledger", "--migrate"])
        XCTAssertEqual(r.code, 0)
        XCTAssertTrue(r.out.contains("imported 1"), r.out)
        let again = await run(["--ledger", "--migrate"])
        XCTAssertEqual(again.code, 0)
        XCTAssertTrue(again.out.contains("already migrated"), again.out)
        XCTAssertTrue(again.out.contains(tsv.path), again.out)
    }

    /// "imported 0" could not tell "already migrated" from "no TSV files there". Each case now
    /// says which, and a zero import leaves no marker so a later run still imports.
    func testLedgerMigrateWithNoTSVSaysSoAndLeavesNoMarker() async throws {
        let r = await run(["--ledger", "--migrate"])
        XCTAssertEqual(r.code, 0)
        let tsv = tmp.appendingPathComponent(".claude/cheapshot-ledger")
        XCTAssertTrue(r.out.contains("imported 0"), r.out)
        XCTAssertTrue(r.out.contains("no TSV directory at \(tsv.path)"), r.out)
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("migrated-tsv.json").path))
        try FileManager.default.createDirectory(at: tsv, withIntermediateDirectories: true)
        let empty = await run(["--ledger", "--migrate"])
        XCTAssertTrue(empty.out.contains("imported 0"), empty.out)
        XCTAssertTrue(empty.out.contains("no TSV lines found in \(tsv.path)"), empty.out)
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("migrated-tsv.json").path))
        try "2026-09-08T01:05:35Z\timage\t1\t1550\t54\t1496\t10\n".write(to: tsv.appendingPathComponent("20260908.tsv"), atomically: true, encoding: .utf8)
        let later = await run(["--ledger", "--migrate"])
        XCTAssertTrue(later.out.contains("imported 1"), later.out)
    }

    /// A mistyped CHEAPSHOT_IMAGE_TIER warns on stderr; a valid one does not.
    func testUnrecognisedImageTierWarns() async throws {
        let png = tmp.appendingPathComponent("tier.png")
        let ctx = CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        let dest = CGImageDestinationCreateWithURL(png as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil); XCTAssertTrue(CGImageDestinationFinalize(dest))

        let bad = await run(["--json", png.path], env: ["CHEAPSHOT_IMAGE_TIER": "std"])
        XCTAssertEqual(bad.code, 0, bad.err)
        XCTAssertTrue(bad.err.contains("CHEAPSHOT_IMAGE_TIER=std is not high or standard"), bad.err)
        let ok = await run(["--json", png.path], env: ["CHEAPSHOT_IMAGE_TIER": "Standard"])
        XCTAssertFalse(ok.err.contains("CHEAPSHOT_IMAGE_TIER"), ok.err)
        XCTAssertNil(Tokens.Tier.unrecognised(in: [:]))
        XCTAssertNil(Tokens.Tier.unrecognised(in: ["CHEAPSHOT_IMAGE_TIER": ""]))
        XCTAssertEqual(Tokens.Tier.unrecognised(in: ["CHEAPSHOT_IMAGE_TIER": "4.6"]), "4.6")

        // A broken rules file still exits 2 with the rules error as the first line; the tier
        // warning must not come first, since the Read hook quotes that line.
        let broken = tmp.appendingPathComponent("broken-rules.json")
        try "{ not json".write(to: broken, atomically: true, encoding: .utf8)
        let both = await run(["--rules", broken.path, png.path], env: ["CHEAPSHOT_IMAGE_TIER": "std"])
        XCTAssertEqual(both.code, 2, both.err)
        let first = both.err.split(separator: "\n").first { $0.hasPrefix("cheapshot: ") }.map(String.init) ?? ""
        XCTAssertFalse(first.contains("CHEAPSHOT_IMAGE_TIER"), both.err)
    }

    /// A blank white PNG has no text. This asserts the JSON shape, not OCR content.
    func testBlankImageJSONHasLinesArrayAndTokens() async throws {
        let png = tmp.appendingPathComponent("blank.png")
        let ctx = CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        let img = ctx.makeImage()!
        let dest = CGImageDestinationCreateWithURL(png as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, img, nil); XCTAssertTrue(CGImageDestinationFinalize(dest))

        let r = await run(["--json", png.path])
        XCTAssertEqual(r.code, 0, r.err)
        let results = try XCTUnwrap(try json(r.out)["results"] as? [[String: Any]])
        let first = try XCTUnwrap(results.first)
        XCTAssertEqual(first["file"] as? String, png.path)
        XCTAssertNotNil(first["lines"] as? [[String: Any]])
        XCTAssertEqual(first["image_tokens"] as? Int, 32)   // ceil(200/28) * ceil(100/28) = 8 * 4
        XCTAssertNotNil(first["text"] as? String)
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("ledger.jsonl").path), "successful run writes the ledger")
        XCTAssertEqual(try ledgerEntries().map { $0["mode"] as? String }, ["image"])
        // 200 x 100 is under the screenshot size floor: empty, and no retry, reads as "no text".
        XCTAssertEqual(first["ocr_status"] as? String, "empty")
        XCTAssertEqual(first["retried"] as? Bool, false)
        XCTAssertEqual(first["screenshot_like"] as? Bool, false)
        XCTAssertEqual(first["thin"] as? Bool, false)
    }

    /// A blank screenshot-sized image is flat colour, so an empty first pass is retried once and
    /// reported as empty after a retry, which a caller must not take for a photo.
    func testBlankScreenshotSizedImageReportsEmptyAfterRetry() async throws {
        let png = tmp.appendingPathComponent("blank-shot.png")
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 640, height: 480, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 640, height: 480))
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(png as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, try XCTUnwrap(ctx.makeImage()), nil); XCTAssertTrue(CGImageDestinationFinalize(dest))

        let r = await run(["--json", png.path])
        XCTAssertEqual(r.code, 0, r.err)
        let first = try XCTUnwrap((try json(r.out)["results"] as? [[String: Any]])?.first)
        XCTAssertEqual(first["ocr_status"] as? String, "empty")
        XCTAssertEqual(first["retried"] as? Bool, true)
        XCTAssertEqual(first["screenshot_like"] as? Bool, true)
        XCTAssertEqual(first["thin"] as? Bool, false, "no fast-recognizer boxes to leave unread")
        XCTAssertTrue(r.err.contains("no text found after a retry"), r.err)
    }

    /// CHE-227: a read still thin after its retry says so in the JSON, apart from `retried`, so a
    /// caller can tell "a second pass ran" from "text was left unread".
    func testImageEntryCarriesThin() {
        func entry(thin: Bool) -> [String: Any] {
            CLI.imageEntry(Pipeline.ImageRead(text: "t", report: RedactionReport(), lines: [], width: 1, height: 1,
                                              imageTokens: 1, textTokens: 1, redacted: true, retried: thin,
                                              screenshotLike: true, thin: thin), file: "f")
        }
        XCTAssertEqual(entry(thin: true)["thin"] as? Bool, true)
        XCTAssertEqual(entry(thin: false)["thin"] as? Bool, false)
    }

    /// The JSON line array is redacted line by line and its box is integer pixels, top-left origin.
    func testLineJSONRedactsEachLineAndRoundsTheBox() throws {
        let line = RenderedLine(n: 1, text: "key AKIAIOSFODNN7EXAMPLE",
                                bbox: CGRect(x: 10.4, y: 20.6, width: 100, height: 16),
                                confidence: 0.97, fenced: false)
        let out = CLI.lineJSON([line], redactor: Redactor())
        let o = try XCTUnwrap(out.first)
        XCTAssertEqual(o["n"] as? Int, 1)
        XCTAssertEqual(o["text"] as? String, "key [AWS_KEY]")
        XCTAssertEqual(o["bbox"] as? [Int], [10, 21, 110, 37])
        XCTAssertNotNil(o["confidence"] as? Double)
    }

    /// `lines[]` has to be the same redaction `text` is, split back into lines. Redacting each
    /// line in isolation let a rule whose pattern crossed a newline redact the document but not
    /// the array (the token came back in the clear) and changed the line count, so the numbers
    /// stopped matching `text`.
    func testLineJSONMatchesTheDocumentRedactionLineForLine() throws {
        let texts = ["Authorization: Bearer", "abcdef0123456789abcdef", "key AKIAIOSFODNN7EXAMPLE"]
        let lines = texts.enumerated().map {
            RenderedLine(n: $0.offset + 1, text: $0.element,
                         bbox: CGRect(x: 0, y: CGFloat($0.offset * 16), width: 100, height: 16),
                         confidence: 1, fenced: false)
        }
        let redactor = Redactor()
        let document = redactor.redact(texts.joined(separator: "\n")).text
        let out = CLI.lineJSON(lines, redactor: redactor)
        XCTAssertEqual(out.count, texts.count)
        XCTAssertEqual(out.map { $0["n"] as? Int }, [1, 2, 3])
        XCTAssertEqual(out.map { $0["text"] as? String }, document.components(separatedBy: "\n"),
                       "lines[] must equal the document redaction split on newlines")
    }

    /// A custom rule may legitimately contain `\s`, and then the joined redaction comes back with
    /// fewer lines than it started with. No line's text can be trusted then: redacting each line
    /// on its own (the old fallback) left the second half of the hit in the array (CHE-132). So
    /// every line keeps its `n` and box and its text is withheld as `[REDACTED]`.
    func testLineJSONWithholdsLineTextWhenACustomRuleEatsANewline() throws {
        let redactor = Redactor(rules: [Rule(name: "span", pattern: #"TOKEN:\s+\S+"#)])
        XCTAssertEqual(redactor.redact("TOKEN:\nabc123").text, "[SPAN]", "the fixture rule really does span lines")
        let lines = [RenderedLine(n: 1, text: "TOKEN:", bbox: CGRect(x: 0, y: 0, width: 50, height: 16), confidence: 1, fenced: false),
                     RenderedLine(n: 2, text: "abc123", bbox: CGRect(x: 0, y: 16, width: 50, height: 16), confidence: 1, fenced: false)]
        let out = CLI.lineJSON(lines, redactor: redactor)
        XCTAssertEqual(out.count, 2)
        XCTAssertEqual(out.map { $0["n"] as? Int }, [1, 2])
        XCTAssertEqual(out.map { $0["text"] as? String }, ["[REDACTED]", "[REDACTED]"])
        XCTAssertEqual(out[1]["bbox"] as? [Int], [0, 16, 50, 32])
        let serialized = String(decoding: try JSONSerialization.data(withJSONObject: out), as: UTF8.self)
        XCTAssertFalse(serialized.contains("abc123"), serialized)
    }

    /// The three --json failure paths must all produce an envelope, not just the missing-file one.
    func testJSONVideoMissingFileIsAnErrorEntryAndExit1() async throws {
        let path = tmp.appendingPathComponent("missing.mp4").path
        let r = await run(["--json", "--no-ledger", "--video", path])
        XCTAssertEqual(r.code, 1)
        let results = try XCTUnwrap(try json(r.out)["results"] as? [[String: Any]])
        XCTAssertEqual(results[0]["file"] as? String, path)
        XCTAssertEqual(results[0]["error"] as? String, "no such video")
    }

    func testJSONVideoUnreadableFileIsAnErrorEntryAndExit1() async throws {
        try XCTSkipIf(FFmpegFrameSource.findFFmpeg() == nil, "ffmpeg not installed")
        let bad = tmp.appendingPathComponent("bad.mp4")
        try Data((0..<16).map { _ in UInt8.random(in: 0...255) }).write(to: bad)
        let r = await run(["--json", "--no-ledger", "--video", bad.path])
        XCTAssertEqual(r.code, 1)
        let results = try XCTUnwrap(try json(r.out)["results"] as? [[String: Any]])
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results[0]["file"] as? String, bad.path)
        XCTAssertFalse((try XCTUnwrap(results[0]["error"] as? String)).isEmpty)
    }

    func testPDFJSONHasSourceShaAndPageLanes() async throws {
        let url = tmp.appendingPathComponent("doc.pdf")
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        for text in ["acct 12345678 on page one", "page two has enough text to count"] {
            ctx.beginPDFPage(nil)
            let font = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
            let attr = NSAttributedString(string: text, attributes: [kCTFontAttributeName as NSAttributedString.Key: font])
            ctx.textPosition = CGPoint(x: 72, y: 700)
            CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
            ctx.endPDFPage()
        }
        ctx.closePDF()

        let r = await run(["--pages", "1-2", url.path, "--json"])
        XCTAssertEqual(r.code, 0, r.err)
        let results = try XCTUnwrap(try json(r.out)["results"] as? [[String: Any]])
        let source = try XCTUnwrap(results[0]["source"] as? [String: Any])
        XCTAssertEqual((source["sha256"] as? String)?.count, 64)
        XCTAssertEqual(source["pages"] as? Int, 2)
        let pages = try XCTUnwrap(results[0]["pages"] as? [[String: Any]])
        XCTAssertEqual(pages.map { $0["lane"] as? String }, ["text", "text"])
        XCTAssertEqual(pages.map { $0["n"] as? Int }, [1, 2])
        // The checked OCR status stays out of the PDF payload (CHE-41): the hook and cheapshot-mcp
        // tell a PDF result from an image one by the absence of ocr_status and retried.
        XCTAssertNil(results[0]["ocr_status"]); XCTAssertNil(results[0]["retried"])
        XCTAssertEqual(pages.map { Set($0.keys) }, Array(repeating: ["n", "lane", "width", "height", "lines"], count: 2))
        // The page size in --json is the rendered pixel size, so a downstream tool can scale a
        // scan-lane box against it. 612x792 points at 2x is 1224x1584.
        XCTAssertEqual(pages[0]["width"] as? Int, 1224)
        XCTAssertEqual(pages[0]["height"] as? Int, 1584)
        let text = try XCTUnwrap(results[0]["text"] as? String)
        XCTAssertTrue(text.contains("--- page 2 ---"))
        XCTAssertTrue(text.contains("acct [BANK_ACCT]"), text)
        let firstLine = try XCTUnwrap((pages[0]["lines"] as? [[String: Any]])?.first)
        XCTAssertEqual(firstLine["text"] as? String, "acct [BANK_ACCT] on page one", "lines are redacted too")
        // A 612x792 point page is 1224x1584 at 2x: 1496 tokens at the standard tier, which every
        // PDF page is billed at, plus the page's own (unredacted) text.
        XCTAssertEqual((results[0]["image_tokens"] as? Int), 2 * 1496 + Tokens.text("acct 12345678 on page one")
                                                             + Tokens.text("page two has enough text to count"))
    }

    /// A page whose words are an image under an invisible garbage text layer, as in the papers
    /// reported 2026-09-29. It must take the scan lane, and redaction must still run on it.
    func makeGarbledLayerPDF(visible: String, name: String) throws -> URL {
        let url = tmp.appendingPathComponent(name)
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        let bmp = try XCTUnwrap(CGContext(data: nil, width: 1224, height: 1584, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bmp.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); bmp.fill(CGRect(x: 0, y: 0, width: 1224, height: 1584))
        let big = CTFontCreateWithName("Helvetica" as CFString, 28, nil)
        bmp.textPosition = CGPoint(x: 144, y: 1440)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: visible,
            attributes: [kCTFontAttributeName as NSAttributedString.Key: big])), bmp)
        ctx.draw(try XCTUnwrap(bmp.makeImage()), in: box)
        ctx.setTextDrawingMode(.invisible)
        let small = CTFontCreateWithName("Helvetica" as CFString, 14, nil)
        ctx.textPosition = CGPoint(x: 72, y: 720)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "! \" % & ' ! \" % & ' ! \" % &",
            attributes: [kCTFontAttributeName as NSAttributedString.Key: small])), ctx)
        ctx.endPDFPage()
        ctx.closePDF()
        return url
    }

    func testGarbledLayerPDFIsOCRdAndStillRedacted() async throws {
        let pdf = try makeGarbledLayerPDF(visible: "please debit acct 12345678 on the first of the month", name: "garbled.pdf")
        let r = await run([pdf.path, "--json"])
        XCTAssertEqual(r.code, 0, r.err)
        let result = try XCTUnwrap((try json(r.out)["results"] as? [[String: Any]])?.first)
        let pages = try XCTUnwrap(result["pages"] as? [[String: Any]])
        XCTAssertEqual(pages.map { $0["lane"] as? String }, ["scan"])
        let text = try XCTUnwrap(result["text"] as? String)
        XCTAssertTrue(text.contains("debit acct [BANK_ACCT]"), text)
        XCTAssertFalse(text.contains("12345678"), text)
        XCTAssertFalse(text.contains("! \" %"), text)
    }

    func testForceOCRPutsATextLayerPDFOnTheScanLane() async throws {
        let pdf = try makeTextPDF(name: "doc.pdf")
        let r = await run([pdf.path, "--json", "--force-ocr"])
        XCTAssertEqual(r.code, 0, r.err)
        let result = try XCTUnwrap((try json(r.out)["results"] as? [[String: Any]])?.first)
        XCTAssertEqual((result["pages"] as? [[String: Any]])?.map { $0["lane"] as? String }, ["scan"])
        XCTAssertTrue((result["text"] as? String ?? "").contains("readable text"), r.out)
    }

    /// A locked PDF used to exit 0 with an empty text payload and a fabricated saving in the
    /// ledger. It is an input failure: an error entry, exit 1, and no ledger line at all.
    func testPasswordProtectedPDFIsAnErrorEntryAndWritesNoLedgerLine() async throws {
        let plain = tmp.appendingPathComponent("plain.pdf")
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let ctx = try XCTUnwrap(CGContext(plain as CFURL, mediaBox: &box, nil))
        ctx.beginPDFPage(nil)
        let font = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
        let attr = NSAttributedString(string: "a page with plenty of readable text on it",
                                      attributes: [kCTFontAttributeName as NSAttributedString.Key: font])
        ctx.textPosition = CGPoint(x: 72, y: 700)
        CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
        ctx.endPDFPage()
        ctx.closePDF()

        let locked = tmp.appendingPathComponent("locked.pdf")
        let doc = try XCTUnwrap(PDFDocument(url: plain))
        XCTAssertTrue(doc.write(to: locked, withOptions: [.userPasswordOption: "x", .ownerPasswordOption: "x"]))

        let r = await run(["--json", "--stats", locked.path])
        XCTAssertEqual(r.code, 1, r.out)
        let results = try XCTUnwrap(try json(r.out)["results"] as? [[String: Any]])
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results[0]["file"] as? String, locked.path)
        XCTAssertTrue((try XCTUnwrap(results[0]["error"] as? String)).contains("password-protected"), "\(results[0])")
        XCTAssertNil(results[0]["text"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("ledger.jsonl").path),
                       "a locked PDF must not record a saving")
    }

    /// The spec calls the PDF per-page number an estimate, not a measured saving, so PDFs cannot
    /// share the "image" mode with screenshots. One entry per kind present, in that order.
    func testPDFRunRecordsModePDFAndAMixedRunWritesBothModes() async throws {
        let pdf = try makeTextPDF(name: "doc.pdf")
        let r = await run([pdf.path])
        XCTAssertEqual(r.code, 0, r.err)
        var entries = try ledgerEntries()
        XCTAssertEqual(entries.map { $0["mode"] as? String }, ["pdf"])
        XCTAssertEqual(try XCTUnwrap(entries.first, "no ledger line: \(r.err)")["inputs"] as? Int, 1)

        let png = try makeBlankPNG(name: "blank.png")
        let m = await run([pdf.path, png.path])
        XCTAssertEqual(m.code, 0, m.err)
        entries = try ledgerEntries()
        XCTAssertEqual(entries.map { $0["mode"] as? String }, ["pdf", "pdf", "image"], "a mixed run writes one line per kind")
        // This test needs its PNG, so a cold Vision start can still drop the image line (CHE-326).
        // Fail by name instead of trapping on entries[2].
        guard entries.count == 3 else { return XCTFail("expected 3 ledger lines, got \(entries.count): \(m.err)") }
        XCTAssertEqual(entries[1]["inputs"] as? Int, 1)
        XCTAssertEqual(entries[2]["inputs"] as? Int, 1)
        XCTAssertEqual(entries[2]["image_tokens"] as? Int, 32, "the image line carries only the PNG")
        XCTAssertEqual(entries[1]["image_tokens"] as? Int,
                       Tokens.pdfPage(width: 1224, height: 1584, text: "a page with plenty of readable text on it"))
    }

    /// Output.json used to swallow a serialization failure and print `{}` with exit 0, and a
    /// precondition would die silently in a release build. A payload Foundation cannot serialize is
    /// a runtime failure: a message on stderr and exit 1, at every --json call site.
    func testUnserializableJSONPayloadIsAMessageOnStderrAndExit1() async throws {
        let line = RenderedLine(n: 1, text: "x", bbox: CGRect(x: 1.2, y: 2.4, width: 3, height: 4), confidence: 0.5, fenced: false)
        let payload = CLI.payload([["file": "a.png", "lines": CLI.lineJSON([line], redactor: nil)]], imageTokens: 1, textTokens: 1, redacted: true)
        XCTAssertTrue(try Output.json(payload).contains("\"a.png\""))
        XCTAssertThrowsError(try Output.json(["nan": Double.nan]), "a non-finite number must not become {}")
        XCTAssertThrowsError(try Output.json(["date": Date()]))

        let saved = Output.serialize
        defer { Output.serialize = saved }
        Output.serialize = { _ in throw OutputError(message: "injected") }
        let l = await run(["--ledger", "--json"])
        XCTAssertEqual(l.code, 1, l.err)
        XCTAssertEqual(l.out, "")
        XCTAssertTrue(l.err.hasPrefix("cheapshot: "), l.err)
        XCTAssertTrue(l.err.contains("injected"), l.err)
        let t = await run(["--text", "-", "--json"], stdin: "hello")
        XCTAssertEqual(t.code, 1, t.err)
        XCTAssertTrue(t.err.contains("injected"), t.err)
        let png = try makeBlankPNG(name: "blank.png")
        let i = await run([png.path, "--json", "--no-ledger"])
        XCTAssertEqual(i.code, 1, i.err)
        XCTAssertTrue(i.err.contains("injected"), i.err)
    }

    /// --newest on a directory that cannot be read used to say "no input images" and exit 2, as
    /// if the arguments were wrong. The directory is the failing input: name it, say it could not
    /// be read, exit 1.
    func testNewestOnMissingDirectoryNamesItAndExit1() async throws {
        let dir = tmp.appendingPathComponent("nope").path
        let r = await run(["--newest", dir])
        XCTAssertEqual(r.code, 1, r.err)
        XCTAssertTrue(r.err.contains(dir), r.err)
        XCTAssertTrue(r.err.contains("cannot read directory"), r.err)
        XCTAssertFalse(r.err.contains("no input images"), r.err)
        XCTAssertEqual(r.out, "", "no --json, no envelope")
        // With --json the envelope carries the failure, as it does for a missing file.
        let j = await run(["--json", "--newest", dir])
        XCTAssertEqual(j.code, 1, j.err)
        let results = try XCTUnwrap(try json(j.out)["results"] as? [[String: Any]])
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results[0]["file"] as? String, dir)
        XCTAssertTrue((try XCTUnwrap(results[0]["error"] as? String)).hasPrefix("cannot read directory"), "\(results[0])")
        XCTAssertTrue(j.err.contains("cannot read directory"), j.err)
    }

    /// An empty --newest folder is a readable input with nothing in it, not a usage error: the
    /// arguments were fine. Exit 1 like every other failed input, and name the folder.
    func testNewestOnEmptyDirectoryNamesItAndExit1() async throws {
        let dir = tmp.appendingPathComponent("empty")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let r = await run(["--newest", dir.path])
        XCTAssertEqual(r.code, 1, r.err)
        XCTAssertTrue(r.err.contains("no images or PDFs in \(dir.path)"), r.err)
        XCTAssertEqual(r.out, "", "no --json, no envelope")
        let j = await run(["--json", "--newest", dir.path])
        XCTAssertEqual(j.code, 1, j.err)
        let results = try XCTUnwrap(try json(j.out)["results"] as? [[String: Any]])
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results[0]["file"] as? String, dir.path)
        XCTAssertEqual(results[0]["error"] as? String, "no images or PDFs in \(dir.path)")
        XCTAssertTrue(j.err.contains("no images or PDFs in \(dir.path)"), j.err)
    }

    /// --rules was loaded before the command was dispatched, so --ledger and --version failed on
    /// a bad rules file they never use. Those commands run without touching the redactor.
    func testLedgerAndVersionIgnoreABadRulesFile() async throws {
        let l = await run(["--ledger", "--json", "--rules", "/nonexistent.json"])
        XCTAssertEqual(l.code, 0, l.err)
        XCTAssertEqual(try json(l.out)["runs"] as? Int, 0)
        let v = await run(["--version", "--rules", "/nonexistent.json"])
        XCTAssertEqual(v.code, 0, v.err)
        XCTAssertEqual(v.out, cheapshotVersionForTests + "\n")
    }

    /// --pages was only read by the PDF branch, so `cheapshot --pages 1-2 shot.png` accepted the
    /// flag and ignored it. A page range on a non-PDF input is a usage error.
    func testPagesWithAnImageInputIsAUsageError() async throws {
        let png = try makeBlankPNG(name: "blank.png")
        let r = await run(["--pages", "1-2", png.path])
        XCTAssertEqual(r.code, 2, r.err)
        XCTAssertTrue(r.err.contains("--pages"), r.err)
        XCTAssertTrue(r.err.contains(png.path), r.err)
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("ledger.jsonl").path))
    }

    /// No builtin rule spans a newline, so the earlier lineJSON tests passed against plain per-line
    /// redaction too. A lookbehind that crosses the line break without consuming it is the case
    /// only the join-and-split path gets right: per-line redaction cannot see the previous line.
    func testLineJSONJoinPathRedactsAContextSensitiveRuleThatPerLineCannot() throws {
        let rule = Rule(name: "bearer", pattern: #"(?<=Authorization: Bearer\n)\S+"#)
        let redactor = Redactor(rules: [rule])
        XCTAssertEqual(redactor.redact("Authorization: Bearer\nabc123").text, "Authorization: Bearer\n[BEARER]")
        XCTAssertEqual(redactor.redact("abc123").text, "abc123", "per-line redaction leaves the token in the clear")
        let lines = [RenderedLine(n: 1, text: "Authorization: Bearer", bbox: CGRect(x: 0, y: 0, width: 50, height: 16), confidence: 1, fenced: false),
                     RenderedLine(n: 2, text: "abc123", bbox: CGRect(x: 0, y: 16, width: 50, height: 16), confidence: 1, fenced: false)]
        let out = CLI.lineJSON(lines, redactor: redactor)
        XCTAssertEqual(out.map { $0["n"] as? Int }, [1, 2])
        XCTAssertEqual(out.map { $0["text"] as? String }, ["Authorization: Bearer", "[BEARER]"])
    }

    /// --stats said "image(s)" for a PDF-only run. The noun follows what was actually read.
    func testStatsNounFollowsTheInputKind() async throws {
        let pdf = try makeTextPDF(name: "doc.pdf")
        let p = await run([pdf.path, "--stats", "--no-ledger"])
        XCTAssertEqual(p.code, 0, p.err)
        XCTAssertTrue(p.err.contains("cheapshot: 1 pdf(s)"), p.err)
        let png = try makeBlankPNG(name: "blank.png")
        let i = await run([png.path, "--stats", "--no-ledger"])
        XCTAssertTrue(i.err.contains("cheapshot: 1 image(s)"), i.err)
        let m = await run([pdf.path, png.path, "--stats", "--no-ledger"])
        XCTAssertTrue(m.err.contains("cheapshot: 2 input(s)"), m.err)
        // The noun comes from what was asked for, so a PDF run that fails entirely is still pdf(s).
        let f = await run([tmp.appendingPathComponent("missing.pdf").path, "--stats", "--no-ledger"])
        XCTAssertEqual(f.code, 1)
        XCTAssertTrue(f.err.contains("cheapshot: 0 pdf(s)"), f.err)
    }

    /// Three white frames without ffmpeg, so a video run is deterministic and needs no fixture.
    struct ThreeBlankFrames: FrameSource {
        func frames(of video: URL, maxFrames: Int) throws -> AsyncThrowingStream<VideoFrame, Error> {
            AsyncThrowingStream { c in
                let ctx = CGContext(data: nil, width: 300, height: 150, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 300, height: 150))
                let img = ctx.makeImage()!
                for t in [0.0, 2.0, 3.0] { c.yield(VideoFrame(time: t, image: img)) }
                c.finish()
            }
        }
    }

    struct OCRFailed: Error {}

    /// Drives runVideo through the transcriber seam: a stub frame source and a fake OCR that
    /// answers with distinct text per call, throwing on the call numbers given.
    func runVideo(_ args: [String], failingCalls: Set<Int>) async throws -> (code: Int32, out: String, err: String) {
        final class Box { var out = "", err = "", calls = 0 }
        let box = Box()
        let video = tmp.appendingPathComponent("clip.mp4")
        try Data().write(to: video)
        let opts = try Options.parse(args + ["--video", video.path])
        let io = CLIIO(out: { box.out += $0 }, err: { box.err += $0 }, readStdin: { "" },
                       environment: ["CHEAPSHOT_HOME": tmp.path], home: tmp.path)
        let ocr: VideoTranscriber.OCRFunction = { _, _ in
            box.calls += 1
            if failingCalls.contains(box.calls) { throw OCRFailed() }
            return [RenderedLine(n: 1, text: "screen number \(box.calls)", bbox: CGRect(x: 0, y: 0, width: 100, height: 10), confidence: 1, fenced: false)]
        }
        let code = await CLI.runVideo(opts, path: video.path, redactor: nil, io: io,
                                      transcriber: { o, r in VideoTranscriber(source: ThreeBlankFrames(), dedupe: o.dedupe, minConfidence: o.minConfidence, redactor: r, ocr: ocr) })
        return (code, box.out, box.err)
    }

    /// A frame Vision threw on is out of frameCount and imageTokens, so a run that silently
    /// dropped it under-reported what was skipped. --stats names the failed count when it is
    /// nonzero and --json carries it as failed_frames; a clean run reads exactly as before.
    func testVideoStatsAndJSONReportFailedFrames() async throws {
        let r = try await runVideo(["--json", "--stats", "--no-ledger"], failingCalls: [2])
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertTrue(r.err.contains("cheapshot: 2 scene frames, 1 failed, 2 distinct screens  132 image tokens -> "), r.err)
        let results = try XCTUnwrap(try json(r.out)["results"] as? [[String: Any]])
        XCTAssertEqual(results[0]["frames"] as? Int, 2)
        XCTAssertEqual(results[0]["failed_frames"] as? Int, 1)
        XCTAssertEqual(results[0]["image_tokens"] as? Int, 132)

        let clean = try await runVideo(["--json", "--stats", "--no-ledger"], failingCalls: [])
        XCTAssertEqual(clean.code, 0, clean.err)
        XCTAssertTrue(clean.err.contains("cheapshot: 3 scene frames, 3 distinct screens  198 image tokens -> "), clean.err)
        XCTAssertFalse(clean.err.contains("failed"), clean.err)
        let cleanResults = try XCTUnwrap(try json(clean.out)["results"] as? [[String: Any]])
        XCTAssertEqual(cleanResults[0]["failed_frames"] as? Int, 0)
    }

    /// The video ledger row counts the frames that were read, not the frames extracted: a frame
    /// Vision threw on cost nothing and saved nothing, so it is not an input. Runner passes
    /// frameCount deliberately; this pins it with the ledger on, which the stats test leaves off.
    func testVideoLedgerRowCountsSuccessfulFramesOnly() async throws {
        let r = try await runVideo(["--json"], failingCalls: [2])
        XCTAssertEqual(r.code, 0, r.err)
        let entries = try ledgerEntries()
        XCTAssertEqual(entries.count, 1, "one video row")
        XCTAssertEqual(entries[0]["mode"] as? String, "video")
        XCTAssertEqual(entries[0]["inputs"] as? Int, 2, "two frames were read; the failed one is not an input")
        XCTAssertEqual(entries[0]["image_tokens"] as? Int, 132)
    }

    /// One place computes the saving for every stats line. Zero image tokens is the case a
    /// division would break on; the normal pair pins the floor and the truncated percent.
    func testSavingsHandlesZeroImageTokensAndANormalPair() {
        let zero = CLI.savings(imageTokens: 0, textTokens: 40)
        XCTAssertEqual(zero.saved, 0)
        XCTAssertEqual(zero.pct, 0)
        let normal = CLI.savings(imageTokens: 1550, textTokens: 54)
        XCTAssertEqual(normal.saved, 1496)
        XCTAssertEqual(normal.pct, 96)   // 1496/1550 = 0.965..., truncated
        let negative = CLI.savings(imageTokens: 10, textTokens: 30)
        XCTAssertEqual(negative.saved, 0, "text costing more than the image is not a negative saving")
        XCTAssertEqual(negative.pct, 0)
    }

    /// A PDF is allowed as an exact copy: "<expiry>\t<path>\t<sha256>\t<copy>". An image gets a
    /// stripped copy instead (NOV-117, StripMetadataTests).
    func testAllowAppendsEntry() async throws {
        let doc = tmp.appendingPathComponent("report.pdf"), bytes = Data("%PDF-1.4\nbody\n".utf8)
        try bytes.write(to: doc)
        let r = await run(["allow", doc.path], env: ["TMPDIR": tmp.path], interactive: true)
        XCTAssertEqual(r.code, 0, r.err)
        let body = try String(contentsOf: tmp.appendingPathComponent("grants/allow"), encoding: .utf8)
        let parts = body.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\t").map(String.init)
        XCTAssertEqual(parts.count, 4)
        XCTAssertEqual(parts[1], doc.path)
        XCTAssertEqual(parts[2], SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
        XCTAssertTrue(parts[3].hasPrefix(tmp.appendingPathComponent("grants/allowed/report-allowed-").path) && parts[3].hasSuffix(".pdf"), parts[3])
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: parts[3])), bytes)
        XCTAssertEqual(r.out, "cheapshot: allowed \(doc.path) for 5 minutes\ncheapshot: the agent sees a copy of the whole PDF as it is now, its metadata included: \(parts[3])\n")
        let expiry = try XCTUnwrap(Int(parts[0]))
        let now = Int(Date().timeIntervalSince1970)
        XCTAssert(expiry >= now + 295 && expiry <= now + 305, "expiry \(expiry) is not about 5 minutes from \(now)")

        // A second allow appends, never truncates, and a relative path is made absolute.
        let up = String(repeating: "../", count: FileManager.default.currentDirectoryPath.split(separator: "/").count)
        _ = await run(["allow", up + doc.path.dropFirst()], env: ["TMPDIR": tmp.path], interactive: true)
        let lines = try String(contentsOf: tmp.appendingPathComponent("grants/allow"), encoding: .utf8)
            .split(separator: "\n")
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines[1].contains("\t" + doc.path + "\t"), String(lines[1]))
    }

    /// Only a PDF is copied whole. Anything else under a name `allow` cannot strip is refused, an
    /// image named .pdf above all, since a whole copy would keep its location and camera metadata.
    func testAllowRefusesWhatIsNeitherAnImageNameNorAPDF() async throws {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let png = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, try XCTUnwrap(ctx.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        // The PDF mark after the image's own bytes does not make it a PDF.
        for (name, data) in [("photo.pdf", png as Data), ("both.pdf", png as Data + Data("%PDF-1.4\n".utf8)),
                             ("notes.txt", Data("hello\n".utf8)), ("empty.pdf", Data())] {
            let url = tmp.appendingPathComponent(name)
            try data.write(to: url)
            let r = await run(["allow", url.path], env: ["TMPDIR": tmp.path], interactive: true)
            XCTAssertEqual(r.code, 1, name)
            XCTAssertTrue(r.err.contains("nothing was allowed. Give an image by a name that ends in its type"), r.err)
        }
        let missing = await run(["allow", tmp.path + "/none.pdf"], env: ["TMPDIR": tmp.path], interactive: true)
        XCTAssertEqual(missing.err, "cheapshot: allow: no such file; nothing was allowed\n")
        // A PDF that cannot be opened is not told to change its name.
        let shut = tmp.appendingPathComponent("shut.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: shut)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: shut.path)
        let closed = await run(["allow", shut.path], env: ["TMPDIR": tmp.path], interactive: true)
        XCTAssertEqual(closed.code, 1)
        XCTAssertTrue(closed.err.hasSuffix("nothing was allowed\n"), closed.err)
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("grants/allow").path))
        // A few bytes before the header are common, and such a file is still a PDF.
        let late = tmp.appendingPathComponent("late.pdf")
        try Data("\r\n\r\n%PDF-1.4\n".utf8).write(to: late)
        let r = await run(["allow", late.path], env: ["TMPDIR": tmp.path], interactive: true)
        XCTAssertEqual(r.code, 0, r.err)
    }

    /// The by-mode split must reconcile with the flat totals in the same payload, and must obey
    /// the same day window. A row that does not add up is worse than no row.
    func testLedgerByModeJSONSplitsAndReconciles() async throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        try ledger.append(LedgerEntry(ts: "2020-01-01T00:00:00Z", mode: "pdf", inputs: 1, imageTokens: 900, textTokens: 100, redactions: 0))
        try ledger.append(LedgerEntry(mode: "video", inputs: 70, imageTokens: 90_000, textTokens: 8_000, redactions: 9))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 1000, textTokens: 100, redactions: 2))

        let r = await run(["--ledger", "--json", "--by-mode"])
        XCTAssertEqual(r.code, 0)
        let o = try json(r.out)
        let modes = try XCTUnwrap(o["modes"] as? [[String: Any]])
        XCTAssertEqual(modes.map { $0["mode"] as? String }, ["video", "image", "pdf"])
        XCTAssertEqual(modes.reduce(0) { $0 + ($1["saved"] as? Int ?? 0) }, o["saved"] as? Int)
        XCTAssertEqual(modes.reduce(0) { $0 + ($1["runs"] as? Int ?? 0) }, o["runs"] as? Int)
        XCTAssertEqual(modes[0]["inputs"] as? Int, 70)
        XCTAssertEqual(modes[0]["percent"] as? Int, 91)

        let windowed = await run(["--ledger", "--json", "--by-mode", "--days", "7"])
        let wm = try XCTUnwrap(try json(windowed.out)["modes"] as? [[String: Any]])
        XCTAssertEqual(wm.map { $0["mode"] as? String }, ["video", "image"], "the 2020 pdf row is outside the window")

        // Without the flag the key is absent, so an existing parser sees no change.
        let flat = await run(["--ledger", "--json"])
        XCTAssertNil(try json(flat.out)["modes"])
    }

    func testLedgerByModeTextTable() async throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        try ledger.append(LedgerEntry(mode: "video", inputs: 70, imageTokens: 90_000, textTokens: 8_000, redactions: 9))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 1000, textTokens: 100, redactions: 2))
        let r = await run(["--ledger", "--by-mode"])
        XCTAssertEqual(r.code, 0)
        XCTAssertTrue(r.out.contains("by mode"), r.out)
        XCTAssertTrue(r.out.contains("video"), r.out)
        XCTAssertTrue(r.out.contains("TOTAL"), r.out)
        XCTAssertTrue(r.out.contains("82900"), r.out)
    }

    /// --by-session must group on the recorded id, keep untagged runs as JSON null rather than a
    /// display string, and reconcile with the flat totals in the same payload.
    func testLedgerBySessionJSON() async throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        try ledger.append(LedgerEntry(mode: "video", inputs: 70, imageTokens: 90_000, textTokens: 8_000, redactions: 9, session: "sess-a"))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 1000, textTokens: 100, redactions: 2, session: "sess-a"))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 300, textTokens: 100, redactions: 0))

        let r = await run(["--ledger", "--json", "--by-session"])
        XCTAssertEqual(r.code, 0)
        let o = try json(r.out)
        let rows = try XCTUnwrap(o["sessions"] as? [[String: Any]])
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0]["session"] as? String, "sess-a")
        XCTAssertEqual(rows[0]["runs"] as? Int, 2)
        XCTAssertTrue(rows[1]["session"] is NSNull, "an untagged group is null, not a label")
        XCTAssertEqual(rows.reduce(0) { $0 + ($1["saved"] as? Int ?? 0) }, o["saved"] as? Int)

        // Both splits can be asked for at once and stay independent.
        let both = await run(["--ledger", "--json", "--by-mode", "--by-session"])
        let bo = try json(both.out)
        XCTAssertNotNil(bo["modes"]); XCTAssertNotNil(bo["sessions"])

        // Absent without the flag, so an existing parser sees no change.
        let flat = await run(["--ledger", "--json"])
        XCTAssertNil(try json(flat.out)["sessions"])
    }

    /// The whole point of the flag: a run tagged with --session carries the id onto its ledger
    /// line, and an untagged run writes no session key at all.
    ///
    /// Both session tests read a text-layer PDF, not an image: the text lane never calls Vision,
    /// so a cold Vision start (25 to 41 s, over `OCR.readBudget`) on a busy runner cannot fail the
    /// run and leave the ledger empty. That is how this test's sibling once crashed on entries[0].
    func testSessionFlagIsRecordedOnTheLedgerLine() async throws {
        let pdf = try makeTextPDF(name: "doc.pdf")
        let tagged = await run([pdf.path, "--session", "abc-123"])
        XCTAssertEqual(tagged.code, 0, tagged.err)
        let untagged = await run([pdf.path])
        XCTAssertEqual(untagged.code, 0, untagged.err)
        let entries = try ledgerEntries()
        // Stop on a wrong count, so first and second never alias the one line that was written.
        guard entries.count == 2 else {
            return XCTFail("expected 2 ledger lines, got \(entries.count): \(tagged.err)\(untagged.err)")
        }
        let first = entries[0], second = entries[1]
        XCTAssertEqual(first["mode"] as? String, "pdf", "the text lane, so no Vision read")
        XCTAssertEqual(second["mode"] as? String, "pdf", "the text lane, so no Vision read")
        XCTAssertEqual(first["session"] as? String, "abc-123")
        XCTAssertNil(second["session"])
    }

    /// An empty --session is unset: no key on the line, the same as no flag.
    func testEmptySessionFlagWritesNoKey() async throws {
        let pdf = try makeTextPDF(name: "doc.pdf")
        let r = await run([pdf.path, "--session", ""])
        XCTAssertEqual(r.code, 0, r.err)
        let entries = try ledgerEntries()
        XCTAssertEqual(entries.count, 1)
        let entry = try XCTUnwrap(entries.first, "no ledger line: \(r.err)")
        XCTAssertEqual(entry["mode"] as? String, "pdf", "the text lane, so no Vision read")
        XCTAssertNil(entry["session"])
    }

    func testLedgerBySessionTextTable() async throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        try ledger.append(LedgerEntry(mode: "video", inputs: 70, imageTokens: 90_000, textTokens: 8_000, redactions: 9, session: "sess-a"))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 300, textTokens: 100, redactions: 0))
        let r = await run(["--ledger", "--by-session"])
        XCTAssertEqual(r.code, 0)
        XCTAssertTrue(r.out.contains("by session"), r.out)
        XCTAssertTrue(r.out.contains("sess-a"), r.out)
        XCTAssertTrue(r.out.contains("(untagged)"), r.out)
        XCTAssertTrue(r.out.contains("TOTAL"), r.out)
    }

    func testLedgerDaysWindow() async throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        try ledger.append(LedgerEntry(ts: "2020-01-01T00:00:00Z", mode: "image", inputs: 1, imageTokens: 1000, textTokens: 100, redactions: 0))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 500, textTokens: 50, redactions: 1))
        let all = await run(["--ledger", "--json"])
        let windowed = await run(["--ledger", "--json", "--days", "7"])
        XCTAssertEqual(try json(all.out)["saved"] as? Int, 1350)
        XCTAssertNil(try json(all.out)["window_days"])
        XCTAssertEqual(try json(windowed.out)["saved"] as? Int, 450)
        XCTAssertEqual(try json(windowed.out)["window_days"] as? Int, 7)
        XCTAssertEqual(try json(windowed.out)["runs"] as? Int, 1)
    }

    func testHelpAndVersion() async {
        let h = await run([])
        XCTAssertEqual(h.code, 0)
        XCTAssertTrue(h.out.contains("USAGE"))
        let v = await run(["--version"])
        XCTAssertEqual(v.out, cheapshotVersionForTests + "\n")
    }

    // MARK: - Fleet #290 items 3 and 4

    /// Item 3: an agent's shell tool has no terminal, so the model cannot approve its own raw access.
    func testAllowRefusedWithoutATerminal() async throws {
        let r = await run(["allow", "/tmp/shot.png"], env: ["TMPDIR": tmp.path], interactive: false)
        XCTAssertEqual(r.code, 2)
        XCTAssertTrue(r.err.contains("must be run by a person in a terminal"), r.err)
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("grants/allow").path),
                       "a refused allow must not create the allow file")
    }

    /// Item 4: the hook records a pass-through as a zero-token line with a reason and no path.
    func testNotePassthroughWritesAReasonLine() async throws {
        let r = await run(["--note-passthrough", "allow"])
        XCTAssertEqual(r.code, 0)
        let lines = try ledgerEntries()
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines[0]["mode"] as? String, "passthrough")
        XCTAssertEqual(lines[0]["passthrough_reason"] as? String, "allow")
        XCTAssertEqual(lines[0]["image_tokens"] as? Int, 0)
        XCTAssertNil(lines[0]["raw"])
    }

    func testNotePassthroughRejectsUnknownReasons() async throws {
        for args in [["--note-passthrough"], ["--note-passthrough", "/tmp/shot.png"], ["--note-passthrough", "allow", "x"]] {
            let r = await run(args)
            XCTAssertEqual(r.code, 2, "\(args)")
        }
        XCTAssertEqual(try ledgerEntries().count, 0)
    }

    /// Item 4: a --raw run is marked raw in the ledger; a redacted run carries no raw key at all.
    func testRecordMarksRawRuns() throws {
        let io = CLIIO(out: { _ in }, err: { _ in }, readStdin: { "" },
                       environment: ["CHEAPSHOT_HOME": tmp.path], home: tmp.path)
        let entry = LedgerEntry(mode: "image", inputs: 1, imageTokens: 100, textTokens: 10, redactions: 0)
        CLI.record(entry, try Options.parse(["--raw", "a.png"]), io)
        CLI.record(entry, try Options.parse(["a.png"]), io)
        let lines = try ledgerEntries()
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0]["raw"] as? Bool, true)
        XCTAssertNil(lines[1]["raw"])
    }

    /// Item 4: custom rules reach runs that never pass --rules (the Read hook, the MCP server).
    func testRulesFromEnvironmentApply() async throws {
        let rules = tmp.appendingPathComponent("env-rules.json")
        try #"[{"name":"ticket","pattern":"\\bINT-\\d{6}\\b"}]"#.write(to: rules, atomically: true, encoding: .utf8)
        let r = await run(["--text", "-"], stdin: "INT-123456", env: ["CHEAPSHOT_RULES": rules.path])
        XCTAssertEqual(r.out, "[TICKET]\n")
    }

    func testDefaultRulesFileNextToTheLedgerApplies() async throws {
        let home = tmp.appendingPathComponent("home-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try #"[{"name":"ticket","pattern":"\\bINT-\\d{6}\\b"}]"#.write(to: home.appendingPathComponent("rules.json"), atomically: true, encoding: .utf8)
        let r = await run(["--text", "-"], stdin: "INT-123456", env: ["CHEAPSHOT_HOME": home.path])
        XCTAssertEqual(r.out, "[TICKET]\n")
        // --rules still wins over the default file.
        let other = tmp.appendingPathComponent("other.json")
        try #"[{"name":"other","pattern":"INT"}]"#.write(to: other, atomically: true, encoding: .utf8)
        let r2 = await run(["--rules", other.path, "--text", "-"], stdin: "INT-123456", env: ["CHEAPSHOT_HOME": home.path])
        XCTAssertEqual(r2.out, "[OTHER]-123456\n")
    }

    /// A broken default rules.json stops the run: exit 2, nothing printed, and one stderr line
    /// that names the file and the reason. It used to warn and read with the built-in rules
    /// alone, so one typo dropped every custom rule, and the warning went to stderr, which the
    /// Read hook and the MCP server do not show. The line opens the way both hooks look for
    /// (RuleFileErrorTextTests), so they deny with it.
    func testBrokenDefaultRulesFileIsAnErrorThatNamesTheFile() async throws {
        let home = tmp.appendingPathComponent("home-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try "not json".write(to: home.appendingPathComponent("rules.json"), atomically: true, encoding: .utf8)
        let r = await run(["--text", "-"], stdin: "mail me at a@b.co", env: ["CHEAPSHOT_HOME": home.path])
        XCTAssertEqual(r.code, 2)
        XCTAssertEqual(r.out, "", "nothing is printed, redacted or not")
        XCTAssertTrue(r.err.hasPrefix("cheapshot: rules file /"), r.err)
        XCTAssertTrue(r.err.contains("/rules.json must be a JSON array of "), r.err)
        XCTAssertFalse(r.err.contains("warning"), r.err)
        XCTAssertEqual(r.err.split(separator: "\n").count, 1, r.err)
        // --list-rules loads the same file, so it says the same.
        let list = await run(["--list-rules"], env: ["CHEAPSHOT_HOME": home.path])
        XCTAssertEqual(list.code, 2)
        XCTAssertTrue(list.err.contains("/rules.json must be a JSON array of "), list.err)
        // A file named on purpose stays fatal, with the text it always had (the caller typed the path).
        let named = await run(["--text", "-"], stdin: "x", env: ["CHEAPSHOT_HOME": home.path,
                                                                 "CHEAPSHOT_RULES": home.appendingPathComponent("rules.json").path])
        XCTAssertEqual(named.code, 2)
        XCTAssertTrue(named.err.hasPrefix("cheapshot: rules file must be a JSON array of "), named.err)
    }

    /// Redaction off runs no rule and loads no rules file (`makeRedactor`), so a broken default
    /// file does not stop a --raw read. Help and version do not load it either.
    func testBrokenDefaultRulesFileDoesNotStopARawRead() async throws {
        let home = tmp.appendingPathComponent("home-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try "not json".write(to: home.appendingPathComponent("rules.json"), atomically: true, encoding: .utf8)
        let raw = await run(["--raw", "--text", "-"], stdin: "mail me at a@b.co", env: ["CHEAPSHOT_HOME": home.path])
        XCTAssertEqual(raw.code, 0, raw.err)
        XCTAssertEqual(raw.out, "mail me at a@b.co\n")
        XCTAssertFalse(raw.err.contains("rules file"), raw.err)
        for args in [["--help"], ["--version"]] {
            let r = await run(args, env: ["CHEAPSHOT_HOME": home.path])
            XCTAssertEqual(r.code, 0, "\(args): \(r.err)")
            XCTAssertFalse(r.err.contains("rules file"), "\(args): \(r.err)")
        }
    }

    /// `cheapshot redaction off` (RedactionSwitch) beats the rules file: a read then loads no rules
    /// file, as with --raw, so a broken default file does not stop it. `mask` does not follow the
    /// switch, so it still loads the file and stops on it: it hides or it fails. --list-rules
    /// still prints the file's error.
    func testBrokenDefaultRulesFileDoesNotStopAReadWithRedactionSwitchedOff() async throws {
        let home = tmp.appendingPathComponent("home-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try "not json".write(to: home.appendingPathComponent("rules.json"), atomically: true, encoding: .utf8)
        let env = ["CHEAPSHOT_HOME": home.path]
        _ = try RedactionSwitch.turnOff(environment: env, home: tmp.path)
        let read = await run(["--text", "-"], stdin: "mail me at a@b.co", env: env)
        XCTAssertEqual(read.code, 0, read.err)
        XCTAssertEqual(read.out, "mail me at a@b.co\n")
        XCTAssertFalse(read.err.contains("rules file"), read.err)
        XCTAssertTrue(read.err.contains("redaction is OFF"), read.err)
        let mask = await run(["mask", home.appendingPathComponent("none.png").path], env: env)
        XCTAssertEqual(mask.code, 2, mask.err)
        XCTAssertTrue(mask.err.hasPrefix("cheapshot: rules file /"), mask.err)
        XCTAssertFalse(mask.err.contains("redaction is OFF"), mask.err)
        let list = await run(["--list-rules"], env: env)
        XCTAssertEqual(list.code, 2)
        XCTAssertTrue(list.err.hasPrefix("cheapshot: rules file /"), list.err)
    }

    func testNamedRulesFileThatIsMissingIsAUsageError() async {
        let r = await run(["--text", "-"], stdin: "x", env: ["CHEAPSHOT_RULES": "/nonexistent-cheapshot-rules.json"])
        XCTAssertEqual(r.code, 2)
    }

    /// Item 4: pass-throughs and raw runs show up in --ledger --json, and do not dilute the savings.
    func testLedgerJSONCountsRawRunsAndPassthroughs() async throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 1000, textTokens: 100, redactions: 0))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 1000, textTokens: 100, redactions: 0, raw: true))
        try ledger.append(.passthrough(reason: "error"))
        let o = try json(await run(["--ledger", "--json"]).out)
        XCTAssertEqual(o["runs"] as? Int, 2)
        XCTAssertEqual(o["raw_runs"] as? Int, 1)
        XCTAssertEqual(o["passthroughs"] as? Int, 1)
        XCTAssertEqual(o["percent"] as? Int, 90)
    }
}

let cheapshotVersionForTests = cheapshotVersion
