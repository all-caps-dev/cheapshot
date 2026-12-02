import { test, before } from "node:test";
import assert from "node:assert/strict";
import path from "node:path";
import fs from "node:fs";
import os from "node:os";
import { fileURLToPath } from "node:url";
import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { InMemoryTransport } from "@modelcontextprotocol/sdk/inMemory.js";
import { createServer } from "../src/server.js";

const here = path.dirname(fileURLToPath(import.meta.url));
// dist/test/server.test.js -> ../../test/fake-bin holds the fake binary (tests run from dist/).
const fakeBin = path.resolve(here, "..", "..", "test", "fake-bin");

type ToolResult = { content: Array<{ type: string; text?: string }>; structuredContent?: Record<string, unknown>; isError?: boolean };

async function connected(): Promise<Client> {
  const [ct, st] = InMemoryTransport.createLinkedPair();
  const server = createServer();
  await server.connect(st);
  const client = new Client({ name: "test", version: "0" });
  await client.connect(ct);
  return client;
}

before(() => {
  process.env.PATH = `${fakeBin}${path.delimiter}${process.env.PATH ?? ""}`;
  delete process.env.CHEAPSHOT_BIN;
});

// The handshake reports the package version, so a host can tell which build (and which #290 fix) runs.
test("serverInfo.version matches package.json", async () => {
  const c = await connected();
  const pkg = JSON.parse(fs.readFileSync(path.resolve(here, "..", "..", "package.json"), "utf8")) as { version: string };
  assert.equal(c.getServerVersion()?.version, pkg.version);
});

test("lists the three tools and the ledger resource", async () => {
  const c = await connected();
  const tools = (await c.listTools()).tools.map((t) => t.name).sort();
  assert.deepEqual(tools, ["cheapshot_ledger", "cheapshot_ocr", "cheapshot_video"]);
  const res = (await c.listResources()).resources.map((r) => r.uri);
  assert.deepEqual(res, ["cheapshot://ledger"]);
});

test("cheapshot_ocr returns redacted text and the --json payload as structuredContent", async () => {
  const c = await connected();
  const r = (await c.callTool({ name: "cheapshot_ocr", arguments: { paths: ["/tmp/shot.png"] } })) as ToolResult;
  assert.equal(r.isError ?? false, false);
  assert.equal(r.content[0].type, "text");
  assert.match(r.content[0].text ?? "", /hello world\nkey \[AWS_KEY\]/);
  const sc = r.structuredContent as { version: string; results: Array<{ file: string; lines: unknown[] }>; image_tokens: number; text_tokens: number };
  assert.equal(sc.version, "0.6.1");   // the shared fake's default FAKE_VERSION
  assert.equal(sc.image_tokens, 1018);
  assert.equal(sc.text_tokens, 37);
  assert.equal(sc.results[0].file, "/tmp/shot.png");
  assert.equal(sc.results[0].lines.length, 2);
});

test("cheapshot_ocr with pages on a pdf carries source and pages", async () => {
  const c = await connected();
  const r = (await c.callTool({ name: "cheapshot_ocr", arguments: { paths: ["/tmp/report.pdf"], pages: "1-3" } })) as ToolResult;
  const sc = r.structuredContent as { results: Array<{ source: { pages: number; sha256: string }; pages: Array<{ lane: string }> }> };
  assert.equal(sc.results[0].source.sha256, "ab12");
  assert.equal(sc.results[0].pages[0].lane, "text");
});

test("cheapshot_ocr refuses a big pdf with no pages", async () => {
  process.env.FAKE_PAGES = "42";
  try {
    const c = await connected();
    const r = (await c.callTool({ name: "cheapshot_ocr", arguments: { paths: ["/tmp/report.pdf"] } })) as ToolResult;
    assert.equal(r.isError, true);
    assert.match(r.content[0].text ?? "", /42 pages/);
    assert.match(r.content[0].text ?? "", /pages/);
  } finally {
    delete process.env.FAKE_PAGES;
  }
});

test("cheapshot_ocr with neither paths nor newest is an error result", async () => {
  const c = await connected();
  const r = (await c.callTool({ name: "cheapshot_ocr", arguments: {} })) as ToolResult;
  assert.equal(r.isError, true);
  assert.match(r.content[0].text ?? "", /paths or newest/);
});

test("cheapshot_ocr reports a binary failure as an error result", async () => {
  process.env.FAKE_EXIT = "1";
  try {
    const c = await connected();
    const r = (await c.callTool({ name: "cheapshot_ocr", arguments: { paths: ["/tmp/shot.png"] } })) as ToolResult;
    assert.equal(r.isError, true);
    assert.match(r.content[0].text ?? "", /fake failure/);
  } finally {
    delete process.env.FAKE_EXIT;
  }
});

test("cheapshot_video returns the transcript and segments", async () => {
  const c = await connected();
  const r = (await c.callTool({ name: "cheapshot_video", arguments: { path: "/tmp/screen.mp4", scene: 0.3 } })) as ToolResult;
  assert.equal(r.isError ?? false, false);
  assert.match(r.content[0].text ?? "", /\[00:12\]\ntests pass/);
  const sc = r.structuredContent as { results: Array<{ segments: unknown[]; frames: number }> };
  assert.equal(sc.results[0].segments.length, 2);
  assert.equal(sc.results[0].frames, 2);
});

