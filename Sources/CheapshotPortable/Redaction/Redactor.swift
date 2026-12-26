import Foundation

public struct RedactionReport: Equatable {
    public var counts: [String: Int] = [:]
    public var total: Int { counts.values.reduce(0, +) }
    public init(counts: [String: Int] = [:]) { self.counts = counts }
}

public struct Redactor {
    public let rules: [Rule]
    /// Rules whose pattern did not compile. They run as nothing, so a caller that built the
    /// redactor from untrusted rules must check this (or use ``init(validating:)``).
    public let compileFailures: [Rule]
    private let compiled: [Compiled]
    /// Set only for the run of one ``redactMarkup(_:format:)`` call, on a copy of this redactor:
    /// what tells a placed `[NAME]` from a typed one across that call's `redact` passes
    /// (pre-push review of cada361c). Nil for a plain ``redact(_:)``.
    var ledger: PlaceholderLedger?
    /// CHE-623: whether ``redact(_:)`` applies the count correction it defers to its very end
    /// (``FenceTrack/deferredTakeBacks``). Internal, for the tests only: with it off the report
    /// is main's arithmetic, and the text is the same either way, since the correction runs after
    /// every read of the counts that decides what is masked.
    var correctsDeferredCounts = true
    /// CHE-903: when set, every name a ``redact(_:)`` call counts is added here, before the
    /// deferred count corrections (so a name a correction takes back is still named). Nil by
    /// default, which changes nothing.
    public var tally: RuleTally?

    /// Swift: the placeholders of one ``redactMarkup(_:format:)`` call. Each markup view runs a
    /// `redact` of its own over text an earlier pass already masked (`Bearer [GITHUB_PAT]==<tail>`
    /// in the decoded source, after the source pass placed the key and stopped at `&#61;`), so
    /// that pass's report counts none of the names the earlier passes placed. A class, so every
    /// pass of the call writes to the same one.
    final class PlaceholderLedger {
        /// Every name a pass of this call counted.
        var placed: Set<String> = []
        private let input: String
        let format: MarkupDecode.Format
        /// RTF only: false for the old reading (CHE-498), so its typed counts read Word's variant
        /// words as plain groups, as that reading's own views do.
        private let variants: Bool
        private var typedCache: [String: Int]?
        init(input: String, format: MarkupDecode.Format, variants: Bool = true) {
            self.input = input; self.format = format; self.variants = variants
        }
        /// How many of each `[NAME]` the raw input held, read in the raw text and in each way a
        /// view reads it (an entity-written `&#91;TOKEN&#93;` is typed too), the most of any;
        /// made on first use.
        var typed: [String: Int] {
            if let typedCache { return typedCache }
            let views: [String]
            switch format {
            case .markup:
                views = [input, MarkupDecode.decodedSource(input), MarkupDecode.decodeReferencesToFixedPoint(input),
                         MarkupDecode.renderedText(input)]
            case .rtf:
                views = [input, MarkupDecode.rtfText(input, variants: variants),
                         MarkupDecode.rtfText(input, separated: true, variants: variants)]
            }
            var out: [String: Int] = [:]
            for v in views {
                for (n, k) in BearerTail.placeholderCounts(in: v[...]) { out[n] = max(out[n, default: 0], k) }
            }
            typedCache = out
            return out
        }
    }

    /// A rule with its regex built once.
    private struct Compiled {
        let rule: Rule
        let re: NSRegularExpression
        /// False for a builtin. No builtin crosses a newline (`testNewRulesStayOnOneLine`), so
        /// only the other rules get the fence-free second reading in ``redact(_:)``.
        let readsPastFences: Bool
        /// The pattern holds `\b`, which looks through a format character or combining mark
        /// (CHE-625, ``isTransparent(_:)``): such a rule also reads the text with those
        /// characters as spaces (``formatSpaced(_:)``).
        var readsWordEdges: Bool { rule.pattern.contains("\\b") }
    }

    /// Name and pattern of every builtin, to tell a builtin from a custom rule.
    private static let builtinKeys = Set(Rule.builtin.map { $0.name + "\u{0}" + $0.pattern })

    public struct CompileError: Error, Equatable, CustomStringConvertible {
        public let failures: [String]
        public var description: String {
            "rules do not compile: " + failures.joined(separator: ", ")
        }
    }

    /// A rule whose pattern will not compile is skipped and listed in ``compileFailures``.
    /// ``RuleFile`` is the validating entry point for anything a user wrote and rejects an
    /// uncompilable pattern before a `Redactor` is ever built.
    public init(rules: [Rule] = Rule.builtin) {
        self.rules = rules
        var compiled: [Compiled] = []
        var failures: [Rule] = []
        for rule in rules {
            guard let re = try? NSRegularExpression(pattern: rule.pattern, options: rule.options) else {
                failures.append(rule); continue
            }
            compiled.append(Compiled(rule: rule, re: re,
                                     readsPastFences: !Self.builtinKeys.contains(rule.name + "\u{0}" + rule.pattern)))
        }
        self.compiled = compiled
        self.compileFailures = failures
    }

    /// Same as ``init(rules:)`` but throws ``CompileError`` naming every rule that did not compile.
    public init(validating rules: [Rule]) throws {
        self.init(rules: rules)
        if !compileFailures.isEmpty {
            throw CompileError(failures: compileFailures.map(\.name))
        }
    }

    /// Custom rules go first so they win over the built-ins.
    public init(customRules: [Rule]) {
        self.init(rules: customRules + Rule.builtin)
    }

    /// How far after a hit of a rule with ``Rule/cueRules`` a named later rule's hit may start
    /// and still count as cued from inside that hit: BANK_ACCT's lookbehind allows up to 20
    /// characters that are not digits or a line break between its cue word and the number.
    /// Counted in Unicode scalars, as ICU counts the lookbehind (Neon review, N1-5).
    static let cueReach = 20

    /// The characters ICU's `\b` looks through (CHE-625): ICU skips every character of general
    /// category Cf (format) and every Grapheme_Extend character when it decides a word edge.
    /// That is the soft hyphen, zero width space, ZWNJ, ZWJ, word joiner, BOM, bidi marks,
    /// embeddings and isolates and the Arabic letter mark (Neon review of the CHE-624 branch,
    /// N1-5), and also the format characters outside the BMP (tags, U+110BD, U+13430, U+1BCA0)
    /// and the combining marks and variation selectors (U+0301, U+034F, U+FE0F) (Fable review
    /// of the CHE-624 branch, F-1: the per-unit check missed both). None is below U+00AD, so
    /// ASCII and Latin-1 text costs one compare per scalar.
    static func isTransparent(_ v: Unicode.Scalar) -> Bool {
        v.value >= 0x00AD && (v.properties.generalCategory == .format || v.properties.isGraphemeExtend)
    }

    /// Swift (CHE-625): `text` with every ``isTransparent(_:)`` scalar written as spaces, one per
    /// UTF-16 unit (two for a scalar outside the BMP), so the view has the same UTF-16 length and
    /// an offset there is the same offset in `text`; nil when it holds none. One pass, linear.
    static func formatSpaced(_ text: String) -> String? {
        var u: [UInt16] = []
        u.reserveCapacity(text.utf16.count)
        var changed = false
        for v in text.unicodeScalars {
            if isTransparent(v) {
                changed = true
                u.append(0x20)
                if v.value > 0xFFFF { u.append(0x20) }
            } else {
                u.append(contentsOf: UTF16.encode(v)!)
            }
        }
        return changed ? String(decoding: u, as: UTF16.self) : nil
    }

