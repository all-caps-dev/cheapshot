import XCTest
@testable import CheapshotPortable

/// CHE-809: OAuth authorization codes (`code=`) in URLs are masked as `SECRET`, while benign
/// `code=` query parameters (HTTP status codes, promo codes, placeholders) stay readable.
final class OAuthCodeTests: XCTestCase {
    private static let m = GoldenTests.joinMarker
    private static func assemble(_ raw: String) -> String { GoldenTests.assemble(raw) }

    func testLocalhostAndLoopbackCallbackCodesAreMasked() {
        let hexCode = Self.assemble("a1b2c3d4" + Self.m + "e5f67890abcd")
        let googleCode = Self.assemble("4/0AfJohXn" + Self.m + "8s9d8f7g6h5j4k3l")
        let cases: [(String, String)] = [
            ("http://localhost:8080/callback?code=\(hexCode)&state=s12345",
             "http://localhost:8080/callback?code=[SECRET]&state=s12345"),
            ("http://127.0.0.1:54321/callback?state=s12345&code=\(googleCode)",
             "http://[IPV4]:54321/callback?state=s12345&code=[SECRET]"),
            ("http://[::1]:3000/callback?code=\(hexCode)",
             "http://[::1]:3000/callback?code=[SECRET]"),
            // RFC 8252 native-app loopback redirect with root path `/`.
            ("http://localhost:53682/?code=\(hexCode)",
             "http://localhost:53682/?code=[SECRET]"),
            // Browser address bar hides `http://`.
            ("localhost:8080/callback?code=\(hexCode)&state=s12345",
             "localhost:8080/callback?code=[SECRET]&state=s12345"),
            ("app.localhost:3000/cb?code=\(hexCode)",
             "app.localhost:3000/cb?code=[SECRET]"),
        ]
        for (input, want) in cases {
            let r = Redactor().redact(input)
            XCTAssertEqual(r.text, want, input)
            XCTAssertEqual(r.report.counts["SECRET"], 1, input)
        }
    }

    func testOAuthPathsSiblingParamsAndEncodingsAreMasked() {
        let hexCode = Self.assemble("9f8e7d6c" + Self.m + "5b4a39281706")
        let encGoogle = Self.assemble("4%2F0AfJohXn" + Self.m + "8s9d8f7g6h5j")
        let msCode = Self.assemble("M.C501_BAY" + Self.m + ".2.U.a1b2c3d4")
        let cases: [(String, String)] = [
            ("https://app.example.com/oauth/callback?code=\(encGoogle)",
             "https://app.example.com/oauth/callback?code=[SECRET]"),
            ("https://app.example.com/oauth2/redirect?code=\(msCode)&state=s12345",
             "https://app.example.com/oauth2/redirect?code=[SECRET]&state=s12345"),
            ("myapp://callback?code=\(hexCode)",
             "myapp://callback?code=[SECRET]"),
            ("GET /callback?code=\(hexCode)&state=xyz HTTP/1.1",
             "GET /callback?code=[SECRET]&state=xyz HTTP/1.1"),
            ("https://app.example.com/auth#code=\(hexCode)&state=xyz",
             "https://app.example.com/auth#code=[SECRET]&state=xyz"),
            // Review of CHE-809: a single-page-app fragment route and a custom-scheme host that
            // holds an OAuth word.
            ("https://app.example.com/#/oauth/callback?code=\(hexCode)",
             "https://app.example.com/#/oauth/callback?code=[SECRET]"),
            ("myapp://oauth-callback?code=\(hexCode)",
             "myapp://oauth-callback?code=[SECRET]"),
            // Non-OAuth path with an OAuth sibling parameter.
            ("https://example.com/done?code=\(hexCode)&state=xyz",
             "https://example.com/done?code=[SECRET]&state=xyz"),
            ("https://example.com/done?scope=openid&code=\(hexCode)",
             "https://example.com/done?scope=openid&code=[SECRET]"),
            // HTML-escaped ampersand in DevTools Elements view.
            ("http://localhost:8080/callback?state=xyz&amp;code=\(hexCode)",
             "http://localhost:8080/callback?state=xyz&amp;code=[SECRET]"),
            // Case-insensitive parameter name.
            ("http://localhost:8080/callback?CODE=\(hexCode)",
             "http://localhost:8080/callback?CODE=[SECRET]"),
            // Explicit auth/oauth code keywords outside URLs.
            ("authorization_code=\(hexCode)",
             "authorization_code=[SECRET]"),
            ("auth_code: \(hexCode)",
             "auth_code: [SECRET]"),
            ("oauth_code=\(hexCode)",
             "oauth_code=[SECRET]"),
        ]
        for (input, want) in cases {
            XCTAssertEqual(Redactor().redact(input).text, want, input)
        }
        // Two `code=` parameters on one callback URL are both masked.
        let both = Redactor().redact("http://localhost:8080/callback?code=\(hexCode)&code=\(msCode)")
        XCTAssertEqual(both.text, "http://localhost:8080/callback?code=[SECRET]&code=[SECRET]")
        XCTAssertEqual(both.report.counts["SECRET"], 2)
    }

