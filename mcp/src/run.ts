import { spawn, type ChildProcessByStdio } from "node:child_process";
import type { Readable } from "node:stream";
import { accessSync, constants, mkdtempSync, rmSync, statSync } from "node:fs";
import { tmpdir } from "node:os";
import { delimiter, join, resolve } from "node:path";
import { ALL_RULES, NO_TEXT_FILES, SESSION, VIA } from "./args.js";

export interface RunResult { code: number; stdout: string; stderr: string; }

const MAX_OUTPUT = 64 * 1024 * 1024;
/** Longest one binary run may take before it is stopped (SIGTERM), so a hung Vision pass or a
 *  stuck ffmpeg cannot hold an MCP call open forever (audit P1 #6). Ten minutes covers a long
 *  screen recording; a screenshot or a 20-page range takes seconds. */
export const RUN_TIMEOUT_MS = 10 * 60 * 1000;
/** How long a stopped group gets to exit after SIGTERM before it is sent SIGKILL, so a process
 *  that ignores or blocks on SIGTERM cannot hold the call open either. */
export const KILL_GRACE_MS = 5 * 1000;
const INSTALL = "Install it: brew install all-caps-dev/tap/cheapturn"
  + '. Already installed? Set CHEAPSHOT_BIN to the path that "command -v cheapturn || command -v cheapshot" prints, then restart the app';

/** Runs the cheapshot binary found on PATH (or CHEAPSHOT_BIN) and captures everything. Never throws
 *  on a non-zero exit; the caller reads `code`. Throws only when the binary cannot be found. Any other
 *  spawn failure (EACCES, a signal) resolves with code 1 and the failure message appended to stderr. */
export async function runCheapshot(args: string[], timeoutMs: number = RUN_TIMEOUT_MS, graceMs: number = KILL_GRACE_MS): Promise<RunResult> {
  // CHE-286: a flag this binary already rejected in this server process is dropped up front, so
  // an old binary costs one spawn per read, not two (four for a PDF: probe plus read). The memory
  // is keyed on the binary file itself (binaryIdentity), so a brew upgrade mid-session, which
  // swaps the file, starts over with every flag. A rejection is also forgotten after
  // REJECTION_TTL_MS, so a binary upgraded behind a launcher that keeps its own file (a wrapper
  // script or a version-manager shim) is asked again within that time. --all-rules is never
  // remembered (see REMEMBERED): nothing checks it after the run, so it is refused live every time.
  const identity = binaryIdentity();
  const now = clock();
  const known = identity === undefined ? undefined : rejectedFlags.get(identity);
  let current = args;
  const droppedFromMemory = new Set<string>();
  for (const [flag, at] of known ?? []) {
    if (now - at >= REJECTION_TTL_MS) { known?.delete(flag); continue; }
    if (current.includes(flag)) { current = dropFlag(current, flag); droppedFromMemory.add(flag); }
  }
  let run = await runOnce(current, timeoutMs, graceMs);
  // An older binary rejects a flag it does not know with exactly "cheapshot: unknown option <flag>"
  // and exit 2. For the flags in DROPPABLE that is safe to answer by running the same read once
  // more without it, because such a binary already behaves as the flag asks. Each flag is dropped
  // at most once; any other failure is returned as it is.
  for (let i = 0; i < DROPPABLE.length && run.code === 2; i++) {
    const flag = DROPPABLE.find((f) => current.includes(f) && rejectsFlag(run.stderr, f));
    if (flag === undefined) break;
    if (identity !== undefined && REMEMBERED.includes(flag)) {
      const seen = rejectedFlags.get(identity) ?? new Map<string, number>();
      seen.set(flag, clock());
      rejectedFlags.set(identity, seen);
    }
    current = dropFlag(current, flag);
    run = await runOnce(current, timeoutMs, graceMs);
  }
  // A read that asked for --no-text-files must never return a file's text, whether the binary took
  // the flag or it was dropped (CHE-328). Dropping it rests on the binary having no text reader; a
  // build that has the reader but not the flag (or a later rename) would break that, and a binary
  // that takes the flag but ignores it would too. Any result in the --text shape fails the whole
  // run, and its stdout (the file's text) is dropped. The check is a JSON parse of output the
  // server parses anyway, so it runs on every such read.
  if (args.includes(NO_TEXT_FILES)) {
    const files = textShapedFiles(run.stdout);
    if (files.length > 0) {
      // A drop that came from memory may be stale: the binary behind the same launcher file may
      // have been upgraded since. Forget it, so the next read asks the binary again.
      const remembered = droppedFromMemory.has(NO_TEXT_FILES);
      if (remembered && identity !== undefined) rejectedFlags.get(identity)?.delete(NO_TEXT_FILES);
      const why = current.includes(NO_TEXT_FILES)
        ? `the read passed ${NO_TEXT_FILES}, so the result was refused`
        : remembered
          ? `an earlier run of this binary refused ${NO_TEXT_FILES}, so it was not passed and the result was refused. The next read asks the binary again.`
          : `this binary does not take ${NO_TEXT_FILES}, so the result was refused. Update cheapturn.`;
      const lines = files.map((f) => `cheapturn: ${f} came back as a text file; ${why}`);
      return { code: 1, stdout: "", stderr: appendLine(run.stderr, lines.join("\n")) };
    }
  }
  return run;
}

