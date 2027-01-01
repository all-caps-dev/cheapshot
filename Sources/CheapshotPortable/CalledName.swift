import Foundation

/// The binary has two names: `cheapturn`, and `cheapshot` as a link to it. Hooks, MCP servers and
/// proxies that people already have call the second one and look for its name in what it prints:
/// `cheapshot: unknown option` on stderr, `cheapshot prompt-pixels` in the help. So when it is
/// called as `cheapshot` it prints that name there. Nothing else changes, and text read from an
/// image is never touched. See docs/adr/0001-rename-cheapshot-to-cheapturn.md.
public enum CalledName {
    static let new = "cheapturn"
    static let old = "cheapshot"

    /// Whether the program was started under its old name. `path` is argv[0], a path or a bare name.
    public static func isOld(_ path: String?) -> Bool {
        path?.split(separator: "/", omittingEmptySubsequences: true).last.map(String.init) == old
    }

    /// Stderr under the old name: only the program's own prefix at the start of a line.
    public static func message(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            for prefix in ["\(new): ", "try: \(new) "] where line.hasPrefix(prefix) {
                return prefix.replacingOccurrences(of: new, with: old) + line.dropFirst(prefix.count)
            }
            return String(line)
        }.joined(separator: "\n")
    }

    /// Stdout under the old name: the help text, known by its first line. Every other output holds
    /// a person's text or JSON, so it is returned as it is.
    public static func output(_ text: String, version: String) -> String {
        text.hasPrefix("\(new) \(version) - ") ? text.replacingOccurrences(of: new, with: old) : text
    }
}
