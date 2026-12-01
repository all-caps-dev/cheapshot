import { execFile } from "node:child_process";
import { ALL_RULES } from "./args.js";

export interface RunResult { code: number; stdout: string; stderr: string; }

const MAX_OUTPUT = 64 * 1024 * 1024;
/** Longest one binary run may take before it is stopped (SIGTERM), so a hung Vision pass or a
 *  stuck ffmpeg cannot hold an MCP call open forever (audit P1 #6). Ten minutes covers a long
 *  screen recording; a screenshot or a 20-page range takes seconds. */
export const RUN_TIMEOUT_MS = 10 * 60 * 1000;
const INSTALL = "Install it: brew install all-caps-dev/tap/cheapshot";

/** Runs the cheapshot binary found on PATH (or CHEAPSHOT_BIN) and captures everything. Never throws
 *  on a non-zero exit; the caller reads `code`. Throws only when the binary cannot be found. Any other
 *  spawn failure (EACCES, a signal) resolves with code 1 and the failure message appended to stderr. */
export async function runCheapshot(args: string[], timeoutMs: number = RUN_TIMEOUT_MS): Promise<RunResult> {
  const first = await runOnce(args, timeoutMs);
  // A binary older than 0.6.5 rejects --all-rules with exactly this line and exit 2. Run the same
  // read once more without the flag: such a binary cannot switch a built-in rule off anyway (it
  // reads only the array form of rules.json, which adds rules, and skips a version 2 file with a
  // warning), so every built-in still runs. Any other failure is returned as it is.
  if (first.code === 2 && args.includes(ALL_RULES) && first.stderr.split("\n").includes(OLD_BINARY_LINE)) {
    return runOnce(args.filter((a) => a !== ALL_RULES), timeoutMs);
  }
  return first;
}

/** The stderr line a pre-0.6.5 binary prints for --all-rules. */
export const OLD_BINARY_LINE = "cheapshot: unknown option --all-rules";

function runOnce(args: string[], timeoutMs: number): Promise<RunResult> {
  const fromEnv = process.env.CHEAPSHOT_BIN && process.env.CHEAPSHOT_BIN.length > 0 ? process.env.CHEAPSHOT_BIN : undefined;
  const bin = fromEnv ?? "cheapshot";
  return new Promise((resolve, reject) => {
    execFile(bin, args, { maxBuffer: MAX_OUTPUT, encoding: "utf8", timeout: timeoutMs }, (error, stdout, stderr) => {
      const errCode = error ? (error as { code?: unknown }).code : undefined;
      if (errCode === "ENOENT") {
        const where = fromEnv === undefined ? "on PATH" : `at ${fromEnv} (CHEAPSHOT_BIN)`;
        reject(new Error(`cheapshot binary not found ${where}. ${INSTALL}`));
        return;
      }
      let err = String(stderr);
      let code = 0;
      if (error) {
        if (typeof errCode === "number") {
          code = errCode;
        } else {
          code = 1;
          // execFile sets killed when its own timeout sent the signal; say so plainly instead of
          // the bare "Command failed" line.
          const timedOut = (error as { killed?: boolean }).killed === true;
          const msg = timedOut
            ? `cheapshot timed out after ${timeoutMs / 1000} s and was stopped`
            : error.message ?? String(error);
          err = err.length > 0 && !err.endsWith("\n") ? `${err}\n${msg}` : `${err}${msg}`;
        }
      }
      resolve({ code, stdout: String(stdout), stderr: err });
    });
  });
}