/** True when stderr opens with the parser's refusal of flag. The binary parses its options before
 *  it does anything else (CLI.run), so a real refusal is always the first line. Only the first line
 *  counts: a later line can echo a path the caller chose, and a path holding a newline could
 *  otherwise forge a refusal and switch a flag such as --all-rules off for the session. */
export function rejectsFlag(stderr: string, flag: string): boolean {
  return stderr.split("\n")[0] === unknownOptionLine(flag);
}

/** How long a remembered rejection holds (CHE-286): ten minutes, so an old binary behind a
 *  launcher whose own file never changes is asked again once that long, at the cost of one extra
 *  spawn per flag. */
export const REJECTION_TTL_MS = 10 * 60 * 1000;

/** The DROPPABLE flags a rejection of which is remembered (CHE-286). --all-rules is left out: a
 *  stale memory (a binary upgraded behind an unchanged launcher) would run a newer binary without
 *  it, and that binary would then apply the user's rules.json toggles to agent reads, with no check
 *  after the run to catch it. --no-text-files has the shape check behind it, and --via and
 *  --session only label the ledger. So a pre-0.6.5 binary still costs two spawns per read. */
const REMEMBERED: readonly string[] = [NO_TEXT_FILES, VIA, SESSION];

/** Flags each binary file rejected as unknown, by binaryIdentity, with when (CHE-286). Lives as
 *  long as the server process; nothing is written to disk. */
const rejectedFlags = new Map<string, Map<string, number>>();

/** The time source for REJECTION_TTL_MS; tests swap it to move time on. */
let clock: () => number = Date.now;

/** Forgets every rejected flag and restores the real clock. For tests, which flip one fake binary
 *  between old and new; pass a clock to control when a rejection expires. */
export function forgetRejectedFlags(testClock: () => number = Date.now): void { rejectedFlags.clear(); clock = testClock; }

/** The binary runOnce will start (CHEAPSHOT_BIN, else the first executable cheapshot on PATH),
 *  named by its resolved path plus the file's device, inode, size and change times. A brew upgrade
 *  replaces the file, so the identity changes and remembered rejections no longer apply. Undefined
 *  when the binary cannot be found or read: then nothing is remembered or skipped, as before. */
export function binaryIdentity(env: NodeJS.ProcessEnv = process.env): string | undefined {
  const bin = env.CHEAPSHOT_BIN && env.CHEAPSHOT_BIN.length > 0 ? env.CHEAPSHOT_BIN : "cheapshot";
  const candidates = bin.includes("/") ? [resolve(bin)]
    : (env.PATH ?? "").split(delimiter).filter((d) => d.length > 0).map((d) => resolve(d, bin));
  for (const file of candidates) {
    try {
      const st = statSync(file);   // follows a symlink, so a brew relink to a new keg changes it
      if (!st.isFile()) continue;
      accessSync(file, constants.X_OK);
      return `${file}\0${st.dev}:${st.ino}:${st.size}:${st.mtimeMs}:${st.ctimeMs}`;
    } catch { /* not this one */ }
  }
  return undefined;
}

/** The files whose result in a --json payload is not one of the shapes an image read gives, so
 *  may hold a text file's text. Every binary from v0.5.0 on writes exactly one of three shapes for
 *  a file read (Runner.runImages): an error entry (`file` and a string `error`, never `text`), a
 *  PDF (`source` an object and `pages` an array) or an image (`lines` an array). Anything else is
 *  refused: the --text shape, and also an ambiguous entry from an incompatible binary, such as
 *  `source: null` beside text or an error entry that carries text as well (PR #329 Astra review).
 *  Output that is not a JSON payload gives none here; the server already reports it as an error. */
export function textShapedFiles(stdout: string): string[] {
  let payload: unknown;
  try { payload = JSON.parse(stdout); } catch { return []; }
  const results = (payload as { results?: unknown } | null)?.results;
  if (!Array.isArray(results)) return [];
  return results
    .filter((r) => !imageReadShaped(r))
    .map((r) => String((r as { file?: unknown } | null)?.file ?? "(unnamed)"));
}

/** True when r is an error, PDF or image entry as described at textShapedFiles. An entry that is
 *  not an object is refused too: the binary never writes one. */
