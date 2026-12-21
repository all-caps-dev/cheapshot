import XCTest
@testable import CheapshotCLI

/// Pins the exact `UsageError.message` for the parser errors the gap inventory lists as
/// unasserted: combination refusals, `allow` and `--note-passthrough` text, numeric and
/// page parse text, and the `--via` allowed-value list. Assertions only; no source change.
final class OptionsMessageTests: XCTestCase {
    /// Runs the parser and requires the thrown UsageError to carry exactly `expected`.
    private func assertMessage(_ args: [String], _ expected: String,
                               file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try Options.parse(args), file: file, line: line) { error in
            guard let usage = error as? UsageError else {
                return XCTFail("expected UsageError, got \(error)", file: file, line: line)
            }
            XCTAssertEqual(usage.message, expected, file: file, line: line)
        }
    }

    // MARK: - Combination refusals (gap item 11)

    func testModeCombinationMessages() {
        let cases: [([String], String)] = [
            (["--list-rules", "--ledger"], "--list-rules cannot be combined with --ledger"),
            (["--list-rules", "--raw"], "--list-rules cannot be combined with --raw"),
            (["--clipboard", "--ledger"], "--clipboard cannot be combined with --ledger"),
            (["--clipboard", "--text", "notes.txt"], "--clipboard cannot be combined with --text"),
            (["--clipboard", "a.png"], "files cannot be combined with --clipboard: a.png"),
            (["--clipboard", "--raw"], "--clipboard always redacts; --raw is not allowed with it"),
            (["--raw", "--preset", "secrets-only", "a.png"], "--preset cannot be combined with --raw (--raw turns redaction off)"),
            (["--preset", "everything", "--raw", "--text", "notes.txt"], "--preset cannot be combined with --raw (--raw turns redaction off)"),
            (["--clipboard", "--pages", "1-2"], "--pages cannot be combined with --clipboard"),
            (["--clipboard", "--migrate"], "--migrate, --days, --by-mode and --by-session need --ledger"),
            (["--clipboard", "--days", "7"], "--migrate, --days, --by-mode and --by-session need --ledger"),
            (["--clipboard", "--by-mode"], "--migrate, --days, --by-mode and --by-session need --ledger"),
            (["--clipboard", "--by-session"], "--migrate, --days, --by-mode and --by-session need --ledger"),
            (["--clipboard", "--clipboard-out", "--min-conf", "0"],
             "--clipboard-out: --min-conf can only raise the floor (at least 0.3): 0.0"),
            (["--clipboard-out"], "--clipboard-out needs --clipboard"),
            (["--ledger", "--session", "abc"], "--session cannot be combined with --ledger"),
            (["--migrate"], "--migrate needs --ledger"),
            (["--days", "7"], "--days needs --ledger"),
            (["--by-mode"], "--by-mode needs --ledger"),
            (["--by-session"], "--by-session needs --ledger"),
        ]
        for (args, message) in cases {
            assertMessage(args, message)
        }
    }

    // MARK: - allow and --note-passthrough (gap item 12)

    func testAllowMessages() {
        assertMessage(["allow", "a.png", "b.png"], "allow takes exactly one path")
        assertMessage(["allow", "--json"], "unknown option --json")
        assertMessage(["--note-passthrough", "bogus"],
                      "--note-passthrough takes one of: allow, passthrough_env, error, over_cap, no_text, masked, originals")
    }

    // MARK: - Numeric and page parse text (gap item 13)

    func testPagesMessage() {
        assertMessage(["--pages", "abc", "a.png"], "--pages: expected N or N-M with N >= 1, got abc")
        assertMessage(["--pages", "0", "a.png"], "--pages: expected N or N-M with N >= 1, got 0")
        assertMessage(["--pages", "5-2", "a.png"], "--pages: expected N or N-M with N >= 1, got 5-2")
    }

    func testMissingValueMessages() {
        let cases: [([String], String)] = [
            (["--scene"], "--scene needs a value"),
            (["--dedupe"], "--dedupe needs a value"),
            (["--max-frames"], "--max-frames needs a value"),
            (["--days"], "--days needs a value"),
            (["--pages"], "--pages needs a value"),
        ]
        for (args, message) in cases {
            assertMessage(args, message)
        }
    }

    func testNumericParseMessages() {
        let cases: [([String], String)] = [
            (["--scene", "abc", "a.png"], "--scene: not a number: abc"),
            (["--dedupe", "abc", "a.png"], "--dedupe: not a number: abc"),
            (["--max-frames", "x", "a.png"], "--max-frames: not a number: x"),
            (["--days", "x"], "--days: not a number: x"),
            (["--scene", "1.5", "a.png"], "--scene: must be between 0 and 1: 1.5"),
            (["--dedupe", "-0.1", "a.png"], "--dedupe: must be between 0 and 1: -0.1"),
            (["--frames-at", ""], "--frames-at: no timestamps"),
        ]
        for (args, message) in cases {
            assertMessage(args, message)
        }
    }

    // MARK: - --via allowed values (gap item 17)

    func testViaRejectedValueListsEveryAllowedValue() {
        assertMessage(["--via", "bogus", "a.png"],
                      "--via takes read_hook, prompt_hook, mcp, cli, auto_ocr: bogus")
    }
}
