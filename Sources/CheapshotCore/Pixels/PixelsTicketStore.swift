// Swift. One-time tickets for `#pixels`. When a prompt asks for pixels, cheapshot writes a masked
// copy of each image and one ticket per image here; a view hook shows the masked copy only by
// redeeming a ticket, and each ticket opens once. A ticket names the original and the copy with
// a SHA-256 of each, so swapping either file after the ticket was written makes it useless.
//
// Lives in CheapshotCore (Apple only), not CheapshotPortable: it needs CryptoKit for SHA-256 and
// POSIX calls (lstat, getuid, O_NOFOLLOW, rename) that the Windows build of the portable target
// does not have.
//
// On disk:
//   <home>/tickets/                 mode 0700, owned by this user, never a symlink; <home> is
//                                   $CHEAPSHOT_HOME, else ~/Library/Application Support/cheapshot
//                                   (the ledger's folder). Never $TMPDIR, never the workspace.
//   <uuid>.ticket                   one JSON ticket, mode 0600, named by a random UUID
//   .tmp-<uuid>                     a ticket being written (renamed to <uuid>.ticket when done)
//   .claimed-<uuid>                 a ticket being redeemed (deleted in every outcome)
//
// Every write and every redeem also sweeps the folder: expired tickets, and `.tmp-`/`.claimed-`
// leftovers older than the lifetime (from a process killed mid-write or mid-redeem), are deleted.
import Foundation
import CryptoKit

/// What is wrong with the tickets folder. The folder is refused, never repaired.
public enum PixelsTicketFolderProblem: Equatable {
    /// A symlink, a file, or anything else that is not a plain directory (checked with lstat).
    case notADirectory
    /// Owned by another user.
    case notOwned
    /// Not mode 0700; carries the mode found.
    case wrongMode(Int)
    /// mkdir failed; carries errno.
    case cannotCreate(Int32)
    /// lstat failed for a reason other than "not there"; carries errno.
    case cannotCheck(Int32)
}

public enum PixelsTicketError: Error, Equatable {
    case badFolder(PixelsTicketFolderProblem)
    /// No ticket names this path (or another redeem claimed it first).
    case noTicket
    case expired
    /// The ticket and the caller both gave a session id, and they differ.
    case sessionMismatch
    /// The original no longer hashes to the ticket's SHA-256 (changed, removed or unreadable).
    case originalChanged
    /// The copy no longer hashes to the ticket's SHA-256, or is now a symlink or not a file.
    case copyChanged
    /// The claimed ticket is a symlink, not a regular file, owned by someone else, unreadable,
    /// or no longer names the path being redeemed.
    case badTicketFile
    /// Write only: a path holds a control character or bidi control.
    case refusedPath
    /// Write only: the original and the copy are the same path, or the same file reached through
    /// a symlink or a hard link (same device and inode).
    case samePath
    /// Write only: this file could not be opened and hashed as a regular file.
    case unreadable(String)
    /// Write only: the ticket file could not be written; carries errno.
    case writeFailed(Int32)
}

/// The JSON a ticket file holds. `expires` is seconds since 1970 (a Double, so the five minutes
/// are exact). `session` is left out when nil. `rulesIgnoredKeys` (CHE-821) is how many top-level
/// keys the default rules file ignored when the copy was masked, so the redeem's `masked` ledger
/// line can carry `rules_ignored_keys`; left out when none were, and a ticket without it reads as
/// none.
public struct PixelsTicket: Codable, Equatable {
    public let originalPath: String
    public let originalSHA256: String
    public let copyPath: String
    public let copySHA256: String
    public let expires: Double
    public let session: String?
    public var rulesIgnoredKeys: Int? = nil
}

public struct PixelsTicketStore {
    /// How long a ticket stays good, in seconds.
    public static let lifetime: TimeInterval = 300
    public static let folderName = "tickets"
    static let ticketSuffix = ".ticket"
    static let tempPrefix = ".tmp-"
    static let claimedPrefix = ".claimed-"
    /// A ticket is a few hundred bytes; anything larger is not one of ours.
    static let maxTicketBytes = 64 * 1024

