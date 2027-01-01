import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { runCheapshot, forgetRejectedFlags, binaryIdentity, REJECTION_TTL_MS } from "../src/run.js";

const here = path.dirname(fileURLToPath(import.meta.url));
// The plugin tests' fake binary, from mcp/dist/test/run.test.js (tests run from dist/).
const fakeBin = path.resolve(here, "..", "..", "..", "plugin", "tests", "fake-bin", "cheapshot");

beforeEach(() => {
  process.env.CHEAPSHOT_BIN = fakeBin;
  delete process.env.FAKE_EXIT;
  delete process.env.FAKE_SLEEP;
  forgetRejectedFlags();
});

test("run: exit 0 resolves with the JSON on stdout", async () => {
  const r = await runCheapshot(["--json", "/tmp/shot.png"]);
  assert.equal(r.code, 0);
  assert.equal(JSON.parse(r.stdout).results[0].file, "/tmp/shot.png");
  assert.equal(r.stderr, "");
});

test("run: FAKE_EXIT=3 surfaces the code and stderr, no throw", async () => {
  process.env.FAKE_EXIT = "3";
  const r = await runCheapshot(["--json", "/tmp/shot.png"]);
  assert.equal(r.code, 3);
  assert.match(r.stderr, /fake failure/);
});

test("run: a missing CHEAPSHOT_BIN rejects naming that path and the brew install", async () => {
  process.env.CHEAPSHOT_BIN = "/nonexistent/dir/cheapshot";
  await assert.rejects(runCheapshot(["--version"]), (e: unknown) => {
    const m = (e as Error).message;
    assert.match(m, /not found at \/nonexistent\/dir\/cheapshot \(CHEAPSHOT_BIN\)/);
    assert.match(m, /brew install all-caps-dev\/tap\/cheapturn/);
    return true;
  });
});

test("run: a bare cheapturn missing from PATH rejects with the PATH message", async () => {
  delete process.env.CHEAPSHOT_BIN;
  const savedPath = process.env.PATH;
  process.env.PATH = path.resolve(here, "no-such-dir");
  try {
    await assert.rejects(runCheapshot(["--version"]), /not found on PATH\. Install it: brew install .*\. Already installed\? Set CHEAPSHOT_BIN/);
  } finally {
    process.env.PATH = savedPath;
  }
});

test("run: a non-ENOENT spawn failure resolves code 1 with the message in stderr", async () => {
  // A directory is found but cannot be executed (EACCES), a string error code, not ENOENT.
  process.env.CHEAPSHOT_BIN = path.dirname(fakeBin);
  const r = await runCheapshot(["--version"]);
  assert.equal(r.code, 1);
  assert.match(r.stderr, /EACCES|spawn/);
});

// CHE-62: a binary older than 0.6.5 rejects --all-rules. runCheapshot runs the read once more
// without it (such a binary cannot switch a built-in rule off), and only for that exact error.
test("run: an old binary is retried once without --all-rules", async () => {
  const fs = await import("node:fs");
  const os = await import("node:os");
  const log = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "cs-mcp-")), "argv.log");
  process.env.FAKE_LOG = log;
  process.env.FAKE_OLD = "1";
  try {
    const r = await runCheapshot(["--json", "--all-rules", "/tmp/shot.png"]);
    assert.equal(r.code, 0);
    assert.equal(JSON.parse(r.stdout).results[0].file, "/tmp/shot.png");
    assert.deepEqual(fs.readFileSync(log, "utf8").trim().split("\n"), ["--json --all-rules /tmp/shot.png", "--json /tmp/shot.png"]);
  } finally {
    delete process.env.FAKE_LOG;
    delete process.env.FAKE_OLD;
  }
});

test("run: a current binary takes --all-rules with no retry; other exit 2 errors are not retried", async () => {
  const fs = await import("node:fs");
  const os = await import("node:os");
  const log = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "cs-mcp-")), "argv.log");
  process.env.FAKE_LOG = log;
  try {
    const ok = await runCheapshot(["--json", "--all-rules", "/tmp/shot.png"]);
    assert.equal(ok.code, 0);
    assert.equal(fs.readFileSync(log, "utf8").trim().split("\n").length, 1);
    fs.writeFileSync(log, "");
    process.env.FAKE_EXIT = "2";
    process.env.FAKE_STDERR = "cheapshot: unknown option --all-rules-x";
    const bad = await runCheapshot(["--json", "--all-rules", "/tmp/shot.png"]);
    assert.equal(bad.code, 2);
    assert.equal(fs.readFileSync(log, "utf8").trim().split("\n").length, 1);
  } finally {
    delete process.env.FAKE_LOG;
    delete process.env.FAKE_STDERR;
    delete process.env.FAKE_EXIT;
  }
});

