import Foundation
import AppKit
import CryptoKit
import CheapshotCore

public enum CLI {
    public static func run(arguments: [String], io: CLIIO = .standard) async -> Int32 {
        // A helper this binary started to read part of a tall image or a PDF (VisionPool). Not in --help.
        if arguments == [VisionPool.subcommand] { return VisionPool.serve() }
        // `cheapshot warm` takes no options and no path (Warm.swift), so it skips the parser.
        if arguments.first == "warm" { return Warm.run(arguments: Array(arguments.dropFirst()), io: io) }
        // `cheapshot setup` takes no path either (Setup.swift).
        if arguments.first == "setup" { return Setup.run(arguments: Array(arguments.dropFirst()), io: io) }
        var opts: Options
        do { opts = try Options.parse(arguments) }
        catch let e as UsageError { io.err("cheapshot: \(e.message)\ntry: cheapshot --help\n"); return 2 }
        catch { io.err("cheapshot: \(error)\n"); return 2 }

        // Help, version and the ledger never redact, so a bad --rules file must not stop them.
        switch opts.command {
        case .help:    io.out(Output.usage()); return 0
        case .version: io.out(cheapshotVersion + "\n"); return 0
        case .ledger(let json, let migrate, let days, let byMode, let bySession):
            return runLedger(json: json, migrate: migrate, days: days, byMode: byMode, bySession: bySession, io: io)
        case .allow(let path): return runAllow(path: path, io: io)
        case .redaction(let action): return runRedaction(action, io: io)
        case .notePassthrough(let reason):
            // Keep this 0 (CHE-436): exit 2 from the note path must mean only a usage error, which
            // writes nothing. The Read hook's note() resends the note without --session on exit 2,
            // so a 2 after record() would count one pass-through twice.
            record(.passthrough(reason: reason), opts, io)
            return 0
        default: break
        }

        // The one place that reads the lasting switch. A read then runs as with --raw: no rule, rules
        // file, preset or --all-rules is looked at. The notice comes last on stderr, because the
        // plugin hooks take the first line there as a failed read's own error.
        if switchApplies(to: opts.command),
           let since = RedactionSwitch.state(environment: io.environment, home: io.home).offSince {
            opts.redact = false
            opts.redactionOffSince = since
        }
        defer {
            // prompt-pixels runs on every prompt and says it in its own JSON, only when it matters.
            if let since = opts.redactionOffSince, !isPromptPixels(opts.command) { io.err(redactionOffNotice(since)) }
        }

        switch opts.command {
        // #pixels (PR 2). Neither loads the rules here: a redeem masks nothing, and
        // prompt-pixels loads them itself only when it has an image to mask, so a broken rules
        // file still gets its JSON answer (PromptPixels.swift).
        case .redeem(let path): return PromptPixels.redeem(path: path, opts, io: io)
        case .promptPixels(let cwd, let tool):
            return PromptPixels.run(cwd: cwd, tool: tool, session: opts.session, switchedOff: opts.switchedOff, io: io)
        // #originals (CHE-903). The list loads every rule itself; the copy reads no rules.
        case .promptOriginals: return PromptOriginals.list(io: io)
        case .promptOriginalsCopy(let path, let sha, let out): return PromptOriginals.copy(path: path, sha256: sha, out: out, io: io)
        default: break
        }

        if case .listRules(let json) = opts.command { return runListRules(opts, json: json, io: io) }

        let redactor: Redactor?
        do { (redactor, opts.rulesMark) = try makeRedactor(opts, io) }
        catch { io.err("cheapshot: \(error)\n"); return 2 }

        // A mistyped tier silently counts at high; say so once, on stderr (PR #241 review).
        // After the rules load, so a rules error stays the first "cheapshot: " line on exit 2:
        // the Read hook and the MCP server build their error message from that line.
        if let v = Tokens.Tier.unrecognised(in: io.environment) {
            io.err("cheapshot: warning: CHEAPSHOT_IMAGE_TIER=\(v) is not high or standard; counting images and video at high\n")
        }
        // Speed and memory only: how many helper processes a read may use (SpeedSetting).
        if let pool = VisionPool.shared {
            pool.setting = SpeedSetting.load(environment: io.environment, home: io.home) { io.err("cheapshot: warning: \($0)\n") }
        }

        switch opts.command {
        case .help, .version, .ledger, .allow, .notePassthrough, .listRules, .redeem, .promptPixels, .redaction,
             .promptOriginals, .promptOriginalsCopy:
            preconditionFailure("handled above")
        case .mask(let path, let out): return runMask(opts, path: path, out: out, redactor: redactor ?? Redactor(), io: io)
        case .text(let path): return runText(opts, path: path, redactor: redactor, io: io)
        case .video(let path): return await runVideo(opts, path: path, redactor: redactor, io: io)
        case .files(let paths): return runImages(opts, paths: paths, redactor: redactor, io: io)
        case .newest(let dir, let n): return runNewest(opts, dir: dir, count: n, redactor: redactor, io: io)
        case .cleanshot(let n): return runNewest(opts, dir: cleanshotDir(home: io.home), count: n, redactor: redactor, io: io)
        case .clipboard:
            // Options refuses --raw with --clipboard, so only the switch may leave no redactor here.
            guard redactor != nil || opts.switchedOff else { io.err("cheapshot: --clipboard always redacts\n"); return 2 }
            return runClipboard(opts, redactor: redactor, io: io)
        // A nil redactor means --raw, which redact's parser refuses; an empty one is refused (exit 2) in runRedact.
        case .redact(let r): return runRedact(opts, r, redactor: redactor ?? Redactor(rules: []), io: io)
        }
    }

    /// The directory is the input here, so an unreadable one is an input failure that names it,
    /// not a usage error about missing images.
    static func runNewest(_ opts: Options, dir: String, count: Int, redactor: Redactor?, io: CLIIO) -> Int32 {
        let paths: [String]
        do { paths = try newest(in: dir, count: count) }
        catch {
            let message = "cannot read directory: \(error.localizedDescription)"
            if opts.json { _ = emit(payload([["file": dir, "error": message]], imageTokens: 0, textTokens: 0, rules: opts.rulesMark, redacted: opts.redact, switchedOff: opts.switchedOff), io) }
            io.err("cheapshot: cannot read directory \(dir): \(error.localizedDescription)\n")
            return 1
        }
        guard !paths.isEmpty else {
            let message = "no images or PDFs in \(dir)"
            if opts.json { _ = emit(payload([["file": dir, "error": message]], imageTokens: 0, textTokens: 0, rules: opts.rulesMark, redacted: opts.redact, switchedOff: opts.switchedOff), io) }
            io.err("cheapshot: \(message)\n")
            return 1
        }
        return runImages(opts, paths: paths, redactor: redactor, io: io)
    }

    // MARK: - Setup

    /// The redactor for a run, or nil with --raw. Which rules file applies and what happens when
    /// it is broken live in CheapshotCore (`Pipeline.rulesSource`, `Pipeline.redactor`), so the
    /// app picks rules the same way. Before #290 item 4 only --rules worked, so the Read hook and
    /// the MCP server (which never pass --rules) ran built-in rules only. A file named with
    /// --rules or $CHEAPSHOT_RULES that is missing or bad throws here, and the run exits 2.
    ///
    /// Rules file v2 (NOV-156): when the file or --preset switches any built-in rule off, this
    /// prints one stderr line and returns a ``RulesMark`` that the run puts in --json and the
    /// ledger. A default rules file with an unknown top-level key (a misspelt `rules`) is marked
    /// the same way (CHE-486). A run with every built-in on and no ignored key prints and returns
    /// nothing extra, so its output is byte-identical to before.
    static func makeRedactor(_ opts: Options, _ io: CLIIO) throws -> (Redactor?, RulesMark?) {
        guard opts.redact else { return (nil, nil) }
        let selection = try ruleSelection(opts, io)
        guard selection.needsMark else { return (Redactor(selection: selection), nil) }
        let mark = RulesMark(preset: selection.preset, disabled: selection.disabled,
                             partial: selection.partialByName, ignoredKeys: selection.ignoredKeys)
        io.err(mark.notice)
        return (Redactor(selection: selection), mark)
    }

    /// Whether a rules file may switch built-in rules off when --all-rules is not given. Ryan's
    /// Q5 (plan 8), answered "A. Agents get all rules": a person's own runs honour the file, and
    /// the Read hook and the MCP server pass --all-rules (CHE-62). C would be
    /// `.locked([.credentials])` here.
    static let defaultTogglePolicy: RuleTogglePolicy = .honour

    /// `mask` always runs every built-in rule: its copy is for an agent to look at (NOV-95), and
    /// under Q5 A no file switch applies to what an agent sees. Being in the binary, it also
    /// covers an agent running `cheapshot mask` from Bash, which the hook tells it to do.
    static func togglePolicy(_ opts: Options) -> RuleTogglePolicy {
        if opts.allRules { return .allRules }
        if case .mask = opts.command { return .allRules }
        // prompt-pixels makes the same masked copies for an agent, so the same rule applies.
        if case .promptPixels = opts.command { return .allRules }
        return defaultTogglePolicy
    }

    static func ruleSelection(_ opts: Options, _ io: CLIIO) throws -> RuleSelection {
        let rules = Pipeline.rulesSource(explicitPath: opts.rulesPath, environment: io.environment, home: io.home)
        return try Pipeline.ruleSelection(rules: rules, presetOverride: opts.preset, policy: togglePolicy(opts)) {
            io.err("cheapshot: warning: \($0)\n")
        }
    }

    /// `--list-rules [--json]`: every built-in rule with its group and whether it is on under the
    /// current rules file, --preset and --all-rules, then the file's custom rules. Exit 2 when the
    /// rules cannot be loaded, the same as a read.
    static func runListRules(_ opts: Options, json: Bool, io: CLIIO) -> Int32 {
        let selection: RuleSelection
        do { selection = try ruleSelection(opts, io) }
        catch { io.err("cheapshot: \(error)\n"); return 2 }
        let off = Set(selection.disabled)
        // A rule that is on but leans on one that is off (BANK_ACCT without ROUTING) is partial.
        let partial = selection.partialByName
        if json {
            let rules: [[String: Any]] = RuleCatalog.entries.map {
                var row: [String: Any] = ["name": $0.name, "group": $0.group.rawValue, "label": $0.label,
                                          "description": $0.description, "on": !off.contains($0.name)]
                if let lost = partial[$0.name] { row["partial"] = lost }
                return row
            }
            var object: [String: Any] = [
                "version": cheapshotVersion, "preset": selection.preset,
                "presets": RuleCatalog.presets.map(\.name),
                "disabled": selection.disabled, "partial": partial, "rules": rules,
                "custom": selection.customRules.map(\.name),
            ]
            if opts.switchedOff { object["redaction_switch"] = "off" }
            return emit(object, io) ? 0 : 1
        }
        let width = RuleCatalog.names.map(\.count).max() ?? 0
        let partNote = partial.isEmpty ? "" : ", \(partial.count) partial"
        // The human-readable header escapes a user preset name to one ASCII line (CHE-861); the
        // JSON payload above keeps the stored name raw.
        var text = "preset: \(RuleSelection.shownPreset(selection.preset))  (\(RuleCatalog.names.count - off.count) of \(RuleCatalog.names.count) built-in rules on\(partNote))\n"
        for e in RuleCatalog.entries {
            let pad = String(repeating: " ", count: width - e.name.count)
            let note = partial[e.name].map { "  partial (\($0))" } ?? ""
            text += "\(off.contains(e.name) ? "off" : "on ")  \(e.name)\(pad)  \(e.group.rawValue.padding(toLength: 11, withPad: " ", startingAt: 0))  \(e.label)\(note)\n"
        }
        if !selection.customRules.isEmpty {
            text += "custom rules (run first): " + selection.customRules.map(\.name).joined(separator: ", ") + "\n"
        }
        io.out(text)
        return 0
    }

