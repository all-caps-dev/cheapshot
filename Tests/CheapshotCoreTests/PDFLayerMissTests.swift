import XCTest
@testable import CheapshotCore
#if os(macOS)
import AppKit
#endif

/// Pins the boundaries `layerMisses` uses to decide a text layer dropped a line: the
/// `minimumLinePairs` floor and the strict `> missingLineShare` test, and the font check behind
/// `fenced`. Pure computation, no Vision and no PDF fixtures.
final class PDFLayerMissTests: XCTestCase {
    /// An empty layer accounts for nothing, so every judged line is a miss. Two word pairs is
    /// under the floor and is never judged; three pairs is judged and is wholly missing.
    func testEmptyLayerScoresOnlyLinesAtOrAboveThePairFloor() {
        XCTAssertEqual(PDFSource.layerMisses(layer: "", ocrLines: ["alpha beta gamma"]), 0,
                       "two word pairs is under minimumLinePairs, so the line is not judged")
        XCTAssertEqual(PDFSource.layerMisses(layer: "", ocrLines: ["alpha beta gamma delta"]), 1,
                       "three word pairs is judged, and none of them are in the layer")
        // Two four-word lines each carry three pairs; "x y" carries one and is not judged.
        XCTAssertEqual(PDFSource.layerMisses(layer: "", ocrLines: ["alpha beta gamma delta", "one two three four", "x y"]), 2)
    }

    /// Exactly half the pairs missing is not a miss (the share must be strictly greater than
    /// `missingLineShare`); a little more than half is.
    func testExactlyHalfMissingIsNotAMiss() {
        XCTAssertEqual(PDFSource.layerMisses(layer: "alpha beta gamma",
                                             ocrLines: ["alpha beta gamma delta epsilon"]), 0,
                       "two of four pairs are missing, which is exactly the share and not over it")
        XCTAssertEqual(PDFSource.layerMisses(layer: "alpha beta",
                                             ocrLines: ["alpha beta gamma delta epsilon"]), 1,
                       "three of four pairs are missing, which is over the share")
    }

    /// The layer's lines are joined into one word stream before pairing (`flatMap` in
    /// `layerMisses`), so a pair can span a layer line break. Per-line pairing would score the
    /// first case below as a miss (two of three pairs missing); the flattened layer holds
    /// "beta gamma" across its break, so only one of three is missing and the line is kept.
    func testLayerPairsCrossLayerLineBreaks() {
        XCTAssertEqual(PDFSource.layerMisses(layer: "alpha beta\ngamma delta",
                                             ocrLines: ["alpha beta gamma zeta"]), 0,
                       "'beta gamma' spans the layer's line break and still counts as known")
        XCTAssertEqual(PDFSource.layerMisses(layer: "alpha\ngamma beta delta",
                                             ocrLines: ["alpha beta gamma delta"]), 1,
                       "the flattened layer holds 'alpha gamma', 'gamma beta' and 'beta delta', so all three OCR pairs miss")
    }

    #if os(macOS)
    /// A fixed-pitch font attribute is what fences a text-lane line. Anything that is not a font,
    /// and a proportional font, must not fence.
    func testIsFixedPitchOnlyForMonospacedFonts() throws {
        let menlo = try XCTUnwrap(NSFont(name: "Menlo", size: 12), "Menlo must be available")
        XCTAssertTrue(PDFSource.isFixedPitch(menlo))
        let system = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        XCTAssertTrue(PDFSource.isFixedPitch(system))
        let helvetica = try XCTUnwrap(NSFont(name: "Helvetica", size: 12), "Helvetica must be available")
        XCTAssertFalse(PDFSource.isFixedPitch(helvetica))
        XCTAssertFalse(PDFSource.isFixedPitch("Menlo"), "a plain string is not a font")
    }
    #endif
}
