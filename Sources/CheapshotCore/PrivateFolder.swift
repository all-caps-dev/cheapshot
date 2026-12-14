// Swift. The checks a private cheapshot folder must pass before anything is written to it or
// trusted from it: the `#pixels` tickets folder (PixelsTicketStore) and the raw-pixel grants
// folder (AllowGrants, CHE-798). A folder that fails is refused, never repaired.
//
// Lives in CheapshotCore (Apple only), not CheapshotPortable: it uses POSIX calls (lstat, getuid,
// O_NOFOLLOW, fchmod) that the Windows build of the portable target does not have.
import Foundation

/// What is wrong with a private folder. The folder is refused, never repaired.
public enum PrivateFolderProblem: Equatable {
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

    /// One plain sentence fragment for a person, after the folder's path: "<path> <message>".
    public var message: String {
        switch self {
        case .notADirectory: return "is not a plain directory (a symlink or a file)"
        case .notOwned: return "belongs to another user"
        case .wrongMode(let m): return "has mode \(String(m, radix: 8)), not 700"
        case .cannotCreate(let e): return "cannot be created: \(String(cString: strerror(e)))"
        case .cannotCheck(let e): return "cannot be checked: \(String(cString: strerror(e)))"
        }
    }
}

/// The tickets folder's name for the same problems, kept so existing callers and tests read as before.
public typealias PixelsTicketFolderProblem = PrivateFolderProblem

public enum PrivateFolder {
    /// Creates `folder` with mode 0700 when missing (its parent with default permissions), or
    /// checks an existing one: a plain directory (lstat, so a symlink is refused), owned by
    /// `uid`, mode exactly 0700 (all 12 permission bits). Returns nil when the folder is ready,
    /// else what is wrong.
    ///
    /// The mode is set only on a folder this call's own mkdir made. When mkdir finds the folder
    /// already there (another process won the race), only the read-only checks run, so a folder
    /// a racer made with the wrong mode is refused, never repaired.
    ///
    /// `uid` is injectable so tests can check the owner refusal without a second account.
    /// `beforeCreate` runs just before mkdir, so a test can play the racer that creates it first.
    public static func ensure(_ folder: URL, uid: uid_t = getuid(),
                              beforeCreate: (() -> Void)? = nil) -> PrivateFolderProblem? {
        let path = folder.path
        var st = stat()
        if lstat(path, &st) != 0 {
            guard errno == ENOENT else { return .cannotCheck(errno) }
            // The parent's own errno is kept: a sandbox refusing it (EPERM) would otherwise turn
            // into ENOENT from the mkdir below, and lose the "run it in your own terminal" hint
            // (PR #327 review).
            if let code = makeParents(folder.deletingLastPathComponent().path) { return .cannotCreate(code) }
            beforeCreate?()
            if mkdir(path, 0o700) == 0 {
                // mkdir's mode is filtered by the umask, so set it again. Through a descriptor
                // opened with O_NOFOLLOW, so a symlink swapped in at the path is never chmodded.
                let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
                guard fd >= 0 else { return .cannotCheck(errno) }
                defer { close(fd) }
                guard fstat(fd, &st) == 0 else { return .cannotCheck(errno) }
                if (st.st_mode & S_IFMT) == S_IFDIR, st.st_uid == uid {
                    fchmod(fd, 0o700)
                    guard fstat(fd, &st) == 0 else { return .cannotCheck(errno) }
                }
            } else {
                guard errno == EEXIST else { return .cannotCreate(errno) }
                guard lstat(path, &st) == 0 else { return .cannotCheck(errno) }
            }
        }
        guard (st.st_mode & S_IFMT) == S_IFDIR else { return .notADirectory }
        guard st.st_uid == uid else { return .notOwned }
        // Every permission bit, setuid, setgid and sticky included, so 1700 or 2700 is refused as
        // the hooks' `find -perm 700` (an exact match) refuses it (CHE-798 review).
        let mode = Int(st.st_mode & 0o7777)
        guard mode == 0o700 else { return .wrongMode(mode) }
        return nil
    }

    /// `mkdir -p` for `path` that returns the first real errno (nil when every folder is there or
    /// was made). A racer making one of them first (EEXIST) is fine; anything left wrong is
    /// caught by the checks that follow.
    static func makeParents(_ path: String) -> Int32? {
        var missing: [String] = []
        var p = path
        var st = stat()
        while !p.isEmpty, p != "/", lstat(p, &st) != 0 {
            guard errno == ENOENT else { return errno }
            missing.append(p)
            p = (p as NSString).deletingLastPathComponent
        }
        for d in missing.reversed() where mkdir(d, 0o777) != 0 {
            guard errno == EEXIST else { return errno }
        }
        return nil
    }
}

/// Where raw-pixel grants live (CHE-798): the one-shot entries `cheapshot allow` and
/// `cheapshot mask` write and the plugin Read hook (`plugin/hooks/cheapshot-read.sh`) spends. The
/// Codex view_image hook is not on main yet (PR #278); it moves to this folder in that change.
///
/// On disk:
///   <home>/grants/              mode 0700, owned by this user, never a symlink; <home> is
///                               $CHEAPSHOT_HOME when set and not empty, else
///                               ~/Library/Application Support/cheapshot (the ledger's folder)
///   <home>/grants/allow         the entries, one per line (format: Runner.writeAllowEntry)
///   <home>/grants/allow.lock    the CHE-799 lock (a directory; mkdir is atomic)
///   <home>/grants/allow.XXXXXX  a hook's rewrite of the file, renamed over it when done
///
/// Before CHE-798 the file was $TMPDIR/cheapshot-allow, which a sandboxed agent shell can write,
/// so a grant could be forged. Nothing reads that path any more.
public enum AllowGrants {
    public static let folderName = "grants"
    public static let fileName = "allow"

    /// `<home>/grants`. Reuses `Ledger.resolveURL`, so the ledger, the tickets folder and the
    /// grants folder can never disagree on what home is.
    public static func defaultFolder(environment: [String: String], home: String) -> URL {
        Ledger.resolveURL(environment: environment, home: home)
            .deletingLastPathComponent()
            .appendingPathComponent(folderName, isDirectory: true)
    }
}