    /// One JSON object per recognized line: 1-based number, redacted text, integer box with a
    /// top-left origin, and Vision's confidence. The box is in pixels for an image or a rendered
    /// page, and in PDF points for the text lane. `lines` must already be redacted
    /// (`Pipeline.redactLines`, which the Pipeline read functions call). The label is required so
    /// a caller holding raw OCR lines cannot pick this overload by accident (PR #22 review).
    static func lineJSON(alreadyRedacted lines: [RenderedLine]) -> [[String: Any]] {
        lines.map { l in
            ["n": l.n, "text": l.text,
             "bbox": jsonBBox(l.bbox),
             "confidence": jsonConfidence(l.confidence)]
        }
    }

    /// A confidence as JSON: the number, or null when it is NaN or infinite. JSONSerialization
    /// rejects a non-finite number, so one such line made the whole --json payload fail and the
    /// run exit 1 with no results (CHE-412). Null, not 0: the line passed --min-conf, so a 0
    /// would read as a real score that should have dropped it.
    static func jsonConfidence(_ c: Float) -> Any {
        c.isFinite ? Double(c) : NSNull()
    }

    /// A bbox as four JSON-safe Ints. `Int(_:)` traps on a NaN, an infinity, or a finite value
    /// past the Int range, and the PDF text lane's `PDFSelection.bounds(for:)` boxes reach here
    /// unfiltered (CHE-229, the same crash class as CHE-179 in `Layout.readingOrder`). The rect is
    /// judged whole: if any rounded edge has no Int value (NaN, an infinity, or a finite value past
    /// the Int range), it has no usable bounds and comes out as `[0, 0, 0, 0]`, the `.zero` that
    /// `PDFLayerBoxes` and `PDFSource` already use for that, so a NaN width never turns into an
    /// inverted box that looks placed and a 1e300 edge is never reported as a clamped coordinate.
    /// Any other box keeps its edges exactly, including a finite edge past Int32 (CHE-412).
    static func jsonBBox(_ r: CGRect) -> [Int] {
        let edges = [r.minX, r.minY, r.maxX, r.maxY].compactMap { Int(exactly: $0.rounded()) }
        return edges.count == 4 ? edges : [0, 0, 0, 0]
    }

    /// `cheapshot mask --json` boxes: each painted rect (padded, clipped to the image) with its
    /// reason. A box that clips to nothing (wholly off the canvas gives CGRect.null, whose origin
    /// is infinite) is left out, as `Masker.paint` skips it, instead of trapping in Int(_:)
    /// (CHE-412). `box_count` still counts every box found, so it can exceed `boxes.count`.
    static func maskBoxesJSON(_ boxes: [MaskBox], width: Int, height: Int) -> [[String: Any]] {
        boxes.compactMap { b in
            let r = Masker.painted(b.rect, width: width, height: height)
            guard !r.isEmpty, [r.minX, r.minY, r.maxX, r.maxY].allSatisfy(\.isFinite) else { return nil }
            return ["reason": b.reason.rawValue, "bbox": jsonBBox(r)]
        }
    }

    /// Redacts `lines` the way the document text is redacted, then formats them as above.
    static func lineJSON(_ lines: [RenderedLine], redactor: Redactor?) -> [[String: Any]] {
        lineJSON(alreadyRedacted: Pipeline.redactLines(lines, with: redaction(redactor)))
    }

    /// The CLI's redactor is nil for --raw and nothing else (`makeRedactor`). This is the one
    /// place that turns that nil into the Pipeline's explicit `.raw`.
    static func redaction(_ redactor: Redactor?) -> Pipeline.Redaction {
        guard let redactor = redactor else { return .raw }
        return .redact(redactor)
    }

    /// Writes the --json envelope, or the serialization failure to stderr. False means the run
    /// must exit 1: a payload that cannot be emitted is a failed run, not an empty one.
    static func emit(_ object: Any, _ io: CLIIO) -> Bool {
        do { io.out(try Output.json(object)); return true }
        catch { io.err("cheapshot: \(error)\n"); return false }
    }

    /// `rules` is the run's ``RulesMark``: present only when a built-in rule was off or a rules file key was ignored.
    /// `redacted` is on every payload (CHE-487): false for a --raw run, true when redaction ran.
    /// Every payload, not only raw ones, so a consumer can require `redacted: true` and read a
    /// payload without the key (a binary older than 0.7.1) as unknown rather than as redacted.
    /// Required, so no read path can leave it out by accident.
    /// `redaction_switch: "off"` is there only when `cheapshot redaction off` is why `redacted` is
    /// false, so a caller that refuses unredacted text can tell the person's choice from anything else.
    static func payload(_ results: [[String: Any]], imageTokens: Int, textTokens: Int, rules: RulesMark? = nil, redacted: Bool, switchedOff: Bool = false) -> [String: Any] {
        var p: [String: Any] = ["version": cheapshotVersion, "results": results, "image_tokens": imageTokens, "text_tokens": textTokens,
                                "redacted": redacted]
        if let rules = rules { p["rules"] = rules.json }
        if switchedOff { p["redaction_switch"] = "off" }
        return p
    }

    /// See `Pipeline.savings`.
    static func savings(imageTokens: Int, textTokens: Int) -> (saved: Int, pct: Int) {
        Pipeline.savings(imageTokens: imageTokens, textTokens: textTokens)
    }

    static func statsLine(inputs: Int, noun: String, imageTokens: Int, textTokens: Int) -> String {
        let (saved, pct) = savings(imageTokens: imageTokens, textTokens: textTokens)
        return "cheapshot: \(inputs) \(noun)  \(imageTokens) image tokens -> \(textTokens) text tokens  (saved \(saved), \(pct)%)\n"
    }

    // MARK: - ledger

    static func ledger(_ io: CLIIO) -> Ledger {
        Ledger(at: Ledger.resolveURL(environment: io.environment, home: io.home))
    }

    static func record(_ entry: LedgerEntry, _ opts: Options, _ io: CLIIO) {
        guard !opts.noLedger else { return }
        // #290 item 4: a raw run is visible in the ledger.
        var entry = Pipeline.ledgerEntry(entry, redacted: opts.redact)
        if let mark = opts.rulesMark { mark.stamp(&entry) }
        // --session: the caller's opaque id, on every line this run writes. Empty counts as unset.
        if let id = opts.session, !id.isEmpty { entry.session = id }
        // --via: how the run was asked for, on every line this run writes (CS-89). Absent when unset.
        if let via = opts.via { entry.via = via }
        do { try ledger(io).append(entry) } catch { io.err("cheapshot: ledger not written: \(error)\n") }
    }

    static func runLedger(json: Bool, migrate: Bool, days: Int?, byMode: Bool = false, bySession: Bool = false, io: CLIIO) -> Int32 {
        let l = ledger(io)
        do {
            if migrate {
                let dir = Ledger.defaultTSVDirectory(home: io.home)
                // "imported 0" on its own could not tell an earlier migrate from an empty or
                // missing TSV directory, and only the second is worth retrying after a restore.
                guard !l.isMigrated(from: dir) else {
                    io.out("cheapshot: ledger already migrated from \(dir.path) (marker \(l.migrationMarker.path))\n")
                    return 0
                }
                let r = try l.migrateReport(fromTSVDirectory: dir)
                let n = r.imported
                io.out("cheapshot: imported \(n) ledger line(s) into \(l.url.path)\n")
                // CHE-332: a rerun after an import that stopped part way finishes it; say what it
                // skipped. A match only means equal fields, so the line does not claim where it came from.
                if r.alreadyPresent > 0 {
                    io.out("cheapshot: \(r.alreadyPresent) line(s) matched lines already in the ledger and were not added again\n")
                }
                if r.dropped > 0 {
                    io.out("cheapshot: \(r.dropped) TSV line(s) did not parse and were skipped\n")
                }
                if n == 0 && r.alreadyPresent == 0 {
                    if r.dropped > 0 {
                        // Lines were found, none parsed: restoring files would not help.
                        io.out("cheapshot: no TSV line in \(dir.path) parsed; nothing marked\n")
                    } else {
                        let why = FileManager.default.fileExists(atPath: dir.path) ? "no TSV lines found in" : "no TSV directory at"
                        io.out("cheapshot: \(why) \(dir.path); nothing marked, run --migrate again after restoring them\n")
                    }
                }
                return 0
            }
            let s = try l.summary(days: days)
            if json {
                var o: [String: Any] = ["days": s.days, "runs": s.runs, "inputs": s.inputs, "image_tokens": s.imageTokens,
                                        "text_tokens": s.textTokens, "saved": s.saved, "redactions": s.redactions,
                                        "percent": s.percent, "path": l.url.path,
                                        "raw_runs": s.rawRuns, "passthroughs": s.passthroughs,
                                        // #pixels: masked copies whose pixels were sent, kept out of savings.
                                        "masked_images": s.maskedImages,
                                        // CS-89: the prompt_hook share apart from real savings.
                                        "saved_real": s.savedReal, "saved_alongside": s.savedAlongside,
                                        // CHE-271: the rate over real lines only, for the status line and MCP.
                                        "percent_real": s.percentReal]
                if let days = days { o["window_days"] = days }
                if byMode {
                    o["modes"] = try l.summaryByMode(days: days).map { m in
                        ["mode": m.mode, "runs": m.runs, "inputs": m.inputs, "image_tokens": m.imageTokens,
                         "text_tokens": m.textTokens, "saved": m.saved, "redactions": m.redactions,
                         "percent": m.percent, "saved_real": m.savedReal, "percent_real": m.percentReal]
                    }
                }
                if bySession {
                    // A nil session stays nil in JSON rather than becoming the "(untagged)" label,
                    // so a consumer tests for null instead of string-matching a display string.
                    o["sessions"] = try l.summaryBySession(days: days).map { m -> [String: Any] in
                        ["session": m.session.map { $0 as Any } ?? NSNull(), "runs": m.runs, "inputs": m.inputs,
                         "image_tokens": m.imageTokens, "text_tokens": m.textTokens, "saved": m.saved,
                         "redactions": m.redactions, "percent": m.percent,
                         "saved_real": m.savedReal, "percent_real": m.percentReal]
                    }
                }
                io.out(try Output.json(o))
            } else if byMode || bySession {
                if byMode { io.out(l.summaryTextByMode(s, try l.summaryByMode(days: days))) }
                if bySession { io.out(l.summaryTextBySession(s, try l.summaryBySession(days: days))) }
            } else {
                io.out(l.summaryText(s))
            }
            return 0
        } catch { io.err("cheapshot: \(error)\n"); return 1 }
    }

    // MARK: - allow

