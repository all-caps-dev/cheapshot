import Foundation

/// Reads a rules file. Two forms:
///
/// - Version 1, the original: a JSON array of {name, pattern, caseInsensitive}. Custom rules only.
/// - Version 2 (NOV-156), an object:
///   `{"version": 2, "preset": "secrets-only", "disabled": ["IPV4", "group:network"],
///     "presets": {"client-share": {"disabled": ["EMAIL"]}},
///     "rules": [{"name", "pattern", "caseInsensitive", "enabled"}]}`
///
/// The CLI's --rules and the app's rules editor share this format. ``parse(_:)`` and ``load(_:)``
/// read the version 1 array exactly as they always have; ``parseContents(_:strict:warn:)`` reads
/// either form. Nothing here builds a `Redactor`: ``RuleFileContents`` is plain data.
public enum RuleFile {
    public struct LoadError: Error, Equatable, CustomStringConvertible {
        public let message: String
        public var description: String { message }
    }

    /// The highest file version this build understands.
    public static let currentVersion = 2

    private struct Entry: Decodable {
        var name: String
        var pattern: String
        var caseInsensitive: Bool?
        /// Version 2 only. Missing means true. A version 1 array ignores it, as it always ignored
        /// unknown keys.
        var enabled: Bool?
    }

    private struct ObjectForm: Decodable {
        var version: Int?
        var preset: String?
        var disabled: [String]?
        var presets: [String: UserPreset]?
        var rules: [Entry]?
    }

    private struct UserPreset: Decodable {
        var disabled: [String]?
    }

    public static func load(_ url: URL) throws -> [Rule] {
        try parse(try read(url))
    }

    /// The version 1 array, unchanged: an object, even a valid version 2 one, is an error here.
    public static func parse(_ data: Data) throws -> [Rule] {
        try parseArray(data, warn: { _ in })
    }

    private static func parseArray(_ data: Data, warn: (String) -> Void) throws -> [Rule] {
        let entries: [Entry]
        do { entries = try JSONDecoder().decode([Entry].self, from: data) }
        catch { throw LoadError(message: "rules file must be a JSON array of {name, pattern, caseInsensitive}: \(error.localizedDescription)") }
        return try rules(from: entries, honourEnabled: false, warn: warn)
    }

    /// Reads either form from disk. See ``parseContents(_:strict:warn:)``.
    public static func loadContents(_ url: URL, strict: Bool, warn: (String) -> Void) throws -> RuleFileContents {
        try parseContents(try read(url), strict: strict, warn: warn)
    }

