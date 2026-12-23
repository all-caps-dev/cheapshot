import Foundation

/// A second reading of the value after a password key, for the SECRET assignment rule.
///
/// The rule's own pass takes one bare word, or a quoted value up to the next quote, and judges
/// it with ``Validators/secretValue(_:)``. Three shapes of a real password got past that:
/// 1. An unquoted value with spaces (`password: correct horse battery staple`): the pass read
///    the first word only, so the rest stayed, or all of it when that word alone was refused.
/// 2. A quoted value of plain words (`password: "correct horse battery staple"`), which the
///    validator keeps as prose so that `password: "is required"` stays readable.
/// 3. A quoted value with an escaped quote in it (`"abc\"def"`): the pass stopped at the
///    escaped quote and left the tail.
///
/// The ranges here are the rule's late hits (``Rule/lateMatcher``): the rule's own pass and
/// every rule after it read exactly the text they read before, and these go in at the end, so
/// they only turn more of the text into a token.
///
/// What is left alone, so that ordinary text stays readable. A real passphrase that reads like
/// one of these is not caught either: a known limit, stated in the redaction docs.
/// - A value that holds an everyday word (``proseWords``): `password: is required`,
///   `password: "must not be empty"`, `Password: Forgot your password`.
/// - Two plain words with no digit or symbol (`Password: Change Password`), and two plain words
///   in quotes under 16 characters.
/// - Anything after a bare `pass` key (`tests pass: 142/150 total`), a key glued to another
///   word (`compass:`), and an unquoted value after `=` (`PGPASSWORD=x psql -h db` keeps its
///   command).
/// - Text after a comment, a separator or the next key on the line (` #`, ` --`, `;`, `&`,
///   `,`, `|`, a bracket, a quote, a tab, three spaces, `user:`), and after the end of a
///   sentence (`password: hunter22. Next`). A word between the value and one of these goes
///   with the value: `password: hunter22 export API_KEY=x` loses its `export`.
/// - An unquoted value that reads as code: it runs into a call (`password: await
///   bcrypt.hash(password, 10)`), holds an operator on its own (`isProd ? a : b`,
///   `opts.password ?? env.PGPASSWORD`), or opens with a YAML tag (`!Ref DBPassword`).
/// - An unquoted value that opens as a path and goes on as one (`pwd: ~/Shared Team Drive/x`),
///   and after `pwd` any value that opens as a path.
/// - An unquoted value in a join of an image's boxes (``AddedReadings/joined``): the join puts
///   one space between two boxes, so the words of the next column would read as the value.
///
/// What is newly hidden and is not a password: three or more plain words after a password key
/// with none of ``proseWords`` among them (`password: refactor hashing service`, a label in a
/// language the list does not know).
///
/// Linear: an unquoted value is at most ``maxWords`` words of at most ``maxWordLength`` units
/// each, so a key reads a bounded stretch however long its line is (`password:` repeated
/// 10,000 times on one line used to read to the end of the line from every key). A quoted
/// value is read up to the next quote of its kind, and at most one quoted value per kind and
/// line can run to the end of the line without closing.
public enum PassPhrase {
    /// A password key, its separator and the gaps around it, as ``Rule`` builds them for the
    /// SECRET assignment (`DB_PASSWORD=`, `"password": `, `passcode:`). Group 1 is the key word,
    /// group 2 the separator. A bare `pass` is matched here and dropped in ``ranges(in:)``.
    static let key: NSRegularExpression = {
        let pattern = "(" + Rule.passwordKeys + ")" + #"(?:[_\-.][\w\-.]{0,20}+)?"# + Rule.excludedKeySuffix
            + #"["']?[ \t]{0,40}(=>?|:=?)[ \t]{0,40}"#
        return try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    /// Everyday words that mark a value as a sentence or a label, not a password: grammar
    /// words, and the words a form or an error message puts after `Password:`. Lowercase.
    static let proseWords: Set<String> = [
        // grammar
        "a", "an", "the", "is", "are", "was", "were", "be", "been", "being", "am", "do", "does", "did",
        "has", "have", "had", "must", "should", "shall", "can", "cannot", "could", "will", "would", "may",
        "might", "not", "no", "to", "of", "for", "in", "on", "at", "by", "with", "from", "and", "or", "but",
        "if", "then", "than", "as", "it", "its", "this", "that", "these", "those", "your", "you", "my", "our",
        "their", "his", "her", "me", "we", "they", "i", "so", "too", "very", "more", "less", "any", "all",
        "each", "every", "some", "when", "where", "which", "who", "what", "how", "why", "please", "here",
        "there", "also", "only", "just", "never", "always", "again", "after", "before", "until", "while",
        "because", "per", "via", "into", "about", "between", "without", "within", "used", "using", "use",
        // forms, prompts and error messages
        "required", "optional", "invalid", "incorrect", "wrong", "empty", "blank", "missing", "expired",
        "changed", "updated", "reset", "forgot", "forgotten", "show", "hide", "hidden", "enter", "confirm",
        "confirmation", "new", "old", "current", "weak", "strong", "short", "long", "minimum", "maximum",
        "least", "most", "characters", "character", "chars", "letters", "digits", "numbers", "length",
        "match", "matches", "mismatch", "error", "failed", "failure", "success", "ok", "none", "null",
        "nil", "true", "false", "yes", "unknown", "unset", "set", "default", "disabled", "enabled",
        "prompt", "redacted", "removed", "omitted", "masked", "example", "sample", "placeholder",
        "password", "passwords", "passwd", "passphrase", "passcode", "username", "user", "login",
        "protected", "encrypted", "hashed", "stored", "saved", "generated", "same", "different",
        "todo", "tbd", "field", "value", "string", "authentication", "file", "option", "options",
        "denied", "accepted", "rejected", "granted", "refused", "active", "inactive", "locked",
        "unlocked", "valid", "bad", "good", "attempts", "attempt", "tries", "retry", "account",
        // buttons and links beside a password field
        "sign", "log", "up", "out", "off", "now", "next", "back", "continue", "submit", "cancel",
        "save", "done", "close", "open", "click", "tap", "press", "type", "choose", "select",
        "create", "change", "update", "edit", "view", "copy", "paste", "generate", "manage",
        "manager", "settings", "help", "learn", "see", "need", "want", "try", "check", "verify",
        "keep", "make", "sure", "remember", "strength", "policy", "hint", "reminder", "note",
        // a password policy or a status line (`Password: contains uppercase letter`,
        // `Password: Last modified yesterday`)
        "contain", "contains", "containing", "include", "includes", "including", "require",
        "requires", "needs", "allow", "allows", "allowed", "uppercase", "lowercase", "upper",
        "lower", "case", "letter", "digit", "number", "symbol", "symbols", "special", "one", "two",
        "first", "last", "modified", "created", "rotated", "expires", "expire", "expiry",
        "expiration", "yesterday", "today", "tomorrow", "ago", "since", "day", "days", "week",
        "weeks", "month", "months", "year", "years", "hour", "hours", "minute", "minutes",
        // code after a `password:` key in an object, a struct or a signature
        "await", "async", "return", "function", "typeof", "lambda", "yield", "throw", "import",
        "const", "let", "var", "def", "class", "struct", "enum", "static", "public", "private",
        "void", "int", "str", "bool", "boolean", "float", "double", "char", "byte", "bytes",
        "object", "array", "list", "dict", "map", "undefined", "self", "nullable", "readonly",
        // a commit subject or a changelog line with the scope `password:`
        "add", "adds", "added", "fix", "fixes", "fixed", "remove", "removes", "refactor",
        "refactors", "bump", "revert", "rename", "improve", "support", "handle", "implement",
        "drop", "move", "cleanup", "clean", "test", "tests", "docs", "chore", "feat", "wip", "merge",
        // /etc/nsswitch.conf (`passwd:     files sss systemd`)
        "files", "sss", "compat", "systemd", "ldap", "nis", "winbind",
        // the word for a password in a translation file (`"password": "Mot de passe oublié"`)
        "passe", "mot", "contraseña", "contrasena", "clave", "passwort", "kennwort", "senha",
        "wachtwoord", "hasło", "haslo", "lösenord", "losenord", "salasana", "heslo", "şifre",
        "sifre", "пароль", "parole", "parola", "adgangskode", "passord", "jelszó", "jelszo",
    ]

    /// Swift: the UTF-16 ranges of the values this reading adds, left to right, not overlapping.
    public static func ranges(in text: String) -> [NSRange] {
        let ns = text as NSString
        let matches = key.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return [] }
        let u = Array(text.utf16)
        var out: [NSRange] = []
        var floor = 0   // the end of the last range: a key inside a value already taken is skipped
        for m in matches where m.range.location >= floor {
            let word = m.range(at: 1), sep = m.range(at: 2)
            // A bare `pass` (four letters) is too often a word: `tests pass: 142/150 total`.
            guard word.length != 4, standsAlone(u, word.location) else { continue }
            let v = NSMaxRange(m.range)
            guard v < u.count else { continue }
            let found: NSRange?
            if u[v] == 0x22 || u[v] == 0x27 {
                found = quoted(u, at: v)
            } else if sep.length == 1, u[sep.location] == 0x3A, !AddedReadings.joined {     // a lone ":"
                // Not in a join of an image's boxes: one space stands between two boxes there,
                // so the column gap that ends a value is gone.
                found = unquoted(u, from: v, afterPwd: word.length == 3)
            } else {
                found = nil
            }
            if let found {
                out.append(found)
                floor = NSMaxRange(found)
            }
        }
        return out
    }

