// Swift. Pins the CHE-152 floor guard's edges in `Masker.mask` on an unbanded image (CHE-205),
// where `mask` hands `ocr.floor` straight to `settle`: a floor read that
// throws fails the whole mask with that error, a floor read that is never needed is never called,
// an empty floor read ends the round as main does, and a floor read that keeps finding fresh
// risky lines runs the loop to its maxRounds refusal. Tests only: nothing under Sources changes.
// The banded path (phase 1 reads `ocr.mainFloor`, phase 2 reads `ocr.floor` plus `extra:`) is not
// pinned here: every fixture canvas is short enough that `Bands.plan` is empty.
//
// The fixtures are MaskRereadTests' own (oneColumn, prose, mono, spanRule), copied because they
// are private there. The canvas is 720 px wide, so x 480 lies right of every oneColumn line (the
// email line ends at x 442); a floor line placed there is always fresh, never inside paint.
import XCTest
import Foundation
import CoreGraphics
@testable import CheapshotCore
@testable import CheapshotPortable

final class MaskFloorGuardPinTests: XCTestCase {
    private static let floor: Float = 0.3

    // MARK: - fixtures, copied from MaskRereadTests (its redactor helper and CHE-152 fixtures)

    private func redactor(_ rules: [[String: Any]]) throws -> Redactor {
        Redactor(customRules: try RuleFile.parse(try JSONSerialization.data(withJSONObject: rules)))
    }

    private func prose(_ text: String, row: Int, x: CGFloat = 10, pitch: CGFloat = 30, dy: CGFloat = 0,
                       confidence: Float = 0.95, width: CGFloat? = nil) -> OCRLine {
        OCRLine(text: text, bbox: CGRect(x: x, y: 10 + CGFloat(row) * pitch + dy, width: width ?? max(7, CGFloat(text.count) * 7.5), height: 16),
                confidence: confidence, cellWidth: 7, cellVariation: 0.2)
    }

    private func mono(_ text: String, row: Int, pitch: CGFloat = 30) -> OCRLine {
        OCRLine(text: text, bbox: CGRect(x: 10, y: 10 + CGFloat(row) * pitch, width: max(8, CGFloat(text.count) * 8), height: 16),
                confidence: 0.95, cellWidth: 8, cellVariation: 0.01)
    }

