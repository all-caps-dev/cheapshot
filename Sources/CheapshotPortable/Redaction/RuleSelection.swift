// Swift. Turns what a rules file says (RuleFileContents), a --preset override and the caller's
// toggle policy into the rules one run uses (NOV-156). The Redactor never sees a file or a
// preset name: it gets the resulting rule list from ``Redactor/init(selection:)``.
import Foundation

/// Whether a caller lets a rules file switch built-in rules off.
///
/// This is the switch for Ryan's open question Q5 ("May rules.json switch off built-in rules for
/// agent reads?"). Each answer is one value here, picked by the caller:
/// - A: agent reads (the hook, the MCP server) pass `--all-rules`, which is ``allRules``;
///   everything else uses ``honour``.
/// - B: every caller uses ``honour``.
/// - C: every caller uses `locked([.credentials])`.
public enum RuleTogglePolicy: Equatable, Sendable {
    /// Apply the file's preset and `disabled` list.
    case honour
    /// Ignore every toggle and preset: all built-in rules run. Custom rules still apply.
    case allRules
    /// Apply toggles, except that no built-in in these groups can be switched off.
    case locked(Set<RuleGroup>)
}

public struct RuleSelection {
    /// Enabled custom rules from the file, in file order. They run first, so they win.
    public let customRules: [Rule]
    /// The preset in force: the --preset override, else the file's, else `everything`.
    public let preset: String
    /// Built-in names switched off for this run, in catalog order. Empty on a default run.
    public let disabled: [String]

    /// Unknown top-level keys the default rules file ignored (``RuleFileContents/ignoredKeys``),
    /// carried under every policy: a misspelt `rules` loses the custom rules even with
    /// ``RuleTogglePolicy/allRules`` (CHE-486). Empty when there is none.
    public let ignoredKeys: [String]

    /// True when any built-in rule is off. A weakened run must say so (stderr, JSON, ledger).
    public var isWeakened: Bool { !disabled.isEmpty }

    /// True when the run must be marked (stderr, JSON, ledger): a built-in rule is off, or the
    /// rules file had a key that was ignored, so rules it meant to add may be missing (CHE-486).
    public var needsMark: Bool { isWeakened || !ignoredKeys.isEmpty }

    /// Built-in rules that are on but catch less because a rule they lean on is off, with the
    /// reason, in catalog order (``RuleCatalog/dependencies``). Empty when nothing is off.
    public var partial: [(name: String, lost: String)] {
        let off = Set(disabled)
        return RuleCatalog.dependencies
            .filter { off.contains($0.needs) && !off.contains($0.rule) }
            .map { (name: $0.rule, lost: $0.lost) }
    }

    /// ``partial`` keyed by rule name. Two dependencies on one rule join their reasons
    /// ("no MICR cue, no X") instead of trapping on a duplicate key.
    public var partialByName: [String: String] {
        Dictionary(partial.map { ($0.name, $0.lost) }, uniquingKeysWith: { "\($0), \($1)" })
    }

    /// The rules to run: custom rules first, then the built-ins that are on, in their order.
    public var rules: [Rule] {
        let off = Set(disabled)
        return customRules + Rule.builtin.filter { !off.contains($0.name) }
    }

    /// No file, no preset: every built-in rule. Today's default.
    public static let everything = RuleSelection(customRules: [], preset: RuleCatalog.defaultPreset, disabled: [])

    /// A preset name as a person reads it in a message: escaped to ASCII on one line by
    /// ``RuleFile/shown(_:)``, so a file-defined name with a newline or U+2028 cannot forge a
    /// second `cheapshot: ` line (CHE-861). Never used for a lookup, a stored name or JSON.
    public static func shownPreset(_ name: String) -> String {
        RuleFile.shown(name)
    }

    public struct PresetError: Error, Equatable, CustomStringConvertible {
        public let message: String
        public var description: String { message }
    }

