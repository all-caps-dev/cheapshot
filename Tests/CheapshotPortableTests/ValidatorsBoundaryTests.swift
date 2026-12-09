import XCTest
@testable import CheapshotPortable

/// Boundary values for the four validators in Sources/CheapshotPortable/Redaction/Validators.swift
/// (redaction-core test-map follow-up 5). Each case pins the answer Validators gives today so a
/// later change to a length window or a shape rule shows up as a red test. No redaction logic
/// changes here, and no IPv6 cases (PR #258 and fix/che-724 move those validators).
/// Fake secrets are committed as parts joined with `GoldenTests.joinMarker` and assembled at
/// runtime, the same way the other test files do it.
final class ValidatorsBoundaryTests: XCTestCase {
    private static let m = GoldenTests.joinMarker

    /// The 13 to 19 digit window is the whole of the length gate: both edges and one past each. All zeros sums to 0, and 0 % 10 == 0, so the checksum is happy.
    func testLuhnLengthWindow() {
        // 12 digits, one under the low edge.
        XCTAssertFalse(Validators.luhn("000000000000"))
        // 13 digits, the low edge of the window.
        XCTAssertTrue(Validators.luhn("0000000000000"))
        // 19 digits, the high edge of the window.
        XCTAssertTrue(Validators.luhn("0000000000000000000"))
        // 20 digits, one past the high edge: the window vetoes before any summing.
        XCTAssertFalse(Validators.luhn("00000000000000000000"))
    }

    /// The compact step drops whitespace only, so a dashed IBAN is not letters and digits and is
    /// refused, while the space-separated print of the same number passes.
    func testIbanDashesVersusSpaces() {
        // "-" is neither letter nor digit, so the allSatisfy guard returns false.
        XCTAssertFalse(Validators.iban("GB82-WEST-1234-5698-7654-32"))
        // Same 22 characters with the spaces removed: the mod-97 check reaches 1.
        XCTAssertTrue(Validators.iban("GB82 WEST 1234 5698 7654 32"))
    }

    /// An empty string has no token to decode, and a blob that decodes to a leading colon is a
    /// password with no user, which the `colon != startIndex` guard refuses.
    func testBasicAuthEmptyStringAndEmptyUser() {
        XCTAssertFalse(Validators.basicAuth(""))
        // Assembled: "OnBhc3N3b3Jk", base64 of ":password" (empty user, then the colon).
        XCTAssertFalse(Validators.basicAuth("Basic " + GoldenTests.assemble("On" + Self.m + "Bhc3N3b3Jk")))
    }

    /// Both are under 32 characters, so the short gate applies. Entropy is 0 for each (one distinct
    /// character, or none), well under the 4.4 bar, and `looksLikeShortSecret` needs 2 characters.
    func testLooksLikeSecretVeryShortInput() {
        XCTAssertFalse(Validators.looksLikeSecret(""))
        XCTAssertFalse(Validators.looksLikeSecret("a"))
    }
}