    func testBenignCodesPlaceholdersAndSpecificRulesStayIntact() {
        let hexCode = Self.assemble("a1b2c3d4" + Self.m + "e5f67890abcd")
        let untouched = [
            "https://example.com/error?code=404",
            "https://example.com/error?code=500&msg=fail",
            "https://shop.example.com/cart?code=SUMMER2026",
            "https://shop.example.com/checkout?code=SAVE20",
            "https://example.com/callback?error_code=\(hexCode)",
            "https://example.com/callback?code=404",
            "https://example.com/callback?code=ok",
            "https://example.com/callback?code=en-US",
            "https://example.com/callback?code=null",
            "https://example.com/callback?code=example",
            "https://example.com/callback?code=invalid",
            "https://example.com/callback?code=${OAUTH_CODE}",
            "https://example.com/callback?code=********",
            "code = \"\(hexCode)\"",
            "http://localhost:8080/callback?code=\n\(hexCode)",
        ]
        for line in untouched {
            XCTAssertEqual(Redactor().redact(line).text, line, "should stay clear: \(line)")
        }
        // A value already replaced by a specific rule keeps its label and closing `]`.
        let pat = Self.assemble("ghp_ABCDEFGHIJ" + Self.m + "KLMNOPQRSTUVWXYZ0123456789")
        XCTAssertEqual(Redactor().redact("http://localhost:8080/callback?code=\(pat)").text,
                       "http://localhost:8080/callback?code=[GITHUB_PAT]")
        let jwt = Self.assemble("eyJhbGciOi" + Self.m + "JIUzI1NiJ9.eyJzdWIiOi" + Self.m + "IxMjM0NTY3ODkwIn0.SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c")
        XCTAssertEqual(Redactor().redact("http://localhost:8080/callback?code=\(jwt)").text,
                       "http://localhost:8080/callback?code=[JWT]")
    }

    func testWrappersAndFormatCharactersAroundCallbackURL() {
        let hexCode = Self.assemble("a1b2c3d4" + Self.m + "e5f67890abcd")
        XCTAssertEqual(Redactor().redact("\"http://localhost:8080/callback?code=\(hexCode)\"").text,
                       "\"http://localhost:8080/callback?code=[SECRET]\"")
        XCTAssertEqual(Redactor().redact("(http://localhost:8080/callback?code=\(hexCode))").text,
                       "(http://localhost:8080/callback?code=[SECRET])")
        XCTAssertEqual(Redactor().redact("[http://localhost:8080/callback?code=\(hexCode)]").text,
                       "[http://localhost:8080/callback?code=[SECRET]]")
        // CHE-625: format character beside the code value.
        let r = Redactor().redact("http://localhost:8080/callback?code=\(hexCode)\u{200B}X")
        XCTAssertFalse(r.text.contains(hexCode), r.text)
    }

    func testOAuthCodeScannerIsLinearOnLongURL() {
        let hexCode = Self.assemble("a1b2c3d4" + Self.m + "e5f67890abcd")
        let filler = String(repeating: "a=1&", count: 80_000)
        let url = "http://localhost:8080/callback?\(filler)code=\(hexCode)&state=ok"
        let t0 = Date()
        let out = Redactor().redact(url).text
        // Loose bound, as in RedactorTests: the windows-core job runs this suite on slow runners.
        XCTAssertLessThan(Date().timeIntervalSince(t0), 20.0)
        XCTAssertTrue(out.hasSuffix("code=[SECRET]&state=ok"))
        XCTAssertFalse(out.contains(hexCode))
    }
}
