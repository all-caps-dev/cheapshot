import Foundation

/// Folds confusable Cyrillic homoglyphs to their Latin twins inside otherwise-ASCII alphanumeric
/// tokens (CHE-809).
///
/// Apple Vision occasionally emits a Cyrillic look-alike inside an ASCII word or hex identifier
/// (for example Cyrillic `е` U+0435 in `440е`, Cyrillic `Т` U+0422 in `Т3`, or Cyrillic `С`
/// U+0421 in a token body). Only alphanumeric runs that already contain at least one ASCII letter
/// or digit and whose non-ASCII scalars are all exact Cyrillic homoglyphs are folded:
/// - pure ASCII strings return verbatim on a single UTF-8 fast path with no allocation;
/// - genuine Cyrillic text (`Привет`, `ОБОЛО`, `Саратов-2026`) is left untouched because its
///   alphanumeric runs contain no ASCII alphanumerics or contain non-homoglyph Cyrillic letters;
/// - accented Latin words (`café`, `über123`) are left untouched because non-Cyrillic letters are
///   not in the homoglyph table;
/// - every replacement is 1-to-1 scalar-to-scalar, so string length and layout cell widths stay
///   unchanged.
public enum OCRConfusables {
    /// Exact visual Cyrillic-to-ASCII letter homoglyphs (standard sans-serif and monospace twins).
    private static let cyrillicToASCII: [UInt32: Unicode.Scalar] = [
        // Uppercase Cyrillic -> Latin
        0x0405: "S", // Ѕ
        0x0406: "I", // І
        0x0408: "J", // Ј
        0x0410: "A", // А
        0x0412: "B", // В
        0x0415: "E", // Е
        0x041A: "K", // К
        0x041C: "M", // М
        0x041D: "H", // Н
        0x041E: "O", // О
        0x0420: "P", // Р
        0x0421: "C", // С
        0x0422: "T", // Т
        0x0425: "X", // Х
        // Lowercase Cyrillic -> Latin
        0x0430: "a", // а
        0x0435: "e", // е
        0x043E: "o", // о
        0x0440: "p", // р
        0x0441: "c", // с
        0x0443: "y", // у
        0x0445: "x", // х
        0x0455: "s", // ѕ
        0x0456: "i", // і
        0x0458: "j", // ј
    ]

    /// Returns `text` with confusable Cyrillic homoglyphs folded to ASCII inside mixed
    /// ASCII+Cyrillic alphanumeric runs.
    public static func foldMixedASCII(_ text: String) -> String {
        if text.utf8.allSatisfy({ $0 < 0x80 }) { return text }
        let scalars = Array(text.unicodeScalars)
        var out: [Unicode.Scalar] = []
        out.reserveCapacity(scalars.count)
        var changed = false
        var i = 0
        let n = scalars.count
        while i < n {
            let s = scalars[i]
            if !isAlnum(s) {
                out.append(s)
                i += 1
                continue
            }
            let start = i
            var hasASCIIAlnum = false
            var hasCyrillicConfusable = false
            var hasOtherNonASCII = false
            while i < n, isAlnum(scalars[i]) {
                let c = scalars[i]
                if c.isASCII {
                    hasASCIIAlnum = true
                } else if cyrillicToASCII[c.value] != nil {
                    hasCyrillicConfusable = true
                } else {
                    hasOtherNonASCII = true
                }
                i += 1
            }
            if hasASCIIAlnum && hasCyrillicConfusable && !hasOtherNonASCII {
                changed = true
                for k in start..<i {
                    let c = scalars[k]
                    out.append(cyrillicToASCII[c.value] ?? c)
                }
            } else {
                out.append(contentsOf: scalars[start..<i])
            }
        }
        return changed ? String(String.UnicodeScalarView(out)) : text
    }

    private static func isAlnum(_ s: Unicode.Scalar) -> Bool {
        if s.isASCII {
            let v = s.value
            return (v >= 0x30 && v <= 0x39) || (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A)
        }
        return s.properties.isAlphabetic || s.properties.numericType != nil || s.properties.isGraphemeExtend
    }
}
