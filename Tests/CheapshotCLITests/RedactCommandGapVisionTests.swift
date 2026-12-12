// Swift. Test gaps in `cheapshot redact` (CHE-766) that need the real engine: each test runs Vision
// at least once, so run this file under the Vision lock, like RedactCommandTests.swift. An
// extension of RedactCommandTests, so it shares that class's fixtures, its `run` helper and its
// tearDown, which puts Redact.publishOps and CLI.readBack back after every test.
//
// The gap list these close is docs/analysis/test-gaps-redact-command.md.
import XCTest
@testable import CheapshotCLI
@testable import CheapshotCore

extension RedactCommandTests {

    // MARK: - Names claimed by an earlier input

    /// Two inputs with one output name under skip and error: the first writes it, the second is
    /// claimed_by_earlier_input (skipped, or failed under error) and names the first input. By the
    /// source (RedactCommand.swift, the .claimed return), the second never reaches the engine;
    /// this test does not check that. A dry run plans the same rows.
    func testGapClaimedByAnEarlierInputUnderSkipAndError() async throws {
        let a = try photo("a.png", in: tmp.appendingPathComponent("x"))
        let a2 = try photo("a.png", in: tmp.appendingPathComponent("y"))
        for (policy, status, code) in [("skip", "skipped", Int32(0)), ("error", "failed", 1)] {
            for dry in [true, false] {
                let out = tmp.appendingPathComponent("out-\(policy)-\(dry)")
                let r = await run(["redact", "--json", "--on-clash", policy, "--out-dir", out.path] + (dry ? ["--dry-run"] : [])
                                  + [a.path, a2.path])
                let label = "\(policy) dry-run \(dry)"
                XCTAssertEqual(r.code, code, "\(label): \(r.err)")
                let j = try json(r)
                let target = out.appendingPathComponent("a-redacted.png").path
                XCTAssertEqual(try row(j, a)["status"] as? String, dry ? "would_write" : "written", label)
                let second = try row(j, a2)
                XCTAssertEqual(second["status"] as? String, status, label)
                XCTAssertEqual(second["reason"] as? String, "claimed_by_earlier_input", label)
                XCTAssertEqual(second["output"] as? String, target, label)
                XCTAssertEqual(second["error"] as? String,
                               "\(target) is the copy of \(a.path), an earlier input of this run; nothing was replaced", label)
                XCTAssertEqual(listing(out), dry ? nil : ["a-redacted.png"], label)
            }
        }
    }

    /// A refused row claims nothing (RedactCommand.swift:147-148): under skip, a later input with
    /// the same output name still writes it.
    func testGapARefusedRowLeavesItsNameFree() async throws {
        let refused = try unreadShot("a.png", in: tmp.appendingPathComponent("x"))
        let good = try photo("a.png", in: tmp.appendingPathComponent("y"))
        let out = tmp.appendingPathComponent("out")
        let r = await run(["redact", "--json", "--on-clash", "skip", "--out-dir", out.path, refused.path, good.path])
        XCTAssertEqual(r.code, 3, r.err)
        let j = try json(r)
        XCTAssertEqual(try row(j, refused)["status"] as? String, "refused")
        XCTAssertEqual(try row(j, good)["status"] as? String, "written")
        XCTAssertEqual(try row(j, good)["output"] as? String, out.appendingPathComponent("a-redacted.png").path)
    }

    // MARK: - Clashes in a dry run and at publish time