    /// The rule of the fixtures: it consumes the ``` line between `alpha` and the run that starts
    /// with `charlie1`, so it matches only on a page where that fence sits right after `alpha`.
    private func spanRule() throws -> Redactor { try redactor([["name": "SPAN", "pattern": #"alpha\n[^\n]*\ncharlie"#]]) }

    /// One column (the planner's probe, adapted). Round 0 matches neither with nor without fence
    /// lines: the two builtin-redacted prose lines sit between `alpha` and the run. Once they and
    /// the long monospace email line are painted, the masked copy's text output reads
    /// `alpha`, ```, `charlie1`, which the rule redacts. `phantom`: once the email line is
    /// painted, the confidence-0 passes also read a wide, non-voting line at confidence 0.1
    /// inside its box, which breaks the run there, so no fence follows `alpha`. That line is what
    /// makes the round reach the floor read at all (CHE-152).
    private func oneColumn(phantom: Bool) -> MaskDifferentialTests.Script {
        let email = OCRLine(text: MaskDifferentialTests.mail + " and a long tail of words here",
                            bbox: CGRect(x: 10, y: 130, width: 54 * 8, height: 16), confidence: 0.95, cellWidth: 8, cellVariation: 0.01)
        let lines = [prose("alpha", row: 0), prose(MaskDifferentialTests.password, row: 1),
                     prose(MaskDifferentialTests.assemble("token: hunter3" + MaskDifferentialTests.m + "secret8x"), row: 2),
                     mono("charlie1", row: 3), email, mono("delta444", row: 5), mono("echo3333", row: 6), mono("foxtrot5", row: 7)]
        var script = MaskDifferentialTests.Script(lines: lines)
        if phantom {
            script.phantom = OCRLine(text: "zz zzz zz", bbox: email.bbox.insetBy(dx: 2, dy: 2), confidence: 0.1, cellWidth: 9, cellVariation: 0.5)
            script.phantomHome = email.bbox
        }
        return script
    }

    // MARK: - helpers

    /// A test-local error, so (a) can prove the floor's own error comes out rather than a
    /// `Masker.Failure` wrapping it.
    struct FloorBoom: Error {}

    private final class FloorCalls { var n = 0 }

    private func image(_ script: MaskDifferentialTests.Script) -> CGImage {
        MaskDifferentialTests.canvas(for: script.lines)
    }

    private func mask(_ script: MaskDifferentialTests.Script, _ floor: @escaping (CGImage, Float) throws -> [RenderedLine]) throws -> MaskResult {
        var source = script.ocr
        // Every floor read must get the call's own threshold, not 0 like the confidence-0 passes.
        source.floor = { img, f in
            XCTAssertEqual(f, Self.floor, "the floor read did not get the call's minConfidence")
            return try floor(img, f)
        }
        return try Masker.mask(image(script), redactor: try spanRule(), minConfidence: Self.floor, ocr: source)
    }

    // MARK: - (a) a throwing floor read fails a mask main completed

    /// With a phantom the round 1 passes find nothing fresh, so the round reads the floor page
    /// and that read's own error must come out of `mask` unchanged, not as a `Masker.Failure`.
    /// It runs once: the throw ends the loop before any later round could call it.
    func testAThrowingFloorFailsTheMaskAndRunsOnce() throws {
        let calls = FloorCalls()
        XCTAssertThrowsError(try mask(oneColumn(phantom: true)) { _, _ in
            calls.n += 1
            throw FloorBoom()
        }) { error in
            XCTAssertTrue(error is FloorBoom, "not a FloorBoom: \(error)")
            XCTAssertFalse(error is Masker.Failure, "the floor's error was replaced by a Masker.Failure: \(error)")
        }
        XCTAssertEqual(calls.n, 1)
    }

    // MARK: - (b) a floor read that is never needed is never called

    /// Without the phantom no pass holds a line under the floor, so the round may end on its own
    /// passes: the floor is never read, and the throwing closure is never called. The loop paints
    /// the fence hit in round 1 and ends in round 2, as MaskRereadTests pins.
    func testAThrowingFloorIsNeverCalledWithoutAnUnderFloorLine() throws {
        let calls = FloorCalls()
        let result = try mask(oneColumn(phantom: false)) { _, _ in
            calls.n += 1
            throw FloorBoom()
        }
        XCTAssertEqual(result.rounds, 2)
        XCTAssertEqual(calls.n, 0)
        let texts = scriptVisible(oneColumn(phantom: false), result.image)
        XCTAssertFalse(texts.contains("alpha"), "showing \(texts)")
        XCTAssertFalse(texts.contains("charlie1"), "showing \(texts)")
    }

    // MARK: - (c) an empty floor read ends the round, as main does

    /// The floor read is what main does not have, but its answer is treated the same: an empty
    /// page leaves nothing fresh, so the round ends and the copy comes back with `alpha` still
    /// showing (see `Masker.OCRSource.floor` in Sources/CheapshotCore/Mask/Masker.swift). Pins that the guard does not add a round of its own.
    func testAnEmptyFloorReadEndsTheRound() throws {
        let calls = FloorCalls()
        let script = oneColumn(phantom: true)
        let result = try mask(script) { _, _ in
            calls.n += 1
            return []
        }
        XCTAssertEqual(result.rounds, 1)
        XCTAssertEqual(calls.n, 1)
        // This pins a known gap, not a contract: the SPAN hit stays unpainted, which
        // `Masker.OCRSource.floor` documents as accepted for a thin read (CHE-152). When that gap
        // is closed (an empty floor read after an under-floor pass refuses or re-runs), flip this.
        let texts = scriptVisible(script, result.image)
        XCTAssertTrue(texts.contains("alpha"),
                      "the known CHE-152 gap changed: alpha is no longer showing; update this pin: \(texts)")
        // Round 0's paint survives the empty-floor exit: the copy, not the original, comes back.
        XCTAssertFalse(texts.contains(MaskDifferentialTests.password), "the password line shows on the returned copy: \(texts)")
        XCTAssertFalse(texts.contains(where: { $0.contains(MaskDifferentialTests.mail) }), "the email line shows on the returned copy: \(texts)")
    }

    // MARK: - (d) a floor read that keeps finding fresh risky lines reaches the refusal

    /// Each floor read answers with the builtin-redacted password line at x 480 (right of every
    /// oneColumn line, so never inside paint), one row lower per call. Every round paints it and
    /// the next call finds another, so all three rounds spend a floor read and `mask` throws the
    /// maxRounds refusal with that exact message.
    func testAFloorReadThatKeepsFindingRiskyLinesReachesTheRefusal() throws {
        let calls = FloorCalls()
        let script = oneColumn(phantom: true)
        func floorLine(_ k: Int) -> OCRLine {
            OCRLine(text: MaskDifferentialTests.password,
                    bbox: CGRect(x: 480, y: 10 + 30 * CGFloat(k), width: 200, height: 16), confidence: 0.95)
        }
        XCTAssertThrowsError(try mask(script) { img, _ in
            let k = calls.n
            calls.n += 1
            // The previous call's line was painted on the copy this read sees.
            if k > 0 {
                XCTAssertTrue(script.pixels.isBlack(img, at: floorLine(k - 1).bbox),
                              "floor read \(k) saw an unpainted copy of the line read \(k - 1) found")
            }
            return Layout.render([floorLine(k)])
        }) { error in
            guard let failure = error as? Masker.Failure else { return XCTFail("not a Masker.Failure: \(error)") }
            XCTAssertEqual(failure.kind, .unconfirmed)
            XCTAssertEqual(failure.message, "the masked copy still showed risky text after 3 rounds; nothing was written")
        }
        XCTAssertEqual(calls.n, Masker.maxRounds)
    }

    /// `script.visible` on `image` without phantoms, the way MaskRereadTests reads the copy.
    private func scriptVisible(_ script: MaskDifferentialTests.Script, _ image: CGImage) -> [String] {
        script.visible(image, phantoms: false).map(\.text)
    }
}
