import XCTest
@testable import CheapshotPortable
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// CHE-672: closes items 3, 4 and 5 under "Not covered" in docs/analysis/test-gaps-ledger.md.
/// Each test makes one step of `migrate` fail and asserts the import throws before the migration
/// marker is written, so a failed run never locks the TSV directory out of a later rerun.
/// In the macOS-only CheapshotCoreTests target: it needs POSIX permissions, so it skips on Windows and could not meet a windows-core floor.
final class LedgerMigrationFailureTests: XCTestCase {
    var tmp: URL!
    var tsv: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ledger-migrate-failure-\(UUID().uuidString)")
        tsv = tmp.appendingPathComponent("tsv")
        try FileManager.default.createDirectory(at: tsv, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        // Put the modes back before removing, or the walk cannot list a 0o000 directory.
        let fm = FileManager.default
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tsv.path)
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tmp.path)
        try? fm.removeItem(at: tmp)
    }

    private static let rows = "2026-09-08T01:05:35Z\timage\t1\t1550\t54\t1496\t10\n"

    private func writeRows() throws {
        try Self.rows.write(to: tsv.appendingPathComponent("20260908.tsv"),
                            atomically: true, encoding: .utf8)
    }

    private func ledger() -> Ledger {
        Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
    }

    /// Item 3: a TSV directory that cannot be listed throws out of `contentsOfDirectory` and writes
    /// no marker. A missing directory returns an empty report instead; this is the unreadable case.
    func testUnlistableTSVDirectoryThrowsAndWritesNoMarker() throws {
        #if os(Windows)
        throw XCTSkip("POSIX permissions are ignored on Windows")
        #else
        // Root ignores POSIX permissions (a Linux CI container runs as root), so nothing would fail.
        try XCTSkipIf(geteuid() == 0, "POSIX permissions are bypassed by root")
        try writeRows()
        let ledger = ledger()
        let fm = FileManager.default
        try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: tsv.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tsv.path) }

        XCTAssertThrowsError(try ledger.migrate(fromTSVDirectory: tsv)) { error in
            XCTAssertFalse(error is LedgerError,
                           "the listing fails before any append, so the error is Foundation's")
        }
        XCTAssertFalse(fm.fileExists(atPath: ledger.migrationMarker.path),
                       "a failed listing writes no marker")
        XCTAssertFalse(fm.fileExists(atPath: ledger.url.path),
                       "nothing was imported")
        #endif
    }

    /// Item 4: the append inside the import is the thing that fails. The ledger file stays readable
    /// (so the dedupe step succeeds) but cannot be opened for writing, which is the `open(2)` branch
    /// in `appendBytes`. A marker here would lock out the rows the failed write never added.
    func testUnwritableLedgerThrowsBeforeTheMarkerIsWritten() throws {
        #if os(Windows)
        throw XCTSkip("POSIX permissions are ignored on Windows")
        #else
        // Root ignores POSIX permissions (a Linux CI container runs as root), so nothing would fail.
        try XCTSkipIf(geteuid() == 0, "POSIX permissions are bypassed by root")
        try writeRows()
        let url = tmp.appendingPathComponent("ledger.jsonl")
        try Data().write(to: url)
        let fm = FileManager.default
        try fm.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path) }
        let ledger = Ledger(at: url)

        XCTAssertThrowsError(try ledger.migrate(fromTSVDirectory: tsv)) { error in
            guard let ledgerError = error as? LedgerError else {
                return XCTFail("the append must throw LedgerError, got \(error)")
            }
            XCTAssertTrue(ledgerError.message.contains("cannot open"),
                          "the message names the failed open: \(ledgerError.message)")
            XCTAssertTrue(ledgerError.message.contains(url.path),
                          "the message names the ledger path")
        }
        XCTAssertFalse(fm.fileExists(atPath: ledger.migrationMarker.path),
                       "a failed append writes no marker")
        XCTAssertEqual(try ledger.entriesSkippingUndecodable().count, 0,
                       "the failed import left the ledger empty")
        #endif
    }

    /// Item 5: migrate's dedupe step reads the ledger through `entriesSkippingUndecodable`, and an
    /// unreadable ledger must throw there rather than import duplicates. No marker is written.
    func testUnreadableLedgerThrowsAndWritesNoMarker() throws {
        #if os(Windows)
        throw XCTSkip("POSIX permissions are ignored on Windows")
        #else
        // Root ignores POSIX permissions (a Linux CI container runs as root), so nothing would fail.
        try XCTSkipIf(geteuid() == 0, "POSIX permissions are bypassed by root")
        try writeRows()
        let url = tmp.appendingPathComponent("ledger.jsonl")
        try Data().write(to: url)
        let fm = FileManager.default
        try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path) }
        let ledger = Ledger(at: url)

        XCTAssertThrowsError(try ledger.migrate(fromTSVDirectory: tsv)) { error in
            XCTAssertFalse(error is LedgerError,
                           "the read fails before any append, so the error is Foundation's")
        }
        XCTAssertFalse(fm.fileExists(atPath: ledger.migrationMarker.path),
                       "a failed read writes no marker")
        let size = (try fm.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue
        XCTAssertEqual(size, 0, "the failed import left the ledger empty")
        #endif
    }
}
