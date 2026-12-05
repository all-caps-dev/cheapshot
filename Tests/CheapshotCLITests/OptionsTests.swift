import XCTest
@testable import CheapshotCLI

final class OptionsTests: XCTestCase {
    func testEmptyAndHelpAndVersion() throws {
        XCTAssertEqual(try Options.parse([]).command, .help)
        XCTAssertEqual(try Options.parse(["a.png", "-h"]).command, .help)
        XCTAssertEqual(try Options.parse(["--help"]).command, .help)
        XCTAssertEqual(try Options.parse(["--version"]).command, .version)
    }

    func testFilesAndFlags() throws {
        let o = try Options.parse(["--raw", "--json", "--stats", "--no-ledger", "a.png", "b.jpg"])
        XCTAssertEqual(o.command, .files(["a.png", "b.jpg"]))
        XCTAssertFalse(o.redact); XCTAssertTrue(o.json); XCTAssertTrue(o.stats); XCTAssertTrue(o.noLedger)
    }

    func testUnknownOptionIsUsageError() {
        XCTAssertThrowsError(try Options.parse(["--bogus"])) { e in
            XCTAssertEqual(e as? UsageError, UsageError(message: "unknown option --bogus"))
        }
        XCTAssertThrowsError(try Options.parse(["a.png", "--jsn"]))
    }

    func testNoInputsIsUsageError() {
        XCTAssertThrowsError(try Options.parse(["--json"])) { e in
            XCTAssertEqual(e as? UsageError, UsageError(message: "no input files"))
        }
    }

    func testMinConfNeedsAValue() throws {
        XCTAssertEqual(try Options.parse(["--min-conf", "0.5", "a.png"]).minConfidence, 0.5)
        XCTAssertThrowsError(try Options.parse(["--min-conf", "shot.png"])) { e in
            XCTAssertEqual(e as? UsageError, UsageError(message: "--min-conf: not a number: shot.png"))
        }
        XCTAssertThrowsError(try Options.parse(["--min-conf"])) { e in
            XCTAssertEqual(e as? UsageError, UsageError(message: "--min-conf needs a value"))
        }
        XCTAssertThrowsError(try Options.parse(["--min-conf", "--json", "a.png"]))
    }

    func testNewestForms() throws {
        XCTAssertEqual(try Options.parse(["--newest"]).command, .newest(dir: ".", count: 1))
        XCTAssertEqual(try Options.parse(["--newest", "3"]).command, .newest(dir: ".", count: 3))
        XCTAssertEqual(try Options.parse(["--newest", "/tmp/shots"]).command, .newest(dir: "/tmp/shots", count: 1))
        XCTAssertEqual(try Options.parse(["--newest", "/tmp/shots", "2", "--json"]).command, .newest(dir: "/tmp/shots", count: 2))
    }

    func testCleanshotForms() throws {
        XCTAssertEqual(try Options.parse(["--cleanshot"]).command, .cleanshot(count: 1))
        XCTAssertEqual(try Options.parse(["--cleanshot", "3"]).command, .cleanshot(count: 3))
    }

    func testVideoOptions() throws {
        let o = try Options.parse(["--video", "v.mp4", "--scene", "0.3", "--max-frames", "10", "--dedupe", "0.8"])
        XCTAssertEqual(o.command, .video(path: "v.mp4"))
        XCTAssertEqual(o.scene, 0.3); XCTAssertEqual(o.maxFrames, 10); XCTAssertEqual(o.dedupe, 0.8)
        XCTAssertThrowsError(try Options.parse(["--video"]))
        XCTAssertThrowsError(try Options.parse(["--video", "v.mp4", "--max-frames", "ten"]))
    }

    func testTextMode() throws {
        XCTAssertEqual(try Options.parse(["--text", "-"]).command, .text(path: "-"))
        XCTAssertEqual(try Options.parse(["--text", "notes.txt", "--json"]).command, .text(path: "notes.txt"))
        XCTAssertThrowsError(try Options.parse(["--text"]))
        XCTAssertThrowsError(try Options.parse(["--text", "--json"]))
    }

    func testLedgerForms() throws {
        XCTAssertEqual(try Options.parse(["--ledger"]).command, .ledger(json: false, migrate: false, days: nil, byMode: false, bySession: false))
        XCTAssertEqual(try Options.parse(["--ledger", "--json"]).command, .ledger(json: true, migrate: false, days: nil, byMode: false, bySession: false))
        XCTAssertEqual(try Options.parse(["--ledger", "--migrate"]).command, .ledger(json: false, migrate: true, days: nil, byMode: false, bySession: false))
        XCTAssertEqual(try Options.parse(["--ledger", "--json", "--days", "7"]).command, .ledger(json: true, migrate: false, days: 7, byMode: false, bySession: false))
        XCTAssertEqual(try Options.parse(["--ledger", "--by-mode"]).command, .ledger(json: false, migrate: false, days: nil, byMode: true, bySession: false))
        XCTAssertEqual(try Options.parse(["--ledger", "--by-session"]).command, .ledger(json: false, migrate: false, days: nil, byMode: false, bySession: true))
        XCTAssertEqual(try Options.parse(["--ledger", "--by-mode", "--by-session"]).command, .ledger(json: false, migrate: false, days: nil, byMode: true, bySession: true))
        XCTAssertEqual(try Options.parse(["--ledger", "--json", "--by-mode", "--days", "7"]).command,
                       .ledger(json: true, migrate: false, days: 7, byMode: true, bySession: false))
        XCTAssertThrowsError(try Options.parse(["--migrate"]))
        XCTAssertThrowsError(try Options.parse(["--days", "7"]))          // needs --ledger
        XCTAssertThrowsError(try Options.parse(["--by-mode"]))            // needs --ledger
        XCTAssertThrowsError(try Options.parse(["--by-session"]))         // needs --ledger
        // Refused, not dropped, beside a mode that writes no ledger summary.
        XCTAssertThrowsError(try Options.parse(["--list-rules", "--by-session"]))
        XCTAssertThrowsError(try Options.parse(["--clipboard", "--by-session"]))
        XCTAssertEqual(try Options.parse(["shot.png", "--session", "abc"]).session, "abc")
        XCTAssertThrowsError(try Options.parse(["--ledger", "--session", "abc"]))
        XCTAssertThrowsError(try Options.parse(["--list-rules", "--session", "abc"]))
        XCTAssertThrowsError(try Options.parse(["--by-mode", "a.png"]))   // and never applies to a run
        XCTAssertThrowsError(try Options.parse(["--ledger", "--days", "0"]))
    }

