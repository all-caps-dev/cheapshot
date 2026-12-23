// Swift. Differential tests: the live `MarkupDecode` views against main's frozen copy
// (`MarkupDecodeMainE59E3E2`).
//
// CHE-289 changes only how far the views look for a closer (`-->`, `--!>`, a tag's `>`, an RTF
// group's `}`), so a missing one is known after one scan instead of one per opener. Every view
// must come out *equal* to main's: redaction runs on these views, and a view that changed could
// change what gets masked.
//
// Seeded, so a failure reproduces. 20,000 strings per test by default (a few seconds in debug);
// 200,000 with CHEAPSHOT_LARGE_FUZZ=1 (the repo's switch for the big runs).
import XCTest
@testable import CheapshotPortable

final class MarkupDecodeDifferentialTests: XCTestCase {
    private static var count: Int { ProcessInfo.processInfo.environment["CHEAPSHOT_LARGE_FUZZ"] == "1" ? 200_000 : 20_000 }

    /// SplitMix64: small, fast and the same on every platform, so a seed names one string set.
    struct Rng {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        /// 0 ..< n.
        mutating func int(_ n: Int) -> Int { Int(next() % UInt64(n)) }
    }

    /// A string of 0 to 59 pieces drawn from `pieces`.
    static func string(_ rng: inout Rng, _ pieces: [String]) -> String {
        var s = ""
        for _ in 0..<rng.int(60) { s += pieces[rng.int(pieces.count)] }
        return s
    }

    /// Comment, CDATA and tag openers and closers, quotes after `=` and elsewhere, every space
    /// the tag scanner skips after `=` (space, tab, newline, CR, form feed), references, and text,
    /// so unclosed and closed openers, quotes holding `>` and quoted markup all occur.
    static let markupPieces = [
        "<!--", "-->", "--!>", "<!-->", "<!--->", "-", "--", "!", "<![CDATA[", "]]>", "<", ">",
        "<a", "<b ", "<div", "</p>", "<span ", "<?", "</", "=", "=\"", "='", "\"", "'", " ",
        "\n", "\t", "\r", "\u{0C}", "x", "AK", "IA", "&#65;", "&lt;", "&amp;", "&#x3c;b&gt;", " title=\"<b>k</b>\"",
    ]

    /// Group braces, \uN with and without a fallback count, control words and symbols, \bin, and
    /// a long run, so fallback groups land on both sides of the 256-character limit.
    static let rtfPieces = [
        "{", "}", "\\u65", "\\u-3", "\\u55357", "\\u56832", "\\uc0", "\\uc1", "\\uc2", " ", "?",
        "\\", "\\\\", "\\{", "\\}", "\\'41", "\\'9", "\\b", "\\b0", "\\*", "{\\*", "\\fonttbl",
        "\\par", "\\tab", "\\-", "\\~", "\\bin2", "x", "AK", "\n", "\r",
        String(repeating: "y", count: 100), String(repeating: "\\b", count: 40),
    ]

    func testRenderedTextMatchesMain() {
        var rng = Rng(state: 0xC4E2_8901)
        for n in 0..<Self.count {
            let s = Self.string(&rng, Self.markupPieces)
            // CHE-841: the view's line ends are folded to LF, as `LineEnds.lf` folds text; the
            // pieces hold a raw `\r`, so main's view is compared folded the same way.
            XCTAssertEqual(MarkupDecode.renderedText(s), LineEnds.lf(MarkupDecodeMainE59E3E2.renderedText(s)), "#\(n): \(s.debugDescription)")
            let mark = MarkupDecode.viewBreak
            XCTAssertEqual(MarkupDecode.renderedText(s, separated: true, breakMark: mark),
                           LineEnds.lf(MarkupDecodeMainE59E3E2.renderedText(s, separated: true, breakMark: mark)), "#\(n): \(s.debugDescription)")
        }
    }