    /// True when the key at `i` does not continue another word: nothing or a non-letter before
    /// it, or a lowercase letter before a capital (`userPassword`). `compass:` and `bypass:` are
    /// words, and so is an all-caps run such as `DBPASSWORD`, which the rule's own pass still reads.
    private static func standsAlone(_ u: [UInt16], _ i: Int) -> Bool {
        guard i > 0 else { return true }
        let before = u[i - 1], first = u[i]
        if !isASCIILetter(before) { return before < 0x80 || !isLetter(before) }
        return isLower(before) && isUpper(first)
    }

    // MARK: quoted

    /// A value that opens with the quote at `q`: its content, when the quote closes on the line
    /// and the content is a passphrase the rule's own pass does not take. A backslash escapes
    /// the character after it, so `\"` does not close.
    private static func quoted(_ u: [UInt16], at q: Int) -> NSRange? {
        let quote = u[q]
        var i = q + 1, escapedQuote = false
        while i < u.count, !isLineEnd(u[i]), u[i] != quote {
            if u[i] == 0x5C, i + 1 < u.count, !isLineEnd(u[i + 1]) {
                if u[i + 1] == quote { escapedQuote = true }
                i += 2
            } else {
                i += 1
            }
        }
        guard i < u.count, u[i] == quote, i > q + 1 else { return nil }
        let content = String(decoding: u[(q + 1)..<i], as: UTF16.self)
        let words = content.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        if words.contains(where: isProse) { return nil }
        if escapedQuote {
            // The pass stopped at the escaped quote. The whole content is judged as that pass
            // judges a value; one of plain words is judged below.
            guard Validators.secretValue(content) || isPlainPhrase(words, in: content, quoted: true) else { return nil }
        } else {
            guard isPlainPhrase(words, in: content, quoted: true) else { return nil }
        }
        return NSRange(location: q + 1, length: i - q - 1)
    }

