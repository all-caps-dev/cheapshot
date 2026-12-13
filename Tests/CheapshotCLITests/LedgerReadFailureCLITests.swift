import XCTest
@testable import CheapshotCLI
@testable import CheapshotPortable

/// Closes items 5 and 15 in docs/analysis/test-gaps-cli-options.md.
///
/// Item 5: `--ledger` reads the ledger with a strict UTF-8 decode, so a ledger holding bytes that
/// are not UTF-8 throws out of `Ledger.summary` and lands in the catch that closes the ledger branch in Runner.swift.
/// The existing test reaches that catch only through an injected JSON serialize failure; no test
/// makes the ledger read itself fail. These tests write a temp ledger only, never the real one.
///
/// Item 15: `--text -` tells a decode failure apart from a plain stdin read error, but the existing
/// test asserts only the "cannot read stdin" prefix. These tests pin the full line, suffix included.
final class LedgerReadFailureCLITests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cheapshot-ledger-read-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    /// Runs the CLI with a temp home, so every ledger read and write stays under `tmp`.
    func run(_ args: [String], bytes: Data? = nil, readError: Error? = nil) async -> (code: Int32, out: String, err: String) {
        final class Box { var out = "", err = "" }
        let box = Box()
        let io = CLIIO(out: { box.out += $0 }, err: { box.err += $0 }, readStdin: { "" },
                       environment: ["CHEAPSHOT_HOME": tmp.path], home: tmp.path,
                       readStdinData: {
                           if let readError = readError { throw readError }
                           return bytes ?? Data()
                       })
        let code = await CLI.run(arguments: args, io: io)
        return (code, box.out, box.err)
    }

    func ledgerURL() -> URL {
        tmp.appendingPathComponent("ledger.jsonl")
    }

    /// One `cheapshot: <detail>` line with a non-empty detail, not just the prefix.
    func assertOneErrorLine(_ err: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(err.hasPrefix("cheapshot: "), err, file: file, line: line)
        XCTAssertTrue(err.hasSuffix("\n"), err, file: file, line: line)
        XCTAssertEqual(err.split(separator: "\n").count, 1, err, file: file, line: line)
        XCTAssertFalse(err.dropFirst("cheapshot: ".count).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, err, file: file, line: line)
    }

    /// The environment above resolves to this exact temp file, so nothing outside `tmp` is read.
    func testLedgerResolvesToTheTempFile() {
        let resolved = Ledger.resolveURL(environment: ["CHEAPSHOT_HOME": tmp.path], home: tmp.path)
        XCTAssertEqual(resolved.path, ledgerURL().path)
    }

    /// One valid JSON line, then bytes no UTF-8 decoder accepts. The strict read throws, the runner
    /// prints one `cheapshot:` line and exits 1 instead of reporting an empty ledger.
    func testNonUTF8LedgerExits1WithCheapshotPrefix() async throws {
        var data = Data(#"{"ts":"2026-01-01T00:00:00Z","mode":"image","inputs":1,"image_tokens":10,"text_tokens":2,"redactions":0}"#.utf8)
        data.append(0x0A)
        data.append(contentsOf: [0x80, 0x81])   // continuation bytes with no lead byte
        try data.write(to: ledgerURL())

        let r = await run(["--ledger"])
        XCTAssertEqual(r.code, 1, r.err)
        XCTAssertEqual(r.out, "", "no --json, so no summary envelope")
        assertOneErrorLine(r.err)
        XCTAssertFalse(r.err.contains("runs"), "a failed read must not print a summary: \(r.err)")
        // The read fails, it does not rewrite or truncate the ledger.
        XCTAssertEqual(try Data(contentsOf: ledgerURL()), data)
    }

    /// With --json the same failure is still the error line and exit 1, not a `{}` envelope.
    func testNonUTF8LedgerWithJSONStillExits1() async throws {
        try Data([0x7B, 0xFF, 0x7D]).write(to: ledgerURL())   // `{`, an invalid byte, `}`
        let r = await run(["--ledger", "--json"])
        XCTAssertEqual(r.code, 1, r.err)
        XCTAssertEqual(r.out, "")
        assertOneErrorLine(r.err)
    }

    /// A directory at the ledger path exists but cannot be read as text, the other way to make the
    /// strict read throw without injecting anything.
    func testLedgerPathThatIsADirectoryExits1() async throws {
        try FileManager.default.createDirectory(at: ledgerURL(), withIntermediateDirectories: true)
        let r = await run(["--ledger"])
        XCTAssertEqual(r.code, 1, r.err)
        XCTAssertEqual(r.out, "")
        assertOneErrorLine(r.err)
    }

    /// Bytes no decoder accepts print the full decode line, suffix included (the stdin branch of Runner.runText).
    func testUndecodableStdinPrintsTheFullDecodeSuffix() async {
        let r = await run(["--text", "-"], bytes: Data([0x61, 0xC3, 0x28, 0x62]))   // lone UTF-8 lead byte
        XCTAssertEqual(r.code, 1)
        XCTAssertEqual(r.out, "")
        XCTAssertEqual(r.err, "cheapshot: cannot read stdin: expected NUL-free UTF-8 or UTF-16 with a byte order mark\n")
    }

    /// A stdin read error keeps the plain message, with no decode suffix, so the two cases stay
    /// distinguishable (the stdin branch of Runner.runText).
    func testStdinReadErrorKeepsThePlainMessage() async {
        struct ReadFailed: Error {}
        let r = await run(["--text", "-"], readError: ReadFailed())
        XCTAssertEqual(r.code, 1)
        XCTAssertEqual(r.out, "")
        XCTAssertEqual(r.err, "cheapshot: cannot read stdin\n")
    }
}
