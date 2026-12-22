// Swift. Tests for PixelsTicketStore: the one-time tickets that let a view hook show the masked
// copy of an image named in a `#pixels` prompt. Every test works in its own fresh temp folder,
// with tiny synthetic PNG files it writes itself, and removes the folder in tearDown. The store's
// folder and clock are injected, so nothing here touches $CHEAPSHOT_HOME or the real
// ~/Library/Application Support/cheapshot.
// No AppKit and no Process: these tests also run on the iOS Simulator (scripts/check-ios-core.sh).
import XCTest
@testable import CheapshotCore

final class PixelsTicketStoreTests: XCTestCase {
    private var tmp: URL!
    private var folder: URL!
    private var store: PixelsTicketStore!
    private var original: String!
    private var copy: String!
    private let fm = FileManager.default
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("cheapshot-tickets-\(UUID().uuidString)")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: false)
        folder = tmp.appendingPathComponent("home/tickets")
        store = PixelsTicketStore(folder: folder)
        original = try png("shot.png", fill: 1)
        copy = try png("shot-masked.png", fill: 2)
    }

    override func tearDownWithError() throws { try? fm.removeItem(at: tmp) }

    // MARK: helpers

    /// A tiny synthetic file that starts with the PNG signature. Only its bytes matter here.
    @discardableResult
    private func png(_ name: String, fill: UInt8) throws -> String {
        let url = tmp.appendingPathComponent(name)
        var bytes: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        bytes += [UInt8](repeating: fill, count: 32)
        try Data(bytes).write(to: url)
        return url.path
    }

    private func mode(_ path: String) throws -> Int {
        let attrs = try fm.attributesOfItem(atPath: path)
        return try XCTUnwrap((attrs[.posixPermissions] as? NSNumber)?.intValue)
    }

    /// The entries in the tickets folder, hidden ones included.
    private func entries() throws -> [String] { try fm.contentsOfDirectory(atPath: folder.path).sorted() }

    private func assertThrows(_ expected: PixelsTicketError, file: StaticString = #filePath, line: UInt = #line,
                              _ body: () throws -> Void) {
        XCTAssertThrowsError(try body(), file: file, line: line) { error in
            XCTAssertEqual(error as? PixelsTicketError, expected, file: file, line: line)
        }
    }

    // MARK: write and redeem

    func testWriteThenRedeemReturnsTheCopy() throws {
        try store.write(original: original, copy: copy, now: t0)
        XCTAssertEqual(try store.redeem(path: original, now: t0.addingTimeInterval(10)), copy)
        // The claimed ticket is gone: nothing is left in the folder.
        XCTAssertEqual(try entries(), [])
    }

    func testSecondRedeemIsRefused() throws {
        try store.write(original: original, copy: copy, now: t0)
        _ = try store.redeem(path: original, now: t0)
        assertThrows(.noTicket) { _ = try self.store.redeem(path: self.original, now: self.t0) }
    }

    func testRedeemByCopyPathThenByOriginalWorksOnceInTotal() throws {
        try store.write(original: original, copy: copy, now: t0)
        XCTAssertEqual(try store.redeem(path: copy, now: t0), copy)
        assertThrows(.noTicket) { _ = try self.store.redeem(path: self.original, now: self.t0) }
        assertThrows(.noTicket) { _ = try self.store.redeem(path: self.copy, now: self.t0) }
    }

    func testRedeemByOriginalPathThenByCopyWorksOnceInTotal() throws {
        try store.write(original: original, copy: copy, now: t0)
        XCTAssertEqual(try store.redeem(path: original, now: t0), copy)
        assertThrows(.noTicket) { _ = try self.store.redeem(path: self.copy, now: self.t0) }
    }

    /// The redeem path is resolved the same way as the written ones, so a spelling with `..` matches.
    func testRedeemPathIsStandardized() throws {
        try store.write(original: original, copy: copy, now: t0)
        let odd = tmp.path + "/x/../shot.png"
        XCTAssertEqual(try store.redeem(path: odd, now: t0), copy)
    }

    func testTicketForImageADoesNotOpenImageB() throws {
        let other = try png("other.png", fill: 3)
        try store.write(original: original, copy: copy, now: t0)
        assertThrows(.noTicket) { _ = try self.store.redeem(path: other, now: self.t0) }
        // A's ticket was not used up by the failed attempt on B.
        XCTAssertEqual(try store.redeem(path: original, now: t0), copy)
    }

    func testExpiredTicketIsRefusedAndRemoved() throws {
        try store.write(original: original, copy: copy, now: t0)
        assertThrows(.expired) {
            _ = try self.store.redeem(path: self.original, now: self.t0.addingTimeInterval(PixelsTicketStore.lifetime))
        }
        XCTAssertEqual(try entries(), [])
    }

    func testTicketJustBeforeExpiryWorks() throws {
        try store.write(original: original, copy: copy, now: t0)
        XCTAssertEqual(try store.redeem(path: original, now: t0.addingTimeInterval(PixelsTicketStore.lifetime - 1)), copy)
    }

    func testOriginalChangedIsRefused() throws {
        try store.write(original: original, copy: copy, now: t0)
        try png("shot.png", fill: 9)
        assertThrows(.originalChanged) { _ = try self.store.redeem(path: self.copy, now: self.t0) }
        XCTAssertEqual(try entries(), [])
    }

    /// A claimed ticket that fails its checks does not end the search: here ticket A is stale
    /// (the original changed after it was written) and ticket B, written after the change, is
    /// live. A is tried first (it expires sooner), is burned, and B's copy comes back.
    func testStaleTicketDoesNotShadowALiveOneForTheSamePath() throws {
        try store.write(original: original, copy: copy, now: t0)
        try png("shot.png", fill: 9)
        let copyB = try png("shot-masked-b.png", fill: 5)
        try store.write(original: original, copy: copyB, now: t0.addingTimeInterval(10))
        XCTAssertEqual(try store.redeem(path: original, now: t0.addingTimeInterval(15)), copyB)
        // Both are used up: B was redeemed, and A stayed burned when its check failed.
        XCTAssertEqual(try entries(), [])
    }

    /// When every claimed ticket fails, the first failure is the one reported.
    func testWhenNoTicketVerifiesTheFirstErrorIsThrown() throws {
        try store.write(original: original, copy: copy, now: t0)
        try store.write(original: original, copy: copy, now: t0.addingTimeInterval(10))
        try png("shot-masked.png", fill: 9)
        assertThrows(.copyChanged) { _ = try self.store.redeem(path: self.original, now: self.t0.addingTimeInterval(15)) }
        XCTAssertEqual(try entries(), [])
    }

    func testOriginalRemovedIsRefused() throws {
        try store.write(original: original, copy: copy, now: t0)
        try fm.removeItem(atPath: original)
        assertThrows(.originalChanged) { _ = try self.store.redeem(path: self.copy, now: self.t0) }
    }

    func testCopyChangedIsRefused() throws {
        try store.write(original: original, copy: copy, now: t0)
        try png("shot-masked.png", fill: 9)
        assertThrows(.copyChanged) { _ = try self.store.redeem(path: self.original, now: self.t0) }
        XCTAssertEqual(try entries(), [])
    }

    /// The copy swapped for a symlink to the original is refused, even though the link's target
    /// is a real file: the copy is opened with O_NOFOLLOW.
    func testCopySwappedForASymlinkIsRefused() throws {
        try store.write(original: original, copy: copy, now: t0)
        try fm.removeItem(atPath: copy)
        try fm.createSymbolicLink(atPath: copy, withDestinationPath: original)
        assertThrows(.copyChanged) { _ = try self.store.redeem(path: self.original, now: self.t0) }
    }

    // MARK: sessions

    func testSessionMismatchIsRefused() throws {
        try store.write(original: original, copy: copy, session: "s1", now: t0)
        assertThrows(.sessionMismatch) { _ = try self.store.redeem(path: self.original, session: "s2", now: self.t0) }
    }

    /// A redeem from the wrong session must not burn the ticket: it is skipped during the scan,
    /// not claimed, so the session it belongs to can still redeem it once.
    func testWrongSessionLeavesTheTicketForTheRightSession() throws {
        try store.write(original: original, copy: copy, session: "s1", now: t0)
        assertThrows(.sessionMismatch) { _ = try self.store.redeem(path: self.original, session: "s2", now: self.t0) }
        assertThrows(.sessionMismatch) { _ = try self.store.redeem(path: self.copy, session: "s2", now: self.t0) }
        XCTAssertEqual(try entries().filter { $0.hasSuffix(".ticket") }.count, 1)
        XCTAssertEqual(try store.redeem(path: original, session: "s1", now: t0), copy)
        assertThrows(.noTicket) { _ = try self.store.redeem(path: self.original, session: "s1", now: self.t0) }
        XCTAssertEqual(try entries(), [])
    }

    /// With one ticket for the wrong session and one for the right one, the right one is used and
    /// the other is left in place.
    func testWrongSessionTicketDoesNotShadowTheCallersTicket() throws {
        try store.write(original: original, copy: copy, session: "other", now: t0)
        try store.write(original: original, copy: copy, session: "mine", now: t0)
        XCTAssertEqual(try store.redeem(path: original, session: "mine", now: t0), copy)
        XCTAssertEqual(try store.redeem(path: original, session: "other", now: t0), copy)
        XCTAssertEqual(try entries(), [])
    }

    func testMatchingSessionPasses() throws {
        try store.write(original: original, copy: copy, session: "s1", now: t0)
        XCTAssertEqual(try store.redeem(path: original, session: "s1", now: t0), copy)
    }

    func testNilSessionOnTheTicketPasses() throws {
        try store.write(original: original, copy: copy, session: nil, now: t0)
        XCTAssertEqual(try store.redeem(path: original, session: "s1", now: t0), copy)
    }

    func testNilSessionFromTheCallerPasses() throws {
        try store.write(original: original, copy: copy, session: "s1", now: t0)
        XCTAssertEqual(try store.redeem(path: original, session: nil, now: t0), copy)
    }

    // MARK: the ticket file

    func testWrittenTicketIsMode0600WithTheExpectedFields() throws {
        let url = try store.write(original: original, copy: copy, session: "abc", now: t0)
        XCTAssertEqual(url.deletingLastPathComponent().standardizedFileURL.path, folder.standardizedFileURL.path)
        XCTAssertEqual(try mode(url.path), 0o600)
        // Named by a random UUID, never by the image's name.
        let name = url.lastPathComponent
        XCTAssertTrue(name.hasSuffix(".ticket"), name)
        XCTAssertNotNil(UUID(uuidString: String(name.dropLast(".ticket".count))), name)
        XCTAssertFalse(name.contains("shot"))

        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["originalPath", "originalSHA256", "copyPath", "copySHA256", "expires", "session"])
        XCTAssertEqual(json["originalPath"] as? String, original)
        XCTAssertEqual(json["copyPath"] as? String, copy)
        XCTAssertEqual(json["session"] as? String, "abc")
        XCTAssertEqual(json["expires"] as? Double, t0.timeIntervalSince1970 + 300)
        let hash = try XCTUnwrap(json["originalSHA256"] as? String)
        XCTAssertEqual(hash.count, 64)
        XCTAssertNotEqual(hash, json["copySHA256"] as? String)
        // Only the ticket is left: the temp file was renamed, not copied.
        XCTAssertEqual(try entries(), [name])
    }

    func testTicketWithoutSessionLeavesTheKeyOut() throws {
        let url = try store.write(original: original, copy: copy, now: t0)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertNil(json["session"])
    }

    /// CHE-821: the ignored-key count is stored under "rulesIgnoredKeys" only when above 0, and
    /// redeemTicket hands it back with the copy.
    func testRulesIgnoredKeysIsStoredOnlyAboveZeroAndRedeemed() throws {
        for n in [0, -1] {
            let url = try store.write(original: original, copy: copy, rulesIgnoredKeys: n, now: t0)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            XCTAssertNil(json["rulesIgnoredKeys"], "count \(n) leaves the key out")
            _ = try store.redeem(path: original, session: nil, now: t0)
        }
        let url = try store.write(original: original, copy: copy, rulesIgnoredKeys: 2, now: t0)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual(json["rulesIgnoredKeys"] as? Int, 2)
        let ticket = try store.redeemTicket(path: original, session: nil, now: t0)
        XCTAssertEqual(ticket.copyPath, copy)
        XCTAssertEqual(ticket.rulesIgnoredKeys, 2)
    }

    /// A ticket file that is a symlink (here to a real ticket moved out of the folder) is claimed,
    /// refused on lstat, and the link removed. The target outside the folder is left alone.
    func testTicketFileThatIsASymlinkIsRefused() throws {
        let url = try store.write(original: original, copy: copy, now: t0)
        let moved = tmp.appendingPathComponent("moved.ticket")
        try fm.moveItem(at: url, to: moved)
        try fm.createSymbolicLink(at: url, withDestinationURL: moved)
        assertThrows(.badTicketFile) { _ = try self.store.redeem(path: self.original, now: self.t0) }
        XCTAssertEqual(try entries(), [])
        XCTAssertTrue(fm.fileExists(atPath: moved.path))
    }

    func testMalformedTicketIsRefusedAndRemoved() throws {
        try store.write(original: original, copy: copy, now: t0)
        let bad = folder.appendingPathComponent(UUID().uuidString + ".ticket")
        // Names the original, but is not valid ticket JSON.
        try Data("{\"originalPath\": \"\(original!)\", \"copyPath\": ".utf8).write(to: bad)
        chmod(bad.path, 0o600)
        // Remove the good ticket so only the malformed one could answer.
        for name in try entries() where name != bad.lastPathComponent {
            try fm.removeItem(at: folder.appendingPathComponent(name))
        }
        assertThrows(.noTicket) { _ = try self.store.redeem(path: self.original, now: self.t0) }
        XCTAssertEqual(try entries(), [])
    }

    /// A ticket whose bytes changed after it was sealed, or that has no seal, is refused and
    /// removed. The same bytes with their seal are a ticket.
    func testTicketWithoutItsSealIsRefusedAndRemoved() throws {
        for changed in [true, false] {
            let url = try store.write(original: original, copy: copy, now: t0)
            let bytes = try Data(contentsOf: url)
            if changed {
                let h = try FileHandle(forWritingTo: url)
                h.seekToEndOfFile(); h.write(Data(" ".utf8)); h.closeFile()
            } else {
                try fm.removeItem(at: url)
                try bytes.write(to: url)
            }
            assertThrows(.noTicket) { _ = try self.store.redeem(path: self.original, now: self.t0) }
            XCTAssertEqual(try entries(), [])
        }
        try store.write(original: original, copy: copy, now: t0)
        XCTAssertEqual(try store.redeem(path: original, now: t0), copy)
    }

    /// A malformed ticket beside a good one does not block the good one, and is swept too.
    func testMalformedTicketBesideAGoodOneIsSwept() throws {
        try store.write(original: original, copy: copy, now: t0)
        try Data("not json".utf8).write(to: folder.appendingPathComponent(UUID().uuidString + ".ticket"))
        XCTAssertEqual(try store.redeem(path: original, now: t0), copy)
        XCTAssertEqual(try entries(), [])
    }

    // MARK: the folder

    func testMissingFolderIsCreatedWithMode0700() throws {
        XCTAssertFalse(fm.fileExists(atPath: folder.path))
        try store.write(original: original, copy: copy, now: t0)
        XCTAssertEqual(try mode(folder.path), 0o700)
    }

    func testFolderThatIsASymlinkIsRefused() throws {
        let real = tmp.appendingPathComponent("real")
        try fm.createDirectory(at: real, withIntermediateDirectories: false)
        chmod(real.path, 0o700)
        try fm.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: folder, withDestinationURL: real)
        assertThrows(.badFolder(.notADirectory)) { try self.store.write(original: self.original, copy: self.copy, now: self.t0) }
        assertThrows(.badFolder(.notADirectory)) { _ = try self.store.redeem(path: self.original, now: self.t0) }
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: real.path), [])
    }

    /// Another process makes the folder, with mode 0755, between this store's lstat and its
    /// mkdir. mkdir then finds it already there, and the folder is refused, not chmodded.
    func testFolderMadeByARacerWithMode0755IsRefusedNotRepaired() throws {
        let folderPath = folder.path
        store.beforeCreate = {
            XCTAssertEqual(mkdir(folderPath, 0o755), 0)
            chmod(folderPath, 0o755)
        }
        assertThrows(.badFolder(.wrongMode(0o755))) { try self.store.write(original: self.original, copy: self.copy, now: self.t0) }
        XCTAssertEqual(try mode(folder.path), 0o755)
    }

    func testFolderWithMode0755IsRefused() throws {
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        chmod(folder.path, 0o755)
        assertThrows(.badFolder(.wrongMode(0o755))) { try self.store.write(original: self.original, copy: self.copy, now: self.t0) }
        assertThrows(.badFolder(.wrongMode(0o755))) { _ = try self.store.redeem(path: self.original, now: self.t0) }
        // Refused, not repaired.
        XCTAssertEqual(try mode(folder.path), 0o755)
    }

    /// The owner check, through an injected uid: as a normal user a test cannot make a folder that
    /// another user owns, so the store is told it runs as a different uid instead.
    func testFolderOwnedBySomeoneElseIsRefused() throws {
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        chmod(folder.path, 0o700)
        let stranger = PixelsTicketStore(folder: folder, uid: getuid() &+ 1)
        assertThrows(.badFolder(.notOwned)) { try stranger.write(original: self.original, copy: self.copy, now: self.t0) }
        assertThrows(.badFolder(.notOwned)) { _ = try stranger.redeem(path: self.original, now: self.t0) }
    }

    func testFolderThatIsAFileIsRefused() throws {
        try fm.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([1]).write(to: folder)
        assertThrows(.badFolder(.notADirectory)) { try self.store.write(original: self.original, copy: self.copy, now: self.t0) }
    }

    func testDefaultFolderUsesCheapshotHomeElseLibrary() {
        XCTAssertEqual(PixelsTicketStore.defaultFolder(environment: ["CHEAPSHOT_HOME": "/x/home"], home: "/Users/me").path,
                       "/x/home/tickets")
        XCTAssertEqual(PixelsTicketStore.defaultFolder(environment: ["CHEAPSHOT_HOME": ""], home: "/Users/me").path,
                       "/Users/me/Library/Application Support/cheapshot/tickets")
        XCTAssertEqual(PixelsTicketStore.defaultFolder(environment: [:], home: "/Users/me").path,
                       "/Users/me/Library/Application Support/cheapshot/tickets")
    }

    // MARK: write refusals

    func testWriteRefusesTheSamePathForOriginalAndCopy() {
        assertThrows(.samePath) { try self.store.write(original: self.original, copy: self.original, now: self.t0) }
    }

    /// A copy that is a hard link to the original is the same file under another name.
    func testWriteRefusesACopyThatIsAHardLinkToTheOriginal() throws {
        let hard = tmp.path + "/hard.png"
        XCTAssertEqual(link(original, hard), 0)
        assertThrows(.samePath) { try self.store.write(original: self.original, copy: hard, now: self.t0) }
        XCTAssertEqual((try? entries()) ?? [], [])
    }

    /// An original that is a symlink to the copy would hand the copy's bytes out as the original.
    func testWriteRefusesAnOriginalThatIsASymlinkToTheCopy() throws {
        let alias = tmp.path + "/alias.png"
        try fm.createSymbolicLink(atPath: alias, withDestinationPath: copy)
        assertThrows(.samePath) { try self.store.write(original: alias, copy: self.copy, now: self.t0) }
        XCTAssertEqual((try? entries()) ?? [], [])
    }

    /// `~/` in write and redeem means the home the store was built with, not the process's.
    func testTildeUsesTheStoresHome() throws {
        let fakeHome = tmp.appendingPathComponent("fakehome")
        try fm.createDirectory(at: fakeHome, withIntermediateDirectories: false)
        let inHome = fakeHome.appendingPathComponent("x.png").path
        try fm.copyItem(atPath: original, toPath: inHome)
        let homed = PixelsTicketStore(folder: folder, home: fakeHome.path)
        let url = try homed.write(original: "~/x.png", copy: copy, now: t0)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual(json["originalPath"] as? String, inHome)
        XCTAssertEqual(try homed.redeem(path: "~/x.png", now: t0), copy)
        // The environment init keeps the home it was given too.
        XCTAssertEqual(PixelsTicketStore(environment: ["CHEAPSHOT_HOME": tmp.path + "/home"], home: fakeHome.path).home,
                       fakeHome.path)
    }

    func testWriteRefusesAPathWithABidiControl() throws {
        let odd = try png("odd\u{202E}.png", fill: 4)
        assertThrows(.refusedPath) { try self.store.write(original: odd, copy: self.copy, now: self.t0) }
    }

    func testWriteRefusesAMissingOriginal() {
        XCTAssertThrowsError(try store.write(original: tmp.path + "/gone.png", copy: copy, now: t0)) { error in
            guard case .unreadable? = error as? PixelsTicketError else { return XCTFail("\(error)") }
        }
        // Nothing was written.
        XCTAssertEqual((try? entries()) ?? [], [])
    }

    // MARK: sweep

    /// Sets a file's modification time (lutimes, so a symlink itself is touched, not its target).
    private func setMTime(_ path: String, _ date: Date) {
        var times = [timeval(tv_sec: Int(date.timeIntervalSince1970), tv_usec: 0),
                     timeval(tv_sec: Int(date.timeIntervalSince1970), tv_usec: 0)]
        XCTAssertEqual(lutimes(path, &times), 0)
    }

    /// A write sweeps expired tickets and stale `.tmp-`/`.claimed-` leftovers, and keeps live
    /// tickets and fresh leftovers (a write or redeem that may still be running).
    /// The clock here is the real one plus a margin, not t0: a leftover's age counts from the
    /// later of mtime and ctime, and lutimes sets the ctime to the real now, so the sweep's
    /// `now` must be later than that for an old mtime to count.
    func testWriteSweepsExpiredTicketsAndStaleLeftovers() throws {
        let base = Date().addingTimeInterval(PixelsTicketStore.lifetime * 4)
        let expired = try store.write(original: original, copy: copy, now: base.addingTimeInterval(-PixelsTicketStore.lifetime - 1))
        let live = try store.write(original: original, copy: copy, now: base.addingTimeInterval(-10))
        let staleTemp = folder.path + "/.tmp-stale", freshTemp = folder.path + "/.tmp-fresh"
        let staleClaim = folder.path + "/.claimed-stale", freshClaim = folder.path + "/.claimed-fresh"
        for p in [staleTemp, freshTemp, staleClaim, freshClaim] { try Data("x".utf8).write(to: URL(fileURLWithPath: p)) }
        for p in [staleTemp, staleClaim] { setMTime(p, base.addingTimeInterval(-PixelsTicketStore.lifetime - 5)) }
        for p in [freshTemp, freshClaim] { setMTime(p, base.addingTimeInterval(-5)) }

        let newest = try store.write(original: original, copy: copy, now: base)
        XCTAssertEqual(try entries(), [".claimed-fresh", ".tmp-fresh", live.lastPathComponent, newest.lastPathComponent].sorted())
        XCTAssertFalse(fm.fileExists(atPath: expired.path))
    }

    /// Claiming renames a ticket, which updates only its ctime. A ticket with an old mtime that
    /// was claimed a moment ago is a redeem in progress, and the sweep must leave it alone.
    func testSweepLeavesAFreshlyClaimedTicketWithAnOldMTime() throws {
        let realNow = Date()
        let url = try store.write(original: original, copy: copy, now: realNow)
        setMTime(url.path, realNow.addingTimeInterval(-PixelsTicketStore.lifetime * 3))
        let claimed = try XCTUnwrap(store.claim(url.lastPathComponent))
        store.sweep(now: realNow.addingTimeInterval(10))
        XCTAssertTrue(fm.fileExists(atPath: claimed))
        unlink(claimed)
    }

    /// A redeem sweeps too, after it has looked for its own ticket, so an expired ticket for the
    /// path being redeemed is still reported as expired (not missing).
    func testRedeemSweepsOtherExpiredTicketsAfterward() throws {
        let other = try png("other.png", fill: 3)
        try store.write(original: other, copy: copy, now: t0.addingTimeInterval(-PixelsTicketStore.lifetime - 1))
        try store.write(original: original, copy: copy, now: t0.addingTimeInterval(-PixelsTicketStore.lifetime - 1))
        assertThrows(.expired) { _ = try self.store.redeem(path: self.original, now: self.t0) }
        XCTAssertEqual(try entries(), [])
    }

    /// The sweep checks with lstat: a symlink or a directory with a swept name is left alone, and
    /// a symlinked target is never deleted through the link.
    func testSweepNeverFollowsOrRemovesLinksOrDirectories() throws {
        try store.write(original: original, copy: copy, now: t0)
        let victim = try png("victim.png", fill: 9)
        let link = folder.path + "/.tmp-link", ticketLink = folder.path + "/linked.ticket"
        let dir = folder.path + "/.claimed-dir"
        try fm.createSymbolicLink(atPath: link, withDestinationPath: victim)
        try fm.createSymbolicLink(atPath: ticketLink, withDestinationPath: victim)
        try fm.createDirectory(atPath: dir, withIntermediateDirectories: false)
        for p in [link, ticketLink, dir] { setMTime(p, t0.addingTimeInterval(-PixelsTicketStore.lifetime * 10)) }

        store.sweep(now: t0.addingTimeInterval(PixelsTicketStore.lifetime * 10))
        XCTAssertTrue(fm.fileExists(atPath: victim))
        XCTAssertEqual(try entries(), [".claimed-dir", ".tmp-link", "linked.ticket"])
    }

    // MARK: races

    /// The interleaving behind CHE-833 and CHE-853, step by step: one redeem has claimed the
    /// ticket, a second redeem of the same path finds nothing and sweeps on its way out, and only
    /// then does the first one verify its claim. The sweep must leave the claim alone. The clock
    /// is the real one: a sweep ages a `.claimed-` file from its real ctime, so an injected clock
    /// more than the lifetime ahead of the wall clock makes every fresh claim look stale, as t0
    /// (2027-01-15) did until that date. This test passes on main too: it pins the behaviour; the
    /// same test with `now = t0` reproduces the bug (badTicketFile).
    func testALosingRedeemsSweepLeavesTheWinnersClaim() throws {
        let now = Date()
        let url = try store.write(original: original, copy: copy, now: now)
        let claimed = try XCTUnwrap(store.claim(url.lastPathComponent))
        defer { unlink(claimed) }
        assertThrows(.noTicket) { _ = try self.store.redeem(path: self.original, now: now) }
        XCTAssertTrue(fm.fileExists(atPath: claimed), "the losing redeem's sweep deleted the winner's claim")
        XCTAssertEqual(try store.verify(claimed: claimed, target: original, session: nil, now: now).copyPath, copy)
    }

    /// Many redeems of one ticket at once: exactly one gets the copy, every other one fails.
    /// On the real clock, not t0 (CHE-833, CHE-853): every redeem sweeps when it ends, and with
    /// t0 (2027-01-15) ahead of the files' real ctimes by more than the lifetime, a loser that
    /// finished first swept the winner's fresh `.claimed-` file as a stale leftover, so about 1
    /// run in 4 had no winner.
    func testConcurrentRedeemsGiveExactlyOneWinner() throws {
        let now = Date()
        for round in 0..<40 {
            try store.write(original: original, copy: copy, now: now)
            let lock = NSLock()
            var wins = 0
            var losses = 0
            DispatchQueue.concurrentPerform(iterations: 8) { _ in
                let result = try? self.store.redeem(path: self.original, now: now)
                lock.lock(); defer { lock.unlock() }
                if result == self.copy { wins += 1 } else { losses += 1 }
            }
            XCTAssertEqual(wins, 1, "round \(round)")
            XCTAssertEqual(losses, 7, "round \(round)")
            XCTAssertEqual(try entries(), [], "round \(round)")
        }
    }
}