    /// Reads either form. The failure direction is always toward more redaction (plan 4.4):
    ///
    /// | Case                         | strict (a named file) | not strict (the default file) |
    /// |------------------------------|-----------------------|-------------------------------|
    /// | not JSON, wrong shape, a bad custom rule | throws    | throws; the caller warns and runs every built-in |
    /// | `version` above 2            | throws                | throws, same                  |
    /// | unknown `preset`             | throws                | warns, preset is `everything` |
    /// | unknown name in `disabled` (or in a user preset) | throws | warns, that name is ignored |
    /// | a user preset named like a built-in one | throws     | warns, the user preset is ignored; a `preset` naming it warns and is `everything` (CHE-492) |
    /// | unknown top-level key (a misspelt `rules` would drop every custom rule) | throws | warns, the key is ignored and kept in ``RuleFileContents/ignoredKeys``, so the run is marked (CHE-486) |
    /// | an object with `version` below 2 | throws            | throws, same                  |
    ///
    /// A version 1 array gives contents with no preset and nothing disabled, so it behaves
    /// exactly as before.
    public static func parseContents(_ data: Data, strict: Bool, warn: (String) -> Void) throws -> RuleFileContents {
        // Not JSON, or not an object: the version 1 parser reports it, so the error text a
        // broken file has always produced stays the same.
        guard let top = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
              top is [String: Any] || top is [Any] else {
            _ = try parse(data)
            throw LoadError(message: "rules file must be a JSON array of rules or a version 2 object")
        }

        if top is [Any] {
            return RuleFileContents(version: 1, customRules: try parseArray(data, warn: warn))
        }

        let obj: ObjectForm
        do { obj = try JSONDecoder().decode(ObjectForm.self, from: data) }
        catch { throw LoadError(message: "rules file object is malformed: \(describe(error))") }

        let version = obj.version ?? currentVersion
        // Version 1 is the plain array and nothing else, so `version` stays a reliable switch for
        // callers: an object never reads as "version 1, nothing switched off".
        guard version >= currentVersion else {
            throw LoadError(message: "rules file object version \(version) is not valid; the object form is version \(currentVersion) (version 1 is the plain array)")
        }
        guard version <= currentVersion else {
            throw LoadError(message: "rules file version \(version) is newer than this cheapshot understands (\(currentVersion)); upgrade cheapshot")
        }

        /// Reports a problem that only throws for a named file. A throw starts "rules file:", so
        /// the Read hook's broken-rules check (plugin/hooks/cheapshot-read.sh) recognises it; a
        /// warning also says what the run does instead.
        func soft(_ problem: String, instead: String) throws {
            if strict { throw LoadError(message: "rules file: \(problem)") }
            warn("\(problem); \(instead)")
        }

        /// Resolves a `disabled` list to built-in names. Unknown items throw or are dropped.
        func resolveList(_ items: [String], where context: String) throws -> Set<String> {
            var out = Set<String>()
            for item in items {
                if let names = RuleCatalog.resolve(item) {
                    out.formUnion(names)
                } else {
                    try soft("\(context): \"\(shown(item))\" is not a built-in rule name or group", instead: "ignoring it")
                }
            }
            return out
        }

        // An unknown top-level key is never silent: custom rules live under `rules`, so a typo
        // such as "Rules" or "rule" would otherwise load a file with none of them.
        // The default file also keeps the keys it ignored, so the run is marked beyond the warning
        // (CHE-486): stderr, --json and the ledger, as for a run with a built-in rule off.
        var ignoredKeys: [String] = []
        if let dict = top as? [String: Any] {
            for key in dict.keys.sorted() where !knownKeys.contains(key) {
                let hint = knownKeys.first { $0 == key.lowercased() }.map { " (did you mean \"\($0)\"?)" } ?? ""
                // The key comes from the file: escape it to ASCII so a newline or U+2028 in it
                // cannot split stderr into a line the file chose (CHE-486 review).
                try soft("unknown top-level key \"\(shown(key))\"\(hint) (known keys: \(knownKeys.joined(separator: ", ")))", instead: "ignoring it")
                ignoredKeys.append(key)
            }
        }

        var userPresets: [String: Set<String>] = [:]
        var shadowed = Set<String>()
        for (rawName, p) in (obj.presets ?? [:]).sorted(by: { $0.key < $1.key }) {
            let name = rawName.lowercased()
            if RuleCatalog.preset(named: name) != nil {
                try soft("preset \"\(shown(rawName))\" has the name of a built-in preset", instead: "ignoring the file's version")
                shadowed.insert(name)
                continue
            }
            if userPresets[name] != nil {
                try soft("preset \"\(shown(rawName))\" is defined twice", instead: "ignoring the second")
                continue
            }
            userPresets[name] = try resolveList(p.disabled ?? [], where: "preset \(shown(rawName))")
        }

        var preset: String? = nil
        if let p = obj.preset {
            let lower = p.lowercased()
            if RuleCatalog.preset(named: lower) != nil || userPresets[lower] != nil {
                preset = lower
            } else {
                try soft("unknown preset \"\(shown(p))\"", instead: "using \(RuleCatalog.defaultPreset)")
                preset = nil
            }
        }

        // CHE-492: the file's `preset` names a preset the file also defined under a built-in
        // name. That definition was dropped above, so the name would resolve to the built-in,
        // which can keep fewer rules on than the file asked for: `secrets-only` defined as
        // "everything but IPV4" would run only the credentials group. Fall to `everything`
        // instead, the way an unknown preset does, so the run is never weaker than the file meant.
        // Refusing the file would be no better: the default file then runs without its custom
        // rules. Only the default file gets here; a named file threw at the definition. The
        // default preset is left alone: falling back from it changes nothing.
        // A --preset naming one of these names gets the same fallback in RuleSelection.resolve,
        // through ``RuleFileContents/shadowedPresets`` (CHE-492, review of PR #309).
        if let lower = preset, lower != RuleCatalog.defaultPreset, shadowed.contains(lower) {
            try soft("preset \"\(shown(lower))\" names the file's own preset, which was ignored, not the built-in one",
                     instead: "using \(RuleCatalog.defaultPreset)")
            preset = nil
        }

        let disabled = try resolveList(obj.disabled ?? [], where: "disabled")
        let custom = try rules(from: obj.rules ?? [], honourEnabled: true, warn: warn)
        return RuleFileContents(version: version, customRules: custom, preset: preset,
                                disabled: disabled, userPresets: userPresets, ignoredKeys: ignoredKeys,
                                shadowedPresets: shadowed)
    }

