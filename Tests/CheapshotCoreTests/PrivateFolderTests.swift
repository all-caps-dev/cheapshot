// Swift. Tests for PrivateFolder.ensure, the checks shared by the `#pixels` tickets folder and the
// raw-pixel grants folder (CHE-798), and for AllowGrants.defaultFolder, which says where that
// grants folder is. Every test works in its own fresh temp folder and removes it in tearDown.
// No AppKit and no Process: these tests also run on the iOS Simulator (scripts/check-ios-core.sh).
import XCTest
@testable import CheapshotCore

final class PrivateFolderTests: XCTestCase {
    private var tmp: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("cheapshot-private-\(UUID().uuidString)")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws { try? fm.removeItem(at: tmp) }

    private func mode(_ url: URL) throws -> Int {
        let attrs = try fm.attributesOfItem(atPath: url.path)
        return try XCTUnwrap((attrs[.posixPermissions] as? NSNumber)?.intValue)
    }

    // MARK: ensure

    func testMissingFolderIsCreatedWithMode700AndItsParent() throws {
        let folder = tmp.appendingPathComponent("home/grants")
        XCTAssertNil(PrivateFolder.ensure(folder))
        XCTAssertEqual(try mode(folder), 0o700)
        // A second call on the ready folder passes too.
        XCTAssertNil(PrivateFolder.ensure(folder))
    }

    func testSymlinkToAPrivateFolderIsRefused() throws {
        let real = tmp.appendingPathComponent("real")
        try fm.createDirectory(at: real, withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
        let link = tmp.appendingPathComponent("grants")
        try fm.createSymbolicLink(at: link, withDestinationURL: real)
        XCTAssertEqual(PrivateFolder.ensure(link), .notADirectory)
    }

    func testPlainFileIsRefused() throws {
        let file = tmp.appendingPathComponent("grants")
        try Data("x".utf8).write(to: file)
        XCTAssertEqual(PrivateFolder.ensure(file), .notADirectory)
    }

    func testWrongModesAreRefusedAndNeverRepaired() throws {
        let folder = tmp.appendingPathComponent("grants")
        for m in [0o755, 0o750, 0o711, 0o500, 0o777] {
            try? fm.removeItem(at: folder)
            try fm.createDirectory(at: folder, withIntermediateDirectories: false,
                                   attributes: [.posixPermissions: m])
            XCTAssertEqual(PrivateFolder.ensure(folder), .wrongMode(m), "mode \(String(m, radix: 8))")
            XCTAssertEqual(try mode(folder), m, "mode \(String(m, radix: 8)) was changed")
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        }
    }

    /// Every permission bit counts, as the hooks' exact `find -perm 700` reads it: a 0700 folder
    /// with the sticky or setgid bit is refused (CHE-798 review), and left as it was.
    func testSpecialBitsOn700AreRefused() throws {
        let folder = tmp.appendingPathComponent("grants")
        for m in [0o1700, 0o2700] {
            try? fm.removeItem(at: folder)
            try fm.createDirectory(at: folder, withIntermediateDirectories: false,
                                   attributes: [.posixPermissions: 0o700])
            XCTAssertEqual(chmod(folder.path, mode_t(m)), 0, "chmod \(String(m, radix: 8))")
            XCTAssertEqual(try mode(folder), m, "this filesystem did not keep mode \(String(m, radix: 8))")
            XCTAssertEqual(PrivateFolder.ensure(folder), .wrongMode(m), "mode \(String(m, radix: 8))")
            XCTAssertEqual(try mode(folder), m, "mode \(String(m, radix: 8)) was changed")
        }
        XCTAssertEqual(PrivateFolderProblem.wrongMode(0o1700).message, "has mode 1700, not 700")
    }

    func testFolderOwnedByAnotherUserIsRefused() throws {
        let folder = tmp.appendingPathComponent("grants")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false,
                               attributes: [.posixPermissions: 0o700])
        XCTAssertEqual(PrivateFolder.ensure(folder, uid: getuid() &+ 1), .notOwned)
    }

    func testRacerThatCreatesTheFolderWithAWrongModeIsRefusedNotRepaired() throws {
        let folder = tmp.appendingPathComponent("grants")
        let problem = PrivateFolder.ensure(folder) {
            try? self.fm.createDirectory(at: folder, withIntermediateDirectories: false,
                                         attributes: [.posixPermissions: 0o755])
        }
        XCTAssertEqual(problem, .wrongMode(0o755))
        XCTAssertEqual(try mode(folder), 0o755)
    }

    func testMessagesNameTheProblem() {
        XCTAssertEqual(PrivateFolderProblem.wrongMode(0o755).message, "has mode 755, not 700")
        XCTAssertEqual(PrivateFolderProblem.notOwned.message, "belongs to another user")
        XCTAssertTrue(PrivateFolderProblem.notADirectory.message.contains("symlink"))
    }

    // MARK: AllowGrants.defaultFolder

    func testGrantsFolderIsUnderCheapshotHomeWhenSet() {
        let url = AllowGrants.defaultFolder(environment: ["CHEAPSHOT_HOME": "/h/cs", "TMPDIR": "/t"],
                                            home: "/Users/x")
        XCTAssertEqual(url.path, "/h/cs/grants")
    }

    func testGrantsFolderIsUnderApplicationSupportWhenCheapshotHomeIsUnsetOrEmpty() {
        for env in [["TMPDIR": "/t"], ["CHEAPSHOT_HOME": "", "TMPDIR": "/t"]] {
            let url = AllowGrants.defaultFolder(environment: env, home: "/Users/x")
            XCTAssertEqual(url.path, "/Users/x/Library/Application Support/cheapshot/grants")
            XCTAssertFalse(url.path.hasPrefix("/t"))
        }
    }
}
