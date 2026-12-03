import XCTest
@testable import CheapshotPortable

/// Pins the parts of the v0.4.x TSV import a rewrite could quietly change: which files are read
/// and in what order, which lines are skipped, that `saved` is recomputed from the token columns
/// instead of copied from the TSV, and what the once-only marker holds (CHE-155).
final class LedgerMigrationOrderTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ledger-order-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        // b.tsv sorts after a.tsv on purpose: the import order has to come from the file name,
        // not from whatever order the directory listing hands back.
        try "2026-01-02T00:00:00Z\tpdf\t1\t300\t100\t999\t2\n"
            .write(to: tmp.appendingPathComponent("b.tsv"), atomically: true, encoding: .utf8)
        try "2026-01-01T00:00:00Z\timage\t1\t1000\t50\t0\t1\textra\nx\timage\tone\t1\t1\t1\t1\n"
            .write(to: tmp.appendingPathComponent("a.tsv"), atomically: true, encoding: .utf8)
        // Not a .tsv, so its valid-looking line must never be imported.
        try "2026-01-03T00:00:00Z\timage\t9\t900\t100\t800\t3\n"
            .write(to: tmp.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    func testImportsTSVFilesInNameOrderAndSkipsNonTSVAndBadLines() throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        XCTAssertEqual(try ledger.migrate(fromTSVDirectory: tmp), 2,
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

    func testWritesMigrationMarkerBesideTheLedgerThenEveryLaterMigrateIsANoOp() throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        XCTAssertEqual(try ledger.migrate(fromTSVDirectory: tmp), 2)

        XCTAssertEqual(ledger.migrationMarker.lastPathComponent, "migrated-tsv.json")
        XCTAssertEqual(ledger.migrationMarker.deletingLastPathComponent().standardizedFileURL.path,
                       tmp.standardizedFileURL.path, "the marker sits next to the ledger")
        XCTAssertTrue(FileManager.default.fileExists(atPath: ledger.migrationMarker.path))

        let data = try Data(contentsOf: ledger.migrationMarker)
        let marker = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(marker["count"] as? Int, 2)
        XCTAssertEqual(marker["from"] as? String, tmp.path, "the marker records which directory was imported")
        let at = try XCTUnwrap(marker["at"] as? String, "the marker records when the import ran")
        XCTAssertFalse(at.isEmpty)

        XCTAssertEqual(try ledger.migrate(fromTSVDirectory: tmp), 0, "a marker makes every later migrate a no-op")
        XCTAssertEqual(try ledger.entries().count, 2, "the no-op import appends nothing")
    }
}
