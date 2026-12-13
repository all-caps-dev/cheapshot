import Foundation

/// OAuth authorization codes in URLs (`?code=...`, `&code=...`, `#code=...`), masked as `SECRET`
/// while leaving the parameter name (`code=`) and the rest of the URL readable (CHE-809).
///
/// A plain `code=` assignment is too broad on its own (`code=404`, `code=ENOENT`, promo codes on
/// checkout pages). Inside a URL or request path, `code=<value>` is masked when the URL carries an
/// OAuth signal:
/// - a loopback host (`localhost`, `127.0.0.1`, `[::1]`), with or without a scheme (a browser
///   address bar hides `http://`);
/// - an OAuth-shaped path segment (`callback`, `oauth`, `oauth2`, `oidc`, `sso`, `auth`,
///   `authorize`, `login`, `signin`, `sign-in`, `sign_in`, `redirect`, `token`, `exchange`,
///   `consent`, `verify`, `cb`); or
/// - a sibling OAuth query/fragment parameter on the same URL (`state`, `scope`, `session_state`,
///   `iss`, `authuser`, `hd`, `prompt`, `client_id`, `redirect_uri`, `code_verifier`,
///   `code_challenge`, `grant_type`, `response_type`, `nonce`, `id_token`, `access_token`,
///   `expires_in`).
///
/// Values are vetted by ``Validators/secretValue(_:)``, so short codes (`404`, `ok`, `en-US`),
/// placeholders (`null`, `example`, `${CODE}`), and values another rule already replaced (`[JWT]`)
/// stay untouched.
///
/// Implemented as a linear scanner over whitespace-free tokens (like ``URLCreds``), so long URLs
/// and sibling parameters on either side of `code=` cost one O(n) pass with no backtracking.
public enum OAuthCode {
    /// Documentation pattern kept on the ``Rule``. Includes `\b` so ``Redactor``'s format-spaced
    /// view (CHE-625) also runs this rule when a format character sits beside `code=`.
    public static let referencePattern = #"(?<=[?&#])\bcode=([^\s"'`<>\)\]\},;&#]+)"#

    private static let oauthPathSegments: Set<String> = [
        "callback", "oauth", "oauth2", "oidc", "sso", "auth", "authorize",
        "login", "signin", "sign-in", "sign_in", "redirect", "token",
        "exchange", "consent", "verify", "cb",
    ]

    private static let oauthSiblingParams: Set<String> = [
        "state", "scope", "session_state", "iss", "authuser", "hd", "prompt",
        "client_id", "redirect_uri", "code_verifier", "code_challenge",
        "grant_type", "response_type", "nonce", "id_token", "access_token",
        "expires_in",
    ]

    /// UTF-16 ranges of OAuth `code=` values in URLs, left to right, non-overlapping.
    public static func ranges(in text: String) -> [NSRange] {
        let units = Array(text.utf16)
        guard units.count >= 12, containsCodeEquals(units) else { return [] }
        var out: [NSRange] = []
        var i = 0
        let n = units.count
        while i < n {
            while i < n, isTokenBreak(units, at: i) { i += 1 }
            let start = i
            while i < n, !isTokenBreak(units, at: i) { i += 1 }
            if i - start >= 12 {
                scanToken(units, lo: start, hi: i, into: &out)
            }
        }
        return out
    }

    private static func scanToken(_ u: [UInt16], lo: Int, hi: Int, into out: inout [NSRange]) {
        // Trim outer `[...]` only when the token itself opened with `[` (not IPv6 `[::1]`),
        // so a placeholder value like `?code=[GITHUB_PAT]` never loses its closing `]`.
        var a = lo, b = hi
        if a < b, isLeadingWrapper(u[a], next: a + 1 < b ? u[a + 1] : 0) {
            a += 1
            if b > a, u[b - 1] == 0x5D { b -= 1 }
        }
        guard b - a >= 12 else { return }

        // A URL/request-path token with query or fragment parameters has `?` or `#` after a
        // URL prefix (contains `://`, `/`, or starts with `localhost` / `127.0.0.1` / `[::1]`).
        guard let sep = (a..<b).first(where: { u[$0] == 0x3F || u[$0] == 0x23 }) else { return } // ? or #
        guard sep > a else { return }
        let prefix = String(decoding: u[a..<sep], as: UTF16.self)
        guard looksLikeURLOrPath(prefix) else { return }

        // Collect all query/fragment key=value pairs in this token (starting at `sep`).
        var codeValues: [NSRange] = []
        var hasSiblingCue = false
        var pos = sep
        while pos < b {
            // pos sits on `?`, `&`, `#`, or HTML-escaped `&amp;`.
            let keyStart = isAmpEntity(u, at: pos, limit: b) ? pos + 5 : pos + 1
            var eq = -1
            var nextSep = b
            var k = keyStart
            while k < b {
                let c = u[k]
                if c == 0x26 || c == 0x23 || c == 0x3F { // & # ?
                    nextSep = k
                    break
                }
                if eq == -1, c == 0x3D { // =
                    eq = k
                }
                k += 1
            }
            if eq > keyStart {
                let key = String(decoding: u[keyStart..<eq], as: UTF16.self).lowercased()
                let valStart = eq + 1
                if key == "code", valStart < nextSep {
                    let value = String(decoding: u[valStart..<nextSep], as: UTF16.self)
                    if Validators.secretValue(value) {
                        codeValues.append(NSRange(location: valStart, length: nextSep - valStart))
                    }
                } else if oauthSiblingParams.contains(key) {
                    hasSiblingCue = true
                }
            } else if eq == -1, nextSep > keyStart {
                // A fragment route with no `=` (`#/oauth/callback?code=...` in a single-page app)
                // carries the OAuth path after the `#`.
                let route = String(decoding: u[keyStart..<nextSep], as: UTF16.self).lowercased()
                if pathHasOAuthCue(route[...]) { hasSiblingCue = true }
            }
            pos = nextSep
        }
        guard !codeValues.isEmpty else { return }
        if hasSiblingCue || hasOAuthPrefixCue(prefix) {
            out.append(contentsOf: codeValues)
        }
    }

