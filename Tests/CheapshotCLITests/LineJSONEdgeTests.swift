import XCTest
import CoreGraphics
@testable import CheapshotCLI
@testable import CheapshotCore

/// CHE-229: a non-finite or out-of-range bbox edge must not trap `--json`. `lineJSON` ran
/// `Int(_:)` on every edge unchecked, and `Int(_:)` traps on a NaN, an infinity, or a finite
/// value past the Int range. The PDF text lane reaches it with `PDFSelection.bounds(for:)`
/// boxes, which nothing filters. On main the NaN and 1e300 cases crash the process, so the
/// red run is a crash rather than a failure count.
final class LineJSONEdgeTests: XCTestCase {
    private func line(bbox: CGRect, text: String = "plain line",
                      n: Int = 7, confidence: Float = 0.5) -> RenderedLine {
        RenderedLine(n: n, text: text, bbox: bbox, confidence: confidence, fenced: false)
    }

    /// The box changed; everything else in the line is untouched.
    private func assertRestOfLineUnchanged(_ object: [String: Any], _ original: RenderedLine,
                                           file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(object["n"] as? Int, original.n, file: file, line: line)
        XCTAssertEqual(object["text"] as? String, original.text, file: file, line: line)
        XCTAssertEqual(object["confidence"] as? Double, Double(original.confidence), file: file, line: line)
    }

    /// A NaN edge means the box has no usable bounds: the whole box becomes zero.
    func testNaNBboxEdgeDoesNotTrapAndZeroesTheBox() throws {
        let l = line(bbox: CGRect(x: CGFloat.nan, y: 0, width: 10, height: 10))
        let out = CLI.lineJSON(alreadyRedacted: [l])
        let o = try XCTUnwrap(out.first)
        XCTAssertEqual(o["bbox"] as? [Int], [0, 0, 0, 0])
        assertRestOfLineUnchanged(o, l)
        XCTAssertNoThrow(try Output.json(CLI.payload([["lines": out]], imageTokens: 0, textTokens: 0)))
    }

    /// A finite edge past the Int range is rounded then clamped to the Int32 ends as a CGFloat
    /// before the Int conversion, so it cannot trap.
    func testHugeFiniteBboxEdgesClampToTheInt32Ends() throws {
        let l = line(bbox: CGRect(x: 1e300, y: -1e300, width: 10, height: 10))
        let out = CLI.lineJSON(alreadyRedacted: [l])
        let o = try XCTUnwrap(out.first)
        XCTAssertEqual(o["bbox"] as? [Int], [2147483647, -2147483648, 2147483647, -2147483648])
        assertRestOfLineUnchanged(o, l)
        XCTAssertNoThrow(try Output.json(CLI.payload([["lines": out]], imageTokens: 0, textTokens: 0)))
    }

    /// An infinite width (built from a finite origin, so the rect is not CGRectNull) zeroes the
    /// box instead of trapping or reporting Int32.max as a real coordinate.
    func testInfiniteBboxWidthZeroesTheBox() throws {
        let l = line(bbox: CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 10))
        let out = CLI.lineJSON(alreadyRedacted: [l])
        let o = try XCTUnwrap(out.first)
        XCTAssertEqual(o["bbox"] as? [Int], [0, 0, 0, 0])
        assertRestOfLineUnchanged(o, l)
        XCTAssertNoThrow(try Output.json(CLI.payload([["lines": out]], imageTokens: 0, textTokens: 0)))
    }

    /// A NaN height leaves maxY NaN; the box is zeroed rather than coming out inverted.
    func testNaNBboxHeightZeroesTheBox() throws {
        let l = line(bbox: CGRect(x: 5, y: 5, width: 10, height: CGFloat.nan))
        let out = CLI.lineJSON(alreadyRedacted: [l])
        let o = try XCTUnwrap(out.first)
        XCTAssertEqual(o["bbox"] as? [Int], [0, 0, 0, 0])
        assertRestOfLineUnchanged(o, l)
    }

    /// The edge helper on its own: both infinities and both huge finite ends land exactly on
    /// the Int32 ends, NaN on 0.
    func testJSONEdgeEndsAreExact() {
        XCTAssertEqual(CLI.jsonEdge(.infinity), Int(Int32.max))
        XCTAssertEqual(CLI.jsonEdge(-.infinity), Int(Int32.min))
        XCTAssertEqual(CLI.jsonEdge(1e300), Int(Int32.max))
        XCTAssertEqual(CLI.jsonEdge(-1e300), Int(Int32.min))
        XCTAssertEqual(CLI.jsonEdge(.nan), 0)
        XCTAssertEqual(CLI.jsonEdge(-2.5), -3)
    }

    /// A negative-infinity origin zeroes the box too.
    func testNegativeInfiniteBboxEdgeZeroesTheBox() throws {
        let l = line(bbox: CGRect(x: -CGFloat.infinity, y: 0, width: 10, height: 10))
        let out = CLI.lineJSON(alreadyRedacted: [l])
        XCTAssertEqual(try XCTUnwrap(out.first)["bbox"] as? [Int], [0, 0, 0, 0])
    }

    /// The ordinary path is unchanged: rounding to the nearest pixel, top-left origin.
    func testOrdinaryBoxIsUnchanged() throws {
        let l = line(bbox: CGRect(x: 10.4, y: 20.6, width: 100, height: 16))
        let out = CLI.lineJSON(alreadyRedacted: [l])
        let o = try XCTUnwrap(out.first)
        XCTAssertEqual(o["bbox"] as? [Int], [10, 21, 110, 37])
        assertRestOfLineUnchanged(o, l)
    }
}
