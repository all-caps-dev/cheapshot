import XCTest
@testable import CheapshotPortable

/// CHE-158: pins the two code-shape validators behind SECRET's veto, so a later change
/// cannot quietly widen or narrow what reads as code without a test going red.
final class ValidatorsCallShapeTests: XCTestCase {
    // Call syntax that reads as code: empty args, quoted args, a dotted name, an underscore
    // or a camelCase hump.
    func testLooksLikeCallAcceptsCodeCalls() {
        for s in ["getToken()", "os.getenv(\"X\")", "getSecret(name)", "my_fn(x)", "a.b(x)", "fetch('k')"] {
            XCTAssertTrue(Validators.looksLikeCall(s), s)
        }
    }

    // Parens alone are not enough: a plain name with unquoted arguments ("hunter(prod)",
    // "f(x, 9f()") stays a password, and so does "(x)", which has no name before the paren.
    func testLooksLikeCallRejectsNonCalls() {
        for s in ["Hunter2(prod)", "hunter(prod)", "noparens", "(x)", "f(x, 9f()"] {
            XCTAssertFalse(Validators.looksLikeCall(s), s)
        }
    }

    // A dotted value that starts with a code root reads as a code path. This pins the helper
    // alone: ".env" and "Response.data" pass here (the empty first segment is dropped, the root
    // check lowercases), but secretValue only asks after a lowercase-first regex they fail.
    func testLooksLikeCodePathAcceptsCodeRoots() {
        for s in ["process.env.DB_PASS", "Response.data", "req", ".env"] {
            XCTAssertTrue(Validators.looksLikeCodePath(s), s)
        }
    }

    // A dotted passphrase, and the empty string, are not code paths.
    func testLooksLikeCodePathRejectsNonPaths() {
        XCTAssertFalse(Validators.looksLikeCodePath("data.center.rocks"))
        XCTAssertFalse(Validators.looksLikeCodePath(""))
    }
}
