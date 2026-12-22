// Swift. PR #319 Astra review: `writeAllowEntry` must never leave part of a record in
// the allow file (<home>/grants/allow since CHE-798). A write cut short just before its newline used to leave the record's
// prefix in the file after the CLI said it failed, and the Read hook honoured a last line with no
// newline, so a PDF grant the person was told had failed still let the PDF through. The writer now
// writes the whole new file to a temp file next to it and renames it over the old one only after
// every write succeeded. These inject the short write through the `writeBytes` seam and pin what the
// file looks like afterwards. Every path is under one scratch folder; the real $TMPDIR is untouched.
import Foundation
import XCTest
@testable import CheapshotCLI

final class AllowWriteFailureTests: XCTestCase {
    var tmp: URL!
    private var errs: [String] = []

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cheapshot-allow-write-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        // The grants folder as the writer makes it (CHE-798): a plain folder, mode 700.
        try FileManager.default.createDirectory(at: grants, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        errs = []
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    private func io() -> CLIIO {
        CLIIO(out: { _ in }, err: { self.errs.append($0) }, readStdin: { "" },
              environment: ["TMPDIR": tmp.path, "CHEAPSHOT_HOME": tmp.path], home: tmp.path)
    }

    private var grants: URL { tmp.appendingPathComponent("grants") }
    private var allowPath: String { grants.appendingPathComponent("allow").path }
    private var lockPath: String { allowPath + ".lock" }

    /// A write that stops one byte short: everything but the final newline lands, and the call
    /// reports the short count, as a full disk or a quota can.
    private let shortByOne: (Int32, UnsafeRawPointer?, Int) -> Int = { fd, buf, n in write(fd, buf, n - 1) }

    /// Names in the grants folder other than the allow file itself: a temp file left behind by a
    /// failed write would show up here.
    private func strayNames() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: grants.path).filter { $0 != "allow" }.sorted()
    }

    /// An existing allow file: a short write leaves it byte for byte as it was, the call returns nil
    /// with the "short write" line, no temp file is left, and the lock is released.
    func testAShortWriteLeavesAnExistingAllowFileUnchanged() throws {
        let before = Data("1\t/kept/one.pdf\n2\t/kept/two.pdf\n".utf8)
        try before.write(to: URL(fileURLWithPath: allowPath))

        XCTAssertNil(CLI.writeAllowEntry("/a/shot.pdf", io(), writeBytes: shortByOne))

        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: allowPath)), before,
                       "a failed write must leave no part of the new record in the allow file")
        XCTAssertEqual(errs, ["cheapshot: short write to \(allowPath)\n"])
        XCTAssertEqual(try strayNames(), [], "no temp file and no lock may be left behind")
        XCTAssertFalse(FileManager.default.fileExists(atPath: lockPath), "the lock must be released")
    }

    /// No allow file yet: a short write leaves none, or at most an empty one, never a partial record.
    func testAShortWriteWithNoAllowFileLeavesNoPartialRecord() throws {
        XCTAssertNil(CLI.writeAllowEntry("/a/shot.pdf", io(), writeBytes: shortByOne))

        let left = (try? Data(contentsOf: URL(fileURLWithPath: allowPath))) ?? Data()
        XCTAssertEqual(left, Data(), "a failed first write must not leave a partial record")
        XCTAssertEqual(errs, ["cheapshot: short write to \(allowPath)\n"])
        XCTAssertEqual(try strayNames(), [], "no temp file and no lock may be left behind")
    }

    /// A write that fails outright (-1, as on ENOSPC) is handled the same way.
    func testAFailedWriteLeavesTheAllowFileUnchanged() throws {
        let before = Data("1\t/kept/one.pdf\n".utf8)
        try before.write(to: URL(fileURLWithPath: allowPath))

        XCTAssertNil(CLI.writeAllowEntry("/a/shot.pdf", io(), writeBytes: { _, _, _ in errno = ENOSPC; return -1 }))

        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: allowPath)), before)
        XCTAssertEqual(try strayNames(), [])
    }

    /// A last line with no newline (a record an older writer cut short) is dropped, not finished
    /// and not glued to: the complete records stay and the new one follows them on its own line.
    func testAnUnterminatedLastRecordIsDroppedNotGluedTo() throws {
        try Data("1\t/kept/one.pdf\n99999999999\t/cut/sho".utf8).write(to: URL(fileURLWithPath: allowPath))
        try sealFixture(allowPath)

        XCTAssertEqual(CLI.writeAllowEntry("/a/shot.pdf", io()), "/a/shot.pdf")

        let lines = try String(contentsOfFile: allowPath, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false)
        XCTAssertEqual(lines.count, 3, "two records and the empty string after the last newline: \(lines)")
        XCTAssertEqual(lines[0], "1\t/kept/one.pdf")
        XCTAssertTrue(lines[1].hasSuffix("\t/a/shot.pdf"), String(lines[1]))
        XCTAssertFalse(lines[1].contains("/cut/"), "the new record must not be glued to the cut one")
        XCTAssertEqual(lines[2], "")
        XCTAssertEqual(errs, [])
    }

    /// The rewritten file keeps mode 0600 and a successful write leaves no temp file.
    func testARewriteKeepsModeSixHundredAndLeavesNoTempFile() throws {
        XCTAssertEqual(CLI.writeAllowEntry("/a/one.pdf", io()), "/a/one.pdf")
        XCTAssertEqual(CLI.writeAllowEntry("/a/two.pdf", io()), "/a/two.pdf")
        let attrs = try FileManager.default.attributesOfItem(atPath: allowPath)
        XCTAssertEqual((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        XCTAssertEqual(try String(contentsOfFile: allowPath, encoding: .utf8).split(separator: "\n").count, 2)
        XCTAssertEqual(try strayNames(), [])
    }

    /// A symlink at the allow path is refused, not followed: its target keeps its bytes, the link
    /// stays a link, and nothing is allowed.
    func testASymlinkAtTheAllowPathIsRefused() throws {
        let target = tmp.appendingPathComponent("elsewhere")
        let targetBytes = Data("1\t/kept/one.pdf\n".utf8)
        try targetBytes.write(to: target)
        try FileManager.default.createSymbolicLink(atPath: allowPath, withDestinationPath: target.path)

        XCTAssertNil(CLI.writeAllowEntry("/a/shot.pdf", io()))

        XCTAssertEqual(try Data(contentsOf: target), targetBytes, "the link's target must not be written")
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: allowPath), target.path,
                       "the link must not be replaced")
        XCTAssertEqual(errs, ["cheapshot: cannot open \(allowPath): \(String(cString: strerror(ELOOP)))\n"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: lockPath))
    }
}