    public let folder: URL
    /// The user the folder and ticket files must belong to. Injectable so tests can check the
    /// owner refusal without a second account.
    let uid: uid_t
    /// The home folder `~/` stands for in the paths given to ``write`` and ``redeem``. Kept from
    /// init, so a store built for one home never expands `~/` with another.
    public let home: String
    /// Test seam: runs just before ``ensureFolder`` calls mkdir, so a test can play the racer
    /// that creates the folder first.
    var beforeCreate: (() -> Void)?

    public init(folder: URL, uid: uid_t = getuid(), home: String = NSHomeDirectory()) {
        self.folder = folder
        self.uid = uid
        self.home = home
    }

    /// The store at its usual place (see ``defaultFolder(environment:home:)``).
    public init(environment: [String: String] = ProcessInfo.processInfo.environment,
                home: String = NSHomeDirectory()) {
        self.init(folder: Self.defaultFolder(environment: environment, home: home), home: home)
    }

    /// `<home>/tickets`, where home is the ledger's folder: $CHEAPSHOT_HOME when set and not
    /// empty, else ~/Library/Application Support/cheapshot. Reuses `Ledger.resolveURL`, so the
    /// two can never disagree.
    public static func defaultFolder(environment: [String: String], home: String) -> URL {
        Ledger.resolveURL(environment: environment, home: home)
            .deletingLastPathComponent()
            .appendingPathComponent(folderName, isDirectory: true)
    }

    // MARK: write

    /// Writes a ticket for `original` and its masked `copy`, good for ``lifetime`` seconds from
    /// `now`, and returns the ticket file's URL. Relative paths join `cwd`; both are standardized
    /// the same way the `#pixels` prompt finder does it (``PixelsPaths``). `now` must track the
    /// wall clock: the sweep this runs ages leftovers by their real file times.
    @discardableResult
    public func write(original: String, copy: String, session: String? = nil, rulesIgnoredKeys: Int? = nil,
                      now: Date = Date(), cwd: String = FileManager.default.currentDirectoryPath) throws -> URL {
        let originalPath = PixelsPaths.absolute(original, cwd: cwd, home: home)
        let copyPath = PixelsPaths.absolute(copy, cwd: cwd, home: home)
        guard !PixelsPaths.containsRefusedCharacter(originalPath),
              !PixelsPaths.containsRefusedCharacter(copyPath) else { throw PixelsTicketError.refusedPath }
        // A ticket whose copy is the original would hand out the unmasked pixels.
        guard originalPath != copyPath else { throw PixelsTicketError.samePath }
        try ensureFolder()
        sweep(now: now)

        // The original may be reached through a symlink (a person's own alias); the copy is ours
        // and must be the file itself.
        guard let originalFile = Self.hashFile(originalPath, followSymlink: true) else {
            throw PixelsTicketError.unreadable(originalPath)
        }
        guard let copyFile = Self.hashFile(copyPath, followSymlink: false) else {
            throw PixelsTicketError.unreadable(copyPath)
        }
        // Different paths can still be one file: a symlink original that points at the copy, or
        // a hard link. Compared on the descriptors that were hashed, so nothing can swap between.
        guard originalFile.device != copyFile.device || originalFile.inode != copyFile.inode else {
            throw PixelsTicketError.samePath
        }
        let ticket = PixelsTicket(originalPath: originalPath, originalSHA256: originalFile.hash,
                                  copyPath: copyPath, copySHA256: copyFile.hash,
                                  expires: now.timeIntervalSince1970 + Self.lifetime, session: session,
                                  rulesIgnoredKeys: rulesIgnoredKeys.flatMap { $0 > 0 ? $0 : nil })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(ticket)

        // Atomic: write a temp file in the same folder, then rename it to its final name, so a
        // redeem never sees a half-written ticket. O_EXCL refuses an existing file and O_NOFOLLOW
        // a symlink at the temp name. The name is a fresh UUID, never anything from the paths.
        let id = UUID().uuidString
        let temp = folder.path + "/" + Self.tempPrefix + id
        let final = folder.path + "/" + id + Self.ticketSuffix
        let fd = open(temp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw PixelsTicketError.writeFailed(errno) }
        // open's mode is filtered by the umask; set it again so the file is exactly 0600.
        fchmod(fd, 0o600)
        let written = data.withUnsafeBytes { Foundation.write(fd, $0.baseAddress, data.count) }
        let writeErrno = errno
        close(fd)
        guard written == data.count else {
            unlink(temp)
            throw PixelsTicketError.writeFailed(written < 0 ? writeErrno : EIO)
        }
        guard rename(temp, final) == 0 else {
            let e = errno
            unlink(temp)
            throw PixelsTicketError.writeFailed(e)
        }
        return URL(fileURLWithPath: final, isDirectory: false)
    }