    /// Resolves a selection.
    ///
    /// - `contents`: the parsed rules file, or nil when there is none (or the default file was
    ///   dropped with a warning).
    /// - `presetOverride`: `--preset`. It replaces the file's `preset`; the file's `disabled`
    ///   list still applies. A name that is neither built-in nor one of the file's presets
    ///   throws, for a named file and the default file alike (plan 4.4, last row). A built-in
    ///   name the default file also defined (``RuleFileContents/shadowedPresets``) runs
    ///   `everything`, never the built-in (CHE-492).
    /// - `policy`: see ``RuleTogglePolicy``. ``RuleTogglePolicy/allRules`` wins over every toggle
    ///   and preset. It does not hide a typo: an unknown `--preset` still throws under it, on
    ///   purpose, and the hook and MCP server never pass `--preset`.
    public static func resolve(_ contents: RuleFileContents?, presetOverride: String? = nil,
                               policy: RuleTogglePolicy = .honour) throws -> RuleSelection {
        let custom = contents?.customRules ?? []
        let userPresets = contents?.userPresets ?? [:]
        let ignored = contents?.ignoredKeys ?? []

        var presetName = contents?.preset ?? RuleCatalog.defaultPreset
        if let o = presetOverride {
            let lower = o.lowercased()
            guard RuleCatalog.preset(named: lower) != nil || userPresets[lower] != nil else {
                // Built-in names are fixed; user names come from the file, so each is escaped to
                // one ASCII line before it is listed, and so is the argument (CHE-861).
                let known = RuleCatalog.presets.map(\.name) + userPresets.keys.sorted().map(shownPreset)
                throw PresetError(message: "--preset: unknown preset \"\(shownPreset(o))\" (known: \(known.joined(separator: ", ")))")
            }
            presetName = lower
            // CHE-492 (review of PR #309): the default file defined its own preset under this
            // built-in name, and that definition was dropped. Neither reading is safe to pick:
            // the built-in can keep fewer rules on than the file's version. Run `everything`, as
            // the file's own `preset` key does (RuleFile.parseContents); the caller warns.
            if RuleSelection.overrideIsShadowed(lower, in: contents) { presetName = RuleCatalog.defaultPreset }
        }

        if policy == .allRules {
            return RuleSelection(customRules: custom, preset: RuleCatalog.defaultPreset, disabled: [], ignoredKeys: ignored)
        }

        // A built-in preset name always means the built-in preset: the parser refuses a user
        // preset that shadows one, and this lookup order makes sure of it.
        var off = RuleCatalog.preset(named: presetName)?.disabled ?? userPresets[presetName] ?? []
        off.formUnion(contents?.disabled ?? [])
        if case .locked(let groups) = policy {
            off.subtract(groups.flatMap { RuleCatalog.names(in: $0) })
        }
        // Only real built-in names, in catalog order, so output is stable.
        let disabled = RuleCatalog.names.filter { off.contains($0) }
        return RuleSelection(customRules: custom, preset: presetName, disabled: disabled, ignoredKeys: ignored)
    }

    /// True when `presetOverride` (any case) names a built-in preset the default rules file also
    /// defined (``RuleFileContents/shadowedPresets``), so ``resolve(_:presetOverride:policy:)``
    /// runs `everything` instead. `everything` itself is never shadowed in effect: it is already
    /// every rule. Callers use this to warn.
    public static func overrideIsShadowed(_ presetOverride: String, in contents: RuleFileContents?) -> Bool {
        let lower = presetOverride.lowercased()
        return lower != RuleCatalog.defaultPreset && (contents?.shadowedPresets.contains(lower) ?? false)
    }

    public init(customRules: [Rule], preset: String, disabled: [String], ignoredKeys: [String] = []) {
        self.customRules = customRules; self.preset = preset; self.disabled = disabled
        self.ignoredKeys = ignoredKeys
    }
}

extension Redactor {
    /// The redactor for a resolved selection: custom rules first, then the built-ins left on.
    public init(selection: RuleSelection) {
        self.init(rules: selection.rules)
    }
}
