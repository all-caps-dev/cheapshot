// Swift. Differential fuzz for the Cookie rule (CHE-175): the live `CookieChain` against
// `CookieChainMainCE8487D` (Frozen/), a verbatim copy of main at ce8487d. The second reading
// (rule 10b: a cue kept inside an accepted head reads its own value) is unioned with the first
// reading, which is main's, so the live scanner should hide everything main hid by
// construction; this file is the tripwire that proves it on seeded input.
//
// A loss is any of: a main range the live ranges do not cover (for `scannerRanges` and for
// `ranges(in:)`), a live output that is not sorted, disjoint, non-empty and free of line
// breaks, or text main's whole redactor hid that the live redactor shows. Zero are allowed.
// The run must also widen some strings, so it cannot pass by testing nothing.
//
// 60,000 strings by default; 400,000 with CHEAPSHOT_LARGE_FUZZ=1.
// Not part of scripts/check-redaction-tests.sh (its filter names CookieChainTests exactly).
import XCTest
@testable import CheapshotPortable

final class CookieChainDifferentialTests: XCTestCase {
    private static let m = GoldenTests.joinMarker
    private static func assemble(_ raw: String) -> String { GoldenTests.assemble(raw) }

    private static var large: Bool { ProcessInfo.processInfo.environment["CHEAPSHOT_LARGE_FUZZ"] == "1" }

    /// Swift: the builtins with the Cookie rule's late hits read by the frozen copy of main, so
    /// `Redactor(rules: mainRules)` redacts exactly as ce8487d did.
    private static let mainRules: [Rule] = Rule.builtin.map { r in
        guard r.lateMatcher != nil else { return r }
        return Rule(name: r.name, pattern: r.pattern, options: r.options, validator: r.validator,
                    retryShorter: r.retryShorter, replacesCaptureGroup: r.replacesCaptureGroup,
                    matcher: r.matcher, rescansValues: r.rescansValues,
                    lateMatcher: { CookieChainMainCE8487D.scannerRanges(in: $0) })
    }

    /// Swift: the first range of `inner` that no single range of `outer` holds whole, if any.
    private static func uncovered(_ inner: [NSRange], by outer: [NSRange]) -> NSRange? {
        inner.first { w in !outer.contains { $0.location <= w.location && NSMaxRange($0) >= NSMaxRange(w) } }
    }

    /// Swift: rule 11's shape: sorted, disjoint, non-empty, no LF or CR, each a valid `String`
    /// range. (A copy of `CookieChainTests.shapeProblem`, which is private there.)
    private static func shapeProblem(_ got: [NSRange], in s: String) -> String? {
        let u = Array(s.utf16)
        var prev = 0
        for r in got {
            if r.length <= 0 { return "empty range \(r)" }
            if r.location < prev { return "unsorted or overlapping at \(r)" }
            if Range(r, in: s) == nil { return "range \(r) does not convert" }
            if u[r.location..<NSMaxRange(r)].contains(where: { $0 == 0x0A || $0 == 0x0D }) { return "range \(r) holds a line break" }
            prev = NSMaxRange(r)
        }
        return nil
    }

    func testNestedCueNeverLessThanMain() throws {
        // Exactly one builtin has late hits (the Cookie rule), and the swap above reached it.
        XCTAssertEqual(Rule.builtin.filter { $0.lateMatcher != nil }.count, 1)
        XCTAssertEqual(Self.mainRules.filter { $0.lateMatcher != nil }.count, 1)
        let live = Redactor(), main = Redactor(rules: Self.mainRules)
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

        var state: UInt64 = 0xC0_0C1E_175D   // fixed seed
        func next(_ n: Int) -> Int {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return Int(state % UInt64(n))
        }

        let count = Self.large ? 400_000 : 60_000
        var rangesWidened = 0, outputsWidened = 0, losses = 0
        for i in 0..<count {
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

            // Check 1, ranges: main's ranges inside the live ones, for both entry points.
            let mainScan = CookieChainMainCE8487D.scannerRanges(in: s), liveScan = CookieChain.scannerRanges(in: s)
            let mainAll = CookieChainMainCE8487D.ranges(in: s), liveAll = CookieChain.ranges(in: s)
            if let p = Self.shapeProblem(liveScan, in: s) ?? Self.shapeProblem(liveAll, in: s) {
                losses += 1; XCTFail("case \(i): \(p): \(s.debugDescription)"); break
            }
            if let w = Self.uncovered(mainScan, by: liveScan) {
                losses += 1; XCTFail("case \(i): main scanner range \(w) not covered by \(liveScan): \(s.debugDescription)"); break
            }
            if let w = Self.uncovered(mainAll, by: liveAll) {
                losses += 1; XCTFail("case \(i): main ranges(in:) \(w) not covered by \(liveAll): \(s.debugDescription)"); break
            }
            if liveScan != mainScan { rangesWidened += 1 }

            // Check 2, the whole redactor. The method of testLateHitsNeverShowWhatTheRegexPassHid:
            // the live output's literal text, in order, must match main's output around tokens
            // (each token stands for one or more characters of main's output). Sound only if no
            // input holds a token shape (`[NAME]`); the fragments hold no `[`, and this guard
            // proves it per string.
            let ns = s as NSString
            XCTAssertNil(token.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)),
                         "case \(i): the input holds a token shape, the comparison would be unsound")
            let a = main.redact(s).text, b = live.redact(s).text
            if a == b { continue }
            outputsWidened += 1
            let nb = b as NSString
            var pattern = "^", last = 0
            for t in token.matches(in: b, range: NSRange(location: 0, length: nb.length)) {
                pattern += NSRegularExpression.escapedPattern(for: nb.substring(with: NSRange(location: last, length: t.range.location - last))) + "(.+?)"
                last = NSMaxRange(t.range)
            }
            pattern += NSRegularExpression.escapedPattern(for: nb.substring(from: last)) + "$"
            let re = try NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators])
            if re.firstMatch(in: a, range: NSRange(location: 0, length: (a as NSString).length)) == nil {
                losses += 1
                XCTFail("case \(i): the live output shows text main hid\n in:   \(s.debugDescription)\n main: \(a.debugDescription)\n live: \(b.debugDescription)")
                break
            }
        }
        print("cookie nested-cue differential: \(count) strings, \(losses) losses, \(rangesWidened) scanner ranges widened, \(outputsWidened) redactor outputs widened")
        XCTAssertEqual(losses, 0)
        // No vacuous pass: the nested shapes must come up and the second reading must add to them.
        XCTAssertGreaterThanOrEqual(outputsWidened, count / 200, "too few strings where the second reading changed the output: the run proves nothing")
    }
}