    func testAllowForms() throws {
        XCTAssertEqual(try Options.parse(["allow", "/tmp/shot.png"]).command, .allow(path: "/tmp/shot.png"))
        XCTAssertThrowsError(try Options.parse(["allow"])) { e in
            XCTAssertEqual(e as? UsageError, UsageError(message: "allow needs a path"))
        }
        XCTAssertThrowsError(try Options.parse(["allow", "a.png", "b.png"]))
        XCTAssertThrowsError(try Options.parse(["allow", "--json"]))       // a flag is not a path
        XCTAssertEqual(try Options.parse(["--note-passthrough", "over_cap"]).command, .notePassthrough(reason: "over_cap"))
    }

    func testNumericBoundsAreValidated() {
        XCTAssertThrowsError(try Options.parse(["--newest", "-3"])) { e in
            XCTAssertEqual(e as? UsageError, UsageError(message: "--newest: count must be >= 1: -3"))
        }
        XCTAssertThrowsError(try Options.parse(["--cleanshot", "0"])) { e in
            XCTAssertEqual(e as? UsageError, UsageError(message: "--cleanshot: count must be >= 1: 0"))
        }
        XCTAssertThrowsError(try Options.parse(["--max-frames", "0", "a.png"])) { e in
            XCTAssertEqual(e as? UsageError, UsageError(message: "--max-frames: must be >= 1: 0"))
        }
        XCTAssertThrowsError(try Options.parse(["--max-frames", "-1", "a.png"]))
        XCTAssertThrowsError(try Options.parse(["--min-conf", "2.0", "a.png"])) { e in
            XCTAssertEqual(e as? UsageError, UsageError(message: "--min-conf: must be between 0 and 1: 2.0"))
        }
        XCTAssertThrowsError(try Options.parse(["--min-conf", "nan", "a.png"]))
        XCTAssertThrowsError(try Options.parse(["--min-conf", "inf", "a.png"]))
        XCTAssertThrowsError(try Options.parse(["--min-conf", "-5", "a.png"]))
        XCTAssertThrowsError(try Options.parse(["--dedupe", "-0.1", "a.png"]))
        XCTAssertThrowsError(try Options.parse(["--scene", "1.5", "a.png"]))
    }

    func testNumericBoundsAreInclusive() throws {
        XCTAssertEqual(try Options.parse(["--min-conf", "0", "a.png"]).minConfidence, 0)
        XCTAssertEqual(try Options.parse(["--min-conf", "1", "a.png"]).minConfidence, 1)
        XCTAssertEqual(try Options.parse(["--dedupe", "0", "a.png"]).dedupe, 0)
        XCTAssertEqual(try Options.parse(["--dedupe", "1", "a.png"]).dedupe, 1)
        XCTAssertEqual(try Options.parse(["--max-frames", "1", "a.png"]).maxFrames, 1)
        XCTAssertEqual(try Options.parse(["--newest", "1"]).command, .newest(dir: ".", count: 1))
        XCTAssertEqual(try Options.parse(["--cleanshot", "1"]).command, .cleanshot(count: 1))
    }

    func testSingleDashUnknownOptions() throws {
        XCTAssertThrowsError(try Options.parse(["-v"])) { e in
            XCTAssertEqual(e as? UsageError, UsageError(message: "unknown option -v"))
        }
        XCTAssertThrowsError(try Options.parse(["-j", "a.png"])) { e in
            XCTAssertEqual(e as? UsageError, UsageError(message: "unknown option -j"))
        }
        XCTAssertThrowsError(try Options.parse(["--newest", "-v"])) { e in
            XCTAssertEqual(e as? UsageError, UsageError(message: "unknown option -v"))
        }
        // Bare "-" is stdin and a negative-looking token is just a filename.
        XCTAssertEqual(try Options.parse(["--text", "-"]).command, .text(path: "-"))
        XCTAssertEqual(try Options.parse(["-3.png"]).command, .files(["-3.png"]))
    }

    func testRulesAndPages() throws {
        let o = try Options.parse(["--rules", "r.json", "--pages", "1-2", "doc.pdf"])
        XCTAssertEqual(o.rulesPath, "r.json")
        XCTAssertEqual(o.pages, 1...2)
        XCTAssertEqual(try Options.parsePages("3"), 3...3)
        XCTAssertThrowsError(try Options.parsePages("2-1"))
        XCTAssertThrowsError(try Options.parsePages("0-1"))
        XCTAssertThrowsError(try Options.parsePages("x"))
    }

