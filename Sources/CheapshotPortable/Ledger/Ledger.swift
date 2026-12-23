import Foundation
#if os(Windows)
import WinSDK
#endif

public struct LedgerEntry: Codable, Equatable {
    public var ts: String
    public var mode: String
    public var inputs: Int
    public var imageTokens: Int
    public var textTokens: Int
    public var saved: Int
    public var redactions: Int
    /// true when redaction was off for this run (--raw, or `cheapshot redaction off`). Absent (nil) on a redacted run, so old
    /// lines and new redacted lines look the same on disk (#290 item 4).
    public var raw: Bool?
    /// Set only on a "passthrough" line: why the Read hook let pixels reach the model. One of
    /// ``LedgerEntry/passthroughReasons``. Never a path, so the ledger stays free of file names.
    public var passthroughReason: String?
    /// How many built-in rules were switched off for this run by a rules file or --preset (rules
    /// file v2, NOV-156). Absent (nil) when every built-in ran, so default lines are unchanged.
    public var rulesOff: Int?
    /// How many unknown top-level keys the default rules file had, each ignored with a warning
    /// (CHE-486): a misspelt `rules` drops every custom rule. A count, never the key names, so
    /// the ledger holds no text from the file. Absent (nil) when there was none.
    public var rulesIgnoredKeys: Int? = nil
    /// Whoever asked for this run, passed by the caller with --session. Opaque on purpose:
    /// cheapshot never interprets it. The Claude Code hook sends the harness session id, so a
    /// later tool can resolve the run to the conversation (and so the model) it belonged to,
    /// without cheapshot itself knowing anything about any harness. Absent when unset, which
    /// keeps every line written before this field byte-identical.
    public var session: String?
    /// How this run was asked for (CS-89): one of ``LedgerEntry/viaValues``. Absent on lines
    /// written before the field existed and on runs whose caller did not say, which reads as
    /// unknown and counts as real savings.
    public var via: String?

    /// The reasons a hook may record. "allow" is a one-shot `cheapshot allow`, "passthrough_env"
    /// is CHEAPSHOT_PASSTHROUGH=1. The current hook uses "error" only when it lets Read report a
    /// missing image. Only older hooks wrote "over_cap" for a PDF over the page cap.
    /// "no_text" is an image with nothing recognised, "masked" a masked copy (`#pixels`)
    /// whose pixels reached the model, "originals" an unredacted copy a person approved with
    /// `#originals` (CHE-903). New reasons go at the end, so the "--note-passthrough takes
    /// one of: ..." message keeps its old prefix.
    public static let passthroughReasons = ["allow", "passthrough_env", "error", "over_cap", "no_text", "masked", "originals"]

    /// The ways a run can be asked for, recorded as `via` on a ledger line (CS-89). `auto_ocr` is
    /// a prompt hook that read a file the prompt names by path, so the file's pixels never went to
    /// the model: a real saving, unlike `prompt_hook` (text beside a pasted image). New values go
    /// at the end, so the "--via takes ..." message keeps its old prefix.
    public static let viaValues = ["read_hook", "prompt_hook", "mcp", "cli", "auto_ocr"]

    enum CodingKeys: String, CodingKey {
        case ts, mode, inputs, saved, redactions, raw, session, via
        case imageTokens = "image_tokens"
        case textTokens = "text_tokens"
        case passthroughReason = "passthrough_reason"
        case rulesOff = "rules_off"
        case rulesIgnoredKeys = "rules_ignored_keys"
    }

    public init(ts: String = LedgerEntry.now(), mode: String, inputs: Int, imageTokens: Int, textTokens: Int, redactions: Int,
                raw: Bool? = nil, passthroughReason: String? = nil, rulesOff: Int? = nil, session: String? = nil,
                via: String? = nil) {
        self.ts = ts; self.mode = mode; self.inputs = inputs
        self.imageTokens = imageTokens; self.textTokens = textTokens
        self.saved = max(0, imageTokens - textTokens); self.redactions = redactions
        self.raw = raw; self.passthroughReason = passthroughReason; self.rulesOff = rulesOff
        self.session = (session?.isEmpty ?? true) ? nil : session
        self.via = (via?.isEmpty ?? true) ? nil : via
    }

