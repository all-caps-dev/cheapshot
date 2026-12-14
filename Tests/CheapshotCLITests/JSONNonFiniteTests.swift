// Swift. CHE-412: the --json builders must not trap or fail the run on a non-finite number, and
// must report a finite in-range box edge exactly. Follow-ups to CHE-229 (LineJSONEdgeTests).
// Each red run here was a crash (Int(_:) on an infinity) or a wrong value, never needing OCR.
import XCTest
import CoreGraphics
@testable import CheapshotCLI
@testable import CheapshotCore

final class JSONNonFiniteTests: XCTestCase {
    private func line(bbox: CGRect = CGRect(x: 10, y: 20, width: 100, height: 16),
                      confidence: Float = 0.5) -> RenderedLine {
        RenderedLine(n: 1, text: "plain line", bbox: bbox, confidence: confidence, fenced: false)
    }

    // MARK: item 1, `cheapshot mask --json` boxes

    /// A box wholly off the canvas pads and clips to CGRect.null, whose origin is infinite.
    /// `Masker.paint` skips it, so the JSON leaves it out instead of trapping on Int(inf).
    func testMaskBoxWhollyOffCanvasIsOmitted() throws {
        let off = MaskBox(rect: CGRect(x: -50, y: 0, width: 10, height: 10), reason: .redacted)
        XCTAssertTrue(Masker.painted(off.rect, width: 100, height: 100).isNull, "fixture must clip to null")
        let kept = MaskBox(rect: CGRect(x: 10, y: 10, width: 20, height: 10), reason: .lowConfidence)
        let out = CLI.maskBoxesJSON([off, kept], width: 100, height: 100)
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out.first?["reason"] as? String, "lowConfidence")
        // pad is 4, so the painted rect is (6, 6) to (34, 24).
        XCTAssertEqual(out.first?["bbox"] as? [Int], [6, 6, 34, 24])
        XCTAssertNoThrow(try Output.json(["boxes": out]))
    }

    /// A box that only touches the canvas edge clips to a zero-width rect: nothing is painted,
    /// so nothing is listed.
    func testMaskBoxClippedToEmptyIsOmitted() {
        let edge = MaskBox(rect: CGRect(x: 104, y: 10, width: 10, height: 10), reason: .redacted)
        let r = Masker.painted(edge.rect, width: 100, height: 100)
        XCTAssertTrue(r.isEmpty, "fixture must clip to an empty rect, got \(r)")
        XCTAssertEqual(CLI.maskBoxesJSON([edge], width: 100, height: 100).count, 0)
    }

    // MARK: item 3, non-finite line confidence

    /// A NaN or infinite confidence would make the whole payload unserializable, so one bad line
    /// failed the run with exit 1 and no results. It is reported as JSON null instead.
    func testNonFiniteConfidenceIsNullAndThePayloadSerializes() throws {
        for c in [Float.nan, .infinity, -.infinity] {
            let out = CLI.lineJSON(alreadyRedacted: [line(confidence: c), line(confidence: 0.75)])
            XCTAssertTrue(out[0]["confidence"] is NSNull, "confidence \(c) should be null")
            XCTAssertEqual(out[1]["confidence"] as? Double, 0.75)
            XCTAssertNoThrow(try Output.json(CLI.payload([["lines": out]], imageTokens: 0, textTokens: 0, redacted: true)),
                             "confidence \(c)")
        }
    }

    // MARK: item 4, finite edges at or past Int32.max

    /// A finite edge at or past Int32.max is still inside the Int range on 64-bit, where main
    /// reported it exactly. CHE-229 zeroed the whole box; it is exact again.
    func testFiniteEdgePastInt32IsExact() throws {
        let out = CLI.lineJSON(alreadyRedacted: [line(bbox: CGRect(x: 3e9, y: 0, width: 10, height: 10))])
        XCTAssertEqual(out.first?["bbox"] as? [Int], [3_000_000_000, 0, 3_000_000_010, 10])
        let atMax = CGFloat(Int32.max)
        XCTAssertEqual(CLI.jsonBBox(CGRect(x: atMax, y: -atMax, width: 0, height: 0)),
                       [Int(Int32.max), -Int(Int32.max), Int(Int32.max), -Int(Int32.max)])
    }
}
