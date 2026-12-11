import Foundation

public enum Validators {
    /// Luhn check on 13 to 19 digits. Pure checksum helper; ``paymentCard(_:)`` layers card
    /// network IIN/length validation on top of it so non-card numeric IDs and timestamps stay clear.
    public static func luhn(_ s: String) -> Bool {
        let digits = s.compactMap { $0.wholeNumberValue }
        guard digits.count >= 13, digits.count <= 19 else { return false }
        var sum = 0
        for (i, d) in digits.reversed().enumerated() {
            if i % 2 == 1 { let x = d * 2; sum += x > 9 ? x - 9 : x } else { sum += d }
        }
        return sum % 10 == 0
    }

    /// Payment card validator (CHE-809): Luhn checksum plus a known payment-card IIN/BIN prefix
    /// and valid length per ISO/IEC 7812 and card network allocations. Keeps non-card 13-to-19-digit
    /// numbers (all-zeros, AliExpress `100500...`/`325680...` item IDs, snowflakes, millisecond and
    /// microsecond timestamps) from tripping `CARD` by the 1-in-10 Luhn chance alone.
    public static func paymentCard(_ s: String) -> Bool {
        guard luhn(s) else { return false }
        let d = s.compactMap { $0.isASCII ? $0.wholeNumberValue : nil }
        let n = d.count
        guard n >= 13, n <= 19 else { return false }
        let p2 = d[0] * 10 + d[1]
        let p3 = p2 * 10 + d[2]
        let p4 = p3 * 10 + d[3]
        switch d[0] {
        case 4:
            // Visa: 13, 16, or 19 digits.
            return n == 13 || n == 16 || n == 19
        case 5:
            // Mastercard (51-55, 16 digits) and Maestro/RuPay/Verve/Dankort/Bankcard (50, 56-58, 13-19).
            if (51...55).contains(p2) { return n == 16 }
            return p2 == 50 || (56...58).contains(p2)
        case 2:
            // Mastercard 2-series (2221-2720, 16 digits) and Mir (2200-2204, 16-19 digits).
            if (2221...2720).contains(p4) { return n == 16 }
            if (2200...2204).contains(p4) { return (16...19).contains(n) }
            return false
        case 3:
            // American Express (34, 37, 15 digits), Diners Club (300-305, 3095, 36, 38-39, 14-19),
            // and JCB (3528-3589, 16-19 digits).
            if p2 == 34 || p2 == 37 { return n == 15 }
            if (300...305).contains(p3) || p4 == 3095 || p2 == 36 || p2 == 38 || p2 == 39 {
                return (14...19).contains(n)
            }
            if (3528...3589).contains(p4) { return (16...19).contains(n) }
            return false
        case 6:
            // Discover (6011, 622126-622925, 644-649, 65), UnionPay (62), Maestro/RuPay/InterPayment/
            // InstaPayment/Hipercard (60, 63, 67).
            if p2 == 62 { return (16...19).contains(n) }
            if p2 == 60 || p2 == 63 || p2 == 65 || p2 == 67 || (644...649).contains(p3) {
                return (13...19).contains(n)
            }
            return false
        case 8:
            // UnionPay / RuPay (81-82, 16-19 digits) and Uzcard (8600, 16 digits).
            if p2 == 81 || p2 == 82 { return (16...19).contains(n) }
            if p4 == 8600 { return n == 16 }
            return false
        case 9:
            // Troy (9792, 16 digits) and Humocard (9860, 16 digits).
            return (p4 == 9792 || p4 == 9860) && n == 16
        default:
            return false
        }
    }

    /// ABA routing numbers carry a checksum; validating it keeps ROUTING from eating every 9-digit number.
    public static func aba(_ s: String) -> Bool {
        let d = s.compactMap { $0.wholeNumberValue }
        guard d.count == 9 else { return false }
        let sum = 3 * (d[0] + d[3] + d[6]) + 7 * (d[1] + d[4] + d[7]) + (d[2] + d[5] + d[8])
        return sum % 10 == 0
    }

