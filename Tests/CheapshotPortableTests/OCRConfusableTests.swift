import XCTest
@testable import CheapshotPortable

/// CHE-207: small-text OCR misreads a GitHub token prefix (`ghp_` read as `ahp`, `qhp_`, `ghp `),
/// splits the body with a `|`, or swaps a Latin letter for a Cyrillic look-alike. Every line
/// below is a real misread from the OCR banding measurement (g1 runs, 2026-11-30) that left
/// the body in the clear on main. Each must now come out as `[GITHUB_PAT]` with no part of the
/// body left.
///
/// Every fake token is committed with `GoldenTests.joinMarker` inside it and assembled at
/// runtime, so no whole secret-shaped string sits in the file.
final class OCRConfusableTests: XCTestCase {
    private static let m = GoldenTests.joinMarker
    private static func assemble(_ raw: String) -> String { GoldenTests.assemble(raw) }

    /// Swift: (misread token as committed, with the join marker inside the body).
    private static let leakedOnMain: [String] = [
        "qhp_Fake2FTqDq" + m + "W53K6KpxTbKtSqBUak",
        "ahp Fake2HTaPV" + m + "4pptHFTAJXFfzabBXN",
        "ahp Fake2YTazw" + m + "nwzVNWRhtcY9GCJPVn",
        "qhp_Fake2sTqRB" + m + "9ADRPp9RDvSsSStHzM",
        "ahp Fake2tTge2" + m + "vXTC9uGe9tQv4aaHc9",
        "ghp Fake2tTge2" + m + "vXTC9uGe9tQv4aaHc9",
        "ghp Fake2uTqb9" + m + "fugyah6u59NfySJHwx",
        "qhp_Fake36TqAe" + m + "eGcUZsUUc66q9nA6KS",
        "ghp_Fake3ETqFE" + m + "pСTgN7drMQCT5qZumJ",   // Cyrillic С
        "ghp_FakeЗаTqAS" + m + "gAUCaaJMXc2zmNsnEU",   // Cyrillic З and а
        "ghp Fake3xTazU" + m + "MVhAFunmepnGQkZQzT",
        "ahp Fake45TaDN" + m + "xamrrvbeWtyQmnYWp2",
        "qhp_Fake4nTgdJ" + m + "Vf3b3hTagaYD7hY239",
        "ahp Fake62TaNJ" + m + "nZRnwwinMXkWnwwwAK",
        "ahp Fake6iTa6Y" + m + "KZeFaStaeDKK8tv9PU",
        "ahp Fake8WTav7" + m + "F9dWf8|DsaK4ugskf7",   // `|` read inside the body
    ]

    func testMeasuredMisreadsAreRedacted() {
        for raw in Self.leakedOnMain {
            let token = Self.assemble(raw)
            let out = Redactor().redact("token \(token) for the build").text
            XCTAssertEqual(out, "token [GITHUB_PAT] for the build", "misread \(token.debugDescription)")
        }
    }

    /// The other separators the card lists: `_` dropped, `_` read as a space, or as ` _ `.
    func testSeparatorVariants() {
        let body = Self.assemble("Fake9QTqbZ" + Self.m + "xY7wPpL2mNcRtV")
        for sep in ["", " ", "  ", "_ ", " _", " _ "] {
            for prefix in ["ghp", "ahp", "qhp", "chp", "dhp", "gnp", "ghs", "qho"] {
                let line = "token \(prefix)\(sep)\(body) for the build"
                XCTAssertEqual(Redactor().redact(line).text, "token [GITHUB_PAT] for the build",
                               "prefix \(prefix.debugDescription) separator \(sep.debugDescription)")
            }
        }
    }

    /// `t` read as `+` inside the body: the whole run goes, as TOKEN took it on main, with no
    /// `+...` tail left behind. A body that runs on with `-` or `.` and more characters is left
    /// to TOKEN, which takes all of it; a sentence-ending `.` does not stop the match.
    func testBodyWithPlusOrTrailingPunctuationLeavesNoTail() {
        let plus = Self.assemble("ghp Fake2KTaGTaY" + Self.m + "aSBAPdTT+CYr3tAf")
        XCTAssertEqual(Redactor().redact("token \(plus) for the build").text, "token [GITHUB_PAT] for the build")
        let body = Self.assemble("Fake9QTqbZ" + Self.m + "xY7wPpL2mNcRtV")
        XCTAssertEqual(Redactor().redact("token ahp \(body).").text, "token [GITHUB_PAT].")
        let dashed = Redactor().redact("token ahp \(body)-tail9X").text
        XCTAssertFalse(dashed.contains("tail9X"), dashed)
        XCTAssertFalse(dashed.contains("xY7wPp"), dashed)
    }

