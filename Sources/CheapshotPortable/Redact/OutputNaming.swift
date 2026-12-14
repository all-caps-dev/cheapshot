// Swift. Where the redact command writes each copy, and what it calls it (CHE-51; plan sections 3.7
// and 4, rules 22 to 24). Pure planning: nothing here reads or writes the disk. `plan` asks the
// caller's `exists` closure, and publish (P4) is what actually refuses to replace a file.
//
// Three rules shape every line below:
// - A file name is taken once, from `URL.lastPathComponent`, and never percent-decoded again. A file
//   literally called `%2E%2E%2Fx.png` keeps that name; decoding it would turn it into `../x.png` (trap T1).
// - Names are compared by `key(_:)`: case-folded and NFC, the way APFS compares them, so `Shot.png`
//   and `shot.png` cannot both plan one output (trap T8).
// - No planned output is ever one of the run's inputs, under any policy (rule 24).
//
// Foundation only: this file must compile on Windows.
import Foundation

public enum OutputNaming {
    /// Where outputs go: next to each input, or all into one folder (`--out-dir`).
    public enum Mode: Equatable, Sendable { case beside, outDir(URL) }

    /// Why an input gets no output. The raw values are the words the CLI prints and puts in JSON.
    /// `Error` so it can be the failure side of a `Result`.
    public enum FailReason: String, Equatable, Error, Sendable {
        case badName = "bad_name", unsupportedType = "unsupported_type", collidesWithInput = "collides_with_input"
        case clash, suffixExhausted = "suffix_exhausted", escapesFolder = "escapes_folder"
    }

    /// One planned output file: its full path, and the format the encoder must write there.
    public struct Target: Equatable, Sendable {
        public let url: URL
        public let format: ImageFormat
        /// True when the source type cannot be written (webp and friends, Q4) and this is a PNG instead.
        public let converted: Bool
        /// True for a PDF's copy (planned only with `pdf: true`): `format` is then the encoding of
        /// its page pictures, not the container.
        public var isPDF: Bool { url.pathExtension.lowercased() == "pdf" }

        public init(url: URL, format: ImageFormat, converted: Bool) {
            self.url = url
            self.format = format
            self.converted = converted
        }
    }

    /// What `plan` decided for one input, in input order.
    ///
    /// `claimed(_:by:)` comes only under skip and error: an earlier input of this run (`by`) planned
    /// to write this row's base name, so nothing may be on disk there yet. This row depends on that
    /// one. If the earlier row writes, publish finds the name taken and this row is skipped (skip) or
    /// fails as a clash (error). If the earlier row writes nothing (its encode fails, or the blank
    /// check or a refusal drops it), the name is free and this row writes it. Either way publish
    /// never replaces a file, so the earlier row's copy is never written over. The CLI prints it as
    /// `claimed_by_earlier_input`, naming the earlier input, not as a file that exists.
    public enum Planned: Equatable, Sendable {
        case write(Target), skip(existing: URL), claimed(Target, by: URL), fail(FailReason)
    }

    /// One input's candidates under one clash policy, before the disk is asked. What `candidates`
    /// returns; `plan` reads the same decision.
    public enum Candidates: Equatable, Sendable {
        /// Try these in order and take the first that is free on disk. Never empty. Under suffix: the
        /// base name, then -2 to -999, minus inputs and claimed names. Under skip and error: only the
        /// base name, so a taken name is skipped or fails as a clash, never moved to -2.
        case tryInOrder([Target])
        /// Skip and error only: an earlier input (`by`) claimed the base name. See `Planned.claimed`.
        case claimed(Target, by: URL)
        /// No candidate at all, and why.
        case fail(FailReason)
    }

    /// Names already planned by earlier inputs of the run: `key(_:)` of the target, mapped to the
    /// input that claimed it.
    public typealias Claims = [String: URL]

    // MARK: names as text

