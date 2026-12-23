import XCTest
@testable import CheapshotPortable

/// CHE-623: the count correction for tokens taken in inside a token taken in whole runs at the
/// very end of ``Redactor/redact(_:)``, after every read of the counts that decides what is
/// masked (the markup ledger and the typed-key check). These properties pin that it changes the
/// report and never the text, on seeded cases built like the review's ledger fuzz: one to three
/// lines that mix take-backs, then a line whose key placeholder is typed plainly, as entities
/// or as RTF escapes. No main build is needed: with ``Redactor/correctsDeferredCounts`` off the
/// arithmetic is main's.
final class RedactorCountInvarianceTests: XCTestCase {
    // Test tokens are built from pieces so no secret scanner reads this file as a secret.
    private static let m = GoldenTests.joinMarker
    private static let pat = GoldenTests.assemble("gh" + m + "p_aB3dE6gH9jK2mN5pQ8sT" + m + "1vW4yZ7bC0eF3hI6k")
    private static let aws = GoldenTests.assemble("AKIA" + m + "IOSFODNN7" + m + "EXAMPLE")
    private static let low = GoldenTests.assemble("abcdefgh" + m + "ijklmnopqrstuvwx")
    private static let tail = GoldenTests.assemble("9f8e7d6c5b" + m + "4a3f2e1d0c")
    private static let b64 = GoldenTests.assemble("dXNlcjpodW50" + m + "ZXIyeFE5eno")
    private static let pat2 = GoldenTests.assemble("gh" + m + "p_Zz9yY8xX7wW6vV5uU4tT" + m + "3sS2rR1qQ0pP9oO8n")

    /// The lines of the review's ledger fuzz (absorbed take-backs mixed with plain ones), plus a
    /// password line and lines for the custom rules below.
    private static let pool: [String] = [
        "Authorization: Bearer xy-\(pat)==\(pat)=.\(pat)\u{200B}more",
        "Bearer xy-\(pat)==abc-\(pat)-z9",
        "Bearer \(pat)==\(tail)",
        "Bearer xy-\(pat)==\(tail).",
        "Authorization: Bearer \(low)==\(tail)",
        "X\u{200B}Bearer \(pat)==Zm9v.",
        "X-Api-Key: Bearer xy-\(pat)==\(pat)\u{200B}z",
        "Authorization: Bearer \(pat)-zz=/\(tail)",
        "Authorization: Bearer xy-\(aws)==\(aws)=.\(aws)\u{200B}more",
        "Bearer xy-\(aws)==abc-\(aws)-z9",
        "token: \(pat)\u{200B}q Bearer xy-\(pat)==abc-\(pat)-z9",
        "Authorization: Basic \(b64)==\(pat)\u{200B}more",
        "password=hunter2xQ9zz",
        "wrap: Bearer \(low)==\(tail) and \(pat)",
        "X-Wrap: Bearer-\(pat)",
        "pair(Bearer \(low)==\(tail), \(aws))",
        // CHE-859 and CHE-860: lines for the post rules below (rules placed after the built-ins).
        "late<abs(pair(\(pat)))> x",
        "abs(pair(\(pat), \(aws)))",
        "late<pair(Bearer \(low)==\(tail), \(aws))>",
        "lateb<\(pat)>, latea<[SECRET], Bearer xy-[GITHUB_PAT]==\(tail)> late<abs([GITHUB_PAT])>",
        "latea<outer{pair(\(pat))}> same(\(aws))",
    ]

