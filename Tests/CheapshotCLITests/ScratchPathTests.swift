import Foundation
import XCTest
@testable import CheapshotCLI

/// Pins the paths `allow` and `mask` build: the allow file, the scratch copy under $TMPDIR, the
/// default mask folder, and the standardised absolute path the hook compares against. A change to
/// any of them moves a file on someone's machine, so each is asserted here (CHE-165).
final class ScratchPathTests: XCTestCase {
    /// The CLI's IO with no terminal and the given $TMPDIR. `nil` leaves TMPDIR unset, the same
    /// as an environment that never set it; nothing here touches the real home or ledger.
    private func io(tmpdir: String?) -> CLIIO {
        var environment: [String: String] = [:]
        if let tmpdir { environment["TMPDIR"] = tmpdir }
        return CLIIO(out: { _ in }, err: { _ in }, readStdin: { "" },
                     environment: environment, home: "/nonexistent-cheapshot-home", isInteractive: false)
    }

    /// The hook resolves ${TMPDIR:-/tmp}, so an unset or empty TMPDIR must land on /tmp. A set one
    /// is used as the base; a trailing slash collapses, which names the same file as the hook's "$tmp/".
    func testAllowFileFallsBackToTmpWhenTMPDIRIsUnsetOrEmpty() {
        XCTAssertEqual(CLI.allowFile(io(tmpdir: nil)).path, "/tmp/cheapshot-allow")
        XCTAssertEqual(CLI.allowFile(io(tmpdir: "")).path, "/tmp/cheapshot-allow")
        XCTAssertEqual(CLI.allowFile(io(tmpdir: "/x/y/")).path, "/x/y/cheapshot-allow")
    }

    /// A macOS screenshot name carries spaces and U+202F, neither of which may reach a shell as
    /// part of the copy's name; the copy lands in $TMPDIR/<folder> with the sanitised stem.
    func testScratchURLSitsUnderTMPDIRAndSanitisesTheStem() {
        let url = CLI.scratchURL(for: "/a/b/Screen Shot 2026\u{202F}at 9.png",
                                 folder: "f", tag: "masked", io(tmpdir: "/x"))
        XCTAssertEqual(url.deletingLastPathComponent().path, "/x/f")
        let name = url.lastPathComponent
        let pattern = #"^Screen_Shot_2026_at_9-masked-\d{8}T\d{6}Z-[0-9a-f]+\.png$"#
        XCTAssertNotNil(name.range(of: pattern, options: .regularExpression), name)
    }

    /// The stem is cut at 60 characters, and only the last extension is dropped, so a name like
    /// my.file-name_v2.tar.gz keeps "my.file-name_v2.tar". The default mask folder is a private
    /// copy under $TMPDIR, never next to the source.
    func testScratchURLCutsALongStemAndKeepsADottedStem() {
        let longStem = String(repeating: "a", count: 100)
        let long = CLI.scratchURL(for: "/a/" + longStem + ".png", folder: "f", tag: "t", io(tmpdir: "/x"))
        XCTAssertTrue(long.lastPathComponent.hasPrefix(String(repeating: "a", count: 60) + "-t-"),
                      long.lastPathComponent)
        XCTAssertFalse(long.lastPathComponent.hasPrefix(String(repeating: "a", count: 61)),
                       long.lastPathComponent)

        let dotted = CLI.scratchURL(for: "/a/my.file-name_v2.tar.gz", folder: "f", tag: "t", io(tmpdir: "/x"))
        XCTAssertTrue(dotted.lastPathComponent.hasPrefix("my.file-name_v2.tar-t-"), dotted.lastPathComponent)

        let masked = CLI.defaultMaskURL(for: "shot.png", io(tmpdir: "/x"))
        XCTAssertEqual(masked.deletingLastPathComponent().path, "/x/cheapshot-masked")
        XCTAssertTrue(masked.lastPathComponent.hasPrefix("shot-masked-"), masked.lastPathComponent)
    }

    /// The five-minute allow window, the one-hour mask sweep, and the standardised absolute path
    /// the hook matches on. `..` and `.` are resolved, never left for the hook to compare.
    func testConstantsAndAbsolutePath() {
        XCTAssertEqual(CLI.allowSeconds, 300)
        XCTAssertEqual(CLI.maskSweepAge, 3600)
        XCTAssertEqual(CLI.absolutePath("/a/./b/../c.png"), "/a/c.png")
    }
}
