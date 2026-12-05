/** Pure argument builders. Each returns the argv the binary gets, so they are testable with no process. */

import { randomUUID } from "node:crypto";

export const PAGE_CAP = 20;

export interface OcrInput {
  paths?: string[];
  newest?: { dir: string; count?: number };
  raw?: boolean;
  min_confidence?: number;
  pages?: string;
}

export interface VideoInput {
  path: string;
  scene?: number;
  max_frames?: number;
  dedupe?: number;
  raw?: boolean;
}

export interface LedgerInput { days?: number; by_mode?: boolean; by_session?: boolean; }

/** The environment variable a person sets to let the model ask for unredacted text (#290 item 3).
 *  It is read from the MCP server's own environment, which the model cannot change mid-session:
 *  it comes from the shell that started the host, or the "env" block of the MCP config. */
export const RAW_ENV = "CHEAPSHOT_ALLOW_RAW";

/** True only when a person has opted in to raw output for this server process. */
export function rawAllowed(env: NodeJS.ProcessEnv = process.env): boolean {
  return env[RAW_ENV] === "1";
}

/** Refuses raw: true unless a person opted in. The caller of these tools is the model, and text it
 *  has read can steer it, so "skip redaction" must not be a choice the model makes on its own. */
export function assertRawAllowed(raw: boolean | undefined, env: NodeJS.ProcessEnv = process.env): void {
  if (raw && !rawAllowed(env)) {
    throw new Error(`raw is off: redaction can only be skipped when a person sets ${RAW_ENV}=1 in the environment ` +
      `that starts the cheapshot MCP server. Ask the user; do not retry without raw unless redacted text is enough.`);
  }
}

/** Every read passes this (Ryan, Q5: "A. Agents get all rules"): presets and switches in
 *  rules.json never apply to what the model reads. They switch rules off only for a person's own
 *  CLI runs, `redact`, --clipboard and the apps. A binary older than 0.6.5 does not know the flag;
 *  runCheapshot then runs the read once more without it (see run.ts). */
export const ALL_RULES = "--all-rules";

/** Every cheapshot_ocr read of named paths passes this (PR #116 review). Since CS-13 the binary
 *  reads a text file (.txt, .json, .yaml, source) named in its file lane, and a tool call must not
 *  turn into a reader for every text file the server can open: Claude Code's Read deny rules would
 *  not cover it, and CHEAPSHOT_ALLOW_RAW would grant raw text of all of them. With the flag a text
 *  name goes to the image decoder, as before, so an image saved as shot.txt still reads. A binary
 *  from before the text lane does not know the flag and cannot read text anyway; runCheapshot
 *  then runs the read once more without it (see run.ts). */
export const NO_TEXT_FILES = "--no-text-files";

/** Every read the model asks for is tagged with where it came from (CHE-95), so the ledger can
 *  tell an MCP read from a Read hook saving. The page-count probe passes --no-ledger and writes no
 *  line, so it carries none (CHE-271). A binary from before the via field does not know the flag;
 *  runCheapshot then drops it and its value and runs the read once more (see run.ts), and the line
 *  is written untagged, which the ledger counts as real savings. */
export const VIA = "--via";
export const VIA_MCP = [VIA, "mcp"] as const;

/** Every read the model asks for is tagged with this server process's session id (CHE-230), so
 *  its ledger lines can be grouped by session like the Read hook's. MCP over stdio is told no host
 *  session id, so the id is minted once per server process: one id per server process, not per
 *  conversation. A host that keeps one server for its whole lifetime puts every conversation under
 *  the same id. Opaque to the binary. A binary from before the session tag
 *  does not know the flag; runCheapshot then drops it and its value and runs the read once more. */
export const SESSION = "--session";
export const SESSION_ID: string = randomUUID();
const SESSION_MCP = [SESSION, SESSION_ID] as const;

const PAGES = /^(\d+)(?:-(\d+))?$/;