    /// Custom rules for the wrap lines of the pool. Custom rules run before the built-ins, so these
    /// take raw text, not built-in tokens: the custom mode reaches the CHE-623 correction through
    /// the built-in Authorization path only. Rules placed after the built-ins are not pinned here.
    private static let wrap = [
        Rule(name: "LINE", pattern: #"(?m)^wrap: .*$"#),
        Rule(name: "HDR", pattern: #"X-Wrap: \S+"#),
        Rule(name: "TWO", pattern: #"Authorization: [^\n]+\n[^\n]+"#),
        Rule(name: "PAIR", pattern: #"pair\([^)\n]*\)"#),
    ]

    /// Swift: the ranges of `pattern` in `s`, for the late-only rules below.
    private static func ranges(_ pattern: String, _ s: String) -> [NSRange] {
        let re = try! NSRegularExpression(pattern: pattern)
        return re.matches(in: s, range: NSRange(location: 0, length: (s as NSString).length)).map(\.range)
    }

    /// CHE-859 and CHE-860 (Fable F2 on CHE-623): rules placed after the built-ins, so they take
    /// built-in tokens in whole (the `absorbed` path), one of them absorbing (`abs(...)`), with
    /// late-only rules in front whose pending hits take those tokens in at the end step. The same
    /// rules as the review's differential harness.
    static let postRules: [Rule] = [
        Rule(name: "LATE", pattern: "(?!)", lateMatcher: { ranges(#"late<[^>\n]*>"#, $0) }),
        Rule(name: "LATEA", pattern: "(?!)", lateMatcher: { ranges(#"latea<[^>\n]*>"#, $0) }, absorbsPlaceholder: true),
        Rule(name: "BEARER", pattern: "(?!)", lateMatcher: { ranges(#"lateb<[^>\n]*>"#, $0) }),
    ] + Rule.builtin + [
        Rule(name: "PAIR", pattern: #"pair\([^)\n]*\)"#),
        Rule(name: "GITHUB_PAT", pattern: #"same\([^)\n]*\)"#),
        Rule(name: "ABS", pattern: #"abs\([^)\n]*\)"#, absorbsPlaceholder: true),
        Rule(name: "OUTER", pattern: #"outer\{[^}\n]*\}"#),
    ]

    enum Mode: CaseIterable { case plain, custom, markup, rtf, post, postmarkup }

    /// Swift: a SplitMix64 generator, so the cases are the same on every run and platform.
    struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// `n` seeded inputs for `mode`: one to three pool lines, then a typed key placeholder line,
    /// first or last.
    static func cases(_ mode: Mode, n: Int, seed: UInt64) -> [String] {
        var g = Seeded(state: seed)
        let (lb, rb, sep, pre, post): (String, String, String, String, String)
        switch mode {
        case .plain, .custom, .post: (lb, rb, sep, pre, post) = ("[", "]", "\n", "", "")
        case .markup, .postmarkup: (lb, rb, sep, pre, post) = ("&#91;", "&#93;", "\n", "", "")
        case .rtf: (lb, rb, sep, pre, post) = ("\\'5b", "\\'5d", "\\par ", "{\\rtf1\\ansi ", "\\par}")
        }
        var finals = ["GITHUB_PAT", "AWS_KEY", "BEARER", "SECRET", "BASIC_AUTH"].map { "Bearer \(lb)\($0)\(rb)==\(tail)" }
        finals += ["Bearer [GITHUB_PAT]==\(tail)", "Bearer xy-\(lb)GITHUB_PAT\(rb)==\(tail)"]
        return (0..<n).map { _ in
            var lines = (0..<Int.random(in: 1...3, using: &g)).map { _ in pool.randomElement(using: &g)! }
            let f = finals.randomElement(using: &g)!
            if Bool.random(using: &g) { lines.append(f) } else { lines.insert(f, at: 0) }
            return pre + lines.joined(separator: sep) + post
        }
    }

    private static func redactor(_ mode: Mode, corrects: Bool) -> Redactor {
        var r: Redactor
        switch mode {
        case .custom: r = Redactor(customRules: wrap)
        case .post, .postmarkup: r = Redactor(rules: postRules)
        default: r = Redactor()
        }
        r.correctsDeferredCounts = corrects
        return r
    }

    /// Swift: one run of `input` in `mode`, with a ledger of the caller's so its placed names can
    /// be read after a markup or RTF call (``Redactor/redactMarkup(_:format:)`` keeps a ledger
    /// it is given).
    static func run(_ input: String, _ mode: Mode, corrects: Bool) -> (text: String, counts: [String: Int], placed: Set<String>) {
        var r = redactor(mode, corrects: corrects)
        let out: (text: String, report: RedactionReport)
        switch mode {
        case .plain, .custom, .post:
            out = r.redact(input)  // no ledger, as in a plain call: placed stays empty
        case .markup, .postmarkup:
            r.ledger = Redactor.PlaceholderLedger(input: input, format: .markup)
            out = r.redactMarkup(input, format: .markup)
        case .rtf:
            r.ledger = Redactor.PlaceholderLedger(input: input, format: .rtf)
            out = r.redactMarkup(input, format: .rtf)
        }
        return (out.text, out.report.counts, r.ledger?.placed ?? [])
    }

    /// How many seeded cases each mode runs. About 5,000 in all.
    static let perMode = 1_250

    /// P1 and P2: the correction never changes the text or the ledger's placed names, and it only
    /// lowers counts: never below one, and never an empty report where the uncorrected one had a
    /// name (the markup split views read an empty report as nothing masked). The one raise is the
    /// CHE-860 floor (a count main took below zero), so a count is at most main's, floored at
    /// zero, plus the `[NAME]`s the text shows.
    func testCorrectionChangesOnlyCounts() throws {
        for (i, mode) in Mode.allCases.enumerated() {
            let cases = Self.cases(mode, n: Self.perMode, seed: 0x623 + UInt64(i))
            let lowered = try Sharded.run { shard, of in
                var lowered = 0
                for k in stride(from: shard, to: cases.count, by: of) {
                    let c = cases[k]
                    let on = Self.run(c, mode, corrects: true), off = Self.run(c, mode, corrects: false)
                    Sharded.report {
                        XCTAssertEqual(on.text, off.text, "\(mode) text: \(c.debugDescription)")
                        XCTAssertEqual(on.placed, off.placed, "\(mode) ledger: \(c.debugDescription)")
                        // Walk the names without the correction too, so a name it took off is checked.
                        XCTAssertEqual(on.counts.isEmpty, off.counts.isEmpty, "\(mode) empty: \(c.debugDescription)")
                        XCTAssertTrue(Set(on.counts.keys).isSubset(of: off.counts.keys), "\(mode) names: \(c.debugDescription)")
                        for (name, k0) in off.counts {
                            guard let k = on.counts[name] else { continue }
                            XCTAssertGreaterThan(k, 0, "\(mode) \(name): \(c.debugDescription)")
                            XCTAssertLessThanOrEqual(k, max(k0, 0) + Self.placeholders(on.text)[name, default: 0],
                                                     "\(mode) \(name): \(c.debugDescription)")
                        }
                    }
                    if on.counts != off.counts { lowered += 1 }
                }
                return lowered
            }.reduce(0, +)
            // The cases must reach the correction, or the properties above prove nothing.
            XCTAssertGreaterThan(lowered, 0, "\(mode): no case changed a count")
        }
    }

    /// The correction rule itself: lowered by what is owed, a name taken off when nothing is left,
    /// and the counts kept as they are when every name would go (so a report with names never comes
    /// back empty). A count already below one (CHE-860) is taken off only while another name stays.
    func testCorrectedCountsNeverEmptyAReport() {
        XCTAssertEqual(Redactor.correctedCounts(["BEARER": 3], owed: ["BEARER": 1]), ["BEARER": 2])
        XCTAssertEqual(Redactor.correctedCounts(["BEARER": 2, "GITHUB_PAT": 1], owed: ["GITHUB_PAT": 1]), ["BEARER": 2])
        XCTAssertEqual(Redactor.correctedCounts(["GITHUB_PAT": 1], owed: ["GITHUB_PAT": 1]), ["GITHUB_PAT": 1])
        XCTAssertEqual(Redactor.correctedCounts(["A": 1, "B": 2], owed: ["A": 1, "B": 5]), ["A": 1, "B": 2])
        XCTAssertEqual(Redactor.correctedCounts(["A": 2, "B": -1], owed: ["B": 1]), ["A": 2])
        XCTAssertEqual(Redactor.correctedCounts(["A": 2], owed: ["C": 1]), ["A": 2])
        XCTAssertEqual(Redactor.correctedCounts([:], owed: ["A": 1]), [:])
        // CHE-860: a count below one goes whether or not it is owed, while another name stays.
        XCTAssertEqual(Redactor.correctedCounts(["A": 2, "B": -1], owed: [:]), ["A": 2])
        XCTAssertEqual(Redactor.correctedCounts(["A": 2, "B": 0], owed: ["A": 1]), ["A": 1])
        XCTAssertEqual(Redactor.correctedCounts(["B": -1], owed: [:]), ["B": 1])
        // Emptied by what A is owed: A stands as it was; B, lifted to zero by the floor, is not raised.
        XCTAssertEqual(Redactor.correctedCounts(["A": 1, "B": 0], owed: ["A": 1]), ["A": 1])
        XCTAssertEqual(Redactor.correctedCounts(["A": 1, "B": -1], owed: ["A": 1]), ["A": 1])
    }

    /// CHE-859 and CHE-860: the review's fixed inputs with the post rules. Each gives the same
    /// text with and without the correction (the text main gives), and the corrected report
    /// counts exactly the placeholders the text shows: no name left over for a token another
    /// one took in (859), and no count below one (860).
    func testPostRuleInputsCountWhatIsShown() {
        let pat = Self.pat, aws = Self.aws, low = Self.low, tail = Self.tail
        let cases: [(String, String, [String: Int])] = [
            // 859: ABS takes `[PAIR]` in whole, which had taken `[GITHUB_PAT]` in whole.
            ("late<abs(pair(\(pat)))> x", "[LATE] x", ["LATE": 1]),
            // 859: `[AWS_KEY]` is placed before any late hit is recorded, then PAIR takes it in.
            ("pair(Bearer \(low)==\(tail), \(aws))", "[BEARER]", ["BEARER": 1]),
            ("abs(pair(\(pat), \(aws)))", "[ABS]", ["ABS": 1]),
            // 860: GITHUB_PAT went to -1.
            ("lateb<\(pat)>, latea<[SECRET], Bearer xy-[GITHUB_PAT]==\(tail)> late<abs([GITHUB_PAT])>",
             "[BEARER], [LATEA] [LATE]", ["BEARER": 1, "LATEA": 1, "LATE": 1]),
        ]
        for (input, text, counts) in cases {
            let on = Self.run(input, .post, corrects: true), off = Self.run(input, .post, corrects: false)
            XCTAssertEqual(off.text, text, input.debugDescription)
            XCTAssertEqual(on.text, off.text, input.debugDescription)
            XCTAssertEqual(on.counts, counts, input.debugDescription)
        }
    }

    /// Fable review of CHE-859/860: inputs where a late take-back spends a typed `[NAME]` that a
    /// later absorbing rule spends again (F1), and where the end step took a count below zero
    /// (F2). The text is main's, and no name the text shows (beyond what the input typed) counts
    /// less than it shows: GITHUB_PAT stays at 1 where main had 1, BEARER is floored to 1.
    func testReviewInputsNeverCountBelowWhatIsShown() {
        let pat = Self.pat, pat2 = Self.pat2, low = Self.low, tail = Self.tail
        let cases: [(String, String, Int)] = [
            ("latea<Bearer xy-[GITHUB_PAT]==\(tail)> abs(pair(\(pat))) more \(pat)", "GITHUB_PAT", 1),
            ("abs(Bearer xy-\(pat)==[GITHUB_PAT]==\(tail)) abs([GITHUB_PAT]) abs(pair(\(pat))) \(pat2)", "GITHUB_PAT", 1),
            ("lateb<abs([BEARER]) Bearer \(low)==\(tail) latea<Bearer xy-[BEARER]==\(tail)>", "BEARER", 1),
            ("late<Bearer \(low)==\(tail)> latea<Bearer xy-[BEARER]==\(tail)> abs([BEARER]) lateb<x>", "BEARER", 1),
        ]
        for (input, name, least) in cases {
            let on = Self.run(input, .post, corrects: true), off = Self.run(input, .post, corrects: false)
            XCTAssertEqual(on.text, off.text, input.debugDescription)
            XCTAssertTrue(Self.placeholders(on.text)[name, default: 0] >= 1, on.text)
            XCTAssertEqual(on.counts[name], least, "\(input.debugDescription) -> \(on.text.debugDescription) \(on.counts)")
            XCTAssertTrue(on.counts.values.allSatisfy { $0 > 0 }, "\(on.counts)")
        }
    }

    /// Swift: the `[NAME]`s in `text`, with entity and RTF spellings read as brackets.
    private static func placeholders(_ text: String) -> [String: Int] {
        var t = text
        for (a, b) in [("&#91;", "["), ("&#93;", "]"), ("\\'5b", "["), ("\\'5d", "]")] { t = t.replacingOccurrences(of: a, with: b) }
        return BearerTail.placeholderCounts(in: t[...])
    }

    /// P3: in plain and custom-rule text the corrected count of each name is at least the number
    /// of `[NAME]`s the output shows beyond the ones the input already had. This holds for tokens
    /// printed on one line: a token printed over several lines counts once, so a fence line in the
    /// pool would need a token-aware check here.
    func testPlainCountsNeverUnder() throws {
        for (i, mode) in [Mode.plain, .custom, .post].enumerated() {
            let cases = Self.cases(mode, n: Self.perMode, seed: 0x6230 + UInt64(i))
            _ = try Sharded.run { shard, of in
                for j in stride(from: shard, to: cases.count, by: of) {
                    let c = cases[j], on = Self.run(c, mode, corrects: true)
                    let typed = Self.placeholders(c)
                    for (name, k) in Self.placeholders(on.text) where k > typed[name, default: 0] {
                        Sharded.report {
                            XCTAssertGreaterThanOrEqual(on.counts[name, default: 0], k - typed[name, default: 0],
                                                        "\(mode) \(name): \(c.debugDescription) -> \(on.text.debugDescription)")
                        }
                    }
                }
            }
        }
    }

    /// The review's fixed inputs for the ledger hole (an absorbed take-back 2 to 1, then a plain
    /// take-back 1 to 0): the text is the same with and without the correction, the padded tail
    /// stays masked, and the call counts what it shows.
    func testLedgerHoleInputs() {
        let line1 = Self.pool[0], line2 = Self.pool[1]
        let last = "Bearer &#91;GITHUB_PAT&#93;==" + Self.tail
        let markup = [line1 + "\n" + line2 + "\n" + last, line1 + "\n" + last,
                      line2 + "\n" + line1 + "\n" + last, line1 + "\n" + line2 + "\n" + line2 + "\n" + last]
        let rtf = ["{\\rtf1\\ansi " + line1 + "\\par " + line2 + "\\par Bearer \\'5bGITHUB_PAT\\'5d==" + Self.tail + "\\par}"]
        for (mode, inputs) in [(Mode.markup, markup), (.rtf, rtf)] {
            for c in inputs {
                let on = Self.run(c, mode, corrects: true), off = Self.run(c, mode, corrects: false)
                XCTAssertEqual(on.text, off.text, "\(mode): \(c.debugDescription)")
                XCTAssertEqual(on.placed, off.placed, "\(mode): \(c.debugDescription)")
                XCTAssertFalse(on.text.contains(Self.tail) || on.text.contains(Self.pat), on.text)
                XCTAssertTrue(on.placed.contains("GITHUB_PAT"), "\(mode): \(c.debugDescription)")
            }
        }
    }
}