    // MARK: - helpers

    /// File text for a message, escaped to ASCII, so a newline, U+2028 or a C1 control in it
    /// cannot split stderr into a line the file chose (CHE-486 review for keys; CHE-821 and CHE-834 for every
    /// other message that quotes the file: rule, preset and `disabled` names, a decode error's key
    /// path; with `--rules` the soft problems throw too). Letters, digits and
    /// spaces come out unchanged; quotes and backslashes are escaped too.
    static func shown(_ text: String) -> String {
        text.unicodeScalars.map { $0.escaped(asASCII: true) }.joined()
    }

    /// A regex pattern for a message: printable ASCII (backslashes and quotes included) stays as
    /// written, so `\d{3` reads as the file has it, and every other scalar is escaped as in
    /// ``shown(_:)``, which keeps the message on one ASCII line (CHE-834).
    static func shownPattern(_ pattern: String) -> String {
        pattern.unicodeScalars.map { (0x20...0x7E).contains($0.value) ? String($0) : $0.escaped(asASCII: true) }.joined()
    }

    /// The object form's keys, in the order the docs list them.
    static let knownKeys = ["version", "preset", "disabled", "presets", "rules"]

    private static func read(_ url: URL) throws -> Data {
        do { return try Data(contentsOf: url) }
        catch { throw LoadError(message: "cannot read rules file \(url.path): \(error.localizedDescription)") }
    }

