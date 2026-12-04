# Review of PR #134: pinning RuleFile's load error text (CHE-160)

Advisory review of squash commit `ebccc2d`, merged. Nothing here ships code; no source or test
file was changed. Read the commit with `git log -p -1 ebccc2d`, the current tree at `e6b98f94`, the
new test file, `RuleFile.swift`, the CLI's error printing, the Read hook, and the existing
RuleFile tests. `RuleFile.swift` is unchanged since `ebccc2d`. The test file changed by 7 lines
after the commit in `2f0e9d3` (Windows: the missing-file prefix is now built from `url.path`), and
the hook's `grep` line moved from plugin/hooks/cheapshot-read.sh:376 at `ebccc2d` to :408 at
`e6b98f94`; neither changes this review. Concrete rules files were run through
`cheapshot --rules <file> --text` built from `e6b98f94`.

**Scope.** The 189 lines this commit adds in Tests/CheapshotPortableTests/RuleFileErrorTextTests.swift,
and whether the messages they pin cover every throw path in Sources/CheapshotPortable/Redaction/RuleFile.swift.

**TLDR:** The pinned set misses two throw sites: the version 1 decode failure at
RuleFile.swift:52 (the common one) and the fallback at RuleFile.swift:81 (rare, but reachable: an
array whose entry holds an out-of-range number such as `1e400` prints it). Every throw site,
pinned or not, starts with a prefix the Read hook's pattern matches, so the security contract
holds and no path fails open; the gaps are wording drift, one ambiguous warning phrase at
RuleFile.swift:136, and unpinned decoder branches. The verdict is sound with follow-ups.

## Summary

The commit adds one test class that fixes the exact text of `RuleFile.LoadError` as a user sees
it through `"\(error)"`, and ties that text to the Read hook. It pins:

- the three per-rule failures: duplicate name (RuleFileErrorTextTests.swift:74-83), a name that
  cannot be a placeholder (85-95), and an invalid pattern in both forms (97-112);
- the object-form version errors: version 1 (114-120) and version above 2 (122-128);
- the two file-level failures, by prefix plus a nonempty reason: an unreadable file
  (130-142) and a malformed object (144-156);
- all seven `soft()` problems in strict mode (161-183) and that the same seven only warn when
  not strict (185-191).

It also adds `assertHookDenies` (26-32), which rebuilds the CLI's stderr line and matches it
against the hook's pattern, and `testHookPatternIsTheReadHooks` (34-47), which fails if the live
`grep` line in plugin/hooks/cheapshot-read.sh:408 stops matching the copy at
RuleFileErrorTextTests.swift:21.

The throw sites in RuleFile.swift and what covers them:

| Throw site | Message | Pinned |
|---|---|---|
| RuleFile.swift:52 | version 1 decode failure | no |
| RuleFile.swift:81 | not an array or object fallback | no (rare, reachable) |
| RuleFile.swift:90 | malformed object | partly (type mismatch only) |
| RuleFile.swift:96 | object version below 2 | yes, version 1 only |
| RuleFile.swift:99 | version above 2 | yes |
| RuleFile.swift:106 | `soft()` via :117 (reached from :143 and :157), :128, :136, :140, :152 | yes, every call site in strict (seven cases) |
| RuleFile.swift:170 | unreadable file | yes, prefix plus reason |
| RuleFile.swift:183 | bad rule name | yes |
| RuleFile.swift:186 | duplicate rule name | yes |
| RuleFile.swift:190 | invalid pattern | yes |

The CLI prints every rules `LoadError` through Runner.swift:32 or Runner.swift:119, both as
`cheapshot: \(error)` at the start of the line, and every message above begins with one of the
hook's alternatives, so the hook denies each of them (plugin/hooks/cheapshot-read.sh:408-410).
The tests are well built for what they pin: each pinned message is also run through the hook
pattern, and the drift check reads the live hook line rather than a comment. The gaps are on the
edges, listed below.

## Correctness risks

