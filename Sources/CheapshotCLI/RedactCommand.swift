// Swift. `cheapshot redact` (CHE-75; redact engine plan P11, sections 3.11 and 4, fail-closed rules
// 22 to 31; parity plan 4.1 and 4.2): the batch loop that turns each input into a redacted copy on disk.
//
// For each input, in the order given (a file given twice is done once):
//   1. a missing file is failed/missing;
//   2. OutputNaming plans the candidate names (base name, then -2 to -999); a .pdf keeps .pdf;
//   3. Redact.image runs the whole engine on the file's bytes, in the format the name says; a PDF
//      goes to Redact.pdf instead (CHE-13), which draws each chosen page, redacts it as an image,
//      and writes a new PDF of page pictures with no text layer, printing one progress line per page;
//   4. a refusal is recorded and the loop moves on; a written result is published under the first
//      candidate that is free (Redact.publish never replaces anything; a clash at that moment takes
//      the next candidate under --on-clash suffix), or reported as would_write under --dry-run.
// Then: `wrote:` lines on stdout, refusals, failures and one summary on stderr, one ledger line,
// then one JSON object under --json.
//
// Paths with control characters (rule 23, review of 8fbc50f): an input or output whose full path
// holds a C0 or C1 control, DEL, U+2028 or U+2029 is failed/unsafe_path before anything is read,
// because a newline in a parent folder would forge a `wrote:` line. Every path printed in text
// mode is escaped as well, as a second wall.
//
// A closed stdout or a gone pipe reader does not stop the run: SIGPIPE is ignored while it runs,
// every input is still finished, the ledger line is written before the JSON, and the exit code
// is 1 (3 when something was refused). The copies on disk are complete and valid either way.
//
// What the output never holds (rule 30): recognized text, line text, or a metadata value. Rows
// carry counts, boxes, rule names and metadata kinds only. Nothing here calls a copy clean or safe,
// and nothing writes an allow entry (rule 31).
//
// Banned here (rule 28, scanned by PublishTests): Data.write(to:), FileManager.replaceItem /
// moveItem / copyItem and plain rename. Every output goes through Redact.publish.
import Foundation
import CheapshotCore
#if canImport(Darwin)
import Darwin
#endif

extension CLI {

    // MARK: - One row per input

    /// What happened to one input. The same words appear in text and JSON (parity plan 4.1).
    struct RedactRow {
        enum Status: String {
            case written
            case wouldWrite = "would_write"   // --dry-run: the engine approved the copy, nothing was published
            case skipped, failed, refused
        }

        /// The input as an absolute, standardized path (not resolved through symlinks).
        let file: String
        var status: Status
        /// `masked`, `no_text`, `missing`, `clash`, `unread`, ... (RedactOutcome and Failure words).
        var reason: String
        /// The written (or planned, or existing) output path.
        var output: String? = nil
        /// A sentence for a failure, skip or refusal. Never recognized text.
        var message: String? = nil
        /// The engine's result for written and would_write rows, without the encoded bytes: a batch
        /// keeps every row until the end of the run, so holding `Redact.Image.data` here would keep
        /// every copy in memory at once.
        var image: ImageResult? = nil
        /// The engine's refusal for refused rows.
        var refusal: Redact.Refusal? = nil
        /// The PDF engine's result for written and would_write rows of a PDF input (CHE-13).
        var pdf: Redact.PDFCopy? = nil
        /// The PDF engine's refusal (which page, why) for refused rows of a PDF input.
        var pdfRefusal: Redact.PDFRefusal? = nil
        /// The container written differs from the source's sniffed container (a WebP written as
        /// PNG, Q4). The file's extension plays no part: a PNG named pic.webp is not converted.
        var converted = false
        /// The bytes and hash that landed on disk (written rows only).
        var published: Redact.Published? = nil

        init(file: String, status: Status, reason: String) {
            self.file = file; self.status = status; self.reason = reason
        }

        /// What the summary, the ledger and the JSON need from a `Redact.Image`: every field but
        /// `data`, plus its byte count and hash, taken once when the row is made.
        struct ImageResult {
            let format: ImageFormat, sourceFormat: String
            let width: Int, height: Int, frames: Int
            let boxes: [MaskBox]
            let report: RedactionReport
            let ocrStatus: OCR.Status, retried: Bool, screenshotLike: Bool, rounds: Int
            let metadataFound: [String]
            let bytes: Int, sha256: String
        }
    }

