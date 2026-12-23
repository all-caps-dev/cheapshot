// Swift. Pipeline helpers' edges (CHE-698): `placeholderNames` on a raw redaction, `pieces` on a
// line with an unclosed bracket, and `overlapsHalf` on a zero-area intersection. Pure values, no
// Vision and no image. The page lines here are plain words, not secrets.
import XCTest
import CoreGraphics
@testable import CheapshotCore

final class PipelineHelperEdgeTests: XCTestCase {
    // G7: a raw redaction writes no placeholders, so no name can be counted on a line.
    func testPlaceholderNamesIsEmptyForRaw() {
        XCTAssertEqual(Pipeline.placeholderNames(.raw), [])
    }

    // G8: with no closing bracket the rest of the line stays literal, in one piece, and no token
    // is claimed. A `.first?.token` check alone would also pass on an empty result, so the count
    // and the literal are asserted too.
    func testPiecesKeepsAnUnclosedBracketLiteral() throws {
        // "a [R" names a known placeholder, so only the missing "]" keeps it literal.
        for line in ["a [bc", "a [R"] {
            let p = Pipeline.pieces(line, names: ["R"])
            XCTAssertEqual(p.count, 1, line)
            let first = try XCTUnwrap(p.first)
            XCTAssertEqual(first.literal, line)
            XCTAssertNil(first.token, line)
        }
    }

    // G10: a zero-width box inside another has an empty intersection. Without the area guard the
    // test below it would pass (`0 >= 0`), so this is the only shape that pins the refusal.
    func testOverlapsHalfRefusesAZeroAreaIntersection() {
        XCTAssertFalse(Pipeline.overlapsHalf(CGRect(x: 0, y: 0, width: 0, height: 10),
                                             CGRect(x: 0, y: 0, width: 10, height: 10)))
        // Control: the same boxes with width would overlap.
        XCTAssertTrue(Pipeline.overlapsHalf(CGRect(x: 0, y: 0, width: 5, height: 10),
                                            CGRect(x: 0, y: 0, width: 10, height: 10)))
    }

    // Astra review of CHE-483: a default rules file whose names print the same once put in the
    // placeholder shape (`my-rule`, `MY_RULE`) loaded before CHE-483. At that time the default
    // file only warned when it could not load, so a refusal there dropped every custom mask, even
    // under --all-rules. (A default file that cannot load is an error now, and such a file still
    // loads.) Both masks must still apply. The values are custom-only: no built-in takes them.
    func testDefaultRulesFileWithNamesThatPrintAlikeKeepsEveryCustomMask() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("rules.json")
        try #"[{"name":"my-rule","pattern":"zqalpha\\d+"},{"name":"MY_RULE","pattern":"zqbeta\\d+"}]"#
            .write(to: file, atomically: true, encoding: .utf8)
        var warnings: [String] = []
        let selection = try Pipeline.ruleSelection(rules: .init(url: file, named: false), policy: .allRules) { warnings.append($0) }
        XCTAssertEqual(selection.customRules.map(\.name), ["MY_RULE_2", "MY_RULE"])
        XCTAssertFalse(warnings.contains { $0.contains("ignoring") }, "\(warnings)")
        XCTAssertEqual(Redactor(selection: selection).redact("id zqalpha77 and zqbeta88").text,
                       "id [MY_RULE_2] and [MY_RULE]")
    }
}
