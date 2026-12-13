import XCTest
@testable import CheapshotCLI

/// `--text -` decodes stdin the way the file lane decodes a file (CHE-357): UTF-8, or UTF-16 with
/// a byte order mark. Before, stdin was read as UTF-8 only and anything else became "" with exit 0,
/// so a UTF-16 paste (PowerShell's default pipe encoding) printed nothing and looked clean.
final class StdinDecodeTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cheapshot-stdin-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    /// Runs the CLI with raw stdin bytes, the way the real binary sees a pipe.
    func run(_ args: [String], bytes: Data) async -> (code: Int32, out: String, err: String) {
        final class Box { var out = "", err = "" }
        let box = Box()
        let io = CLIIO(out: { box.out += $0 }, err: { box.err += $0 }, readStdin: { "" },
                       environment: ["CHEAPSHOT_HOME": tmp.path], home: tmp.path,
                       readStdinData: { bytes })
        let code = await CLI.run(arguments: args, io: io)
        return (code, box.out, box.err)
    }

    let sample = "mail me at a@b.co"

    func utf16(_ s: String, bigEndian: Bool) -> Data {
        var d = Data(bigEndian ? [0xFE, 0xFF] : [0xFF, 0xFE])
        d.append(s.data(using: bigEndian ? .utf16BigEndian : .utf16LittleEndian)!)
        return d
    }

    func testUTF16LEWithMarkIsDecodedAndRedacted() async {
        let r = await run(["--text", "-"], bytes: utf16(sample, bigEndian: false))
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertTrue(r.out.contains("mail me at"), "UTF-16LE stdin read as empty: \(r.out.debugDescription)")
        XCTAssertFalse(r.out.contains("a@b.co"), "the address was not redacted: \(r.out)")
    }

    func testUTF16BEWithMarkIsDecodedAndRedacted() async {
        let r = await run(["--text", "-"], bytes: utf16(sample, bigEndian: true))
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertTrue(r.out.contains("mail me at"), "UTF-16BE stdin read as empty: \(r.out.debugDescription)")
        XCTAssertFalse(r.out.contains("a@b.co"))
    }

    func testUnmarkedUTF16RefusesFileAndStdinWithoutOutput() async throws {
        // Markup files read by name decode through the same reader (Neon review of CHE-480).
        for name in ["sample.txt", "sample.rtf", "sample.html", "sample.xml"] {
        let file = tmp.appendingPathComponent(name)
        for encoding in [String.Encoding.utf16LittleEndian, .utf16BigEndian] {
            let bytes = try XCTUnwrap("sample text".data(using: encoding))
            try bytes.write(to: file)
            let expected = [
                (["--text", "-"], "cannot read stdin: expected NUL-free UTF-8"),
                (["--text", file.path], "cannot read \(file.path): expected NUL-free UTF-8"),
                ([file.path], "cannot read text")
            ]
            for (args, message) in expected {
                let r = await run(args, bytes: bytes)
                XCTAssertEqual(r.code, 1, r.err)
                XCTAssertEqual(r.out, "")
                XCTAssertTrue(r.err.contains(message), "\(name) \(args): \(r.err)")
            }
        }
        }
    }

    /// An embedder that hands in a String (no byte reader) gets the NUL refusal too.
    func testAStringStdinWithANULIsRefused() async {
        final class Box { var out = "", err = "" }
        let box = Box()
        let io = CLIIO(out: { box.out += $0 }, err: { box.err += $0 },
                       readStdin: { "a\u{0}@\u{0}b\u{0}.\u{0}c\u{0}o\u{0}" },
                       environment: ["CHEAPSHOT_HOME": tmp.path], home: tmp.path)
        let code = await CLI.run(arguments: ["--text", "-"], io: io)
        XCTAssertEqual(code, 1, box.err)
        XCTAssertEqual(box.out, "")
        XCTAssertTrue(box.err.contains("cannot read stdin: expected NUL-free UTF-8"), box.err)
    }

    func testUTF8StillWorks() async {
        let r = await run(["--text", "-"], bytes: Data(sample.utf8))
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertTrue(r.out.contains("mail me at"))
        XCTAssertFalse(r.out.contains("a@b.co"))
    }

    func testEmptyStdinIsEmptyTextNotAnError() async {
        let r = await run(["--text", "-"], bytes: Data())
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertEqual(r.out, "\n")
    }

    /// Bytes no decoder accepts fail loudly, like an unreadable file, instead of printing "".
    func testUndecodableStdinIsAnError() async {
        let r = await run(["--text", "-"], bytes: Data([0x61, 0xC3, 0x28, 0x62]))   // lone UTF-8 lead byte
        XCTAssertEqual(r.code, 1)
        XCTAssertEqual(r.out, "")
        XCTAssertTrue(r.err.contains("cannot read stdin"), r.err)
    }

    func testUndecodableStdinIsAJSONErrorWithJSON() async throws {
        let r = await run(["--text", "-", "--json"], bytes: Data([0xFF, 0xFE, 0x00, 0x00, 0x61, 0x00, 0x00, 0x00]))  // UTF-32LE mark
        XCTAssertEqual(r.code, 1)
        let obj = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(r.out.utf8)) as? [String: Any])
        let results = try XCTUnwrap(obj["results"] as? [[String: Any]])
        XCTAssertEqual(results.first?["file"] as? String, "-")
        XCTAssertEqual(results.first?["error"] as? String, "cannot read")
    }

    /// A stdin read error (closed stdin, a directory on stdin) is a clean failure, not an abort.
    func testStdinReadErrorIsAnErrorNotACrash() async throws {
        struct ReadFailed: Error {}
        final class Box { var out = "", err = "" }
        let box = Box()
        let io = CLIIO(out: { box.out += $0 }, err: { box.err += $0 }, readStdin: { "" },
                       environment: ["CHEAPSHOT_HOME": tmp.path], home: tmp.path,
                       readStdinData: { throw ReadFailed() })
        let code = await CLI.run(arguments: ["--text", "-", "--json"], io: io)
        XCTAssertEqual(code, 1)
        XCTAssertTrue(box.err.contains("cannot read stdin"), box.err)
        let obj = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(box.out.utf8)) as? [String: Any])
        let results = try XCTUnwrap(obj["results"] as? [[String: Any]])
        XCTAssertEqual(results.first?["error"] as? String, "cannot read")
    }

    /// Overriding readStdin on a copy of the standard io drops the raw reader, so the String wins.
    func testOverridingReadStdinOnACopyOfStandardUsesIt() {
        var io = CLIIO.standard
        XCTAssertNotNil(io.readStdinData)
        io.readStdin = { "text" }
        XCTAssertNil(io.readStdinData)
    }

    /// The real binary's io reads raw bytes, so the decode above applies to an actual pipe.
    func testStandardIOReadsRawBytes() {
        XCTAssertNotNil(CLIIO.standard.readStdinData)
    }
}
