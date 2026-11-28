// Swift. CHE-132 item 2: the `--json` `lines` array must never carry a secret that `text` hides.
//
// `Pipeline.redactLines` redacts the lines joined and splits the result back. When a custom
// rule's match eats a newline the split comes back short, and the old code then redacted each
// line on its own, which left the second half of a two-line hit (and any hit that needs the line
// above) in clear. Now every line of such a page is withheld: its number, box, confidence and
// fence stay, and its text is `Pipeline.withheldLineText`.
//
// Rules come from `RuleFile.parse`, which is what `--rules` produces. Secret-shaped strings are
// joined at runtime from parts around a marker (the same marker as GoldenTests.joinMarker), so no
// whole fake secret sits in this file.
import XCTest
import CoreGraphics
@testable import CheapshotCore

final class RedactLinesWithheldTests: XCTestCase {
    /// Same value as GoldenTests.joinMarker, which lives in another test target.
    static let joinMarker = "\u{27E6}\u{27E7}"
    static func assemble(_ raw: String) -> String { raw.replacingOccurrences(of: joinMarker, with: "") }

    static let hex = assemble("b1946ac924" + joinMarker + "92d2347f2a")
    static let otherHex = assemble("0123456789" + joinMarker + "abcdef0123")
    static let fakeMail = assemble("jane.doe" + joinMarker + "@example.com")

    /// MYCREDS eats a newline; AFTER needs the line above to fire.
    func redactor() throws -> Redactor {
        Redactor(customRules: try RuleFile.parse(try JSONSerialization.data(withJSONObject: [
            ["name": "MYCREDS", "pattern": #"creds-begin\n[0-9a-f]{20}"#],
            ["name": "AFTER", "pattern": #"(?<=after-marker\n)[0-9a-f]{20}"#],
        ])))
    }

    /// Distinct non-zero boxes, varied confidence, one fenced line, so nothing passes by default.
    func lines(_ texts: [String]) -> [RenderedLine] {
        texts.enumerated().map { i, t in
            RenderedLine(n: i + 1, text: t,
                         bbox: CGRect(x: 3.5 + Double(i), y: 10 + 18 * Double(i), width: 120 + Double(i), height: 16),
                         confidence: i == 1 ? 0.42 : 0.9, fenced: i == 2)
        }
    }

    func assertGeometryKept(_ out: [RenderedLine], _ input: [RenderedLine], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(out.map(\.n), input.map(\.n), file: file, line: line)
        XCTAssertEqual(out.map(\.bbox), input.map(\.bbox), file: file, line: line)
        XCTAssertEqual(out.map(\.confidence), input.map(\.confidence), file: file, line: line)
        XCTAssertEqual(out.map(\.fenced), input.map(\.fenced), file: file, line: line)
    }

    func testTwoLineCustomRuleSecretIsNotInLines() throws {
        let r = try redactor()
        let input = lines(["intro", "creds-begin", Self.hex, "mail \(Self.fakeMail)"])
        let out = Pipeline.redactLines(input, with: .redact(r))
        XCTAssertEqual(out.count, input.count)
        XCTAssertFalse(out.contains { $0.text.contains(Self.hex) }, "hex leaked: \(out.map(\.text))")
        XCTAssertFalse(out.contains { $0.text.contains(Self.fakeMail) }, "address leaked: \(out.map(\.text))")
        XCTAssertEqual(out.map(\.text), Array(repeating: Pipeline.withheldLineText, count: input.count))
        assertGeometryKept(out, input)
        // The document text is not affected: it still carries the exact redaction.
        let joined = input.map(\.text).joined(separator: "\n")
        XCTAssertEqual(Pipeline.redact(joined, with: .redact(r)).text, "intro\n[MYCREDS]\nmail [EMAIL]")
    }

    func testNeighbourHitIsNotLostWhenAnotherRuleEatsANewline() throws {
        let input = lines(["creds-begin", Self.hex, "after-marker", Self.otherHex])
        let out = Pipeline.redactLines(input, with: .redact(try redactor()))
        XCTAssertFalse(out.contains { $0.text.contains(Self.hex) || $0.text.contains(Self.otherHex) },
                       "a hex value leaked: \(out.map(\.text))")
        XCTAssertEqual(out.map(\.text), Array(repeating: Pipeline.withheldLineText, count: input.count))
        assertGeometryKept(out, input)
    }

    func testLinesStillMatchTheDocumentWhenNoNewlineIsEaten() throws {
        let r = try redactor()
        let input = lines(["x", "after-marker", Self.otherHex, "mail \(Self.fakeMail)"])
        let out = Pipeline.redactLines(input, with: .redact(r))
        XCTAssertEqual(out.map(\.text), ["x", "after-marker", "[AFTER]", "mail [EMAIL]"])
        assertGeometryKept(out, input)
        // --raw leaves every line exactly as read, including a page a rule would have withheld.
        XCTAssertEqual(Pipeline.redactLines(input, with: .raw), input)
        let eaten = lines(["intro", "creds-begin", Self.hex, "mail \(Self.fakeMail)"])
        XCTAssertEqual(Pipeline.redactLines(eaten, with: .raw), eaten)
        XCTAssertEqual(Pipeline.redactLines([], with: .redact(r)), [])
    }
}