    func testForceOCR() throws {
        XCTAssertFalse(try Options.parse(["doc.pdf"]).forceOCR)
        XCTAssertTrue(try Options.parse(["--force-ocr", "doc.pdf"]).forceOCR)
    }

    func testFramesAtParsesSecondsAndClockForms() throws {
        let o = try Options.parse(["--video", "v.mp4", "--frames-at", "90,2:00,1:02:03,7.5"])
        XCTAssertEqual(o.command, .video(path: "v.mp4"))
        XCTAssertEqual(o.frameTimes, [7.5, 90, 120, 3723])
    }

    func testFramesAtNeedsVideoAndRejectsJunk() throws {
        XCTAssertThrowsError(try Options.parse(["--frames-at", "10", "shot.png"])) { e in
            XCTAssertEqual(e as? UsageError, UsageError(message: "--frames-at needs --video"))
        }
        XCTAssertThrowsError(try Options.parse(["--video", "v.mp4", "--frames-at", "1:2:3:4"])) { e in
            XCTAssertEqual(e as? UsageError, UsageError(message: "--frames-at: not a timestamp: 1:2:3:4"))
        }
        XCTAssertThrowsError(try Options.parse(["--video", "v.mp4", "--frames-at", "-4"])) { e in
            XCTAssertEqual(e as? UsageError, UsageError(message: "--frames-at: not a timestamp: -4"))
        }
    }

    func testParseTimestampForms() throws {
        XCTAssertEqual(try Options.parseTimestamp("0"), 0)
        XCTAssertEqual(try Options.parseTimestamp("13:20"), 800)
        XCTAssertEqual(try Options.parseTimestamp("00:13:20"), 800)
        XCTAssertThrowsError(try Options.parseTimestamp("1:60"))
        XCTAssertThrowsError(try Options.parseTimestamp(""))
    }

    /// yt-cc writes chapters as [{"t": seconds, "title": ...}] plus duration_string "MM:SS".
    /// One frame per chapter, taken at the chapter's midpoint, where the result is on screen
    /// rather than the title card.
    func testChaptersYieldsMidpoints() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chap-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let meta = dir.appendingPathComponent("meta.json")
        try #"{"duration_string":"2:00","chapters":[{"t":0,"title":"Intro"},{"t":40,"title":"Body"}]}"#
            .write(to: meta, atomically: true, encoding: .utf8)

        let o = try Options.parse(["--video", "v.mp4", "--chapters", meta.path])
        XCTAssertEqual(o.frameTimes, [20, 80])
    }

    func testChaptersRejectsFileWithoutChapters() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("chap-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let meta = dir.appendingPathComponent("meta.json")
        try #"{"title":"no chapters here"}"#.write(to: meta, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try Options.parse(["--video", "v.mp4", "--chapters", meta.path])) { e in
            XCTAssertEqual(e as? UsageError,
                           UsageError(message: "--chapters: no chapters in \(meta.path)"))
        }
    }

    // Fleet #290: "--" ends option parsing, so a file named like a flag stays a file
    // and cannot switch redaction off or turn a path into --text.
    func testDoubleDashEndsOptions() throws {
        let o = try Options.parse(["--json", "--", "--raw", "--text", "a.png"])
        XCTAssertEqual(o.command, .files(["--raw", "--text", "a.png"]))
        XCTAssertTrue(o.redact, "redaction stays on")
        XCTAssertTrue(o.json)
    }

    func testDoubleDashKeepsHelpAndVersionAsFiles() throws {
        XCTAssertEqual(try Options.parse(["--", "--help"]).command, .files(["--help"]))
        XCTAssertEqual(try Options.parse(["--", "-h"]).command, .files(["-h"]))
        XCTAssertEqual(try Options.parse(["--", "--version"]).command, .files(["--version"]))
    }

    // Fleet #15 review: a mode flag runs its own input, so a leftover file is an error
    // rather than a silent drop.
    func testFilesWithModeFlagsAreUsageError() {
        XCTAssertThrowsError(try Options.parse(["--text", "notes.txt", "a.png"])) { e in
            XCTAssertEqual(e as? UsageError, UsageError(message: "files cannot be combined with --text: a.png"))
        }
        XCTAssertThrowsError(try Options.parse(["--video", "v.mp4", "a.png"]))
        XCTAssertThrowsError(try Options.parse(["--newest", "/tmp/shots", "2", "a.png"])) { e in
            XCTAssertEqual(e as? UsageError, UsageError(message: "files cannot be combined with --newest: a.png"))
        }
        XCTAssertThrowsError(try Options.parse(["--cleanshot", "2", "a.png"]))
        XCTAssertThrowsError(try Options.parse(["--ledger", "a.png"]))
        // A file after "--" is still a file, so it clashes the same way.
        XCTAssertThrowsError(try Options.parse(["--text", "notes.txt", "--", "a.png"])) { e in
            XCTAssertEqual(e as? UsageError, UsageError(message: "files cannot be combined with --text: a.png"))
        }
    }

    func testDoubleDashWithNothingAfterIsNoInputs() {
        XCTAssertThrowsError(try Options.parse(["--json", "--"])) { e in
            XCTAssertEqual(e as? UsageError, UsageError(message: "no input files"))
        }
    }

    func testFlagsBeforeDoubleDashStillApply() throws {
        let o = try Options.parse(["--raw", "--", "a.png"])
        XCTAssertEqual(o.command, .files(["a.png"]))
        XCTAssertFalse(o.redact)
    }
}

