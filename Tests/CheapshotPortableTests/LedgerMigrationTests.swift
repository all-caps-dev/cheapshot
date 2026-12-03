import XCTest
@testable import CheapshotPortable

final class LedgerMigrationTests: XCTestCase {
    var tmp: URL!
    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ledger-migrate-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp.appendingPathComponent("tsv"), withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    func testMigratesTSVOnceAndLeavesSourceInPlace() throws {
        let tsv = tmp.appendingPathComponent("tsv")
        try "2026-09-08T01:05:35Z\timage\t1\t1550\t54\t1496\t10\n2026-09-08T02:00:00Z\tvideo\t12\t2000\t500\t1500\t0\n"
            .write(to: tsv.appendingPathComponent("20260908.tsv"), atomically: true, encoding: .utf8)
        try "2026-09-09T01:00:00Z\timage\t2\t100\t10\t90\t1\nshort\tline\n"
            .write(to: tsv.appendingPathComponent("20260909.tsv"), atomically: true, encoding: .utf8)

        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        XCTAssertEqual(try ledger.migrate(fromTSVDirectory: tsv), 3)
        let entries = try ledger.entries()
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(entries[0], LedgerEntry(ts: "2026-09-08T01:05:35Z", mode: "image", inputs: 1, imageTokens: 1550, textTokens: 54, redactions: 10))
        XCTAssertEqual(entries[1].mode, "video")
        XCTAssertEqual(try ledger.migrate(fromTSVDirectory: tsv), 0, "second migrate is a no-op")
        XCTAssertEqual(try ledger.entries().count, 3)
        XCTAssertTrue(FileManager.default.fileExists(atPath: tsv.appendingPathComponent("20260908.tsv").path), "TSV left in place")
    }