    // MARK: - The loop

    static func runRedact(_ opts: Options, _ r: Options.RedactOptions, redactor: Redactor, io: CLIIO) -> Int32 {
        // A redactor with no rules, or one that did not compile, would make a raw copy; the engine
        // refuses it per file, but it is the caller's mistake, so it is a usage error for the run.
        guard !redactor.rules.isEmpty, redactor.compileFailures.isEmpty else {
            _ = io.writeErr("cheapshot: redact: the rules redact nothing (none given, or one did not compile)\ntry: cheapshot --help\n")
            return 2
        }

        // A gone pipe reader must not kill the run halfway: with SIGPIPE ignored, a write to it
        // fails with EPIPE instead, which `say` records. Put back when the run ends.
        let oldPipe = signal(SIGPIPE, SIG_IGN)
        defer { signal(SIGPIPE, oldPipe) }
        // stdout lines go through `say`, which never raises; a failed write is remembered and the
        // run goes on (the copies matter more than the lines naming them).
        var stdoutFailed = false
        func say(_ line: String) { if !io.writeOut(line) { stdoutFailed = true } }
        // stderr the same way: `2>&1 | head -1` must not raise mid-batch either.
        var stderrFailed = false
        func warn(_ line: String) { if !io.writeErr(line) { stderrFailed = true } }

        // Inputs as absolute file URLs, each file once. `duplicates` names each repeated file once.
        let (inputs, duplicates) = uniqueInputs(r.paths)
        for d in duplicates {
            warn("cheapshot: warning: \(printable(d.path)) was given more than once; it is redacted once\n")
        }

        // The out dir is spelled once, here, and every row uses that spelling (see stableSpelling).
        let mode: OutputNaming.Mode
        switch r.destination {
        case .beside: mode = .beside
        case .outDir(let dir): mode = .outDir(URL(fileURLWithPath: stableSpelling(absolutePath(dir)), isDirectory: true))
        }

        var options = Redact.Options()
        options.minConfidence = opts.minConfidence   // the engine can only raise it (rule 6)
        options.quality = r.quality
        options.policy = .redact

        // The PDF engine's settings (CHE-13, parity plan 4.2). An image input never reads them.
        var pdfOptions = Redact.PDFOptions()
        pdfOptions.minConfidence = opts.minConfidence   // the engine can only raise it (rule 6)
        pdfOptions.dpi = r.dpi
        pdfOptions.quality = r.pdfQuality
        pdfOptions.maxPages = r.maxPages
        pdfOptions.pages = r.pages
        pdfOptions.policy = .redact
        // One stderr line per page drawn, so a long PDF shows it is moving (parity plan 4.2):
        // `cheapshot: report.pdf page 3 of 12`. Counts and the path only, never page text.
        let pageProgress: (String, Int, Int) -> Void = { file, done, total in
            warn(printable("cheapshot: \(file) page \(done) of \(total)") + "\n")
        }

        // Every output this run has written (or, in a dry run, would write), by OutputNaming.key,
        // mapped to the input it came from, so a later input does not plan the same name (a dry
        // run has no file on disk to clash with). A name is claimed only once a copy lands there:
        // a row the engine refuses claims nothing, so a later input may take its name.
        var claimed: OutputNaming.Claims = [:]
        // Folders this run created for --out-dir, outermost first. Any left empty at the end (every
        // publish into them failed) are removed again.
        var created: [URL] = []
        var rows: [RedactRow] = []
        for input in inputs {
            let row = redactOne(input, inputs: inputs, mode: mode, onClash: r.onClash, dryRun: r.dryRun,
                                options: options, pdfOptions: pdfOptions, progress: pageProgress,
                                redactor: redactor, claimed: &claimed, created: &created)
            rows.append(row)
            report(row, json: opts.json, dryRun: r.dryRun, say: say, warn: warn)
        }
        // rmdir removes only an empty folder, so one that received a copy stays.
        for dir in created.reversed() { rmdir(dir.path) }

        // Totals, the summary, JSON, the ledger, then the exit code.
        let count = { (s: RedactRow.Status) in rows.filter { $0.status == s }.count }
        let written = count(.written), wouldWrite = count(.wouldWrite)
        let skipped = count(.skipped), failed = count(.failed), refused = count(.refused)
        let madeRows = rows.filter { $0.status == .written || $0.status == .wouldWrite }
        let made = madeRows.compactMap(\.image)
        let madePDFs = madeRows.compactMap(\.pdf)
        // A PDF copy has no per-rule counts, only boxes per page, so each painted box counts as one
        // redaction. Its metadata is never carried over (the writer starts a new file), so it adds
        // nothing to "metadata removed from".
        let pdfBoxes = madePDFs.reduce(0) { $0 + Self.boxCount($1) }
        let boxes = made.reduce(0) { $0 + $1.boxes.count } + pdfBoxes
        let redactions = made.reduce(0) { $0 + $1.report.total } + pdfBoxes
        let withMetadata = made.filter { !$0.metadataFound.isEmpty }.count


        // One line per run, files written only, zero tokens, no file names. A dry run or a run that
        // wrote nothing records nothing. Written before the summary line and the JSON, so a stdout
        // or stderr that fails cannot lose the record of copies that are on disk.
        // The same as Runner's `record` (rules_off for a run with built-ins off, --session and
        // --via when set), except that its error line goes through `warn` too.
        if written > 0 && !opts.noLedger {
            let entry = LedgerEntry(mode: "redact", inputs: written, imageTokens: 0, textTokens: 0,
                                    redactions: rows.filter { $0.status == .written }.reduce(0) {
                                        $0 + ($1.image?.report.total ?? 0) + ($1.pdf.map(Self.boxCount) ?? 0)
                                    })
            var line = Pipeline.ledgerEntry(entry, redacted: opts.redact)
            if let mark = opts.rulesMark { mark.stamp(&line) }
            if let id = opts.session, !id.isEmpty { line.session = id }
            if let via = opts.via { line.via = via }
            do { try ledger(io).append(line) }
            catch { warn("cheapshot: ledger not written: \(error)\n") }
        }

        warn(Output.redactSummary(dryRun: r.dryRun, written: r.dryRun ? wouldWrite : written, skipped: skipped,
                                  refused: refused, failed: failed, boxes: boxes, redactions: redactions,
                                  metadataFrom: withMetadata))

        var emitFailed = false
        if opts.json {
            var payload: [String: Any] = ["version": cheapshotVersion, "command": "redact",
                                          "results": rows.map(redactResultJSON),
                                          "written": written, "skipped": skipped, "failed": failed, "refused": refused,
                                          "duplicates": duplicates.map(\.path)]
            if r.dryRun { payload["dry_run"] = true; payload["would_write"] = wouldWrite }
            // A run with built-in rules off says so, as every other mode's --json does.
            if let mark = opts.rulesMark { payload["rules"] = mark.json }
            do { say(try Output.json(payload)) } catch {
                warn("cheapshot: \(error)\n")
                emitFailed = true
            }
        }
        if stdoutFailed {
            warn("cheapshot: could not write to stdout; every copy counted as written in the summary is complete on disk\n")
        }
        // A JSON payload, stdout line or stderr line that could not be printed makes the run a
        // failure (exit 1), but a refusal still wins (exit 3).
        return redactExitCode(refused: refused, failed: failed + (emitFailed || stdoutFailed || stderrFailed ? 1 : 0))
    }