    public func redact(_ input: String) -> (text: String, report: RedactionReport) {
        var text = input
        var report = RedactionReport()
        // `[NAME]`s the input already had (user text), built only when an absorbing rule hits.
        var typed: [String: Int]?
        // Early fence-free reading (see ``FenceTrack``): only when a custom rule could cross a
        // fence, so builtin-only redaction costs exactly what it did before. A rule's late hits
        // (``Rule/lateMatcher``) turn the track on below when there are any. Off, it only keeps
        // the tokens for the count bookkeeping (``FenceTrack/on``).
        var track = FenceTrack(on: compiled.contains(where: \.readsPastFences) && FenceFreeView.mayHaveFence(input))
        // CHE-625: the spaced reading below runs only when the input holds a format character
        // or a combining mark (``isTransparent(_:)``),
        // so text without one costs what it did before.
        let hasFormatUnit = input.unicodeScalars.contains(where: Self.isTransparent)
        /// The text with its format characters as spaces, made on first use and dropped when a
        /// rule's replace changes the text (`.some(nil)`: it holds none).
        var spaced: String?? = nil
        for (index, c) in compiled.enumerated() {
            let plainHits = hits(of: c, in: text)
            // Alongside its own plain pass, a custom rule also reads the text with its fence
            // lines taken out: the same text it reads when there is no fence, before a later
            // rule (a builtin) replaces its cue (`-----BEGIN ... PRIVATE KEY-----`, an email).
            // It reads the same text the plain hits come from, before they are replaced: a rule
            // whose second part also matches a fence line (`...KEY-----\n\S+`) takes the fence
            // as its next line in the plain pass, and a reading after that replace would never
            // see the line after the fence. Its hits are only recorded here and replaced at the
            // end, so no later rule loses its own cue to them (`foo\npassword` would hide
            // `password: ...` from SECRET). A recorded hit that overlaps a plain hit grows to
            // cover that token in ``FenceTrack/shift(_:length:name:)`` and takes it in at the end.
            if c.readsPastFences, track.on, let view = FenceFreeView(text) {
                let plainNow = Set(plainHits)
                for r in hits(of: c, in: view.text).compactMap({ view.originalRange(of: $0, in: text) })
                where !plainNow.contains(r) {
                    let ns = NSRange(r, in: text)
                    track.pending.append(.init(start: ns.location, end: NSMaxRange(ns), name: c.rule.name, order: index))
                }
            }
            // Late hits (``Rule/lateMatcher``, the Cookie scanner): read on the same text as the
            // plain hits and recorded the same way as the early fence-free hits above, so they
            // are replaced only at the end. Every later rule reads exactly the text it reads
            // without them, so the end result hides at least what the plain passes hide.
            // Each one widens to Character boundaries first (``characterAligned(_:in:)``,
            // CHE-243): a hit that starts inside a Character (`"` + U+0301) used to be dropped
            // wherever Foundation will not convert it (Linux, Windows).
            var lateNow: [NSRange] = []
            if let late = c.rule.lateMatcher {
                let plainNow = Set(plainHits.map { NSRange($0, in: text) })
                lateNow = lateHits(of: c, late, in: text, input: input, report: report)
                let extra = lateNow.filter { $0.length > 0 }
                    .compactMap { Self.characterAligned($0, in: text).map { NSRange($0, in: text) } }
                    .filter { !plainNow.contains($0) }
                // Neon review of the CHE-624 branch, N1-7: a late hit of a rule that absorbs
                // placeholders (`Bearer xy-[GITHUB_PAT]==[GITHUB_PAT]==<tail>`) swallows the
                // placeholders outside this rule's own plain hits too. Their counts go back now,
                // as the plain hits' do below, unless the track already holds them as tokens,
                // whose counts the end step takes back itself: one token, one count.
                if c.rule.absorbsPlaceholder, !extra.isEmpty {
                    let units = Array(text.utf16)
                    let tokenStarts = Set(track.tokens.filter { !$0.shadow }.map(\.start))
                    var shadowsTaken: [NSRange] = []
                    for r in extra {
                        for p in BearerTail.placeholderRanges(in: units, within: r)
                        where !tokenStarts.contains(p.location)
                            && !plainNow.contains(where: { NSIntersectionRange($0, p).length > 0 }) {
                            if typed == nil { typed = BearerTail.placeholderCounts(in: input[...]) }
                            let covered = String(decoding: units[p.location..<NSMaxRange(p)], as: UTF16.self)
                            Self.takeBackPlaceholders(in: Substring(covered), typed: &typed!, report: &report)
                            // CHE-859: a token placed before the track was on is taken back here,
                            // like any `[NAME]`; what it had taken in whole goes with it (owed).
                            shadowsTaken.append(p)
                            // Fable review of CHE-859, F1: a typed `[NAME]` this take-back spends
                            // stays in the text until the end step, so a later absorbing rule can
                            // spend it again and take back a real count. The CHE-859 amounts owed
                            // for such a name are not given back (``FenceTrack/lateTaken``).
                            track.lateTaken.formUnion(BearerTail.placeholderCounts(in: Substring(covered)).keys)
                        }
                    }
                    track.takeBackShadows(at: shadowsTaken)
                }
                if !extra.isEmpty {
                    track.on = true
                    for r in extra {
                        track.pending.append(.init(start: r.location, end: NSMaxRange(r), name: c.rule.name, order: index))
                    }
                }
            }
            // CHE-625: ICU's `\b` looks through a format character, so a key with one between it
            // and a letter (`<key><U+200B>X`) never ends at a word edge and no rule with `\b` in
            // its pattern takes it. Such a rule also reads the text with those characters as
            // spaces (same offsets). Its hits there that its plain pass did not find are recorded
            // like the cue hits below: soft, so one only fills a hole and is dropped when other
            // tokens cover it whole by the end (`token=<v><U+200B><v>` stays one SECRET).
            // Neon review of the CHE-624 branch: the rule's late hits read that copy too (N1-4:
            // a padded Bearer tail after `X<U+200B>Bearer`), skipping those the text itself gave;
            // and the copy is made once per change of the text, not once per rule (N1-9).
            if hasFormatUnit, c.readsWordEdges {
                if spaced == nil { spaced = .some(Self.formatSpaced(text)) }
                if let view = spaced ?? nil {
                    let plainNow = Set(plainHits.map { NSRange($0, in: text) })
                    var found = hits(of: c, in: view).map { NSRange($0, in: view) }
                    if let late = c.rule.lateMatcher {
                        let own = Set(lateNow)
                        let more = lateHits(of: c, late, in: view, input: input, report: report)
                        found += more.filter { $0.length > 0 && !own.contains($0) }
                    }
                    for h in found {
                        guard let a = Self.characterAligned(h, in: text) else { continue }
                        let r = NSRange(a, in: text)
                        if plainNow.contains(r) { continue }
                        track.on = true
                        track.pending.append(.init(start: r.location, end: NSMaxRange(r), name: c.rule.name, order: index, soft: true))
                    }
                }
            }
            // Cue rules (``Rule/cueRules``): each later rule named there also reads the text now,
            // before this rule's hits replace a cue word it needs. Its hits there that do not
            // overlap one of this rule's and start at most ``cueReach`` units after one, on the
            // same line, are recorded like the late hits above: the cue sat in that hit. A hit
            // anywhere else is left to that rule's own pass, so a cue elsewhere never relabels
            // another rule's hit (`acct <card>` stays CARD). Such a hit is soft: if other rules'
            // tokens cover it whole by the end, it is dropped, so it only fills a hole and never
            // relabels (`sid=acct:x <card>` stays CARD; Neon review, N1-2). Only when this rule
            // hit, so text it leaves alone costs nothing more. Both lists are sorted: one merge walk.
            if !c.rule.cueRules.isEmpty, !plainHits.isEmpty {
                let own = plainHits.map { NSRange($0, in: text) }.sorted { $0.location < $1.location }
                let ns = text as NSString
                for (later, d) in compiled.enumerated() where later > index && c.rule.cueRules.contains(d.rule.name) {
                    var k = 0  // the first own hit that ends after the current hit's start
                    for h in hits(of: d, in: text).map({ NSRange($0, in: text) }).sorted(by: { $0.location < $1.location }) {
                        while k < own.count, NSMaxRange(own[k]) <= h.location { k += 1 }
                        if k < own.count, own[k].location < NSMaxRange(h) { continue }  // overlaps an own hit
                        guard k > 0 else { continue }
                        let gap = NSRange(location: NSMaxRange(own[k - 1]), length: h.location - NSMaxRange(own[k - 1]))
                        let between = ns.substring(with: gap)
                        guard between.unicodeScalars.count <= Self.cueReach,
                              between.rangeOfCharacter(from: .newlines) == nil else { continue }
                        track.on = true
                        track.pending.append(.init(start: h.location, end: NSMaxRange(h), name: d.rule.name, order: later, soft: true))
                    }
                }
            }
            if c.rule.absorbsPlaceholder {
                if !plainHits.isEmpty, typed == nil { typed = BearerTail.placeholderCounts(in: input[...]) }
                for r in plainHits { Self.takeBackPlaceholders(in: text[r], typed: &typed!, report: &report) }
            }
            Self.replace(plainHits, with: c.rule.name, in: &text, report: &report, track: &track,
                         keepsCounts: !c.rule.absorbsPlaceholder)
            if !plainHits.isEmpty { spaced = nil }
        }
        // Second reading, for rules that may span lines: the text with its code-fence lines
        // taken out. ``Layout/text(_:)`` puts a ```` ``` ```` line between a fenced line and the
        // unfenced line after it, and a document may hold fences of its own, so a custom rule
        // whose pattern spans two lines (`creds-begin\n[0-9a-f]{20}`) never matched across one
        // and its secret stayed in the text (CS-05 gap 4).
        //
        // It runs after every rule has had its plain pass, so the first loop above is exactly
        // the redaction there was before and nothing it replaces can be lost: a custom rule
        // that eats a builtin's cue (`password`) here eats it after the builtin has already
        // replaced the value. A hit the plain pass finds too is skipped (see below). A hit that
        // crosses a fence line keeps its lines (``lineKeepingToken(_:name:)``): `[NAME]` on each
        // line it covers, the fence lines in between left as they are, so the text still has
        // as many lines as before and `Pipeline.redactLines` and `Masker.flag` can split it
        // back into the OCR lines (one `[NAME]` for the whole span made them fall back to
        // per-line redaction, which loses every hit that needs a neighbouring line).
        // Builtins are skipped (they never cross a newline), so their output is unchanged.
        //
        // The early hits recorded in the loop above are replaced last, after this reading, so
        // everything up to here is exactly what it was without them; they only widen it.
        if compiled.contains(where: \.readsPastFences), FenceFreeView.mayHaveFence(text) {
            for c in compiled where c.readsPastFences {
                guard let view = FenceFreeView(text) else { break }
                // The same rule read plainly over the text as it is now: a view hit at one of
                // these spans is one the plain pass finds anyway (in the text a later rule
                // left), so it is not new. Every other non-empty view hit is: one that crosses a
                // fence line, and one that only sees across it (a lookbehind such as
                // `(?<=creds-begin\n)`, or `$`).
                let plainNow = Set(hits(of: c, in: text))
                let extra = Self.joiningOverlaps(hits(of: c, in: view.text).compactMap { view.originalRange(of: $0, in: text) })
                    .filter { !plainNow.contains($0) }
                Self.replace(extra, with: c.rule.name, in: &text, report: &report, track: &track, keepLines: true)
            }
        }
        track.apply(to: &text, report: &report)
        ledger?.placed.formUnion(report.counts.keys)
        tally?.add(report.counts.keys)
        // CHE-623: the counts of tokens the end step took in, inside a token it took in whole,
        // go back only now. Every read of the counts that decides what is masked (the ledger
        // line above, ``droppingTypedKeyTails(_:in:input:report:)`` and the take-backs in the
        // loop) has run on main's arithmetic, so this changes the report and never the text.
        // Never below zero, and never an empty report where the uncorrected one had a name: the
        // markup split views (``MarkupDecode``) read an empty report as nothing masked, so that
        // must stay as on main. A count can stay high (the whole uncorrected report when it
        // would empty), never go low. CHE-860: a count below one (the end step can take back a
        // count an absorbing rule already took back for a typed `[NAME]`) goes here too, not where
        // it went below: the ledger line above must still read the name.
        // Fable review of CHE-860, F2: the end step's decrements are floored at zero here, after
        // the ledger read them as main did (``FenceTrack/floorDebt``). The CHE-859 amounts owed go
        // back with the CHE-623 ones, except for a name a late take-back spent (F1).
        if correctsDeferredCounts {
            for (name, d) in track.floorDebt { report.counts[name, default: 0] += d }
            var owed = track.deferredTakeBacks
            for (name, k) in track.absorbedOwed where !track.lateTaken.contains(name) { owed[name, default: 0] += k }
            report.counts = Self.correctedCounts(report.counts, owed: owed)
        }
        return (text, report)
    }