    func testRTFTextMatchesMain() {
        var rng = Rng(state: 0xC4E2_8902)
        for n in 0..<Self.count {
            let s = Self.string(&rng, Self.rtfPieces)
            XCTAssertEqual(MarkupDecode.rtfText(s), MarkupDecodeMainE59E3E2.rtfText(s), "#\(n): \(s.debugDescription)")
            let mark = MarkupDecode.viewBreak
            XCTAssertEqual(MarkupDecode.rtfText(s, separated: true, breakMark: mark),
                           MarkupDecodeMainE59E3E2.rtfText(s, separated: true, breakMark: mark), "#\(n): \(s.debugDescription)")
        }
    }

    /// Nested groups after `\uN`, where the live view keeps each group's fallback answer and
    /// main works it out again on every read: the same text, plain and separated. Every nest of
    /// 1 to 12 levels with a short or a long innermost group, then seeded strings of up to 12
    /// pieces that are mostly `{`, `\uN` and `}`, closed at the end so the groups nest. Short
    /// on purpose: main's cost doubles with each level.
    func testRTFNestedFallbackGroupsMatchMain() {
        func same(_ s: String, _ note: String) {
            XCTAssertEqual(MarkupDecode.rtfText(s), MarkupDecodeMainE59E3E2.rtfText(s), note)
            let mark = MarkupDecode.viewBreak
            XCTAssertEqual(MarkupDecode.rtfText(s, separated: true, breakMark: mark),
                           MarkupDecodeMainE59E3E2.rtfText(s, separated: true, breakMark: mark), note)
        }
        for depth in 1...12 {
            for inner in ["{ab}", "{?}", "{}", "{\\b ?}", "{\\u66?}", "?", "ab"] {
                for open in ["{\\u65", "{\\uc2\\u65", "{\\u65 x"] {
                    let s = "{\\rtf1 " + String(repeating: open, count: depth) + inner + String(repeating: "}", count: depth) + "KIA}"
                    same(s, "depth \(depth), \(open) ... \(inner)")
                }
            }
        }
        let pieces = ["{", "{", "{", "\\u65", "\\u65", "\\u65", "}", "}", "?", "ab", "\\uc0", "\\uc2", "\\'41", "\\b", " ", "{\\*", "\\}"]
        var rng = Rng(state: 0xC4E2_8907)
        for n in 0..<5_000 {
            var s = "{\\rtf1 "
            var open = 0
            for _ in 0..<rng.int(13) {
                let piece = pieces[rng.int(pieces.count)]
                s += piece
                if piece.hasPrefix("{") { open += 1 }
            }
            s += String(repeating: "}", count: open) + "}"
            same(s, "#\(n): \(s.debugDescription)")
        }
    }

    /// A fallback group exactly at, under and over the 256-character limit (braces counted).
    /// Each group shows at most one character, so it goes whole only when it closes within the
    /// limit: plain, ending on a shown `?`, ending on an escaped `\}`, and a lone backslash with
    /// nothing to close it.
    func testRTFFallbackGroupAtTheLimitMatchesMain() {
        for length in 248...262 {
            for (open, close) in [("{", "}"), ("{", "?}"), ("{", "\\}}"), ("{\\*", "\\")] {
                // Control words show nothing; "\\b " (three characters) fixes an odd remainder.
                var need = length - open.unicodeScalars.count - close.unicodeScalars.count
                var inner = ""
                if need % 2 == 1 { inner = "\\b "; need -= 3 }
                inner += String(repeating: "\\b", count: need / 2)
                let group = open + inner + close
                XCTAssertEqual(group.unicodeScalars.count, length)
                let s = "{\\rtf1 \\u65" + group + "KIA}"
                XCTAssertEqual(MarkupDecode.rtfText(s), MarkupDecodeMainE59E3E2.rtfText(s), "length \(length), \(open) ... \(close)")
            }
        }
    }
}