    /// Adds an entry for a copy of the file to the allow file, <home>/grants/allow. The Claude Code
    /// hook consumes the entry on the next Read of that path and shows the copy once. Five
    /// minutes is long enough for "run allow, then Read again" and short enough that a forgotten
    /// entry does nothing.
    static let allowSeconds = 300

    /// CHE-798: the folder the allow file and its lock live in, `AllowGrants.defaultFolder`:
    /// <home>/grants, where home is $CHEAPSHOT_HOME when set and not empty, else
    /// ~/Library/Application Support/cheapshot. The hooks resolve home the same way. It was
    /// $TMPDIR, which a sandboxed agent shell can write, so a grant could be forged there.
    static func grantsFolder(_ io: CLIIO) -> URL {
        AllowGrants.defaultFolder(environment: io.environment, home: io.home)
    }

    static func allowFile(_ io: CLIIO) -> URL {
        grantsFolder(io).appendingPathComponent(AllowGrants.fileName)
    }

    /// CHE-799: the lock every reader-rewriter and writer of the allow file takes, the directory
    /// "<allow file>.lock" (mkdir is atomic): this writer, the Claude Code Read hook
    /// (`plugin/hooks/cheapshot-read.sh`), and the Codex view_image hook once PR #278 lands with
    /// the CHE-798 move. A writer waits this long, then gives up and allows nothing. A hook holds
    /// it only for one read and rewrite of the file.
    static let allowLockWait: TimeInterval = 5
    /// A lock older than this was left by a holder that was killed, and is cleared. Same three
    /// minutes as the hooks' `find -mmin +3`, longer than any holder runs.
    static let allowLockStale: TimeInterval = 180

    static func allowLockPath(_ io: CLIIO) -> String { allowFile(io).path + ".lock" }

    /// `.failed` carries the mkdir errno, so a caller can tell a sandbox refusal (EPERM, EACCES)
    /// by its code, not by matching message text (CHE-798 review).
    enum AllowLock: Equatable { case acquired, busy, failed(Int32) }

    /// Takes the allow-file lock at `lock`, retrying every 50 ms for up to `wait` seconds. On
    /// `.acquired` the caller owns the directory and must release it with `dropLockDir`. A stale lock (a real directory
    /// older than `allowLockStale`) is removed and the mkdir retried, but only by the holder of
    /// "<lock>.break", which checks the age again first: two processes that both saw the same stale
    /// lock cannot then remove each other's fresh one and both hold it. The hooks break the same way.
    static func acquireAllowLock(_ lock: String, wait: TimeInterval) -> AllowLock {
        let deadline = Date().addingTimeInterval(wait)
        let breaker = lock + ".break"
        while true {
            let code = takeLockDir(lock)
            if code == 0 { return .acquired }
            guard code == EEXIST else { return .failed(code) }
            // A break lock is held for one check and rmdir; one left by a crash in that instant
            // is cleared after the same three minutes. Known limit (PR #303 review): that clear is
            // itself a check then rmdir, so two processes that both see a stale break lock can both
            // take it. It needs a crash inside that instant first, then two clearers at once; a
            // rename to a unique name first would not close it, as the rename is also by path.
            if isStaleDirectory(breaker) { _ = clearStaleLockDir(breaker) }
            if isStaleDirectory(lock), takeLockDir(breaker) == 0 {
                var removed = false
                if isStaleDirectory(lock) { removed = clearStaleLockDir(lock) }
                dropLockDir(breaker)
                if removed { continue }  // only after a removal, so a stale lock that stays still times out
            }
            if Date() >= deadline { return .busy }
            usleep(50_000)
        }
    }

    /// Takes the lock directory `path`: mkdir, then an "owner" file inside it opened with O_EXCL.
    /// Returns 0 when held, EEXIST when another process holds it, else the errno. The Read hook
    /// takes it the same way (take_dir in cheapshot-read.sh): its mkdir binary can be uutils mkdir
    /// 0.8.0 (Ubuntu 26.04 LTS), which can exit 0 when another process made the directory first
    /// (uutils issue 13970), so the owner file, not the directory, decides who holds it (PR #319).
    static func takeLockDir(_ path: String) -> Int32 {
        guard mkdir(path, 0o700) == 0 else { return errno }
        let fd = open(path + "/owner", O_WRONLY | O_CREAT | O_EXCL, 0o600)
        if fd >= 0 { close(fd); return 0 }
        let code = errno
        // EEXIST: a hook whose mkdir said yes claimed it first; it is that hook's to release.
        if code == EEXIST { return EEXIST }
        rmdir(path)
        return code
    }

    /// Removes the stale lock directory `path` (the caller has checked its age): its owner file only
    /// when that file is itself older than `allowLockStale`, then the directory with rmdir. CHE-876:
    /// a lock left without an owner file (a crash between the mkdir and the claim) can be claimed
    /// between the age check and the removal by a hook whose uutils mkdir says yes to the existing
    /// directory (uutils issue 13970), and removing the owner file unconditionally deleted that live
    /// claim. A fresh owner file is left, so rmdir fails and the claim survives; a stale one cannot
    /// be replaced while it exists (O_EXCL), and a claim made after this clearer removed it makes
    /// rmdir fail. Still by path, so the PR #303 limit stands: two clearers that both hold a stale
    /// break lock can interleave so one removes an owner file the other just made.
    /// The Read hook does the same (clear_stale_dir in cheapshot-read.sh). True when removed.
    static func clearStaleLockDir(_ path: String) -> Bool {
        let owner = path + "/owner"
        var st = stat()
        if lstat(owner, &st) == 0 {
            guard Date().timeIntervalSince1970 - TimeInterval(st.st_mtimespec.tv_sec) > allowLockStale else { return false }
            unlink(owner)
        }
        return rmdir(path) == 0
    }

    /// Releases a lock directory taken with `takeLockDir`: the owner file first, then the directory.
    static func dropLockDir(_ path: String) {
        unlink(path + "/owner")
        rmdir(path)
    }

    /// A real directory (lstat, so not a link) whose mtime is older than `allowLockStale`.
    static func isStaleDirectory(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
            && Date().timeIntervalSince1970 - TimeInterval(st.st_mtimespec.tv_sec) > allowLockStale
    }

    /// Image types `allow` re-encodes into a metadata-free copy (NOV-117). Anything else must be a
    /// PDF, which is copied as it is. CHE-464: the same names the Read hook gates
    /// (`cheapshot-read.sh`), every one an image type ImageIO decodes, so an allowed AVIF, JPEG
    /// 2000 or camera raw gets the stripped copy too instead of a plain entry the hook refuses.
    static let strippedExtensions: Set<String> = [
        "png", "jpg", "jpeg", "jpe", "webp", "gif", "heic", "heif", "heics", "hif", "avif", "jxl",
        "jp2", "j2k", "tif", "tiff", "bmp", "ico", "icns", "psd", "tga", "exr",
        "dng", "cr2", "cr3", "nef", "nrw", "arw", "orf", "ori", "rw2", "raf", "pef", "srw",
        "jpf", "jpx", "j2c", "heifs", "avci", "mpo", "pbm", "pgm", "ppm", "hdr", "sgi", "pict", "qtif",
        "crw", "sr2", "srf", "3fr", "erf", "mrw", "dcr", "mos", "iiq", "rwl",
        "dib", "dds", "ktx", "ktx2", "astc", "atx", "pvr", "dcm", "dicom", "pfm", "pct", "pic",
        "fff", "dxo", "nefx", "axr", "raw",
    ]

    static func runAllow(path: String, io: CLIIO) -> Int32 {
        // #290 item 3: allow is a person's decision. An agent's shell tool has no terminal on stdin,
        // so a model steered by text it read cannot approve its own raw access this way. Not a hard
        // wall: anything running as the user can still fake a terminal (script(1)) or write the file.
        guard io.isInteractive else {
            io.err("cheapshot: allow must be run by a person in a terminal (needs a foreground terminal on stdin and stdout)\n")
            return 2
        }
        // The entry carries the hash of a private copy made now, and the hook shows a checked copy of
        // that copy, so the agent gets the file the person approved whatever is at the path by then.
        let isImage = strippedExtensions.contains((path as NSString).pathExtension.lowercased())
        // NOV-117: an image the person approves still must not carry its GPS position, camera
        // make and model or capture time to the model. Write the pixels (upright, re-encoded as
        // PNG, no metadata) to a scratch copy and allow the original path with that copy and its
        // SHA-256. The hook then points the Read at a fresh copy of the copy (`updatedInput`),
        // so the agent asks for the original and gets the stripped pixels. If the copy cannot be
        // made, nothing is allowed: never fall back to the raw file.
        let copied: Data, shown: String
        do {
            if isImage {
                let s = try Masker.strippedPNG(path: absolutePath(path))
                let frames = s.frames > 1 ? ", first frame of \(s.frames) only" : ""
                copied = s.data
                shown = "a copy, pixels re-encoded as an 8-bit sRGB PNG (\(s.width)x\(s.height), upright\(frames), no location, camera or date metadata)"
            } else {
                copied = try Redact.pdfBytes(path: absolutePath(path))
                shown = "a copy of the whole PDF as it is now, its metadata included"
            }
        } catch {
            var hint = ""
            if case Redact.PDFFailure.notPDF = error { hint = ". Give an image by a name that ends in its type, such as .png" }
            io.err("cheapshot: allow: \(error); nothing was allowed\(hint)\n"); return 1
        }
        // PR #327 Astra review: the copy goes in <home>/grants/allowed, beside the allow file every
        // $TMPDIR shares (CHE-798), never under $TMPDIR: a Read hook running with another $TMPDIR
        // spends or expires the entry and must find the copy inside the one root it deletes from.
        // The grants folder is checked first (the same check and message as the entry write).
        guard let grants = checkedGrantsFolder(io) else { return 1 }
        let dir = allowedCopyFolder(in: grants)
        let dest = dir.appendingPathComponent(copyName(for: path, tag: "allowed", ext: isImage ? "png" : "pdf"))
        // The copy is the person's unredacted file: a private folder, a 0600 file, and stale
        // copies from earlier allows (used, or never used and expired) are swept first. The
        // hook also deletes a copy once it uses its entry or finds it expired; the copy of an entry
        // dropped for a missing seal stays until this sweep in a later allow.
        if let why = ensurePrivateDir(dir) { io.err("cheapshot: allow: \(why); nothing was allowed\n"); return 1 }
        sweepStale(in: dir, olderThan: TimeInterval(allowSeconds + 60))
        if let why = writePrivateFile(copied, to: dest) {
            io.err("cheapshot: allow: cannot write \(dest.path): \(why); nothing was allowed\n"); return 1
        }
        let digest = SHA256.hash(data: copied).map { String(format: "%02x", $0) }.joined()
        guard let absolute = writeAllowEntry(path, io, sha256: digest, copy: dest.path) else {
            try? FileManager.default.removeItem(at: dest)
            return 1
        }
        io.out("cheapshot: allowed \(absolute) for 5 minutes\n")
        io.out("cheapshot: the agent sees \(shown): \(dest.path)\n")
        return 0
    }