    /// Exit precedence for a batch (usage errors, exit 2, never reach here): 3 when any input was
    /// refused, else 1 when any failed, else 0. Skips count as 0 (they are warnings).
    static func redactExitCode(refused: Int, failed: Int) -> Int32 {
        if refused > 0 { return 3 }
        if failed > 0 { return 1 }
        return 0
    }

    /// Every box painted on every page of a PDF copy.
    static func boxCount(_ copy: Redact.PDFCopy) -> Int { copy.pages.reduce(0) { $0 + $1.boxCount } }

    /// One reason for a whole PDF copy, from its pages' reasons: masked when any page was painted,
    /// else no_matches when any page had text that matched nothing, else no_text when any page had
    /// no text, else blank (every page blank).
    static func pdfReason(_ copy: Redact.PDFCopy) -> WrittenReason {
        let reasons = Set(copy.pages.map(\.reason))
        for r in [WrittenReason.masked, .noMatches, .noText] where reasons.contains(r) { return r }
        return .blank
    }

    /// What the engine approved for one input: an image copy or a PDF copy (CHE-13).
    enum Made {
        case image(Redact.Image)
        case pdf(Redact.PDFCopy)
        /// The exact bytes publish writes and its check compares against.
        var data: Data {
            switch self {
            case .image(let image): return image.data
            case .pdf(let copy): return copy.data
            }
        }
    }

