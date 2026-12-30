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

    /// Seconds of CPU time `body` takes, so time spent waiting for a busy machine does not count.
    /// Windows has no fine CPU clock here, so it gets a steady wall clock. A call that never comes
    /// back stops the run after ten minutes, far past what any input below needs.
    private func seconds(_ body: () -> Void) -> Double {
        func now() -> Double {
            #if os(Windows)
            return Double(DispatchTime.now().uptimeNanoseconds) / 1e9
            #else
            var t = timespec()
            clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &t)
            return Double(t.tv_sec) + Double(t.tv_nsec) / 1e9
            #endif
        }
        let hung = DispatchWorkItem { fatalError("MarkupDecodeTests: one timed call ran for ten minutes") }
        DispatchQueue.global().asyncAfter(deadline: .now() + 600, execute: hung)
        defer { hung.cancel() }
        let start = now()
        body()
        return now() - start
    }

    /// `run(n)` returns the seconds an input of `n` repeats takes. Ten times the repeats must take
    /// about ten times as long, where a quadratic pass takes about a hundred; the limit of 20 leaves
    /// the room for noise that the CookieChain bound does. A fixed limit in seconds failed on a busy
    /// Mac with nothing slow (3.15 to 3.46 s against 3.0). The large input goes first, so one-time
    /// setup cannot make the small one look slow and hide a quadratic pass. A miss is tried again,
    /// up to five times in 30 seconds, and each size keeps its fastest.
    private func assertLinear(_ what: String, repeats n: Int, limit: Double = 20, _ run: (Int) -> Double) {
        var small = Double.infinity, large = Double.infinity, spent = 0.0
        for _ in 0..<5 where spent < 30 && !(large / max(small, 1e-6) < limit) {
            let l = run(n), s = run(n / 10)
            large = min(large, l)
            small = min(small, s)
            spent += l + s
        }
        XCTAssertLessThan(large / max(small, 1e-6), limit, "\(what): \(n / 10) repeats took \(small) s, \(n) took \(large) s")
    }

    /// Every `<!--` with no closer anywhere after it: only the opener goes, and finding that out
    /// takes one scan, not one per opener.
    func testUnclosedCommentsReadInLinearTime() {
        assertLinear("unclosed comments", repeats: 20_000) { n in
            let src = String(repeating: "<!--", count: n) + "AKIA"
            var out = ""
            let t = seconds { out = MarkupDecode.renderedText(src) }
            XCTAssertEqual(out, "AKIA")
            return t
        }
        // One closer recurs while the other sits only at the end: each lookup for the far one
        // must reuse the place it was found, not scan to the end again (Neon review).
        for (unit, last) in [("<!-- -->", "--!>"), ("<!-- --!>", "-->")] {
            assertLinear(unit, repeats: 20_000) { n in
                let src = String(repeating: unit, count: n) + last
                var out = ""
                let t = seconds { out = MarkupDecode.renderedText(src) }
                XCTAssertEqual(out, last)
                return t
            }
        }
    }

    /// `<a` with no `>` after it is text, and so is a tag whose only `>` sits inside a closed
    /// quoted value; either way the next `<a` must not scan to the end again.
    func testUnclosedTagsReadInLinearTime() {
        // The last case ends in a quote left open, so the scan from every `<a ` reaches the end
        // inside quotes and must not look for a `>` again each time (Neon review).
        for (unit, end) in [("<a", ""), ("<a x=\">\"", ""), ("<a ", "x=\""), ("<a ", "x='")] {
            assertLinear(unit + end, repeats: 20_000) { n in
                let src = String(repeating: unit, count: n) + end
                var out = ""
                let t = seconds { out = MarkupDecode.renderedText(src, separated: true) }
                XCTAssertEqual(out, src)
                return t
            }
        }
    }

    /// `\u65{` with no `}`: each `{` is a fallback group only if it closes within 256
    /// characters, so no `{` needs a scan past that.
    func testRTFUnclosedFallbackGroupsReadInLinearTime() {
        assertLinear("unclosed RTF groups", repeats: 20_000) { n in
            let src = "{\\rtf1 " + String(repeating: "\\u65{", count: n)
            var out = ""
            let t = seconds { out = MarkupDecode.rtfText(src) }
            XCTAssertEqual(out, String(repeating: "A", count: n))
            return t
        }
    }

    /// Groups nested one in the other, each right after a `\uN`: `{\u65{\u65 ... {ab}}}`. Every
    /// one shows more than one character, so none is a fallback and all the text stays. Each
    /// group's answer is worked out once; main read a group twice for every level above it, so
    /// the work doubled per level and a file of 22 levels (about 140 bytes) ran for over 30 s.
    /// These depths read in milliseconds, so ten seconds of CPU time is far from both. A miss ends
    /// the test: the nests after it are deeper and would not come back.
    func testRTFNestedFallbackGroupsReadInLinearTime() {
        for depth in [16, 22, 25, 40] {
            let src = "{\\rtf1 " + String(repeating: "{\\u65", count: depth) + "{ab}" + String(repeating: "}", count: depth) + "}"
            var out = ""
            let t = seconds { out = MarkupDecode.rtfText(src) }
            XCTAssertEqual(out, String(repeating: "A", count: depth) + "ab", "depth \(depth)")
            XCTAssertLessThan(t, 10, "depth \(depth) took \(t) s")
            guard t < 10 else { return }
        }
        // The same shape many times over in one file.
        let nest = String(repeating: "{\\u65", count: 30) + "{ab}" + String(repeating: "}", count: 30)
        assertLinear("nested groups", repeats: 200) { n in
            let many = "{\\rtf1 " + String(repeating: nest, count: n) + "}"
            var out = ""
            let t = seconds { out = MarkupDecode.rtfText(many) }
            XCTAssertEqual(out, String(repeating: String(repeating: "A", count: 30) + "ab", count: n))
            return t
        }
        // With a short group innermost, that group is its `\u65`'s fallback and goes. The group
        // around it then shows one character, so it is the fallback of the `\u65` before it,
        // and so on outward: only the outermost group's own character is left.
        let short = "{\\rtf1 " + String(repeating: "{\\u65", count: 30) + "{?}" + String(repeating: "}", count: 30) + "}"
        XCTAssertEqual(MarkupDecode.rtfText(short), "A")
        // A key behind such a nest is still read.
        assertNoKey("{\\rtf1\\ansi " + String(repeating: "{\\u65", count: 30) + "{ab}" + String(repeating: "}", count: 30)
                    + " AKIA{\\b}IOSF\(Self.body)}", .rtf, keys: 1)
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

    // MARK: - CHE-403: decode leaks found in the review of #140 (CHE-338), each leaked before its fix

    /// Item 1: `&fjlig;` stands for ASCII `fj`, like the other names in the table.
    func testFjligDecodes() {
        XCTAssertEqual(MarkupDecode.decodeReferences("a&fjlig;b"), "afjb")
        let tail = "abcde&fjlig;klmnopqrstuvwxyz0123456789abc"
        let r = Redactor().redactMarkup("<p>token " + "gh" + "p_" + tail + "</p>", format: .markup)
        XCTAssertFalse(r.text.contains("klmnopqrstuvwxyz"), r.text)
        XCTAssertEqual(r.report.counts["GITHUB_PAT"], 1, r.text)
    }

    /// Item 2: a soft hyphen renders as nothing (unless a line breaks there), so it goes from
    /// every view, written as a reference or raw.
    func testSoftHyphenGoes() {
        XCTAssertEqual(MarkupDecode.decodeReferences("a&shy;b&#173;c&#xAD;d\u{AD}e&shyf"), "abcdef")
        XCTAssertEqual(MarkupDecode.renderedText("A\u{AD}B"), "AB")
        assertNoKey("<p>AKIA&shy;IOSF\(Self.body)</p>", .markup, keys: 1)
        assertNoKey("<p>AKIA&#173;IOSF\(Self.body)</p>", .markup, keys: 1)
        assertNoKey("<p>AKIA&#xad;IOSF\(Self.body)</p>", .markup, keys: 1)
        assertNoKey("<p>AKIA\u{AD}IOSF\(Self.body)</p>", .markup, keys: 1)
    }

    /// Item 3: a key split by markup whose first half is glued to a word before it (through an
    /// inline tag, a comment, or a block tag that the joined view removes) is found, and the
    /// tags around it stay.
    func testSplitKeyGluedToTheWordBefore() {
        assertNoKey("<p><span>ID</span>AKIA<b></b>IOSF\(Self.body)</p>", .markup, keys: 1)
        assertNoKey("<p>ID<!-- x -->AKIA<b></b>IOSF\(Self.body)</p>", .markup, keys: 1)
        assertNoKey("<table><tr><td>ID</td><td>AKIA<div></div>IOSF\(Self.body)</td></tr></table>", .markup, keys: 1)
        assertNoKey("<p>user<i>AKIA</i>IOSF\(Self.body)</p>", .markup, keys: 1)
        XCTAssertEqual(Redactor().redactMarkup("<p><span>ID</span>AKIA<b></b>IOSF\(Self.body)</p>", format: .markup).text,
                       "<p><span>ID</span>[AWS_KEY]<b></b></p>")
        // A space before the first half was already caught by the joined view: unchanged.
        XCTAssertEqual(Redactor().redactMarkup("<p> AKIA<div></div>IOSF\(Self.body)</p>", format: .markup).text, " [AWS_KEY]")
    }

    /// Item 4: a tag still open at the end of the file, and a key split between a quoted
    /// attribute value and the body. A browser shows neither as one word, but a model reading
    /// the output reads both halves.
    func testTagOpenAtEOFAndAttributeToBodySplit() {
        assertNoKey("<p>AKIA<b IOSF\(Self.body)\n", .markup, keys: 1)
        assertNoKey("<p>AKIA</b IOSF\(Self.body)", .markup, keys: 1)
        assertNoKey("<input type=\"hidden\" value=\"AKIA\"><span>IOSF\(Self.body)</span>", .markup, keys: 1)
        assertNoKey("<p>AKIA<span title='IOSF\(Self.body)'></span></p>", .markup, keys: 1)
        XCTAssertEqual(
            Redactor().redactMarkup("<input type=\"hidden\" value=\"AKIA\"><span>IOSF\(Self.body)</span>", format: .markup).text,
            "<input type=\"hidden\" value=\"[AWS_KEY]\"><span></span>")
    }

    /// Item 5, as documented on `redactMarkup`: the report counts a mask that only an earlier
    /// view made, even when the view that wins does not show that text at all.
    func testReportCountsAMaskTheWinningViewDrops() {
        let mail = "jane.doe" + "@" + "example.com"
        let r = Redactor().redactMarkup("<p><!-- \(mail) --></p><p>AKIA<b></b>IOSF\(Self.body)</p>", format: .markup)
        XCTAssertEqual(r.text, "\n\n\n[AWS_KEY]\n")
        XCTAssertEqual(r.report.counts["EMAIL"], 1)
        XCTAssertEqual(r.report.counts["AWS_KEY"], 1)
    }

    // MARK: - Review of #212, correctness risk 6: a soft hyphen or `&fjlig;` after a key

    /// #212 drops the soft hyphen and writes `&fjlig;` as `fj` in every decoded view, which glues
    /// a key to the letter after it: `...EXAMPLE&shy;X` reads `...EXAMPLEX`, AWS_KEY's closing
    /// `\b` fails, and a key the views masked before #212 showed in full. Each key here holds a
    /// reference or a tag, so the source pass misses it and only a decoded view can mask it: the
    /// decoded source (a reference), the separated rendered view (an inline tag) and the joined
    /// view (a block tag). Every case leaked on main at 6f0ac74.
    func testSoftHyphenOrFjligAfterAKeyStillEndsIt() {
        let heads = ["AKIA&#73;OSF", "AK<b></b>IAIOSF", "AK</p><p>IAIOSF"]
        let tails = ["&shy;X", "&shyX", "&#173;X", "&#xAD;X", "\u{AD}X", "&amp;shy;X", "&fjlig;", "&fjlig;X"]
        for head in heads {
            for tail in tails {
                assertNoKey("<p>\(head)\(Self.body)\(tail)</p>", .markup, keys: 1)
            }
            // Control: `&amp;` ends the key in every view, before and after #212.
            assertNoKey("<p>\(head)\(Self.body)&amp;X</p>", .markup, keys: 1)
        }
        // In brackets (Fable review): the joined `[<key>X]` looks like a `[NAME]` mask, but no
        // rule writes that name, so it is text and the twin's mask still goes in.
        for tail in ["&shy;X]", "&fjlig;]", "\u{AD}X]"] {
            assertNoKey("<p>[AKIA&#73;OSF\(Self.body)\(tail)</p>", .markup, keys: 1)
        }
        // The inputs the ship lane reproduced with `cheapshot --text`, whole.
        let r = Redactor()
        XCTAssertEqual(r.redactMarkup("<p>AKIA&#73;OSF\(Self.body)&shy;X</p>", format: .markup).text, "<p>[AWS_KEY]X</p>")
        XCTAssertEqual(r.redactMarkup("<p>AKIA&#73;OSF\(Self.body)&fjlig;</p>", format: .markup).text, "<p>[AWS_KEY]fj</p>")
        XCTAssertEqual(r.redactMarkup("<p>AKIA&#73;OSF\(Self.body)&amp;X</p>", format: .markup).text, "<p>[AWS_KEY]&X</p>")
    }

    /// CHE-625 item 3: a soft hyphen inside a key and another right after it
    /// (`AKIAIOSF&shy;ODNN7EXAMPLE&shy;X`) beat both readings: the joined view glues `X` to the
    /// key, and the unjoined twin splits the key at the inner one. A mixed twin reads each
    /// word with 2 to 4 soft hyphens once per choice of one or two of them as breaks, the rest
    /// joined, and lays what it masks onto the joined view.
    func testSoftHyphenInsideAndBesideAKeyIsMasked() {
        let r = Redactor()
        let head = "AKIAIOSF", tail = Self.body
        for shy in ["&shy;", "\u{AD}", "&#173;"] {
            for (src, want) in [("<p>\(head)\(shy)\(tail)\(shy)X</p>", "\n[AWS_KEY]X\n"),
                                ("<p>X\(shy)\(head)\(shy)\(tail)</p>", "\nX[AWS_KEY]\n"),
                                ("<p>X\(shy)\(head)\(shy)\(tail)\(shy)X</p>", "\nX[AWS_KEY]X\n"),
                                ("<p>AKIA\(shy)IOSF\(shy)\(tail)\(shy)X</p>", "\n[AWS_KEY]X\n")] {
                let out = r.redactMarkup(src, format: .markup)
                XCTAssertEqual(out.text, want, src)
                XCTAssertEqual(out.report.counts, ["AWS_KEY": 1], src)
            }
        }
        // Over-mask pins: a long hyphenated word and a digit run with soft hyphens stay.
        for src in ["<p>inter&shy;nation&shy;al&shy;iza&shy;tion</p>", "<p>123&shy;45&shy;6789</p>"] {
            XCTAssertEqual(r.redactMarkup(src, format: .markup).report.counts, [:], src)
        }
        // Linear: 2,500 words with 4 soft hyphens each (10 readings apiece), and 20 words of
        // 2,000 characters with 3 (longer than any key, so not read again), then the key, which
        // is still read: no earlier word uses up a shared budget.
        let word = "ab&shy;cd&shy;ef&shy;gh&shy;ij "
        let long = String(repeating: "ab", count: 500) + "&shy;" + String(repeating: "cd", count: 500) + "&shy;x&shy;y "
        for (unit, repeats) in [(word, 2_500), (long, 20)] {
            assertLinear("\(unit.prefix(16))", repeats: repeats) { n in
                let filler = String(repeating: unit, count: n)
                var out = ""
                let t = seconds { out = r.redactMarkup("<p>\(filler)\(head)&shy;\(tail)&shy;X</p>", format: .markup).text }
                XCTAssertTrue(out.hasSuffix(" [AWS_KEY]X\n"), String(out.suffix(40)))
                return t
            }
        }
    }

    /// Neon review of the CHE-624 branch, N1-1 and N1-3: the mixed twin read each word alone, so
    /// a cue word before it (`Basic `, `account: `) was never read, and a stretch it masked
    /// whose place anchored nowhere in the separated view (each reading sat on a line of its
    /// own) fell back to masking every copy, even inside a longer word elsewhere on the page.
    /// Each reading now carries the text before the word on its line, up to 32 scalars, and
    /// its masks go only where they anchor. N1-2 (a key split by an inline tag) is held by the
    /// views that already read it; it is pinned here.
    func testMixedTwinIsAnchoredAndReadsCueWords() {
        let r = Redactor()
        let m = GoldenTests.joinMarker
        let ssn = GoldenTests.assemble("123-45" + m + "-6789")
        let b64 = Data("user:pass".utf8).base64EncodedString()
        func check(_ src: String, _ want: String, _ counts: [String: Int], line: UInt = #line) {
            let out = r.redactMarkup(src, format: .markup)
            XCTAssertEqual(out.text, want, src, line: line)
            XCTAssertEqual(out.report.counts, counts, src, line: line)
        }
        // N1-1: anchored, so the longer number in the next paragraph stays.
        check("<p>123-45&shy;-6789&shy;X</p><p>\(ssn)0</p>", "\n[SSN]X\n\n\(ssn)0\n", ["SSN": 1])
        check("<p>\(ssn)&shy;foo&shy;bar</p><p>\(ssn)0</p>",
              "<p>[SSN]&shy;foo&shy;bar</p><p>\(ssn)0</p>", ["SSN": 1])
        // N1-3: the cue word before the word is read with it.
        check("<p>Basic \(b64.prefix(4))&shy;\(b64.dropFirst(4))&shy;X</p>", "\n[BASIC_AUTH]X\n", ["BASIC_AUTH": 1])
        check("<p>account: 1234&shy;5678&shy;X</p>", "\naccount: [BANK_ACCT]X\n", ["BANK_ACCT": 1])
        check("<p>see the account: 1234&shy;5678&shy;X</p>", "\nsee the account: [BANK_ACCT]X\n", ["BANK_ACCT": 1])
        // N1-2: a key split by an inline tag as well.
        check("<p>AK<b></b>IA&shy;IOSF\(Self.body)&shy;X</p>", "\n[AWS_KEY]X\n", ["AWS_KEY": 1])
        check("<p><span>AKIA</span>&shy;<span>IOSF\(Self.body)</span>&shy;X</p>", "\n[AWS_KEY]X\n", ["AWS_KEY": 1])
        // Over-mask pins: no cue, a cue in another paragraph, a cue too far back, and words.
        for src in ["<p>1234&shy;5678&shy;X</p>", "<p>account:</p><p>1234&shy;5678&shy;X</p>",
                    "<p>account: and then, much later on, 1234&shy;5678&shy;X</p>",
                    "<p>Basic train&shy;ing&shy;X</p>", "<p>123-45&shy;-67&shy;890</p>"] {
            XCTAssertEqual(r.redactMarkup(src, format: .markup).report.counts, [:], src)
        }
        // Fable review of the CHE-624 branch, F-8: the same key glued to X later on the page,
        // between the same neighbours, is the same secret and is masked too; inside a longer
        // word (`z<key>Q`) it stays text.
        let k = Self.key, a = k.prefix(8), b = k.dropFirst(8)
        check("<p>\(a)&shy;\(b)&shy;X</p><p>\(k)X</p>", "\n[AWS_KEY]X\n\n[AWS_KEY]X\n", ["AWS_KEY": 2])
        check("<p>\(a)&shy;\(b)&shy;X</p><p>z\(k)Q</p>", "\n[AWS_KEY]X\n\nz\(k)Q\n", ["AWS_KEY": 1])
    }

    /// Pre-push review of cada361c, item 1: the key-alone Bearer tail is kept only after a
    /// placeholder a rule placed, and each markup view runs its own `redact`, which counted no
    /// GITHUB_PAT of its own. With the padding written as entities (`&#61;&#61;`, as Go's
    /// html/template writes it) the source pass placed the key and stopped at `&`, the decoded
    /// source read `Bearer [GITHUB_PAT]==<tail>`, dropped the tail hit, and printed the tail.
    /// A placeholder is typed only when the markup input itself held it.
    func testPlacedKeyTailWithEntityPaddingIsMasked() {
        let r = Redactor()
        let m = GoldenTests.joinMarker
        let pat = GoldenTests.assemble("gh" + m + "p_aB3dE6gH9jK2mN5pQ8sT" + m + "1vW4yZ7bC0eF3hI6k")
        let hex = GoldenTests.assemble("9f8e7d6c5b" + m + "4a3f2e1d0c")
        let out = r.redactMarkup("<p>Bearer \(pat)&#61;&#61;\(hex)</p>", format: .markup)
        XCTAssertFalse(out.text.contains(hex), out.text)
        XCTAssertEqual(out.text, "<p>Bearer [GITHUB_PAT][BEARER]</p>")
        XCTAssertEqual(out.report.counts, ["GITHUB_PAT": 1, "BEARER": 1], out.text)
        // Over-mask pins: a placeholder typed in the markup itself stays text, raw or written
        // as entities.
        for text in ["<p>Bearer [GITHUB_PAT]&#61;&#61;abc</p>", "<p>Bearer &#91;GITHUB_PAT&#93;&#61;&#61;abc</p>",
                     "<p>Bearer [TODO]-&#61;abc</p>"] {
            let typed = r.redactMarkup(text, format: .markup)
            XCTAssertEqual(typed.text, text)
            XCTAssertEqual(typed.report.counts, [:], text)
        }
    }

    func testEncodedPaddingStaysInsideAuthMask() {
        let marker = GoldenTests.joinMarker
        let basic = Data(GoldenTests.assemble("demo:" + marker + "sample").utf8).base64EncodedString()
        let bearer = GoldenTests.assemble("exampleA" + marker + "exampleB")
        let tail = GoldenTests.assemble("sam" + marker + "ple")
        let r = Redactor()
        for (cue, value, label) in [("Basic", basic, "BASIC_AUTH"), ("Bearer", bearer, "BEARER")] {
            for (open, padding, close, format): (String, String, String, MarkupDecode.Format) in [
                ("<p>", "&#61;&#61;&#61;", "</p>", .markup),
                ("<item>", "&equals;&#x3D;=", "</item>", .markup),
                ("<pre>Authorization: ", "&#x3D;&#x3D;=", "</pre>", .markup),
                (#"{\rtf1 "#, #"\'3d\u61?"#, "}", .rtf),
                (#"{\rtf1 "#, "&#61;&#61;", "}", .rtf)
            ] {
                let result = r.redactMarkup(open + cue + " " + value + padding + tail + close, format: format)
                XCTAssertEqual(result.text, open + "[" + label + "]" + close)
                // A header can also mask the source spelling before the late hit is applied.
                XCTAssertEqual(result.report.counts, [label: open.contains("Authorization") ? 2 : 1], open)
            }
        }
        let typed = "<p>[BASIC_AUTH]&#61;sample [BEARER]&#61;sample</p>"
        XCTAssertEqual(r.redactMarkup(typed, format: .markup).text, typed)
    }

    /// Reviews of the CHE-666 branch: more spellings of the same padding. RTF `\u61` with the
    /// fallbacks the reader skips (or none under `\uc0`), references escaped twice or three
    /// times, the placeholder BEARER rule (`Bearer xy-<key>`), and a format character before the
    /// cue (read in the spaced view). Each must mask the tail as raw `==` does.
    func testEncodedPaddingReviewSpellings() {
        let marker = GoldenTests.joinMarker
        let basic = Data(GoldenTests.assemble("demo:" + marker + "sample").utf8).base64EncodedString()
        let bearer = GoldenTests.assemble("exampleA" + marker + "exampleB")
        let tail = GoldenTests.assemble("sam" + marker + "ple")
        let pat = GoldenTests.assemble("gh" + marker + "p_aB3dE6gH9jK2mN5pQ8sT" + marker + "1vW4yZ7bC0eF3hI6k")
        let r = Redactor()
        for (cue, value, label) in [("Basic", basic, "BASIC_AUTH"), ("Bearer", bearer, "BEARER")] {
            for (open, padding, close, format): (String, String, String, MarkupDecode.Format) in [
                (#"{\rtf1 "#, #"\u61 =\u61 ="#, "}", .rtf),
                (#"{\rtf1 "#, #"\u61\'3d\u61\'3d"#, "}", .rtf),
                (#"{\rtf1\uc0 "#, #"\u61 \u61 "#, "}", .rtf),
                (#"{\rtf1 "#, #"\u061?\u61{\f0 ?}"#, "}", .rtf),
                // Bot review of #310: more than one `\ucN` fallback, a control symbol as one, and
                // a control word between the padding characters.
                (#"{\rtf1\uc2 "#, #"\u61??\u61??"#, "}", .rtf),
                (#"{\rtf1 "#, #"\u61\~\u61\~"#, "}", .rtf),
                (#"{\rtf1 "#, #"\u61\b0 \u61\'3d"#, "}", .rtf),
                // Second review of #310: `\ucN` past 8, a nested fallback group, and a Word run
                // reset after the padding.
                (#"{\rtf1\uc9 "#, #"\u61?????????\u61?????????"#, "}", .rtf),
                (#"{\rtf1 "#, #"\u61{\b {?}}"#, "}", .rtf),
                (#"{\rtf1 "#, #"\u61?\u61?\plain\f0\fs24\cf1\lang1033\langfe1033\loch\af0\hich\af0 "#, "}", .rtf),
                ("<p>", "&amp;#61;&amp;#61;", "</p>", .markup),
                ("<p>", "&amp;amp;#x3D;&amp;#X3D;", "</p>", .markup),
                // Neon review of #310: a run reset after `\'3d` too, and `&` escaped by number.
                (#"{\rtf1 "#, #"\'3d\'3d\plain\f0\fs24 "#, "}", .rtf),
                (#"{\rtf1 "#, #"\'3d{\b0 }\-"#, "}", .rtf),
                ("<p>", "&#38;#61;&#x26;#x3D;", "</p>", .markup),
                ("<p>", "&#038;amp;#61;&amp;#X26;#61;", "</p>", .markup),
                // Astra review of d15c713: `&` escaped as `&AMP;`, or as the legacy `&amp` and
                // `&AMP` with no `;`, which the decoder reads as `&` too.
                ("<p>", "&AMP;#61;&AMP;#x3D;", "</p>", .markup),
                ("<p>", "&amp#61;&AMP#61;", "</p>", .markup),
                ("<p>", "&ampamp;#61;&AMP;amp#61;", "</p>", .markup),
                ("<p>", "&ampequals;&AMPequals;", "</p>", .markup),
                // Fable review of #310 (6f6306e masked none of these): under `\uc1` the fallback is
                // any one item: a byte that shows as a space, tab, line break or no-break space, or
                // a control symbol.
                (#"{\rtf1 "#, #"\u61\'20"#, "}", .rtf),
                (#"{\rtf1 "#, #"\u61\'09"#, "}", .rtf),
                (#"{\rtf1 "#, #"\u61\'0a"#, "}", .rtf),
                (#"{\rtf1 "#, #"\u61\'a0"#, "}", .rtf),
                (#"{\rtf1 "#, #"\u61\\"#, "}", .rtf),
                (#"{\rtf1 "#, #"\u61\{"#, "}", .rtf),
                (#"{\rtf1 "#, #"\u61\}"#, "}", .rtf),
                // ... or a short group the reader skips whole as one fallback.
                (#"{\rtf1 "#, #"\u61{\'3f}"#, "}", .rtf),
                (#"{\rtf1 "#, #"\u61{\'3d}"#, "}", .rtf),
                (#"{\rtf1 "#, #"\u61{\f0\'3f}"#, "}", .rtf),
                (#"{\rtf1 "#, #"\u61{x}"#, "}", .rtf),
                (#"{\rtf1 "#, #"\u61{ }"#, "}", .rtf),
                (#"{\rtf1 "#, #"\u61{\~}"#, "}", .rtf),
                (#"{\rtf1 "#, #"\u61{\u61?}"#, "}", .rtf),
                // Under `\uc2`, a second fallback that is a symbol or a space spelled `\'20`.
                (#"{\rtf1\uc2 "#, #"\u61?\~"#, "}", .rtf),
                (#"{\rtf1\uc2 "#, #"\u61\~\~"#, "}", .rtf),
                (#"{\rtf1\uc2 "#, #"\u61?\'20"#, "}", .rtf),
                (#"{\rtf1\uc2 "#, #"\u61?\\"#, "}", .rtf),
                // Fable re-review of 7fa27b9 (which showed every tail below; 67c434f masked the
                // `\u61` rows, and nothing before masked the `\'3d` rows). In the run, a token
                // character spelled `\'hh` or `\_`, a hidden destination, and a group that shows
                // only token characters are taken, and a shown token character starts the tail.
                (#"{\rtf1 "#, #"\u61?\'41"#, "}", .rtf),
                (#"{\rtf1 "#, #"\u61?\'2d"#, "}", .rtf),
                (#"{\rtf1 "#, #"\u61?\'5f"#, "}", .rtf),
                (#"{\rtf1 "#, #"\u61?\'2f"#, "}", .rtf),
                (#"{\rtf1\uc0 "#, #"\u61\'41"#, "}", .rtf),
                (#"{\rtf1 "#, #"\u61?\_"#, "}", .rtf),
                (#"{\rtf1 "#, #"\u61?{\*\bkmkstart _GoBack}"#, "}", .rtf),
                (#"{\rtf1 "#, #"\u61?{\'3d}"#, "}", .rtf),
                (#"{\rtf1 "#, #"\u61?{\b x}"#, "}", .rtf),
                (#"{\rtf1 "#, #"\u61{x}{x}"#, "}", .rtf),
                (#"{\rtf1 "#, #"\u61?{\b "# + tail + "}", "}", .rtf),
                (#"{\rtf1 "#, #"\'3d\'41"#, "}", .rtf),
                (#"{\rtf1 "#, #"\'3d\_"#, "}", .rtf),
                (#"{\rtf1 "#, #"\'3d{\*\bkmkstart _GoBack}"#, "}", .rtf),
                (#"{\rtf1 "#, #"\'3d{\b "# + tail + "}", "}", .rtf),
                // ... and when the `\ucN` fallbacks run to the end of the text, the letters they
                // took still read as the tail.
                (#"{\rtf1\uc8 "#, #"\u61"#, "}", .rtf),
                // Fable review of 3886a92, item 2: the fallback of a token `\uN` in a group (a `?`,
                // `\'3f` or `\'20` the reader skips) is neither a `?` nor a stop, so the group goes.
                (#"{\rtf1 "#, #"\'3d{\u65?}"#, "}", .rtf),
                (#"{\rtf1 "#, #"\u61?\'3d{\u61?}"#, "}", .rtf),
                (#"{\rtf1 "#, #"\u61?\'41{\u65?}"#, "}", .rtf),
                (#"{\rtf1 "#, #"\u61?\_{\u65?}"#, "}", .rtf),
                (#"{\rtf1 "#, #"\'3d{\u65\'3f}"#, "}", .rtf),
                (#"{\rtf1 "#, #"\'3d{\u65\'20}"#, "}", .rtf),
                // Item 3: `\'ad`, a soft hyphen, shows nothing in the run.
                (#"{\rtf1 "#, #"\u61?\'ad"#, "}", .rtf),
                (#"{\rtf1 "#, #"\'3d\'ad"#, "}", .rtf)
            ] {
                let result = r.redactMarkup(open + cue + " " + value + padding + tail + close, format: format)
                XCTAssertEqual(result.text, open + "[" + label + "]" + close, padding)
            }
        }
        for padding in ["&#61;&#61;", "&amp;#61;&#x3D;"] {
            let placed = r.redactMarkup("<p>Bearer xy-" + pat + padding + tail + "</p>", format: .markup)
            XCTAssertFalse(placed.text.contains(tail), placed.text)
            XCTAssertFalse(placed.text.contains(pat), placed.text)
            XCTAssertEqual(placed.text, r.redactMarkup("<p>Bearer xy-" + pat + "==" + tail + "</p>", format: .markup).text)
            let spaced = r.redactMarkup("<p>X\u{200B}Bearer " + bearer + padding + tail + "</p>", format: .markup)
            XCTAssertFalse(spaced.text.contains(tail), spaced.text)
            XCTAssertEqual(spaced.text, r.redactMarkup("<p>X\u{200B}Bearer " + bearer + "==" + tail + "</p>", format: .markup).text)
        }
        // Prose is still prose.
        let prose = "<p>Basic training&#61;fun, bearer of&amp;#61;news</p>"
        XCTAssertEqual(r.redactMarkup(prose, format: .markup).text, prose)
        // A break ends the run after `\u61`: the next paragraph is not read as the tail.
        let broken = r.redactMarkup(#"{\rtf1 Basic "# + basic + #"\u61\par Next steps}"#, format: .rtf).text
        XCTAssertTrue(broken.contains("Next steps"), broken)
        // Neon review of #310: real text after the fallback ends the run too: a group with prose
        // or a break in it, a space, tab, line break or no-break space spelled `\'hh`, a second
        // `\~`, `\\`, and a bare `-` after a control word (no parameter).
        for after in [#"{\pard\par Next steps }more"#, #"\'20Next steps"#, #"\'09Next steps"#,
                      #"\'0aNext steps"#, #"\'A0Next steps"#, #"\~Next steps"#, #"\\Next steps"#,
                      #"\plain- Next steps"#, #"{\b x y}Next steps"#] {
            let kept = r.redactMarkup(#"{\rtf1 Basic "# + basic + #"\u61?"# + after + "}", format: .rtf).text
            XCTAssertTrue(kept.contains("Next steps"), after + " -> " + kept)
        }
        // An escaped brace is text, so it stops the tail; the group around it shows the tail's `a`
        // first, so it goes whole (Fable review of 3886a92, item 1): the output stays balanced and
        // the `c` after it stays.
        let braced = r.redactMarkup(#"{\rtf1 Basic "# + basic + #"\u61?{\b a\}b}c}"#, format: .rtf).text
        XCTAssertEqual(braced, #"{\rtf1 [BASIC_AUTH]c}"#)
        // Fable review of #310: `\'3d` has no fallback, so a `?` after it is real text.
        let noFallback = r.redactMarkup(#"{\rtf1 Basic "# + basic + #"\'3d{\b ?}Next steps}"#, format: .rtf).text
        XCTAssertTrue(noFallback.contains("Next steps"), noFallback)
        // Under `\uc0` nothing is a fallback: `\~` is a real no-break space.
        let uc0 = r.redactMarkup(#"{\rtf1\uc0 Basic "# + basic + #"\u61\~Next steps}"#, format: .rtf).text
        XCTAssertTrue(uc0.contains("Next steps"), uc0)
        // Fable review of 3886a92, item 1: a group whose first shown character is a token
        // character goes whole even when it shows a stop later (the tail ends there), and the
        // text after its `}` is not read as the tail (`Next steps` stays).
        for (cue, value) in [("Basic", basic), ("Bearer", bearer)] {
            for padding in [#"\u61?"#, #"\'3d"#, #"\u61?\'41"#] {
                for group in [#"{\b "# + tail + " more}", #"{\b "# + tail + #"}{\i "# + tail + " more}",
                              #"{\b "# + tail + #"\par more}"#] {
                    let input = #"{\rtf1 "# + cue + " " + value + padding + group + "Next steps}"
                    let out = r.redactMarkup(input, format: .rtf).text
                    XCTAssertFalse(out.contains(tail), padding + group + " -> " + out)
                    XCTAssertTrue(out.contains("Next steps"), padding + group + " -> " + out)
                }
            }
        }
        // Item 4b: under `\uc0` a token `\uN` has no fallback, so after `\'3d` a `?` is real text.
        let uc0Token = r.redactMarkup(#"{\rtf1\uc0 Basic "# + basic + #"\'3d\u65 ?Next steps}"#, format: .rtf).text
        XCTAssertTrue(uc0Token.contains("?Next steps"), uc0Token)
        // The run has no cap and stays linear (Fable review of #310: a scanner, so 100,000 items).
        let run = String(repeating: #"\f0\fs24?"#, count: 100_000)
        var long = ""
        let t = seconds { long = r.redactMarkup(#"{\rtf1 Basic "# + basic + #"\u61"# + run + tail + "}", format: .rtf).text }
        XCTAssertFalse(long.contains(tail), String(long.suffix(40)))
        XCTAssertLessThan(t, Self.splitBound, "100,000 formatting items after \\u61 took \(t) s")
        // The run after `\'3d` too: 40,000 groups (1.4 MB at 100,000 spends its time in the rest of
        // the pipeline, not the scanner); still past the 23,000 to 30,000 items the regexes failed at.
        let reset = String(repeating: #"\f0\fs24{\b0 }"#, count: 40_000)
        let t3d = seconds { long = r.redactMarkup(#"{\rtf1 Basic "# + basic + #"\'3d"# + reset + tail + "}", format: .rtf).text }
        XCTAssertFalse(long.contains(tail), String(long.suffix(40)))
        XCTAssertLessThan(t3d, Self.splitBound, "40,000 formatting items after \\'3d took \(t3d) s")
        // A long run early in the file does not turn off a later hit (the regexes' failure).
        for (early, later) in [(#"x\'3d"# + String(repeating: #"\f0\fs24{\b0 }"#, count: 30_000), #"\'3d"#),
                               (#"x\u61"# + String(repeating: #"\f0\fs24?"#, count: 30_000), "&#61;")] {
            let out = r.redactMarkup(#"{\rtf1 "# + early + " Basic " + basic + later + tail + "}", format: .rtf).text
            XCTAssertFalse(out.contains(tail), later + " -> " + String(out.suffix(40)))
            XCTAssertTrue(out.hasSuffix(" [BASIC_AUTH]}"), later + " -> " + String(out.suffix(40)))
        }
        // Fable re-review of 7fa27b9: the group check read each group with the full RTF reader,
        // whose cost doubles per nesting level (20 nested `\u1{a` took 1.04 s in the view alone).
        let nested = #"{\rtf1 Basic "# + basic + String(repeating: #"\u1{a"#, count: 20)
            + String(repeating: "}", count: 20) + tail + "}"
        let tNest = seconds { _ = BearerTail.encodedPaddingView(nested, format: .rtf) }
        XCTAssertLessThan(tNest, 0.5, "20 nested \\u1{a groups took \(tNest) s in the padding view")
    }

    /// Second bot review of #229: the source pass ends a placed key's Bearer tail at the first `&`
    /// or `<`, and a later view reads `Bearer [GITHUB_PAT][BEARER]<rest>`, where `<rest>` is the
    /// same token (`Bearer <key>==abc-def` is one tail in plain text). Stopping BEARER at its own
    /// `[BEARER]` printed `<rest>`, so the walk reads on across it. Known limit: when the next
    /// block is glued on in the joined view (`<p>Bearer <key>==abc</p><p>after text</p>`), its
    /// first word is masked with the token (over-mask only).
    func testPlacedKeyTailSplitByMarkupIsMasked() {
        let r = Redactor()
        let m = GoldenTests.joinMarker
        let pat = GoldenTests.assemble("gh" + m + "p_aB3dE6gH9jK2mN5pQ8sT" + m + "1vW4yZ7bC0eF3hI6k")
        let rest = GoldenTests.assemble("s3cr" + m + "3tQ9")
        for split in ["/", "-", "&#47;", "&#45;", "&#43;", "&sol;", "<b>", "<span>", "<i>-", "<wbr>"] {
            let out = r.redactMarkup("<p>Bearer \(pat)==abc\(split)\(rest)</p>", format: .markup)
            XCTAssertFalse(out.text.contains(rest), "\(split): \(out.text)")
            XCTAssertFalse(out.text.contains(pat), "\(split): \(out.text)")
        }
        let pre = r.redactMarkup("<pre>Authorization: Bearer \(pat)==abc&#x2B;\(rest)</pre>", format: .markup)
        XCTAssertFalse(pre.text.contains(rest), pre.text)
        // Plain text: a typed `[BEARER]` with a token glued on is still one token.
        let typed = r.redact("Bearer [BEARER]" + rest + "value")
        XCTAssertEqual(typed.text, "[BEARER]")
        // The next block's text: no secret, and the placeholders stay.
        let next = r.redactMarkup("<p>Bearer \(pat)==abc</p><p>after text</p>", format: .markup)
        XCTAssertFalse(next.text.contains(pat), next.text)
        XCTAssertTrue(next.text.contains("[BEARER]") && next.text.contains("text</p>"), next.text)
    }

    /// Fable review of the CHE-624 branch, F-2: the mixed twin's masks were laid on with every
    /// place of a stretch checked at every spot it shows, so one paragraph repeating a split key
    /// and a longer word holding it grew with the square of the repeats (4.8 s at 2,500, 13.6 s
    /// at 5,000, debug). Ten times the repeats must now take under 17 times as long
    /// (about 10 times now, about 30 at the old growth), so this case has less room than the others.
    func testMixedTwinOnARepeatedWordIsLinear() {
        let r = Redactor()
        let k = Self.key, a = k.prefix(8), b = k.dropFirst(8)
        assertLinear("a repeated split key", repeats: 5_000, limit: 17) { n in
            let src = "<p>" + String(repeating: "\(a)&shy;\(b)&shy;X z\(k)Q ", count: n) + "</p>"
            var counts: [String: Int] = [:]
            let t = seconds { counts = r.redactMarkup(src, format: .markup).report.counts }
            XCTAssertEqual(counts, ["AWS_KEY": n])
            return t
        }
    }

    /// CHE-624, Neon N1-4 on #228: the unjoined twins ran only when the source itself decoded a
    /// soft hyphen or `&fjlig;`. When another key's reference made the decoded, masked source
    /// the text the rendered views read, those views decoded three more rounds, so
    /// `&amp;amp;amp;shy;` became a soft hyphen there, glued `X` to the second key, and no twin
    /// ran to end it. The twin now also runs when that rendered text decodes differently.
    func testUnjoinedTwinRunsWhenDecodingRevealsASoftHyphen() {
        let r = Redactor()
        let first = "<p>AKIA&#73;OSF\(Self.body)</p>"
        for (tail, shown) in [("&amp;amp;amp;shy;X", "X"), ("&amp;amp;amp;amp;shy;X", "X"),
                              ("&amp;amp;amp;fjlig;", "fj"), ("&amp;amp;amp;fjlig;X", "fjX")] {
            let src = first + "<p>AK<b></b>IAIOSF\(Self.body)\(tail)</p>"
            let out = r.redactMarkup(src, format: .markup)
            XCTAssertEqual(out.text, "\n[AWS_KEY]\n\n[AWS_KEY]\(shown)\n", tail)
            XCTAssertEqual(out.report.counts, ["AWS_KEY": 2], tail)
        }
        // Over-mask pin: the same deep reference inside a plain word masks nothing.
        let plain = r.redactMarkup(first + "<p>co&amp;amp;amp;shy;operate</p>", format: .markup)
        XCTAssertEqual(plain.report.counts, ["AWS_KEY": 1])
        let alone = r.redactMarkup("<p>co&amp;amp;amp;shy;operate</p>", format: .markup)
        XCTAssertEqual(alone.report.counts, [:])
    }

    /// CHE-625 item 1: a raw format character other than the soft hyphen between a key and a
    /// letter (`<p><AWS><U+200B>X</p>`) stayed in every view, and ICU's `\b` looks through it,
    /// so no view ended the key and it showed in full. The engine's spaced reading
    /// (``Redactor/redact(_:)``) ends it in the source pass. A raw soft hyphen is masked there
    /// too now, so the source keeps it (`[AWS_KEY]<U+00AD>X`) where the unjoined twin dropped it.
    func testKeyBesideARawFormatCharacterInMarkupIsMasked() {
        let r = Redactor()
        for f in ["\u{00AD}", "\u{200B}", "\u{200C}", "\u{200D}", "\u{2060}", "\u{FEFF}"] {
            let name = String(format: "U+%04X", f.unicodeScalars.first!.value)
            // ZWNJ and ZWJ extend the key's last letter (UAX #29 GB9) and go with the mask.
            let kept = f == "\u{200C}" || f == "\u{200D}" ? "" : f
            for (src, want) in [("<p>\(Self.key)\(f)X</p>", "<p>[AWS_KEY]\(kept)X</p>"),
                                ("<p>X\(f)\(Self.key)</p>", "<p>X\(f)[AWS_KEY]</p>")] {
                let out = r.redactMarkup(src, format: .markup)
                XCTAssertEqual(out.text, want, name)
                XCTAssertEqual(out.report.counts, ["AWS_KEY": 1], name)
            }
        }
        // Over-mask pins: a word with a zero width space and an emoji ZWJ sequence stay.
        for text in ["<p>zero\u{200B}width</p>", "<p>\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}</p>"] {
            let out = r.redactMarkup(text, format: .markup)
            XCTAssertEqual(out.text, text)
            XCTAssertEqual(out.report.counts, [:])
        }
    }

    /// Fable review of the CHE-624 branch, F-1: the same for a format character outside the
    /// BMP and a combining mark, raw in markup (`<p><AWS><U+E0041>X</p>`).
    func testKeyBesideANonBMPFormatOrCombiningCharacterInMarkupIsMasked() {
        let r = Redactor()
        for f in ["\u{E0041}", "\u{1BCA0}", "\u{FE0F}", "\u{0301}"] {
            let name = String(format: "U+%04X", f.unicodeScalars.first!.value)
            // A tag, U+FE0F and U+0301 extend the key's last letter and go with the mask.
            let kept = f == "\u{1BCA0}" ? f : ""
            for (src, want) in [("<p>\(Self.key)\(f)X</p>", "<p>[AWS_KEY]\(kept)X</p>"),
                                ("<p>X\(f)\(Self.key)</p>", "<p>X\(f)[AWS_KEY]</p>")] {
                let out = r.redactMarkup(src, format: .markup)
                XCTAssertEqual(out.text, want, name)
                XCTAssertEqual(out.report.counts, ["AWS_KEY": 1], name)
            }
        }
        for text in ["<p>cafe\u{0301} \u{2764}\u{FE0F}</p>"] {
            let out = r.redactMarkup(text, format: .markup)
            XCTAssertEqual(out.text, text)
            XCTAssertEqual(out.report.counts, [:])
        }
    }

    /// The same class for every other built-in whose match must end at a word edge or a fixed
    /// length (`\b`, `(?!\w)`): a letter or digit glued on after a soft hyphen or `&fjlig;` used
    /// to cost the whole match.
    func testSoftHyphenOrFjligAfterOtherBoundedSecretsStillEndsThem() {
        let google = "AI" + "za" + "syd3x9kq" + "lm2np4rs6tu8vw0yz1ab3cd5ef7"
        let npm = "np" + "m_" + "ab3cd5ef7gh9" + "ij1kl3mn5op7qr9st1uv3wxy"
        let twilio = "S" + "K" + "0123456789abcdef" + "0123456789abcdef"
        let cases: [(rule: String, head: String, rest: String)] = [
            ("GOOGLE_API_KEY", "A&#73;", String(google.dropFirst(2))),
            ("NPM_TOKEN", "&#110;", String(npm.dropFirst())),
            ("TWILIO_KEY", "&#83;", String(twilio.dropFirst())),
            ("SSN", "&#49;", "23-45-" + "6789"),
            ("IPV4", "&#49;", "0.20." + "30.40"),
        ]
        for c in cases {
            for tail in ["&shy;x", "\u{AD}x", "&fjlig;"] {
                let src = "<p>\(c.head)\(c.rest)\(tail)</p>"
                let out = Redactor().redactMarkup(src, format: .markup)
                XCTAssertFalse(out.text.contains(String(c.rest.suffix(8))), "leaks: \(src) -> \(out.text)")
                // A Google key glued to the letter after it still has both cases, so the joined
                // view's TOKEN takes it whole first, and the unjoined view finds it masked already.
                let named = out.report.counts[c.rule] ?? 0
                let token = c.rule == "GOOGLE_API_KEY" ? out.report.counts["TOKEN"] ?? 0 : 0
                XCTAssertEqual(named + token, 1, "\(src) -> \(out.text)")
            }
        }
    }

    /// The fix only adds masks: a key the #212 decoding reads whole across a soft hyphen or
    /// `&fjlig;` is still masked whole, even where the word the soft hyphen ends is a key on its
    /// own (an Anthropic key's head) and only its tail would show. Lowercase, so TOKEN (which
    /// wants both cases) takes no part of it and only ANTHROPIC_KEY in a decoded view can.
    func testSoftHyphenInsideAKeyStillJoinsIt() {
        let head = "sk-ant-" + "&#97;pi03-" + "ab3cd5ef7gh9ij1kl3mn5"
        let tail = "zq8wx6vu4ts2"
        for joiner in ["&shy;", "\u{AD}", "&fjlig;"] {
            let src = "<p>\(head)\(joiner)\(tail)</p>"
            let out = Redactor().redactMarkup(src, format: .markup)
            XCTAssertFalse(out.text.contains(tail), "the tail shows: \(src) -> \(out.text)")
            XCTAssertFalse(out.text.contains("kl3mn5"), "the head shows: \(src) -> \(out.text)")
            XCTAssertEqual(out.report.counts["ANTHROPIC_KEY"], 1, "\(src) -> \(out.text)")
        }
    }

    /// An unjoined view's mask lands where that view read it, not on every copy of its text
    /// (Neon review, N1-1): the same digits or key head inside a longer word elsewhere in the
    /// page are text, as they were before the unjoined views, and the count is one. Each head
    /// reaches a different view: the decoded source, the separated and the joined rendered view.
    func testUnjoinedMaskLandsOnlyWhereItsViewReadIt() {
        let ssnTail = "23-45-" + "6789"
        for head in ["&#49;", "1<b></b>", "1</p><p>"] {
            let src = "<p>\(head)\(ssnTail)&shy;x</p><p>build 1\(ssnTail)0</p>"
            let out = Redactor().redactMarkup(src, format: .markup)
            XCTAssertTrue(out.text.contains("build 1\(ssnTail)0"), "\(src) -> \(out.text)")
            XCTAssertFalse(out.text.contains("\(ssnTail)x"), "leaks: \(src) -> \(out.text)")
            XCTAssertEqual(out.report.counts["SSN"], 1, "\(src) -> \(out.text)")
        }
        for head in ["AKIA&#73;OSF", "AK<b></b>IAIOSF", "AK</p><p>IAIOSF"] {
            let src = "<p>\(head)\(Self.body)&shy;X</p><p>see AKIAIOSF\(Self.body)2 there</p>"
            let out = Redactor().redactMarkup(src, format: .markup)
            XCTAssertTrue(out.text.contains("see AKIAIOSF\(Self.body)2 there"), "\(src) -> \(out.text)")
            XCTAssertFalse(out.text.contains("\(Self.body)X"), "leaks: \(src) -> \(out.text)")
            XCTAssertEqual(out.report.counts["AWS_KEY"], 1, "\(src) -> \(out.text)")
        }
        // Pre-push review: where the joined view masked the stretch at its own place already, the
        // copy inside a longer word is not masked by the fallback either. Any soft hyphen on the
        // page turns the unjoined views on.
        // A run of them too (Claude bot review of #228).
        for shy in ["&shy;", "&shy;&shy;"] {
            let ssn = Redactor().redactMarkup("<p>&#49;\(ssnTail)</p><p>build 1\(ssnTail)0</p><p>co\(shy)op</p>", format: .markup)
            XCTAssertTrue(ssn.text.contains("build 1\(ssnTail)0"), ssn.text)
            XCTAssertEqual(ssn.report.counts["SSN"], 1, ssn.text)
        }
        let key = Redactor().redactMarkup("<p>AKIA&#73;OSF\(Self.body)</p><p>see AKIAIOSF\(Self.body)2</p><p>co&shy;op</p>", format: .markup)
        XCTAssertTrue(key.text.contains("see AKIAIOSF\(Self.body)2"), key.text)
        XCTAssertEqual(key.report.counts["AWS_KEY"], 1, key.text)
        // Claude second review of #228: two values with one placeholder and the same neighbours
        // each keep the mask the joined view gave them, so neither is masked inside a longer word.
        // Written with references, so only the decoded views read them.
        let ssn2Tail = "34-56-" + "7890"
        let two = Redactor().redactMarkup(
            "<p>&#49;\(ssnTail)</p><p>&#50;\(ssn2Tail)</p><p>build 12\(ssn2Tail)0 and 11\(ssnTail)0</p><p>co&shy;op</p>",
            format: .markup)
        XCTAssertTrue(two.text.contains("build 12\(ssn2Tail)0 and 11\(ssnTail)0"), two.text)
        XCTAssertEqual(two.report.counts["SSN"], 2, two.text)
        let otherTail = "ZZZ" + Self.body
        let keys = Redactor().redactMarkup(
            "<p>AKIA&#73;OSF\(Self.body)</p><p>AKIA&#90;\(otherTail)</p><p>see AKIAZ\(otherTail)2 there</p><p>co&shy;op</p>",
            format: .markup)
        XCTAssertTrue(keys.text.contains("see AKIAZ\(otherTail)2 there"), keys.text)
        XCTAssertEqual(keys.report.counts["AWS_KEY"], 2, keys.text)
    }

    /// Claude bot review of #228: a run of soft hyphens (or one then `&fjlig;`) after a key, and
    /// a mask elsewhere on the page whose neighbours look like the key's (an `[EMAIL]`, literal
    /// `[AWS_KEY]` text, the same key masked in another paragraph), must not leave the key in the
    /// clear: whether it is masked cannot depend on what else the page holds.
    func testUnjoinedMaskDoesNotDependOnOtherMasksOnThePage() {
        let mail = "user" + "@" + "example.com"
        for head in ["AKIA&#73;OSF", "AKIAIOSF"] {
            for run in ["&shy;&shy;", "&shy;\u{AD}", "\u{AD}&shy;", "&shy;&fjlig;", "&shy;&shy;&shy;"] {
                let key = "\(head)\(Self.body)\(run)X"
                assertNoKey("<p>\(key)</p>", .markup, keys: 1)
                assertNoKey("<p>\(key)</p><p>\(mail) more</p>", .markup, keys: 1)
                assertNoKey("<p>\(key)</p>\n<p>[AWS_KEY] more</p>", .markup, keys: 1)
                assertNoKey("<p>\(head)\(Self.body) y</p><p>\(key)</p>", .markup, keys: 2)
            }
        }
    }

    /// CHE-289 holds for the split views' runs too: ``MarkupDecode/textUnits(_:)`` reads a file
    /// of unclosed comments or unclosed tags in one pass, as the rendered views do.
    func testTextUnitsReadUnclosedOpenersInLinearTime() {
        for (unit, end, want) in [("<!--", "AKIA", ["AKIA"]), ("<a", "", [])] {
            assertLinear("textUnits on \(unit)", repeats: 20_000) { n in
                let src = String(repeating: unit, count: n) + end
                var units: [MarkupDecode.TextUnit] = []
                let t = seconds { units = MarkupDecode.textUnits(src) }
                XCTAssertEqual(units.map(\.text), want)
                return t
            }
        }
    }

    /// Pre-push review of CHE-403: an edit by the first split view removes a run, which shifts
    /// which meetings the second view joins, so a later glued key in the same file was joined in
    /// neither view and showed.
    func testSecondGluedKeyAfterAnEditShiftsTheMeetings() {
        let row = "<tr><td>ID</td><td>AKIA<div></div>IOSF\(Self.body)</td></tr>"
        assertNoKey("<table>\(row)\(row)</table>", .markup, keys: 2)
        assertNoKey("<p><span>ID</span>AKIA<b></b>IOSF\(Self.body)</p>\n<p><span>Key</span><span>ID</span>AKIA<b></b>IOSF\(Self.body)</p>",
                    .markup, keys: 2)
    }

    // MARK: - RTF key glued to the word before a group (CHE-434, from the CHE-338 review), each leaked before its fix

    /// A key whose first half is in a group glued to the word before it: separated, a destination
    /// breaks it at the group; joined, it is glued to that word, where a rule anchored on a word
    /// boundary finds nothing. With a space before the group it was already caught.
    func testRTFKeyGluedToTheWordBeforeAGroup() {
        for group in ["{\\footnote AKIA}", "{\\b AKIA}", "{\\*\\fldinst AKIA}", "{\\field{\\*\\fldinst AKIA}}",
                      "{\\i AKIA}", "{\\annotation AKIA}", "{\\b\\i AKIA}"] {
            assertNoKey("{\\rtf1\\ansi see\(group)IOSF\(Self.body)\\par}", .rtf, keys: 1)
        }
        assertNoKey("{\\rtf1\\ansi ID{\\b AK}IAIOSF\(Self.body)\\par}", .rtf, keys: 1)
        XCTAssertEqual(Redactor().redactMarkup("{\\rtf1\\ansi ID{\\b AKIA}IOSF\(Self.body)\\par}", format: .rtf).text,
                       "ID[AWS_KEY]\n")
    }

    /// The split views run with every other view: two glued keys in one file, a glued key beside
    /// one only the joined view finds, and one beside a bookmark-split key (CHE-288), whose marks
    /// the split views keep in place.
    func testRTFGluedKeyBesideOtherSplitKeys() {
        let glued = "ID{\\b AKIA}IOSF\(Self.body)"
        assertNoKey("{\\rtf1\\ansi \(glued)\\par \(glued)\\par}", .rtf, keys: 2)
        assertNoKey("{\\rtf1\\ansi see{\\footnote AKIA}IOSF\(Self.body) and \(glued)\\par}", .rtf, keys: 2)
        assertNoKey("{\\rtf1\\ansi AKIA{\\footnote }IOSF\(Self.body)\\par \(glued)\\par}", .rtf, keys: 2)
        assertNoKey("{\\rtf1\\ansi key AKIA{\\*\\bkmkstart _GoBack}{\\*\\bkmkend _GoBack}IOSF\(Self.body)\\par \(glued)\\par}",
                    .rtf, keys: 2)
    }

    // MARK: - Pre-push review of CHE-434 (Fable), each failed before its fix

    /// A split edit keeps the text after the mask where it was. It used to move the whole pair
    /// into the first run, which carried the start of a second key away from the run that ends
    /// it, so the second key, masked before, showed.
    func testSplitEditLeavesTheNextKeyWhereItWas() {
        let second = "AKIA" + "ABCD", secondEnd = "EFGH" + "IJKLMNOP"
        assertNoKey("{\\rtf1\\ansi see{\\footnote AKIA}IOSF\(Self.body) \(second){\\b \(secondEnd)}{\\footnote note}\\par}",
                    .rtf, keys: 2, leak: secondEnd)
        assertNoKey("{\\rtf1\\ansi see{\\footnote AKIA}IOSF\(Self.body) \(second){\\b \(secondEnd)}{\\footnote note}\\par}",
                    .rtf, keys: 2)
        let html = "<table><tr><td>ID</td><td>AKIA<div></div>IOSF\(Self.body) \(second)<b></b>\(secondEnd)</td><td>note</td></tr></table>"
        assertNoKey(html, .markup, keys: 2, leak: secondEnd)
        assertNoKey(html, .markup, keys: 2)
    }

    /// The shown check looks for the key's piece next to where the runs meet, not the whole
    /// changed stretch: a second secret an earlier view already masked, later in the same pair,
    /// is not in the output as written, so the glued key's edit was dropped and the key showed.
    func testGluedKeyBesideASecretAnEarlierViewMasked() {
        let mail = "jane.doe" + "@exam\nple.com"
        assertNoKey("{\\rtf1\\ansi ID{\\b AKIA}IOSF\(Self.body) and \(mail)\\par}", .rtf, keys: 1)
        assertNoKey("{\\rtf1\\ansi ID{\\b AKIA}IOSF\(Self.body) and \\'41KIAIOSF\(Self.body)\\par}", .rtf, keys: 2)
    }

    /// The split views read many keys the views before already masked in about the time those
    /// views take: each is looked for in the output once per pass, not one scan of the output per key.
    func testSplitViewsReadManyMaskedKeysInLinearTime() {
        let cases: [(String, String, String, MarkupDecode.Format)] = [
            ("{\\rtf1 ", " {\\b AKIA}IOSF\(Self.body)", "}", .rtf),
            ("", "<p> AKIA<b></b>IOSF\(Self.body)</p>", "", .markup),
            ("{\\rtf1 ", " ID{\\b AKIA}IOSF\(Self.body)", "}", .rtf),
        ]
        let r = Redactor()   // built once, outside the timed call: a fixed cost would hide growth
        for (start, unit, end, format) in cases {
            assertLinear("masked keys, \(unit.prefix(8)) in \(format)", repeats: 5_000) { n in
                let src = start + String(repeating: unit, count: n) + end
                var out = ""
                let t = seconds { out = r.redactMarkup(src, format: format).text }
                XCTAssertFalse(out.contains(Self.body), "leaks in \(format)")
                return t
            }
        }
    }

    /// A U+FDD0 the source spells (`\u-560`) is text, not a group mark: the split views stay out
    /// of the way and the key beside it is still masked.
    func testRTFSourceGroupMarkScalarHidesNoKey() {
        let src = "{\\rtf1 \\'41KIAIOSF\(Self.body)\\u-560?N1 ID{\\b AKIA}IOSF\(Self.body)\\par}"
        let r = Redactor().redactMarkup(src, format: .rtf)
        XCTAssertFalse(r.text.contains("KIAIOSF"), "leaks: \(r.text)")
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

    /// CHE-498: Word writes its headers and footers as `\headerr`, `\headerl`, `\headerf`,
    /// `\footerr`, `\footerl` and `\footerf`, and its footnote and endnote separators and
    /// continuation notices as `\ftnsep`, `\ftnsepc`, `\ftncn`, `\aftnsep`, `\aftnsepc` and
    /// `\aftncn`, not only the bare words. A key split by formatting in one of them, glued to
    /// the body text after it, is masked like one in `\header`.
    func testRTFWordHeaderFooterAndSeparatorVariantsJoin() {
        for word in MarkupDecode.wordVariantDestinations.sorted() {
            assertNoKey("{\\rtf1\\ansi {\\\(word) AK{\\b IA}IOSF\(Self.body)}x\\par}", .rtf, keys: 1)
            assertNoKey("{\\rtf1\\ansi {\\\(word) \\pard AKIA{\\b IOSF}\(Self.body)}\\pard x\\par}", .rtf, keys: 1)
        }
    }

    /// CHE-498, the leak that reverted the first fix (on #216, reverted there): a Cookie or PEM mask that
    /// runs across a variant group's mark left the masked separated view with too few marks, so
    /// no reader view ran, the CHE-288 bookmark view among them, and a key split by a bookmark
    /// that main masks showed. Main read these words as plain groups; a key glued across one, or
    /// split by an empty one, stays masked.
    func testRTFWordVariantsMaskNothingLessThanPlainGroups() {
        for word in MarkupDecode.wordVariantDestinations.sorted() {
            assertNoKey("{\\rtf1\\ansi AKIAIOSF" + "ODNN7{\\*\\bkmkend _GoBack}EXAMPLE\\par {\\\(word) Cookie:d=Cookie: }x\\par}",
                        .rtf, keys: 1, leak: "EXAMPLE")
            assertNoKey("{\\rtf1\\ansi AKIAIOSF{\\\(word) \(Self.body){\\*\\atnparent 2}{\\fonttbl{\\f0 Arial;}}}\\par}", .rtf, keys: 1)
            assertNoKey("{\\rtf1\\ansi AK{\\\(word) }IAIOSF\(Self.body){\\*\\bkmkend a}y \\par}", .rtf, keys: 1)
            // A group the file never closes.
            assertNoKey("{\\rtf1\\ansi AKIA}{\\*\\bkmkstart a}IOSFODNN{\\\(word) 7EXAMPLE{\\info x\\par}", .rtf, keys: 1, leak: "IOSFODNN")
        }
        // Differential fuzz and reviews of an earlier draft: the old reading glued a short Cookie value to
        // the text after it and masked the line; the new one sets the variant group apart, and
        // the value alone is too short to mask. The old reading masked something in each, so its
        // output stands, even where the same short word shows elsewhere in the file (`a b`).
        let key = "A{\\b KIAIOSF" + Self.body + "}"
        for (src, leak) in [
            ("{\\rtf1 the \\b0 Token {\\footer h}\\b0 Cookie: a=b\n{\\ftnsep }\\b0 \(key)key: }", "a=b"),
            ("{\\rtf1 {\\*\\comment h}\nCookie: x=1; y=2\nid={\\ftnsepc Cookie:d=Cookie: }\(key)\r\n}", "y=2"),
            ("{\\rtf1 a b key\\par the \\b0 Token {\\footer h}\\b0 Cookie: a=b\n{\\ftnsep }\\b0 \(key)key: }", "a=b"),
        ] {
            let r = Redactor().redactMarkup(src, format: .rtf)
            XCTAssertFalse(r.text.contains(leak), "\(src) -> \(r.text)")
            XCTAssertFalse(r.text.contains(Self.body), "\(src) -> \(r.text)")
        }
    }

    /// CHE-498, the narrow rule: where the old reading (variant words as plain groups) masks
    /// anything, its output is the result, byte for byte; the new reading is used only when the
    /// old one masked nothing. The known miss this leaves is pinned in RedactionGapTests.
    func testRTFWordVariantsKeepTheOldReadingWhenItMasksAnything() {
        let key = "A{\\b KIAIOSF" + Self.body + "}"
        for src in [
            "{\\rtf1 the \\b0 Token {\\footer h}\\b0 Cookie: a=b\n{\\ftnsep }\\b0 \(key)key: }",
            "{\\rtf1 {\\headerr AK{\\b IA}IOSF\(Self.body)}x\\par {\\aftncn Cookie: a=b}\\par}",
        ] {
            var old = Redactor()
            old.ledger = Redactor.PlaceholderLedger(input: src, format: .rtf, variants: false)
            let plain = old.redactRTF(src, variants: false)
            XCTAssertNotEqual(plain.text, src, "the old reading should mask something here: \(src)")
            XCTAssertEqual(Redactor().redactMarkup(src, format: .rtf).text, plain.text, src)
        }
    }

    /// Neon review of CHE-498, N1-1: a file with no variant word must read exactly as main, even
    /// when a mask makes one. A custom rule that takes the letters after `\headerr` leaves
    /// `\headerr[CUSTOM]`, which the new reading would take as a destination; its mark then let
    /// the Cookie mask stop the bookmark view, and the key main masks showed.
    /// The second source (Fable review) is the same mask-made word behind `\*`, where only the
    /// flow flag differs; both pin the report counts too, not only the text.
    func testRTFVariantWordAMaskMakesReadsAsMain() {
        for (src, keyHidden) in [
            ("{\\rtf1\\ansi AKIAIOSF" + "ODNN7{\\*\\bkmkend _GoBack}EXAMPLE\\par {\\headerrSECRETVAL Cookie:d=Cookie: }x\\par}", true),
            ("{\\rtf1\\ansi AKIAIOSF" + "ODNN7{\\*\\bkmkend _GoBack}EXAMPLE\\par {\\*\\ftnsepSECRETVAL Cookie:d=Cookie: }x\\par}", false),
        ] {
            XCTAssertFalse(MarkupDecode.hasWordVariants(src), src)
            let r = Redactor(customRules: [Rule(name: "MY.RULE", pattern: "SECRETVAL")])
            var old = r
            old.ledger = Redactor.PlaceholderLedger(input: src, format: .rtf, variants: false)
            let main = old.redactRTF(src, variants: false)
            let got = r.redactMarkup(src, format: .rtf)
            if keyHidden { XCTAssertFalse(got.text.contains("EXAMPLE"), got.text) }
            XCTAssertEqual(got.text, main.text, src)
            XCTAssertEqual(got.report.counts, main.report.counts, src)
        }
    }

    /// Fable review of CHE-498: the no-variant path is main's reading only while the hand-written
    /// regex in ``MarkupDecode/hasWordVariants(_:)`` names every word in
    /// ``MarkupDecode/wordVariantDestinations``. A word added to the set alone fails here.
    func testEveryWordVariantIsFoundByTheCheck() {
        for word in MarkupDecode.wordVariantDestinations {
            XCTAssertTrue(MarkupDecode.hasWordVariants("{\\\(word) x}"), word)
            XCTAssertTrue(MarkupDecode.hasWordVariants("{\\\(word)1 x}"), word)
            XCTAssertFalse(MarkupDecode.hasWordVariants("{\\\(word)x y}"), word)
        }
        XCTAssertFalse(MarkupDecode.hasWordVariants("{\\header x}{\\footer y}{\\footnote z}"))
    }

    /// Nothing hidden reads exactly as before: footnote and comment text with formatting inside,
    /// and no key, leave the output unchanged.
    func testRTFFootnoteAndCommentWithoutAKeyStayUnchanged() {
        for src in [
            "{\\rtf1\\ansi {\\footnote see {\\b page} 4}x\\par}",
            "{\\rtf1\\ansi {\\headerr see {\\b page} 4}x\\par {\\ftnsep \\chftnsep}y\\par}",
            "{\\rtf1\\ansi x word{\\*\\atrfstart 0}ing{\\*\\atrfend 0}{\\*\\atnid R}{\\*\\atnauthor R}\\chatn{\\*\\annotation \\pard note}s\\par}",
        ] {
            let r = Redactor().redactMarkup(src, format: .rtf)
            XCTAssertEqual(r.text, src)
            XCTAssertTrue(r.report.counts.isEmpty, "\(r.report.counts)")
        }
    }

    /// After main's RTF split views (CHE-434, #212) met these reader views: a footnote or comment
    /// with a key in it and a bookmark (Word's `_GoBack`) made the bookmark reader view win the
    /// first pass, so the split views' second run fell back to that view and showed a key split
    /// around a comment or footnote that main masks. Fuzz inputs; each piece listed is one main
    /// hides, and none may show.
    func testRTFReaderViewsKeepTheSplitViewMasks() {
        let cases: [(String, [String])] = [
            ("{\\rtf1\\ansi {\\b x}{\\b  }{\\*\\bkmkend IOSF x}AKIA{\\footnote AKIAODNN7EXAMPLE{\\i IOSF}}\\par}",
             ["AKIA", "ODNN", "7EXAMPLE"]),
            ("{\\rtf1\\ansi {\\*\\bkmkstart x ODNN}AKIA{\\footnote AKIAIOSFAKIAIOSF{\\i ODNN}}ODNN7EXAMPLE{\\b  }\\par}",
             ["AKIA", "IOSF"]),
            ("{\\rtf1\\ansi {\\footnote AKIAIOSFAKIAIOSF{\\i AKIA}}x{\\*\\bkmkstart _GoBack}{\\*\\bkmkend _GoBack}{\\*\\bkmkend ODNN7EXAMPLE}\\par}",
             ["AKIA", "IOSF", "ODNN", "7EXAMPLE"]),
            ("{\\rtf1\\ansi {\\b x}{\\b ODNN7EXAMPLE}{\\*\\bkmkstart _GoBack}{\\*\\bkmkend _GoBack}IOSF{\\footnote AKIAIOSFAKIAIOSF{\\i IOSF}}AKIA\\par}",
             ["IOSF", "ODNN", "7EXAMPLE"]),
            ("{\\rtf1\\ansi {\\*\\bkmkend IOSFAKIAIOSF}{\\*\\bkmkstart AKIAAKIAIOSF}{\\footnote AKIAODNN7EXAMPLE{\\i AKIA}}AKIA{\\*\\bkmkstart ODNN7EXAMPLEODNN}AKIA\\par}",
             ["ODNN", "7EXAMPLE"]),
            ("{\\rtf1\\ansi AKIAODNN7EXAMPLE{\\*\\annotation \\pard ODNN{\\b IOSF}}{\\*\\bkmkstart AKIAIOSFODNN7EXAMPLE AKIAIOSF}{\\*\\bkmkstart _GoBack}{\\*\\bkmkend _GoBack}AKIA\\par}",
             ["ODNN", "7EXAMPLE"]),
            ("{\\rtf1\\ansi {\\*\\annotation \\pard AKIAIOSF{\\b AKIA}}{\\*\\bkmkstart _GoBack}{\\*\\bkmkend _GoBack}AKIAIOSF{\\*\\annotation \\pard AKIAIOSF{\\b ODNN7EXAMPLE}}{\\*\\annotation \\pard x{\\b x}}\\par}",
             ["AKIA", "IOSF", "ODNN", "7EXAMPLE"]),
            ("{\\rtf1\\ansi {\\footnote AKIAIOSFAKIAIOSF{\\i IOSF}}{\\*\\bkmkstart _GoBack}{\\*\\bkmkend _GoBack}{\\footnote AKIAIOSFAKIA{\\i AKIAIOSF}}{\\b AKIAIOSF}{\\*\\annotation \\pard ODNN7EXAMPLE{\\b IOSF}}{\\*\\bkmkstart _GoBack}{\\*\\bkmkend _GoBack}{\\*\\bkmkstart _GoBack}{\\*\\bkmkend _GoBack}{\\*\\annotation \\pard ODNN{\\b AKIA}}\\par}",
             ["7EXAMPLE"]),
            // The joined view glues shown words into one run here (`1ODNNODNNxAKIAIOSF`).
            ("{\\rtf1\\ansi \\par {\\*\\atrfstart 1}AKIAIOSFODNN7EXAMPLE{\\*\\atrfend 1}{\\b ODNN}{\\*\\annotation \\pard ODNN{\\b x}}{\\*\\bkmkend AKIAIOSF}{\\footnote AKIAODNN{\\i ODNN7EXAMPLE}}{\\*\\bkmkstart _GoBack}{\\*\\bkmkend _GoBack}{\\*\\bkmkstart xODNN7EXAMPLE}\\par}",
             ["7EXAMPLE"]),
        ]
        for (src, hidden) in cases {
            let out = Redactor().redactMarkup(src, format: .rtf).text
            for piece in hidden { XCTAssertFalse(out.contains(piece), "shows \(piece): \(src) -> \(out)") }
        }
    }

    /// Neon review of int-rtf-glued: a pair the split views join masks only the stretch that
    /// crosses the meeting (N1-1, N1-2), and a split view that masks a key wins even when the
    /// text before it held bracketed text the output drops (N1-4). None of these may leak.
    func testSplitViewsNeverUnmaskOrDropAKey() {
        func noLeak(_ src: String, _ f: MarkupDecode.Format, _ leak: String, file: StaticString = #filePath, line: UInt = #line) {
            let out = Redactor().redactMarkup(src, format: f).text
            XCTAssertFalse(out.contains(leak), "leaks \(leak): \(src) -> \(out)", file: file, line: line)
        }
        // N1-1: a bookmark-split key the views masked stays masked when a pair beside it is joined.
        noLeak("{\\rtf1\\ansi \\'41KIAIOSFODNN7EXAMP1E x AKIA{\\*\\bkmkstart :hello world \\'41KIAIOSFODNN7EXAMP2E}"
               + "{\\*\\bkmkend _GoBack}IOSF\(Self.body)\\par ID{\\b AKIA}IOSF\(Self.body)\\par ID{\\b AKIA}IOSF\(Self.body)\\par}",
               .rtf, "IOSF\(Self.body)")
        // N1-2: a glued key beside a secret the views already masked is still found.
        noLeak("{\\rtf1\\ansi ID{\\b AKIAIOSFODNN7EXA}MPLE jane.doe@exam\nple.com\\par}", .rtf, "IOSFODNN7EXA")
        noLeak("{\\rtf1\\ansi ID{\\b AKIAIOSFODNN7EXA}MPLE, \\'41KIAIOSFODNN7EXAMP2E\\par}", .rtf, "IOSFODNN7EXA")
        noLeak("<p><span>ID</span><b>AKIAIOSFODNN7EXA</b>MPLE jane.doe@example.com</p>", .markup, "IOSFODNN7EXA")
        // N1-4: bracketed text the split views' output drops does not hold back their masks.
        noLeak("{\\rtf1\\ansi \\uc3\\u65[1] ID{\\b AKIA}IOSF\(Self.body)\\par}", .rtf, Self.body)
        noLeak("<!-- [1] [2] --><p><span>ID</span>AKIA<b></b>IOSF\(Self.body)<span></span>AKIA<b></b>IOSF<b></b>\(Self.body)</p>",
               .markup, Self.body)
        // A word with an escaped letter beside a destination (an escaped é in a title) reads whole
        // only in the separated view; the backstop must count it as shown (Fable review).
        noLeak("{\\rtf1\\ansi{\\info{\\title Caf\\'e9}{\\author Ren\\'e9 Dupont}} ID{\\b AKIA}IOSF\(Self.body)\\par}", .rtf, "IOSF\(Self.body)")
        // An edit that writes a quote back as `&quot;` is not a new word (Fable review).
        noLeak("<p><span>ID</span>AKIA<b></b>IOSF\(Self.body)\" is the key</p>", .markup, "IOSF\(Self.body)")
        // When the split views' result is another kind of text than the first run's output (the
        // source with its tags, or the separated view where the output is the joined one), its
        // words are still words that text showed (Fable review): `span`, `Report` and `Summary`.
        noLeak("<p>AKIA<b></b>IOSFODNN7EXAMPLE</p><p><span>ID</span>AKIA<b></b>IOSFODNN7EXAMPLE</p>", .markup, "IOSFODNN7EXAMPLE")
        noLeak("{\\rtf1\\ansi{\\info{\\title Report}}Summary {\\*\\fldinst AKIA}IOSFODNN7EXAMPLE\\par ID{\\b AKIA}IOSFODNN7EXAMPLE\\par}",
               .rtf, "IOSFODNN7EXAMPLE")
        // Text masked elsewhere in the file (an email holding `span`, a name next to it, a word
        // ending like a masked key) does not hold back a word of the source (Fable review).
        noLeak("<p>jane@spanish.io</p><p>AKIA<b></b>IOSFODNN7EXAMPLE</p><p><span>ID</span>AKIA<b></b>IOSFODNN7EXAMPLE</p>",
               .markup, "IOSFODNN7EXAMPLE")
        noLeak("{\\rtf1\\ansi{\\info{\\author John Smith}}Dear john.smith@corp.com {\\*\\fldinst AKIA}IOSFODNN7EXAMPLE\\par ID{\\b AKIA}IOSFODNN7EXAMPLE\\par}",
               .rtf, "IOSFODNN7EXAMPLE")
        noLeak("{\\rtf1\\ansi{\\info{\\title SAMPLE}}Summary {\\*\\fldinst AKIA}IOSFODNN7EXAMPLE\\par ID{\\b AKIA}IOSFODNN7EXAMPLE\\par}",
               .rtf, "IOSFODNN7EXAMPLE")
        // A glued key that starts right at the meeting, ahead of a longer secret an earlier view
        // masked, is the piece the shown check looks for (Fable review).
        noLeak("{\\rtf1\\ansi ID{\\b AKIAIOSFODNN7EXAMPLE,j\\'61ne.doe@example.org.uk}\\par}", .rtf, "IOSFODNN7EXAMPLE")
        let near = Redactor.splitPairEdit(Array("IDAKIAIOSF\(Self.body),jane.doe@example.org.uk".unicodeScalars),
                                          Array("ID[AWS_KEY],[EMAIL]".unicodeScalars), cutAt: 2)
        XCTAssertEqual(String(String.UnicodeScalarView(near.piece)), "AKIAIOSF")
        // Words of the source count only when they hold nothing a view masked: a piece of a masked
        // key that an edit left showing fails, though the source spells it.
        XCTAssertFalse(Redactor.showsNothingMasked("IOSF\(Self.body) x", before: ["[AWS_KEY] x"],
                                                   source: ["AKIA IOSF\(Self.body) x"],
                                                   hidden: [Array("AKIAIOSF\(Self.body)".unicodeScalars)]))
        XCTAssertTrue(Redactor.showsNothingMasked("span x [AWS_KEY]", before: ["[AWS_KEY] x"],
                                                  source: ["<span>x</span> AKIA IOSF\(Self.body)"],
                                                  hidden: [Array("AKIAIOSF\(Self.body)".unicodeScalars)]))
    }

    /// Claude bot review of #212: a split edit the backstop rejects costs only its own mask. A
    /// token a later view masked whole (`ghp_user` with a key glued on) used to make the backstop
    /// drop every split edit in the file, so an unrelated glued key showed again.
    func testRejectedSplitEditKeepsTheOtherMasks() {
        let cases: [(String, MarkupDecode.Format)] = [
            ("{\\rtf1\\ansi ghp_user{\\b AKIA}IOSF\(Self.body)\\par ID{\\b AKIA}IOSF\(Self.body)\\par}", .rtf),
            ("<p>ghp_user<i>AKIA</i>IOSF\(Self.body)</p>\n<p><span>ID</span>AKIA<b></b>IOSF\(Self.body)</p>", .markup),
        ]
        for (src, format) in cases {
            let out = Redactor().redactMarkup(src, format: format).text
            XCTAssertFalse(out.contains("IOSF\(Self.body)"), "leaks in \(format): \(out)")
            // The token the later view masked whole stays masked: no piece of it comes back.
            XCTAssertFalse(out.contains("user"), "unmasks in \(format): \(out)")
            XCTAssertTrue(out.contains("[AWS_KEY]"), "no key mask in \(format): \(out)")
        }
        // In HTML a tag stands between a pair and the word before it, so each pair's own check reads
        // that word alone, as the final check does (second review of #212). A pair whose neighbour
        // sits in a stretch a later view masked whole is dropped on its own...
        let one = "<p><span>Jones</span>AKIA<b></b>IOSF\(Self.body) ok</p>\n<p><span>Smith</span>ghp_<b></b>IOSF\(Self.body)more</p>"
        var out = Redactor().redactMarkup(one, format: .markup).text
        XCTAssertFalse(out.contains("AKIAIOSF"), "unmasks the first key: \(out)")
        XCTAssertTrue(out.contains("[AWS_KEY]") && out.contains("[TOKEN]"), "masks lost: \(out)")
        // ...but the backstop reads words file-wide: when that word also stands next to the other
        // pair, every pair fails and the file keeps the views' output, which still masks the token
        // (documented in CHANGELOG as not covered).
        let twice = one.replacingOccurrences(of: "Jones", with: "Smith")
        out = Redactor().redactMarkup(twice, format: .markup).text
        XCTAssertTrue(out.contains("[TOKEN]") && !out.contains("IOSF\(Self.body)more"), "unmasks the token: \(out)")
        // Each edit is checked on its own only after the whole result fails, and in about the time
        // the views take, with many pairs to reject.
        let many: [(String, String, String, MarkupDecode.Format)] = [
            ("{\\rtf1\\ansi ", "ghp_user{\\b AKIA}IOSF\(Self.body)\\par ",
             "ID{\\b AKIA}IOSF\(Self.body)\\par}", .rtf),
            ("", "<p>ghp_user<i>AKIA</i>IOSF\(Self.body)</p>\n",
             "<p><span>ID</span>AKIA<b></b>IOSF\(Self.body)</p>", .markup),
        ]
        let r = Redactor()   // built once, outside the timed call: a fixed cost would hide growth
        for (start, unit, end, format) in many {
            assertLinear("rejected pairs in \(format)", repeats: 2_000) { n in
                let src = start + String(repeating: unit, count: n) + end
                var out = ""
                let t = seconds { out = r.redactMarkup(src, format: format).text }
                XCTAssertFalse(out.contains("IDAKIA"), "leaks in \(format)")
                return t
            }
        }
    }

    // MARK: - CHE-623: the count correction never changes what is masked

    /// Fable review of the first CHE-623 fix: in markup and RTF mode a take-back made inside
    /// the end step dropped GITHUB_PAT's count to zero before the call's
    /// ``Redactor/PlaceholderLedger`` read the counts, so it never recorded the name as placed; a
    /// later view pass then read line 2's `[GITHUB_PAT]` as typed, dropped the padded-tail hit
    /// and showed the tail, which main masks. The correction now runs after the ledger has read
    /// main's counts. The text must equal main's; the counts are CHE-623's (main counted
    /// BEARER 3 and GITHUB_PAT 1 here).
    func testAbsorbedTakeBackStillRecordsThePlacedName() {
        let m = GoldenTests.joinMarker
        let pat = GoldenTests.assemble("gh" + m + "p_aB3dE6gH9jK2mN5pQ8sT" + m + "1vW4yZ7bC0eF3hI6k")
        let tail = GoldenTests.assemble("9f8e7d6c5b" + m + "4a3f2e1d0c")
        let line1 = "Authorization: Bearer xy-\(pat)==\(pat)=.\(pat)\u{200B}more"
        let markup = Redactor().redactMarkup(line1 + "\nBearer &#91;GITHUB_PAT&#93;==" + tail, format: .markup)
        XCTAssertEqual(markup.text, "Authorization: [BEARER]\nBearer [GITHUB_PAT][BEARER]")
        XCTAssertFalse(markup.text.contains(tail) || markup.text.contains(pat), markup.text)
        XCTAssertEqual(markup.report.counts, ["BEARER": 2])
        let rtf = Redactor().redactMarkup("{\\rtf1\\ansi " + line1 + "\\par Bearer \\'5bGITHUB_PAT\\'5d==" + tail + "\\par}",
                                          format: .rtf)
        XCTAssertEqual(rtf.text, "Authorization: [BEARER] Bearer [GITHUB_PAT][BEARER]\n")
        XCTAssertFalse(rtf.text.contains(tail) || rtf.text.contains(pat), rtf.text)
        XCTAssertEqual(rtf.report.counts, ["BEARER": 2])
    }
}