    /// Creates `dir` with mode 0700, or checks an existing one: it must be a real directory (not
    /// a symlink, checked with lstat), owned by this user, mode 0700. Anything else is refused
    /// rather than repaired, since another user or a planted link may own it. nil means ready.
    static func ensurePrivateDir(_ dir: URL) -> String? {
        var st = stat()
        if lstat(dir.path, &st) != 0 {
            guard errno == ENOENT else { return "cannot check \(dir.path): \(String(cString: strerror(errno)))" }
            // mkdir ignores bits the umask clears, so set the mode again after.
            guard mkdir(dir.path, 0o700) == 0 || errno == EEXIST else {
                return "cannot create \(dir.path): \(String(cString: strerror(errno)))"
            }
            guard lstat(dir.path, &st) == 0 else { return "cannot check \(dir.path)" }
            if (st.st_mode & S_IFMT) == S_IFDIR, st.st_uid == getuid() { chmod(dir.path, 0o700); st.st_mode = (st.st_mode & S_IFMT) | 0o700 }
        }
        guard (st.st_mode & S_IFMT) == S_IFDIR else { return "\(dir.path) is not a plain directory (a symlink or a file)" }
        guard st.st_uid == getuid() else { return "\(dir.path) belongs to another user" }
        // A looser folder this user owns is refused, not repaired, but the message gives the fix.
        guard (st.st_mode & 0o777) == 0o700 else {
            // Single-quoted for the shell, so a TMPDIR with spaces still pastes as one argument.
            let quoted = "'" + dir.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
            return "\(dir.path) has mode \(String(st.st_mode & 0o777, radix: 8)), not 700; to fix it, run: chmod 700 \(quoted)"
        }
        return nil
    }

    /// The flags `writePrivateFile` opens with. O_EXCL refuses an existing file and O_NOFOLLOW a
    /// symlink. Through `open` the two overlap (O_CREAT|O_EXCL already refuses a symlink at the
    /// path), so PrivateFileFlagsTests checks each flag here on its own.
    static let privateFileFlags: Int32 = O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW

    /// Writes `data` to a new file with mode 0600. O_EXCL refuses an existing file and O_NOFOLLOW
    /// a symlink, so nothing already there is overwritten or followed. nil means written.
    static func writePrivateFile(_ data: Data, to url: URL) -> String? {
        // Must open with privateFileFlags, never inline flags: PrivateFileFlagsTests checks that
        // constant, and no test through this function can tell O_NOFOLLOW from O_EXCL.
        let fd = open(url.path, privateFileFlags, 0o600)
        guard fd >= 0 else { return String(cString: strerror(errno)) }
        let written = data.withUnsafeBytes { write(fd, $0.baseAddress, data.count) }
        close(fd)
        guard written == data.count else { unlink(url.path); return "short write" }
        return nil
    }

