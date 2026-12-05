import XCTest
@testable import CheapshotPortable

final class LedgerTests: XCTestCase {
    var tmp: URL!
    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ledger-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    func testResolveURLPrefersCheapshotHome() {
        let u = Ledger.resolveURL(environment: ["CHEAPSHOT_HOME": "/x/y"], home: tmp.path)
        XCTAssertEqual(u.path, "/x/y/ledger.jsonl")
    }

    func testResolveURLFallsBackToApplicationSupport() {
        let u = Ledger.resolveURL(environment: [:], home: tmp.path)
        XCTAssertEqual(u.path, tmp.path + "/Library/Application Support/cheapshot/ledger.jsonl")
    }

    // CHE-47: the location rule as a pure function of (platform, environment, home), so the
    // Windows rule is checked here on macOS with a Windows environment dictionary.

    func testLocationMacOSDefaultIsUnchanged() throws {
        XCTAssertEqual(try Ledger.location(platform: .macOS, environment: [:], home: "/Users/a"),
                       "/Users/a/Library/Application Support/cheapshot/ledger.jsonl")
        XCTAssertEqual(try Ledger.location(platform: .macOS, environment: [:], home: tmp.path),
                       Ledger.resolveURL(environment: [:], home: tmp.path).path)
    }

    func testLocationPrefersCheapshotHomeOnBothPlatforms() throws {
        XCTAssertEqual(try Ledger.location(platform: .macOS, environment: ["CHEAPSHOT_HOME": "/x/y"], home: nil),
                       "/x/y/ledger.jsonl")
        XCTAssertEqual(try Ledger.location(platform: .windows, environment: ["CHEAPSHOT_HOME": #"D:\data\cs"#], home: nil),
                       #"D:\data\cs\ledger.jsonl"#)
    }

    func testLocationTreatsEmptyValuesAsUnset() throws {
        XCTAssertEqual(try Ledger.location(platform: .windows,
                                           environment: ["CHEAPSHOT_HOME": "", "LOCALAPPDATA": #"C:\Users\a\AppData\Local"#], home: nil),
                       #"C:\Users\a\AppData\Local\cheapshot\ledger.jsonl"#)
        XCTAssertThrowsError(try Ledger.location(platform: .windows, environment: ["LOCALAPPDATA": ""], home: #"C:\Users\a"#))
        XCTAssertThrowsError(try Ledger.location(platform: .macOS, environment: [:], home: ""))
    }

    func testLocationWindowsDefaultIsLocalAppData() throws {
        XCTAssertEqual(try Ledger.location(platform: .windows, environment: ["LOCALAPPDATA": #"C:\Users\a\AppData\Local"#], home: nil),
                       #"C:\Users\a\AppData\Local\cheapshot\ledger.jsonl"#)
        // A trailing separator or forward slashes still give one clean Windows path.
        XCTAssertEqual(try Ledger.location(platform: .windows, environment: ["LOCALAPPDATA": "C:/Users/a/AppData/Local/"], home: nil),
                       #"C:\Users\a\AppData\Local\cheapshot\ledger.jsonl"#)
    }

    func testLocationMissingHomeOrLocalAppDataIsAnError() {
        XCTAssertThrowsError(try Ledger.location(platform: .macOS, environment: [:], home: nil)) { e in
            XCTAssertTrue("\(e)".contains("home"), "\(e)")
        }
        // Windows never falls back to the macOS home rule.
        XCTAssertThrowsError(try Ledger.location(platform: .windows, environment: [:], home: #"C:\Users\a"#)) { e in
            XCTAssertTrue("\(e)".contains("LOCALAPPDATA"), "\(e)")
        }
    }

    /// The path `append` hands CreateFileW: the location, then the long-path form.
    private static func ext(environment: [String: String], home: String?) throws -> String {
        Ledger.windowsExtended(try Ledger.location(platform: .windows, environment: environment, home: home))
    }

    func testLocationNeverReturnsTheExtendedForm() throws {
        // CHE-47 bot review: the \\?\ form stays at the syscall; location() is a plain path.
        let base = #"C:\"# + String(repeating: "d", count: 300)
        XCTAssertEqual(try Ledger.location(platform: .windows, environment: ["LOCALAPPDATA": base], home: nil),
                       base + #"\cheapshot\ledger.jsonl"#)
    }

    func testLongPathIsNormalisedBeforeThePrefix() {
        // \\?\ turns off Win32 normalisation, so `..`, `.` and doubled separators must go first.
        let d = String(repeating: "d", count: 270)
        XCTAssertEqual(Ledger.windowsExtended(#"C:\work\..\"# + d + #"\.\x"#), #"\\?\C:\"# + d + #"\x"#)
        XCTAssertEqual(Ledger.windowsExtended(#"D:\a\\b\"# + d), #"\\?\D:\a\b\"# + d)
        XCTAssertEqual(Ledger.windowsExtended(#"\\srv\share\..\..\"# + d), #"\\?\UNC\srv\share\"# + d)
        // A single trailing period goes, as Win32 drops it; "..." stays.
        XCTAssertEqual(Ledger.windowsExtended(#"C:\long\dir.\"# + d), #"\\?\C:\long\dir\"# + d)
        XCTAssertEqual(Ledger.windowsExtended(#"C:\long\...\"# + d), #"\\?\C:\long\...\"# + d)
        // `..` past the root stays at the root, as Win32 does.
        XCTAssertEqual(Ledger.windowsExtended(#"C:\..\..\"# + d), #"\\?\C:\"# + d)
        // Normalising below MAX_PATH needs no prefix at all.
        let shrinks = #"C:\"# + String(repeating: "z", count: 200) + #"\..\"# + String(repeating: "y", count: 60)
        XCTAssertEqual(Ledger.windowsExtended(shrinks), #"C:\"# + String(repeating: "y", count: 60))
        // Drive-relative and plain relative paths: never prefixed or rewritten.
        XCTAssertEqual(Ledger.windowsExtended("C:" + d), "C:" + d)
        XCTAssertEqual(Ledger.windowsExtended(#"..\"# + d), #"..\"# + d)
    }

    func testLocationWindowsLongPathGetsExtendedPrefix() throws {
        // MAX_PATH is 260 with the terminating NUL, so a path of 260 characters or more needs \\?\.
        let base = #"C:\"# + String(repeating: "d", count: 240)
        let long = try Self.ext(environment: ["LOCALAPPDATA": base], home: nil)
        XCTAssertEqual(long, #"\\?\"# + base + #"\cheapshot\ledger.jsonl"#)
        let unc = try Self.ext(environment: ["LOCALAPPDATA": #"\\srv\share\"# + String(repeating: "e", count: 250)], home: nil)
        XCTAssertTrue(unc.hasPrefix(#"\\?\UNC\srv\share\"#), unc)
        // Already extended: left alone. Short: no prefix.
        let pre = #"\\?\C:\"# + String(repeating: "f", count: 260)
        XCTAssertEqual(try Self.ext(environment: ["CHEAPSHOT_HOME": pre], home: nil), pre + #"\ledger.jsonl"#)
        let short = try Self.ext(environment: ["LOCALAPPDATA": #"C:\L"#], home: nil)
        XCTAssertEqual(short, #"C:\L\cheapshot\ledger.jsonl"#)
        // The boundary: 259 characters stays plain, 260 gets the prefix.
        let tail = #"\cheapshot\ledger.jsonl"#
        let b259 = #"C:\"# + String(repeating: "g", count: 259 - 3 - tail.count)
        XCTAssertEqual(try Self.ext(environment: ["LOCALAPPDATA": b259], home: nil).count, 259)
        XCTAssertFalse(try Self.ext(environment: ["LOCALAPPDATA": b259], home: nil).hasPrefix(#"\\?\"#))
        XCTAssertTrue(try Self.ext(environment: ["LOCALAPPDATA": b259 + "g"], home: nil).hasPrefix(#"\\?\"#))
    }

    func testLocationWindowsLengthIsUTF16AndOnlyAbsolutePathsArePrefixed() throws {
        // MAX_PATH counts UTF-16 units: a decomposed e-acute is 1 Character but 2 units, so this
        // path is under 260 Characters and over 260 units, and must get the prefix.
        let tail = #"\cheapshot\ledger.jsonl"#
        let base = #"C:\"# + String(repeating: "e\u{301}", count: (262 - 3 - tail.utf16.count) / 2)
        let p = try Self.ext(environment: ["LOCALAPPDATA": base], home: nil)
        XCTAssertLessThan(p.count, 260)
        XCTAssertTrue(p.hasPrefix(#"\\?\"#), p)
        // A relative path is never prefixed: \\?\ would make it an invalid name.
        let rel = String(repeating: "r", count: 270)
        XCTAssertFalse(try Self.ext(environment: ["CHEAPSHOT_HOME": rel], home: nil).hasPrefix(#"\\?\"#))
    }

    func testAppendWritesOneSortedJSONLine() throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("sub/ledger.jsonl"))
        try ledger.append(LedgerEntry(ts: "2026-09-08T01:05:35Z", mode: "image", inputs: 1, imageTokens: 1550, textTokens: 54, redactions: 10))
        let body = try String(contentsOf: ledger.url, encoding: .utf8)
        XCTAssertEqual(body, #"{"image_tokens":1550,"inputs":1,"mode":"image","redactions":10,"saved":1496,"text_tokens":54,"ts":"2026-09-08T01:05:35Z"}"# + "\n")
        XCTAssertEqual(try ledger.entries().count, 1)
        XCTAssertEqual(try ledger.entries()[0].saved, 1496)
    }

    func testSavedNeverNegative() {
        let e = LedgerEntry(mode: "image", inputs: 1, imageTokens: 10, textTokens: 50, redactions: 0)
        XCTAssertEqual(e.saved, 0)
    }

    func testConcurrentAppendsDoNotInterleave() throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        DispatchQueue.concurrentPerform(iterations: 64) { i in
            try? ledger.append(LedgerEntry(mode: "image", inputs: i, imageTokens: 1000 + i, textTokens: 10, redactions: 0))
        }
        let lines = try String(contentsOf: ledger.url, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, 64)
        XCTAssertEqual(try ledger.entries().count, 64, "every line must decode")
    }

    func testSummaryTotalsAndDayFilter() throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        try ledger.append(LedgerEntry(ts: "2020-01-01T00:00:00Z", mode: "image", inputs: 1, imageTokens: 1000, textTokens: 100, redactions: 2))
        try ledger.append(LedgerEntry(mode: "video", inputs: 12, imageTokens: 2000, textTokens: 500, redactions: 1))
        let all = try ledger.summary()
        XCTAssertEqual(all.runs, 2); XCTAssertEqual(all.days, 2); XCTAssertEqual(all.inputs, 13)
        XCTAssertEqual(all.imageTokens, 3000); XCTAssertEqual(all.textTokens, 600); XCTAssertEqual(all.saved, 2400)
        XCTAssertEqual(all.redactions, 3); XCTAssertEqual(all.percent, 80)
        let week = try ledger.summary(days: 7)
        XCTAssertEqual(week.runs, 1); XCTAssertEqual(week.imageTokens, 2000)
    }

    func testSummaryByModeSplitsAndSortsBySaved() throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 1000, textTokens: 100, redactions: 2))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 500, textTokens: 100, redactions: 1))
        try ledger.append(LedgerEntry(mode: "video", inputs: 70, imageTokens: 90_000, textTokens: 8_000, redactions: 9))
        try ledger.append(LedgerEntry(mode: "pdf", inputs: 3, imageTokens: 300, textTokens: 200, redactions: 0))
        let modes = try ledger.summaryByMode()
        XCTAssertEqual(modes.map(\.mode), ["video", "image", "pdf"], "biggest saving first")
        XCTAssertEqual(modes[0].runs, 1); XCTAssertEqual(modes[0].inputs, 70)
        XCTAssertEqual(modes[0].saved, 82_000); XCTAssertEqual(modes[0].percent, 91)
        XCTAssertEqual(modes[1].runs, 2); XCTAssertEqual(modes[1].imageTokens, 1500)
        XCTAssertEqual(modes[1].saved, 1300); XCTAssertEqual(modes[1].redactions, 3)
        XCTAssertEqual(modes[2].mode, "pdf"); XCTAssertEqual(modes[2].saved, 100)
        // The split must reconcile with the whole-ledger totals, or the table lies.
        let all = try ledger.summary()
        XCTAssertEqual(modes.reduce(0) { $0 + $1.saved }, all.saved)
        XCTAssertEqual(modes.reduce(0) { $0 + $1.runs }, all.runs)
        XCTAssertEqual(modes.reduce(0) { $0 + $1.inputs }, all.inputs)
    }

    func testSummaryByModeHonoursDayWindow() throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        try ledger.append(LedgerEntry(ts: "2020-01-01T00:00:00Z", mode: "pdf", inputs: 1, imageTokens: 900, textTokens: 100, redactions: 0))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 400, textTokens: 100, redactions: 0))
        XCTAssertEqual(try ledger.summaryByMode().map(\.mode), ["pdf", "image"])
        XCTAssertEqual(try ledger.summaryByMode(days: 7).map(\.mode), ["image"])
    }

    func testSummaryByModeOfMissingFileIsEmpty() throws {
        XCTAssertEqual(try Ledger(at: tmp.appendingPathComponent("nope.jsonl")).summaryByMode(), [])
    }

    func testSummaryTextByModeAlignsAndTotals() throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        try ledger.append(LedgerEntry(ts: "2026-09-20T01:00:00Z", mode: "video", inputs: 70, imageTokens: 90_000, textTokens: 8_000, redactions: 9))
        try ledger.append(LedgerEntry(ts: "2026-09-20T02:00:00Z", mode: "image", inputs: 1, imageTokens: 1000, textTokens: 100, redactions: 2))
        let text = ledger.summaryTextByMode(try ledger.summary(), try ledger.summaryByMode())
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        XCTAssertEqual(lines[0], "cheapshot ledger  (1 day, by mode)")
        XCTAssertTrue(lines[1].contains("mode") && lines[1].hasSuffix("redactions"), lines[1])
        XCTAssertTrue(lines[2].contains("video"), lines[2])
        XCTAssertTrue(lines[4].contains("TOTAL") && lines[4].contains("82900"), lines[4])
        // Every row is the same width, or the columns do not line up in a terminal.
        XCTAssertEqual(Set(lines[1...4].map(\.count)).count, 1, "ragged columns: \(lines[1...4].map(\.count))")
    }

    func testSessionIsOmittedWhenUnsetSoOldLinesStayByteIdentical() throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        try ledger.append(LedgerEntry(ts: "2026-09-08T01:05:35Z", mode: "image", inputs: 1, imageTokens: 1550, textTokens: 54, redactions: 10))
        // An empty string is treated as absent: the hook must never record a session it did not get.
        try ledger.append(LedgerEntry(ts: "2026-09-08T01:05:36Z", mode: "image", inputs: 1, imageTokens: 1550, textTokens: 54, redactions: 10, session: ""))
        let lines = try String(contentsOf: ledger.url, encoding: .utf8).split(separator: "\n").map(String.init)
        XCTAssertEqual(lines[0], #"{"image_tokens":1550,"inputs":1,"mode":"image","redactions":10,"saved":1496,"text_tokens":54,"ts":"2026-09-08T01:05:35Z"}"#)
        XCTAssertFalse(lines[1].contains("session"), lines[1])
        XCTAssertNil(try ledger.entries()[0].session)
    }

    func testSessionRoundTripsAndOldLinesStillDecode() throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        // A line written before the field existed must still decode, with a nil session.
        try Data((#"{"image_tokens":100,"inputs":1,"mode":"image","redactions":0,"saved":90,"text_tokens":10,"ts":"2026-09-01T00:00:00Z"}"# + "\n").utf8)
            .write(to: ledger.url)
        try ledger.append(LedgerEntry(ts: "2026-09-02T00:00:00Z", mode: "image", inputs: 1, imageTokens: 200, textTokens: 20, redactions: 0, session: "abc-123"))
        let e = try ledger.entries()
        XCTAssertEqual(e.count, 2)
        XCTAssertNil(e[0].session)
        XCTAssertEqual(e[1].session, "abc-123")
        XCTAssertTrue(try String(contentsOf: ledger.url, encoding: .utf8).contains(#""session":"abc-123""#))
    }

    func testSummaryBySessionGroupsAndKeepsUntaggedSeparate() throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        try ledger.append(LedgerEntry(mode: "video", inputs: 70, imageTokens: 90_000, textTokens: 8_000, redactions: 9, session: "sess-a"))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 1000, textTokens: 100, redactions: 2, session: "sess-a"))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 500, textTokens: 100, redactions: 0, session: "sess-b"))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 300, textTokens: 100, redactions: 0))
        let rows = try ledger.summaryBySession()
        XCTAssertEqual(rows.map(\.label), ["sess-a", "sess-b", "(untagged)"], "biggest saving first")
        XCTAssertEqual(rows[0].runs, 2); XCTAssertEqual(rows[0].saved, 82_900)
        XCTAssertNil(rows[2].session, "an untagged row keeps a nil session, it is not the literal string")
        XCTAssertEqual(rows[2].saved, 200)
        // The grouping must reconcile with the flat totals, and with the mode split.
        let all = try ledger.summary()
        XCTAssertEqual(rows.reduce(0) { $0 + $1.saved }, all.saved)
        XCTAssertEqual(rows.reduce(0) { $0 + $1.runs }, all.runs)
        XCTAssertEqual(rows.reduce(0) { $0 + $1.saved }, try ledger.summaryByMode().reduce(0) { $0 + $1.saved })
    }

    /// Pass-through lines carry no tokens and stay out of the flat totals; the session split must
    /// leave them out too, or its runs would not add up to the summary's.
    func testSummaryBySessionLeavesPassthroughsOut() throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 1000, textTokens: 100, redactions: 0, session: "sess-a"))
        var p = LedgerEntry.passthrough(reason: "allow"); p.session = "sess-a"
        try ledger.append(p)
        try ledger.append(LedgerEntry.passthrough(reason: "error"))
        let rows = try ledger.summaryBySession()
        XCTAssertEqual(rows.map(\.label), ["sess-a"], "an untagged pass-through must not make an (untagged) row")
        XCTAssertEqual(rows[0].runs, 1)
        XCTAssertEqual(rows.reduce(0) { $0 + $1.runs }, try ledger.summary().runs)
    }

    func testSummaryBySessionHonoursDayWindowAndEmptyLedger() throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        try ledger.append(LedgerEntry(ts: "2020-01-01T00:00:00Z", mode: "pdf", inputs: 1, imageTokens: 900, textTokens: 100, redactions: 0, session: "old"))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 400, textTokens: 100, redactions: 0, session: "new"))
        XCTAssertEqual(try ledger.summaryBySession().map(\.label), ["old", "new"])
        XCTAssertEqual(try ledger.summaryBySession(days: 7).map(\.label), ["new"])
        XCTAssertEqual(try Ledger(at: tmp.appendingPathComponent("nope.jsonl")).summaryBySession(), [])
    }

    /// An empty id read from disk (a hand edit, another writer) counts as unset, like on write.
    func testSummaryBySessionTreatsAnEmptyIdOnDiskAsUntagged() throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        try Data((#"{"image_tokens":100,"inputs":1,"mode":"image","redactions":0,"saved":90,"session":"","text_tokens":10,"ts":"2026-09-01T00:00:00Z"}"# + "\n").utf8)
            .write(to: ledger.url)
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 300, textTokens: 100, redactions: 0))
        let rows = try ledger.summaryBySession()
        XCTAssertEqual(rows.map(\.label), ["(untagged)"], "an empty id on disk made its own row")
        XCTAssertNil(rows[0].session)
        XCTAssertEqual(rows[0].runs, 2)
    }

    /// The table escapes control characters in an id (display only); the stored id stays verbatim.
    func testSessionTableEscapesControlCharacters() throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        let id = "a\nb\u{1B}[2Jc\u{7F}d\u{85}e\u{202E}f\u{2066}g"
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 300, textTokens: 100, redactions: 0, session: id))
        let text = ledger.summaryTextBySession(try ledger.summary(), try ledger.summaryBySession())
        XCTAssertTrue(text.contains("a?b?[2Jc?d?e?f?g"), text)
        XCTAssertFalse(text.unicodeScalars.contains { $0.value == 0x1B || $0.value == 0x7F || $0.value == 0x85 || $0.value == 0x202E || $0.value == 0x2066 })
        XCTAssertEqual(text.components(separatedBy: "\n").count, 6, "a newline in the id split a row")
        XCTAssertEqual(try ledger.entries()[0].session, id, "the stored id must stay verbatim")
    }

    /// CHE-359: U+2028 LINE SEPARATOR and U+2029 PARAGRAPH SEPARATOR are Zl/Zp, not Cf, so the
    /// format-character check alone let them through; a consumer splitting on Unicode line
    /// terminators would read one row as two, and a fake summary line could follow.
    func testSessionTableEscapesLineAndParagraphSeparators() throws {
        XCTAssertEqual(Ledger.displayLabel("a\u{2028}b\u{2029}c"), "a?b?c")
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        let id = "s\u{2028}cheapshot saved 999999 tokens\u{2029}x"
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 300, textTokens: 100, redactions: 0, session: id))
        let rows = try ledger.summaryBySession()
        XCTAssertEqual(rows.map(\.session), [id], "the summary's session field must stay verbatim")
        let text = ledger.summaryTextBySession(try ledger.summary(), rows)
        XCTAssertTrue(text.contains("s?cheapshot saved 999999 tokens?x"), text)
        XCTAssertFalse(text.unicodeScalars.contains { $0.value == 0x2028 || $0.value == 0x2029 })
        XCTAssertEqual(try ledger.entries()[0].session, id, "the stored id must stay verbatim")
    }

    func testSummaryOfMissingFileIsZero() throws {
        let s = try Ledger(at: tmp.appendingPathComponent("nope.jsonl")).summary()
        XCTAssertEqual(s.runs, 0); XCTAssertEqual(s.percent, 0)
    }

    func testSummaryText() {
        let s = LedgerSummary(days: 1, runs: 2, inputs: 3, imageTokens: 1000, textTokens: 100, saved: 900, redactions: 4, percent: 90)
        let text = Ledger(at: tmp).summaryText(s)
        XCTAssertTrue(text.contains("cheapshot ledger  (1 day)"))
        XCTAssertTrue(text.contains("saved          900  (90%)"))
    }

    // Fleet #290 item 4: old lines decode, new optional keys are omitted when unset.
    func testRawAndPassthroughKeysAreOptional() throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        try ledger.append(.passthrough(reason: "allow", ts: "2026-11-20T00:00:00Z"))
        let body = try String(contentsOf: ledger.url, encoding: .utf8)
        XCTAssertEqual(body, #"{"image_tokens":0,"inputs":1,"mode":"passthrough","passthrough_reason":"allow","redactions":0,"saved":0,"text_tokens":0,"ts":"2026-11-20T00:00:00Z"}"# + "\n")
        let entries = try ledger.entries()
        XCTAssertEqual(entries[0].passthroughReason, "allow")
        XCTAssertNil(entries[0].raw)
    }

    func testSummaryLeavesPassthroughsOutOfSavings() throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 1000, textTokens: 100, redactions: 2, raw: true))
        try ledger.append(.passthrough(reason: "no_text"))
        try ledger.append(.passthrough(reason: "allow"))
        let s = try ledger.summary()
        XCTAssertEqual(s.runs, 1)
        XCTAssertEqual(s.inputs, 1)
        XCTAssertEqual(s.rawRuns, 1)
        XCTAssertEqual(s.passthroughs, 2)
        XCTAssertEqual(try ledger.summaryByMode().map(\.mode), ["image"])
        XCTAssertTrue(ledger.summaryText(s).contains("passthroughs   2"))
    }

    func testSummaryTextWithoutRawOrPassthroughsIsUnchanged() throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 1000, textTokens: 100, redactions: 0))
        let text = ledger.summaryText(try ledger.summary())
        XCTAssertFalse(text.contains("passthroughs"))
        XCTAssertTrue(text.hasSuffix("redactions     0\n"))
    }

    // MARK: - CS-89: the via field and the savings split

    /// An old line has no via key and still decodes, with a nil via (read as unknown). A line
    /// written with a via round-trips it.
    func testViaIsOptionalAndOldLinesStillDecode() throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        try Data((#"{"image_tokens":100,"inputs":1,"mode":"image","redactions":0,"saved":90,"text_tokens":10,"ts":"2026-09-01T00:00:00Z"}"# + "\n").utf8)
            .write(to: ledger.url)
        try ledger.append(LedgerEntry(ts: "2026-09-02T00:00:00Z", mode: "image", inputs: 1, imageTokens: 200, textTokens: 20, redactions: 0, via: "read_hook"))
        let e = try ledger.entries()
        XCTAssertEqual(e.count, 2)
        XCTAssertNil(e[0].via)
        XCTAssertEqual(e[1].via, "read_hook")
        XCTAssertTrue(try String(contentsOf: ledger.url, encoding: .utf8).contains(#""via":"read_hook""#))
    }

    /// A run with no via writes no key, so its line stays byte-identical to today's encoding.
    func testViaIsOmittedWhenUnset() throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        try ledger.append(LedgerEntry(ts: "2026-09-08T01:05:35Z", mode: "image", inputs: 1, imageTokens: 1550, textTokens: 54, redactions: 10))
        let body = try String(contentsOf: ledger.url, encoding: .utf8)
        XCTAssertEqual(body, #"{"image_tokens":1550,"inputs":1,"mode":"image","redactions":10,"saved":1496,"text_tokens":54,"ts":"2026-09-08T01:05:35Z"}"# + "\n")
        XCTAssertNil(try ledger.entries()[0].via)
    }

    /// prompt_hook savings are split out; every other line (a known via, an unknown one, no via)
    /// counts as real savings, and the two halves add up to the flat total.
    func testSummarySplitsSavedRealAndAlongside() throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 1000, textTokens: 100, redactions: 0, via: "prompt_hook"))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 2000, textTokens: 100, redactions: 0, via: "read_hook"))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 500, textTokens: 100, redactions: 0))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 300, textTokens: 100, redactions: 0, via: "mcp"))
        let s = try ledger.summary()
        XCTAssertEqual(s.saved, 3400)
        XCTAssertEqual(s.savedAlongside, 900)
        XCTAssertEqual(s.savedReal, 2500, "unknown via counts as real savings")
        XCTAssertEqual(s.savedReal + s.savedAlongside, s.saved)
        XCTAssertEqual(s.promptHookRuns, 1)
    }

    func testSummaryTextAddsThePromptHookLineOnlyWhenPresent() throws {
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 1000, textTokens: 100, redactions: 0, via: "prompt_hook"))
        let text = ledger.summaryText(try ledger.summary())
        XCTAssertEqual(text, """
        cheapshot ledger  (1 day)
          runs           1
          inputs         1
          image tokens   1000
          text tokens    100
          saved          900  (90%)
          redactions     0
          prompt_hook    900  (of saved: text added beside a pasted image)

        """)
    }

    /// The by-mode and by-session tables print a combined TOTAL, so they name the prompt_hook
    /// share under it too, and only when such a line exists.
    func testTableViewsAddThePromptHookLineOnlyWhenPresent() throws {
        let row = "  prompt_hook    900  (of saved: text added beside a pasted image)"
        let ledger = Ledger(at: tmp.appendingPathComponent("ledger.jsonl"))
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 2000, textTokens: 100, redactions: 0, via: "read_hook"))
        for text in [ledger.summaryTextByMode(try ledger.summary(), try ledger.summaryByMode()),
                     ledger.summaryTextBySession(try ledger.summary(), try ledger.summaryBySession())] {
            let lines = text.components(separatedBy: "\n")
            XCTAssertEqual(lines.count, 6, text)
            XCTAssertTrue(lines[3].contains("TOTAL"), text)
            XCTAssertEqual(Array(lines[4...]), ["", ""], text)
        }
        try ledger.append(LedgerEntry(mode: "image", inputs: 1, imageTokens: 1000, textTokens: 100, redactions: 0, via: "prompt_hook"))
        for text in [ledger.summaryTextByMode(try ledger.summary(), try ledger.summaryByMode()),
                     ledger.summaryTextBySession(try ledger.summary(), try ledger.summaryBySession())] {
            let lines = text.components(separatedBy: "\n")
            XCTAssertEqual(lines.count, 7, text)
            XCTAssertTrue(lines[3].contains("TOTAL") && lines[3].contains("2800"), text)
            XCTAssertEqual(Array(lines[4...]), [row, "", ""], text)
        }
    }
}