    // MARK: redeem

    /// Redeems the ticket for `path` (the original or the copy) and returns the copy's path.
    /// The ticket is claimed by an atomic rename first, so of two redeems racing for one ticket
    /// only one can win; then the claimed file is checked, and deleted whatever the outcome.
    /// `session` is compared only when both the ticket and the caller have one. `now` must track
    /// the wall clock, as for ``write``: with a `now` more than ``lifetime`` ahead of it, the sweep
    /// takes another redeem's fresh claim for a stale leftover and deletes it (CHE-833).
    public func redeem(path: String, session: String? = nil, now: Date = Date(),
                       cwd: String = FileManager.default.currentDirectoryPath) throws -> String {
        try redeemTicket(path: path, session: session, now: now, cwd: cwd).copyPath
    }

    /// ``redeem(path:session:now:cwd:)``, returning the whole verified ticket (CHE-821: the
    /// redeem's ledger line reads `rulesIgnoredKeys` from it).
    public func redeemTicket(path: String, session: String? = nil, now: Date = Date(),
                             cwd: String = FileManager.default.currentDirectoryPath) throws -> PixelsTicket {
        try ensureFolder()
        // Swept after the redeem, not before, so an expired ticket for this path is still found
        // and reported as expired rather than as missing.
        defer { sweep(now: now) }
        let target = PixelsPaths.absolute(path, cwd: cwd, home: home)

        // Scan the folder for tickets that name the path. The read here follows a symlink on
        // purpose (bounded: non-blocking open, regular files only, size-capped), so a planted
        // link is found, claimed and then refused on lstat below rather than silently skipped.
        // Anything with the ticket suffix that does not parse is claimed and deleted.
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        var matches: [(name: String, ticket: PixelsTicket)] = []
        var skippedForSession = false
        for name in names where name.hasSuffix(Self.ticketSuffix) && !name.hasPrefix(".") {
            let entry = folder.path + "/" + name
            var st = stat()
            guard lstat(entry, &st) == 0, (st.st_mode & S_IFMT) != S_IFDIR else { continue }
            guard let ticket = Self.readTicket(entry, followSymlink: true) else {
                if let claimed = claim(name) { unlink(claimed) }
                continue
            }
            guard ticket.originalPath == target || ticket.copyPath == target else { continue }
            // A ticket from another session is left alone, not claimed: claiming it would burn
            // it, and the session it belongs to could then never redeem it. (verify() checks the
            // session again on the claimed file, since this read may have been swapped.)
            // A caller with no session (nil) matches any ticket, bound or not, on purpose: the
            // #pixels plan (section 10, "Session check") enforces the session only where the
            // caller has one (the hooks). cheapshot-mcp has none, so for it a ticket rests on
            // path, hashes, expiry and single use. The session field is a check between two
            // callers that both carry an id, not a binding a session-less caller has to meet.
            if let theirs = ticket.session, let ours = session, theirs != ours {
                skippedForSession = true
                continue
            }
            matches.append((name, ticket))
        }

        // Unexpired tickets first, soonest expiry first, so a stale duplicate never shadows a
        // live one. A lost claim (another redeem renamed it first) moves on to the next match.
        // So does a claimed ticket that fails a check (expired, original or copy changed, bad
        // file): it stays burned, the search goes on, and its error is thrown only when no
        // other ticket for the path verifies. The first such error is the one reported.
        let nowSeconds = now.timeIntervalSince1970
        matches.sort { a, b in
            let aLive = a.ticket.expires > nowSeconds, bLive = b.ticket.expires > nowSeconds
            return aLive != bLive ? aLive : a.ticket.expires < b.ticket.expires
        }
        var firstError: Error?
        for match in matches {
            guard let claimed = claim(match.name) else { continue }
            // Deleted on every way out of this iteration: success, refusal or throw.
            defer { unlink(claimed) }
            do {
                return try verify(claimed: claimed, target: target, session: session, now: now)
            } catch {
                if firstError == nil { firstError = error }
            }
        }
        if let firstError { throw firstError }
        throw skippedForSession ? PixelsTicketError.sessionMismatch : PixelsTicketError.noTicket
    }