    /// Writing the marker after a zero import locked out every later `--migrate`: the TSV files
    /// may simply not be there yet when the first summary is asked for.
    func testZeroImportLeavesNoMarkerSoALaterRunStillImports() throws {
        let tsv = tmp.appendingPathComponent("tsv")          // exists, no .tsv files in it
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        XCTAssertEqual(try ledger.migrate(fromTSVDirectory: tsv), 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ledger.migrationMarker.path),
                       "a zero import must leave no marker")
        try "2026-09-08T01:05:35Z\timage\t1\t1550\t54\t1496\t10\n"
            .write(to: tsv.appendingPathComponent("20260908.tsv"), atomically: true, encoding: .utf8)
        XCTAssertEqual(try ledger.migrate(fromTSVDirectory: tsv), 1, "a later run with TSV data present imports")
        XCTAssertTrue(FileManager.default.fileExists(atPath: ledger.migrationMarker.path))
        XCTAssertEqual(try ledger.migrate(fromTSVDirectory: tsv), 0, "and then it is a no-op again")
    }

    /// CHE-174: Swift reads "\r\n" as one Character, so splitting on "\n" never split a file with
    /// Windows line ends and `--migrate` imported 0 lines from it.
    func testMigratesEveryLineOfACRLFFile() throws {
        let tsv = tmp.appendingPathComponent("tsv")
        try "2026-09-08T01:05:35Z\timage\t1\t1550\t54\t1496\t10\r\n2026-09-08T02:00:00Z\tvideo\t12\t2000\t500\t1500\t0\r\n"
            .write(to: tsv.appendingPathComponent("20260908.tsv"), atomically: true, encoding: .utf8)
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        XCTAssertEqual(try ledger.migrate(fromTSVDirectory: tsv), 2)
        let entries = try ledger.entries()
        XCTAssertEqual(entries.count, 2)
        // The last column must parse clean: no "\r" left on the redaction count.
        XCTAssertEqual(entries.first, LedgerEntry(ts: "2026-09-08T01:05:35Z", mode: "image", inputs: 1, imageTokens: 1550, textTokens: 54, redactions: 10))
        XCTAssertEqual(entries.last?.mode, "video")
    }

    /// CHE-241: Windows PowerShell 5.1 (`-Encoding utf8`), Excel and older Notepad save UTF-8 with a leading BOM
    /// (EF BB BF). It used to survive the read and land in the first entry's timestamp as U+FEFF.
    func testUTF8BOMIsNotKeptInTheFirstTimestamp() throws {
        let tsv = tmp.appendingPathComponent("tsv")
        let body = "2026-09-08T01:05:35Z\timage\t1\t1550\t54\t1496\t10\r\n2026-09-08T02:00:00Z\tvideo\t12\t2000\t500\t1500\t0\r\n"
        // Raw bytes, so the BOM is in the file whatever String.write does with one.
        try (Data([0xEF, 0xBB, 0xBF]) + Data(body.utf8)).write(to: tsv.appendingPathComponent("20260908.tsv"))
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        XCTAssertEqual(try ledger.migrate(fromTSVDirectory: tsv), 2)
        let entries = try ledger.entries()
        XCTAssertEqual(entries.map(\.ts), ["2026-09-08T01:05:35Z", "2026-09-08T02:00:00Z"])
        XCTAssertFalse(entries.first?.ts.unicodeScalars.contains("\u{FEFF}") ?? true)
    }

    /// Every file's leading BOM is stripped, not only the first file's.
    func testBOMIsStrippedInEveryFile() throws {
        let tsv = tmp.appendingPathComponent("tsv")
        let bom = Data([0xEF, 0xBB, 0xBF])
        try (bom + Data("2026-09-09T01:00:00Z\timage\t2\t100\t10\t90\t1\n".utf8)).write(to: tsv.appendingPathComponent("20260909.tsv"))
        try (bom + Data("2026-09-10T01:00:00Z\timage\t3\t200\t20\t180\t2\r\n".utf8)).write(to: tsv.appendingPathComponent("20260910.tsv"))
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        XCTAssertEqual(try ledger.migrate(fromTSVDirectory: tsv), 2)
        XCTAssertEqual(try ledger.entries().map(\.ts), ["2026-09-09T01:00:00Z", "2026-09-10T01:00:00Z"])
    }

    /// The file read above goes through Foundation, and whether Foundation drops a leading BOM
    /// differs by platform and version (Darwin drops it). The line split is ours, so it must drop
    /// one itself: a body that still starts with U+FEFF yields a clean first field.
    func testTSVLinesDropALeadingBOMThemselves() {
        let rows = Ledger.tsvLines("\u{FEFF}2026-09-08T01:05:35Z\timage\r\nb\u{FEFF}\tx\n")
        XCTAssertEqual(rows, [["2026-09-08T01:05:35Z", "image"], ["b\u{FEFF}", "x"]])
    }

    /// Only the one leading U+FEFF goes: a second one, one starting a later line and one starting
    /// a later field all stay.
    func testTSVLinesKeepEveryOtherBOM() {
        let rows = Ledger.tsvLines("\u{FEFF}\u{FEFF}a\tb\n\u{FEFF}c\t\u{FEFF}d\n")
        XCTAssertEqual(rows, [["\u{FEFF}a", "b"], ["\u{FEFF}c", "\u{FEFF}d"]])
    }

    /// The file read keeps the BOM for `tsvLines` to drop, so a file starting with two BOMs
    /// imports the same on every platform: the second stays, and the row's timestamp is not clean.
    /// Before, Darwin's read dropped one and `tsvLines` the other.
    func testFileReadKeepsTheBOMForTheSplit() throws {
        let url = tmp.appendingPathComponent("two-boms.tsv")
        try (Data([0xEF, 0xBB, 0xBF, 0xEF, 0xBB, 0xBF]) + Data("a\tb\n".utf8)).write(to: url)
        XCTAssertEqual(try Ledger.readUTF8KeepingBOM(url), "\u{FEFF}\u{FEFF}a\tb\n")
        XCTAssertEqual(Ledger.tsvLines(try Ledger.readUTF8KeepingBOM(url)), [["\u{FEFF}a", "b"]])
    }

    func testFileReadStillThrowsOnInvalidUTF8() throws {
        let url = tmp.appendingPathComponent("bad.tsv")
        try Data([0x61, 0xFF, 0x62]).write(to: url)
        XCTAssertThrowsError(try Ledger.readUTF8KeepingBOM(url))
    }

    func testMixedLineEndsInOneFileAllImport() throws {
        let tsv = tmp.appendingPathComponent("tsv")
        try "2026-09-09T01:00:00Z\timage\t2\t100\t10\t90\t1\r\n2026-09-09T02:00:00Z\timage\t3\t200\t20\t180\t2\n"
            .write(to: tsv.appendingPathComponent("20260909.tsv"), atomically: true, encoding: .utf8)
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        XCTAssertEqual(try ledger.migrate(fromTSVDirectory: tsv), 2)
        XCTAssertEqual(try ledger.entries().map(\.redactions), [1, 2])
    }

    func testMigrateWithNoTSVDirectoryIsZero() throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        XCTAssertEqual(try ledger.migrate(fromTSVDirectory: tmp.appendingPathComponent("missing")), 0)
    }

    func testDefaultTSVDirectory() {
        XCTAssertEqual(Ledger.defaultTSVDirectory(home: "/h").path, "/h/.claude/cheapshot-ledger")
    }
}