    /// A zero-token line that records one hook pass-through. Kept out of the savings totals.
    public static func passthrough(reason: String, ts: String = LedgerEntry.now()) -> LedgerEntry {
        LedgerEntry(ts: ts, mode: "passthrough", inputs: 1, imageTokens: 0, textTokens: 0, redactions: 0, passthroughReason: reason)
    }

    var isPassthrough: Bool { passthroughReason != nil }

    static let isoFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'Z'"
        f.timeZone = TimeZone(identifier: "UTC")
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    public static func now() -> String { isoFormatter.string(from: Date()) }
    var date: Date? { LedgerEntry.isoFormatter.date(from: ts) }
}

public struct LedgerSummary: Codable, Equatable {
    public var days: Int, runs: Int, inputs: Int, imageTokens: Int, textTokens: Int, saved: Int, redactions: Int, percent: Int
    /// Runs with redaction off, and Read hook pass-throughs (pixels reached the model). #290 item 4.
    public var rawRuns: Int, passthroughs: Int
    /// CS-89: `saved` split by how the run was asked for. `savedAlongside` is the prompt_hook
    /// share (text added beside a pasted image); `savedReal` is everything else, unknown included,
    /// so the two add up to `saved`. `promptHookRuns` decides whether the text line is printed.
    public var savedReal: Int, savedAlongside: Int, promptHookRuns: Int
    /// CHE-271: `savedReal` over the image tokens of the lines not marked prompt_hook, so the
    /// rate a consumer shows is not moved by text added beside a pasted image. `percent` keeps
    /// its meaning (every line).
    public var percentReal: Int
    /// #pixels: pass-through lines with reason "masked", one per masked copy whose pixels reached
    /// the model. A subset of `passthroughs`, so it is kept out of every savings figure too.
    public var maskedImages: Int
    enum CodingKeys: String, CodingKey {
        case days, runs, inputs, saved, redactions, percent, passthroughs
        case maskedImages = "masked_images"
        case imageTokens = "image_tokens"
        case textTokens = "text_tokens"
        case rawRuns = "raw_runs"
        case savedReal = "saved_real"
        case savedAlongside = "saved_alongside"
        case promptHookRuns = "prompt_hook_runs"
        case percentReal = "percent_real"
    }
    public init(days: Int, runs: Int, inputs: Int, imageTokens: Int, textTokens: Int, saved: Int, redactions: Int, percent: Int,
                rawRuns: Int = 0, passthroughs: Int = 0,
                savedReal: Int = 0, savedAlongside: Int = 0, promptHookRuns: Int = 0, percentReal: Int? = nil,
                maskedImages: Int = 0) {
        self.days = days; self.runs = runs; self.inputs = inputs; self.imageTokens = imageTokens
        self.textTokens = textTokens; self.saved = saved; self.redactions = redactions; self.percent = percent
        self.rawRuns = rawRuns; self.passthroughs = passthroughs
        self.savedReal = savedReal; self.savedAlongside = savedAlongside; self.promptHookRuns = promptHookRuns
        // No split given (callers from before CHE-271): every line counts as real, so it is percent.
        self.percentReal = percentReal ?? percent
        self.maskedImages = maskedImages
    }
}

/// One row of `--ledger --by-mode`. Same counters as the whole-ledger summary, scoped to the
/// runs of one mode, because the modes are not comparable: a video row counts frames the agent
/// would never have uploaded, an image row counts screenshots it genuinely would have.
public struct LedgerModeSummary: Codable, Equatable {
    public var mode: String, runs: Int, inputs: Int, imageTokens: Int, textTokens: Int, saved: Int, redactions: Int, percent: Int
    /// CHE-271: the same real split as the whole-ledger `savedReal` and `percentReal`, scoped to
    /// this row: prompt_hook lines (text added beside a pasted image) are left out of both.
    public var savedReal: Int, percentReal: Int
    enum CodingKeys: String, CodingKey {
        case mode, runs, inputs, saved, redactions, percent
        case imageTokens = "image_tokens"
        case textTokens = "text_tokens"
        case savedReal = "saved_real"
        case percentReal = "percent_real"
    }
    public init(mode: String, runs: Int, inputs: Int, imageTokens: Int, textTokens: Int, saved: Int, redactions: Int, percent: Int,
                savedReal: Int? = nil, percentReal: Int? = nil) {
        self.mode = mode; self.runs = runs; self.inputs = inputs; self.imageTokens = imageTokens
        self.textTokens = textTokens; self.saved = saved; self.redactions = redactions; self.percent = percent
        // No split given: every line counts as real.
        self.savedReal = savedReal ?? saved; self.percentReal = percentReal ?? percent
    }
}

