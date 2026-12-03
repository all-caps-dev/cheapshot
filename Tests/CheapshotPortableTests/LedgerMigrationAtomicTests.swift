import XCTest
@testable import CheapshotPortable

/// CHE-246: migrate decoded and appended one file at a time, so a file that failed to decode threw
/// after the earlier files' lines were already in ledger.jsonl and with no marker written. The rerun
/// after the fix imported those lines again. Every file is now decoded and parsed before the first
/// append, so the import is all or nothing.
final class LedgerMigrationAtomicTests: XCTestCase {
    var tmp: URL!
    var tsv: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ledger-migrate-atomic-\(UUID().uuidString)")
        tsv = tmp.appendingPathComponent("tsv")
        try FileManager.default.createDirectory(at: tsv, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    private static let goodFile = "2026-09-08T01:05:35Z\timage\t1\t1550\t54\t1496\t10\n2026-09-08T02:00:00Z\tvideo\t12\t2000\t500\t1500\t0\n"
    private static let fixedFile = "2026-09-09T01:00:00Z\timage\t2\t100\t10\t90\t1\n"

    func testUTF16FileLeavesNothingImportedAndARerunAfterTheFixDoesNotDuplicate() throws {
        try Self.goodFile.write(to: tsv.appendingPathComponent("20260908.tsv"), atomically: true, encoding: .utf8)
        // Windows PowerShell 5.1 writes UTF-16LE with an FF FE BOM by default. Written as bytes so
        // the file genuinely fails to decode as UTF-8, which the task keeps as a throw.
        var bad = Data([0xFF, 0xFE])
        bad.append(Self.fixedFile.data(using: .utf16LittleEndian)!)
        try bad.write(to: tsv.appendingPathComponent("20260909.tsv"))

        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        XCTAssertThrowsError(try ledger.migrate(fromTSVDirectory: tsv), "a non-UTF-8 file must still throw")
        XCTAssertEqual(try ledger.entries().count, 0, "nothing from the good file may be imported")
        XCTAssertFalse(FileManager.default.fileExists(atPath: ledger.migrationMarker.path),
                       "a failed migrate writes no marker")

        // The user rewrites the file as UTF-8 with the same line.
        try Self.fixedFile.write(to: tsv.appendingPathComponent("20260909.tsv"), atomically: true, encoding: .utf8)

        XCTAssertEqual(try ledger.migrate(fromTSVDirectory: tsv), 3)
        let entries = try ledger.entries()
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries[0], LedgerEntry(ts: "2026-09-08T01:05:35Z", mode: "image", inputs: 1, imageTokens: 1550, textTokens: 54, redactions: 10))
        XCTAssertEqual(entries[1], LedgerEntry(ts: "2026-09-08T02:00:00Z", mode: "video", inputs: 12, imageTokens: 2000, textTokens: 500, redactions: 0))
        XCTAssertEqual(entries[2], LedgerEntry(ts: "2026-09-09T01:00:00Z", mode: "image", inputs: 2, imageTokens: 100, textTokens: 10, redactions: 1))
        XCTAssertTrue(FileManager.default.fileExists(atPath: ledger.migrationMarker.path))

        XCTAssertEqual(try ledger.migrate(fromTSVDirectory: tsv), 0, "the rerun after the fix leaves no duplicates")
        XCTAssertEqual(try ledger.entries().count, 3)
    }
}
