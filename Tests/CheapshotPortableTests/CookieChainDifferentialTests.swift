// Swift. Differential fuzz for the Cookie rule (CHE-146, CHE-151, CHE-175, CHE-176 to CHE-178,
// CHE-180, CHE-181, CHE-146 item 4b): the live `CookieChain` against frozen verbatim copies
// (Frozen/): `CookieChainMainAF48CE4`, main at af48ce4 (after #112, so with CHE-180 and CHE-181's
// 13g and 13h), which every fuzz test checks, and `CookieChainMainB86E4E0`, main at b86e4e0 (with
// rule 15), which the JSON test checks too. The attached-flag tests check main deea99e, after CHE-402.
// (Main at ce8487d and at 85b3121 were oracles too. Their copies were removed after a one-time run
// found that af48ce4 hides everything they hid, on every corpus here at the large size.)
// Rule 10b (a cue kept inside an accepted head reads its own value), rule 13 (loose pairs, with 13g
// in every region and 13h), rule 14 (curl flags and call arguments) and rule 15 (JSON values) are all
// unioned with main's reading, so the live scanner should hide everything a copy hid by construction;
// this file is the tripwire that proves it on seeded input.
//
// A loss is any of: a frozen copy's range the live ranges do not cover (for `scannerRanges` and
// for `ranges(in:)`), a live output that is not sorted, disjoint, non-empty and free of line
// breaks, or text a frozen copy's whole redactor hid that the live redactor shows. Zero are allowed.
// Each run must also widen some strings, so it cannot pass by testing nothing.
//
// 60,000 strings per fuzz test by default (40,000 for the JSON test, which checks af48ce4
// and b86e4e0); 400,000 with CHEAPSHOT_LARGE_FUZZ=1 (the size PR #72's review used).
// Each loop runs on several cores (Sharded.swift): the same seed, the same strings, each checked once.
// Floor of 6 in two places, so CI fails when this suite stops running: on macOS in
// scripts/check-redact-portable-tests.sh (CHE-204), and on Windows in windows-weekly.yml's windows-cookie-fuzz
// job through scripts/run-slow-suite.sh (CHE-251), since that script leaves it out on Windows.
// Rename the suite in both. scripts/check-redaction-tests.sh names CookieChainTests exactly and skips it.
import XCTest
@testable import CheapshotPortable

final class CookieChainDifferentialTests: XCTestCase {
    private static let m = GoldenTests.joinMarker
    private static func assemble(_ raw: String) -> String { GoldenTests.assemble(raw) }

    /// Swift: the Cookie rule, whose late hits each frozen copy swaps in. Found by its pattern:
    /// since CHE-605 the plain BEARER rule has late hits too, and it keeps its own.
    private static func isCookieRule(_ r: Rule) -> Bool {
        r.lateMatcher != nil && r.pattern == CookieChain.referencePattern
    }

    private static var large: Bool { ProcessInfo.processInfo.environment["CHEAPSHOT_LARGE_FUZZ"] == "1" }

    /// Swift: the builtins with no late hits on the Cookie rule, so only its own regex pass runs. The
    /// repo sweep's "before" side: every line the scanner changes shows up against it.
    private static let regexOnlyRules: [Rule] = Rule.builtin.map { r in
        guard CookieChainDifferentialTests.isCookieRule(r) else { return r }
        return Rule(name: r.name, pattern: r.pattern, options: r.options, validator: r.validator,
                    retryShorter: r.retryShorter, replacesCaptureGroup: r.replacesCaptureGroup,
                    matcher: r.matcher, rescansValues: r.rescansValues, lateMatcher: { _ in [] })
    }

    /// Swift: the builtins with the Cookie rule's late hits read by the frozen copy of main at
    /// af48ce4 (after #112), so `Redactor(rules: baseAFRules)` redacts exactly as that main did.
    private static let baseAFRules: [Rule] = Rule.builtin.map { r in
        guard CookieChainDifferentialTests.isCookieRule(r) else { return r }
        return Rule(name: r.name, pattern: r.pattern, options: r.options, validator: r.validator,
                    retryShorter: r.retryShorter, replacesCaptureGroup: r.replacesCaptureGroup,
                    matcher: r.matcher, rescansValues: r.rescansValues,
                    lateMatcher: { CookieChainMainAF48CE4.scannerRanges(in: $0) })
    }

    /// Swift: the builtins with the Cookie rule's late hits read by the frozen copy of main at
    /// b86e4e0 (after #202, so with rule 15 and CHE-199), so `Redactor(rules: baseB86Rules)`
    /// redacts exactly as that main did.
    private static let baseB86Rules: [Rule] = Rule.builtin.map { r in
        guard CookieChainDifferentialTests.isCookieRule(r) else { return r }
        return Rule(name: r.name, pattern: r.pattern, options: r.options, validator: r.validator,
                    retryShorter: r.retryShorter, replacesCaptureGroup: r.replacesCaptureGroup,
                    matcher: r.matcher, rescansValues: r.rescansValues,
                    lateMatcher: { CookieChainMainB86E4E0.scannerRanges(in: $0) })
    }

