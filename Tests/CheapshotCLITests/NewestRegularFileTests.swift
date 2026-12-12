// Swift. CHE-813: Runner.newest only counts a regular file, or a symlink that points at one. A
// directory named exports.pdf/ or a dangling symlink named latest.png used to take a count slot
// by extension alone, and the read that followed failed. The MCP server's newestFiles skips the
// same entries, so the two picks stay matched.
import XCTest
import Foundation
@testable import CheapshotCLI

final class NewestRegularFileTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("cheapshot-newest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    /// A regular file with a fixed modification time, so ordering is the test's own.
    func makeFile(_ name: String, at seconds: TimeInterval) throws -> String {
        let path = tmp.appendingPathComponent(name).path
        try "x".write(toFile: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: seconds)], ofItemAtPath: path)
        return path
    }

    /// A directory named like an image or PDF, newer than every real file.
    func makeDir(_ name: String, at seconds: TimeInterval) throws -> String {
        let path = tmp.appendingPathComponent(name).path
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: seconds)], ofItemAtPath: path)
        return path
    }

    func testSkipsDirectoryNamedPDF() throws {
        let pdf = try makeFile("real.pdf", at: 1_700_000_001)
        _ = try makeDir("exports.pdf", at: 1_700_000_009)
        XCTAssertEqual(try CLI.newest(in: tmp.path, count: 5), [pdf])
    }

    func testSkipsDirectoryNamedPNG() throws {
        let png = try makeFile("real.png", at: 1_700_000_001)
        _ = try makeDir("screenshots.png", at: 1_700_000_009)
        XCTAssertEqual(try CLI.newest(in: tmp.path, count: 5), [png])
    }

    func testSkipsDanglingSymlinkNamedPNG() throws {
        let png = try makeFile("real.png", at: 1_700_000_001)
        try FileManager.default.createSymbolicLink(
            atPath: tmp.appendingPathComponent("latest.png").path,
            withDestinationPath: tmp.appendingPathComponent("missing.png").path)
        XCTAssertEqual(try CLI.newest(in: tmp.path, count: 5), [png])
    }

    // Review fix (Claude): a FIFO named like an image is not a regular file, so it takes no slot,
    // matching the server's isFile(). Reading one would block.
    func testSkipsFIFONamedPNG() throws {
        let png = try makeFile("real.png", at: 1_700_000_001)
        XCTAssertEqual(mkfifo(tmp.appendingPathComponent("pipe.png").path, 0o600), 0)
        XCTAssertEqual(try CLI.newest(in: tmp.path, count: 5), [png])
    }

    // Opus review fix: the same cases the server's newestFiles test pins, so the picks stay matched.
    func testSkipsSymlinkToDirectoryAndLoop() throws {
        let png = try makeFile("real.png", at: 1_700_000_001)
        let dir = try makeDir("exports.pdf", at: 1_700_000_009)
        try FileManager.default.createSymbolicLink(
            atPath: tmp.appendingPathComponent("dirlink.pdf").path, withDestinationPath: dir)
        try FileManager.default.createSymbolicLink(
            atPath: tmp.appendingPathComponent("loop-a.png").path,
            withDestinationPath: tmp.appendingPathComponent("loop-b.png").path)
        try FileManager.default.createSymbolicLink(
            atPath: tmp.appendingPathComponent("loop-b.png").path,
            withDestinationPath: tmp.appendingPathComponent("loop-a.png").path)
        XCTAssertEqual(try CLI.newest(in: tmp.path, count: 5), [png])
    }

    func testKeepsSymlinkToRegularFile() throws {
        let png = try makeFile("real.png", at: 1_700_000_001)
        let link = tmp.appendingPathComponent("link.png").path
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: png)
        let picked = try CLI.newest(in: tmp.path, count: 5)
        XCTAssertEqual(Set(picked), Set([png, link]))
    }
}
