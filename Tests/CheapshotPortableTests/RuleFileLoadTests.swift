import XCTest
@testable import CheapshotPortable

/// CHE-776: the file read path of ``RuleFile`` (``RuleFile/load(_:)`` and
/// ``RuleFile/loadContents(_:strict:warn:)``). RuleFileTests and RuleFileV2Tests only reach the
/// parsers through `Data` strings, so the `read(_:)` step (RuleFile.swift) never runs there.
/// Each test writes a fixture into a fresh temp folder made in setUp; tearDown removes it.
/// Fixtures are synthetic, like the `S` constants in the other redaction tests.
final class RuleFileLoadTests: XCTestCase {
    /// The temp folder for this test's fixtures, made in setUp, removed in tearDown.
    private var dir: URL!

    /// The v2 object, same shape as the strings RuleFileV2Tests' parse helper feeds
    /// `parseContents` (version, preset, disabled, presets, rules), held as one constant so the
    /// `load` rejection and the `loadContents` acceptance read the identical bytes.
    private let v2JSON = #"{"version": 2, "preset": "everything", "disabled": ["IPV4"], "presets": {"mine": {"disabled": ["EMAIL"]}}, "rules": [{"name": "ticket", "pattern": "\\bINT-\\d{6}\\b"}]}"#

    override func setUpWithError() throws {
        try super.setUpWithError()
        // A per-run folder so parallel test workers never share an index, removed in tearDown.
        dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("che776-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: dir)
        super.tearDown()
    }

    /// Writes one fixture and returns its URL.
    private func write(_ name: String, _ contents: String) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try contents.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// `load` on a version 1 array file: one rule named TICKET, and it redacts the sample.
    func testLoadOnV1ArrayFile() throws {
        let json = #"[{"name":"ticket","pattern":"\\bINT-\\d{6}\\b"}]"#
        let rules = try RuleFile.load(write("v1.json", json))
        XCTAssertEqual(rules.map(\.name), ["TICKET"])
        XCTAssertEqual(rules.first?.pattern, #"\bINT-\d{6}\b"#)
        XCTAssertEqual(Redactor(customRules: rules).redact("INT-123456").text, "[TICKET]")
    }

    /// `load` keeps the version 1 contract on disk too: the v2 object throws, and the message is
    /// the array one ("rules file must be a JSON array of ...", RuleFile.swift).
    func testLoadRejectsV2ObjectFile() throws {
        let url = try write("v2.json", v2JSON)
        XCTAssertThrowsError(try RuleFile.load(url)) { error in
            XCTAssertTrue("\(error)".contains("must be a JSON array"), "error text: \(error)")
        }
    }

    /// `loadContents` reads that same file without throwing, at both strictness levels, with the
    /// values the string parser gives (the shape of RuleFileV2Tests.testFullObjectForm).
    func testLoadContentsReadsV2ObjectFile() throws {
        let url = try write("v2.json", v2JSON)
        for strict in [true, false] {
            var warnings: [String] = []
            let c = try RuleFile.loadContents(url, strict: strict) { warnings.append($0) }
            XCTAssertEqual(c.version, 2, "strict=\(strict)")
            XCTAssertEqual(c.preset, "everything", "strict=\(strict)")
            XCTAssertEqual(c.disabled, ["IPV4"], "strict=\(strict)")
            XCTAssertEqual(c.userPresets, ["mine": ["EMAIL"]], "strict=\(strict)")
            XCTAssertEqual(c.customRules.map(\.name), ["TICKET"], "strict=\(strict)")
            XCTAssertEqual(warnings, [], "strict=\(strict): a valid file is silent")
        }
    }
}
