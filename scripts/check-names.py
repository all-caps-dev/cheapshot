#!/usr/bin/env python3
"""Python 3, standard library only. Keeps the product's old name from coming back.

The product is called cheapturn. It was called cheapshot, and some names keep the old word on
purpose: settings, folders that hold a person's history, MCP names, code names. This check finds
every "cheapshot" in the repository and fails on one that no rule below allows, so new text does
not bring the old name back by accident. Why the old names stay: docs/adr/0001-rename-cheapshot-to-cheapturn.md

    python3 scripts/check-names.py            list what is not allowed; exit 1 if there is any
    python3 scripts/check-names.py --kept     count what each rule allows

It fails on your line? Either write "cheapturn", or, if the name really has to stay, add a rule
with its reason. Rules are regular expressions, matched one line at a time.
"""
import fnmatch
import re
import subprocess
import sys
from collections import Counter
from pathlib import Path

WORD = re.compile("cheapshot", re.I)
# Two addresses that are wrong. The docs are at docs.cheapturn.app, the landing page at
# cheapturn.app. The dots are escaped, so neither of those nor dev.all-caps.cheapturn matches.
DEAD_ADDRESS = re.compile(r"(?<!all-caps\.)cheapturn\.dev(?![\w-])|\bdev\.cheapturn\.app\b", re.I)

# Whole files left alone: (path pattern, why). "*" also matches "/".
KEEP_FILES = [
    ("docs/research/*", "dated notes, kept as written"),
    ("site/src/content/docs/research/video-frames.md", "a copy of a dated note"),
    ("site/src/content/docs/research/structured-output.md", "a copy of a dated note"),
    ("site/src/content/docs/research/pdf-pipeline.md", "a copy of a dated note"),
    ("docs/measurements/*", "dated records"),
    ("docs/proofs/*", "dated records"),
    ("docs/superpowers/*", "dated plans"),
    ("docs/release-phase3.md", "dated record"),
    ("docs/adr/*", "decision notes name what was decided"),
    ("Tests/*/Golden/*", "test data, compared byte for byte"),
    ("Tests/*/Frozen/*", "frozen copies tests compare against"),
    ("Tests/*/Fixtures/*", "test data"),
    ("*/tests/fixtures/*", "test data"),
    ("*/tests/schema/*", "copies of another project's files"),
    ("*/fake-bin/*", "stand-ins for the binary under the name the hooks call"),
    ("*/package-lock.json", "written by npm"),
    ("ci/windows/*", "a finished experiment"),
    ("Package.swift", "code names: the SwiftPM package, targets and product"),
    (".swiftpm/*", "code names"),
    (".github/workflows/claude-review.yml", "the review action skips itself on a pull request that changes this file"),
    (".github/workflows/claude-second-review.yml", "the same"),
    ("scripts/check-names.py", "this check"),
]

# In these files, only the part before or after a heading is left alone: (path, from, up to, why).
KEEP_SECTIONS = [
    ("CHANGELOG.md", r"^## 0\.7\.3\b", None, "history: what each release was called then"),
    ("docs/release.md", r"^## Status: v0\.5\.0 shipped", r"^## Binary release order",
     "history: releases that went out under the old name"),
    ("docs/release.md", r"^## 0\. Preconditions", r"^## Signing a local build", "history: the steps of v0.5.0"),
]