/// One row of `--ledger --by-session`. Runs the caller did not tag land under a single row
/// whose session is nil, reported as "(untagged)": they are real savings that simply cannot be
/// attributed, and folding them into an arbitrary caller would be a lie.
public struct LedgerSessionSummary: Codable, Equatable {
    public var session: String?, runs: Int, inputs: Int, imageTokens: Int, textTokens: Int, saved: Int, redactions: Int, percent: Int
    /// CHE-271: the same real split as the whole-ledger `savedReal` and `percentReal`, scoped to
    /// this row: prompt_hook lines (text added beside a pasted image) are left out of both.
    public var savedReal: Int, percentReal: Int
    enum CodingKeys: String, CodingKey {
        case session, runs, inputs, saved, redactions, percent
        case imageTokens = "image_tokens"
        case textTokens = "text_tokens"
        case savedReal = "saved_real"
        case percentReal = "percent_real"
    }
    public init(session: String?, runs: Int, inputs: Int, imageTokens: Int, textTokens: Int, saved: Int, redactions: Int, percent: Int,
                savedReal: Int? = nil, percentReal: Int? = nil) {
        self.session = session; self.runs = runs; self.inputs = inputs; self.imageTokens = imageTokens
        self.textTokens = textTokens; self.saved = saved; self.redactions = redactions; self.percent = percent
        // No split given: every line counts as real.
        self.savedReal = savedReal ?? saved; self.percentReal = percentReal ?? percent
    }
    public var label: String { session ?? "(untagged)" }
}

public struct LedgerError: Error, CustomStringConvertible {
    public let message: String
    public var description: String { message }
}

/// One JSON object per line. Appends are a single write(2) on an O_APPEND descriptor so
/// concurrent runs never interleave.
public struct Ledger {
    public static let fileName = "ledger.jsonl"

    public let url: URL
    public init(at url: URL) { self.url = url }

    /// Location rule from the spec: $CHEAPSHOT_HOME, else ~/Library/Application Support/cheapshot.
    /// The CLI never writes the App Group container: outside the group, macOS 15 prompts the user.
    public static func resolveURL(environment: [String: String] = ProcessInfo.processInfo.environment,
                                  home: String = NSHomeDirectory(),
                                  fileManager: FileManager = .default) -> URL {
        if let h = environment["CHEAPSHOT_HOME"], !h.isEmpty {
            return URL(fileURLWithPath: h).appendingPathComponent(fileName)
        }
        return URL(fileURLWithPath: home).appendingPathComponent("Library/Application Support/cheapshot/\(fileName)")
    }

    /// Which location rule applies. A parameter, not an `#if`, so both rules are tested on macOS.
    public enum Platform: Equatable {
        case macOS, windows
        public static var current: Platform {
            #if os(Windows)
            return .windows
            #else
            return .macOS
            #endif
        }
    }

    /// Windows MAX_PATH, terminating NUL included: a path of this many UTF-16 units or more needs
    /// the `\\?\` prefix before CreateFileW will open it.
    static let windowsMaxPath = 260

    /// The ledger path as a pure function of platform, environment and home (CHE-47).
    /// 1. CHEAPSHOT_HOME, when set and non-empty, on either platform.
    /// 2. macOS: `<home>/Library/Application Support/cheapshot/ledger.jsonl` (unchanged).
    /// 3. Windows: `%LOCALAPPDATA%\cheapshot\ledger.jsonl`. It never falls back to the macOS rule.
    /// A missing home (macOS) or LOCALAPPDATA (Windows) is an error. The result is a plain path on
    /// both platforms: the `\\?\` long-path form is added only at the CreateFileW call in `append`.
    public static func location(platform: Platform = .current,
                                environment: [String: String] = ProcessInfo.processInfo.environment,
                                home: String?) throws -> String {
        let cheapshotHome = environment["CHEAPSHOT_HOME"].flatMap { $0.isEmpty ? nil : $0 }
        switch platform {
        case .macOS:
            if let h = cheapshotHome { return URL(fileURLWithPath: h).appendingPathComponent(fileName).path }
            guard let home = home, !home.isEmpty else {
                throw LedgerError(message: "cannot find the ledger: no home directory and CHEAPSHOT_HOME is unset")
            }
            return URL(fileURLWithPath: home).appendingPathComponent("Library/Application Support/cheapshot/\(fileName)").path
        case .windows:
            let joined: String
            if let h = cheapshotHome {
                joined = windowsJoin(h, fileName)
            } else if let local = environment["LOCALAPPDATA"], !local.isEmpty {
                joined = windowsJoin(local, "cheapshot", fileName)
            } else {
                throw LedgerError(message: "cannot find the ledger: LOCALAPPDATA and CHEAPSHOT_HOME are both unset")
            }
            return joined
        }
    }

