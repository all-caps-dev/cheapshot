import XCTest
@testable import CheapshotPortable

/// CHE-481: the by-session table prints a real TOTAL row and a real (untagged) bucket, both bare.
/// A caller who tags runs with the id `TOTAL` or `(untagged)` would otherwise produce a row that
/// reads exactly like one of those, so a reserved id prints quoted (the MCP by-session list
/// quotes every id). Display only: the stored id and the JSON `session` field stay verbatim.
final class LedgerSessionRowTests: XCTestCase {
    var tmp: URL!
    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ledger-session-row-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    /// The first whitespace-separated cell of every data row, so the test reads the table the way
    /// a terminal reader does: a quoted id and a bare row name are different tokens.
    private func cells(_ text: String) -> [[String]] {
        text.components(separatedBy: "\n")
            .filter { $0.hasPrefix("  ") && !$0.hasPrefix("  session") && !$0.hasPrefix("  prompt_hook") }
            .map { $0.split(separator: " ").map(String.init) }
    }

    func testReservedSessionIdsPrintQuotedAndRealRowsStayDistinct() throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 1000, textTokens: 100, redactions: 0, session: "TOTAL"))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 700, textTokens: 100, redactions: 0, session: "(untagged)"))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 500, textTokens: 100, redactions: 0, session: "sess-a"))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 300, textTokens: 100, redactions: 0))
        let text = ledger.summaryTextBySession(try ledger.summary(), try ledger.summaryBySession())
        let rows = cells(text)

        // Each reserved id gets its own quoted row; the real rows stay bare and are the only
        // bare rows with those names.
        XCTAssertEqual(rows.filter { $0.first == "\"TOTAL\"" }.count, 1, text)
        XCTAssertEqual(rows.filter { $0.first == "TOTAL" }.count, 1, text)
        XCTAssertEqual(rows.filter { $0.first == "\"(untagged)\"" }.count, 1, text)
        XCTAssertEqual(rows.filter { $0.first == "(untagged)" }.count, 1, text)
        XCTAssertEqual(rows.filter { $0.first == "sess-a" }.count, 1, "an ordinary id must stay bare: \(text)")

        // The bare TOTAL row is the summary row and carries the ledger totals, not the tagged id's.
        let total = try ledger.summary()
        XCTAssertEqual(rows.last, ["TOTAL", "\(total.runs)", "\(total.inputs)", "\(total.imageTokens)",
                                   "\(total.textTokens)", "\(total.saved)", "\(total.percent)", "\(total.redactions)"], text)
        XCTAssertEqual(rows.first { $0.first == "\"TOTAL\"" }?[5], "900", text)

        // The bare (untagged) row is the nil-session bucket; the quoted one is the tagged id.
        XCTAssertEqual(rows.first { $0.first == "(untagged)" }?[5], "200", text)
        XCTAssertEqual(rows.first { $0.first == "\"(untagged)\"" }?[5], "600", text)

        // The JSON output is untouched: every id is still verbatim.
        XCTAssertEqual(Set(try ledger.summaryBySession().compactMap(\.session)), ["TOTAL", "(untagged)", "sess-a"])
        XCTAssertEqual(try ledger.summaryBySession().map(\.label), ["TOTAL", "(untagged)", "sess-a", "(untagged)"])
    }

    func testSessionLabelQuotesOnlyReservedIds() {
        XCTAssertEqual(Ledger.sessionLabel("TOTAL"), "\"TOTAL\"")
        XCTAssertEqual(Ledger.sessionLabel("(untagged)"), "\"(untagged)\"")
        XCTAssertEqual(Ledger.sessionLabel("total"), "total", "the match is exact, not case-folded")
        XCTAssertEqual(Ledger.sessionLabel("TOTAL-1"), "TOTAL-1")
        XCTAssertEqual(Ledger.sessionLabel("a\nb"), "a?b", "the escape still runs on a plain id")
        XCTAssertEqual(Ledger.sessionLabel(nil), "(untagged)", "the real untagged bucket stays bare")
    }

    /// Padding hides whitespace at either end of a cell, so `TOTAL ` (or a no-break space) would
    /// still print exactly like the summary row; a reserved name with whitespace around it is
    /// quoted too. An id that already starts with a quote is quoted once more, so a caller's
    /// literal `"TOTAL"` cannot print like the quoted form of a tagged `TOTAL`.
    func testSessionLabelQuotesPaddedReservedIdsAndIdsThatStartWithAQuote() {
        XCTAssertEqual(Ledger.sessionLabel("TOTAL "), "\"TOTAL \"")
        XCTAssertEqual(Ledger.sessionLabel(" TOTAL"), "\" TOTAL\"")
        XCTAssertEqual(Ledger.sessionLabel("TOTAL\u{00A0}"), "\"TOTAL\u{00A0}\"")
        XCTAssertEqual(Ledger.sessionLabel("(untagged)\u{3000}"), "\"(untagged)\u{3000}\"")
        // Blank-rendering scalars that are not whitespace (pre-push review of the CHE-481 batch).
        XCTAssertEqual(Ledger.sessionLabel("TOTAL\u{2800}"), "\"TOTAL\u{2800}\"")
        XCTAssertEqual(Ledger.sessionLabel("\u{3164}TOTAL"), "\"\u{3164}TOTAL\"")
        XCTAssertEqual(Ledger.sessionLabel("(untagged)\u{FFA0}"), "\"(untagged)\u{FFA0}\"")
        // Default-ignorable marks render as nothing, even mid-word (Neon N1-2 on the CHE-481 batch).
        XCTAssertEqual(Ledger.sessionLabel("T\u{034F}OTAL"), "\"T\u{034F}OTAL\"")
        XCTAssertEqual(Ledger.sessionLabel("TOTAL\u{FE0F}"), "\"TOTAL\u{FE0F}\"")
        XCTAssertEqual(Ledger.sessionLabel("\u{17B4}(untagged)"), "\"\u{17B4}(untagged)\"")
        XCTAssertEqual(Ledger.sessionLabel("(untag\u{180B}ged)"), "\"(untag\u{180B}ged)\"")
        // Lookalike letters (Claude bot review of PR #263): Cyrillic Т О Т А plus Latin L, and
        // fullwidth parentheses, print like the reserved names, so any id past printable ASCII is quoted.
        XCTAssertEqual(Ledger.sessionLabel("\u{0422}\u{041E}\u{0422}\u{0410}L"), "\"\u{0422}\u{041E}\u{0422}\u{0410}L\"")
        XCTAssertEqual(Ledger.sessionLabel("\u{FF08}untagged\u{FF09}"), "\"\u{FF08}untagged\u{FF09}\"")
        XCTAssertEqual(Ledger.sessionLabel("caf\u{E9}"), "\"caf\u{E9}\"", "any id past printable ASCII is quoted")
        XCTAssertEqual(Ledger.sessionLabel("my session"), "my session", "an inner ASCII space stays bare")
        XCTAssertEqual(Ledger.sessionLabel("\"TOTAL\""), "\"\"TOTAL\"\"")
        XCTAssertEqual(Ledger.sessionLabel("\"x"), "\"\"x\"")
        // A quote after leading padding counts too (pre-push review of the #263 rebase).
        XCTAssertEqual(Ledger.sessionLabel(" \"TOTAL\""), "\" \"TOTAL\"\"")
        XCTAssertEqual(Ledger.sessionLabel("x\"y"), "x\"y", "a quote inside an ordinary id is left alone")
    }

    func testPaddedAndPreQuotedIdsCannotPrintAsAnotherRow() throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        for (i, id) in ["TOTAL", "\"TOTAL\"", "TOTAL ", "(untagged) "].enumerated() {
            try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 1000 + 100 * i, textTokens: 100, redactions: 0, session: id))
        }
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 300, textTokens: 100, redactions: 0))
        let text = ledger.summaryTextBySession(try ledger.summary(), try ledger.summaryBySession())
        // Each data row's session cell: drop the two-space indent and the seven number columns
        // (widths 7, 9, 14, 13, 14, 5, 11, each after a one-space gap: 80 characters), then the
        // spaces the table pads the cell with.
        let names = text.components(separatedBy: "\n").dropFirst(2)
            .filter { !$0.isEmpty && !$0.hasPrefix("  prompt_hook") }
            .map { line -> String in
                var cell = String(line.dropFirst(2).dropLast(80))
                while cell.last == " " { cell.removeLast() }
                return cell
            }
        XCTAssertEqual(names.count, 6, text)
        XCTAssertEqual(Set(names).count, names.count, "two rows print the same session cell: \(text)")
        XCTAssertEqual(names.filter { $0 == "TOTAL" }.count, 1, text)
        XCTAssertEqual(names.filter { $0 == "(untagged)" }.count, 1, text)
    }
}
