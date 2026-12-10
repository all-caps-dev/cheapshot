import XCTest
@testable import CheapshotPortable

/// CHE-775: direct pins for `Validators.misreadGitHubBody` (redaction-core test-map
/// follow-up 4), the veto behind the misread-GitHub look-alike rule. It drops the three
/// prefix letters, then spaces and "_", and demands a digit, an upper-case and a
/// lower-case ASCII letter, with upper-case at least a quarter of the letters.
/// The fixtures are synthetic shapes, not real tokens; each is split at the join marker.
final class ValidatorsMisreadBodyTests: XCTestCase {
    /// Swift: the fixture join marker, U+27E6 U+27E7, same as GoldenTests.joinMarker.
    static let joinMarker = "\u{27E6}\u{27E7}"

    /// Swift: rebuild a fixture by deleting every join marker.
    static func assemble(_ raw: String) -> String {
        raw.replacingOccurrences(of: joinMarker, with: "")
    }

    // Accepts: a digit plus both cases, with upper-case at least a quarter of the letters.
    // "AB1cdefg": upper 2, lower 5, so 2*4 >= 7 clears the ratio guard.
    func testAcceptsBalancedBody() {
        XCTAssertTrue(Validators.misreadGitHubBody(Self.assemble("ghp_AB" + Self.joinMarker + "1cdefg")),
                      "ghp_AB1cdefg: digit, both cases, ratio 2 of 7 clears upper*4 >= upper+lower")
    }

    // A qhp look-alike prefix with space and "_" separators: the drop loop strips them all,
    // leaving "Ab1C" (upper 2 of 3 letters).
    func testAcceptsStrippedSeparators() {
        XCTAssertTrue(Validators.misreadGitHubBody(Self.assemble("qhp_ __Ab" + Self.joinMarker + "1C")),
                      "qhp_ __Ab1C: spaces and underscores stripped, digit and both cases remain")
    }

    // Rejects, one assertion per case, each naming the guard it hits in
    // `digit && upper > 0 && lower > 0 && upper * 4 >= upper + lower` (left to right).

    // "Ab1cdefg": digit and both cases are present, but upper is 1 of 7 letters, 4 >= 7 fails.
    func testRejectsTooFewUpperCaseLetters() {
        XCTAssertFalse(Validators.misreadGitHubBody(Self.assemble("ghp_Ab" + Self.joinMarker + "1cdefg")),
                       "hits the ratio guard upper * 4 >= upper + lower: 1 upper of 7 letters is under a quarter")
    }

    // "ConfigurationManagerFactory": letters only, so `digit` fails. It also fails the ratio
    // guard (3 upper of 27 letters), so it is the prose case the rule exists for, not an
    // isolated pin of the digit guard; the next test is that pin.
    func testRejectsNoDigit() {
        XCTAssertFalse(Validators.misreadGitHubBody(Self.assemble("chr ConfigurationManager" + Self.joinMarker + "Factory")),
                       "a letters-only prose body has no ASCII digit")
    }

    // "ABcdefg": both cases and the ratio clear (2 upper of 7 letters, 8 >= 7), so only the
    // missing digit can be what rejects it.
    func testRejectsNoDigitWhenEveryOtherGuardPasses() {
        XCTAssertFalse(Validators.misreadGitHubBody(Self.assemble("ghp_AB" + Self.joinMarker + "cdefg")),
                       "hits the digit guard alone: case and ratio guards pass")
    }

    // "ABCD1234": digit and upper present, so `lower > 0` is the guard that fails.
    func testRejectsNoLowerCase() {
        XCTAssertFalse(Validators.misreadGitHubBody(Self.assemble("ghp_ABCD" + Self.joinMarker + "1234")),
                       "hits the lower > 0 guard: the body has no lower-case ASCII letter")
    }

    // "abcd1234": digit present but `upper > 0` fails before the lower and ratio guards.
    func testRejectsNoUpperCase() {
        XCTAssertFalse(Validators.misreadGitHubBody(Self.assemble("ghp_abcd" + Self.joinMarker + "1234")),
                       "hits the upper > 0 guard: the body has no upper-case ASCII letter")
    }

    // "ghp": dropFirst(3) leaves an empty body, so the first guard `digit` fails (upper and
    // lower are 0 as well).
    func testRejectsEmptyBody() {
        XCTAssertFalse(Validators.misreadGitHubBody("ghp"),
                       "hits the digit guard first on an empty body: prefix alone carries no evidence")
    }
}
