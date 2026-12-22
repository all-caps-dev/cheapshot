// Swift. The seal on cheapshot's approval files: the allow file and the `#pixels` tickets here,
// and the prompt hook's batch file (plugin/hooks/pixels-batch.pl). The seal is the SHA-256 of the
// file's bytes, kept in an extended attribute that cheapshot sets when it writes the file. A
// reader reads the bytes once, compares their hash with the seal, and uses only those bytes. A
// file with no seal, or changed since it was sealed, holds no approval.
//
// The seal is not a secret and not a sandbox: see "Masked images" in the docs' redaction page.
//
// Lives in CheapshotCore (Apple only), not CheapshotPortable: it needs CryptoKit and Darwin's
// xattr calls.
import Foundation
import CryptoKit

public enum Seal {
    /// The attribute's name. The plugin hooks (cheapshot-read.sh, pixels-batch.pl and the Codex
    /// cheapshot-view-image.sh) use the same name and value.
    public static let attribute = "dev.all-caps.cheapshot.seal"

    /// The seal for `data`: its SHA-256 in lowercase hex.
    public static func value(for data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Seals the open file `fd`, whose bytes are `data`. Returns 0, or the errno. Set on the
    /// temp file before its rename, so the file is never seen without its seal.
    public static func set(fd: Int32, data: Data) -> Int32 {
        let v = Array(value(for: data).utf8)
        return fsetxattr(fd, attribute, v, v.count, 0, 0) == 0 ? 0 : errno
    }

    /// Whether a "._name" file sits beside `path`, or that cannot be ruled out: the disk then keeps
    /// attributes as ordinary files (exFAT, FAT, some network disks), so nothing can be sealed there.
    public static func hasSidecar(_ path: String) -> Bool {
        let url = URL(fileURLWithPath: path)
        var st = stat()
        return lstat(url.deletingLastPathComponent().path + "/._" + url.lastPathComponent, &st) == 0 || errno != ENOENT
    }

    /// Whether the open file `fd` carries the seal for `data`, the bytes just read from it.
    /// `path` is the name it was opened by: a "._name" file beside it means the disk keeps
    /// attributes as ordinary files, so the seal says nothing there and is refused.
    public static func matches(fd: Int32, path: String, data: Data) -> Bool {
        guard !hasSidecar(path) else { return false }
        let want = Array(value(for: data).utf8)
        // One byte more than a seal, so a longer value reads as a different length or ERANGE.
        var got = [UInt8](repeating: 0, count: want.count + 1)
        let n = fgetxattr(fd, attribute, &got, got.count, 0, 0)
        return n == want.count && Array(got[0..<want.count]) == want
    }
}