    /// ISO 13616 IBAN check: 15 to 34 characters once spaces go, then move the first four to
    /// the end, turn letters into 10...35, and the number mod 97 must be 1. Computed digit by
    /// digit so a 34-character IBAN never overflows.
    public static func iban(_ s: String) -> Bool {
        let compact = s.filter { !$0.isWhitespace }
        guard (15...34).contains(compact.count), compact.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) })
        else { return false }
        let rearranged = compact.dropFirst(4) + compact.prefix(4)
        var remainder = 0
        for ch in rearranged.uppercased() {
            guard let v = ch.isNumber ? ch.wholeNumberValue : Int(ch.asciiValue!) - 55 else { return false }
            // A letter is two digits (10...35); fold each digit in separately.
            for digit in String(v) { remainder = (remainder * 10 + digit.wholeNumberValue!) % 97 }
        }
        return remainder == 1
    }

    /// HTTP Basic credentials are base64 of "user:password". Decoding and finding the colon
    /// is what separates them from the word "Basic" followed by an ordinary word.
    public static func basicAuth(_ s: String) -> Bool {
        guard let blob = s.split(whereSeparator: { $0 == " " || $0 == "\t" }).last else { return false }
        var b64 = String(blob)
        while b64.count % 4 != 0 { b64 += "=" }
        guard let data = Data(base64Encoded: b64), let decoded = String(data: data, encoding: .utf8)
        else { return false }
        guard let colon = decoded.firstIndex(of: ":"), colon != decoded.startIndex else { return false }
        // No control characters (C0, DEL, C1): random base64 that happens to decode is mostly
        // control bytes. Any other UTF-8 is fine, so "jose:contraña" is caught.
        return decoded.unicodeScalars.allSatisfy { v in
            v.value >= 0x20 && v.value != 0x7F && !(0x80...0x9F).contains(v.value)
        }
    }

    /// A whole IPv6 address in RFC 4291 text form: eight groups of one to four hex digits, or
    /// fewer with one `::`, optionally ending in a dotted quad that stands for the last two
    /// groups (::ffff:192.168.1.10). CHE-237. One extra rule on top of the RFC: a `::` at the
    /// start needs at least two groups after it, so a Python slice `a[::2]`, the loopback `::1`
    /// and the unspecified `::` stay (none of them names a host). Two more guards against code:
    /// a two-group `x::y` needs a digit and a group of three or more characters (`fe80::1`, and
    /// `fe80::1C2b` as OCR reads it), or, with no digit, two groups of three or more characters
    /// in one letter case (`dead::beef`, CHE-244), so a slice `x[1::2]` or a path `a::b`,
    /// `abc::de` or `Face::Add` stays.
    /// Longer forms are judged on structure alone, since Vision often reads `c` as `C`. An
    /// EUI-64 (`02:1a:2b:ff:fe:3c:4d:5e`) has the same shape as an address and is redacted too:
    /// a modified EUI-64 carries the device MAC, so letting it through would leak (CHE-239).
    public static func ipv6(_ s: String) -> Bool {
        var text = Substring(s)
        var tailGroups = 0
        // A dotted-quad tail: check it, then count it as two groups.
        if text.contains(".") {
            guard let colon = text.lastIndex(of: ":") else { return false }
            let quad = text[text.index(after: colon)...].split(separator: ".", omittingEmptySubsequences: false)
            guard quad.count == 4, quad.allSatisfy({ part in
                !part.isEmpty && part.count <= 3 && part.allSatisfy({ $0.isASCII && $0.isNumber }) && Int(part)! <= 255
            }) else { return false }
            tailGroups = 2
            // Keep the colon when it is half of a "::" (::1.2.3.4); otherwise drop it.
            let head = text[..<colon]
            text = head.hasSuffix(":") ? text[...colon] : head
            if text.isEmpty { return false }
        }
        func groups(_ part: Substring) -> Int? {
            if part.isEmpty { return 0 }
            let g = part.split(separator: ":", omittingEmptySubsequences: false)
            guard g.allSatisfy({ !$0.isEmpty && $0.count <= 4 && $0.allSatisfy({ $0.isASCII && $0.isHexDigit }) }) else { return nil }
            return g.count
        }
        let halves = text.components(separatedBy: "::")
        switch halves.count {
        case 1:
            guard let n = groups(text) else { return false }
            return n + tailGroups == 8
        case 2:
            guard let left = groups(Substring(halves[0])), let right = groups(Substring(halves[1])) else { return false }
            let right2 = right + tailGroups
            if left == 0 && right2 < 2 { return false }
            if left == 1 && right2 == 1 {
                let parts = [halves[0], halves[1]]
                let mixedCase = s.contains(where: { $0.isASCII && $0.isLowercase }) && s.contains(where: { $0.isASCII && $0.isUppercase })
                if s.contains(where: \.isNumber) {
                    // A digit and a long group: fe80::1, and fe80::1C2b as OCR reads small c (CHE-244).
                    guard parts.contains(where: { $0.count >= 3 }) else { return false }
                } else {
                    // No digit: both groups long and one letter case, so dead::beef goes and
                    // a::b, abc::de and Face::Add stay (CHE-244).
                    guard parts.allSatisfy({ $0.count >= 3 }), !mixedCase else { return false }
                }
            }
            return left + right2 <= 7
        default:
            return false
        }
    }

    /// An OCR-spaced IPv6 candidate (`2001:db8: 85a3::1`; CHE-244) holds an address: it has a
    /// space, two groups, and parses once the spaces are gone. When the whole match fails, an
    /// inner span from one group boundary to another is tried too, and if one passes the whole
    /// match goes. The spaced pattern never stops before a ` : group` neighbour, so a port or a
    /// time beside the address (`...:370: 7334 : 443`, `10:42:17 : 2001:db8:0:1: 85a3::1`) can
    /// push the joined form past eight groups or add a second `::`; without this the address
    /// stayed in the clear, whole or in part. The neighbour is hidden with it, the same cost as
    /// the `: 404` join. An inner span must also hold a `::` or a group of three or more
    /// characters, so a run of small numbers (`1 : 2 : 3 : 4 : 5 : 6 : 7 : 8 : 9`) still stays.
    public static func spacedIPv6(_ m: String) -> Bool {
        func holds(_ s: Substring) -> Bool {
            let joined = s.replacingOccurrences(of: " ", with: "")
            return s.contains(" ") && joined.split(separator: ":").count >= 2 && ipv6(joined)
        }
        if holds(Substring(m)) { return true }
        // Group boundaries: a span starts on a non-space after the start, a space or a colon,
        // and ends on a non-space before the end, a space or a colon. An address has at most
        // eight groups, so a span is only tried while it holds at most eight group tokens (a
        // quad tail is one token): about a dozen spans per start, so the search stays linear in
        // the run. A span must also hold a space and a `::` or a group of three or more
        // characters (so `1 : 2 : 3 : 4 : 5 : 6 : 7 : 8 : 9` still stays); those are checked
        // from counts first, and only a span that passes them is joined and parsed.
        let chars = Array(m)
        func sep(_ c: Character) -> Bool { c == " " || c == ":" }
        // Prefix counts up to index i: group tokens that start, long tokens (three or more
        // characters, no dot) that start, and spaces.
        var tokensBefore = [Int](repeating: 0, count: chars.count + 1)
        var longBefore = tokensBefore, spacesBefore = tokensBefore
        for i in chars.indices {
            var long = 0, startsToken = 0
            if !sep(chars[i]) && (i == 0 || sep(chars[i - 1])) {
                startsToken = 1
                var j = i
                while j < chars.count && !sep(chars[j]) { j += 1 }
                long = (j - i >= 3 && !chars[i..<j].contains(".")) ? 1 : 0
            }
            tokensBefore[i + 1] = tokensBefore[i] + startsToken
            longBefore[i + 1] = longBefore[i] + long
            spacesBefore[i + 1] = spacesBefore[i] + (chars[i] == " " ? 1 : 0)
        }
        // A `::` once joined: two colons with only spaces between them, as (first, second).
        var doubleColons: [(Int, Int)] = []
        for i in chars.indices where chars[i] == ":" {
            var j = i + 1
            while j < chars.count && chars[j] == " " { j += 1 }
            if j < chars.count && chars[j] == ":" { doubleColons.append((i, j)) }
        }
        let starts = chars.indices.filter { i in chars[i] != " " && (i == 0 || sep(chars[i - 1])) }
        let ends = chars.indices.map { $0 + 1 }.filter { j in chars[j - 1] != " " && (j == chars.count || sep(chars[j])) }
        for a in starts {
            for b in ends where b > a && b - a < chars.count {
                if tokensBefore[b] - tokensBefore[a] > 8 { break }
                guard spacesBefore[b] > spacesBefore[a] else { continue }
                guard longBefore[b] > longBefore[a] || doubleColons.contains(where: { $0.0 >= a && $0.1 < b }) else { continue }
                if holds(Substring(String(chars[a..<b]))) { return true }
            }
        }
        return false
    }

    /// A long dotted run (five or more parts) holds an address when four parts in a row are octets
    /// as the `IPV4` pattern reads them (`25[0-5]|2[0-4]\d|1?\d?\d`: one or two digits, or three
    /// starting with 1 or 2 up to 255): then that rule would redact part of the run, and the
    /// whole run goes instead (CHE-244).
    public static func dottedRunHoldsQuad(_ s: String) -> Bool {
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        func octet(_ p: Substring) -> Bool {
            guard !p.isEmpty, p.count <= 3, p.allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
            return p.count < 3 || ((p.first == "1" || p.first == "2") && Int(p)! <= 255)
        }
        var run = 0
        for p in parts {
            run = octet(p) ? run + 1 : 0
            if run >= 4 { return true }
        }
        return false
    }

    /// True when the number of digits in `s` is inside `range`.
    public static func digitCount(_ s: String, in range: ClosedRange<Int>) -> Bool {
        range.contains(s.filter(\.isNumber).count)
    }

    /// International PHONE's veto: 8 to 15 digits, at least one separator after the "+", and
    /// not a date ("+2026-11-20") or a thousands-grouped number ("+12.345.678"). A bare "+"
    /// run ("+12345678") is a diff stat or a follower delta far more often than a phone.
    public static func internationalPhone(_ s: String) -> Bool {
        guard digitCount(s, in: 8...15) else { return false }
        guard s.dropFirst().contains(where: { " -.()".contains($0) }) else { return false }
        if fullMatch(#"\+\d{4}[\-./]\d{1,2}[\-./]\d{1,2}"#, s) { return false }
        if fullMatch(#"\+\d{1,3}(?:[.,]\d{3})+"#, s) { return false }
        return true
    }

    /// True when the whole of `s` matches `pattern`.
    static func fullMatch(_ pattern: String, _ s: String, caseInsensitive: Bool = false) -> Bool {
        var options: String.CompareOptions = [.regularExpression, .anchored]
        if caseInsensitive { options.insert(.caseInsensitive) }
        guard let r = s.range(of: pattern, options: options) else { return false }
        return r.upperBound == s.endIndex
    }

    /// Values that sit after a secret keyword but are not secrets: placeholders, masks, booleans,
    /// type names in docs, and code that reads the secret from somewhere else.
    private static let placeholderValues: Set<String> = [
        "true", "false", "null", "nil", "none", "undefined", "required", "optional", "string",
        "str", "bool", "boolean", "int", "integer", "number", "object", "example", "redacted",
        "hidden", "secret", "password", "token", "empty", "unset", "default", "changeit",
    ]
    private static let codeReferencePrefixes = [
        "process.env", "os.environ", "os.getenv", "env.", "env[", "config.", "settings.",
        "self.", "this.", "secrets.", "vars.", "inputs.", "import.meta",
    ]

    /// Whole-value shapes that point at a secret instead of being one. Each is a full match,
    /// so a real password that merely starts with "$" or "#", or holds "(", is still caught.
    /// Each must be valid ICU syntax: Apple's `String.range(of:options: .regularExpression)`
    /// tolerates some invalid escapes that NSRegularExpression (and so Windows Foundation)
    /// rejects, and a rejected pattern silently never matches (PR #23: `\u{2022}` made every
    /// mask such as `xxxx-xxxx` count as a secret on Windows). ValidatorsTests compiles them all.
    static let referenceShapes = [
        // Already replaced by a more specific rule. Only a value that is all placeholders: a
        // value with a visible tail, such as "[GITHUB_PAT] hunter2" after an OCR-misread token
        // matched first, is still a secret (Fable review F1 of #110). Separators and closing
        // punctuation may follow, as in "(token=[GITHUB_PAT])": they show nothing.
        #"(?:\[[A-Z0-9_]+\][\s,;:|.!?)\]}>]*)+"#,
        #"\$\{[^}]*\}"#,                       // ${DB_PASSWORD}
        #"\{\{.*\}\}"#,                        // {{ secrets.TOKEN }}
        #"\$[A-Z_][A-Z0-9_]*"#,                // $DB_PASSWORD
        #"%[A-Z_][A-Z0-9_]*%"#,                 // %DB_PASSWORD% (Windows)
        #"%\([A-Za-z_]\w*\)s"#,                // %(password)s (Python format)
        #"<[^<>]+>"#,                           // <your-token>
        #"[*\x{2022}\x{25CF}xX#.\-_]+"#,         // masks: ****, ••••, xxxx, ####
    ]

    /// `name(...)` call syntax in code: `getToken()`, `os.getenv("X")`, `getSecret(name)`. The
    /// arguments must be empty or quoted, or the name must read as code (a ".", a "_" or a
    /// camelCase hump), so a password such as "Hunter2(prod)" is not taken for a call.
    static func looksLikeCall(_ t: String) -> Bool {
        guard fullMatch(#"[A-Za-z_][\w.:]*\(.*\)"#, t), let open = t.firstIndex(of: "(") else { return false }
        let name = t[..<open]
        let args = t[t.index(after: open)..<t.index(before: t.endIndex)]
        if args.isEmpty || args.first == "\"" || args.first == "'" { return true }
        return name.contains(".") || name.contains("_") || fullMatch(#".*[a-z][A-Z].*"#, String(name))
    }

    /// First segments that make a dotted, digit-free value read as a code path, not a passphrase.
    /// Short everyday words (`this`, `data`, `app`) are left out, since a miss costs more than a false
    /// hit. A few roots are still words (`request`, `settings`), so `request.denied.again` is kept.
    static let codePathRoots: Set<String> = [
        "args", "cfg", "config", "creds", "ctx", "env", "json", "kwargs", "options", "opts", "os",
        "params", "payload", "process", "props", "req", "res", "request", "resp", "response",
        "secrets", "settings",
    ]

    /// True when a dotted value starts with a code root (`process.env.DB_PASS`,
    /// `response.data.token`). A "_" or camelCase segment alone is not enough: `iLove.myDog` and
    /// `horse_battery.staple` are passphrases.
    static func looksLikeCodePath(_ t: String) -> Bool {
        guard let first = t.split(separator: ".").first else { return false }
        return codePathRoots.contains(first.lowercased())
    }

    /// A CSS class name such as `sk-cube-grid-container-wrapper`: lowercase words joined by
    /// hyphens, at least three of them, none longer than 12 letters.
    public static func looksLikeHyphenatedWords(_ s: String) -> Bool {
        let parts = s.split(separator: "-", omittingEmptySubsequences: false)
        return parts.count >= 3 && parts.allSatisfy { !$0.isEmpty && $0.count <= 12 && $0.allSatisfy { $0.isASCII && $0.isLowercase } }
    }

    /// The veto for the misread GitHub token rule (CHE-207). The prefix there is only a
    /// look-alike (`ahp`, `qhp_`, `ghp `), so the body has to carry the evidence: after the
    /// three prefix letters and any separator, it needs a digit, an upper-case and a
    /// lower-case ASCII letter. A real token body is 36 random base62 characters and has all
    /// three; prose such as "chr ConfigurationManagerFactory" has no digit and stays. Upper
    /// case must also be at least a quarter of the ASCII letters: a random body is about half,
    /// a camelCase identifier glued to a look-alike prefix ("chunkedTransferEncodingHttp2",
    /// "chromeExtensionManifestV3Loader") is well under, and stays.
    public static func misreadGitHubBody(_ s: String) -> Bool {
        // Swift: drop the 3 prefix letters, then any spaces or `_` that separate the body.
        let body = s.dropFirst(3).drop { $0 == " " || $0 == "_" }
        var digit = false, upper = 0, lower = 0
        for c in body.unicodeScalars where c.isASCII {
            switch c.value {
            case 0x30...0x39: digit = true
            case 0x41...0x5A: upper += 1
            case 0x61...0x7A: lower += 1
            default: break
            }
        }
        // Swift: integer form of upper / (upper + lower) >= 0.25.
        return digit && upper > 0 && lower > 0 && upper * 4 >= upper + lower
    }

    /// SECRET's veto. A keyword cue (`password=`) is strong evidence by itself, so the bar is
    /// low: at least 6 characters, and a letters-only value needs 10 so prose such as
    /// "password: forgotten" survives. gitleaks' generic-api-key uses the same idea, a keyword
    /// plus a minimum length plus a letters-only allowlist.
    public static func secretValue(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard t.count >= 6 else { return false }
        let lower = t.lowercased()
        if Set(t).count == 1 { return false }                         // xxxxxx, ------
        if placeholderValues.contains(lower) { return false }
        if referenceShapes.contains(where: { fullMatch($0, t) }) { return false }
        if looksLikeCall(t) { return false }
        if t.contains("://") { return false }                         // URL
        // A path has a second "/" (/etc/secrets, ~/.ssh/key); "/x9Kq2..." alone is a password.
        if (t.hasPrefix("/") || t.hasPrefix("~/")) && t.dropFirst(2).contains("/") { return false }
        if codeReferencePrefixes.contains(where: { lower.hasPrefix($0) }) { return false }
        if fullMatch(#"your[a-z0-9_\-]*"#, lower) { return false }    // your_api_key_here
        // A dotted code path with no digit reads the secret from elsewhere: `response.data.token`.
        // It must also start with a code root such as `req` or `process`, so a dotted passphrase
        // such as `data.center.rocks` still redacts. Known gap, as on v0.5.0: the prefixes in
        // `codeReferencePrefixes` above (`this.`, `self.`, `config.`, `env.` and the rest) veto any
        // value that starts with them, so `this.is.my.password` is kept.
        if fullMatch(#"[a-z_][A-Za-z_]*(?:\.[A-Za-z_][A-Za-z_]*)+"#, t) && looksLikeCodePath(t) { return false }
        // A fraction or ratio is a count, not a PIN: `tests pass: 142/150`, `tokens: 123.4k/200k`.
        if fullMatch(#"\d+(?:\.\d+)?[kKmM]?/\d+(?:\.\d+)?[kKmM]?"#, t) { return false }
        // A quoted value may hold spaces; words of letters only are prose ("is required").
        if t.contains(" ") && t.split(separator: " ").allSatisfy({ $0.allSatisfy(\.isLetter) }) { return false }
        if t.allSatisfy({ $0.isLetter }) { return t.count >= 10 }
        return true
    }

    /// The veto for SECRET's prose form (`the token is <v>`, CHE-131). With no `=` or `:` the key
    /// word is weaker evidence, so on top of ``secretValue(_:)`` the value (judged without a
    /// trailing `.,;:)!?` run, which the rule redacts with it) needs 8 or more characters with a
    /// letter and a digit, and technical words common in prose are refused. Each veto is narrow,
    /// so a password that only looks like one (`v3ryS3cret`, `1234qwerty`, `hupvEw-8nyrba-cyrqok`,
    /// `x7k2-mfqz-91ab`) is still caught:
    /// - a number and a unit: `8characters`, `3600seconds`, `4096bits`;
    /// - a word with hyphenated letter suffixes when it has no uppercase letter or starts with a
    ///   technical word (`base64url-encoded`, `RS256-signed`), or a short capitals code and a
    ///   participle suffix (`PKCS8-encoded`, `SOC2-compliant`; `Winter2024-spring` is a secret);
    /// - parts joined by `-` or `/` that are all technical words, algorithm names, units or
    ///   digits (`ChaCha20-Poly1305`, `HS512/RS256`, `RSA-2048`, `AES-256-GCM`, `bcrypt/12rounds`),
    ///   or, with no uppercase letter, all 6 characters or fewer, technical or digits, with a
    ///   letters-only part among them (`gpt-4o-mini`, `claude-3-5-sonnet-20241022`), unless they
    ///   are three or more groups of one length from 4 to 6 with digits in two (a recovery code);
    /// - a format, algorithm, curve or version word with a number its family really has
    ///   (``proseTechnicalWord``): `base64url`, `utf8mb4`, `node18`, `secp256k1`, `aes256gcm`,
    ///   `OAuth2.0`, `v1.2.3-beta.1` (`python2024`, `http8080` and `ed123456` are secrets);
    /// - a hex literal of 16 digits or fewer (`0x1234abcd`; longer reads as a key), a size such
    ///   as `1024x768`, an ssh key file name (`id_ed25519`), a key or config file with a lowercase
    ///   name (`key1.pem`; `Hunter22.key` is a secret) or a function call (``proseCallName``)
    ///   with a lowercase or capitals argument (`getToken2()`, `getToken(userId2)`,
    ///   `env(API_KEY_2)`; `Ocx7ZMSdx(`, `hunter2(prod` and `my_pass(1234` are secrets).
    public static func proseSecretValue(_ raw: String) -> Bool {
        // Sentence punctuation after the value is not part of it. `!` and `?` can be (`Summer1!`),
        // so they count toward the length but not toward the vetoes (`3600seconds?`).
        // Trimmed by one scan from each end, so a long run of `.` or `)` costs linear time.
        // Wrapper punctuation (`(`, quotes, `**`, `[`, `{`, `_`, `…`) is not part of it either: the
        // rule takes an unquoted value whole, so `("abc123xyz9")` and `(base64url-encoded)` are
        // judged as the word inside (CHE-131 Fable round 6).
        let core = trimming(raw, leading: proseOpeners, trailing: proseClosers)
        // A reference keeps its braces: `${GITHUB_TOKEN_2}?` is judged as `${GITHUB_TOKEN_2}`.
        let plain = trimming(raw, leading: [], trailing: [".", ",", ";", ":", ")", "!", "?"])
        guard secretValue(plain), secretValue(core), core.count >= 8,
              core.contains(where: { $0.isASCII && $0.isLetter }),
              core.contains(where: { $0.isASCII && $0.isNumber }) else { return false }
        let v = trimming(core, leading: [], trailing: proseClosers.union(["!", "?"]))
        // A reference such as `$API_TOKEN_V2!` is still a reference without its `!`.
        if v != core, !secretValue(v) { return false }
        if proseVetoShapes.contains(where: { fullMatch($0, v, caseInsensitive: false) }) { return false }
        func technical(_ p: Substring) -> Bool {
            let w = String(p)
            return fullMatch(proseTechnicalWord, w, caseInsensitive: true)
                || fullMatch(proseAlgorithmName, w, caseInsensitive: true)
                || fullMatch(proseUnitWord, w, caseInsensitive: false)
        }
        if technical(Substring(v)) { return false }
        let hasUpper = v.contains(where: { $0.isASCII && $0.isUppercase })
        // Three or more lowercase groups of one length from 4 to 6 read as a recovery code
        // (`x7k2-mfqz-91ab`, `ux6f-zsby-hwgk`); the value already has a digit, so one group with
        // a digit is enough (CHE-131 Fable round 6).
        let hy = v.split(separator: "-", omittingEmptySubsequences: false)
        let recoveryCode = !hasUpper && !v.contains("/") && hy.count >= 3
            && Set(hy.map(\.count)).count == 1 && (4...6).contains(hy[0].count)
        if !recoveryCode, fullMatch(#"[A-Za-z0-9]+(?:-[A-Za-z]{2,})+"#, v),
           !hasUpper || technical(v.split(separator: "-")[0]) { return false }
        let parts = v.split(whereSeparator: { $0 == "-" || $0 == "/" })
        if parts.count > 1, parts.allSatisfy({ technical($0) || $0.allSatisfy(\.isNumber) }) { return false }
        // The same with a trailing participle or `bit` dropped: `SHA-256-hashed`, `RSA-2048-bit`,
        // `OAuth2.0-compliant` (`Tiger2024-elephant` keeps a part that is not technical).
        var stem = parts[...]
        while stem.count > 1, let last = stem.last,
              fullMatch(#"[a-z]{2,}(?:ed|ing|ant|ent|ible|able|ive)|bits?"#, String(last), caseInsensitive: false) {
            stem = stem.dropLast()
        }
        if stem.count < parts.count, stem.allSatisfy({ technical($0) || $0.allSatisfy(\.isNumber) }) { return false }
        if !hasUpper, v.contains("-"), !v.contains("/") {
            if !recoveryCode,
               hy.allSatisfy({ $0.count <= 6 || technical($0) || $0.allSatisfy(\.isNumber) }),
               hy.contains(where: { $0.allSatisfy(\.isLetter) }) { return false }
        }
        return true
    }

    /// Opening and closing punctuation ``proseSecretValue(_:)`` judges a value without.
    static let proseOpeners: Set<Character> = ["(", "[", "{", "\"", "'", "`", "*", "_", "\u{201C}", "\u{2018}"]
    static let proseClosers: Set<Character> = [".", ",", ";", ":", ")", "]", "}", "\"", "'", "`", "*", "_",
                                               "\u{201D}", "\u{2019}", "\u{2026}"]

    /// `s` without a leading run from `leading` and a trailing run from `trailing`. One scan from
    /// each end, so a long run costs linear time.
    private static func trimming(_ s: String, leading: Set<Character>, trailing: Set<Character>) -> String {
        var start = s.startIndex, end = s.endIndex
        while start < end, leading.contains(s[start]) { start = s.index(after: start) }
        while end > start, trailing.contains(s[s.index(before: end)]) { end = s.index(before: end) }
        return start == s.startIndex && end == s.endIndex ? s : String(s[start..<end])
    }

    /// A function name as prose writes one: camelCase (`getToken2`, `getV2Token`,
    /// `base64Encode`), snake_case (`get_token`), plain letters (`env`) or a hash name
    /// (`sha256`). `hunter2`, `kq7` and `kT9` are not names, so `hunter2(prod` stays a secret.
    static let proseCallName =
        #"(?:[a-z]{2,}\d*(?:[A-Z](?:[a-z]{2,}\d*|\d+))+|[a-z]{2,}(?:_[a-z0-9]+)+|[a-z]{2,}|sha(?:1|224|256|384|512)|md5|base(?:32|64)|crc32)"#

    /// Whole-value shapes ``proseSecretValue(_:)`` refuses, matched case-sensitively.
    static let proseVetoShapes = [
        proseUnitWord,                                          // 8characters, 3600seconds
        #"0x[0-9A-Fa-f]{1,16}"#,                                // a hex literal, not a key
        #"\d{2,5}x\d{2,5}"#,                                   // 1024x768
        // getToken2( from getToken2(), env(API_KEY_2, sha256(password+salt, base64(hmac(key2
        "\(proseCallName)(?:\\.\(proseCallName))*\\((?:\(proseCallName)\\()*"
            + #"(?:[a-z][A-Za-z]*\d*(?:\+[a-z][A-Za-z]*\d*)*|[A-Z][A-Z0-9_]*)?"#,
        #"id_(?:rsa|dsa|ecdsa|ed25519)(?:\.pub)?"#,             // ssh key file names
        #"[a-z0-9_\-]+\.(?:pem|key|pub|crt|cer|der|p12|pfx|jks|json|ya?ml|txt|toml|ini|conf)"#,
        #"[A-Z]{1,6}v?(?!(?:19|20)\d\d(?!\d))\d{1,5}[a-z]?(?:-[a-z]{2,}(?:ed|ing|ant|ent|ible|able|ive))+"#, // PKCS8-encoded, SOC2-compliant
        #"[vV]?\d+(?:\.\d+){1,3}(?:[-+][0-9A-Za-z][0-9A-Za-z.\-]*)?"#, // v1.2.3-beta.1
    ]

    /// A number and a unit, as prose writes a size or a limit (`8characters`, `4096bits`,
    /// `3600secs`). A number and any other word (`1234qwerty`, `123password`) is a secret.
    /// The lookahead makes a short unit give way to a longer one (`sec` in `seconds`), since
    /// ``fullMatch(_:_:caseInsensitive:)`` takes the first match and then checks its end.
    static let proseUnitWord =
        #"\d{1,6}(?:bits?|bytes?|chars?|characters?|digits?|letters?|words?|secs?|seconds?|mins?|minutes?|hours?|hrs?|days?|weeks?|months?|years?|ms|rounds?|times?|iterations?|requests?|req|kb|mb|gb|tb|kib|mib|gib|px)(?![A-Za-z])"#

    /// A bare algorithm, mode or scheme name, as a part of `RSA-2048`, `AES-256-GCM`,
    /// `HMAC-SHA256`, `ECDSA-P256` or `JWT/HS256`. Used by ``proseSecretValue(_:)`` only;
    /// matched case-insensitively.
    static let proseAlgorithmName =
        #"(?:rsa|aes|des|utf|3des|sha|hmac|gcm|cbc|ctr|ecb|ofb|cfb|ccm|siv|oaep|pss|jwt|jws|jwe|jwk|ecdsa|eddsa|ecdhe?|dhe?|dsa|bcrypt|scrypt|argon2(?:id|i|d)?|pbkdf2|hkdf|kdf|pkcs\d{0,2}|p(?:192|224|256|384|521)|x25519|x448|ed448|ed25519|md[245]|crc32)(?![A-Za-z0-9])"#

    /// A format, algorithm, curve, encoding or runtime name and its number, as prose names them
    /// after "the token is" (`base64url`, `sha256sum`, `utf8mb4`, `node18`, `secp256k1`,
    /// `prime256v1`, `chacha20`, `poly1305`, `oauth2.0`). Each family takes only the numbers it
    /// really has (`sha256`, not `sha2024`) and one known tail (`url`, `mb4`, `k1`, `sum`, `gcm`, `hex`), so a
    /// password that starts like one (`v3ryS3cret`, `md5aK29fLqP`, `blake2024`, `http8080`) is
    /// not refused. The lookahead makes `sha2` give way to `sha256`, as in ``proseUnitWord``.
    /// Used by ``proseSecretValue(_:)`` only; matched case-insensitively.
    static let proseTechnicalWord =
        #"(?:base(?:16|32|36|58|62|64|85|91)|sha(?:1|2|3|224|256|384|512)|md[245]|utf(?:7|8|16|32)|ucs[24]|rsa(?:1024|2048|3072|4096|8192)|aes(?:128|192|256)|[hrep]s(?:256|384|512)|ed(?:25519|448)|crc(?:8|16|32|64)|u?int(?:8|16|32|64|128)|float(?:16|32|64|128)|ipv[46]|http[123]|tls1|ssl[23]|x(?:86|64|509|25519|448)|arm(?:32|64)|node\d{1,2}|py(?:thon)?[23]|v\d{1,2}|secp(?:112|128|160|192|224|256|384|521)|sect(?:113|131|163|193|233|239|283|409|571)|prime(?:192|239|256)|brainpoolp(?:160|192|224|256|320|384|512)|curve(?:25519|448)|x?chacha(?:8|12|20)|poly1305|x?salsa20|blake[23]|oauth[12]|pbkdf2|argon2)(?:url|mb[34]|sum|le|be|gcm|cbc|ctr|hex|pss|bp|[krt]1|v[123]|id|[kbsid])?(?:\.\d{1,2})*(?![A-Za-z0-9])"#

    /// Shannon entropy, bits per character.
    public static func entropy(_ s: String) -> Double {
        guard !s.isEmpty else { return 0 }
        var freq: [Character: Int] = [:]
        for c in s { freq[c, default: 0] += 1 }
        let n = Double(s.count)
        return freq.values.reduce(0.0) { acc, c in
            let p = Double(c) / n
            return acc - p * log2(p)
        }
    }

    /// TOKEN is the catch-all for secrets with no recognizable prefix. Its character class
    /// contains "/" and ".", so without a gate it swallows every absolute path and screenshot
    /// filename. Measured on real input: paths and CleanShot filenames top out at 4.14 bits/char,
    /// prefix-less secrets start at 4.66. 4.4 sits in the gap for 32 characters and up.
    ///
    /// Below 32 characters a fixed 4.4 is unreachable or nearly so (n characters carry at most
    /// log2(n) bits each: 4.32 at 20), so a 24-character random secret was caught 16% of the time.
    /// Short runs also pass ``looksLikeShortSecret``; the 4.4 gate stays as an OR so a random key
    /// v0.5.0 caught is not lost. It skips only a value with a method name after a dot (four or
    /// more lowercase letters, then a capital: `WKWebView.loadHTMLString2`), so a dotted random
    /// password (`Kx9.mQ2vB7nZmqvbR8tY1pL3sD6fH`) is still caught.
    public static func looksLikeSecret(_ s: String) -> Bool {
        if s.contains("://") { return false }   // URL
        if s.hasPrefix("/")  { return false }   // absolute path
        if s.count < 32 {
            let dottedCode = fullMatch(#".*\.[a-z]{4,}[A-Z].*"#, s)
            return (entropy(s) >= 4.4 && !dottedCode) || looksLikeShortSecret(s)
        }
        return entropy(s) >= 4.4
    }

    /// Base64 starts of image and key files. A short fragment of one in source code is data, not
    /// a credential: PNG, GIF, WebP, SVG, and the OpenSSH public key blob.
    private static let base64FilePrefixes = ["iVBORw0KGgo", "R0lGOD", "UklGR", "PHN2Zy", "AAAAC3NzaC1", "AAAAB3NzaC1"]

    /// The 20 to 31 character gate. The bar scales with length (0.84 of the log2(n) ceiling) and
    /// four shape checks keep code out. Calibrated with seeded random strings: about 91% of
    /// base62, base64 and base64url secrets at every length from 20 to 31 pass (was 0% at 20,
    /// 16% at 24), and none of a 50-item corpus of identifiers, filenames, versions and paths does.
    /// - a digit: camelCase identifiers rarely have one, random base62 of 20 almost always does
    /// - no ".": dotted names, filenames and versions (`com.apple.Safari.v17`, `Ubuntu-22.04`)
    /// - no lowercase run longer than 5: words (`iPhone15ProMaxSimulator` has "imulator")
    /// - no all-digit segment of 3+ between separators: dates and numbers (`CVE-2024-3094-x`)
    /// - the character class (lower, upper, digit, other) changes at 40% or more of positions:
    ///   random text changes about 62% of the time, camelCase about 20%
    static func looksLikeShortSecret(_ s: String) -> Bool {
        let chars = Array(s)
        guard chars.count >= 2, chars.contains(where: \.isNumber), !chars.contains(".") else { return false }
        if base64FilePrefixes.contains(where: { s.hasPrefix($0) }) { return false }
        // Longest run of lowercase ASCII letters.
        var run = 0, longest = 0
        for c in chars { run = (c.isASCII && c.isLowercase) ? run + 1 : 0; longest = max(longest, run) }
        if longest > 5 { return false }
        let segments = s.split(whereSeparator: { "-_/+=".contains($0) })
        if segments.contains(where: { $0.count >= 3 && $0.allSatisfy(\.isNumber) }) { return false }
        // Share of adjacent pairs whose character class differs.
        func kind(_ c: Character) -> Int { c.isLowercase ? 0 : c.isUppercase ? 1 : c.isNumber ? 2 : 3 }
        let changes = zip(chars, chars.dropFirst()).filter { kind($0) != kind($1) }.count
        if Double(changes) / Double(chars.count - 1) < 0.4 { return false }
        return entropy(s) >= 0.84 * log2(Double(chars.count))
    }
}
