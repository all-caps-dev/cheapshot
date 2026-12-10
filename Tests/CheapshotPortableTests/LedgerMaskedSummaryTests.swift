// Swift. #pixels PR 1, the ledger side: `masked` is a known pass-through reason, and
// `Ledger.summary` counts masked lines in `maskedImages` while keeping them out of every savings
// figure, exactly like the other pass-through lines.
import XCTest
@testable import CheapshotPortable

final class LedgerMaskedSummaryTests: XCTestCase {
    var tmp: URL!
    var ledger: Ledger!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ledger-masked-summary-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    func testMaskedIsAKnownReason() {
        XCTAssertTrue(LedgerEntry.passthroughReasons.contains("masked"))
        // Appended at the end, so the refusal message keeps its old prefix (as viaValues does).
        XCTAssertEqual(LedgerEntry.passthroughReasons.last, "masked")
    }

    /// The on-disk form of a masked line with both tags: zero tokens, a reason, no path.
    func testMaskedLineOnDisk() throws {
        var e = LedgerEntry.passthrough(reason: "masked", ts: "2026-12-10T00:00:00Z")
        e.via = "read_hook"; e.session = "s1"
        try ledger.append(e)
        let body = try String(contentsOf: ledger.url, encoding: .utf8)
        XCTAssertEqual(body, #"{"image_tokens":0,"inputs":1,"mode":"passthrough","passthrough_reason":"masked","redactions":0,"saved":0,"session":"s1","text_tokens":0,"ts":"2026-12-10T00:00:00Z","via":"read_hook"}"# + "\n")
    }

    func testSummaryCountsMaskedAndKeepsSavingsUnchanged() throws {
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 2000, textTokens: 100, redactions: 1, via: "read_hook"))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 1000, textTokens: 100, redactions: 0, via: "prompt_hook"))
        let before = try ledger.summary()
        XCTAssertEqual(before.maskedImages, 0)

        var tagged = LedgerEntry.passthrough(reason: "masked"); tagged.via = "mcp"; tagged.session = "x"
        try ledger.append(tagged)
        try ledger.append(.passthrough(reason: "masked"))
        try ledger.append(.passthrough(reason: "allow"))
        let after = try ledger.summary()

        XCTAssertEqual(after.maskedImages, 2)
        XCTAssertEqual(after.passthroughs, 3)
        // Every savings and run figure is exactly what it was before the pass-through lines.
        XCTAssertEqual(after.runs, before.runs)
        XCTAssertEqual(after.inputs, before.inputs)
        XCTAssertEqual(after.imageTokens, before.imageTokens)
        XCTAssertEqual(after.textTokens, before.textTokens)
        XCTAssertEqual(after.saved, before.saved)
        XCTAssertEqual(after.savedReal, before.savedReal)
        XCTAssertEqual(after.savedAlongside, before.savedAlongside)
        XCTAssertEqual(after.percent, before.percent)
        XCTAssertEqual(after.percentReal, before.percentReal)
        XCTAssertEqual(after.redactions, before.redactions)
        XCTAssertEqual(after.days, before.days)
    }

    func testSummaryTextPrintsTheMaskedLineOnlyWhenThereIsOne() throws {
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 1000, textTokens: 100, redactions: 0))
        try ledger.append(.passthrough(reason: "allow"))
        XCTAssertFalse(ledger.summaryText(try ledger.summary()).contains("masked"))

        try ledger.append(.passthrough(reason: "masked"))
        let text = ledger.summaryText(try ledger.summary())
        XCTAssertTrue(text.contains("  passthroughs   2\n"), text)
        // The label pads to the same 15 columns as every other row, so the value lines up.
        XCTAssertTrue(text.contains("\n  masked images  1  (pixels sent, not in saved)\n"), text)
    }

    /// The JSON form of the summary type carries the count under `masked_images`.
    func testSummaryEncodesMaskedImages() throws {
        try ledger.append(.passthrough(reason: "masked"))
        let data = try JSONEncoder().encode(try ledger.summary())
        let o = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(o["masked_images"] as? Int, 1)
    }

    /// A summary built without the new argument (callers from before #pixels) counts zero.
    func testSummaryInitDefaultsMaskedToZero() {
        let s = LedgerSummary(days: 1, runs: 1, inputs: 1, imageTokens: 100, textTokens: 10, saved: 90, redactions: 0, percent: 90)
        XCTAssertEqual(s.maskedImages, 0)
    }
}