    /// One input from start to end. Only `Redact.publish` writes, and only bytes the engine
    /// returned as `.written` (rule 1). `progress` gets (file, pages done, pages selected) after each
    /// page of a PDF.
    static func redactOne(_ input: URL, inputs: [URL], mode: OutputNaming.Mode, onClash: ClashPolicy, dryRun: Bool,
                          options base: Redact.Options, pdfOptions: Redact.PDFOptions = Redact.PDFOptions(),
                          progress: @escaping (String, Int, Int) -> Void = { _, _, _ in },
                          redactor: Redactor,
                          claimed: inout OutputNaming.Claims, created: inout [URL]) -> RedactRow {
        let file = input.path
        func failed(_ reason: String, _ message: String) -> RedactRow {
            var row = RedactRow(file: file, status: .failed, reason: reason)
            row.message = message
            return row
        }

        // 0. A control character anywhere in the full path (a parent folder, or the working
        // directory a relative path was joined to) is refused before anything is read.
        guard !unsafePath(file) else { return failed("unsafe_path", unsafePathMessage) }

        // 1. Missing (parity plan 4.1).
        guard FileManager.default.fileExists(atPath: file) else { return failed("missing", "no such file") }

        // 2. Names. Under skip and error only the base name is ever tried: it fails
        // collides_with_input when it is an input of the run (rule 24), and is claimed when an
        // earlier input of this run already wrote it. Under suffix, every candidate in order,
        // minus inputs and claimed names.
        let tries: [OutputNaming.Target]
        // `pdf: true`: a .pdf input is planned as a .pdf copy (CHE-13); every other type as before.
        switch OutputNaming.candidates(for: input, mode: mode, inputs: inputs, claimed: claimed, onClash: onClash, pdf: true) {
        case .fail(let reason): return failed(reason.rawValue, namingMessage(reason))
        case .claimed(let target, let earlier):
            // An earlier input of this run wrote (or would write) this name. The engine is not
            // run: publish could only find the name taken, and nothing is ever replaced.
            return claimedRow(file, onClash: onClash, target: target.url, by: earlier)
        case .tryInOrder(let list): tries = list
        }
        // `candidates` never returns an empty list (it fails suffix_exhausted instead).
        guard let first = tries.first else {
            return failed(OutputNaming.FailReason.suffixExhausted.rawValue, namingMessage(.suffixExhausted))
        }
        // The same rule for the outputs: a relative --out-dir joined to a working directory with a
        // newline in it would otherwise print a forged line.
        guard !tries.contains(where: { unsafePath($0.url.path) }) else { return failed("unsafe_path", unsafePathMessage) }
        // The folder must be one we can write into, or make. A dry run checks it the same way
        // (without making anything), so it fails exactly where the real run would.
        let folder = first.url.deletingLastPathComponent()
        if let problem = folderProblem(folder) { return failed("write", problem) }

        // 3. The engine. A PDF (by its name, as OutputNaming planned it) goes to the PDF engine,
        // which refuses the whole file if any chosen page is refused. Anything else goes to the
        // image engine, writing the container the name says (so a .png name always holds a PNG).
        let image: Made
        if first.isPDF {
            let result: Redact.PDFResult
            do {
                result = try Redact.pdf(url: input, redactor: redactor, options: pdfOptions,
                                        progress: { done, total in progress(file, done, total) })
            }
            catch let f as Redact.PDFFailure { return failed(f.reason, f.description) }
            catch { return failed("unreadable", "could not read the PDF") }
            switch result {
            case .refused(let refusal):
                var row = RedactRow(file: file, status: .refused, reason: refusal.reason.rawValue)
                row.pdfRefusal = refusal
                row.message = "page \(refusal.page): " + Output.redactRefusal(refusal.reason)
                return row
            case .written(let copy):
                image = .pdf(copy)
            }
        } else {
            var options = base
            options.output = .fixed(first.format)
            let result: Redact.Result
            do { result = try Redact.image(url: input, redactor: redactor, options: options) }
            catch let f as Redact.Failure { return failed(f.reason, f.description) }
            catch { return failed("unreadable", "could not read the image") }

            switch result {
            case .refused(let refusal):
                var row = RedactRow(file: file, status: .refused, reason: refusal.reason.rawValue)
                row.refusal = refusal
                row.message = Output.redactRefusal(refusal.reason)
                return row
            case .written(let written):
                image = .image(written)
            }
        }

        // 4. A dry run plans against the disk and stops; a real run publishes.
        if dryRun {
            for t in tries where claimed[OutputNaming.key(t.url)] == nil {
                if nameTaken(t.url) {
                    // What publish would say: a name that is an input by device and inode is
                    // collides_with_input under skip and error; any other taken name is a clash.
                    if onClash != .suffix && sameFileAsAnInput(t.url, inputs: inputs) {
                        return failed(OutputNaming.FailReason.collidesWithInput.rawValue, namingMessage(.collidesWithInput))
                    }
                    continue
                }
                claimed[OutputNaming.key(t.url)] = input
                return writtenRow(file, .wouldWrite, image, t, published: nil)
            }
            return noFreeName(file, onClash: onClash, base: first.url)
        }

        // The folder: --out-dir is created when the first copy is about to land there, so a run
        // that writes nothing leaves no new folder. Beside, the input's folder exists already.
        // The folders made here are remembered so an empty one can be removed at the end.
        let missing = missingFolders(folder)
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        catch { return failed("write", "cannot create \(folder.path): \(error.localizedDescription)") }
        created += missing

        for t in tries {
            do {
                // The check on the temp file before it gets its name: its bytes are exactly the
                // ones the engine approved.
                let published = try Redact.publish(image.data, to: t.url, inputs: inputs, verify: { temp in
                    guard try readBack(temp) == image.data else {
                        throw OutputError(message: "the temp file does not hold the approved bytes")
                    }
                })
                claimed[OutputNaming.key(t.url)] = input
                return writtenRow(file, .written, image, t, published: published)
            } catch Redact.PublishError.clash {
                // Taken at this moment (publish's EEXIST, so this cannot race): the next candidate
                // under suffix; skip and error have only the one.
                continue
            } catch Redact.PublishError.isInput {
                // The same file as an input by another path (a symlink or hard link): never
                // written over. Suffix tries the next name; skip and error stop here.
                if onClash == .suffix { continue }
                return failed(OutputNaming.FailReason.collidesWithInput.rawValue, namingMessage(.collidesWithInput))
            } catch let e as Redact.PublishError {
                return failed("write", e.description)
            } catch {
                return failed("write", "\(error)")
            }
        }
        return noFreeName(file, onClash: onClash, base: first.url)
    }