    /// Joins Windows path parts with one backslash each, turning "/" into "\" first.
    static func windowsJoin(_ parts: String...) -> String {
        var out = ""
        for raw in parts {
            let p = raw.replacingOccurrences(of: "/", with: "\\")
            if out.isEmpty { out = p; continue }
            while out.hasSuffix("\\") && !out.hasSuffix(":\\") && out.count > 1 { out.removeLast() }
            out += (out.hasSuffix("\\") ? "" : "\\") + p.drop(while: { $0 == "\\" })
        }
        return out
    }

    /// Adds the extended-length prefix to a Windows path that MAX_PATH would refuse. An already
    /// prefixed path (`\\?\` or `\\.\`) and a short path come back unchanged. The prefix turns off
    /// Win32 normalisation, so the path is normalised first (`.`, `..` and empty segments removed);
    /// a relative path is never prefixed, since it would become an invalid name.
    static func windowsExtended(_ path: String) -> String {
        // MAX_PATH counts UTF-16 code units (what CreateFileW gets), not Characters.
        guard path.utf16.count >= windowsMaxPath, !path.hasPrefix(#"\\?\"#), !path.hasPrefix(#"\\.\"#) else { return path }
        guard let n = windowsNormalized(path) else { return path }
        if n.utf16.count < windowsMaxPath { return n }
        if n.hasPrefix(#"\\"#) { return #"\\?\UNC\"# + n.dropFirst(2) }
        return #"\\?\"# + n
    }

    /// An absolute Windows path (`C:\...` or `\\server\share\...`) with `.`, `..`, empty segments
    /// and a single trailing period resolved the way Win32 would, `..` never climbing above the root. Nil when the path
    /// is not absolute (drive-relative `C:x` and plain relative paths included).
    static func windowsNormalized(_ path: String) -> String? {
        let p = path.replacingOccurrences(of: "/", with: "\\")
        let root: String, rest: Substring
        let u = Array(p.utf16.prefix(3))
        if u.count == 3, (65...90).contains(u[0] & ~0x20), u[1] == 58, u[2] == 92 {
            root = String(p.prefix(2)); rest = p.dropFirst(3)
        } else if p.hasPrefix(#"\\"#) {
            let parts = p.dropFirst(2).split(separator: "\\", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count >= 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
            root = #"\\"# + parts[0] + "\\" + parts[1]; rest = parts.count == 3 ? parts[2] : ""
        } else {
            return nil
        }
        var out: [Substring] = []
        for seg in rest.split(separator: "\\", omittingEmptySubsequences: true) {
            if seg == "." { continue }
            if seg == ".." { _ = out.popLast(); continue }
            // Win32 drops a single trailing period from a segment ("dir." is "dir"); "..." and
            // "a.." keep theirs ("File path formats on Windows", Trim characters).
            if seg.hasSuffix("."), !seg.hasSuffix("..") { out.append(seg.dropLast()); continue }
            out.append(seg)
        }
        return root + "\\" + out.joined(separator: "\\")
    }

    static let encoder: JSONEncoder = { let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]; return e }()

    public func append(_ entry: LedgerEntry) throws {
        var data = try Ledger.encoder.encode(entry)
        data.append(0x0A)
        try appendBytes(data)
    }

    /// Appends every entry in one write(2) (CHE-332). That makes a rerun resumable, not the write
    /// all or nothing: a failed open writes nothing, but a short write on a full disk can land some
    /// lines and end on a fragment with no newline, and it throws. The rerun's newline guard below
    /// and migrate's dedupe then add only the rows that are missing; the fragment stays in the file
    /// and every read skips a fragment that is valid UTF-8; `entries()` reads strict UTF-8, so a
    /// fragment cut inside a multibyte character makes it throw, and only
    /// `entriesSkippingUndecodable()` skips that one. Nothing to append writes nothing and creates no file. A file whose last line
    /// was cut off with no newline gets one first, so the first new line is not glued to the
    /// fragment. The check and the write are two steps: a run that appends between them ends its
    /// line with a newline, so the worst case is one blank line, which `entries()` skips.
    public func append(contentsOf entries: [LedgerEntry]) throws {
        guard !entries.isEmpty else { return }
        var data = Data()
        if Self.lastByte(of: url).map({ $0 != 0x0A }) ?? false { data.append(0x0A) }
        for entry in entries {
            data.append(try Ledger.encoder.encode(entry))
            data.append(0x0A)
        }
        try appendBytes(data)
    }

    /// The last byte of the file, or nil when it is missing or empty.
    static func lastByte(of url: URL) -> UInt8? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        guard let end = try? h.seekToEnd(), end > 0 else { return nil }
        try? h.seek(toOffset: end - 1)
        return (try? h.read(upToCount: 1))?.first
    }

    /// One write(2) on an O_APPEND descriptor (FILE_APPEND_DATA on Windows).
    private func appendBytes(_ data: Data) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        #if os(Windows)
        // Windows has no POSIX open(2) that Swift can call with a mode (the CRT's _open is
        // variadic). FILE_APPEND_DATA without FILE_WRITE_DATA makes every WriteFile land at the
        // end of the file in one piece, the same guarantee O_APPEND gives below. CHE-48: the
        // ledger suites gate windows-core through check-redaction-tests.sh, so a green windows-core
        // job shows LedgerTests ran and passed on Windows.
        // CHE-47: no force unwrap. A URL with no file-system form is an error, not a crash, and a
        // path past MAX_PATH gets the extended prefix so CreateFileW still opens it.
        guard let fsPath = url.withUnsafeFileSystemRepresentation({ $0.map { String(cString: $0) } }) else {
            throw LedgerError(message: "cannot open \(url.path): no file-system representation")
        }
        let path = Ledger.windowsExtended(fsPath.replacingOccurrences(of: "/", with: "\\"))
        let handle = path.withCString(encodedAs: UTF16.self) {
            CreateFileW($0, DWORD(FILE_APPEND_DATA), DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE), nil,
                        DWORD(OPEN_ALWAYS), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        }
        guard handle != INVALID_HANDLE_VALUE else {
            throw LedgerError(message: "cannot open \(url.path): Windows error \(GetLastError())")
        }
        defer { CloseHandle(handle) }
        var written: DWORD = 0
        let ok = data.withUnsafeBytes { WriteFile(handle, $0.baseAddress, DWORD($0.count), &written, nil) }
        guard ok, Int(written) == data.count else { throw LedgerError(message: "short write to \(url.path)") }
        #else
        let fd = open(url.path, O_WRONLY | O_APPEND | O_CREAT, 0o644)
        guard fd >= 0 else { throw LedgerError(message: "cannot open \(url.path): \(String(cString: strerror(errno)))") }
        defer { close(fd) }
        let written = data.withUnsafeBytes { write(fd, $0.baseAddress, data.count) }
        guard written == data.count else { throw LedgerError(message: "short write to \(url.path)") }
        #endif
    }