    /// Words of letters only, the shape ``Validators/secretValue(_:)`` keeps as prose: a
    /// passphrase from three words, or in quotes from 16 characters.
    private static func isPlainPhrase(_ words: [String], in content: String, quoted: Bool) -> Bool {
        guard words.count >= 2, words.allSatisfy({ $0.allSatisfy(\.isLetter) }) else { return false }
        return words.count >= 3 || (quoted && content.count >= 16)
    }

    // MARK: unquoted

    /// The most words a passphrase has; a longer run is a sentence.
    static let maxWords = 10

    /// The most UTF-16 units one word of an unquoted value has. A longer run is not a word of a
    /// passphrase, and reading no further keeps a line of `password:password:...` linear.
    static let maxWordLength = 256

    /// An unquoted value from `v`: the words up to the first stop, when there are two or more,
    /// none is an everyday word, and either one of them is a secret as the rule's own pass
    /// judges one, or there are three.
    private static func unquoted(_ u: [UInt16], from v: Int, afterPwd: Bool) -> NSRange? {
        // A backtick, a `$` reference, or a YAML tag (`!Ref DBPassword`, `!secret name`).
        if u[v] == 0x60 || u[v] == 0x24 || u[v] == 0x21 { return nil }
        var words: [String] = []
        var ends: [Int] = []   // where each word ends
        var i = v
        scan: while i < u.count, !isLineEnd(u[i]) {
            // One word: up to a space or a hard stop.
            var j = i
            while j < u.count, !isLineEnd(u[j]), u[j] != 0x20, !isHardStop(u[j]) {
                j += 1
                if j - i > maxWordLength { return nil }
            }
            let word = String(decoding: u[i..<j], as: UTF16.self)
            if word.isEmpty { break }
            if !words.isEmpty {
                // A comment, a flag, a dash on its own, the next key, a reference.
                if word.hasPrefix("#") || word.hasPrefix("//") || word.hasPrefix("--") || word == "-"
                    || word.hasPrefix("$") || word.hasSuffix(":") || word.contains("=") { break }
            } else if word.hasSuffix(":") {
                // The value is a key of its own (`password: admin_pass: authentication failed`).
                return nil
            }
            if word.contains("://") || looksLikePath(word) { return nil }
            words.append(word)
            ends.append(j)
            if words.count > maxWords { return nil }
            // A hard stop right after the word ends the value.
            guard j < u.count, u[j] == 0x20 else { break }
            // One or two spaces go on to the next word; three are a column gap.
            var k = j
            while k < u.count, u[k] == 0x20 { k += 1 }
            if k - j > 2 { break }
            // The end of a sentence: `.`, `!` or `?`, then a capital.
            if let last = word.unicodeScalars.last, ".!?".unicodeScalars.contains(last),
               k < u.count, isUpper(u[k]) { break scan }
            i = k
        }
        // A last word with no letter or digit is punctuation after the value (a `\` that
        // continues the line): it stays.
        while let last = words.last, !last.contains(where: { $0.isLetter || $0.isNumber }) {
            words.removeLast(); ends.removeLast()
        }
        guard words.count >= 2, let end = ends.last, !words.contains(where: isProse) else { return nil }
        // A folder with spaces in its name (`pwd: ~/Shared Team Drive/x`): the value opens as a
        // path and a later word goes on as one. After `pwd`, which also labels a working
        // directory, the opening is enough.
        if let first = words.first, opensPath(first),
           afterPwd || words.dropFirst().contains(where: { $0.contains("/") }) { return nil }
        // Code, not a value: the words run into a call (`bcrypt.hash(`), or one of them is an
        // operator on its own (`?`, `??`, `+`, `->`).
        if end < u.count, u[end] == 0x28 { return nil }
        if words.contains(where: { !$0.contains(where: { $0.isLetter || $0.isNumber }) }) { return nil }
        let plain = words.allSatisfy { $0.allSatisfy(\.isLetter) }
        guard plain ? words.count >= 3 : (words.count >= 3 || words.contains(where: Validators.secretValue)) else {
            return nil
        }
        return NSRange(location: v, length: end - v)
    }

