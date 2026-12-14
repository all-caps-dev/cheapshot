// Swift. Two quiet failure paths in the allow writer and the stale sweeper (CHE-772), the gaps
// docs/analysis/test-gaps-cli-runner.md rows 36 and 38 and test-gaps-cli-options.md item 14 list as
// uncovered: `writeAllowEntry` when the cheapshot home is named by a regular file (the allow file was
// under $TMPDIR until CHE-798), and `sweepStale` when its
// folder is missing or is itself a file. Every path is synthetic, under one scratch folder; the real
// $TMPDIR files are never read. No source seam is needed: both functions are called directly.
import Foundation
import XCTest
@testable import CheapshotCLI

final class AllowEntryOpenFailureTests: XCTestCase {
    var tmp: URL!
    /// stdout and stderr writes from the `CLIIO` each test builds, in order, so a call that must
    /// print nothing can be told from one that prints a line.
    private var outs: [String] = []
    private var errs: [String] = []

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cheapshot-allow-open-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        outs = []
        errs = []
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    /// A recording io whose cheapshot home ($CHEAPSHOT_HOME, where the grants folder lives since
    /// CHE-798) is `home`, the shape `MaskTests` uses for direct calls.
    private func recordingIO(home: String) -> CLIIO {
        CLIIO(out: { self.outs.append($0) }, err: { self.errs.append($0) }, readStdin: { "" },
              environment: ["TMPDIR": tmp.path, "CHEAPSHOT_HOME": home], home: tmp.path)
    }

    /// Row 38: a cheapshot home named by a regular file gives the grants folder a non-directory
    /// parent. Since CHE-798 the writer checks that folder first, so its lstat is what fails: the
    /// writer returns nil and prints exactly one line that names the folder it could not check.
    /// Nothing is half-written for a later caller to use. The open failure itself is pinned below.
    func testWriteAllowEntryWithHomeNamedByARegularFileReturnsNilAndPrintsOneLine() throws {
        let holder = tmp.appendingPathComponent("home-is-this-file")
        try Data("H".utf8).write(to: holder)
        let io = recordingIO(home: holder.path)
        let allowPath = CLI.allowFile(io).path
        XCTAssertTrue(allowPath.hasSuffix("home-is-this-file/grants/allow"), allowPath)

        XCTAssertNil(CLI.writeAllowEntry("/a/shot.png", io))

        XCTAssertEqual(outs, [], "a failed open prints nothing on stdout: \(outs.joined())")
        XCTAssertEqual(errs.count, 1, errs.joined())
        let line = try XCTUnwrap(errs.first)
        XCTAssertTrue(line.hasPrefix("cheapshot: the grants folder "), line)
        // The whole line, with the same strerror the runner prints: the parent is a file, so ENOTDIR.
        let folder = CLI.grantsFolder(io).path
        XCTAssertEqual(line, "cheapshot: the grants folder \(folder) cannot be checked: \(String(cString: strerror(ENOTDIR))); nothing was allowed\n")
        // One write, and that write is one line.
        XCTAssertEqual(line.split(separator: "\n").count, 1, line.debugDescription)
        // The holder keeps its bytes, so the failed open wrote through neither it nor a new file.
        XCTAssertEqual(try Data(contentsOf: holder), Data("H".utf8))
    }

    /// The open failure under the lock (CHE-799): the allow path is a directory, so the lock is
    /// taken, `open` fails with EISDIR, the writer returns nil with one "cannot open" line, and the
    /// lock is released on the way out so the next writer is not kept waiting.
    func testWriteAllowEntryWhenTheAllowPathIsADirectoryPrintsCannotOpenAndReleasesTheLock() throws {
        let io = recordingIO(home: tmp.path)
        let allowPath = CLI.allowFile(io).path
        try FileManager.default.createDirectory(atPath: allowPath, withIntermediateDirectories: true)
        chmod(CLI.grantsFolder(io).path, 0o700)

        XCTAssertNil(CLI.writeAllowEntry("/a/shot.png", io))

        XCTAssertEqual(outs, [])
        XCTAssertEqual(errs, ["cheapshot: cannot open \(allowPath): \(String(cString: strerror(EISDIR)))\n"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: CLI.allowLockPath(io)), "the lock must be released")
    }

    /// Row 36, missing folder: the listing fails, so `sweepStale` returns with no throw, creates
    /// nothing at the path, and takes nothing next to it. `old.png` sits in the missing folder's
    /// parent and is old enough to go, so a sweep that fell back to the parent would take it.
    /// `sweepStale` takes no io, so the capture checks below only show this test printed nothing.
    func testSweepStaleOnAMissingFolderReturnsAndDeletesNothing() throws {
        let stale = tmp.appendingPathComponent("old.png")
        try Data("o".utf8).write(to: stale)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-7200)],
                                              ofItemAtPath: stale.path)
        let missing = tmp.appendingPathComponent("no-such-folder")

        CLI.sweepStale(in: missing, olderThan: 3600)

        XCTAssertFalse(FileManager.default.fileExists(atPath: missing.path), "the sweep made the missing folder")
        XCTAssertTrue(FileManager.default.fileExists(atPath: stale.path),
                      "a sweep on a missing folder deleted a stale file in its parent")
        XCTAssertEqual(try Data(contentsOf: stale), Data("o".utf8))
        XCTAssertEqual(outs, [], "nothing printed on stdout")
        XCTAssertEqual(errs, [], "nothing printed on stderr")
    }

    /// Row 36, a regular file as the folder: the listing fails the same way, so the call returns and
    /// leaves that file in place with its bytes. The control at the end shows the age would have taken a
    /// file that really was listed.
    func testSweepStaleOnARegularFileReturnsAndLeavesThatFileInPlace() throws {
        let holder = tmp.appendingPathComponent("folder-is-a-file")
        try Data("H".utf8).write(to: holder)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-7200)],
                                              ofItemAtPath: holder.path)

        CLI.sweepStale(in: holder, olderThan: 3600)

        XCTAssertTrue(FileManager.default.fileExists(atPath: holder.path), "the file passed as the folder stays")
        XCTAssertEqual(try Data(contentsOf: holder), Data("H".utf8), "its bytes are untouched")
        XCTAssertEqual(outs, [], "sweepStale prints nothing on stdout")
        XCTAssertEqual(errs, [], "sweepStale prints nothing on stderr")

        // The same age in a folder that can be listed does go, so the survival above is the refusal.
        let dir = tmp.appendingPathComponent("listed")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stale = dir.appendingPathComponent("old.png")
        try Data("o".utf8).write(to: stale)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-7200)],
                                              ofItemAtPath: stale.path)
        CLI.sweepStale(in: dir, olderThan: 3600)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stale.path),
                       "control: a stale file in a listable folder is taken")
    }
}