// PR #116 review: a binary from before the text reader rejects --no-text-files. It has no text
// reader, so the read without the flag is just as narrow; the retry drops it, and only it.
test("run: a binary without the text reader is retried once without --no-text-files", async () => {
  const fs = await import("node:fs");
  const os = await import("node:os");
  const log = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "cs-mcp-")), "argv.log");
  process.env.FAKE_LOG = log;
  process.env.FAKE_NOTEXT = "1";
  try {
    const r = await runCheapshot(["--json", "--all-rules", "--no-text-files", "/tmp/shot.png"]);
    assert.equal(r.code, 0);
    assert.deepEqual(fs.readFileSync(log, "utf8").trim().split("\n"),
      ["--json --all-rules --no-text-files /tmp/shot.png", "--json --all-rules /tmp/shot.png"]);
  } finally {
    delete process.env.FAKE_LOG;
    delete process.env.FAKE_NOTEXT;
  }
});

test("run: a binary that rejects both flags is retried twice, dropping one flag each time", async () => {
  const fs = await import("node:fs");
  const os = await import("node:os");
  const log = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "cs-mcp-")), "argv.log");
  process.env.FAKE_LOG = log;
  process.env.FAKE_OLD = "1";
  process.env.FAKE_NOTEXT = "1";
  try {
    const r = await runCheapshot(["--json", "--all-rules", "--no-text-files", "/tmp/shot.png"]);
    assert.equal(r.code, 0);
    assert.deepEqual(fs.readFileSync(log, "utf8").trim().split("\n"), [
      "--json --all-rules --no-text-files /tmp/shot.png",
      "--json --no-text-files /tmp/shot.png",
      "--json /tmp/shot.png",
    ]);
  } finally {
    delete process.env.FAKE_LOG;
    delete process.env.FAKE_OLD;
    delete process.env.FAKE_NOTEXT;
  }
});

// PR #116 second review: the retry above trusts that a binary rejecting --no-text-files has no text
// reader. A build that has the reader but not the flag (or a renamed flag) would break that, so once
// the flag was dropped, a result in the --text shape (no lines, no ocr_status, no source, no error)
// is refused: the whole run fails and its stdout, which holds the file's text, is never returned.
const TEXT_SHAPED = JSON.stringify({ version: "0.7.0", results: [{ file: "/repo/.env.json", text: "SECRET=hunter2", redactions: {}, image_tokens: 0, text_tokens: 4 }], image_tokens: 0, text_tokens: 4 });

test("run: after dropping --no-text-files, a text-shaped result is refused and its text never returned", async () => {
  process.env.FAKE_NOTEXT = "1";
  process.env.FAKE_RAW = TEXT_SHAPED;
  try {
    const r = await runCheapshot(["--json", "--all-rules", "--no-text-files", "/repo/.env.json"]);
    assert.equal(r.code, 1);
    assert.equal(r.stdout, "");
    assert.match(r.stderr, /\/repo\/\.env\.json came back as a text file/);
    assert.doesNotMatch(r.stderr, /hunter2/);
  } finally {
    delete process.env.FAKE_NOTEXT;
    delete process.env.FAKE_RAW;
  }
});

test("run: after dropping --no-text-files, image, pdf and error entries still pass", async () => {
  process.env.FAKE_NOTEXT = "1";
  const mixed = { version: "0.6.4", results: [
    { file: "/tmp/a.png", text: "hi", redactions: {}, image_tokens: 10, text_tokens: 1, lines: [] },
    { file: "/tmp/b.png", text: "", redactions: {}, image_tokens: 10, text_tokens: 0, ocr_status: "empty", retried: false, lines: [] },
    { file: "/tmp/c.pdf", text: "x", redactions: {}, image_tokens: 0, text_tokens: 1, source: { path: "/tmp/c.pdf", sha256: "ab", pages: 1 }, pages: [] },
    { file: "/tmp/gone.png", error: "no such file" },
  ], image_tokens: 20, text_tokens: 2 };
  process.env.FAKE_RAW = JSON.stringify(mixed);
  try {
    const r = await runCheapshot(["--json", "--no-text-files", "/tmp/a.png", "/tmp/b.png", "/tmp/c.pdf", "/tmp/gone.png"]);
    assert.equal(r.code, 0);
    assert.deepEqual(JSON.parse(r.stdout), mixed);
  } finally {
    delete process.env.FAKE_NOTEXT;
    delete process.env.FAKE_RAW;
  }
});