    /// Pure text: "Shot 1.JPG" gives "Shot 1-redacted.jpg"; counter 2 gives "Shot 1-redacted-2.jpg".
    /// nil when the type cannot be written, when the name is refused (see `isBadName`), or when the
    /// counter is below 2 (the first candidate has no counter; the second is -2).
    ///
    /// `naming` is the Q3 pick and is read only here. `sameFolder` says the output folder is the
    /// input's own folder, which is what `.originalUnlessSameFolder` looks at.
    ///
    /// `pdf` true makes a `.pdf` name plannable ("Report.PDF" gives "Report-redacted.pdf"); the
    /// default false keeps PDF an unsupported type for callers that only write images.
    public static func outputName(forInputName name: String, counter: Int? = nil,
                                  naming: OutDirNaming = RedactDefaults.outDirNaming, sameFolder: Bool,
                                  webP: UnwritableFormatPolicy = RedactDefaults.webP, pdf: Bool = false) -> (name: String, output: ImageFormat.Output)? {
        guard !isBadName(name) else { return nil }
        if let counter = counter, counter < 2 { return nil }

        // Split at the last dot. A name with nothing before the dot (".png", a hidden file) or nothing
        // after it ("x.") has no usable extension.
        guard let dot = name.lastIndex(of: ".") else { return nil }
        let stem = String(name[..<dot])
        let ext = String(name[name.index(after: dot)...])
        guard !stem.isEmpty, !ext.isEmpty else { return nil }

        // The Q4 policy lives inside ImageFormat.output, so the name and the encoder always agree.
        // A PDF (only when the caller opts in) keeps the .pdf extension (CHE-13, parity plan 4.2):
        // its copy is a PDF of page pictures, and `format` is the encoding of those pictures (JPEG).
        let output: ImageFormat.Output
        if pdf && ext.lowercased() == "pdf" {
            output = ImageFormat.Output(format: .jpeg, fileExtension: "pdf", converted: false)
        } else {
            guard let image = ImageFormat.output(forSourceExtension: ext, policy: webP) else { return nil }
            output = image
        }

        // Q3: whether this copy keeps the "-redacted" marker.
        let marked: Bool
        switch naming {
        case .redactedSuffix: marked = true
        case .originalName: marked = false
        case .originalUnlessSameFolder: marked = sameFolder
        }
        var base = stem + (marked ? RedactDefaults.marker : "")
        if let counter = counter { base += "-\(counter)" }
        return (base + "." + output.fileExtension, output)
    }

    /// Rule 23: a name that is empty, `.` or `..`, or holds `/`, NUL, any other control character
    /// (C0, DEL, C1), a Unicode line or paragraph separator, a bidi override or isolate, one of the
    /// deprecated format controls (U+206A to U+206F), a tag character (U+E0000 to U+E007F) or a
    /// variation selector (U+FE00 to U+FE0F, U+E0100 to U+E01EF, and the Mongolian free variation
    /// selectors U+180B to U+180D and U+180F), is refused outright. So are `\` and `:`, which are a path separator and a drive or
    /// alternate-data-stream marker on Windows.
    ///
    /// The bidi overrides and isolates (U+202A to U+202E, U+2066 to U+2069) reorder or hide the
    /// text around them: `invoice\u{202E}gnp.png` would show in the per-file report and JSON as a
    /// name that reads differently from the file on disk. The deprecated format controls are
    /// invisible and no real file name needs them. Tag characters can spell out hidden text in a
    /// name that a reader of the report or JSON never sees, so the block is refused, except inside
    /// an RGI flag tag sequence (`flagTagSequenceScalars`): the England, Scotland and Wales
    /// flag emoji are U+1F3F4 plus tag characters, and those are accepted (CHE-274). The 256
    /// variation selectors can spell any byte just as invisibly, so they are refused too, except a
    /// single U+FE0E or U+FE0F right after an emoji (`emojiPresentationSelectorScalars`), which is
    /// how a red heart or a keycap is spelled, and a single Mongolian free variation selector right
    /// after a Mongolian letter (`mongolianVariationSelectorScalars`), which picks a letter's
    /// written form (CHE-348). Every other format
    /// character (General_Category Cf) is accepted (CHE-138, Ryan's pick A): none forges a line or
    /// overrides the direction of a run, and the real cases are a zero-width joiner in a joined
    /// emoji, a zero-width non-joiner in Persian script and the byte order mark. The direction
    /// marks (U+200E, U+200F, U+061C) are accepted too, though they can still move the neutrals and
    /// digits next to them on screen.
    static func isBadName(_ name: String) -> Bool {
        if name.isEmpty || name == "." || name == ".." { return true }
        return containsRefusedScalar(name) { scalar in
            switch scalar.value {
            case 0x2F: return true                 // "/"
            case 0x5C, 0x3A: return true           // backslash and colon (Windows separators and streams)
            case 0x2028, 0x2029: return true       // line and paragraph separators
            default: return false
            }
        }
    }

