import Foundation
import CheapshotCore

public struct UsageError: Error, Equatable {
    public let message: String
    public init(message: String) { self.message = message }
}

public struct Options: Equatable {
    public enum Command: Equatable {
        case help, version
        case ledger(json: Bool, migrate: Bool, days: Int?, byMode: Bool, bySession: Bool)
        case allow(path: String)         // one-shot hook escape hatch, see plugin/hooks/cheapshot-read.sh
        case mask(path: String, out: String?)  // masked copy for an agent to look at (NOV-95)
        /// `mask --redeem <path>`: open one `#pixels` ticket and print the masked copy's path.
        case redeem(path: String)
        /// `prompt-pixels`: read a prompt on stdin and make the masked copies `#pixels` asks for.
        case promptPixels(cwd: String?, tool: String)
        /// `prompt-originals --list`: what the masker holds back in each image (CHE-903).
        case promptOriginals
        /// `prompt-originals --copy <path> --sha256 <hex> --out <file>`: the checked original.
        case promptOriginalsCopy(path: String, sha256: String, out: String)
        case notePassthrough(reason: String)  // the hook records a pass-through in the ledger (#290 item 4); --via, --session optional
        case text(path: String)          // "-" means stdin
        case video(path: String)
        case files([String])
        case newest(dir: String, count: Int)
        case cleanshot(count: Int)
        case listRules(json: Bool)       // the rule catalog with each rule on or off (NOV-156)
        /// Image bytes or one copied file from the general pasteboard, always redacted (NOV-155).
        case clipboard
        case redact(RedactOptions)       // redacted copies written to disk (CHE-75)
        case redaction(RedactionAction)  // the lasting switch (RedactionSwitch)
    }

    public enum RedactionAction: Equatable { case status, on, off }

    public var command: Command
    public var redact = true, json = false, stats = false, noLedger = false
    /// Every PDF page goes to the scan lane, even when its text layer checks out.
    public var forceOCR = false
    public var minConfidence: Float = 0.3
    public var scene = 0.25, maxFrames = 200, dedupe = 0.90
    /// Explicit frame times for a --video run. nil means scene detection picks the frames.
    public var frameTimes: [TimeInterval]? = nil
    public var rulesPath: String? = nil
    /// --preset: replaces the rules file's preset for this run (rules file v2, NOV-156).
    public var preset: String? = nil
    /// --all-rules: ignore every toggle and preset in the rules file; all built-in rules run.
    public var allRules = false
    /// --no-text-files clears it: a text name in the file lane goes to the image decoder, as it
    /// did before CS-13. The MCP server passes it so a tool call reads images and PDFs only.
    public var textFiles = true
    /// Set by the runner, never by the parser: when `cheapshot redaction off` turned redaction off.
    /// Non-nil only on a run that follows the switch; `redact` is then false.
    public var redactionOffSince: Date? = nil
    var switchedOff: Bool { redactionOffSince != nil }
    /// Set by the runner once the rules are loaded, never by the parser: which built-ins are off
    /// this run. Nil on a run with every built-in on, which is every default run.
    public var rulesMark: RulesMark? = nil
    /// With --clipboard: put the result back on the clipboard, same type as the input (Q8 A).
    public var clipboardOut = false
    /// Opaque caller id recorded on the ledger line. Never interpreted here.
    public var session: String? = nil
    /// How this run was asked for, recorded on its ledger line (CS-89): one of
    /// ``LedgerEntry/viaValues``, or nil when the caller did not say.
    public var via: String? = nil
    /// `mask --redeem --sha256` (CHE-916): print the ticket's copy hash on a second line, so the
    /// Read hook checks its own copy of the masked file against the ticket, not its own hash.
    public var redeemSHA256 = false
    /// `mask --redeem --sealed`: the caller needs a binary that checks the ticket's seal (Seal).
    /// Every redeem here checks it, so the flag changes nothing; an older binary refuses it as
    /// unknown before it opens the ticket store, so the ticket is kept.
    public var redeemSealed = false
    public var pages: ClosedRange<Int>? = nil
    /// With --text: the image or PDF the text came from. The run then writes one ledger line with
    /// what that file would have cost to send, with no render or OCR (``Pipeline/imageCost(ofPath:pages:)``).
    public var costOf: String? = nil

    public init(command: Command) { self.command = command }

    /// True for a token that reads as an option rather than a path: a dash followed by
    /// something that is neither another dash nor a digit. A bare "-" (stdin) and a
    /// negative-looking token stay positional, because those are still just filenames.
    private static func isShortOption(_ token: String) -> Bool {
        guard token.first == "-", let second = token.dropFirst().first else { return false }
        return second != "-" && !("0"..."9").contains(second)
    }

    public static func parsePages(_ s: String) throws -> ClosedRange<Int> {
        let parts = s.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 1 || parts.count == 2, let lo = Int(parts[0]), let hi = Int(parts.last!),
              lo >= 1, hi >= lo else {
            throw UsageError(message: "--pages: expected N or N-M with N >= 1, got \(s)")
        }
        return lo...hi
    }

    /// SS, SS.s, MM:SS or HH:MM:SS. Minutes and seconds stay under 60 so a typo like 1:75
    /// is an error instead of a silently shifted timestamp.
    public static func parseTimestamp(_ s: String) throws -> TimeInterval {
        let parts = s.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard (1...3).contains(parts.count) else { throw UsageError(message: "--frames-at: not a timestamp: \(s)") }
        var total: TimeInterval = 0
        for (i, part) in parts.enumerated() {
            guard let n = Double(part), n.isFinite, n >= 0 else {
                throw UsageError(message: "--frames-at: not a timestamp: \(s)")
            }
            // Only the last field may carry a fraction; earlier fields are whole and under 60.
            if i < parts.count - 1, n != n.rounded(.down) || n >= 60 {
                throw UsageError(message: "--frames-at: not a timestamp: \(s)")
            }
            if parts.count > 1, i > 0, n >= 60 {
                throw UsageError(message: "--frames-at: not a timestamp: \(s)")
            }
            total = total * 60 + n
        }
        return total
    }

