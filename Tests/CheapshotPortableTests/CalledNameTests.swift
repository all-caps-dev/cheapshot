import XCTest
@testable import CheapshotPortable

/// What the binary prints when it is started as `cheapshot`, the name installed hooks call.
final class CalledNameTests: XCTestCase {
    func testOnlyTheOldNameCounts() {
        XCTAssertTrue(CalledName.isOld("cheapshot"))
        XCTAssertTrue(CalledName.isOld("/opt/homebrew/bin/cheapshot"))
        for path in ["cheapturn", "/opt/homebrew/bin/cheapturn", "/tmp/cheapshot/cheapturn", "", nil] {
            XCTAssertFalse(CalledName.isOld(path))
        }
    }

    /// The exact line installed MCP servers and hooks compare to know an older binary.
    func testUnknownOptionLine() {
        XCTAssertEqual(CalledName.message("cheapturn: unknown option --all-rules\ntry: cheapturn --help\n"),
                       "cheapshot: unknown option --all-rules\ntry: cheapshot --help\n")
    }

    func testOnlyTheStartOfAMessageLineChanges() {
        let text = "see cheapturn: this\n  cheapturn: indented"
        XCTAssertEqual(CalledName.message(text), text)
    }

    /// Installed warm-up hooks look for `cheapshot prompt-pixels ` in the help.
    func testHelpNamesTheOldCommand() {
        let help = "cheapturn 1.2.3 - on-device OCR\n\nUSAGE\n  cheapturn prompt-pixels [--cwd <dir>]\n"
        XCTAssertEqual(CalledName.output(help, version: "1.2.3"),
                       "cheapshot 1.2.3 - on-device OCR\n\nUSAGE\n  cheapshot prompt-pixels [--cwd <dir>]\n")
    }

    /// Text read from an image goes through stdout too, and must come out as it was read.
    func testReadTextIsNotTouched() {
        for text in ["cheapturn: saved\n", "{\"text\":\"cheapturn\"}", "cheapturn 9.9.9 - from an image"] {
            XCTAssertEqual(CalledName.output(text, version: "1.2.3"), text)
        }
    }
}
