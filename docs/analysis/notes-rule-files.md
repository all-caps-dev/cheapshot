# Rule files: loading, selecting, catalog

Read-only analysis of `Sources/CheapshotPortable/Redaction/RuleFile.swift`,
`Sources/CheapshotPortable/Redaction/RuleSelection.swift` and
`Sources/CheapshotPortable/Redaction/RuleCatalog.swift`, written for CHE-756 at origin/main
`df614ee7`; line cites are anchored at this branch's base
`2fa5326`, where no cited file differs. No source file changed. Every claim below cites a file and line in the tree, and names
the test that pins it or says "no test". The branch-level gap list for these files lives in
[docs/analysis/test-gaps-redaction-core.md](test-gaps-redaction-core.md); this note explains the
flow end to end.

## Summary

Three files decide which rules a run uses. `RuleFile` turns bytes on disk into plain data
(`RuleFileContents`), `RuleCatalog` is the fixed list of built-in names, groups, presets and the
one dependency, and `RuleSelection` merges the file, a `--preset` override and the caller's toggle
policy into the rule list a `Redactor` gets. The `Redactor` never sees a file or a preset name
(`Sources/CheapshotPortable/Redaction/RuleSelection.swift:1-3`).

Two file forms exist. Version 1 is the original JSON array of `{name, pattern, caseInsensitive}`
and is read by `parse` (`Sources/CheapshotPortable/Redaction/RuleFile.swift:49-54`). Version 2
(NOV-156) is an object with `version`, `preset`, `disabled`, `presets` and `rules`
(`Sources/CheapshotPortable/Redaction/RuleFile.swift:6-9`, keys listed in order at `:166`), and is
read by `parseContents` (`:75-161`), which accepts either form. The highest understood version is 2
(`Sources/CheapshotPortable/Redaction/RuleFile.swift:21`, `currentVersion`).

The failure direction is toward more built-in rules, not always more redaction: for a named file
(`--rules`, `$CHEAPSHOT_RULES`) every problem throws, and for the default `rules.json` most
problems only warn and the run keeps more built-in rules (`Sources/CheapshotPortable/Redaction/RuleFile.swift:61-74`, table;
`Sources/CheapshotCore/Pipeline/Pipeline.swift:58-74`). But a default file that throws (not
JSON, wrong shape, a bad custom rule, a version out of range) is replaced by no file at all
(`Sources/CheapshotCore/Pipeline/Pipeline.swift:66-70`, so `RuleSelection.swift:75` sees no custom
rules), and a misspelt `rules` key is warned about and ignored
(`Sources/CheapshotPortable/Redaction/RuleFile.swift:70`, `:123-129`): either way every custom
rule in the file, valid ones included, is dropped. The source's own comments claim "always
toward more redaction" (`RuleFile.swift:61`, `Pipeline.swift:53`); open question 7 raises it.
When the file loads, custom rules run first, so they win overlaps
(`Sources/CheapshotPortable/Redaction/RuleSelection.swift:50-53`).

Callers pick one of three toggle policies (`Sources/CheapshotPortable/Redaction/RuleSelection.swift:14-21`):
a person's own runs use `.honour` (`Sources/CheapshotCLI/Runner.swift:104`), the Read hook and the
MCP server send `--all-rules`, which is `.allRules`
(`Sources/CheapshotCLI/Runner.swift:109-113`, `plugin/hooks/cheapshot-read.sh:916-938`), and
`mask` is always `.allRules` (`Sources/CheapshotCLI/Runner.swift:111`).

TLDR: a rules file is parsed into data by `RuleFile`, names and presets come from the fixed
`RuleCatalog`, and `RuleSelection.resolve` merges the two with `--preset` and the policy into the
rule list; the file's toggles apply to built-ins only, and custom rules run whenever the file loads (a broken
default file drops them).

## Loading a rules file

### Entry points

`load(_:)` reads a file and parses it as the version 1 array
(`Sources/CheapshotPortable/Redaction/RuleFile.swift:44-46`). The success path has no direct test
(test-gaps note: reached indirectly through
`Tests/CheapshotCLITests/LegacyCLI.swift:81`); the missing-file error is pinned by
`Tests/CheapshotPortableTests/RuleFileTests.swift:44-46`, and its exact text by
`Tests/CheapshotPortableTests/RuleFileErrorTextTests.swift:130-142`.

`parse(_:)` is the version 1 array reader, and it rejects any object, even a valid version 2 one
(`Sources/CheapshotPortable/Redaction/RuleFile.swift:48-54`), pinned by
`Tests/CheapshotPortableTests/RuleFileTests.swift:40-42` and
`Tests/CheapshotPortableTests/RuleFileV2Tests.swift:32-34`.