    /// yt-cc writes meta.json with `chapters: [{"t": seconds, "title": ...}]` and a
    /// `duration_string` of "MM:SS" or "HH:MM:SS". One frame per chapter, at the chapter's
    /// midpoint: the start of a chapter is a title card, the middle is the result on screen.
    public static func chapterMidpoints(metaPath: String) throws -> [TimeInterval] {
        guard let data = FileManager.default.contents(atPath: metaPath) else {
            throw UsageError(message: "--chapters: cannot read \(metaPath)")
        }
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw UsageError(message: "--chapters: not JSON: \(metaPath)")
        }
        let chapters = (root["chapters"] as? [[String: Any]]) ?? []
        let starts = chapters.compactMap { ($0["t"] as? NSNumber)?.doubleValue }
        guard !starts.isEmpty else { throw UsageError(message: "--chapters: no chapters in \(metaPath)") }
        // The final chapter ends at the video's duration when we know it, otherwise 60 s on.
        var end = starts[starts.count - 1] + 60
        if let d = root["duration_string"] as? String, let parsed = try? parseTimestamp(d), parsed > starts.last! {
            end = parsed
        }
        return starts.enumerated().map { i, t in
            let next = i + 1 < starts.count ? starts[i + 1] : end
            return (t + next) / 2
        }
    }

    /// `cheapshot mask [--out <file.png>] [--min-conf <f>] [--rules <file>] [--all-rules] [--json] [--] <image>`.
    /// No --preset: a mask is a copy for an agent and always runs every built-in rule (Q5 A, see
    /// `CLI.togglePolicy`); --all-rules is accepted and changes nothing.
    /// Its own small parser, so a flag that makes no sense here (--raw above all: a mask with
    /// redaction off would paint nothing) is a usage error instead of being silently accepted.
    /// `cheapshot mask --redeem <path> [--via <how>] [--session <id>] [--sha256] [--sealed]` (#pixels,
    /// PR 2; --sha256 CHE-916) is the plugin hooks' plumbing: it takes no other flag and no other path.
    static func parseMask(_ args: [String]) throws -> Options {
        var o = Options(command: .help)
        var out: String? = nil
        var redeem: String? = nil
        // Flags that make a mask (anything but --redeem, --via and --session), to refuse them
        // with --redeem, which makes nothing.
        var maskFlags: [String] = []
        var positional: [String] = []
        var i = 0
        func value(_ flag: String) throws -> String {
            guard i + 1 < args.count, !args[i + 1].hasPrefix("-") else { throw UsageError(message: "mask: \(flag) needs a value") }
            i += 1
            return args[i]
        }
        while i < args.count {
            let a = args[i]
            if a == "--" { positional.append(contentsOf: args[(i + 1)...]); break }
            switch a {
            case "--out":
                let v = try value(a)
                // A control character in the path could forge allow lines (PR #18 second review),
                // and a bidi embedding, override or isolate could reorder the `masked:` line. The same
                // set redact refuses in a name (CHE-138), so an RGI flag or a joined emoji is accepted
                // here too (CHE-349). Other format characters pass, as in redact names: the bidi marks
                // (LRM, RLM, ALM) and zero-width characters. They can shift neutral characters in the
                // printed path, but allow paths are compared byte for byte, so they unlock nothing.
                guard !OutputNaming.containsRefusedCharacter(v) else {
                    throw UsageError(message: "mask: --out must not contain control characters, bidi overrides, tag characters or variation selectors")
                }
                out = v
                maskFlags.append(a)
            case "--redeem":
                // A path, refused with a control or bidi character as --out is: the ticket store
                // would never match it, and the stderr reason must not carry one.
                let v = try value(a)
                guard !PixelsPaths.containsRefusedCharacter(v) else {
                    throw UsageError(message: "mask: --redeem must not contain control characters or bidi controls")
                }
                redeem = v
            case "--via":
                let v = try value(a)
                guard LedgerEntry.viaValues.contains(v) else {
                    throw UsageError(message: "mask: --via takes " + LedgerEntry.viaValues.joined(separator: ", ") + ": \(v)")
                }
                o.via = v
            case "--session":
                // Not "empty is unset" here, unlike prompt-pixels: an empty id on a redeem would
                // drop the session check silently, so it is a usage error. (A caller with no
                // session at all leaves the flag out.)
                let v = try value(a)
                guard !v.isEmpty else { throw UsageError(message: "mask: --session needs a non-empty id") }
                o.session = v
            case "--sha256":   o.redeemSHA256 = true
            case "--sealed":   o.redeemSealed = true
            case "--json":     o.json = true; maskFlags.append(a)
            case "--rules":    o.rulesPath = try value(a); maskFlags.append(a)
            case "--all-rules": o.allRules = true; maskFlags.append(a)
            case "--min-conf":
                maskFlags.append(a)
                let v = try value(a)
                guard let n = Float(v), n.isFinite, n >= 0, n <= 1 else {
                    throw UsageError(message: "mask: --min-conf must be between 0 and 1: \(v)")
                }
                // Raise only: nobody approves a mask run, so it may never mask less than the
                // default (PR #18 review: --min-conf 0 drops every low-confidence box).
                guard n >= Options(command: .help).minConfidence else {
                    throw UsageError(message: "mask: --min-conf can only raise the floor (at least \(Options(command: .help).minConfidence)): \(v)")
                }
                o.minConfidence = n
            default:
                if a.hasPrefix("-") { throw UsageError(message: "mask: unknown option \(a)") }
                positional.append(a)
            }
            i += 1
        }
        if let path = redeem {
            // #pixels (PR 2): the view hooks' call. It writes one `masked` ledger line, exactly as
            // `--note-passthrough masked` does, so --via and --session go on that line.
            guard positional.isEmpty else { throw UsageError(message: "mask: --redeem takes no image paths besides its own") }
            if let flag = maskFlags.first { throw UsageError(message: "mask: --redeem takes only --via, --session, --sha256 and --sealed, not \(flag)") }
            o.command = .redeem(path: path)
            return o
        }
        guard o.via == nil, o.session == nil, !o.redeemSHA256, !o.redeemSealed else { throw UsageError(message: "mask: --via, --session, --sha256 and --sealed go with --redeem") }
        guard positional.count == 1 else { throw UsageError(message: "mask takes exactly one image") }
        if let out = out, (out as NSString).pathExtension.lowercased() != "png" {
            throw UsageError(message: "mask: --out must end in .png (the copy is always a lossless PNG)")
        }
        o.command = .mask(path: positional[0], out: out)
        o.noLedger = true   // a mask is not a savings run; the hook records the Read of the copy
        return o
    }

    /// `--note-passthrough <reason> [--via <how>] [--session <id>]`, everything after the flag.
    /// The reason comes first and is one of a fixed set, and `--via` takes only the values a run's
    /// `--via` takes (no new one for #pixels), so neither can carry a file name. `--session` is the
    /// same opaque id as on a run: free text the caller is trusted to supply. `record` puts both on
    /// the line, as for any run. Any other token is refused: an unknown flag with the CLI's
    /// usual "unknown option" wording, anything else as a stray token. Older binaries refuse
    /// `--via` and `--session` here, so a hook that passes them must check the version or retry
    /// without them on exit 2.
    static func parseNotePassthrough(_ args: [String]) throws -> Options {
        guard let reason = args.first, LedgerEntry.passthroughReasons.contains(reason) else {
            throw UsageError(message: "--note-passthrough takes one of: " + LedgerEntry.passthroughReasons.joined(separator: ", "))
        }
        var o = Options(command: .notePassthrough(reason: reason))
        var i = 1
        // The flag's value, refusing a missing one or another flag in its place (as in `parse`).
        func value(_ flag: String) throws -> String {
            guard i + 1 < args.count, !args[i + 1].hasPrefix("--") else { throw UsageError(message: "\(flag) needs a value") }
            i += 1
            return args[i]
        }
        while i < args.count {
            let a = args[i]
            switch a {
            case "--session": let v = try value(a); o.session = v.isEmpty ? nil : v  // empty is unset
            case "--via":
                let v = try value(a)
                guard LedgerEntry.viaValues.contains(v) else {
                    throw UsageError(message: "--via takes " + LedgerEntry.viaValues.joined(separator: ", ") + ": \(v)")
                }
                o.via = v
            default:
                if a.hasPrefix("-") { throw UsageError(message: "unknown option \(a)") }
                throw UsageError(message: "--note-passthrough takes a reason, then only --via and --session: \(a)")
            }
            i += 1
        }
        return o
    }

    /// The longest `--tool` name `prompt-pixels` accepts.
    static let maxToolName = 32

    /// `prompt-pixels [--cwd <dir>] [--session <id>] [--tool <name>]`, everything after the word.
    /// The prompt comes on stdin, so there are no positional arguments. `--tool` is the viewing
    /// tool the model-facing sentence names (Read, view_image), so it is held to a short word of
    /// letters and underscores: it goes into text a model reads.
    static func parsePromptPixels(_ args: [String]) throws -> Options {
        var cwd: String? = nil
        var tool = "Read"
        var session: String? = nil
        var i = 0
        func value(_ flag: String) throws -> String {
            guard i + 1 < args.count, !args[i + 1].hasPrefix("--") else { throw UsageError(message: "prompt-pixels: \(flag) needs a value") }
            i += 1
            return args[i]
        }
        while i < args.count {
            let a = args[i]
            switch a {
            case "--cwd": let v = try value(a); cwd = v.isEmpty ? nil : v  // empty is unset (process cwd)
            case "--session":
                // An empty id would silently write tickets bound to no session, so it is a usage
                // error, the same as `mask --redeem --session ""`. A caller with no session leaves
                // the flag out.
                let v = try value(a)
                guard !v.isEmpty else { throw UsageError(message: "prompt-pixels: --session needs a non-empty id") }
                session = v
            case "--tool":
                let v = try value(a)
                let word = !v.isEmpty && v.count <= maxToolName
                    && v.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("A"..."Z").contains($0) || $0 == "_" }
                guard word else {
                    throw UsageError(message: "prompt-pixels: --tool takes a short tool name of letters and underscores (Read, view_image)")
                }
                tool = v
            default:
                if a.hasPrefix("-") { throw UsageError(message: "prompt-pixels: unknown option \(a)") }
                throw UsageError(message: "prompt-pixels reads the prompt on stdin and takes no paths: \(a)")
            }
            i += 1
        }
        var o = Options(command: .promptPixels(cwd: cwd, tool: tool))
        o.session = session
        o.noLedger = true   // it writes tickets, not ledger lines; the redeem writes the line
        return o
    }

    /// `prompt-originals --list` or `prompt-originals --copy <path> --sha256 <hex> --out <file>`
    /// (CHE-903). Plumbing for the plugin hooks; neither writes a ledger line.
    static func parsePromptOriginals(_ args: [String]) throws -> Options {
        let usage = UsageError(message: "prompt-originals takes --list, or --copy <path> --sha256 <hex> --out <file>")
        if args == ["--list"] {
            var o = Options(command: .promptOriginals)
            o.noLedger = true
            return o
        }
        guard args.count == 6, args[0] == "--copy", args[2] == "--sha256", args[4] == "--out" else { throw usage }
        let hex = args[3]
        guard hex.count == 64, hex.allSatisfy({ $0.isHexDigit && $0.isASCII }) else {
            throw UsageError(message: "prompt-originals: --sha256 takes 64 hex digits")
        }
        guard args[1].hasPrefix("/"), args[5].hasPrefix("/") else {
            throw UsageError(message: "prompt-originals: --copy and --out take absolute paths")
        }
        var o = Options(command: .promptOriginalsCopy(path: args[1], sha256: hex, out: args[5]))
        o.noLedger = true
        return o
    }

    public static func parse(_ args: [String]) throws -> Options {
        // Only tokens before "--" can be options, so a file named "--help" after it stays a file (#290).
        let flags = args.firstIndex(of: "--").map { Array(args[..<$0]) } ?? args
        if args.isEmpty || flags.contains("-h") || flags.contains("--help") { return Options(command: .help) }
        if flags.contains("--version") { return Options(command: .version) }
        if args.first == "allow" {
            guard args.count >= 2 else { throw UsageError(message: "allow needs a path") }
            guard args.count == 2 else { throw UsageError(message: "allow takes exactly one path") }
            guard !args[1].hasPrefix("-") else { throw UsageError(message: "unknown option \(args[1])") }
            return Options(command: .allow(path: args[1]))
        }
        if args.first == "redaction" {
            switch Array(args.dropFirst()) {
            case []: return Options(command: .redaction(.status))
            case ["on"]: return Options(command: .redaction(.on))
            case ["off"]: return Options(command: .redaction(.off))
            default: throw UsageError(message: "redaction takes on, off or nothing: \(args.dropFirst().joined(separator: " "))")
            }
        }
        if args.first == "mask" { return try parseMask(Array(args.dropFirst())) }
        if args.first == "prompt-pixels" { return try parsePromptPixels(Array(args.dropFirst())) }
        if args.first == "prompt-originals" { return try parsePromptOriginals(Array(args.dropFirst())) }
        if args.first == "redact" { return try parseRedact(Array(args.dropFirst())) }
        if args.first == "--note-passthrough" { return try parseNotePassthrough(Array(args.dropFirst())) }

        var o = Options(command: .files([]))
        var positional: [String] = []
        var newest: (dir: String, count: Int)? = nil
        var cleanshot: Int? = nil
        var text: String? = nil
        var video: String? = nil
        var clipboard = false
        var ledger = false, migrate = false, byMode = false, bySession = false, listRules = false
        var days: Int? = nil
        var i = 0

        func value(_ flag: String) throws -> String {
            guard i + 1 < args.count, !args[i + 1].hasPrefix("--") else { throw UsageError(message: "\(flag) needs a value") }
            i += 1
            return args[i]
        }
        /// A finite fraction in 0...1, bounds inclusive.
        func unitNumber(_ flag: String) throws -> Double {
            let v = try value(flag)
            guard let n = Double(v) else { throw UsageError(message: "\(flag): not a number: \(v)") }
            guard n.isFinite, n >= 0, n <= 1 else {
                throw UsageError(message: "\(flag): must be between 0 and 1: \(v)")
            }
            return n
        }
        /// A count of at least 1.
        func positiveInt(_ flag: String) throws -> Int {
            let v = try value(flag)
            guard let n = Int(v) else { throw UsageError(message: "\(flag): not a number: \(v)") }
            guard n >= 1 else { throw UsageError(message: "\(flag): must be >= 1: \(v)") }
            return n
        }
        /// The next token when it is a count. An integer below 1 is an error rather than a
        /// silent fall-through to a path, so --newest -3 cannot reach the runner.
        func nextCount(_ flag: String) throws -> Int? {
            guard i + 1 < args.count, !args[i + 1].hasPrefix("--"), let n = Int(args[i + 1]) else { return nil }
            guard n >= 1 else { throw UsageError(message: "\(flag): count must be >= 1: \(args[i + 1])") }
            return n
        }

        while i < args.count {
            let a = args[i]
            // "--" ends option parsing: every token after it is a file, even "--raw" or "--text".
            // The MCP server puts it before the paths a model hands in, so a path can never act
            // as a flag and switch redaction off (#290).
            if a == "--" {
                positional.append(contentsOf: args[(i + 1)...])
                break
            }
            switch a {
            case "--raw":       o.redact = false
            case "--json":      o.json = true
            case "--stats":     o.stats = true
            case "--no-ledger": o.noLedger = true
            case "--force-ocr": o.forceOCR = true
            case "--ledger":    ledger = true
            case "--migrate":   migrate = true
            case "--by-mode":   byMode = true
            case "--by-session": bySession = true
            case "--days":      days = try positiveInt(a)
            case "--min-conf":  o.minConfidence = Float(try unitNumber(a))
            case "--scene":     o.scene = try unitNumber(a)
            case "--max-frames": o.maxFrames = try positiveInt(a)
            case "--dedupe":    o.dedupe = try unitNumber(a)
            case "--rules":     o.rulesPath = try value(a)
            case "--preset":    o.preset = try value(a)
            case "--all-rules": o.allRules = true
            case "--no-text-files": o.textFiles = false
            case "--list-rules": listRules = true
            case "--session":   let v = try value(a); o.session = v.isEmpty ? nil : v  // empty is unset
            case "--via":
                let v = try value(a)
                // Only the ways a run can be asked for (LedgerEntry.viaValues); anything else
                // (including empty) is a typo, not a new source, so it is a usage error rather than an unknown value
                // on the ledger line.
                guard LedgerEntry.viaValues.contains(v) else {
                    throw UsageError(message: "--via takes " + LedgerEntry.viaValues.joined(separator: ", ") + ": \(v)")
                }
                o.via = v
            case "--pages":     o.pages = try parsePages(try value(a))
            case "--text":      text = try value(a)
            case "--cost-of":   o.costOf = try value(a)
            case "--video":     video = try value(a)
            case "--clipboard": clipboard = true
            case "--clipboard-out": o.clipboardOut = true
            case "--frames-at":
                let raw = try value(a)
                let times = try raw.split(separator: ",").map { try parseTimestamp(String($0).trimmingCharacters(in: .whitespaces)) }
                guard !times.isEmpty else { throw UsageError(message: "--frames-at: no timestamps") }
                o.frameTimes = Array(Set(times)).sorted()
            case "--chapters":
                o.frameTimes = try chapterMidpoints(metaPath: try value(a))
            case "--newest":
                var dir = ".", n = 1
                if let k = try nextCount(a) {
                    n = k; i += 1
                } else if i + 1 < args.count, !args[i + 1].hasPrefix("--"), !isShortOption(args[i + 1]) {
                    dir = args[i + 1]; i += 1
                    if let k = try nextCount(a) { n = k; i += 1 }
                }
                newest = (dir, n)
            case "--cleanshot":
                var n = 1
                if let k = try nextCount(a) { n = k; i += 1 }
                cleanshot = n
            default:
                if a.hasPrefix("--") || isShortOption(a) { throw UsageError(message: "unknown option \(a)") }
                positional.append(a)
            }
            i += 1
        }

        // A mode flag runs its own input, so a leftover file would be silently dropped.
        // Report the clash instead of guessing which one the caller meant.
        let mode: String? = ledger ? "--ledger"
            : listRules ? "--list-rules"
            : text != nil ? "--text"
            : video != nil ? "--video"
            : newest != nil ? "--newest"
            : cleanshot != nil ? "--cleanshot"
            : nil
        if let m = mode, !positional.isEmpty {
            throw UsageError(message: "files cannot be combined with \(m): \(positional.joined(separator: " "))")
        }

        // --cost-of prices the file a --text run's text came from; every other mode reads (or
        // reports) its own input, so the flag would be silently dropped there. Checked before the
        // --list-rules and --clipboard returns below, which would otherwise drop it too.
        if o.costOf != nil {
            if ledger { throw UsageError(message: "--cost-of cannot be combined with --ledger") }
            if text == nil { throw UsageError(message: "--cost-of needs --text") }
        }
        if listRules {
            // Report a clash instead of dropping the other flag (the rule for modes above).
            let other: [(Bool, String)] = [(ledger, "--ledger"), (text != nil, "--text"), (video != nil, "--video"),
                                           (newest != nil, "--newest"), (cleanshot != nil, "--cleanshot"), (o.session != nil, "--session"),
                                           (o.via != nil, "--via"),
                                           (o.frameTimes != nil, "--frames-at or --chapters"), (migrate, "--migrate"),
                                           (days != nil, "--days"), (byMode, "--by-mode"), (bySession, "--by-session"), (!o.redact, "--raw"),
                                           (clipboard, "--clipboard"), (o.clipboardOut, "--clipboard-out")]
            if let clash = other.first(where: { $0.0 }) {
                throw UsageError(message: "--list-rules cannot be combined with \(clash.1)")
            }
            o.command = .listRules(json: o.json); return o
        }
        // --clipboard is its own input and always redacts (plan 4.3). Everything that would pick
        // another input, or switch redaction off, is refused rather than quietly ignored.
        if clipboard {
            if let m = mode { throw UsageError(message: "--clipboard cannot be combined with \(m)") }
            if !positional.isEmpty {
                throw UsageError(message: "files cannot be combined with --clipboard: \(positional.joined(separator: " "))")
            }
            if !o.redact { throw UsageError(message: "--raw is not allowed with --clipboard") }
            if o.pages != nil { throw UsageError(message: "--pages cannot be combined with --clipboard") }
            if migrate || days != nil || byMode || bySession { throw UsageError(message: "--migrate, --days, --by-mode and --by-session need --ledger") }
            if o.frameTimes != nil { throw UsageError(message: "--frames-at needs --video") }
            // A masked copy goes back where anything can paste it, and nobody approves it, so the
            // confidence floor can be raised but never lowered (plan 4.4, as for `mask`).
            if o.clipboardOut, o.minConfidence < Options(command: .help).minConfidence {
                throw UsageError(message: "--clipboard-out: --min-conf can only raise the floor (at least \(Options(command: .help).minConfidence)): \(o.minConfidence)")
            }
            o.command = .clipboard
            return o
        }

        if o.clipboardOut { throw UsageError(message: "--clipboard-out needs --clipboard") }
        // --raw runs no rule at all, so a preset would be dropped without a word (CHE-492, review
        // of PR #41 follow-up 3). Refused like --raw with --clipboard. After the --list-rules and
        // --clipboard returns, which already refuse --raw with their own message.
        if !o.redact, o.preset != nil { throw UsageError(message: "--preset cannot be combined with --raw (--raw turns redaction off)") }
        // --session and --via tag the lines a run writes; --ledger only reads them, so refuse both.
        if ledger, o.session != nil { throw UsageError(message: "--session cannot be combined with --ledger") }
        if ledger, o.via != nil { throw UsageError(message: "--via cannot be combined with --ledger") }
        if ledger { o.command = .ledger(json: o.json, migrate: migrate, days: days, byMode: byMode, bySession: bySession); return o }
        if migrate { throw UsageError(message: "--migrate needs --ledger") }
        if days != nil { throw UsageError(message: "--days needs --ledger") }
        if byMode { throw UsageError(message: "--by-mode needs --ledger") }
        if bySession { throw UsageError(message: "--by-session needs --ledger") }
        if let t = text { o.command = .text(path: t); return o }
        if let v = video { o.command = .video(path: v); return o }
        if o.frameTimes != nil { throw UsageError(message: "--frames-at needs --video") }
        if let n = newest { o.command = .newest(dir: n.dir, count: n.count); return o }
        if let n = cleanshot { o.command = .cleanshot(count: n); return o }
        guard !positional.isEmpty else { throw UsageError(message: "no input files") }
        o.command = .files(positional)
        return o
    }
}

