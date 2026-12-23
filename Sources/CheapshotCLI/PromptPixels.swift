// Swift. The binary half of `#pixels` (PR 2): `cheapshot prompt-pixels` and
// `cheapshot mask --redeem`. Both are plumbing for the plugin hooks, not commands for people.
//
// prompt-pixels reads one prompt on stdin. When the prompt carries `#pixels`, it masks each image
// the prompt names (at most 4, inside one 40 s budget) with the masking `cheapshot mask` uses,
// writes each copy to <home>/cheapshot-masked/ (CHE-916; it was $TMPDIR), and writes one ticket per copy
// (PixelsTicketStore). It prints one JSON object: what it did per image, a `context` sentence for
// the model and a `notice` for the person. It never writes the allow file, never runs allow and
// never sets CHEAPSHOT_PASSTHROUGH: a ticket is the only thing it leaves behind that opens
// anything, and a ticket opens only the masked copy, once, for 5 minutes.
//
// mask --redeem opens one ticket (by the original's path or the copy's), prints the copy's path
// (and with --sha256 the ticket's hash of it on a second line, CHE-916) and writes one `masked` ledger line, the same line `--note-passthrough masked` writes. A view
// hook calls it once per image; any failure prints one stderr line and exits 1.
import Foundation
import Dispatch
import CheapshotCore

/// The slot a deadline worker fills in. File scope because Swift does not allow a type nested in a
/// generic function.
private final class DeadlineBox<T>: @unchecked Sendable {
    let lock = NSLock()
    let done = DispatchSemaphore(value: 0)
    var value: T?                      // guarded by `lock`
}

enum PromptPixels {
    /// The whole run's time budget, warm-up included, in seconds. The Claude Code
    /// hook allows 60 s total for this run, queue locks, hash checks and JSON processing.
    static let budget: TimeInterval = 40
    /// The most prompt bytes read. A longer prompt is treated as one with no keyword.
    static let maxPromptBytes = 1 << 20

    /// What a test may swap. The defaults are the real warm-up, the real masker and the real budget.
    struct Dependencies {
        var warm: () throws -> Void = { try WarmUp.run() }
        /// Masks one image and returns the PNG bytes of the copy. nil means the masking
        /// `cheapshot mask` uses (`CLI.computeMask`), with every built-in rule.
        var mask: ((String) -> Result<Data, CLI.MaskFailure>)? = nil
        var budget: TimeInterval = PromptPixels.budget
    }

    /// One image's outcome, in prompt order.
    struct Outcome: Equatable {
        enum Status: String { case masked, failed, timeout, over_cap, missing, refused, pdf_skipped }
        /// nil for a refused path, which is never printed.
        var source: String?
        var masked: String?
        var status: Status
        /// CHE-837: a `.failed` mask refused because Vision is degraded on this Mac.
        var visionDegraded = false
        /// CHE-837: a `.failed` mask refused because a check page request did not answer in time.
        var checkTimedOut = false
    }

    // MARK: prompt-pixels

