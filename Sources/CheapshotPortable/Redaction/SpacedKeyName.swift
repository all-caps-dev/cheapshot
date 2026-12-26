import Foundation

/// A key name written as people write it, with a space: `API key: <v>`, `Secret access key = <v>`.
/// ``Rule/secretKeywords`` knows it only joined (`api_key`, `api-key`, `apikey`), so such a value was
/// hidden only when another rule knew it or TOKEN found it random enough. These are late hits of the SECRET assignment rule
/// (``Rule/lateMatcher``): they only add. The name is weaker evidence than `api_key`, so the value must
/// pass the prose form's bar (``Validators/proseSecretValue(_:)``): 8 or more characters, a letter and a digit.
enum SpacedKeyName {
    static let pattern = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z])(?:api|access|secret|private|account|client|master|signing|encryption|auth|app) key"#
            + #"[ \t]{0,40}(?:=>?|:=?)[ \t]{0,40}["'`]?([^\s"'`,;]{8}[^\s"'`,;]*)"#,
        options: [.caseInsensitive])
    /// The next assignment (`&token=`): the value ends before it, so the name stays for the box beside it. A plain
    /// `&` is part of the value.
    static let next = try! NSRegularExpression(pattern: #"&[A-Za-z][A-Za-z0-9_.\-]*="#)

    static func ranges(in text: String) -> [NSRange] {
        let ns = text as NSString
        return pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            let value = m.range(at: 1), end = next.rangeOfFirstMatch(in: text, range: value).location
            return end == NSNotFound ? value : NSRange(location: value.location, length: end - value.location)
        }
            .filter { Validators.proseSecretValue(ns.substring(with: $0)) }
    }
}