/// Which built-in rules a run switched off, for the weakened-run marks: one stderr line, a
/// `rules` key in --json and `rules_off` on the ledger line (plan 4.4). Also any top-level key
/// the default rules file ignored (CHE-486): `ignored_keys` in --json and `rules_ignored_keys` on
/// the ledger line, both counts, so no text from the file reaches either.
public struct RulesMark: Equatable {
    public let preset: String
    /// Built-in names, in catalog order.
    public let disabled: [String]
    /// Built-in names still on but catching less, each with the reason ("no MICR cue").
    public let partial: [String: String]
    /// Unknown top-level keys the default rules file ignored, sorted (RuleSelection.ignoredKeys).
    public let ignoredKeys: [String]
    public init(preset: String, disabled: [String], partial: [String: String] = [:], ignoredKeys: [String] = []) {
        self.preset = preset; self.disabled = disabled; self.partial = partial; self.ignoredKeys = ignoredKeys
    }

    /// The --json `rules` value. `partial` appears only when a rule is partial, `ignored_keys`
    /// (how many keys, never their text: under --all-rules this JSON goes to an agent) only when
    /// a key was ignored.
    var json: [String: Any] {
        var j: [String: Any] = ["preset": preset, "disabled": disabled]
        if !partial.isEmpty { j["partial"] = partial }
        if !ignoredKeys.isEmpty { j["ignored_keys"] = ignoredKeys.count }
        return j
    }

