// Swift. Test gaps in `cheapshot redact` (CHE-766), the ones no engine run is needed for: the
// row helpers, the JSON row, the printed lines, the path and folder checks, the empty-rules usage
// error, and the naming failures that end a row before the engine is called. Nothing here calls
// Vision, so this file needs no Vision lock.
//
// The gap list these close is docs/analysis/test-gaps-redact-command.md. The rows that do need the
// engine are in RedactCommandGapVisionTests.swift.
import XCTest
@testable import CheapshotCLI
@testable import CheapshotCore

final class RedactCommandGapTests: XCTestCase {
    var tmp: URL!
    let fm = FileManager.default

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cheapshot-redact-gap-\(UUID().uuidString)")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        // No test here swaps a seam, but a leak from one would break every later redact test.
        Redact.publishOps = .live
        CLI.readBack = { try Data(contentsOf: $0) }
        // A test that made a folder read-only puts it back first; this is the safety net.
        if let e = fm.enumerator(atPath: tmp.path) {
            for case let p as String in e { chmod(tmp.appendingPathComponent(p).path, 0o755) }
        }
        try? fm.removeItem(at: tmp)
    }

    // MARK: - Running the command

    struct Run { var code: Int32; var out: String; var err: String }

    /// `cheapshot <args>` with the ledger and allow file kept inside `tmp` (as RedactCommandTests.run).
    func run(_ args: [String]) async -> Run {
        final class Box { var out = "", err = "" }
        let box = Box()
        let env = ["CHEAPSHOT_HOME": tmp.path, "TMPDIR": tmp.path]
        let io = CLIIO(out: { box.out += $0 }, err: { box.err += $0 }, readStdin: { "" },
                       environment: env, home: tmp.path, isInteractive: false)
        let code = await CLI.run(arguments: args, io: io)
        return Run(code: code, out: box.out, err: box.err)
    }

    /// The --json row for `path` (compared as an absolute, standardized path).
    func row(_ r: Run, _ path: URL, file: StaticString = #filePath, line: UInt = #line) throws -> [String: Any] {
        let j = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(r.out.utf8)) as? [String: Any],
                              "stdout is not one JSON object: \(r.out)", file: file, line: line)
        let rows = try XCTUnwrap(j["results"] as? [[String: Any]], "\(j)", file: file, line: line)
        let want = path.standardizedFileURL.path
        return try XCTUnwrap(rows.first { ($0["file"] as? String) == want }, "no row for \(want) in \(j)", file: file, line: line)
    }

    /// A file with these bytes. The naming tests never reach the engine, so the bytes do not matter.
    @discardableResult
    func junk(_ name: String) throws -> URL {
        let url = tmp.appendingPathComponent(name)
        try Data("not an image".utf8).write(to: url)
        return url
    }

    // MARK: - The empty-rules usage error (RedactCommand.swift:96-99)

    /// A redactor with no rules, or with a rule that did not compile, is a usage error for the run:
    /// exit 2, one stderr line, nothing read or written. The parser never builds such a redactor, so
    /// this calls runRedact directly, the way Runner.swift:54 does.
    func testRulesThatRedactNothingAreAUsageError() throws {
        let p = try junk("p.png")
        let r = Options.RedactOptions(paths: [p.path], destination: .beside)
        let opts = Options(command: .redact(r))
        let bad = Rule(name: "broken", pattern: "(", options: [])
        for (label, redactor) in [("no rules", Redactor(rules: [])), ("does not compile", Redactor(rules: [bad]))] {
            final class Box { var out = "", err = "" }
            let box = Box()
            let io = CLIIO(out: { box.out += $0 }, err: { box.err += $0 }, readStdin: { "" },
                           environment: ["CHEAPSHOT_HOME": tmp.path], home: tmp.path, isInteractive: false)
            XCTAssertEqual(CLI.runRedact(opts, r, redactor: redactor, io: io), 2, label)
            XCTAssertEqual(box.err, "cheapshot: redact: the rules redact nothing (none given, or one did not compile)\ntry: cheapshot --help\n", label)
            XCTAssertEqual(box.out, "", label)
        }
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: tmp.path), ["p.png"], "nothing written, no ledger")
    }

    // MARK: - Naming failures before the engine (RedactCommand.swift:286, namingMessage)

    /// A type the CLI cannot write, and a name with no extension, fail unsupported_type with the
    /// namingMessage words; a colon in the name fails bad_name. None reaches the engine.
    func testUnsupportedTypeAndBadNameFailBeforeTheEngine() async throws {
        let txt = try junk("notes.txt"), bare = try junk("README"), colon = try junk("a:b.png")
        let r = await run(["redact", "--json", "--beside", txt.path, bare.path, colon.path])
        XCTAssertEqual(r.code, 1, r.err)
        for u in [txt, bare] {
            let o = try row(r, u)
            XCTAssertEqual(o["status"] as? String, "failed", u.lastPathComponent)
            XCTAssertEqual(o["reason"] as? String, "unsupported_type", u.lastPathComponent)
            XCTAssertEqual(o["error"] as? String, "this file type cannot be redacted", u.lastPathComponent)
            XCTAssertNil(o["output"], "a naming failure has no output path")
        }
        let c = try row(r, colon)
        XCTAssertEqual(c["reason"] as? String, "bad_name")
        XCTAssertEqual(c["error"] as? String, "the file name cannot be used for an output (a control character, a slash, or too long)")
        XCTAssertTrue(r.err.contains("cheapshot: failed \(txt.path): unsupported_type: this file type cannot be redacted\n"), r.err)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: tmp.path).sorted(), ["README", "a:b.png", "notes.txt"])
    }

    /// Near the 255-byte name cap: input 1's base name is input 2 (an input is never a candidate) and
    /// its -2 name is 257 bytes, so suffix runs out (suffix_exhausted); input 2's own base name is
    /// 264 bytes, so it is bad_name. Both fail before the engine, and nothing is written.
    func testNamesPastTheByteCapFailSuffixExhaustedAndBadName() async throws {
        let stem = String(repeating: "a", count: 242)
        let first = try junk(stem + ".png")                 // 246 bytes
        let second = try junk(stem + "-redacted.png")       // 255 bytes: input 1's base output name
        XCTAssertEqual(second.lastPathComponent.utf8.count, 255, "OutputNaming.maxNameBytes")
        let r = await run(["redact", "--json", "--beside", first.path, second.path])
        XCTAssertEqual(r.code, 1, r.err)
        let a = try row(r, first), b = try row(r, second)
        XCTAssertEqual(a["reason"] as? String, "suffix_exhausted")
        XCTAssertEqual(a["error"] as? String, "every output name up to -\(RedactDefaults.maxSuffix) is taken")
        XCTAssertEqual(b["reason"] as? String, "bad_name")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: tmp.path).count, 2, "nothing written")
    }

    /// The six naming words, pinned (the CLI prints them and puts them in JSON).
    func testNamingMessageWords() {
        let want: [OutputNaming.FailReason: String] = [
            .badName: "the file name cannot be used for an output (a control character, a slash, or too long)",
            .unsupportedType: "this file type cannot be redacted",
            .collidesWithInput: "the output name is one of the inputs; an output never replaces an input",
            .clash: "the output name already exists; nothing was replaced",
            .suffixExhausted: "every output name up to -999 is taken",
            .escapesFolder: "the output would land outside the chosen folder",
        ]
        for (reason, words) in want { XCTAssertEqual(CLI.namingMessage(reason), words, reason.rawValue) }
    }

    // MARK: - Row helpers (noFreeName, clashRow, claimedRow)

    /// No free name: suffix fails suffix_exhausted with no output; skip and error give the clash row
    /// (skipped or failed) naming the base output.
    func testNoFreeNameByPolicy() {
        let base = URL(fileURLWithPath: "/x/out/a-redacted.png")
        let s = CLI.noFreeName("/x/a.png", onClash: .suffix, base: base)
        XCTAssertEqual(s.status, .failed); XCTAssertEqual(s.reason, "suffix_exhausted")
        XCTAssertEqual(s.message, CLI.namingMessage(.suffixExhausted)); XCTAssertNil(s.output)
        for (policy, status) in [(ClashPolicy.skip, CLI.RedactRow.Status.skipped), (.error, .failed)] {
            let r = CLI.noFreeName("/x/a.png", onClash: policy, base: base)
            XCTAssertEqual(r.status, status, policy.rawValue)
            XCTAssertEqual(r.reason, "clash", policy.rawValue)
            XCTAssertEqual(r.output, base.path, policy.rawValue)
            XCTAssertEqual(r.message, "/x/out/a-redacted.png already exists; nothing was replaced", policy.rawValue)
        }
    }

    /// claimed_by_earlier_input: skipped under skip, failed under error, naming the earlier input
    /// (not a file that was there before the run).
    func testClaimedRowNamesTheEarlierInput() {
        let target = URL(fileURLWithPath: "/x/out/a-redacted.png"), earlier = URL(fileURLWithPath: "/x/one/a.png")
        for (policy, status) in [(ClashPolicy.skip, CLI.RedactRow.Status.skipped), (.error, .failed)] {
            let r = CLI.claimedRow("/x/two/a.png", onClash: policy, target: target, by: earlier)
            XCTAssertEqual(r.status, status, policy.rawValue)
            XCTAssertEqual(r.reason, "claimed_by_earlier_input")
            XCTAssertEqual(r.output, target.path)
            XCTAssertEqual(r.message, "/x/out/a-redacted.png is the copy of /x/one/a.png, an earlier input of this run; nothing was replaced")
        }
    }

    // MARK: - The JSON row (redactResultJSON)

    /// Failed and skipped rows: `error` is the message, or the reason when there is none; `output`
    /// only when the row has one.
    func testResultJSONForFailedAndSkippedRows() {
        var failed = CLI.RedactRow(file: "/x/a.png", status: .failed, reason: "clash")
        failed.output = "/x/a-redacted.png"; failed.message = "taken"
        let f = CLI.redactResultJSON(failed)
        XCTAssertEqual(f["error"] as? String, "taken"); XCTAssertEqual(f["output"] as? String, "/x/a-redacted.png")
        XCTAssertEqual(Set(f.keys), ["file", "status", "reason", "error", "output"])

        let skipped = CLI.redactResultJSON(CLI.RedactRow(file: "/x/b.png", status: .skipped, reason: "clash"))
        XCTAssertEqual(skipped["error"] as? String, "clash", "no message: the reason stands in")
        XCTAssertEqual(Set(skipped.keys), ["file", "status", "reason", "error"])
    }

    /// Refused rows: an image refusal adds retried, screenshot_like and rounds; a PDF refusal adds
    /// page and page_count; neither adds the other's keys.
    func testResultJSONForRefusedRows() {
        var image = CLI.RedactRow(file: "/x/a.png", status: .refused, reason: "unread")
        image.refusal = Redact.Refusal(reason: .unread, retried: true, screenshotLike: true, rounds: 0)
        image.message = "words"
        let i = CLI.redactResultJSON(image)
        XCTAssertEqual(i["error"] as? String, "words")
        XCTAssertEqual(i["retried"] as? Bool, true); XCTAssertEqual(i["screenshot_like"] as? Bool, true)
        XCTAssertEqual(i["rounds"] as? Int, 0)
        XCTAssertNil(i["page"]); XCTAssertNil(i["page_count"])

        var pdf = CLI.RedactRow(file: "/x/r.pdf", status: .refused, reason: "verify_failed")
        pdf.pdfRefusal = Redact.PDFRefusal(page: 3, reason: .verifyFailed, pageCount: 7)
        let p = CLI.redactResultJSON(pdf)
        XCTAssertEqual(p["error"] as? String, "verify_failed", "no message: the reason stands in")
        XCTAssertEqual(p["page"] as? Int, 3); XCTAssertEqual(p["page_count"] as? Int, 7)
        XCTAssertNil(p["retried"]); XCTAssertNil(p["rounds"])
    }

    /// A written or would_write row with no engine result carries only file, status and reason (the
    /// `guard let image else break` at RedactCommand.swift:634); an image row with no output has no
    /// output key.
    func testResultJSONForWrittenRowsWithoutAResultOrOutput() {
        let bare = CLI.redactResultJSON(CLI.RedactRow(file: "/x/a.png", status: .written, reason: "masked"))
        XCTAssertEqual(Set(bare.keys), ["file", "status", "reason"])

        var planned = CLI.RedactRow(file: "/x/a.png", status: .wouldWrite, reason: "no_text")
        planned.image = CLI.RedactRow.ImageResult(format: .png, sourceFormat: "webp", width: 4, height: 3, frames: 1,
                                                  boxes: [], report: RedactionReport(counts: [:]), ocrStatus: .ok,
                                                  retried: false, screenshotLike: false, rounds: 1,
                                                  metadataFound: ["exif"], bytes: 9, sha256: "cd")
        planned.converted = true
        let o = CLI.redactResultJSON(planned)
        XCTAssertNil(o["output"])
        XCTAssertEqual(o["status"] as? String, "would_write")
        XCTAssertEqual(o["converted"] as? Bool, true); XCTAssertEqual(o["source_format"] as? String, "webp")
        XCTAssertEqual(o["box_count"] as? Int, 0); XCTAssertEqual(o["metadata_found"] as? [String], ["exif"])
    }

    // MARK: - Printed lines (report)

    /// What `report` prints for each status: wrote/would_write on stdout (text mode only), the
    /// converted note in both wordings, and skip/fail/refuse lines with the reason standing in for a
    /// missing message. A control character in a path is escaped.
    func testReportLines() {
        func lines(_ row: CLI.RedactRow, json: Bool = false, dryRun: Bool = false) -> (out: [String], err: [String]) {
            var out: [String] = [], err: [String] = []
            CLI.report(row, json: json, dryRun: dryRun, say: { out.append($0) }, warn: { err.append($0) })
            return (out, err)
        }
        var w = CLI.RedactRow(file: "/x/a.webp", status: .written, reason: "no_text")
        w.output = "/x/a-redacted.png"
        XCTAssertEqual(lines(w).out, ["wrote: /x/a-redacted.png\n"])
        XCTAssertEqual(lines(w, json: true).out, [], "--json: the JSON names the output, not a wrote: line")

        var p = w; p.status = .wouldWrite
        XCTAssertEqual(lines(p, dryRun: true).out, ["would_write: /x/a-redacted.png\n"])

        w.converted = true
        w.image = CLI.RedactRow.ImageResult(format: .png, sourceFormat: "webp", width: 1, height: 1, frames: 1, boxes: [],
                                            report: RedactionReport(counts: [:]), ocrStatus: .ok, retried: false,
                                            screenshotLike: false, rounds: 1, metadataFound: [], bytes: 1, sha256: "")
        XCTAssertEqual(lines(w, json: true).err, ["cheapshot: note: /x/a.webp: webp source, copy written as png (converted)\n"],
                       "the note goes to stderr in --json mode too")
        XCTAssertEqual(lines(w, dryRun: true).err, ["cheapshot: note: /x/a.webp: webp source, copy would be written as png (converted)\n"])
        var noImage = w; noImage.image = nil
        XCTAssertEqual(lines(noImage).err, [], "converted with no image result prints no note")

        let missing = CLI.RedactRow(file: "/x/g\u{1b}.png", status: .failed, reason: "missing")
        XCTAssertEqual(lines(missing).err, ["cheapshot: failed /x/g\\x1b.png: missing: missing\n"])
        XCTAssertEqual(lines(missing).out, [])
    }

    // MARK: - Paths

    /// The unsafe-path set's edges: C0 and DEL through C1 are unsafe, U+2028 and U+2029 are, and the
    /// scalars just outside each range are not.
    func testUnsafeScalarEdges() {
        let unsafe: [UInt32] = [0x00, 0x1F, 0x7F, 0x9F, 0x2028, 0x2029]
        let safe: [UInt32] = [0x20, 0x7E, 0xA0, 0x2027, 0x202A, 0xFEFF]
        for v in unsafe { XCTAssertTrue(CLI.isUnsafeScalar(Unicode.Scalar(v)!), String(v, radix: 16)) }
        for v in safe { XCTAssertFalse(CLI.isUnsafeScalar(Unicode.Scalar(v)!), String(v, radix: 16)) }
        XCTAssertTrue(CLI.unsafePath("/x/a\u{2028}b.png"))
        XCTAssertFalse(CLI.unsafePath("/x/caf\u{E9}.png"))
        XCTAssertEqual(CLI.printable("a\u{7f}b\u{2029}c"), "a\\x7fb\\u{2029}c")
    }

    /// nameTaken uses lstat, so a dangling symlink takes a name; fileID and sameFileAsAnInput follow
    /// symlinks, so the same link is no file and no input.
    func testDanglingSymlinkIsTakenButIsNoInput() throws {
        let input = try junk("in.png")
        let dangling = tmp.appendingPathComponent("dangling.png")
        try fm.createSymbolicLink(atPath: dangling.path, withDestinationPath: tmp.appendingPathComponent("nowhere").path)
        XCTAssertTrue(CLI.nameTaken(dangling))
        XCTAssertNil(CLI.fileID(dangling.path))
        XCTAssertFalse(CLI.sameFileAsAnInput(dangling, inputs: [input]))
        XCTAssertFalse(CLI.nameTaken(tmp.appendingPathComponent("free.png")))

        let toInput = tmp.appendingPathComponent("to-input.png")
        try fm.createSymbolicLink(atPath: toInput.path, withDestinationPath: input.path)
        XCTAssertTrue(CLI.sameFileAsAnInput(toInput, inputs: [input]), "followed to the input")
    }

    /// A missing path is compared by its exact spelling: given twice, it is one input and one
    /// duplicate; two spellings that differ only in case stay two inputs (the naming key's case
    /// fold is never used here).
    func testUniqueInputsForMissingPaths() {
        let gone = tmp.appendingPathComponent("gone.png").path, other = tmp.appendingPathComponent("Gone.png").path
        let (inputs, duplicates) = CLI.uniqueInputs([gone, other, gone, gone])
        XCTAssertEqual(inputs.map(\.lastPathComponent), ["gone.png", "Gone.png"])
        XCTAssertEqual(duplicates.map(\.lastPathComponent), ["gone.png"], "named once, by its first spelling")
    }

    /// folderProblem's sentences: nil for a writable folder or one that can be made; "is not a
    /// folder" for a file on the way. The read-only sentences have their own test below.
    func testFolderProblemSentences() throws {
        XCTAssertNil(CLI.folderProblem(tmp))
        XCTAssertNil(CLI.folderProblem(tmp.appendingPathComponent("new/deeper")))

        let file = try junk("plain")
        XCTAssertEqual(CLI.folderProblem(file), "cannot create \(file.path): \(file.path) is not a folder")
        let under = file.appendingPathComponent("sub")
        XCTAssertEqual(CLI.folderProblem(under), "cannot create \(under.path): \(file.path) is not a folder")
    }

    /// folderProblem and symlinks (CHE-206). A symlink to a folder is fine, as publish opens it on
    /// purpose (~/Dropbox is one). A symlink to a file is not a folder. A symlink that leads nowhere
    /// (dangling, or a loop) is refused too, as is any path under one: the real run could not make
    /// the folder there, so a dry run must not promise a write into it.
    func testFolderProblemAndSymlinks() throws {
        let real = tmp.appendingPathComponent("real")
        try fm.createDirectory(at: real, withIntermediateDirectories: true)
        let toFolder = tmp.appendingPathComponent("to-folder")
        try fm.createSymbolicLink(atPath: toFolder.path, withDestinationPath: real.path)
        XCTAssertNil(CLI.folderProblem(toFolder))
        XCTAssertNil(CLI.folderProblem(toFolder.appendingPathComponent("new")))

        let plain = try junk("plain")
        let toFile = tmp.appendingPathComponent("to-file")
        try fm.createSymbolicLink(atPath: toFile.path, withDestinationPath: plain.path)
        XCTAssertEqual(CLI.folderProblem(toFile), "cannot create \(toFile.path): \(toFile.path) is not a folder")

        let dangling = tmp.appendingPathComponent("dangling")
        try fm.createSymbolicLink(atPath: dangling.path, withDestinationPath: tmp.appendingPathComponent("nowhere").path)
        let loopA = tmp.appendingPathComponent("loop-a"), loopB = tmp.appendingPathComponent("loop-b")
        try fm.createSymbolicLink(atPath: loopA.path, withDestinationPath: loopB.path)
        try fm.createSymbolicLink(atPath: loopB.path, withDestinationPath: loopA.path)
        for link in [dangling, loopA] {
            XCTAssertEqual(CLI.folderProblem(link), "cannot create \(link.path): \(link.path) is a symlink that leads to no folder")
            let under = link.appendingPathComponent("sub")
            XCTAssertEqual(CLI.folderProblem(under), "cannot create \(under.path): \(link.path) is a symlink that leads to no folder")
        }
    }

    /// A missing --out-dir with a name over the volume's 255-byte limit is a problem, not a folder
    /// to make (CHE-206 review): mkdir would refuse it after the engine ran.
    func testFolderProblemRefusesANameTooLong() {
        let long = tmp.appendingPathComponent(String(repeating: "x", count: 300))
        XCTAssertEqual(CLI.folderProblem(long), "cannot create \(long.path): \(long.path) is too long a name")
        let under = long.appendingPathComponent("sub")
        let problem = CLI.folderProblem(under) ?? ""
        XCTAssertTrue(problem.hasPrefix("cannot create \(under.path): ") && problem.hasSuffix(" is too long a name"), problem)
    }

    /// An overlong name below a missing parent (Astra review of #331): stat says ENOENT there, not
    /// ENAMETOOLONG, so the walk up must still hold each folder it would make to the name limit.
    /// A dry run and a real run both fail it before the engine runs, and nothing is made.
    func testFolderProblemRefusesANameTooLongUnderAMissingParent() async throws {
        let parent = tmp.appendingPathComponent("missing")
        let long = parent.appendingPathComponent(String(repeating: "y", count: 300))
        for dir in [long, long.appendingPathComponent("sub")] {
            XCTAssertEqual(CLI.folderProblem(dir), "cannot create \(dir.path): \(long.path) is too long a name")
        }
        XCTAssertNil(CLI.folderProblem(parent.appendingPathComponent(String(repeating: "y", count: 255))), "255 bytes is within the limit")

        let input = try junk("in.png")
        for dry in [true, false] {
            let r = await run(["redact", "--json", "--no-ledger", "--out-dir", long.path] + (dry ? ["--dry-run"] : []) + [input.path])
            let row = try row(r, input)
            XCTAssertEqual(row["status"] as? String, "failed", "dry \(dry): \(row)")
            XCTAssertEqual(row["reason"] as? String, "write", "dry \(dry): \(row)")
        }
        XCTAssertFalse(fm.fileExists(atPath: parent.path), "the missing parent is never made")
    }

    /// The dry run and the real run fail one --out-dir the same way (CHE-206): a regular file, a
    /// symlink to one, and a symlink that leads nowhere are each failed/write with one message,
    /// before the engine runs (so the junk input is never read), and nothing is made on disk.
    func testDryRunAndRealRunRefuseABadOutDirAlike() async throws {
        let input = try junk("in.png")
        let plain = try junk("plain")
        let toFile = tmp.appendingPathComponent("to-file")
        try fm.createSymbolicLink(atPath: toFile.path, withDestinationPath: plain.path)
        let dangling = tmp.appendingPathComponent("dangling")
        try fm.createSymbolicLink(atPath: dangling.path, withDestinationPath: tmp.appendingPathComponent("nowhere").path)
        for dir in [plain, toFile, dangling, dangling.appendingPathComponent("sub")] {
            var messages: [String] = []
            for dry in [true, false] {
                let r = await run(["redact", "--json", "--no-ledger", "--out-dir", dir.path] + (dry ? ["--dry-run"] : []) + [input.path])
                let row = try row(r, input)
                XCTAssertEqual(row["status"] as? String, "failed", "\(dir.lastPathComponent) dry \(dry): \(row)")
                XCTAssertEqual(row["reason"] as? String, "write", "\(dir.lastPathComponent) dry \(dry): \(row)")
                messages.append(row["error"] as? String ?? "")
            }
            XCTAssertEqual(messages[0], messages[1], "one message for the dry run and the real run")
        }
        XCTAssertFalse(fm.fileExists(atPath: tmp.appendingPathComponent("nowhere").path), "nothing made behind the dangling link")
    }

    /// folderProblem on a read-only folder: "permission denied" for the folder itself, "is not
    /// writable" for the ancestor a new folder would be made in. Root ignores permission bits.
    func testFolderProblemReadOnlySentences() throws {
        try XCTSkipIf(geteuid() == 0, "POSIX permissions are bypassed by root")
        let ro = tmp.appendingPathComponent("ro")
        try fm.createDirectory(at: ro, withIntermediateDirectories: true)
        XCTAssertEqual(chmod(ro.path, 0o555), 0)
        defer { chmod(ro.path, 0o755) }
        XCTAssertEqual(CLI.folderProblem(ro), "cannot write into \(ro.path): permission denied")
        let fresh = ro.appendingPathComponent("new/deeper")
        XCTAssertEqual(CLI.folderProblem(fresh), "cannot create \(fresh.path): \(ro.path) is not writable")
    }
}