function imageReadShaped(r: unknown): boolean {
  if (r === null || typeof r !== "object" || Array.isArray(r)) return false;
  const e = r as Record<string, unknown>;
  if ("error" in e) return typeof e.error === "string" && !("text" in e);
  const isObject = (v: unknown) => v !== null && typeof v === "object" && !Array.isArray(v);
  if (isObject(e.source)) return Array.isArray(e.pages);
  return Array.isArray(e.lines) && !("source" in e);
}

/** Flags an older binary may reject that are safe to drop for it:
 *  - --all-rules (before 0.6.5): such a binary cannot switch a built-in rule off anyway (it reads
 *    only the array form of rules.json, which adds rules, and skips a version 2 file with a
 *    warning), so every built-in still runs.
 *  - --no-text-files (before the CS-13 text lane): such a binary has no text reader, so a text
 *    name already goes to the image decoder. runCheapshot checks the result shape of every read
 *    that asked for the flag (textShapedFiles), so a build that breaks this assumption fails closed.
 *  - --via (before CHE-94): the tag only labels the ledger line; without it the read is the same
 *    and the line simply has no via, which the ledger counts as real savings (CHE-271). Its value
 *    is dropped with it (see dropFlag).
 *  - --session (before the ledger session tag, CHE-230): the same, for the session id. */
export const DROPPABLE: readonly string[] = [ALL_RULES, NO_TEXT_FILES, VIA, SESSION];

/** Flags in DROPPABLE that take a value: dropping one removes the value after it too. */
const TAKES_VALUE: readonly string[] = [VIA, SESSION];

/** args without flag (and its value, for a flag in TAKES_VALUE). */
export function dropFlag(args: readonly string[], flag: string): string[] {
  const out: string[] = [];
  for (let i = 0; i < args.length; i++) {
    if (args[i] !== flag) { out.push(args[i]); continue; }
    if (TAKES_VALUE.includes(flag)) i++;
  }
  return out;
}

/** The stderr line a binary prints for an option it does not know. */
export function unknownOptionLine(flag: string): string {
  return `cheapshot: unknown option ${flag}`;
}

/** The stderr line a pre-0.6.5 binary prints for --all-rules. */
export const OLD_BINARY_LINE = unknownOptionLine(ALL_RULES);

/** Process groups still running. A detached group does not get the host's terminal signals and
 *  does not die with this server, so the exit hook below stops whatever is left when the MCP host
 *  shuts the server down. SIGKILL, not SIGTERM: the server exits right after, so there is no time
 *  for a grace period and nothing left to collect, and a group that ignores SIGTERM would be orphaned. */
const liveGroups = new Set<number>();
/** The private TMPDIRs of runs still going (CHE-232), removed after their groups are killed. A
 *  folder whose removal failed at the end of its run stays here, so the exit sweep tries again. */
const liveTmps = new Set<string>();
/** maxRetries: a dying ffmpeg can write one last frame while rmSync empties the folder, which
 *  fails the final rmdir with ENOTEMPTY; rmSync retries that error itself. */
const RM_TMP = { recursive: true, force: true, maxRetries: 3, retryDelay: 50 } as const;
function stopLiveGroups(): void {
  for (const pid of liveGroups) { try { process.kill(-pid, "SIGKILL"); } catch { /* already exited */ } }
  for (const dir of liveTmps) { try { rmSync(dir, RM_TMP); } catch { /* best effort */ } }
}
process.on("exit", stopLiveGroups);
// "exit" does not run when a signal kills the server, so stop the groups first, then exit with the
// code that signal would have given (128 + its number).
for (const [sig, n] of [["SIGTERM", 15], ["SIGINT", 2], ["SIGHUP", 1]] as const) {
  process.once(sig, () => { stopLiveGroups(); process.exit(128 + n); });
}