`loadContents(_:strict:warn:)` reads either form from disk
(`Sources/CheapshotPortable/Redaction/RuleFile.swift:56-59`); no test in `RuleFileTests` uses it.
`Tests/CheapshotPortableTests/GoldenRulesTests.swift:57-59` does, strict, for every
`Golden/rules/` case, `Tests/CheapshotPortableTests/RuleFileV2Tests.swift:179-181` pins its
missing-file error, and `Tests/CheapshotCoreTests/PipelineTests.swift:329` reads a file through it
via `Pipeline.redactor`.

### Version 1 array behaviour

Names are uppercased, must be plain ASCII letters/digits/`_`/`-`, and must be unique
(`Sources/CheapshotPortable/Redaction/RuleFile.swift:176-188`). Precisely:

- uppercase and plain-name check: `Sources/CheapshotPortable/Redaction/RuleFile.swift:182-185`,
  pinned by `Tests/CheapshotPortableTests/RuleFileTests.swift:5-12` (names `TICKET`, `HOST`) and
  `:23-31` (bad names `a]b`, `my rule`, ``, `x[y`, `über` all throw).
- duplicate names throw: `Sources/CheapshotPortable/Redaction/RuleFile.swift:186-188`, pinned by
  `Tests/CheapshotPortableTests/RuleFileTests.swift:33-38`.
- `caseInsensitive` defaults to true when absent:
  `Sources/CheapshotPortable/Redaction/RuleFile.swift:189`, pinned by
  `Tests/CheapshotPortableTests/RuleFileTests.swift:9-10` (first rule `[.caseInsensitive]`, second
  `[]`).
- every pattern is compiled and a bad one throws naming the rule:
  `Sources/CheapshotPortable/Redaction/RuleFile.swift:190-191`, pinned by
  `Tests/CheapshotPortableTests/RuleFileTests.swift:14-19` and the exact text at
  `Tests/CheapshotPortableTests/RuleFileErrorTextTests.swift:97-104`.
- through `parse`, `enabled` is ignored (`honourEnabled: false` at
  `Sources/CheapshotPortable/Redaction/RuleFile.swift:53`, field at `:26-29`), as are all unknown
  keys; pinned by `Tests/CheapshotPortableTests/RuleFileV2Tests.swift:16-30`.

### Version 2 object, and the failure table

`parseContents` first sniffs the top level with `JSONSerialization`: not JSON or a non-object,
non-array shape falls back to the version 1 parser so the old error text survives, and an array
becomes version 1 contents with no preset and nothing disabled
(`Sources/CheapshotPortable/Redaction/RuleFile.swift:75-86`). Pinned by
`Tests/CheapshotPortableTests/RuleFileV2Tests.swift:73-79` (throws for both modes) and `:16-30`
(array form identical through both readers).

Then the object decodes (`Sources/CheapshotPortable/Redaction/RuleFile.swift:88-90`; malformed
text pinned at `Tests/CheapshotPortableTests/RuleFileErrorTextTests.swift:144-156`, prefix
`rules file object is malformed: `), and `version` is checked: absent means 2
(`:92`, pinned by `Tests/CheapshotPortableTests/RuleFileV2Tests.swift:55-64`, empty object reads
as version 2), below 2 throws for both modes (`:95-97`,
`Tests/CheapshotPortableTests/RuleFileV2Tests.swift:162-167`, text at
`Tests/CheapshotPortableTests/RuleFileErrorTextTests.swift:114-120`), above 2 throws for both
(`:98-100`, `Tests/CheapshotPortableTests/RuleFileV2Tests.swift:81-88`, text at
`Tests/CheapshotPortableTests/RuleFileErrorTextTests.swift:122-128`).

The strict/non-strict split is one helper, `soft`
(`Sources/CheapshotPortable/Redaction/RuleFile.swift:102-108`): strict (a named file) throws with
the `rules file: ` prefix the Read hook's broken-rules grep needs
(`plugin/hooks/cheapshot-read.sh`, pattern pinned by
`Tests/CheapshotPortableTests/RuleFileErrorTextTests.swift:21`, `:34-47`); non-strict (the default
file) only warns and says what the run does instead. Each row of the table at
`Sources/CheapshotPortable/Redaction/RuleFile.swift:61-74` has a test:

- unknown preset: throws strict, warns and falls back to `everything`, rest of the file still
  applies (`:146-155`) - `Tests/CheapshotPortableTests/RuleFileV2Tests.swift:91-99`.