    /// A dry run under skip and error with a plain file at the output name: skipped/clash (exit 0)
    /// and failed/clash (exit 1), naming that file, which keeps its bytes. RedactCommand.swift:359.
    func testGapDryRunClashUnderSkipAndError() async throws {
        let p = try photo("p.png")
        let out = tmp.appendingPathComponent("out")
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        let existing = out.appendingPathComponent("p-redacted.png")
        let keep = Data("someone else's file".utf8)
        try keep.write(to: existing)
        for (policy, status, code) in [("skip", "skipped", Int32(0)), ("error", "failed", 1)] {
            let r = await run(["redact", "--json", "--dry-run", "--on-clash", policy, "--out-dir", out.path, p.path])
            XCTAssertEqual(r.code, code, "\(policy): \(r.err)")
            let o = try row(try json(r), p)
            XCTAssertEqual(o["status"] as? String, status, policy)
            XCTAssertEqual(o["reason"] as? String, "clash", policy)
            XCTAssertEqual(o["output"] as? String, existing.path, policy)
            XCTAssertEqual(o["error"] as? String, "\(existing.path) already exists; nothing was replaced", policy)
        }
        XCTAssertEqual(try Data(contentsOf: existing), keep)
        XCTAssertEqual(listing(out), ["p-redacted.png"])
    }

    /// A name that appears between planning and publish under error is failed/clash, exit 1, and the
    /// planted file keeps its bytes (suffix and skip are in testClashAtPublishTimeTakesTheNextCandidate).
    func testGapClashAtPublishTimeUnderError() async throws {
        let p = try photo("race.png")
        let out = tmp.appendingPathComponent("out")
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        let planted = Data("planted during the run".utf8)
        var ops = Redact.PublishOps.live
        // Before the link, another process "creates" the final name.
        ops.link = { dirfd, from, to in
            let fd = openat(dirfd, to, O_WRONLY | O_CREAT | O_EXCL, 0o644)
            if fd >= 0 { _ = planted.withUnsafeBytes { write(fd, $0.baseAddress, planted.count) }; close(fd) }
            return linkat(dirfd, from, dirfd, to, 0)
        }
        Redact.publishOps = ops
        let r = await run(["redact", "--json", "--on-clash", "error", "--out-dir", out.path, p.path])
        XCTAssertEqual(r.code, 1, r.err)
        let o = try row(try json(r), p)
        XCTAssertEqual(o["status"] as? String, "failed"); XCTAssertEqual(o["reason"] as? String, "clash")
        XCTAssertEqual(listing(out), ["race-redacted.png"])
        XCTAssertEqual(try Data(contentsOf: out.appendingPathComponent("race-redacted.png")), planted)
    }

    /// Suffix with no free name after the engine ran: the base output name is 255 bytes and taken
    /// by a plain file, and its -2 name would be over the cap, so the only candidate is taken. The dry
    /// run (RedactCommand.swift:359) and the real run (publish's clash, then :396) both fail
    /// suffix_exhausted and leave the file alone.
    func testGapSuffixRunsOutAfterTheEngine() async throws {
        let stem = String(repeating: "b", count: 242)
        let p = try photo(stem + ".png")
        let taken = tmp.appendingPathComponent(stem + "-redacted.png")
        let keep = Data("someone else's file".utf8)
        try keep.write(to: taken)
        for dry in [true, false] {
            let r = await run(["redact", "--json", "--beside"] + (dry ? ["--dry-run"] : []) + [p.path])
            XCTAssertEqual(r.code, 1, "dry-run \(dry): \(r.err)")
            let o = try row(try json(r), p)
            XCTAssertEqual(o["status"] as? String, "failed", "dry-run \(dry)")
            XCTAssertEqual(o["reason"] as? String, "suffix_exhausted", "dry-run \(dry)")
            XCTAssertNil(o["output"], "dry-run \(dry)")
        }
        XCTAssertEqual(try Data(contentsOf: taken), keep)
        // No copy (only the photo and the plain file carry the stem) and no publish temp file.
        XCTAssertEqual(listing(tmp)?.filter { $0.hasPrefix(stem) || $0.hasPrefix(".cheapshot-") },
                       [stem + "-redacted.png", stem + ".png"])
    }

    // MARK: - Publish's check and the ledger

