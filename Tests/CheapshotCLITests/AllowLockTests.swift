// Swift. CHE-799: `cheapshot allow` and `cheapshot mask` append to the allow file only while
// holding the lock the Claude Code Read hook and the Codex view_image hook take for their read and
// rewrite: the directory "<allow file>.lock". Since CHE-798 both sit in <home>/grants, not $TMPDIR. These pin the writer's side: it takes and
// releases the lock, waits for a holder, gives up on a busy lock without writing (fail closed),
// clears a stale one, and never removes a lock it did not take. The hook's side is in
// plugin/tests/test-hook.sh ("CHE-799"). Every path is under one scratch folder.
import Foundation
import XCTest
@testable import CheapshotCLI

final class AllowLockTests: XCTestCase {
    var tmp: URL!
    private var errs: [String] = []

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cheapshot-allow-lock-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        // The grants folder as the writer makes it (CHE-798), so a test can plant a lock in it first.
        try FileManager.default.createDirectory(at: tmp.appendingPathComponent("grants"), withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        errs = []
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: tmp) }

    private func io() -> CLIIO {
        CLIIO(out: { _ in }, err: { self.errs.append($0) }, readStdin: { "" },
              environment: ["TMPDIR": tmp.path, "CHEAPSHOT_HOME": tmp.path], home: tmp.path)
    }

    private var lockPath: String { tmp.appendingPathComponent("grants/allow.lock").path }
    private var allowPath: String { tmp.appendingPathComponent("grants/allow").path }
    private func allowText() -> String { (try? String(contentsOfFile: allowPath, encoding: .utf8)) ?? "" }

    /// The lock is the same path the hooks use: the allow file's own path plus ".lock".
    func testLockPathIsTheAllowFilePlusDotLock() {
        XCTAssertEqual(CLI.allowLockPath(io()), allowPath + ".lock")
    }

    /// A free lock: the line is written and the lock directory is gone afterwards.
    func testAFreeLockIsTakenAndReleased() {
        XCTAssertEqual(CLI.writeAllowEntry("/a/shot.pdf", io()), "/a/shot.pdf")
        XCTAssertTrue(allowText().hasSuffix("\t/a/shot.pdf\n"), allowText())
        XCTAssertFalse(FileManager.default.fileExists(atPath: lockPath), "the writer must release the lock")
        XCTAssertEqual(errs, [])
    }

    /// A held lock that is not released in time: nothing is written, one line says why, and the
    /// holder's lock is left in place (the writer never removes a lock it did not take).
    func testABusyLockWritesNothingAndKeepsTheHoldersLock() throws {
        try FileManager.default.createDirectory(atPath: lockPath, withIntermediateDirectories: false)
        let t0 = Date()
        XCTAssertNil(CLI.writeAllowEntry("/a/shot.pdf", io(), lockWait: 0.3))
        let waited = Date().timeIntervalSince(t0)
        XCTAssertGreaterThanOrEqual(waited, 0.3, "it waits for the holder first")
        XCTAssertLessThan(waited, 3, "and then gives up")
        XCTAssertFalse(FileManager.default.fileExists(atPath: allowPath), "busy must write nothing")
        XCTAssertEqual(errs.count, 1, errs.joined())
        XCTAssertEqual(errs.first, "cheapshot: the allow file \(allowPath) is busy (another cheapshot is reading it); nothing was allowed. Run the command again.\n")
        var isDir: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: lockPath, isDirectory: &isDir) && isDir.boolValue,
                      "the holder's lock must stay")
    }

    /// A holder that releases inside the wait: the writer takes the lock then and the line lands
    /// after the holder's rewrite, not lost under it.
    func testAWriterWaitsForAHolderThatReleases() throws {
        try FileManager.default.createDirectory(atPath: lockPath, withIntermediateDirectories: false)
        // The holder's rewrite, as a hook does it: replace the file while holding the lock.
        try "1\t/held/by/hook.pdf\n".write(toFile: allowPath, atomically: true, encoding: .utf8)
        try sealFixture(allowPath)
        let lock = lockPath
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { _ = rmdir(lock) }
        XCTAssertEqual(CLI.writeAllowEntry("/a/shot.pdf", io(), lockWait: 5), "/a/shot.pdf")
        let lines = allowText().split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, 2, allowText())
        XCTAssertEqual(lines.first, "1\t/held/by/hook.pdf")
        XCTAssertTrue(lines.last?.hasSuffix("\t/a/shot.pdf") ?? false, allowText())
        XCTAssertFalse(FileManager.default.fileExists(atPath: lockPath))
    }

    /// A lock older than three minutes was left by a holder that was killed: it is cleared and the
    /// write goes ahead, so one crash does not block every allow for good.
    func testAStaleLockIsCleared() throws {
        try FileManager.default.createDirectory(atPath: lockPath, withIntermediateDirectories: false)
        let old = Date().addingTimeInterval(-(CLI.allowLockStale + 60))
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: lockPath)
        XCTAssertEqual(CLI.writeAllowEntry("/a/shot.pdf", io(), lockWait: 0.3), "/a/shot.pdf")
        XCTAssertTrue(allowText().hasSuffix("\t/a/shot.pdf\n"), allowText())
        XCTAssertFalse(FileManager.default.fileExists(atPath: lockPath))
    }

    /// The CLI takes the lock the way the Read hook does: the directory plus an "owner" file made
    /// with O_EXCL. A directory whose owner file already exists is someone else's (a hook whose
    /// mkdir said yes to a directory another process made, PR #319), so it is busy and left alone.
    func testTheLockHoldsAnOwnerFileAndAClaimedOneIsBusy() throws {
        XCTAssertEqual(CLI.acquireAllowLock(lockPath, wait: 0.2), .acquired)
        XCTAssertTrue(FileManager.default.fileExists(atPath: lockPath + "/owner"))
        CLI.dropLockDir(lockPath)
        XCTAssertFalse(FileManager.default.fileExists(atPath: lockPath))
        try FileManager.default.createDirectory(atPath: lockPath, withIntermediateDirectories: false)
        try Data().write(to: URL(fileURLWithPath: lockPath).appendingPathComponent("owner"))
        XCTAssertEqual(CLI.takeLockDir(lockPath), EEXIST)
        XCTAssertEqual(CLI.acquireAllowLock(lockPath, wait: 0.2), .busy)
        XCTAssertTrue(FileManager.default.fileExists(atPath: lockPath + "/owner"), "the holder's owner file stays")
    }

    /// A stale lock the Read hook left holds the hook's "owner" file: it is cleared too, or a killed
    /// hook would block every allow for good.
    func testAStaleHookLockWithItsOwnerFileIsCleared() throws {
        try FileManager.default.createDirectory(atPath: lockPath, withIntermediateDirectories: false)
        try Data().write(to: URL(fileURLWithPath: lockPath).appendingPathComponent("owner"))
        let old = Date().addingTimeInterval(-(CLI.allowLockStale + 60))
        // A killed holder's owner file is as old as its lock (CHE-876: only a stale one is removed).
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: lockPath + "/owner")
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: lockPath)
        XCTAssertEqual(CLI.writeAllowEntry("/a/shot.pdf", io(), lockWait: 0.3), "/a/shot.pdf")
        XCTAssertFalse(FileManager.default.fileExists(atPath: lockPath))
    }

    /// CHE-876: an old lock directory with a fresh owner file is a live claim made after the age
    /// check (a hook whose uutils mkdir said yes to the old ownerless directory). It is not removed:
    /// the writer times out busy and writes nothing, and the claim stays.
    func testAStaleLockWithAFreshOwnerIsLeftToItsHolder() throws {
        try FileManager.default.createDirectory(atPath: lockPath, withIntermediateDirectories: false)
        try Data().write(to: URL(fileURLWithPath: lockPath).appendingPathComponent("owner"))
        let old = Date().addingTimeInterval(-(CLI.allowLockStale + 60))
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: lockPath)
        XCTAssertFalse(CLI.clearStaleLockDir(lockPath))
        XCTAssertEqual(CLI.acquireAllowLock(lockPath, wait: 0.2), .busy)
        XCTAssertTrue(FileManager.default.fileExists(atPath: lockPath + "/owner"), "the live claim stays")
        XCTAssertNil(CLI.writeAllowEntry("/a/shot.pdf", io(), lockWait: 0.2))
        XCTAssertEqual(allowText(), "")
    }

    /// CHE-876, the break lock: an old one with a fresh owner file is a live breaker, left alone,
    /// and the stale lock under it is left to that breaker.
    func testAStaleBreakLockWithAFreshOwnerIsLeftToItsHolder() throws {
        let old = Date().addingTimeInterval(-(CLI.allowLockStale + 60))
        for p in [lockPath, lockPath + ".break"] {
            try FileManager.default.createDirectory(atPath: p, withIntermediateDirectories: false)
        }
        try Data().write(to: URL(fileURLWithPath: lockPath + ".break").appendingPathComponent("owner"))
        for p in [lockPath, lockPath + ".break"] {
            try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: p)
        }
        XCTAssertEqual(CLI.acquireAllowLock(lockPath, wait: 0.2), .busy)
        XCTAssertTrue(FileManager.default.fileExists(atPath: lockPath + ".break/owner"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: lockPath))
    }

    /// CHE-876 review: a breaker killed mid-break leaves an old break lock with an old owner file;
    /// it is cleared, then the stale lock, and the lock is taken.
    func testAKilledBreakersStaleBreakLockIsClearedThenTheStaleLock() throws {
        let old = Date().addingTimeInterval(-(CLI.allowLockStale + 60))
        for p in [lockPath, lockPath + ".break"] {
            try FileManager.default.createDirectory(atPath: p, withIntermediateDirectories: false)
        }
        try Data().write(to: URL(fileURLWithPath: lockPath + ".break").appendingPathComponent("owner"))
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: lockPath + ".break/owner")
        for p in [lockPath, lockPath + ".break"] {
            try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: p)
        }
        XCTAssertEqual(CLI.acquireAllowLock(lockPath, wait: 0.2), .acquired)
        XCTAssertFalse(FileManager.default.fileExists(atPath: lockPath + ".break"))
        CLI.dropLockDir(lockPath)
    }

    /// An ownerless stale lock is still cleared by rmdir alone (the crash case CHE-876 starts from).
    func testClearStaleLockDirRemovesAnOwnerlessOrStaleOwnedLock() throws {
        try FileManager.default.createDirectory(atPath: lockPath, withIntermediateDirectories: false)
        XCTAssertTrue(CLI.clearStaleLockDir(lockPath))
        try FileManager.default.createDirectory(atPath: lockPath, withIntermediateDirectories: false)
        try Data().write(to: URL(fileURLWithPath: lockPath).appendingPathComponent("owner"))
        let old = Date().addingTimeInterval(-(CLI.allowLockStale + 60))
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: lockPath + "/owner")
        XCTAssertTrue(CLI.clearStaleLockDir(lockPath))
        XCTAssertFalse(FileManager.default.fileExists(atPath: lockPath))
    }

    /// Another process holds the break lock: it may already have replaced the stale lock with its
    /// own, so this writer leaves the lock alone and times out busy.
    func testAStaleLockIsLeftAloneWhileAnotherProcessBreaksIt() throws {
        try FileManager.default.createDirectory(atPath: lockPath, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(atPath: lockPath + ".break", withIntermediateDirectories: false)
        let old = Date().addingTimeInterval(-(CLI.allowLockStale + 60))
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: lockPath)
        XCTAssertEqual(CLI.acquireAllowLock(lockPath, wait: 0.2), .busy)
        XCTAssertTrue(FileManager.default.fileExists(atPath: lockPath), "only the breaker removes it")
        XCTAssertTrue(FileManager.default.fileExists(atPath: lockPath + ".break"))
    }

    /// A break lock left by a crash is cleared too, and then the stale lock.
    func testAStaleBreakLockIsClearedThenTheStaleLock() throws {
        let old = Date().addingTimeInterval(-(CLI.allowLockStale + 60))
        for p in [lockPath, lockPath + ".break"] {
            try FileManager.default.createDirectory(atPath: p, withIntermediateDirectories: false)
            try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: p)
        }
        XCTAssertEqual(CLI.acquireAllowLock(lockPath, wait: 0.2), .acquired)
        XCTAssertFalse(FileManager.default.fileExists(atPath: lockPath + ".break"))
        CLI.dropLockDir(lockPath)
    }

    /// A lock just under the stale age is a live holder, not cleared.
    func testAYoungLockIsNotCleared() throws {
        try FileManager.default.createDirectory(atPath: lockPath, withIntermediateDirectories: false)
        let young = Date().addingTimeInterval(-(CLI.allowLockStale - 30))
        try FileManager.default.setAttributes([.modificationDate: young], ofItemAtPath: lockPath)
        XCTAssertEqual(CLI.acquireAllowLock(lockPath, wait: 0.2), .busy)
        XCTAssertTrue(FileManager.default.fileExists(atPath: lockPath))
    }

    /// A stale lock that cannot be removed (it holds a file, so rmdir fails) still times out as
    /// busy rather than spinning.
    func testAStaleLockThatCannotBeRemovedIsBusy() throws {
        try FileManager.default.createDirectory(atPath: lockPath, withIntermediateDirectories: false)
        try Data().write(to: URL(fileURLWithPath: lockPath).appendingPathComponent("x"))
        let old = Date().addingTimeInterval(-(CLI.allowLockStale + 60))
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: lockPath)
        let t0 = Date()
        XCTAssertEqual(CLI.acquireAllowLock(lockPath, wait: 0.2), .busy)
        XCTAssertLessThan(Date().timeIntervalSince(t0), 3)
    }

    /// Many writers at once: every line lands, one per writer, and no lock is left behind.
    func testParallelWritersAllLand() {
        let n = 24
        // stderr is dropped here: the recording closure is not thread-safe.
        let io = CLIIO(out: { _ in }, err: { _ in }, readStdin: { "" },
                       environment: ["TMPDIR": tmp.path, "CHEAPSHOT_HOME": tmp.path], home: tmp.path)
        DispatchQueue.concurrentPerform(iterations: n) { i in
            _ = CLI.writeAllowEntry("/a/shot-\(i).pdf", io)
        }
        let lines = allowText().split(separator: "\n")
        XCTAssertEqual(lines.count, n, allowText())
        XCTAssertFalse(FileManager.default.fileExists(atPath: lockPath))
    }
}