test("cheapshot_ledger returns the summary", async () => {
  const c = await connected();
  const r = (await c.callTool({ name: "cheapshot_ledger", arguments: { days: 7 } })) as ToolResult;
  assert.equal(r.isError ?? false, false);
  assert.match(r.content[0].text ?? "", /41200/);
  const sc = r.structuredContent as { saved: number; window_days: number };
  assert.equal(sc.saved, 41200);
  assert.equal(sc.window_days, 7);
});

test("cheapshot_ledger by_mode adds the split to the text and the payload", async () => {
  const c = await connected();
  const r = (await c.callTool({ name: "cheapshot_ledger", arguments: { days: 7, by_mode: true } })) as ToolResult;
  assert.equal(r.isError ?? false, false);
  const text = r.content[0].text ?? "";
  assert.match(text, /saved 41200 tokens \(85%\)/);
  assert.match(text, /\n {2}video: 36000 tokens \(90%\) over 4 runs and 20 inputs/);
  assert.match(text, /\n {2}image: 5200 tokens \(65%\) over 27 runs and 11 inputs/);
  const sc = r.structuredContent as { saved: number; modes: Array<{ mode: string; saved: number }> };
  assert.equal(sc.modes.length, 2);
  assert.equal(sc.modes.reduce((a, m) => a + m.saved, 0), sc.saved);
});

test("cheapshot_ledger without by_mode is one line and carries no modes", async () => {
  const c = await connected();
  const r = (await c.callTool({ name: "cheapshot_ledger", arguments: {} })) as ToolResult;
  assert.equal((r.content[0].text ?? "").includes("\n"), false);
  assert.equal((r.structuredContent as Record<string, unknown>).modes, undefined);
});

test("cheapshot_ledger by_mode reaches the binary as --by-mode", async () => {
  const log = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "cheapshot-mcp-")), "argv.log");
  process.env.FAKE_LOG = log;
  try {
    const c = await connected();
    await c.callTool({ name: "cheapshot_ledger", arguments: { by_mode: true } });
    assert.match(fs.readFileSync(log, "utf8").trim(), /^--ledger --json --by-mode$/);
  } finally {
    delete process.env.FAKE_LOG;
  }
});

test("cheapshot://ledger resource is the summary as JSON", async () => {
  const c = await connected();
  const r = await c.readResource({ uri: "cheapshot://ledger" });
  const item = r.contents[0] as { uri: string; mimeType?: string; text?: string };
  assert.equal(item.uri, "cheapshot://ledger");
  assert.equal(item.mimeType, "application/json");
  assert.equal(JSON.parse(item.text ?? "{}").saved, 41200);
});

test("cheapshot_ocr newest without dir is an error result, never bare --newest", async () => {
  const c = await connected();
  const r = (await c.callTool({ name: "cheapshot_ocr", arguments: { newest: { count: 2 } } })) as ToolResult;
  assert.equal(r.isError, true);
  assert.match(r.content[0].text ?? "", /dir/);
});

test("cheapshot_ocr newest: a newest pdf over the cap is refused", async () => {
  process.env.FAKE_PAGES = "42";
  try {
    const c = await connected();
    const r = (await c.callTool({ name: "cheapshot_ocr", arguments: { newest: { dir: "/tmp/inbox" } } })) as ToolResult;
    assert.equal(r.isError, true);
    assert.match(r.content[0].text ?? "", /\/tmp\/report\.pdf has 42 pages/);
  } finally {
    delete process.env.FAKE_PAGES;
  }
});

test("cheapshot_ocr newest: the real run gets the probed paths, not --newest", async () => {
  const log = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "cheapshot-mcp-")), "argv.log");
  process.env.FAKE_PAGES = "3";
  process.env.FAKE_LOG = log;
  try {
    const c = await connected();
    const r = (await c.callTool({ name: "cheapshot_ocr", arguments: { newest: { dir: "/tmp/inbox", count: 2 } } })) as ToolResult;
    assert.equal(r.isError ?? false, false);
    const sc = r.structuredContent as { results: Array<{ file: string; source: { pages: number } }> };
    assert.equal(sc.results[0].source.pages, 3);
    const calls = fs.readFileSync(log, "utf8").trim().split("\n");
    assert.equal(calls.length, 2);
    assert.match(calls[0], /--no-ledger --pages 1-1 --newest \/tmp\/inbox 2$/);
    assert.equal(calls[1], "--json --all-rules /tmp/report.pdf");
  } finally {
    delete process.env.FAKE_PAGES;
    delete process.env.FAKE_LOG;
  }
});

