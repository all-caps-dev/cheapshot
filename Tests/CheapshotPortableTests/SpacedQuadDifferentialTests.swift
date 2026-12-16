// Swift. Differential for CHE-727: the spaced-digit IPv4 reading against main's. CHE-845 and
// CHE-856 each add a frozen oracle of main before them (656093e, fd9db6a) and judge the live rules
// against it the same way; CHE-880, in the same unmerged stack as CHE-856, is judged against fd9db6a.
//
// CHE-727 lets a spaced-digit quad sit at a sentence period or after a dot, and reads a no-break
// space (U+00A0, U+202F) between octets as a separator. It adds two IPV4 rules after main's quad
// (a dot-edge quad, then the open quad), so three spaced IPV4 rules run, and has the spaced IPV6
// rule's late hits (CHE-724) read the open quad. This file runs the builtins as
// main had them (main's quad pattern, kept below as a constant, in both places) against the live
// builtins over the golden cases, a grid of spaced quads between every edge character, and seeded
// mixed lines, and asserts that the live output hides everything main's output hid. Zero losses
// are allowed, and each run must widen some lines, so it cannot pass by testing nothing.
//
// The check (`hidesAtLeast`) is stricter than the one testSpacedQuadLateHitsNeverShowWhatTheyHid
// uses: each of main's tokens is first flattened to one sentinel (U+E000), then the live output's
// literal text, in order, must match that with each live token standing for one or more
// characters, so a shown literal can never match inside a main token. Sound only when the input
// holds no token shape (`[NAME]`) and no sentinel; lines that do are skipped and counted.
// Synthetic addresses only: RFC 1918, documentation (RFC 5737) and link-local ranges, plus
// 100 102 55 50 from the shared CGNAT space (100.64.0.0/10, RFC 6598), and shapes that are no
// one's address (1 2 3 4, a netmask, a viewBox).
//
// Runtime: about 85 s on an idle mini for the suite, up to 130 s under load (measured 2026-12-16: about 28, 23 and 34 s for the
// three differentials; testNothingHidesLessThanFrozenFd9db6a redacts 113,602 lines twice). It
// stays in scripts/test-floors/redaction/ with the other portable suites (RedactorTests takes
// about 28 s there); scripts/test-floors/slow/ is for the multi-minute suites that each get a
// test-slow CI job.
import XCTest
@testable import CheapshotPortable

final class SpacedQuadDifferentialTests: XCTestCase {
    /// Main's spaced-digit quad at 93b990f, before CHE-727: a digit or a dot on either side
    /// refused it, and only a space or a middle dot separated octets.
    static let mainSpacedQuad = #"(?<![\d.])(?!0+[ ·])(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)[ ·]){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?![\d.])"#

    /// Frozen 656093e (main before CHE-845) spaced-quad readings: all three patterns that
    /// commit had, kept as literals so this oracle cannot move with Rule.swift.
    static let frozen656SpacedQuad = #"(?<![\d.])(?!0+[ ·])(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)[ ·]){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?![\d.])"#
    static let frozen656DotEdgeSpacedQuad = #"(?<!\d)(?<!\d\.)(?!0+[ ·])(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)[ ·]){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?!\d|\.\d)"#
    static let frozen656OpenSpacedQuad = #"(?<!\d)(?<!\d\.)(?!0+[   ·])(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)[   ·]){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?!\d|\.\d)"#

    /// Swift: a builtin that reads spaced-digit quads: an IPV4 rule whose pattern is one of the
    /// live spaced-quad patterns.
    private static func isSpacedIPv4(_ r: Rule) -> Bool {
        r.name == "IPV4" && Rule.spacedQuadPatterns.contains(r.pattern)
    }

    /// Swift: the builtins as main had them. Every live spaced-quad IPV4 rule goes, main's one
    /// rule takes the first one's place (the end of the list), and the spaced IPV6 rule's late
    /// hits read main's quad.
    static let mainRules: [Rule] = {
        let mainColon = Rule.quadsBesideColon(mainSpacedQuad)
        var out: [Rule] = []
        var placed = false
        for r in Rule.builtin {
            if isSpacedIPv4(r) {
                if !placed {
                    out.append(Rule(name: "IPV4", pattern: mainSpacedQuad, options: [], validator: { Rule.isSpacedQuad($0) }))
                    placed = true
                }
                continue
            }
            if r.lateMatcher != nil, r.name == "IPV6" {
                out.append(Rule(name: r.name, pattern: r.pattern, options: r.options, validator: r.validator,
                                retryShorter: r.retryShorter, replacesCaptureGroup: r.replacesCaptureGroup,
                                matcher: r.matcher, rescansValues: r.rescansValues,
                                lateMatcher: { Rule.spacedQuadsCutByIPv6(in: $0, besideColon: mainColon) },
                                absorbsPlaceholder: r.absorbsPlaceholder, cueRules: r.cueRules))
                continue
            }
            out.append(r)
        }
        return out
    }()

