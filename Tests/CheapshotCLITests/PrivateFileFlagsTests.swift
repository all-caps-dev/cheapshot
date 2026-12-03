// Swift. Tells O_NOFOLLOW apart from O_EXCL in `CLI.writePrivateFile`. Through the function
// itself the two cannot be told apart: O_CREAT|O_EXCL already refuses a symlink at the path
// (POSIX: EEXIST, the link is not followed), so dropping O_NOFOLLOW changes no result. These
// tests check the flag set the function opens with, and show each guard does its own job.
import XCTest
import Foundation
@testable import CheapshotCLI

final class PrivateFileFlagsTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cheapshot-flags-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: false)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    func testFlagSetCarriesEveryGuard() {
        let f = CLI.privateFileFlags
        XCTAssertEqual(f & O_ACCMODE, O_WRONLY)
        XCTAssertEqual(f & O_CREAT, O_CREAT)
        XCTAssertEqual(f & O_EXCL, O_EXCL)
        XCTAssertEqual(f & O_NOFOLLOW, O_NOFOLLOW)
    }

    /// With O_CREAT|O_EXCL taken out, the remaining flags must still refuse a symlink to an
    /// existing file (ELOOP) and leave the target alone. Without O_NOFOLLOW the same open would
    /// follow the link, which the control open shows. Removing O_NOFOLLOW fails this test.
    func testNoFollowRefusesASymlinkOnItsOwn() throws {
        let target = tmp.appendingPathComponent("target.bin")
        let link = tmp.appendingPathComponent("link.bin")
        let bytes = Data([1, 2, 3])
        try bytes.write(to: target)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        // Control: a plain write-only open follows the link, so a refusal below is O_NOFOLLOW's.
        let follow = open(link.path, O_WRONLY)
        XCTAssertGreaterThanOrEqual(follow, 0, "control open should follow the symlink")
        if follow >= 0 { close(follow) }

        let fd = open(link.path, CLI.privateFileFlags & ~(O_CREAT | O_EXCL))
        let err = errno
        if fd >= 0 { close(fd) }
        XCTAssertEqual(fd, -1, "the flags without O_EXCL followed a symlink")
        XCTAssertEqual(err, ELOOP)
        XCTAssertEqual(try Data(contentsOf: target), bytes)
    }

    /// And O_EXCL does its own job: with O_NOFOLLOW taken out, an existing regular file is
    /// still refused (EEXIST) and keeps its bytes.
    func testExclRefusesAnExistingFileOnItsOwn() throws {
        let dest = tmp.appendingPathComponent("existing.bin")
        let bytes = Data([7, 8, 9])
        try bytes.write(to: dest)
        let fd = open(dest.path, CLI.privateFileFlags & ~O_NOFOLLOW, 0o600)
        let err = errno
        if fd >= 0 { close(fd) }
        XCTAssertEqual(fd, -1)
        XCTAssertEqual(err, EEXIST)
        XCTAssertEqual(try Data(contentsOf: dest), bytes)
    }
}