    /// True when `text` holds a character the CLI refuses in a file name or in `--out-dir`: a
    /// control character (C0, DEL, C1), a bidi override or isolate (U+202A to U+202E, U+2066 to
    /// U+2069), a deprecated format control (U+206A to U+206F), a tag character (U+E0000 to
    /// U+E007F) outside an RGI flag tag sequence, or a variation selector (U+FE00 to U+FE0F,
    /// U+E0100 to U+E01EF, U+180B to U+180D, U+180F) other than one U+FE0E or U+FE0F after an
    /// emoji or one Mongolian selector after a Mongolian letter. A control character could forge a `wrote:` or ledger line, a bidi character could
    /// reorder the text printed around it, and the last three are invisible. Other format characters
    /// (Cf) are accepted, so a joined emoji's U+200D, a U+200C or a U+FEFF does not make a file
    /// unredactable (CHE-138). The same per-scalar rule is what `isBadName` uses.
    public static func containsRefusedCharacter(_ text: String) -> Bool {
        containsRefusedScalar(text) { _ in false }
    }

    /// True when a scalar of `text` is refused by `isRefusedScalar` or by `extra`, leaving out the
    /// tag characters of each RGI flag tag sequence, each emoji presentation selector and each
    /// Mongolian free variation selector after a Mongolian letter.
    static func containsRefusedScalar(_ text: String, extra: (Unicode.Scalar) -> Bool) -> Bool {
        let scalars = Array(text.unicodeScalars)
        let allowed = flagTagSequenceScalars(scalars)
            .union(emojiPresentationSelectorScalars(scalars))
            .union(mongolianVariationSelectorScalars(scalars))
        return scalars.indices.contains { i in
            extra(scalars[i]) || (isRefusedScalar(scalars[i]) && !allowed.contains(i))
        }
    }

    /// The indices of the variation selectors that pick an emoji's presentation (CHE-348): one
    /// U+FE0E (text style) or U+FE0F (emoji style) right after a scalar with the Unicode Emoji
    /// property, as in a red heart (U+2764 U+FE0F), a keycap (`#` U+FE0F U+20E3) or a rainbow
    /// flag. That is the only place emoji-variation-sequences.txt puts them, and every base it
    /// lists has Emoji=Yes. Every other variation selector stays refused: one after a plain
    /// letter, the second of a run, the CJK and math selectors U+FE00 to U+FE0D, and the whole
    /// supplementary block U+E0100 to U+E01EF. With 256 of them a name could carry any byte
    /// unseen (Fable's PR #151 review). Emoji=Yes includes the ASCII digits, `#` and `*` (keycap
    /// bases), which render as plain text unless the keycap mark U+20E3 follows, so after one of
    /// those the selector is accepted only when U+20E3 comes next: otherwise a run of digits could
    /// carry three invisible states (none, U+FE0E, U+FE0F) per digit (Neon's review). Each other
    /// emoji still has those three states, at most about 1.6 bits per visible emoji.
    static func emojiPresentationSelectorScalars(_ scalars: [Unicode.Scalar]) -> Set<Int> {
        var out = Set<Int>()
        for i in scalars.indices.dropFirst() where scalars[i].value == 0xFE0E || scalars[i].value == 0xFE0F {
            let base = scalars[i - 1]
            guard base.properties.isEmoji else { continue }
            let isKeycapBase = base.value == 0x23 || base.value == 0x2A || (0x30...0x39).contains(base.value)
            if isKeycapBase && !(i + 1 < scalars.count && scalars[i + 1].value == 0x20E3) { continue }
            out.insert(i)
        }
        return out
    }