test("cheapshot_ocr partial failure: isError, the error entry, and the file: error line", async () => {
  process.env.FAKE_PARTIAL = "1";
  try {
    const c = await connected();
    const r = (await c.callTool({ name: "cheapshot_ocr", arguments: { paths: ["/tmp/shot.png", "/tmp/missing.png"] } })) as ToolResult;
    assert.equal(r.isError, true);
    const sc = r.structuredContent as { results: Array<{ file: string; error?: string }> };
    assert.equal(sc.results[1].error, "no such file");
    assert.match(r.content[0].text ?? "", /hello world/);
    assert.match(r.content[0].text ?? "", /\/tmp\/missing\.png: no such file/);
  } finally {
    delete process.env.FAKE_PARTIAL;
  }
});

test("cheapshot_ocr: a usage error (exit 2) is an error result with the stderr text", async () => {
  process.env.FAKE_EXIT = "2";
  try {
    const c = await connected();
    const r = (await c.callTool({ name: "cheapshot_ocr", arguments: { paths: ["/tmp/shot.png"] } })) as ToolResult;
    assert.equal(r.isError, true);
    assert.equal(r.content[0].text, "cheapshot: fake failure");
  } finally {
    delete process.env.FAKE_EXIT;
  }
});

test("cheapshot_ocr text is the payload text alone, no stats line", async () => {
  const c = await connected();
  const r = (await c.callTool({ name: "cheapshot_ocr", arguments: { paths: ["/tmp/shot.png"] } })) as ToolResult;
  assert.equal(r.content[0].text, "hello world\nkey [AWS_KEY]");
});

test("cheapshot://ledger resource reports non-JSON stdout as an error object", async () => {
  process.env.FAKE_RAW = "not json";
  try {
    const c = await connected();
    const r = await c.readResource({ uri: "cheapshot://ledger" });
    const item = r.contents[0] as { text?: string };
    assert.equal(JSON.parse(item.text ?? "{}").error, "cheapshot printed no JSON");
  } finally {
    delete process.env.FAKE_RAW;
  }
});

// Fleet #290: the exploit from the card. The binary must never run, so nothing is read raw.
test("cheapshot_ocr: flag-shaped paths are an error result and the binary never runs", async () => {
  const log = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "cheapshot-mcp-")), "argv.log");
  process.env.FAKE_LOG = log;
  try {
    const c = await connected();
    const r = (await c.callTool({ name: "cheapshot_ocr", arguments: { paths: ["--raw", "--text", "/etc/hosts"] } })) as ToolResult;
    assert.equal(r.isError, true);
    assert.match(r.content[0].text ?? "", /must not start with "-"/);
    assert.equal(fs.existsSync(log), false, "the binary was called");
  } finally {
    delete process.env.FAKE_LOG;
  }
});

test("cheapshot_ocr: a pdf probe sends no -- marker, so older binaries still work", async () => {
  const log = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "cheapshot-mcp-")), "argv.log");
  process.env.FAKE_PAGES = "3";
  process.env.FAKE_LOG = log;
  try {
    const c = await connected();
    await c.callTool({ name: "cheapshot_ocr", arguments: { paths: ["/tmp/report.pdf"] } });
    const calls = fs.readFileSync(log, "utf8").trim().split("\n");
    assert.equal(calls[0], "--json --all-rules --no-ledger --pages 1-1 /tmp/report.pdf");
    assert.equal(calls[1], "--json --all-rules /tmp/report.pdf");
  } finally {
    delete process.env.FAKE_PAGES;
    delete process.env.FAKE_LOG;
  }
});

// Fleet #290 item 3: raw from the model is an error result, and the binary never runs.
test("cheapshot_ocr and cheapshot_video: raw without the opt-in is refused before the binary runs", async () => {
  const log = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "cheapshot-mcp-")), "argv.log");
  process.env.FAKE_LOG = log;
  delete process.env.CHEAPSHOT_ALLOW_RAW;
  try {
    const c = await connected();
    const o = (await c.callTool({ name: "cheapshot_ocr", arguments: { paths: ["/tmp/shot.png"], raw: true } })) as ToolResult;
    assert.equal(o.isError, true);
    assert.match(o.content[0].text ?? "", /CHEAPSHOT_ALLOW_RAW=1/);
    const v = (await c.callTool({ name: "cheapshot_video", arguments: { path: "/tmp/screen.mp4", raw: true } })) as ToolResult;
    assert.equal(v.isError, true);
    assert.equal(fs.existsSync(log), false, "the binary was called");
  } finally {
    delete process.env.FAKE_LOG;
  }
});

test("cheapshot_ocr: raw with CHEAPSHOT_ALLOW_RAW=1 reaches the binary as --raw", async () => {
  const log = path.join(fs.mkdtempSync(path.join(os.tmpdir(), "cheapshot-mcp-")), "argv.log");
  process.env.FAKE_LOG = log;
  process.env.CHEAPSHOT_ALLOW_RAW = "1";
  try {
    const c = await connected();
    const r = (await c.callTool({ name: "cheapshot_ocr", arguments: { paths: ["/tmp/shot.png"], raw: true } })) as ToolResult;
    assert.equal(r.isError ?? false, false);
    assert.equal(fs.readFileSync(log, "utf8").trim(), "--json --all-rules --raw /tmp/shot.png");
  } finally {
    delete process.env.FAKE_LOG;
    delete process.env.CHEAPSHOT_ALLOW_RAW;
  }
});
