import Foundation

/// A second reading of an `Authorization` header whose scheme takes a list of parameters:
/// AWS Signature Version 4 (`AWS4-HMAC-SHA256 Credential=..., SignedHeaders=..., Signature=...`),
/// Digest (`Digest username="..", nonce="..", response=".."`), HTTP Signatures and the like.
///
/// The SECRET rule's own pass takes the one word after the scheme, so the first parameter went
/// and the rest of the list, the signature or the Digest response included, stayed. Here the
/// whole list goes: from the first `name=` after the scheme to the end of the header value.
/// The value ends at the quote that closes it when the header sits in quotes
/// (`-H 'Authorization: Digest ...'`, `"Authorization": "Digest ..."`), else at the end of the
/// line, and never runs past the next `Authorization` on the line.
///
/// The ranges are the rule's late hits (``Rule/lateMatcher``): every rule reads the text it
/// read before, and these go in at the end, so they only turn more of the text into a token.
/// Bearer and Basic keep their own rules. A header with no `name=` after the scheme is left to
/// the rule's own pass, so `Authorization: required for all endpoints` stays.
///
/// After `=` in place of `:` the scheme must be one that takes parameters (``schemes``): a log
/// line such as `authorization=granted user=alice method=sso` is a row of fields, not a header,
/// and the rule's own pass reads it as before. After `:` a scheme not in that list must be
/// followed by a list, a first parameter with a comma after it (``listed``), so
/// `Authorization: granted user=alice method=sso` stays too. A parameter's `=` may have spaces
/// before it (`username = "alice"`). The name may follow `_` (`HTTP_AUTHORIZATION:`, as CGI
/// and WSGI write it).
public enum AuthHeader {
    /// Schemes whose value is a list of `name=value` parameters.
    static let schemes = #"(?:Digest|AWS4-[\w\-]{1,20}|AWS|Signature|OAuth|Hawk|MAC|Token|GoogleLogin|VAPID|SCRAM-[\w\-]{1,20}|DPoP)"#

    /// The header up to its first parameter. Group 1: a quote that closes the name. Group 2
    /// (after `:`) or group 3 (after `=`): a quote that opens the value.
    static let head = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9])Authorization(["']?)[ \t]*"#
            + #"(?::[ \t]*(["']?)(?!(?:Bearer|Basic)\b)(?:"# + schemes + #"|[A-Za-z][\w\-]{0,20}(?=[ \t]+"# + listed + "))"
            + #"|=[ \t]*(["']?)"# + schemes + ")"
            + #"[ \t]+(?=[A-Za-z][\w\-]{0,30}[ \t]{0,2}=)"#,
        options: [.caseInsensitive])

    /// A first parameter with a comma after it (`keyId="k1", ...`), bounded so a long line is
    /// read once: what tells a header of a scheme not in ``schemes`` from a row of log fields.
    static let listed = #"[A-Za-z][\w\-]{0,30}[ \t]{0,2}=[ \t]{0,2}(?:"[^"\n]{0,300}"|[^\s,"]{1,300})[ \t]{0,2},"#

    /// Swift: the UTF-16 range of each parameter list, left to right, not overlapping.
    public static func ranges(in text: String) -> [NSRange] {
        let ns = text as NSString
        let matches = head.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return [] }
        let u = Array(text.utf16)
        var out: [NSRange] = []
        for (k, m) in matches.enumerated() {
            let start = NSMaxRange(m.range)
            // Never past the next header on the line, so many headers on one line stay linear.
            let limit = k + 1 < matches.count ? matches[k + 1].range.location : u.count
            // The quote the value ends at: its own opener, or the one the whole header sits in.
            var closer: UInt16?
            if let opener = [m.range(at: 2), m.range(at: 3)].first(where: { $0.location != NSNotFound && $0.length == 1 }) {
                closer = u[opener.location]
            } else if m.range(at: 1).length == 0 {
                // Back over a prefix of the name (`Proxy-`, `HTTP_`), a bounded stretch, to the
                // quote the header sits in.
                var p = m.range.location
                while p > 0, m.range.location - p < 40, isNameUnit(u[p - 1]) { p -= 1 }
                if p > 0, u[p - 1] == 0x22 || u[p - 1] == 0x27 { closer = u[p - 1] }
            }
            var end = start
            while end < limit, !PassPhrase.isLineEnd(u[end]) {
                if let closer, u[end] == closer, u[end - 1] != 0x5C { break }
                end += 1
            }
            while end > start, u[end - 1] == 0x20 || u[end - 1] == 0x09 { end -= 1 }
            if end > start { out.append(NSRange(location: start, length: end - start)) }
        }
        return out
    }

    /// A unit of a header name: an ASCII letter or digit, `-` or `_`.
    private static func isNameUnit(_ c: UInt16) -> Bool {
        (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x2D || c == 0x5F
    }
}