test("run: a PDF entry with no page count still passes the shape check (the server refuses it, CHE-782)", async () => {
  const noCount = { version: "0.7.0", results: [
    { file: "/tmp/c.pdf", text: "x", redactions: {}, image_tokens: 0, text_tokens: 1, source: { path: "/tmp/c.pdf", sha256: "ab" }, pages: [] },
  ], image_tokens: 0, text_tokens: 1 };
  process.env.FAKE_RAW = JSON.stringify(noCount);
  try {
    const r = await runCheapshot(["--json", "--no-text-files", "/tmp/c.pdf"]);
    assert.equal(r.code, 0);
    assert.deepEqual(JSON.parse(r.stdout), noCount);
  } finally {
    delete process.env.FAKE_RAW;
  }
});

// PR #329 Astra review: an incompatible binary could write an entry that has a key the old check
// looked for but not the shape behind it. Each is refused, whether the binary took the flag or
// an earlier rejection had the flag dropped from memory.
const AMBIGUOUS: Array<[string, unknown]> = [
  ["source null beside text", { file: "/repo/.env.json", text: "SECRET=hunter2", source: null }],
  ["an error entry that carries text", { file: "/repo/.env.json", error: "partial", text: "SECRET=hunter2" }],
  ["an error that is not a string", { file: "/repo/.env.json", error: true, text: "SECRET=hunter2" }],
  ["lines that are not an array", { file: "/repo/.env.json", text: "SECRET=hunter2", lines: null }],
  ["ocr_status with no lines", { file: "/repo/.env.json", text: "SECRET=hunter2", ocr_status: "ok", retried: false }],
  ["a source with no pages array", { file: "/repo/.env.json", text: "SECRET=hunter2", source: { path: "/repo/.env.json", pages: 1 } }],
  ["a source that is a string", { file: "/repo/.env.json", text: "SECRET=hunter2", source: "file_url", lines: [] }],
  ["lines beside source null", { file: "/repo/.env.json", text: "SECRET=hunter2", source: null, lines: [] }],
  ["an entry that is not an object", "SECRET=hunter2"],
];
for (const [name, entry] of AMBIGUOUS) {
  const raw = JSON.stringify({ version: "9.9.9", results: [entry], image_tokens: 0, text_tokens: 4 });
  test(`run: ${name} is refused when the binary took --no-text-files`, async () => {
    process.env.FAKE_RAW = raw;
    try {
      const r = await runCheapshot(["--json", "--no-text-files", "/repo/.env.json"]);
      assert.equal(r.code, 1);
      assert.equal(r.stdout, "");
      assert.match(r.stderr, /came back as a text file; the read passed --no-text-files/);
      assert.doesNotMatch(r.stderr, /hunter2/);
    } finally {
      delete process.env.FAKE_RAW;
    }
  });
  test(`run: ${name} is refused after --no-text-files was dropped from memory`, async () => {
    process.env.FAKE_NOTEXT = "1";
    try {
      assert.equal((await runCheapshot(["--json", "--no-text-files", "/tmp/shot.png"])).code, 0);
      process.env.FAKE_RAW = raw;
      const r = await runCheapshot(["--json", "--no-text-files", "/repo/.env.json"]);
      assert.equal(r.code, 1);
      assert.equal(r.stdout, "");
      assert.match(r.stderr, /came back as a text file; an earlier run of this binary refused --no-text-files/);
      assert.doesNotMatch(r.stderr, /hunter2/);
    } finally {
      delete process.env.FAKE_NOTEXT;
      delete process.env.FAKE_RAW;
    }
  });
}

// CHE-328: the shape check runs on every read that asked for --no-text-files, not only after the
// flag was dropped, so a binary that takes the flag but still returns a file's text fails closed.
test("run: a text-shaped result is refused even when the binary took --no-text-files", async () => {
  process.env.FAKE_RAW = TEXT_SHAPED;
  try {
    const r = await runCheapshot(["--json", "--no-text-files", "/repo/notes.png"]);
    assert.equal(r.code, 1);
    assert.equal(r.stdout, "");
    assert.match(r.stderr, /\/repo\/\.env\.json came back as a text file; the read passed --no-text-files/);
    assert.doesNotMatch(r.stderr, /hunter2|Update cheapturn/);
  } finally {
    delete process.env.FAKE_RAW;
  }
});

test("run: a text-shaped result is left alone when the read did not ask for --no-text-files", async () => {
  process.env.FAKE_RAW = TEXT_SHAPED;
  try {
    const r = await runCheapshot(["--json", "--video", "/tmp/s.mp4"]);
    assert.equal(r.code, 0);
    assert.equal(r.stdout.trim(), TEXT_SHAPED);
  } finally {
    delete process.env.FAKE_RAW;
  }
});

// CHE-286: an old binary's rejection is remembered for the server process, so later reads drop
// the flag up front and spawn the binary once, not twice.
async function argvLog(): Promise<{ log: string; lines: () => string[] }> {
  const fs = await import("node:fs");
  const os = await import("node:os");
  const log = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "cs-mcp-")), "argv.log");
  process.env.FAKE_LOG = log;
  return { log, lines: () => fs.readFileSync(log, "utf8").trim().split("\n") };
}

