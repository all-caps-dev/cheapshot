/// Turns Windows (CRLF) and classic Mac OS (lone CR) line ends into LF before text is redacted
/// (CHE-806).
///
/// The redactor treats CR as an ordinary character, so a custom rule written with a bare `\n`
/// never matched a file saved with CRLF line ends, and its secret was printed. Callers that read
/// text for redaction (`Pipeline.readText`) run it through ``lf(_:)`` first, so every line end the
/// rules see is an LF. A `.raw` read never calls it: that output stays as read. The decoded views
/// of HTML, XML and RTF (`MarkupDecode`) also read a CR that a reference or escape writes as an
/// LF (CHE-841), with an LF right after it folded in; that reading is used only where the
/// reading with the CR kept masks nothing or the folded one only masks more
/// (`Redactor.redactMarkup`).
///
/// The work is on unicode scalars, not Characters: a `"\r\n"` is one Character, and a CR followed
/// by a combining mark is one too, so a Character walk would have to take those apart anyway.
/// Foundation's string replace is not used either: swift-corelibs Foundation (Linux, Windows)
/// does not always agree with Darwin's around the inside of a CRLF (see
/// `Redactor.characterAligned`). In ``lf(_:)`` only U+000D changes; every other scalar is copied
/// as it is. ``lfRTF(_:)`` also rewrites the digits of some RTF `\bin` counts.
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

extension LineEnds {
    /// ``lf(_:)`` for RTF source (CHE-843): every line end becomes LF as in ``lf(_:)``, and each
    /// `\binN` control word whose N bytes of binary data held a CR gets its N rewritten to the
    /// data's length after that, so an RTF reader skips exactly the data and not the text or `}`
    /// after it. ``MarkupDecode/rtfView(_:separated:breakMark:groupMark:variants:foldLineEnds:fallbacks:base:)`` skips `\binN`
    /// data by counting N scalars; with a CRLF in the data folded to one LF, it would read one
    /// scalar past the data for each one, and its views would lose what follows (an escaped key
    /// right after a picture's data, say).
    ///
    /// The data is still normalised like the rest, so every rule reads the whole file with LF
    /// only, as ``lf(_:)`` gives it: keeping a CR there would let a crafted `\bin` hide later
    /// lines from a bare-`\n` rule on the plain-text pass. Only the count changes: the result is
    /// `lf(s)` with some `\bin` counts written smaller.
    ///
    /// Control words are found as the reader finds them: a backslash then letters, an optional
    /// `-`, digits (the value stops growing past ten million, as the reader's does) and one
    /// optional space; any other backslash takes the one scalar after it. A `\bin` with no
    /// number, or a negative one, has no data. Text with no CR is returned as it is. Known gap: a
    /// `\bin` inside a group the reader skips whole as one `\uN` fallback character is read here
    /// as the reader's main loop reads it, not as that skip's brace count does.
    public static func lfRTF(_ s: String) -> String {
        guard s.utf8.contains(0x0D) else { return s }
        let u = Array(s.unicodeScalars)
        var out = String.UnicodeScalarView()
        out.reserveCapacity(u.count)
        var i = 0, plain = 0   // `u[plain..<i]` is text not yet written, normalised as one run
        func flush(to end: Int) {
            if plain < end { out.append(contentsOf: lf(String(String.UnicodeScalarView(u[plain..<end]))).unicodeScalars) }
        }
        func isLetter(_ c: Unicode.Scalar) -> Bool { ("a"..."z").contains(c) || ("A"..."Z").contains(c) }
        func isDigit(_ c: Unicode.Scalar) -> Bool { (0x30...0x39).contains(c.value) }
        while i < u.count {
            guard u[i] == "\\", i + 1 < u.count else { i += 1; continue }
            guard isLetter(u[i + 1]) else { i += 2; continue }
            var j = i + 1
            while j < u.count, isLetter(u[j]) { j += 1 }
            let isBin = j - i - 1 == 3 && u[i + 1] == "b" && u[i + 2] == "i" && u[i + 3] == "n"
            var negative = false
            if j < u.count, u[j] == "-" { negative = true; j += 1 }
            let digits = j
            var param = 0
            while j < u.count, isDigit(u[j]) {
                if param < 10_000_000 { param = param * 10 + Int(u[j].value - 0x30) }
                j += 1
            }
            let digitsEnd = j
            if negative && digits == digitsEnd { j -= 1 }    // a lone `-` is not part of the word
            if j < u.count, u[j] == " " { j += 1 }
            guard isBin, digitsEnd > digits, !negative else { i = j; continue }
            let end = min(u.count, j + param)
            let data = String(String.UnicodeScalarView(u[j..<end]))
            let folded = lf(data)
            let length = folded.unicodeScalars.count
            if length != end - j {
                flush(to: digits)
                out.append(contentsOf: String(length).unicodeScalars)
                out.append(contentsOf: u[digitsEnd..<j])
                out.append(contentsOf: folded.unicodeScalars)
                plain = end
                // A CR that ends the data and the LF after it are one line end to `lf`, which
                // the folded data already wrote (Fable review), so the LF is not written again.
                if end > j, u[end - 1] == "\r", end < u.count, u[end] == "\n" { plain = end + 1 }
            }
            i = end
        }
        flush(to: u.count)
        return String(out)
    }
}