# Names left alone everywhere: (regular expression, why).
KEEP_NAMES = [
    # Settings and stored data. Changing one loses a person's settings, history or approvals.
    (r"(?-i:\w*CHEAPSHOT_\w*)", "settings: environment variables"),
    (r"Application Support/cheapshot\b", "folder with the ledger, approvals and history"),
    (r"(?:LOCALAPPDATA%?|Local|AppData)[\\/]+cheapshot\b", "the same folder on Windows"),
    (r"\.config/cheapshot\b", "a person's settings folder"),
    (r"(?<![\w.])(?:[~\w${}\"]+/|')\.cheapshot(?=[/'])", "folder of generated launchers"),
    (r"/etc/codex/cheapshot\b", "managed Codex settings"),
    (r"dev\.all-?caps\.cheapshot[\w.]*", "seal on approvals, and the app's bundle id"),
    # Ids that installed copies, saved permissions and other tools match on.
    (r"\bplugin uninstall cheapshot(?:-paste)?@all-caps-dev\b", "takes out the Claude Code plugins under their old ids"),
    (r"\bplugins/cheapshot\b", "installed Antigravity plugin folder"),
    (r"\bcheapshot-paste\.test\.ts\b", "a test file's name"),
    (r"mcp__\w*cheapshot\w*", "MCP tool ids"),
    (r"cheapshot_\w+", "MCP tool names"),
    (r"cheapshot://\w*", "MCP resource address"),
    (r"mcp_?servers[.\]\[\"']+cheapshot\b", "MCP server key"),
    (r"\w*cheapshotProxy\w*", "marker that launchers check"),
    (r"\bcheapshotservernote\w*|cheapshot server note|spell\(\"cheapshot\"\)",
     "the MCP server's note and the filter against forged ones"),
    # cheapshot-read.sh, $TMPDIR/cheapshot-allow, cheapshot-codex-proxy/1 and so on. Not the npm
    # package, the release zip or the typed marker #cheapturn-allow.
    (r"(?<!#)\bcheapshot-(?:(?!mcp\b|paste\b|\.\*-macos|v\d|v\$|v\\|v[\[X\"]|local\.zip)[A-Za-z*.<][\w*.<$]*|\$\(id\b|\$\{random|(?=\\\(|[\"'/]))",
     "hook files, temp files and markers that installed copies match on"),
    (r"--cheapshot\b", "an option of agy-proxy/src/make-launcher.ts"),
    (r"cheapturn\|#?cheapshot\b", "code that takes both names"),
    (r"[Ff]ormerly named cheapshot|old name was cheapshot|cheapshot is now (?:called )?cheapturn"
     r"|cheapshot(?:-allow)?`? (?:still works|is the old name)"
     r"|older, which was called cheapshot|Already have cheapshot, the old name|Cheapturn was called cheapshot until|command -v cheapturn cheapshot|only `cheapshot` is there"
     r"|product was called cheapshot|Bash\(cheapshot allow|`cheapshot:cheapshot`|`cheapshot(?:-paste)?(?:@all-caps-dev)?` is now `cheapturn"
     r"|(?:run|runs) the program as `cheapshot`|`cheapshot --version` print"
     r"|ln -sf cheapturn cheapshot|second name, `cheapshot`|`which cheapshot`|recording of cheapshot --video, the old name"
     r"|(?:says|names) `cheapshot-mcp`|`cheapshot: unknown option --all-rules`", "sentences about the old name"),
    # Code names.
    (r"(?-i:cheapshot|Cheapshot)(?-i:[A-Z])\w*|(?<![\\\w])\w*(?-i:[a-z_]cheapshot|[a-z]Cheapshot)\w*", "code names"),
    (r"\bSources/cheapshot\b(?:/Cheapshot\.swift)?", "code names"),
]

# Names left alone only in some files: (path patterns, regular expression, why).
SHELL = ["scripts/docling-save", "*.sh", "Makefile", "*.yml", "*.toml"]
HOOKS = ["plugin/*.sh", "codex-plugin/*.sh", "agy-plugin/*.sh", "codex-guard/*"]
SCRIPT = ["*.ts", "*.mjs", "*.js", "*.py"]
DOCS = ["*.md", "*.mdx"]
TESTS = ["plugin/tests/*", "codex-plugin/tests/*", "agy-plugin/tests/*", "mcp/test/*", "paste-plugin/tests/*",
         "codex-proxy/test/*", "agy-proxy/test/*", "scripts/selfcheck/test/*"]