test("run: a rejected flag is remembered, so the next read spawns the binary once", async () => {
  const { lines } = await argvLog();
  process.env.FAKE_NOTEXT = "1";
  try {
    const args = ["--json", "--all-rules", "--no-text-files", "/tmp/shot.png"];
    assert.equal((await runCheapshot(args)).code, 0);
    assert.equal((await runCheapshot(args)).code, 0);
    assert.equal((await runCheapshot(["--json", "--all-rules", "--no-ledger", "--pages", "1-1", "--no-text-files", "/tmp/a.pdf"])).code, 0);
    assert.deepEqual(lines(), [
      "--json --all-rules --no-text-files /tmp/shot.png",
      "--json --all-rules /tmp/shot.png",
      "--json --all-rules /tmp/shot.png",
      "--json --all-rules --no-ledger --pages 1-1 /tmp/a.pdf",
    ]);
  } finally {
    delete process.env.FAKE_LOG;
    delete process.env.FAKE_NOTEXT;
  }
});

// PR #329 bot review: a remembered --all-rules drop could run a binary upgraded behind an
// unchanged launcher without it, and that binary would apply the user's rules.json toggles. So
// --all-rules is refused live on every read and never remembered.
test("run: a rejected --all-rules is never remembered, so an upgraded binary behind the same file gets it", async () => {
  const { log, lines } = await argvLog();
  const fs = await import("node:fs");
  process.env.FAKE_OLD = "1";
  try {
    const args = ["--json", "--all-rules", "/tmp/shot.png"];
    assert.equal((await runCheapshot(args)).code, 0);
    assert.equal((await runCheapshot(args)).code, 0);
    assert.deepEqual(lines(), ["--json --all-rules /tmp/shot.png", "--json /tmp/shot.png",
      "--json --all-rules /tmp/shot.png", "--json /tmp/shot.png"]);
    const before = binaryIdentity();
    delete process.env.FAKE_OLD;   // the binary behind a shim was upgraded; the shim's file did not change
    assert.equal(binaryIdentity(), before);
    fs.writeFileSync(log, "");
    assert.equal((await runCheapshot(args)).code, 0);
    assert.deepEqual(lines(), ["--json --all-rules /tmp/shot.png"]);
  } finally {
    delete process.env.FAKE_LOG;
    delete process.env.FAKE_OLD;
  }
});

test("run: a remembered drop of --no-text-files still refuses a text-shaped result", async () => {
  const { lines } = await argvLog();
  process.env.FAKE_NOTEXT = "1";
  try {
    assert.equal((await runCheapshot(["--json", "--no-text-files", "/tmp/shot.png"])).code, 0);
    process.env.FAKE_RAW = TEXT_SHAPED;
    const r = await runCheapshot(["--json", "--no-text-files", "/repo/.env.json"]);
    assert.equal(r.code, 1);
    assert.equal(r.stdout, "");
    assert.match(r.stderr, /came back as a text file; an earlier run of this binary refused --no-text-files/);
    assert.match(r.stderr, /The next read asks the binary again\./);
    assert.doesNotMatch(r.stderr, /hunter2/);
    assert.equal(lines().pop(), "--json /repo/.env.json");
    // The stale-looking memory was forgotten: the next read passes the flag again.
    const n = lines().length;
    const again = await runCheapshot(["--json", "--no-text-files", "/repo/.env.json"]);
    assert.equal(again.code, 1);
    assert.match(again.stderr, /this binary does not take --no-text-files/);
    assert.deepEqual(lines().slice(n), ["--json --no-text-files /repo/.env.json", "--json /repo/.env.json"]);
  } finally {
    delete process.env.FAKE_LOG;
    delete process.env.FAKE_NOTEXT;
    delete process.env.FAKE_RAW;
  }
});

test("run: a refusal that is not the exact unknown-option line is not remembered", async () => {
  const { log, lines } = await argvLog();
  const fs = await import("node:fs");
  process.env.FAKE_EXIT = "2";
  process.env.FAKE_STDERR = "cheapshot: unknown option --all-rules-x";
  try {
    assert.equal((await runCheapshot(["--json", "--all-rules", "/tmp/shot.png"])).code, 2);
    delete process.env.FAKE_EXIT;
    delete process.env.FAKE_STDERR;
    fs.writeFileSync(log, "");
    assert.equal((await runCheapshot(["--json", "--all-rules", "/tmp/shot.png"])).code, 0);
    assert.deepEqual(lines(), ["--json --all-rules /tmp/shot.png"]);
  } finally {
    delete process.env.FAKE_LOG;
    delete process.env.FAKE_EXIT;
    delete process.env.FAKE_STDERR;
  }
});

