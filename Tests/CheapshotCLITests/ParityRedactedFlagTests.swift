// Swift. CHE-879: PipelineParityTests strips today's top-level `redacted` before comparing with
// the frozen CLI. These checks prove the strip fails on a read envelope that lacks the flag or
// carries a non-Boolean one. Its own class: PipelineParityTests' setUp warms up Vision.
import XCTest

final class ParityRedactedFlagTests: XCTestCase {
    let old = #"{"results":[]}"# + "\n"

    func strip(_ after: String, _ args: [String] = ["--json"]) throws -> (String, String) {
        try PipelineParityTests.withoutRedactedFlag(args, old, after, file: #filePath, line: #line)
    }

    func testABooleanFlagIsStrippedAndCompares() throws {
        let (a, b) = try strip(#"{"redacted":true,"results":[]}"# + "\n")
        XCTAssertEqual(a, b)
        let (c, d) = try strip(#"{"redacted":false,"results":[]}"# + "\n", ["--raw", "--json"])
        XCTAssertEqual(c, d)
    }

    func testAMissingFlagOnAReadEnvelopeFails() {
        XCTExpectFailure("CHE-879: results without redacted must fail", strict: true) {
            _ = try? strip(old)
        }
    }

    func testANumericFlagFails() {
        for value in ["1", "0", "1.0"] {
            XCTExpectFailure("CHE-879: redacted \(value) is not a Boolean", strict: true) {
                _ = try? strip(#"{"redacted":"# + value + #","results":[]}"# + "\n")
            }
        }
    }

    func testARedactCommandEnvelopeNeedsNoFlag() throws {
        let redact = #"{"command":"redact","results":[]}"# + "\n"
        let (a, b) = try strip(redact)
        XCTAssertEqual(b, redact)
        XCTAssertEqual(a, old)
    }

    func testAnEnvelopeWithoutResultsNeedsNoFlag() throws {
        let (a, b) = try strip(#"{"text":"hi"}"#)
        XCTAssertEqual(b, #"{"text":"hi"}"#)
        XCTAssertEqual(a, old)
    }
}