    /// Validates custom rule entries. With `honourEnabled`, an entry with `enabled: false` is
    /// still validated (a broken pattern is an error either way) and then left out.
    private static func rules(from entries: [Entry], honourEnabled: Bool, warn: (String) -> Void) throws -> [Rule] {
        // The name is printed inside the [NAME] placeholder, so it must be a plain ASCII token,
        // and two names that are the same once upper-cased are refused, as they always were.
        // `Rule.init` would replace a bad character with `_`; a file author is told instead.
        // The check runs on the upper-cased name, so a name that only upper-cases to ASCII
        // (`ſecret` to `SECRET`) still loads.
        var uppers: [String] = []
        for e in entries {
            let upper = e.name.uppercased()
            guard Rule.isPlainName(upper) else {
                throw LoadError(message: "rule name \"\(shown(e.name))\" must be letters, digits, _ or - only")
            }
            guard !uppers.contains(upper) else {
                throw LoadError(message: "duplicate rule name \(upper)")
            }
            uppers.append(upper)
        }
        // The accepted name is then put in the placeholder shape (`[A-Z0-9_]`, upper case, `-` as
        // `_`, CHE-483). Two names can now print the same (`my-rule` and `MY_RULE`), or print
        // like a built-in (`aws-key` as `AWS_KEY`), and their counts would merge. Such files
        // loaded before CHE-483, and the default file only warns when it cannot load, so a
        // refusal would drop every custom mask (Astra review). Each rule gets its own name
        // instead: a name already in the shape keeps it, and any other that the shape would
        // collide with gets the first free `_2`, `_3`. A name that upper-cases to a built-in's
        // (`EMAIL`, `email`) keeps sharing it, as it always has (the file always upper-cased) (#38 pins that a custom `EMAIL` survives
        // `secrets-only`); only a name the shape changed into a built-in's is moved. A disabled
        // entry holds its name too, so switching it never renames another rule.
        let shapes = uppers.map(Rule.placeholderName)
        let builtins = Set(Rule.builtin.map(\.name))
        var used = builtins.union(zip(uppers, shapes).filter { $0 == $1 }.map(\.1))
        var out: [Rule] = []
        for (i, e) in entries.enumerated() {
            let shape = shapes[i]
            var name = shape
            if uppers[i] != shape && used.contains(shape) {
                var n = 2
                while used.contains("\(shape)_\(n)") { n += 1 }
                name = "\(shape)_\(n)"
                warn("rule \"\(shown(e.name))\" prints as [\(name)]: [\(shape)] is another rule's")
            }
            used.insert(name)
            let opts: NSRegularExpression.Options = (e.caseInsensitive ?? true) ? [.caseInsensitive] : []
            do { _ = try NSRegularExpression(pattern: e.pattern, options: opts) }
            catch { throw LoadError(message: "rule \(uppers[i]): invalid pattern \(shownPattern(e.pattern))") }
            if honourEnabled, e.enabled == false { continue }
            if requiresCR(e.pattern) {
                // CHE-840: text and PDF text are normalised to LF first (CHE-806), so a rule
                // that needs a literal CR silently stops matching there. The pattern is not
                // printed; the rule is named and the warning stays on one ASCII line.
                warn("rule \"\(shown(e.name))\" [\(name)]: pattern requires a literal CR, but text and PDF text are normalized to LF line ends (CRLF and lone CR become LF), so it will not match there; use \\n or \\r?\\n instead")
            }
            out.append(Rule(name: name, pattern: e.pattern, options: opts))
        }
        return out
    }

    /// True when `pattern` requires a carriage return: a literal U+000D, or a regex escape that
    /// matches CR (`\r`, `\x0D`, `\u000D`, `\cM`). An optional CR (`\r?`, `\r*`, `\r{0,1}`) is
    /// not required, so `\r?\n` stays silent, and a doubled backslash before `r` (`\\r`) matches
    /// a literal backslash and an `r`, not CR. Escapes are consumed in pairs, so only an odd
    /// backslash run reaches `r` as an escape.
    static func requiresCR(_ pattern: String) -> Bool {
        let s = Array(pattern.unicodeScalars)
        var i = 0
        var inClass = false
        while i < s.count {
            let c = s[i]
            if c.value == 0x0D {
                if !inClass, isOptionalQuantifier(s, at: i + 1) { i += 1; continue }
                return true
            }
            if c == "[" && !inClass {
                inClass = true
                i += 1
                continue
            }
            if c == "]" && inClass {
                inClass = false
                i += 1
                continue
            }
            guard c == "\\", i + 1 < s.count else { i += 1; continue }
            let e = s[i + 1]
            var end = i + 2
            var matchesCR = false
            switch e {
            case "r":
                matchesCR = true
            case "x", "u":
                let digits = e == "x" ? 2 : 4
                if i + 2 < s.count, s[i + 2] == "{" {
                    // Braced form: \x{0D} or \u{000D}.
                    var j = i + 3
                    while j < s.count, s[j] != "}" { j += 1 }
                    if j < s.count {
                        matchesCR = hexValue(s[(i + 3)..<j]) == 0x0D
                        end = j + 1
                    }
                } else if i + 2 + digits <= s.count {
                    matchesCR = hexValue(s[(i + 2)..<(i + 2 + digits)]) == 0x0D
                    end = i + 2 + digits
                }
            case "c":
                if i + 2 < s.count, s[i + 2] == "M" || s[i + 2] == "m" { matchesCR = true }
                end = min(i + 3, s.count)
            default:
                // Consume the escaped scalar (`\\` included), so `\\r` leaves a plain `r`.
                i += 2
                continue
            }
            if matchesCR {
                if !inClass, isOptionalQuantifier(s, at: end) { i = end; continue }
                return true
            }
            i = end
        }
        return false
    }