    /// Swift: the builtins as 656093e had them. Its three spaced IPv4 rules replace every live
    /// spaced IPv4 rule, and the spaced IPV6 rule's late hits read its open quad only.
    static let frozen656Rules: [Rule] = {
        let frozenColon = Rule.quadsBesideColon(frozen656OpenSpacedQuad)
        let frozenQuads = [
            Rule(name: "IPV4", pattern: frozen656SpacedQuad, options: [], validator: { Rule.isSpacedQuad($0) }),
            Rule(name: "IPV4", pattern: frozen656DotEdgeSpacedQuad, options: [], validator: { Rule.isSpacedQuad($0) }),
            Rule(name: "IPV4", pattern: frozen656OpenSpacedQuad, options: [], validator: { Rule.isSpacedQuad($0) }),
        ]
        var out: [Rule] = []
        var placed = false
        for r in Rule.builtin {
            if isSpacedIPv4(r) {
                if !placed { out += frozenQuads; placed = true }
                continue
            }
            if r.lateMatcher != nil, r.name == "IPV6" {
                out.append(Rule(name: r.name, pattern: r.pattern, options: r.options, validator: r.validator,
                                retryShorter: r.retryShorter, replacesCaptureGroup: r.replacesCaptureGroup,
                                matcher: r.matcher, rescansValues: r.rescansValues,
                                lateMatcher: { Rule.spacedQuadsCutByIPv6(in: $0, besideColon: frozenColon) },
                                absorbsPlaceholder: r.absorbsPlaceholder, cueRules: r.cueRules))
                continue
            }
            out.append(r)
        }
        return out
    }()

    /// Frozen fd9db6a (main before CHE-856) spaced-quad readings: the four patterns that commit
    /// had, kept as literals so this oracle cannot move with Rule.swift.
    static let frozenFd9SpacedQuad = #"(?<![\d.])(?!0+[ ·])(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)[ ·]){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?![\d.])"#
    static let frozenFd9DotEdgeSpacedQuad = #"(?<!\d)(?<!\d\.)(?!0+[ ·])(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)[ ·]){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?!\d|\.\d)"#
    static let frozenFd9OpenSpacedQuad = #"(?<!\d)(?<!\d\.)(?!0+[   ·])(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)[   ·]){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?!\d|\.\d)"#
    static let frozenFd9WideSpacedQuad = #"(?<!\d)(?<!\d\.)(?!0+[\h·])(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)[\h·]){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?!\d|\.\d)"#

    /// Swift: the builtins as fd9db6a had them. Its four spaced IPv4 rules replace every live
    /// spaced IPv4 rule, and the spaced IPV6 rule's late hits read its open and wide quads.
    static let frozenFd9Rules: [Rule] = {
        let open = Rule.quadsBesideColon(frozenFd9OpenSpacedQuad), wide = Rule.quadsBesideColon(frozenFd9WideSpacedQuad)
        let frozenQuads = [frozenFd9SpacedQuad, frozenFd9DotEdgeSpacedQuad, frozenFd9OpenSpacedQuad, frozenFd9WideSpacedQuad]
            .map { Rule(name: "IPV4", pattern: $0, options: [], validator: { Rule.isSpacedQuad($0) }) }
        var out: [Rule] = []
        var placed = false
        for r in Rule.builtin {
            if isSpacedIPv4(r) {
                if !placed { out += frozenQuads; placed = true }
                continue
            }
            if r.lateMatcher != nil, r.name == "IPV6" {
                out.append(Rule(name: r.name, pattern: r.pattern, options: r.options, validator: r.validator,
                                retryShorter: r.retryShorter, replacesCaptureGroup: r.replacesCaptureGroup,
                                matcher: r.matcher, rescansValues: r.rescansValues,
                                lateMatcher: { Rule.spacedQuadsCutByIPv6(in: $0, besideColon: open, also: [wide]) },
                                absorbsPlaceholder: r.absorbsPlaceholder, cueRules: r.cueRules))
                continue
            }
            out.append(r)
        }
        return out
    }()

    /// CHE-856 lines: spaced quads with dots kept in some gaps, and a dotted tail after them
    /// (ports, a sentence period, a dotted run, a long number), between the grid's edges and a
    /// netstat prefix. A run of five takes the gap list again from its start.
    static func che856Lines() -> [String] {
        let quads = ["10 0 0 1", "192 168 1 20", "172 16 0 5", "1 2 3 4", "0 0 24 24", "10 20 30 40 50",
                     "1 10 20 30 40", "203 0 113 7 443"]
        let gaps: [[String]] = [[" ", " ", " "], ["\t", "\t", "\t"], [".", " ", " "], [" ", ".", " "],
                                [" ", " ", "."], [".", ".", " "], [" ", ".", "."], [".", " ", "."],
                                ["\u{2009}", ".", "\u{A0}"]]
        let before = ["", " ", "ip ", ".", "x.", "1.", "1 ", "1", "0 ", "1\u{A0}", ":", ": ", "fe80::1 : ",
                      "fe80::1:", "(", "v", "tcp4 0 0 ", "5 "]
        let after = ["", " ", ".", ". next", ".x", ".5", ".1.2", "1", " 5", " 5.", " : fe80::1", ":fe80::1",
                     ")", " ms", ":", ".443", ".51234", ".443 ESTABLISHED", ".443.", ".443.1", ".123456",
                     ".5.", " 5.443", ".443 : fe80::1", ".65535x"]
        var out: [String] = []
        for q in quads {
            for g in gaps {
                var body = ""
                for (i, part) in q.split(separator: " ").enumerated() {
                    if i > 0 { body += g[(i - 1) % g.count] }
                    body += part
                }
                for b in before { for a in after { out.append(b + body + a) } }
            }
        }
        return out
    }

