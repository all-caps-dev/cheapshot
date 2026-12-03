// Swift. CHE-254: the decoded views of HTML, XML and RTF source, and the redaction pass that uses
// them. Portable, so it runs on Windows too (scripts/check-redaction-tests.sh).
//
// The fake secrets are built from parts so no scanner reads them as real; none is a credential.
import XCTest
@testable import CheapshotPortable

final class MarkupDecodeTests: XCTestCase {
    static let key = "AKIA" + "IOSF" + "ODNN7EXAMPLE"
    static let body = "ODNN7EXAMPLE"

    // MARK: - references

    func testNumericReferences() {
        XCTAssertEqual(MarkupDecode.decodeReferences("&#65;&#x42;&#X43;&#0068;&#x0045"), "ABCDE")
        // Greedy over the digits, as a browser: &#x41BC is one reference, not A then BC.
        XCTAssertEqual(MarkupDecode.decodeReferences("&#x41BC;"), "\u{41BC}")
        // Out of range, NUL and surrogates render as U+FFFD; no digits is not a reference.
        XCTAssertEqual(MarkupDecode.decodeReferences("&#0;&#xD800;&#x110000;&#99999999999;"), "\u{FFFD}\u{FFFD}\u{FFFD}\u{FFFD}")
        XCTAssertEqual(MarkupDecode.decodeReferences("&#; &#x; & &&"), "&#; &#x; & &&")
    }

    func testNamedReferences() {
        XCTAssertEqual(MarkupDecode.decodeReferences("a&lowbar;b&equals;c&colon;&sol;&period;&commat;&Tab;"), "a_b=c:/.@\t")
        // Only the legacy names decode with no `;`; the rest need it.
        XCTAssertEqual(MarkupDecode.decodeReferences("&amp &lt &lowbar x &unknown;"), "& < &lowbar x &unknown;")
        // Case-sensitive, as in HTML.
        XCTAssertEqual(MarkupDecode.decodeReferences("&AMP;&Amp;"), "&&Amp;")
    }

    func testDoubleEscapesDecodeToTheEnd() {
        XCTAssertEqual(MarkupDecode.decodedSource("&amp;#65;&amp;amp;#66;"), "AB")
    }

    // MARK: - HTML and XML views

    func testDecodedSourceKeepsTagsAndDropsCDATAMarkers() {
        XCTAssertEqual(MarkupDecode.decodedSource("<a href=\"&#x41;\"><![CDATA[x]]><![CDATA[y]]></a>"), "<a href=\"A\">xy</a>")
    }

    func testRenderedTextDropsTagsAndComments() {
        XCTAssertEqual(MarkupDecode.renderedText("<p>AK<b></b>IA<!-- c --> &lt;3 a < b</p>"), "AKIA <3 a < b")
        // An unclosed comment runs to the end, as in a browser.
        XCTAssertEqual(MarkupDecode.renderedText("keep<!-- gone"), "keep")
        // An escaped tag is text, not a tag: tags go before references decode.
        XCTAssertEqual(MarkupDecode.renderedText("&lt;b&gt;x"), "<b>x")
    }

    // MARK: - RTF view

    func testRTFEscapes() {
        let rtf = "{\\rtf1\\ansi\\ansicpg1252 \\'41\\u66?\\u-4064?C\\\\\\{\\}\\~\\_D\\-E\\par F\\tab G}"
        // \u-4064 is the signed form of U+F020; its `?` fallback is skipped.
        XCTAssertEqual(MarkupDecode.rtfText(rtf), "AB\u{F020}C\\{}\u{00A0}-DE\nF\tG")
    }

    func testRTFUnicodeSkipCountAndSurrogates() {
        // \uc2: two fallback characters after each \uN, an \'hh counting as one.
        XCTAssertEqual(MarkupDecode.rtfText("{\\uc2\\u65\\'3f\\'3fB}"), "AB")
        // \uc0: nothing to skip.
        XCTAssertEqual(MarkupDecode.rtfText("{\\uc0\\u65 B}"), "AB")
        // A surrogate pair in two \uN joins to one character.
        XCTAssertEqual(MarkupDecode.rtfText("{\\u-10179?\\u-8704?}"), "\u{1F600}")
        // The skip count is per group.
        XCTAssertEqual(MarkupDecode.rtfText("{{\\uc0 x}\\u65?B}"), "xAB")
    }

