import XCTest
@testable import CheapshotPortable

/// Pins ledger contract values that had no test at main: `LedgerEntry.viaValues`,
/// `Ledger.Platform.current`, an empty migration marker, the `percentReal` fallbacks on the three
/// summary types, and `windowsJoin` with a bare drive root. These are the "Not covered" items 6, 7,
/// 8, 11 and 12 in docs/analysis/test-gaps-ledger.md. Tests only; the source is unchanged.
final class LedgerContractPinTests: XCTestCase {
    var tmp: URL!
    var tsv: URL!
    var ledger: Ledger!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ledger-contract-pin-\(UUID().uuidString)")
        tsv = tmp.appendingPathComponent("tsv")
        try FileManager.default.createDirectory(at: tsv, withIntermediateDirectories: true)
        ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    // Item 6: the exact list `--via` validates against (Options.swift). Mirrors
    // testPassthroughReasonsArePinned so an added value fails here instead of widening `--via`.
    func testViaValuesArePinned() {
        XCTAssertEqual(LedgerEntry.viaValues, ["read_hook", "prompt_hook", "mcp", "cli", "auto_ocr"])
    }

    // Item 7: the selector itself. A wrong default would send Windows users to the macOS rule,
    // which Ledger.swift:206 says must never happen.
    func testPlatformCurrentMatchesTheBuildPlatform() {
        #if os(Windows)
        XCTAssertEqual(Ledger.Platform.current, .windows)
        #else
        XCTAssertEqual(Ledger.Platform.current, .macOS)
        #endif
    }

    // Item 8: a marker holding neither `sources` nor `from` still counts as migrated, so a zero-row
    // marker written by an older build cannot let every row import twice.
    func testEmptyMarkerBlocksTheImport() throws {
        try "2026-09-08T01:05:35Z\timage\t1\t1550\t54\t1496\t10\n"
            .write(to: tsv.appendingPathComponent("20260908.tsv"), atomically: true, encoding: .utf8)
        try Data("{}".utf8).write(to: ledger.migrationMarker)
        XCTAssertTrue(ledger.isMigrated(from: tsv))
        XCTAssertEqual(try ledger.migrate(fromTSVDirectory: tsv), 0)
        XCTAssertEqual(try ledger.entries().count, 0)
    }

    // Item 11: a summary built without a split counts every line as real (Ledger.swift:109).
    // `percent` is set to 37, apart from saved over image tokens (90%), so a fallback that
    // recomputed the rate from `savedReal` instead of copying `percent` fails here.
    func testSummaryPercentRealFallsBackToPercent() {
        let whole = LedgerSummary(days: 1, runs: 1, inputs: 1, imageTokens: 100, textTokens: 10,
                                  saved: 90, redactions: 0, percent: 37)
        XCTAssertEqual(whole.percentReal, 37)
        let mode = LedgerModeSummary(mode: "image", runs: 1, inputs: 1, imageTokens: 100, textTokens: 10,
                                     saved: 90, redactions: 0, percent: 37)
        XCTAssertEqual(mode.percentReal, 37)
        let session = LedgerSessionSummary(session: "s", runs: 1, inputs: 1, imageTokens: 100, textTokens: 10,
                                           saved: 90, redactions: 0, percent: 37)
        XCTAssertEqual(session.percentReal, 37)
    }

    // Item 12: LOCALAPPDATA set to a bare drive root keeps its separator, neither doubled nor
    // stripped (Ledger.swift:239).
    func testWindowsLocationFromABareDriveRoot() throws {
        XCTAssertEqual(try Ledger.location(platform: .windows, environment: ["LOCALAPPDATA": #"C:\"#], home: nil),
                       #"C:\cheapshot\ledger.jsonl"#)
    }
}