    /// No candidate was free: suffix ran out of names; skip and error found the base name taken.
    static func noFreeName(_ file: String, onClash: ClashPolicy, base: URL) -> RedactRow {
        guard onClash != .suffix else {
            var row = RedactRow(file: file, status: .failed, reason: OutputNaming.FailReason.suffixExhausted.rawValue)
            row.message = namingMessage(.suffixExhausted)
            return row
        }
        return clashRow(file, onClash: onClash, existing: base)
    }

    /// A written or would_write row from the engine's copy and the target it went to.
    static func writtenRow(_ file: String, _ status: RedactRow.Status, _ made: Made,
                           _ target: OutputNaming.Target, published: Redact.Published?) -> RedactRow {
        var row: RedactRow
        switch made {
        case .image(let image):
            row = RedactRow(file: file, status: status, reason: image.reason.rawValue)
            row.image = RedactRow.ImageResult(image, published: published)
            row.converted = image.converted   // the engine's view: written container vs sniffed source
        case .pdf(let copy):
            row = RedactRow(file: file, status: status, reason: pdfReason(copy).rawValue)
            row.pdf = copy                    // a PDF in, a PDF out: never converted
        }
        row.output = target.url.path
        row.published = published
        return row
    }

    /// skipped/clash under skip, failed/clash under error (suffix never gets here with a free name).
    static func clashRow(_ file: String, onClash: ClashPolicy, existing: URL) -> RedactRow {
        var row = RedactRow(file: file, status: onClash == .skip ? .skipped : .failed, reason: "clash")
        row.output = existing.path
        row.message = "\(existing.path) already exists; nothing was replaced"
        return row
    }