function runOnce(args: string[], timeoutMs: number, graceMs: number): Promise<RunResult> {
  const fromEnv = process.env.CHEAPSHOT_BIN && process.env.CHEAPSHOT_BIN.length > 0 ? process.env.CHEAPSHOT_BIN : undefined;
  const bin = fromEnv ?? "cheapshot";
  return new Promise((resolve, reject) => {
    // TypeScript. spawn, not execFile: only spawn honours detached, which puts the binary in its own
    // process group so the timeout can stop the whole group. A SIGTERM to cheapshot alone would leave
    // a child such as ffmpeg running and holding the output pipes open.
    // CHE-232: the run gets its own TMPDIR, a fresh private folder (mkdtemp makes it 0700), and the
    // server removes it once the run is over. A video run's ffmpeg frames land there, so a run
    // stopped by the timeout's SIGKILL, which no cleanup inside the binary can catch, still leaves
    // nothing behind. If the folder cannot be made the run goes ahead with the server's TMPDIR, as
    // before this change: a missing cleanup must not fail the read.
    let runTmp: string | undefined;
    try { runTmp = mkdtempSync(join(tmpdir(), "cheapturn-mcp-")); liveTmps.add(runTmp); } catch { runTmp = undefined; }
    const removeRunTmp = () => {
      if (runTmp === undefined) return;
      // Forget the folder only once it is gone; otherwise the exit sweep tries again.
      try { rmSync(runTmp, RM_TMP); liveTmps.delete(runTmp); } catch { /* best effort */ }
      runTmp = undefined;
    };
    const env = runTmp === undefined ? process.env : { ...process.env, TMPDIR: runTmp };
    let child: ChildProcessByStdio<null, Readable, Readable>;
    // spawn() can throw before any event (an argument with a NUL byte), so no "error" or "close"
    // handler would remove the folder.
    try { child = spawn(bin, args, { detached: true, stdio: ["ignore", "pipe", "pipe"], env }); }
    catch (error) { removeRunTmp(); throw error; }
    if (child.pid !== undefined) liveGroups.add(child.pid);
    const out: Buffer[] = [];
    const errOut: Buffer[] = [];
    let size = 0;
    let overflow = false;
    let timedOut = false;
    let settled = false;
    let killTimer: NodeJS.Timeout | undefined;
    const signalGroup = (sig: NodeJS.Signals) => {
      // A negative pid signals the whole group. The group may already be gone; that is fine.
      try { if (child.pid !== undefined) process.kill(-child.pid, sig); } catch { /* already exited */ }
    };
    const stopGroup = () => {
      signalGroup("SIGTERM");
      // SIGKILL whatever is still there after the grace period. unref: never keeps node alive.
      if (killTimer === undefined) { killTimer = setTimeout(() => signalGroup("SIGKILL"), graceMs); killTimer.unref(); }
    };
    const collect = (into: Buffer[]) => (chunk: Buffer) => {
      size += chunk.length;
      if (size > MAX_OUTPUT) { if (!overflow) { overflow = true; stopGroup(); } return; }
      into.push(chunk);
    };
    child.stdout.on("data", collect(out));
    child.stderr.on("data", collect(errOut));
    const timer = setTimeout(() => { timedOut = true; stopGroup(); }, timeoutMs);
    child.on("error", (error: NodeJS.ErrnoException) => {
      if (child.pid !== undefined) liveGroups.delete(child.pid);
      removeRunTmp();
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      clearTimeout(killTimer);
      if (error.code === "ENOENT") {
        const where = fromEnv === undefined ? "on PATH" : `at ${fromEnv} (CHEAPSHOT_BIN)`;
        reject(new Error(`cheapturn binary not found ${where}. ${INSTALL}`));
        return;
      }
      // Any other spawn failure (EACCES and the like) resolves code 1 with the message in stderr.
      resolve({ code: 1, stdout: "", stderr: appendLine(Buffer.concat(errOut).toString("utf8"), error.message) });
    });
    child.on("close", (exitCode: number | null, signal: NodeJS.Signals | null) => {
      // cheapshot can exit while a child is still running: the server stopped it and ffmpeg, whose
      // output cheapshot redirected, ignores SIGTERM; or cheapshot crashed or was killed mid-video.
      // Kill the rest of the group on every close, so nothing writes into the folder while it is
      // removed and nothing is orphaned once the group leaves liveGroups. After a clean exit the
      // group is gone and the signal fails with ESRCH, which signalGroup ignores.
      signalGroup("SIGKILL");
      if (child.pid !== undefined) liveGroups.delete(child.pid);
      // "close" comes after the binary exited and its output pipes shut. A child of it that
      // survived (ffmpeg ignoring SIGTERM) cannot recreate the folder: ffmpeg does not make
      // directories, so its next frame write fails and it exits.
      removeRunTmp();
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      clearTimeout(killTimer);
      const stdout = Buffer.concat(out).toString("utf8");
      let stderr = Buffer.concat(errOut).toString("utf8");
      let code = exitCode ?? 1;
      // A timeout is an error even when the binary traps SIGTERM and exits 0.
      if (timedOut) { code = 1; stderr = appendLine(stderr, `cheapturn timed out after ${timeoutMs / 1000} s and was stopped`); }
      else if (overflow) { code = 1; stderr = appendLine(stderr, `cheapturn output passed ${MAX_OUTPUT} bytes and was stopped`); }
      else if (exitCode === null) stderr = appendLine(stderr, `cheapturn was stopped by ${signal ?? "a signal"}`);
      resolve({ code, stdout, stderr });
    });
  });
}

function appendLine(text: string, line: string): string {
  return text.length > 0 && !text.endsWith("\n") ? `${text}\n${line}` : `${text}${line}`;
}