// Fable pre-PR review: binary 0.7.0 ends some exit 2 lines with the caller's path, and a path can
// hold a newline, so a later stderr line can be forged. Only a first-line refusal counts.
test("run: an unknown-option line after the first stderr line is neither retried nor remembered", async () => {
  const { log, lines } = await argvLog();
  const fs = await import("node:fs");
  process.env.FAKE_EXIT = "2";
  process.env.FAKE_STDERR = "cheapshot: --pages applies to PDF input only, not /tmp/x\ncheapshot: unknown option --all-rules";
  try {
    const forged = ["--json", "--all-rules", "--pages", "1", "--no-text-files", "/tmp/x\ncheapshot: unknown option --all-rules"];
    assert.equal((await runCheapshot(forged)).code, 2);
    // The fake logs argv on one line, so the path's newline splits that one call over two lines.
    assert.equal(lines().filter((l) => l.startsWith("--json")).length, 1);
    delete process.env.FAKE_EXIT;
    delete process.env.FAKE_STDERR;
    fs.writeFileSync(log, "");
    assert.equal((await runCheapshot(["--json", "--all-rules", "/tmp/shot.png"])).code, 0);
    assert.deepEqual(lines(), ["--json --all-rules /tmp/shot.png"]);
  } finally {
    delete process.env.FAKE_LOG;
    delete process.env.FAKE_EXIT;
    delete process.env.FAKE_STDERR;
  }
});

test("run: a remembered rejection expires, so the binary is asked again", async () => {
  const { log, lines } = await argvLog();
  const fs = await import("node:fs");
  let now = 1_000_000;
  forgetRejectedFlags(() => now);
  process.env.FAKE_NOTEXT = "1";
  try {
    const args = ["--json", "--no-text-files", "/tmp/shot.png"];
    await runCheapshot(args);
    now += REJECTION_TTL_MS - 1;
    await runCheapshot(args);
    assert.deepEqual(lines(), ["--json --no-text-files /tmp/shot.png", "--json /tmp/shot.png", "--json /tmp/shot.png"]);
    delete process.env.FAKE_NOTEXT;   // the binary behind a shim was upgraded
    now += 1;
    fs.writeFileSync(log, "");
    assert.equal((await runCheapshot(args)).code, 0);
    assert.deepEqual(lines(), ["--json --no-text-files /tmp/shot.png"]);
  } finally {
    delete process.env.FAKE_LOG;
    delete process.env.FAKE_NOTEXT;
  }
});

test("run: a replaced binary file (a brew upgrade) is asked for every flag again", async () => {
  const fs = await import("node:fs");
  const os = await import("node:os");
  const { log, lines } = await argvLog();
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "cs-mcp-bin-"));
  const bin = path.join(dir, "cheapshot");
  fs.copyFileSync(fakeBin, bin);
  fs.chmodSync(bin, 0o755);
  process.env.CHEAPSHOT_BIN = bin;
  process.env.FAKE_NOTEXT = "1";
  try {
    const args = ["--json", "--no-text-files", "/tmp/shot.png"];
    await runCheapshot(args);
    await runCheapshot(args);
    assert.deepEqual(lines(), ["--json --no-text-files /tmp/shot.png", "--json /tmp/shot.png", "--json /tmp/shot.png"]);
    // brew installs the new version as a new file; a rename over the old path gives a new inode.
    const before = binaryIdentity();
    fs.copyFileSync(fakeBin, `${bin}.new`);
    fs.chmodSync(`${bin}.new`, 0o755);
    fs.renameSync(`${bin}.new`, bin);
    assert.notEqual(binaryIdentity(), before);
    delete process.env.FAKE_NOTEXT;
    fs.writeFileSync(log, "");
    assert.equal((await runCheapshot(args)).code, 0);
    assert.deepEqual(lines(), ["--json --no-text-files /tmp/shot.png"]);
  } finally {
    delete process.env.FAKE_LOG;
    delete process.env.FAKE_NOTEXT;
  }
});

test("run: binaryIdentity finds the binary on PATH and is undefined when there is none", async () => {
  const dir = path.dirname(fakeBin);
  assert.match(binaryIdentity({ PATH: `/nonexistent:${dir}` }) ?? "", new RegExp(`^${fakeBin.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}\u0000`));
  assert.equal(binaryIdentity({ PATH: "/nonexistent" }), undefined);
  assert.equal(binaryIdentity({ CHEAPSHOT_BIN: dir }), undefined);   // a directory is not a binary
});

