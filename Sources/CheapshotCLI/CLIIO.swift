import Foundation
import CheapshotCore

/// Everything the runner touches outside its arguments, so tests can capture output and
/// redirect the home directory and the environment.
public struct CLIIO {
    public var out: (String) -> Void
    public var err: (String) -> Void
    /// Assigning it after init clears `readStdinData`, so overriding it on a copy of `standard`
    /// still feeds the runner this String (didSet does not run during init). Order matters: to set
    /// both on a value, set `readStdin` first and `readStdinData` after, or the raw reader is dropped.
    public var readStdin: () -> String { didSet { readStdinData = nil } }
    /// Raw stdin bytes for `--text -` (CHE-357). When set, the runner decodes them the way it
    /// decodes a file (NUL-free UTF-8, or UTF-16 with a byte order mark) and fails on bytes neither
    /// accepts, instead of `readStdin`'s UTF-8-only read, which turned marked UTF-16 into "". A `readStdin`
    /// String holding a NUL is refused too (CHE-480). It throws
    /// on a read error (closed stdin, a directory on stdin), which the runner reports like
    /// undecodable bytes. Defaults to nil so existing tests and embedders keep handing in a String.
    public var readStdinData: (() throws -> Data)?
    /// At most the given number of stdin bytes, for `prompt-pixels`, which must not read an
    /// unbounded prompt into memory. nil means the runner falls back to `readStdinData`, then
    /// `readStdin`, and checks the size after (tests and embedders hand in a String).
    public var readStdinPrefix: ((Int) throws -> Data)?
    public var environment: [String: String]
    public var home: String
    /// True when stdin and stdout are both a terminal and this process is in that terminal's
    /// foreground process group. `cheapshot allow` needs it (#290 item 3): an agent's shell tool
    /// runs commands with no terminal, or in a background group, so `allow < /dev/tty` from the
    /// Bash tool is refused too. A speed bump, not a sandbox: anything running as the user can
    /// still fake a terminal (script(1)) or write the allow file. Defaults to false so a test or
    /// embedder has to opt in on purpose.
    public var isInteractive: Bool
    /// The clipboard `--clipboard` reads (NOV-155). nil means this platform has none the CLI can
    /// use, and the mode says so. Defaults to nil so a test or embedder never touches the real
    /// pasteboard by accident; only `standard` wires up the general pasteboard.
    public var clipboard: ClipboardSource?
    /// A stdout write that reports failure instead of raising, for commands that must finish their
    /// work when stdout is closed or a pipe reader has gone (`redact`, CHE-75 review). nil means
    /// "use `out`, which cannot fail" (test captures and embedders). `out` itself is unchanged:
    /// on the standard handles it still raises on a closed descriptor, as before.
    public var tryOut: ((String) -> Bool)?
    /// The same for stderr (`redact` runs with SIGPIPE ignored, so `2>&1 | head -1` must not
    /// raise either). nil means "use `err`". `err` itself is unchanged.
    public var tryErr: ((String) -> Bool)?

    /// One line typed at the terminal, for `cheapshot redaction off`. nil at end of input, and by
    /// default, so a test or embedder has to answer on purpose.
    public var readLine: () -> String?

    public init(out: @escaping (String) -> Void, err: @escaping (String) -> Void,
                readStdin: @escaping () -> String, environment: [String: String], home: String,
                isInteractive: Bool = false, clipboard: ClipboardSource? = nil,
                readStdinData: (() throws -> Data)? = nil,
                tryOut: ((String) -> Bool)? = nil, tryErr: ((String) -> Bool)? = nil,
                readStdinPrefix: ((Int) throws -> Data)? = nil,
                readLine: @escaping () -> String? = { nil }) {
        self.out = out; self.err = err; self.readStdin = readStdin; self.environment = environment; self.home = home
        self.readStdinData = readStdinData
        self.readStdinPrefix = readStdinPrefix
        self.isInteractive = isInteractive
        self.clipboard = clipboard
        self.tryOut = tryOut
        self.tryErr = tryErr
        self.readLine = readLine
    }

    /// Writes to stdout through `tryOut` when there is one, else through `out`. False means the
    /// bytes did not all go out.
    public func writeOut(_ s: String) -> Bool {
        guard let tryOut = tryOut else { out(s); return true }
        return tryOut(s)
    }

    /// Writes to stderr through `tryErr` when there is one, else through `err`. False means the
    /// bytes did not all go out.
    public func writeErr(_ s: String) -> Bool {
        guard let tryErr = tryErr else { err(s); return true }
        return tryErr(s)
    }

    /// A writer on a raw descriptor (stdout or stderr): write(2) in a loop, retrying EINTR. False on any
    /// error (EBADF for a closed descriptor, EPIPE when the reader has gone and SIGPIPE is
    /// ignored, ENOSPC). Never raises.
    public static func descriptorWriter(_ fd: Int32) -> (String) -> Bool {
        { s in
            let bytes = Array(s.utf8)
            var off = 0
            while off < bytes.count {
                let n = bytes[off...].withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
                if n < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                if n == 0 { return false }
                off += n
            }
            return true
        }
    }

    public static var standard: CLIIO {
        CLIIO(out: { FileHandle.standardOutput.write(Data($0.utf8)) },
              err: { FileHandle.standardError.write(Data($0.utf8)) },
              readStdin: { String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8) ?? "" },
              environment: ProcessInfo.processInfo.environment,
              home: NSHomeDirectory(),
              isInteractive: foregroundTerminal(),
              clipboard: standardClipboard(),
              // readToEnd throws on EBADF or EISDIR where readDataToEndOfFile raises an
              // Objective-C exception and aborts the process.
              readStdinData: { try FileHandle.standardInput.readToEnd() ?? Data() },
              tryOut: descriptorWriter(STDOUT_FILENO),
              tryErr: descriptorWriter(STDERR_FILENO),
              readStdinPrefix: { limit in
                  // read(upToCount:) returns nil or empty at end of input.
                  var data = Data()
                  while data.count < limit,
                        let chunk = try FileHandle.standardInput.read(upToCount: min(64 * 1024, limit - data.count)),
                        !chunk.isEmpty {
                      data.append(chunk)
                  }
                  return data
              },
              readLine: { Swift.readLine() })
    }

    /// The general pasteboard on macOS, nil elsewhere. Building the wrapper reads nothing:
    /// the pasteboard is only touched when a `--clipboard` run asks for it.
    static func standardClipboard() -> ClipboardSource? {
        #if os(macOS)
        return PasteboardClipboard(.general)
        #else
        return nil
        #endif
    }

    /// See ``isInteractive``.
    static func foregroundTerminal() -> Bool {
        guard isatty(STDIN_FILENO) == 1, isatty(STDOUT_FILENO) == 1 else { return false }
        let fg = tcgetpgrp(STDIN_FILENO)
        return fg != -1 && fg == getpgrp()
    }
}
