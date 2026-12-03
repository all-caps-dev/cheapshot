// Swift. The reverse of the usage-text containment check: every flag the parser accepts, as an
// exact string literal ("--x"), must be named in `Output.usage()`. A flag matched another way
// (a `hasPrefix("--x=")` check, or a name built from parts) is not seen here. A forward list (flags the text must name) never notices a flag that
// was added to the parser and left out of both the list and the text, as -h/--help was. This test
// reads the flags straight out of Options.swift, so a new `case "--x":` fails here until the
// usage text names it or it is listed below as internal, with a reason.
import XCTest
@testable import CheapshotCLI
import Foundation

final class UsageReverseDriftTests: XCTestCase {
    /// Parser flags that are deliberately not in the usage text, each with why.
    static let internalFlags: [String: String] = [
        "--note-passthrough": "plumbing for the Claude Code hook, which records a pass-through in the ledger; not for people",
    ]

    /// Options.swift, read from the source tree next to this test file.
    static func optionsSource() throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("Sources/CheapshotCLI/Options.swift")
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// Every string literal in `source` that is exactly a flag ("-h", "--raw"), up to the
    /// `cheapshot redact` section. That parser is not wired into the CLI yet (CHE-75) and its
    /// flags are documented on purpose nowhere, so they do not count until it is.
    static func parsedFlags(in source: String) -> Set<String> {
        let wired = source.components(separatedBy: "// MARK: - cheapshot redact").first ?? source
        let regex = try! NSRegularExpression(pattern: #""(--?[a-z][a-z0-9-]*)""#)
        let range = NSRange(wired.startIndex..., in: wired)
        return Set(regex.matches(in: wired, range: range).compactMap { m in
            Range(m.range(at: 1), in: wired).map { String(wired[$0]) }
        })
    }

    /// True when `flag` appears as a whole token, so "--clipboard-out" cannot stand in for a
    /// missing "--clipboard", nor "--no-ledger" for "--ledger".
    static func names(_ flag: String, in usage: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: flag)
        return usage.range(of: "(?<![A-Za-z0-9-])\(escaped)(?![A-Za-z0-9-])", options: .regularExpression) != nil
    }

    func testEveryParsedFlagIsInTheUsageText() throws {
        let usage = Output.usage()
        let missing = Self.parsedFlags(in: try Self.optionsSource())
            .subtracting(Self.internalFlags.keys)
            .filter { !Self.names($0, in: usage) }
            .sorted()
        XCTAssertEqual(missing, [], "the parser accepts these but the usage text never names them: \(missing)")
    }

    /// The extractor must find the flags it is meant to find, or the test above passes on nothing.
    /// The redact-only flags (--out-dir, --beside) must stay out until that subcommand is wired.
    func testExtractorFindsWiredFlagsOnly() throws {
        let flags = Self.parsedFlags(in: try Self.optionsSource())
        for f in ["-h", "--help", "--version", "--raw", "--clipboard-out", "--out", "--note-passthrough"] {
            XCTAssertTrue(flags.contains(f), "extractor missed \(f)")
        }
        for f in ["--out-dir", "--beside", "--on-clash", "--dry-run", "--quality"] {
            XCTAssertFalse(flags.contains(f), "\(f) belongs to the unwired redact parser")
        }
        XCTAssertFalse(flags.contains("--frames-at:"), "an error message is not a flag")
    }

    /// An internal flag must still be one the parser accepts, so this list cannot go stale.
    /// The cut-off must exist and come after the main parser, or the redact flags would be counted
    /// (renamed MARK) or the main parser's flags dropped (redact section moved above it).
    func testRedactCutOffComesAfterTheMainParser() throws {
        let source = try Self.optionsSource()
        guard let cut = source.range(of: "// MARK: - cheapshot redact") else {
            return XCTFail("the redact MARK was renamed; update parsedFlags(in:)")
        }
        guard let parser = source.range(of: "public static func parse(") else {
            return XCTFail("Options.parse was renamed; update this test")
        }
        XCTAssertLessThan(parser.lowerBound, cut.lowerBound, "the redact section now sits above the main parser")
    }

    func testInternalFlagsAreStillParsed() throws {
        let flags = Self.parsedFlags(in: try Self.optionsSource())
        for f in Self.internalFlags.keys { XCTAssertTrue(flags.contains(f), "\(f) is listed as internal but no longer parsed") }
    }

    func testWholeTokenMatcher() {
        XCTAssertTrue(Self.names("-h", in: "  -h, --help        this text"))
        XCTAssertTrue(Self.names("--help", in: "  -h, --help        this text"))
        XCTAssertFalse(Self.names("-h", in: "  --hide  x"))
        XCTAssertFalse(Self.names("--ledger", in: "  --no-ledger  do not record"))
        XCTAssertFalse(Self.names("--clipboard", in: "  --clipboard-out  then"))
    }
}
