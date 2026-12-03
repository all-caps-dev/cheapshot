import { test, beforeEach } from "node:test";
import assert from "node:assert/strict";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { runCheapshot } from "../src/run.js";

const here = path.dirname(fileURLToPath(import.meta.url));
// dist/test/run.test.js -> ../../test/fake-bin/cheapshot (tests run from dist/).
const fakeBin = path.resolve(here, "..", "..", "test", "fake-bin", "cheapshot");

beforeEach(() => {
  process.env.CHEAPSHOT_BIN = fakeBin;
  delete process.env.FAKE_EXIT;
  delete process.env.FAKE_SLEEP;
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
    assert.match(m, /brew install all-caps-dev\/tap\/cheapshot/);
    return true;
  });
});

test("run: a bare cheapshot missing from PATH rejects with the PATH message", async () => {
  delete process.env.CHEAPSHOT_BIN;
  const savedPath = process.env.PATH;
  process.env.PATH = path.resolve(here, "no-such-dir");
  try {
    await assert.rejects(runCheapshot(["--version"]), /not found on PATH\. Install it: brew install/);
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
