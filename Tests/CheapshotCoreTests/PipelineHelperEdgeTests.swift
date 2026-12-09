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
}
