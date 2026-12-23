// Swift. `cheapshot setup`: the happy path from nothing to protected (and a second run that changes
// nothing), and the failure it guards: a plugin that did not go in must never read as "Protected".
// A fake `claude` keeps the plugin state in memory; nothing here touches a real Claude setup.
import XCTest
@testable import CheapshotCLI

final class SetupTests: XCTestCase {
    /// A stand-in for the `claude` command with an empty account.
    final class FakeClaude {
        var marketplaces: [String] = [], installed: [String] = []
        /// Every command that changes something, in order.
        var changes: [String] = []
        /// A plugin whose install says it worked but does not stick.
        var lost: String?
        /// The version every installed plugin reports.
        var version = "0.1.3"

        func run(_ arguments: [String]) -> (code: Int32, out: String, err: String) {
            let line = arguments.joined(separator: " ")
            switch line {
            case "--version": return (0, "2.1.357 (Claude Code)\n", "")
            case "plugin marketplace list --json":
                return (0, "[" + marketplaces.map { #"{"name":"\#($0)"}"# }.joined(separator: ",") + "]", "")
            case "plugin list --json":
                return (0, "[" + installed.map { #"{"id":"\#($0)","version":"\#(version)","scope":"user","enabled":true}"# }.joined(separator: ",") + "]", "")
            default: changes.append(line)
            }
            if line.hasPrefix("plugin marketplace add") { marketplaces.append("all-caps-dev") }
            if line.hasPrefix("plugin install"), arguments[2] != lost { installed.append(arguments[2]) }
            return (0, "", "")
        }
    }

    /// Runs setup in a terminal where the person presses Return.
    private func setup(_ claude: FakeClaude) -> (code: Int32, out: String, err: String) {
        var out = "", err = ""
        let home = NSTemporaryDirectory() + "cheapshot-setup-tests-\(UUID().uuidString)"
        let io = CLIIO(out: { out += $0 }, err: { err += $0 }, readStdin: { "" },
                       environment: ["CLAUDE_CONFIG_DIR": home, "CHEAPSHOT_HOME": home], home: home, isInteractive: true)
        let tools = Setup.Tools(claudePath: { "/fake/claude" }, claude: { claude.run($1) }, warm: {}, answer: { "" })
        return (Setup.run(arguments: [], io: io, tools: tools), out, err)
    }

    func testFromNothingToProtectedAndASecondRunChangesNothing() {
        let claude = FakeClaude()
        let first = setup(claude)
        XCTAssertEqual(first.code, 0, first.err)
        let expected = [
            "plugin marketplace add all-caps-dev/cheapshot",
            "plugin install cheapshot@all-caps-dev --scope user",
            "plugin install cheapshot-paste@all-caps-dev --scope user",
        ]
        XCTAssertEqual(claude.changes, expected)
        let question = first.out.range(of: "Go ahead?")!.lowerBound
        for command in expected {
            XCTAssertTrue(first.out[..<question].contains("claude \(command)"), "not shown before asking: \(command)")
        }
        XCTAssertTrue(first.out.contains("\nProtected: "), first.out)

        let second = setup(claude)
        XCTAssertEqual(second.code, 0, second.err)
        XCTAssertEqual(claude.changes, expected, "a second run must change nothing")
        XCTAssertFalse(second.out.contains("Go ahead?"))
    }

    func testAPluginThatDidNotGoInIsNotProtected() {
        let claude = FakeClaude()
        claude.lost = "cheapshot-paste@all-caps-dev"
        let result = setup(claude)
        XCTAssertEqual(result.code, 1)
        XCTAssertTrue(result.err.contains("Not protected yet: "), result.err)
        XCTAssertTrue(result.err.contains("cheapshot-paste@all-caps-dev"), result.err)
        XCTAssertFalse(result.out.contains("\nProtected: "), result.out)
    }

    /// Both plugins are in and on, but this cheapshot-paste sends the original image on `#pixels`.
    func testAnOldPastePluginIsNotProtected() {
        let old = FakeClaude()
        old.version = "0.1.2"
        let outdated = setup(old)
        XCTAssertEqual(outdated.code, 1)
        XCTAssertTrue(outdated.err.contains("claude plugin update cheapshot-paste@all-caps-dev"), outdated.err)
        XCTAssertFalse(outdated.out.contains("\nProtected: "), outdated.out)
    }
}
