import { test } from "node:test";
import assert from "node:assert/strict";
import { ocrArgs, videoArgs, ledgerArgs, PAGE_CAP, rawAllowed, SESSION_ID } from "../src/args.js";

// A person opted in to raw output (#290 item 3). Tests that want --raw pass this env explicitly.
const OPTED_IN = { CHEAPSHOT_ALLOW_RAW: "1" };

test("ocr: paths with defaults", () => {
  assert.deepEqual(ocrArgs({ paths: ["/tmp/a.png", "/tmp/b.jpg"] }), ["--json", "--via", "mcp", "--session", SESSION_ID, "--all-rules", "--no-text-files", "/tmp/a.png", "/tmp/b.jpg"]);
});

test("ocr: raw, min_confidence, pages", () => {
  assert.deepEqual(ocrArgs({ paths: ["/tmp/r.pdf"], raw: true, min_confidence: 0.5, pages: "3-5" }, OPTED_IN),
    ["--json", "--via", "mcp", "--session", SESSION_ID, "--all-rules", "--raw", "--min-conf", "0.5", "--pages", "3-5", "--no-text-files", "/tmp/r.pdf"]);
});

test("ocr: newest with dir and count", () => {
  assert.deepEqual(ocrArgs({ newest: { dir: "/Users/me/Desktop", count: 2 } }),
    ["--json", "--via", "mcp", "--session", SESSION_ID, "--all-rules", "--newest", "/Users/me/Desktop", "2"]);
});

test("ocr: neither paths nor newest is an error", () => {
  assert.throws(() => ocrArgs({}), /paths or newest/);
  assert.throws(() => ocrArgs({ paths: [] }), /paths or newest/);
});

test("ocr: pages must look like N or N-M", () => {
  assert.throws(() => ocrArgs({ paths: ["/tmp/r.pdf"], pages: "three" }), /pages/);
  assert.throws(() => ocrArgs({ paths: ["/tmp/r.pdf"], pages: "5-3" }), /pages/);
});

test("video: defaults and every flag", () => {
  assert.deepEqual(videoArgs({ path: "/tmp/s.mp4" }), ["--json", "--via", "mcp", "--session", SESSION_ID, "--all-rules", "--video", "/tmp/s.mp4"]);
  assert.deepEqual(videoArgs({ path: "/tmp/s.mp4", scene: 0.3, max_frames: 50, dedupe: 0.8, raw: true }, OPTED_IN),
    ["--json", "--via", "mcp", "--session", SESSION_ID, "--all-rules", "--raw", "--scene", "0.3", "--max-frames", "50", "--dedupe", "0.8", "--video", "/tmp/s.mp4"]);
});

test("ledger: with and without days", () => {
  assert.deepEqual(ledgerArgs({}), ["--ledger", "--json"]);
  assert.deepEqual(ledgerArgs({ days: 7 }), ["--ledger", "--json", "--days", "7"]);
});

test("ledger: by_mode adds the flag, and only when true", () => {
  assert.deepEqual(ledgerArgs({ by_mode: true }), ["--ledger", "--json", "--by-mode"]);
  assert.deepEqual(ledgerArgs({ by_mode: false }), ["--ledger", "--json"]);
  assert.deepEqual(ledgerArgs({ days: 7, by_mode: true }), ["--ledger", "--json", "--days", "7", "--by-mode"]);
});

test("page cap is 20", () => {
  assert.equal(PAGE_CAP, 20);
});

// Fleet #290: a paths entry that looks like a flag must never reach the binary as a flag.
// The caller of cheapshot_ocr is the model, so ["--raw", "--text", "/etc/hosts"] would read
// any file with redaction off.
test("ocr: a path that starts with a dash is refused", () => {
  assert.throws(() => ocrArgs({ paths: ["--raw", "/tmp/a.png"] }), /must not start with "-"/);
  assert.throws(() => ocrArgs({ paths: ["--raw", "--text", "/etc/hosts"] }), /must not start with "-"/);
  assert.throws(() => ocrArgs({ paths: ["/tmp/a.png", "-"] }), /must not start with "-"/);
  assert.throws(() => ocrArgs({ paths: ["--rules=/tmp/x.json"] }), /must not start with "-"/);
});