    /// Swift: one frozen copy to compare with: its two entry points and its whole redactor.
    private struct Oracle {
        let name: String
        let scan: (String) -> [NSRange]
        let all: (String) -> [NSRange]
        let redactor: Redactor
    }

    /// Swift: main at af48ce4, the copy right before rule 15. Every fuzz test checks it: the JSON test
    /// beside b86e4e0, the others alone (each oracle more on every test costs CI about 2 minutes,
    /// CHE-146 item 4b review).
    private static func newestOracle() -> Oracle {
        Oracle(name: "main af48ce4", scan: { CookieChainMainAF48CE4.scannerRanges(in: $0) },
               all: { CookieChainMainAF48CE4.ranges(in: $0) }, redactor: Redactor(rules: baseAFRules))
    }

    /// Swift: main at b86e4e0, the copy with rule 15 (and 15's JSON pass) in it, so a change to
    /// rule 15 is checked against main's rule 15, not only against the copy before it (#196 bot
    /// review). Only the JSON test checks it.
    private static func rule15Oracle() -> Oracle {
        Oracle(name: "main b86e4e0", scan: { CookieChainMainB86E4E0.scannerRanges(in: $0) },
               all: { CookieChainMainB86E4E0.ranges(in: $0) }, redactor: Redactor(rules: baseB86Rules))
    }

    /// Swift: the builtins with the Cookie rule's late hits read by af48ce4's chain alone: rules 1 to 11
    /// with 10b, and no rule 13 or 14.
    private static let chainOnlyRules: [Rule] = Rule.builtin.map { r in
        guard CookieChainDifferentialTests.isCookieRule(r) else { return r }
        return Rule(name: r.name, pattern: r.pattern, options: r.options, validator: r.validator,
                    retryShorter: r.retryShorter, replacesCaptureGroup: r.replacesCaptureGroup,
                    matcher: r.matcher, rescansValues: r.rescansValues,
                    lateMatcher: { CookieChainMainAF48CE4.chainRanges(in: $0) })
    }

    /// Swift: whether rule 13 or 14 changes the output of `s`: af48ce4 has both and not rule 15, its
    /// chain alone has neither. The fuzz tests ask this of every tenth string, so a generator change
    /// that stops making those shapes fails instead of passing on rule 15's strings alone. (Rule 10b
    /// is part of the chain, so no count covers it by itself.)
    private static func looseRulesFire(_ s: String, af48ce4: Redactor, chainOnly: Redactor) -> Bool {
        af48ce4.redact(s).text != chainOnly.redact(s).text
    }

    /// Swift: the first range of `inner` that no single range of `outer` holds whole, if any.
    private static func uncovered(_ inner: [NSRange], by outer: [NSRange]) -> NSRange? {
        inner.first { w in !outer.contains { $0.location <= w.location && NSMaxRange($0) >= NSMaxRange(w) } }
    }

    /// Swift: what one fuzz run counts.
    private struct Tally {
        var rangesWidened = 0, outputsWidened = 0, losses = 0
        static func + (a: Tally, b: Tally) -> Tally {
            Tally(rangesWidened: a.rangesWidened + b.rangesWidened, outputsWidened: a.outputsWidened + b.outputsWidened,
                  losses: a.losses + b.losses)
        }
    }

    /// Swift: the shards' tallies added up, one per oracle.
    private static func total(_ shards: [[Tally]]) -> [Tally] {
        shards.dropFirst().reduce(shards[0]) { sum, t in zip(sum, t).map { $0 + $1 } }
    }

    /// Swift: the live side of one string, computed once and shared by every oracle (CHE-402).
    /// Before, each oracle recomputed the live scanner, ranges(in:) and the whole live redactor,
    /// so a three-oracle test paid for the live side three times; after #170 slowed the live
    /// chain, that pushed windows-cookie-fuzz past its 45-minute limit. Same strings, same
    /// comparisons: only the repeated work is gone.
    private struct Live {
        let scan: [NSRange], all: [NSRange], text: String
    }

    /// Swift: the live side of `s`, or nil after a shape problem (already reported with XCTFail
    /// and counted as one loss on the first oracle's tally, as the per-oracle check did before it
    /// stopped at the first oracle).
    private static func live(_ s: String, _ i: Int, live: Redactor, token: NSRegularExpression,
                             _ ts: inout [Tally]) -> Live? {
        let liveScan = CookieChain.scannerRanges(in: s), liveAll = CookieChain.ranges(in: s)
        if let p = CookieChainTests.shapeProblem(liveScan, in: s) ?? CookieChainTests.shapeProblem(liveAll, in: s) {
            ts[0].losses += 1; Sharded.report { XCTFail("case \(i): \(p): \(s.debugDescription)") }; return nil
        }
        // The token guard of check 2 below, once per string: it reads only the input.
        if token.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil {
            Sharded.report { XCTFail("case \(i): the input holds a token shape, the comparison would be unsound") }
        }
        return Live(scan: liveScan, all: liveAll, text: live.redact(s).text)
    }