CALL = "calls the binary by its second name, which old and new versions both have"
STDERR = "matches what the binary prints when called by its second name"
IDS = "plugin ids and MCP server keys"
KEEP_IN = [
    (["*.swift"], r"\"cheapshot\.(?:ocr|prompt-pixels)\"|org\.cheapshot\.probe", "names of threads and test items"),
    (["*.swift"], r"windowsJoin\(local, \"cheapshot\"|\\cheapshot\\ledger|PathComponent\(\"cheapshot\"\)",
     "folder with the ledger, approvals and history"),
    (["*.swift"], r"bounded cheapshot\b", "reads the hook's own source"),
    (["*/ValidatorsTests.swift", "scripts/make-warm-up-png.swift"], r"cheapshot", "test data and test images"),
    (["*/RuleFileErrorTextTests.swift"], r"\"\^?cheapshot: (?:\"|\(cannot read)", STDERR),
    (["*/UsageReverseDriftTests.swift"], r"// MARK: - cheapshot redact", "finds a comment line in the source, and those keep the old name"),
    (["*/CalledName*.swift"], r"cheapshot", "what the binary prints when called by its second name"),
    (["*/PixelsPrompt.swift"], r"\"cheapshot\", \"lastshot\"", "code that takes both names"),
    (["*/PixelsPromptTests.swift"], r"parse\(\"cheapshot(?: mask old\.png|-paste #pixels)", "tests of the old name"),
    (["paste-plugin/tests/*.ts"], r"'#cheapshot-allow (?:old|#cheapturn)|/cheapturn/g, 'cheapshot'", "tests of the old name"),
    ([".gitignore"], r"^/cheapshot$", "a binary built before the rename"),
    (["packaging/homebrew/*.rb"], r"=> \"cheapshot\"|bin\}/cheapshot\b", "the binary's second name"),
    ([".github/workflows/release.yml"], r"Formula/cheapshot\.rb|\"cheapshot\": \"cheapturn\"", "moves the tap's old formula"),
    # The Claude Code plugins, now cheapturn and cheapturn-paste.
    ([".claude-plugin/marketplace.json"], r"\"cheapshot(?:-paste)?\": \"cheapturn", "moves an install under the old plugin id to the new one"),
    (["paste-plugin/hooks/core.ts", "paste-plugin/tests/*.ts"], r"\bcheapshot-paste\b", "temp folders, the lock and markers of the paste plugin"),
    (["scripts/selfcheck/*"], r"cheapshot(?:-paste)?'?: 'cheapturn|cheapshot-paste@|\('cheapshot-paste'\)", "finds an install under the old plugin ids"),
    # The Codex plugin keeps its id.
    (["site/src/content/docs/codex.md", "docs/codex-plugin-checks.md"], r"\bcheapshot@all-caps-dev\b|`cheapshot` plugin", "Codex plugin id"),
    # Shell.
    (SHELL, r"(?:command -v|\bbounded|nohup|exec|ARGV'|\benv) cheapshot\b(?!-)", CALL),
    (SHELL, r"(?:^\s*|[|&({!;] ?|\*\) |\b(?:then|else|if|do) |^\s*(?:\w+=(?:[^\s\"']|\"[^\"]*\"|'[^']*')*\s+)+)cheapshot(?= (?:-|allow|mask|warm|prompt-|\"|\$|redact(?!ion)))", CALL),
    (SHELL, r"(?<=[\w}\"'*>])/cheapshot(?![\w/-])(?<!all-caps-dev/cheapshot)(?<!/tap/cheapshot)", CALL),
    (["Makefile"], r"bin-path\)/cheapshot\b", "code names: the SwiftPM product"),
    (HOOKS, r"\bcli=cheapshot\b", "names the command an old version has"),
    (["mcp/src/*.ts", "paste-plugin/hooks/core.ts"], r"\|\| command -v cheapshot\b|\bcheapshot --(?:list-rules|rules)\b", "names the command an old version has"),
    (["*/tests/test-hook.sh"], r"\bcheapshot (?:allow|mask) '", "tests of the command an old version has"),
    (HOOKS + TESTS, r"'(?:s/)?\^(?:try: )?cheapshot\b[^']*'", STDERR),
    (HOOKS + TESTS, r"'cheapshot(?:: unknown option| prompt-pixels )[^']*'", STDERR),
    (HOOKS, r"\"cheapshot: (?:\$rpath: vision: |vision: |cannot read \$rpath)", STDERR),
    (TESTS, r"FAKE_(?:RAW_)?STDERR ?= ?(?:'[^']*'|\"\$\(printf .*?\)\"(?= )|\"(?:[^\"\\]|\\.)*\"|[^\s'\"]\S*)|empty_pdf='[^']*'|path\|cheapshot: |'cheapshot mask --redeem|Its error: (?:\\\()?cheapshot: ", STDERR),
    (TESTS, r"cheapshot: (?:[^ ]+: )?(?:vision: |unknown option|no such file|probe broke|warm takes|cannot read|warning: |rules file|custom rules may|--pages )", STDERR),
    # TypeScript, JavaScript and Python.
    (SCRIPT, r"(?<=[\w}\"'])(?<!/tap)(?<!all-caps-dev)/cheapshot(?=[\"'`])|\"fake-bin\", \"cheapshot\"|/dir\\/cheapshot", CALL),
    (SCRIPT, r"(?:\|\||\?\?|\breturn|(?<!drop)(?<!title):|which\(|which',|\w,) ?[\"']cheapshot[\"']", CALL),
    (["*.ts"], r"\bcheapshot(?=\((?:inner|argv)|: Fake|: string| =|\) *\{|, host)|[^\w'\"`]cheapshot\)|\{ ?cheapshot[ :,}]|values\.cheapshot|, cheapshot: \{",
     "code names"),
    (["*/CheapshotCLI/Setup.swift", "*/SetupTests.swift"], r"(?:static let oldSource|claude\.repo) = \"all-caps-dev/cheapshot\"",
     "marketplaces added before the rename show the old repository"),
    (["mcp/src/run.ts"], r"`cheapshot: unknown option \$\{flag", STDERR),
    (["mcp/test/server.test.ts"], r"\*{0,2}cheapshot(?=.*server|\\n\$\{said)|full\(\"cheapshot\"\)", "forged notes the filter must catch"),
    # Plugin ids, MCP server keys and the scripts that check them.
    (["*.json", "scripts/*", *DOCS], r"\"name\": \"cheapshot\"|\"cheapshot\": \{", IDS),
    (["scripts/check-*.sh"], r"\.name[^)]*\)\" = \"?cheapshot\b(?!-mcp).*", IDS),
    (["scripts/check-antigravity-plugin.sh"], r"\.cheapshot\b|\[\"cheapshot\"\]|one hook, cheapshot", IDS),
    (["agy-plugin/tests/*"], r"\.cheapshot\.PreToolUse", IDS),
    (["scripts/selfcheck/*"], r"\{ cheapshot: 'plugin'|every `cheapshot`", IDS),
    (DOCS, r"\bmcp add cheapshot\b", IDS),
    (["docs/release.md"], r"^Order for v0\.5\.0 .*|remove `Formula/cheapshot\.rb`|`\{\"cheapshot\": \"cheapturn\"\}`", "releases under the old name, and the tap's old formula"),
    (DOCS, r"\bcheapshot-mcp 0\.1\.[0-7]\b", "versions that came out under the old name"),
    (DOCS, r"/(?:opt/homebrew|usr/local)/bin/cheapshot\b|`cheapshot`(?= (?:is not )?on (?:your shell's )?`?PATH)", CALL),
    (DOCS, r"`cheapshot`(?= entry|, so you can| MCP server)"
           r"|(?:alongside|need the) `?cheapshot\b`?", IDS),
]