    /// Whether the quantifier at `j` can match zero times (`?`, `*`, `{0}`, `{0,n}`).
    private static func isOptionalQuantifier(_ s: [Unicode.Scalar], at j: Int) -> Bool {
        guard j < s.count else { return false }
        if s[j] == "?" || s[j] == "*" { return true }
        if s[j] == "{", j + 2 < s.count, s[j + 1] == "0" {
            return s[j + 2] == "}" || s[j + 2] == ","
        }
        return false
    }

    /// Parses hex digits (case-insensitive); nil when empty or not hex.
    private static func hexValue(_ scalars: ArraySlice<Unicode.Scalar>) -> UInt32? {
        guard !scalars.isEmpty else { return nil }
        var v: UInt32 = 0
        for sc in scalars {
            let d: UInt32
            switch sc.value {
            case 0x30...0x39: d = sc.value - 0x30
            case 0x41...0x46: d = sc.value - 0x41 + 10
            case 0x61...0x66: d = sc.value - 0x61 + 10
            default: return nil
            }
            v = v * 16 + d
        }
        return v
    }

    /// A decoding error in one line, naming the key path when there is one.
    private static func describe(_ error: Error) -> String {
        guard let d = error as? DecodingError else { return error.localizedDescription }
        func path(_ c: DecodingError.Context) -> String {
            // A key on the path can come from the file (a user preset's name), so it is escaped.
            let p = c.codingPath.map { $0.intValue.map { "[\($0)]" } ?? shown($0.stringValue) }.joined(separator: ".")
            return p.isEmpty ? c.debugDescription : "\(p): \(c.debugDescription)"
        }
        switch d {
        case .typeMismatch(_, let c), .valueNotFound(_, let c), .dataCorrupted(let c): return path(c)
        case .keyNotFound(let k, let c): return path(c) + " (missing \(k.stringValue))"
        @unknown default: return error.localizedDescription
        }
    }
}

/// What a rules file says, validated, with no `Redactor` built yet. Turning this into the rules a
/// run uses (preset override, the all-rules switch) is a separate step.
public struct RuleFileContents {
    /// 1 for the original array, 2 for the object form.
    public let version: Int
    /// Enabled custom rules, in file order. They run before the built-ins.
    public let customRules: [Rule]
    /// The file's `preset`, lowercased, known to exist (built-in or in ``userPresets``). Nil
    /// means none set, or an unknown one was dropped with a warning; both mean `everything`.
    public let preset: String?
    /// Built-in names switched off by the file's `disabled` list, groups expanded.
    public let disabled: Set<String>
    /// The file's own presets, name (lowercased) to the built-in names each switches off.
    public let userPresets: [String: Set<String>]
    /// Unknown top-level keys the default file ignored with a warning, sorted. A misspelt `rules`
    /// lands here, and every custom rule under it is lost, so a non-empty list marks the run
    /// (CHE-486). Always empty for a named file, which throws instead, and for a version 1 array.
    public let ignoredKeys: [String]
    /// Built-in preset names (lowercased) the default file also defined under `presets`; each
    /// definition was dropped with a warning. A `preset` or --preset naming one runs `everything`,
    /// never the built-in, which can keep fewer rules on than the file meant (CHE-492). Always
    /// empty for a named file, which throws instead, and for a version 1 array.
    public let shadowedPresets: Set<String>

    public init(version: Int, customRules: [Rule], preset: String? = nil,
                disabled: Set<String> = [], userPresets: [String: Set<String>] = [:],
                ignoredKeys: [String] = [], shadowedPresets: Set<String> = []) {
        self.version = version; self.customRules = customRules; self.preset = preset
        self.disabled = disabled; self.userPresets = userPresets; self.ignoredKeys = ignoredKeys
        self.shadowedPresets = shadowedPresets
    }
}