    /// A temp file that cannot be read back fails the row as write (publish's verifyFailed), and no
    /// file or temp file is left (testTempBytesThatDifferFromTheApprovedOnesAreNotPublished covers different bytes).
    func testGapReadBackThatThrowsFailsTheRow() async throws {
        let p = try photo("p.png")
        let out = tmp.appendingPathComponent("out")
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        struct Unreadable: Error {}
        CLI.readBack = { _ in throw Unreadable() }
        let r = await run(["redact", "--json", "--out-dir", out.path, p.path])
        XCTAssertEqual(r.code, 1, r.err)
        let o = try row(try json(r), p)
        XCTAssertEqual(o["status"] as? String, "failed"); XCTAssertEqual(o["reason"] as? String, "write")
        XCTAssertTrue((o["error"] as? String)?.hasPrefix("the output failed its check before publishing: ") == true, "\(o)")
        XCTAssertEqual(listing(out), [])
    }

    /// A ledger that cannot be written is a stderr warning, not a failure: the copy is on disk and
    /// the run exits 0. RedactCommand.swift:194-195.
    func testGapLedgerThatCannotBeWrittenIsAWarning() async throws {
        let p = try photo("p.png")
        let out = tmp.appendingPathComponent("out")
        // A folder where the ledger file goes, so the append fails.
        try fm.createDirectory(at: ledger.url, withIntermediateDirectories: true)
        let r = await run(["redact", "--out-dir", out.path, p.path])
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertEqual(listing(out), ["p-redacted.png"])
        XCTAssertTrue(r.err.contains("cheapshot: ledger not written: "), r.err)
    }

    /// --session and --via reach redact's ledger line (RedactCommand.swift:192-193). The redact
    /// parser takes neither flag, so this calls runRedact with them set, as Runner does for the
    /// other modes.
    func testGapSessionAndViaReachTheLedgerLine() throws {
        let p = try photo("p.png")
        let out = tmp.appendingPathComponent("out")
        let r = Options.RedactOptions(paths: [p.path], destination: .outDir(out.path))
        var opts = Options(command: .redact(r))
        opts.session = "s-766"; opts.via = "cli"
        final class Box { var out = "", err = "" }
        let box = Box()
        let io = CLIIO(out: { box.out += $0 }, err: { box.err += $0 }, readStdin: { "" },
                       environment: ["CHEAPSHOT_HOME": tmp.path, "TMPDIR": tmp.path], home: tmp.path, isInteractive: false)
        XCTAssertEqual(CLI.runRedact(opts, r, redactor: Redactor(), io: io), 0, box.err)
        let entries = try ledger.entries()
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.session, "s-766")
        XCTAssertEqual(entries.first?.via, "cli")
    }

    // MARK: - PDF rows

    /// A dry-run PDF row carries the planned copy's bytes and hash (published is nil, so they come
    /// from the copy, RedactCommand.swift:630-631), and a page of ordinary words is no_matches
    /// (pdfReason, RedactCommand.swift:238-242).
    func testGapDryRunPDFRowHasBytesAndNoMatches() async throws {
        let source = try makePDF("plain.pdf", pages: 2)
        let out = tmp.appendingPathComponent("out")
        let r = await run(["redact", "--json", "--dry-run", "--pages", "2", "--out-dir", out.path, source.path])
        XCTAssertEqual(r.code, 0, r.err)
        let o = try row(try json(r), source)
        XCTAssertEqual(o["status"] as? String, "would_write")
        XCTAssertEqual(o["reason"] as? String, "no_matches", "\(o)")
        XCTAssertGreaterThan(o["bytes"] as? Int ?? 0, 0)
        let hash = try XCTUnwrap(o["sha256"] as? String)
        XCTAssertEqual(hash.count, 64)
        XCTAssertTrue(hash.allSatisfy { "0123456789abcdef".contains($0) }, hash)
        XCTAssertEqual(o["box_count"] as? Int, 0)
        XCTAssertNil(listing(out))
    }
}
