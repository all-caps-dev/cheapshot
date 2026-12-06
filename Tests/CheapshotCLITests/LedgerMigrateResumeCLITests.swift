import XCTest
@testable import CheapshotCLI
@testable import CheapshotPortable

/// CHE-332: `--ledger --migrate` after an import that stopped before its marker finishes it, and
/// says how many lines it found already there and how many TSV lines it could not parse.
final class LedgerMigrateResumeCLITests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ledger-migrate-cli-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    func run(_ args: [String]) async -> (code: Int32, out: String, err: String) {
        final class Box { var out = "", err = "" }
        let box = Box()
        let io = CLIIO(out: { box.out += $0 }, err: { box.err += $0 }, readStdin: { "" },
                       environment: ["CHEAPSHOT_HOME": tmp.path], home: tmp.path)
        let code = await CLI.run(arguments: args, io: io)
        return (code, box.out, box.err)
    }

    func testRerunAfterAPartialImportNamesTheSkippedAndDroppedLines() async throws {
        let tsv = tmp.appendingPathComponent(".claude/cheapshot-ledger")
        try FileManager.default.createDirectory(at: tsv, withIntermediateDirectories: true)
        try "2026-09-08T01:05:35Z\timage\t1\t1550\t54\t1496\t10\n2026-09-08T02:00:00Z\tvideo\t12\t2000\t500\t1500\t0\nshort\tline\n"
            .write(to: tsv.appendingPathComponent("20260908.tsv"), atomically: true, encoding: .utf8)
        // The earlier import wrote its first row and stopped with no marker.
        try Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
            .append(LedgerEntry(ts: "2026-09-08T01:05:35Z", mode: "image", inputs: 1, imageTokens: 1550, textTokens: 54, redactions: 10))

        let r = await run(["--ledger", "--migrate"])
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertTrue(r.out.contains("imported 1 ledger line(s)"), r.out)
        XCTAssertTrue(r.out.contains("1 line(s) matched lines already in the ledger"), r.out)
        XCTAssertTrue(r.out.contains("1 TSV line(s) did not parse"), r.out)
        XCTAssertFalse(r.out.contains("nothing marked"), r.out)

        let again = await run(["--ledger", "--migrate"])
        XCTAssertTrue(again.out.contains("already migrated"), again.out)
    }

    /// Every row was already there (only the marker write had failed): the rerun imports 0 but
    /// writes the marker, so it must not say "nothing marked".
    func testRerunWithEveryRowPresentWritesTheMarker() async throws {
        let tsv = tmp.appendingPathComponent(".claude/cheapshot-ledger")
        try FileManager.default.createDirectory(at: tsv, withIntermediateDirectories: true)
        try "2026-09-08T01:05:35Z\timage\t1\t1550\t54\t1496\t10\n"
            .write(to: tsv.appendingPathComponent("20260908.tsv"), atomically: true, encoding: .utf8)
        try Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
            .append(LedgerEntry(ts: "2026-09-08T01:05:35Z", mode: "image", inputs: 1, imageTokens: 1550, textTokens: 54, redactions: 10))

        let r = await run(["--ledger", "--migrate"])
        XCTAssertTrue(r.out.contains("imported 0"), r.out)
        XCTAssertTrue(r.out.contains("1 line(s) matched lines already in the ledger"), r.out)
        XCTAssertFalse(r.out.contains("nothing marked"), r.out)
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("migrated-tsv.json").path))
    }

    /// Every TSV line is unparsable: say none parsed, not "no TSV lines found".
    func testEveryLineUnparsableSaysNoneParsed() async throws {
        let tsv = tmp.appendingPathComponent(".claude/cheapshot-ledger")
        try FileManager.default.createDirectory(at: tsv, withIntermediateDirectories: true)
        try "short\tline\nalso\tshort\n".write(to: tsv.appendingPathComponent("20260908.tsv"), atomically: true, encoding: .utf8)

        let r = await run(["--ledger", "--migrate"])
        XCTAssertTrue(r.out.contains("2 TSV line(s) did not parse"), r.out)
        XCTAssertTrue(r.out.contains("no TSV line in"), r.out)
        XCTAssertFalse(r.out.contains("no TSV lines found"), r.out)
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("migrated-tsv.json").path))
    }
}