    /// `switchedOff`: a person ran `cheapshot redaction off`, so each copy has nothing painted; it is
    /// still a re-encoded PNG with no metadata, and the Read hook still opens it once, by its ticket.
    static func run(cwd: String?, tool: String, session: String?, switchedOff: Bool = false, io: CLIIO,
                    deps: Dependencies = Dependencies()) -> Int32 {
        let start = Date()
        let deadline = start.addingTimeInterval(deps.budget)
        let request = parse(readPrompt(io), cwd: resolveCwd(cwd), io: io)

        guard request.mode != .none else { return emit(mode: .none, skip: request.skipReason, outcomes: [], context: "", notice: "", io: io) }

        let selected = request.images.filter { $0.status == .selected }
        var timedOut = false
        var masker = deps.mask
        // CHE-821: the real masker's rules mark (a default rules file key it ignored), for the
        // notice and each ticket. nil with a stub masker or a clean rules file.
        var mark: RulesMark? = nil
        if !selected.isEmpty {
            if switchedOff {
                // Nothing is read, so Vision is not loaded.
                masker = unpaintedCopy
            } else {
                // Cold Vision is the slow part (plan, decision row 3), so it is loaded first, inside
                // the same budget. A failed warm-up does not stop the run: each mask then fails or
                // succeeds on its own. A warm-up still running at the deadline means Vision is stuck.
                let warmed = runBefore(deadline) { Result { try deps.warm() } }
                if warmed == nil { timedOut = true }
                if masker == nil { (masker, mark) = realMasker(io) }
            }
        }

        var outcomes: [Outcome] = []
        let store = PixelsTicketStore(environment: io.environment, home: io.home)
        for candidate in request.images {
            switch candidate.status {
            case .refused: outcomes.append(Outcome(source: nil, masked: nil, status: .refused))
            case .missing: outcomes.append(Outcome(source: candidate.path, masked: nil, status: .missing))
            case .overCap: outcomes.append(Outcome(source: candidate.path, masked: nil, status: .over_cap))
            case .pdfSkipped: outcomes.append(Outcome(source: candidate.path, masked: nil, status: .pdf_skipped))
            case .selected:
                // Once the budget is gone, every image left is a timeout: no work starts after it.
                guard !timedOut, let masker = masker else {
                    outcomes.append(Outcome(source: candidate.path, masked: nil, status: .timeout)); continue
                }
                guard let result = runBefore(deadline, { masker(candidate.path) }) else {
                    // Still running at the deadline: its late result is dropped, so it can never
                    // write a copy or a ticket.
                    timedOut = true
                    outcomes.append(Outcome(source: candidate.path, masked: nil, status: .timeout)); continue
                }
                switch result {
                case .failure(let f):
                    io.err("cheapshot: prompt-pixels: no masked copy of \(candidate.path): \(f.message)\n")
                    outcomes.append(Outcome(source: candidate.path, masked: nil, status: .failed, visionDegraded: f.visionDegraded,
                                            checkTimedOut: f.checkTimedOut))
                case .success(let png):
                    outcomes.append(keep(png, for: candidate.path, session: session, rulesIgnoredKeys: mark?.ignoredKeys.count,
                                         raw: switchedOff, store: store, io: io))
                }
            }
        }
        let text = Text(mode: request.mode, tool: tool, pastedOnly: request.pastedOnly, outcomes: outcomes, rulesMark: mark,
                        switchedOff: switchedOff)
        return emit(mode: request.mode, skip: nil, outcomes: outcomes, context: text.context, notice: text.notice,
                    switchedOff: switchedOff, io: io)
    }

    /// The copy `#pixels` makes while redaction is switched off: the same file checks as a mask,
    /// then the pixels as they are, with no metadata.
    static func unpaintedCopy(_ path: String) -> Result<Data, CLI.MaskFailure> {
        switch CLI.loadForMask(path: path) {
        case .failure(let f): return .failure(f)
        case .success(let image):
            do { return .success(try Masker.unmaskedPNG(image)) }
            catch { return .failure(CLI.MaskFailure(message: "cannot encode the copy: \(error)")) }
        }
    }

    /// The folder relative prompt paths join: `--cwd` when given, resolved against the process's
    /// own cwd when it is relative; the process's cwd when it is nil or empty.
    static func resolveCwd(_ cwd: String?) -> String {
        let here = FileManager.default.currentDirectoryPath
        guard let cwd, !cwd.isEmpty else { return here }
        return PixelsPaths.absolute(cwd, cwd: here)
    }