    /// Swift: one string through the live side once, then both checks against every oracle in
    /// order. Returns false after the first loss, so the caller stops there.
    private static func checkAll(_ s: String, _ i: Int, live: Redactor, oracles: [Oracle],
                                 token: NSRegularExpression, _ ts: inout [Tally]) throws -> Bool {
        // One tally per oracle; a mismatch is a caller bug, so fail loudly instead of comparing nothing.
        precondition(ts.count == oracles.count, "checkAll: \(ts.count) tallies for \(oracles.count) oracles")
        // No oracles, nothing to compare (and no tally for live() to count a shape problem on).
        guard !oracles.isEmpty else { return true }
        guard let l = Self.live(s, i, live: live, token: token, &ts) else { return false }
        for k in oracles.indices where try !check(s, i, live: l, oracle: oracles[k], token: token, &ts[k]) { return false }
        return true
    }

    /// Swift: both checks on one string `s` (case `i`) against one oracle, given the live side.
    /// Returns false after a loss (already reported with XCTFail).
    private static func check(_ s: String, _ i: Int, live l: Live, oracle: Oracle,
                              token: NSRegularExpression, _ t: inout Tally) throws -> Bool {
        // Check 1, ranges: the copy's ranges inside the live ones, for both entry points.
        let mainScan = oracle.scan(s), liveScan = l.scan
        let mainAll = oracle.all(s), liveAll = l.all
        if let w = uncovered(mainScan, by: liveScan) {
            t.losses += 1; Sharded.report { XCTFail("case \(i): \(oracle.name) scanner range \(w) not covered by \(liveScan): \(s.debugDescription)") }; return false
        }
        if let w = uncovered(mainAll, by: liveAll) {
            t.losses += 1; Sharded.report { XCTFail("case \(i): \(oracle.name) ranges(in:) \(w) not covered by \(liveAll): \(s.debugDescription)") }; return false
        }
        if liveScan != mainScan { t.rangesWidened += 1 }

        // Check 2, the whole redactor. The method of testLateHitsNeverShowWhatTheRegexPassHid:
        // the live output's literal text, in order, must match main's output around tokens (each
        // token stands for one or more characters of main's output). Sound only if no input holds
        // a token shape (`[NAME]`); the fragments cannot make one (a `[` is followed by `'`, `"`
        // or `{`), and this guard proves it per string.
        // (The token guard runs once per string, in live(_:_:live:token:_:).)
        let a = oracle.redactor.redact(s).text, b = l.text
        if a == b { return true }
        t.outputsWidened += 1
        let nb = b as NSString
        var pattern = "^", last = 0
        for m in token.matches(in: b, range: NSRange(location: 0, length: nb.length)) {
            pattern += NSRegularExpression.escapedPattern(for: nb.substring(with: NSRange(location: last, length: m.range.location - last))) + "(.+?)"
            last = NSMaxRange(m.range)
        }
        pattern += NSRegularExpression.escapedPattern(for: nb.substring(from: last)) + "$"
        let re = try NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators])
        if re.firstMatch(in: a, range: NSRange(location: 0, length: (a as NSString).length)) == nil {
            t.losses += 1
            Sharded.report { XCTFail("case \(i): the live output shows text \(oracle.name) hid\n in:   \(s.debugDescription)\n old:  \(a.debugDescription)\n live: \(b.debugDescription)") }
            return false
        }
        return true
    }

    /// Rule 13's shapes (CHE-146, CHE-151) mixed with the chain's and the late-hit test's
    /// fragments.
    func testNeverLessThanMain() throws {
        // Exactly one builtin is the Cookie rule with late hits, and the swap above reached it.
        XCTAssertEqual(Rule.builtin.filter(Self.isCookieRule).count, 1)
        XCTAssertEqual(Self.baseAFRules.filter(Self.isCookieRule).count, 1)
        let live = Redactor(), oracles = [Self.newestOracle()], chainOnly = Redactor(rules: Self.chainOnlyRules)
        let token = try NSRegularExpression(pattern: #"\[[A-Z0-9_]+\]"#)
        let m = Self.m

        // Values the validator accepts, and short ones it refuses.
        let accepted = [Self.assemble("7f3a9c21d04e" + m + "b85a6f31c2d9"), Self.assemble("0123456789ab" + m + "cdef01234567"),
                        Self.assemble("Zq7Wx9Kp3Lm5" + m + "Nb8Vc2Xy4Rt6"), Self.assemble("411111" + m + " 1111111111"),
                        Self.assemble("a1b2c3" + m + "d4e5f6a7b8"), Self.assemble("Zq7Wx9" + m + "Kp3Lm5"),
                        Self.assemble("123456" + m + "78901"), Self.assemble("bob@" + m + "example.org"),
                        Self.assemble("AKIA" + m + "IOSFODNN7EXAMPLE"), Self.assemble("123-45-" + m + "6789"), "30000ms"]
        let refused = ["dark", "b", "", "en", "x1", "https://x/y", "enabled"]
        // testScannerCoversTheChainedRegex's fragments (CookieChainTests.swift).
        let chainFrags = ["Cookie: ", "cookie:", "Cookie:", "Set-Cookie: ", "\"Cookie\": \"", "'Cookie': '", "-H 'Cookie: ",
                          "Coo\u{212A}ie: ", "x-Cookie:", "-H \"Cookie: ", "`Cookie: ", "\"Cookie\": ", "\",", "',", "')", "`",
                          "; ", ";", "=", "=", "\"", "'", " ", "\t", ",", "{", "}", ")", "://", "\n", "\r\n",
                          "\u{A0}", "\u{2028}", "\u{0B}", "\u{85}", "`",
                          "a", "b", "sid", "flag", "dark", "x1", "https://x/?", "\u{17F}et-", "é", "_", "9", "\u{1F511}"]
        // testLateHitsNeverShowWhatTheRegexPassHid's fragments (CookieChainTests.swift).
        let lateFrags = ["?Cookie:", "flag; sid=", "HttpOnly; a=", "note=hello world; sid=", "prefs={\"a\":1}; sid=",
                         "account", "acct", "a/c", "routing", "token", "password", "note", "after the timeout", ":", "-"]
        // Rule 13's shapes: comma separators, spaces beside `=`, a split name, JSON pieces, the
        // code-assignment cues, an escaped quote, and the ideographic space.
        let looseFrags = [", ", ",", " = ", "= ", " =", "s id", "{\"", "\":\"", "headers['Cookie'] = '",
                          "document.cookie = \"", ".cookie = `", "\\\"", "\u{3000}",
                          "-cookie=\"", ".cookie = \""]
        // CHE-176 to CHE-178: curl's cookie flags (quoted, `$'`, bare, clustered, after a
        // continuation), the header as a call argument, and a single quote then a gap.
        let missedFrags = ["curl ", " -b '", " -b \"", " -b ", "-b $'", "--cookie \"", " --cookie ", "--cookie '",
                           " \\\n", "git checkout", "setRequestHeader('Cookie', '", "(\"Cookie\", \"", "'Cookie',`",
                           "\"cookie\",\"", "=' ", "=''", "=' '", "='\u{A0}", "'", "$",
                           " -b ^\"", "--cookie=", "')", "\")", "git checkout -b ", "'Cookie',\n '",
                           " -sb '", " -sSLb ", " -b'", "CURL ", "=' abc,", "cart{1}=", " a:b=",
                           " -bsid=", " -sSLbsid=", " && ", " | "]
        // CHE-180 and CHE-181: comma runs after a header and in an assignment, with URLs, paths,
        // padding, short pieces, runs past 13g's cap and past 4096 code points, and a lone
        // combining mark: a value that starts with one after its quote gets a range that starts
        // inside a Character, which the redactor widens to the quote (CHE-243), so it runs on
        // every platform.
        let commaFrags = [",", ",", ", ", "sid=abc,", "a=b,", "next=https://x,", "ret=https://z", ",https://y",
                          "/a/b,", "abc,", "=x,", ",,", "document.cookie = \"", "'Cookie': '", "Cookie: a=b, ",
                          "==", "=,", ",ret=https://z", "path=/", "/x9Kq2,", "~/a,", "<t>,", "${A},", "fn(),",
                          "false, ", "light, ", String(repeating: "a=https://y,", count: 4),
                          String(repeating: "x1,", count: 1400), "\u{301}"]
        let frags = chainFrags + lateFrags + looseFrags + missedFrags + commaFrags + accepted + refused

        let count = Self.large ? 400_000 : 60_000
        let shards = try Sharded.run { shard, of -> (ts: [Tally], loose: Int) in
            var state: UInt64 = 0xC00C_1E13_D1FF   // fixed seed
            func next(_ n: Int) -> Int {
                state ^= state << 13; state ^= state >> 7; state ^= state << 17
                return Int(state % UInt64(n))
            }
            var ts = oracles.map { _ in Tally() }, loose = 0
            cases: for i in 0..<count {
                var s = ""
                for _ in 0..<(2 + next(15)) { s += frags[next(frags.count)] }   // 2 to 16 fragments
                guard i % of == shard else { continue }
                if try !Self.checkAll(s, i, live: live, oracles: oracles, token: token, &ts) { break cases }
                if i % 10 == 0, Self.looseRulesFire(s, af48ce4: oracles[0].redactor, chainOnly: chainOnly) { loose += 1 }
            }
            return (ts, loose)
        }
        let ts = Self.total(shards.map(\.ts)), loose = shards.reduce(0) { $0 + $1.loose }
        for (k, o) in oracles.enumerated() {
            print("cookie differential vs \(o.name): \(count) strings, \(ts[k].losses) losses, \(ts[k].rangesWidened) scanner ranges widened, \(ts[k].outputsWidened) redactor outputs widened")
            XCTAssertEqual(ts[k].losses, 0)
        }
        XCTAssertGreaterThanOrEqual(ts[0].outputsWidened, 700, "too few strings where rule 15 changed the output against af48ce4: the run proves nothing")
        print("cookie differential: rule 13 or 14 changed \(loose) of \(count / 10) sampled strings")
        XCTAssertGreaterThanOrEqual(loose, count / 200, "too few strings where rule 13 or 14 changed the output: the run proves nothing about them")
    }

    /// Rule 15's shapes (CHE-146 item 4b): cues, pair openings and JSON pieces (brackets,
    /// strings, escaped quotes, a `;` or `"` inside a string), with values in them. Every array
    /// bracket comes with a quote beside it (`["`, `"]`, and a `]` follower always comes after a
    /// `"`), so no input holds a token shape. Checked against main at af48ce4 and b86e4e0.
    func testJSONValueNeverLessThanMain() throws {
        XCTAssertEqual(Rule.builtin.filter(Self.isCookieRule).count, 1)
        XCTAssertEqual(Self.baseAFRules.filter(Self.isCookieRule).count, 1)
        XCTAssertEqual(Self.baseB86Rules.filter(Self.isCookieRule).count, 1)
        try checkJSONCorpus(count: Self.large ? 400_000 : 40_000, withCurlFragments: false)
        try checkJSONCorpus(count: Self.large ? 40_000 : 4_000, withCurlFragments: true)
    }

    private func checkJSONCorpus(count: Int, withCurlFragments: Bool) throws {
        let live = Redactor()
        var oracles = [Self.newestOracle(), Self.rule15Oracle()]
        if withCurlFragments { oracles.append(Self.ticketBaseOracle()) }
        let token = try NSRegularExpression(pattern: #"\[[A-Z0-9_]+\]"#)
        let m = Self.m

        let accepted = [Self.assemble("7f3a9c21d04e" + m + "b85a6f31c2d9"), Self.assemble("0123456789ab" + m + "cdef01234567"),
                        Self.assemble("Zq7Wx9Kp3Lm5" + m + "Nb8Vc2Xy4Rt6"), Self.assemble("411111" + m + " 1111111111"),
                        Self.assemble("a1b2c3" + m + "d4e5f6a7b8")]
        let refused = ["dark", "b", "", "en", "x1", "https://x/y", "1"]
        let cues = ["Cookie: ", "Cookie:", "\"Cookie\": \"", "-H 'Cookie: ", "-H \"Cookie: ", "document.cookie = \"",
                    "curl -b '", "curl -b ", "setRequestHeader('Cookie', '", "?Cookie:", "Set-Cookie: "]
        let openings = ["prefs=", "prefs={", "prefs=[\"", "p = {", "p=\"{", "sid=", "a=1; p={", "a=1, p=[{", "="]
        let pieces = ["{", "}", "[\"", "\"]", "[{", "}]", "\"", "\":\"", "\":", ",\"", "\\\"", "\\\\\\\"", "\\", "\\\\", ";", "; ",
                      ",", " ", "\t", "'", "\n", "\r\n", "\u{A0}", "=", ":", "\"sid\":\"", "{\"a\":\"x;y\"}", "é"]
        let curlFragments = ["curl -bsid=", "curl -sSLbsid=", "curl -s4bsid=", "curl -#bsid=",
                             "curl -:bsid=", " | ", " && ", "|tail", "&tail", "curl -bsid=1234&& x"]
        let frags = cues + openings + pieces + accepted + refused + (withCurlFragments ? curlFragments : [])
        // Followers for the escaped-quote shape below: WS, `;` and every closer.
        let follows = [" ", ";", ",", ")", "]", "}", "\"", ""]

        let shards = try Sharded.run { shard, of -> (ts: [Tally], run3: Int) in
            var state: UInt64 = 0x150_4B_C00C1E   // fixed seed
            func next(_ n: Int) -> Int {
                state ^= state << 13; state ^= state >> 7; state ^= state << 17
                return Int(state % UInt64(n))
            }
            var ts = oracles.map { _ in Tally() }
            var run3 = 0
            cases: for i in 0..<count {
                var s = ""
                for _ in 0..<(2 + next(15)) {   // 2 to 16 fragments
                    // One time in six JSON inside a string literal with a run of 0 to 8 backslashes
                    // before a `"` (CHE-146 item 4b review: a run of 3 ended the value), then a
                    // later key holding a value; one time in three a cue, an opening and a value.
                    let pick = next(6)
                    if pick == 0 {
                        // Drawn in the order the corpus has always used: run, follower, value.
                        let run = next(9), follow = follows[next(follows.count)], value = accepted[next(accepted.count)]
                        let frag = "document.cookie = \"prefs={\\\"q\\\":\\\"a" + String(repeating: "\\", count: run) + "\""
                            + follow + "\\\",\\\"sid\\\":\\\"" + value + "\\\"}\";"
                        // Swift: a run of 3, 7 is JSON's escaped quote, so `sid`'s value is inside the
                        // JSON and must go. The af48ce4 oracle masks nothing here, so the differential
                        // alone would pass a regression; this checks the live redactor directly
                        // (PR #135 review).
                        if run % 4 == 3, i % of == shard {
                            run3 += 1
                            if live.redact(frag).text.contains(value) {
                                Sharded.report { XCTFail("case \(i): run \(run) showed the value: \(frag.debugDescription)") }
                            }
                        }
                        s += frag
                    } else if pick < 3 {
                        s += cues[next(cues.count)] + openings[next(openings.count)] + accepted[next(accepted.count)]
                    } else {
                        s += frags[next(frags.count)]
                    }
                }
                guard i % of == shard else { continue }
                if try !Self.checkAll(s, i, live: live, oracles: oracles, token: token, &ts) { break cases }
            }
            return (ts, run3)
        }
        let ts = Self.total(shards.map(\.ts)), run3 = shards.reduce(0) { $0 + $1.run3 }
        for (k, o) in oracles.enumerated() {
            print("cookie JSON differential vs \(o.name): \(count) strings, \(ts[k].losses) losses, \(ts[k].rangesWidened) scanner ranges widened, \(ts[k].outputsWidened) redactor outputs widened")
            XCTAssertEqual(ts[k].losses, 0)
        }
        XCTAssertGreaterThanOrEqual(ts[0].outputsWidened, count / 20, "too few strings where rule 15 changed the output: the run proves nothing")
        print("cookie JSON differential: \(run3) backslash runs of 3 or 7 checked directly")
        XCTAssertGreaterThanOrEqual(run3, count / 100, "too few backslash runs of 3 or 7: the direct check proves nothing")
    }

    /// Rule 10b's shapes (CHE-175): a cue, an opening and a value in a row, so an accepted head
    /// with a cue inside it comes up often.
    func testNestedCueNeverLessThanMain() throws {
        XCTAssertEqual(Rule.builtin.filter(Self.isCookieRule).count, 1)
        XCTAssertEqual(Self.baseAFRules.filter(Self.isCookieRule).count, 1)
        let live = Redactor(), oracles = [Self.newestOracle()], chainOnly = Redactor(rules: Self.chainOnlyRules)
        let token = try NSRegularExpression(pattern: #"\[[A-Z0-9_]+\]"#)
        let m = Self.m

        // Values the validator accepts (assembled, so no whole secret sits in the file), and
        // short ones it refuses.
        let accepted = [Self.assemble("7f3a9c21d04e" + m + "b85a6f31c2d9"), Self.assemble("0123456789ab" + m + "cdef01234567"),
                        Self.assemble("Zq7Wx9Kp3Lm5" + m + "Nb8Vc2Xy4Rt6"), Self.assemble("a1b2c3" + m + "d4e5f6a7b8"),
                        Self.assemble("Zq7Wx9" + m + "Kp3Lm5"), Self.assemble("411111" + m + " 1111111111")]
        let refused = ["dark", "b", "", "en", "x1", "https://x/y", "enabled"]
        // Cues (plain, JSON-quoted, lower case, glued to a value), the openings CHE-146 and
        // CHE-175 are about, and the pieces between them.
        let cues = ["Cookie: ", "Cookie:", "\"Cookie\": \"", "\"Cookie\":", "cookie:", "'Cookie: ", "-H 'Cookie: ",
                    "-H \"Cookie: ", "?Cookie:", "-Cookie:", " Cookie:=", " Cookie: =", "Set-Cookie: "]
        let openings = ["sid=", "sid=\"", "sid=\" ", "sid=\"\"", "sid=\"\" ", "sid='", "a=1; sid=\"", "=", "=\"", "=\" "]
        let pieces = ["\"", "'", " ", "\u{A0}", "\t", ";", "; ", ",", "=", "\n", " tail", "?", "x://"]
        let frags = cues + openings + pieces + accepted + refused

        let count = Self.large ? 400_000 : 60_000
        let shards = try Sharded.run { shard, of -> (ts: [Tally], loose: Int) in
            var state: UInt64 = 0xC0_0C1E_175D   // fixed seed
            func next(_ n: Int) -> Int {
                state ^= state << 13; state ^= state >> 7; state ^= state << 17
                return Int(state % UInt64(n))
            }
            var ts = oracles.map { _ in Tally() }, loose = 0
            cases: for i in 0..<count {
                var s = ""
                for _ in 0..<(2 + next(15)) {   // 2 to 16 fragments
                    // One time in three a cue, an opening and a value in a row, so the nested shapes
                    // (an accepted head with a cue inside it) come up often.
                    if next(3) == 0 {
                        s += cues[next(cues.count)] + openings[next(openings.count)] + accepted[next(accepted.count)]
                    } else {
                        s += frags[next(frags.count)]
                    }
                }
                guard i % of == shard else { continue }
                if try !Self.checkAll(s, i, live: live, oracles: oracles, token: token, &ts) { break cases }
                if i % 10 == 0, Self.looseRulesFire(s, af48ce4: oracles[0].redactor, chainOnly: chainOnly) { loose += 1 }
            }
            return (ts, loose)
        }
        let ts = Self.total(shards.map(\.ts)), loose = shards.reduce(0) { $0 + $1.loose }
        for (k, o) in oracles.enumerated() {
            print("cookie nested-cue differential vs \(o.name): \(count) strings, \(ts[k].losses) losses, \(ts[k].rangesWidened) scanner ranges widened, \(ts[k].outputsWidened) redactor outputs widened")
            XCTAssertEqual(ts[k].losses, 0)
        }
        let t = ts[0]
        // No vacuous pass: the nested shapes must come up and the live rule must add to them.
        XCTAssertGreaterThanOrEqual(t.outputsWidened, count / 200, "too few strings where rule 15 changed the output against af48ce4: the run proves nothing")
        print("cookie nested-cue differential: rule 13 or 14 changed \(loose) of \(count / 10) sampled strings")
        XCTAssertGreaterThanOrEqual(loose, count / 400, "too few strings where rule 13 or 14 changed the output: the run proves nothing about them")
    }

    /// The false-hit count: the live redactor and one with only the Cookie rule's regex pass, over
    /// every line of the repo's own prose and code.
    /// Prints each line whose output changed (the report lists them); asserts only that every
    /// changed line holds the word `cookie`, the word `curl` or a `-b` flag, since rules 10b, 13
    /// and 14 (and 15) start only at a Cookie cue or a curl cookie flag.
    func testRepoTextSweep() throws {
        // This file is Tests/CheapshotPortableTests/CookieChainDifferentialTests.swift.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let fm = FileManager.default
        var files = ["README.md", "CHANGELOG.md"].map { root.appendingPathComponent($0) }
        let docs = root.appendingPathComponent("site/src/content/docs")
        files += ((try? fm.contentsOfDirectory(at: docs, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "md" }.sorted { $0.path < $1.path }
        if let walker = fm.enumerator(at: root.appendingPathComponent("Sources"), includingPropertiesForKeys: nil) {
            files += walker.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }.sorted { $0.path < $1.path }
        }
        try XCTSkipIf(files.count < 10, "repo files not found next to the test sources")
        let live = Redactor(), regexOnly = Redactor(rules: Self.regexOnlyRules)
        var lines = 0, changed = 0
        for f in files {
            guard let text = try? String(contentsOf: f, encoding: .utf8) else { continue }
            let rel = String(f.path.dropFirst(root.path.count + 1))
            for (n, line) in text.components(separatedBy: "\n").enumerated() {
                lines += 1
                let a = regexOnly.redact(line).text, b = live.redact(line).text
                guard a != b else { continue }
                changed += 1
                print("sweep changed \(rel):\(n + 1)\n  regex only: \(a)\n  live: \(b)")
                XCTAssertTrue(line.lowercased().contains("cookie") || line.lowercased().contains("curl") || line.contains("-b"), "\(rel):\(n + 1) changed with no Cookie cue")
            }
        }
        print("cookie sweep: \(files.count) files, \(lines) lines, \(changed) changed")
    }

    private static func ticketBaseOracle() -> Oracle {
        let rules = Rule.builtin.map { rule in
            guard Self.isCookieRule(rule) else { return rule }
            return Rule(name: rule.name, pattern: rule.pattern, options: rule.options,
                        validator: rule.validator, retryShorter: rule.retryShorter,
                        replacesCaptureGroup: rule.replacesCaptureGroup, matcher: rule.matcher,
                        rescansValues: rule.rescansValues, lateMatcher: { CookieChainMainDEEA99E.scannerRanges(in: $0) })
        }
        return Oracle(name: "main deea99e", scan: CookieChainMainDEEA99E.scannerRanges,
                      all: CookieChainMainDEEA99E.ranges, redactor: Redactor(rules: rules))
    }

    /// Compare the scanner and complete redactor with the ticket base, including quoted and
    /// continued CHE-402 forms. A glued word after punctuation can be part of the OCR value.
    func testAttachedValuesNeverLessThanTicketBase() throws {
        let base = Self.ticketBaseOracle()
        let token = try NSRegularExpression(pattern: #"\[[A-Z0-9_]+\]"#)
        let live = Redactor()
        var tally = [Tally()], index = 0
        for prefix in ["curl ", "/usr/bin/curl ", "sh -c 'curl ", "curl -d \"note & text\" ",
                       "curl x && curl ", "curl x | curl ", "curl x & curl ",
                       // An unlisted word, then a computed program (bot review on #338).
                       "curl x & foo \"$C\" ", "bash -c \"curl x | retry $C "] {
            for flag in ["-b", "-sSLb", "-4b", "-s#b", "-:b", "-6b", "-b ", "-b\\\n", "-b^"] {
                for name in ["sid=", "uid=", "t="] {
                    for head in ["1", "abcdefgh", "Abcdefg", "1234", "AbC9xQ2456"] {
                        for tail in ["|sessiontokenabcd", "&sessionsecretxyz", "&&lowerword", "| x", ""] {
                            let line = prefix + flag + name + head + tail
                            guard try Self.checkAll(line, index, live: live, oracles: [base],
                                                    token: token, &tally) else { return }
                            index += 1
                        }
                    }
                }
            }
        }
        // Case 592 from mixing curl fragments into the JSON generator. Here curl is text
        // inside a Set-Cookie header, so the ampersands remain part of the baseline mask.
        let header = "Set-Cookie: curl -sSLbsid=" + Self.assemble("a1b2c3" + Self.m + "d4e5f6a7b81234") + "&& x"
        guard try Self.checkAll(header, index, live: live, oracles: [base], token: token,
                                &tally) else { return }
        index += 1
        for prefix in ["curl -bt=", "curl -sSLbt=", "curl -b t="] {
            for weakValue in ["abcdefgh| x", "abcdefgh& x", "Abcdefg& x", "1234&& x"] {
                guard try Self.checkAll(prefix + weakValue, index, live: live, oracles: [base],
                                        token: token, &tally) else { return }
                index += 1
            }
        }
        // Launchers that run a later argument as curl, a flag after a stray `&`, and JSON escapes
        // right after `curl` (pre-push and Neon reviews): each masked on deea99e.
        let v = "AbC9xQ2456"
        for line in ["curl -s https://example.com & nohup \"$CURL\" -bsid=\(v)",
                     "curl x | nohup \"$C\" -4b 'sid=\(v)'", "curl x & timeout 5 \"$C\" -bsid=\(v)",
                     "curl -s https://example.com & NOHUP \"$CURL\" -bsid=\(v)",
                     "curl x | NOHUP \"$C\" -4b 'sid=\(v)'",
                     "curl -s https://example.com & bash -c \"$CURL -bsid=\(v)\"",
                     "curl -s https://example.com & ssh host \"$CURL -bsid=\(v)\"",
                     "curl -s https://example.com & cmd /c \"%CURL% -bsid=\(v)\"",
                     "curl https://example.com/?a=1 & -s -bsid=\(v)",
                     "curl -s https://a & gtimeout 5 \"$C\" -bsid=1234567890",
                     "curl -s https://a & wsl $C -bsid=1234567890",
                     "curl -s https://a & iex \"$c -bsid=1234567890\"",
                     "bash -c \"curl -s https://a | retry $C -bsid=1234567890\"",
                     "curl -s https://a & gtimeout 5 \"$C\" -b_ga=a1B2c3D4e5",
                     // An unlisted launcher after `|` or `&&`, and a later command after a plain
                     // one, each masked on deea99e (Astra review on #338).
                     "curl x | gtimeout 5 \"$C\" -4b 'uid=\(v)' https://example.org",
                     "curl x && gtimeout 5 \"$C\" -4b 'uid=\(v)' https://example.org",
                     "curl x | retry --cmd=$C -4b 'uid=\(v)'", "curl x && retry -c$C -4b uid=\(v)",
                     "curl x & echo ready & \"$C\" -buid=\(v) https://example.org",
                     "curl x & echo ready & gtimeout 5 \"$C\" -buid=\(v)",
                     "curl x & echo 'ready' & \"$C\" -buid=\(v)",
                     "curl x | tail -1 | \"$C\" -4b 'uid=\(v)'",
                     "bash -c \"curl x & echo ready & $C -buid=\(v)\"",
                     "bash -c \"curl x && echo ready && $C -4b uid=\(v)\"",
                     "{\"cmd\": \"curl\\n  -bsid=\(v)\"}", "{\"cmd\": \"curl\\t-s -bsid=\(v)\"}",
                     "{\"cmd\": \"curl\\t-s -4b 'sid=\(v)'\"}"] {
            guard try Self.checkAll(line, index, live: live, oracles: [base], token: token, &tally) else { return }
            index += 1
        }
        print("cookie attached differential vs main deea99e: \(index) strings, \(tally[0].losses) losses")
        XCTAssertEqual(tally[0].losses, 0)
    }

    /// Swift: an attached `-b` word with a `|` in it reads as main b86e4e0 does (#196 reviews:
    /// CHE-402's pipe stop showed these values; it moved to CHE-482). Synthetic values.
    func testAttachedPipeEqualsMain() {
        let main = Self.rule15Oracle().redactor
        for s in ["curl -bsid=1|sessiontokenabcd", "curl -bsid=AbC9xQ2|qwertyuiopasdfgh -o x",
                  "curl -bsid=1&sessionsecretxyz", "curl -bsid=x|abcd-efgh_ijklmn",
                  "curl -bsid=12345| jq .", "curl -bsid=abcdefgh| x", "curl -bsid=Abcdefg& x",
                  "curl -sSLbsid=abcdefgh| jq .", "curl -bsid=1234&& x"] {
            XCTAssertEqual(Redactor().redact(s).text, main.redact(s).text, s)
        }
    }
}