    /// CHE-623: `counts` after the deferred take-backs `owed`. A name is lowered by what it is
    /// owed and taken off when that leaves nothing. CHE-860: a name whose count is below one is
    /// taken off too, owed or not. If that would leave no name at all where `counts` had one, the
    /// names of `counts` with a count of one or more come back as they are (high by all that was
    /// owed, never low); only when none has, `counts` comes back with each count raised to one.
    /// So the correction never turns a report with names into an empty one, never leaves a count
    /// below one, and lists a name below one only when nothing else would stand (pre-push review:
    /// a name the floor lifted to zero is not raised beside a real one).
    static func correctedCounts(_ counts: [String: Int], owed: [String: Int]) -> [String: Int] {
        var out = counts.filter { $0.value > 0 }
        for (name, k) in owed {
            guard let c = out[name] else { continue }
            out[name] = c > k ? c - k : nil
        }
        guard out.isEmpty, !counts.isEmpty else { return out }
        let shown = counts.filter { $0.value > 0 }
        return shown.isEmpty ? counts.mapValues { max($0, 1) } : shown
    }

    /// Swift: the early fence-free hits of the custom rules, and the late hits of a rule with a
    /// ``Rule/lateMatcher`` (the Cookie scanner), kept in step with the text until
    /// they are replaced at the end of ``redact(_:)``. All offsets are UTF-16 in the text as it
    /// is now; every ``replace(_:with:in:report:track:)`` moves them.
    ///
    /// Without a fence a custom rule reads the original text (custom rules go first). Across a
    /// fence it used to read the text only after the builtins, so a builtin that replaced the
    /// rule's first-line cue (PRIVATE_KEY on `-----BEGIN RSA PRIVATE KEY-----`, EMAIL on
    /// `alice@corp.com`) left the second line, the secret, in the output. Replacing an early hit
    /// right away would fix that and break the reverse: the custom rule would take away a
    /// builtin's cue (`password`) and that builtin's value would stay. Recording it and
    /// replacing it last does neither: every rule reads what it read before, and the end step
    /// only turns more of the text into a token. A "token" here is one replacement as a unit:
    /// for a fence-free hit that covers several lines it is the line-keeping form, newlines
    /// and kept fence lines included, still counted once.
    struct FenceTrack {
        /// Whether early hits are recorded (the track the comments below describe). Off, the track
        /// keeps only ``tokens``, as shadow tokens, for the count bookkeeping (CHE-859).
        var on: Bool
        /// One early hit. A replace it overlaps widens it to cover that whole new token.
        /// `soft`: a cue hit (``Rule/cueRules``), dropped at the end when other tokens already
        /// cover it whole.
        struct Pending { var start: Int; var end: Int; let name: String; let order: Int; var soft = false }
        var pending: [Pending] = []
        /// Every `[NAME]` token placed since the start that is still whole: sorted, never
        /// overlapping. The end step folds the tokens an early hit swallows into its own, and
        /// takes their counts back, so the report counts what is in the text (`[KEYBODY]`
        /// counts once, as it does without a fence, not as KEYBODY plus PRIVATE_KEY).
        ///
        /// `absorbed` (CHE-623): the names of the tokens this one's replace took in whole and
        /// whose counts are still in the report (a rule that is not ``Rule/absorbsPlaceholder``
        /// counts its own hit and leaves theirs). `Authorization: Bearer <token>==<tail>` placed
        /// `[BEARER]`, the header rule took `[BEARER]<tail>` as `[SECRET]`, and the late Bearer
        /// hit took that back for one `[BEARER]`, which counted BEARER 2.
        ///
        /// `shadow` (CHE-859): a token placed while the track was off. It is kept only so a later
        /// replace that takes it in whole knows the counts it holds (`absorbed`); the end step
        /// neither widens a hit to it nor takes its count back, and the late take-back in
        /// ``Redactor/redact(_:)`` does not skip it: all as before the track kept it. So the text
        /// and every count read before the very end are exactly what they were.
        struct Token { var start: Int; var end: Int; let name: String; var absorbed: [String]; let shadow: Bool }
        var tokens: [Token] = []
        /// CHE-623: for each name, how many counts ``apply(to:report:)`` owes back for tokens it
        /// took in inside a token it took in whole. Read and taken back only at the very end of
        /// ``Redactor/redact(_:)``, after every read of the counts that decides what is masked.
        var deferredTakeBacks: [String: Int] = [:]
        /// CHE-859: for each name, how many counts are owed back for tokens taken in with a token
        /// they sat in (an absorbing replace, a late take-back, or the end step over a shadow
        /// token). Given back at the very end of ``Redactor/redact(_:)`` like ``deferredTakeBacks``,
        /// except for a name in ``lateTaken``.
        var absorbedOwed: [String: Int] = [:]
        /// Fable review of CHE-859, F1: the names of the `[NAME]`s a late take-back in
        /// ``Redactor/redact(_:)`` read. Such a `[NAME]`, typed, stays in the text and a later
        /// absorbing rule spends it again, taking back a real count; giving back what CHE-859 owes
        /// for that name too could then count fewer than the text shows. Main's count stays.
        var lateTaken: Set<String> = []
        /// Fable review of CHE-860, F2: for each name, how many of ``apply(to:report:)``'s
        /// decrements took its count below zero (main's arithmetic, which the ledger reads). Added
        /// back at the very end of ``Redactor/redact(_:)``: the same as flooring each one at zero.
        var floorDebt: [String: Int] = [:]

