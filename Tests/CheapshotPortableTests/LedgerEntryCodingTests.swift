import XCTest
@testable import CheapshotPortable

/// Pins how LedgerEntry encodes and decodes on disk (CHE-154): the JSON key names, the derived
/// `saved` value, the optional raw/rules_off fields, pass-through lines, and the timestamp
/// helpers. A queued card may add a field later, so the key assertions are subset checks and the
/// sorted-order check only walks the keys this test names, never an exact key set.
final class LedgerEntryCodingTests: XCTestCase {

    func testEncodesRawRulesOffAndDerivedSavedAsSortedJSON() throws {
        let entry = LedgerEntry(ts: "2026-01-01T00:00:00Z", mode: "image", inputs: 1,
                                imageTokens: 10, textTokens: 3, redactions: 0, raw: true, rulesOff: 2)
        let data = try Ledger.encoder.encode(entry)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        // Subset, not the exact set: a queued card adds a field.
        XCTAssertEqual(object["image_tokens"] as? Int, 10)
        XCTAssertEqual(object["inputs"] as? Int, 1)
        XCTAssertEqual(object["mode"] as? String, "image")
        XCTAssertEqual(object["raw"] as? Bool, true)
        XCTAssertEqual(object["redactions"] as? Int, 0)
        XCTAssertEqual(object["rules_off"] as? Int, 2)
        XCTAssertEqual(object["saved"] as? Int, 7)
        XCTAssertEqual(object["text_tokens"] as? Int, 3)
        XCTAssertEqual(object["ts"] as? String, "2026-01-01T00:00:00Z")

        // The on-disk line must be deterministic and sorted, so ledger diffs stay readable.
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        var cursor = text.startIndex
        for key in ["image_tokens", "inputs", "mode", "raw", "redactions", "rules_off", "saved", "text_tokens", "ts"] {
            let token = "\"\(key)\":"
            let range = try XCTUnwrap(text.range(of: token, range: cursor..<text.endIndex),
                                      "missing or out of order: \(token) in \(text)")
            cursor = range.upperBound
        }

        let decoded = try JSONDecoder().decode(LedgerEntry.self, from: data)
        XCTAssertEqual(decoded, entry)
    }

    func testDecodingKeepsAStoredSavedValue() throws {
        let json = #"{"image_tokens":100,"inputs":1,"mode":"image","redactions":0,"saved":99,"text_tokens":10,"ts":"2026-01-01T00:00:00Z"}"#
        let entry = try JSONDecoder().decode(LedgerEntry.self, from: Data(json.utf8))
        XCTAssertEqual(entry.saved, 99, "decoding must not recompute saved from the tokens")
        XCTAssertEqual(entry.imageTokens, 100)
        XCTAssertEqual(entry.textTokens, 10)
    }

    func testDecodingWithoutSavedThrows() {
        let json = #"{"image_tokens":100,"inputs":1,"mode":"image","redactions":0,"text_tokens":10,"ts":"2026-01-01T00:00:00Z"}"#
        XCTAssertThrowsError(try JSONDecoder().decode(LedgerEntry.self, from: Data(json.utf8)))
    }

    func testPassthroughReasonsArePinned() {
        XCTAssertEqual(LedgerEntry.passthroughReasons, ["allow", "passthrough_env", "error", "over_cap", "no_text"])
    }

    func testPassthroughEntryCarriesNoTokensAndItsReason() {
        let entry = LedgerEntry.passthrough(reason: "error", ts: "t")
        XCTAssertEqual(entry.mode, "passthrough")
        XCTAssertEqual(entry.inputs, 1)
        XCTAssertEqual(entry.saved, 0)
        XCTAssertEqual(entry.imageTokens, 0)
        XCTAssertEqual(entry.textTokens, 0)
        XCTAssertEqual(entry.passthroughReason, "error")
        XCTAssertEqual(entry.ts, "t")
        XCTAssertTrue(entry.isPassthrough)
    }

    func testDateParsesOnlyTheLedgerTimestampFormat() {
        XCTAssertNil(LedgerEntry(ts: "garbage", mode: "image", inputs: 1, imageTokens: 1, textTokens: 0, redactions: 0).date)
        XCTAssertNotNil(LedgerEntry(ts: "2026-01-01T00:00:00Z", mode: "image", inputs: 1, imageTokens: 1, textTokens: 0, redactions: 0).date)
    }

    func testNowMatchesTheLedgerTimestampFormat() {
        let now = LedgerEntry.now()
        XCTAssertNotNil(now.range(of: #"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$"#, options: .regularExpression), now)
        XCTAssertNotNil(LedgerEntry(ts: now, mode: "image", inputs: 1, imageTokens: 1, textTokens: 0, redactions: 0).date)
    }
}
