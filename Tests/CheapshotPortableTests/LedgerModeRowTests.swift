import XCTest
@testable import CheapshotPortable

/// CHE-435: the by-mode table prints each mode through `Ledger.modeLabel`, as the by-session table
/// prints each id through `sessionLabel`. The binary writes only image, pdf, video and redact, and
/// those print bare as before; a mode read back from a line it did not write is any string, so a
/// line break in it must not split its row and the name TOTAL must not pass for the summary row.
final class LedgerModeRowTests: XCTestCase {
    var tmp: URL!
    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ledger-mode-row-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    func testHostileModeStaysOnOneRowAndRealModesPrintBare() throws {
        let url = tmp.appendingPathComponent("ledger.jsonl")
        let ledger = Ledger(at: url)
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 1000, textTokens: 100, redactions: 0))
        try ledger.append(LedgerEntry(mode: "video", inputs: 4, imageTokens: 4000, textTokens: 400, redactions: 0))
        // Two lines the binary never writes, appended by hand: a mode with a line break that
        // would print a fake summary line, and one named TOTAL.
        let handle = try FileHandle(forWritingTo: url)
        handle.seekToEndOfFile()
        handle.write(Data(("{\"ts\":\"\(LedgerEntry.now())\",\"mode\":\"x\\ncheapshot ledger  (9 days, by mode)\\u001b[2J\",\"inputs\":1,\"image_tokens\":500,\"text_tokens\":50,\"saved\":450,\"redactions\":0}\n"
            + "{\"ts\":\"\(LedgerEntry.now())\",\"mode\":\"TOTAL\",\"inputs\":1,\"image_tokens\":300,\"text_tokens\":30,\"saved\":270,\"redactions\":0}\n").utf8))
        try handle.close()

        let modes = try ledger.summaryByMode()
        XCTAssertEqual(modes.count, 4)
        let text = ledger.summaryTextByMode(try ledger.summary(), modes)
        let lines = text.components(separatedBy: "\n").filter { !$0.isEmpty }
        // Title, header, four mode rows and TOTAL (no prompt_hook runs, so no prompt_hook line):
        // one row per mode, no extra line.
        XCTAssertEqual(lines.count, 7, text)
        XCTAssertEqual(lines.filter { $0.hasPrefix("cheapshot ledger") }.count, 1, text)
        XCTAssertFalse(text.unicodeScalars.contains { $0.value == 0x1B }, "no escape byte reaches the terminal: \(text)")

        let first = lines.map { $0.split(separator: " ").first.map(String.init) ?? "" }
        XCTAssertTrue(first.contains("image"), "a real mode prints bare: \(text)")
        XCTAssertTrue(first.contains("video"), "a real mode prints bare: \(text)")
        XCTAssertTrue(first.contains("x?cheapshot"), "the line break became ?: \(text)")
        XCTAssertEqual(first.filter { $0 == "TOTAL" }.count, 1, "only the summary row is a bare TOTAL: \(text)")
        XCTAssertEqual(first.filter { $0 == "\"TOTAL\"" }.count, 1, text)

        // The JSON rows keep the stored mode verbatim.
        XCTAssertTrue(modes.contains { $0.mode == "x\ncheapshot ledger  (9 days, by mode)\u{1B}[2J" })
    }

    func testModeLabelLeavesTheRealModesUnchanged() {
        for m in ["image", "pdf", "video", "redact"] { XCTAssertEqual(Ledger.modeLabel(m), m) }
        XCTAssertEqual(Ledger.modeLabel("TOTAL"), "\"TOTAL\"")
        XCTAssertEqual(Ledger.modeLabel("a\nb"), "a?b")
        XCTAssertEqual(Ledger.modeLabel("a`b"), "a`b", "printable ASCII stays bare, as for a session id")
    }
}