COMMENT = {
    **dict.fromkeys([".swift", ".ts", ".mjs", ".js", ".tla", ".lean"], re.compile(r"\s*(?://|/\*|\*(?:\s|/|$))")),
    **dict.fromkeys([".sh", ".py", ".yml", ".yaml", ".toml", ".rb", ".pl", ".ps1", ""], re.compile(r"\s*#(?![\w!])")),
}


def matches(path, patterns):
    return any(fnmatch.fnmatchcase(path, p) for p in patterns)


def comment_line(path, line):
    """A line that is only a comment. Nobody using the product sees it."""
    if path.endswith((".md", ".mdx")):
        return False
    rule = COMMENT.get(Path(path).suffix)
    return bool(rule and rule.match(line))


def find(path, text):
    """Yield (line number, start, end, rule): rule is None when no rule allows the name."""
    whole = next((why for pattern, why in KEEP_FILES if fnmatch.fnmatchcase(path, pattern)), None)
    sections = [(re.compile(a), b and re.compile(b), why) for p, a, b, why in KEEP_SECTIONS if p == path]
    rules = NAMES + [(rx, why) for pats, rx, why in IN if matches(path, pats)]
    section = None
    for number, line in enumerate(text.split("\n"), 1):
        for first, last, why in sections:
            if first.search(line):
                section = why
            elif section and last and last.search(line):
                section = None
        words = [m.span() for m in WORD.finditer(line)]
        if not words:
            continue
        given = whole or section or ("comment lines" if comment_line(path, line) else None)
        kept = [] if given else [(m.span(), why) for rx, why in rules for m in rx.finditer(line)]
        for a, b in words:
            yield number, a, b, given or next((why for (s, e), why in kept if s <= a and b <= e), None)