- unknown name in `disabled`: throws strict, warns and ignores it (`:111-121`, `:157`) -
  `Tests/CheapshotPortableTests/RuleFileV2Tests.swift:101-108`. `disabled` holds built-in names
  only, so a custom rule's name is unknown there (`:110-121`;
  `Tests/CheapshotPortableTests/RuleFileV2Tests.swift:110-117`).
- unknown name inside a user preset: same soft treatment per entry (`:133-143`) -
  `Tests/CheapshotPortableTests/RuleFileV2Tests.swift:119-125`.
- a user preset shadowing a built-in name: throws or warns, the file's version ignored
  (`:133-137`) - `Tests/CheapshotPortableTests/RuleFileV2Tests.swift:127-135`.
- a user preset defined twice: second ignored (`:139-141`) -
  `Tests/CheapshotPortableTests/RuleFileErrorTextTests.swift:169`.
- unknown top-level key: never silent, with a `did you mean` hint for a case slip
  (`:123-130`, `knownKeys` at `:166`) -
  `Tests/CheapshotPortableTests/RuleFileV2Tests.swift:139-159`.
- a bad custom rule inside an object: throws for both modes, and a rule with `enabled: false` is
  still validated before being skipped (`:158`, `:175-196`) -
  `Tests/CheapshotPortableTests/RuleFileV2Tests.swift:169-177`, text at
  `Tests/CheapshotPortableTests/RuleFileErrorTextTests.swift:107-112`.

The full happy-path object (lowercased preset, group expansion, `enabled: false` skipping) is
pinned by `Tests/CheapshotPortableTests/RuleFileV2Tests.swift:36-53`.

### What the load step returns

`RuleFileContents` is plain data: `version`, `customRules` in file order, lowercased `preset`
known to exist, `disabled` with groups expanded, and `userPresets` name to name-set
(`Sources/CheapshotPortable/Redaction/RuleFile.swift:213-233`). Nothing here builds a `Redactor`
(`:11-13`). Which source file is read is decided by `Pipeline.rulesSource`: explicit `--rules`
path, then `$CHEAPSHOT_RULES`, then `rules.json` beside the ledger, and only the first two are
"named" (`Sources/CheapshotCore/Pipeline/Pipeline.swift:26-34`; pinned by
`Tests/CheapshotCoreTests/PipelineTests.swift:306-322`). The default-file fallback in
`Pipeline.ruleSelection` (`Sources/CheapshotCore/Pipeline/Pipeline.swift:61-72`) is what
implements the lenient column of the table: a default file that cannot be read or parsed warns and
runs every built-in, while a named one throws. Both halves are pinned in
`Tests/CheapshotCoreTests/PipelineTests.swift:333-345` (a missing named file throws; a broken
default file warns `ignoring ...; using built-in rules only` and keeps every built-in). The
parse-level soft fallback for an unknown preset is pinned separately at
`Tests/CheapshotPortableTests/GoldenRulesTests.swift:138-145` (a dropped preset reads as
`everything`).

## Selecting rules

### The catalog first

`RuleCatalog` is the fixed reference the parser and selector read
(`Sources/CheapshotPortable/Redaction/RuleCatalog.swift`). The toggle unit is the rule name inside
the `[NAME]` placeholder, and a name with several patterns switches as one (`:5-6`).

- Four groups with person-facing labels: `credentials`, `personal`, `financial`, `network`
  (`:9-28`); sizes pinned by `Tests/CheapshotPortableTests/RuleCatalogTests.swift:23-28`
  (credentials 29, personal `EMAIL, PHONE, SSN`, financial `IBAN, ROUTING, CARD, BANK_ACCT`,
  network `IPV6, IPV4`).
- Exactly one entry per built-in name, in `Rule.builtin` first-appearance order, no duplicates
  (`:50-90`); pinned by `Tests/CheapshotPortableTests/RuleCatalogTests.swift:6-13`, and the
  one-line-description shape by `:15-21`.
- Two presets only, `everything` (default, switches nothing) and `secrets-only` (keeps exactly the
  credentials group) (`:92-99`, `defaultPreset` at `:110`); pinned by
  `Tests/CheapshotPortableTests/RuleCatalogTests.swift:30-38`.
- One dependency: `BANK_ACCT` leans on `ROUTING` for its MICR cue and is reported partial without
  it (`:101-107`); pinned by `Tests/CheapshotPortableTests/GoldenRulesTests.swift:107-120`.
