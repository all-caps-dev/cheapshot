import XCTest
@testable import CheapshotPortable

/// CHE-332: migrate appended line by line and wrote the marker only after every append, so an
/// append that failed part way, or a marker write that failed after every append, left rows in
/// ledger.jsonl with no marker, and the next --migrate imported them a second time. The import is
/// now one write, and a rerun with no marker skips every TSV row the ledger already holds.
final class LedgerMigrationResumeTests: XCTestCase {
    var tmp: URL!
    var tsv: URL!
    var ledger: Ledger!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ledger-migrate-resume-\(UUID().uuidString)")
        tsv = tmp.appendingPathComponent("tsv")
        try FileManager.default.createDirectory(at: tsv, withIntermediateDirectories: true)
        ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    private static let rows = "2026-09-08T01:05:35Z\timage\t1\t1550\t54\t1496\t10\n2026-09-08T02:00:00Z\tvideo\t12\t2000\t500\t1500\t0\n2026-09-08T03:00:00Z\timage\t2\t100\t10\t90\t1\n"
    private static let first = LedgerEntry(ts: "2026-09-08T01:05:35Z", mode: "image", inputs: 1, imageTokens: 1550, textTokens: 54, redactions: 10)

    private func writeRows(_ body: String = rows, name: String = "20260908.tsv") throws {
        try body.write(to: tsv.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    func testMarkerWriteThatFailsLeavesNoDuplicateOnTheRerun() throws {
        #if os(Windows)
        throw XCTSkip("POSIX permissions make the marker write fail; Windows ignores them")
        #else
        // Root ignores directory modes, so the marker write would succeed: the linux-portable CI
        // job runs in the swift image as root.
        try XCTSkipIf(geteuid() == 0, "root ignores the 0o555 folder, so the marker write cannot fail")
        try writeRows()
        // The ledger file exists and stays writable, but its folder does not take a new file, so
        // every row appends and then the marker write (a temp file plus rename) fails.
        try Data().write(to: ledger.url)
        let fm = FileManager.default
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: tmp.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tmp.path) }
        XCTAssertThrowsError(try ledger.migrate(fromTSVDirectory: tsv))
        XCTAssertEqual(try ledger.entries().count, 3)
        XCTAssertFalse(fm.fileExists(atPath: ledger.migrationMarker.path))

        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tmp.path)
        let report = try ledger.migrateReport(fromTSVDirectory: tsv)
        XCTAssertEqual(report.imported, 0)
        XCTAssertEqual(report.alreadyPresent, 3)
        XCTAssertEqual(try ledger.entries().count, 3, "the rerun must not import the rows again")
        XCTAssertTrue(ledger.isMigrated(from: tsv), "the rerun finishes the marker")
        #endif
    }

    func testPartialImportIsFinishedNotRepeated() throws {
        try writeRows()
        // As if the earlier import stopped after its first row.
        try ledger.append(Self.first)
        XCTAssertEqual(try ledger.migrate(fromTSVDirectory: tsv), 2)
        let entries = try ledger.entries()
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries.filter { $0 == Self.first }.count, 1)
    }

    /// A write cut off part way leaves half a line with no newline at the end of the file. The
    /// import must start on a line of its own, or its first row is glued to the fragment and lost.
    func testTornLastLineDoesNotSwallowTheFirstImportedRow() throws {
        try writeRows()
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        try Data("{\"inputs\":1,\"mo".utf8).write(to: ledger.url)
        XCTAssertEqual(try ledger.migrate(fromTSVDirectory: tsv), 3)
        XCTAssertEqual(try ledger.entries().count, 3)
        XCTAssertEqual(try ledger.entries().first, Self.first)
    }

    /// A short write on a full disk lands some rows whole and ends on a fragment of the next. The
    /// rerun adds the newline, skips the whole rows, and imports the cut-off row and the rest.
    func testShortWriteIsResumedWithoutRepeats() throws {
        try writeRows()
        var full = try Ledger.encoder.encode(Self.first)
        full.append(0x0A)
        var cut = try Ledger.encoder.encode(LedgerEntry(ts: "2026-09-08T02:00:00Z", mode: "video", inputs: 12, imageTokens: 2000, textTokens: 500, redactions: 0))
        cut = cut.prefix(cut.count / 2)
        try (full + cut).write(to: ledger.url)
        let r = try ledger.migrateReport(fromTSVDirectory: tsv)
        XCTAssertEqual(r, Ledger.MigrationReport(imported: 2, alreadyPresent: 1, dropped: 0))
        let entries = try ledger.entries()
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries.filter { $0 == Self.first }.count, 1)
        XCTAssertTrue(ledger.isMigrated(from: tsv))
    }

    /// A fragment cut partway through a multibyte character makes the file invalid UTF-8. The
    /// rerun's skip must still read the ledger, line by line, and not fail on the fragment.
    func testFragmentCutInsideAMultibyteCharacterDoesNotStopTheRerun() throws {
        try writeRows()
        var full = try Ledger.encoder.encode(Self.first)
        full.append(0x0A)
        let fragment = Data("{\"inputs\":1,\"session\":\"caf".utf8) + Data([0xC3])
        try (full + fragment).write(to: ledger.url)
        XCTAssertEqual(try ledger.migrateReport(fromTSVDirectory: tsv), Ledger.MigrationReport(imported: 2, alreadyPresent: 1, dropped: 0))
        XCTAssertEqual(try ledger.entriesSkippingUndecodable().count, 3)
    }

    /// Two identical TSV rows are two runs. Skipping is by count, so both import the first time and
    /// a ledger holding one of them gets only the other.
    func testIdenticalRowsAreSkippedByCountNotByValue() throws {
        let row = "2026-09-08T01:05:35Z\timage\t1\t1550\t54\t1496\t10\n"
        try writeRows(row + row)
        try ledger.append(Self.first)
        XCTAssertEqual(try ledger.migrate(fromTSVDirectory: tsv), 1)
        XCTAssertEqual(try ledger.entries().count, 2)
    }

    func testAppendContentsOfWritesEveryRowInOrder() throws {
        let entries = [Self.first, LedgerEntry(ts: "2026-09-08T02:00:00Z", mode: "video", inputs: 12, imageTokens: 2000, textTokens: 500, redactions: 0)]
        try ledger.append(contentsOf: entries)
        XCTAssertEqual(try ledger.entries(), entries)
        try ledger.append(contentsOf: [])
        XCTAssertEqual(try ledger.entries(), entries)
    }

    func testAppendingNothingCreatesNoFile() throws {
        try ledger.append(contentsOf: [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: ledger.url.path))
    }

    func testADirectoryNamedTSVIsSkipped() throws {
        try writeRows()
        try FileManager.default.createDirectory(at: tsv.appendingPathComponent("old.tsv"), withIntermediateDirectories: true)
        XCTAssertEqual(try ledger.migrate(fromTSVDirectory: tsv), 3)
    }

    /// Only directories are skipped. A dangling *.tsv symlink is read and throws, so the import
    /// stops with nothing written and no marker, instead of marking the directory without it.
    func testDanglingTSVSymlinkThrowsAndWritesNoMarker() throws {
        #if os(Windows)
        throw XCTSkip("creating a symlink needs a privilege Windows runners may not grant")
        #else
        try writeRows()
        try FileManager.default.createSymbolicLink(atPath: tsv.appendingPathComponent("20260909.tsv").path,
                                                   withDestinationPath: tmp.appendingPathComponent("gone.tsv").path)
        XCTAssertThrowsError(try ledger.migrate(fromTSVDirectory: tsv))
        XCTAssertFalse(FileManager.default.fileExists(atPath: ledger.url.path))
        XCTAssertFalse(ledger.isMigrated(from: tsv))
        #endif
    }

    /// Rows that do not parse were dropped with no word. The report counts them.
    func testUnparsableRowsAreCounted() throws {
        try writeRows(Self.rows + "short\tline\n2026-09-08T04:00:00Z\timage\tone\t1\t1\t0\t0\n")
        let report = try ledger.migrateReport(fromTSVDirectory: tsv)
        XCTAssertEqual(report.imported, 3)
        XCTAssertEqual(report.dropped, 2)
    }

    /// The marker gated by existence only, so one written for directory A blocked an import from B.
    func testMarkerFromAnotherDirectoryDoesNotBlockAnImport() throws {
        try writeRows()
        XCTAssertEqual(try ledger.migrate(fromTSVDirectory: tsv), 3)
        let other = tmp.appendingPathComponent("other")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try "2026-09-10T01:00:00Z\timage\t2\t100\t10\t90\t1\n".write(to: other.appendingPathComponent("20260910.tsv"), atomically: true, encoding: .utf8)
        XCTAssertFalse(ledger.isMigrated(from: other))
        XCTAssertEqual(try ledger.migrate(fromTSVDirectory: other), 1)
        XCTAssertTrue(ledger.isMigrated(from: other))
        XCTAssertTrue(ledger.isMigrated(from: tsv), "the first directory stays marked")
        XCTAssertEqual(try ledger.migrate(fromTSVDirectory: tsv), 0)
        XCTAssertEqual(try ledger.entries().count, 4)
    }

    /// A marker written before CHE-332 has only `from`, and still marks that directory.
    func testMarkerFromBeforeThisChangeStillCounts() throws {
        try writeRows()
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        let old: [String: Any] = ["from": tsv.path, "count": 3, "at": "2026-09-10T00:00:00Z"]
        try JSONSerialization.data(withJSONObject: old).write(to: ledger.migrationMarker)
        XCTAssertTrue(ledger.isMigrated(from: tsv))
        XCTAssertEqual(try ledger.migrate(fromTSVDirectory: tsv), 0)
        XCTAssertEqual(try ledger.entries().count, 0)
    }

    /// A marker that cannot be read is taken as migrated, as before: importing again could double count.
    func testUnreadableMarkerStillBlocks() throws {
        try writeRows()
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: ledger.migrationMarker)
        XCTAssertTrue(ledger.isMigrated(from: tsv))
        XCTAssertEqual(try ledger.migrate(fromTSVDirectory: tsv), 0)
    }
}