    /// The stderr line. The built-in part appears only when a rule is off, so a run with only an
    /// ignored key does not claim "0 built-in rules are off". The key part starts "custom rules may
    /// be missing", never "rules file" or "rule ": the Read hook reads a line starting with those
    /// as a broken rules file (cheapshot-read.sh, failed()). Keys print with every non-ASCII or
    /// control scalar escaped, so no line or paragraph separator can split the notice; the preset
    /// name is escaped the same way (CHE-861).
    var notice: String {
        var parts: [String] = []
        let n = disabled.count
        if n > 0 {
            var line = "\(n) built-in rule\(n == 1 ? " is" : "s are") off (preset \(RuleSelection.shownPreset(preset)))"
            for name in partial.keys.sorted() { line += "; \(name) is partial (\(partial[name]!))" }
            parts.append(line)
        }
        if let keys = ignoredKeysNotice { parts.append(keys) }
        return "cheapshot: " + parts.joined(separator: "; ") + "\n"
    }

    /// The ignored-key part of ``notice``, nil when no key was ignored. Also the `#pixels`
    /// notice's line (CHE-821), so both say it the same way.
    var ignoredKeysNotice: String? {
        guard !ignoredKeys.isEmpty else { return nil }
        let one = ignoredKeys.count == 1
        let keys = ignoredKeys.map { "\"" + $0.unicodeScalars.map { $0.escaped(asASCII: true) }.joined() + "\"" }
            .joined(separator: ", ")
        return "custom rules may be missing: rules file key\(one ? "" : "s") \(keys) \(one ? "was" : "were") ignored, so nothing under \(one ? "it" : "them") is loaded"
    }