export function parsePages(s: string): { lo: number; hi: number } {
  const m = PAGES.exec(s);
  if (!m) throw new Error(`pages must be N or N-M, got ${JSON.stringify(s)}`);
  const lo = Number(m[1]);
  const hi = m[2] === undefined ? lo : Number(m[2]);
  if (lo < 1 || hi < lo) throw new Error(`pages must be N or N-M with N >= 1, got ${JSON.stringify(s)}`);
  return { lo, hi };
}

/** Refuses a value the binary could read as an option. The caller of these tools is the model, and
 *  text it has read can steer it, so a path like "--raw" must never reach the command line (#290).
 *  Absolute paths never start with "-", and "-" (stdin) has no meaning for an MCP call. */
export function assertNotOption(what: string, value: string): void {
  if (value.startsWith("-")) throw new Error(`${what} must not start with "-", got ${JSON.stringify(value)}`);
}

/** newest.dir must be absolute. The binary reads a bare integer as a count, so "2024" would
 *  scan the cwd for the newest 2024 files instead of listing that directory (#15 review). */
export function assertAbsoluteDir(value: string): void {
  assertNotOption("newest.dir", value);
  if (!value.startsWith("/")) {
    throw new Error(`newest.dir must be an absolute path, got ${JSON.stringify(value)}`);
  }
}

export function ocrArgs(input: OcrInput, env: NodeJS.ProcessEnv = process.env): string[] {
  assertRawAllowed(input.raw, env);
  const hasPaths = Array.isArray(input.paths) && input.paths.length > 0;
  if (!hasPaths && !input.newest) throw new Error("cheapshot_ocr needs paths or newest");
  const args = ["--json", ...VIA_MCP, ...SESSION_MCP, ALL_RULES];
  if (input.raw) args.push("--raw");
  if (input.min_confidence !== undefined) args.push("--min-conf", String(input.min_confidence));
  if (input.pages !== undefined) {
    // An explicit range skips the page-count probe, so the cap is enforced here (audit P1 #5).
    const { lo, hi } = parsePages(input.pages);
    if (hi - lo + 1 > PAGE_CAP) {
      throw new Error(`pages ${JSON.stringify(input.pages)} spans ${hi - lo + 1} pages; cheapshot_ocr reads at most ${PAGE_CAP} pages at once. Ask for a narrower range, for example "${lo}-${lo + PAGE_CAP - 1}".`);
    }
    args.push("--pages", input.pages);
  }
  if (hasPaths) {
    const paths = input.paths as string[];
    // assertNotOption is the guard: no path can start with "-", so none can parse as a flag.
    // No "--" marker is sent, because cheapshot binaries older than #290 reject "--" as an
    // unknown option, and the npm package and the brew binary update separately.
    for (const p of paths) assertNotOption("each path", p);
    args.push(NO_TEXT_FILES, ...paths);
  } else {
    const n = input.newest as { dir: string; count?: number };
    assertAbsoluteDir(n.dir);
    args.push("--newest", n.dir);
    if (n.count !== undefined) args.push(String(n.count));
  }
  return args;
}

export function videoArgs(input: VideoInput, env: NodeJS.ProcessEnv = process.env): string[] {
  assertRawAllowed(input.raw, env);
  assertNotOption("path", input.path);
  const args = ["--json", ...VIA_MCP, ...SESSION_MCP, ALL_RULES];
  if (input.raw) args.push("--raw");
  if (input.scene !== undefined) args.push("--scene", String(input.scene));
  if (input.max_frames !== undefined) args.push("--max-frames", String(input.max_frames));
  if (input.dedupe !== undefined) args.push("--dedupe", String(input.dedupe));
  args.push("--video", input.path);
  return args;
}

export function ledgerArgs(input: LedgerInput): string[] {
  const args = ["--ledger", "--json"];
  if (input.days !== undefined) args.push("--days", String(input.days));
  if (input.by_mode) args.push("--by-mode");
  if (input.by_session) args.push("--by-session");
  return args;
}
