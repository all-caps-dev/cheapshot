import XCTest
@testable import CheapshotPortable

/// Pins three shape helpers as they behave today (CHE-159): the anchored whole-string match,
/// the CSS-class shape, and the short-secret gate. Tests only: no behaviour change.
final class ValidatorsShapeHelperTests: XCTestCase {
    /// Random-looking values are committed with `GoldenTests.joinMarker` inside them and
    /// assembled at runtime, so no whole secret-shaped string sits in the file.
    private static let m = GoldenTests.joinMarker
    private static func assemble(_ raw: String) -> String { GoldenTests.assemble(raw) }

    func testFullMatchAnchorsAndHonoursCaseSensitivity() {
        XCTAssertTrue(Validators.fullMatch("a+", "aaa"))
        XCTAssertFalse(Validators.fullMatch("a+", "aaab"))    // match ends before the last character
        XCTAssertFalse(Validators.fullMatch("a+", "baaa"))    // no match at the start
        XCTAssertFalse(Validators.fullMatch("a+", ""))
        XCTAssertTrue(Validators.fullMatch("ABC", "abc", caseInsensitive: true))
        XCTAssertFalse(Validators.fullMatch("ABC", "abc"))
    }

    func testLooksLikeHyphenatedWords() {
        XCTAssertTrue(Validators.looksLikeHyphenatedWords("sk-cube-grid-container-wrapper"))
        XCTAssertTrue(Validators.looksLikeHyphenatedWords("abc-def-twelvechars"))         // 11 letters
        XCTAssertTrue(Validators.looksLikeHyphenatedWords("abc-def-abcdefghijkl"))  // exactly 12 letters
        XCTAssertFalse(Validators.looksLikeHyphenatedWords("a-b"))                  // two segments
        XCTAssertFalse(Validators.looksLikeHyphenatedWords("a--b-c"))               // empty segment
        XCTAssertFalse(Validators.looksLikeHyphenatedWords("Abc-def-ghi"))          // upper case
        XCTAssertFalse(Validators.looksLikeHyphenatedWords("abc-def-thirteenchars")) // over 12 letters
        XCTAssertFalse(Validators.looksLikeHyphenatedWords("abc-def-ghi1"))         // a digit
        XCTAssertFalse(Validators.looksLikeHyphenatedWords("abc-def-"))             // empty tail
    }

    func testLooksLikeShortSecretRefusesCodeShapes() {
        let refused = [
            "abcdefgh1",                                  // lowercase run of 8, and class changes 0.12
            "CVE-2024-3094-x",                            // all-digit segment, and entropy 3.19 < 3.28
            "iVBORw0KGgo" + "AAAANSUhEUg",                // PNG header, split for secret scanners
            "a.b1",                                       // dotted
            "ABCDEFGHIJ",                                 // no digit, and no class changes
            "1",                                          // under two characters
            "iPhone15ProMaxSimulator",                    // lowercase run of 8
        ]
        for s in refused {
            XCTAssertFalse(Validators.looksLikeShortSecret(s), s)
        }
    }

    /// Each fixture is refused by exactly one gate of `looksLikeShortSecret` and passes every
    /// other, so dropping or loosening that one gate turns this test red. The fixtures above are
    /// from the card and some fail two gates; these pin the gates one at a time.
    func testLooksLikeShortSecretEachGateAlone() {
        XCTAssertFalse(Validators.looksLikeShortSecret("XkQmBvZpRt"))        // no digit only
        XCTAssertFalse(Validators.looksLikeShortSecret("Xk9-2024-mQ7vB"))    // all-digit segment only
        XCTAssertFalse(Validators.looksLikeShortSecret("Q7abcdefK2mZ9w"))    // lowercase run of 6 only
        XCTAssertFalse(Validators.looksLikeShortSecret("ABCDEFGH12345678"))  // class changes 0.07 only
        XCTAssertFalse(Validators.looksLikeShortSecret("a1a1a1a1a1"))        // entropy 1.0 < 2.79 only
        // The lowercase-run edge: a run of 5 passes every gate.
        XCTAssertTrue(Validators.looksLikeShortSecret(Self.assemble("Q7abcde" + Self.m + "K2mZ9wX")))
    }

    func testLooksLikeShortSecretAcceptsRandomBodies() {
        let accepted = [
            Self.assemble("Xk9mQ2v" + Self.m + "B7nZpR4tY1sL3"),
            Self.assemble("aB3dE5fG7hJ9" + Self.m + "kL2mN4pQ6"),
        ]
        for s in accepted {
            XCTAssertTrue(Validators.looksLikeShortSecret(s), s)
        }
    }
}