    /// Deletes regular files in `dir` last changed more than `age` seconds ago. attributesOfItem
    /// reads the entry itself (lstat), so symlinks and directories are skipped, never followed.
    static func sweepStale(in dir: URL, olderThan age: TimeInterval) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return }
        let cutoff = Date().addingTimeInterval(-age)
        for name in names {
            let p = dir.appendingPathComponent(name).path
            guard let a = try? fm.attributesOfItem(atPath: p), a[.type] as? FileAttributeType == .typeRegular,
                  let m = a[.modificationDate] as? Date, m < cutoff else { continue }
            // unlink, not removeItem: if the entry was swapped for a directory after the check,
            // unlink fails instead of deleting a tree, and a symlink is removed, never followed.
            unlink(p)
        }
    }

    /// Absolute, standardised form of `path`, the form the hook compares against.
    static func absolutePath(_ path: String) -> String {
        let cwd = FileManager.default.currentDirectoryPath
        return ((path.hasPrefix("/") ? path : cwd + "/" + path) as NSString).standardizingPath
    }

    /// CHE-798 review: an agent's sandboxed shell cannot write the grants folder, which is the
    /// point of it, so `allow` or `mask` run there fails with EPERM or EACCES. The error says so,
    /// and why the folder must not be made writable for the sandbox. Empty for any other errno.
    static func sandboxHint(_ code: Int32) -> String {
        guard code == EPERM || code == EACCES else { return "" }
        return ". If an agent ran this in a sandboxed shell, that is expected: the sandbox cannot write the grants folder. Run the command in your own terminal. Do not add the folder to the sandbox's writable paths: that would let the agent write its own grants again"
    }

    /// The grants folder, checked and created when missing, or nil after printing why nothing can
    /// be allowed. Shared by `writeAllowEntry` and `runAllow`, which checks it before it writes
    /// the stripped copy into its `allowed` subfolder (PR #327 Astra review), so both refuse
    /// with the same message.
    static func checkedGrantsFolder(_ io: CLIIO) -> URL? {
        // CHE-798 review: a relative CHEAPSHOT_HOME would put the grants folder under whatever
        // folder this runs in, and the hooks resolve it against theirs and refuse it, so the two
        // could never agree. Refused: no grant is written anywhere.
        if let h = io.environment["CHEAPSHOT_HOME"], !h.isEmpty, !h.hasPrefix("/") {
            io.err("cheapshot: CHEAPSHOT_HOME (\(h)) is not an absolute path, so there is no grants folder; nothing was allowed. Set it to an absolute path, or unset it.\n")
            return nil
        }
        // CHE-798: the grants folder must be a plain 0700 directory this user owns (created so
        // when missing), the check the tickets folder gets. Anything else allows nothing: there
        // is no fallback to $TMPDIR, and the hooks refuse such a folder too.
        let folder = grantsFolder(io)
        if let problem = PrivateFolder.ensure(folder) {
            let fix: String
            if case .wrongMode = problem {
                let quoted = "'" + folder.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
                fix = "; to fix it, run: chmod 700 \(quoted)"
            } else { fix = "" }
            var hint = ""
            switch problem {
            case .cannotCreate(let e), .cannotCheck(let e): hint = sandboxHint(e)
            default: break
            }
            io.err("cheapshot: the grants folder \(folder.path) \(problem.message)\(fix); nothing was allowed\(hint)\n")
            return nil
        }
        return folder
    }

    /// Adds one allow line for `path` and returns the absolute path it wrote, or nil after
    /// printing why it could not. Shared by `allow` (a person, raw pixels) and `mask` (the masked
    /// copy only, which needs no person: the risky lines are already painted over).
    /// `sha256`, when given (mask), is written as a third field: the hook then honours the entry
    /// only while the file is not a symlink and still hashes to it, so swapping the masked copy
    /// for another file after `mask` does not unlock raw pixels (PR #18 review).
    /// `copy`, when given (allow, NOV-117), is a fourth field: the copy the hook shows in place of
    /// `path`; `sha256` is then the copy's hash, not the original's.
    /// `lockWait` is how long to wait for the allow-file lock (`allowLockWait`); tests pass less.
    /// `lockPath` replaces the lock's path (`allowLockPath`), only so a test can make its mkdir fail.
    /// `writeBytes` is the write(2) the new file goes through; tests pass one that writes short.
    static func writeAllowEntry(_ path: String, _ io: CLIIO, sha256: String? = nil, copy: String? = nil,
                                lockWait: TimeInterval = allowLockWait, lockPath: String? = nil,
                                writeBytes: (Int32, UnsafeRawPointer?, Int) -> Int = { write($0, $1, $2) }) -> String? {
        let absolute = absolutePath(path)
        // A newline, CR or tab in the path would let one call forge extra allow lines (for
        // example a far-future entry for another file with no hash). Refuse any control
        // character (PR #18 second review), and a bidi override, stray tag character or variation
        // selector (CHE-348), with the set redact uses for names, so a path redact or mask accepts is allowed too (CHE-349).
        let hasControl = { (s: String) in OutputNaming.containsRefusedCharacter(s) }
        guard !hasControl(absolute), !hasControl(copy ?? "") else {
            io.err("cheapshot: refusing to allow a path with a control character, bidi override, tag character or variation selector in it\n"); return nil
        }
        let expiry = Int(Date().timeIntervalSince1970) + allowSeconds
        // "<expiry>\t<path>[\t<sha256>[\t<copy>]]"
        let fields = [String(expiry), absolute] + (sha256.map { [$0] } ?? []) + (copy.map { [$0] } ?? [])
        let line = Data((fields.joined(separator: "\t") + "\n").utf8)
        guard checkedGrantsFolder(io) != nil else { return nil }
        let url = allowFile(io)
        // CHE-799: write only while holding the lock the hooks take for their read and rewrite,
        // so a hook's rewrite cannot drop this line. Busy means nothing is allowed (fail closed).
        let lock = lockPath ?? allowLockPath(io)
        switch acquireAllowLock(lock, wait: lockWait) {
        case .acquired: break
        case .busy:
            io.err("cheapshot: the allow file \(url.path) is busy (another cheapshot is reading it); nothing was allowed. Run the command again.\n")
            return nil
        case .failed(let code):
            io.err("cheapshot: cannot lock \(url.path): \(String(cString: strerror(code))); nothing was allowed\(sandboxHint(code))\n")
            return nil
        }
        defer { dropLockDir(lock) }
        // PR #319 Astra review: never append in place. A write cut short just before its newline
        // left the record's prefix in the file after this said it failed, and the next append was
        // glued onto it. The whole new file (the complete records already there, then this one) is
        // written to a temp file next to it, and renamed over it only once every write succeeded,
        // so the allow file is either the old one or the new one, never a partial record.
        guard var contents = readCompleteAllowRecords(url, io) else { return nil }
        contents.append(line)
        // mkstemp makes the file with mode 0600 and O_EXCL, in the same folder, so the rename is atomic.
        var template = Array((url.path + ".XXXXXX").utf8CString)
        let tfd = template.withUnsafeMutableBufferPointer { mkstemp($0.baseAddress!) }
        guard tfd >= 0 else {
            let code = errno
            io.err("cheapshot: cannot create a temp file next to \(url.path): \(String(cString: strerror(code))); nothing was allowed\(sandboxHint(code))\n")
            return nil
        }
        let temp = template.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        let written = contents.withUnsafeBytes { writeBytes(tfd, $0.baseAddress, contents.count) }
        // Sealed before the rename (Seal): the hooks use only an allow file whose bytes match its seal.
        let sealed = written == contents.count ? Seal.set(fd: tfd, data: contents) : 0
        let closed = close(tfd)
        guard written == contents.count, closed == 0 else {
            unlink(temp)
            io.err("cheapshot: short write to \(url.path)\n")
            return nil
        }
        guard sealed == 0 else {
            unlink(temp)
            io.err("cheapshot: cannot seal \(url.path): \(String(cString: strerror(sealed))); nothing was allowed\n")
            return nil
        }
        guard rename(temp, url.path) == 0 else {
            let why = String(cString: strerror(errno))
            unlink(temp)
            io.err("cheapshot: cannot replace \(url.path): \(why); nothing was allowed\n")
            return nil
        }
        return absolute
    }

    /// The allow file's complete records (each line up to and including its newline), for
    /// `writeAllowEntry` to copy into the new file. A missing file has none. A last line with no
    /// newline is a write that was cut short: it is dropped, not finished, as the Read hook ignores
    /// it (PR #319 Astra review). Opened with O_NOFOLLOW, so a symlink at the allow path is refused
    /// rather than read (the rename would replace the link, but its target's records are not ours),
    /// and O_NONBLOCK, so a FIFO planted there cannot hang the open. Anything but a regular file
    /// fails closed. nil means a line saying why was printed. A file whose bytes do not match its
    /// seal (Seal) has no records: they are left out of the new file, never sealed into it, and a
    /// line says how many that had not expired were dropped.
    static func readCompleteAllowRecords(_ url: URL, _ io: CLIIO) -> Data? {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else {
            let code = errno
            if code == ENOENT { return Data() }
            io.err("cheapshot: cannot open \(url.path): \(String(cString: strerror(code)))\(sandboxHint(code))\n")
            return nil
        }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0 else {
            io.err("cheapshot: cannot open \(url.path): \(String(cString: strerror(errno)))\n")
            return nil
        }
        guard (st.st_mode & S_IFMT) == S_IFREG else {
            // A directory gets the message `open` gave before this read (EISDIR), which tests pin.
            let why = (st.st_mode & S_IFMT) == S_IFDIR ? String(cString: strerror(EISDIR)) : "not a regular file"
            io.err("cheapshot: cannot open \(url.path): \(why)\n")
            return nil
        }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let n = read(fd, &buffer, buffer.count)
            if n > 0 { data.append(buffer, count: n); continue }
            if n == 0 { break }
            if errno == EINTR { continue }
            io.err("cheapshot: cannot read \(url.path): \(String(cString: strerror(errno))); nothing was allowed\n")
            return nil
        }
        let complete = data.lastIndex(of: UInt8(ascii: "\n")).map { Data(data[...$0]) } ?? Data()
        guard Seal.matches(fd: fd, path: url.path, data: data) else {
            let now = Int(Date().timeIntervalSince1970)
            let live = complete.split(separator: UInt8(ascii: "\n")).filter {
                let expiry = $0.prefix { $0 != UInt8(ascii: "\t") }
                return (Int(String(decoding: expiry, as: UTF8.self)) ?? 0) >= now
            }.count
            if live > 0 {
                let why = Seal.hasSidecar(url.path)
                    ? "the disk holding \(url.deletingLastPathComponent().path) keeps file attributes as separate files, so approvals cannot be checked there. Keep the cheapshot folder on a Mac-formatted disk"
                    : "the allow file does not match its seal. A plugin older than this cheapshot leaves it that way: update the plugin"
                io.err("cheapshot: \(live) earlier approval\(live == 1 ? " was" : "s were") dropped, because \(why), then run the command again for any other file you had approved.\n")
            }
            return Data()
        }
        return complete
    }

    // MARK: - mask

    /// Where a mask goes when --out is not given: <home>/cheapshot-masked/<name>-masked-<time>-<rand>.png,
    /// home being the ledger's folder ($CHEAPSHOT_HOME, else ~/Library/Application Support/cheapshot).
    /// Never next to the source, so a screenshot folder does not fill with copies, and never the
    /// source itself. CHE-916: it was $TMPDIR/cheapshot-masked, which a sandboxed agent shell can
    /// write, so it could swap the copy around the ticket check. The folder keeps its name, which
    /// the Read hook matches on (`*/cheapshot-masked/*`).
    /// `tag` is "unredacted" for a #pixels copy made while redaction is off, so its name never says masked.
    static func defaultMaskURL(for path: String, tag: String = "masked", _ io: CLIIO) -> URL {
        Ledger.resolveURL(environment: io.environment, home: io.home)
            .deletingLastPathComponent()
            .appendingPathComponent("cheapshot-masked", isDirectory: true)
            .appendingPathComponent(copyName(for: path, tag: tag))
    }

    /// Mask runs sweep the default folder of copies older than this before writing a new one
    /// (CS-18): an hour covers the five-minute allow window several times over, and keeps
    /// <home>/cheapshot-masked from filling with copies no entry will ever use again.
    static let maskSweepAge: TimeInterval = 3600

    /// $TMPDIR/<folder>/<name>-<tag>-<time>-<rand>.png. Nothing writes here any more: the masked
    /// copy moved to the cheapshot home (`defaultMaskURL`, CHE-916), and the stripped copy `allow`
    /// writes for an image (NOV-117) lives in `allowedCopyFolder` (PR #327 Astra review); both use
    /// `copyName`. Kept for ScratchPathTests.
    static func scratchURL(for path: String, folder: String, tag: String, _ io: CLIIO) -> URL {
        let tmp = io.environment["TMPDIR"].flatMap { $0.isEmpty ? nil : $0 } ?? "/tmp"
        return URL(fileURLWithPath: tmp).appendingPathComponent(folder).appendingPathComponent(copyName(for: path, tag: tag))
    }

    /// The folder `allow` writes its copy to: <grants folder>/allowed. The Read
    /// hook deletes a spent or expired entry's copy only when it is a regular file directly in
    /// this folder, whatever $TMPDIR the hook runs with (PR #327 Astra review).
    static func allowedCopyFolder(in grants: URL) -> URL { grants.appendingPathComponent("allowed") }

    /// <name>-<tag>-<time>-<rand>.<ext> for a copy of `path`.
    static func copyName(for path: String, tag: String, ext: String = "png") -> String {
        // Keep the name readable but shell-friendly: macOS screenshot names carry spaces and U+202F.
        let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let safe = String(stem.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || "-_.".unicodeScalars.contains($0) ? Character($0) : "_" }.prefix(60))
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let rand = String(UInt32.random(in: 0...UInt32.max), radix: 16)
        return "\(safe)-\(tag)-\(f.string(from: Date()))-\(rand).\(ext)"
    }

    /// Why a masked copy could not be made: the message `mask` prints after "cheapshot: ".
    struct MaskFailure: Error, Equatable {
        let message: String
        /// CHE-837: the masker refused because Vision misread its check page (`Masker.Failure.visionDegraded`).
        var visionDegraded = false
        /// CHE-837: a check page request did not answer in time (`Masker.Failure.checkTimedOut`).
        var checkTimedOut = false
    }

    /// The first half of `mask`, shared with `prompt-pixels`: the file checks, the decode and the
    /// mask itself. Writes nothing, so a caller decides where the copy goes and what it unlocks.
    static func computeMask(path: String, redactor: Redactor, minConfidence: Float) -> Result<MaskResult, MaskFailure> {
        loadForMask(path: path).flatMap { image in
            do { return .success(try maskForFile(image, redactor, minConfidence)) }
            catch let f as Masker.Failure {
                return .failure(MaskFailure(message: "\(f)", visionDegraded: f.visionDegraded, checkTimedOut: f.checkTimedOut))
            } catch { return .failure(MaskFailure(message: "\(error)")) }
        }
    }

    /// The file checks and the decode of `computeMask`, without the mask.
    static func loadForMask(path: String) -> Result<CGImage, MaskFailure> {
        guard FileManager.default.fileExists(atPath: path) else { return .failure(MaskFailure(message: "no such file \(path)")) }
        // A link is typed by what it points at (CHE-253's rule, shared with the read path), so
        // `shot.png -> doc.pdf` is a PDF; the path's own `.pdf` name is refused too.
        let notPDF = MaskFailure(message: "mask works on images, not PDFs: \(path)")
        guard (path as NSString).pathExtension.lowercased() != "pdf", Pipeline.kind(ofPath: path) != .pdf else {
            return .failure(notPDF)
        }
        // The read path's decode (CHE-65), so mask reads the pixels a plain read would. A PDF
        // with no `.pdf` name anywhere (renamed, hardlinked, or a link to an extensionless
        // file) is refused by its bytes, from the image source the decode uses (CHE-802).
        switch ImageLoader.decodeFileRefusingPDF(path: path) {
        case .pdf: return .failure(notPDF)
        case .unreadable: return .failure(MaskFailure(message: "cannot read image \(path)"))
        case .image(let image, _): return .success(image)
        }
    }

    /// The second half of `mask`, shared with `prompt-pixels`: writes the PNG `encode` returns to
    /// `dest` (mode 0600, never over an existing file or through a symlink) and returns its
    /// SHA-256. With `explicitOut` false, `dest` is in the default folder, which is checked and
    /// swept first. It writes no allow entry and no ticket: each caller adds its own.
    static func writeMaskedCopy(_ encode: () throws -> Data, to dest: URL, explicitOut: Bool) -> Result<String, MaskFailure> {
        // CS-18: the default folder's stale copies go before a new one lands. Only that folder
        // is ever swept; an explicit --out directory is the caller's, and is left alone.
        // ensurePrivateDir first: a symlink planted at <home>/cheapshot-masked (or a folder
        // another user owns) is refused, so the sweep can never list and delete files elsewhere.
        let dir = dest.deletingLastPathComponent()
        if !explicitOut {
            // ensurePrivateDir makes only the last folder; a missing cheapshot home is created
            // first (mode 0700, as the ledger's folder is on a first run).
            try? FileManager.default.createDirectory(at: dir.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o700])
            if let why = ensurePrivateDir(dir) { return .failure(MaskFailure(message: why)) }
            sweepStale(in: dir, olderThan: maskSweepAge)
        }
        do {
            if explicitOut {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
            }
            let png = try encode()
            // writePrivateFile: mode 0600, O_EXCL refuses an existing file (the source, or
            // anything already at --out) and O_NOFOLLOW a symlink, so nothing is overwritten.
            if let why = writePrivateFile(png, to: dest) {
                return .failure(MaskFailure(message: "cannot write \(dest.path): \(why)"))
            }
            return .success(SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined())
        } catch { return .failure(MaskFailure(message: "cannot write \(dest.path): \(error.localizedDescription)")) }
    }

    static func runMask(_ opts: Options, path: String, out: String?, redactor: Redactor, io: CLIIO) -> Int32 {
        func fail(_ message: String) -> Int32 {
            if opts.json { _ = emit(["version": cheapshotVersion, "file": path, "error": message], io) }
            io.err("cheapshot: \(message)\n")
            return 1
        }
        let result: MaskResult
        switch computeMask(path: path, redactor: redactor, minConfidence: opts.minConfidence) {
        case .success(let r): result = r
        case .failure(let f): return fail(f.message)
        }

        let dest = out.map { URL(fileURLWithPath: absolutePath($0)) } ?? defaultMaskURL(for: path, io)
        guard dest.standardizedFileURL.path != URL(fileURLWithPath: absolutePath(path)).standardizedFileURL.path else {
            return fail("--out is the source image; mask never overwrites it")
        }
        let digest: String
        switch writeMaskedCopy({ try Masker.pngData(result.image) }, to: dest, explicitOut: out != nil) {
        case .success(let d): digest = d
        case .failure(let f): return fail(f.message)
        }

        // The same one-shot, five-minute entry `cheapshot allow` writes, for the masked copy only.
        // If the allow line cannot be written, remove the copy so no orphan is left behind, and
        // report through fail() so a --json caller still gets its error object.
        guard let allowed = writeAllowEntry(dest.path, io, sha256: digest) else {
            try? FileManager.default.removeItem(at: dest)
            return fail("could not allow the masked copy; removed \(dest.path)")
        }
        writeTerminalTicket(original: path, copy: dest.path, rulesIgnoredKeys: opts.rulesMark?.ignoredKeys.count, io: io)

        let redacted = result.boxes.filter { $0.reason == .redacted }.count
        let low = result.boxes.count - redacted
        if opts.json {
            let boxes = maskBoxesJSON(result.boxes, width: result.image.width, height: result.image.height)
            var object: [String: Any] = ["version": cheapshotVersion, "file": path, "masked": allowed, "boxes": boxes,
                                         "box_count": result.boxes.count, "redactions": result.report.counts,
                                         "width": result.image.width, "height": result.image.height,
                                         "rounds": result.rounds, "allowed_seconds": allowSeconds]
            if let mark = opts.rulesMark { object["rules"] = mark.json }
            guard emit(object, io) else { return 1 }
        } else {
            let counts = result.report.counts.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ", ")
            io.out("masked: \(allowed)\n")
            io.out("boxes: \(result.boxes.count) (\(redacted) redacted, \(low) low-confidence)\n")
            io.out("redactions: \(counts.isEmpty ? "none" : counts)\n")
            io.out("cheapshot: allowed the masked copy for 5 minutes; Read the path above. Text Vision did not see is not masked.\n")
        }
        return 0
    }

    /// `#pixels` (PR 2): a person who runs `cheapshot mask` in a foreground terminal (the test
    /// `allow` uses) gets a one-time ticket for the copy too, with no session, so a view hook can
    /// show it once. An agent's shell is not a foreground terminal and gets none. Off with
    /// CHEAPSHOT_NO_PIXELS=1. A ticket that cannot be written never fails the mask: stderr only.
    /// rulesIgnoredKeys (CHE-821) goes on the ticket, so the redeem's `masked` line keeps the mark.
    static func writeTerminalTicket(original: String, copy: String, rulesIgnoredKeys: Int? = nil, io: CLIIO) {
        guard io.isInteractive, io.environment[PixelsPrompt.offSwitch] != "1" else { return }
        do {
            // The original as given: the store resolves it against the cwd with PixelsPaths, the
            // same lexical way the #pixels prompt finder and the redeem do. absolutePath would
            // run NSString.standardizingPath, which drops a leading /private, so a ticket for
            // /private/tmp/x.png would never match a redeem of that same path.
            try PixelsTicketStore(environment: io.environment, home: io.home)
                .write(original: original, copy: copy, rulesIgnoredKeys: rulesIgnoredKeys)
        } catch {
            io.err("cheapshot: mask: no #pixels ticket was written (\(PromptPixels.describe(error))); the masked copy is still allowed\n")
        }
    }

    // MARK: - --text

    static func runText(_ opts: Options, path: String, redactor: Redactor?, io: CLIIO) -> Int32 {
        // --pages prices a PDF's pages only: on any other cost file it is a usage error before
        // anything is read, as for a file read (runImages). Without --cost-of, --text ignores
        // --pages, as it always has.
        if opts.pages != nil, let c = opts.costOf, Pipeline.kind(ofPath: c) != .pdf {
            io.err("cheapshot: --pages applies to PDF input only, not \(c)\ntry: cheapshot --help\n")
            return 2
        }
        let raw: String
        if path == "-", let readData = io.readStdinData {
            // Stdin decodes like a file (CHE-357): UTF-16 with a mark no longer reads as "".
            // A read error (closed stdin, a directory on stdin) fails the same way as bad bytes.
            let data = try? readData()
            guard let s = data.flatMap(Pipeline.decodeText) else {
                if opts.json { _ = emit(payload([["file": path, "error": "cannot read"]], imageTokens: 0, textTokens: 0, rules: opts.rulesMark, redacted: opts.redact, switchedOff: opts.switchedOff), io) }
                io.err(data == nil ? "cheapshot: cannot read stdin\n"
                                   : "cheapshot: cannot read stdin: expected NUL-free UTF-8 or UTF-16 with a byte order mark\n")
                return 1
            }
            raw = s
        } else if path == "-" {
            // An embedder's String reader gets the same NUL refusal as the byte reader (CHE-480).
            let s = io.readStdin()
            guard !s.unicodeScalars.contains("\u{0}") else {
                if opts.json { _ = emit(payload([["file": path, "error": "cannot read"]], imageTokens: 0, textTokens: 0, rules: opts.rulesMark, redacted: opts.redact, switchedOff: opts.switchedOff), io) }
                io.err("cheapshot: cannot read stdin: expected NUL-free UTF-8 or UTF-16 with a byte order mark\n")
                return 1
            }
            raw = s
        } else {
            // A file decodes like the file lane's: NUL-free UTF-8, or UTF-16 with a mark (CHE-255,
            // CHE-480).
            let data = FileManager.default.contents(atPath: path)
            guard let s = data.flatMap(Pipeline.decodeText) else {
                if opts.json { _ = emit(payload([["file": path, "error": "cannot read"]], imageTokens: 0, textTokens: 0, rules: opts.rulesMark, redacted: opts.redact, switchedOff: opts.switchedOff), io) }
                io.err(data == nil ? "cheapshot: cannot read \(path)\n"
                                   : "cheapshot: cannot read \(path): expected NUL-free UTF-8 or UTF-16 with a byte order mark\n")
                return 1
            }
            raw = s
        }
        // A named RTF, HTML or XML file has its decoded text redacted too (CHE-254). Stdin has
        // no name, so it reads as plain text.
        let markup = path == "-" ? nil : Pipeline.markupFormat(ofPath: path)
        let read = Pipeline.readText(raw, redaction: redaction(redactor), markup: markup)
        let (text, report, tt) = (read.text, read.report, read.textTokens)
        // --cost-of: what the file the text came from would have cost to send as it is
        // (no render, no OCR). A cost that cannot be given never holds back the redacted
        // text: the text is still printed, no ledger line is written, stderr says why, exit 3. Exit 1
        // keeps meaning "no redacted text was printed", so a caller can branch on the code alone.
        var cost: Pipeline.ImageCost? = nil
        var costError: String? = nil
        if let c = opts.costOf {
            do { cost = try Pipeline.imageCost(ofPath: c, pages: opts.pages) }
            catch { costError = "\(error)" }
        }
        // No text (empty or whitespace only: a pdftotext that failed, a scanned PDF's form
        // feeds) is no saving, since the model got nothing to read, so no line is written and
        // the run warns and exits 3 like any cost it cannot give, and neither --stats nor
        // --json shows a saving for it. With --no-ledger no line was coming anyway, so an
        // empty run there is a plain size query: it shows the cost and exits 0.
        if cost != nil, costError == nil, !opts.noLedger,
           text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            costError = "no text to set against it"
        }
        // Only a cost that stands is shown: image tokens beside a cost_error would read as a saving.
        let it = costError == nil ? (cost?.imageTokens ?? 0) : 0
        if opts.json {
            var entry: [String: Any] = ["file": path, "text": text, "redactions": report.counts,
                                        "image_tokens": it, "text_tokens": tt]
            if let costError { entry["cost_error"] = costError }
            guard emit(payload([entry], imageTokens: it, textTokens: tt, rules: opts.rulesMark, redacted: opts.redact, switchedOff: opts.switchedOff), io) else { return 1 }
        } else {
            io.out(text + "\n")
        }
        if let c = opts.costOf, let costError {
            io.err("cheapshot: warning: --cost-of \(c): \(costError); no ledger line written\n")
        }
        if let cost, costError == nil {
            // The same numbers the --stats line below prints. text_tokens is Tokens.text of the
            // exact redacted text printed above (about four characters per token, an estimate).
            record(LedgerEntry(mode: cost.mode, inputs: 1, imageTokens: cost.imageTokens, textTokens: tt,
                               redactions: report.total), opts, io)
        }
        if opts.stats {
            io.err("cheapshot: \(report.total) redaction(s), \(tt) text tokens\n")
            // The savings line a file read prints, so a caller parses one format for every run.
            if let cost, costError == nil {
                io.err(statsLine(inputs: 1, noun: cost.mode == "pdf" ? "pdf(s)" : "image(s)",
                                 imageTokens: cost.imageTokens, textTokens: tt))
            }
        }
        return costError == nil ? 0 : 3
    }

    // MARK: - images

    static func runImages(_ opts: Options, paths: [String], redactor: Redactor?, io: CLIIO) -> Int32 {
        // Only the PDF branch reads --pages; on any other input it was accepted and ignored.
        if opts.pages != nil, let f = paths.first(where: { Pipeline.kind(ofPath: $0) != .pdf }) {
            io.err("cheapshot: --pages applies to PDF input only, not \(f)\ntry: cheapshot --help\n")
            return 2
        }
        var results: [[String: Any]] = []
        // PDFs and images are counted apart: see Pipeline.Totals.
        var pdfs = Pipeline.Totals(), images = Pipeline.Totals()
        var textTokens = 0
        var failed = 0

        for f in paths {
            guard FileManager.default.fileExists(atPath: f) else {
                failed += 1
                results.append(["file": f, "error": "no such file"])
                io.err("cheapshot: no such file \(f)\n")
                continue
            }
            // One dispatcher decides which reader runs (CS-13), so the CLI and the apps cannot
            // pick different ones. Its rule is the one this lane has always used: a .pdf name is
            // a PDF, a text name is text (new in CS-13), and anything else goes to the image
            // decoder, which reads the bytes.
            let kind = Pipeline.kind(ofPath: f)
            let read: Pipeline.ReadResult
            do {
                read = try Pipeline.read(path: f, redaction: redaction(redactor), minConfidence: opts.minConfidence,
                                         pages: opts.pages, forceOCR: opts.forceOCR, textFiles: opts.textFiles)
            } catch Pipeline.ReadError.unreadableImage, Pipeline.ReadError.unknownType {
                // An unknown name that is not an image either fails the way it always has here:
                // as an image the decoder could not open.
                failed += 1
                results.append(["file": f, "error": "\(Pipeline.ReadError.unreadableImage)"])
                io.err("cheapshot: cannot read \(f)\n")
                continue
            } catch {
                failed += 1
                results.append(["file": f, "error": "\(error)"])
                // A PDF's error has always been printed alone, an image's after the file name.
                if kind == .pdf { io.err("cheapshot: \(error)\n") } else { io.err("cheapshot: \(f): \(error)\n") }
                continue
            }
            switch read {
            case .pdf(let read):
                let doc = read.document
                pdfs.add(imageTokens: read.imageTokens, textTokens: read.textTokens, redactions: read.report.total)
                var entry = pdfEntry(read, file: f)
                entry["source"] = ["path": doc.path, "sha256": doc.sha256, "pages": doc.pageCount]
                results.append(entry)
                if !opts.json {
                    if paths.count > 1 { io.out("== \((f as NSString).lastPathComponent)\n") }
                    io.out(read.text + "\n")
                }
            case .image(let read):
                if read.retried && read.status == .empty {
                    io.err("cheapshot: \(f): no text found after a retry (a likely OCR failure)\n")
                }
                images.add(imageTokens: read.imageTokens, textTokens: read.textTokens, redactions: read.report.total)
                results.append(imageEntry(read, file: f))
                if !opts.json {
                    if paths.count > 1 { io.out("== \((f as NSString).lastPathComponent)\n") }
                    io.out(read.text + "\n")
                }
            case .text(let read):
                // The shape a --text run gives, so a caller sees one text result either way.
                // Text has no ledger mode, so it adds no ledger line, as --text adds none.
                textTokens += read.textTokens
                results.append(["file": f, "text": read.text, "redactions": read.report.counts,
                                "image_tokens": 0, "text_tokens": read.textTokens])
                if !opts.json {
                    if paths.count > 1 { io.out("== \((f as NSString).lastPathComponent)\n") }
                    io.out(read.text + "\n")
                }
            }
        }

        let totalImage = pdfs.imageTokens + images.imageTokens
        let totalText = pdfs.textTokens + images.textTokens + textTokens
        if opts.json, !emit(payload(results, imageTokens: totalImage, textTokens: totalText, rules: opts.rulesMark, redacted: opts.redact, switchedOff: opts.switchedOff), io) { return 1 }
        let ok = paths.count - failed
        // One line per kind present, so a PDF run never reports itself as measured image savings.
        for entry in Pipeline.ledgerEntries(pdfs: pdfs, images: images, redacted: opts.redact) { record(entry, opts, io) }
        if opts.stats {
            // From the inputs asked for, not the ones that succeeded, so a PDF run that fails
            // entirely still says pdf(s). A name with no type goes to the image decoder, so it
            // counts as an image, and so does a text name under --no-text-files.
            let kinds = paths.map { p -> Pipeline.InputKind in
                let k = Pipeline.kind(ofPath: p) ?? .image
                return k == .text && !opts.textFiles ? .image : k
            }
            let hasPDF = kinds.contains(.pdf), hasImage = kinds.contains(.image), hasText = kinds.contains(.text)
            let noun: String
            if hasText { noun = (hasPDF || hasImage) ? "input(s)" : "text(s)" }
            else { noun = hasPDF ? (hasImage ? "input(s)" : "pdf(s)") : "image(s)" }
            // The savings are what OCR saved, the same figures the ledger records: a text file has
            // no image cost, so its tokens stay out of both sides.
            io.err(statsLine(inputs: ok, noun: noun, imageTokens: totalImage, textTokens: totalText - textTokens))
        }
        return failed > 0 ? 1 : 0
    }

    /// The JSON result for one image read. Shared by file reads and `--clipboard`, so both give
    /// the same shape (plan 4.3).
    static func imageEntry(_ read: Pipeline.ImageRead, file: String) -> [String: Any] {
        ["file": file, "text": read.text, "redactions": read.report.counts,
         "image_tokens": read.imageTokens, "text_tokens": read.textTokens,
         "lines": lineJSON(alreadyRedacted: read.lines),   // lines already redacted
         // "empty" with "retried": true is a screenshot-like image that still read blank
         // (a likely cold-start OCR failure); "empty" without a retry is a photo or a
         // small image. Callers must not treat the first like the second.
         "ocr_status": read.status.rawValue, "retried": read.retried,
         "screenshot_like": read.screenshotLike,
         // CHE-227: still thin after the retry, so some text was left unread. `retried` alone
         // also covers a retry that then read in full.
         "thin": read.thin]
    }

    /// The JSON result for one PDF read, without the `source` key: a file read puts the PDF's
    /// path, hash and page count there, and `--clipboard` puts where the input came from.
    static func pdfEntry(_ read: Pipeline.PDFRead, file: String) -> [String: Any] {
        ["file": file, "text": read.text, "redactions": read.report.counts,
         "image_tokens": read.imageTokens, "text_tokens": read.textTokens,
         "pages": read.document.pages.map { ["n": $0.n, "lane": $0.lane.rawValue,   // page lines already redacted
                                             "width": $0.width, "height": $0.height,
                                             "lines": lineJSON(alreadyRedacted: $0.lines)] as [String: Any] }]
    }

    /// The masker `mask` runs, swappable so a test can hand it a scripted OCR source (CHE-34,
    /// CHE-64) with no real Vision failure.
    // test seam; swapped and restored by MaskTests
    nonisolated(unsafe) static var maskForFile: (CGImage, Redactor, Float) throws -> MaskResult = {
        try Masker.mask($0, redactor: $1, minConfidence: $2)
    }

    // MARK: - --clipboard

    /// The masker `--clipboard-out` runs, swappable so a test can make it throw each kind of
    /// `Masker.Failure` without a real Vision failure.
    // test seam; swapped and restored by ClipboardOutTests
    nonisolated(unsafe) static var maskForClipboard: (CGImage, Redactor, Float) throws -> MaskResult = {
        try Masker.mask($0, redactor: $1, minConfidence: $2)
    }

    /// `cheapshot --clipboard` (NOV-155): reads the one file copied in Finder, else image bytes from
    /// the clipboard, and prints the redacted text the way a file read does. Never reads
    /// clipboard text, and never prints anything from the clipboard that has not been through the
    /// redactor (not even the copied file's path).
    /// With `--clipboard-out` (CHE-86, CHE-87; Q8 "same type as input") it then puts the result
    /// back as the clipboard's only item: a masked PNG for an image (bytes or a copied image file),
    /// redacted text for a copied PDF. Nothing is written when the read failed or was blank, when
    /// the mask could not be proven, or when the clipboard changed while the read ran.
    /// Exit: 0 text read (and written back, if asked); 1 nothing was written: nothing usable on the
    /// clipboard, an unreadable input, an OCR or masking error, blank text, the clipboard changed,
    /// the `--json` result could not be built, or the write failed (that message says the original
    /// is gone); 3 nothing was written and a retry may work: blank after a retry on a
    /// screenshot-like image (likely a cold start), or a masked copy OCR could not prove safe.
    /// Once the clipboard has been written the run exits 0: an exit code never claims the
    /// clipboard is untouched when it is not.
    static func runClipboard(_ opts: Options, redactor: Redactor?, io: CLIIO) -> Int32 {
        let redaction = CLI.redaction(redactor)
        /// False once a `--json` error envelope could not be emitted (CHE-733: no ledger line then).
        var failureEmitted = true
        func fail(_ message: String, code: Int32 = 1, entry: [String: Any]? = nil) -> Int32 {
            if opts.json {
                var r = entry ?? ["file": "clipboard"]
                r["error"] = message
                let it = r["image_tokens"] as? Int ?? 0, tt = r["text_tokens"] as? Int ?? 0
                failureEmitted = emit(payload([r], imageTokens: it, textTokens: tt, rules: opts.rulesMark, redacted: opts.redact, switchedOff: opts.switchedOff), io)
            }
            io.err("cheapshot: \(message)\n")
            return code
        }
        guard let clip = io.clipboard else { return fail("--clipboard is not supported on this platform") }
        // Read before anything else, and compared again just before a write: a copy the user made
        // while a slow (cold) read ran must never be overwritten (mutation C3).
        let startCount = clip.changeCount

        var pdfs = Pipeline.Totals(), images = Pipeline.Totals()
        let entry: [String: Any]
        let text: String
        var blank: (message: String, code: Int32)? = nil
        /// The upright pixels to mask for `--clipboard-out`, or nil for a PDF (written back as text).
        var maskSource: (() throws -> CGImage)? = nil

        // A file copied in Finder comes first: Finder also puts the file's icon on the clipboard
        // as TIFF, and reading that would OCR the icon instead of the file. The seam already
        // hides the image whenever any file URL is present; two or more copied files are refused
        // here outright (one input per run), so the run never falls back to the icon.
        // Count file items, not resolved URLs: a copied file deleted since still counts, so
        // two copied files with one gone are refused, and one gone file is reported as gone.
        // These are separate pasteboard reads. A copy made between them could pair one
        // clipboard's URLs with another's item count (a false "gone", or a two-file copy let
        // through), so the change count brackets them and a change means try again.
        let countBefore = clip.changeCount
        let fileURLs = clip.readFileURLs()
        let fileItems = clip.fileItemCount
        guard clip.changeCount == countBefore else {
            return fail("the clipboard changed while it was being read; try again")
        }
        if fileItems > 1 || fileURLs.count > 1 {
            return fail("more than one file is copied to the clipboard; copy one file and try again")
        }
        if fileURLs.isEmpty && fileItems == 1 {
            // A file was copied but its reference no longer resolves; the icon stays unread.
            return fail("the file copied to the clipboard can no longer be found (deleted or on an unmounted volume)")
        }
        if let url = fileURLs.first {
            // A file copied in Finder runs through the normal file readers. Its path came from the
            // clipboard, so messages name "the copied file" and never print the path.
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
                return fail("the file copied to the clipboard no longer exists")
            }
            guard !isDir.boolValue else { return fail("the item copied to the clipboard is a folder, not an image or PDF") }
            if Pipeline.kind(ofPath: url.path) == .pdf {
                let read: Pipeline.PDFRead
                do { read = try Pipeline.readPDF(url: url, pages: nil, minConfidence: opts.minConfidence,
                                                 forceOCR: opts.forceOCR, redaction: redaction) }
                catch { return fail("cannot read the PDF copied to the clipboard") }
                pdfs.add(imageTokens: read.imageTokens, textTokens: read.textTokens, redactions: read.report.total)
                var e = pdfEntry(read, file: "clipboard")
                e["source"] = "file_url"
                e["document"] = ["sha256": read.document.sha256, "pages": read.document.pageCount]
                (entry, text) = (e, read.text)
                // `read.text` always carries a `--- page N ---` header per page, so blank means
                // no page produced a line, not an empty string.
                if read.document.pages.allSatisfy({ $0.lines.isEmpty }) {
                    blank = ("no text found in the PDF copied to the clipboard", 1)
                }
            } else {
                let read: Pipeline.ImageRead
                do { read = try Pipeline.readImage(path: url.path, redaction: redaction, minConfidence: opts.minConfidence) }
                catch Pipeline.ReadError.unreadableImage { return fail("cannot read the file copied to the clipboard as an image") }
                catch { return fail("file copied to the clipboard: \(error)") }
                images.add(imageTokens: read.imageTokens, textTokens: read.textTokens, redactions: read.report.total)
                var e = imageEntry(read, file: "clipboard")
                e["source"] = "file_url"
                (entry, text) = (e, read.text)
                // The same decoder the read used (ImageIO, then AppKit), so a file the read could
                // open can be masked too.
                maskSource = {
                    guard let image = ImageLoader.load(path: url.path) else { throw Pipeline.ReadError.unreadableImage }
                    return image
                }
                if read.status == .empty {
                    blank = read.retried
                        ? ("no text found in the file copied to the clipboard after a retry (likely a cold start; try again)", 3)
                        : ("no text found in the file copied to the clipboard", 1)
                }
            }
        } else if let data = clip.readImage() {
            let read: Pipeline.ImageRead
            do { read = try Pipeline.readImage(data: data, redaction: redaction, minConfidence: opts.minConfidence) }
            catch Pipeline.ReadError.unreadableImage { return fail("cannot read the image on the clipboard") }
            catch { return fail("clipboard image: \(error)") }
            images.add(imageTokens: read.imageTokens, textTokens: read.textTokens, redactions: read.report.total)
            var e = imageEntry(read, file: "clipboard")
            e["source"] = "image"
            (entry, text) = (e, read.text)
            maskSource = {
                guard let image = ImageLoader.load(data: data) else { throw Pipeline.ReadError.unreadableImage }
                return image
            }
            if read.status == .empty {
                blank = read.retried
                    ? ("no text found in the clipboard image after a retry (likely a cold start; try again)", 3)
                    : ("no text found in the clipboard image", 1)
            }
        } else {
            return fail("no image on the clipboard (clipboard text is never read; use: pbpaste | cheapshot --text -)")
        }

        // A read happened, so it is recorded the way a file read records it, blank or not. The
        // lines are written only once the run's output is out: a --json emit that fails (CHE-733)
        // must not leave a ledger line for a read no caller saw.
        let ledgerLines = Pipeline.ledgerEntries(pdfs: pdfs, images: images, redacted: opts.redact)
        func writeLedger() { for e in ledgerLines { record(e, opts, io) } }
        /// A failure after the read: the read is still recorded, as before CHE-733. Only a
        /// --json error envelope that cannot be emitted leaves no line.
        func failAfterRead(_ message: String, code: Int32 = 1) -> Int32 {
            let exit = fail(message, code: code, entry: entry)
            if failureEmitted { writeLedger() }
            return exit
        }
        let it = pdfs.imageTokens + images.imageTokens, tt = pdfs.textTokens + images.textTokens
        if opts.stats {
            io.err(statsLine(inputs: 1, noun: pdfs.inputs > 0 ? "pdf(s)" : "image(s)", imageTokens: it, textTokens: tt))
        }
        // Stricter than a file read (plan 4.3): blank text is a failed run, not an empty success,
        // and the clipboard is left exactly as it was (mutation C4). The read is still recorded,
        // blank or not, once the failure is reported.
        if let b = blank { return failAfterRead(b.message, code: b.code) }

        var entryOut = entry
        if opts.clipboardOut {
            let payload: ClipboardPayload
            if let source = maskSource, opts.switchedOff {
                // Redaction switched off: nothing is painted; the copy only loses its metadata.
                do { payload = .png(try Masker.unmaskedPNG(try source())) }
                catch { return failAfterRead("could not make the copy; clipboard left untouched") }
                entryOut["clipboard_out"] = "image"
            } else if let source = maskSource, let redactor {
                // The same masker `cheapshot mask` uses: every redacted or low-confidence line
                // painted black, re-read until clean, and a blank screenshot refused (#29). Every
                // failure leaves the clipboard alone; only an unproven copy exits 3 (see below).
                // Loading and masking fail apart. A load failure is an unreadable input (exit 1),
                // and its error is never printed: for a copied file it could name the path.
                let pixels: CGImage
                do { pixels = try source() }
                catch { return failAfterRead("could not load the clipboard image again to mask it; clipboard left untouched") }
                // Masker errors describe the pixels, never a path (it is handed a CGImage).
                let masked: MaskResult
                do { masked = try maskForClipboard(pixels, redactor, opts.minConfidence) }
                catch let failure as Masker.Failure where failure.visionDegraded {
                    // CHE-837: Vision misread mask's built-in check page, so this read may be
                    // missing rows. Named, so the fix (disk space, restart) is not taken for a cold start.
                    return failAfterRead("could not confirm a safe masked copy: Vision is degraded on this Mac (free disk space or restart, then retry); clipboard left untouched", code: 3)
                } catch let failure as Masker.Failure where failure.checkTimedOut {
                    // CHE-837: a check page request ran out of time or was refused by VisionGate.
                    // Named, so it is not taken for a blank read or a degraded Vision.
                    return failAfterRead("could not confirm a safe masked copy: Vision did not answer a built-in check in time (retry); clipboard left untouched", code: 3)
                } catch let failure as Masker.Failure where failure.kind == .unconfirmed {
                    // The blank-screenshot gate or the max-rounds refusal: OCR could not prove the
                    // copy safe, often a cold start, so exit 3 (try again). Masker's own refusal
                    // text points at `allow`, which has no clipboard twin, so it is not repeated.
                    return failAfterRead("could not confirm a safe masked copy (OCR read blank, perhaps a cold start, or risky text kept showing after masking); clipboard left untouched", code: 3)
                } catch {
                    // A canvas, render or OCR error: not a cold start, so a retry is not promised
                    // (exit 1). The error is safe to print: it describes pixels or Vision, never a path.
                    return failAfterRead("could not make the masked copy (\(error)); clipboard left untouched")
                }
                do { payload = .png(try Masker.pngData(masked.image)) }
                catch { return failAfterRead("could not encode the masked copy; clipboard left untouched") }
                entryOut["clipboard_out"] = "image"
            } else {
                // Only redacted text: `text` came out of the redactor (C1: never the raw read),
                // unless the person switched redaction off.
                payload = .text(text)
                entryOut["clipboard_out"] = "text"
            }
            // Serialize the --json result before the write, not after: once the clipboard is
            // replaced the run must exit 0 (exit 1 means nothing was written), so nothing that
            // can fail is left for after the write. A result that cannot be built stops here.
            var json: String? = nil
            if opts.json {
                do { json = try Output.json(CLI.payload([entryOut], imageTokens: it, textTokens: tt, rules: opts.rulesMark, redacted: opts.redact, switchedOff: opts.switchedOff)) }
                // failAfterRead, like every other failure after the read: the read is recorded only
                // when the error envelope reached the caller (today that envelope fails too).
                catch { return failAfterRead("could not build the --json result (\(error)); clipboard left untouched") }
            }
            guard clip.changeCount == startCount else {
                return failAfterRead("clipboard changed during the read; left untouched")
            }
            // replace clears first, so a failed write has already removed the original: say so.
            guard clip.replace(with: payload) else {
                return failAfterRead("could not write the clipboard; it is now empty and the original is gone (copy it again)")
            }
            let isImage = entryOut["clipboard_out"] as? String == "image"
            let what = opts.switchedOff ? (isImage ? "the image, nothing hidden" : "the text, not redacted")
                                        : (isImage ? "the masked image" : "the redacted text")
            io.err("cheapshot: the clipboard now holds \(what) only (clipboard history and Universal Clipboard may still hold the original)\n")
            // Printing a built string cannot fail, so the exit is 0 from here on, and the ledger
            // line goes down only once the output is out (CHE-733).
            io.out(json ?? (text + "\n"))
            writeLedger()
            return 0
        }
        if opts.json {
            guard emit(payload([entryOut], imageTokens: it, textTokens: tt, rules: opts.rulesMark, redacted: opts.redact, switchedOff: opts.switchedOff), io) else { return 1 }
            writeLedger()
        } else {
            io.out(text + "\n")
            writeLedger()
        }
        return 0
    }

    // MARK: - video

    /// The ffmpeg-backed transcriber the CLI runs with. Tests pass their own to `runVideo` so a
    /// video run needs neither ffmpeg nor a fixture clip.
    static func ffmpegTranscriber(_ opts: Options, _ redactor: Redactor?) -> VideoTranscriber {
        VideoTranscriber(source: FFmpegFrameSource(sceneThreshold: opts.scene, times: opts.frameTimes),
                         dedupe: opts.dedupe,
                         minConfidence: opts.minConfidence, redactor: redactor)
    }

    static func runVideo(_ opts: Options, path: String, redactor: Redactor?, io: CLIIO,
                         transcriber: (Options, Redactor?) -> VideoTranscriber = ffmpegTranscriber) async -> Int32 {
        guard FileManager.default.fileExists(atPath: path) else {
            if opts.json { _ = emit(payload([["file": path, "error": "no such video"]], imageTokens: 0, textTokens: 0, rules: opts.rulesMark, redacted: opts.redact, switchedOff: opts.switchedOff), io) }
            io.err("cheapshot: no such video \(path)\n")
            return 1
        }
        let transcriber = transcriber(opts, redactor)
        let t: VideoTranscript
        do { t = try await transcriber.transcribe(URL(fileURLWithPath: path), maxFrames: opts.maxFrames) }
        catch {
            if opts.json { _ = emit(payload([["file": path, "error": "\(error)"]], imageTokens: 0, textTokens: 0, rules: opts.rulesMark, redacted: opts.redact, switchedOff: opts.switchedOff), io) }
            io.err("cheapshot: \(error)\n")
            return 1
        }
        guard t.frameCount > 0 else {
            if opts.json { _ = emit(payload([["file": path, "error": "no frames extracted"]], imageTokens: 0, textTokens: 0, rules: opts.rulesMark, redacted: opts.redact, switchedOff: opts.switchedOff), io) }
            io.err("cheapshot: no frames extracted\n")
            return 1
        }

        var body = ""
        for s in t.segments { body += "[\(VideoTranscriber.stamp(s.time))]\n\(s.text)\n\n" }
        let tt = Tokens.text(body)
        if opts.json {
            let segs = t.segments.map { ["time": $0.time, "stamp": VideoTranscriber.stamp($0.time), "text": $0.text] as [String: Any] }
            guard emit(payload([["file": path, "text": body.trimmingCharacters(in: .whitespacesAndNewlines),
                                 "segments": segs, "frames": t.frameCount, "failed_frames": t.failedFrames,
                                 "redactions": t.redactions.counts,
                                 "image_tokens": t.imageTokens, "text_tokens": tt]],
                               imageTokens: t.imageTokens, textTokens: tt, rules: opts.rulesMark, redacted: opts.redact, switchedOff: opts.switchedOff), io) else { return 1 }
        } else {
            io.out(body.trimmingCharacters(in: .whitespacesAndNewlines) + "\n")
        }
        record(LedgerEntry(mode: "video", inputs: t.frameCount, imageTokens: t.imageTokens, textTokens: tt, redactions: t.redactions.total), opts, io)
        if opts.stats {
            let (saved, pct) = savings(imageTokens: t.imageTokens, textTokens: tt)
            // A failed frame was never read, so it is in neither count above; name it or the
            // line under-reports what was skipped.
            let failed = t.failedFrames > 0 ? ", \(t.failedFrames) failed" : ""
            io.err("cheapshot: \(t.frameCount) scene frames\(failed), \(t.segments.count) distinct screens  \(t.imageTokens) image tokens -> \(tt) text tokens  (saved \(saved), \(pct)%)\n")
        }
        return 0
    }

    // MARK: - input discovery

    static func newest(in dir: String, count: Int) throws -> [String] {
        let fm = FileManager.default
        let items = try fm.contentsOfDirectory(atPath: dir)
        let exts = ["png", "jpg", "jpeg", "webp", "gif", "pdf"]
        // CHE-813: only a regular file, or a symlink that points at one, is a candidate. A directory
        // named exports.pdf/ or a dangling symlink named latest.png would otherwise take a count
        // slot by extension alone and then fail the read. The MCP server's newestFiles skips the
        // same entries, so the two picks stay matched. stat follows a symlink, so a link to a
        // regular file counts and a broken one does not; S_IFREG also leaves out a FIFO, socket or
        // device named like an image, as the server's isFile() does (review fix: a FIFO in a slot
        // would block the read).
        let candidates = items.filter { name in
            guard exts.contains((name as NSString).pathExtension.lowercased()) else { return false }
            let p = (dir as NSString).appendingPathComponent(name)
            var st = stat()
            return stat(p, &st) == 0 && (st.st_mode & S_IFMT) == S_IFREG
        }
        let withDates: [(String, Date)] = candidates.compactMap {
            let p = (dir as NSString).appendingPathComponent($0)
            let d = (try? fm.attributesOfItem(atPath: p)[.modificationDate] as? Date) ?? nil
            return d.map { (p, $0) }
        }
        return withDates.sorted { $0.1 > $1.1 }.prefix(count).map { $0.0 }
    }

    /// CleanShot's export folder, else ~/Desktop (macOS's own screenshot default).
    static func cleanshotDir(home: String) -> String {
        UserDefaults(suiteName: "pl.maketheweb.cleanshotx")?.string(forKey: "exportPath") ?? (home + "/Desktop")
    }
}
