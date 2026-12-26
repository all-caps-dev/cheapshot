import Foundation

/// One redaction rule. `validator` runs on each regex hit and can veto it.
///
/// `Sendable`, so `Rule.builtin` is a legal global under complete strict concurrency checking:
/// every stored property is a value type and the validator is required to be `@Sendable`. The
/// `Validators` are static pure functions and qualify, but an unapplied reference to one is not
/// itself a `@Sendable` value, so `builtin` wraps each in a non-capturing closure.
public struct Rule: Sendable {
    public let name: String
    public let pattern: String
    public let options: NSRegularExpression.Options
    public let validator: (@Sendable (String) -> Bool)?
    /// When the validator rejects a hit, retry shorter prefixes of it that end just before a
    /// space, `-` or `.` (longest first) and still match the whole pattern. A greedy pattern
    /// can swallow a trailing number ("BE68 5390 0754 7034 2025-01-15"); without the retry
    /// the checksum fails on the longer string and the real value stays in the clear.
    public let retryShorter: Bool
    /// When true, only the first capture group that took part in the match is validated and
    /// replaced; the rest of the match (a key name, a separator) stays in the text.
    public let replacesCaptureGroup: Bool
    /// When set, this finds the hits instead of `pattern` (which is then documentation only).
    /// For a rule a regex cannot express in linear time; see ``URLCreds``.
    public let matcher: (@Sendable (String) -> [NSRange])?
    /// With `replacesCaptureGroup`: after an accepted value, the scan resumes at the start of
    /// that value instead of after it, and hits inside a span already redacted are dropped. A
    /// refused value of at most 128 characters is scanned again the same way.
    ///
    /// Why: in aligned YAML an empty field sits right before the next one
    /// (`secrets:        password: hunter2x9`), so the rule reads `password:` as the value of
    /// `secrets:`. Matches cannot overlap, so the real value after it was never looked at. A key
    /// can also sit inside a long value (`password: <140 chars>token: x`) or a quoted one
    /// (`"prod, token": "x"`). Scanning the value again finds those keys. The scan never resumes
    /// later than the end of the match, where the plain scan resumes; see `rescanningHits`.
    public let rescansValues: Bool
    /// Extra hits found on the text this rule reads, replaced only at the very end, after every
    /// other rule has run (``Redactor/redact(_:)``). They can only turn more text into tokens:
    /// every later rule still reads exactly the text it would read without them, so no hit of
    /// theirs is lost to a token placed here first. A hit equal to one of the rule's own hits
    /// is skipped. Not validated.
    public let lateMatcher: (@Sendable (String) -> [NSRange])?
    /// A hit may cover a `[NAME]` placeholder an earlier rule put in the text. When true, the
    /// count of each placeholder a hit covers is taken back, so the report counts the one
    /// token left in the text once (CHE-475).
    public let absorbsPlaceholder: Bool
    /// Names of later rules that also read this rule's text before its hits are replaced. Their
    /// hits there that do not overlap one of this rule's go in late (see ``lateMatcher``), so a
    /// cue word inside a value this rule takes still works for them (CHE-607:
    /// `sid=acct:x <number>`, where taking `acct:x` hid the cue from BANK_ACCT and left the
    /// number in the clear). Every rule still reads the text it read before; this only adds.
    public let cueRules: [String]

    public init(name: String, pattern: String,
                options: NSRegularExpression.Options = [.caseInsensitive],
                validator: (@Sendable (String) -> Bool)? = nil,
                retryShorter: Bool = false,
                replacesCaptureGroup: Bool = false,
                matcher: (@Sendable (String) -> [NSRange])? = nil,
                rescansValues: Bool = false,
                lateMatcher: (@Sendable (String) -> [NSRange])? = nil,
                absorbsPlaceholder: Bool = false,
                cueRules: [String] = []) {
        // The name is printed inside the `[NAME]` placeholder, so every Character that is not an
        // ASCII letter, digit, `_` or `-` becomes `_` (CHE-350): a newline in a name split a
        // redacted line, and with `--json` the line count and the text stopped matching.
        // `RuleFile` refuses such a name with an error before it gets here; this covers a library
        // caller. Replacing, not refusing, keeps the rule redacting.
        // The name is then put in the already-redacted shape, upper case and `-` as `_`
        // (CHE-483): a lower-case or `-` name used to print `[my_rule]` or `[MY-RULE]`, which is
        // outside that shape, so a later SECRET hit redacted the placeholder again and it stopped
        // naming the rule. An empty name becomes `_`: `[]` is not the shape either.
        self.name = Self.placeholderName(name)
        self.pattern = pattern; self.options = options; self.validator = validator
        self.retryShorter = retryShorter; self.replacesCaptureGroup = replacesCaptureGroup
        self.matcher = matcher; self.rescansValues = rescansValues; self.lateMatcher = lateMatcher
        // Cue targets name other rules by their printed name, so they get the same shape
        // (pre-push review of CHE-483): `cueRules: ["acct"]` still finds a rule named `acct`.
        self.absorbsPlaceholder = absorbsPlaceholder; self.cueRules = cueRules.map(Self.placeholderName)
    }

    /// True when `name` is a plain token a rule may be given: non-empty, only ASCII letters,
    /// digits, `_` or `-`. ``placeholderName(_:)`` then puts it in the placeholder shape.
    public static func isPlainName(_ name: String) -> Bool {
        !name.isEmpty && name.allSatisfy(isPlainNameCharacter)
    }

    static func isPlainNameCharacter(_ c: Character) -> Bool {
        c.isASCII && (c.isLetter || c.isNumber || c == "_" || c == "-")
    }

    /// The name a rule prints in its `[NAME]` placeholder and counts under. Only `[A-Z0-9_]` is
    /// the already-redacted shape (``Validators/referenceShapes``), so every name is put in it:
    /// upper case, and `-` as `_` (CHE-483). A lower-case or `-` name used to print `[my_rule]`
    /// or `[MY-RULE]`, which a later SECRET hit redacted again, so the placeholder stopped
    /// naming the rule (over-redaction only; nothing leaked). Any other character becomes `_`
    /// (CHE-350), and an empty name becomes `_`, since `[]` is not the shape.
    static func placeholderName(_ raw: String) -> String {
        // Upper case first, as `RuleFile` checks it, so both give one name (`ſ` reads as `S`).
        let plain = String(raw.uppercased().map { isPlainNameCharacter($0) ? $0 : "_" })
        let shape = plain.replacingOccurrences(of: "-", with: "_")
        return shape.isEmpty ? "_" : shape
    }

    /// Keywords that mark the value after them as a credential: `password=`, `api_key:`,
    /// `client_secret =`, `X-API-Key:`. Anything may come before the keyword (`DB_PASSWORD`,
    /// `AWS_SECRET_ACCESS_KEY`), but whatever follows it must start with `_`, `-` or `.`, so
    /// `tokenizer:` and `secretary:` are not cues. A bare `key` is not a keyword: `key: value`
    /// in YAML and `primary key: id` are far more common than a secret under that name.
    /// Sources: OWASP Logging Cheat Sheet "Data to exclude", gitleaks generic-api-key keywords,
    /// detect-secrets KeywordDetector denylist (URLs in the redaction research report).
    static let secretKeywords =
        #"(?:pass(?:word|wd|phrase|code)?|pwd|secrets?|tokens?|credentials?|"#
        + #"(?:api|access|secret|private|account|client|master|signing|encryption|auth|app)[_\-.]?key|apikey|"#
        + #"(?:auth(?:orization)?|oauth)[_\-.]?code|"#
        + #"session[_\-]?(?:id|token|key)|sessionid)"#

    /// Session cookie names used as plain keys (CHE-245): `"session": "<v>"`, `sid=<v>`,
    /// `PHPSESSID=<v>`, `connect.sid: <v>`. `sid` right after a word-initial `s`, `bs` or `es`
    /// is a Wi-Fi name (`ssid`, `bssid`, `essid`, `wifi_ssid`), so those stay. `session` right
    /// after a letter ends another word (`possession`, `obsession`), so it stays too; `_` and `.`
    /// still lead in (`user_session`). A capital `S` after a letter starts a camelCase part
    /// (`userSession`, `appSession`), so it leads in too; the rules are case-insensitive, so that
    /// lowercase letter and `S` are matched case-sensitively, and `POSSESSION` stays (bot review).
    /// The cost: an all-caps glued `USERSESSION` is not a key; `USER_SESSION` is. These keys have their own rule after the
    /// Cookie rules (see there), so they never cut a Cookie value short.
    private static let sessionKeywords =
        #"(?:(?<![a-z])session|(?-i:(?<=[a-z])S)ession|(?<!(?:^|[^a-z])[be]?s)sid)"#

