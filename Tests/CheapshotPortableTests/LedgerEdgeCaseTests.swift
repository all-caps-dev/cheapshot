import XCTest
@testable import CheapshotPortable

/// Pins Ledger's tolerant reads and summary formatting as they behave today: undecodable lines
/// are dropped rather than failing the whole file, an empty CHEAPSHOT_HOME falls back to
/// Application Support, padding never truncates, the by-mode tie-break is stable, and an entry
/// with an unparseable timestamp is counted by an all-time summary but not by a day window.
final class LedgerEdgeCaseTests: XCTestCase {
    var tmp: URL!
    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ledger-edge-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    private func validLine(_ ts: String, mode: String = "image", image: Int = 100, text: Int = 50) -> String {
        let e = LedgerEntry(ts: ts, mode: mode, inputs: 1, imageTokens: image, textTokens: text, redactions: 0)
        return String(data: try! Ledger.encoder.encode(e), encoding: .utf8)!
    }

    func testEntriesDropsUndecodableAndEmptyLines() throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        let body = validLine("2026-09-08T01:05:35Z") + "\n"
            + "not json\n"
            + "\n"
            + "{}\n"
            + validLine("2026-09-08T01:05:36Z") + "\n"
        try Data(body.utf8).write(to: ledger.url)
        let entries = try ledger.entries()
        XCTAssertEqual(entries.count, 2, "only the two decodable lines may survive")
        XCTAssertEqual(entries.map(\.ts), ["2026-09-08T01:05:35Z", "2026-09-08T01:05:36Z"])
    }

    func testResolveURLTreatsAnEmptyCheapshotHomeAsUnset() {
        let u = Ledger.resolveURL(environment: ["CHEAPSHOT_HOME": ""], home: "/h")
        XCTAssertEqual(u.path, "/h/Library/Application Support/cheapshot/ledger.jsonl")
    }

    func testPadLeftRightAndNoTruncation() {
        XCTAssertEqual(Ledger.pad("ab", 5), "   ab")
        XCTAssertEqual(Ledger.pad("ab", 5, right: false), "ab   ")
        XCTAssertEqual(Ledger.pad("abcdef", 3), "abcdef", "a value wider than the column is never cut")
    }

    func testSummaryByModeTieBreaksOnModeName() throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        try ledger.append(LedgerEntry(mode: "zeta", inputs: 1, imageTokens: 100, textTokens: 50, redactions: 0))
        try ledger.append(LedgerEntry(mode: "alpha", inputs: 1, imageTokens: 80, textTokens: 30, redactions: 0))
        let modes = try ledger.summaryByMode()
        XCTAssertEqual(modes.map(\.mode), ["alpha", "zeta"], "equal savings break on the mode name, ascending")
        XCTAssertEqual(modes.map(\.saved), [50, 50])
    }

    /// In the case above alpha also has the higher percent and the fewer tokens, so a tie-break
    /// on any of those would order it the same way. Here alpha has the lower percent (25 vs 50)
    /// and more tokens, so only the mode name puts it first.
    func testSummaryByModeTieBreakIsTheModeNameNotPercentOrTokens() throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        try ledger.append(LedgerEntry(mode: "zeta", inputs: 1, imageTokens: 100, textTokens: 50, redactions: 0))
        try ledger.append(LedgerEntry(mode: "alpha", inputs: 1, imageTokens: 200, textTokens: 150, redactions: 0))
        let modes = try ledger.summaryByMode()
        XCTAssertEqual(modes.map(\.mode), ["alpha", "zeta"])
        XCTAssertEqual(modes.map(\.saved), [50, 50])
        XCTAssertEqual(modes.map(\.percent), [25, 50])
    }

    func testUnparseableTimestampCountsAllTimeButNotInADayWindow() throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        try ledger.append(LedgerEntry(ts: "garbage", mode: "image", inputs: 1, imageTokens: 100, textTokens: 50, redactions: 0))
        XCTAssertEqual(try ledger.summary().runs, 1, "an unreadable ts is still a run in the flat total")
        XCTAssertEqual(try ledger.summary(days: 7).runs, 0, "but it falls outside a day window")
        // days counts distinct ts.prefix(10) values, so even an unreadable ts makes one day.
        XCTAssertEqual(try ledger.summary().days, 1, "an unreadable ts still counts as one day")
        // The day count in the header comes from the summary it is handed, not from the window.
        let s = LedgerSummary(days: 2, runs: 1, inputs: 1, imageTokens: 100, textTokens: 50,
                              saved: 50, redactions: 0, percent: 50)
        let text = ledger.summaryText(s)
        XCTAssertTrue(text.hasPrefix("cheapshot ledger  (2 days)\n"), text)
    }
}
