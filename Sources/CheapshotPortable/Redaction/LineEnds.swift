/// Turns Windows (CRLF) and classic Mac OS (lone CR) line ends into LF before text is redacted
/// (CHE-806).
///
/// The redactor treats CR as an ordinary character, so a custom rule written with a bare `\n`
/// never matched a file saved with CRLF line ends, and its secret was printed. Callers that read
/// text for redaction (`Pipeline.readText`) run it through ``lf(_:)`` first, so every line end the
/// rules see is an LF. A `.raw` read never calls it: that output stays as read.
///
/// The work is on unicode scalars, not Characters: a `"\r\n"` is one Character, and a CR followed
/// by a combining mark is one too, so a Character walk would have to take those apart anyway.
/// Foundation's string replace is not used either: swift-corelibs Foundation (Linux, Windows)
/// does not always agree with Darwin's around the inside of a CRLF (see
/// `Redactor.characterAligned`). Only U+000D changes; every other scalar is copied as it is.
public enum LineEnds {
    /// `s` with each `"\r\n"` written as `"\n"`, then each remaining lone `"\r"` written as `"\n"`.
    /// A CR right before a CRLF is a line end of its own, so `"a\r\r\nb"` gives `"a\n\nb"`.
    /// Text with no CR is returned as it is, without a copy.
    public static func lf(_ s: String) -> String {
        guard s.utf8.contains(0x0D) else { return s }
        var out = String.UnicodeScalarView()
        var afterCR = false
        for scalar in s.unicodeScalars {
            if scalar == "\r" {
                out.append("\n")
                afterCR = true
            } else {
                // The LF of a CRLF: the CR before it already wrote the one line end.
                if !(afterCR && scalar == "\n") { out.append(scalar) }
                afterCR = false
            }
        }
        return String(out)
    }
}
