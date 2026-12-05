// macOS only, like FFmpegFrameSource itself (it starts a child process).
#if os(macOS)
import XCTest
import Foundation
@testable import CheapshotCore

/// CHE-232: the frame folder goes under $TMPDIR when it is set. The MCP server gives each run its
/// own TMPDIR and removes it after the run, so a run stopped by SIGKILL leaves no frames behind.
/// NSTemporaryDirectory() alone ignores TMPDIR on macOS, so the binary has to read it itself, the
/// same way it already does for masked copies and the allow file.
final class FFmpegTempBaseTests: XCTestCase {
    func testTMPDIRWins() {
        XCTAssertEqual(FFmpegFrameSource.defaultTempBase(environment: ["TMPDIR": "/tmp/run-x"]).path, "/tmp/run-x")
    }

    func testUnsetOrEmptyTMPDIRFallsBackToTheUserTempFolder() {
        let user = URL(fileURLWithPath: NSTemporaryDirectory()).path
        XCTAssertEqual(FFmpegFrameSource.defaultTempBase(environment: [:]).path, user)
        XCTAssertEqual(FFmpegFrameSource.defaultTempBase(environment: ["TMPDIR": ""]).path, user)
    }

    func testTheDefaultSourceUsesIt() {
        // The CLI builds its source with no tempBase (Runner.swift), so the default is what a run
        // gets. A TMPDIR unlike the user temp folder proves the default reads it, since on macOS the
        // two are normally the same path.
        let saved = getenv("TMPDIR").map { String(cString: $0) }
        defer { if let saved { setenv("TMPDIR", saved, 1) } else { unsetenv("TMPDIR") } }
        setenv("TMPDIR", "/tmp/cheapshot-mcp-test-run", 1)
        XCTAssertEqual(FFmpegFrameSource().tempBase.path, "/tmp/cheapshot-mcp-test-run")
    }
}
#endif
