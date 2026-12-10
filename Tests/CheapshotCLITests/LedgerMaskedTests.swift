// Swift. #pixels PR 1: the `masked` pass-through reason, the optional --via and --session flags on
// `--note-passthrough`, and the "masked images" count in `--ledger`. A masked line records that
// a masked copy's pixels reached the model, so it is zero-token and adds nothing to either savings
// figure. No image is read here, so these tests never touch Vision.
import XCTest
@testable import CheapshotCLI
@testable import CheapshotCore

final class LedgerMaskedTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ledger-masked-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    /// Runs the CLI against a private CHEAPSHOT_HOME and captures stdout, stderr and the exit code.
    func run(_ args: [String]) async -> (code: Int32, out: String, err: String) {
        final class Box { var out = "", err = "" }
        let box = Box()
        let io = CLIIO(out: { box.out += $0 }, err: { box.err += $0 }, readStdin: { "" },
                       environment: ["CHEAPSHOT_HOME": tmp.path], home: tmp.path)
        let code = await CLI.run(arguments: args, io: io)
        return (code, box.out, box.err)
    }

    var ledgerURL: URL { tmp.appendingPathComponent("ledger.jsonl") }

    func ledgerEntries() throws -> [[String: Any]] {
        guard let body = try? String(contentsOf: ledgerURL, encoding: .utf8) else { return [] }
        return try body.split(separator: "\n").map { line in
            try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        }
    }

    func json(_ s: String) throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any])
    }

    // MARK: - Writing a masked line

    func testMaskedWithNoFlagsWritesAZeroTokenLine() async throws {
        let r = await run(["--note-passthrough", "masked"])
        XCTAssertEqual(r.code, 0, r.err)
        let lines = try ledgerEntries()
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines[0]["mode"] as? String, "passthrough")
        XCTAssertEqual(lines[0]["passthrough_reason"] as? String, "masked")
        XCTAssertEqual(lines[0]["image_tokens"] as? Int, 0)
        XCTAssertEqual(lines[0]["text_tokens"] as? Int, 0)
        XCTAssertEqual(lines[0]["saved"] as? Int, 0)
        XCTAssertNil(lines[0]["via"])
        XCTAssertNil(lines[0]["session"])
        XCTAssertNil(lines[0]["raw"])
    }

    func testMaskedWithViaRecordsIt() async throws {
        let r = await run(["--note-passthrough", "masked", "--via", "read_hook"])
        XCTAssertEqual(r.code, 0, r.err)
        let lines = try ledgerEntries()
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines[0]["passthrough_reason"] as? String, "masked")
        XCTAssertEqual(lines[0]["via"] as? String, "read_hook")
        XCTAssertNil(lines[0]["session"])
    }

    func testMaskedWithSessionRecordsIt() async throws {
        let r = await run(["--note-passthrough", "masked", "--session", "sess-1"])
        XCTAssertEqual(r.code, 0, r.err)
        let lines = try ledgerEntries()
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines[0]["session"] as? String, "sess-1")
        XCTAssertNil(lines[0]["via"])
    }

    /// Both flags, in either order, and every --via value that exists today (PR #282's auto_ocr included).
    func testMaskedWithBothFlagsInEitherOrder() async throws {
        for (i, v) in LedgerEntry.viaValues.enumerated() {
            let args = i.isMultiple(of: 2)
                ? ["--note-passthrough", "masked", "--via", v, "--session", "s\(i)"]
                : ["--note-passthrough", "masked", "--session", "s\(i)", "--via", v]
            let r = await run(args)
            XCTAssertEqual(r.code, 0, "\(args): \(r.err)")
        }
        let lines = try ledgerEntries()
        XCTAssertEqual(lines.count, LedgerEntry.viaValues.count)
        guard lines.count == LedgerEntry.viaValues.count else { return }  // no index past the end
        for (i, v) in LedgerEntry.viaValues.enumerated() {
            XCTAssertEqual(lines[i]["passthrough_reason"] as? String, "masked")
            XCTAssertEqual(lines[i]["via"] as? String, v)
            XCTAssertEqual(lines[i]["session"] as? String, "s\(i)")
        }
    }

    /// The flags are not only for `masked`: any known reason takes them, so a hook can tag an
    /// `allow` pass-through with its session too.
    func testOtherReasonsTakeTheFlagsToo() async throws {
        let r = await run(["--note-passthrough", "allow", "--via", "read_hook", "--session", "abc"])
        XCTAssertEqual(r.code, 0, r.err)
        let lines = try ledgerEntries()
        XCTAssertEqual(lines.first?["passthrough_reason"] as? String, "allow")
        XCTAssertEqual(lines.first?["via"] as? String, "read_hook")
        XCTAssertEqual(lines.first?["session"] as? String, "abc")
    }

    /// An empty --session is unset, as on any run.
    func testEmptySessionIsUnset() async throws {
        let r = await run(["--note-passthrough", "masked", "--session", ""])
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertNil(try ledgerEntries().first?["session"])
    }

    /// The parser puts the flags on the options `record` reads, so the line carries them.
    func testParseCarriesViaAndSession() throws {
        let o = try Options.parse(["--note-passthrough", "masked", "--via", "mcp", "--session", "id"])
        XCTAssertEqual(o.command, .notePassthrough(reason: "masked"))
        XCTAssertEqual(o.via, "mcp")
        XCTAssertEqual(o.session, "id")
        let bare = try Options.parse(["--note-passthrough", "masked"])
        XCTAssertEqual(bare.command, .notePassthrough(reason: "masked"))
        XCTAssertNil(bare.via)
        XCTAssertNil(bare.session)
    }

    // MARK: - Refusals

    func testUnknownReasonIsStillRefused() async throws {
        for args in [["--note-passthrough", "mask"], ["--note-passthrough", "MASKED"],
                     ["--note-passthrough", "pixels", "--via", "read_hook"]] {
            let r = await run(args)
            XCTAssertEqual(r.code, 2, "\(args)")
            XCTAssertTrue(r.err.contains("--note-passthrough takes one of: allow, passthrough_env, error, over_cap, no_text, masked"), r.err)
        }
        XCTAssertEqual(try ledgerEntries().count, 0)
    }

    /// No new --via value rides with `masked`: an unknown one is refused with the usual message.
    func testUnknownViaIsRefused() async throws {
        for v in ["prompt_pixels", "masked", "", "READ_HOOK"] {
            let r = await run(["--note-passthrough", "masked", "--via", v])
            XCTAssertEqual(r.code, 2, v)
            XCTAssertTrue(r.err.contains("--via takes read_hook, prompt_hook, mcp, cli, auto_ocr: \(v)"), r.err)
        }
        XCTAssertEqual(try ledgerEntries().count, 0)
    }

    func testMissingFlagValuesAndStrayTokensAreRefused() async throws {
        let cases: [[String]] = [
            ["--note-passthrough", "masked", "--via"],
            ["--note-passthrough", "masked", "--session"],
            ["--note-passthrough", "masked", "--via", "--session", "x"],
            ["--note-passthrough", "masked", "/tmp/shot.png"],   // never a path
            ["--note-passthrough", "masked", "--raw"],
            ["--note-passthrough", "--via", "read_hook", "masked"],  // the reason comes first
        ]
        for args in cases {
            let r = await run(args)
            XCTAssertEqual(r.code, 2, "\(args): \(r.err)")
        }
        XCTAssertEqual(try ledgerEntries().count, 0)
    }

    /// PR #283 review: an unknown flag gets the CLI's usual "unknown option" wording, the exact
    /// stderr the Read hook's fallback already matches to retry without a flag. A stray non-flag
    /// token (a path) keeps the reason-then-flags message.
    func testUnknownFlagUsesTheUsualUnknownOptionMessage() async throws {
        for flag in ["--raw", "--model", "-x"] {
            let r = await run(["--note-passthrough", "masked", flag])
            XCTAssertEqual(r.code, 2, flag)
            XCTAssertTrue(r.err.contains("cheapshot: unknown option \(flag)"), r.err)
        }
        let p = await run(["--note-passthrough", "masked", "/tmp/shot.png"])
        XCTAssertEqual(p.code, 2)
        XCTAssertTrue(p.err.contains("--note-passthrough takes a reason, then only --via and --session: /tmp/shot.png"), p.err)
        XCTAssertEqual(try ledgerEntries().count, 0)
    }

    // MARK: - The summary

    /// Masked lines are counted on their own and change neither savings figure.
    func testSummaryCountsMaskedLinesAndLeavesSavingsAlone() async throws {
        let ledger = Ledger(at: ledgerURL)
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 2000, textTokens: 100, redactions: 0, via: "read_hook"))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 1000, textTokens: 100, redactions: 0, via: "prompt_hook"))
        let before = await run(["--ledger", "--json"])
        XCTAssertEqual(before.code, 0, before.err)
        let b = try json(before.out)
        XCTAssertEqual(b["masked_images"] as? Int, 0, "the key is always present")

        for args in [["--note-passthrough", "masked", "--via", "read_hook", "--session", "s"],
                     ["--note-passthrough", "masked", "--via", "mcp"],
                     ["--note-passthrough", "masked"],
                     ["--note-passthrough", "allow"]] {
            let r = await run(args)
            XCTAssertEqual(r.code, 0, r.err)
        }

        let after = await run(["--ledger", "--json"])
        XCTAssertEqual(after.code, 0, after.err)
        let a = try json(after.out)
        XCTAssertEqual(a["masked_images"] as? Int, 3)
        XCTAssertEqual(a["passthroughs"] as? Int, 4, "masked lines are pass-throughs too")
        for key in ["runs", "inputs", "image_tokens", "text_tokens", "saved", "saved_real", "saved_alongside",
                    "percent", "percent_real", "redactions", "raw_runs"] {
            XCTAssertEqual(a[key] as? Int, b[key] as? Int, "\(key) moved when only masked lines were added")
        }

        let text = await run(["--ledger"])
        XCTAssertEqual(text.code, 0, text.err)
        XCTAssertTrue(text.out.contains("\n  masked images  3  (pixels sent, not in saved)\n"), text.out)
        XCTAssertTrue(text.out.contains("saved          2800"), text.out)
    }

    /// A ledger with no masked line prints no masked line at all.
    func testSummaryTextWithoutMaskedLinesHasNoMaskedLine() async throws {
        let ledger = Ledger(at: ledgerURL)
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 2000, textTokens: 100, redactions: 0))
        try ledger.append(.passthrough(reason: "allow"))
        let r = await run(["--ledger"])
        XCTAssertEqual(r.code, 0, r.err)
        XCTAssertFalse(r.out.contains("masked"), r.out)
        XCTAssertTrue(r.out.contains("passthroughs   1"), r.out)
    }

    /// `--by-mode` and `--by-session` keep masked lines out of their rows, like every pass-through.
    func testMaskedLinesStayOutOfModeAndSessionRows() async throws {
        let ledger = Ledger(at: ledgerURL)
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 2000, textTokens: 100, redactions: 0, session: "s"))
        for sess in ["s", "t"] {
            let r = await run(["--note-passthrough", "masked", "--session", sess])
            XCTAssertEqual(r.code, 0, r.err)
        }
        XCTAssertEqual(try ledger.summary().maskedImages, 2)
        XCTAssertEqual(try ledger.summaryByMode().map(\.mode), ["image"])
        let sessions = try ledger.summaryBySession()
        XCTAssertEqual(sessions.map(\.session), ["s"])
        XCTAssertEqual(sessions.first?.runs, 1)
    }

    /// Neon N1-4: a masked-only ledger prints the count in both forms with zero runs.
    func testMaskedOnlyLedgerInTextAndJSON() async throws {
        let w = await run(["--note-passthrough", "masked", "--via", "prompt_hook"])
        XCTAssertEqual(w.code, 0, w.err)
        let j = await run(["--ledger", "--json"])
        XCTAssertEqual(j.code, 0, j.err)
        let o = try json(j.out)
        XCTAssertEqual(o["runs"] as? Int, 0)
        XCTAssertEqual(o["masked_images"] as? Int, 1)
        XCTAssertEqual(o["saved_alongside"] as? Int, 0, "a masked prompt_hook line is not alongside text")
        let t = await run(["--ledger"])
        XCTAssertEqual(t.code, 0, t.err)
        XCTAssertTrue(t.out.contains("\n  masked images  1  (pixels sent, not in saved)\n"), t.out)
        XCTAssertFalse(t.out.contains("prompt_hook"), t.out)
    }
}