        /// Moves everything across one replace: each of `hits` (sorted, not overlapping, offsets
        /// in the text before it) became a token `lengths[k]` units long named `name`.
        /// `keepsCounts`: the replace left the counts of the tokens it took in whole (CHE-623,
        /// ``tokens``); false for a ``Rule/absorbsPlaceholder`` rule, which took their own counts
        /// back itself, so only what they had taken in is owed (CHE-859).
        mutating func shift(_ hits: [NSRange], lengths: [Int], name: String, keepsCounts: Bool = true) {
            if hits.isEmpty { return }
            // moveBefore[k]: how far text after hits 0..<k moved (each hit's token length minus
            // its own length, added up).
            var moveBefore = [0]
            moveBefore.reserveCapacity(hits.count + 1)
            for (k, h) in hits.enumerated() { moveBefore.append(moveBefore[moveBefore.count - 1] + lengths[k] - h.length) }
            // The first hit that ends after offset p (hits are sorted by end too). Binary search,
            // so many tokens and many hits stay n log n.
            func firstEndingAfter(_ p: Int) -> Int {
                var lo = 0, hi = hits.count
                while lo < hi {
                    let mid = (lo + hi) / 2
                    if NSMaxRange(hits[mid]) <= p { lo = mid + 1 } else { hi = mid }
                }
                return lo
            }
            // Old tokens: one a hit touches is no longer whole and drops out; the rest move. One
            // a hit takes in whole, with what it had taken in, goes on the hit's new token when
            // its count stays (CHE-623).
            var old: [Token] = []
            old.reserveCapacity(tokens.count)
            var absorbed: [Int: [String]] = [:]
            for var t in tokens {
                let k = firstEndingAfter(t.start)
                if k < hits.count && hits[k].location < t.end {
                    if hits[k].location <= t.start, t.end <= NSMaxRange(hits[k]) {
                        if keepsCounts {
                            absorbed[k, default: []] += [t.name] + t.absorbed
                        } else {
                            // CHE-859: an absorbing replace took this token's own count back;
                            // the names it had taken in are gone from the text too. Owed.
                            for a in t.absorbed { absorbedOwed[a, default: 0] += 1 }
                        }
                    }
                    continue
                }
                t.start += moveBefore[k]; t.end += moveBefore[k]
                old.append(t)
            }
            // New tokens, merged in by start (no old token overlaps a hit, so none overlap).
            var merged: [Token] = []
            merged.reserveCapacity(old.count + hits.count)
            var oi = 0
            for (k, h) in hits.enumerated() {
                let s = h.location + moveBefore[k]
                while oi < old.count && old[oi].start < s { merged.append(old[oi]); oi += 1 }
                merged.append(Token(start: s, end: s + lengths[k], name: name, absorbed: absorbed[k] ?? [], shadow: !on))
            }
            merged += old[oi...]
            tokens = merged
            // Early hits: an edge inside a hit moves out to that token's edge, so an early hit
            // never ends up covering part of a token.
            for i in pending.indices {
                let p = pending[i].start, q = pending[i].end
                let k = firstEndingAfter(p)
                pending[i].start = k < hits.count && hits[k].location < p
                    ? hits[k].location + moveBefore[k] : p + moveBefore[k]
                let j = firstEndingAfter(q)
                pending[i].end = j < hits.count && hits[j].location < q
                    ? hits[j].location + moveBefore[j] + lengths[j] : q + moveBefore[j]
            }
        }

