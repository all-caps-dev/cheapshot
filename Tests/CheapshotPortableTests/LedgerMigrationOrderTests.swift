import XCTest
@testable import CheapshotPortable

/// Pins the parts of the v0.4.x TSV import a rewrite could quietly change: which files are read
/// and in what order, which lines are skipped, that `saved` is recomputed from the token columns
/// instead of copied from the TSV, and what the once-only marker holds (CHE-155).
final class LedgerMigrationOrderTests: XCTestCase {
    var tmp: URL!
    /// The TSV files and the ledger live in sibling folders, so "beside the ledger" and "the
    /// imported directory" are two different paths and a mix-up between them shows.
    var tsvDir: URL!
    var ledgerDir: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ledger-order-\(UUID().uuidString)")
        tsvDir = tmp.appendingPathComponent("tsv")
        ledgerDir = tmp.appendingPathComponent("ledger")
        try FileManager.default.createDirectory(at: tsvDir, withIntermediateDirectories: true)
        // b.tsv sorts after a.tsv on purpose: the import order has to come from the file name,
        // not from whatever order the directory listing hands back.
        try "2026-01-02T00:00:00Z\tpdf\t1\t300\t100\t999\t2\n"
            .write(to: tsvDir.appendingPathComponent("b.tsv"), atomically: true, encoding: .utf8)
        try "2026-01-01T00:00:00Z\timage\t1\t1000\t50\t0\t1\textra\nx\timage\tone\t1\t1\t1\t1\n"
            .write(to: tsvDir.appendingPathComponent("a.tsv"), atomically: true, encoding: .utf8)
        // Not a .tsv, so its valid-looking line must never be imported.
        try "2026-01-03T00:00:00Z\timage\t9\t900\t100\t800\t3\n"
            .write(to: tsvDir.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    private func makeLedger() -> Ledger { Ledger(at: ledgerDir.appendingPathComponent("ledger.jsonl")) }

    func testImportsTSVFilesInNameOrderAndSkipsNonTSVAndBadLines() throws {
        let ledger = makeLedger()
        XCTAssertEqual(try ledger.migrate(fromTSVDirectory: tsvDir), 2,
                       "only the two valid .tsv lines import: notes.txt is not a .tsv and the line with a non-integer inputs field is skipped")
        let entries = try ledger.entries()
        XCTAssertEqual(entries.map(\.mode), ["image", "pdf"], "a.tsv imports before b.tsv")
        XCTAssertEqual(entries.map(\.ts), ["2026-01-01T00:00:00Z", "2026-01-02T00:00:00Z"])
        XCTAssertEqual(entries.map(\.imageTokens), [1000, 300])
        XCTAssertEqual(entries.map(\.textTokens), [50, 100])
        XCTAssertEqual(entries.map(\.redactions), [1, 2])
        // Column 6 of the TSV is ignored: a.tsv says 0 and b.tsv says 999, yet both land on
        // max(0, image - text), so a copied column would show up here.
        XCTAssertEqual(entries.map(\.saved), [950, 200], "saved is recomputed from the token columns")
    }

    /// The fixture above has its timestamps in file-name order too, so it cannot tell a sort by
    /// name from a sort by time, and with only two files a directory listing often comes back in
    /// name order anyway. Here the earlier file name holds the later time, four more files are
    /// created out of name order (d, c, f, e) so an unsorted listing shows, the skipped line has a
    /// valid timestamp (so only its non-integer inputs field can be why it is skipped), and one
    /// row has more text than image tokens, so the max(0, ...) clamp is exercised.
    /// The setUp fixture keeps its two files because CHE-155 pins its count at 2.
    func testFileNameOrderWinsOverTimestampAndSavedIsClampedAtZero() throws {
        let dir = tmp.appendingPathComponent("tsv2")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try "2026-03-01T00:00:00Z\timage\t1\t50\t120\t0\t0\n2026-03-01T00:00:01Z\timage\tone\t10\t1\t9\t0\n"
            .write(to: dir.appendingPathComponent("a.tsv"), atomically: true, encoding: .utf8)
        try "2026-02-01T00:00:00Z\tpdf\t1\t300\t100\t200\t0\n"
            .write(to: dir.appendingPathComponent("b.tsv"), atomically: true, encoding: .utf8)
        for letter in ["d", "c", "f", "e"] {
            try "2026-01-01T00:00:00Z\t\(letter)\t1\t10\t1\t9\t0\n"
                .write(to: dir.appendingPathComponent("\(letter).tsv"), atomically: true, encoding: .utf8)
        }
        let ledger = makeLedger()
        XCTAssertEqual(try ledger.migrate(fromTSVDirectory: dir), 6, "a non-integer inputs field skips the line even with a valid timestamp")
        let entries = try ledger.entries()
        XCTAssertEqual(entries.map(\.mode), ["image", "pdf", "c", "d", "e", "f"],
                       "files import in name order, not creation or listing order")
        XCTAssertEqual(entries.prefix(2).map(\.ts), ["2026-03-01T00:00:00Z", "2026-02-01T00:00:00Z"],
                       "a.tsv imports first although its timestamp is later")
        XCTAssertEqual(entries.prefix(2).map(\.saved), [0, 200], "more text than image tokens saves 0, never a negative number")
    }

    func testWritesMigrationMarkerBesideTheLedgerThenEveryLaterMigrateIsANoOp() throws {
        let ledger = makeLedger()
        XCTAssertEqual(try ledger.migrate(fromTSVDirectory: tsvDir), 2)

        XCTAssertEqual(ledger.migrationMarker.lastPathComponent, "migrated-tsv.json")
        XCTAssertEqual(ledger.migrationMarker.deletingLastPathComponent().standardizedFileURL.path,
                       ledgerDir.standardizedFileURL.path, "the marker sits next to the ledger, not in the imported directory")
        XCTAssertTrue(FileManager.default.fileExists(atPath: ledger.migrationMarker.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: tsvDir.appendingPathComponent("migrated-tsv.json").path))

        let data = try Data(contentsOf: ledger.migrationMarker)
        let marker = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(marker["count"] as? Int, 2)
        XCTAssertEqual(marker["from"] as? String, tsvDir.path, "the marker records which directory was imported")
        let at = try XCTUnwrap(marker["at"] as? String, "the marker records when the import ran")
        XCTAssertFalse(at.isEmpty)

        // New importable data arrives after the first run: only the marker can keep it out.
        try "2026-01-04T00:00:00Z\timage\t1\t400\t40\t0\t0\n"
            .write(to: tsvDir.appendingPathComponent("c.tsv"), atomically: true, encoding: .utf8)
        XCTAssertEqual(try ledger.migrate(fromTSVDirectory: tsvDir), 0, "a marker makes every later migrate a no-op")
        XCTAssertEqual(try ledger.entries().count, 2, "the no-op import appends nothing")
    }
}
