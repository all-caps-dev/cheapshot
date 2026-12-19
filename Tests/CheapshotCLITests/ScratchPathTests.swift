import Foundation
import XCTest
@testable import CheapshotCLI

/// Pins the paths `allow` and `mask` build: the allow file (in the cheapshot home's grants folder
/// since CHE-798), the scratch copy under $TMPDIR, the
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

    /// CHE-798: the allow file is <home>/grants/allow, home resolved as the ledger's (and as the
    /// Read hook resolves it): $CHEAPSHOT_HOME when set and not empty, else
    /// <user home>/Library/Application Support/cheapshot. $TMPDIR, set or not, never moves it.
    func testAllowFileIsInTheGrantsFolderOfTheCheapshotHomeNeverTMPDIR() {
        let mac = "/nonexistent-cheapshot-home/Library/Application Support/cheapshot/grants/allow"
        XCTAssertEqual(CLI.allowFile(io(tmpdir: nil)).path, mac)
        XCTAssertEqual(CLI.allowFile(io(tmpdir: "")).path, mac)
        XCTAssertEqual(CLI.allowFile(io(tmpdir: "/x/y/")).path, mac)
        var empty = io(tmpdir: "/x"); empty.environment["CHEAPSHOT_HOME"] = ""
        XCTAssertEqual(CLI.allowFile(empty).path, mac, "an empty CHEAPSHOT_HOME counts as unset")
        var set = io(tmpdir: "/x"); set.environment["CHEAPSHOT_HOME"] = "/h/cs/"
        XCTAssertEqual(CLI.allowFile(set).path, "/h/cs/grants/allow")
        XCTAssertEqual(CLI.allowLockPath(set), "/h/cs/grants/allow.lock")
        XCTAssertEqual(CLI.grantsFolder(set).path, "/h/cs/grants")
        // PR #327 Astra review: allow's stripped copies sit beside the allow file, not under $TMPDIR.
        XCTAssertEqual(CLI.allowedCopyFolder(in: CLI.grantsFolder(set)).path, "/h/cs/grants/allowed")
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
    /// folder in the cheapshot home (CHE-916), never next to the source.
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
        // CHE-916: the masked copy goes in the cheapshot home, not $TMPDIR.
        XCTAssertEqual(masked.deletingLastPathComponent().path,
                       "/nonexistent-cheapshot-home/Library/Application Support/cheapshot/cheapshot-masked")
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