        /// CHE-859: an absorbing late hit in ``Redactor/redact(_:)`` took back the counts of the
        /// `[NAME]`s at `ps`. Each that is a shadow token leaves the list (its count is back) and
        /// what it had taken in is owed. A token the track holds whole is skipped there instead.
        /// One pass over the list, however many (Fable review, F3).
        mutating func takeBackShadows(at ps: [NSRange]) {
            if ps.isEmpty { return }
            let at = Dictionary(ps.map { ($0.location, NSMaxRange($0)) }, uniquingKeysWith: { a, _ in a })
            tokens.removeAll { t in
                guard t.shadow, at[t.start] == t.end else { return false }
                for a in t.absorbed { absorbedOwed[a, default: 0] += 1 }
                return true
            }
        }

        /// Replaces the early hits. Overlapping hits become one token, named for the one that
        /// starts first (the earlier rule on a tie). Each also takes in any token it overlaps,
        /// whole, and that token's count goes back, so a hit the late reading already replaced
        /// is counted once. A span over several lines keeps them (``lineKeepingToken(_:name:)``).
        mutating func apply(to text: inout String, report: inout RedactionReport) {
            guard !pending.isEmpty else { return }
            // Shadow tokens (CHE-859) play no part here: the end step works on the others only.
            let shadows = tokens.filter(\.shadow)  // sorted, as ``tokens`` is
            tokens.removeAll(where: \.shadow)
            var si = 0  // the first shadow token that may still sit in a span (spans are sorted too)
            // The first token that ends after offset p.
            func firstTokenEndingAfter(_ p: Int) -> Int {
                var lo = 0, hi = tokens.count
                while lo < hi {
                    let mid = (lo + hi) / 2
                    if tokens[mid].end <= p { lo = mid + 1 } else { hi = mid }
                }
                return lo
            }
            /// Whether tokens already cover `p` whole, with no gap.
            func covered(_ p: Pending) -> Bool {
                var at = p.start, t = firstTokenEndingAfter(p.start)
                while at < p.end, t < tokens.count, tokens[t].start <= at { at = max(at, tokens[t].end); t += 1 }
                return at >= p.end
            }
            let sorted = pending.filter { !($0.soft && covered($0)) }
                .sorted { ($0.start, $0.order) < ($1.start, $1.order) }
            guard !sorted.isEmpty else { pending = []; return }
            var spans: [Pending] = []
            for var s in sorted {
                var t = firstTokenEndingAfter(s.start)
                while t < tokens.count && tokens[t].start < s.end {
                    s.start = min(s.start, tokens[t].start)
                    s.end = max(s.end, tokens[t].end)
                    t += 1
                }
                if let last = spans.last, last.end > s.start {
                    spans[spans.count - 1].start = min(last.start, s.start)
                    spans[spans.count - 1].end = max(last.end, s.end)
                } else {
                    spans.append(s)
                }
            }
            // Rebuild the text on UTF-16 units. Every edge is a hit's or a token's edge, so no
            // surrogate pair is split.
            let units = Array(text.utf16)
            var out: [UInt16] = []
            out.reserveCapacity(units.count)
            var at = 0
            for s in spans {
                var t = firstTokenEndingAfter(s.start)
                while t < tokens.count && tokens[t].start < s.end {
                    let n = tokens[t].name
                    if report.counts[n, default: 0] + floorDebt[n, default: 0] <= 0 { floorDebt[n, default: 0] += 1 }
                    report.counts[n, default: 0] -= 1
                    if report.counts[n] == 0 { report.counts[n] = nil }
                    // CHE-623: the tokens it took in whole are gone from the text too. Owed, not
                    // taken now: the counts here still decide what is masked
                    // (``Redactor/redact(_:)`` takes them back at its end).
                    for a in tokens[t].absorbed { deferredTakeBacks[a, default: 0] += 1 }
                    t += 1
                }
                report.counts[s.name, default: 0] += 1
                // CHE-859: a shadow token inside the span is gone from the text too. Its count and
                // what it had taken in are owed, read only at the very end like the ones above.
                while si < shadows.count && shadows[si].start < s.start { si += 1 }
                while si < shadows.count && shadows[si].start < s.end {
                    let sh = shadows[si]
                    if sh.end <= s.end {
                        absorbedOwed[sh.name, default: 0] += 1
                        for a in sh.absorbed { absorbedOwed[a, default: 0] += 1 }
                    }
                    si += 1
                }
                out += units[at..<s.start]
                let covered = String(decoding: units[s.start..<s.end], as: UTF16.self)
                out += Redactor.lineKeepingToken(Substring(covered), name: s.name).utf16
                at = s.end
            }
            out += units[at...]
            text = String(decoding: out, as: UTF16.self)
            pending = []
        }
    }

    /// True when `line` is a code-fence line (``` or ~~~, as CommonMark has them), the lines the
    /// fence-free reading in ``redact(_:)`` reads past. `Masker.flag` uses it to look across an
    /// OCR'd fence line the same way.
    public static func isCodeFenceLine(_ line: String) -> Bool {
        FenceFreeView.isFence(ArraySlice(Array(line.utf16)))
    }

    /// A rule's late hits on `text`, with a placed key's typed tail dropped when the rule absorbs
    /// placeholders. CHE-666: in markup, the BEARER and BASIC_AUTH rules also read a copy of
    /// `text` with its encoded `=` padding (`&#61;`, `&amp;#x3D;`, RTF `\'3d` and `\u61`) as
    /// plain `=` of the same length (``BearerTail/encodedPaddingView(_:format:)``), so the tail
    /// after it goes with the credential before the source pass's placeholder hides the cue.
    private func lateHits(of c: Compiled, _ late: (String) -> [NSRange], in text: String, input: String,
                          report: RedactionReport) -> [NSRange] {
        var out = late(text)
        if c.rule.absorbsPlaceholder { out = droppingTypedKeyTails(out, in: text, input: input, report: report) }
        guard let format = ledger?.format, !c.readsPastFences,
              c.rule.name == "BEARER" || c.rule.name == "BASIC_AUTH",
              let view = BearerTail.encodedPaddingView(text, format: format) else { return out }
        var more = late(view)
        if c.rule.absorbsPlaceholder { more = droppingTypedKeyTails(more, in: view, input: input, report: report) }
        let existing = Set(out)
        return out + more.filter { !existing.contains($0) }
    }