    /// The indices of the Mongolian free variation selectors (U+180B to U+180D, U+180F) that pick
    /// a letter's written form (CHE-348, Neon's review): one right after a Mongolian letter
    /// (the letters in U+1820 to U+1878 and the Todo, Sibe, Manchu and Ali Gali block U+1880 to U+18AA), which
    /// is how Mongolian names are spelled. They are Variation_Selector=Yes and invisible, so a run
    /// of them, or one after anything else, would carry two hidden bits each and stays refused.
    static func mongolianVariationSelectorScalars(_ scalars: [Unicode.Scalar]) -> Set<Int> {
        var out = Set<Int>()
        for i in scalars.indices.dropFirst() where isMongolianFreeVariationSelector(scalars[i]) {
            // The ranges also hold nonspacing marks (U+1885, U+1886, U+18A9): only a letter counts.
            let prev = scalars[i - 1]
            let isLetter = prev.properties.generalCategory == .otherLetter || prev.properties.generalCategory == .modifierLetter
            switch prev.value {
            case 0x1820...0x1878 where isLetter: out.insert(i)
            case 0x1880...0x18AA where isLetter: out.insert(i)
            default: break
            }
        }
        return out
    }

    static func isMongolianFreeVariationSelector(_ scalar: Unicode.Scalar) -> Bool {
        (0x180B...0x180D).contains(scalar.value) || scalar.value == 0x180F
    }

    /// The indices of the tag characters that belong to an RGI flag tag sequence (CHE-274):
    /// the black flag U+1F3F4, then one of the three RGI subdivision codes in tag letters
    /// (`gbeng`, `gbsct`, `gbwls`: England, Scotland, Wales, the only flag tag sequences in
    /// Unicode's emoji-sequences.txt), then the cancel tag U+E007F. Only those three are
    /// accepted: any well-formed code would let chained flags spell hidden lowercase text, which
    /// a model reading the name decodes, while other codes render as a plain black flag anyway.
    /// Any other code, uppercase, unterminated or extra tag characters, and a stray cancel tag
    /// stay refused.
    static func flagTagSequenceScalars(_ scalars: [Unicode.Scalar]) -> Set<Int> {
        // Each tag letter is its ASCII letter plus 0xE0000, so the codes compare as ASCII.
        let rgiCodes = Set(["gbeng", "gbsct", "gbwls"].map { $0.unicodeScalars.map { $0.value + 0xE0000 } })
        var out = Set<Int>()
        var i = 0
        while i < scalars.count {
            guard scalars[i].value == 0x1F3F4 else { i += 1; continue }
            var j = i + 1
            while j < scalars.count, (0xE0000...0xE007E).contains(scalars[j].value) { j += 1 }
            let code = scalars[(i + 1) ..< j].map(\.value)
            if j < scalars.count, scalars[j].value == 0xE007F, rgiCodes.contains(code) {
                out.formUnion((i + 1)...j)
                i = j + 1
            } else {
                i += 1
            }
        }
        return out
    }