// MARK: - cheapshot redact (CHE-74)
//
// Swift. Most of these tests call Options.parseRedact directly; CHE-75 wired the `redact`
// subcommand into Options.parse (see testRedactIsWiredIntoParse).
import CheapshotCore

extension OptionsTests {
    /// Parse a redact argument list (everything after the word "redact") and split the result
    /// into the shared options and the redact-only ones. A command other than `.redact` fails.
    private func redact(_ args: [String]) throws -> (shared: Options, redact: Options.RedactOptions) {
        let o = try Options.parseRedact(args)
        guard case .redact(let r) = o.command else {
            XCTFail("parseRedact returned \(o.command), not .redact")
            throw UsageError(message: "not a redact command")
        }
        return (o, r)
    }

    /// CHE-75: `cheapshot redact ...` is the subcommand, never the old placeholder `.help` and never
    /// a read of a file named "redact".
    func testRedactIsWiredIntoParse() throws {
        let o = try Options.parse(["redact", "--out-dir", "o", "--json", "a.png", "b.png"])
        var want = Options.RedactOptions(paths: ["a.png", "b.png"], destination: .outDir("o"))
        want.onClash = RedactDefaults.onClash
        XCTAssertEqual(o.command, .redact(want))
        XCTAssertTrue(o.json)
        XCTAssertTrue(o.redact, "redaction is never off in redact")
        for args in [["redact", "--beside", "a.png"], ["redact", "--beside", "--dry-run", "--", "x.png"]] {
            let c = try Options.parse(args).command
            guard case .redact = c else { return XCTFail("\(args) parsed as \(c)") }
        }
        // Usage errors still come from the redact parser, not the read parser.
        XCTAssertThrowsError(try Options.parse(["redact", "a.png"])) { e in
            XCTAssertTrue((e as? UsageError)?.message.contains("redact needs --out-dir") == true, "\(e)")
        }
    }

    /// A --quality value strictly inside RedactDefaults.qualityRange, rounded to 0.01, so the
    /// tests never hard-code a number the engine PR (P8) could move out of range.
    private var midQuality: Double {
        let r = RedactDefaults.qualityRange
        return ((r.lowerBound + r.upperBound) / 2 * 100).rounded() / 100
    }