    /// CHE-880 lines: runs that start with single digits, written with each separator, between
    /// the CHE-856 grid's edges.
    static func che880Lines() -> [String] {
        let runs = ["1 2 3 4 55", "1 2 3 4 55 66", "1 2 3 4 5 66", "1 2 3 4 10 20 30 40", "9 1 2 3 44",
                    "0 1 2 3 4 55", "1 0 2 3 44"]
        let seps = [" ", "\u{A0}", "\u{202F}", "\t", "\u{2009}", "\u{B7}"]
        let before = ["", " ", "ip ", ".", "1.", "1 ", "1", "0 ", ":", "fe80::1 : ", "(", "v"]
        let after = ["", " ", ".", ". next", ".5", ".443", "1", " 5", " : fe80::1", ")", " ms", ":"]
        var out: [String] = []
        for run in runs {
            for sep in seps {
                let body = run.split(separator: " ").joined(separator: sep)
                for b in before { for a in after { out.append(b + body + a) } }
            }
        }
        return out
    }

    /// Generated lines: each quad below, written with each separator, between every left and
    /// right edge. The edges hold every character the old and new edges treat differently (a
    /// dot with and without a digit beyond it, a digit, a no-break space with a digit before it)
    /// and the IPv6 neighbours the late hits read.
    static func generatedLines() -> [String] {
        let quads = ["10 0 0 1", "192 168 1 20", "100 102 55 50", "172 16 0 5", "255 255 255 0",
                     "1 2 3 4", "0 0 24 24", "0 192 168 1 20", "10 20 30 40 50", "10 0 0 100 5",
                     "1 10 20 30 40", "203 0 113 7 443"]
        let seps = [" ", "\u{A0}", "\u{202F}", "\u{B7}", "\u{2009}", "\u{2007}", "\t", "\u{200A}", "\u{2008}", "\u{3000}", "mixed"]
        let mixed = [" ", "\u{A0}", "\u{202F}", "\u{2009}", "\u{2007}", "\t", "\u{B7}", "\u{200A}", "\u{2008}", "\u{2003}", "\u{205F}", "\u{3000}", "\u{1680}"]
        let before = ["", " ", "ip ", ".", "..", "x.", "1.", "1 ", "1", "0 ", "1\u{A0}", "1\u{202F}",
                      "\u{A0}", "1\u{B7}", ":", ": ", "fe80::1 : ", "fe80::1:", "2001:db8::1 ", "(", "-", "/", ",", "v"]
        let after = ["", " ", ".", ". next", "..", ".x", ".5", ".1.2", "1", " 5", "\u{A0}5", "\u{202F}5",
                     "\u{B7}5", " 5.", " : fe80::1", ":fe80::1", " :: 5", ")", ",", "x", " ms", ":"]
        var out: [String] = []
        for q in quads {
            for sep in seps {
                var body = ""
                for (i, part) in q.split(separator: " ").enumerated() {
                    if i > 0 {
                        body += sep == "mixed" ? mixed[(i - 1) % mixed.count] : sep
                    }
                    body += part
                }
                for b in before { for a in after { out.append(b + body + a) } }
            }
        }
        return out
    }

    /// Seeded lines of mixed fragments (the CHE-724 differential's, plus dots, no-break spaces
    /// and dotted numbers), so quads meet edges the grid above does not list. Same seed, same lines.
    static func seededLines(_ count: Int, extra: [String] = [], seed: UInt64 = 0x727) -> [String] {
        let frags = extra + ["10 0 0 1", "192 168 1 20", "172 16 0 5", "1 2 3 4", "0 0 24 24", "100 102 55 50",
                     "10\u{A0}0\u{A0}0\u{A0}1", "10\u{202F}0\u{202F}0\u{202F}1", "10\u{B7}0\u{B7}0\u{B7}1",
                     "10\u{2009}0\u{2009}0\u{2009}1", "10\u{2007}0\u{2007}0\u{2007}1", "10\t0\t0\t1",
                     "10\u{2009}0\u{2007}0\t1", "1\u{2009}10 20 30 40", "10 20 30 40 50", "1 10 20 30 40",
                     "1\u{2009}10\u{2009}20\u{2009}30\u{2009}40",
                     "10\u{2007}0\u{2007}0\u{2007}1\u{2007}5", "10\t0\t0\t1\t5",
                     "10\u{2009}11\u{00A0}22\u{00A0}33\u{00A0}44",
                     "fe80::1", "2001:db8::1", "2001:db8: 85a3::1", "fe80 :: 1", "::ffff:192.168.1.10",
                     "10.0.0.1", "1.5", "0.10", "1", "20", "100", "255", "5", "443", "12:34:56", "note",
                     " : ", " :: ", ":", "::", " ", " ", "\u{A0}", "\u{202F}",
                     "\u{2009}", "\u{2007}", "\t", ", ", ".", ". ", "..", "x."]
        var state: UInt64 = seed
        func next(_ n: Int) -> Int {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return Int(state % UInt64(n))
        }
        return (0..<count).map { _ in
            var s = ""
            for _ in 0..<(2 + next(8)) { s += frags[next(frags.count)] }
            return s
        }
    }

    /// Every golden case input, assembled, whole and line by line.
    static func goldenLines() throws -> [String] {
        let root = try XCTUnwrap(Bundle.module.url(forResource: "Golden", withExtension: nil))
        let dir = root.appendingPathComponent("cases")
        var out: [String] = []
        for name in try FileManager.default.contentsOfDirectory(atPath: dir.path).filter({ $0.hasSuffix(".txt") }).sorted() {
            let text = GoldenTests.assemble(try String(contentsOf: dir.appendingPathComponent(name), encoding: .utf8))
            out.append(text)
            out += text.components(separatedBy: "\n")
        }
        return out
    }