    /// The exact-prefix rule is unchanged: a well-read token keeps its label and output.
    func testWellReadTokenUnchanged() {
        let token = Self.assemble("ghp_ABCDEFGHIJ" + Self.m + "KLMNOPQRSTUVWXYZ0123456789")
        XCTAssertEqual(Redactor().redact("GITHUB_TOKEN=\(token)").text, "GITHUB_TOKEN=[GITHUB_PAT]")
        XCTAssertEqual(Redactor().redact("token \(token) done").text, "token [GITHUB_PAT] done")
    }

    /// False-positive controls: a look-alike prefix before an ordinary word, a lowercase run, a
    /// short body, or a prefix glued to the end of a longer word stays as it is.
    func testLookAlikePrefixWithoutTokenBodyIsLeftAlone() {
        let lines = [
            "the chr function returns a character",
            "ahs internationalizationsupport is lowercase only",
            "chp ConfigurationManagerFactory has no digit",
            "dhs ABCDEFGHIJKLMNOPQRSTU2 has no lowercase",
            "ghp short1Ab is short",
            "the photo shows Dhs 120 at the exchange",
            "chr(65) + ord('a') in Python",
        ]
        for line in lines {
            XCTAssertEqual(Redactor().redact(line).text, line, "should be left alone: \(line.debugDescription)")
        }
    }

    /// Pre-push review of CHE-207: the look-alike rule may not start inside another secret's
    /// run (after `.`, `-`, `+`, `|`, `/`, `=`, `~`), cut a value that SECRET would take whole, or take an
    /// ordinary identifier or path. Each output is main's.
    func testDoesNotCutOtherSecretsOrIdentifiers() {
        let cases: [(String, String)] = [
            (Self.assemble("eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJhbGljZSJ9.dnsAb3dEf9GhJk2LmN" + Self.m + "pQ7rStUv4WxYz8aBcD"), "[JWT]"),
            (Self.assemble("sk-proj-Ab12Cd34Ef-chsAb3dEf9" + Self.m + "GhJk2LmNpQ7rStUv"), "[OPENAI_KEY]"),
            (Self.assemble("password=chrome2024SuperSec" + Self.m + "retPassw0rd!Tr0ub4dor#3"), "password=[SECRET]"),
            ("let chunkedTransferEncodingHttp2 = true", "let chunkedTransferEncodingHttp2 = true"),
            ("chromeExtensionManifestV3Loader()", "chromeExtensionManifestV3Loader()"),
            ("answerIncomingCallWithH264Video", "answerIncomingCallWithH264Video"),
            ("dnsResolverConfigurationV2Handler", "dnsResolverConfigurationV2Handler"),
            // Claude bot review of PR 110: a start after `/` or `=` split a TOKEN run.
            (Self.assemble("AbC9xYz/ahpQ7rStUv" + Self.m + "4WxYz8aBcDeFgH"), "[TOKEN]"),
            (Self.assemble("key: Xy9Ab/chsAb3dEf9" + Self.m + "GhJk2LmNpQ7rStUv"), "key: [TOKEN]"),
            (Self.assemble("Ab12=chsAb3dEf9GhJk" + Self.m + "2LmNpQ7rStUv"), "[TOKEN]"),
            (Self.assemble("x9Kq=/dhsAb3dEf9GhJk" + Self.m + "2LmNpQ7rStUv"), "[TOKEN]"),
            (Self.assemble("MIIEvQIBADANBgkqhkiG9w0BAQEFAASC/ahpAb3dEf9" + Self.m + "GhJk2LmNpQ7rStUv"), "[TOKEN]"),
            // Second Claude bot review: a start after `~` split an Azure client secret.
            (Self.assemble("abc8Q~ahpQ7rStUv4WxY" + Self.m + "z8aBcDeFgHjK2LmN3pQ"), "[AZURE_CLIENT_SECRET]"),
        ]
        for (input, want) in cases {
            XCTAssertEqual(Redactor().redact(input).text, want, "input \(input.debugDescription)")
        }
        let path = Redactor().redact("target/x86_64-unknown-linux-gnu/release/build/MyCrate1").text
        XCTAssertFalse(path.contains("GITHUB_PAT"), path)
    }