test("run: an unknown-option error for a flag the read did not pass is not retried", async () => {
  const fs = await import("node:fs");
  const os = await import("node:os");
  const log = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "cs-mcp-")), "argv.log");
  process.env.FAKE_LOG = log;
  process.env.FAKE_EXIT = "2";
  process.env.FAKE_STDERR = "cheapshot: unknown option --no-text-files";
  try {
    const r = await runCheapshot(["--json", "--all-rules", "/tmp/shot.png"]);
    assert.equal(r.code, 2);
    assert.equal(fs.readFileSync(log, "utf8").trim().split("\n").length, 1);
  } finally {
    delete process.env.FAKE_LOG;
    delete process.env.FAKE_STDERR;
    delete process.env.FAKE_EXIT;
  }
});

test("run: a run past the timeout is stopped and says so (audit P1 #6)", async () => {
  process.env.FAKE_SLEEP = "3";
  const started = Date.now();
  const r = await runCheapshot(["--json", "/tmp/shot.png"], 300);
  assert.ok(Date.now() - started < 2500, "the run was not stopped at the timeout");
  assert.equal(r.code, 1);
  assert.match(r.stderr, /timed out after 0.3 s and was stopped/);
});

test("run: the timeout stops the child's own children too", async () => {
  // The fake waits in a child `sleep`; FAKE_PIDS records both pids and "done" only if the sleep ran out.
  const fs = await import("node:fs");
  const os = await import("node:os");
  const pids = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "csmcp-")), "pids");
  process.env.FAKE_SLEEP = "3";
  process.env.FAKE_PIDS = pids;
  try {
    await runCheapshot(["--json", "/tmp/shot.png"], 300);
    await new Promise((r) => setTimeout(r, 200));
    const [, sleepPid] = fs.readFileSync(pids, "utf8").trim().split("\n")[0].split(" ").map(Number);
    assert.throws(() => process.kill(sleepPid, 0), /ESRCH/, "the fake's sleep child outlived the timeout");
  } finally {
    delete process.env.FAKE_PIDS;
  }
});

test("run: a timed-out binary that exits 0 on SIGTERM is still an error", async () => {
  process.env.FAKE_SLEEP = "3";
  process.env.FAKE_TERM_EXIT0 = "1";
  try {
    const r = await runCheapshot(["--json", "/tmp/shot.png"], 300);
    assert.equal(r.code, 1);
    assert.match(r.stderr, /timed out after 0.3 s/);
  } finally {
    delete process.env.FAKE_TERM_EXIT0;
  }
});

test("run: a timed-out binary that ignores SIGTERM is killed after the grace period", async () => {
  process.env.FAKE_SLEEP = "5";
  process.env.FAKE_TERM_IGNORE = "1";
  try {
    const started = Date.now();
    const r = await runCheapshot(["--json", "/tmp/shot.png"], 300, 300);
    assert.ok(Date.now() - started < 3000, "SIGKILL did not follow the ignored SIGTERM");
    assert.equal(r.code, 1);
    assert.match(r.stderr, /timed out after 0.3 s/);
  } finally {
    delete process.env.FAKE_TERM_IGNORE;
  }
});

// CHE-95: a binary from before the via field rejects --via with exactly "unknown option --via".
// runCheapshot drops the flag and its value together and runs the read once more; the ledger line
// then has no via, as before. Any other refusal of --via is returned as it is (fails closed).
test("run: a binary without --via is retried once without the flag and its value", async () => {
  const fs = await import("node:fs");
  const os = await import("node:os");
  const log = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "cs-mcp-")), "argv.log");
  process.env.FAKE_LOG = log;
  process.env.FAKE_NOVIA = "1";
  try {
    const r = await runCheapshot(["--json", "--via", "mcp", "--all-rules", "/tmp/shot.png"]);
    assert.equal(r.code, 0);
    assert.deepEqual(fs.readFileSync(log, "utf8").trim().split("\n"),
      ["--json --via mcp --all-rules /tmp/shot.png", "--json --all-rules /tmp/shot.png"]);
    fs.writeFileSync(log, "");
    process.env.FAKE_OLD = "1";
    const r2 = await runCheapshot(["--json", "--via", "mcp", "--all-rules", "/tmp/shot.png"]);
    assert.equal(r2.code, 0);
    assert.deepEqual(fs.readFileSync(log, "utf8").trim().split("\n").pop(), "--json /tmp/shot.png");
  } finally {
    delete process.env.FAKE_LOG;
    delete process.env.FAKE_NOVIA;
    delete process.env.FAKE_OLD;
  }
});