    /// Puts the mark on a ledger line: `rules_off` when a built-in rule was off, and
    /// `rules_ignored_keys` when a key was ignored. Counts only, so no file text reaches the ledger.
    func stamp(_ entry: inout LedgerEntry) {
        if !disabled.isEmpty { entry.rulesOff = disabled.count }
        if !ignoredKeys.isEmpty { entry.rulesIgnoredKeys = ignoredKeys.count }
    }
}

// MARK: - cheapshot redact (CHE-74, CHE-75)
//
// Swift. The argument parser for `cheapshot redact`. `Options.parse` hands it everything after
// the word "redact" (CHE-75), and the result's command is always `.redact`; the loop that runs
// it is `CLI.runRedact` in RedactCommand.swift.
extension Options {
    /// Where the redacted copies go. There is no default: the caller must pick one.
    public enum RedactDestination: Equatable {
        case outDir(String)   // every copy into this folder
        case beside           // each copy next to its original
    }

    /// The settings only `redact` has. Shared ones (json, noLedger, rulesPath, minConfidence)
    /// stay on `Options` so the rest of the CLI reads them the usual way.
    public struct RedactOptions: Equatable {
        public var paths: [String]
        public var destination: RedactDestination
        public var onClash: ClashPolicy = RedactDefaults.onClash   // Q2 pick, overridable per run
        public var quality: Double = RedactDefaults.quality        // JPEG and HEIC quality
        public var dryRun = false
        // PDF inputs only (CHE-13, parity plan 4.2). Defaults come from the engine so a change
        // there changes the CLI too; an image run ignores all four.
        public var pages: ClosedRange<Int>? = nil                // --pages N|N-M; nil means every page
        public var maxPages: Int = Redact.PDFOptions().maxPages   // --max-pages, the page cap
        public var dpi: Double = Redact.PDFOptions().dpi          // --dpi, size of each page picture
        public var pdfQuality: Double = Redact.PDFOptions().quality // page JPEG quality; --quality sets it too