1. **The fallback throw at RuleFile.swift:81 depends on two JSON parsers disagreeing, and its
   text can mislead (low).** `parseContents` guards
   `JSONSerialization.jsonObject(with:options: [.fragmentsAllowed])` and then accepts only
   `[String: Any]` or `[Any]` (RuleFile.swift:78-79); when the guard fails it calls `parse(data)`
   (RuleFile.swift:80), which decodes with `JSONDecoder`, and throws the line 81 text only if that
   decode succeeds. For the common cases `parse` throws first: measured, `null`, `"a string"`, `5`,
   `{nope`, an empty file and trailing junk all print the RuleFile.swift:52 text. But the two
   parsers do not accept the same inputs. Measured: `[{"name":"A","pattern":"x","n":1e400}]`
   prints `cheapshot: rules file must be a JSON array of rules or a version 2 object` (exit 2):
   `JSONSerialization` refuses the out-of-range number, while `JSONDecoder` ignores the unknown key
   and decodes the array. Failure scenario: a user whose array holds an extra key with a huge
   number is told the file is not an array, which it is, with no reason after the text. The text
   still starts with "rules file", so the hook denies and nothing fails open.

2. **One warning phrase is ambiguous (nit, wording).** For a user preset whose name
   matches a built-in preset, `soft` is called with `instead: "ignoring the file's version"`
   (RuleFile.swift:136). The code skips the user preset (RuleFile.swift:135-137), so "the file's
   version" means the file's version of that preset, which is accurate, but in a format whose
   top-level key is `version` it reads like the file's version number. The default-file warning
   reads `preset "Everything" has the name of a built-in preset; ignoring the file's version`. The
   strict error drops the `instead` clause (RuleFile.swift:106), so the pinned tests cannot see it.

3. **The test hardcodes the CLI's line shape without a test of the CLI (low).** `assertHookDenies`
   prepends "cheapshot: " itself (RuleFileErrorTextTests.swift:28), on the strength of the doc
   comment at RuleFileErrorTextTests.swift:8-9. The CLI has several catches that print an error,
   and one of them prefixes the file name: Runner.swift:637 prints
   `cheapshot: <file>: <error>` for a non-PDF input. A rules `LoadError` printed there would not
   match the hook pattern, which needs "rules file" immediately after "cheapshot: "
   (plugin/hooks/cheapshot-read.sh:408). Today that cannot happen, because rules load in
   `makeRedactor` (Runner.swift:31-32) before `runImages` (Runner.swift:598), and the other
   catches that can carry a rules error (Runner.swift:13, :119) use the plain shape. The coupling is sound but only by
   reading the call order, and no test asserts it.

4. **The drift check depends on checkout layout and on one exact line shape (low).**
   `testHookPatternIsTheReadHooks` finds the repo root from `#filePath` (RuleFileErrorTextTests.swift:36-38)
   and requires exactly one line that starts with `if /usr/bin/grep -Eq '<pattern>'`
   (42-46). If the test target ever runs from a build tree without `plugin/` checked out, the
   `String(contentsOf:)` throws and the test fails for a missing file rather than a changed
   pattern. If the hook is refactored to put the pattern in a variable, the test fails on the
   shape even when the pattern itself is unchanged.

5. **`assertHookDenies` approximates `grep -E` with ICU (nit).** The pattern is simple enough that
   the two agree, as the comment at RuleFileErrorTextTests.swift:19-20 says. One difference
   remains: `NSRegularExpression` without `.anchorsMatchLines` anchors `^` to the string start,
   while `grep` anchors it to every line. A message that contained a newline (a path or a
   `localizedDescription` with one) could match under `grep` and not here. The test is therefore
   stricter than the hook, so it can raise a false alarm but cannot let a broken message through.

## Test gaps

1. **The version 1 decode failure is not pinned.** `parseError` is only called with arrays that
   decode and then fail validation (RuleFileErrorTextTests.swift:74-104). The message at
   RuleFile.swift:52, which a not-JSON file, a JSON fragment, or an array with a malformed entry
   produces, is never asserted, and the not-JSON path through `parseContents`
   (RuleFile.swift:78-82) is covered only as "throws" in RuleFileV2Tests.swift:73-79. This is the
   most user-visible unpinned message, and the hook must deny on it.

2. **The fallback message at RuleFile.swift:81 is pinned by nothing.** It fires only when
   `JSONSerialization` refuses data that `JSONDecoder` accepts (risk 1), so nothing pins that it
   fires, what it says, or that the hook denies on it. A test feeding
   `[{"name":"A","pattern":"x","n":1e400}]` to `parseContents` would pin today's behaviour (measured
   through the CLI on macOS; the parsers may disagree differently on Windows Foundation).