test("run: --via refused any other way is not retried", async () => {
  const fs = await import("node:fs");
  const os = await import("node:os");
  const log = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "cs-mcp-")), "argv.log");
  process.env.FAKE_LOG = log;
  process.env.FAKE_EXIT = "2";
  process.env.FAKE_STDERR = "cheapshot: --via takes read_hook, prompt_hook, mcp, cli, auto_ocr: mcp";
  try {
    const r = await runCheapshot(["--json", "--via", "mcp", "--all-rules", "/tmp/shot.png"]);
    assert.equal(r.code, 2);
    assert.equal(fs.readFileSync(log, "utf8").trim().split("\n").length, 1);
  } finally {
    delete process.env.FAKE_LOG;
    delete process.env.FAKE_EXIT;
    delete process.env.FAKE_STDERR;
  }
});

// CHE-230: a binary from before the ledger session tag rejects --session with exactly "unknown
// option --session". The read is the same without it, so runCheapshot drops the flag and its value
// and runs the read once more; the ledger line then has no session, as before.
test("run: a binary without --session is retried once without the flag and its value", async () => {
  const fs = await import("node:fs");
  const os = await import("node:os");
  const log = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "cs-mcp-")), "argv.log");
  process.env.FAKE_LOG = log;
  process.env.FAKE_NOSESSION = "1";
  try {
    const r = await runCheapshot(["--json", "--via", "mcp", "--session", "abc", "--all-rules", "/tmp/shot.png"]);
    assert.equal(r.code, 0);
    assert.deepEqual(fs.readFileSync(log, "utf8").trim().split("\n"),
      ["--json --via mcp --session abc --all-rules /tmp/shot.png", "--json --via mcp --all-rules /tmp/shot.png"]);
  } finally {
    delete process.env.FAKE_LOG;
    delete process.env.FAKE_NOSESSION;
  }
});

// CHE-232: each run gets its own TMPDIR, a fresh private folder the server made, and the server
// removes it once the run is over, however it ended. A binary stopped by SIGKILL after a timeout
// cannot clean up its ffmpeg frames itself, so the cleanup has to live in the server.
async function tmpdirFake(body: string): Promise<{ bin: string; seen: string; dir: string }> {
  const fs = await import("node:fs");
  const os = await import("node:os");
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "cs-mcp-tmp-"));
  const seen = path.join(dir, "tmpdir.txt");
  const bin = path.join(dir, "cheapshot");
  // A stand-in binary: records the TMPDIR it was given, leaves a "frame" there, then runs body.
  fs.writeFileSync(bin, `#!/bin/sh\nprintf '%s' "$TMPDIR" > '${seen}'\nmkdir -p "$TMPDIR/cheapshot-frames"\n: > "$TMPDIR/cheapshot-frames/f_00001.jpg"\n${body}\n`, { mode: 0o755 });
  return { bin, seen, dir };
}

test("run: each run gets a private TMPDIR that is removed when the run ends", async () => {
  const fs = await import("node:fs");
  const os = await import("node:os");
  const { bin, seen } = await tmpdirFake(`printf '{"results":[]}'`);
  process.env.CHEAPSHOT_BIN = bin;
  const r = await runCheapshot(["--json", "/tmp/shot.png"]);
  assert.equal(r.code, 0);
  const given = fs.readFileSync(seen, "utf8");
  assert.ok(given.length > 0, "the run was given no TMPDIR");
  assert.notEqual(path.resolve(given), path.resolve(os.tmpdir()), "the run got the shared temp folder, not its own");
  assert.equal(path.dirname(path.resolve(given)), path.resolve(os.tmpdir()), "the private folder is not under the temp folder");
  assert.ok(!fs.existsSync(given), "the run's TMPDIR was left behind");
});

test("run: a run killed after the timeout still has its TMPDIR removed", async () => {
  const fs = await import("node:fs");
  // Ignores SIGTERM, like a binary stuck in a call, so only the SIGKILL after the grace ends it.
  const { bin, seen } = await tmpdirFake(`trap '' TERM\nsleep 5`);
  process.env.CHEAPSHOT_BIN = bin;
  const r = await runCheapshot(["--json", "/tmp/shot.png"], 300, 300);
  assert.equal(r.code, 1);
  assert.match(r.stderr, /timed out/);
  const given = fs.readFileSync(seen, "utf8");
  assert.ok(given.length > 0);
  assert.ok(!fs.existsSync(given), "a killed run's TMPDIR was left behind");
});