    /// Swift: true when `live` shows no text `main` hid: `live`'s literal pieces, in order, match
    /// `main` with each token in `live` standing for one or more characters.
    /// Throws ``SentinelInInput`` when either string holds U+E000, the sentinel it uses.
    static func hidesAtLeast(_ live: String, _ main: String, token: NSRegularExpression) throws -> Bool {
        if live == main { return true }
        let nb = live as NSString
        var pattern = "^", last = 0
        for t in token.matches(in: live, range: NSRange(location: 0, length: nb.length)) {
            pattern += NSRegularExpression.escapedPattern(for: nb.substring(with: NSRange(location: last, length: t.range.location - last))) + "(.+?)"
            last = NSMaxRange(t.range)
        }
        pattern += NSRegularExpression.escapedPattern(for: nb.substring(from: last)) + "$"
        let re = try NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators])
        // Each of main's tokens becomes one private-use sentinel first, so a text run of live
        // cannot match the characters inside a token ("[IPV4]4[IPV4]" against "[IPV4]"). An
        // input holding the sentinel already is not a case this helper can judge: it throws,
        // so one such line fails its test instead of killing the run. Checked by scalar, since
        // a Character compare would let U+E000 with a combining mark through.
        let sentinel = "\u{E000}"
        if Self.holdsSentinel(live) || Self.holdsSentinel(main) { throw SentinelInInput() }
        let mainNS = main as NSString
        let flat = token.stringByReplacingMatches(in: main, range: NSRange(location: 0, length: mainNS.length),
                                                  withTemplate: sentinel)
        return re.firstMatch(in: flat, range: NSRange(location: 0, length: (flat as NSString).length)) != nil
    }

    /// Swift: thrown by ``hidesAtLeast`` for a string that already holds the sentinel.
    struct SentinelInInput: Error {}

    /// True when `s` holds U+E000 as a scalar, whatever marks follow it.
    static func holdsSentinel(_ s: String) -> Bool { s.unicodeScalars.contains("\u{E000}") }

    /// The swap above reached what it had to: main's list has one spaced IPV4 rule, at the end,
    /// and the live list still reads spaced quads.
    func testMainRulesAreMainsShape() {
        XCTAssertEqual(Self.mainRules.filter { $0.pattern == Self.mainSpacedQuad }.count, 1)
        XCTAssertEqual(Self.mainRules.last?.pattern, Self.mainSpacedQuad)
        XCTAssertFalse(Rule.builtin.filter(Self.isSpacedIPv4).isEmpty)
        XCTAssertEqual(Self.mainRules.filter { $0.lateMatcher != nil && $0.name == "IPV6" }.count, 1)
        // Main's rules redact main's way: the CHE-727 card cases stay in the clear there.
        let main = Redactor(rules: Self.mainRules)
        XCTAssertEqual(main.redact("10 0 0 1.").text, "10 0 0 1.")
        XCTAssertEqual(main.redact("fe80::1 : 10 0 0 1.").text, "[IPV6] 0 0 1.")
        XCTAssertEqual(main.redact(".10 0 0 1 : fe80::1").text, ".10 0 0 [IPV6]")
        // And main hides what main hid: a plain spaced quad, a quad beside an IPv6 on either side,
        // the second-number reading of a run of five after a dot or a no-break space, and middle
        // dots. Without these the swap could drop main's quad and the differential would pass empty.
        for (input, want) in [
            ("host 10 0 0 1 up", "host [IPV4] up"),
            ("10 0 0 1 : fe80::1", "[IPV6]"),
            ("fe80::1 : 10 0 0 1", "[IPV6]"),
            (".10 20 30 40 50", ".10 [IPV4]"),
            ("1\u{A0}10 20 30 40", "1\u{A0}[IPV4]"),
            ("10\u{B7}0\u{B7}0\u{B7}1", "[IPV4]"),
        ] {
            XCTAssertEqual(main.redact(input).text, want, input.debugDescription)
        }
    }

    /// The judge itself: a literal the live output shows never matches inside one of main's
    /// tokens (Neon review), and a live token may stand for main's text and tokens together.
    func testHidesAtLeastJudgesTokensWhole() throws {
        let token = try NSRegularExpression(pattern: #"\[[A-Z0-9_]+\]"#)
        XCTAssertFalse(try Self.hidesAtLeast("[IPV4]4[IPV4]", "[IPV4]", token: token))
        // Main showed this whole line, so a live token over part of it hides more, not less.
        XCTAssertTrue(try Self.hidesAtLeast("[IPV4] 20.", "1 192 168 1 20.", token: token))
        XCTAssertFalse(try Self.hidesAtLeast("[IPV4] 40", "1 [IPV4]", token: token))
        XCTAssertTrue(try Self.hidesAtLeast("1 [IPV4]", "1 [IPV4]", token: token))
        XCTAssertTrue(try Self.hidesAtLeast("[IPV6].", "[IPV6] 0 0 1.", token: token))
        XCTAssertTrue(try Self.hidesAtLeast(".[IPV6]", ".10 0 0 [IPV6]", token: token))
        // Reaches the sentinel path (live != main): one live token over main's text and token.
        XCTAssertTrue(try Self.hidesAtLeast("[IPV6]", "[IPV4] : [IPV6]", token: token))
        // Two touching live tokens over one main token read as false (fails loud, never quiet).
        XCTAssertFalse(try Self.hidesAtLeast("[IPV4][IPV6]", "[IPV6]", token: token))
    }

    func testNothingHidesLessThanMain() throws {
        let live = Redactor(), main = Redactor(rules: Self.mainRules)
        let token = try NSRegularExpression(pattern: #"\[[A-Z0-9_]+\]"#)
        let generated = Self.generatedLines() + Self.seededLines(5000), golden = try Self.goldenLines()
        var lines = 0, skipped = 0, sentinelSkipped = 0, widened = 0, losses = 0
        for s in golden + generated {
            if token.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil {
                skipped += 1; continue
            }
            // The judge cannot read a line that holds its sentinel: hidesAtLeast would throw.
            if Self.holdsSentinel(s) { sentinelSkipped += 1; continue }
            lines += 1
            let a = main.redact(s).text, b = live.redact(s).text
            if a != b { widened += 1 }
            if try !Self.hidesAtLeast(b, a, token: token) {
                losses += 1
                if losses <= 10 {
                    XCTFail("the live output shows text main hid\n in:   \(s.debugDescription)\n main: \(a.debugDescription)\n live: \(b.debugDescription)")
                }
            }
        }
        print("spaced quad differential: \(lines) lines (\(golden.count) golden, \(generated.count) generated), \(skipped) skipped for a token shape, \(sentinelSkipped) skipped for the sentinel, \(widened) widened, \(losses) losses")
        XCTAssertEqual(losses, 0)
        XCTAssertGreaterThan(lines, 10_000, "the corpus went missing")
        XCTAssertGreaterThan(widened, 500, "too few lines where the live rules changed anything: the run proves nothing")
    }

    /// CHE-845: any horizontal space (thin, figure, hair, em, tab and the rest of ICU `\h`) between the octets of a
    /// spaced-digit IPv4 is read as a separator, individually and mixed. Sentence periods,
    /// preceding dots and IPv6 colon adjacency on both sides stay read; first-octet zero, four
    /// single digits, dotted numbers and a newline stay out.
    func testSpacedIPv4WithThinFigureSpaceAndTabIsRedacted() {
        let live = Redactor()
        func r(_ s: String) -> String { live.redact(s).text }
        let parts = ["10", "0", "0", "1"]
        func quad(_ seps: [String]) -> String {
            var s = parts[0]
            for (i, sep) in seps.enumerated() { s += sep + parts[i + 1] }
            return s
        }
        func checkQuad(_ q: String, _ label: String) {
            for (input, want) in [
                ("host \(q) up", "host [IPV4] up"),
                ("\(q).", "[IPV4]."),
                (".\(q)", ".[IPV4]"),
                ("\(q) : fe80::1", "[IPV6]"),
                ("\(q):fe80::1", "[IPV6]"),
                ("fe80::1 : \(q)", "[IPV6]"),
                ("host \(q)\nnext", "host [IPV4]\nnext"),
                // CHE-856: a dotted tail is a port, as after a dotted quad.
                ("\(q).5", "[IPV4].5"),
                ("\(q).443", "[IPV4].443"),
            ] {
                XCTAssertEqual(r(input), want, "\(label): \(input.debugDescription)")
            }
        }
        func checkExclusions(_ sep1: String, _ sep2: String, _ sep3: String, _ label: String) {
            let q = "10\(sep1)0\(sep2)0\(sep3)1"
            for s in [
                "viewBox=\"0\(sep1)0\(sep2)24\(sep3)24\"",
                "0\(sep1)192\(sep2)168\(sep3)1",
                "00\(sep1)192\(sep2)168\(sep3)1",
                "1\(sep1)2\(sep2)3\(sep3)4",
                "1.\(q)",
                "10\u{2009}0\u{2007}0\n1",
                "10\u{2009}0\u{2007}0\t\n1",
            ] {
                XCTAssertEqual(r(s), s, "\(label): \(s.debugDescription)")
            }
        }
        for (sep, label) in [("\u{2009}", "thin space"), ("\u{2007}", "figure space"), ("\t", "tab"),
                             ("\u{200A}", "hair space"), ("\u{2008}", "punctuation space"), ("\u{2002}", "en space"),
                             ("\u{2003}", "em space"), ("\u{205F}", "medium mathematical space"),
                             ("\u{3000}", "ideographic space"), ("\u{1680}", "ogham space mark")] {
            checkQuad(quad([sep, sep, sep]), label)
            checkExclusions(sep, sep, sep, label)
        }
        // Decided, not incidental: a tab-separated row of four numbers reads as an address.
        XCTAssertEqual(r("12\t30\t45\t200"), "[IPV4]", "tab-separated quad")
        let mixedList: [[String]] = [
            ["\u{2009}", "\u{2007}", "\t"],
            ["\t", "\u{2009}", "\u{2007}"],
            ["\u{2007}", "\t", "\u{2009}"],
            ["\u{2009}", "\u{00A0}", "\u{202F}"],
            [" ", "\u{2007}", "\t"],
            ["\u{2009}", " ", "\u{202F}"],
            ["\u{200A}", "\u{3000}", "\u{2008}"],
        ]
        for seps in mixedList {
            checkQuad(quad(seps), "mixed \(seps.map(\.debugDescription).joined(separator: " "))")
            checkExclusions(seps[0], seps[1], seps[2], "mixed exclusions")
        }
    }

    /// CHE-845: seeded differential against frozen 656093e. The frozen oracle holds that
    /// commit's three spaced IPv4 patterns and its open-quad IPv6 late matcher. Over golden
    /// lines, the generated grid and seeded mixed/five-number lines, live must hide at least
    /// what frozen hid (zero losses) and mask some line frozen showed.
    func testNothingHidesLessThanFrozen656093e() throws {
        let frozen = Redactor(rules: Self.frozen656Rules), live = Redactor()
        let token = try NSRegularExpression(pattern: #"\[[A-Z0-9_]+\]"#)
        let frozenPatterns = [Self.frozen656SpacedQuad, Self.frozen656DotEdgeSpacedQuad, Self.frozen656OpenSpacedQuad]
        XCTAssertEqual(Self.frozen656Rules.filter { $0.name == "IPV4" && frozenPatterns.contains($0.pattern) }.count, 3)
        XCTAssertEqual(Self.frozen656Rules.filter { $0.lateMatcher != nil && $0.name == "IPV6" }.count, 1)
        // The frozen oracle still masks 656093e's shapes and leaves the new separators clear.
        for (input, want) in [
            ("10 0 0 1.", "[IPV4]."),
            (".10 0 0 1 : fe80::1", ".[IPV6]"),
            ("10\u{00A0}0\u{00A0}0\u{00A0}1", "[IPV4]"),
            ("10\u{2009}0\u{2009}0\u{2009}1", "10\u{2009}0\u{2009}0\u{2009}1"),
            ("10\u{2007}0\u{2007}0\u{2007}1", "10\u{2007}0\u{2007}0\u{2007}1"),
            ("10\t0\t0\t1", "10\t0\t0\t1"),
        ] {
            XCTAssertEqual(frozen.redact(input).text, want, input.debugDescription)
        }
        XCTAssertEqual(live.redact("10\u{2009}0\u{2009}0\u{2009}1").text, "[IPV4]")
        // A final wider pass keeps the frozen open reading's last number masked in a run.
        XCTAssertEqual(live.redact("10\u{2009}11\u{00A0}22\u{00A0}33\u{00A0}44").text, "10\u{2009}[IPV4]")
        let generated = Self.generatedLines() + Self.seededLines(5000), golden = try Self.goldenLines()
        var lines = 0, skipped = 0, sentinelSkipped = 0, widened = 0, losses = 0
        for s in golden + generated {
            if token.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil {
                skipped += 1; continue
            }
            if Self.holdsSentinel(s) { sentinelSkipped += 1; continue }
            lines += 1
            let a = frozen.redact(s).text, b = live.redact(s).text
            if a != b { widened += 1 }
            if try !Self.hidesAtLeast(b, a, token: token) {
                losses += 1
                if losses <= 10 {
                    XCTFail("the live output shows text frozen 656093e hid\n in:     \(s.debugDescription)\n frozen: \(a.debugDescription)\n live:   \(b.debugDescription)")
                }
            }
        }
        print("frozen 656093e spaced quad differential: \(lines) lines (\(golden.count) golden, \(generated.count) generated), \(skipped) skipped for a token shape, \(sentinelSkipped) skipped for the sentinel, \(widened) widened, \(losses) losses")
        XCTAssertEqual(losses, 0)
        XCTAssertGreaterThan(lines, 10_000, "the corpus went missing")
        XCTAssertGreaterThan(widened, 0, "no line widened over frozen 656093e: the run proves nothing")
    }

    /// CHE-856: a spaced quad followed by a dotted port, and a quad with some dots read as spaces.
    func testSpacedIPv4WithPortTailOrSomeDotsIsRedacted() {
        let live = Redactor()
        func r(_ s: String) -> String { live.redact(s).text }
        for (input, want) in [
            // The netstat shape: the quad's dots read as spaces, the port's dot kept.
            ("src 10 0 0 5.443 ESTABLISHED", "src [IPV4].443 ESTABLISHED"),
            ("10 0 0 5.443", "[IPV4].443"),
            ("10 0 0 5.51234", "[IPV4].51234"),
            ("10 0 0 5.443.", "[IPV4].443."),
            ("10\t0\t0\t5.443", "[IPV4].443"),
            ("10\u{2009}0\u{2009}0\u{2009}5.443", "[IPV4].443"),
            ("10\u{A0}0\u{A0}0\u{A0}5.443", "[IPV4].443"),
            ("10\u{B7}0\u{B7}0\u{B7}5.443", "[IPV4].443"),
            (".10 0 0 5.443", ".[IPV4].443"),
            // Accepted cost, the shape `1 192 168 1 20` already has: in a run of five the four
            // spaced rules read the first four numbers before this rule runs, so the last octet
            // and the port show. A digit glued to a word counts as a number there (`tcp4`), so a
            // netstat line with its protocol right before the quad shows the same; a follow-up,
            // as main does it to `tcp4 10 0 0 1` too. Running this rule first would move those
            // matches, which the differential below counts as a loss.
            ("1 10 0 0 5.443", "[IPV4] 5.443"),
            ("tcp4 10 0 0 5.443", "tcp[IPV4] 5.443"),
            // Decided on purpose: a one-digit tail is a port too, as after a dotted quad
            // (`10.0.0.1.5` prints `[IPV4].5`), so `10 0 0 1.5` no longer stays a dotted number.
            ("10 0 0 1.5", "[IPV4].5"),
            ("10.0.0.1.5", "[IPV4].5"),
            // Some dots kept: one dot and two spaces, or two dots and one space.
            ("host 10.0 0 1 up", "host [IPV4] up"),
            ("10 0.0 1", "[IPV4]"),
            ("10 0 0.1", "[IPV4]"),
            ("10.0.0 1", "[IPV4]"),
            ("10 0.0.1", "[IPV4]"),
            ("192.168 1 20.", "[IPV4]."),
            ("10.0\u{2009}0\u{A0}1", "[IPV4]"),
            ("10.0 0 1.443", "[IPV4].443"),
            ("10 0.0.5.443", "[IPV4].443"),
            ("5 10.0 0 1", "5 [IPV4]"),
            // Four single digits are refused in the pattern, so the scan moves on one number
            // instead of skipping a refused match (Fable review of CHE-880).
            ("1 2 3.4.55", "1 [IPV4]"),
            ("1 1 0.0.10", "1 [IPV4]"),
            ("(10.0 0 1)", "([IPV4])"),
            // Beside an IPv6 address, through the late hits.
            ("10.0 0 1 : fe80::1", "[IPV6]"),
            ("fe80::1 : 10.0 0 1", "[IPV6]"),
            ("fe80::1 : 192.168 1 20", "[IPV6]"),
            ("fe80::1 : 10 0 0 5.443", "[IPV6].443"),
            // Four single digits go only with a port of two or more digits (Fable review: the
            // partly spaced rule read the port as the fourth octet and showed the first `8`).
            ("8 8 8 8.53", "[IPV4].53"),
            ("1 1 1 1.53", "[IPV4].53"),
            ("9 9 9 9.853", "[IPV4].853"),
            ("8\t8\t8\t8.53", "[IPV4].53"),
            // A dotted IPv4 right after an IPv6 address keeps its own token: the late hits drop a
            // kept-dots quad that overlaps a complete dotted quad (Fable review).
            ("2001:db8::1 192.0.2.1", "[IPV6] [IPV4]"),
            ("fe80::1 192.168.1.20 router", "[IPV6] [IPV4] router"),
            ("nameserver 2001:db8::53 8.8.8.8", "nameserver [IPV6] [IPV4]"),
            ("fe80::1\t192.0.2.1", "[IPV6]\t[IPV4]"),
            // Accepted costs, pinned so a change is a visible decision. A decimal beside spaced
            // numbers reads as a quad with a dot kept, beside an address too; a partly spaced quad
            // with a number after it can start one number later and show the first.
            ("3.14 15 92", "[IPV4]"),
            ("12 34 56.7", "[IPV4]"),
            ("fe80::1 3.14.15", "[IPV6]"),
            ("192 168.1 20 5", "192 [IPV4]"),
            // Also accepted (Claude bot review): a three-part version string followed by a small
            // number has the two-dots-then-a-space shape of `10.0.0 1`.
            ("node 18.17.1 20 packages", "node [IPV4] packages"),
            ("Python 3.11.4 20", "Python [IPV4]"),
            ("macOS 14.2.1 23C71", "macOS [IPV4]C71"),
            ("version 1.2.3 45", "version [IPV4]"),
            // A netstat line with single spaces: `tcp4` and the two queue columns are read first.
            ("tcp4 0 0 10 0 0 5.443 10 0 0 6.51234 ESTABLISHED", "tcp[IPV4] 0 0 5.443 [IPV4].51234 ESTABLISHED"),
        ] {
            XCTAssertEqual(r(input), want, input.debugDescription)
        }
        let counts = live.redact("2001:db8::1 192.0.2.1").report.counts
        XCTAssertEqual(counts["IPV6"], 1)
        XCTAssertEqual(counts["IPV4"], 1)
        // Still in the clear: a tail that goes on as a dotted run or past five digits, a dotted
        // number before the quad, a dot-space-dot pair (two decimals), a run of five with a dot
        // in it (`10.0 0 0 1` is the same shape as `1.10 0 0 1`), four single digits and a
        // first octet of 0.
        for s in ["10 0 0 1.2.3", "10 0 0 5.443.1", "10 0 0 5.123456", "1.10 0 0 1", "2.10 20 30 40",
                  "10.0 0.1", "load average: 1.25 1.30 1.20", "Python 3.11 3.12", "12.5 13.2",
                  "10.0 0 0 1", "10.0 0 0 1 5", "1 2.3 4", "1.2.3 4", "0.10 20 30", "0 0.24 24",
                  "1.5 2.5 3.5 4.5", "v1.2.3.4", "10 0 0 1000.5", "10.0 0 1000", "1 2 3 4.5", "8.8 8 8",
                  // Accepted cost: a partly spaced quad with another number right after it stays.
                  "10.0 0 1 22", "192.168 1 20 64 bytes"] {
            XCTAssertEqual(r(s), s, s.debugDescription)
        }
    }

    /// CHE-856: the live rules against frozen fd9db6a (main before CHE-856) over the golden
    /// lines, the generated grid, the CHE-856 grid and seeded lines with port tails and kept
    /// dots: zero losses, and the new shapes widen a measured number of lines.
    func testNothingHidesLessThanFrozenFd9db6a() throws {
        let frozen = Redactor(rules: Self.frozenFd9Rules), live = Redactor()
        let token = try NSRegularExpression(pattern: #"\[[A-Z0-9_]+\]"#)
        let frozenPatterns = [Self.frozenFd9SpacedQuad, Self.frozenFd9DotEdgeSpacedQuad, Self.frozenFd9OpenSpacedQuad,
                              Self.frozenFd9WideSpacedQuad]
        XCTAssertEqual(Self.frozenFd9Rules.filter { $0.name == "IPV4" && frozenPatterns.contains($0.pattern) }.count, 4)
        XCTAssertEqual(Self.frozenFd9Rules.filter { $0.lateMatcher != nil && $0.name == "IPV6" }.count, 1)
        XCTAssertEqual(Self.frozenFd9Rules.count, Rule.builtin.count - 3)
        // The frozen oracle still masks fd9db6a's shapes and leaves the CHE-856 shapes clear.
        for (input, want) in [
            ("10\u{2009}0\u{2009}0\u{2009}1", "[IPV4]"),
            ("fe80::1 : 10\t0\t0\t1", "[IPV6]"),
            ("10 0 0 5.443", "10 0 0 5.443"),
            ("10 0 0 1.5", "10 0 0 1.5"),
            ("10.0 0 1", "10.0 0 1"),
            ("1 2 3 4 55", "1 2 3 4 55"),
            ("1\u{A0}2\u{A0}3\u{A0}4\u{A0}55", "1\u{A0}2\u{A0}3\u{A0}4\u{A0}55"),
        ] {
            XCTAssertEqual(frozen.redact(input).text, want, input.debugDescription)
        }
        let extra = ["10 0 0 5", "192 168 1 20", ".443", ".51234", ".5", "10.0 0 1", "10.0.0 1", "10 0.0.1",
                     "192.168 1 20", "10 0.0 1", ".", " ", "1.25 1.30", "1 2 3 4 ", "1\u{A0}2\u{A0}3\u{A0}4\u{A0}",
                     "1\u{202F}2\u{202F}3\u{202F}4\u{202F}", "55", "5 "]
        let generated = Self.generatedLines() + Self.che856Lines() + Self.che880Lines()
            + Self.seededLines(5000, extra: extra, seed: 0x856)
        let golden = try Self.goldenLines()
        var lines = 0, skipped = 0, sentinelSkipped = 0, widened = 0, losses = 0
        for s in golden + generated {
            if token.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil {
                skipped += 1; continue
            }
            if Self.holdsSentinel(s) { sentinelSkipped += 1; continue }
            lines += 1
            let a = frozen.redact(s).text, b = live.redact(s).text
            if a != b { widened += 1 }
            if try !Self.hidesAtLeast(b, a, token: token) {
                losses += 1
                if losses <= 10 {
                    XCTFail("the live output shows text frozen fd9db6a hid\n in:     \(s.debugDescription)\n frozen: \(a.debugDescription)\n live:   \(b.debugDescription)")
                }
            }
        }
        print("frozen fd9db6a spaced quad differential: \(lines) lines (\(golden.count) golden, \(generated.count) generated), \(skipped) skipped for a token shape, \(sentinelSkipped) skipped for the sentinel, \(widened) widened, \(losses) losses")
        XCTAssertEqual(losses, 0)
        XCTAssertGreaterThan(lines, 50_000, "the corpus went missing")
        XCTAssertGreaterThan(widened, 1_000, "too few lines widened over frozen fd9db6a: the run proves nothing")
    }

    /// CHE-880: a spaced quad right after four single digits. Every older spaced rule matched the
    /// four single digits, the validator refused them and the scan went on after them, so the
    /// quad one number later was never read and the run printed in full.
    func testSpacedQuadBehindFourSingleDigitsIsRedacted() {
        // "No earlier match moves" rests on this rule running last.
        XCTAssertEqual(Rule.builtin.last?.pattern, Rule.shadowedSpacedQuad)
        let live = Redactor()
        func r(_ s: String) -> String { live.redact(s).text }
        for sep in ["\u{A0}", "\u{202F}", " ", "\t", "\u{2009}", "\u{B7}"] {
            func j(_ parts: [String]) -> String { parts.joined(separator: sep) }
            XCTAssertEqual(r(j(["1", "2", "3", "4", "55"])), "1\(sep)[IPV4]", sep.debugDescription)
            // Still in the clear: four or more single digits alone, a first octet of 0.
            for s in [j(["1", "2", "3", "4"]), j(["1", "2", "3", "4", "5"]), j(["1", "2", "3", "4", "5", "6", "7"]),
                      j(["0", "0", "24", "24"]), j(["1", "0", "2", "3", "44"]), j(["1", "0", "0", "1", "53"]),
                      j(["1", "2", "3", "4"]) + "\n55", j(["1", "2", "3", "4"]) + sep + sep + "55"] {
                XCTAssertEqual(r(s), s, s.debugDescription)
            }
        }
        for (input, want) in [
            ("1 2 3 4 55 66", "1 [IPV4] 66"),
            ("1 2 3 4 5 66", "1 2 [IPV4]"),
            ("9 1 2 3 44", "9 [IPV4]"),
            ("0 1 2 3 4 55", "0 1 [IPV4]"),
            ("1 2 3 4 55.", "1 [IPV4]."),
            ("x 1 2 3 4 192 z", "x 1 [IPV4] z"),
            ("1\u{2009}2\u{A0}3\u{202F}4\t55", "1\u{2009}[IPV4]"),
            ("1 2 3 4 55 : fe80::1", "1 [IPV6]"),
            ("1 2 3 4 55.443", "1 [IPV4].443"),
            ("2 4 6 8 10", "2 [IPV4]"),
            // No earlier match moved: the older rules still read these first.
            ("1 2 3 4 10 20 30 40", "1 2 3 4 [IPV4]"),
            ("1 2 3 4 5 6 7 8 9 10 11 12", "1 2 3 4 5 6 7 8 [IPV4]"),
            // Accepted cost, pinned: a counting row reads as a quad once a two-digit number ends it.
            ("1 2 3 4 5 6 7 8 9 10", "1 2 3 4 5 6 [IPV4]"),
            ("v 1 2 3 4 10", "v 1 [IPV4]"),
        ] {
            XCTAssertEqual(r(input), want, input.debugDescription)
        }
    }
}
