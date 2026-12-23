import Foundation

/// Second readings for SSN and PHONE: the same numbers written in ways the rules' own patterns
/// do not take. Both are late hits (``Rule/lateMatcher``): every rule reads the text it read
/// before, and these go in at the end, so they only turn more of the text into a token.
///
/// A bare run of nine or ten digits is an order number, a build or an epoch far more often than
/// an SSN or a phone number, so it counts only with a word that names it within 20 characters
/// before it on the line, as BANK_ACCT asks for an account word. The word may be part of a
/// field name (`ssn_number:`, `user_ssn:`, `employeeSSN`, `phone_number:`, `customerPhone`):
/// `_` and a capital after a small letter are edges of it, which `\b` does not see.
public enum NumberCues {
    /// The word that names an SSN: `ssn` or `ssns` not inside a longer word (`ISSN` and
    /// `lessn` are not it) or with a capitalised word after it (`ssnNumber`), `SSN` or `Ssn`
    /// after a small letter (`employeeSSN`, `userSsnNumber`), `social security` with a
    /// space, `_`, `-` or nothing between (`socialSecurityNumber`), `soc sec`, `SS#`.
    static let ssnCue = #"(?:(?<![A-Za-z])ssns?(?:(?![A-Za-z])|(?-i:(?=[A-Z][a-z])))|(?-i:(?<=[a-z])(?:SSN|Ssn)(?![a-z]))|social[ \t_\-]?security|(?<![A-Za-z])soc\.?[ \t]sec\b|\bss[ ]?#)"#

    /// What may stand between a cue word and its number: up to 20 characters of the same line
    /// that are not digits. Every line end counts, not only LF (a view can keep a CR).
    static let cueGap = #"[^\n\r\u000B\u000C\u0085\u2028\u2029\d]{0,20}"#

    /// What may stand between an SSN's groups after its word: nothing, one or two spaces
    /// (plain or non-breaking), or one dash that is not the ASCII hyphen (the hyphenated rule
    /// reads that one): a word processor turns the hyphens of `123-45-6789` into en dashes.
    static let ssnGap = #"(?:[ \u00A0]{1,2}|[\u2010-\u2015\u2212])?"#

    /// SSN in two more forms. With dots between its groups (`123.45.6789`), read like the
    /// hyphenated rule, with no word needed: a dotted run that goes on (a digit, or a dot and a
    /// digit, on either side) is a version or an address and is refused. With ``ssnGap`` between
    /// its groups, the same one both times (`123 45 6789`, `123456789`), only after
    /// ``ssnCue``: three figures in a row are a table far more often than an SSN. The first
    /// group is never 000, 666 or 9xx, the second never 00, the third never 0000, as in the
    /// hyphenated rule.
    static let ssn: NSRegularExpression = {
        let dotted = #"(?<![\d.\-])(?!000|666|9\d\d)\d{3}\.(?!00)\d{2}\.(?!0000)\d{4}(?![\d\-]|\.\d)"#
        let cue = "(?<=" + ssnCue + cueGap + ")"
        let cued = #"(?<!\d)(?=\d{3}"# + ssnGap + #"\d{2}"# + ssnGap + #"\d{4}(?!\d))"# + cue
            + #"(?!000|666|9\d\d)\d{3}("# + ssnGap + #")(?!00)\d{2}\1(?!0000)\d{4}(?![\w\-/])"#
        return try! NSRegularExpression(pattern: "(?:" + dotted + "|" + cued + ")", options: [.caseInsensitive])
    }()

    /// The word that names a phone number. `phone` anywhere in a word (`telephone`,
    /// `phone_number`, `customerPhone`); `tel`, `mobile`, `cell`, `fax`, `sms` and `whatsapp`
    /// not inside a longer word (`hotel`, `cancelled`) or with a capitalised word after them
    /// (`mobileNumber`), or capitalised after a small letter
    /// (`userMobile`). None of them when `id` follows (`Cell ID: 2938475610`, `phone_id`).
    /// `call` only with `at` or `on` after it (`call me at`, `call us on`): on its own it is
    /// as often a function call (`RPC call 2456789012 took 3ms`, `Call ID:`).
    static let phoneCue = #"(?:(?:phone|(?<![A-Za-z])(?:tel|mobile|cell|fax|sms|whatsapp)(?:(?![A-Za-z])|(?-i:(?=[A-Z][a-z])))|(?-i:(?<=[a-z])(?:Tel|Mobile|Cell|Fax)(?![a-z])))(?![ \t_\-]{0,3}ids?\b)|(?<![A-Za-z])call(?:[ \t]{1,3}[A-Za-z]{1,6})?[ \t]{1,3}(?:at|on)(?![A-Za-z]))"#

    /// A bare North American number, ten digits or eleven with a leading 1, after ``phoneCue``
    /// (`phone 4155552671`, `tel: 14155552671`, `call me at 4155552671`). The area code and the
    /// exchange never start with 0 or 1, which keeps a ten-digit epoch (`1700000000`) out.
    static let phone = try! NSRegularExpression(
        pattern: #"(?<![\d.\-])(?=1?\d{10}(?!\d))"#
            + "(?<=" + phoneCue + cueGap + ")"
            + #"1?[2-9]\d{2}[2-9]\d{6}(?![\w\-/]|\.\d)"#,
        options: [.caseInsensitive])

    public static func ssnRanges(in text: String) -> [NSRange] { matches(ssn, in: text) }
    public static func phoneRanges(in text: String) -> [NSRange] { matches(phone, in: text) }

    private static func matches(_ re: NSRegularExpression, in text: String) -> [NSRange] {
        re.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).map(\.range)
    }
}
