import { test } from "node:test";
import assert from "node:assert/strict";
import { ledgerArgs } from "../src/args.js";

// CHE-231: the CLI ledger can split a window by session (--by-session); the MCP tool passes it on.
test("ledger: by_session adds the flag, and only when true", () => {
  assert.deepEqual(ledgerArgs({ by_session: true }), ["--ledger", "--json", "--by-session"]);
  assert.deepEqual(ledgerArgs({ by_session: false }), ["--ledger", "--json"]);
});

test("ledger: by_session combines with days and by_mode", () => {
  assert.deepEqual(ledgerArgs({ days: 7, by_mode: true, by_session: true }),
    ["--ledger", "--json", "--days", "7", "--by-mode", "--by-session"]);
});

test("quoteSessionId escapes what JSON.stringify leaves raw", async () => {
  const { quoteSessionId } = await import("../src/server.js");
  assert.equal(quoteSessionId("sess-a"), '"sess-a"');
  assert.equal(quoteSessionId("a\nb"), '"a\\nb"');
  assert.equal(quoteSessionId("a\u0085b\u009bc d e‮f​g﻿h"),
    '"a\\u0085b\\u009bc\\u2028d\\u2029e\\u202ef\\u200bg\\ufeffh"');
  assert.equal(quoteSessionId("café ✓"), '"café ✓"');
  // Astral format characters (tag block, musical symbol formatting) escape as surrogate pairs
  // and round-trip through JSON.parse.
  const astral = "a\u{E0001}b\u{1D173}c";
  assert.equal(quoteSessionId(astral), '"a\\udb40\\udc01b\\ud834\\udd73c"');
  assert.equal(JSON.parse(quoteSessionId(astral)), astral);
});
