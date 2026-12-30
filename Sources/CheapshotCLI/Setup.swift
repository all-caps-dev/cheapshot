// Swift. `cheapshot setup`: connects cheapshot to Claude Code, which `brew install` alone does not
// do. Until both plugins are in, a pasted screenshot still goes to Claude as a picture.
//
// It says what it will run, asks once, runs only what is missing, then reads the state back and
// says "Protected" or "Not protected yet: <why>". It changes nothing by hand: every change is a
// `claude plugin` command, so Claude Code owns the settings file. A second run finds nothing to do.
// Exit codes: 0 protected, 1 not protected yet, 2 usage.
import Foundation
import CheapshotCore

enum Setup {
    static let marketplace = "all-caps-dev"
    static let source = "all-caps-dev/cheapturn"
    /// The repository's name before the rename: marketplaces added then still show it.
    static let oldSource = "all-caps-dev/cheapshot"
    /// Each plugin and what it covers. Both are needed: one reads files, the other reads pastes.
    static let plugins = [
        (id: "cheapshot@all-caps-dev", covers: "image files Claude opens by path"),
        (id: "cheapshot-paste@all-caps-dev", covers: "screenshots you paste or drag"),
    ]
    /// The oldest Claude Code cheapshot-paste was hand-tested on (paste-plugin/README.md). The kind
    /// of plugin it is needs 2.1.287 (https://code.claude.com/docs/en/plugins/mods); nobody has
    /// tested a paste on anything older than this, so an older one is not called protected.
    static let minimumClaude = "2.1.346"
    /// cheapshot-paste before this sends the original image on `#pixels` (paste-plugin/README.md).
    static let minimumPaste = "0.1.3"

    /// What the outside world does for setup; tests pass stubs.
    struct Tools {
        /// The path of the `claude` command, or nil.
        var claudePath: () -> String?
        /// Runs `claude <arguments>`; exit code, and stdout with stderr after it.
        var claude: (_ path: String, _ arguments: [String]) -> (code: Int32, out: String, err: String)
        var warm: () throws -> Void
        /// One line typed by the person, nil at end of input.
        var answer: () -> String?
        /// A company's settings file for Claude Code (https://code.claude.com/docs/en/managed-settings).
        var managedSettings = "/Library/Application Support/ClaudeCode/managed-settings.json"
    }

    /// Why this Mac is not protected yet, in words for the person.
    struct NotYet: Error { let why: String }

    static func run(arguments: [String], io: CLIIO, tools: Tools? = nil) -> Int32 {
        guard arguments.isEmpty || arguments == ["--yes"] else {
            io.err("cheapturn: setup takes no arguments but --yes (do not ask first)\ntry: cheapturn --help\n")
            return 2
        }
        do {
            try connect(ask: arguments.isEmpty, io: io, tools: tools ?? .live(io))
            return 0
        } catch let e as NotYet {
            io.err("\nNot protected yet: \(e.why)\n")
        } catch {
            io.err("\nNot protected yet: \(error)\n")
        }
        return 1
    }