    /// skipped/claimed_by_earlier_input under skip, failed/claimed_by_earlier_input under error:
    /// an earlier input of this run took the base name (OutputNaming.Planned.claimed). Names the
    /// earlier input, not a file that was there before the run.
    static func claimedRow(_ file: String, onClash: ClashPolicy, target: URL, by earlier: URL) -> RedactRow {
        var row = RedactRow(file: file, status: onClash == .skip ? .skipped : .failed, reason: "claimed_by_earlier_input")
        row.output = target.path
        row.message = "\(target.path) is the copy of \(earlier.path), an earlier input of this run; nothing was replaced"
        return row
    }

    /// True when `url` (followed through a symlink, as publish does) is the same file as one of
    /// `inputs`, by device and inode.
    static func sameFileAsAnInput(_ url: URL, inputs: [URL]) -> Bool {
        guard let target = fileID(url.path) else { return false }
        return inputs.contains { fileID($0.path) == target }
    }

    /// Device and inode of the file at `path`, symlinks followed; nil when there is none.
    static func fileID(_ path: String) -> [UInt64]? {
        var st = stat()
        guard stat(path, &st) == 0 else { return nil }
        return [UInt64(UInt32(bitPattern: st.st_dev)), UInt64(st.st_ino)]
    }

    /// True when something has the name, a symlink included (lstat does not follow it).
    static func nameTaken(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0
    }

    /// The words for a naming failure.
    static func namingMessage(_ reason: OutputNaming.FailReason) -> String {
        switch reason {
        case .badName: return "the file name cannot be used for an output (a control character, a slash, or too long)"
        case .unsupportedType: return "this file type cannot be redacted"
        case .collidesWithInput: return "the output name is one of the inputs; an output never replaces an input"
        case .clash: return "the output name already exists; nothing was replaced"
        case .suffixExhausted: return "every output name up to -\(RedactDefaults.maxSuffix) is taken"
        case .escapesFolder: return "the output would land outside the chosen folder"
        }
    }

    /// The inputs as absolute file URLs, each file once, in first-seen order, plus each file that
    /// was given more than once (named once, by its first spelling). Two spellings are one file
    /// when they reach the same device and inode (symlinks followed). A path that does not exist
    /// is compared by its exact resolved spelling. Never by the naming key: that folds case and
    /// joins "ß" with "ss", which would drop a different file with no row.
    static func uniqueInputs(_ paths: [String]) -> (inputs: [URL], duplicates: [URL]) {
        var seen: [String: URL] = [:]
        var inputs: [URL] = [], duplicates: [URL] = []
        for p in paths {
            let url = URL(fileURLWithPath: stableSpelling(absolutePath(p)))
            let resolved = resolvedPath(url.path)
            let k = fileID(resolved).map { "id:\($0[0]):\($0[1])" } ?? "path:" + resolved
            if let firstSeen = seen[k] {
                if !duplicates.contains(firstSeen) { duplicates.append(firstSeen) }
                continue
            }
            seen[k] = url
            inputs.append(url)
        }
        return (inputs, duplicates)
    }

    /// realpath(3) when the file exists, else the path as given (a missing file is reported once
    /// per spelling it was given in, which is enough: it writes nothing).
    static func resolvedPath(_ path: String) -> String {
        guard let p = realpath(path, nil) else { return path }
        defer { free(p) }
        return String(cString: p)
    }

    // MARK: - Printing

    /// stdout gets `wrote:` (or `would_write:`) per copy in text mode, through `say`; stderr gets
    /// every refusal, failure and skip, and a note for a converted copy, in both modes. Every line
    /// goes through `printable`, so no control character reaches the terminal or a parser.
    static func report(_ row: RedactRow, json: Bool, dryRun: Bool, say: (String) -> Void, warn: (String) -> Void) {
        switch row.status {
        case .written, .wouldWrite:
            if !json, let out = row.output { say(printable("\(row.status == .written ? "wrote" : "would_write"): \(out)") + "\n") }
            if row.converted, let image = row.image {
                let verb = dryRun ? "would be written" : "written"
                warn(printable("cheapshot: note: \(row.file): \(image.sourceFormat) source, copy \(verb) as \(image.format.rawValue) (converted)") + "\n")
            }
        case .skipped, .failed, .refused:
            warn(printable("cheapshot: \(row.status.rawValue) \(row.file): \(row.reason): \(row.message ?? row.reason)") + "\n")
        }
    }