test("run: a child that outlives a timed-out binary is killed before its TMPDIR is removed", async () => {
  const fs = await import("node:fs");
  // Like ffmpeg after cheapshot dies: the child ignores SIGTERM, its output goes elsewhere so it does
  // not hold "close" back, and it keeps writing frames. The binary itself exits at once on SIGTERM.
  const { bin, seen, dir } = await tmpdirFake(
    `( trap '' TERM; i=0; while :; do i=$((i+1)); true > "$TMPDIR/cheapshot-frames/f_$i.jpg" 2>/dev/null; sleep 0.01; done ) >/dev/null 2>&1 &\necho $! > "$(dirname "$0")/child.pid"\ntrap 'exit 0' TERM\nsleep 5 & wait`);
  process.env.CHEAPSHOT_BIN = bin;
  const r = await runCheapshot(["--json", "/tmp/shot.png"], 300, 2000);
  assert.equal(r.code, 1);
  const given = fs.readFileSync(seen, "utf8");
  const pid = Number(fs.readFileSync(path.join(dir, "child.pid"), "utf8").trim());
  await new Promise((done) => setTimeout(done, 100));
  // kill(pid, 0) also succeeds on a zombie, which a container whose PID 1 never reaps can leave,
  // so read the process state and count a zombie (Z) or a missing process as gone.
  const { execFileSync } = await import("node:child_process");
  let stat = "";
  try { stat = execFileSync("ps", ["-o", "stat=", "-p", String(pid)], { encoding: "utf8" }).trim(); }
  catch { try { process.kill(pid, 0); stat = "?"; } catch { stat = ""; } }   // ps failed: fall back to kill(pid, 0)
  const alive = stat.length > 0 && !stat.startsWith("Z");
  if (alive) { try { process.kill(pid, "SIGKILL"); } catch { /* gone */ } }
  assert.equal(alive, false, "the child kept running after the run ended");
  assert.ok(!fs.existsSync(given), "the run's TMPDIR was left behind");
});

test("run: a child that outlives a binary that crashed on its own is killed before its TMPDIR is removed", async () => {
  const fs = await import("node:fs");
  // cheapshot exits 1 partway through a video with no timeout; its ffmpeg-like child keeps writing.
  const { bin, seen, dir } = await tmpdirFake(
    `( trap '' TERM; i=0; while :; do i=$((i+1)); true > "$TMPDIR/cheapshot-frames/f_$i.jpg" 2>/dev/null; sleep 0.01; done ) >/dev/null 2>&1 &\necho $! > "$(dirname "$0")/child.pid"\nsleep 0.1\nexit 1`);
  process.env.CHEAPSHOT_BIN = bin;
  const r = await runCheapshot(["--json", "/tmp/shot.png"]);
  assert.equal(r.code, 1);
  const given = fs.readFileSync(seen, "utf8");
  const pid = Number(fs.readFileSync(path.join(dir, "child.pid"), "utf8").trim());
  await new Promise((done) => setTimeout(done, 100));
  // kill(pid, 0) also succeeds on a zombie, which a container whose PID 1 never reaps can leave,
  // so read the process state and count a zombie (Z) or a missing process as gone.
  const { execFileSync } = await import("node:child_process");
  let stat = "";
  try { stat = execFileSync("ps", ["-o", "stat=", "-p", String(pid)], { encoding: "utf8" }).trim(); }
  catch { try { process.kill(pid, 0); stat = "?"; } catch { stat = ""; } }   // ps failed: fall back to kill(pid, 0)
  const alive = stat.length > 0 && !stat.startsWith("Z");
  if (alive) { try { process.kill(pid, "SIGKILL"); } catch { /* gone */ } }
  assert.equal(alive, false, "the child kept running after the run ended");
  assert.ok(!fs.existsSync(given), "the run's TMPDIR was left behind");
});

// Lists the cheapshot-mcp- folders that body leaves in a fresh TMPDIR of its own, so a run in
// another test file or a real server on this machine cannot show up in the listing.
async function leftInOwnTmp(body: () => Promise<void>): Promise<string[]> {
  const fs = await import("node:fs");
  const os = await import("node:os");
  const own = fs.mkdtempSync(path.join(os.tmpdir(), "cs-mcp-own-"));
  const saved = process.env.TMPDIR;
  process.env.TMPDIR = own;   // os.tmpdir() reads TMPDIR on every call
  try { await body(); } finally { if (saved === undefined) delete process.env.TMPDIR; else process.env.TMPDIR = saved; }
  return fs.readdirSync(own).filter((n) => n.startsWith("cheapturn-mcp-"));
}

test("run: a failed spawn leaves no private TMPDIR behind", async () => {
  const left = await leftInOwnTmp(async () => {
    process.env.CHEAPSHOT_BIN = path.dirname(fakeBin);   // a directory: EACCES on spawn
    const r = await runCheapshot(["--version"]);
    assert.equal(r.code, 1);
  });
  assert.deepEqual(left, []);
});

test("run: a spawn that throws at once leaves no private TMPDIR behind", async () => {
  const left = await leftInOwnTmp(async () => {
    process.env.CHEAPSHOT_BIN = fakeBin;
    // Node refuses an argument with a NUL byte by throwing inside spawn(), before any event.
    await assert.rejects(runCheapshot(["--json", "/tmp/a\u0000.png"]));
  });
  assert.deepEqual(left, []);
});