    private static func connect(ask: Bool, io: CLIIO, tools: Tools) throws {
        guard let path = tools.claudePath() else {
            throw NotYet(why: """
                the `claude` command is not on this Mac, so nothing was changed.
                Terminal: install Claude Code (https://code.claude.com/docs/en/setup), then run `cheapturn setup` again.
                Only the desktop app: add the plugins inside it, https://docs.cheapturn.app/install/
                Another app, such as Cursor or Codex: https://docs.cheapturn.app/mcp/
                """)
        }
        let claude = { (arguments: [String]) in tools.claude(path, arguments) }
        try checkVersion(claude(["--version"]).out)

        let row = try list(claude, ["plugin", "marketplace", "list", "--json"]).first { $0["name"] as? String == marketplace }
        let known = row != nil
        // Another repository under the same name would install someone else's plugins.
        if let repo = row?["repo"] as? String, ![source, oldSource].contains(repo.lowercased()) {
            throw NotYet(why: "Claude Code's \"\(marketplace)\" marketplace comes from \(repo), not \(source). Nothing was changed.\nRun `claude plugin marketplace remove \(marketplace)`, then `cheapturn setup` again.")
        }
        if known, row?["repo"] == nil {
            io.out("Note: the \"\(marketplace)\" marketplace was not added from GitHub by name, so setup cannot check that it is \(source).\n")
        }
        let missing = try notInstalled(claude)
        var steps: [[String]] = []
        if !known { steps.append(["plugin", "marketplace", "add", source]) }
        // A marketplace added long ago may not list cheapshot-paste yet, so refresh it first.
        else if !missing.isEmpty { steps.append(["plugin", "marketplace", "update", marketplace]) }
        // `install` also turns on a plugin that is installed but off.
        steps += missing.map { ["plugin", "install", $0.id, "--scope", "user"] }

        if steps.isEmpty {
            io.out("Both plugins are already in Claude Code. Nothing to change.\n")
        } else {
            io.out("cheapturn setup connects cheapturn to Claude Code and the Claude desktop app's Code tab.\nIt will run:\n")
            for step in steps { io.out("  claude \(step.joined(separator: " "))\n") }
            for plugin in missing { io.out("\(plugin.id) covers \(plugin.covers).\n") }
            io.out("These are user settings, for every project. No other setting changes.\n")
            if ask { try confirm(io, tools) }
            for step in steps {
                io.out("Running claude \(step.joined(separator: " "))\n")
                let result = claude(step)
                guard result.code == 0 else {
                    throw NotYet(why: "`claude \(step.joined(separator: " "))` failed:\n\(reason(result))\nFix that, then run `cheapturn setup` again.")
                }
            }
        }

        io.out("Checking this Mac's text reader. The first time can take a minute.\n")
        // A cold Vision start can fail straight away and pass on the next try (CHE-364).
        do { try tools.warm() } catch {
            do { try tools.warm() } catch {
                throw NotYet(why: "the text reader did not start: \(error)\nRun `cheapturn setup` again.")
            }
        }

        // Read the state back instead of trusting the exit codes above.
        let still = try notInstalled(claude).map(\.id)
        guard still.isEmpty else {
            throw NotYet(why: "Claude Code does not list \(still.joined(separator: " or ")) as on.\nLook at `claude plugin list`, then run `cheapturn setup` again.")
        }
        try checkPasteVersion(claude)
        try checkSwitches(io, managed: tools.managedSettings)
        // Never a bare "Protected" while a setting lets some pasted pictures through.
        var result = "Protected: in new Claude Code sessions, Claude gets a screenshot's words, with secrets hidden, not the picture."
        if let file = openPasteLevel(io) {
            result = """
                Protected, except for some pastes: in new Claude Code sessions, Claude gets a screenshot's words, with secrets hidden.
                \(file) is set to 00, so a picture pasted beside a document, or one with no words in it, still goes to Claude as a picture. Put 01 in that file to stop that.
                """
        }
        io.out("""

            \(result)

            Now restart Claude. Sessions already open are not protected.
              Terminal: start a new session with `claude`.
              Desktop app: quit with Command-Q, reopen it, and start a new session in the Code tab.
            To check, copy a screenshot with nothing private in it (Control-Shift-Command-4) and
            paste it in each app you use. In Terminal, paste with Control-V, not Command-V.
            A line such as "cheapturn -63% (198→72 tok), 0 secrets" under your message means it works.
            On a work Mac, do this check first: company settings can stop the plugins, and setup
            cannot see all of them. No cheapturn line under your message means not protected.

            Still not protected: the desktop app's Chat tab, claude.ai, the mobile app, a PDF you
            attach as a file, pictures other tools take, and any project whose own settings turn
            off these plugins or all hooks.
            Redaction can miss things. Check what you share.

            """)
    }

    private static func confirm(_ io: CLIIO, _ tools: Tools) throws {
        guard io.isInteractive else {
            throw NotYet(why: "nothing was changed, because there is no terminal to ask in.\nTo go ahead, run `cheapturn setup --yes`.")
        }
        io.out("Go ahead? [Y/n] ")
        let answer = tools.answer()?.trimmingCharacters(in: .whitespaces).lowercased()
        guard let answer = answer, ["", "y", "yes"].contains(answer) else {
            throw NotYet(why: "nothing was changed. Run `cheapturn setup` when you are ready.")
        }
    }

