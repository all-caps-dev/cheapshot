import XCTest
@testable import CheapshotCLI
import CheapshotCore
import Foundation

/// CHE-164: `Output.usage()` is the only help a caller gets, and until now only
/// --clipboard-out was pinned (ClipboardOutTests). A dropped flag or subcommand line
/// would go unnoticed, so this pins every flag on the list below, in the text and in the
/// parser. Containment only: adding a flag never breaks these tests, removing one does, and
/// a parser flag missing from both the list and the text (such as -h/--help) is not caught.
final class UsageTextTests: XCTestCase {
    /// Every flag and subcommand the usage text must name (grouped loosely, not in usage order).
    let required: [String] = [
        "--raw", "--json", "--stats", "--no-ledger", "--force-ocr", "--ledger",
        "--migrate", "--by-mode", "--by-session", "--session", "--days", "--min-conf", "--scene", "--max-frames",
        "--dedupe", "--rules", "--preset", "--all-rules", "--list-rules", "--pages",
        "--text", "--cost-of", "--video", "--clipboard", "--clipboard-out", "--frames-at",
        "--chapters", "--newest", "--cleanshot", "--version", "--out",
        "setup", "allow", "mask", "prompt-pixels", "prompt-originals",
    ]

    func testUsageNamesEveryFlagAndSubcommand() {
        let usage = Output.usage()
        var missing: [String] = []
        for token in required where !Self.names(token, in: usage) {
            missing.append(token)
        }
        XCTAssertTrue(missing.isEmpty, "usage text is missing: \(missing.joined(separator: ", "))")
    }

    /// Ties the list to the parser as well as the text: every listed flag must be one
    /// `Options.parse` knows, so a flag renamed in the parser fails here too. A dummy value
    /// follows each flag; any error other than "unknown option <flag>" is fine. `--out` exists
    /// only under `mask`. The reverse drift (a parser flag the text never names) is not checked.
    func testEveryListedFlagIsKnownToTheParser() {
        for flag in required where flag.hasPrefix("--") {
            let args = flag == "--out" ? ["mask", "--out", "x.png", "img.png"] : [flag, "1", "f.png"]
            do { _ = try Options.parse(args) } catch {
                let message = (error as? UsageError)?.message ?? "\(error)"
                XCTAssertFalse(message.contains("unknown option \(flag)"),
                               "\(flag) is in the usage list but the parser refuses it: \(message)")
            }
        }
    }

    /// True when `token` appears as a whole token, not only inside a longer one: a plain
    /// `contains` would let "--clipboard-out" stand in for a dropped "--clipboard", "--all-rules"
    /// for "--rules", and "--no-ledger" for "--ledger". A subcommand must follow "cheapshot ",
    /// so the words "allow" or "mask" in prose do not count.
    static func names(_ token: String, in usage: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: token)
        let pattern = token.hasPrefix("-")
            ? "(?<![A-Za-z0-9-])\(escaped)(?![A-Za-z0-9-])"
            : "cheapshot \(escaped)(?![A-Za-z0-9-])"
        return usage.range(of: pattern, options: .regularExpression) != nil
    }

    /// The matcher itself: a flag hidden inside a longer flag, or a subcommand word in prose,
    /// is not enough.
    func testWholeTokenMatcher() {
        XCTAssertTrue(Self.names("--clipboard", in: "  cheapshot --clipboard   read"))
        XCTAssertFalse(Self.names("--clipboard", in: "  --clipboard-out  then"))
        XCTAssertFalse(Self.names("--rules", in: "  --all-rules  ignore"))
        XCTAssertFalse(Self.names("--ledger", in: "  --no-ledger  do not record"))
        XCTAssertTrue(Self.names("--version", in: "  --version\n"))
        XCTAssertTrue(Self.names("mask", in: "  cheapshot mask [--out <f.png>] <image>"))
        XCTAssertFalse(Self.names("mask", in: "every line of a mask is painted"))
    }

    func testUsageHasTheExpectedShape() {
        let usage = Output.usage()
        XCTAssertTrue(
            usage.hasPrefix("cheapshot \(cheapshotVersion) - on-device screenshot OCR for AI agents\n"),
            "usage must open with the version banner on its own line, got: \(usage.prefix(80))"
        )
        XCTAssertTrue(usage.contains("EXIT CODES"), "usage must document exit codes")
        XCTAssertTrue(usage.hasSuffix("\n"), "usage must end with a newline")
    }

    /// The plugin's SessionStart hook (`plugin/hooks/cheapshot-warm.sh`, probe_help) marks #pixels
    /// support only when --help holds all three strings (CHE-916): rewording one turns #pixels off.
    func testUsageKeepsThePixelsProbeStrings() {
        let usage = Output.usage()
        XCTAssertTrue(usage.contains("cheapshot prompt-pixels "))
        XCTAssertTrue(usage.contains("[--sha256]"))
        XCTAssertTrue(usage.contains("[--sealed]"))
    }
}