    /// Renames `<folder>/<name>` to a unique `.claimed-<uuid>` name and returns the new path, or
    /// nil when the rename failed (ENOENT: another redeem claimed it first).
    func claim(_ name: String) -> String? {
        let from = folder.path + "/" + name
        let to = folder.path + "/" + Self.claimedPrefix + UUID().uuidString
        return rename(from, to) == 0 ? to : nil
    }

    /// The checks on a claimed ticket, in order. The ticket is read again from the claimed file
    /// (O_NOFOLLOW), since the file read during the scan may have been swapped before the claim.
    func verify(claimed: String, target: String, session: String?, now: Date) throws -> PixelsTicket {
        var st = stat()
        guard lstat(claimed, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_uid == uid else {
            throw PixelsTicketError.badTicketFile
        }
        guard let ticket = Self.readTicket(claimed, followSymlink: false),
              ticket.originalPath == target || ticket.copyPath == target else {
            throw PixelsTicketError.badTicketFile
        }
        guard now.timeIntervalSince1970 < ticket.expires else { throw PixelsTicketError.expired }
        // Same rule as the scan in redeem(): a nil caller session passes on purpose (plan
        // section 10); only two different ids are a mismatch.
        if let theirs = ticket.session, let ours = session, theirs != ours {
            throw PixelsTicketError.sessionMismatch
        }
        guard Self.sha256(ticket.originalPath, followSymlink: true) == ticket.originalSHA256 else {
            throw PixelsTicketError.originalChanged
        }
        guard Self.sha256(ticket.copyPath, followSymlink: false) == ticket.copySHA256 else {
            throw PixelsTicketError.copyChanged
        }
        return ticket
    }

    // MARK: sweep

    /// Deletes what a finished or killed process left behind: `*.ticket` files whose ticket has
    /// expired by `now` (or, when one does not parse, whose file is older than ``lifetime``), and
    /// `.tmp-*`/`.claimed-*` files older than ``lifetime``. A file's age counts from the later of
    /// its mtime and ctime: claiming renames a ticket, which updates only the ctime, so a ticket
    /// written long ago and claimed a moment ago is not mistaken for a stale leftover and pulled
    /// out from under the redeem that holds it. Checked with lstat: only regular
    /// files are deleted, a symlink or directory is never followed or removed. Best effort; a
    /// failure here never fails the write or redeem that called it. File ages come from real
    /// mtimes and ctimes, so `now` must track the wall clock.
    func sweep(now: Date) {
        let nowSeconds = now.timeIntervalSince1970
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names {
            let isTicket = name.hasSuffix(Self.ticketSuffix) && !name.hasPrefix(".")
            let isLeftover = name.hasPrefix(Self.tempPrefix) || name.hasPrefix(Self.claimedPrefix)
            guard isTicket || isLeftover else { continue }
            let entry = folder.path + "/" + name
            var st = stat()
            guard lstat(entry, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { continue }
            let modified = Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1e9
            let changed = Double(st.st_ctimespec.tv_sec) + Double(st.st_ctimespec.tv_nsec) / 1e9
            let old = nowSeconds - max(modified, changed) > Self.lifetime
            if isTicket, let ticket = Self.readTicket(entry, followSymlink: false) {
                if ticket.expires <= nowSeconds { unlink(entry) }
            } else if old {
                unlink(entry)
            }
        }
    }

    // MARK: folder

    /// Creates the folder with mode 0700 when missing (its parent with default permissions), or
    /// checks an existing one: a plain directory (lstat, so a symlink is refused), owned by
    /// `uid`, mode exactly 0700. Same rules as the CLI's `ensurePrivateDir` (Runner.swift), which
    /// is internal to CheapshotCLI, so the logic is repeated here with typed errors.
    ///
    /// The mode is set only on a folder this call's own mkdir made. When mkdir finds the folder
    /// already there (another process won the race), only the read-only checks run, so a folder
    /// a racer made with the wrong mode is refused, never repaired.
    func ensureFolder() throws {
        let path = folder.path
        var st = stat()
        if lstat(path, &st) != 0 {
            guard errno == ENOENT else { throw PixelsTicketError.badFolder(.cannotCheck(errno)) }
            try? FileManager.default.createDirectory(at: folder.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            beforeCreate?()
            if mkdir(path, 0o700) == 0 {
                // mkdir's mode is filtered by the umask, so set it again. Through a descriptor
                // opened with O_NOFOLLOW, so a symlink swapped in at the path is never chmodded.
                let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
                guard fd >= 0 else { throw PixelsTicketError.badFolder(.cannotCheck(errno)) }
                defer { close(fd) }
                guard fstat(fd, &st) == 0 else { throw PixelsTicketError.badFolder(.cannotCheck(errno)) }
                if (st.st_mode & S_IFMT) == S_IFDIR, st.st_uid == uid {
                    fchmod(fd, 0o700)
                    guard fstat(fd, &st) == 0 else { throw PixelsTicketError.badFolder(.cannotCheck(errno)) }
                }
            } else {
                guard errno == EEXIST else { throw PixelsTicketError.badFolder(.cannotCreate(errno)) }
                guard lstat(path, &st) == 0 else { throw PixelsTicketError.badFolder(.cannotCheck(errno)) }
            }
        }
        guard (st.st_mode & S_IFMT) == S_IFDIR else { throw PixelsTicketError.badFolder(.notADirectory) }
        guard st.st_uid == uid else { throw PixelsTicketError.badFolder(.notOwned) }
        let mode = Int(st.st_mode & 0o777)
        guard mode == 0o700 else { throw PixelsTicketError.badFolder(.wrongMode(mode)) }
    }

    // MARK: file helpers

    /// Opens `path` read-only for a regular file. Non-blocking, so a FIFO planted at the path
    /// cannot hang the caller; fstat then refuses anything that is not a regular file.
    /// `followSymlink: false` adds O_NOFOLLOW, which refuses a symlink at the last component.
    static func openRegular(_ path: String, followSymlink: Bool) -> (fd: Int32, size: Int)? {
        guard let opened = openRegularStat(path, followSymlink: followSymlink) else { return nil }
        return (opened.fd, Int(opened.stat.st_size))
    }

    /// ``openRegular`` with the whole fstat result, for callers that need the device and inode.
    static func openRegularStat(_ path: String, followSymlink: Bool) -> (fd: Int32, stat: stat)? {
        let fd = open(path, O_RDONLY | O_NONBLOCK | (followSymlink ? 0 : O_NOFOLLOW))
        guard fd >= 0 else { return nil }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { close(fd); return nil }
        return (fd, st)
    }

    /// The lowercase hex SHA-256 of a regular file, or nil when it cannot be opened or read.
    static func sha256(_ path: String, followSymlink: Bool) -> String? {
        hashFile(path, followSymlink: followSymlink)?.hash
    }

    /// The SHA-256 of a regular file plus the device and inode of the descriptor that was read.
    static func hashFile(_ path: String, followSymlink: Bool) -> (hash: String, device: dev_t, inode: ino_t)? {
        guard let (fd, st) = openRegularStat(path, followSymlink: followSymlink) else { return nil }
        defer { close(fd) }
        var hasher = SHA256()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let n = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            if n < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if n == 0 { break }
            buffer.withUnsafeBytes { hasher.update(bufferPointer: UnsafeRawBufferPointer(rebasing: $0[0..<n])) }
        }
        let hash = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return (hash, st.st_dev, st.st_ino)
    }

    /// Reads and decodes one ticket file, or nil when it is not a regular file, is larger than
    /// ``maxTicketBytes``, cannot be read, or is not ticket JSON.
    static func readTicket(_ path: String, followSymlink: Bool) -> PixelsTicket? {
        guard let (fd, size) = openRegular(path, followSymlink: followSymlink) else { return nil }
        defer { close(fd) }
        guard size <= maxTicketBytes else { return nil }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while data.count <= maxTicketBytes {
            let n = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            if n < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if n == 0 { break }
            data.append(contentsOf: buffer[0..<n])
        }
        guard data.count <= maxTicketBytes else { return nil }
        return try? JSONDecoder().decode(PixelsTicket.self, from: data)
    }
}
