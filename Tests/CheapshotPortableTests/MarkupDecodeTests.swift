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
        // An unclosed comment: a browser hides the rest, the view keeps it (Neon N1-3).
        XCTAssertEqual(MarkupDecode.renderedText("keep<!-- shown"), "keep shown")
        // An escaped tag is text, not a tag: tags go before references decode.
        XCTAssertEqual(MarkupDecode.renderedText("&lt;b&gt;x"), "<b>x")
    }

    func testSeparatedRenderingBreaksAtBlockTagsOnly() {
        // Block tags and XML elements are line breaks; inline tags and comments still join.
        XCTAssertEqual(MarkupDecode.renderedText("<td>ID</td><td>AK<b></b>IA<!-- c -->X</td>", separated: true), "\nID\n\nAKIAX\n")
        XCTAssertEqual(MarkupDecode.renderedText("<k>ID</k><V>x<SPAN>y</SPAN></V>", separated: true), "\nID\n\nxy\n")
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

    func testRTFControlWordOrSymbolIsOneFallbackCharacter() {
        // A reader takes the control word (or symbol) after \uN as its fallback, not the next letter.
        XCTAssertEqual(MarkupDecode.rtfText("{\\u65\\b0 KIA}"), "AKIA")
        XCTAssertEqual(MarkupDecode.rtfText("{\\u65\\-KIA}"), "AKIA")
        XCTAssertEqual(MarkupDecode.rtfText("{\\uc2\\u65\\b\\'3fKIA}"), "AKIA")
    }

    func testRTFSeparatedSetsOffDestinationsOnly() {
        let rtf = "{\\rtf1{\\fonttbl{\\f0 Arial;}}AK{\\b IA}{\\*\\gen x}Y}"
        XCTAssertEqual(MarkupDecode.rtfText(rtf, separated: true), "\n\nArial;\n\nAKIA\nx\nY")
        XCTAssertEqual(MarkupDecode.rtfText(rtf), "Arial;AKIAxY")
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
        XCTAssertEqual(r.text, "\n[AWS_KEY]\n")
        XCTAssertEqual(r.report.counts, ["AWS_KEY": 1])
    }

    /// A removed tag must not glue a split key onto the cell before it: `IDAKIA...` has no word
    /// boundary for AWS_KEY. The separated view keeps the cells apart.
    func testTagSplitKeyGluedToTheCellBeforeIsStillFound() {
        let r = Redactor().redactMarkup("<tr><td>ID</td><td>AKIA<b></b>IOSF\(Self.body)</td></tr>", format: .markup)
        XCTAssertFalse(r.text.contains(Self.body), r.text)
        XCTAssertEqual(r.report.counts, ["AWS_KEY": 1])
    }

    func testRTFKeyGluedToTheFontTableIsStillFound() {
        let r = Redactor().redactMarkup("{\\rtf1{\\fonttbl{\\f0 Arial}}AKIA{\\b}IOSF\(Self.body)\\par}", format: .rtf)
        XCTAssertFalse(r.text.contains(Self.body), r.text)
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
            { "{\\rtf1 x{\\footnote n{\\b o} \($0) {\\i y}}z\\par}" },
            { "{\\rtf1 a{\\*\\atrfstart 1}\($0){\\*\\atrfend 1}{\\*\\annotation {\\b n} \($0)}\\par}" },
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

    // MARK: - Neon review of #140 (N1-1 to N1-8): each input leaked before its fix

    func assertNoKey(_ src: String, _ f: MarkupDecode.Format, keys: Int, leak: String = MarkupDecodeTests.body,
                     file: StaticString = #filePath, line: UInt = #line) {
        let r = Redactor().redactMarkup(src, format: f)
        XCTAssertFalse(r.text.contains(leak), "leaks: \(src) -> \(r.text)", file: file, line: line)
        XCTAssertEqual(r.report.counts["AWS_KEY"], keys, "\(src) -> \(r.text)", file: file, line: line)
    }

    /// N1-1: the joined view must still see a block tag after the separated view has won.
    func testSecondSplitKeyAfterTheSeparatedViewWins() {
        assertNoKey("<p>AKIA<b></b>IOSF\(Self.body)</p><p>AKIA<div></div>IOSF\(Self.body)</p>", .markup, keys: 2)
    }

    /// Claude bot review of #140, item 1: a glued token that only the separated view finds must
    /// not stop the joined view from rejoining a key split by a block tag elsewhere in the file.
    func testGluedTokenAndBlockSplitKeyInOneFile() {
        let tail = String(repeating: "aB3dE6", count: 6)
        let src = "<table><tr><td>user</td><td>gh" + "p<i></i>_\(tail)</td></tr></table><p>AKIA<div></div>IOSF\(Self.body)</p>"
        let r = Redactor().redactMarkup(src, format: .markup)
        XCTAssertFalse(r.text.contains(tail), r.text)
        XCTAssertEqual(r.report.counts["GITHUB_PAT"], 1, r.text)
        assertNoKey(src, .markup, keys: 1)
    }

    /// Claude second review on #140: the quote-aware tag end (N1-4) read a quoted attribute value
    /// as markup, so a key split by a tag inside one (tooltip and popover HTML) went out whole.
    /// Headless review of e39d5e8: the same markup written as references (`&lt;wbr&gt;`), as such
    /// values are usually serialised, was not rendered.
    func testTagSplitKeyInsideAQuotedAttributeValue() {
        assertNoKey("<button data-content=\"<b>Key:</b> AKIA<wbr>IOSF\(Self.body)\">Show</button>", .markup, keys: 1)
        assertNoKey("<div title='AKIA<b></b>IOSF\(Self.body)'>z</div>", .markup, keys: 1)
        assertNoKey("<button data-content=\"&lt;b&gt;Key:&lt;/b&gt; AKIA&lt;wbr&gt;IOSF\(Self.body)\">Show</button>", .markup, keys: 1)
        assertNoKey("<div title=\"AKIA&lt;b&gt;&lt;/b&gt;IOSF\(Self.body)\">z</div>", .markup, keys: 1)
        // A value with no markup in it adds nothing, and an inline-tag split beside it still joins.
        assertNoKey("<p>AKIA<span class=\"x\"></span>IOSF\(Self.body)</p>", .markup, keys: 1)
    }

    /// Headless review of 2ab5d8a: the joined view drops every break mark, so rendered attribute
    /// values must not be glued onto the end of the body or onto each other there.
    func testAttributeValueTextIsNotGluedOntoTheBody() {
        assertNoKey("<a data-content=\"<b>Key</b>\">x:</a> <p>AKIA<div></div>IOSF\(Self.body)</p>", .markup, keys: 1)
        assertNoKey("<p>user</p><div title='AKIA<div></div>IOSF\(Self.body)'>z</div>", .markup, keys: 1)
        assertNoKey("<i title='<b>a</b>'></i><i title='AKIA<div></div>IOSF\(Self.body)'></i>", .markup, keys: 1)
    }

    /// Headless review of 3e85f9b: destination text stays where it is in the separated view, set
    /// off by breaks, so a split key in a footnote is not glued onto the destination before it,
    /// and an escaped key right after a footnote is not glued onto the body word before it. (A key
    /// split by Word's `_GoBack` bookmark: CHE-288, `testRTFKeySplitByABookmark`.)
    func testRTFDestinationTextKeepsItsBreaks() {
        assertNoKey("{\\rtf1\\ansi{\\*\\generator Riched20 10.0.19041}\\pard Note {\\footnote AK{\\b IA}IOSF\(Self.body)}\\par}", .rtf, keys: 1)
        assertNoKey("{\\rtf1\\ansi see{\\footnote n}\\'41KIAIOSF\(Self.body)\\par}", .rtf, keys: 1)
        // An escaped key inside a destination is still in the view.
        assertNoKey("{\\rtf1\\ansi body{\\*\\comment \\'41KIAIOSF\(Self.body)}more\\par}", .rtf, keys: 1)
    }

    /// N1-1: a decoded `&lt;!--` is text, not a comment that hides the rest of the file.
    func testDecodedCommentOpenerHidesNothing() {
        assertNoKey("<p>&#65;KIAIOSF\(Self.body)</p><p>&lt;!--</p><p>AKIA<b></b>IOSF\(Self.body)</p>", .markup, keys: 2)
    }

    /// N1-1: a decoded `\\` must not turn the next letters into a control word.
    func testRTFDecodedBackslashHidesNoKey() {
        assertNoKey("{\\rtf1\\ansi \\'41KIAIOSF\(Self.body)\\par \\\\AKIA{\\*\\x}IOSF\(Self.body)}", .rtf, keys: 2)
    }

    /// N1-2: a tag or comment ends a reference with no `;`, as in a browser.
    func testTagEndsAReferenceWithoutSemicolon() {
        assertNoKey("<p>AKIAIOSFODNN&#x37<b></b>EXAMPLE</p>", .markup, keys: 1, leak: "ODNN")
        assertNoKey("<p>AKIAIOSFODNN&#x37<!-- c -->EXAMPLE</p>", .markup, keys: 1, leak: "ODNN")
    }

    /// N1-3: HTML5 comment closers, and `<!--` inside an attribute or CDATA.
    func testCommentClosersAndCommentOpenersThatAreText() {
        for c in ["<!-->", "<!--->", "<!-- x --!>"] {
            assertNoKey("<p>AKIA\(c)IOSF\(Self.body)</p>", .markup, keys: 1)
        }
        assertNoKey("<div data-x=\"<!--\"></div><p>AKIA<b></b>IOSF\(Self.body)</p>", .markup, keys: 1)
        assertNoKey("<cfg><![CDATA[<!--]]><k>AKIA<b/>IOSF\(Self.body)</k></cfg>", .markup, keys: 1)
    }

    /// N1-4: a quoted `>` is part of the attribute value, not the end of the tag.
    func testQuotedGreaterThanInAnAttribute() {
        assertNoKey("<p>AKIA<span title=\">\"></span>IOSF\(Self.body)</p>", .markup, keys: 1)
        assertNoKey("<p>AKIA<span title='>'></span>IOSF\(Self.body)</p>", .markup, keys: 1)
    }

    /// N1-5: a legacy name with no `;` decodes even when letters follow it.
    func testLegacyNameWithoutSemicolonBeforeAKey() {
        XCTAssertEqual(MarkupDecode.decodeReferences("&quotAB &nbspC &ampD"), "\"AB \u{00A0}C &D")
        assertNoKey("<p>&quotAKIAIOSF\(Self.body)</p>", .markup, keys: 1)
        assertNoKey("<p>&nbspAKIAIOSF\(Self.body)</p>", .markup, keys: 1)
    }

    /// N1-6: every digit of a long control-word parameter belongs to the word.
    func testRTFLongParameterIsAllDigits() {
        XCTAssertEqual(MarkupDecode.rtfText("{\\insrsid123456789AB}"), "AB")
        assertNoKey("{\\rtf1\\ansi\\insrsid123456789AKIA{\\b}IOSF\(Self.body)}", .rtf, keys: 1)
    }

    /// N1-7: a group holding one character after \uN is that \uN's fallback; a group holding
    /// more is text, as before.
    func testRTFFallbackGroup() {
        assertNoKey("{\\rtf1\\ansi \\u65{\\f0 ?}KIAIOSF\(Self.body)}", .rtf, keys: 1)
        assertNoKey("{\\rtf1\\ansi \\u65{\\b KIAIOSF}\(Self.body)}", .rtf, keys: 1)
    }

    /// N1-8: a raw newline between `{` and the destination word.
    func testRTFDestinationAfterARawNewline() {
        assertNoKey("{\\rtf1\\ansi{\n\\fonttbl{\\f0 Arial}}AKIA{\\b}IOSF\(Self.body)}", .rtf, keys: 1)
    }

    // MARK: - unclosed openers (CHE-289)

    /// Seconds `body` takes. Each input below reads in a few milliseconds when every closer is
    /// looked for once; main rescanned to the end of the file for every unclosed opener, which
    /// on these inputs is billions of comparisons (tens of seconds in debug). The bound sits far
    /// from both, so a noisy runner cannot flip it.
    private func seconds(_ body: () -> Void) -> Double {
        let start = Date()
        body()
        return Date().timeIntervalSince(start)
    }
    private static let linearBound = 3.0

    /// Every `<!--` with no closer anywhere after it: only the opener goes, and finding that out
    /// takes one scan, not one per opener.
    func testUnclosedCommentsReadInLinearTime() {
        let src = String(repeating: "<!--", count: 20_000) + "AKIA"
        var out = ""
        let t = seconds { out = MarkupDecode.renderedText(src) }
        XCTAssertEqual(out, "AKIA")
        XCTAssertLessThan(t, Self.linearBound, "unclosed comments took \(t) s")
        // One closer recurs while the other sits only at the end: each lookup for the far one
        // must reuse the place it was found, not scan to the end again (Neon review).
        for (unit, last) in [("<!-- -->", "--!>"), ("<!-- --!>", "-->")] {
            let src = String(repeating: unit, count: 20_000) + last
            let t = seconds { out = MarkupDecode.renderedText(src) }
            XCTAssertEqual(out, last)
            XCTAssertLessThan(t, Self.linearBound, "\(unit) repeated took \(t) s")
        }
    }

    /// `<a` with no `>` after it is text, and so is a tag whose only `>` sits inside a closed
    /// quoted value; either way the next `<a` must not scan to the end again.
    func testUnclosedTagsReadInLinearTime() {
        // The last case ends in a quote left open, so the scan from every `<a ` reaches the end
        // inside quotes and must not look for a `>` again each time (Neon review).
        for (unit, end) in [("<a", ""), ("<a x=\">\"", ""), ("<a ", "x=\""), ("<a ", "x='")] {
            let src = String(repeating: unit, count: 20_000) + end
            var out = ""
            let t = seconds { out = MarkupDecode.renderedText(src, separated: true) }
            XCTAssertEqual(out, src)
            XCTAssertLessThan(t, Self.linearBound, "\(unit) repeated took \(t) s")
        }
    }

    /// `\u65{` with no `}`: each `{` is a fallback group only if it closes within 256
    /// characters, so no `{` needs a scan past that.
    func testRTFUnclosedFallbackGroupsReadInLinearTime() {
        let src = "{\\rtf1 " + String(repeating: "\\u65{", count: 20_000)
        var out = ""
        let t = seconds { out = MarkupDecode.rtfText(src) }
        XCTAssertEqual(out, String(repeating: "A", count: 20_000))
        XCTAssertLessThan(t, Self.linearBound, "unclosed RTF groups took \(t) s")
    }

    // MARK: - CHE-288: a key split by a bookmark, or straddling a destination and the body

    /// Word's `_GoBack` bookmark (and any other bookmark) sits inside a key wherever the writer
    /// last edited it. A reader shows no bookmark text, so the key reads whole on screen.
    func testRTFKeySplitByABookmark() {
        assertNoKey("{\\rtf1\\ansi key AKIA{\\*\\bkmkstart _GoBack}{\\*\\bkmkend _GoBack}IOSF\(Self.body)\\par}", .rtf, keys: 1)
        assertNoKey("{\\rtf1\\ansi AKIAIO{\\*\\bkmkstart a1}SF{\\*\\bkmkend a1}\(Self.body)\\par}", .rtf, keys: 1)
        // Glued to a footnote before it, the separated reader view still finds it: the footnote
        // keeps its breaks there (no lowercase in the glued run, so the catch-all TOKEN rule does
        // not mask it first in the joined view).
        assertNoKey("{\\rtf1\\ansi see {\\footnote N}AKIA{\\*\\bkmkstart BM1}{\\*\\bkmkend BM1}IOSF\(Self.body)\\par}", .rtf, keys: 1)
        // Beside a key that only the old views find (an escape), both are masked.
        assertNoKey("{\\rtf1\\ansi \\'41KIAIOSF\(Self.body)\\par AKIA{\\*\\bkmkstart _GoBack}{\\*\\bkmkend _GoBack}IOSF\(Self.body)\\par}", .rtf, keys: 2)
        // Beside a key the joined view finds across a footnote break, both are masked.
        assertNoKey("{\\rtf1\\ansi Note {\\footnote AK{\\b IA}IOSF\(Self.body)}\\par x AKIA{\\*\\bkmkstart _GoBack}{\\*\\bkmkend _GoBack}IOSF\(Self.body)\\par}", .rtf, keys: 2)
    }

    /// A paragraph or line separator elsewhere in the file (as `\u8233?`, `\u8232?` or raw) does
    /// not stop the reader view (Claude review of #198): a decoded paragraph separator stays a mark
    /// in the separated view and is counted as one, so a key it splits still joins (Fable review),
    /// and a line separator is plain text. Word's comment anchors split a key the way a bookmark
    /// does.
    func testRTFReaderViewSurvivesSeparatorsAndCommentAnchors() {
        let key = "AKIA{\\*\\bkmkstart _GoBack}{\\*\\bkmkend _GoBack}IOSF\(Self.body)"
        assertNoKey("{\\rtf1\\ansi para\\u8233?x \(key)\\par}", .rtf, keys: 1)
        assertNoKey("{\\rtf1\\ansi para\\u8232?x \(key)\\par}", .rtf, keys: 1)
        assertNoKey("{\\rtf1\\ansi para\u{2029}x \(key)\\par}", .rtf, keys: 1)
        // A separator inside a key still joins in the joined view (Fable review).
        assertNoKey("{\\rtf1\\ansi x AKIA\\u8233?IOSF\(Self.body)\\par}", .rtf, keys: 1)
        assertNoKey("{\\rtf1\\ansi x AKIA\u{2029}IOSF\(Self.body)\\par}", .rtf, keys: 1)
        assertNoKey("{\\rtf1\\ansi AKIA{\\*\\atrfstart 0}IOSF\(Self.body){\\*\\atrfend 0}\\par}", .rtf, keys: 1)
        assertNoKey("{\\rtf1\\ansi x AKIA{\\*\\atrfstart 0}{\\*\\atrfend 0}IOSF\(Self.body)\\par}", .rtf, keys: 1)
    }

    /// Never less: a key split across bookmark text and the body, which only the joined view
    /// (bookmark text in place) can see, is still masked; and an escaped key inside a bookmark
    /// name is still in a view.
    func testRTFBookmarkTextStaysInAView() {
        assertNoKey("{\\rtf1\\ansi x AKIA{\\*\\bkmkstart IOSF}\(Self.body)\\par}", .rtf, keys: 1)
        assertNoKey("{\\rtf1\\ansi x {\\*\\bkmkstart \\'41KIAIOSF\(Self.body)}y\\par}", .rtf, keys: 1)
        // Two bookmarks: one inside a key the joined view finds, one splitting another key.
        assertNoKey("{\\rtf1\\ansi x AKIA{\\*\\bkmkstart IOSF}\(Self.body)\\par y AKIA{\\*\\bkmkstart _GoBack}IOSF\(Self.body)\\par}", .rtf, keys: 2)
    }

    /// A key that starts in a destination (a field instruction) and ends in the body.
    func testRTFKeyStraddlingADestinationAndTheBody() {
        assertNoKey("{\\rtf1\\ansi {\\field{\\*\\fldinst AKIA}IOSF\(Self.body)}\\par}", .rtf, keys: 1)
        assertNoKey("{\\rtf1\\ansi x {\\*\\fldinst AKIA}IOSF\(Self.body)\\par}", .rtf, keys: 1)
    }

    /// The separated view keeps every destination in place with its breaks; only the reader view
    /// moves bookmark text out of the body.
    func testRTFViewsKeepBookmarkTextInPlace() {
        let rtf = "{\\rtf1 AK{\\*\\bkmkstart g}IA}"
        XCTAssertEqual(MarkupDecode.rtfText(rtf, separated: true), "AK\ng\nIA")
        XCTAssertEqual(MarkupDecode.rtfText(rtf), "AKgIA")
    }

    /// The aligner behind the reader view: boundaries before, after and between masks keep their
    /// place, a boundary inside a masked stretch has none, and text that is not plain `[NAME]`
    /// masks gives no map at all (the reader view is then skipped).
    func testAlignMaskedPlacesBoundaries() {
        func u(_ s: String) -> [Unicode.Scalar] { Array(s.unicodeScalars) }
        let a = u("x AKIA" + "IOSF" + "ODNN7EXAMPLE y AKIA" + "IOSF" + "ODNN7EXAMPLE")
        let b = u("x [AWS_KEY] y [AWS_KEY]")
        guard let map = MarkupDecode.alignMasked(a, b) else { return XCTFail("no map") }
        XCTAssertEqual(map[2], 2)            // the first mask starts here
        XCTAssertNil(map[6])                 // inside the first masked key
        XCTAssertEqual(map[22], 11)          // just after it
        XCTAssertEqual(map[a.count], b.count)
        XCTAssertNil(map[a.count - 1])
        // Two masks back to back, and a mask that is the whole text.
        XCTAssertNotNil(MarkupDecode.alignMasked(u("aa bbb ccc dd"), u("aa [X][Y] dd")))
        XCTAssertEqual(MarkupDecode.alignMasked(u("secret"), u("[T]"))?.first ?? nil, 0)
        // A mask kept over two lines, or text that changed some other way: no map.
        XCTAssertNil(MarkupDecode.alignMasked(u("a\nb\nc"), u("a\n[X]\n[X]x")))
        XCTAssertNil(MarkupDecode.alignMasked(u("abc"), u("abd")))
        XCTAssertNil(MarkupDecode.alignMasked(u("abc"), u("")))
        // A short tail that also occurs inside the masked stretch is matched at the end.
        let pem = u("k -----BEGIN\nMII\n-----END\n")
        let masked = u("k [PRIVATE_KEY]\n")
        XCTAssertEqual(MarkupDecode.alignMasked(pem, masked)?[pem.count - 1] ?? nil, masked.count - 1)
    }

    /// Neon review of int-288 (N1-1): a mask the earlier view already made that the later pass
    /// widens still aligns, and a widened mask must be a real `[NAME]` (pre-push review).
    func testAlignMaskedWidenedMask() {
        func u(_ s: String) -> [Unicode.Scalar] { Array(s.unicodeScalars) }
        let key = "AKIA_GoBack_GoBack" + "IOSF" + "ODNN7EXAMPLE"
        let a = u("Cookie: sid=[SECRET]N7890\n" + key), b = u("Cookie: sid=[SECRET]\n" + key)
        guard let map = MarkupDecode.alignMasked(a, b) else { return XCTFail("no map") }
        XCTAssertEqual(map[12], 12)          // the mask starts where it did
        XCTAssertNil(map[20])                // N7890 is inside the wider mask
        XCTAssertEqual(map[25], 20)          // the line break after it
        XCTAssertEqual(map[a.count], b.count)

        // Text deleted at a literal `[` that starts no mask: no map.
        XCTAssertNil(MarkupDecode.alignMasked(u("abSECRET[ foo"), u("ab[ foo")))
        // Two new masks one short gap apart, ahead of one an earlier view made: still aligns.
        let m3 = MarkupDecode.alignMasked(u("KEY1\nKEY2\n[AWS_KEY]\n"), u("[AWS_KEY]\n[AWS_KEY]\n[AWS_KEY]\n"))
        XCTAssertEqual(m3?[4] ?? nil, 9)
        XCTAssertEqual(m3?[9] ?? nil, 19)
    }

    // MARK: - CHE-488, CHE-489: the two gaps the Claude review of #198 left open

    /// CHE-488: a formatting group inside a footnote (`{\footnote AK{\b IA}IOSF...}x`) splits a
    /// key there. The footnote's text renders as one run, so the key reads whole to a reader.
    func testRTFFormattingGroupInsideAFootnoteJoins() {
        // The repro on main 2536b94f: a body key beside it is masked, the footnote key was not.
        assertNoKey("{\\rtf1\\ansi {\\footnote AK{\\b IA}IOSF\(Self.body)}x AKIAIOSF\(Self.body)\\par}", .rtf, keys: 2)
        assertNoKey("{\\rtf1\\ansi {\\footnote AK{\\b IA}IOSF\(Self.body)}x\\par}", .rtf, keys: 1)
        // Nested formatting, and a formatting group inside a `{\*...}` destination.
        assertNoKey("{\\rtf1\\ansi {\\footnote A{\\b K{\\i IA}}IOSF\(Self.body)}x\\par}", .rtf, keys: 1)
        assertNoKey("{\\rtf1\\ansi y{\\*\\comment AK{\\b IA}IOSF\(Self.body)}x\\par}", .rtf, keys: 1)
    }

    /// CHE-489: a comment that ends inside a key. Word writes the comment itself (`{\*\atnid}`,
    /// `{\*\atnauthor}`, `\chatn`, `{\*\annotation}`) right after `{\*\atrfend N}`; a reader shows
    /// the comment in the margin, so the key reads whole in the body.
    func testRTFCommentThatEndsInsideAKey() {
        assertNoKey("{\\rtf1\\ansi x AKIA{\\*\\atrfstart 0}IOSFODNN{\\*\\atrfend 0}{\\*\\atnid R}{\\*\\atnauthor R}\\chatn{\\*\\annotation \\pard note}7EXAMPLE\\par}", .rtf, keys: 1, leak: "IOSFODNN")
        // As the card measured it, with no outer group.
        assertNoKey("x AKIA{\\*\\atrfstart 0}IOSFODNN{\\*\\atrfend 0}{\\*\\atnid R}{\\*\\atnauthor R}\\chatn{\\*\\annotation \\pard note}7EXAMPLE\\par", .rtf, keys: 1, leak: "IOSFODNN")
        // Raw newlines between the groups, as Word wraps long lines.
        assertNoKey("{\\rtf1\\ansi x AKIA{\\*\\atrfstart 0}IOSFODNN{\\*\\atrfend 0}\r\n{\\*\\atnid R}\r\n{\\*\\atnauthor R}\r\n\\chatn {\\*\\annotation{\\*\\atnref 0}\\pard\\plain NOTE}7EXAMPLE\\par}", .rtf, keys: 1, leak: "IOSFODNN")
        // Word's run group around the comment, with its date and reference inside it.
        assertNoKey("{\\rtf1\\ansi x AKIA{\\*\\atrfstart 1}IOSFODNN{\\*\\atrfend 1}{\\cs16{\\*\\atnid AB}{\\*\\atnauthor ANN}\\chatn{\\*\\annotation{\\*\\atnref 1}{\\*\\atndate 123}\\pard\\plain{\\cs16\\chatn}{ NOTE}}}7EXAMPLE\\par}", .rtf, keys: 1, leak: "7EXAMPLE")
        // A comment with no range, inside a key.
        assertNoKey("{\\rtf1\\ansi x AKIAIOSF{\\*\\atnid R}{\\*\\atnauthor R}\\chatn{\\*\\annotation \\pard NOTE}\(Self.body)\\par}", .rtf, keys: 1)
        // A key split by formatting inside the comment text, after a comment anchor.
        assertNoKey("{\\rtf1\\ansi x y{\\*\\atrfend 1}{\\*\\atnid R}{\\*\\atnauthor R}\\chatn{\\*\\annotation{\\*\\atnref 1}{\\*\\atndate 123}\\pard{\\cs16\\chatn}{AK}{\\b IA}{IOSF\(Self.body)}}z\\par}", .rtf, keys: 1)
        // A lowercase author glues into the old joined view, where TOKEN masks it first: still
        // nothing of the key shows.
        let src = "{\\rtf1\\ansi x AKIA{\\*\\atrfstart 0}IOSFODNN{\\*\\atrfend 0}{\\*\\atnid R}{\\*\\atnauthor Reviewer}\\chatn{\\*\\annotation note}7EXAMPLE\\par}"
        let r = Redactor().redactMarkup(src, format: .rtf)
        XCTAssertFalse(r.text.contains("IOSFODNN") || r.text.contains("7EXAMPLE"), r.text)
    }

    /// Never less than the CHE-288 reader view (Fable review of the CHE-488/489 fix): an anchor
    /// inside comment text or inside a footnote formatting group, a comment group that stands
    /// where a boundary is needed, and a key that runs into comment text were masked by the
    /// anchors-only view, and still are, since it runs first and the later view builds on it.
    func testRTFReaderViewsNeverMaskLessThanTheAnchorView() {
        let k = Self.key, head = "AKIA", mid = "IOSF", tail = "ODNN7EXAMPLE"
        for src in [
            "{\\rtf1\\ansi word{\\*\\atrfend 0}{\\*\\atnid R}{\\*\\atnauthor R}\\chatn{\\*\\annotation \\pard key is \(head){\\*\\bkmkstart _GoBack}{\\*\\bkmkend _GoBack}\(mid)\(tail) ok} more\\par}",
            "{\\rtf1\\ansi x {\\*\\annotation \\pard \(head){\\*\\atrfstart 2}\(mid)ODNN{\\*\\atrfend 2}7EXAMPLE} y\\par}",
            "{\\rtf1\\ansi x {\\*\\atnauthor \(head){\\*\\bkmkstart a}{\\*\\bkmkend a}\(mid)\(tail)} y\\par}",
            "{\\rtf1\\ansi {\\footnote x{\\b \(head){\\*\\bkmkstart a}{\\*\\bkmkend a}\(mid)\(tail)}y}z\\par}",
            "{\\rtf1\\ansi {\\header ID{\\b \(head){\\*\\atrfstart 0}\(mid){\\*\\atrfend 0}\(tail)}}z\\par}",
            "{\\rtf1\\ansi x{\\*\\atnid R}\(head){\\*\\bkmkstart a}{\\*\\bkmkend a}\(mid)\(tail)\\par}",
            "{\\rtf1\\ansi \(head)\(mid){\\*\\bkmkend a}{\\*\\annotation \(tail)}\\par}",
            "{\\rtf1\\ansi {\\*\\bkmkstart a}{\\*\\annotation \(head)}\(mid)\(tail)\\par}",
        ] {
            let out = Redactor().redactMarkup(src, format: .rtf).text
            for leak in [k, mid + "ODNN", tail] { XCTAssertFalse(out.contains(leak), "leaks: \(src) -> \(out)") }
        }
    }

    /// A mask laid back onto the segments goes to the segment it starts in; the segments it
    /// covers after that are emptied, and a later view built from them shows no masked character.
    func testMarkedSegmentsKeepAMaskThatSpansAMark() {
        let m: Unicode.Scalar = "\u{1F}"
        guard var segs = MarkupDecode.MarkedSegments("ab\u{1F}cd\u{1F}ef", mark: m, marks: 2) else { return XCTFail("no segments") }
        let pieces = MarkupDecode.separatedPieces(marks: 2)
        XCTAssertTrue(segs.absorb(pieces, marks: false, masked: "a[X]f"))
        XCTAssertEqual(segs.segments.map { String(String.UnicodeScalarView($0)) }, ["a[X]", "", "f"])
        XCTAssertEqual(segs.swallowed, [0, 1])
        let moved = MarkupDecode.readerPieces(marks: 2, moving: [(0, 1)], joins: [])!
        XCTAssertEqual(segs.text(moved, marks: false), "a[X]f\n")
        XCTAssertFalse(segs.absorb(pieces, marks: true, masked: "zzz"))
        XCTAssertEqual(segs.segments.count, 3)
    }

    /// Pre-push review: a mask from the separated view reaches the reader view without being
    /// aligned again, so the bookmark still moves and the key split by it is masked, as on main.
    func testRTFReaderViewKeepsSeparatedMasksWithoutAligning() {
        let r = Redactor(customRules: [Rule(name: "MY.RULE", pattern: "hunter2secret")])
        let src = "{\\rtf1\\ansi \\'68unter2secret\\par AKIA{\\*\\bkmkstart _GoBack}{\\*\\bkmkend _GoBack}IOSF\(Self.body)\\par}"
        let out = r.redactMarkup(src, format: .rtf)
        XCTAssertFalse(out.text.contains("unter2secret"), out.text)
        XCTAssertFalse(out.text.contains("IOSF"), out.text)
        XCTAssertFalse(out.text.contains(Self.body), out.text)
    }

    /// Neon N1-1: a bookmark whose mark a mask covered stays in place, as on main, so a second
    /// key split by a later bookmark is still masked once that bookmark moves out.
    func testRTFBookmarkWithACoveredMarkStaysInPlace() {
        let src = "{\\rtf1\\ansi AKIA{\\*\\bkmkstart IOSF\(Self.body) AKIA}IOSF{\\*\\bkmkstart _GoBack}{\\*\\bkmkend _GoBack}\(Self.body)\\par}"
        let r = Redactor().redactMarkup(src, format: .rtf)
        XCTAssertEqual(r.report.counts["AWS_KEY"], 2, r.text)
        for fragment in ["AKIA", "IOSF", Self.body] { XCTAssertFalse(r.text.contains(fragment), r.text) }
    }

    /// Bot review of #216: Word writes its headers and footers as `\headerr`, `\headerl`,
    /// `\headerf`, `\footerr`, `\footerl` and `\footerf`, not only the bare words. A key split by
    /// formatting in one of them, glued to body text, is masked like one in `\header`.
    func testRTFWordHeaderAndFooterVariantsJoin() {
        for word in ["headerr", "headerl", "headerf", "footerr", "footerl", "footerf"] {
            assertNoKey("{\\rtf1\\ansi {\\\(word) AK{\\b IA}IOSF\(Self.body)}x\\par}", .rtf, keys: 1)
            assertNoKey("{\\rtf1\\ansi {\\\(word) \\pard AKIA{\\b IOSF}\(Self.body)}\\pard x\\par}", .rtf, keys: 1)
        }
        // Main read these words as plain groups, so a key glued across one, or split by an empty
        // one, was masked; it still is, by the views that read them that way first.
        assertNoKey("{\\rtf1\\ansi AKIAIOSF{\\footerr \(Self.body){\\*\\atnparent 2}{\\fonttbl{\\f0 Arial;}}}\\par}", .rtf, keys: 1)
        assertNoKey("{\\rtf1\\ansi AK{\\footerl }IAIOSF\(Self.body){\\*\\bkmkend a}y \\par}", .rtf, keys: 1)
        // A group the file never closes.
        assertNoKey("{\\rtf1\\ansi AKIA}{\\*\\bkmkstart a}IOSFODNN{\\footerl 7EXAMPLE{\\info x\\par}", .rtf, keys: 1, leak: "IOSFODNN")
    }

    /// Nothing hidden reads exactly as before: footnote and comment text with formatting inside,
    /// and no key, leave the output unchanged.
    func testRTFFootnoteAndCommentWithoutAKeyStayUnchanged() {
        for src in [
            "{\\rtf1\\ansi {\\footnote see {\\b page} 4}x\\par}",
            "{\\rtf1\\ansi x word{\\*\\atrfstart 0}ing{\\*\\atrfend 0}{\\*\\atnid R}{\\*\\atnauthor R}\\chatn{\\*\\annotation \\pard note}s\\par}",
        ] {
            let r = Redactor().redactMarkup(src, format: .rtf)
            XCTAssertEqual(r.text, src)
            XCTAssertTrue(r.report.counts.isEmpty, "\(r.report.counts)")
        }
    }
}