        public init(paths: [String], destination: RedactDestination) {
            self.paths = paths
            self.destination = destination
        }
    }

    /// Flags from other modes, each refused with its own reason (parity plan 4.1,
    /// composition table). A flag that would quietly change what gets written must never
    /// fall through to "unknown option" or, worse, be taken as a file.
    private static let redactRejected: [String: String] = [
        "--raw": "a redact with redaction off paints nothing",
        "--text": "a different mode; redact takes image and PDF files",
        "--video": "a different mode; redact takes image and PDF files",
        "--frames-at": "a different mode (video); redact takes image and PDF files",
        "--chapters": "a different mode (video); redact takes image and PDF files",
        "--scene": "a different mode (video); redact takes image and PDF files",
        "--max-frames": "a different mode (video); redact takes image and PDF files",
        "--dedupe": "a different mode (video); redact takes image and PDF files",
        "--ledger": "a different mode; run cheapshot --ledger on its own",
        "--newest": "not available in redact yet; pass the files",
        "--cleanshot": "not available in redact yet; pass the files",
        "--force-ocr": "redact always reads every image with OCR",
        "--stats": "redact has no token saving to report",
        // Main's clipboard read mode (#34, #37): another input and output, not files on disk.
        "--clipboard": "a different mode; redact takes files, not the clipboard",
        "--clipboard-out": "a different mode; redact writes files, not the clipboard",
    ]