    /// The per-scalar rule behind `containsRefusedCharacter` and `isBadName`.
    static func isRefusedScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x00...0x1F, 0x7F...0x9F: return true            // C0, DEL and C1
        case 0x202A...0x202E, 0x2066...0x2069: return true    // bidi overrides and isolates
        case 0x206A...0x206F: return true                     // deprecated format controls
        case 0xE0000...0xE007F: return true                   // the tag block
        case 0xFE00...0xFE0F, 0xE0100...0xE01EF: return true  // variation selectors (CHE-348)
        case 0x180B...0x180D, 0x180F: return true             // Mongolian free variation selectors (CHE-348)
        default: return false
        }
    }

    /// The longest file name, in UTF-8 bytes, that APFS, HFS+ and most Linux file systems accept.
    /// Windows caps names at 255 UTF-16 units; a name within 255 UTF-8 bytes is always within that.
    static let maxNameBytes = 255

    /// Whether `name` fits the cap, counted on the name as given and on its decomposed (NFD) form,
    /// whichever is longer: macOS hands back NFD names and HFS+ stores them that way, so a name that
    /// fits only in NFC is refused rather than failing at publish.
    static func fitsOnDisk(_ name: String) -> Bool {
        max(name.utf8.count, name.decomposedStringWithCanonicalMapping.utf8.count) <= maxNameBytes
    }

    // MARK: paths

    /// The comparison key for "same file name": standardized path, default-ignorable characters
    /// dropped, NFC, case-folded (see `fold`).
    /// Calling two names the same when APFS would not only costs an extra -2; the reverse would plan
    /// two outputs onto one file, so the fold leans toward joining names.
    public static func key(_ url: URL) -> String {
        fold(url.standardizedFileURL.path)
    }

    /// The text half of `key`: default-ignorable characters dropped, then NFC, then lower, upper
    /// and lower case, then NFC again (case mapping can produce decomposed text). Separate so it
    /// can be tested on plain strings: on macOS `URL(fileURLWithPath:)` already hands back NFD
    /// paths, so a URL-only test could not tell whether the NFC step is there. Windows and Linux do
    /// not do that.
    ///
    /// Why three case steps: upper then lower alone sends capital sharp s (U+1E9E) to "ß" but "ß"
    /// to "ss", splitting a name APFS treats as one. Lowering first sends both to "ß", then "SS",
    /// then "ss". Measured on this Mac on 2026-11-28 against APFS itself: of the 1,519
    /// single-code-point pairs APFS treats as one name, this fold gives every pair one key
    /// (upper-then-lower missed 1, `folding(options: .caseInsensitive)` missed 10). APFS also joins
    /// "straße.png" and "strasse.png" (one inode), and so does this fold. Apart from the
    /// default-ignorable characters (below), the only names the fold joins that APFS keeps apart
    /// are dotless i (U+0131) with "i" and with "I", which only costs an extra -2. Multi-code-point
    /// names are checked against the volume itself by `testKeyJoinsWhatTheVolumeJoins` (CHE-206):
    /// decomposed and precomposed letters, marks in either order, Hangul jamo, the angstrom sign,
    /// and a few one-to-many case mappings each get one key wherever APFS joins them. That is a
    /// sample, not a sweep, so publish's device and inode check stays the backstop.
    ///
    /// Why drop the default-ignorable characters (Unicode Default_Ignorable_Code_Point, from the
    /// standard library's tables): HFS+ ignores U+200C to U+200F, U+202A to U+202E, U+206A to U+206F
    /// and U+FEFF when it compares names, and some of those are accepted in names (CHE-138). Without
    /// this step `a\u{200C}-redacted.png` and `a-redacted.png` are one file on HFS+ but two keys, so
    /// the plan would miss a collision with an input that publish then refuses. Default_Ignorable is a
    /// superset of the HFS+ list (it adds U+200B, U+2060 to U+2064, the variation selectors and a few
    /// fillers); joining those names where APFS keeps them apart only costs an extra -2. The tag
    /// block (U+E0000 to U+E007F) is kept, though Default_Ignorable: HFS+ does not ignore it, tags
    /// reach a name only inside a flag tag sequence (CHE-274), and dropping them would fold the
    /// England, Scotland and Wales flags to one key.
    static func fold(_ text: String) -> String {
        var kept = String.UnicodeScalarView()
        kept.append(contentsOf: text.unicodeScalars.filter {
            (0xE0000...0xE007F).contains($0.value) || !$0.properties.isDefaultIgnorableCodePoint
        })
        return String(kept).precomposedStringWithCanonicalMapping.lowercased().uppercased().lowercased()
            .precomposedStringWithCanonicalMapping
    }

    /// `folder` + `name`, refused as `escapesFolder` unless the result, after standardizing, sits
    /// directly inside `folder` under exactly that name (rule 22). Bad names are refused before this
    /// is reached, so this is the second wall, not the first. `folder` must already be standardized.
    ///
    /// This is text only. `standardizedFileURL` does not resolve symlinks, so a `..` inside an out-dir
    /// path that runs through a symlink is judged by its spelling, not by where it lands on disk.
    /// Publish (CHE-73) compares resolved paths and device and inode numbers, which covers that case.
    static func child(named name: String, in folder: URL) -> Result<URL, FailReason> {
        // isDirectory: false keeps this pure text; without it Foundation may ask the disk.
        let url = folder.appendingPathComponent(name, isDirectory: false).standardizedFileURL
        guard url.lastPathComponent == name,
              url.deletingLastPathComponent().standardizedFileURL.path == folder.path else {
            return .failure(.escapesFolder)
        }
        return .success(url)
    }

    /// The output folder for one input, standardized, and whether it is the input's own folder.
    /// nil for a URL that is not a file URL.
    private static func folder(for input: URL, mode: Mode) -> (folder: URL, sameFolder: Bool)? {
        let own = input.deletingLastPathComponent().standardizedFileURL
        switch mode {
        case .beside:
            return (own, true)
        case .outDir(let dir):
            guard dir.isFileURL else { return nil }
            let folder = dir.standardizedFileURL
            return (folder, key(folder) == key(own))
        }
    }

    /// What every candidate for one input shares: its name, the output folder, whether that is the
    /// input's own folder, and the Q3 naming in force.
    private typealias Context = (name: String, folder: URL, sameFolder: Bool, naming: OutDirNaming)

    /// The input's name and the context every candidate shares, or why there can be none.
    private static func prepare(_ input: URL, mode: Mode, naming: OutDirNaming, webP: UnwritableFormatPolicy, pdf: Bool)
        -> Result<Context, FailReason> {
        // Inputs are file URLs made with URL(fileURLWithPath:). The name is read once, here, and
        // nothing below decodes it (rule 22).
        guard input.isFileURL else { return .failure(.badName) }
        let name = input.lastPathComponent
        guard !isBadName(name) else { return .failure(.badName) }
        guard let place = folder(for: input, mode: mode) else { return .failure(.escapesFolder) }
        // Q3 is about --out-dir only. Beside the input, every copy keeps the marker: an unmarked
        // copy next to its original would be the original's own name.
        let effective: OutDirNaming
        switch mode {
        case .beside: effective = .redactedSuffix
        case .outDir: effective = naming
        }
        guard outputName(forInputName: name, naming: effective, sameFolder: place.sameFolder, webP: webP, pdf: pdf) != nil else {
            return .failure(.unsupportedType)
        }
        return .success((name, place.folder, place.sameFolder, effective))
    }

    /// The target for one counter (nil for the base name), with the length and escape checks applied.
    private static func target(_ ctx: Context, counter: Int?, webP: UnwritableFormatPolicy, pdf: Bool) -> Result<Target, FailReason> {
        guard let made = outputName(forInputName: ctx.name, counter: counter, naming: ctx.naming,
                                    sameFolder: ctx.sameFolder, webP: webP, pdf: pdf) else {
            return .failure(.unsupportedType)
        }
        // A name the file system cannot hold is refused here, so a dry run never promises it.
        guard fitsOnDisk(made.name) else { return .failure(.badName) }
        return child(named: made.name, in: ctx.folder).map {
            Target(url: $0, format: made.output.format, converted: made.output.converted)
        }
    }

    // MARK: candidates and the plan

    /// One input's candidates under `onClash`, before the disk is asked. Shares `decide` with `plan`,
    /// so the clash policy is read in one place and a dry run names what the real run will try.
    ///
    /// - suffix: the base name, then -2 to -999, skipping any name that is an input of the run or in
    ///   `claimed`. The list stops early at the first counter whose name would be over
    ///   `maxNameBytes`. `fail(.suffixExhausted)` when no name is left.
    /// - skip and error: only the base name. `fail(.collidesWithInput)` when it is an input of the
    ///   run; `claimed(_:by:)` when an earlier input claimed it.
    ///
    /// `onClash` has no default on purpose: a caller that forgets it would get suffix behaviour
    /// under `--on-clash skip|error`.
    ///
    /// Claim moment (so a real run matches `plan`): claim a name only once the row has a free target,
    /// the same moment `plan` records a `.write` (the first candidate that is free on disk). Keep that
    /// claim even if the engine later refuses the row or writes nothing, because `plan` assumes every
    /// earlier row writes. Never claim for a row that ends as skip, clash or claimed, and never claim a
    /// candidate merely because it is about to be tried.
    public static func candidates(for input: URL, mode: Mode, inputs: [URL], claimed: Claims, onClash: ClashPolicy,
                                  naming: OutDirNaming = RedactDefaults.outDirNaming,
                                  webP: UnwritableFormatPolicy = RedactDefaults.webP, pdf: Bool = false) -> Candidates {
        // Every input of the run, plus the input itself in case the caller left it out.
        let inputKeys = Set((inputs + [input]).map(key))
        var list: [Target] = []
        let stop = decide(input, mode: mode, onClash: onClash, inputKeys: inputKeys, claimed: claimed,
                          naming: naming, webP: webP, pdf: pdf, visit: { list.append($0); return false })
        switch stop {
        case .fail(let reason)?: return .fail(reason)
        case .claimed(let base, let earlier)?: return .claimed(base, by: earlier)
        case nil: return list.isEmpty ? .fail(.suffixExhausted) : .tryInOrder(list)
        }
    }

    /// Why `decide` gave an input no targets to try.
    private enum Stop { case fail(FailReason), claimed(Target, by: URL) }

    /// The one place the clash policy is read. Calls `visit` on each target this input may be written
    /// to, in order, until `visit` returns true, and returns nil; or returns why there are none.
    /// Under skip and error `visit` sees only the base name.
    private static func decide(_ input: URL, mode: Mode, onClash: ClashPolicy, inputKeys: Set<String>,
                               claimed: Claims, naming: OutDirNaming, webP: UnwritableFormatPolicy, pdf: Bool,
                               visit: (Target) -> Bool) -> Stop? {
        let ctx: Context
        switch prepare(input, mode: mode, naming: naming, webP: webP, pdf: pdf) {
        case .failure(let reason): return .fail(reason)
        case .success(let value): ctx = value
        }
        switch onClash {
        case .suffix:
            return walk(ctx, inputKeys: inputKeys, claimed: claimed, webP: webP, pdf: pdf, visit: visit).map { .fail($0) }
        case .skip, .error:
            let base: Target
            switch target(ctx, counter: nil, webP: webP, pdf: pdf) {
            case .failure(let reason): return .fail(reason)
            case .success(let t): base = t
            }
            let k = key(base.url)
            // Rule 24: the run would write over its own input. Never moved to -2 under these policies.
            if inputKeys.contains(k) { return .fail(.collidesWithInput) }
            // Not "exists": the earlier row may still write nothing (see Planned.claimed).
            if let earlier = claimed[k] { return .claimed(base, by: earlier) }
            _ = visit(base)
            return nil
        }
    }

    /// Walks one input's candidates in order, skipping inputs of the run and claimed names, and calls
    /// `visit` on each until it returns true. Returns a reason only when the base name itself cannot
    /// be made; a counter name that is too long ends the walk quietly, because every later counter is
    /// at least as long.
    private static func walk(_ ctx: Context, inputKeys: Set<String>, claimed: Claims,
                             webP: UnwritableFormatPolicy, pdf: Bool, visit: (Target) -> Bool) -> FailReason? {
        for n in 1...RedactDefaults.maxSuffix {
            let counter: Int? = n == 1 ? nil : n      // the first candidate has no counter, then -2 on
            switch target(ctx, counter: counter, webP: webP, pdf: pdf) {
            case .failure(.badName) where counter != nil:
                return nil
            case .failure(let reason):
                return reason
            case .success(let t):
                let k = key(t.url)
                // Rule 24: an input is never a candidate. A name an earlier input took is not either.
                if inputKeys.contains(k) || claimed[k] != nil { continue }
                if visit(t) { return nil }
            }
        }
        return nil
    }

    /// The whole run planned against `exists`. Used by --dry-run and by tests. Each row reads the
    /// same decision as `candidates` (through `decide`), then asks `exists`:
    ///
    /// - suffix: the first candidate that does not exist and no earlier input claimed, else
    ///   `fail(.suffixExhausted)`.
    /// - skip and error: only the base name. If it is an input of the run, the row fails
    ///   `collidesWithInput`. If an earlier input of this run claimed it, the row is
    ///   `claimed(_:by:)`: it depends on that row (see `Planned.claimed`). If it exists on disk, the
    ///   row is `skip(existing:)` or `fail(.clash)`.
    ///
    /// The output folder itself is not judged here (this file never asks the disk). The redact
    /// command checks it once per row, before the engine, the same way for --dry-run and the real
    /// run (`CLI.folderProblem`): a file, a symlink to a file and a symlink that leads nowhere all
    /// fail there, and a symlink to a folder is followed, as publish follows it (CHE-206).
    public static func plan(inputs: [URL], mode: Mode, onClash: ClashPolicy = RedactDefaults.onClash,
                            naming: OutDirNaming = RedactDefaults.outDirNaming,
                            webP: UnwritableFormatPolicy = RedactDefaults.webP, pdf: Bool = false,
                            exists: (URL) -> Bool) -> [Planned] {
        // Built once for the run, not once per input.
        let inputKeys = Set(inputs.map(key))
        var claimed: Claims = [:]
        var rows: [Planned] = []

        for input in inputs {
            var free: Target?
            var taken: Target?        // the first candidate found on disk
            let stop = decide(input, mode: mode, onClash: onClash, inputKeys: inputKeys, claimed: claimed,
                              naming: naming, webP: webP, pdf: pdf, visit: { t in
                guard !exists(t.url) else {
                    if taken == nil { taken = t }
                    return false
                }
                free = t
                return true
            })
            switch stop {
            case .fail(let reason)?:
                rows.append(.fail(reason))
            case .claimed(let base, let earlier)?:
                rows.append(.claimed(base, by: earlier))
            case nil:
                if let free = free {
                    claimed[key(free.url)] = input
                    rows.append(.write(free))
                } else if onClash != .suffix, let base = taken {
                    // Skip and error saw only the base name, and it is on disk.
                    rows.append(onClash == .skip ? .skip(existing: base.url) : .fail(.clash))
                } else {
                    rows.append(.fail(.suffixExhausted))
                }
            }
        }
        return rows
    }
}
