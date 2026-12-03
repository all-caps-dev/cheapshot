import XCTest
@testable import CheapshotCLI

/// Pins `CLI.writePrivateFile` as it behaves today: a new file only, mode 0600, O_EXCL so an
/// existing path is refused rather than overwritten, and a final-path symlink refused rather than
/// followed. That refusal is what O_CREAT|O_EXCL already guarantees (POSIX), so these tests do not
/// tell O_NOFOLLOW apart from O_EXCL alone. Every case runs in a fresh temporary directory.
final class PrivateFileWriteTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("cheapshot-private-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    private func mode(_ url: URL) throws -> Int {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        return try XCTUnwrap((attrs[.posixPermissions] as? NSNumber)?.intValue)
    }

    /// A new path is written with mode 0600 and the exact bytes given. Empty data counts as a
    /// write too: it creates the file and still returns nil.
    func testNewPathIsWrittenWithMode0600() throws {
        let dest = tmp.appendingPathComponent("copy.png")
        let bytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        XCTAssertNil(CLI.writePrivateFile(bytes, to: dest))
        XCTAssertEqual(try Data(contentsOf: dest), bytes)
        XCTAssertEqual(try mode(dest), 0o600)

        let empty = tmp.appendingPathComponent("empty.bin")
        XCTAssertNil(CLI.writePrivateFile(Data(), to: empty))
        XCTAssertEqual(try Data(contentsOf: empty), Data())
        XCTAssertEqual(try mode(empty), 0o600)
    }

    /// O_EXCL refuses a path that already exists, and the file already there keeps its bytes.
    func testExistingPathIsRefusedAndLeftUnchanged() throws {
        let dest = tmp.appendingPathComponent("copy.png")
        let first = Data([1, 2, 3])
        XCTAssertNil(CLI.writePrivateFile(first, to: dest))
        let second = Data([9, 9, 9, 9, 9])
        XCTAssertEqual(CLI.writePrivateFile(second, to: dest), "File exists")
        XCTAssertEqual(try Data(contentsOf: dest), first)
        XCTAssertEqual(try mode(dest), 0o600)
    }

    /// A symlink at the destination is refused even when its target does not exist yet, so the
    /// write never creates the target through the link. O_CREAT|O_EXCL alone gives this, so the
    /// test pins the refusal, not the O_NOFOLLOW flag specifically.
    func testSymlinkToMissingTargetIsRefusedAndTargetIsNotCreated() throws {
        let target = tmp.appendingPathComponent("missing-target.png")
        let dest = tmp.appendingPathComponent("copy.png")
        try FileManager.default.createSymbolicLink(at: dest, withDestinationURL: target)
        XCTAssertEqual(CLI.writePrivateFile(Data([4, 5, 6]), to: dest), "File exists")
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path),
                       "a write through the symlink would have created the target")
        XCTAssertTrue((try FileManager.default.attributesOfItem(atPath: dest.path)[.type] as? FileAttributeType) == .typeSymbolicLink)
    }

    /// A parent directory that does not exist is reported as such, and nothing is created.
    func testMissingParentDirectoryIsReported() throws {
        let dest = tmp.appendingPathComponent("no-such-dir").appendingPathComponent("copy.png")
        XCTAssertEqual(CLI.writePrivateFile(Data([7]), to: dest), "No such file or directory")
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.appendingPathComponent("no-such-dir").path))
    }
}