// No "--" marker: binaries older than #290 reject it, and assertNotOption already keeps every
// path from parsing as a flag.
test("ocr: paths are sent without an end-of-options marker", () => {
  const args = ocrArgs({ paths: ["/tmp/a.png", "/tmp/b.jpg"] });
  assert.deepEqual(args, ["--json", "--via", "mcp", "--session", SESSION_ID, "--all-rules", "--no-text-files", "/tmp/a.png", "/tmp/b.jpg"]);
  assert.ok(!args.includes("--"), "older binaries reject --");
  assert.ok(!args.includes("--raw"), "redaction stays on by default");
});

test("ocr: a newest dir that starts with a dash is refused", () => {
  assert.throws(() => ocrArgs({ newest: { dir: "--raw" } }), /must not start with "-"/);
});

// Fleet #15 review: the binary reads a bare integer as a count, so "2024" would scan the cwd
// for the newest 2024 files instead of listing that directory.
test("ocr: newest dir must be an absolute path", () => {
  assert.throws(() => ocrArgs({ newest: { dir: "2024" } }), /must be an absolute path/);
  assert.throws(() => ocrArgs({ newest: { dir: "shots", count: 2 } }), /must be an absolute path/);
  assert.throws(() => ocrArgs({ newest: { dir: "." } }), /must be an absolute path/);
  assert.throws(() => ocrArgs({ newest: { dir: "~" } }), /must be an absolute path/);
  assert.deepEqual(ocrArgs({ newest: { dir: "/tmp/shots" } }), ["--json", "--via", "mcp", "--session", SESSION_ID, "--all-rules", "--newest", "/tmp/shots"]);
});

test("video: a path that starts with a dash is refused", () => {
  assert.throws(() => videoArgs({ path: "--raw" }), /must not start with "-"/);
  assert.throws(() => videoArgs({ path: "-x.mp4" }), /must not start with "-"/);
});

// Fleet #290 item 3: the model must not be able to switch redaction off on its own.
test("raw: refused unless CHEAPSHOT_ALLOW_RAW=1 is in the server environment", () => {
  assert.throws(() => ocrArgs({ paths: ["/tmp/a.png"], raw: true }, {}), /raw is off.*CHEAPSHOT_ALLOW_RAW=1/);
  assert.throws(() => videoArgs({ path: "/tmp/s.mp4", raw: true }, {}), /raw is off/);
  // Anything other than exactly "1" is not an opt-in.
  for (const v of ["0", "true", "yes", ""]) {
    assert.throws(() => ocrArgs({ paths: ["/tmp/a.png"], raw: true }, { CHEAPSHOT_ALLOW_RAW: v }), /raw is off/);
  }
  assert.equal(rawAllowed({ CHEAPSHOT_ALLOW_RAW: "1" }), true);
  assert.equal(rawAllowed({}), false);
});

test("raw: false or absent never needs the opt-in", () => {
  assert.deepEqual(ocrArgs({ paths: ["/tmp/a.png"], raw: false }, {}), ["--json", "--via", "mcp", "--session", SESSION_ID, "--all-rules", "--no-text-files", "/tmp/a.png"]);
  assert.deepEqual(videoArgs({ path: "/tmp/s.mp4" }, {}), ["--json", "--via", "mcp", "--session", SESSION_ID, "--all-rules", "--video", "/tmp/s.mp4"]);
});