    /// Swift (Fable review of the CHE-624 branch, F-3; pre-push review of cada361c): `hits`
    /// without the late hits that open with `=` right after a run of placeholders and glue
    /// (``BearerTail/placeholderRun(endingAt:in:floor:)``) none of which was placed. Such a hit
    /// is the padded tail after a key placeholder alone (`Bearer [GITHUB_PAT]==<tail>`,
    /// ``BearerTail``); after a bracketed word the input already held (`Bearer [TOKEN]=abc`,
    /// `Bearer [TODO]-=abc`) it masked plain text. A `[NAME]` counts as placed when this pass
    /// counted NAME, when an earlier pass of the same ``redactMarkup(_:format:)`` call did
    /// (``ledger``), or when `text` holds more of it than the raw input held: a label cannot tell
    /// one placed `[NAME]` from a typed one, so the hit stays whenever one may have been placed.
    /// It can mask more than needed, never less. Linear: each hit reads back no further than the
    /// end of the hit before it, and the counts of `text` are made at most once.
    ///
    /// Bot review of #229: a tail also ends before the first bracketed word after its padding
    /// that was not placed (`Bearer <key>==[TODO]abc`), read again up to there with
    /// ``BearerTail/tailEnd(_:at:limit:)``; a hit with no tail left is dropped.
    func droppingTypedKeyTails(_ hits: [NSRange], in text: String, input: String,
                               report: RedactionReport) -> [NSRange] {
        if hits.isEmpty { return hits }
        let units = Array(text.utf16)
        var inText: [String: Int]?
        var inInput: [String: Int]?
        func placed(_ p: NSRange) -> Bool {
            let name = String(decoding: units[(p.location + 1)..<(NSMaxRange(p) - 1)], as: UTF16.self)
            if report.counts[name, default: 0] > 0 || ledger?.placed.contains(name) == true { return true }
            if inText == nil { inText = BearerTail.placeholderCounts(in: text[...]) }
            if inInput == nil { inInput = ledger?.typed ?? BearerTail.placeholderCounts(in: input[...]) }
            return inText![name, default: 0] > inInput![name, default: 0]
        }
        var floor = 0
        return hits.sorted { $0.location < $1.location }.compactMap { r0 in
            defer { floor = max(floor, NSMaxRange(r0)) }
            guard r0.location < units.count else { return r0 }
            var r = r0
            // The padding is the hit's first `=`: the run before it holds none.
            let end = min(NSMaxRange(r), units.count)
            if let pad = (r.location..<end).first(where: { units[$0] == 0x3D }),
               let typed = BearerTail.placeholderRanges(in: units, within: NSRange(location: pad, length: end - pad))
                   .first(where: { !placed($0) }) {
                guard let e = BearerTail.tailEnd(units, at: pad + 1, limit: typed.location) else { return nil }
                if units[r.location] == 0x3D, !units[pad..<e].contains(where: { ($0 | 0x20) >= 0x61 && ($0 | 0x20) <= 0x7A || ($0 >= 0x30 && $0 <= 0x39) }) { return nil }
                r = NSRange(location: r.location, length: e - r.location)
            }
            // The key-alone tail opens with its `=` padding; a whole-token hit opens with `Bearer`,
            // which may follow a typed `[NOTE]` and stays.
            guard units[r.location] == 0x3D else { return r }
            let run = BearerTail.placeholderRun(endingAt: r.location, in: units, floor: floor)
            if run.isEmpty || run.contains(where: placed) { return r }
            return nil
        }
    }

    /// Swift: for a ``Rule/absorbsPlaceholder`` hit, takes back one count for each `[NAME]` in
    /// `covered` that a rule placed, as ``FenceTrack`` does for tokens a hit swallows. A label
    /// cannot tell a placed `[NAME]` from one the input already had, so each `[NAME]` the input
    /// held (`typed`) is spent first and takes nothing back: a typed `[GITHUB_PAT]` in a tail
    /// never cancels the count of a real hit still in the text (PR #203 review). The count can
    /// stay one high, never go low. A bracketed word no rule counted changes nothing.
    private static func takeBackPlaceholders(in covered: Substring, typed: inout [String: Int],
                                             report: inout RedactionReport) {
        for (n, k) in BearerTail.placeholderCounts(in: covered) {
            let fromInput = min(k, typed[n, default: 0])
            typed[n, default: 0] -= fromInput
            if let c = report.counts[n], k - fromInput > 0 {
                let left = c - min(c, k - fromInput)
                report.counts[n] = left == 0 ? nil : left
            }
        }
    }

    /// Swift: replaces each span in `hits` (sorted, not overlapping) with `[name]` and counts it
    /// once. `keepLines` (the fence-free hits): a span over several lines becomes
    /// ``lineKeepingToken(_:name:)``, still counted once. `track`, when there is one, is moved
    /// along with the text. `keepsCounts`: see ``FenceTrack/shift(_:lengths:name:keepsCounts:)``.
    private static func replace(_ hits: [Range<String.Index>], with name: String,
                                in text: inout String, report: inout RedactionReport,
                                track: inout FenceTrack, keepLines: Bool = false, keepsCounts: Bool = true) {
        if hits.isEmpty { return }
        let tokens = hits.map { keepLines ? lineKeepingToken(text[$0], name: name) : "[\(name)]" }
        // UTF-16 offsets in the text before this replace. Whether or not the track is on: its
        // tokens are the count bookkeeping (CHE-859).
        track.shift(hits.map { NSRange($0, in: text) }, lengths: tokens.map(\.utf16.count), name: name,
                    keepsCounts: keepsCounts)
        var result = ""
        var last = text.startIndex
        for (r, token) in zip(hits, tokens) {
            result += text[last..<r.lowerBound] + token
            report.counts[name, default: 0] += 1
            last = r.upperBound
        }
        result += text[last...]
        text = result
    }

    /// Swift: the replacement for a fence-free hit that keeps its line breaks: `[name]` for each
    /// line it covers, newlines kept, so the text keeps its line count. A whole line inside the
    /// span (not its first or last line) that is a code-fence line stays as it is: the
    /// fence-free reading never saw it, so it holds nothing the rule matched, and keeping it
    /// keeps the fenced block closed. An empty piece (the span starts or ends at a newline)
    /// stays empty. A span on one line is plain `[name]`.
    ///
    /// Lines are split on the UTF-16 newline (0x0A), exactly as ``FenceFreeView`` splits them,
    /// not on the Character "\n": Swift reads "\r\n" as one Character, so a Character split
    /// missed CRLF line breaks (three lines became one token) and could keep a run of lines
    /// that starts and ends like a fence, secret inside, as one "fence line". A "\r" ending a
    /// line stays after its `[name]`, and a line that is only "\r" stays as it is.
    static func lineKeepingToken(_ covered: Substring, name: String) -> String {
        let units = Array(covered.utf16)
        let newline: UInt16 = 0x0A, cr: UInt16 = 0x0D
        guard units.contains(newline) else { return "[\(name)]" }
        let lines = units.split(separator: newline, omittingEmptySubsequences: false)
        var out: [UInt16] = []
        out.reserveCapacity(units.count)
        for (i, line) in lines.enumerated() {
            if i > 0 { out.append(newline) }
            let endsInCR = line.last == cr
            let body = endsInCR ? line.dropLast() : line
            let interior = i > 0 && i < lines.count - 1
            if body.isEmpty || (interior && FenceFreeView.isFence(line)) {
                out += line                         // empty, or a whole fence line: as it is
            } else {
                out += "[\(name)]".utf16
                if endsInCR { out.append(cr) }
            }
        }
        // Whole lines only, split at 0x0A, so no surrogate pair is cut.
        return String(decoding: out, as: UTF16.self)
    }

    /// Swift: a text with its code-fence lines removed, and the way back to the original's
    /// positions. A fence line is up to three spaces, then three or more backticks (with no
    /// other backtick after them) or three or more tildes, then anything (a language name); a
    /// trailing "\r" is allowed. Each removed line takes one adjacent newline with it, so the
    /// lines on either side become neighbours.
    struct FenceFreeView {
        /// The text without its fence lines.
        let text: String
        /// Kept stretches of the original, in order: UTF-16 start in the original and length.
        private let pieces: [(start: Int, length: Int)]
        /// Where each piece starts in ``text`` (UTF-16).
        private let viewStarts: [Int]