    /// True when `prefix` looks like a URL (with or without scheme) or an absolute request path.
    private static func looksLikeURLOrPath(_ prefix: String) -> Bool {
        if prefix.contains("://") { return true }
        if prefix.hasPrefix("/") { return true }
        let lower = prefix.lowercased()
        if lower.hasPrefix("localhost") || lower.hasPrefix("127.0.0.1") || lower.hasPrefix("[::1]") {
            return true
        }
        // Scheme-less host/path from a browser address bar: `app.example.com/oauth/callback`.
        if let slash = prefix.firstIndex(of: "/"), slash > prefix.startIndex {
            let hostPart = prefix[..<slash]
            if hostPart.contains(".") || hostPart.contains(":") { return true }
        }
        return false
    }

    /// True when the URL authority is loopback or any path segment is an OAuth cue word.
    private static func hasOAuthPrefixCue(_ prefix: String) -> Bool {
        let lower = prefix.lowercased()
        // Strip scheme if present.
        let rest: Substring
        if let r = lower.range(of: "://") {
            rest = lower[r.upperBound...]
        } else {
            rest = lower[...]
        }
        // Check authority (before first `/`) when not a bare `/path`.
        let pathPart: Substring
        if !rest.hasPrefix("/") {
            let authority: Substring
            if let slash = rest.firstIndex(of: "/") {
                authority = rest[..<slash]
                pathPart = rest[slash...]
            } else {
                authority = rest
                pathPart = ""
            }
            // Strip optional `user:pass@` and `:port`.
            let hostPort = authority.lastIndex(of: "@").map { authority[authority.index(after: $0)...] } ?? authority
            let host: Substring
            if hostPort.hasPrefix("[") {
                host = hostPort.firstIndex(of: "]").map { hostPort[...$0] } ?? hostPort
            } else {
                host = hostPort.firstIndex(of: ":").map { hostPort[..<$0] } ?? hostPort
            }
            if host == "localhost" || host == "127.0.0.1" || host == "[::1]" || host.hasSuffix(".localhost") {
                return true
            }
            // Custom scheme like `myapp://callback?code=...`: the authority itself is the route name.
            if lower.contains("://"), oauthPathSegments.contains(String(host)) || hasOAuthWord(host) {
                return true
            }
        } else {
            pathPart = rest
        }
        return pathHasOAuthCue(pathPart)
    }

    /// True when any `/`-separated segment of a lowercased path is an OAuth cue word or holds
    /// `oauth`, `callback` or `oidc` (also split on `.` for `callback.html` / `oauth.php`).
    private static func pathHasOAuthCue(_ path: Substring) -> Bool {
        for seg in path.split(separator: "/") {
            let stem = seg.split(separator: ".").first ?? seg
            if oauthPathSegments.contains(String(stem)) || hasOAuthWord(stem) { return true }
        }
        return false
    }

    private static func hasOAuthWord(_ s: Substring) -> Bool {
        s.contains("oauth") || s.contains("callback") || s.contains("oidc")
    }

    /// Fast-path scan: case-insensitive `code=` preceded by `?`, `&`, `#`, or `&amp;`.
    private static func containsCodeEquals(_ u: [UInt16]) -> Bool {
        let n = u.count
        var i = 0
        while i + 5 < n {
            let c = u[i]
            let isSep = c == 0x3F || c == 0x26 || c == 0x23
                || (c == 0x3B && isSemicolonOfAmpEntity(u, at: i))
            if isSep,
               (u[i + 1] | 0x20) == 0x63,                         // c
               (u[i + 2] | 0x20) == 0x6F,                         // o
               (u[i + 3] | 0x20) == 0x64,                         // d
               (u[i + 4] | 0x20) == 0x65,                         // e
               u[i + 5] == 0x3D {                                 // =
                return true
            }
            i += 1
        }
        return false
    }

    private static func isAmpEntity(_ u: [UInt16], at i: Int, limit: Int) -> Bool {
        i + 4 < limit
            && u[i] == 0x26
            && (u[i + 1] | 0x20) == 0x61
            && (u[i + 2] | 0x20) == 0x6D
            && (u[i + 3] | 0x20) == 0x70
            && u[i + 4] == 0x3B
    }

    private static func isSemicolonOfAmpEntity(_ u: [UInt16], at i: Int) -> Bool {
        i >= 4 && isAmpEntity(u, at: i - 4, limit: u.count)
    }

    private static func isTokenBreak(_ u: [UInt16], at i: Int) -> Bool {
        let c = u[i]
        if c == 0x3B { return !isSemicolonOfAmpEntity(u, at: i) }
        switch c {
        case 0x09...0x0D, 0x20,                                   // whitespace
             0x22, 0x27, 0x60,                                    // " ' `
             0x3C, 0x3E,                                          // < >
             0x28, 0x29,                                          // ( )
             0x7B, 0x7D,                                          // { }
             0x2C:                                                // ,
            return true
        default:
            if c < 0x80 { return false }
            guard let s = Unicode.Scalar(c) else { return false }
            return s.properties.isWhitespace
        }
    }

    private static func isLeadingWrapper(_ c: UInt16, next: UInt16) -> Bool {
        c == 0x5B && next != 0x3A                                 // keep `[` of `[::1]`
    }
}
