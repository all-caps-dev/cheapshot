// Swift. Pins every refusal line `CLI.ensurePrivateDir` can give, plus its 0700 create path
// (docs/analysis/test-gaps-cli-runner rows 31 and 32). The function is called directly, so each
// message is tied to one state on disk, with no `allow` or `mask` run in between. Every case works
// in a fresh temporary folder that tearDown removes.
import XCTest
import Foundation
@testable import CheapshotCLI

final class PrivateDirCheckTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("cheapshot-pdir-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    private func mode(_ url: URL) throws -> Int {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        return try XCTUnwrap((attrs[.posixPermissions] as? NSNumber)?.intValue)
    }

    /// A folder that is not there yet is made with mode 0700 and the call returns nil. The mode is
    /// read back from disk, so a missing `chmod` after `mkdir` would show up here.
    func testMissingDirIsCreatedWithMode0700AndReturnsNil() throws {
        let dir = tmp.appendingPathComponent("private")
        XCTAssertNil(CLI.ensurePrivateDir(dir))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.path))
        XCTAssertEqual(try mode(dir), 0o700)
    }

    /// An existing folder that is already 0700 is accepted as is, with nothing rewritten.
    func testExistingDirAt0700ReturnsNil() throws {
        let dir = tmp.appendingPathComponent("ready")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        chmod(dir.path, 0o700)
        XCTAssertEqual(try mode(dir), 0o700)
        XCTAssertNil(CLI.ensurePrivateDir(dir))
        XCTAssertEqual(try mode(dir), 0o700)
    }

    /// A regular file at the path is refused with the "not a plain directory" line.
    func testRegularFileIsRefused() throws {
        let file = tmp.appendingPathComponent("plain.txt")
        try Data([0x61]).write(to: file)
        XCTAssertEqual(CLI.ensurePrivateDir(file),
                       "\(file.path) is not a plain directory (a symlink or a file)")
    }

    /// A symlink is refused with the same line, because the check is lstat: the target being a real
    /// 0700 directory does not make the link itself pass.
    func testSymlinkToADirIsRefusedWithTheSameLine() throws {
        let real = tmp.appendingPathComponent("real")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: false)
        chmod(real.path, 0o700)
        let link = tmp.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)

        XCTAssertEqual(CLI.ensurePrivateDir(link),
                       "\(link.path) is not a plain directory (a symlink or a file)")
        // The link was not followed or replaced: it is still a symlink, and the target is intact.
        XCTAssertTrue((try FileManager.default.attributesOfItem(atPath: link.path)[.type]
                            as? FileAttributeType) == .typeSymbolicLink)
        XCTAssertEqual(try mode(real), 0o700)
    }

    /// A looser folder this user owns is refused, not repaired, and the line carries the fix in a
    /// single-quoted form the shell can paste as one argument.
    func testDirAt0755IsRefusedWithTheChmodHint() throws {
        let dir = tmp.appendingPathComponent("loose")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        chmod(dir.path, 0o755)
        XCTAssertEqual(try mode(dir), 0o755)
        XCTAssertEqual(CLI.ensurePrivateDir(dir),
                       "\(dir.path) has mode 755, not 700; to fix it, run: chmod 700 '\(dir.path)'")
        // Refused means untouched: the mode on disk is still 755 after the call.
        XCTAssertEqual(try mode(dir), 0o755)
    }

    /// The quoting step turns each ' in the path into the '\'' splice, so a path holding a single
    /// quote still pastes as one argument.
    func testQuotedPathShowsApostropheSplice() throws {
        let dir = tmp.appendingPathComponent("d'ir")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        chmod(dir.path, 0o755)
        // `dir.path` ends in "d'ir", so the head is the same path without those four characters.
        let head = String(dir.path.dropLast(4))
        let expected = "\(dir.path) has mode 755, not 700; to fix it, run: chmod 700 "
            + "'\(head)d'\\''ir'"
        XCTAssertEqual(CLI.ensurePrivateDir(dir), expected)
    }

    /// A folder whose parent is missing cannot be made: the line starts "cannot create <path>: "
    /// and carries the strerror text, and nothing is left on disk (row 32).
    func testMissingParentGivesCannotCreateLine() throws {
        let dir = tmp.appendingPathComponent("no-such-dir").appendingPathComponent("private")
        let why = CLI.ensurePrivateDir(dir)
        XCTAssertNotNil(why)
        XCTAssertEqual(why, "cannot create \(dir.path): No such file or directory")
        XCTAssertTrue(why!.hasPrefix("cannot create \(dir.path): "))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("no-such-dir").path))
    }

    /// A path below a regular file fails the lstat itself with ENOTDIR, which is not ENOENT, so it
    /// is reported by the "cannot check" line rather than treated as a missing folder (row 31).
    func testPathUnderARegularFileGivesCannotCheckLine() throws {
        let file = tmp.appendingPathComponent("plain.txt")
        try Data([0x61]).write(to: file)
        let dir = file.appendingPathComponent("private")
        let why = CLI.ensurePrivateDir(dir)
        XCTAssertNotNil(why)
        XCTAssertEqual(why, "cannot check \(dir.path): Not a directory")
        XCTAssertTrue(why!.hasPrefix("cannot check \(dir.path): "))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
    }
}
