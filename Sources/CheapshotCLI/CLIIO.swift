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
    /// decodes a file (UTF-8, or UTF-16 with a byte order mark) and fails on bytes neither
    /// accepts, instead of `readStdin`'s UTF-8-only read, which turned UTF-16 into "". It throws
    /// on a read error (closed stdin, a directory on stdin), which the runner reports like
    /// undecodable bytes. Defaults to nil so existing tests and embedders keep handing in a String.
    public var readStdinData: (() throws -> Data)?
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

    public init(out: @escaping (String) -> Void, err: @escaping (String) -> Void,
                readStdin: @escaping () -> String, environment: [String: String], home: String,
                isInteractive: Bool = false, clipboard: ClipboardSource? = nil,
                readStdinData: (() throws -> Data)? = nil) {
        self.out = out; self.err = err; self.readStdin = readStdin; self.environment = environment; self.home = home
        self.readStdinData = readStdinData
        self.isInteractive = isInteractive
        self.clipboard = clipboard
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
              readStdinData: { try FileHandle.standardInput.readToEnd() ?? Data() })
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