    func testRTFWindows1252AndRawNewlines() {
        XCTAssertEqual(MarkupDecode.rtfText("{\\'80\\'93\\'e9\\'81}"), "\u{20AC}\u{201C}\u{00E9}\u{0081}")
        XCTAssertEqual(MarkupDecode.rtfText("{AK\r\nIA\\\nB}"), "AKIA\nB")
    }

    func testRTFBinarySkipsItsBytes() {
        XCTAssertEqual(MarkupDecode.rtfText("{\\bin3 xyzA}"), "A")
    }

    // MARK: - redactMarkup

    /// A replacement token never matches again, so a view built from redacted text finds only
    /// what the source pass could not see. Every builtin rule's token, alone and inside markup.
    func testTokensAreStableUnderASecondPass() {
        let r = Redactor()
        for rule in Rule.builtin {
            let t = "[\(rule.name)]"
            XCTAssertEqual(r.redact(t).text, t, rule.name)
            XCTAssertEqual(r.redactMarkup("<p>\(t)</p>", format: .markup).text, "<p>\(t)</p>", rule.name)
            XCTAssertEqual(r.redactMarkup("{\\rtf1 \(t)\\par}", format: .rtf).text, "{\\rtf1 \(t)\\par}", rule.name)
        }
    }

    func testEscapedKeyKeepsItsMarkup() {
        let r = Redactor().redactMarkup("<p class=\"k\">&#65;KIA\("IOSF")\(Self.body)</p>", format: .markup)
        XCTAssertEqual(r.text, "<p class=\"k\">[AWS_KEY]</p>")
        XCTAssertEqual(r.report.counts, ["AWS_KEY": 1])
    }

    func testTagSplitKeyComesOutAsText() {
        let r = Redactor().redactMarkup("<p>AKIA<i></i>IOSF\(Self.body)</p>", format: .markup)
        XCTAssertEqual(r.text, "[AWS_KEY]")
        XCTAssertEqual(r.report.counts, ["AWS_KEY": 1])
    }

    func testRTFKeyComesOutAsText() {
        let r = Redactor().redactMarkup("{\\rtf1 \\'41KIAIOSF\(Self.body)\\par}", format: .rtf)
        XCTAssertEqual(r.text, "[AWS_KEY]\n")
        XCTAssertEqual(r.report.counts, ["AWS_KEY": 1])
    }

    func testNothingHiddenIsTheSourcePassExactly() {
        let r = Redactor()
        for (src, f) in [("<p>Tom &amp; Jerry &#x2014; \(Self.key)</p>", MarkupDecode.Format.markup),
                         ("{\\rtf1\\ansi {\\fonttbl {\\f0 Helvetica;}} \(Self.key)\\par}", .rtf),
                         ("no markup at all, \(Self.key)", .markup)] {
            let plain = r.redact(src), marked = r.redactMarkup(src, format: f)
            XCTAssertEqual(marked.text, plain.text, src)
            XCTAssertEqual(marked.report, plain.report, src)
        }
    }

    /// Never less: whatever the source pass masks stays masked, for markup built every way the
    /// views decode. Each case is a literal secret beside markup and escapes; the plain pass's
    /// output has no secret, and neither may the markup pass's.
    func testNeverMasksLessThanTheSourcePass() {
        let r = Redactor()
        let mail = "jane.doe" + "@example.com"
        let wrappers: [(String) -> String] = [
            { "<p>\($0)</p>" }, { "<a title=\"\($0)\">x</a>" }, { "<![CDATA[\($0)]]>" },
            { "<!-- \($0) -->" }, { "&lt;\($0)&gt;" }, { "{\\rtf1 {\\b \($0)}\\par}" },
            { "{\\rtf1 \\'41 \($0) \\u66?}" }, { "\($0)<br>\($0)" },
        ]
        for secret in [Self.key, mail] {
            for w in wrappers {
                let src = w(secret)
                XCTAssertFalse(r.redact(src).text.contains(secret), "plain pass leaks: \(src)")
                for f in [MarkupDecode.Format.markup, .rtf] {
                    let out = r.redactMarkup(src, format: f)
                    XCTAssertFalse(out.text.contains(secret), "\(f) leaks: \(src) -> \(out.text)")
                    XCTAssertGreaterThanOrEqual(out.report.total, r.redact(src).report.total, src)
                }
            }
        }
    }
}