    /// Assert the arguments are a usage error whose message contains `fragment`.
    /// Every usage error becomes exit 2 in CLI.run, so a thrown UsageError is "exit 2" here.
    private func assertUsage(_ args: [String], contains fragment: String,
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try redact(args), "expected a usage error for \(args)", file: file, line: line) { e in
            guard let u = e as? UsageError else { return XCTFail("not a UsageError: \(e)", file: file, line: line) }
            XCTAssertTrue(u.message.contains(fragment), "\(u.message) should contain \(fragment)", file: file, line: line)
        }
    }

    func testRedactParsesEveryFlagInTheTable() throws {
        // Defaults: only a destination and a file given.
        let d = try redact(["--beside", "a.png"])
        XCTAssertEqual(d.redact.paths, ["a.png"])
        XCTAssertEqual(d.redact.destination, .beside)
        XCTAssertEqual(d.redact.onClash, RedactDefaults.onClash)
        XCTAssertEqual(d.redact.quality, RedactDefaults.quality)
        XCTAssertFalse(d.redact.dryRun)
        XCTAssertFalse(d.shared.json)
        XCTAssertFalse(d.shared.noLedger)
        XCTAssertNil(d.shared.rulesPath)
        XCTAssertEqual(d.shared.minConfidence, RedactDefaults.minConfidence)
        XCTAssertTrue(d.shared.redact, "redaction is never off in redact")

        // Every flag of the table at once.
        let all = try redact(["--out-dir", "/tmp/out", "--on-clash", "skip", "--rules", "r.json",
                              "--min-conf", "0.5", "--quality", String(midQuality), "--dry-run", "--json", "--no-ledger",
                              "a.png", "b.jpg"])
        XCTAssertEqual(all.redact.paths, ["a.png", "b.jpg"])
        XCTAssertEqual(all.redact.destination, .outDir("/tmp/out"))
        XCTAssertEqual(all.redact.onClash, .skip)
        XCTAssertEqual(all.redact.quality, midQuality)
        XCTAssertTrue(all.redact.dryRun)
        XCTAssertTrue(all.shared.json)
        XCTAssertTrue(all.shared.noLedger)
        XCTAssertEqual(all.shared.rulesPath, "r.json")
        XCTAssertEqual(all.shared.minConfidence, 0.5)

        // Options may come after the files too.
        XCTAssertEqual(try redact(["a.png", "--beside", "--json"]).redact.paths, ["a.png"])

        // Flags that take a value refuse a missing one, or a flag in its place.
        assertUsage(["--beside", "a.png", "--rules"], contains: "--rules needs a value")
        assertUsage(["--out-dir", "--beside", "a.png"], contains: "--out-dir needs a value")
        assertUsage(["--beside", "--quality", "a.png"], contains: "--quality")
        assertUsage(["--beside", "--on-clash"], contains: "--on-clash needs a value")
    }

    func testRedactNeedsExactlyOneDestination() throws {
        assertUsage(["a.png"], contains: "--out-dir")                          // neither
        assertUsage(["a.png"], contains: "--beside")
        assertUsage(["--out-dir", "o", "--beside", "a.png"], contains: "not both")
        assertUsage(["--beside", "--out-dir", "o", "a.png"], contains: "not both")
        assertUsage(["--out-dir", "o", "--out-dir", "p", "a.png"], contains: "--out-dir given twice")
        // The same folder twice is the same request, not a conflict.
        XCTAssertEqual(try redact(["--out-dir", "o", "--out-dir", "o", "a.png"]).redact.destination, .outDir("o"))
        // A control character in the folder could forge output lines.
        assertUsage(["--out-dir", "o\nwrote: /etc", "a.png"], contains: "control characters")
        assertUsage(["--out-dir", "o\u{7}", "a.png"], contains: "control characters")
        // No file at all.
        assertUsage(["--beside"], contains: "at least one file")
        assertUsage(["--beside", "--"], contains: "at least one file")
    }

    func testRedactRejectsOtherModesFlagByFlag() {
        // The 13 flags of the composition table. Each message names its flag.
        let rejected: [(flag: String, args: [String], why: String)] = [
            ("--raw", [], "paints nothing"),
            ("--text", ["notes.txt"], "different mode"),
            ("--video", ["v.mp4"], "different mode"),
            ("--frames-at", ["10"], "different mode"),
            ("--chapters", ["meta.json"], "different mode"),
            ("--scene", ["0.3"], "different mode"),
            ("--max-frames", ["10"], "different mode"),
            ("--dedupe", ["0.8"], "different mode"),
            ("--ledger", [], "different mode"),
            ("--newest", [], "pass the files"),
            ("--cleanshot", [], "pass the files"),
            ("--force-ocr", [], "always reads"),
            ("--stats", [], "no token saving"),
        ]
        XCTAssertEqual(rejected.count, 13)
        for r in rejected {
            assertUsage(["--beside"] + [r.flag] + r.args + ["a.png"], contains: "redact: \(r.flag)")
            assertUsage(["--beside"] + [r.flag] + r.args + ["a.png"], contains: r.why)
            // Order does not matter: after a file it is still refused.
            assertUsage(["--beside", "a.png", r.flag] + r.args, contains: "redact: \(r.flag)")
        }
        // Anything else is an unknown option, never a file.
        assertUsage(["--beside", "--bogus", "a.png"], contains: "redact: unknown option --bogus")
        assertUsage(["--beside", "-j", "a.png"], contains: "redact: unknown option -j")
    }

    func testRedactMinConfCanOnlyRaise() throws {
        assertUsage(["--beside", "--min-conf", "0.29", "a.png"], contains: "can only raise")
        assertUsage(["--beside", "--min-conf", "0", "a.png"], contains: "can only raise")
        assertUsage(["--beside", "--min-conf", "1.5", "a.png"], contains: "between 0 and 1")
        assertUsage(["--beside", "--min-conf", "nan", "a.png"], contains: "between 0 and 1")
        assertUsage(["--beside", "--min-conf", "x", "a.png"], contains: "between 0 and 1")
        XCTAssertEqual(try redact(["--beside", "--min-conf", "0.3", "a.png"]).shared.minConfidence, 0.3)
        XCTAssertEqual(try redact(["--beside", "--min-conf", "0.9", "a.png"]).shared.minConfidence, 0.9)
    }

    func testRedactQualityBounds() throws {
        // Bounds come from RedactDefaults.qualityRange, so this passes before and after the
        // engine PR (P8) moves the range. One step is 0.01, the finest value anyone types.
        let lo = RedactDefaults.qualityRange.lowerBound, hi = RedactDefaults.qualityRange.upperBound
        let message = "--quality must be between \(Options.qualityBoundsText)"
        // The message names both bounds: read them back as numbers ("0.5 and 1" gives [0.5, 1.0]).
        XCTAssertEqual(Options.qualityBoundsText.components(separatedBy: " and ").compactMap(Double.init), [lo, hi])
        assertUsage(["--beside", "--quality", String(lo - 0.01), "a.png"], contains: message)   // one step below
        assertUsage(["--beside", "--quality", String(hi + 0.01), "a.png"], contains: message)   // one step above
        assertUsage(["--beside", "--quality", "nan", "a.png"], contains: message)
        assertUsage(["--beside", "--quality", "high", "a.png"], contains: message)
        XCTAssertEqual(try redact(["--beside", "--quality", String(lo), "a.png"]).redact.quality, lo)   // inclusive
        XCTAssertEqual(try redact(["--beside", "--quality", String(hi), "a.png"]).redact.quality, hi)
    }

    func testRedactOnClashValuesAndDefault() throws {
        XCTAssertEqual(Options.RedactOptions(paths: ["a"], destination: .beside).onClash, RedactDefaults.onClash)
        XCTAssertEqual(try redact(["--beside", "a.png"]).redact.onClash, RedactDefaults.onClash)
        for policy in ClashPolicy.allCases {
            XCTAssertEqual(try redact(["--beside", "--on-clash", policy.rawValue, "a.png"]).redact.onClash, policy)
        }
        assertUsage(["--beside", "--on-clash", "overwrite", "a.png"], contains: "--on-clash takes suffix, skip or error")
        assertUsage(["--beside", "--on-clash", "SKIP", "a.png"], contains: "--on-clash takes")
    }

    func testRedactDoubleDashMakesEverythingAFile() throws {
        let r = try redact(["--beside", "--", "--raw", "x.png"])
        XCTAssertEqual(r.redact.paths, ["--raw", "x.png"])
        XCTAssertTrue(r.shared.redact)
        // Every flag-looking token after "--" is a file, including the destination flags.
        let r2 = try redact(["--out-dir", "o", "--", "--beside", "--out-dir", "--json", "-h", "--preset"])
        XCTAssertEqual(r2.redact.paths, ["--beside", "--out-dir", "--json", "-h", "--preset"])
        XCTAssertEqual(r2.redact.destination, .outDir("o"))
        XCTAssertFalse(r2.shared.json)
        // A flag before "--" still applies.
        XCTAssertTrue(try redact(["--beside", "--json", "--", "a.png"]).shared.json)
    }

    func testRedactNotYetFlagsSayNotAvailable() {
        assertUsage(["--beside", "--preset", "1", "a.png"], contains: "redact: --preset is not available yet")
    }

    /// CHE-13 (parity plan 4.2, CS-65): the PDF flags parse, default to the engine's own defaults
    /// (all pages, cap 200, 144 DPI, pages at q0.85), and refuse bad or conflicting values.
    func testRedactPDFFlags() throws {
        let d = try redact(["--beside", "a.pdf"])
        XCTAssertNil(d.redact.pages)
        XCTAssertEqual(d.redact.maxPages, 200)
        XCTAssertEqual(d.redact.dpi, 144)
        XCTAssertEqual(d.redact.pdfQuality, 0.85)
        XCTAssertEqual(d.redact.maxPages, Redact.PDFOptions().maxPages)
        XCTAssertEqual(d.redact.dpi, Redact.PDFOptions().dpi)
        XCTAssertEqual(d.redact.pdfQuality, Redact.PDFOptions().quality)
        XCTAssertEqual(d.redact.quality, RedactDefaults.quality, "images keep their own quality default")

        let all = try redact(["--beside", "--pages", "2-4", "--max-pages", "3", "--dpi", "200", "a.pdf"])
        XCTAssertEqual(all.redact.pages, 2...4)
        XCTAssertEqual(all.redact.maxPages, 3)
        XCTAssertEqual(all.redact.dpi, 200)
        XCTAssertEqual(try redact(["--beside", "--pages", "7", "a.pdf"]).redact.pages, 7...7)
        // --quality reaches the page pictures too.
        let q = try redact(["--beside", "--quality", String(midQuality), "a.pdf"])
        XCTAssertEqual(q.redact.quality, midQuality)
        XCTAssertEqual(q.redact.pdfQuality, midQuality)
        // The DPI bounds come from the engine and are inclusive.
        let lo = Redact.PDFOptions.dpiRange.lowerBound, hi = Redact.PDFOptions.dpiRange.upperBound
        XCTAssertEqual(try redact(["--beside", "--dpi", String(Int(lo)), "a.pdf"]).redact.dpi, lo)
        XCTAssertEqual(try redact(["--beside", "--dpi", String(Int(hi)), "a.pdf"]).redact.dpi, hi)
        for bad in [String(Int(lo) - 1), String(Int(hi) + 1), "144.5", "nan", "lots"] {
            assertUsage(["--beside", "--dpi", bad, "a.pdf"], contains: "redact: --dpi must be a whole number from \(Int(lo)) to \(Int(hi))")
        }
        for bad in ["0", "1.5", "many"] {
            assertUsage(["--beside", "--max-pages", bad, "a.pdf"], contains: "redact: --max-pages must be a whole number of at least 1")
        }
        for bad in ["0", "3-2", "a", "2-", "1-2-3"] {
            assertUsage(["--beside", "--pages", bad, "a.pdf"], contains: "redact: --pages: expected N or N-M")
        }
        // A value that looks like a flag is not taken as the value.
        assertUsage(["--beside", "--pages", "-3", "a.pdf"], contains: "redact: --pages needs a value")
        // The same value twice is fine; two different values is a guess.
        XCTAssertEqual(try redact(["--beside", "--dpi", "150", "--dpi", "150", "a.pdf"]).redact.dpi, 150)
        assertUsage(["--beside", "--dpi", "150", "--dpi", "200", "a.pdf"], contains: "redact: --dpi given twice with different values")
        assertUsage(["--beside", "--pages", "1", "--pages", "2", "a.pdf"], contains: "redact: --pages given twice with different values")
        assertUsage(["--beside", "--max-pages", "1", "--max-pages", "2", "a.pdf"],
                    contains: "redact: --max-pages given twice with different values")
    }

    func testAFileNamedRedactStillReadsAfterDoubleDash() throws {
        XCTAssertEqual(try Options.parse(["--", "redact"]).command, .files(["redact"]))
        XCTAssertEqual(try Options.parse(["--json", "--", "redact", "--beside"]).command, .files(["redact", "--beside"]))
    }

    // Review fix: an empty folder resolves to the current directory, so an unset $OUT in
    // `--out-dir "$OUT"` would quietly write into wherever the caller happens to be.
    func testRedactRefusesEmptyOutDir() {
        assertUsage(["--out-dir", "", "a.png"], contains: "--out-dir must not be empty")
        assertUsage(["--beside", "--out-dir", "", "a.png"], contains: "--out-dir must not be empty")
    }

    // Review fix: an empty file name is the same unset-variable slip (`redact --beside "$F"`),
    // before or after "--", alone or next to a real file.
    func testRedactRefusesEmptyFileName() {
        assertUsage(["--beside", ""], contains: "a file name must not be empty")
        assertUsage(["--beside", "a.png", ""], contains: "a file name must not be empty")
        assertUsage(["--beside", "--", ""], contains: "a file name must not be empty")
    }

    // Review fix: a control character in a file name could forge output lines, as in --out-dir.
    func testRedactRefusesControlCharactersInFileNames() {
        assertUsage(["--beside", "a.png\nwrote: /tmp/x.png"], contains: "control characters")
        assertUsage(["--beside", "a.png", "b\u{7}.png"], contains: "control characters")
        assertUsage(["--out-dir", "o", "--", "c\r.png"], contains: "control characters")
    }

    // CHE-138: C0, DEL and C1 stay refused in a file name and in --out-dir. A control character can
    // forge a `wrote:` or ledger line, so every one of them is a usage error, before or after "--".
    func testRedactStillRefusesEveryControlCharacter() {
        for bad in ["a\nb.png", "a\u{7}b.png", "a\rb.png", "a\u{0}b.png", "a\u{1B}b.png",
                    "a\u{7F}b.png", "a\u{85}b.png", "a\u{9F}b.png"] {
            assertUsage(["--beside", bad], contains: "control characters")
            assertUsage(["--out-dir", "o" + bad, "a.png"], contains: "control characters")
            assertUsage(["--out-dir", "o", "--", bad], contains: "control characters")
        }
    }

    // CHE-138, Ryan's pick A: the bidi overrides and isolates reorder or hide the text around them,
    // so they stay refused in a file name and in --out-dir, and the usage error names them. One case
    // per scalar: U+202A to U+202E and U+2066 to U+2069.
    func testRedactRefusesBidiOverridesAndIsolates() {
        let refused: [UInt32] = [0x202A, 0x202B, 0x202C, 0x202D, 0x202E,
                                 0x2066, 0x2067, 0x2068, 0x2069]
        for value in refused {
            let scalar = Unicode.Scalar(value)!
            let name = "a" + String(scalar) + "b.png"
            assertUsage(["--beside", name], contains: "bidi overrides")
            assertUsage(["--out-dir", "/tmp/out" + String(scalar), "a.png"], contains: "bidi overrides")
            assertUsage(["--out-dir", "o", "--", name], contains: "bidi overrides")
        }
    }

    // CHE-138 review: the deprecated format controls (U+206A to U+206F) and the tag block (U+E0000
    // to U+E007F) are invisible and no real name needs them, so they are refused in a file name and in
    // --out-dir too. Every scalar of both ranges, in all three spots.
    func testRedactRefusesDeprecatedFormatControlsAndTagCharacters() {
        let values = Array(UInt32(0x206A)...0x206F) + Array(UInt32(0xE0000)...0xE007F)
        for value in values {
            let scalar = Unicode.Scalar(value)!
            let name = "a" + String(scalar) + "b.png"
            assertUsage(["--beside", name], contains: "tag characters")
            assertUsage(["--out-dir", "/tmp/out" + String(scalar), "a.png"], contains: "tag characters")
            assertUsage(["--out-dir", "o", "--", name], contains: "tag characters")
        }
    }

    // CHE-274: an RGI flag tag sequence (U+1F3F4, gbeng, gbsct or gbwls in tag letters, U+E007F)
    // is accepted in a file name and in --out-dir; a malformed one is still refused in all three spots.
    func testRedactAcceptsFlagTagSequencesOnly() throws {
        func tags(_ code: String) -> String {
            String(String.UnicodeScalarView(code.unicodeScalars.map { Unicode.Scalar(0xE0000 + $0.value)! }))
        }
        let england = "\u{1F3F4}" + tags("gbeng") + "\u{E007F}"
        let name = "team " + england + ".png"
        XCTAssertEqual(try redact(["--beside", name]).redact.paths, [name])
        XCTAssertEqual(try redact(["--out-dir", "/tmp/" + england, "a.png"]).redact.destination, .outDir("/tmp/" + england))
        XCTAssertEqual(try redact(["--out-dir", "o", "--", name]).redact.paths, [name])
        let unterminated = "\u{1F3F4}" + tags("gbeng")
        assertUsage(["--beside", "a" + unterminated + ".png"], contains: "tag characters")
        assertUsage(["--out-dir", "/tmp/" + unterminated, "a.png"], contains: "tag characters")
        assertUsage(["--out-dir", "o", "--", "a" + unterminated + ".png"], contains: "tag characters")
    }

    // CHE-348: a variation selector is refused in a file name and in --out-dir, in all three spots,
    // unless it is one U+FE0E or U+FE0F right after an emoji; the usage error names it. A red heart
    // with its emoji selector, the real case, is accepted.
    func testRedactRefusesVariationSelectorsOutsideEmoji() throws {
        for value in [UInt32(0xFE00), 0xFE0E, 0xFE0F, 0xE0100, 0xE01EF] {
            let scalar = Unicode.Scalar(value)!
            let name = "a" + String(scalar) + "b.png"
            assertUsage(["--beside", name], contains: "variation selectors")
            assertUsage(["--out-dir", "/tmp/out" + String(scalar), "a.png"], contains: "variation selectors")
            assertUsage(["--out-dir", "o", "--", name], contains: "variation selectors")
        }
        assertUsage(["--beside", "\u{2764}\u{FE0F}\u{FE0F}.png"], contains: "variation selectors")
        let heart = "\u{2764}\u{FE0F}.png"
        XCTAssertEqual(try redact(["--beside", heart]).redact.paths, [heart])
        XCTAssertEqual(try redact(["--out-dir", "/tmp/" + heart, "a.png"]).redact.destination, .outDir("/tmp/" + heart))
        XCTAssertEqual(try redact(["--out-dir", "o", "--", heart]).redact.paths, [heart])
    }

    // CHE-138, Ryan's pick A: format characters other than the bidi overrides and isolates, the
    // deprecated format controls and the tag characters are accepted, in a file name and in --out-dir. A zero-width joiner in a joined emoji is the
    // common real case this unblocks; U+200C and U+FEFF are pinned the same way. One case each.
    func testRedactAcceptsInvisibleFormatCharacters() throws {
        let accepted: [UInt32] = [0x200C, 0x200D, 0xFEFF]
        for value in accepted {
            let scalar = Unicode.Scalar(value)!
            let label = "U+" + String(value, radix: 16)
            let name = "a" + String(scalar) + "b.png"
            let r = try redact(["--beside", name])
            XCTAssertEqual(r.redact.paths, [name], label)
            XCTAssertEqual(r.redact.destination, .beside, label)
            let dir = "/tmp/out" + String(scalar)
            let o = try redact(["--out-dir", dir, "a.png"])
            XCTAssertEqual(o.redact.destination, .outDir(dir), label)
        }
        // The real case: a name built from joined emoji, with the joiners kept in the path.
        let joined = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}.png"
        XCTAssertEqual(try redact(["--beside", joined]).redact.paths, [joined])
        XCTAssertEqual(try redact(["--out-dir", "/tmp/" + joined, "a.png"]).redact.destination, .outDir("/tmp/" + joined))
    }

    // Review fix: a repeated flag with a different value is a guess we refuse, like --out-dir.
    func testRedactRepeatedOnClashOrRulesMustAgree() throws {
        assertUsage(["--beside", "--on-clash", "skip", "--on-clash", "error", "a.png"],
                    contains: "--on-clash given twice with different values")
        assertUsage(["--beside", "--rules", "a.json", "--rules", "b.json", "a.png"],
                    contains: "--rules given twice with different files")
        // The same value twice is the same request.
        XCTAssertEqual(try redact(["--beside", "--on-clash", "skip", "--on-clash", "skip", "a.png"]).redact.onClash, .skip)
        XCTAssertEqual(try redact(["--beside", "--rules", "r.json", "--rules", "r.json", "a.png"]).shared.rulesPath, "r.json")
        // An explicit value equal to the default, given twice, is still fine.
        XCTAssertEqual(try redact(["--beside", "--on-clash", "suffix", "--on-clash", "suffix", "a.png"]).redact.onClash, .suffix)
        // ...but the default does not count as a first value: one explicit flag is just a pick.
        XCTAssertEqual(try redact(["--beside", "--on-clash", "error", "a.png"]).redact.onClash, .error)
    }

    // Pre-push review fix: --min-conf and --quality follow the same rule as --out-dir,
    // --on-clash and --rules. The values are compared as numbers, so "0.5" and "0.50" agree.
    func testRedactRepeatedMinConfOrQualityMustAgree() throws {
        assertUsage(["--beside", "--min-conf", "0.5", "--min-conf", "0.6", "a.png"],
                    contains: "--min-conf given twice with different values")
        assertUsage(["--beside", "--quality", String(midQuality), "--quality", String(RedactDefaults.qualityRange.upperBound), "a.png"],
                    contains: "--quality given twice with different values")
        XCTAssertEqual(try redact(["--beside", "--min-conf", "0.5", "--min-conf", "0.50", "a.png"]).shared.minConfidence, 0.5)
        XCTAssertEqual(try redact(["--beside", "--quality", String(midQuality), "--quality", String(midQuality) + "0", "a.png"]).redact.quality, midQuality)
        // The default does not count as a first value: one explicit flag is just a pick.
        XCTAssertEqual(try redact(["--beside", "--min-conf", "0.9", "a.png"]).shared.minConfidence, 0.9)
        XCTAssertEqual(try redact(["--beside", "--quality", String(RedactDefaults.qualityRange.lowerBound), "a.png"]).redact.quality,
                       RedactDefaults.qualityRange.lowerBound)
    }

    // Main added --clipboard (read mode, #34) and --clipboard-out (#37). Both pick another input
    // or output, so in redact they are refused with their own message, like --text and --video.
    // Rule selection on main (rules file v2, #39 and #40) lives inside the --rules file, so
    // redact accepts it through --rules; a command-line --preset is still "not available yet".
    func testRedactRefusesClipboardFlags() throws {
        for flag in ["--clipboard", "--clipboard-out"] {
            assertUsage(["--beside", flag, "a.png"], contains: "redact: \(flag) is not allowed")
            assertUsage(["--beside", flag, "a.png"], contains: "clipboard")
            assertUsage(["--beside", "a.png", flag], contains: "redact: \(flag) is not allowed")
        }
        // After "--" they are file names, as everywhere else.
        XCTAssertEqual(try redact(["--beside", "--", "--clipboard"]).redact.paths, ["--clipboard"])
        // Main's own parsing of the flags is unchanged.
        XCTAssertEqual(try Options.parse(["--clipboard"]).command, .clipboard)
        XCTAssertTrue(try Options.parse(["--clipboard", "--clipboard-out"]).clipboardOut)
        // A v2 rules file (with its preset and disabled list) is chosen with --rules, as in a read.
        XCTAssertEqual(try redact(["--beside", "--rules", "rules-v2.json", "a.png"]).shared.rulesPath, "rules-v2.json")
    }
}
