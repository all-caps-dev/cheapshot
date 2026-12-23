// Swift. The one lasting switch that turns redaction off everywhere: `cheapshot redaction off`.
// The binary reads it on every run, so the CLI, the plugins, the MCP server and the proxies all
// follow it without a copy of this logic.
//
// On disk: <home>/grants/redaction-off, beside the allow file (AllowGrants), mode 0600 and sealed
// (Seal), holding one line: "cheapshot-redaction-off\t1\t<epoch seconds>\n". The folder gets the
// checks the allow file's folder gets.
//
// Fails closed: a record that is missing, unreadable, malformed, unsealed, a link, not this user's,
// or in a folder that fails its checks means redaction is ON. It is a speed bump, not a sandbox:
// anything running as the same user can write a record of its own.
import Foundation

public enum RedactionSwitch {
    public enum State: Equatable {
        /// Redaction runs. `ignored` is true when something sits at the record's path but is not a
        /// record in the form `cheapshot redaction off` writes, so it was not used.
        case on(ignored: Bool)
        case off(since: Date)

        /// When redaction was turned off, or nil while it is on.
        public var offSince: Date? {
            if case .off(let since) = self { return since }
            return nil
        }
    }

    /// Why the switch could not be moved: a sentence for a person, and the errno when there is one.
    public struct Problem: Error, Equatable {
        public let message: String
        public let code: Int32
    }

    public static let fileName = "redaction-off"
    static let magic = "cheapshot-redaction-off\t1\t"
    /// Longer than any record, so an oversized file is refused without being read in full.
    static let maxBytes = 128

    public static func url(environment: [String: String], home: String) -> URL {
        AllowGrants.defaultFolder(environment: environment, home: home).appendingPathComponent(fileName)
    }

    /// Reads the state. Creates and repairs nothing.
    public static func state(environment: [String: String], home: String) -> State {
        let url = Self.url(environment: environment, home: home)
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return .on(ignored: errno != ENOENT && errno != ENOTDIR) }
        guard homeIsAbsolute(environment), let since = record(at: url) else { return .on(ignored: true) }
        return .off(since: since)
    }

    /// Writes the record and reads it back. Returns when redaction was turned off; a switch that is
    /// already off keeps its first time.
    public static func turnOff(environment: [String: String], home: String, now: Date = Date()) throws -> Date {
        if let since = state(environment: environment, home: home).offSince { return since }
        guard homeIsAbsolute(environment) else {
            throw Problem(message: "CHEAPSHOT_HOME is not an absolute path", code: 0)
        }
        let url = Self.url(environment: environment, home: home)
        let folder = url.deletingLastPathComponent()
        if let problem = PrivateFolder.ensure(folder) {
            var code: Int32 = 0
            switch problem {
            case .cannotCreate(let e), .cannotCheck(let e): code = e
            default: break
            }
            throw Problem(message: "the folder \(folder.path) \(problem.message)", code: code)
        }
        // A temp file, sealed, then renamed, so a half-written record is never seen (as the allow file).
        let data = Data("\(magic)\(Int(now.timeIntervalSince1970))\n".utf8)
        var template = Array((url.path + ".XXXXXX").utf8CString)
        let fd = template.withUnsafeMutableBufferPointer { mkstemp($0.baseAddress!) }
        guard fd >= 0 else { throw failure("cannot write in \(folder.path)", errno) }
        let temp = template.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        let written = data.withUnsafeBytes { write(fd, $0.baseAddress, data.count) }
        let sealed = written == data.count ? Seal.set(fd: fd, data: data) : 0
        let closed = close(fd)
        guard written == data.count, closed == 0 else {
            unlink(temp)
            throw Problem(message: "short write in \(folder.path)", code: 0)
        }
        guard sealed == 0 else { unlink(temp); throw failure("cannot seal the record in \(folder.path)", sealed) }
        guard rename(temp, url.path) == 0 else {
            let code = errno
            unlink(temp)
            throw failure("cannot write \(url.path)", code)
        }
        // Read it back: a disk that keeps attributes as separate files holds no seal, so the record
        // would be ignored on every run.
        guard let since = record(at: url) else {
            unlink(url.path)
            throw Problem(message: "the disk holding \(folder.path) cannot keep the record's seal", code: 0)
        }
        return since
    }

    /// Removes the record, valid or not. Nothing there is already on.
    public static func turnOn(environment: [String: String], home: String) throws {
        guard homeIsAbsolute(environment) else {
            throw Problem(message: "CHEAPSHOT_HOME is not an absolute path", code: 0)
        }
        let url = Self.url(environment: environment, home: home)
        guard unlink(url.path) != 0 else { return }
        guard errno != ENOENT, errno != ENOTDIR else { return }
        throw failure("cannot remove \(url.path)", errno)
    }

    private static func failure(_ what: String, _ code: Int32) -> Problem {
        Problem(message: "\(what): \(String(cString: strerror(code)))", code: code)
    }

    /// A relative CHEAPSHOT_HOME names a different folder in every directory, so no record there counts.
    private static func homeIsAbsolute(_ environment: [String: String]) -> Bool {
        guard let h = environment["CHEAPSHOT_HOME"], !h.isEmpty else { return true }
        return h.hasPrefix("/")
    }

    /// The time in a valid record, or nil for anything else.
    private static func record(at url: URL) -> Date? {
        var dir = stat()
        guard lstat(url.deletingLastPathComponent().path, &dir) == 0, (dir.st_mode & S_IFMT) == S_IFDIR,
              dir.st_uid == getuid(), dir.st_mode & 0o7777 == 0o700 else { return nil }
        // O_NOFOLLOW refuses a link; O_NONBLOCK keeps a FIFO from hanging the open.
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_uid == getuid(),
              st.st_mode & 0o7777 == 0o600 else { return nil }
        var buffer = [UInt8](repeating: 0, count: maxBytes + 1)
        let n = read(fd, &buffer, buffer.count)
        guard n > 0, n <= maxBytes else { return nil }
        let data = Data(buffer[0..<n])
        guard Seal.matches(fd: fd, path: url.path, data: data),
              let text = String(data: data, encoding: .utf8), text.hasPrefix(magic), text.hasSuffix("\n"),
              let epoch = Int(text.dropFirst(magic.count).dropLast()), epoch > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(epoch))
    }
}