    // MARK: - Paths

    /// The temp-file read-back publish's check uses. A test seam: a test swaps it to prove the
    /// check refuses bytes that differ from the approved ones. Production code never changes it.
    nonisolated(unsafe) static var readBack: (URL) throws -> Data = { try Data(contentsOf: $0) }

    static let unsafePathMessage = "the path holds a control or line-separator character; nothing was read or written"

    /// True when `path` holds a C0 control (NUL included), DEL, a C1 control, U+2028 or U+2029.
    static func unsafePath(_ path: String) -> Bool {
        path.unicodeScalars.contains(where: isUnsafeScalar)
    }

    static func isUnsafeScalar(_ u: Unicode.Scalar) -> Bool {
        switch u.value {
        case 0x00...0x1F, 0x7F...0x9F, 0x2028, 0x2029: return true
        default: return false
        }
    }

    /// `text` with every unsafe scalar written as an escape (`\x1b`, `\u{2028}`), so a path can
    /// never end a line or drive the terminal. The second wall behind `unsafePath`.
    static func printable(_ text: String) -> String {
        var out = ""
        for u in text.unicodeScalars {
            if isUnsafeScalar(u) {
                out += u.value < 0x100 ? String(format: "\\x%02x", u.value) : String(format: "\\u{%04x}", u.value)
            } else {
                out.unicodeScalars.append(u)
            }
        }
        return out
    }

    /// One spelling for a path whether or not it exists yet. Foundation drops a leading "/private"
    /// from a path once it exists (so /private/tmp/out becomes /tmp/out after mkdir), which made
    /// rows of one run disagree. When the top folder after "/private" is reached through a
    /// symlink into /private (macOS's /tmp, /var, /etc), the short spelling is used from the start.
    static func stableSpelling(_ path: String) -> String {
        let prefix = "/private/"
        guard path.hasPrefix(prefix) else { return path }
        let rest = String(path.dropFirst(prefix.count - 1))          // "/tmp/x"
        guard let top = rest.split(separator: "/").first.map({ "/" + $0 }) else { return path }
        guard resolvedPath(top) == "/private" + top else { return path }
        return rest
    }

    /// Why copies cannot go into `folder`, or nil when they can: it is a folder, or it does not
    /// exist and its nearest existing ancestor is a folder this user can write into. Makes nothing.
    /// The dry run and the real run both ask this before the engine runs, so a dry run fails an
    /// --out-dir exactly where the real run would (CHE-206).
    static func folderProblem(_ folder: URL) -> String? {
        var url = folder
        var missing: [URL] = []   // the folders mkdir would make, innermost first
        while true {
            var st = stat()
            let found = stat(url.path, &st) == 0
            let err = errno
            if !found, lstat(url.path, &st) == 0 {
                // Something has the name but stat cannot follow it: a symlink to nothing, or a loop.
                // The real run's mkdir would stop on it, so it is not a missing folder to make.
                return "cannot create \(folder.path): \(url.path) is a symlink that leads to no folder"
            }
            if !found, err == ENAMETOOLONG {
                // A name over the volume's limit is not missing: mkdir would fail on it after the
                // engine ran, so the dry run must not walk up past it and promise a write.
                return "cannot create \(folder.path): \(url.path) is too long a name"
            }
            if found {   // follows symlinks: a symlinked folder is fine
                guard (st.st_mode & S_IFMT) == S_IFDIR else {
                    return "cannot create \(folder.path): \(url.path) is not a folder"
                }
                // Under a missing parent stat says ENOENT, not ENAMETOOLONG, for an overlong name,
                // so every folder still to make is held to the existing folder's name limit here
                // (Astra review of #331), outermost first, as mkdir would meet them.
                let limit = pathconf(url.path, _PC_NAME_MAX)
                if limit > 0, let long = missing.reversed().first(where: { $0.lastPathComponent.utf8.count > limit }) {
                    return "cannot create \(folder.path): \(long.path) is too long a name"
                }
                // The folder itself, or the ancestor a new folder would be made in, must take new
                // entries: write and search access, the same thing publish's temp file needs.
                guard access(url.path, W_OK | X_OK) == 0 else {
                    return url == folder ? "cannot write into \(folder.path): permission denied"
                                         : "cannot create \(folder.path): \(url.path) is not writable"
                }
                return nil
            }
            missing.append(url)
            let up = url.deletingLastPathComponent()
            if up.path == url.path { return "cannot create \(folder.path)" }
            url = up
        }
    }