    /// True when `value` opens with whitespace: an OCR gap after a quote (`' <v>`). Only a quoted
    /// value can, since the gap before an unquoted one is part of the separator.
    static func startsWithGap(_ value: String) -> Bool {
        value.unicodeScalars.first.map { CharacterSet.whitespaces.contains($0) } ?? false
    }

    /// Keys that contain a keyword but name a number or a kind, not a credential: usage
    /// counters (`input_tokens`, `cache_read_input_tokens`, `max_tokens`), `token_count`,
    /// `token_type`, `pass_rate`. The value after one of these is never treated as a secret.
    /// Keys that contain a keyword but name a number or a kind, not a credential. A usage
    /// counter ending in "tokens" (`input_tokens`, `cache_read_input_tokens`, `max_tokens`)...
    /// It sits after the keyword so it runs only on a keyword hit, not at every position.
    private static let excludedTokenCounter =
        #"(?<!(?:max|min|input|output|cache|total|prompt|completion|reasoning|context|num)[_\-]tokens)"#
    /// ...or a count or kind suffix after it (`token_count`, `token_type`, `pass_rate`).
    static let excludedKeySuffix =
        #"(?<![_\-.](?:count|counts|type|types|rate|rates|limit|limits|usage|budget|total|totals|len|length|size|ratio|pct|percent|used|remaining))"#

    /// Password keys. A numeric value is a secret only after one of these (a PIN); after any
    /// other keyword a number is a count or a setting (`token_limit: 100000`). `passcode` is one
    /// too, here and in ``secretKeywords``: `passcode: 482913` used to stay, while the prose form
    /// (`the passcode is ...`) was already read.
    static let passwordKeys = #"(?:pass(?:word|wd|phrase|code)?|pwd)"#

    /// A flag's value: quoted (the quotes stay) or a bare word. Every branch is a capture group.
    private static let flagValue = #"(?:"([^"\r\n]{1,256})"|'([^'\r\n]{1,256})'|([^\s"'`]{1,256}))"#

    /// Builds the SECRET pattern for a keyword assignment with the given separator class. It
    /// matches forward from the keyword and the value is a capture group (the rule sets
    /// `replacesCaptureGroup`), so the key name stays in the text. Matching forward, not with a
    /// lookbehind at every position, keeps a 100,000-character line fast.
    /// A quoted value runs to its closing quote, so `,` `;` `&` inside it are kept; only an
    /// unquoted value stops at them (query strings, argument lists).
    /// The gap allows up to 40 spaces or tabs either side of the separator, so aligned YAML and
    /// tables (`password:      value`) are caught, and a lone tab works as a separator
    /// (`password<TAB>value`, a TSV row). The two branches cannot both match the same text, so a
    /// long run of tabs does not backtrack.
    private static func assignment(_ separator: String, keywords: String = secretKeywords) -> String {
        let key = keywords + excludedTokenCounter + #"(?:[_\-.][\w\-.]{0,20}+)?"# + excludedKeySuffix
        let gap = #"(?:["']?[ \t]{0,40}"# + separator + #"[ \t]{0,40}|\t[ \t]{0,40})"#
        // A number is a value only after a password key. The lookbehind runs once per keyword hit.
        let numericOnlyAfterPassword = "(?:(?<=" + passwordKeys + gap + ")"
            + #"|(?!["']?[0-9][0-9.,_+\-]*(?:["'\s`;&]|$)))"#
        // Each run is written `{3}` then `+`, never `{4,}`: ICU keeps a backtrack frame per
        // iteration of a counted loop, so a value of ~80,000 characters overflowed its stack, the
        // match failed in silence and every later assignment in the document went unredacted.
        // A `+` over one character set is a simple loop with a single frame.
        let value = #"(?:"([^"\r\n]{3}[^"\r\n]+)"|'([^'\r\n]{3}[^'\r\n]+)'|["']?([^\s"'`,;&]{3}[^\s"'`,;&]+))"#
        return key + gap + numericOnlyAfterPassword + value
    }

    /// IPV6 candidates: a hex group or a lone colon, then one to seven `:group` (a group may be
    /// empty, for `::`), then an optional dotted-quad tail right after a colon. Everything a real
    /// address can be fits; ``Validators/ipv6(_:)`` throws out what is not one (12:34:56).
    /// The end never stops on a single colon (only on `::`), and it may be followed by one
    /// `.port` (netstat and tcpdump: `2001:db8::1.443`, also before a sentence period or more
    /// dotted parts) or a lone colon (`from fe80::1: closed`), but not by a hex digit or
    /// `:hex`, and not by three more dotted parts: that is a v4 tail
    /// (`::ffff:192.168.1.10`, where `192` also reads as hex), so the match backs up and takes
    /// it whole. Lookalikes such as `12:34:56.789` are left to the validator.
    private static let ipv6Candidate: String = {
        let octet = #"(?:25[0-5]|2[0-4]\d|1?\d?\d)"#
        // Left edge: not after a word character or a dot, and not after a colon that follows a
        // hex digit or a colon, unless the word before that colon holds a letter outside a-f or
        // an underscore (a label glued on: "IPv6:", "src:", "Source:"; CHE-239). A run of hex
        // groups has no such letter, so "1:2:3:4:5:6:7:8:9" still never starts at its second group.
        return #"(?<![\w.])(?:(?<![0-9A-Fa-f:]:)|(?<=[G-Zg-z_][0-9A-Fa-f]{0,15}:))(?:[0-9A-Fa-f]{1,4}|:)(?::[0-9A-Fa-f]{0,4}){1,7}"#
            + "(?:(?<=:)" + octet + #"(?:\."# + octet + "){3})?" + #"(?<![^:]:)(?!\w|:[0-9A-Fa-f:]|\.\d+\.\d+\.\d)"#
    }()

    /// IPV6 as OCR reads it with a space beside a colon (`2001:db8: 85a3::1`, `fe80 :: 1`;
    /// CHE-244): the candidate shape above with one optional space on either side of each
    /// colon. The validator wants a space in the match (the plain rule takes the rest), two
    /// groups ("a :: makes it" and "cafe :: menu" are prose), and an address once the spaces
    /// are gone. The left edge refuses a start inside a run of groups,
    /// spaced or not, unless a label word with a letter outside a-f sits before the colon
    /// ("addr: fe80 :: 1"). The end never stops on a space or a single colon, and refuses
    /// another group after a colon (` : 9`), a word character, or more dotted parts. It takes
    /// up to sixteen groups, so a port or a time beside an eight-group address stays in the
    /// candidate and the validator can find the address inside it (`Validators.spacedIPv6`).
    private static let ipv6SpacedCandidate: String = {
        let octet = #"(?:25[0-5]|2[0-4]\d|1?\d?\d)"#
        return #"(?<![\w.])(?:(?<![0-9A-Fa-f:][ ]?:[ ]?)|(?<=[G-Zg-z_][0-9A-Fa-f]{0,15}[ ]?:[ ]?))"#
            + #"(?:[0-9A-Fa-f]{1,4}|:)(?:[ ]?:[ ]?[0-9A-Fa-f]{0,4}){1,15}"#
            + "(?:(?<=[: ])" + octet + #"(?:\."# + octet + "){3})?"
            + #"(?<![ ]|[^:]:)(?!\w|[ ]?:[ ]?[0-9A-Fa-f]{1,4}(?!\w)|[ ]?::|\.\d+\.\d+\.\d)"#
    }()