    /// True for a word in ``proseWords``, read without the punctuation around it.
    static func isProse(_ word: String) -> Bool {
        let bare = word.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".,:;!?\"'()*"))
        return proseWords.contains(bare)
    }

    /// A path: it opens with `/`, `~/`, `./` or `../` and holds a second `/`.
    private static func looksLikePath(_ word: String) -> Bool {
        opensPath(word) && word.dropFirst(2).contains("/")
    }

    private static func opensPath(_ word: String) -> Bool {
        word.hasPrefix("/") || word.hasPrefix("~/") || word.hasPrefix("./") || word.hasPrefix("../")
    }

    /// Characters that end an unquoted value wherever they are: separators of a list, a query
    /// or a command, brackets, quotes and a tab.
    private static func isHardStop(_ c: UInt16) -> Bool {
        switch c {
        case 0x09, 0x3B, 0x26, 0x2C, 0x7C,                 // tab ; & , |
             0x28, 0x29, 0x5B, 0x5D, 0x7B, 0x7D, 0x3C, 0x3E, // ( ) [ ] { } < >
             0x22, 0x27, 0x60:                               // " ' `
            return true
        default:
            return false
        }
    }

    static func isLineEnd(_ c: UInt16) -> Bool {
        c == 0x0A || c == 0x0D || c == 0x85 || c == 0x2028 || c == 0x2029 || c == 0x0B || c == 0x0C
    }
    private static func isASCIILetter(_ c: UInt16) -> Bool { isLower(c) || isUpper(c) }
    private static func isLower(_ c: UInt16) -> Bool { c >= 0x61 && c <= 0x7A }
    private static func isUpper(_ c: UInt16) -> Bool { c >= 0x41 && c <= 0x5A }
    private static func isLetter(_ c: UInt16) -> Bool {
        guard let s = Unicode.Scalar(c) else { return true }   // half of a pair: not a word edge
        return s.properties.isAlphabetic
    }
}
