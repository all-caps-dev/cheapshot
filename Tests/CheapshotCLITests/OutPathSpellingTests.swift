// Swift. Focused tests for the three path helpers `cheapshot redact` relies on when it decides
// which copies go where (CHE-689; gaps 5 and 6 in docs/analysis/cli-test-map.md):
//
//   - `CLI.stableSpelling`: one spelling per path, so every row of one run agrees after Foundation
//     drops "/private" from a path that exists;
//   - `CLI.resolvedPath`: realpath(3) when the file exists, else the path as given;
//   - `CLI.missingFolders`: the folders a copy would have to create, outermost first.
//
// Cases run in a fresh temporary directory (under /var on macOS, a symlink into /private), which
// is what makes the collapse reachable. No source file changes here.
import Foundation
import XCTest
@testable import CheapshotCLI

final class OutPathSpellingTests: XCTestCase {
    var tmp: URL!
    let fm = FileManager.default

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("cheapshot-outpath-\(UUID().uuidString)")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws { try? fm.removeItem(at: tmp) }

    // MARK: - stableSpelling

    /// /private/var and /private/tmp are the spellings Foundation hands back once a folder exists,
    /// and /var and /tmp are the short ones a person typed or that a row recorded before the mkdir.
    /// The collapse makes both runs print one spelling. /etc is included: macOS symlinks it into
    /// /private too, so the helper covers every such top folder, not only the temp ones.
    func testPrivatePrefixCollapsesForTopFoldersThatSymlinkIntoPrivate() {
        // Literal paths, so the case does not depend on where TMPDIR points on this runner.
        XCTAssertEqual(CLI.stableSpelling("/private/var/folders/cheapshot-test/out"), "/var/folders/cheapshot-test/out")
        XCTAssertEqual(CLI.stableSpelling("/private/tmp/x.png"), "/tmp/x.png")
        XCTAssertEqual(CLI.stableSpelling("/private/etc/hosts"), "/etc/hosts")
    }

    /// A path with no "/private/" prefix is returned untouched: the helper only ever folds the
    /// long spelling, never invents one. "/private" alone and "/private/" alone have no top folder
    /// to resolve, so they stay as given. /private/Users is not reached through a symlink into
    /// /private (/Users is a real folder), so its long spelling is kept rather than guessed at.
    func testStableSpellingLeavesOtherPathsAlone() {
        XCTAssertEqual(CLI.stableSpelling("/tmp/x.png"), "/tmp/x.png")
        XCTAssertEqual(CLI.stableSpelling("/Users/someone/shot.png"), "/Users/someone/shot.png")
        XCTAssertEqual(CLI.stableSpelling("relative/path.png"), "relative/path.png")
        XCTAssertEqual(CLI.stableSpelling("/private"), "/private")
        XCTAssertEqual(CLI.stableSpelling("/private/"), "/private/")
        XCTAssertEqual(CLI.stableSpelling("/private/Users/someone/shot.png"), "/private/Users/someone/shot.png")
    }

