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

        public init(url: URL, format: ImageFormat, converted: Bool) {
            self.url = url
            self.format = format
            self.converted = converted
        }
    }

    /// What `plan` decided for one input, in input order.
    public enum Planned: Equatable, Sendable { case write(Target), skip(existing: URL), fail(FailReason) }

    // MARK: names as text

    /// Pure text: "Shot 1.JPG" gives "Shot 1-redacted.jpg"; counter 2 gives "Shot 1-redacted-2.jpg".
    /// nil when the type cannot be written, when the name is refused (see `isBadName`), or when the
    /// counter is below 2 (the first candidate has no counter; the second is -2).
    ///
    /// `naming` is the Q3 pick and is read only here. `sameFolder` says the output folder is the
    /// input's own folder, which is what `.originalUnlessSameFolder` looks at.
    public static func outputName(forInputName name: String, counter: Int? = nil,
                                  naming: OutDirNaming = RedactDefaults.outDirNaming, sameFolder: Bool,
                                  webP: UnwritableFormatPolicy = RedactDefaults.webP) -> (name: String, output: ImageFormat.Output)? {
        guard !isBadName(name) else { return nil }
        if let counter = counter, counter < 2 { return nil }

        // Split at the last dot. A name with nothing before the dot (".png", a hidden file) or nothing
        // after it ("x.") has no usable extension.
        guard let dot = name.lastIndex(of: ".") else { return nil }
        let stem = String(name[..<dot])
        let ext = String(name[name.index(after: dot)...])
        guard !stem.isEmpty, !ext.isEmpty else { return nil }

        // The Q4 policy lives inside ImageFormat.output, so the name and the encoder always agree.
        guard let output = ImageFormat.output(forSourceExtension: ext, policy: webP) else { return nil }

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
    /// (C0, DEL, C1), or a Unicode line or paragraph separator, is refused outright.
    static func isBadName(_ name: String) -> Bool {
        if name.isEmpty || name == "." || name == ".." { return true }
        return name.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x2F: return true                 // "/"
            case 0x00...0x1F, 0x7F...0x9F: return true   // control characters, NUL included
            case 0x2028, 0x2029: return true       // line and paragraph separators
            default: return false
            }
        }
    }

    // MARK: paths

    /// The comparison key for "same file name": standardized path, NFC, case-folded.
    /// Upper- then lower-casing folds a little more than lowercasing alone ("ς" and "σ", "ß" and "ss"),
    /// so the key can only call two names the same more often than APFS does, never less: the safe side.
    /// NFC is applied again at the end because case mapping can produce decomposed text.
    public static func key(_ url: URL) -> String {
        fold(url.standardizedFileURL.path)
    }

    /// The text half of `key`: NFC, case-folded, NFC again. Separate so it can be tested on plain
    /// strings: on macOS `URL(fileURLWithPath:)` already hands back decomposed (NFD) paths, so a
    /// URL-only test could not tell whether the NFC step is there. Windows and Linux do not do that.
    static func fold(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping.uppercased().lowercased()
            .precomposedStringWithCanonicalMapping
    }

    /// `folder` + `name`, refused as `escapesFolder` unless the result, after standardizing, sits
    /// directly inside `folder` under exactly that name (rule 22). Bad names are refused before this
    /// is reached, so this is the second wall, not the first. `folder` must already be standardized.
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

    /// The input's name and the context every candidate shares, or why there can be none.
    private static func prepare(_ input: URL, mode: Mode, naming: OutDirNaming, webP: UnwritableFormatPolicy)
        -> Result<(name: String, folder: URL, sameFolder: Bool, naming: OutDirNaming), FailReason> {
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
        guard outputName(forInputName: name, naming: effective, sameFolder: place.sameFolder, webP: webP) != nil else {
            return .failure(.unsupportedType)
        }
        return .success((name, place.folder, place.sameFolder, effective))
    }

    /// The target for one counter (nil for the base name), with the escape check applied.
    private static func target(_ ctx: (name: String, folder: URL, sameFolder: Bool, naming: OutDirNaming),
                               counter: Int?, webP: UnwritableFormatPolicy) -> Result<Target, FailReason> {
        guard let made = outputName(forInputName: ctx.name, counter: counter, naming: ctx.naming,
                                    sameFolder: ctx.sameFolder, webP: webP) else {
            return .failure(.unsupportedType)
        }
        return child(named: made.name, in: ctx.folder).map {
            Target(url: $0, format: made.output.format, converted: made.output.converted)
        }
    }

    // MARK: candidates and the plan

    /// Candidate targets for one input, in order: the base name, then -2 to -999. Skips any name that
    /// is an input of the run or already claimed in `claimed` (a set of `key(_:)` values). The publish
    /// loop and `plan` both walk this. Fails with `suffixExhausted` when every name is skipped.
    public static func candidates(for input: URL, mode: Mode, inputs: [URL], claimed: Set<String>,
                                  naming: OutDirNaming = RedactDefaults.outDirNaming,
                                  webP: UnwritableFormatPolicy = RedactDefaults.webP) -> Result<[Target], FailReason> {
        let ctx: (name: String, folder: URL, sameFolder: Bool, naming: OutDirNaming)
        switch prepare(input, mode: mode, naming: naming, webP: webP) {
        case .failure(let reason): return .failure(reason)
        case .success(let value): ctx = value
        }
        // Every input of the run, plus the input itself in case the caller left it out.
        let inputKeys = Set((inputs + [input]).map(key))

        var list: [Target] = []
        let counters: [Int?] = [nil] + (2...RedactDefaults.maxSuffix).map { $0 }
        for counter in counters {
            switch target(ctx, counter: counter, webP: webP) {
            case .failure(let reason): return .failure(reason)
            case .success(let t):
                let k = key(t.url)
                // Rule 24: an input is never a candidate. A name an earlier input took is not either.
                if inputKeys.contains(k) || claimed.contains(k) { continue }
                list.append(t)
            }
        }
        return list.isEmpty ? .failure(.suffixExhausted) : .success(list)
    }

    /// The whole run planned against `exists`. Used by --dry-run and by tests.
    ///
    /// - suffix: the first candidate that does not exist and no earlier input claimed.
    /// - skip and error: only the base name is considered. If it is an input of the run, the row
    ///   fails `collidesWithInput` (the run would write over its own input). If it exists, or an
    ///   earlier input of this run claimed it, the row is `skip(existing:)` or `fail(.clash)`.
    ///   That mirrors publish, where the earlier input's file is already there by then.
    public static func plan(inputs: [URL], mode: Mode, onClash: ClashPolicy = RedactDefaults.onClash,
                            naming: OutDirNaming = RedactDefaults.outDirNaming,
                            webP: UnwritableFormatPolicy = RedactDefaults.webP,
                            exists: (URL) -> Bool) -> [Planned] {
        let inputKeys = Set(inputs.map(key))
        var claimed: Set<String> = []
        var rows: [Planned] = []

        for input in inputs {
            switch onClash {
            case .suffix:
                switch candidates(for: input, mode: mode, inputs: inputs, claimed: claimed, naming: naming, webP: webP) {
                case .failure(let reason):
                    rows.append(.fail(reason))
                case .success(let list):
                    if let free = list.first(where: { !exists($0.url) }) {
                        claimed.insert(key(free.url))
                        rows.append(.write(free))
                    } else {
                        rows.append(.fail(.suffixExhausted))
                    }
                }

            case .skip, .error:
                let base: Target
                switch prepare(input, mode: mode, naming: naming, webP: webP).flatMap({ target($0, counter: nil, webP: webP) }) {
                case .failure(let reason):
                    rows.append(.fail(reason))
                    continue
                case .success(let t):
                    base = t
                }
                let k = key(base.url)
                if inputKeys.contains(k) {
                    rows.append(.fail(.collidesWithInput))
                } else if claimed.contains(k) || exists(base.url) {
                    rows.append(onClash == .skip ? .skip(existing: base.url) : .fail(.clash))
                } else {
                    claimed.insert(k)
                    rows.append(.write(base))
                }
            }
        }
        return rows
    }
}
