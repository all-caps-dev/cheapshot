// Swift. CHEAPSHOT_READ_BUDGET (Option B, CHE-287 follow-up): a CLI user can raise the read budget
// for a cold Vision start, never lower it, never past OCR.maxReadBudget, and never inside the hook.
import XCTest
@testable import CheapshotCore

final class ReadBudgetEnvironmentTests: XCTestCase {
    let key = OCR.readBudgetEnvironmentKey

    func testUnsetKeepsTheDefault() {
        XCTAssertEqual(OCR.userReadBudget(environment: [:]), OCR.readBudget)
        XCTAssertEqual(OCR.readBudget, 25, "the default stays 25 s (CHE-201)")
    }

    func testAValueInRangeRaisesTheBudget() {
        XCTAssertEqual(OCR.userReadBudget(environment: [key: "60"]), 60)
        XCTAssertEqual(OCR.userReadBudget(environment: [key: " 45.5 "]), 45.5)
        XCTAssertEqual(OCR.userReadBudget(environment: [key: "25"]), 25)
        XCTAssertEqual(OCR.userReadBudget(environment: [key: "100"]), OCR.maxReadBudget)
    }

    func testAnythingElseIsIgnored() {
        for raw in ["10", "0", "-5", "24.9", "100.1", "500", "abc", "", "nan", "inf", "60s"] {
            XCTAssertEqual(OCR.userReadBudget(environment: [key: raw]), OCR.readBudget, "value \(raw)")
        }
    }

    func testTheDefaultReadBudgetFollowsTheEnvironment() {
        let b = ReadBudget(environment: [key: "60"])
        XCTAssertEqual(b.total, 60)
        XCTAssertEqual(b.requestDeadline, 60, "a cold first request gets the raised budget too")
    }

    func testANamedRequestDeadlineIsKept() {
        let b = ReadBudget(requestDeadline: 5, environment: [key: "60"])
        XCTAssertEqual(b.total, 60)
        XCTAssertEqual(b.requestDeadline, 5)
    }

    func testExplicitBudgetsIgnoreTheEnvironment() {
        let env = [key: "60"]
        let warm = ReadBudget(total: OCR.warmBudget, requestDeadline: OCR.warmBudget, environment: env)
        XCTAssertEqual(warm.total, OCR.warmBudget)
        let explicit = ReadBudget(total: 10, environment: env)
        XCTAssertEqual(explicit.total, 10)
        XCTAssertEqual(explicit.requestDeadline, OCR.requestDeadline)
    }

    func testWithoutTheVariableTheDefaultIsUnchanged() {
        let b = ReadBudget(environment: [:])
        XCTAssertEqual(b.total, OCR.readBudget)
        XCTAssertEqual(b.requestDeadline, OCR.requestDeadline)
    }

    func testTheHookUnsetsTheVariableBeforeItRunsTheBinary() throws {
        // A raised budget inside the hook would outlast its 30 s watchdog and fail open. Nothing
        // else stops that: a PDF gets a fresh budget per page, so no hooks.json timeout bounds it.
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent("plugin/hooks/cheapshot-read.sh"), encoding: .utf8)
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let unset = try XCTUnwrap(lines.firstIndex(of: "unset \(key)"), "cheapshot-read.sh must unset \(key)")
        let budget = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("budget=") })
        XCTAssertLessThan(abs(unset - budget), 6, "keep the unset beside budget= so it runs before any read")
        // Every call of the binary goes through the hook's watchdog, `bounded cheapshot ...`; a
        // bare "cheapshot " also matches message strings, which would weaken this check.
        let firstExec = try XCTUnwrap(lines.firstIndex { !$0.hasPrefix("#") && $0.contains("bounded cheapshot ") },
                                      "no `bounded cheapshot` call found in cheapshot-read.sh")
        XCTAssertLessThan(unset, firstExec, "unset must come before the binary runs")
        // plugin/tests/test-hook.sh also runs the hook with CHEAPSHOT_READ_BUDGET=100 against the
        // fake binary and checks the binary saw it unset.
    }
}
