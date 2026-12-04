import XCTest
@testable import CheapshotPortable

/// Each Golden/cases/NN-name.txt is redacted and compared to Golden/expected/NN-name.txt.
/// A trailing newline in either file is ignored. Every case is one test failure line.
/// Inputs may hold the join marker (see Golden/README.md): it is removed before redacting,
/// so a committed case never contains a whole secret-shaped string for scanners to flag.
final class GoldenTests: XCTestCase {
    /// Swift: the fixture join marker, U+27E6 U+27E7. Never appears in real text.
    static let joinMarker = "\u{27E6}\u{27E7}"

    /// Swift: rebuild the full realistic input by deleting every join marker.
    static func assemble(_ raw: String) -> String {
        raw.replacingOccurrences(of: joinMarker, with: "")
    }

    func testGoldenCases() throws {
        let root = try XCTUnwrap(Bundle.module.url(forResource: "Golden", withExtension: nil))
        let casesDir = root.appendingPathComponent("cases")
        let expectedDir = root.appendingPathComponent("expected")
        let names = try FileManager.default.contentsOfDirectory(atPath: casesDir.path)
            .filter { $0.hasSuffix(".txt") }.sorted()
        // A minimum, not an exact count: two PRs that each add a case and each bump an exact
        // number merge with no conflict and a wrong total. Raise it when you want a new case
        // guarded against deletion; testGoldenCaseNumbersAreUnique catches clashing numbers.
        XCTAssertGreaterThanOrEqual(names.count, 69, "expected at least 69 golden cases, found \(names.count)")
        let redactor = Redactor()
        for name in names {
            let input = try String(contentsOf: casesDir.appendingPathComponent(name), encoding: .utf8)
            let expected = try String(contentsOf: expectedDir.appendingPathComponent(name), encoding: .utf8)
            let got = redactor.redact(Self.assemble(input).trimmingTrailingNewline()).text
            XCTAssertEqual(got, expected.trimmingTrailingNewline(), "golden case \(name)")
        }
    }

    /// Every case is NN-name.txt (two or more digits) and no two cases share a number. Two PRs
    /// that each add "68-..." merge with no git conflict, so only this test catches the clash:
    /// the later PR renumbers its case to the next free number.
    func testGoldenCaseNumbersAreUnique() throws {
        let root = try XCTUnwrap(Bundle.module.url(forResource: "Golden", withExtension: nil))
        let names = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("cases").path)
            .filter { $0.hasSuffix(".txt") }.sorted()
        var byNumber: [String: [String]] = [:]
        for name in names {
            // Swift: the leading digits, which must be followed by "-" and a name.
            let digits = String(name.prefix { $0.isASCII && $0.isNumber })
            let rest = name.dropFirst(digits.count)
            XCTAssertTrue(digits.count >= 2 && rest.hasPrefix("-") && rest.count > "-.txt".count,
                          "golden case \(name) is not named NN-name.txt")
            byNumber[digits, default: []].append(name)
        }
        let clashes = byNumber.filter { $0.value.count > 1 }.values.map { $0.joined(separator: ", ") }.sorted()
        XCTAssertEqual(clashes, [], "golden cases sharing a number (renumber the newer one): \(clashes)")
    }

    /// Every built-in rule fires in at least one golden case, so a rule cannot ship with no
    /// assertion anywhere (audit P1 #8: VAULT_TOKEN had none until 66-vault-tokens). The rules are
    /// read from the redactor's own report over the assembled cases, not from the expected text,
    /// so a tag typed into an input or an orphan expected file cannot stand in for a real match.
    func testEveryBuiltInRuleHasAGoldenCase() throws {
        let root = try XCTUnwrap(Bundle.module.url(forResource: "Golden", withExtension: nil))
        let casesDir = root.appendingPathComponent("cases")
        let expectedDir = root.appendingPathComponent("expected")
        let fm = FileManager.default
        let caseNames = try fm.contentsOfDirectory(atPath: casesDir.path).filter { $0.hasSuffix(".txt") }.sorted()
        let expectedNames = try fm.contentsOfDirectory(atPath: expectedDir.path).filter { $0.hasSuffix(".txt") }.sorted()
        XCTAssertEqual(caseNames, expectedNames, "every golden case needs exactly one expected file")
        let redactor = Redactor()
        var fired = Set<String>()
        for name in caseNames {
            let input = try String(contentsOf: casesDir.appendingPathComponent(name), encoding: .utf8)
            let report = redactor.redact(Self.assemble(input).trimmingTrailingNewline()).report
            fired.formUnion(report.counts.filter { $0.value > 0 }.keys)
        }
        let missing = RuleCatalog.names.filter { !fired.contains($0) }
        XCTAssertEqual(missing, [], "built-in rules that fire in no golden case: \(missing)")
    }

    /// Proves the marker is load-bearing: a marked case redacted as committed (marker left in)
    /// does not match its expected output, and the assembled input does.
    func testJoinMarkerIsStripped() throws {
        let root = try XCTUnwrap(Bundle.module.url(forResource: "Golden", withExtension: nil))
        let name = "36-stripe-keys.txt"
        let raw = try String(contentsOf: root.appendingPathComponent("cases/\(name)"), encoding: .utf8)
        let expected = try String(contentsOf: root.appendingPathComponent("expected/\(name)"), encoding: .utf8)
            .trimmingTrailingNewline()
        XCTAssertTrue(raw.contains(Self.joinMarker), "\(name) should carry the join marker")
        let redactor = Redactor()
        XCTAssertNotEqual(redactor.redact(raw.trimmingTrailingNewline()).text, expected)
        XCTAssertEqual(redactor.redact(Self.assemble(raw).trimmingTrailingNewline()).text, expected)
    }
}

private extension String {
    func trimmingTrailingNewline() -> String {
        hasSuffix("\n") ? String(dropLast()) : self
    }
}