    /// "0.5 and 1" today: the --quality bounds as the usage error prints them, read from
    /// RedactDefaults.qualityRange so a change there changes the message too. A whole number
    /// prints without ".0"; anything else prints as Swift writes the Double.
    static var qualityBoundsText: String {
        func text(_ d: Double) -> String { d == d.rounded() ? String(Int(d)) : String(d) }
        return "\(text(RedactDefaults.qualityRange.lowerBound)) and \(text(RedactDefaults.qualityRange.upperBound))"
    }

    /// Flags that belong to `redact` but are not built yet: rules v2 presets.
    private static let redactNotYet: Set<String> = ["--preset"]

    /// `cheapshot redact (--out-dir <dir> | --beside) [--on-clash suffix|skip|error] [--rules <file>]
    ///                   [--min-conf <f>] [--quality <f>] [--pages N|N-M] [--max-pages <n>] [--dpi <n>]
    ///                   [--dry-run] [--json] [--no-ledger] [--] <file> ...`
    ///
    /// --pages, --max-pages and --dpi apply to PDF inputs only (CHE-13); an image run ignores them.
    ///
    /// `args` is everything after the word "redact". Its own small parser, like `parseMask`:
    /// every token before "--" that starts with "-" is an option, so a typo is a usage error
    /// (exit 2) instead of a file name. Returns the shared settings on `Options` with the
    /// redact-only ones in `.redact(RedactOptions)`.
    static func parseRedact(_ args: [String]) throws -> Options {
        // The command is replaced by `.redact(...)` below; every path out of here either throws
        // or returns that, so this starting value is never seen by a caller.
        var o = Options(command: .help)
        var outDir: String? = nil
        var beside = false
        var onClash: ClashPolicy? = nil   // nil until the flag is given; the default fills in at the end
        var quality: Double? = nil        // nil until --quality is given
        var minConf: Float? = nil         // nil until --min-conf is given
        var dryRun = false
        var pages: ClosedRange<Int>? = nil   // nil until --pages is given
        var maxPages: Int? = nil              // nil until --max-pages is given
        var dpi: Double? = nil                // nil until --dpi is given
        var positional: [String] = []
        var i = 0

        // The next token as the value of `flag`. A token that starts with "-" is refused so
        // `--out-dir --beside` cannot take a flag as a folder name.
        func value(_ flag: String) throws -> String {
            guard i + 1 < args.count, !args[i + 1].hasPrefix("-") else {
                throw UsageError(message: "redact: \(flag) needs a value")
            }
            i += 1
            return args[i]
        }

        while i < args.count {
            let a = args[i]
            // "--" ends option parsing: everything after it is a file, even "--raw" (#290).
            if a == "--" { positional.append(contentsOf: args[(i + 1)...]); break }
            if let why = redactRejected[a] { throw UsageError(message: "redact: \(a) is not allowed: \(why)") }
            if redactNotYet.contains(a) { throw UsageError(message: "redact: \(a) is not available yet") }
            switch a {
            case "--out-dir":
                let v = try value(a)
                // An empty folder resolves to the current directory: an unset $OUT in
                // `--out-dir "$OUT"` would quietly write wherever the caller happens to be.
                guard !v.isEmpty else { throw UsageError(message: "redact: --out-dir must not be empty") }
                // A control character could forge `wrote:` lines or a ledger line, and a bidi
                // override or isolate could reorder them. Other invisible format characters (a
                // joined emoji's U+200D, U+200C, U+FEFF) are accepted (CHE-138), and so is one
                // U+FE0E or U+FE0F after an emoji; other variation selectors are refused (CHE-348).
                guard !OutputNaming.containsRefusedCharacter(v) else {
                    throw UsageError(message: "redact: --out-dir must not contain control characters, bidi overrides, tag characters or variation selectors")
                }
                // Repeating the same folder is harmless; two different folders is a guess we refuse.
                if let earlier = outDir, earlier != v {
                    throw UsageError(message: "redact: --out-dir given twice with different folders")
                }
                outDir = v
            case "--beside":   beside = true
            case "--on-clash":
                let v = try value(a)
                // ClashPolicy's raw values are exactly the accepted words: suffix, skip, error.
                guard let p = ClashPolicy(rawValue: v) else {
                    throw UsageError(message: "redact: --on-clash takes suffix, skip or error: \(v)")
                }
                // Like --out-dir: the same value twice is fine, two different values is a guess.
                if let earlier = onClash, earlier != p {
                    throw UsageError(message: "redact: --on-clash given twice with different values")
                }
                onClash = p
            case "--rules":
                let v = try value(a)
                // Two different rule files would silently pick the last one; refuse instead.
                if let earlier = o.rulesPath, earlier != v {
                    throw UsageError(message: "redact: --rules given twice with different files")
                }
                o.rulesPath = v
            case "--min-conf":
                let v = try value(a)
                guard let n = Float(v), n.isFinite, n >= 0, n <= 1 else {
                    throw UsageError(message: "redact: --min-conf must be between 0 and 1: \(v)")
                }
                // Raise only (fail-closed rule 6): a lower floor would drop low-confidence
                // boxes and leave text unpainted.
                guard n >= RedactDefaults.minConfidence else {
                    throw UsageError(message: "redact: --min-conf can only raise the floor (at least \(RedactDefaults.minConfidence)): \(v)")
                }
                // Same rule as --out-dir: equal values (compared as numbers) are fine, different ones are a guess.
                if let earlier = minConf, earlier != n {
                    throw UsageError(message: "redact: --min-conf given twice with different values")
                }
                minConf = n
                o.minConfidence = n
            case "--quality":
                let v = try value(a)
                // NaN fails `contains`, and isFinite rules out infinity explicitly.
                guard let q = Double(v), q.isFinite, RedactDefaults.qualityRange.contains(q) else {
                    throw UsageError(message: "redact: --quality must be between \(qualityBoundsText): \(v)")
                }
                if let earlier = quality, earlier != q {
                    throw UsageError(message: "redact: --quality given twice with different values")
                }
                quality = q
            case "--pages":
                let v = try value(a)
                // The shared parser's message, with the "redact: " prefix every redact error carries.
                let range: ClosedRange<Int>
                do { range = try Options.parsePages(v) } catch let e as UsageError {
                    throw UsageError(message: "redact: " + e.message)
                }
                if let earlier = pages, earlier != range {
                    throw UsageError(message: "redact: --pages given twice with different values")
                }
                pages = range
            case "--max-pages":
                let v = try value(a)
                // Whole numbers only: Int("1.5") is nil, so a fraction is refused, not rounded.
                guard let n = Int(v), n >= 1 else {
                    throw UsageError(message: "redact: --max-pages must be a whole number of at least 1: \(v)")
                }
                if let earlier = maxPages, earlier != n {
                    throw UsageError(message: "redact: --max-pages given twice with different values")
                }
                maxPages = n
            case "--dpi":
                let v = try value(a)
                // The bounds are the engine's, so the CLI cannot accept a size the engine refuses.
                let range = Redact.PDFOptions.dpiRange
                guard let n = Int(v), range.contains(Double(n)) else {
                    throw UsageError(message: "redact: --dpi must be a whole number from \(Int(range.lowerBound)) to \(Int(range.upperBound)): \(v)")
                }
                if let earlier = dpi, earlier != Double(n) {
                    throw UsageError(message: "redact: --dpi given twice with different values")
                }
                dpi = Double(n)
            case "--dry-run":   dryRun = true
            case "--json":      o.json = true
            case "--no-ledger": o.noLedger = true
            default:
                if a.hasPrefix("-") { throw UsageError(message: "redact: unknown option \(a)") }
                positional.append(a)
            }
            i += 1
        }

        // Exactly one destination: there is no silent default place for a person's files.
        let destination: RedactDestination
        switch (outDir, beside) {
        case (nil, false): throw UsageError(message: "redact needs --out-dir <dir> or --beside")
        case (.some, true): throw UsageError(message: "redact: use --out-dir or --beside, not both")
        case (.some(let dir), false): destination = .outDir(dir)
        case (nil, true): destination = .beside
        }
        guard !positional.isEmpty else { throw UsageError(message: "redact needs at least one file") }
        // Same slip as an empty --out-dir: an unset $F in `redact --beside "$F"` is "", which
        // would resolve to the current directory. Checked after the loop so "--" is covered too.
        guard !positional.contains("") else { throw UsageError(message: "redact: a file name must not be empty") }
        // Same reason as --out-dir: with --beside every output path comes from the source name, and a
        // control character in it could forge a `wrote:` or ledger line, while a bidi override or
        // isolate could reorder it. The same set as --out-dir, so a joined emoji name is accepted.
        guard !positional.contains(where: { OutputNaming.containsRefusedCharacter($0) }) else {
            throw UsageError(message: "redact: a file name must not contain control characters, bidi overrides, tag characters or variation selectors")
        }

        var r = RedactOptions(paths: positional, destination: destination)
        r.onClash = onClash ?? RedactDefaults.onClash   // Q2 pick when --on-clash was not given
        r.quality = quality ?? RedactDefaults.quality
        r.dryRun = dryRun
        let pdfDefaults = Redact.PDFOptions()
        r.pages = pages
        r.maxPages = maxPages ?? pdfDefaults.maxPages
        r.dpi = dpi ?? pdfDefaults.dpi
        // One --quality for both: the person asked for that quality, image or page picture.
        r.pdfQuality = quality ?? pdfDefaults.quality
        o.command = .redact(r)
        return o
    }
}