    /// The folders that do not exist yet on the way to `folder`, outermost first.
    static func missingFolders(_ folder: URL) -> [URL] {
        var missing: [URL] = []
        var url = folder
        while !FileManager.default.fileExists(atPath: url.path) {
            missing.insert(url, at: 0)
            let up = url.deletingLastPathComponent()
            if up.path == url.path { break }
            url = up
        }
        return missing
    }

    /// One JSON result row. Counts, boxes, rule names and metadata kinds only: never text, never a
    /// metadata value (rule 30).
    static func redactResultJSON(_ row: RedactRow) -> [String: Any] {
        var o: [String: Any] = ["file": row.file, "status": row.status.rawValue, "reason": row.reason]
        switch row.status {
        case .written, .wouldWrite:
            if let copy = row.pdf {
                // A PDF copy (parity plan 4.2): page facts and counts only, never page text.
                if let out = row.output { o["output"] = out }
                o["format"] = "pdf"
                o["source_format"] = "pdf"
                o["converted"] = false
                o["page_count"] = copy.pageCount
                o["pages_written"] = copy.pagesWritten
                o["dpi"] = copy.dpi
                o["page_encoding"] = "jpeg"   // each page is one JPEG picture (DCT), no text layer
                o["pages"] = copy.pages.map { p -> [String: Any] in
                    ["n": p.n, "box_count": p.boxCount, "layer_boxes": p.layerBoxes,
                     "ocr_status": p.ocrStatus.rawValue, "blank": p.blank]
                }
                o["box_count"] = boxCount(copy)
                o["bytes"] = row.published?.bytes ?? copy.data.count
                o["sha256"] = row.published?.sha256 ?? copy.sha256
                break
            }
            guard let image = row.image else { break }
            if let out = row.output { o["output"] = out }
            o["format"] = image.format.rawValue
            o["source_format"] = image.sourceFormat
            o["converted"] = row.converted
            o["width"] = image.width; o["height"] = image.height; o["frames"] = image.frames
            // What was painted, padded and clipped the way Masker paints it, in source pixels.
            o["boxes"] = image.boxes.map { b -> [String: Any] in
                let r = Masker.painted(b.rect, width: image.width, height: image.height)
                // jsonBBox, not Int(_:): a non-finite or huge edge would trap the conversion.
                return ["reason": b.reason.rawValue, "bbox": jsonBBox(r)]
            }
            o["box_count"] = image.boxes.count
            o["redactions"] = image.report.counts      // rule name -> count
            o["ocr_status"] = image.ocrStatus.rawValue
            o["retried"] = image.retried
            o["screenshot_like"] = image.screenshotLike
            o["rounds"] = image.rounds
            o["metadata_found"] = image.metadataFound  // kinds only
            o["bytes"] = image.bytes
            o["sha256"] = image.sha256
        case .refused:
            o["error"] = row.message ?? row.reason
            if let r = row.refusal {
                o["retried"] = r.retried; o["screenshot_like"] = r.screenshotLike; o["rounds"] = r.rounds
            }
            if let r = row.pdfRefusal { o["page"] = r.page; o["page_count"] = r.pageCount }
        case .skipped, .failed:
            o["error"] = row.message ?? row.reason
            if let out = row.output { o["output"] = out }
        }
        return o
    }
}

// In an extension, so ImageResult keeps its memberwise init (the JSON tests build one directly).
extension CLI.RedactRow.ImageResult {
    init(_ image: Redact.Image, published: Redact.Published?) {
        format = image.format; sourceFormat = image.sourceFormat
        width = image.width; height = image.height; frames = image.frames
        boxes = image.boxes; report = image.report
        ocrStatus = image.ocrStatus; retried = image.retried
        screenshotLike = image.screenshotLike; rounds = image.rounds
        metadataFound = image.metadataFound
        // A written row reports what landed on disk; a dry run reports the planned copy.
        bytes = published?.bytes ?? image.data.count
        sha256 = published?.sha256 ?? image.sha256
    }
}