def find_in_path(path):
    return [s for _, s, _, rule in find("(path)", path) if rule is None] if not any(
        fnmatch.fnmatchcase(path, p) for p, _ in KEEP_FILES) else []


def compile_rules():
    global NAMES, IN
    NAMES = [(re.compile(rx, re.I), why) for rx, why in KEEP_NAMES]
    IN = [(pats, re.compile(rx, re.I), why) for pats, rx, why in KEEP_IN]


compile_rules()


def tracked(root):
    out = subprocess.run(["git", "-C", str(root), "ls-files", "-z"], check=True, capture_output=True).stdout
    return [p for p in out.decode().split("\0") if p]


def read(path):
    """The text of a file, or None for a binary or missing one."""
    try:
        return path.read_bytes().decode("utf-8") if path.is_file() and not path.is_symlink() else None
    except UnicodeDecodeError:
        return None


def main(args):
    root = Path(__file__).resolve().parent.parent
    bad, dead, kept = [], [], Counter()
    for path in tracked(root):
        bad += [f"{path}: the file name says cheapshot"] * bool(find_in_path(path))
        text = read(root / path)
        if text is None:
            continue
        dead += [f"{path}:{n}" for n, line in enumerate(text.split("\n"), 1) if DEAD_ADDRESS.search(line)]
        if not WORD.search(text):
            continue
        lines = text.split("\n")
        for number, a, _, rule in find(path, text):
            if rule:
                kept[rule] += 1
            else:
                bad.append(f"{path}:{number}: {lines[number - 1][max(0, a - 40):a + 50].strip()}")
    if "--kept" in args:
        for why, n in kept.most_common():
            print(f"{n:6} {why}")
    if bad:
        print("\n".join(bad))
        print(f"\n{len(bad)} use(s) of the old name cheapshot that no rule allows. The product is called cheapturn."
              "\nWrite cheapturn, or add a rule with its reason to scripts/check-names.py.")
    if dead:
        print("\n".join(dead) + "\n\nWrong address. Docs: docs.cheapturn.app. Landing page: cheapturn.app.")
    if bad or dead:
        return 1
    print(f"ok: names ({sum(kept.values())} uses of the old name, all allowed by a rule)")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