    /// The spaced-digit quad the first of the spaced IPV4 rules takes; all but the port-tail rule
    /// share the validator ``isSpacedQuad``. Octets are separated by a space or a middle dot, and a digit or a dot on
    /// either side refuses the quad. This is the reading from before CHE-727, kept as it was.
    static let spacedQuad = #"(?<![\d.])(?!0+[ \u00B7])(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)[ \u00B7]){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?![\d.])"#
    /// CHE-727: the same quad with open edges, for the third IPV4 rule and the late hits below. A
    /// dot is refused only with a digit beyond it (`1.10 0 0 1`, `10 0 0 1.5` are dotted numbers),
    /// so a quad that ends a sentence (`10 0 0 1.`) or follows a dot (`.10 0 0 1`) is read, and a
    /// no-break space (U+00A0) or narrow no-break space (U+202F) separates octets too, in the
    /// first-octet-0 refusal as well. It runs after the rule above, on what that rule left: read
    /// first, an open edge can move a quad one number left in a run of five (`.10 20 30 40 50`,
    /// `1<U+00A0>10 20 30 40`) and show the last number, which the rule above hides.
    static let openSpacedQuad = #"(?<!\d)(?<!\d\.)(?!0+[ \u00A0\u202F\u00B7])(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)[ \u00A0\u202F\u00B7]){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?!\d|\.\d)"#
    /// The open quad's dot edges with only the first rule's separators (space, middle dot). It
    /// runs before ``openSpacedQuad``: a no-break space before a quad that ends a sentence is an
    /// edge here, not a separator, so `1<U+00A0>192 168 1 20.` hides all four octets
    /// (`1<U+00A0>[IPV4].`); read by the open quad first it took `1 192 168 1` and showed `20`.
    static let dotEdgeSpacedQuad = #"(?<!\d)(?<!\d\.)(?!0+[ \u00B7])(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)[ \u00B7]){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?!\d|\.\d)"#
    /// CHE-845: the open quad with any horizontal space between octets as well: ICU `\h` is a
    /// tab plus every `\p{Zs}` (thin, figure, en, em, hair and punctuation spaces, U+205F,
    /// U+3000, U+1680), and the middle dot stays. A newline is not `\h`, so it still ends a quad. It runs after the
    /// other three spaced IPV4 rules above (the CHE-856 rules come after it), so
    /// widening one of them in place cannot move a match in a mixed run: on
    /// `10<U+2009>11<U+00A0>22<U+00A0>33<U+00A0>44` the open quad reads `11` through `44`, while a
    /// widened open quad read first would start at `10` and show `44`.
    static let wideSpacedQuad = #"(?<!\d)(?<!\d\.)(?!0+[\h\u00B7])(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)[\h\u00B7]){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?!\d|\.\d)"#
    /// CHE-856: what a netstat port after a spaced quad looks like, as a lookahead: a dot and one
    /// to five digits, with no digit and no `.digit` beyond them. Kept outside the match, so the
    /// port shows as it does after a dotted quad (`10.0.0.5.443` prints `[IPV4].443`). A tail
    /// that goes on as a dotted run (`10 0 0 1.2.3`) or a number past five digits stays out.
    static let portTail = #"(?=\.\d{1,5}(?!\d|\.\d))"#
    /// CHE-856: the wide quad (any horizontal space or a middle dot between octets) followed by
    /// a port tail (``portTail``): `10 0 0 5.443` prints `[IPV4].443`. The four rules above refuse
    /// a quad with `.digit` beyond it, which kept this netstat shape in the clear. Decided on
    /// purpose: `10 0 0 1.5` reads as a quad and port 5 and prints `[IPV4].5`, as `10.0.0.1.5`
    /// does; a short port (`.22`, `.80`) cannot be told apart from a fifth number, and hiding
    /// more is the safe side. Four single digits, which ``isSpacedQuad`` refuses, are read here
    /// when a port of two to five digits follows (`8 8 8 8.53` prints `[IPV4].53`); the pattern
    /// keeps them out otherwise (`1 2 3 4.5` stays), so ``isPortTailQuad`` can let them through.
    static let portTailSpacedQuad: String = {
        let o = #"(?:25[0-5]|2[0-4]\d|1?\d?\d)"#, s = #"[\h\u00B7]"#, single = #"\d"# + s + #"\d"# + s + #"\d"# + s + #"\d"#
        return #"(?<!\d)(?<!\d\.)(?!0+[\h\u00B7])(?:"#
            + "(?!" + single + #"(?!\d))(?:"# + o + s + "){3}" + o + portTail
            + "|" + single + #"(?=\.\d{2,5}(?!\d|\.\d)))"#
    }()
    /// CHE-856: a partly spaced quad, where OCR kept some of the three dots and read the others
    /// as spaces (`10.0.0 1`, `10 0.0.1`, `10.0 0 1`, `10 0.0 1`, `10 0 0.1`), with or without a
    /// port tail (`10.0 0 1.443`). Separators are a dot or what the wide quad takes, with at
    /// least one of each. Refused on purpose: a dot, a space, then a dot (`10.0 0.1`), since that
    /// is how two decimals sit side by side (`1.25 1.30`, a load average; `3.11 3.12`). A number
    /// beyond the quad refuses it: on the right a digit, or a space or a dot and a digit (a port
    /// tail aside); on the left a digit, or a digit and a dot. So it never reads a run of five
    /// from its first number: `1.10 0 0 1` stays a dotted number, as the spaced rules decided
    /// (CHE-727), and so does the same shape `10.0 0 0 1`. Accepted cost of that refusal: with a
    /// number after the quad, it stays in the clear (`10.0 0 1 22`) or, when the quad can start
    /// one number later, shows the first number (`192 168.1 20 5` prints `192 [IPV4]`). Main
    /// showed all of these. Four single digits are refused in the pattern, not by the validator,
    /// so the scan moves on one number instead of skipping the refused match (`1 2 3.4.55`
    /// prints `1 [IPV4]`, and `1 1 0.0.10` prints `1 [IPV4]`).
    static let mixedSpacedQuad: String = {
        let o = #"(?:25[0-5]|2[0-4]\d|1?\d?\d)"#, s = #"[\h\u00B7]"#, d = #"\."#
        let shapes = [d + o + s + o + s + o, s + o + d + o + s + o, s + o + s + o + d + o,
                      d + o + d + o + s + o, s + o + d + o + d + o]
        return #"(?<!\d)(?<!\d\.)(?!0+[.\h\u00B7])(?!\d[.\h\u00B7]\d[.\h\u00B7]\d[.\h\u00B7]\d(?!\d))"# + o + "(?:" + shapes.joined(separator: "|") + ")"
            + #"(?!\d)(?![\h\u00B7]\d)(?:(?!\.\d)|"# + portTail + ")"
    }()
    /// CHE-880: the wide quad, refusing four single digits in the pattern itself. Each rule above
    /// matched `1 2 3 4` in `1 2 3 4 55`, ``isSpacedQuad`` refused it, and the scan went on after
    /// the refused match, so the quad one number later (`2 3 4 55`) was never tried and the run
    /// printed in full, whatever the separator. Here the lookahead fails at `1` without consuming
    /// it, so the scan moves on one number and reads `2 3 4 55`: `1 2 3 4 55` prints `1 [IPV4]`.
    /// One of the five still shows, here the first, as one does in any run of five
    /// (`1 192 168 1 20` prints `[IPV4] 20`). Four single digits alone (`1 2 3 4`) still stay. The rules above keep consuming and
    /// refusing: changing their patterns moves matches in longer runs
    /// (`1 2 3 4 10 20 30 40` would print `1 [IPV4] 20 30 40`), so this runs after them.
    static let shadowedSpacedQuad = #"(?<!\d)(?<!\d\.)(?!0+[\h\u00B7])(?!\d[\h\u00B7]\d[\h\u00B7]\d[\h\u00B7]\d(?!\d))(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)[\h\u00B7]){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?!\d|\.\d)"#
    /// Every spaced-quad pattern, for tests that swap the spaced IPV4 rules out.
    static let spacedQuadPatterns: Set<String> = [spacedQuad, dotEdgeSpacedQuad, openSpacedQuad, wideSpacedQuad,
                                                  portTailSpacedQuad, mixedSpacedQuad, shadowedSpacedQuad]
    /// True for a spaced quad with more than four digits and a first octet that is not 0. It
    /// counts digits only, so any separator the spaced-quad patterns take (thin space, figure
    /// space, tab and the dots of ``mixedSpacedQuad`` included) passes through it unchanged.
    static func isSpacedQuad(_ s: String) -> Bool {
        s.filter(\.isNumber).count > 4 && Int(s.prefix(while: \.isNumber)) != 0
    }
    /// The port-tail rule's validator: ``isSpacedQuad``, or four single digits, which
    /// ``portTailSpacedQuad`` matches only with a port of two to five digits after them and a
    /// first digit that is not 0.
    static func isPortTailQuad(_ s: String) -> Bool {
        isSpacedQuad(s) || s.filter(\.isNumber).count == 4
    }
    /// The late hits' two readings of a spaced-quad pattern: the quad right before a colon and
    /// right after one (one optional space beside the colon).
    static func quadsBesideColon(_ quad: String) -> (before: NSRegularExpression, after: NSRegularExpression) {
        (try! NSRegularExpression(pattern: quad + "(?=[ ]?:)"), try! NSRegularExpression(pattern: "(?<=:[ ]?)" + quad))
    }
    /// The late hits read the open quad (CHE-727). Anchored on the colon, an open edge cannot
    /// move a quad, and late hits only add, so this hides at least what main's quad did here.
    static let besideColon = quadsBesideColon(openSpacedQuad)
    /// The wider separator reading for the late hits (CHE-845).
    static let wideBesideColon = quadsBesideColon(wideSpacedQuad)
    /// The CHE-856 readings for the late hits: a quad with a port tail after a colon
    /// (`fe80::1 : 10 0 0 5.443`; a port tail and a colon cannot both follow a quad, so there
    /// is no reading before one) and a partly spaced quad on either side of one.
    static let keptDotsBesideColon: [NSRegularExpression] = {
        let mixed = quadsBesideColon(mixedSpacedQuad)
        return [quadsBesideColon(portTailSpacedQuad).after, mixed.before, mixed.after]
    }()
    /// A complete dotted quad, as the dotted IPV4 rule reads it. A CHE-856 late hit that overlaps
    /// one is dropped: late hits read the text before that rule runs, so `2001:db8::1 192.0.2.1`
    /// read `1 192.0.2` as a quad with port `.1` and the IPv6 token swallowed the address the
    /// dotted rule hides as its own `[IPV4]`.
    private static let dottedQuad = try! NSRegularExpression(pattern: #"\b(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)\b"#)
    private static let spacedV6 = try! NSRegularExpression(pattern: ipv6SpacedCandidate)
    private static let plainV6 = try! NSRegularExpression(pattern: ipv6Candidate)

    /// The spaced IPV6 rule's late hits (CHE-724): every spaced-digit quad beside a colon
    /// that a validated IPV6 hit, spaced or plain, overlaps. The spaced IPV6 rule runs before
    /// the spaced-quad IPV4 rule and may start on a quad's last octet (`10 0 0 1 : fe80::1`)
    /// or end on its first (`fe80::1 : 10 0 0 1`); the three octets left are no quad, so they
    /// stayed in the clear. Late hits leave every rule's own matching as it was and only add
    /// (``Rule/lateMatcher``), so the quad and the address go as one IPV6 token and nothing
    /// is hidden less than before. Reordering the two rules was measured and rejected: the
    /// shared octet is sometimes a real IPv6 group (`10 0 0 100 :: 5`), and the address leaked.
    /// Accepted cost: the colon may be the address's own, so three plain numbers right after
    /// an address whose last group is a small number go with it (`2001:db8::1 100 200 50 ms`
    /// prints `[IPV6] ms`), and a spaced quad right beside an address with no colon of its
    /// own joins its token (`fe80::1 10 0 0 2`). That shape cannot be told apart from the
    /// real leak (`fe80::1:10 0 0 1`), and hiding more is the safe side.
    /// A quad that ends a sentence or follows a dot (`fe80::1 : 10 0 0 1.`, `.10 0 0 1 : fe80::1`)
    /// or has no-break spaces between its octets is read too, through the open quad (CHE-727).
    /// The live late hits read the open quad (CHE-727), the wide quad (CHE-845), and the port-tail
    /// and partly spaced quads (CHE-856).
    static func spacedQuadsCutByIPv6(in text: String) -> [NSRange] {
        spacedQuadsCutByIPv6(in: text, besideColon: besideColon, also: [wideBesideColon],
                             keptDots: keptDotsBesideColon)
    }

    /// `besideColon` is a parameter only so a test can run main's quad here. Each further pair
    /// (`also`) adds its quads too; all are matched separately, not as one alternation, so the
    /// open quad's hit on a mixed run is not moved by an earlier wider one. `keptDots` readings
    /// (CHE-856) add theirs too, less any that overlaps a complete dotted quad (``dottedQuad``).
    static func spacedQuadsCutByIPv6(in text: String,
                                     besideColon: (before: NSRegularExpression, after: NSRegularExpression),
                                     also wider: [(before: NSRegularExpression, after: NSRegularExpression)] = [],
                                     keptDots: [NSRegularExpression] = []) -> [NSRange] {
        let ns = text as NSString, all = NSRange(location: 0, length: ns.length)
        func quadsBeside(_ pair: (before: NSRegularExpression, after: NSRegularExpression)) -> [NSRange] {
            (pair.before.matches(in: text, range: all) + pair.after.matches(in: text, range: all))
                .map(\.range).filter { isSpacedQuad(ns.substring(with: $0)) }
        }
        var quads = quadsBeside(besideColon)
        for pair in wider { quads += quadsBeside(pair) }
        if !keptDots.isEmpty {
            let dotted = dottedQuad.matches(in: text, range: all).map(\.range)
            quads += keptDots.flatMap { $0.matches(in: text, range: all).map(\.range) }
                .filter { q in isSpacedQuad(ns.substring(with: q)) && !dotted.contains { NSIntersectionRange($0, q).length > 0 } }
        }
        guard !quads.isEmpty else { return [] }
        // Mirrors the two IPV6 rules' own hits (plain matches plus validator; neither rule
        // uses retryShorter or a capture group). Keep it in step if either rule changes. The
        // plain list reads the text before the spaced rule's hits are replaced, so any drift
        // can only take in more, never less.
        let v6 = spacedV6.matches(in: text, range: all).map(\.range).filter { Validators.spacedIPv6(ns.substring(with: $0)) }
            + plainV6.matches(in: text, range: all).map(\.range).filter { Validators.ipv6(ns.substring(with: $0)) }
        // One merge walk over both lists sorted by start (no hit list overlaps itself much;
        // a nested search was quadratic on a long document).
        let qs = quads.sorted { $0.location < $1.location }, hs = v6.sorted { $0.location < $1.location }
        var out: [NSRange] = [], k = 0, reach = 0   // reach: the furthest end of hs[..<k]
        for q in qs {
            while k < hs.count, hs[k].location < NSMaxRange(q) { reach = max(reach, NSMaxRange(hs[k])); k += 1 }
            // hs[..<k] all start before q ends; one of them overlaps q when it ends after q starts.
            // A quad with a colon on both sides comes from both regexes; equal ranges sit
            // next to each other after the sort, so one check drops the copy.
            if reach > q.location, out.last != q { out.append(q) }
        }
        return out
    }

    /// Discord webhook URLs, with or without an API version in the path
    /// (`/api/webhooks/...`, `/api/v10/webhooks/...`). The versioned form is the one Discord's
    /// own docs and clients write, and it used to stay whole.
    static let discordWebhook = #"https?://(?:(?:ptb|canary)\.)?discord(?:app)?\.com/api/(?:v\d{1,2}/)?webhooks/\d{17,20}/[A-Za-z0-9_\-]{30,}"#

    /// Ordered most specific first, so a key is not eaten by a looser rule. The validators are
    /// passed as non-capturing closures: an unapplied reference to a static method is not a
    /// `@Sendable` function value, even when the method is pure.
    public static let builtin: [Rule] = [
        // --- Provider keys with a fixed prefix. These are the lowest false-positive rules. ---
        Rule(name: "AWS_KEY",     pattern: #"\b(?:A3T[A-Z0-9]|AKIA|ASIA|AGPA|AIDA|AROA|AIPA|ANPA|ANVA)[0-9A-Z]{16}\b"#, options: []),
        Rule(name: "GITHUB_PAT",  pattern: #"\b(?:ghp|gho|ghu|ghs|ghr|github_pat)_[A-Za-z0-9_]{20,}\b"#, options: []),
        // CHE-207: the same token as OCR reads it in small text. Measured misreads: the `g`
        // read as a, q, c or d (or 9), the `h` as n, the `_` dropped or read as a space or
        // " _ ", a `|` inside the body, and Cyrillic look-alikes (С, З, а) in the body. Each left
        // the body in the clear on main, because TOKEN refuses a body with a long lowercase run
        // and the exact prefix rule never fires. The whole match, look-alike prefix included,
        // is replaced. The validator asks the body for a digit, both letter cases, and an
        // upper-case share a random token has (a quarter of its letters or more), so a glued
        // camelCase identifier (`chunkedTransferEncodingHttp2`) stays. The body also takes `+`
        // (OCR reads `t` as `+`). Both edges are strict, so the rule never cuts another run:
        // it may not start after a word character, a Cyrillic letter, or any other character
        // TOKEN's or AZURE_CLIENT_SECRET's run takes (`.`, `-`, `+`, `/`, `=`, `|`, `~`), so it
        // never splits a run those rules would take whole (a JWT segment, an `sk-` key, a
        // `-gnu` path, a base64 blob with `/`), and it must end at whitespace, the end of the
        // line, or closing punctuation followed by either. Anywhere else (`-x`, `!x`, `/x`)
        // the match is refused, not cut, so TOKEN or SECRET still takes the whole run as on
        // main. Covered only where the prefix is misread; a correctly read `ghp_` with a `|` or
        // Cyrillic letter in the body is not (a known limit, as before).
        Rule(name: "GITHUB_PAT",  pattern: #"(?<![A-Za-z0-9_.\-+|/=~\u0400-\u04FF])[gaqcd9][hn][pousr](?:[ ]?_[ ]?|[ ]{1,2})?[A-Za-z0-9|+\u0400-\u04FF]{20,}(?=$|\s|[.,;:!?)\]}"'>]+(?:$|\s))"#,
             options: [], validator: { Validators.misreadGitHubBody($0) }),
        Rule(name: "GITLAB_PAT",  pattern: #"\bglpat-[A-Za-z0-9_\-]{20,}\b"#, options: []),
        // Anthropic keys (sk-ant-api03-, sk-ant-admin01-, sk-ant-oat01-) used to fall through to
        // OPENAI_KEY. This rule runs first so the label says whose key leaked.
        Rule(name: "ANTHROPIC_KEY", pattern: #"\bsk-ant-[A-Za-z0-9_\-]{20,}"#, options: []),
        // The validator refuses only a CSS class from a spinner kit ("sk-cube-grid-container-wrapper"):
        // short lowercase words joined by hyphens. A key with one digit or none, such as
        // `sk-live-phwfvcajkbjyn3mgwsiu`, is still a key.
        Rule(name: "OPENAI_KEY",  pattern: #"\bsk-(?:proj-|svcacct-|admin-|live-)?[A-Za-z0-9_\-]{20,}\b"#, options: [],
             validator: { !Validators.looksLikeHyphenatedWords($0) }),
        // Stripe secret and restricted keys, live and test, plus webhook signing secrets.
        // Publishable keys (pk_) are public by design and are left alone.
        Rule(name: "STRIPE_KEY",  pattern: #"\b(?:sk|rk)_(?:live|test|prod)_[A-Za-z0-9]{20,}\b"#, options: []),
        Rule(name: "STRIPE_KEY",  pattern: #"\bwhsec_[A-Za-z0-9+/=]{24,}"#, options: []),
        // Webhook URLs carry their secret in the path. TOKEN skips anything with "://", so
        // without these rules the whole URL reached the model.
        // Both also read a URL written with JSON-escaped slashes (`https:\/\/hooks...`), as late
        // hits (EscapedSlash.swift): with no `://` in it, neither pattern saw the URL.
        Rule(name: "SLACK_WEBHOOK", pattern: #"https?://hooks\.slack\.com/(?:services|workflows|triggers)/[A-Za-z0-9_\-/]{20,}"#,
             lateMatcher: { text in AddedReadings.ranges { EscapedSlash.slackWebhookRanges(in: text) } }),
        Rule(name: "DISCORD_WEBHOOK", pattern: discordWebhook,
             lateMatcher: { text in AddedReadings.ranges { EscapedSlash.discordWebhookRanges(in: text) } }),
        Rule(name: "SLACK_TOKEN", pattern: #"\b(?:xox[abposre]|xapp)-[A-Za-z0-9\-]{10,}\b"#, options: []),
        Rule(name: "NPM_TOKEN",   pattern: #"\bnpm_[A-Za-z0-9]{36}\b"#, options: []),
        Rule(name: "PYPI_TOKEN",  pattern: #"\bpypi-AgEIcHlwaS5vcmc[A-Za-z0-9_\-]{30,}"#, options: []),
        Rule(name: "HF_TOKEN",    pattern: #"\bhf_[A-Za-z0-9]{30,}\b"#, options: []),
        // Tailscale auth, API and OAuth client keys: tskey-auth-<id>-<secret>, plus the older
        // dash-free form (tskey-abcdef1432341818 in the Tailscale auth-keys docs) and OAuth
        // access tokens (tskey-0123456789ABCDEF...).
        Rule(name: "TAILSCALE_KEY", pattern: #"\btskey-(?:[a-z]+-[A-Za-z0-9_]{6,}-[A-Za-z0-9_]{10,}|[A-Za-z0-9]{16,}\b)"#, options: []),
        // 1Password: service account tokens, the account Secret Key from an Emergency Kit, and
        // op:// secret references. A reference is not the secret, but it names the vault and
        // item that hold one. A reference with a space in a name must be quoted, so the
        // unquoted form stops at whitespace.
        Rule(name: "ONEPASSWORD_TOKEN", pattern: #"\bops_eyJ[A-Za-z0-9+/=_\-]{20,}"#, options: []),
        Rule(name: "ONEPASSWORD_SECRET_KEY",
             pattern: #"\bA3-[A-Z0-9]{6}-(?:[A-Z0-9]{11}|[A-Z0-9]{6}-[A-Z0-9]{5})-[A-Z0-9]{5}-[A-Z0-9]{5}-[A-Z0-9]{5}\b"#, options: []),
        Rule(name: "OP_REF",      pattern: #"\bop://[^\s"'`<>]+"#, options: []),
        Rule(name: "GOOGLE_API_KEY", pattern: #"\bAIza[0-9A-Za-z_\-]{35}(?![0-9A-Za-z_\-])"#, options: []),
        Rule(name: "GOOGLE_OAUTH_SECRET", pattern: #"\bGOCSPX-[A-Za-z0-9_\-]{28}(?![A-Za-z0-9_\-])"#, options: []),
        // Twilio API key SIDs. Only SK..., because the AC... account SID is an identifier.
        Rule(name: "TWILIO_KEY",  pattern: #"\bSK[0-9a-fA-F]{32}\b"#, options: []),
        // Microsoft Entra (Azure AD) client secrets: three characters, a digit, "Q~", then the
        // rest. The shape is gitleaks' azure-ad-client-secret rule.
        Rule(name: "AZURE_CLIENT_SECRET", pattern: #"(?<![A-Za-z0-9_~.\-])[A-Za-z0-9_~.]{3}\dQ~[A-Za-z0-9_~.\-]{31,34}(?![A-Za-z0-9_~.\-])"#, options: []),
        // HashiCorp Vault service, batch and recovery tokens (hvs., hvb., hvr.).
        Rule(name: "VAULT_TOKEN", pattern: #"\bhv[sbr]\.[A-Za-z0-9_\-]{90,}"#, options: []),
        // The left edge is a lookbehind, not \b: "-" is a segment character but also a word
        // boundary, so with \b every "-eyJ" in a long run restarted a scan to the end of the line
        // (16 s on 100,000 characters of "eyJaaaaaaaa-"). Now only the first eyJ of a run starts.
        Rule(name: "JWT",         pattern: #"(?<![A-Za-z0-9_\-])eyJ[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}\b"#, options: []),
        // PEM headers, plus the PGP armor header ("-----BEGIN PGP PRIVATE KEY BLOCK-----").
        // The body lines below a header are late hits (KeyBlock.swift), one token a line: TOKEN
        // takes most of them, but not a line that opens with `/`, which it reads as a path.
        Rule(name: "PRIVATE_KEY", pattern: #"-----BEGIN [A-Z ]*PRIVATE KEY(?: BLOCK)?-----"#, options: [],
             lateMatcher: { text in AddedReadings.ranges { KeyBlock.bodyRanges(in: text) } }),

        // --- Credentials identified by their position, not their shape. ---
        // user:password inside a URL. A linear scanner with no password length cap (RDS IAM
        // tokens run to ~700 characters); its rules are in URLCreds.swift. Runs before EMAIL,
        // which would otherwise read "pass@host.com" as an address.
        // Late hits: the same scan with a host that is not written out after the `@`
        // (`@${DB_HOST}`, `@%2Fvar%2Frun`, `@/db`; URLCreds.wideHostRanges), and both scans over
        // a URL written with JSON-escaped slashes (EscapedSlash.swift).
        Rule(name: "URL_CREDS", pattern: URLCreds.referencePattern, matcher: { URLCreds.ranges(in: $0) },
             lateMatcher: { text in AddedReadings.ranges { URLCreds.wideHostRanges(in: text) + EscapedSlash.urlCredsRanges(in: text) } }),
        // CHE-475: a Bearer token part of which an earlier rule already replaced
        // (`[GITHUB_PAT]-tail`, `xy-[GITHUB_PAT]-tail`). Runs before the plain BEARER rule
        // below, which stops at the `[` and left the rest in the clear. A linear scanner, as a
        // regex for this shape overflowed ICU's stack on many glued placeholders; its rules
        // are in BearerTail.swift. The swallowed placeholders' counts are taken back
        // (`absorbsPlaceholder`): one token, one count. CHE-624 (Neon N1-3 on #228): token
        // units glued on after the padding (`xy-[GITHUB_PAT]==<tail>`) are a late hit, as for the
        // plain BEARER rule below (``BearerTail/placeholderTailRanges(in:)``), since neither
        // that rule nor its padded tail can cross the `[`.
        Rule(name: "BEARER", pattern: BearerTail.referencePattern, matcher: { BearerTail.ranges(in: $0) },
             lateMatcher: { BearerTail.placeholderTailRanges(in: $0) }, absorbsPlaceholder: true),
        // `[ \t]+`, never `\s+`: a builtin that can cross a newline redacts a joined document
        // differently from the lines it was joined from, which changed the line count in the
        // `--json` line array and left the token in the clear there.
        // The token class is RFC 6750's b64token (letters, digits, `-._~+/`, then `=` padding), so
        // a base64 token is not cut at its first `/` or `+` and is caught even when that comes
        // within its first 16 characters (CHE-250). `Bearer` has already named the run a
        // credential, so a run that looks like a path (`Bearer /run/secrets/api_token`) goes too:
        // about 1 in 64 base64 tokens starts with `/`, and a path test let those leak whole.
        // The run is written `{15}` then `+`, never `{16,}`: ICU keeps a backtrack frame per
        // iteration of a counted loop, so a run of ~400,000 characters overflowed its stack and
        // every later Bearer token in the document went unredacted (see `assignment`). The `=`
        // padding is bounded, `{0,64}`, for the same reason: an unbounded `=*` on a literal kept
        // one frame per `=`, and a run of ~400,000 `=` after a token failed the same way.
        // CHE-605 (review of #143): token characters glued on after the padding
        // (`Bearer <token>=/<tail>`, `Bearer <token>==<tail>`) are part of the token, but the
        // plain pattern ends at the padding and the tail, too short for TOKEN or refused by it as
        // a path, was left in the clear (before #143, TOKEN took it from the `=`). The whole
        // token with its tail is a late hit (``BearerTail/paddedTailRanges(in:)``): the plain
        // hit is unchanged, so every later rule still reads a cue word glued to the padding
        // (`Bearer <token>=acct <number>` keeps BANK_ACCT's number masked), and the late hit
        // takes in the tail and the tokens inside it at the end.
        Rule(name: "BEARER",      pattern: #"\bBearer[ \t]+[A-Za-z0-9._~+/\-]{15}[A-Za-z0-9._~+/\-]+={0,64}"#,
             lateMatcher: { BearerTail.paddedTailRanges(in: $0) }),
        // HTTP Basic credentials: base64 of user:password. The validator decodes the match and
        // requires a colon, so the English word "basic" followed by a word never fires.
        // CHE-626 item 3: token characters glued on after the padding (`Basic <b64>===<tail>`,
        // `Basic <b64>=/<tail>`) are a late hit, as BEARER's are (CHE-605), checked by the same
        // validator on the value before the padding (``BearerTail/basicPaddedTailRanges(in:)``).
        Rule(name: "BASIC_AUTH",  pattern: #"\bBasic[ \t]+[A-Za-z0-9+/]{6,}={0,2}"#,
             validator: { Validators.basicAuth($0) },
             lateMatcher: { BearerTail.basicPaddedTailRanges(in: $0) }),
        // KEY=value and KEY: value lines (.env files, YAML, JSON, headers, query strings).
        // Only the value goes. The validator drops placeholders, code references such as
        // process.env.X, and values another rule already replaced.
        // CHE-626 item 1: BANK_ACCT reads the text before these values go, as it does for the
        // session keys below (CHE-607): a value can hold an account cue (`token=acct:x <number>`).
        // The same cue read is on the `--flag`, Authorization and Set-Cookie rules.
        // Late hits (PassPhrase.swift): after a password key, an unquoted value with spaces, a
        // quoted value of plain words, and a quoted value with an escaped quote in it. This
        // pass reads one word, keeps plain words as prose, and stops at the first quote.
        Rule(name: "SECRET",      pattern: assignment(#"(?:=>?|:=?)"#),
             validator: { Validators.secretValue($0) }, replacesCaptureGroup: true, rescansValues: true,
             lateMatcher: { text in AddedReadings.ranges { PassPhrase.ranges(in: text) + SpacedKeyName.ranges(in: text) } },
             cueRules: ["BANK_ACCT"]),
        // Long command-line flags with a space instead of "=": `--password X`, `--token X`,
        // `--api-key X`, `--http-password X`. A value that starts with "-" is the next flag.
        Rule(name: "SECRET",
             pattern: #"(?<![\w\-])--(?:[\w\-]{0,20}-)?(?:password|passwd|pass|token|secret|api-?key|access-key|secret-key|auth-token|access-token)[ \t]+(?!-)"# + flagValue,
             validator: { Validators.secretValue($0) }, replacesCaptureGroup: true, cueRules: ["BANK_ACCT"]),
        // `-p X` only after a command where -p means password, never as a bare flag (`mkdir -p`,
        // `ssh -p 22`). sshpass takes `-p X` or `-pX`; docker, podman and helm registry login
        // take `-p X`. mysql takes only `-pX`: with a space, the next word is the database name.
        // Case-sensitive so mysql's `-P 3306` (port) is not read as a password.
        // Neon review of the CHE-624 branch, N1-6: these read account cues in their value too.
        Rule(name: "SECRET",
             pattern: #"\bsshpass(?:[ \t]+-[A-Za-oq-z][^\s]*){0,4}[ \t]+-p[ \t]*"# + flagValue,
             options: [], validator: { Validators.secretValue($0) }, replacesCaptureGroup: true, cueRules: ["BANK_ACCT"]),
        Rule(name: "SECRET",
             pattern: #"\b(?:docker|podman|nerdctl|buildah|skopeo|oras|helm[ \t]+registry)[ \t]+login\b[^\n|;&]{0,120}?[ \t]-p[ \t]+(?!-)"# + flagValue,
             options: [], validator: { Validators.secretValue($0) }, replacesCaptureGroup: true, cueRules: ["BANK_ACCT"]),
        Rule(name: "SECRET",
             pattern: #"\b(?:mysql|mysqldump|mysqladmin|mariadb)\b[^\n|;&]{0,120}?[ \t]-p(?=[^\s])"# + flagValue,
             options: [], validator: { Validators.secretValue($0) }, replacesCaptureGroup: true, cueRules: ["BANK_ACCT"]),
        // `curl -u user:password` and `--user user:password`. Only the password goes.
        Rule(name: "SECRET",
             pattern: #"\bcurl\b[^\n|;&]{0,200}?[ \t](?:-u|--user)(?:[ \t]+|=)["']?[^\s:"']{0,128}:([^\s"']{1,256})"#,
             options: [], validator: { Validators.secretValue($0) }, replacesCaptureGroup: true),
        // `Authorization: <value>` and `Authorization: <scheme> <value>` for schemes other than
        // Bearer and Basic, which have their own rules above (`token <hex>` is GitHub's form).
        Rule(name: "SECRET",
             pattern: #"\bAuthorization["']?[ \t]*[:=][ \t]*["']?(?:(?!(?:Bearer|Basic)\b)[A-Za-z][\w\-]{0,20}[ \t]+)?([^\s"'`,;]{1,1024})"#,
             validator: { Validators.secretValue($0) }, replacesCaptureGroup: true,
             lateMatcher: { text in AddedReadings.ranges { AuthHeader.ranges(in: text) } }, cueRules: ["BANK_ACCT"]),
        // Cookie header: every name=value pair on the line whose value secretValue accepts, so
        // short plain values such as `theme=dark` stay. The rule's own pass is the chained regex
        // it always was (each later pair chained with \G and a ";"), so every rule after it reads
        // exactly the text it read before. A linear scanner (CHE-132; its rules are in
        // CookieChain.swift) reads past the segments that stop the chain (no `=`, `;;`, JSON, a
        // value with a space) and gives its hits as late hits: they go in after every other
        // rule, so a value or tail it takes never hides a later rule's cue word
        // (`sid=<v> account; <number>` keeps BANK_ACCT's number redacted).
        Rule(name: "SECRET",
             pattern: CookieChain.referencePattern,
             validator: { Validators.secretValue($0) }, replacesCaptureGroup: true,
             lateMatcher: { CookieChain.scannerRanges(in: $0) }),
        // Set-Cookie: only the first pair is the cookie; the rest are attributes (Path=/).
        Rule(name: "SECRET",
             pattern: #"\bSet-Cookie["']?[ \t]*:[ \t]*["']?[^\s=;,"]{1,256}="# + CookieChain.valuePattern,
             validator: { Validators.secretValue($0) }, replacesCaptureGroup: true, cueRules: ["BANK_ACCT"]),
        // A session cookie's name as a plain key with no Cookie header (CHE-245): JSON
        // (`"session": "<v>"`), env and query pairs (`sid=<v>`), `PHPSESSID=<v>`. It sits after
        // both Cookie rules: a value it replaced first would read as "already replaced" to the
        // Cookie scanner, which then drops that pair and the rest of its segment
        // (`Cookie: sid=<v> <more>` would keep `<more>`).
        // A quoted value that opens with a gap (`sid=' <v>'`) is left to the Cookie rule, which
        // keeps the gap and judges a dropped quote (`sid=' <v>; theme='dark'`) on its own; taking
        // it here swallowed the gap and the next pair, and hid the Cookie rule's later hit inside
        // it (Neon review). Outside a Cookie header such a value shows, as on main.
        // BANK_ACCT also reads the text before its values go (CHE-607, review of #209): a value
        // can hold an account cue (`sid=acct:x <number>`), and replacing it hid the cue, so the
        // number after it showed where main masked it.
        Rule(name: "SECRET",      pattern: assignment(#"(?:=>?|:=?)"#, keywords: sessionKeywords),
             validator: { !startsWithGap($0) && Validators.secretValue($0) },
             replacesCaptureGroup: true, rescansValues: true, cueRules: ["BANK_ACCT"]),
        // OAuth authorization codes in URLs (`?code=...`, `&code=...`, `#code=...`, CHE-809).
        // Linear scanner in OAuthCode.swift: masks `code=` values on loopback hosts, OAuth paths
        // (`/callback`, `/oauth`, ...), or URLs with an OAuth sibling parameter (`state=`, `scope=`,
        // ...), vetted by Validators.secretValue so HTTP status codes and placeholders stay clear.
        Rule(name: "SECRET", pattern: OAuthCode.referencePattern, matcher: { OAuthCode.ranges(in: $0) }),
        // A value named in prose with no separator: `the token is <v>`, `my password was <v>`
        // (CHE-131). Only `is` or `was` after the key word, then one bare or quoted word. This is
        // the safe subset of the gap: the value needs 8 or more characters with a letter and a
        // digit, so prose such as "the password is incorrect", "the token is valid" or "the token
        // is ERC721" stays, and a number with a unit or a word with a hyphenated suffix
        // ("86400s", "12chars", "base64url-encoded", "2048-bit") is refused by the validator.
        // Letters-only, digits-only and shorter values after `is` are still missed: catching
        // those is a product call (CHE-131). Plural keys (`max tokens is 4096`) never match. A key
        // word after `_` or `-` counts, so `DB_PASSWORD is <v>` and `X-Auth-Token is <v>` go too,
        // and so do up to three short `_`/`-` suffix parts after it (`GITHUB_TOKEN_PROD_EU is
        // <v>`), `is:` and `api  key`. The value has no length cap (a cap leaked the tail of a longer value) and
        // is written `{8}` then a plain run, never a counted loop such as `{8,}`: ICU keeps a
        // backtrack frame per iteration of one, and a long run overflowed its stack (see
        // `assignment`). An unquoted value runs to the next space, quotes and all (`Tr0"ub4dor&3`,
        // `("abc123xyz9")`), so punctuation after it (`Tr0ub4dor&3...`, `Hunter2024;)`) is
        // redacted with it, as the `token:` form does; the validator drops wrapper punctuation
        // and a trailing `.,;:)!?` run before it judges the value. A value that opens with a
        // quote stops at the next quote (the lookbehinds pick the branch; a quoted value too
        // short for 8 falls back to the unquoted one, quote included). The unquoted run is
        // `[^\s]`, not `\S`: ICU overflows on `\S*` over a long run and the line goes unread,
        // while a bracket class runs flat (LeakRegressionTests, 400,000 characters). Known limit: a quoted
        // value keeps what follows its closing quote, so `"Tr0ub4dor"xyz` shows `"xyz`.
        Rule(name: "SECRET",
             pattern: #"(?<![A-Za-z0-9])(?:pass(?:word|wd|phrase|code)|secret|token|credential|apikey|(?:api|access|secret|private|auth|refresh|session|client)[ \t_\-]{0,2}(?:key|token|secret))(?:[_\-][A-Za-z0-9]{1,12}){0,3}[ \t]+(?:is|was):?[ \t]+["'`]?((?<=["'`])[^\s"'`]{8}[^\s"'`]*|(?<!["'`])[^\s]{8}[^\s]*)"#,
             validator: { Validators.proseSecretValue($0) }, replacesCaptureGroup: true),

        // OPENAI_KEY's shape right after a key word, with no CSS-class veto (CS-05 gap 5). A
        // proxy key the user names can be short lowercase words joined by hyphens
        // (`sk-my-super-secret-litellm-key`), the exact shape the first OPENAI_KEY rule spares
        // as a CSS class; after a key word it is a key. It sits after the SECRET rules so a
        // value they take whole (`password: "sk-... more words"`) is never cut short here.
        // Key words: key, api_key and the like, token, secret, password, credential, auth, in
        // any case, not continuing a longer word on the left ("monkey"); or camelCase
        // (`openaiKey`, `openAIKey`). A placeholder an earlier rule wrote (`[SECRET]`) is not a
        // key word: the guard lists, by name, every builtin above this rule whose `[NAME]` would
        // otherwise read as a key word (it ends in KEY, TOKEN, SECRET or AUTH), so
        // `password=[SECRET] sk-cube-grid-...` keeps its CSS class. Any other bracketed label
        // (`[API_KEY]`, `[MASTER_KEY]`, `[KEY]`, and `[TOKEN]`, whose rule runs after this one)
        // is text the user wrote, so it still counts as a key word. Then an optional
        // `_DEV`-style or digit suffix (never a hyphen, so CSS custom properties such as `--key-color` stay out), an optional " is", a closing
        // quote or `]` (`environ["OPENAI_API_KEY"] =`), one `:` `=` `=>` `:=`, and an opening
        // quote, backtick or `[`. A key inside an HTML class list (`class="auth sk-..."`) is
        // left alone. `\b(?=sk-)` comes first so the lookbehinds run only where a key starts.
        Rule(name: "OPENAI_KEY",
             pattern: #"\b(?=sk-)(?<!class(?:Name)?=["'][^"'\n]{0,60})(?<!\[(?:SECRET|BASIC_AUTH|PRIVATE_KEY|(?:AWS|ANTHROPIC|OPENAI|STRIPE|TAILSCALE|ONEPASSWORD_SECRET|GOOGLE_API|TWILIO)_KEY|(?:SLACK|NPM|PYPI|HF|ONEPASSWORD|VAULT)_TOKEN|(?:GOOGLE_OAUTH|AZURE_CLIENT)_SECRET)\][ \t]{0,10})(?<=(?:(?:^|[^A-Za-z])(?i:(?:api|secret|master|access|private|virtual)?keys?|tokens?|secrets?|passwords?|passwd|credentials?|auth)|[A-Za-z](?:Key|Token|Secret|Password)s?)(?:(?:_[A-Za-z0-9]{1,12}){1,2}|[0-9]{1,3})?(?i:[ \t]{1,3}is)?["'`]?\]?[ \t]{0,10}(?:=>|:=|[:=])?[ \t]{0,10}\[?["'`]?)sk-(?:proj-|svcacct-|admin-|live-)?[A-Za-z0-9_\-]{20,}\b"#,
             options: []),

        // --- Personal data. ---
        // The domain must not be a @2x/@3x/@2.5x scale suffix on an image filename, so "CleanShot
        // 2026-09-12 at 10.22.33@2x.png" is not an address. The exclusion is anchored to image
        // extensions: me@2x.io and me@2.5x.io are addresses. Digit-only local parts are still addresses.
        // The local part starts only at the beginning of a run of local-part characters and is
        // bounded at 64 (RFC 5321), the domain at 253, so the engine never rescans a long run
        // from every word boundary (quadratic on "a.a.a..."). A leading-dot local part
        // (".foo@x.com", invalid under RFC 5322) is no longer matched.
        Rule(name: "EMAIL",       pattern: #"(?<![A-Za-z0-9._%+\-])\b[A-Za-z0-9._%+\-]{1,64}@(?!\d+(?:\.\d+)?x\.(?:png|jpe?g|gif|webp|heic|tiff?)\b)[A-Za-z0-9.\-]{1,253}\.[A-Za-z]{2,63}\b"#),
        // Late hits (NumberCues.swift): the same number with spaces or dots between its groups,
        // and a bare nine digits after `SSN` or `social security`.
        Rule(name: "SSN",         pattern: #"\b(?!000|666|9\d\d)\d{3}-(?!00)\d{2}-(?!0000)\d{4}\b"#, options: [],
             lateMatcher: { text in AddedReadings.ranges { NumberCues.ssnRanges(in: text) } }),
        // Windows and Office product keys: five groups of five from the product-key alphabet
        // (no vowels, no 0, 1 or 5; N is allowed since Windows 8), which keeps UUID fragments
        // and words out.
        Rule(name: "PRODUCT_KEY", pattern: #"\b[BCDFGHJKMNPQRTVWXY2346789]{5}(?:-[BCDFGHJKMNPQRTVWXY2346789]{5}){4}\b"#, options: []),
        // IBAN: country, two check digits, then the BBAN in optional groups of four and a short
        // tail, which may hold letters (Malta "... AST0 01S"). ISO 13616 mod-97 must pass. A
        // swallowed currency code ("... 00 USD") or trailing number fails the checksum, and
        // retryShorter then drops it at the group boundary.
        Rule(name: "IBAN",        pattern: #"\b[A-Z]{2}\d{2}(?: ?[A-Z0-9]{4}){2,7}(?: ?[A-Z0-9]{1,4})?\b"#, options: [],
             validator: { Validators.iban($0) }, retryShorter: true),
        Rule(name: "ROUTING",     pattern: #"\b\d{4}[ \-]?\d{4}[ \-]?\d\b"#, options: [], validator: { Validators.aba($0) }),
        // Payment card numbers: Luhn checksum, valid network IIN/length (Validators.paymentCard),
        // and URL-path resource ID exclusion (PaymentCard.swift, CHE-809).
        // Late hits (PaymentCard.lateRanges): a grouped card with a short number beside it (an
        // expiry, a security code), one with dots or wide gaps between its groups, and one with
        // wide gaps and its expiry date right after it.
        Rule(name: "CARD",        pattern: PaymentCard.referencePattern, options: [],
             matcher: { PaymentCard.ranges(in: $0) }, lateMatcher: { text in AddedReadings.ranges { PaymentCard.lateRanges(in: text) } }),
        // Bare digit runs are build numbers, epochs, and elapsed nanoseconds far more often than
        // account numbers. Require a context cue within 20 characters: an "acct"/"account"/"a/c"/
        // "micr" word, or a ROUTING hit already redacted on the same line (MICR strip).
        // ICU allows lookbehind with a bounded maximum length, which {0,20} is.
        // The cheap digit checks run first, so the cue lookbehind only runs where a digit run starts.
        Rule(name: "BANK_ACCT",   pattern: #"(?<!\d)(?=\d{8})(?<=(?:\b(?:acct|account|a/c|micr)\b|\[ROUTING\])[^\n\d]{0,20})\d{8,17}(?![\w\-/])"#),
        // Late hits (NumberCues.swift): a bare ten digits after a phone word (`phone 4155552671`).
        Rule(name: "PHONE",       pattern: #"(?<!\d)(?:\+?1[ \-.])?\(?\d{3}\)?[ \-.]\d{3}[ \-.]\d{4}(?!\d)"#, options: [],
             lateMatcher: { text in AddedReadings.ranges { NumberCues.phoneRanges(in: text) } }),
        // International numbers in E.164 style ("+44 7911 123456", "+33 1 42 68 53 00"). The
        // leading + is required; the validator wants 8 to 15 digits (the E.164 maximum), at least
        // one separator, and no date or thousands shape. retryShorter drops a trailing number
        // ("+44 7911 123456 2024").
        Rule(name: "PHONE",       pattern: #"(?<![\w+])\+[1-9]\d{0,2}(?:[ \-.]?\(?\d{1,4}\)?){2,5}(?!\d)"#, options: [],
             validator: { Validators.internationalPhone($0) }, retryShorter: true),
        Rule(name: "TOKEN",       pattern: #"(?<![A-Za-z0-9_\-+/=.])(?=[A-Za-z0-9_\-+/=.]*[a-z])(?=[A-Za-z0-9_\-+/=.]*[A-Z])[A-Za-z0-9_\-+/=.]{20,}"#, options: [], validator: { Validators.looksLikeSecret($0) }),
        // IPv6 runs before IPv4, so a v4-mapped address (::ffff:192.168.1.10) goes whole as one
        // IPV6 instead of leaving "::ffff:" in front of an IPV4 token (CHE-237). The pattern
        // only finds candidates; Validators.ipv6 parses them. The left edge refuses a start
        // right after a word character, a dot, or a colon that follows a hex digit or a colon,
        // so a run of nine groups is never redacted from its second group; a colon after a label
        // word with a letter outside a-f ("IPv6:", "src:") is allowed (CHE-239). The right edge refuses a word character, a colon, or a
        // dot before a digit; a sentence period and a "%en0" zone or "/64" prefix stay outside.
        // OCR-spaced IPv6 first, so the plain rule below cannot take the unspaced tail of
        // `2001:db8: 85a3::1` and leave its head in the clear (CHE-244).
        Rule(name: "IPV6",        pattern: ipv6SpacedCandidate, options: [],
             validator: { Validators.spacedIPv6($0) },
             lateMatcher: { spacedQuadsCutByIPv6(in: $0) }),
        Rule(name: "IPV6",        pattern: ipv6Candidate, options: [], validator: { Validators.ipv6($0) }),
        // A dotted run of six or more parts (an OID, a long version) goes whole when it holds
        // a quad the rule below would take (CHE-244). Read four parts at a time from the start,
        // an address later in the run (an SNMP OID indexed by address, 1.3.6.1.2.1.4.20.1.1.
        // 192.168.1.10) was split across two quads and its tail stayed in the clear. It never
        // starts inside a run (not after a digit and a dot) and never ends before another
        // `.digit`, so it takes the run or nothing; five parts are left to the quad rule, so
        // netstat's address.port keeps its port.
        Rule(name: "IPV4",        pattern: #"\b(?<!\d\.)[0-9]+(?:\.[0-9]+){5,}\b(?!\.\d)"#, options: [],
             validator: { Validators.dottedRunHoldsQuad($0) }),
        // Right after "version" or "ver", a run of five or more parts goes whole, a glued tail
        // ("5.6x") included. The old version shield moved the quad one part to the right, so
        // these runs had parts two to five hidden; the quad rule alone would show the fifth.
        Rule(name: "IPV4",        pattern: #"(?<=(?i:\b(?:ver|version))[ \t]{0,2}[:=]?[ \t]{0,2})\b[0-9]+(?:\.[0-9]+){4,}(?!\.?\d)"#, options: [],
             validator: { Validators.dottedRunHoldsQuad($0) }),
        // Every complete dotted quad, public or private (Ryan, CHE-237: "a full ipv4 and ipv6
        // should be redacted"), including the first four parts of a five-part run, so netstat's
        // 10.0.0.5.443 still redacts. No word shields one: "version" and "ver" did until
        // CHE-244, which let "Server version: 10.0.0.1" through, so a four-part version string
        // (version 1.2.3.4) now redacts too; a leaked address costs more than a redacted
        // version. "v1.2.3.4" fails the \b and stays. An address cut off by OCR ("10.10.1....")
        // has three parts and stays.
        Rule(name: "IPV4",        pattern: #"\b(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)\b"#, options: []),
        // Vision reads the dots of a small-font address as single spaces or middle dots
        // ("100 102 55 50"). Same name so the counts merge. Octets are range-checked by the
        // regex; the validator refuses four single digits ("1 2 3 4"), which is prose or a
        // version, not an address. Accepted cost: a four-column row of numbers up to 255 with
        // five or more digits, such as top output or CSS shorthand, also redacts; a miss is worse.
        // A first octet of 0 is refused: no routable address starts with 0, and SVG
        // `viewBox="0 0 24 24"` and CSS `margin: 0 16 24 16` are on most code screenshots. The
        // refusal sits in the pattern too, so `0 192 168 1 20` and `00 192 168 1 20` still match from 192.
        Rule(name: "IPV4",        pattern: spacedQuad, options: [],
             validator: { isSpacedQuad($0) }),
        // CHE-727: the same quad with open edges (``dotEdgeSpacedQuad``, ``openSpacedQuad``) reads what the rule above
        // left: a quad at a sentence period (`10 0 0 1.`), after a dot (`.10 0 0 1`), or with
        // no-break spaces between its octets. A dot with a digit beyond it still refuses it.
        // It runs after it, so every quad the rule above hides stays hidden as it was. The dot
        // edges come first with plain separators (``dotEdgeSpacedQuad``), then no-break spaces
        // too, so a no-break space before a quad at a sentence period stays an edge.
        Rule(name: "IPV4",        pattern: dotEdgeSpacedQuad, options: [],
             validator: { isSpacedQuad($0) }),
        Rule(name: "IPV4",        pattern: openSpacedQuad, options: [],
             validator: { isSpacedQuad($0) }),
        // CHE-845: any horizontal space (thin, figure, hair, em, tab and the rest of \h) between octets too, read
        // last so none of the three rules above changes its match on a mixed run.
        Rule(name: "IPV4",        pattern: wideSpacedQuad, options: [],
             validator: { isSpacedQuad($0) }),
        // CHE-856: a spaced quad with a netstat port after it (`10 0 0 5.443` prints
        // `[IPV4].443`, `10 0 0 1.5` prints `[IPV4].5`), then a quad with some dots read as
        // spaces (`10.0 0 1`, `10.0.0 1`). Both run after the four rules above, on what they left, so
        // no earlier match moves.
        Rule(name: "IPV4",        pattern: portTailSpacedQuad, options: [],
             validator: { isPortTailQuad($0) }),
        Rule(name: "IPV4",        pattern: mixedSpacedQuad, options: [],
             validator: { isSpacedQuad($0) }),
        // CHE-880: four or more single digits then a number from 10 to 255 (`1 2 3 4 55` prints
        // `1 [IPV4]`), which every rule above consumed and refused. Last, so no match moves.
        Rule(name: "IPV4",        pattern: shadowedSpacedQuad, options: [],
             validator: { isSpacedQuad($0) }),
    ]
}