    // MARK: - Checks

    /// `claude --version` prints "2.1.357 (Claude Code)".
    private static func checkVersion(_ printed: String) throws {
        let version = String(printed.prefix { $0.isNumber || $0 == "." })
        guard !version.isEmpty, version.compare(minimumClaude, options: .numeric) != .orderedAscending else {
            throw NotYet(why: "cheapturn needs Claude Code \(minimumClaude) or later, and this Mac has \(version.isEmpty ? "an unknown version" : version). Nothing was changed.\nRun `claude update`, then `cheapturn setup` again.")
        }
    }

    /// The plugins that are not both installed and on for the whole account. A plugin installed for
    /// one project only does not count: pastes in any other project would still go as pictures.
    private static func notInstalled(_ claude: ([String]) -> (code: Int32, out: String, err: String)) throws -> [(id: String, covers: String)] {
        let installed = try list(claude, ["plugin", "list", "--json"])
        return plugins.filter { plugin in
            !installed.contains {
                $0["id"] as? String == plugin.id && $0["enabled"] as? Bool == true
                    && ["user", "managed"].contains($0["scope"] as? String)
            }
        }
    }

    private static func list(_ claude: ([String]) -> (code: Int32, out: String, err: String), _ arguments: [String]) throws -> [[String: Any]] {
        let result = claude(arguments)
        guard result.code == 0, let rows = try? JSONSerialization.jsonObject(with: Data(result.out.utf8)) as? [[String: Any]] else {
            throw NotYet(why: "could not read `claude \(arguments.joined(separator: " "))`: \(reason(result))")
        }
        return rows
    }

    /// An older cheapshot-paste is installed and on, but its `#pixels` sends the original image.
    private static func checkPasteVersion(_ claude: ([String]) -> (code: Int32, out: String, err: String)) throws {
        let paste = plugins[1].id
        let row = try list(claude, ["plugin", "list", "--json"]).first {
            $0["id"] as? String == paste && ["user", "managed"].contains($0["scope"] as? String)
        }
        let version = row?["version"] as? String ?? "of an unknown version"
        guard version.first?.isNumber == true, version.compare(minimumPaste, options: .numeric) != .orderedAscending else {
            throw NotYet(why: "cheapshot-paste \(version) is installed, and before \(minimumPaste) `#pixels` sends the original image.\nRun these, then `cheapturn setup` again:\n  claude plugin marketplace update \(marketplace)\n  claude plugin update \(paste)")
        }
    }

    /// Four switches leave the plugins installed and pictures or secrets uncovered. Read only, never changed:
    /// whoever set one did it on purpose.
    private static func checkSwitches(_ io: CLIIO, managed: String) throws {
        let folder = io.environment["CLAUDE_CONFIG_DIR"].flatMap { $0.isEmpty ? nil : $0 } ?? io.home + "/.claude"
        // This account's settings, then a company's, which win.
        var env: [String: Any] = [:], homeFile = ""
        for file in [folder + "/settings.json", managed] {
            let settings = FileManager.default.contents(atPath: file)
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            if settings["disableAllHooks"] as? Bool == true {
                throw NotYet(why: "\"disableAllHooks\" is true in \(file), which stops both plugins.\nRemove it, then run `cheapturn setup` again.")
            }
            // Claude Code honors this one in company settings only.
            if file == managed, settings["allowManagedHooksOnly"] as? Bool == true {
                throw NotYet(why: "\"allowManagedHooksOnly\" is true in \(file), which can stop both plugins.\nAsk whoever manages this Mac to allow them, then run `cheapturn setup` again.")
            }
            let own = settings["env"] as? [String: Any] ?? [:]
            if own["CHEAPSHOT_HOME"] != nil { homeFile = file }
            env.merge(own) { $1 }
        }
        let inSettings = env["CHEAPSHOT_PASSTHROUGH"].map { "\($0)" }
        if inSettings == "1" || io.environment["CHEAPSHOT_PASSTHROUGH"] == "1" {
            throw NotYet(why: "CHEAPSHOT_PASSTHROUGH=1 is set, which lets original images through.\nUnset it, then run `cheapturn setup` again.")
        }
        // Claude's reads use the CHEAPSHOT_HOME in its settings. With none there, the terminal passes on
        // this shell's and the desktop app, started from the Dock, uses the default folder. Check each.
        let shellHome = io.environment["CHEAPSHOT_HOME"].flatMap { $0.isEmpty ? nil : $0 }
        let claudeHome = env["CHEAPSHOT_HOME"] as? String
        var environments = [(io.environment, "Run `cheapturn redaction on`" + (shellHome.map { " with CHEAPSHOT_HOME set to \($0)" } ?? ""))]
        if let home = claudeHome, home != shellHome {
            environments.append((io.environment.merging(["CHEAPSHOT_HOME": home]) { $1 },
                                 "Run `cheapturn redaction on` with CHEAPSHOT_HOME set to \(home), as in \(homeFile)"))
        } else if claudeHome == nil, shellHome != nil {
            environments.append((io.environment.filter { $0.key != "CHEAPSHOT_HOME" },
                                 "Run `env -u CHEAPSHOT_HOME cheapturn redaction on`, for the desktop app"))
        }
        for (environment, fix) in environments {
            switch RedactionSwitch.state(environment: environment, home: io.home) {
            case .on(ignored: false): break
            case .off:
                throw NotYet(why: "`cheapturn redaction off` is in force, so secrets are not hidden.\n\(fix), then `cheapturn setup` again.")
            // A record the binary cannot use leaves redaction on, but setup promises nothing it cannot read.
            case .on(ignored: true):
                throw NotYet(why: "the saved redaction switch at \(RedactionSwitch.url(environment: environment, home: io.home).path) cannot be read.\n\(fix), then `cheapturn setup` again.")
            }
        }
    }