    /// A folder that exists under the short spelling keeps that spelling, whether the caller wrote
    /// the long or the short form. This is the row-level agreement `testOutDirSpellingIsTheSameForEveryRow`
    /// checks end to end; here it is pinned without the engine.
    func testStableSpellingIsTheSameForTheShortAndLongSpellingOfOneFolder() throws {
        // Under /tmp, not NSTemporaryDirectory(): TMPDIR may point outside the folders that
        // symlink into /private (a CI runner temp under /Users), and the short spelling is the point.
        let root = URL(fileURLWithPath: "/tmp").appendingPathComponent("cheapshot-outpath-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let out = root.appendingPathComponent("out")
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        let long = "/private" + out.path
        XCTAssertEqual(CLI.stableSpelling(long), out.path)
        XCTAssertEqual(CLI.stableSpelling(out.path), out.path)
        XCTAssertEqual(CLI.stableSpelling(long), CLI.stableSpelling(out.path))
    }

    // MARK: - resolvedPath

    /// A symlink to an existing file resolves to the target's canonical path, and a chain of two
    /// symlinks resolves all the way to the file, not to the middle link. The expected value comes
    /// from realpath(3) directly, so the test does not grade the helper against itself.
    func testResolvedPathFollowsSymlinksToTheTarget() throws {
        let target = tmp.appendingPathComponent("target.png")
        XCTAssertTrue(fm.createFile(atPath: target.path, contents: Data([1, 2, 3])))
        let link = tmp.appendingPathComponent("link.png")
        try fm.createSymbolicLink(at: link, withDestinationURL: target)
        let chain = tmp.appendingPathComponent("chain.png")
        try fm.createSymbolicLink(at: chain, withDestinationURL: link)

        let expectedPointer = try XCTUnwrap(realpath(target.path, nil))
        defer { free(expectedPointer) }
        let expected = String(cString: expectedPointer)
        XCTAssertEqual(CLI.resolvedPath(link.path), expected)
        XCTAssertEqual(CLI.resolvedPath(chain.path), expected)
        XCTAssertEqual(CLI.resolvedPath(target.path), expected)
    }

    /// A symlink to a folder resolves to the folder it points at, which is how a symlinked output
    /// folder is compared as one place rather than two.
    func testResolvedPathFollowsASymlinkToAFolder() throws {
        let folder = tmp.appendingPathComponent("real-folder")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        let link = tmp.appendingPathComponent("folder-link")
        try fm.createSymbolicLink(at: link, withDestinationURL: folder)

        let expectedPointer = try XCTUnwrap(realpath(folder.path, nil))
        defer { free(expectedPointer) }
        XCTAssertEqual(CLI.resolvedPath(link.path), String(cString: expectedPointer))
    }

    /// A path that does not exist has nothing to resolve, so it comes back exactly as given. The
    /// same is true of a dangling symlink: realpath(3) fails on it, and the caller reports the
    /// spelling it was handed (the file writes nothing either way).
    func testResolvedPathReturnsTheGivenPathWhenNothingExists() throws {
        let missing = tmp.appendingPathComponent("no-such.png").path
        XCTAssertEqual(CLI.resolvedPath(missing), missing)

        let dangling = tmp.appendingPathComponent("dangling.png")
        try fm.createSymbolicLink(at: dangling, withDestinationURL: tmp.appendingPathComponent("gone.png"))
        XCTAssertEqual(CLI.resolvedPath(dangling.path), dangling.path)
    }

    // MARK: - missingFolders

    /// Only the folders that do not exist are listed, outermost first, so a caller can create them
    /// in order. The existing parent is never included, and the given folder is always last.
    func testMissingFoldersListsOnlyWhatDoesNotExistOutermostFirst() throws {
        let existing = tmp.appendingPathComponent("a")
        try fm.createDirectory(at: existing, withIntermediateDirectories: false)
        let wanted = existing.appendingPathComponent("b").appendingPathComponent("c")
        // Compare paths: deletingLastPathComponent gives a directory-style URL with a trailing
        // slash, so URL equality would fail on spelling alone rather than on the folder reported.
        XCTAssertEqual(CLI.missingFolders(wanted).map(\.path),
                       [existing.appendingPathComponent("b").path, wanted.path])
    }

    /// A folder that already exists needs nothing made, and neither does a folder whose whole path
    /// is there. The helper makes nothing itself: it only reports.
    func testMissingFoldersIsEmptyForAnExistingFolder() throws {
        XCTAssertEqual(CLI.missingFolders(tmp), [])
        let nested = tmp.appendingPathComponent("x").appendingPathComponent("y")
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        XCTAssertEqual(CLI.missingFolders(nested), [])
        XCTAssertTrue(fm.fileExists(atPath: nested.path))
    }

    /// A long missing run from the temp folder is listed in order and stops at the first folder
    /// that exists. Every listed folder is absent when the call returns, so the report is accurate
    /// before anything is created.
    func testMissingFoldersListsADeepRunInOrderAndCreatesNothing() {
        let deep = tmp.appendingPathComponent("one/two/three/four")
        let missing = CLI.missingFolders(deep)
        XCTAssertEqual(missing.map(\.lastPathComponent), ["one", "two", "three", "four"])
        XCTAssertEqual(missing.first?.deletingLastPathComponent().path, tmp.path)
        for url in missing {
            XCTAssertFalse(fm.fileExists(atPath: url.path), url.path)
        }
        XCTAssertFalse(fm.fileExists(atPath: deep.path))
    }

    /// A run that is missing all the way up stops at the root, which exists: "/" is never listed
    /// as a missing folder. Only existence is checked, so nothing is made at the top level.
    func testMissingFoldersStopsAtTheRootAndNeverListsIt() {
        let top = URL(fileURLWithPath: "/cheapshot-missing-\(UUID().uuidString)")
        let wanted = top.appendingPathComponent("inner")
        XCTAssertEqual(CLI.missingFolders(wanted).map(\.path), [top.path, wanted.path])
        XCTAssertFalse(fm.fileExists(atPath: top.path))
    }
}