    /// Reads at most ``maxPromptBytes`` + 1 bytes of stdin. An over-long, unreadable or
    /// undecodable prompt comes back as "", which has no keyword.
    static func readPrompt(_ io: CLIIO) -> String {
        let data: Data
        do {
            if let prefix = io.readStdinPrefix { data = try prefix(maxPromptBytes + 1) }
            else if let read = io.readStdinData { data = try read() }
            else { data = Data(io.readStdin().utf8) }
        } catch { return "" }
        guard data.count <= maxPromptBytes else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    /// The grammar and path finder (CheapshotPortable), with the real disk check: a path counts
    /// when something is there and it is not a directory.
    static func parse(_ prompt: String, cwd: String, io: CLIIO) -> PixelsRequest {
        PixelsPrompt.parse(prompt, cwd: cwd, home: io.home, environment: io.environment) { path in
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && !isDir.boolValue
        }
    }

    /// The masking `cheapshot mask` uses: the same rules (every built-in, CLI.togglePolicy), the
    /// same confidence floor, the same decode and masker, then the PNG encode. A rules file that
    /// cannot be loaded fails each image, with the reason on stderr. The ``RulesMark`` comes back
    /// too (CHE-821): a default rules file with an unknown top-level key (a misspelt `rules`)
    /// masks without what was under it, and that must reach the notice and the ledger, not only
    /// stderr, which a hook reading this command's JSON does not show.
    static func realMasker(_ io: CLIIO) -> (mask: (String) -> Result<Data, CLI.MaskFailure>, mark: RulesMark?) {
        let opts = Options(command: .promptPixels(cwd: nil, tool: "Read"))
        let redactor: Redactor
        let mark: RulesMark?
        do {
            let made = try CLI.makeRedactor(opts, io)
            redactor = made.0 ?? Redactor()
            mark = made.1
        } catch {
            let failure = CLI.MaskFailure(message: "\(error)")
            return ({ _ in .failure(failure) }, nil)
        }
        return ({ path in
            CLI.computeMask(path: path, redactor: redactor, minConfidence: opts.minConfidence).flatMap { result in
                do { return .success(try Masker.pngData(result.image)) }
                catch { return .failure(CLI.MaskFailure(message: "cannot encode the masked copy: \(error.localizedDescription)")) }
            }
        }, mark)
    }

    /// Writes the copy where `cheapshot mask` writes one, then its ticket. No ticket means no copy:
    /// a copy is removed when its ticket cannot be written, since nothing could open it.
    static func keep(_ png: Data, for path: String, session: String?, rulesIgnoredKeys: Int? = nil,
                     raw: Bool = false, store: PixelsTicketStore, io: CLIIO) -> Outcome {
        let dest = CLI.defaultMaskURL(for: path, tag: raw ? "unredacted" : "masked", io)
        if case .failure(let f) = CLI.writeMaskedCopy({ png }, to: dest, explicitOut: false) {
            io.err("cheapshot: prompt-pixels: no masked copy of \(path): \(f.message)\n")
            return Outcome(source: path, masked: nil, status: .failed)
        }
        do { try store.write(original: path, copy: dest.path, session: session, rulesIgnoredKeys: rulesIgnoredKeys, raw: raw) }
        catch {
            try? FileManager.default.removeItem(at: dest)
            io.err("cheapshot: prompt-pixels: no ticket for the masked copy of \(path): \(describe(error))\n")
            return Outcome(source: path, masked: nil, status: .failed)
        }
        return Outcome(source: path, masked: dest.path, status: .masked)
    }

    /// Runs `work` on its own thread and waits until `deadline`. nil when it has not finished by
    /// then; its result, whenever it comes, is then dropped. A thread, not a pool queue, so a
    /// wedged Vision call holds only its own thread (VisionGate does the same).
    static func runBefore<T>(_ deadline: Date, _ work: @escaping () -> T) -> T? {
        // Checked before the worker exists: past the deadline, no work starts at all.
        guard deadline.timeIntervalSinceNow > 0 else { return nil }
        let box = DeadlineBox<T>()
        let worker = Thread {
            let value = work()
            box.lock.lock(); box.value = value; box.lock.unlock()
            box.done.signal()
        }
        worker.name = "cheapshot.prompt-pixels"
        worker.qualityOfService = .userInitiated
        worker.stackSize = 8 << 20
        worker.start()
        let wait = deadline.timeIntervalSinceNow
        guard wait > 0, box.done.wait(timeout: .now() + wait) == .success else { return nil }
        box.lock.lock(); defer { box.lock.unlock() }
        return box.value
    }

    /// The one JSON object, on one line: keys sorted, slashes unescaped so a path reads as typed.
    static func emit(mode: PixelsMode, skip: PixelsSkipReason?, outcomes: [Outcome], context: String,
                     notice: String, switchedOff: Bool = false, io: CLIIO) -> Int32 {
        var object: [String: Any] = [
            "mode": mode.rawValue,
            "images": outcomes.map { o -> [String: Any] in
                ["source": o.source ?? NSNull(), "masked": o.masked ?? NSNull(), "status": o.status.rawValue]
            },
            "context": context,
            "notice": notice,
        ]
        if switchedOff { object["redaction_switch"] = "off" }
        if let skip = skip { object["skip"] = skip == .off ? "off" : "command_prompt" }
        do {
            let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
            io.out(String(decoding: data, as: UTF8.self) + "\n")
            return 0
        } catch {
            io.err("cheapshot: prompt-pixels: \(error)\n")
            return 1
        }
    }

    // MARK: the sentences

    /// The `context` (for the model) and `notice` (for the person). Every path sits inside a fixed
    /// sentence, and a refused path is never printed: its sentence names no path at all.
    struct Text {
        var context = ""
        var notice = ""

        init(mode: PixelsMode, tool: String, pastedOnly: Bool, outcomes: [Outcome], rulesMark: RulesMark? = nil,
             switchedOff: Bool = false) {
            var model: [String] = [], person: [String] = []
            if pastedOnly {
                model.append("#pixels does nothing for a pasted image: it already reached you as pixels.")
                person.append("cheapshot #pixels: the pasted image already went to the model as pixels; #pixels does nothing for it.")
            } else if outcomes.isEmpty {
                model.append("The prompt says #pixels but names no image file, so nothing was masked.")
                person.append("cheapshot #pixels: no image file path found in the prompt; nothing was masked. Type the image's path after #pixels.")
            }
            let maskedCount = outcomes.filter { $0.status == .masked }.count
            if !outcomes.isEmpty {
                if switchedOff {
                    person.append("cheapshot #pixels: copied \(maskedCount) of \(outcomes.count) file(s). Redaction is OFF, so nothing is hidden in them. To turn it on: cheapshot redaction on")
                } else {
                    let painted = maskedCount > 0 ? " Lines with secrets or low-confidence text are painted black." : ""
                    person.append("cheapshot #pixels: masked \(maskedCount) of \(outcomes.count) file(s).\(painted)")
                }
            }
            // CHE-821: the person only. The keys are escaped to ASCII (RulesMark), so the line
            // cannot be split; the model's context says nothing about the rules file.
            if let keys = rulesMark?.ignoredKeysNotice {
                person.append("cheapshot #pixels: \(keys).")
            }
            for o in outcomes {
                let path = o.source ?? ""
                switch o.status {
                case .masked where switchedOff:
                    model.append("Copy of \(path) for #pixels: use the \(tool) tool on \(o.masked ?? "") to see it (one view, within 5 minutes). Redaction is OFF (cheapshot redaction off), so nothing in it is hidden: it may show secrets.")
                case .masked:
                    model.append("Masked copy of \(path) for #pixels: use the \(tool) tool on \(o.masked ?? "") to see it (one view, within 5 minutes). Lines with secrets or low-confidence text are painted black; text Vision did not see is not masked.")
                case .failed:
                    model.append("No masked copy of \(path): masking failed, so it is read as text as usual.")
                    // CHE-837: name a degraded Vision and its fix; the hook drops stderr.
                    person.append(o.visionDegraded
                        ? "cheapshot #pixels: masking \(path) failed: Vision is degraded on this Mac (free disk space or restart, then retry); the model gets its text instead."
                        : o.checkTimedOut
                        ? "cheapshot #pixels: masking \(path) failed: Vision did not answer its built-in check in time (retry); the model gets its text instead."
                        : "cheapshot #pixels: masking \(path) failed; the model gets its text instead.")
                case .timeout:
                    model.append("No masked copy of \(path): masking ran out of time, so it is read as text as usual.")
                    person.append("cheapshot #pixels: masking \(path) ran out of time; the model gets its text instead.")
                case .over_cap:
                    model.append("Not masked: \(path). #pixels masks at most \(PixelsPrompt.maxImages) images per prompt.")
                    person.append("cheapshot #pixels: \(path) was not masked; #pixels masks at most \(PixelsPrompt.maxImages) images per prompt.")
                case .missing:
                    model.append("Not masked: no file at \(path).")
                    person.append("cheapshot #pixels: no file at \(path).")
                case .refused:
                    model.append("One path was not masked: it holds a control or bidi character, so it is not shown.")
                    person.append("cheapshot #pixels: one path holds a control or bidi character; it was not masked or shown.")
                case .pdf_skipped:
                    model.append("Not masked: \(path) is a PDF. PDFs are never masked; it is read as text as usual.")
                    person.append("cheapshot #pixels: \(path) is a PDF; PDFs are never masked, so the model gets its text.")
                }
            }
            // Skipped with redaction switched off: the copy already hides nothing.
            if mode == .raw, !switchedOff {
                // Nothing raw is granted here: raw pixels still need a person at a terminal.
                let originals = outcomes.filter { [.masked, .failed, .timeout].contains($0.status) }.compactMap(\.source)
                if !originals.isEmpty {
                    model.append("The person asked for raw pixels (#pixels raw). Nothing raw was granted: ask the person to run cheapshot allow in a terminal for the original; the notice shows them the exact line.")
                    for p in originals {
                        person.append("cheapshot #pixels raw: to let the model see the raw pixels of \(p), run in a terminal: cheapshot allow \(shellQuote(p))")
                    }
                }
            }
            context = model.joined(separator: "\n")
            notice = person.joined(separator: "\n")
        }
    }

    /// Single quotes for a POSIX shell, so the allow line pastes as one argument.
    static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    // MARK: mask --redeem

    /// Opens the ticket for `path`, prints the copy's path and writes one `masked` ledger line with
    /// the caller's --via and --session. Every failure is one stderr line and exit 1, with no
    /// stdout and no ledger line. CHEAPSHOT_NO_PIXELS=1 refuses before the store is touched, so
    /// the ticket is left alone.
    static func redeem(path: String, _ opts: Options, io: CLIIO) -> Int32 {
        guard io.environment[PixelsPrompt.offSwitch] != "1" else {
            io.err("cheapshot: mask --redeem: refused: #pixels is off (CHEAPSHOT_NO_PIXELS=1)\n")
            return 1
        }
        let ticket: PixelsTicket
        do { ticket = try PixelsTicketStore(environment: io.environment, home: io.home).redeemTicket(path: path, session: opts.session) }
        catch {
            io.err("cheapshot: mask --redeem: refused: \(describe(error))\n")
            return 1
        }
        // A copy with nothing painted opens only while redaction is still off. On, or a state that
        // cannot be verified, refuses it: no path is printed, and the ticket is used up.
        if ticket.raw == true, RedactionSwitch.state(environment: io.environment, home: io.home).offSince == nil {
            io.err("cheapshot: mask --redeem: refused: this copy was made while redaction was off, and redaction is on\n")
            return 1
        }
        io.out(ticket.copyPath + "\n")
        // CHE-916: the hash the ticket was written with, which the redeem just checked the copy
        // against. The Read hook compares its own private copy with this, so a copy swapped
        // before or after this check never reaches the Read.
        if opts.redeemSHA256 { io.out(ticket.copySHA256 + "\n") }
        // CHE-821: a copy masked while the default rules file had an ignored key says so on its
        // line, as a read run's line does (RulesMark.stamp). A count only, never the keys.
        var entry = LedgerEntry.passthrough(reason: "masked")
        if let n = ticket.rulesIgnoredKeys, n > 0 { entry.rulesIgnoredKeys = n }
        if ticket.raw == true {
            entry.raw = true
            // On stderr: plugin 0.3.2 and older read every stdout line after the first as the hash.
            io.err(unpaintedLine)
        }
        CLI.record(entry, opts, io)
        return 0
    }

    /// What a redeem prints on stderr for a copy with nothing painted. The Read hook looks for it.
    static let unpaintedLine = "cheapshot: mask --redeem: nothing is hidden in this copy: redaction was OFF when it was made\n"

    /// A short reason for a ticket error, for one stderr line. Names no path.
    static func describe(_ error: Error) -> String {
        guard let e = error as? PixelsTicketError else { return "\(error)" }
        switch e {
        case .badFolder(let problem):
            switch problem {
            case .notADirectory: return "the tickets folder is not a plain directory"
            case .notOwned: return "the tickets folder belongs to another user"
            case .wrongMode(let m): return "the tickets folder has mode \(String(m, radix: 8)), not 700"
            case .cannotCreate(let n): return "cannot create the tickets folder: \(String(cString: strerror(n)))"
            case .cannotCheck(let n): return "cannot check the tickets folder: \(String(cString: strerror(n)))"
            }
        case .noTicket: return "no ticket for this image"
        case .expired: return "the ticket expired"
        case .sessionMismatch: return "the ticket belongs to another session"
        case .originalChanged: return "the original changed since the ticket was written"
        case .copyChanged: return "the masked copy changed since the ticket was written"
        case .badTicketFile: return "the ticket file is not valid"
        case .refusedPath: return "a path holds a control or bidi character"
        case .samePath: return "the original and the copy are the same file"
        case .unreadable: return "a file could not be read"
        case .writeFailed(let n): return "the ticket could not be written: \(String(cString: strerror(n)))"
        }
    }
}