3. **`describe()` is pinned only for one decoder branch.** `testMalformedObjectText`
   (RuleFileErrorTextTests.swift:144-156) uses `{"rules": 5}`, a type mismatch. The keyNotFound,
   valueNotFound, dataCorrupted and `@unknown default` branches (RuleFile.swift:204-208), and the
   coding-path format for an array element such as `rules.[0].name`, are not exercised. All of
   them are still prefixed with "rules file object is malformed: " (RuleFile.swift:90), so the
   hook contract holds; the wording is what is unpinned.

4. **No warning text is pinned.** `testStrictOnlyProblemsDoNotThrowWhenNotStrict` only counts
   warnings (RuleFileErrorTextTests.swift:185-191), and RuleFileV2Tests checks substrings and
   counts (RuleFileV2Tests.swift:127-135, :139-146). The `instead` clause, which is the only part
   of a warning that tells the user what the run does next, is unpinned, so no test reads the
   ambiguous phrase at RuleFile.swift:136.

5. **`loadContents` is not text-pinned, though it is the CLI's path.** The new test drives
   `RuleFile.load` (RuleFileErrorTextTests.swift:132), while the CLI loads a named file through
   `RuleFile.loadContents` (Pipeline.swift:64). The two share `read` and `parseContents`
   (RuleFile.swift:44-46, :57-59), so the text is the same today, but the test does not exercise
   the entry point a named rules file actually uses. RuleFileV2Tests.swift:179-181 asserts only
   that it throws.

6. **No test has two `soft()` problems in one file.** The order of the checks
   (RuleFile.swift:125-157) decides which problem a strict file reports first, and the pinned
   cases each have exactly one problem (RuleFileErrorTextTests.swift:161-176), so the ordering is
   unpinned.

7. **The version-below-2 message is pinned only for version 1.** RuleFile.swift:96 also covers 0
   and negative versions; RuleFileV2Tests.swift:162-167 asserts only that 1 and 0 throw, and no
   test has a negative version (measured: `{"version":-1}` prints the same text with -1).

8. **Nothing enumerates the throw sites against the hook pattern.** `assertHookDenies` checks the
   messages it is handed (RuleFileErrorTextTests.swift:26-32). A future `LoadError` with a prefix
   outside the hook's alternatives would not be caught unless the author also remembered to call
   `assertHookDenies` for it. The hook's own tests feed hand-written stderr lines
   (plugin/tests/test-hook.sh:766-813, :1033-1036), so the two halves are tested separately and the
   drift check only joins the pattern string, not the CLI's prefix format.

## Follow-ups

1. Keep the throw at RuleFile.swift:81 (it is reachable), but make its text name the real
   problem, for example by appending the `JSONSerialization` error, and pin it with the `1e400`
   case through `parseContents` plus `assertHookDenies`. Keep the `parse` call at
   RuleFile.swift:80, which is what reports a file that is not JSON.
2. Consider changing RuleFile.swift:136 to `instead: "ignoring the file's preset"` (or "ignoring
   it") so it cannot be read as the file's version number, and add a pinned warning-text case.
3. Add a test for the version 1 decode message: `contentsError("{nope")`, `contentsError(#""a string""#)`
   and an array with a malformed entry, asserting the prefix "rules file must be a JSON array of
   {name, pattern, caseInsensitive}: " plus a nonempty reason, and `assertHookDenies` on each.
4. Add cases for the keyNotFound, valueNotFound and dataCorrupted `describe()` branches and for an
   array-element coding path, pinning only the prefix and that the reason is nonempty, as the
   malformed-object test already does.
5. Pin the warning text for every `softCases` entry in the non-strict test, so the `instead`
   clauses are covered as well as the problems.
6. Add a `loadContents` missing-file text test (the CLI path), or note in the test doc comment
   that `load` covers the same code.
7. Add a two-problem strict test that pins which problem is reported first.
8. Consider a small source-level check (a test that scans RuleFile.swift for
   `LoadError(message:`) or a hook test that runs the real binary on a broken rules file, so a new
   throw site cannot slip past the hook pattern unnoticed.

## Verdict

sound with follow-ups.

The change does what it says for the messages it covers, and the security contract it describes
holds: every current throw path in RuleFile.swift produces a message the Read hook's pattern
matches, so a broken rules file is denied rather than passed as pixels. The two unpinned throw
sites are not fail-open: the version 1 decode message and the fallback at RuleFile.swift:81 both
match the pattern (measured through the CLI). The follow-ups are the fallback's misleading text,
one ambiguous warning phrase, and the unpinned decoder and warning branches. None of them needs a
revert; the fallback text and its pin are worth a small follow-up PR, and the extra pins make the contract harder to break
by accident.