// CHE-62 (Ryan, Q5: "A. Agents get all rules"): every read the model asks for passes --all-rules,
// raw or not, so rules.json switches never thin out what it sees. The ledger is not a read.
test("args: every read passes --all-rules", () => {
  assert.ok(ocrArgs({ paths: ["/tmp/a.png"] }, {}).includes("--all-rules"));
  assert.ok(ocrArgs({ newest: { dir: "/tmp/shots" } }, {}).includes("--all-rules"));
  assert.ok(ocrArgs({ paths: ["/tmp/a.png"], raw: true }, { CHEAPSHOT_ALLOW_RAW: "1" }).includes("--all-rules"));
  assert.ok(videoArgs({ path: "/tmp/s.mp4" }, {}).includes("--all-rules"));
  assert.ok(!ledgerArgs({}).includes("--all-rules"));
});

test("ocr: an explicit pages range wider than the cap is refused (audit P1 #5)", () => {
  assert.throws(() => ocrArgs({ paths: ["/tmp/r.pdf"], pages: "1-21" }), /21 pages.*at most 20.*"1-20"/);
  assert.throws(() => ocrArgs({ paths: ["/tmp/r.pdf"], pages: "1-500" }), /500 pages/);
  // Exactly the cap is fine, wherever it starts.
  assert.deepEqual(ocrArgs({ paths: ["/tmp/r.pdf"], pages: "31-50" }),
    ["--json", "--via", "mcp", "--session", SESSION_ID, "--all-rules", "--pages", "31-50", "--no-text-files", "/tmp/r.pdf"]);
});

// PR #116 review: a text reader in the CLI must not widen what the model's tool call can read.
// Every paths read passes --no-text-files, raw or not, so .txt/.json/source names go to the image
// decoder and fail as before. --newest only picks image and PDF names, so it needs no flag.
test("args: every paths read passes --no-text-files, right before the paths", () => {
  for (const a of [ocrArgs({ paths: ["/tmp/a.json"] }, {}),
                   ocrArgs({ paths: ["/tmp/a.png"], raw: true, pages: "1-2" }, OPTED_IN)]) {
    assert.equal(a[a.indexOf("--no-text-files") + 1], a[a.length - 1]);
  }
  assert.ok(!ocrArgs({ newest: { dir: "/tmp/shots" } }, {}).includes("--no-text-files"));
  assert.ok(!videoArgs({ path: "/tmp/s.mp4" }, {}).includes("--no-text-files"));
});

// CHE-95: every read the model asks for is tagged --via mcp, so the ledger can tell an MCP read
// from a Read hook saving. The ledger report itself is not a read and takes no --via.
test("args: every read passes --via mcp; the ledger report does not", () => {
  const tagged = (a: string[]) => { const i = a.indexOf("--via"); return i >= 0 && a[i + 1] === "mcp"; };
  assert.ok(tagged(ocrArgs({ paths: ["/tmp/a.png"] }, {})));
  assert.ok(tagged(ocrArgs({ newest: { dir: "/tmp/shots" } }, {})));
  assert.ok(tagged(videoArgs({ path: "/tmp/s.mp4" }, {})));
  assert.ok(!ledgerArgs({}).includes("--via"));
});

// CHE-230: every read the model asks for carries --session with this server process's id, so its
// ledger lines are tagged like the Read hook's. MCP over stdio is told no host session id, so the
// id is minted once per server process: one id for every read in one host session. The ledger
// report is not a read, and the binary refuses --session with --ledger.
test("args: every read passes --session with one id per server process; the ledger report does not", () => {
  const session = (a: string[]) => { const i = a.indexOf("--session"); return i >= 0 ? a[i + 1] : undefined; };
  assert.match(SESSION_ID, /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/);
  assert.equal(session(ocrArgs({ paths: ["/tmp/a.png"] }, {})), SESSION_ID);
  assert.equal(session(ocrArgs({ newest: { dir: "/tmp/shots" } }, {})), SESSION_ID);
  assert.equal(session(videoArgs({ path: "/tmp/s.mp4" }, {})), SESSION_ID);
  assert.ok(!ledgerArgs({}).includes("--session"));
  assert.ok(!ledgerArgs({ by_session: true, by_mode: true, days: 3 }).includes("--session"));
});