- Lookups take the exact ASCII spelling in any case and nothing else, because full Unicode case
  folding would turn lookalikes into real names (`:115-126`, `isASCII` at `:147`); pinned by
  `Tests/CheapshotPortableTests/RuleCatalogTests.swift:49-66`.
- `resolve` maps one `disabled` item to names: a built-in name to itself, `group:<name>` to the
  group's names, anything else to nil (`:133-144`); pinned by
  `Tests/CheapshotPortableTests/RuleCatalogTests.swift:40-47`, and used from the parser at
  `Sources/CheapshotPortable/Redaction/RuleFile.swift:111-121`.

### Resolving a selection

`RuleSelection.resolve(contents:presetOverride:policy:)`
(`Sources/CheapshotPortable/Redaction/RuleSelection.swift:73-102`) runs in a fixed order:

1. Custom rules and the file's user presets are taken as-is (`:75-76`).
2. `--preset` replaces the file's preset; a name that is neither built-in nor one of the file's
   presets throws, and the throw is not hidden by `.allRules`
   (`Sources/CheapshotPortable/Redaction/RuleSelection.swift:78-86`); pinned by
   `Tests/CheapshotPortableTests/GoldenRulesTests.swift:129-134`.
3. `.allRules` returns early with every built-in on and `preset: "everything"`, custom rules kept
   (`Sources/CheapshotPortable/Redaction/RuleSelection.swift:88-90`); pinned by
   `Tests/CheapshotPortableTests/GoldenRulesTests.swift:69-75` (output equals a plain redactor
   with the file's custom rules).
4. A built-in preset name always means the built-in preset: the parser refused a shadowing user
   preset, and the lookup tries built-in first
   (`Sources/CheapshotPortable/Redaction/RuleSelection.swift:92-94`). The file's `disabled` list is
   then unioned on top (`:95`), and a full happy-path object through `Golden/rules/` fixtures is
   pinned by `Tests/CheapshotPortableTests/GoldenRulesTests.swift:49-67`.
5. `.locked(groups)` subtracts those groups' names from the off-set, so a locked group stays on
   while the rest of the file still applies (`:96-98`); pinned by
   `Tests/CheapshotPortableTests/GoldenRulesTests.swift:147-154` (Q5 answer C's shape; the CLI
   itself uses `.honour`/`.allRules`, `Sources/CheapshotCLI/Runner.swift:100-113`).
6. The off-set is filtered to real built-in names in catalog order, so output is stable
   (`Sources/CheapshotPortable/Redaction/RuleSelection.swift:99-101`);
   pinned by `Tests/CheapshotPortableTests/GoldenRulesTests.swift:122-127`.

### What the selection reports

- `rules` is custom rules first, then the built-ins that are on, in their order
  (`Sources/CheapshotPortable/Redaction/RuleSelection.swift:49-53`); the win-an-overlap order is
  pinned by `Tests/CheapshotPortableTests/GoldenRulesTests.swift:89-94`, and switching a built-in
  off never drops a custom rule that shares its name by `:96-103`.
- `isWeakened` is the one flag that says a run ran fewer built-ins
  (`:31-32`); the CLI turns it into a stderr notice plus a `RulesMark` for `--json` and the ledger
  (`Sources/CheapshotCLI/Runner.swift:85-98`), and an unweakened run's output is byte-identical to
  before (`Tests/CheapshotPortableTests/GoldenRulesTests.swift:19-47`).
- `partial` lists rules that are on but catch less, in catalog order, and `partialByName` joins
  reasons for duplicate keys instead of trapping
  (`Sources/CheapshotPortable/Redaction/RuleSelection.swift:34-47`); pinned together with the
  dependency by `Tests/CheapshotPortableTests/GoldenRulesTests.swift:107-120`, and consumed by
  `--list-rules` (`Sources/CheapshotCLI/Runner.swift:125-139`).
- `Redactor(selection:)` is the only bridge to the engine
  (`Sources/CheapshotPortable/Redaction/RuleSelection.swift:109-114`), used from both the CLI and
  `Pipeline.redactor` (`Sources/CheapshotCore/Pipeline/Pipeline.swift:45-47`).
- `RuleSelection.everything` is the no-file default (`:55-56`); pinned by
  `Tests/CheapshotPortableTests/GoldenRulesTests.swift:156-161`.

## Open questions

1. **A missing `version` key reads as 2.** `obj.version ?? currentVersion`
   (`Sources/CheapshotPortable/Redaction/RuleFile.swift:92`) means `{"preset":
   "secrets-only"}` is a valid version 2 file.
   `Tests/CheapshotPortableTests/RuleFileV2Tests.swift:66-69` pins that a preset-only object
   loads, and `:55-64` pins that `{}` reads as version 2 in both modes. The behaviour is settled;
   the open part is policy: should the absence itself warn under the non-strict column, so that a
   future version 3 never reads an unversioned file as 3?
2. **Groups are expanded at parse time, never kept as tokens.**
   `resolveList` (`Sources/CheapshotPortable/Redaction/RuleFile.swift:110-121`) turns
   `group:network` into `IPV6, IPV4` inside `RuleFileContents.disabled`
   (`:223`, pinned by `Tests/CheapshotPortableTests/RuleFileV2Tests.swift:48`). The app's rules
   editor round-trips this data; an expanded list is stable but loses the fact that a whole group
   was switched. Should the contents keep the raw items beside the expanded names?
3. **Under `.allRules` the preset in the report is always `everything`.**
   `resolve` returns `preset: RuleCatalog.defaultPreset` after the override is validated
   (`Sources/CheapshotPortable/Redaction/RuleSelection.swift:88-90`), so `--all-rules --preset
   secrets-only` reports `everything` while `--preset secrets-only` alone reports `secrets-only`.
   `Tests/CheapshotPortableTests/GoldenRulesTests.swift:69-75` pins the output, not the reported
   name. Under `.allRules` nothing is off, so no `RulesMark` is written
   (`Sources/CheapshotCLI/Runner.swift:93`); the name shows only in `--list-rules --json`'s
   `preset` field (`Sources/CheapshotCLI/Runner.swift:140`). Is that field meant to be "in effect"
   or "as given"?
4. **`partialByName` has no order; `partial` does.**
   The dictionary is built from the ordered array
   (`Sources/CheapshotPortable/Redaction/RuleSelection.swift:43-47`) and feeds `--json`'s
   `partial` map (`Sources/CheapshotCLI/Runner.swift:131-142`) and `RulesMark`
   (`Sources/CheapshotCLI/Runner.swift:94-95`). The order does not leak: every `--json` payload is
   written with `.sortedKeys` (`Sources/CheapshotCLI/Output.swift:161`), and the stderr notice
   sorts the keys itself (`Sources/CheapshotCLI/Options.swift:401`). Settled; noted only so a
   second dependency (`Sources/CheapshotPortable/Redaction/RuleCatalog.swift:104-107`) does not
   reopen it.
5. **The hook's deny depends on the first words of the message.**
   `soft` builds `rules file: ...` so the grep in `plugin/hooks/cheapshot-read.sh` denies the Read
   (`Sources/CheapshotPortable/Redaction/RuleFile.swift:102-108`), and
   `Tests/CheapshotPortableTests/RuleFileErrorTextTests.swift:21-47` checks every pinned message
   against the copied pattern. The pattern itself is duplicated in the test (by design, `:39-41`).
   `testHookPatternIsTheReadHooks` (same file) also reads the live `grep -E` line of
   `plugin/hooks/cheapshot-read.sh`, so drift on either side fails a test. A shared `RuleFile`
   static would not help: the consumer is a POSIX sh script that cannot read a Swift constant.
   Is the copy-and-compare, with the hook-file read, the intended long-term pin?
6. **`load` has no success-path test in the rules-file suites.**
   The gap note lists it (`docs/analysis/test-gaps-redaction-core.md`, RuleFile section, `:44-45`
   entry): `parse` and `parseContents` carry the direct tests. `loadContents` succeeds through
   `Tests/CheapshotPortableTests/GoldenRulesTests.swift:57` and
   `Tests/CheapshotCoreTests/PipelineTests.swift:329`; `load` succeeds only through the CLI parity
   path (`Tests/CheapshotCLITests/LegacyCLI.swift:81`). A one-line temp-file test would close it;
   kept here so the next gap report can check off both notes.
7. **A broken default file drops custom rules on the agent path.** The Read hook and the MCP
   server always pass `--all-rules` (`Sources/CheapshotCLI/Runner.swift:109-113`,
   `plugin/hooks/cheapshot-read.sh:916-938`), so every built-in runs whatever the file says, and
   the lenient fallback for the default file (`Sources/CheapshotCore/Pipeline/Pipeline.swift:66-70`)
   can only take rules away there: the user's custom rules (internal hostnames, ticket tokens)
   stop running, with only a stderr warning. A named file already fails closed. Should the hook
   path also deny on a broken default file that has a `rules` key, and should the source comments
   at `RuleFile.swift:61` and `Pipeline.swift:53` stop saying "always toward more redaction"?