        /// Nil when `original` has no fence line.
        init?(_ original: String) {
            guard Self.mayHaveFence(original) else { return nil }
            let units = Array(original.utf16)
            let len = units.count
            var removed: [NSRange] = []
            var lineStart = 0
            while lineStart <= len {
                var lineEnd = lineStart
                while lineEnd < len && units[lineEnd] != 0x0A { lineEnd += 1 }
                if Self.isFence(units[lineStart..<lineEnd]) {
                    if lineEnd < len {
                        removed.append(NSRange(location: lineStart, length: lineEnd + 1 - lineStart))
                    } else {
                        // The last line. It has no newline of its own, so the run of fence lines
                        // it ends (the lines just above, removed with their newlines) gives back
                        // the newline before the run instead: `a\n```\n```` reads `a`, as
                        // `a\n```` does, never `a\n`, so a rule anchored at the end (`\z`)
                        // reads the same past one trailing fence or several.
                        var runStart = lineStart
                        while let last = removed.last, NSMaxRange(last) == runStart {
                            runStart = last.location
                            removed.removeLast()
                        }
                        // The newline at runStart - 1 ends the kept line before the run (that
                        // line is no fence, or it would be in the run). A text of fences only
                        // reads empty.
                        let start = runStart > 0 ? runStart - 1 : 0
                        removed.append(NSRange(location: start, length: len - start))
                    }
                }
                if lineEnd == len { break }
                lineStart = lineEnd + 1
            }
            if removed.isEmpty { return nil }
            var pieces: [(start: Int, length: Int)] = []
            var kept: [UInt16] = []
            kept.reserveCapacity(len)
            var at = 0
            for r in removed {
                if r.location > at {
                    pieces.append((at, r.location - at))
                    kept += units[at..<r.location]
                }
                at = NSMaxRange(r)
            }
            if at < len {
                pieces.append((at, len - at))
                kept += units[at..<len]
            }
            // Whole lines are removed, so no surrogate pair is split and the units decode as is.
            self.text = String(decoding: kept, as: UTF16.self)
            self.pieces = pieces
            var starts: [Int] = []
            var v = 0
            for piece in pieces { starts.append(v); v += piece.length }
            self.viewStarts = starts
        }

        /// True when `s` holds three backticks or three tildes in a row: a cheap byte scan, so a
        /// 100,000-character line with no fence costs one pass.
        static func mayHaveFence(_ s: String) -> Bool {
            var run = 0
            var last: UInt8 = 0
            for b in s.utf8 {
                if b == UInt8(ascii: "`") || b == UInt8(ascii: "~") {
                    run = b == last ? run + 1 : 1
                    if run >= 3 { return true }
                } else {
                    run = 0
                }
                last = b
            }
            return false
        }

        /// A CommonMark fence opener or closer, as described on the type, given as UTF-16 units.
        static func isFence(_ line: ArraySlice<UInt16>) -> Bool {
            let space: UInt16 = 0x20, backtick: UInt16 = 0x60, tilde: UInt16 = 0x7E, cr: UInt16 = 0x0D
            var s = line
            if s.last == cr { s = s.dropLast() }
            let indent = s.prefix(while: { $0 == space }).count
            guard indent <= 3 else { return false }
            s = s.dropFirst(indent)
            guard let mark = s.first, mark == backtick || mark == tilde else { return false }
            let run = s.prefix(while: { $0 == mark }).count
            guard run >= 3 else { return false }
            return mark == tilde || !s.dropFirst(run).contains(backtick)
        }

        /// The original position of view offset `p`. `asEnd`: `p` is the end of a span, so a
        /// span that stops right before a removed line does not take it in. A binary search over
        /// the pieces, so a document with many fences and many hits stays linear-ish.
        private func originalOffset(_ p: Int, asEnd: Bool) -> Int? {
            guard let first = pieces.first, let lastPiece = pieces.last else { return nil }
            let total = viewStarts[viewStarts.count - 1] + lastPiece.length
            if p == 0 { return first.start }
            if p == total { return lastPiece.start + lastPiece.length }
            guard p > 0, p < total else { return nil }
            // The piece that holds view offset q: the last piece whose view start is <= q.
            let q = asEnd ? p - 1 : p
            var lo = 0, hi = viewStarts.count - 1
            while lo < hi {
                let mid = (lo + hi + 1) / 2
                if viewStarts[mid] <= q { lo = mid } else { hi = mid - 1 }
            }
            return pieces[lo].start + (q - viewStarts[lo]) + (asEnd ? 1 : 0)
        }

        /// `r`, a non-empty span in ``text``, as a span in `original`. A span that crosses a
        /// removed fence line covers that line too, and one whose edge lands inside a Character
        /// of `original` (the end of a view that stops between a CR and its LF) widens to that
        /// Character (``Redactor/characterAligned(_:in:)``, CHE-243). Nil for an empty span.
        func originalRange(of r: Range<String.Index>, in original: String) -> Range<String.Index>? {
            let ns = NSRange(r, in: text)
            guard ns.length > 0, let lo = originalOffset(ns.location, asEnd: false),
                  let hi = originalOffset(NSMaxRange(ns), asEnd: true) else { return nil }
            return Redactor.characterAligned(NSRange(location: lo, length: hi - lo), in: original)
        }
    }