    /// The paste level file when it holds 00, the one level where cheapshot-paste sends some pictures
    /// as they are (paste-plugin/README.md, "Levels"). The person chose it, so setup says so and goes on.
    private static func openPasteLevel(_ io: CLIIO) -> String? {
        let file = io.home + "/.config/cheapshot/paste-mode"
        guard let data = FileManager.default.contents(atPath: file) else { return nil }
        let level = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return ["0", "00"].contains(level) ? file : nil
    }

    /// What a failed command said: its stderr, else its stdout, else only the exit code.
    private static func reason(_ result: (code: Int32, out: String, err: String)) -> String {
        [result.err, result.out].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? "exit \(result.code)"
    }
}

extension Setup.Tools {
    static func live(_ io: CLIIO) -> Setup.Tools {
        Setup.Tools(
            claudePath: {
                // PATH, then where Claude Code's own installer and Homebrew put it: a new install
                // may not be on this shell's PATH yet.
                let path = (io.environment["PATH"] ?? "").split(separator: ":").map(String.init)
                return (path + [io.home + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"])
                    .map { $0 + "/claude" }
                    .first { FileManager.default.isExecutableFile(atPath: $0) }
            },
            claude: { run($0, $1, in: io.home) },
            warm: { try WarmUp.run() },
            answer: {
                // A Return pressed while Homebrew was still working is not an answer.
                tcflush(STDIN_FILENO, TCIFLUSH)
                return readLine()
            }
        )
    }

    /// Runs one command to its end. It starts in the home folder, so the project the person happens
    /// to be in cannot change what `claude plugin list` reports.
    private static func run(_ path: String, _ arguments: [String], in home: String) -> (code: Int32, out: String, err: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.currentDirectoryURL = URL(fileURLWithPath: home)
        process.standardInput = FileHandle.nullDevice
        // stderr goes to a file: two pipes read one after the other can block each other when full.
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("cheapshot-setup-\(UUID().uuidString)")
        _ = FileManager.default.createFile(atPath: log.path, contents: nil, attributes: [.posixPermissions: 0o600])
        defer { try? FileManager.default.removeItem(at: log) }
        let out = Pipe()
        process.standardOutput = out
        process.standardError = (try? FileHandle(forWritingTo: log)) ?? FileHandle.nullDevice
        do { try process.run() } catch { return (127, "", error.localizedDescription) }
        let printed = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let errors = (try? Data(contentsOf: log)) ?? Data()
        return (process.terminationStatus, String(decoding: printed, as: UTF8.self), String(decoding: errors, as: UTF8.self))
    }
}
