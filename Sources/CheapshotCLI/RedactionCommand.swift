// Swift. `cheapshot redaction [on|off]` (RedactionSwitch), and what every read says while it is off.
import Foundation
import CheapshotCore

extension CLI {
    /// The word a person types to confirm `cheapshot redaction off`.
    static let redactionConfirmWord = "off"

    static func runRedaction(_ action: Options.RedactionAction, io: CLIIO) -> Int32 {
        // With $CHEAPSHOT_HOME set, the switch covers only what uses that folder, so name it.
        let custom = io.environment["CHEAPSHOT_HOME"].flatMap { $0.isEmpty ? nil : $0 }
        let scope = custom.map { " (cheapshot folder \($0))" } ?? ""
        switch action {
        case .status:
            switch RedactionSwitch.state(environment: io.environment, home: io.home) {
            case .off(let since):
                io.out("redaction is OFF\(scope), since \(redactionTime(since)). To turn it on: cheapshot redaction on\n")
            case .on(let ignored):
                io.out("redaction is on\(scope)\n")
                if ignored {
                    let path = RedactionSwitch.url(environment: io.environment, home: io.home).path
                    io.err("cheapshot: ignored \(path): it is not in the form `cheapshot redaction off` writes\n")
                }
            }
            return 0
        case .on:
            do { try RedactionSwitch.turnOn(environment: io.environment, home: io.home) }
            catch { return redactionFailed(error, "redaction was not turned on", io) }
            io.out("redaction is on\(scope)\n")
            return 0
        case .off:
            // The same test as `allow`: a speed bump for an agent's shell, not a sandbox.
            guard io.isInteractive else {
                io.err("cheapshot: redaction off must be run by a person in a terminal (needs a foreground terminal on stdin and stdout)\n")
                return 2
            }
            if let since = RedactionSwitch.state(environment: io.environment, home: io.home).offSince {
                io.out("redaction is already OFF\(scope), since \(redactionTime(since)). To turn it on: cheapshot redaction on\n")
                return 0
            }
            io.out("""
            This turns redaction off for every cheapshot read \(custom.map { "that uses the cheapshot folder \($0)" } ?? "on this account"): the command line, plugins, MCP server, clipboard, paste and #pixels.
            Passwords, keys and personal details in an image will reach the AI agent as plain text, whatever your rules file says.
            #pixels and --clipboard-out will also show secrets in the picture.
            It stays off until you run: cheapshot redaction on
            Type \(redactionConfirmWord) to confirm: 
            """)
            guard io.readLine()?.trimmingCharacters(in: .whitespaces).lowercased() == redactionConfirmWord else {
                io.out("nothing changed; redaction is on\n")
                return 1
            }
            do { _ = try RedactionSwitch.turnOff(environment: io.environment, home: io.home) }
            catch { return redactionFailed(error, "redaction is still on", io) }
            io.out("redaction is OFF\(scope). To turn it on: cheapshot redaction on\n")
            return 0
        }
    }

    private static func redactionFailed(_ error: Error, _ outcome: String, _ io: CLIIO) -> Int32 {
        let problem = error as? RedactionSwitch.Problem
        let sandboxed = problem.map { $0.code == EPERM || $0.code == EACCES } ?? false
        let hint = sandboxed ? ". A sandboxed shell cannot change this; run it in your own terminal" : ""
        io.err("cheapshot: \(problem?.message ?? "\(error)"); \(outcome)\(hint)\n")
        return 1
    }

    /// Local time to the minute.
    static func redactionTime(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: date)
    }

    /// The stderr line for a run the switch left unredacted.
    static func redactionOffNotice(_ since: Date) -> String {
        "cheapshot: redaction is OFF (since \(redactionTime(since))): reads are not redacted. To turn it on: cheapshot redaction on\n"
    }

    static func isPromptPixels(_ command: Options.Command) -> Bool {
        if case .promptPixels = command { return true }
        return false
    }

    /// Whether the switch applies to `command`. `mask` and `redact` are explicit requests to hide
    /// things, and #originals lists what the masker would hide, so those three ignore it.
    static func switchApplies(to command: Options.Command) -> Bool {
        switch command {
        case .text, .video, .files, .newest, .cleanshot, .clipboard, .listRules, .promptPixels: return true
        case .help, .version, .ledger, .allow, .mask, .redeem, .promptOriginals, .promptOriginalsCopy,
             .notePassthrough, .redact, .redaction: return false
        }
    }
}