    /// The rule is linear on a crafted long line: four times the input takes about four times as
    /// long, where a quadratic scan would take about sixteen (the CookieChain bound of 8). The two
    /// sizes take turns, so a busy moment slows both, and each keeps its fastest of up to 200 tries.
    /// After three tries a two-second cap applies, so a quadratic rule fails in minutes, not hours.
    /// DispatchTime, not Date: a wall clock stepped backward would give a negative fastest try.
    func testLookAlikeRuleIsLinear() {
        let rule = Rule.builtin.filter { $0.name == "GITHUB_PAT" }[1]
        let regex = try! NSRegularExpression(pattern: rule.pattern, options: rule.options)
        func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }
        func time(_ s: String) -> Double {
            let t0 = now()
            _ = regex.matches(in: s, range: NSRange(s.startIndex..., in: s))
            return now() - t0
        }
        for unit in ["/chp", "+chp", "|chp", "=chp", "\u{0430}chp", "-chp", ".chp"] {
            let shortLine = String(repeating: unit, count: 4_000) + "_"
            let longLine = String(repeating: unit, count: 16_000) + "_"
            var small = Double.infinity, large = Double.infinity
            let start = now()
            for n in 0..<200 where n < 3 || now() - start < 2 {
                small = min(small, time(shortLine))
                large = min(large, time(longLine))
            }
            XCTAssertLessThan(large / max(small, 1e-6), 8, "unit \(unit.debugDescription): 4x input time ratio")
        }
    }

    // MARK: - CHE-809: fold confusable Cyrillic inside otherwise-ASCII OCR tokens

    func testFoldMixedASCIICyrillicConfusables() {
        // Cyrillic `е` (U+0435) inside hex client_id, Cyrillic `Т` (U+0422) in `Т3`,
        // Cyrillic `С` (U+0421) in a token body, Cyrillic `о` (U+043E) in a hostname.
        XCTAssertEqual(OCRConfusables.foldMixedASCII("440\u{0435}"), "440e")
        XCTAssertEqual(OCRConfusables.foldMixedASCII("client_id=440\u{0435}9a1b"), "client_id=440e9a1b")
        XCTAssertEqual(OCRConfusables.foldMixedASCII("\u{0422}3"), "T3")
        XCTAssertEqual(OCRConfusables.foldMixedASCII("\u{201C}440\u{0435}\u{201D}"), "\u{201C}440e\u{201D}")
        XCTAssertEqual(OCRConfusables.foldMixedASCII("pve-l\u{043E}m"), "pve-lom")
        XCTAssertEqual(OCRConfusables.foldMixedASCII("ghp_Fake3ETqFEp\u{0421}TgN7"), "ghp_Fake3ETqFEpCTgN7")
    }

    func testFoldMixedASCIILeavesGenuineCyrillicAndAccentedLatinAlone() {
        let untouched = [
            "",
            "plain ASCII 12345",
            "\u{041F}\u{0440}\u{0438}\u{0432}\u{0435}\u{0442} \u{043C}\u{0438}\u{0440}", // Привет мир
            "\u{041E}\u{0411}\u{041E}\u{041B}\u{041E}",                                     // ОБОЛО
            "\u{0421}\u{0430}\u{0440}\u{0430}\u{0442}\u{043E}\u{0432}-2026",               // Саратов-2026
            "3\u{0434}",                                                                    // 3д (non-homoglyph Cyrillic)
            "caf\u{00E9} na\u{00EF}ve \u{00FC}ber123",
            "foo\u{0435}\u{0308}",                                                          // NFD Cyrillic ё
        ]
        for s in untouched {
            XCTAssertEqual(OCRConfusables.foldMixedASCII(s), s, s.debugDescription)
        }
    }

    func testFoldMixedASCIIPreservesScalarCount() {
        let mixed = "client_id=440\u{0435}9a1b \u{0422}3 host=pve-\u{0441}1"
        let folded = OCRConfusables.foldMixedASCII(mixed)
        XCTAssertEqual(folded, "client_id=440e9a1b T3 host=pve-c1")
        XCTAssertEqual(folded.unicodeScalars.count, mixed.unicodeScalars.count)
    }
}