    public func entries() throws -> [LedgerEntry] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let body = try String(contentsOf: url, encoding: .utf8)
        let decoder = JSONDecoder()
        return body.split(separator: "\n").compactMap { try? decoder.decode(LedgerEntry.self, from: Data($0.utf8)) }
    }

    /// Every entry that decodes, with the file read as bytes and each line decoded on its own, so a
    /// fragment cut off partway through a multibyte character is skipped like any other bad line
    /// instead of failing the read (CHE-332). Migrate's dedupe reads with this: a short write on a
    /// full disk is the case its rerun exists for. `entries()` keeps its strict UTF-8 read.
    func entriesSkippingUndecodable() throws -> [LedgerEntry] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        return data.split(separator: 0x0A).compactMap { try? decoder.decode(LedgerEntry.self, from: Data($0)) }
    }

    /// Every entry, or only those inside the last `days` days.
    func entries(days: Int?) throws -> [LedgerEntry] {
        let all = try entries()
        guard let days = days else { return all }
        let cutoff = Date().addingTimeInterval(-Double(days) * 86_400)
        return all.filter { ($0.date ?? .distantPast) >= cutoff }
    }

    public func summary(days: Int? = nil) throws -> LedgerSummary {
        let window = try entries(days: days)
        // Pass-through lines carry no tokens; counting them as runs would dilute the savings.
        let all = window.filter { !$0.isPassthrough }
        let dayCount = Set(all.map { String($0.ts.prefix(10)) }).count
        let img = all.reduce(0) { $0 + $1.imageTokens }
        let txt = all.reduce(0) { $0 + $1.textTokens }
        let saved = all.reduce(0) { $0 + $1.saved }
        // CS-89: prompt_hook is text added beside a pasted image, not pixels never sent, so it
        // is reported apart. Everything else, a nil via, auto_ocr or an unknown one included, is real.
        let alongsideRows = all.filter { $0.via == "prompt_hook" }
        let alongside = alongsideRows.reduce(0) { $0 + $1.saved }
        let realImg = img - alongsideRows.reduce(0) { $0 + $1.imageTokens }
        return LedgerSummary(days: dayCount, runs: all.count,
                             inputs: all.reduce(0) { $0 + $1.inputs },
                             imageTokens: img, textTokens: txt, saved: saved,
                             redactions: all.reduce(0) { $0 + $1.redactions },
                             percent: img > 0 ? Int(Double(saved) / Double(img) * 100) : 0,
                             rawRuns: all.filter { $0.raw == true }.count,
                             passthroughs: window.count - all.count,
                             savedReal: saved - alongside, savedAlongside: alongside,
                             promptHookRuns: alongsideRows.count,
                             percentReal: realImg > 0 ? Int(Double(saved - alongside) / Double(realImg) * 100) : 0,
                             // #pixels: counted from the pass-through lines, never from `all`, so
                             // a masked view adds nothing to runs, tokens or either savings figure.
                             maskedImages: window.filter { $0.passthroughReason == "masked" && $0.raw != true }.count)
    }

    /// CHE-271: real savings and their rate over a set of lines, prompt_hook lines (text added
    /// beside a pasted image) left out of both, as in ``summary(days:)``. For the mode and session rows.
    static func realSplit(_ rows: [LedgerEntry]) -> (saved: Int, percent: Int) {
        let real = rows.filter { $0.via != "prompt_hook" }
        let img = real.reduce(0) { $0 + $1.imageTokens }
        let saved = real.reduce(0) { $0 + $1.saved }
        return (saved, img > 0 ? Int(Double(saved) / Double(img) * 100) : 0)
    }

    /// The same window split by mode, biggest saving first. Ties break on the mode name so the
    /// order is stable across runs.
    public func summaryByMode(days: Int? = nil) throws -> [LedgerModeSummary] {
        var byMode: [String: [LedgerEntry]] = [:]
        for e in try entries(days: days) where !e.isPassthrough { byMode[e.mode, default: []].append(e) }
        return byMode.map { mode, rows in
            let img = rows.reduce(0) { $0 + $1.imageTokens }
            let saved = rows.reduce(0) { $0 + $1.saved }
            let real = Ledger.realSplit(rows)
            return LedgerModeSummary(mode: mode, runs: rows.count,
                                     inputs: rows.reduce(0) { $0 + $1.inputs },
                                     imageTokens: img,
                                     textTokens: rows.reduce(0) { $0 + $1.textTokens },
                                     saved: saved,
                                     redactions: rows.reduce(0) { $0 + $1.redactions },
                                     percent: img > 0 ? Int(Double(saved) / Double(img) * 100) : 0,
                                     savedReal: real.saved, percentReal: real.percent)
        }.sorted { $0.saved != $1.saved ? $0.saved > $1.saved : $0.mode < $1.mode }
    }

    /// The same window grouped by the caller id on each line, biggest saving first. Untagged
    /// runs group together under a nil session rather than being dropped. Pass-through lines are
    /// left out, as in ``summary(days:)``, so the rows add up to the flat totals.
    public func summaryBySession(days: Int? = nil) throws -> [LedgerSessionSummary] {
        var groups: [String?: [LedgerEntry]] = [:]
        for e in try entries(days: days) where !e.isPassthrough {
            // Decoding skips the normalising init, so an empty id read from disk counts as unset here.
            let key = (e.session?.isEmpty ?? true) ? nil : e.session
            groups[key, default: []].append(e)
        }
        return groups.map { session, rows in
            let img = rows.reduce(0) { $0 + $1.imageTokens }
            let saved = rows.reduce(0) { $0 + $1.saved }
            let real = Ledger.realSplit(rows)
            return LedgerSessionSummary(session: session, runs: rows.count,
                                        inputs: rows.reduce(0) { $0 + $1.inputs },
                                        imageTokens: img,
                                        textTokens: rows.reduce(0) { $0 + $1.textTokens },
                                        saved: saved,
                                        redactions: rows.reduce(0) { $0 + $1.redactions },
                                        percent: img > 0 ? Int(Double(saved) / Double(img) * 100) : 0,
                                        savedReal: real.saved, percentReal: real.percent)
        }.sorted { $0.saved != $1.saved ? $0.saved > $1.saved : $0.label < $1.label }
    }

    static func pad(_ s: String, _ width: Int, right: Bool = true) -> String {
        s.count >= width ? s : (right ? String(repeating: " ", count: width - s.count) + s
                                      : s + String(repeating: " ", count: width - s.count))
    }

    public func summaryTextByMode(_ s: LedgerSummary, _ modes: [LedgerModeSummary]) -> String {
        let widths = [8, 7, 9, 14, 13, 14, 5, 11]
        func row(_ cells: [String]) -> String {
            "  " + zip(cells, widths).enumerated()
                .map { i, cw in Ledger.pad(cw.0, cw.1, right: i > 0) }.joined(separator: " ")
        }
        var out = "cheapshot ledger  (\(s.days) day\(s.days == 1 ? "" : "s"), by mode)\n"
        out += row(["mode", "runs", "inputs", "image tokens", "text tokens", "saved", "%", "redactions"]) + "\n"
        for m in modes {
            out += row([Ledger.modeLabel(m.mode), "\(m.runs)", "\(m.inputs)", "\(m.imageTokens)",
                        "\(m.textTokens)", "\(m.saved)", "\(m.percent)", "\(m.redactions)"]) + "\n"
        }
        out += row(["TOTAL", "\(s.runs)", "\(s.inputs)", "\(s.imageTokens)",
                    "\(s.textTokens)", "\(s.saved)", "\(s.percent)", "\(s.redactions)"]) + "\n"
        return out + Ledger.promptHookLine(s) + "\n"
    }

    /// The session id as the terminal table shows it: control characters (C0, DEL, C1), format
    /// characters (bidi overrides and isolates, zero-width marks) and the Unicode line and paragraph
    /// separators U+2028/U+2029 (Zl/Zp, CHE-359) become `?`, so an id cannot split a row, reach the
    /// terminal as an escape sequence, or reorder the numbers in its row. `quoteSessionId` in
    /// mcp/src/server.ts escapes Zl/Zp the same way. Display only: the stored line and the JSON
    /// `session` field stay verbatim.
    static func displayLabel(_ label: String) -> String {
        String(String.UnicodeScalarView(label.unicodeScalars.map { u in
            let category = u.properties.generalCategory
            let hidden = u.value < 0x20 || (0x7F...0x9F).contains(u.value)
                || category == .format || category == .lineSeparator || category == .paragraphSeparator
            return hidden ? "?" : u
        }))
    }

    /// The session cell of the by-session table (CHE-481). A tagged id that reads like one of the
    /// table's own row names, `TOTAL` or `(untagged)`, is wrapped in quotes so it cannot pass for
    /// the summary row or the untagged bucket; those two real rows stay bare (one is the TOTAL
    /// line, the other a nil session, never a stored id). The match ignores whitespace at either
    /// end, since the cell's padding would hide it. Any id that, once trimmed, holds a scalar
    /// outside printable ASCII (0x20...0x7E) is quoted too: a lookalike letter, an invisible mark
    /// or a letter that prints blank could otherwise print exactly like a reserved name. An id
    /// that already starts with a quote is wrapped once more, so no id can print like the quoted
    /// form of another. Plain printable-ASCII ids, inner spaces included, stay bare, so ordinary
    /// rows read as before. The MCP list (`quoteSessionId` in mcp/src/server.ts) instead
    /// JSON-quotes every tagged id; both keep the real rows unforgeable.
    static func sessionLabel(_ session: String?) -> String {
        guard let session else { return "(untagged)" }
        let label = displayLabel(session)
        // Padding is hidden by the table, so the name is trimmed first. Past that, any scalar
        // outside printable ASCII is quoted: a blank-rendering letter (U+2800, a Hangul filler),
        // an invisible mark (U+034F) or a lookalike (Cyrillic "ТОТАL", fullwidth parentheses)
        // could otherwise print exactly like the TOTAL row or the (untagged) bucket. An inner
        // ASCII space is allowed: the ends are trimmed, so it cannot make either reserved name.
        let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let lookalike = name.unicodeScalars.contains { !(0x20...0x7E).contains($0.value) }
        let quote = name == "TOTAL" || name == "(untagged)" || name.hasPrefix("\"") || lookalike
        return quote ? "\"\(label)\"" : label
    }

    /// The modes the binary itself writes to the ledger (Pipeline's image and pdf, the video run,
    /// `cheapshot redact`). Pass-through lines never reach a by-mode row. Keep in step with
    /// `KNOWN_MODES` in mcp/src/server.ts.
    static let knownModes: Set<String> = ["image", "pdf", "video", "redact"]

    /// The mode cell of the by-mode table (CHE-435). The modes the binary writes print bare as
    /// before. But `mode` is read back from the ledger file as any string, so a line the binary
    /// did not write could carry a line break, an escape sequence or a bidi override that splits
    /// or reorders the table, a name the padding makes look like a real mode (`"image "`), or a
    /// name that passes for the summary row (`TOTAL`, `TOTAL 1`). So every other mode is quoted,
    /// with hidden characters shown as `?` by ``displayLabel(_:)``, the same rule as `modeLabel`
    /// in mcp/src/server.ts (which JSON-quotes it). Display only: the JSON `mode` field stays
    /// verbatim.
    static func modeLabel(_ mode: String) -> String {
        knownModes.contains(mode) ? mode : "\"\(displayLabel(mode))\""
    }

    public func summaryTextBySession(_ s: LedgerSummary, _ sessions: [LedgerSessionSummary]) -> String {
        let labels = sessions.map { Ledger.sessionLabel($0.session) }
        let idWidth = max(9, labels.map { $0.count }.max() ?? 9)
        let widths = [idWidth, 7, 9, 14, 13, 14, 5, 11]
        func row(_ cells: [String]) -> String {
            "  " + zip(cells, widths).enumerated()
                .map { i, cw in Ledger.pad(cw.0, cw.1, right: i > 0) }.joined(separator: " ")
        }
        var out = "cheapshot ledger  (\(s.days) day\(s.days == 1 ? "" : "s"), by session)\n"
        out += row(["session", "runs", "inputs", "image tokens", "text tokens", "saved", "%", "redactions"]) + "\n"
        for (m, label) in zip(sessions, labels) {
            out += row([label, "\(m.runs)", "\(m.inputs)", "\(m.imageTokens)",
                        "\(m.textTokens)", "\(m.saved)", "\(m.percent)", "\(m.redactions)"]) + "\n"
        }
        out += row(["TOTAL", "\(s.runs)", "\(s.inputs)", "\(s.imageTokens)",
                    "\(s.textTokens)", "\(s.saved)", "\(s.percent)", "\(s.redactions)"]) + "\n"
        return out + Ledger.promptHookLine(s) + "\n"
    }

    /// CS-89: the prompt_hook share of `saved`, one line, printed under every text view (plain,
    /// by mode, by session) only when such a line exists, so a ledger with none prints exactly
    /// what it printed before. The label pads to the plain view's 15-column labels.
    static func promptHookLine(_ s: LedgerSummary) -> String {
        s.promptHookRuns > 0 ? "  prompt_hook    \(s.savedAlongside)  (of saved: text added beside a pasted image)\n" : ""
    }

    public func summaryText(_ s: LedgerSummary) -> String {
        // The two #290 counters print only when non-zero, so a ledger with neither reads as before.
        var extra = s.rawRuns + s.passthroughs > 0
            ? "  raw runs       \(s.rawRuns)\n  passthroughs   \(s.passthroughs)\n" : ""
        // #pixels: masked copies whose pixels were sent. Printed only when there is one, so every
        // ledger without a masked line reads exactly as before.
        if s.maskedImages > 0 { extra += "  masked images  \(s.maskedImages)  (pixels sent, not in saved)\n" }
        extra += Ledger.promptHookLine(s)
        return """
        cheapshot ledger  (\(s.days) day\(s.days == 1 ? "" : "s"))
          runs           \(s.runs)
          inputs         \(s.inputs)
          image tokens   \(s.imageTokens)
          text tokens    \(s.textTokens)
          saved          \(s.saved)  (\(s.percent)%)
          redactions     \(s.redactions)
        \(extra)
        """
    }
}