    /// Swift: the spans one rule replaces in `text`, validated, left to right, not overlapping.
    /// Every span is on Character boundaries (``characterAligned(_:in:)``, CHE-243); the
    /// validator still reads the span as it was found (``foundText(_:_:in:)``).
    private func hits(of c: Compiled, in text: String) -> [Range<String.Index>] {
        let rule = c.rule
        if let matcher = rule.matcher {
            return Self.joiningOverlaps(matcher(text).compactMap { ns in
                guard let a = Self.aligned(ns, in: text) else { return nil }
                if let v = rule.validator, !v(Self.foundText(ns, a, in: text)) { return nil }
                return a.range
            })
        }
        if rule.rescansValues && rule.replacesCaptureGroup { return rescanningHits(c.re, rule, in: text) }
        var out: [Range<String.Index>] = []
        let ns = text as NSString
        for m in c.re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            // A capture-group rule replaces only the first group that took part.
            var nsRange = m.range
            if rule.replacesCaptureGroup {
                guard let g = Self.firstGroup(m) else { continue }
                nsRange = g
            }
            guard let a = Self.aligned(nsRange, in: text) else { continue }
            var r = a.range
            if let v = rule.validator {
                let hit = Self.foundText(nsRange, a, in: text)
                if !v(hit) {
                    guard rule.retryShorter, let n = Self.shorterValidPrefix(of: hit, c.re, v),
                          let short = Self.characterAligned(NSRange(location: nsRange.location, length: hit.prefix(n).utf16.count),
                                                            in: text) else { continue }
                    r = short
                }
            }
            out.append(r)
        }
        return Self.joiningOverlaps(out)
    }

    /// Swift (CHE-243): `ns`, a span in `text` in UTF-16 units, as a `String` range widened to
    /// the Character boundaries around it: the start moves left and the end moves right until
    /// each is on one. Nil only when `ns` is not inside `text` (or is NSNotFound).
    ///
    /// Why: a span can start or end inside a Character, such as a Cookie value that starts with
    /// a combining mark right after its `"` or `=` (`"` + U+0301 is one Character), a regex match
    /// that stops before a combining mark, or the LF of a CRLF. swift-corelibs Foundation's
    /// `Range(_:in:)` (Linux, Windows) returns nil for such a span, and every caller here read
    /// nil as "no hit", so the value was shown; Darwin's accepts it. Widening makes the span
    /// convert on every platform and can only hide more: at most the rest of the Character at
    /// each edge (the `"` or `=` before the mark, the mark after a match, the other half of a
    /// CRLF or a flag).
    static func characterAligned(_ ns: NSRange, in text: String) -> Range<String.Index>? {
        aligned(ns, in: text)?.range
    }

    /// Swift: ``characterAligned(_:in:)``, and whether it moved either edge.
    private static func aligned(_ ns: NSRange, in text: String) -> (range: Range<String.Index>, widened: Bool)? {
        let u = text.utf16
        guard ns.location != NSNotFound, ns.location >= 0, ns.length >= 0,
              let start = u.index(u.startIndex, offsetBy: ns.location, limitedBy: u.endIndex),
              let end = u.index(start, offsetBy: ns.length, limitedBy: u.endIndex) else { return nil }
        // `String.Index(_:within:)` is nil off a Character boundary: the check corelibs
        // Foundation's `Range(_:in:)` makes. The Character view's `index(after:)` rounds an
        // index inside a Character down to that Character's start before it moves, so each edge
        // takes one step: after-then-before lands on the start of the Character holding `lo`,
        // and after lands on the end of the one holding `hi`. Not a loop of UTF-16 steps: a
        // Character has no length limit (a letter with thousands of combining marks), and that
        // loop cost the square of its length (CHE-243 review). An index inside a Character is
        // never the end of the text, so `index(after:)` is always valid here.
        var lo = start, hi = end
        if String.Index(lo, within: text) == nil { lo = text.index(before: text.index(after: lo)) }
        if String.Index(hi, within: text) == nil { hi = text.index(after: hi) }
        return (lo..<hi, lo != start || hi != end)
    }

    /// Swift: the text a validator reads for a span found at `ns`, given what ``aligned(_:in:)``
    /// made of it: the span as found, not widened, so a Character taken in at an edge never makes
    /// a validator refuse a hit it accepted before (CHE-243). `text[a.range]` when nothing moved.
    private static func foundText(_ ns: NSRange, _ a: (range: Range<String.Index>, widened: Bool), in text: String) -> String {
        a.widened ? (text as NSString).substring(with: ns) : String(text[a.range])
    }

    /// Swift: `spans` sorted by start, with every run of overlapping spans joined into one, so
    /// two hits that widened into each other (``characterAligned(_:in:)``) are one replace, never
    /// two that overlap. Spans that only touch stay apart, so sorted spans that never widened come
    /// back as they went in. The input may be in any order: a custom `Rule.matcher` can hand
    /// spans back unsorted, and joining them unsorted folded an earlier span into a later one and
    /// lost it (CHE-329). Regex hits arrive sorted already, so the sort leaves them as they are.
    static func joiningOverlaps(_ spans: [Range<String.Index>]) -> [Range<String.Index>] {
        var out: [Range<String.Index>] = []
        out.reserveCapacity(spans.count)
        // Ties on start put the longer span first, so an empty span at the same start joins it in
        // either input order (Neon review).
        for r in spans.sorted(by: {
            $0.lowerBound != $1.lowerBound ? $0.lowerBound < $1.lowerBound : $0.upperBound > $1.upperBound
        }) {
            if let last = out.last, r.lowerBound < last.upperBound {
                out[out.count - 1] = last.lowerBound..<max(last.upperBound, r.upperBound)
            } else {
                out.append(r)
            }
        }
        return out
    }

    /// Swift: the scan for a rule with ``Rule/rescansValues``. Same matching as `matches(in:)`;
    /// only the resume point differs, and it is never later than the end of the match, where
    /// `matches(in:)` resumes:
    /// - an accepted value: its start, so a key inside or right after it is found;
    /// - a refused value of at most 128 characters: its start;
    /// - a longer refused value found only by reading an earlier value again (its match began
    ///   before the end of the last match the plain scan would also have found): that end, where
    ///   the plain scan resumed;
    /// - a hit that overlaps only the tail of the last span: the old end of that span.
    /// A hit wholly inside a span already redacted is dropped; one that starts inside it keeps
    /// only its tail.
    ///
    /// Linear: the resume point always moves right of the match start (a value starts after its
    /// key, and a redacted span ends after the match began). An accepted value is read again
    /// once: hits inside it are dropped and resume at their own end, and a tail is read again
    /// once from where it starts. A refused value is read again only when it is at most 128
    /// characters, or from the end of the last plain match (that end only grows, so each
    /// stretch is read again a bounded number of times). Each character is read a bounded
    /// number of times.
    private func rescanningHits(_ re: NSRegularExpression, _ rule: Rule, in text: String) -> [Range<String.Index>] {
        // One NSString for every call below, so no call bridges or copies the text again.
        let ns = NSString(string: text)
        let str = ns as String
        let len = ns.length
        // Transparent bounds: lookbehinds (the token-counter and numeric guards) see the text
        // before the search range, exactly as they do in a whole-string scan.
        let opts: NSRegularExpression.MatchingOptions = [.withTransparentBounds, .withoutAnchoringBounds]
        var out: [Range<String.Index>] = []
        var redactedTo = 0          // end (UTF-16) of the last redacted span
        var plainEnd = 0            // end of the last match the plain scan would also have
                                    // found (one that began at or after the previous such end)
        var pos = 0
        while pos < len,
              let m = re.firstMatch(in: str, options: opts, range: NSRange(location: pos, length: len - pos)) {
            let end = NSMaxRange(m.range)
            let began = m.range.location
            // A match that began before plainEnd was found only by reading a value again.
            let foundByRescan = began < plainEnd
            let plainResume = plainEnd
            if !foundByRescan { plainEnd = end }
            // The scan keeps to the UTF-16 offsets as found; only the spans it hands back widen
            // to Character boundaries (CHE-243), joined below where they then overlap.
            guard let cap = Self.firstGroup(m), let a = Self.aligned(cap, in: text) else { pos = end; continue }
            let r = a.range
            let capEnd = NSMaxRange(cap)
            // Already redacted as part of an earlier value.
            if capEnd <= redactedTo { pos = end; continue }
            if let v = rule.validator, !v(Self.foundText(cap, a, in: text)) {
                if cap.length <= 128 {
                    pos = cap.location           // short: read it again for keys inside
                } else if foundByRescan {
                    pos = plainResume            // found by reading an earlier value again: go
                                                 // back to where the plain scan resumed after it
                } else {
                    pos = end
                }
                continue
            }
            if cap.location >= redactedTo {
                out.append(r)
                pos = cap.location
            } else {
                // Overlaps the tail of the last span: redact the rest and read it again from
                // there, so a key in the tail is still found.
                if let tail = Self.characterAligned(NSRange(location: redactedTo, length: capEnd - redactedTo), in: text) {
                    out.append(tail)
                }
                pos = redactedTo
            }
            redactedTo = capEnd
        }
        return Self.joiningOverlaps(out)
    }

    /// Swift: the range of the first capture group that took part in `m`, or nil.
    private static func firstGroup(_ m: NSTextCheckingResult) -> NSRange? {
        (1..<max(m.numberOfRanges, 1)).lazy.map { m.range(at: $0) }.first { $0.location != NSNotFound }
    }

    /// Swift: the length (in Characters) of the longest prefix of `hit` that ends just before a
    /// space, "-" or "." separator, matches the whole of `re` on its own and passes `validate`.
    /// Nil when none does. Used by rules with `retryShorter`.
    static func shorterValidPrefix(of hit: String, _ re: NSRegularExpression,
                                   _ validate: (String) -> Bool) -> Int? {
        let chars = Array(hit)
        for end in stride(from: chars.count - 1, to: 0, by: -1) where " -.".contains(chars[end]) {
            let prefix = String(chars[..<end])
            let len = (prefix as NSString).length
            guard let m = re.firstMatch(in: prefix, options: [.anchored], range: NSRange(location: 0, length: len)),
                  m.range.length == len, validate(prefix) else { continue }
            return end
        }
        return nil
    }
}
