import Foundation

/// Strips inline `data:image/...;base64,...` URIs before redaction and output truncation (CHE-809).
///
/// Markdown or HTML converters such as Docling in embedded image mode can emit multi-megabyte
/// inline `![Image](data:image/png;base64,...)` blobs. Without stripping them first, a hook's
/// character cap keeps only base64 (zero real text reaches the model) and the redactor spends
/// time scanning megabytes of base64 and firing false-positive `[TOKEN]` hits inside it.
///
/// Each `data:image/<subtype>[;<params>];base64,<payload>` URI (with at least 4 payload bytes, so
/// documentation placeholders like `data:image/png;base64,...` stay readable) is replaced with
/// `[IMAGE]`. The scanner runs in a single O(n) pass over UTF-8 bytes and returns the original
/// string without allocating when no `data:image/` prefix is present.
public enum DataURIStrip {
    /// Replacement token for a stripped base64 image data URI. Holds no `data:image` substring
    /// and is ignored by `Validators.secretValue` (`referenceShapes`).
    public static let placeholder = "[IMAGE]"

    private static let prefixBytes: [UInt8] = Array("data:image/".utf8)
    private static let base64Marker: [UInt8] = Array(";base64,".utf8)
    private static let placeholderBytes: [UInt8] = Array(placeholder.utf8)
    private static let maxSubtypeLength = 64
    private static let maxParamsLength = 128
    private static let minPayloadLength = 4

    /// Replaces every `data:image/...;base64,<payload>` URI in `text` with ``placeholder``.
    public static func stripBase64Images(_ text: String) -> String {
        let bytes = Array(text.utf8)
        guard bytes.count >= prefixBytes.count + 1 + base64Marker.count + minPayloadLength,
              let firstHit = findPrefix(bytes, from: 0) else {
            return text
        }
        var out: [UInt8] = []
        out.reserveCapacity(min(bytes.count, 65_536))
        var copied = 0
        var i = firstHit
        var changed = false
        while i < bytes.count {
            guard let hit = findPrefix(bytes, from: i) else { break }
            if let end = matchEnd(bytes, from: hit) {
                out.append(contentsOf: bytes[copied..<hit])
                out.append(contentsOf: placeholderBytes)
                copied = end
                i = end
                changed = true
            } else {
                i = hit + prefixBytes.count
            }
        }
        guard changed else { return text }
        out.append(contentsOf: bytes[copied..<bytes.count])
        // Every matched span starts and ends at ASCII byte boundaries, so UTF-8 validity holds.
        return String(decoding: out, as: UTF8.self)
    }

    /// Index of the next case-insensitive `data:image/` at or after `from`, or nil.
    private static func findPrefix(_ b: [UInt8], from start: Int) -> Int? {
        let plen = prefixBytes.count
        let limit = b.count - plen
        guard start <= limit else { return nil }
        var i = start
        while i <= limit {
            if (b[i] | 0x20) == 0x64 { // d
                var ok = true
                var j = 1
                while j < plen {
                    let c = b[i + j]
                    let want = prefixBytes[j]
                    if want >= 0x61 && want <= 0x7A {
                        if (c | 0x20) != want { ok = false; break }
                    } else if c != want {
                        ok = false; break
                    }
                    j += 1
                }
                if ok { return i }
            }
            i += 1
        }
        return nil
    }

    /// End offset of a `data:image/<subtype>[;<params>];base64,<payload>` URI starting at `start`,
    /// or nil when it is not a base64 image data URI with at least `minPayloadLength` payload bytes.
    private static func matchEnd(_ b: [UInt8], from start: Int) -> Int? {
        let n = b.count
        var k = start + prefixBytes.count
        // 1. Subtype: 1..64 of [A-Za-z0-9+._-], followed by `;`.
        let subStart = k
        while k < n, k - subStart < maxSubtypeLength, isSubtypeByte(b[k]) { k += 1 }
        guard k > subStart, k < n, b[k] == 0x3B else { return nil }

        // 2. Optional RFC 2397 parameters before `;base64,`, then `;base64,` (case-insensitive).
        let paramLimit = min(n, k + maxParamsLength + base64Marker.count)
        var payloadStart: Int? = nil
        while k < paramLimit {
            if matchesBase64Marker(b, at: k) {
                payloadStart = k + base64Marker.count
                break
            }
            if isParamStopByte(b[k]) { return nil }
            k += 1
        }
        guard let pStart = payloadStart else { return nil }

        // 3. Base64 payload on the same line: `[A-Za-z0-9+/=_-]` and `%XX` URL-encoded escapes.
        var p = pStart
        while p < n {
            let c = b[p]
            if isBase64Byte(c) {
                p += 1
            } else if c == 0x25, p + 2 < n, isHexByte(b[p + 1]), isHexByte(b[p + 2]) {
                p += 3
            } else {
                break
            }
        }
        guard p - pStart >= minPayloadLength else { return nil }
        return p
    }

    private static func matchesBase64Marker(_ b: [UInt8], at pos: Int) -> Bool {
        let mlen = base64Marker.count
        guard pos + mlen <= b.count else { return false }
        for j in 0..<mlen {
            let want = base64Marker[j]
            let c = b[pos + j]
            if want >= 0x61 && want <= 0x7A {
                if (c | 0x20) != want { return false }
            } else if c != want {
                return false
            }
        }
        return true
    }

    private static func isSubtypeByte(_ c: UInt8) -> Bool {
        (c >= 0x61 && c <= 0x7A) || (c >= 0x41 && c <= 0x5A) || (c >= 0x30 && c <= 0x39)
            || c == 0x2B || c == 0x2D || c == 0x2E || c == 0x5F   // + - . _
    }

    private static func isParamStopByte(_ c: UInt8) -> Bool {
        c <= 0x20 || c == 0x22 || c == 0x27 || c == 0x28 || c == 0x29 || c == 0x3C || c == 0x3E
            || c == 0x2C                                           // whitespace " ' ( ) < > ,
    }

    private static func isBase64Byte(_ c: UInt8) -> Bool {
        (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || (c >= 0x30 && c <= 0x39)
            || c == 0x2B || c == 0x2F || c == 0x3D || c == 0x5F || c == 0x2D // + / = _ -
    }

    private static func isHexByte(_ c: UInt8) -> Bool {
        (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x46) || (c >= 0x61 && c <= 0x66)
    }
}
