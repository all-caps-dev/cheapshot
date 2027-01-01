// TypeScript. The logic of cheapturn-paste, kept apart from `$` so tests can
// hand it fakes: the engine's `$.prompt.media` is no event, so a test cannot
// answer it through a hook, but it can pass a fake `readMedia` here.
//
// What it does on a submitted prompt that carries pasted images:
//   1. reads each image's bytes (`readMedia`),
//   2. writes them to private temp files (dir 0700 from mktemp, files 0600),
//   3. runs `cheapshot --json <files>` (argv array, no shell) under
//      `/usr/bin/lockf`, one cheapshot at a time across sessions, and waits
//      at most 5 s for it (CUTOFF_MS); past that the run goes on detached so
//      the next paste is warm, and the typed text goes on now with a
//      "still being read" note per image (never pixels),
//   4. builds new prompt text: what was typed, then one marked block per image,
//      each followed by a layout block from the OCR line boxes,
//   5. drops the original prompt and resubmits the text as the person's words.
// Five levels, set by ~/.config/cheapshot/paste-mode
// (LEVEL_FILE), numbered by rising paranoia (LEVELS below):
//   00 off: redacted OCR text and the layout block, no closing note at all.
//   01 normal (no file, the default): the same, with the ask-first note.
//      It makes no masked copy unless the person types #pixels (below). 01 differs from 02
//      only in the image labels (02 numbers images and shows no file name)
//      and in T3's path-only image lines (read at 01, dropped with a notice
//      at 02). An image beside audio or a document goes as is at 00 only;
//      from 01 up it is held.
//   02 hardened: OCR text and layout only; no image and no path (ASK_FIRST_NOTE).
//   03 reserved, not built yet: runs as 02.
//   04 lockdown: every attachment the mod sees is withheld, no pixels and no
//      OCR text, until the person types #cheapshot-allow (UNLOCK_WINDOW_MS).
// An unknown or unreadable setting fails closed to 02.
// `#pixels` is the same at 00 to 02: a masked copy of each image (secrets
// painted black, by `cheapshot prompt-pixels`), never the raw image. The resubmit
// carries text only, so the model is told the copy's path and opens it with Read,
// once, through the cheapshot plugin's ticket (PIXELS_KEEP_S). If masking fails,
// the image is read as text as usual. At 04 it needs #cheapshot-allow first.
// Any failure to read an image (cheapshot missing, slow, erroring, a non-zero
// exit; bytes unreadable) HOLDS THE PROMPT BACK. Every image that reads empty is
// read once more; a retry that fails or leaves an image out holds it back too.
// Still empty, it goes on as a notice telling the model to ask the person
// before it gets pixels, and the image is not sent. Only at 00, only when every
// image in the paste is a photo (both reads complete and both say
// `screenshot_like: false`) and at least 200 px on each side, do the pixels go.
// The terminal puts a dropped prompt back in the box, image and all, so
// `#pixels` plus Enter sends it on purpose. (Failing open here would send a
// screenshot's pixels whenever a cold start ran past a timeout.)

import type {
  ProcessRunInit,
  ProcessRunResult,
  PromptMedia,
  PromptMediaArgs,
  PromptSubmitArgs,
  PromptSubmitAttachment,
  PromptSubmitInput,
  PromptSubmitResult,
} from 'claude-code'

/** Everything the handler needs from outside, so a test can fake each one. */
export type Deps = {
  readMedia: (args: PromptMediaArgs) => Promise<PromptMedia>
  run: (argv: readonly string[], init?: ProcessRunInit) => Promise<ProcessRunResult>
  /** $HOME, for the files under ~/.config/cheapshot and T3's attachment folder. */
  getHome: () => Promise<string | undefined>
  toast: (text: string) => void
  /** Pins (or with undefined clears) this mod's status line under the prompt. */
  status: (text: string | undefined) => void
  submit: (args: PromptSubmitArgs) => Promise<PromptSubmitResult>
  /** Puts text in the prompt box; `isFilled: false` where no box takes it. */
  fill: (text: string) => Promise<{ isFilled: boolean }>
  /** Epoch ms, for the level 04 unlock window; Date.now when left out (tests pass a fake). */
  now?: () => number
  /** $CHEAPSHOT_NOTICE (short|full|off); wins over NOTICE_FILE. */
  noticeEnv?: () => Promise<string | undefined>
  /** This session's id, for the once-per-session note (NOTICE_SEEN_DIR). */
  sessionId?: () => Promise<string | undefined>
}

type Next = (e: PromptSubmitInput) => Promise<PromptSubmitResult>

/**
 * Typed in the prompt, it sends a masked copy of each image (never the raw paste). A whole
 * word: it ends at whitespace or the end of the text, so `#pixels-grid` is not the marker.
 */
export const PIXELS_MARKER = /(^|\s)#pixels(?=\s|$)/gi

// Why a cutoff (measured): a cold cheapshot is the Neural Engine daemon (aned)
// recompiling Vision's models, ~11 to 13 s per compile and 2 to 3 compiles, so
// 25 to 45 s. It went cold within a minute of a warm run, not only after idle
// minutes. Waiting that long in silence looks like a hang, so the hook waits
// CUTOFF_MS (below) and lets the rest go on in the background.

/**
 * One cheapshot at a time, across every session of this user, by a lock file
 * held with `/usr/bin/lockf` around the run. Measured: aned
 * compiles one model at a time across processes, so when the session-start
 * warm-up and the first paste both start cold they take turns compiling and
 * the paste pays for both (warm-up 39.2 s, paste killed at 45 s). Under the
 * lock the paste starts
 * after the warm-up has loaded the models and takes about a second.
 *
 * The wait happens inside the paste's own `$.process.run` (free against the
 * hook's 10 s budget; awaiting the warm-up's promise in the hook is not), and
 * only its first CUTOFF_MS: the rest of the wait
 * and the run go on in the background, still holding the lock.
 */
export const LOCKF = '/usr/bin/lockf'
export const LOCK_NAME = 'cheapshot-paste.lock'
/**
 * Seconds a run waits for the lock. Past CUTOFF_MS that wait goes on in the
 * background; a run that never gets the lock exits 75 and removes its folder.
 */
export const LOCK_WAIT_S = 80
/** lockf's exit status when the lock stayed taken (sysexits EX_TEMPFAIL). */
export const EX_TEMPFAIL = 75
/** cheapshot's exit code for a usage error, such as a --via value an older binary does not know. */
export const EX_USAGE = 2
const REDACTION_UNKNOWN = 'cheapturn did not say it redacted the text (needs cheapturn 0.7.1 or newer)'

/**
 * Every first OCR run for a paste tags its ledger line with how it was asked for. `auto_ocr` is
 * the tag for a prompt hook whose image never went to the model, so `cheapshot --ledger` counts
 * the line as a real saving. Every level uses it. A `#pixels` masked copy writes no line here:
 * `cheapshot prompt-pixels` writes none, and the Read hook's redeem writes a `masked` line.
 * The warm-up and the empty-read retry write no line (`--no-ledger`): the first run already
 * counted that image. Not covered: when every image in a paste is a photo and goes as pixels
 * (00 only), the first run's line still counts a saving that did not happen.
 */
export const VIA_ARGS = ['--via', 'auto_ocr'] as const
/** The empty-read retry: no ledger line, as the first run already wrote one. */
export const NO_LEDGER_ARGS = ['--no-ledger'] as const

/**
 * How long a paste waits for cheapshot before the typed text goes on without
 * the image, so something appears right away instead of a silent 30 s wait.
 * A warm run takes about 1 s; a cold one 28 to 45 s.
 */
export const CUTOFF_MS = 5_000

/**
 * The engine's own timeout on the wrapper below: the wrapper exits by itself
 * at CUTOFF_MS, so this only fires if the wrapper itself hangs.
 */
export const WRAPPER_TIMEOUT_MS = CUTOFF_MS + 10_000

/** Seconds a cheapshot run may take once it holds the lock, then SIGALRM ends it. */
export const RUN_CAP_S = 120

/** The wrapper's exit status when cheapshot is still running in the background. */
export const PENDING_EXIT = 113
export const PENDING_MARK = 'cheapshot-paste: still running in the background'

/**
 * Starts the locked cheapshot run in its own session (perl setsid), so it
 * outlives the wrapper and any kill aimed at it.
 *
 * Measured with renamed binaries (each a cold Vision cache):
 * killing cheapshot 5 s into a cold run throws the compile away (the rerun was
 * cold again, 39 s), so a cut-off run must finish. Killing only lockf leaves
 * cheapshot running, but frees the lock early, so the next paste compiles
 * alongside it: hence a detached run that keeps the lock to the end.
 */
export const PERL = '/usr/bin/perl'
export const SETSID_EXEC = 'use POSIX (); POSIX::setsid(); exec { $ARGV[0] } @ARGV; exit 127'

/**
 * #pixels: seconds the pasted original is kept after `cheapshot prompt-pixels` masks it. The
 * ticket the Read of the masked copy redeems checks the original's hash and lasts 5 minutes,
 * so the original stays that long (plus a margin) in its 0700 temp folder, then is removed.
 */
export const PIXELS_KEEP_S = 330
/** #pixels: prompt-pixels has its own 40 s budget; this covers it plus the lock wait. */
export const PIXELS_TIMEOUT_MS = 60_000
/** #pixels: seconds prompt-pixels waits for the cheapshot lock (one run at a time). */
export const PIXELS_LOCK_WAIT_S = 15

/**
 * POSIX sh, run as `/bin/sh -c KEEP_SCRIPT cheapshot-paste <dir> <seconds>` under setsid:
 * removes <dir> after <seconds> in the background, so the hook returns at once.
 */
export const KEEP_SCRIPT = `d=$1 s=$2
case $d in /*/cheapshot-paste.*) ;; *) exit 64 ;; esac
( /bin/sleep "$s"; /bin/rm -rf -- "$d" ) </dev/null >/dev/null 2>&1 &`

/** The argv that removes a #pixels temp folder after PIXELS_KEEP_S. */
export function keepArgv(dir: string): string[] {
  return [PERL, '-e', SETSID_EXEC, '/bin/sh', '-c', KEEP_SCRIPT, 'cheapshot-paste', dir, String(PIXELS_KEEP_S)]
}

/** A refused #pixels resubmit: the marker is not put back in the box, so the toast says to retype it. */
const PIXELS_AGAIN = 'paste the image again and type #pixels'

/**
 * One masked copy for #pixels: the image's label and the copy's path. `unpainted`: the person
 * turned redaction off, so nothing in the copy is hidden.
 */
export type MaskedCopy = { label: string; masked: string; unpainted?: boolean }

/**
 * What the model gets for #pixels: the typed text (marker and T3 image lines removed), then
 * one line per masked copy. No `#pixels` and no `is saved at:` in it, so no prompt hook reads
 * the resubmit as another #pixels request.
 */
export function maskedText(typed: string, copies: readonly MaskedCopy[]): string {
  const lines = copies.map(
    c =>
      `[cheapturn: ${c.unpainted ? '' : 'masked '}copy of ${c.label} at \`${c.masked}\`. Open it with the Read tool, once, within 5 minutes. ` +
      (c.unpainted
        ? 'Redaction is OFF (cheapturn redaction off), so nothing in it is hidden: it may show secrets.]'
        : 'Lines with secrets or low-confidence text are painted black; text Vision did not see is not masked.]'),
  )
  return [stripAttachmentPaths(stripPixelsMarker(typed), true), ...lines].filter(t => t !== '').join('\n\n')
}

/**
 * POSIX sh, run as `/bin/sh -c DETACH_SCRIPT cheapshot-paste <dir> <waitMs>
 * <lockWaitS> <lock> <capS> <cheapshot> <args...>` (argv, no interpolation).
 *
 * 1. A background job runs `lockf ... perl(alarm cap) cheapshot args` with
 *    stdout to <dir>/out, then writes <dir>/rc, then `mkdir <dir>/.fin`.
 * 2. The wrapper polls for .fin every 0.1 s for <waitMs>: found, it prints
 *    out and exits with rc, and the hook removes <dir> as before.
 * 3. Past <waitMs> the wrapper itself tries `mkdir .fin`: won, it exits
 *    PENDING_EXIT and the background job owns <dir> (its own mkdir fails and
 *    it removes <dir> when cheapshot ends). Lost, the job just finished:
 *    it prints the result as in 2. mkdir is atomic, so exactly one side
 *    cleans up.
 * Every stream of the background job is closed or redirected, so the
 * engine's read of the wrapper's output ends when the wrapper exits.
 */
export const DETACH_SCRIPT = `d=$1 w=$2 lw=$3 lock=$4 cap=$5
shift 5
case $d in /*/cheapshot-paste.*) ;; *) exit 64 ;; esac
/bin/rm -rf -- "$d/.fin" "$d/out" "$d/rc"
(
  ${LOCKF} -k -s -t "$lw" "$lock" ${PERL} -e 'alarm shift; exec { $ARGV[0] } @ARGV; exit 127' "$cap" "$@" >"$d/out" 2>/dev/null
  echo $? >"$d/rc"
  /bin/mkdir "$d/.fin" 2>/dev/null || /bin/rm -rf -- "$d"
) </dev/null >/dev/null 2>&1 &
i=0
n=$((w / 100))
while [ "$i" -lt "$n" ]; do
  if [ -d "$d/.fin" ]; then /bin/cat "$d/out"; exit "$(/bin/cat "$d/rc")"; fi
  /bin/sleep 0.1
  i=$((i + 1))
done
if /bin/mkdir "$d/.fin" 2>/dev/null; then
  echo '${PENDING_MARK}' >&2
  exit ${PENDING_EXIT}
fi
/bin/cat "$d/out"
exit "$(/bin/cat "$d/rc")"
`

/** The argv of one cut-off cheapshot run. */
export function detachedArgv(dir: string, lock: string, cheapshotArgv: readonly string[], waitMs = CUTOFF_MS): string[] {
  return [
    PERL, '-e', SETSID_EXEC,
    '/bin/sh', '-c', DETACH_SCRIPT, 'cheapshot-paste',
    dir, String(waitMs), String(LOCK_WAIT_S), lock, String(RUN_CAP_S),
    ...cheapshotArgv,
  ]
}

/**
 * Origins that are a person's own prompt: the resubmit speaks as them
 * (`asUser`). `sdk` is included because T3 Code and other Agent SDK hosts
 * submit the person's typing that way; `auto-continuation` is the engine's
 * follow-up to the person's own UI action (not typed this turn).
 *
 * This set does not decide WHETHER a prompt's images are read. Every origin
 * but a plugin's is read, so no image goes on as pixels because its prompt
 * arrived by an origin this mod did not list.
 * Only a plugin's prompt (this mod's own resubmission included) is never
 * touched, so there is no loop; the engine expands no pasted images for one.
 */
const PERSON_ORIGINS = new Set(['composer', 'bridge', 'sdk', 'auto-continuation'])

/**
 * Origins whose text can carry #pixels or #cheapshot-allow: what the person typed this turn.
 * Narrower than PERSON_ORIGINS: an auto-continuation, and every other automatic origin,
 * repeats or relays text, so a marker in it opens nothing.
 */
const MARKER_ORIGINS = new Set(['composer', 'bridge', 'sdk'])

/** True when a marker in this prompt's typed text counts. */
export function isMarkerOrigin(e: PromptSubmitInput): boolean {
  return MARKER_ORIGINS.has(e.origin.kind)
}

/** Origins whose dropped prompt the terminal puts back in the box, image and all. */
const BOX_ORIGINS = new Set(['composer', 'bridge'])

/** True when the resubmitted text should read as the person's own words. */
export function isPersonOrigin(e: PromptSubmitInput): boolean {
  return PERSON_ORIGINS.has(e.origin.kind)
}

/** The resubmit's `asUser`, only for a person's own prompt (a peer's stays a peer's). */
function asUserOf(e: PromptSubmitInput): { asUser?: true } {
  return isPersonOrigin(e) ? { asUser: true } : {}
}

/** Where cheapshot usually lives, tried before `which cheapshot` (a PATH entry could shadow it). */
const FALLBACK_BINARIES = ['/opt/homebrew/bin/cheapshot', '/usr/local/bin/cheapshot']

const EXTENSIONS: Record<string, string> = {
  'image/png': 'png',
  'image/jpeg': 'jpg',
  'image/gif': 'gif',
  'image/webp': 'webp',
  'image/heic': 'heic',
  'image/tiff': 'tiff',
}

/** One image's result from cheapshot's JSON (`results[i]`). */
type CheapshotResult = {
  file?: string
  text?: string
  error?: string
  text_tokens?: number
  image_tokens?: number
  redactions?: Record<string, number>
  /** Set here, not by cheapshot: `cheapshot redaction off` left this text as read. */
  unredacted?: boolean
  /** cheapshot 0.6.0+: "empty" when no line was recognised. */
  ocr_status?: 'ok' | 'empty'
  /** cheapshot 0.6.0+: true when cheapshot ran a second, in-process OCR pass. */
  retried?: boolean
  /** cheapshot 0.6.0+: at least 200x200 px and mostly flat colour (not a photo). */
  screenshot_like?: boolean
  /** One entry per recognised line; `bbox` is [minX, minY, maxX, maxY] in px, y from the top. */
  lines?: { text?: string; bbox?: number[]; n?: number }[]
  /** Not in cheapshot 0.6.0 for images (PDF pages only); used when a later build adds them. */
  width?: number
  height?: number
}

/** The least width and height, in px, of an image that may go as pixels as a photo (level 00). */
export const PHOTO_MIN_SIDE = 200

/** One image to read: the engine's handle (`id`), or T3's own file for a path-only line (`path`). */
type Source = { filename?: string; id?: string; path?: string }

/** How many secrets were redacted, or 'off' when a person ran `cheapshot redaction off`. */
export type Redactions = number | 'off'

export type OcrImage = {
  label: string
  text: string
  textTokens: number
  imageTokens: number
  redactions: Redactions
  /** Still empty after the retry, and not sent as pixels: the model gets a notice. */
  empty?: boolean
  /** cheapshot passed the cutoff and runs on in the background: pendingNotice, no pixels. */
  pending?: boolean
  /** The layout block from the OCR line boxes (layoutBlock), when there were lines and a size. */
  layout?: string
}

/** cheapshot did not finish within CUTOFF_MS; its run goes on in the background. */
class Pending extends Error {}

/** The block the model gets for an image cheapshot is still reading (cold start). */
export function pendingNotice(label: string): string {
  return `[${label}: still being read on device by cheapturn (cold start, about 30 s). The image was NOT sent. Ask the user to resend it in about half a minute; do not open the image file yourself.]`
}

/** A failure to read an image: the prompt is held back, with a reason to toast. */
class PassThrough extends Error {}

/** The image read fine and has no text (a photo): it goes as pixels. */
class NoText extends Error {
  /** `off`: the read was made with redaction switched off, so the toast says so. */
  constructor(message: string, readonly off = false) { super(message) }
}

/** The block the model gets for an image that read as empty twice and was not sent. */
export function emptyNotice(label: string): string {
  return `[${label}: cheapturn found no readable text, even after a retry. It may be a photo or an OCR miss. The image was NOT sent. If you need to see it, ask the user first; they can resend it with \`#pixels\`. Do not open the image file yourself.]`
}

/**
 * The savings line the model is asked to repeat: `cheapshot: saved ~X (Y%)  ~a vs ~b tokens`
 * (two spaces before `~a`), with no #pixels tail. The arithmetic is ported from cheapshot-mcp
 * (mcp/src/server.ts): integer half-up rounding on the percent and the k figure, and a
 * partial saving never rounds to 100%. Undefined when the counts are not whole numbers or
 * there were no image tokens to save.
 */
export function savingsLine(imageTokens: number, textTokens: number): string | undefined {
  const img = imageTokens, txt = textTokens
  if (!Number.isSafeInteger(img) || !Number.isSafeInteger(txt) || img <= 0 || txt < 0) return undefined
  const commas = (n: number) => String(n).replace(/\B(?=(\d{3})+(?!\d))/g, ',')
  const v = img - txt
  let head: string
  if (v <= 0) head = 'no saving'
  else {
    const p = Math.floor((200 * v + img) / (2 * img))
    const pct = p < 1 ? '<1%' : p >= 100 && v < img ? '99%' : `${p}%`
    const k = Math.floor((v + 50) / 100)
    const n = v >= 1000 ? `${Math.floor(k / 10)}.${k % 10}k` : String(v)
    head = `saved ~${n} (${pct})`
  }
  return `cheapturn: ${head}  ~${commas(txt)} vs ~${commas(img)} tokens`
}

/**
 * Some hosts (the Claude desktop app's Code tab) fold the drop line and the toast out of
 * sight, so the model is asked to put the savings line near the end of its reply, word for
 * word. A closing line may follow it, for a host or a rule that wants its own last line.
 */
export const REPEAT_LINE_REQUEST = 'Put this line near the end of your reply to the user, word for word (a closing line such as "Next:" may follow it): '

/**
 * The success notice, toasted and used as the drop reason. T3 Code shows it as "Prompt dropped by
 * a hook: <this>" and cuts the line short, so the tokens saved and the redaction count come first.
 * The "Prompt dropped by a hook:" prefix is the engine's and cannot be changed from a mod.
 */
export function savedLine(n: number, textTokens: number, imageTokens: number, redactions: Redactions): string {
  const secrets = secretsLong(redactions)
  const what = `cheapturn read ${n} image${n === 1 ? '' : 's'} as text`
  if (imageTokens <= 0) return `${textTokens} tokens of text, ${secrets}. ${what}`
  const diff = imageTokens - textTokens
  const lead = diff >= 0
    ? `${diff} tokens saved (${Math.floor((diff * 100) / imageTokens)}%)`
    : `${-diff} tokens more than the image`
  return `${lead}, ${secrets}. ${what}: ${textTokens} tokens instead of ~${imageTokens}`
}

/** How loud the success line is. Failures and held-back prompts always say everything. */
export type NoticeMode = 'short' | 'full' | 'off'
/** No env var and no file: short. */
export const DEFAULT_NOTICE: NoticeMode = 'short'
/** Read on every paste when $CHEAPSHOT_NOTICE is unset, like LEVEL_FILE: one word, short|full|off. */
export const NOTICE_FILE = '.config/cheapshot/notice'
/** One empty file per session id once that session has shown the first-paste note. */
export const NOTICE_SEEN_DIR = '.config/cheapshot/notice-seen'

export function parseNotice(text: string | undefined): NoticeMode | undefined {
  const t = text?.trim().toLowerCase()
  return t === 'short' || t === 'full' || t === 'off' ? t : undefined
}

/** In place of a count when nothing was redacted because the person turned redaction off. */
const REDACTION_OFF = 'redaction is OFF'

/** The redaction phrase of the saved line and the OCR block header: never says redacted at 0. */
export function secretsLong(redactions: Redactions): string {
  if (redactions === 'off') return REDACTION_OFF
  return redactions === 0 ? 'no secrets found' : `${redactions} secret${redactions === 1 ? '' : 's'} redacted`
}

/** One 'off' makes the whole paste 'off'. */
function sumRedactions(all: readonly Redactions[]): Redactions {
  return all.reduce<Redactions>((a, r) => (a === 'off' || r === 'off' ? 'off' : a + r), 0)
}

function secretsShort(redactions: Redactions): string {
  if (redactions === 'off') return REDACTION_OFF
  return redactions === 0 ? '0 secrets' : `${redactions} secret${redactions === 1 ? '' : 's'} redacted`
}

/**
 * The success line in about 40 characters, savings first, so it survives
 * T3 Code's cut after "Prompt dropped by a hook: " (the engine's prefix).
 * Counts only.
 */
export function shortLine(n: number, textTokens: number, imageTokens: number, redactions: Redactions): string {
  const many = n === 1 ? '' : `, ${n} imgs`
  if (imageTokens <= 0) return `cheapturn ${textTokens} tok of text${many}, ${secretsShort(redactions)}`
  const diff = imageTokens - textTokens
  const pct = Math.floor((Math.abs(diff) * 100) / imageTokens)
  return `cheapturn ${diff >= 0 ? '-' : '+'}${pct}% (${imageTokens}→${textTokens} tok${many}), ${secretsShort(redactions)}`
}

/**
 * The drop reason for a slash command or a hidden prompt that carries an image: the engine
 * does not apply a rewrite of its text, so the image cannot be swapped for OCR text.
 */
/** The drop reason for a slash command or hidden prompt that carries T3's captured-window block. */
export const CAPTURED_HELD =
  'cheapturn: prompt held back (a slash command or hidden prompt cannot drop the captured-window data T3 added); send it as a plain prompt'

export const COMMAND_HELD =
  'cheapturn: prompt held back, image NOT sent (a slash command or hidden prompt cannot carry OCR text in place of the image). Send the image in a plain prompt (#pixels does not help on a command)'

/** The drop line when no image in the paste read as text: none went as pixels either. */
export function noTextLine(n: number): string {
  const one = n === 1
  return `cheapturn: no text found in ${n} image${one ? '' : 's'}; ${one ? 'it was' : 'they were'} NOT sent (add #pixels to send ${one ? 'it' : 'them'})`
}

/** The drop reason, also toasted, when an image could not be read. */
export function heldBack(why: string): string {
  if (why === NOT_FOUND) return `cheapturn: prompt held back, image NOT sent (${why}). ${NOT_FOUND_FIX}`
  return `cheapturn: prompt held back, image NOT sent (${why}). Press Enter to retry, or add #pixels to send a masked copy`
}

/** The program is not installed, or is away for a moment while Homebrew upgrades it. */
export const NOT_FOUND = 'the cheapturn program was not found'
/** For the person only (the drop line and the toast), never in text the model gets. #pixels needs the program too. */
export const NOT_FOUND_FIX =
  'Install it: brew install all-caps-dev/tap/cheapturn (if Homebrew is upgrading it now, try again in a minute). To turn this plugin off: claude plugin disable cheapturn-paste@all-caps-dev, then start a new session'

// Where cheapshot was found: resolved once per module load (a reload
// resolves it again). Tests call resetBinaryCache() between cases.
let binary: string | undefined
export function resetBinaryCache(): void {
  binary = undefined
}

/**
 * The outside work both the prompt handler and the warm-up need: find
 * cheapshot, make and remove the private temp folder, write bytes 0600.
 */
function tools(deps: Pick<Deps, 'run' | 'getHome' | 'now'>) {
  const now = deps.now ?? Date.now
  async function findBinary(): Promise<string> {
    if (binary) return binary
    const runnable = async (path: string) =>
      (await deps.run(['/bin/test', '-x', path]).catch(() => undefined))?.exitCode === 0
    // The Homebrew paths first, then `which` (a PATH entry could put another cheapshot first).
    for (const path of FALLBACK_BINARIES) if (await runnable(path)) return (binary = path)
    const which = await deps.run(['/usr/bin/which', 'cheapshot']).catch(() => undefined)
    const onPath = which?.exitCode === 0 ? which.stdout.trim().split('\n')[0] : undefined
    if (onPath && onPath.startsWith('/') && (await runnable(onPath))) return (binary = onPath)
    throw new PassThrough(NOT_FOUND)
  }

  /** mktemp -d makes a 0700 directory under $TMPDIR that only this mod uses. */
  /** The lock file sits beside the temp folders, in this user's $TMPDIR. */
  function lockPath(dir: string): string {
    return `${dir.slice(0, dir.lastIndexOf('/'))}/${LOCK_NAME}`
  }

  /**
   * The empty file that says `cheapshot warm` finished for this binary (inode and size) on this
   * macOS build, beside the lock. Undefined when either cannot be told: then the paste goes ahead
   * as if it were there.
   */
  async function readyPath(bin: string, dir: string): Promise<string | undefined> {
    const of = async (argv: string[]) => {
      const r = await deps.run(argv).catch(() => undefined)
      const word = r?.exitCode === 0 ? r.stdout.trim() : ''
      return /^[A-Za-z0-9-]+$/.test(word) ? word : undefined
    }
    const file = await of(['/usr/bin/stat', '-L', '-f', '%i-%z', bin])
    const os = await of(['/usr/bin/sw_vers', '-buildVersion'])
    return file && os ? `${dir.slice(0, dir.lastIndexOf('/'))}/cheapshot-paste-ready.${file}-${os}` : undefined
  }

  async function isReady(path: string | undefined): Promise<boolean> {
    return path === undefined || (await deps.run(['/bin/test', '-f', path]).catch(() => undefined))?.exitCode === 0
  }

  async function markReady(path: string | undefined): Promise<void> {
    if (path) await deps.run(['/usr/bin/install', '-m', '600', '/dev/null', path]).catch(() => undefined)
  }

  async function makeTempDir(): Promise<string> {
    const made = await deps.run(['/usr/bin/mktemp', '-d', '-t', 'cheapshot-paste'])
    const dir = made.stdout.trim()
    if (made.exitCode !== 0 || !isOurTempDir(dir)) {
      throw new PassThrough('could not make a temp folder')
    }
    return dir
  }

  async function removeTempDir(dir: string): Promise<void> {
    // Guard: only ever delete a folder mktemp made for this mod.
    if (!isOurTempDir(dir)) return
    await deps.run(['/bin/rm', '-rf', '--', dir]).catch(() => undefined)
  }

  /** Creates the file 0600 first, then decodes the base64 into it. */
  async function writeBytes(path: string, base64: string): Promise<void> {
    const made = await deps.run(['/usr/bin/install', '-m', '600', '/dev/null', path])
    if (made.exitCode !== 0) throw new PassThrough('could not write a temp file')
    const wrote = await deps.run(['/usr/bin/base64', '-D', '-o', path], { stdin: base64 })
    if (wrote.exitCode !== 0) throw new PassThrough('could not write a temp file')
  }

  /**
   * Which level this paste runs at (LEVEL_FILE, parseLevel). Read on every
   * paste, so a switch takes effect on the next one. Fails closed: only a
   * clean "no such file" (and not a dangling symlink) is the default, 01; a
   * file that parses is its level; anything else, any other read error
   * (permission, a folder in the way, a run that failed, no $HOME) is
   * FAIL_CLOSED_LEVEL (02).
   */
  async function readLevel(): Promise<Level> {
    const home = await deps.getHome()
    // No $HOME: the file cannot be looked up, so the setting is unknown. Fail closed.
    if (!home) return FAIL_CLOSED_LEVEL
    const path = `${home}/${LEVEL_FILE}`
    const read = await deps.run(['/bin/cat', '--', path]).catch(() => undefined)
    if (!read) return FAIL_CLOSED_LEVEL
    if (read.exitCode === 0) return parseLevel(read.stdout) ?? FAIL_CLOSED_LEVEL
    if (!/No such file or directory/.test(read.stderr)) return FAIL_CLOSED_LEVEL
    // ENOENT is also what a dangling symlink gives: a link someone made means a setting was meant.
    const link = await deps.run(['/bin/test', '-L', path]).catch(() => undefined)
    return link?.exitCode === 1 ? DEFAULT_LEVEL : FAIL_CLOSED_LEVEL
  }

  /** $CHEAPSHOT_NOTICE, else NOTICE_FILE, else DEFAULT_NOTICE. Any failure reads as the default. */
  async function readNotice(env: string | undefined): Promise<NoticeMode> {
    const fromEnv = parseNotice(env)
    if (fromEnv) return fromEnv
    const home = await deps.getHome()
    if (!home) return DEFAULT_NOTICE
    const read = await deps.run(['/bin/cat', '--', `${home}/${NOTICE_FILE}`]).catch(() => undefined)
    return (read?.exitCode === 0 ? parseNotice(read.stdout) : undefined) ?? DEFAULT_NOTICE
  }

  /**
   * True the first time this session asks. Keyed by session id in a
   * file under NOTICE_SEEN_DIR, so a fresh module load in the same session
   * (T3 may start one per turn) does not repeat the note. No usable id or
   * $HOME: the module flag, as before. A failed write still shows it once.
   */
  async function firstNoteDue(sid: string | undefined): Promise<boolean> {
    const home = await deps.getHome()
    // Only a plain name becomes a path segment: no slash, no dots-only name.
    const id = plainId(sid)
    if (!home || !id) {
      if (firstNoteShown) return false
      firstNoteShown = true
      return true
    }
    if (seenSessions.has(id)) return false
    seenSessions.add(id)
    const dir = `${home}/${NOTICE_SEEN_DIR}`
    const path = `${dir}/${id}`
    const there = await deps.run(['/bin/test', '-e', path]).catch(() => undefined)
    if (there?.exitCode === 0) return false
    await deps.run(['/bin/mkdir', '-p', '-m', '700', dir]).catch(() => undefined)
    await deps.run(['/usr/bin/install', '-m', '600', '/dev/null', path]).catch(() => undefined)
    return true
  }

  /**
   * Level 04: true while the unlock window is open for this session. The file
   * must be a regular 0600 file (not a link) holding the epoch ms of the
   * unlock, no later than now and less than UNLOCK_WINDOW_MS ago, then the id
   * of the session that opened it, which must be this session's. A session
   * with no usable id is always locked: sessions without an id would otherwise
   * share one window. Anything else, any failed run, is locked.
   */
  async function isUnlocked(sid: string | undefined): Promise<boolean> {
    if (plainId(sid) === undefined) return false
    const home = await deps.getHome()
    if (!home) return false
    const path = `${home}/${UNLOCK_FILE}`
    const st = await deps.run(['/usr/bin/stat', '-f', '%Lp %HT', '--', path]).catch(() => undefined)
    if (st?.exitCode !== 0 || st.stdout.trim() !== '600 Regular File') return false
    const read = await deps.run(['/bin/cat', '--', path]).catch(() => undefined)
    const m = read?.exitCode === 0 ? /^(\d+)(?: ([A-Za-z0-9_-]{1,128}))?$/.exec(read.stdout.trim()) : null
    if (!m || m[2] !== plainId(sid)) return false
    const age = now() - Number(m[1])
    return age >= 0 && age < UNLOCK_WINDOW_MS
  }

  /**
   * Level 04: opens the unlock window for this session (UNLOCK_FILE, 0600, in a 0700 folder
   * when it makes one). A session with no usable id cannot open one (see isUnlocked).
   */
  async function unlock(sid: string | undefined): Promise<boolean> {
    const id = plainId(sid)
    if (id === undefined) return false
    const home = await deps.getHome()
    if (!home) return false
    const path = `${home}/${UNLOCK_FILE}`
    const dir = path.slice(0, path.lastIndexOf('/'))
    const steps: [readonly string[], ProcessRunInit?][] = [
      [['/bin/mkdir', '-p', '-m', '700', dir]],
      // install replaces whatever is there (a link included) with a new empty 0600 file.
      [['/usr/bin/install', '-m', '600', '/dev/null', path]],
      [['/usr/bin/tee', path], { stdin: `${now()} ${id}` }],
    ]
    for (const [argv, init] of steps) {
      const r = await deps.run(argv, init).catch(() => undefined)
      if (r?.exitCode !== 0) return false
    }
    return true
  }

  /**
   * True when `path` is under $HOME/.t3/userdata/attachments/ as written (no `.` or `..`
   * segment, no empty segment) and its realpath is still under that folder's realpath, so no
   * symlinked folder on the way leads out. A path that does not resolve is not confined.
   */
  async function isConfined(path: string): Promise<boolean> {
    const home = await deps.getHome()
    if (!home) return false
    const dir = `${home}/${T3_ATTACHMENTS}`
    if (!path.startsWith(`${dir}/`)) return false
    if (path.slice(dir.length + 1).split('/').some(seg => seg === '' || seg === '.' || seg === '..')) return false
    const real = await deps.run(['/bin/realpath', path]).catch(() => undefined)
    const realDir = await deps.run(['/bin/realpath', dir]).catch(() => undefined)
    if (real?.exitCode !== 0 || realDir?.exitCode !== 0) return false
    const r = real.stdout.replace(/\n$/, '')
    const d = realDir.stdout.replace(/\n$/, '')
    return d !== '' && r.startsWith(`${d}/`)
  }

  /**
   * True for a T3 attachment file: confined (isConfined), a regular file and not a
   * symlink. Anything else is not used.
   */
  async function isT3File(path: string): Promise<boolean> {
    if (!(await isConfined(path))) return false
    const link = await deps.run(['/bin/test', '-L', path]).catch(() => undefined)
    if (link?.exitCode !== 1) return false
    const file = await deps.run(['/bin/test', '-f', path]).catch(() => undefined)
    return file?.exitCode === 0
  }

  /** Width and height from `sips`, for a format imageSize cannot parse (HEIC, TIFF). */
  async function sipsSize(file: string): Promise<{ width: number; height: number } | undefined> {
    const r = await deps.run(['/usr/bin/sips', '-g', 'pixelWidth', '-g', 'pixelHeight', file]).catch(() => undefined)
    if (r?.exitCode !== 0) return undefined
    const w = /pixelWidth:\s*(\d+)/.exec(r.stdout)?.[1]
    const h = /pixelHeight:\s*(\d+)/.exec(r.stdout)?.[1]
    return w && h ? { width: Number(w), height: Number(h) } : undefined
  }

  return { findBinary, firstNoteDue, isConfined, isReady, isT3File, isUnlocked, lockPath, makeTempDir, markReady, readLevel, readNotice, readyPath, removeTempDir, sipsSize, unlock, writeBytes }
}

// ---------- Levels 00 to 04 ----------

/**
 * Numbered by rising paranoia: 00 off, 01 normal (default), 02 hardened,
 * 03 reserved (runs as 02), 04 lockdown.
 */
export type Level = 0 | 1 | 2 | 3 | 4

/** The one setting, relative to $HOME. Contents `00`..`04`, or the aliases `normal` (01) and `hardened` (02). */
export const LEVEL_FILE = '.config/cheapshot/paste-mode'
/** An older name for the same file. */
export const MODE_FILE = LEVEL_FILE

/** No setting file: level 01. */
export const DEFAULT_LEVEL: Level = 1
/**
 * An unknown, unreadable or reserved setting: the most restrictive level
 * that is built and still lets work go on (04 would block every paste).
 */
export const FAIL_CLOSED_LEVEL: Level = 2

/** Two-digit display form: 1 -> "01". */
export function levelName(l: Level): string {
  return `0${l}`
}

/**
 * The level a setting file's text names, or undefined. Accepts `00`..`04`
 * (and `0`..`4`), and the aliases `normal` = 01, `hardened` = 02,
 * any case, surrounding whitespace ignored. 03 is reserved: it parses, and
 * runAs turns it into 02.
 */
export function parseLevel(text: string): Level | undefined {
  const t = text.trim().toLowerCase()
  if (t === 'normal') return 1
  if (t === 'hardened') return 2
  const m = /^0?([0-4])$/.exec(t)
  return m ? (Number(m[1]) as Level) : undefined
}

/** The level a paste actually runs at: 03 is not built, so it runs as FAIL_CLOSED_LEVEL. */
export function runAs(l: Level): Level {
  return l === 3 ? FAIL_CLOSED_LEVEL : l
}

/** Level 04's unlock timestamp, relative to $HOME: epoch ms, 0600. */
export const UNLOCK_FILE = '.config/cheapshot/paste-unlock'
/** How long #cheapshot-allow keeps level 04 unlocked: 2 minutes. */
export const UNLOCK_WINDOW_MS = 120_000
/** Typed anywhere in a prompt at level 04, it opens the unlock window. */
export const ALLOW_MARKER = /(^|\s)#(?:cheapturn|cheapshot)-allow(?=\s|$)/gi

/** Where T3 Code saves each pasted file, relative to $HOME. */
export const T3_ATTACHMENTS = '.t3/userdata/attachments'

/** Level 04: what the model reads in place of the withheld attachments. */
export function withheldNotice(n: number, pixelsAsked: boolean): string {
  const s = n === 1 ? '' : 's'
  const pixels = pixelsAsked ? ' `#pixels` was typed, but at level 04 it needs #cheapturn-allow first.' : ''
  return `[cheapturn: ${n} attachment${s} withheld at level 04 (lockdown): no pixels, no text.${pixels} Do not open any attachment file. If you need ${n === 1 ? 'it' : 'them'}, ask the user; they type #cheapturn-allow and attach again.]`
}

/** Level 04: the drop line for a withheld prompt. */
export function withheldLine(n: number): string {
  const s = n === 1 ? '' : 's'
  return `cheapturn: level 04, ${n} attachment${s} withheld (not sent, not read); your text went on. Type #cheapturn-allow to let attachments through for ${UNLOCK_WINDOW_MS / 60_000} minutes`
}

/** True when the typed text holds #cheapshot-allow. T3's attachment lines are not typed text (see typedOnly). */
export function hasAllowMarker(text: string): boolean {
  ALLOW_MARKER.lastIndex = 0
  return ALLOW_MARKER.test(typedOnly(text))
}

/**
 * Removes the marker (and one space after it) and nothing else, so code keeps its spacing.
 * T3's attachment lines are left as they are (see onTypedLines).
 */
export function stripAllowMarker(text: string): string {
  return onTypedLines(text, l => dropOnLine(l, /(^|\s)#(?:cheapturn|cheapshot)-allow(?=\s|$)[ \t]?/gi)).trim()
}

/**
 * The typed region: every line above the first attachment-shaped line (isAttachmentShaped).
 * T3 puts the typed words first and its `[Attached image|file "<name>" is saved at: <path>]`
 * lines after them, and a file name can hold anything, quotes and line breaks included, so
 * nothing at or below the first such line is read as typed: "report #pixels.png" sends no
 * pixels, and "#cheapshot-allow notes.png" opens no level 04 window. A marker down there
 * holds the prompt instead (attachmentTrouble).
 */
export function typedOnly(text: string): string {
  const lines = text.split('\n')
  const at = firstShaped(lines)
  return (at < 0 ? lines : lines.slice(0, at)).join('\n')
}

/** A line that starts like a T3 attachment line or carries its `is saved at:` tail. */
function isAttachmentShaped(line: string): boolean {
  return ATTACHMENT_PREFIX.test(line) || SAVED_AT.test(line)
}

/** The index of the first attachment-shaped line, or -1. */
function firstShaped(lines: readonly string[]): number {
  return lines.findIndex(isAttachmentShaped)
}

/** Either marker, anywhere and in any case: below the typed region it holds the prompt. */
const ANY_MARKER = /#pixels|#(?:cheapturn|cheapshot)-allow/i

/**
 * True when the attachment region cannot be trusted, so the prompt is held (fails closed).
 * The region runs from the first attachment-shaped line to the end. Held when:
 * - a line there starts like an attachment line or holds `is saved at:` but ATTACHMENT_LINE
 *   cannot parse it (a `"` or line break in the name, a `]` in the path);
 * - the count of `is saved at:` in the whole text differs from the parsed lines;
 * - #pixels or #cheapshot-allow appears anywhere in the region (a name can fake any line);
 * - a non-blank line that is not attachment-shaped sits between two attachment lines;
 * - images are attached and the parsed image lines do not number the same.
 * `images` is the count of image attachments, or undefined when the prompt carries none.
 */
export function attachmentTrouble(text: string, images?: number): boolean {
  const lines = text.split('\n')
  const at = firstShaped(lines)
  if (at < 0) return false
  const region = lines.slice(at)
  if (region.some(l => isAttachmentShaped(l) && !ATTACHMENT_LINE.test(l))) return true
  const parsed = lines.filter(l => ATTACHMENT_LINE.test(l))
  if ((text.match(SAVED_AT_ALL) ?? []).length !== parsed.length) return true
  if (region.some(l => ANY_MARKER.test(l))) return true
  let last = region.length - 1
  while (last > 0 && !isAttachmentShaped(region[last]!)) last--
  if (region.slice(0, last + 1).some(l => l.trim() !== '' && !isAttachmentShaped(l))) return true
  if (images !== undefined && parsed.filter(l => /^\s*\[Attached images? /i.test(l)).length !== images) return true
  return false
}

/**
 * The typed words alone, for a held or withheld prompt and for the prompt box: the typed
 * region (no attachment line, so no path), without a captured-window block, markers removed.
 */
export function heldWords(text: string): string {
  return stripAllowMarker(stripPixelsMarker(typedOnly(stripCapturedWindow(text))))
}

/**
 * How many lines look like T3 attachment lines (isAttachmentShaped), parsed or not. The
 * register's crash path counts these, so a split or unparseable line is still held.
 */
export function attachmentShapedCount(text: string): number {
  return text.split('\n').filter(isAttachmentShaped).length
}

/**
 * The first and last lines of the block T3 Code adds below its attachment lines for a
 * captured window: the app name, the window title and its accessibility text, as JSON.
 * That text can hold anything on screen, secrets included, and is never forwarded.
 */
export const CAPTURED_START = 'Untrusted captured-window data follows as JSON.'
export const CAPTURED_END = 'End untrusted captured-window data.'
/** T3's line when it cut the captured-window blocks to fit its prompt budget. */
const CAPTURED_TRUNCATED = /^\s*\[Optional captured-window context was truncated/

/**
 * Removes every captured-window block: from each line that starts with CAPTURED_START to the
 * next line that is CAPTURED_END, both included. One with no end runs to the end of the text
 * (fails closed). JSON escapes line breaks, so the data cannot end its own block early.
 */
export function stripCapturedWindow(text: string): string {
  const out: string[] = []
  let inside = false
  for (const l of text.split('\n')) {
    if (!inside && l.trimStart().startsWith(CAPTURED_START)) inside = true
    if (inside) {
      if (l.trim() === CAPTURED_END) inside = false
      continue
    }
    if (CAPTURED_TRUNCATED.test(l)) continue
    out.push(l)
  }
  return out.join('\n').replace(/\n{3,}/g, '\n\n').trimEnd()
}

/** Why a prompt with attachment lines the mod cannot trust is held back. */
export const UNREADABLE_LINE =
  "the attachment lines could not be read safely: a \", ] or line break in a file name or path, a marker in or below them, " +
  "text between them, or a path outside T3's attachments folder; rename the file, or reword 'is saved at:', and attach it again"

/** The model-facing line for that hold, after the typed text in the no-box resubmit. */
export const UNREADABLE_NOTICE =
  "[cheapturn: this prompt's attachments were not sent: the attachment lines could not be read safely. " +
  'Ask the user to rename the file and attach it again. Do not open any attachment file.]'

/** The drop line for that hold. */
export const UNREADABLE_DROP = `cheapturn: prompt held back, attachments NOT sent (${UNREADABLE_LINE})`

/** Removes a marker from one line; a line that held one loses its trailing spaces too. */
function dropOnLine(line: string, marker: RegExp): string {
  // Repeat until nothing changes: one pass eats the space a doubled marker needs, so
  // "#pixels #pixels" would leave a live "#pixels" behind.
  let out = line
  for (let prev = ''; prev !== out; ) {
    prev = out
    out = out.replace(marker, '$1')
  }
  return out === line ? line : out.trimEnd()
}

/** Applies `f` to the lines of the typed region (see typedOnly); the lines below stay as they are. */
function onTypedLines(text: string, f: (line: string) => string): string {
  const lines = text.split('\n')
  const at = firstShaped(lines)
  return lines.map((l, i) => (at >= 0 && i >= at ? l : f(l))).join('\n')
}

// ---------- Layout hints from the OCR line boxes ----------

/** Most blocks listed per image; the rest are counted on one line. */
export const LAYOUT_MAX_BLOCKS = 10

/** How far a block's centre may sit from the image centre and still count as centred: this share of the width. */
export const CENTRE_TOLERANCE = 0.02

type Box = {
  minX: number; minY: number; maxX: number; maxY: number; first: number; last: number; snippet: string
  /** How many lines joined, and the spread of their left edges, right edges and centres (for alignmentOf). */
  lines: number; leftLo: number; leftHi: number; rightLo: number; rightHi: number; centreLo: number; centreHi: number
}

/** Decodes the first `maxBytes` bytes of base64 text (enough for an image header). */
export function decodeHead(base64: string, maxBytes = 65_536): Uint8Array {
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'
  const clean = base64.slice(0, Math.ceil((maxBytes * 4) / 3) + 4).replace(/[^A-Za-z0-9+/]/g, '')
  const out = new Uint8Array(Math.floor((clean.length * 3) / 4))
  let bits = 0
  let acc = 0
  let n = 0
  for (const ch of clean) {
    acc = (acc << 6) | alphabet.indexOf(ch)
    bits += 6
    if (bits >= 8) {
      bits -= 8
      out[n++] = (acc >> bits) & 0xff
    }
  }
  return out.subarray(0, n)
}

/** Pixel width and height from a PNG, GIF, JPEG or WebP header; undefined for anything else. */
export function imageSize(b: Uint8Array): { width: number; height: number } | undefined {
  const u16be = (i: number) => (b[i]! << 8) | b[i + 1]!
  const u16le = (i: number) => b[i]! | (b[i + 1]! << 8)
  const u24le = (i: number) => b[i]! | (b[i + 1]! << 8) | (b[i + 2]! << 16)
  const u32be = (i: number) => ((b[i]! << 24) >>> 0) + (b[i + 1]! << 16) + (b[i + 2]! << 8) + b[i + 3]!
  const ok = (width: number, height: number) => (width > 0 && height > 0 ? { width, height } : undefined)
  // PNG: signature, then the IHDR chunk: width and height, big-endian, at 16 and 20.
  if (b.length >= 24 && b[0] === 0x89 && b[1] === 0x50 && b[2] === 0x4e && b[3] === 0x47) return ok(u32be(16), u32be(20))
  // GIF: "GIF8", logical screen width and height, little-endian, at 6 and 8.
  if (b.length >= 10 && b[0] === 0x47 && b[1] === 0x49 && b[2] === 0x46 && b[3] === 0x38) return ok(u16le(6), u16le(8))
  // WebP: RIFF....WEBP, then a VP8X, VP8L or VP8 chunk.
  if (b.length >= 30 && String.fromCharCode(...b.subarray(0, 4)) === 'RIFF' && String.fromCharCode(...b.subarray(8, 12)) === 'WEBP') {
    const kind = String.fromCharCode(...b.subarray(12, 16))
    if (kind === 'VP8X') return ok(u24le(24) + 1, u24le(27) + 1)
    if (kind === 'VP8L') {
      const v = b[21]! | (b[22]! << 8) | (b[23]! << 16) | (b[24]! << 24)
      return ok((v & 0x3fff) + 1, ((v >>> 14) & 0x3fff) + 1)
    }
    if (kind === 'VP8 ') return ok(u16le(26) & 0x3fff, u16le(28) & 0x3fff)
    return undefined
  }
  // JPEG: walk the segments to the first start-of-frame (SOF0 to SOF15, not DHT, JPG or DAC).
  if (b.length >= 4 && b[0] === 0xff && b[1] === 0xd8) {
    let i = 2
    while (i + 9 < b.length) {
      if (b[i] !== 0xff) return undefined
      const m = b[i + 1]!
      if (m === 0xff) { i++; continue }
      if (m === 0xd8 || m === 0x01 || (m >= 0xd0 && m <= 0xd7)) { i += 2; continue }
      if (m >= 0xc0 && m <= 0xcf && m !== 0xc4 && m !== 0xc8 && m !== 0xcc) return ok(u16be(i + 7), u16be(i + 5))
      i += 2 + u16be(i + 2)
    }
  }
  return undefined
}

/**
 * Groups OCR lines into blocks: a line joins the block above when their x
 * ranges overlap and it sits within 1.5 line heights below or above it. Lines
 * come in reading order from cheapshot, but its row sort can hand back the
 * second line of a wrapped headline first (CHE-930), so a line just above the
 * block still joins it; the block's box, line range and snippet then read top
 * to bottom, then left to right.
 */
export function blocksOf(lines: NonNullable<CheapshotResult['lines']>): Box[] {
  const blocks: Box[] = []
  // Where each block's topmost (then leftmost) line starts, to pick its snippet.
  const tops: { y: number; x: number }[] = []
  lines.forEach((line, i) => {
    const bb = line.bbox
    if (!bb || bb.length !== 4 || bb.some(v => typeof v !== 'number' || !Number.isFinite(v))) return
    const [minX, minY, maxX, maxY] = bb as [number, number, number, number]
    const n = line.n ?? i + 1
    const h = Math.max(1, maxY - minY)
    const prev = blocks.at(-1)
    const top = tops.at(-1)
    if (prev && top && minY - prev.maxY <= 1.5 * h && prev.minY - maxY <= 1.5 * h && minX <= prev.maxX && maxX >= prev.minX) {
      if (minY < top.y || (minY === top.y && minX < top.x)) {
        top.y = minY
        top.x = minX
        prev.snippet = (line.text ?? '').trim()
      }
      prev.minX = Math.min(prev.minX, minX)
      prev.minY = Math.min(prev.minY, minY)
      prev.maxX = Math.max(prev.maxX, maxX)
      prev.maxY = Math.max(prev.maxY, maxY)
      prev.first = Math.min(prev.first, n)
      prev.last = Math.max(prev.last, n)
      prev.lines += 1
      prev.leftLo = Math.min(prev.leftLo, minX)
      prev.leftHi = Math.max(prev.leftHi, minX)
      prev.rightLo = Math.min(prev.rightLo, maxX)
      prev.rightHi = Math.max(prev.rightHi, maxX)
      prev.centreLo = Math.min(prev.centreLo, (minX + maxX) / 2)
      prev.centreHi = Math.max(prev.centreHi, (minX + maxX) / 2)
      return
    }
    blocks.push({
      minX, minY, maxX, maxY, first: n, last: n, snippet: (line.text ?? '').trim(),
      lines: 1, leftLo: minX, leftHi: minX, rightLo: maxX, rightHi: maxX,
      centreLo: (minX + maxX) / 2, centreHi: (minX + maxX) / 2,
    })
    tops.push({ y: minY, x: minX })
  })
  return blocks
}

/**
 * left, centred or right, from where the block's centre sits against the image centre. Text
 * that shares a left edge with a ragged right is left whatever its margins: lines inside the
 * block, or another block of the same image (`others`), such as the cells of a table column.
 */
export function alignmentOf(
  b: Pick<Box, 'minX' | 'maxX'> & Partial<Pick<Box, 'lines' | 'leftLo' | 'leftHi' | 'rightLo' | 'rightHi' | 'centreLo' | 'centreHi'>>,
  width: number,
  others: readonly Pick<Box, 'minX' | 'maxX'>[] = [],
): 'left' | 'centred' | 'right' {
  const tolerance = Math.max(4, width * CENTRE_TOLERANCE)
  // Lines that share a left edge while their right edges vary are left-aligned (a bulleted list,
  // a ragged-right paragraph, a table column), even when the margins happen to match (CHE-931).
  if (
    (b.lines ?? 1) >= 2 && b.leftLo !== undefined && b.leftHi !== undefined && b.rightLo !== undefined &&
    b.rightHi !== undefined && b.centreLo !== undefined && b.centreHi !== undefined &&
    b.leftHi - b.leftLo <= tolerance && b.rightHi - b.rightLo > tolerance &&
    // The left edges agree better than the line centres do. Centred lines keep their centres
    // together while both edges move, so box jitter cannot tip them over at any image size.
    b.leftHi - b.leftLo < b.centreHi - b.centreLo
  ) return 'left'
  const offset = (b.minX + b.maxX) / 2 - width / 2
  // Another block's left edge counts only for a block its own margins do not centre, and whose
  // own left edges agree: a centred headline stays centred when a byline or a nav link happens
  // to start at its left edge.
  const ownLeftAgrees = b.leftLo === undefined || b.leftHi === undefined || b.leftHi - b.leftLo <= tolerance
  if (
    Math.abs(offset) > tolerance && ownLeftAgrees &&
    others.some(o => o !== b && Math.abs(o.minX - b.minX) <= tolerance && Math.abs(o.maxX - b.maxX) > tolerance)
  ) return 'left'
  if (Math.abs(offset) <= tolerance) return 'centred'
  return offset < 0 ? 'left' : 'right'
}

/**
 * Columns: blocks whose x ranges overlap are joined (transitively) into
 * groups. Groups count as columns only when two of them sit side by side
 * (some of their blocks share a y range); stacked groups, such as a centred
 * headline over a dek pushed left, are one column. Returns each column's x
 * range, left to right.
 */
export function columnsOf(blocks: readonly Pick<Box, 'minX' | 'maxX' | 'minY' | 'maxY'>[]): [number, number][] {
  const sorted = [...blocks].sort((a, b) => a.minX - b.minX)
  const groups: { minX: number; maxX: number; members: typeof sorted }[] = []
  for (const b of sorted) {
    const last = groups.at(-1)
    if (last && b.minX <= last.maxX) {
      last.maxX = Math.max(last.maxX, b.maxX)
      last.members.push(b)
    } else groups.push({ minX: b.minX, maxX: b.maxX, members: [b] })
  }
  const sideBySide = groups.some((g, i) =>
    groups.slice(i + 1).some(h => g.members.some(a => h.members.some(b => a.minY < b.maxY && b.minY < a.maxY))),
  )
  if (groups.length < 2 || !sideBySide) {
    return groups.length === 0 ? [] : [[Math.min(...groups.map(g => g.minX)), Math.max(...groups.map(g => g.maxX))]]
  }
  return groups.map(g => [g.minX, g.maxX] as [number, number])
}

/**
 * The compact layout block for one image: its size, then per text block the
 * x range, left and right margins, the offset of its centre from the image
 * centre, an alignment guess and a short snippet of its first (redacted)
 * line, then the column grouping. Text only: pictures, cards, rules and
 * colour are not in it. Undefined when there are no usable line boxes.
 */
export function layoutBlock(
  label: string,
  size: { width: number; height: number },
  lines: NonNullable<CheapshotResult['lines']>,
  redactedText?: string,
): string | undefined {
  const blocks = blocksOf(lines)
  // A snippet is shown only when it is also in the redacted OCR text, so the
  // layout block can never carry text the OCR block does not (cheapshot 0.6.0
  // redacts lines[].text; this guards a build that would not).
  if (redactedText !== undefined) for (const b of blocks) if (!redactedText.includes(b.snippet)) b.snippet = ''
  if (blocks.length === 0) return undefined
  const { width, height } = size
  const r = (v: number) => Math.round(v)
  const signed = (v: number) => (r(v) > 0 ? `+${r(v)}` : `${r(v)}`)
  const name = label.split(' (')[0]
  const out = [`[${name} layout, from OCR line boxes in px (text only; pictures, rules and colour not seen)]`]
  out.push(`size ${width}x${height}, centre x=${r(width / 2)}`)
  blocks.slice(0, LAYOUT_MAX_BLOCKS).forEach((b, i) => {
    const which = b.first === b.last ? `line ${b.first}` : `lines ${b.first}-${b.last}`
    const snip = b.snippet.length > 24 ? `${b.snippet.slice(0, 23)}…` : b.snippet
    const offset = (b.minX + b.maxX) / 2 - width / 2
    out.push(
      `${i + 1}. ${which} "${neutralise(snip)}": x ${r(b.minX)}-${r(b.maxX)}, y ${r(b.minY)}-${r(b.maxY)}; ` +
        `margins L${r(b.minX)} R${r(width - b.maxX)}; centre ${signed(offset)} (${signed((offset * 100) / width)}%); ${alignmentOf(b, width, blocks)}`,
    )
  })
  if (blocks.length > LAYOUT_MAX_BLOCKS) out.push(`... ${blocks.length - LAYOUT_MAX_BLOCKS} more blocks`)
  const cols = columnsOf(blocks)
  out.push(`columns: ${cols.length} (${cols.map(c => `x ${r(c[0])}-${r(c[1])}`).join(' | ')})`)
  out.push(`[end of ${name} layout]`)
  return out.join('\n')
}

/** How long the warm-up run may take: `cheapshot warm` stops itself at 60 s, plus 2 s to cancel. */
export const WARM_UP_TIMEOUT_MS = 70_000

/**
 * How long the first paste after an install or a macOS update waits for `cheapshot warm`. macOS
 * compiles Vision's models once per code signature, about 25 to 32 s, longer than the 25 s a read
 * gets.
 * `cheapshot warm` has 60 s and reads only its built-in image. Every other paste keeps CUTOFF_MS.
 */
export const FIRST_WAIT_MS = 75_000
/** A warm-up that exits 3 sooner than this is tried once more (`retry_under` in cheapshot-warm.sh). */
const WARM_RETRY_UNDER_MS = 20_000

/** The status line and toast during that wait. */
export const GETTING_READY = 'cheapturn: getting ready on this Mac, about 30 seconds, once after an install or a macOS update...'

/**
 * Runs `cheapshot warm` (its own built-in image, no ledger line) so macOS Vision has its
 * models loaded before the first paste. Meant to be started and not awaited at session start.
 * Never rejects: resolves 'warm', or the reason it could not warm.
 */
export async function warmUp(deps: Pick<Deps, 'run' | 'getHome'>): Promise<string> {
  const t = tools(deps)
  let dir: string | undefined
  try {
    const bin = await t.findBinary()
    dir = await t.makeTempDir()
    // -t 0: when another cheapshot holds the lock it is loading the same
    // models, so this warm-up is not needed and gets out of the way.
    const ran = await deps.run(
      [LOCKF, '-k', '-s', '-t', '0', t.lockPath(dir), bin, 'warm'],
      { timeoutMs: WARM_UP_TIMEOUT_MS },
    )
    if (ran.exitCode === EX_TEMPFAIL) return 'skipped: another cheapturn run is warming it'
    if (ran.exitCode !== 0) return `cheapturn exited ${ran.exitCode}`
    await t.markReady(await t.readyPath(bin, dir))
    return 'warm'
  } catch (err) {
    return short(err)
  } finally {
    if (dir) await t.removeTempDir(dir)
  }
}

/**
 * Least time between prompt-time warm-ups in one session: 90 s. Measured: warm (0.3 s) after 30,
 * 60 and 120 s idle, cold (25.4 s) after 240 s.
 */
export const WARM_EVERY_MS = 90_000

let lastWarmAt: number | undefined

/** Tests only: forget when this session last warmed. */
export function resetWarmClock(): void {
  lastWarmAt = undefined
}

/**
 * Called on every prompt submit with no images: starts warmUp (not awaited)
 * when this session has not warmed in WARM_EVERY_MS, so a paste in an active
 * session finds Vision already loaded (measured: cold 25.8 s, warm 0.2 s).
 * Returns whether it started one. A prompt with images skips it:
 * the paste handler runs cheapshot itself.
 */
export function warmIfStale(deps: Pick<Deps, 'run' | 'getHome'>, hasImages: boolean, now = Date.now()): boolean {
  if (hasImages) return false
  if (lastWarmAt !== undefined && now - lastWarmAt < WARM_EVERY_MS) return false
  lastWarmAt = now
  void warmUp(deps)
  return true
}

/**
 * What the model and the person see in a host with no prompt box (T3 Code,
 * any Agent SDK host) when an image could not be read: the typed text, then
 * this line. The image itself is never sent.
 */
export function notSentNotice(n: number, why: string): string {
  return `[cheapturn: ${n} image${n === 1 ? '' : 's'} not sent (${why}). Paste again, or add \`#pixels\` to send a masked copy. Do not open the image file yourself.]`
}

/**
 * The typed text plus the not-sent line, for the no-box resubmit. imagesOnly keeps
 * T3's `[Attached file ...]` lines for files that are not images (see stripAttachmentPaths).
 */
export function notSentText(typed: string, n: number, why: string, imagesOnly = false): string {
  return [stripAttachmentPaths(typed, imagesOnly), notSentNotice(n, why)].filter(s => s !== '').join('\n\n')
}

/**
 * Prompts with no prompt box to go back to when dropped. An Agent SDK host
 * (T3 Code, claude -p with stream-json) submits with origin `sdk`; any origin
 * the person did not type at the composer or bridge (a notification, a peer,
 * an auto-continuation, an unclassified turn) was never in a box either, so a
 * plain drop would lose it with nothing on screen.
 */
export function hasNoBox(e: PromptSubmitInput): boolean {
  return !BOX_ORIGINS.has(e.origin.kind)
}

export function createHandler(deps: Deps) {
  const { findBinary, firstNoteDue, isConfined, isReady, isT3File, isUnlocked, lockPath, makeTempDir, markReady, readLevel, readNotice, readyPath, removeTempDir, sipsSize, unlock, writeBytes } = tools(deps)

  /** Reads every slice of one attachment and joins the base64. */
  async function readAll(id: string): Promise<{ base64: string; mediaType: string }> {
    let base64 = ''
    let mediaType = 'image/png'
    let offset: number | undefined = undefined
    do {
      const slice: PromptMedia = await deps.readMedia(offset === undefined ? { id } : { id, offset })
      if (slice.deny !== undefined) throw new PassThrough(`could not read the image (${slice.deny})`)
      if (slice.unreadable !== undefined) throw new PassThrough(`image unreadable (${slice.unreadable})`)
      base64 += slice.base64
      mediaType = slice.mediaType
      offset = slice.next
    } while (offset !== undefined)
    return { base64, mediaType }
  }


  // The custom rules file, looked up once per session: `--rules <path>`, or nothing.
  let rules: string[] | undefined
  async function rulesArgs(): Promise<string[]> {
    if (rules) return rules
    const home = await deps.getHome()
    const path = home ? `${home}/.config/cheapshot/redaction-rules.json` : ''
    const found = path ? await deps.run(['/bin/test', '-f', path]).catch(() => undefined) : undefined
    rules = found?.exitCode === 0 ? ['--rules', path] : []
    return rules
  }

  /**
   * One locked cheapshot run over `files`, cut off at CUTOFF_MS: its
   * `results`, a Pending (still running in the background, which then owns
   * `dir`), or a PassThrough.
   */
  async function runCheapshot(bin: string, dir: string, files: readonly string[], tag: readonly string[] = VIA_ARGS): Promise<CheapshotResult[]> {
    // --all-rules, as the cheapshot plugin's Read hook passes: every built-in rule runs, whatever
    // a rules file or preset switches off. The person's own rules file still adds its rules.
    const argv = detachedArgv(dir, lockPath(dir), [bin, '--json', ...tag, '--all-rules', ...(await rulesArgs()), ...files])
    const ran = await deps
      .run(argv, { timeoutMs: WRAPPER_TIMEOUT_MS })
      .catch((err: unknown) => {
        // The engine's abort text repeats the whole path; keep the toast short.
        const why = /still running|timed? ?out|aborted/i.test(short(err))
          ? `in ${WRAPPER_TIMEOUT_MS / 1000} s`
          : `(${short(err)})`
        throw new PassThrough(`cheapturn did not finish ${why}`)
      })

    if (ran.exitCode === PENDING_EXIT && ran.stderr.includes(PENDING_MARK)) {
      throw new Pending(`cheapturn still running after ${CUTOFF_MS / 1000} s, likely a cold start`)
    }

    if (ran.exitCode === EX_TEMPFAIL && ran.stdout.trim() === '') {
      throw new PassThrough(`cheapturn busy for ${LOCK_WAIT_S} s with another run, likely a cold start`)
    }

    // Exit 2 with no output: most often an older binary refusing --via auto_ocr, but also a
    // rules file that is not valid or any other uncaught error. The wrapper drops stderr.
    // The command has the name this plugin runs, which old and new versions both have.
    if (ran.exitCode === EX_USAGE && ran.stdout.trim() === '') {
      throw new PassThrough('cheapturn refused its arguments (exit 2): needs cheapturn 0.7.1 or newer; on a newer binary, run `cheapshot --rules ~/.config/cheapshot/redaction-rules.json <image>` in a terminal to see why (for example a rules file that is not valid)')
    }

    // cheapshot exits non-zero when any file failed (its JSON then has a per-file error).
    if (ran.exitCode !== 0) {
      let why = ''
      try {
        const failed = (JSON.parse(ran.stdout) as { results?: CheapshotResult[] }).results?.find(r => r.error)
        if (failed?.error) why = `: ${failed.error}`
      } catch { /* no JSON: the exit code alone */ }
      throw new PassThrough(`cheapturn exited ${ran.exitCode}${why}`)
    }

    let parsed: { results?: CheapshotResult[]; redacted?: unknown; redaction_switch?: unknown }
    try {
      parsed = JSON.parse(ran.stdout) as typeof parsed
    } catch {
      throw new PassThrough(`cheapturn exited ${ran.exitCode} without JSON`)
    }
    // cheapshot 0.7.1+ says whether it redacted. Only true is sent: false, and a payload
    // without the key (an older binary, so unknown), fail closed.
    if (parsed.redacted === undefined) throw new PassThrough(REDACTION_UNKNOWN)
    // The one exception is a person's own `cheapshot redaction off`, which it names.
    const off = parsed.redacted === false && parsed.redaction_switch === 'off'
    if (!off && parsed.redacted !== true) throw new PassThrough('cheapturn did not redact the text')
    // Set on every result, so a field of that name inside one never counts.
    return (parsed.results ?? []).map(r => ({ ...r, unredacted: off }))
  }

  /**
   * The first paste after an install or a macOS update (FIRST_WAIT_MS): run
   * `cheapshot warm` under the lock, wait for it, and say so. A warm-up already running holds the
   * lock, so this waits for it too. Past the wait it throws Pending, like a cut-off read, and the
   * warm-up goes on in the background. A quick exit 3 (a cold start often fails once, then passes)
   * is tried once more at once, inside the same wait. One that
   * fails is not marked, and the read goes ahead on its usual limits.
   */
  async function getReady(bin: string, dir: string, n: number): Promise<void> {
    const ready = await readyPath(bin, dir)
    if (await isReady(ready)) return
    status(GETTING_READY)
    toast(GETTING_READY)
    const now = deps.now ?? Date.now
    const t0 = now()
    const warm = (waitMs: number) => deps
      .run(detachedArgv(dir, lockPath(dir), [bin, 'warm'], waitMs), { timeoutMs: waitMs + 10_000 })
      .catch(() => undefined)
    let ran = await warm(FIRST_WAIT_MS)
    const took = now() - t0
    if (ran?.exitCode === 3 && took >= 0 && took < WARM_RETRY_UNDER_MS) ran = await warm(FIRST_WAIT_MS - took)
    if (ran?.exitCode === PENDING_EXIT && ran.stderr.includes(PENDING_MARK)) {
      throw new Pending('cheapturn is still getting ready')
    }
    if (ran?.exitCode === 0) await markReady(ready)
    status(readingStatus(n))
  }

  /**
   * Runs cheapshot over every image at once and returns one result per image.
   * Every image with line boxes gets a layout block. An image is read from the
   * engine (`id`, copied into the private temp folder) or, for T3's path-only
   * lines, from T3's own file (`path`, checked by isT3File, read in place).
   */
  async function ocr(images: readonly Source[], level: Level = 2): Promise<OcrImage[]> {
    const bin = await findBinary()
    const dir = await makeTempDir()
    // Set when a cut-off run takes `dir` over: it removes it when cheapshot ends.
    let handedOff = false
    const label = (i: number) => labelOf(images[i]!, i, level)
    try {
      const files: string[] = []
      // Pixel size from each image's header, for the layout block and the photo check
      // (cheapshot's JSON has none for images).
      const sizes: ({ width: number; height: number } | undefined)[] = []
      for (const [i, image] of images.entries()) {
        if (image.path !== undefined) {
          files.push(image.path)
          sizes.push(await sipsSize(image.path))
          continue
        }
        const { base64, mediaType } = await readAll(image.id ?? '')
        const file = `${dir}/image-${i + 1}.${EXTENSIONS[mediaType] ?? 'png'}`
        await writeBytes(file, base64)
        files.push(file)
        sizes.push(imageSize(decodeHead(base64)))
      }

      let results: CheapshotResult[]
      try {
        await getReady(bin, dir, images.length)
        results = await runCheapshot(bin, dir, files)
      } catch (err) {
        if (err instanceof Pending) {
          handedOff = true
          return images.map((_, i) => ({ label: label(i), text: '', pending: true, textTokens: 0, imageTokens: 0, redactions: 0 }))
        }
        throw err
      }
      // Match by file name; fall back to position only when the result names no file. A
      // result naming another file counts as missing, so the prompt is held.
      const resultOf = (rs: CheapshotResult[], i: number, list: readonly string[]) =>
        rs.find(x => x.file === list[i]) ?? (rs[i] && rs[i].file == null ? rs[i] : undefined)
      const byImage = images.map((_, i) => resultOf(results, i, files))
      byImage.forEach((r, i) => {
        if (!r || r.error) throw new PassThrough(`cheapturn failed on ${label(i)}: ${r?.error ?? 'no result'}`)
      })
      // The first read of each image, kept for the photo check after the retry.
      const first = byImage.slice() as CheapshotResult[]

      // One retry, in a fresh process, for every empty result (a cold start can
      // return no text with exit 0). No ledger line: the first run wrote one.
      const pendingAfter = new Set<number>()
      const retried = new Map<number, CheapshotResult>()
      const suspects = byImage
        .map((r, i) => ({ r: r!, i }))
        .filter(({ r }) => (r.text ?? '').trim() === '')
        .map(({ i }) => i)
      if (suspects.length > 0) {
        const again = suspects.map(i => files[i]!)
        let second: CheapshotResult[] | undefined
        try {
          second = await runCheapshot(bin, dir, again, NO_LEDGER_ARGS)
        } catch (err) {
          // The retry passed the cutoff too: those images get the still-being-read note.
          if (!(err instanceof Pending)) throw err
          handedOff = true
          for (const i of suspects) pendingAfter.add(i)
        }
        if (second) {
          const got = second
          // A retry that leaves an image out or errors on one holds the prompt back.
          suspects.forEach((i, k) => {
            const r = resultOf(got, k, again)
            if (!r || r.error) throw new PassThrough(`cheapturn's retry failed on ${label(i)}: ${r?.error ?? 'no result'}`)
            retried.set(i, r)
            if ((r.text ?? '').trim() !== '') byImage[i] = r
          })
        }
      }

      // Still empty after the retry (and not still being read): not sent. The prompt goes on
      // with a notice telling the model to ask the person before it gets pixels.
      const stillEmpty = suspects.filter(i => !pendingAfter.has(i) && (byImage[i]!.text ?? '').trim() === '')
      // A photo, at 00 only: both reads complete and both say `screenshot_like: false` (a
      // missing flag is not a photo), and the image is at least PHOTO_MIN_SIDE px each way.
      // Pixels go only when every image in the paste is one, so text that was read never goes
      // as pixels beside it.
      const isPhoto = (i: number) =>
        first[i]!.screenshot_like === false &&
        retried.get(i)?.screenshot_like === false &&
        (sizes[i]?.width ?? 0) >= PHOTO_MIN_SIDE &&
        (sizes[i]?.height ?? 0) >= PHOTO_MIN_SIDE
      if (level === 0 && stillEmpty.length === images.length && stillEmpty.every(isPhoto)) {
        throw new NoText(`no text found in ${label(stillEmpty[0]!)}`, stillEmpty.some(i => byImage[i]!.unredacted))
      }
      const emptyAfter = new Set(stillEmpty)

      const out: OcrImage[] = images.map((_, i) => {
        const r = byImage[i]!
        const text = (r.text ?? '').trim()
        if (pendingAfter.has(i)) return { label: label(i), text: '', pending: true, textTokens: 0, imageTokens: 0, redactions: 0 }
        return {
          label: label(i),
          text,
          ...(emptyAfter.has(i) ? { empty: true } : {}),
          textTokens: r.text_tokens ?? 0,
          imageTokens: r.image_tokens ?? 0,
          redactions: r.unredacted ? 'off' : Object.values(r.redactions ?? {}).reduce((a, b) => a + b, 0),
        }
      })

      // Layout hints, both modes: only images that read as text and came with line boxes.
      for (const [i, img] of out.entries()) {
        const lines = byImage[i]!.lines ?? []
        if (img.pending || img.empty || lines.length === 0) continue
        const r = byImage[i]!
        const size = r.width && r.height ? { width: r.width, height: r.height } : sizes[i] ?? (await sipsSize(files[i]!))
        const block = size ? layoutBlock(img.label, size, lines, img.text) : undefined
        if (block) img.layout = block
      }

      return out
    } finally {
      if (!handedOff) await removeTempDir(dir)
    }
  }

  /**
   * #pixels: one masked copy per image, from `cheapshot prompt-pixels` (every built-in rule,
   * plus the custom rules file), with a Read ticket each. A pasted image is written to a 0700
   * temp folder that is kept PIXELS_KEEP_S for the ticket's hash check; a T3 file is used in
   * place. Any image left unmasked throws a PassThrough: nothing is half sent.
   */
  async function maskCopies(images: readonly Source[], level: Level): Promise<MaskedCopy[]> {
    const bin = await findBinary()
    const dir = await makeTempDir()
    let kept = false
    try {
      const files: string[] = []
      for (const [i, image] of images.entries()) {
        if (image.path !== undefined) {
          files.push(image.path)
          continue
        }
        const { base64, mediaType } = await readAll(image.id ?? '')
        const file = `${dir}/image-${i + 1}.${EXTENSIONS[mediaType] ?? 'png'}`
        await writeBytes(file, base64)
        files.push(file)
      }
      const prompt = ['#pixels', ...files.map((f, i) => `[Attached image "image-${i + 1}" is saved at: ${f}]`)].join('\n')
      const sid = plainId(await deps.sessionId?.().catch(() => undefined))
      const rules = await rulesArgs()
      const ran = await deps
        .run(
          [LOCKF, '-k', '-s', '-t', String(PIXELS_LOCK_WAIT_S), lockPath(dir), bin, 'prompt-pixels',
            '--cwd', dir, ...(sid ? ['--session', sid] : []), '--tool', 'Read'],
          { stdin: prompt, timeoutMs: PIXELS_TIMEOUT_MS, ...(rules[1] ? { env: { CHEAPSHOT_RULES: rules[1] } } : {}) },
        )
        .catch((err: unknown) => {
          throw new PassThrough(`cheapturn prompt-pixels did not finish (${short(err)})`)
        })
      if (ran.exitCode !== 0) throw new PassThrough(`cheapturn prompt-pixels exited ${ran.exitCode}`)
      let out: { redaction_switch?: unknown; images?: { masked?: unknown; status?: unknown }[] }
      try {
        out = JSON.parse(ran.stdout) as typeof out
      } catch {
        throw new PassThrough('cheapturn prompt-pixels gave no JSON')
      }
      const got = out.images ?? []
      const copies = files.map((_, i): MaskedCopy => {
        const r = got[i]
        if (got.length !== files.length || r?.status !== 'masked' || typeof r.masked !== 'string' || r.masked === '') {
          throw new PassThrough(`no masked copy of ${labelOf(images[i]!, i, level)}`)
        }
        return { label: labelOf(images[i]!, i, level), masked: r.masked, ...(out.redaction_switch === 'off' ? { unpainted: true } : {}) }
      })
      // Keep the pasted originals for the ticket. A folder that cannot be scheduled for removal
      // is removed now: its tickets then fail, so nothing is sent.
      if (images.some(im => im.path === undefined)) {
        const keep = await deps.run(keepArgv(dir)).catch(() => undefined)
        if (keep?.exitCode !== 0) throw new PassThrough('could not keep the pasted image for its masked copy')
        kept = true
      }
      return copies
    } finally {
      if (!kept) await removeTempDir(dir)
    }
  }

  // Toasts and the status line never throw out of the handler: a failure path
  // that threw would leave the decision to the register's .catch instead.
  const toast = (text: string): void => {
    try { deps.toast(text) } catch { /* nothing to show it on */ }
  }
  const status = (text: string | undefined): void => {
    try { deps.status(text) } catch { /* nothing to show it on */ }
  }

  return async function onSubmit(e: PromptSubmitInput, next: Next): Promise<PromptSubmitResult> {
    // A plugin's own prompt (this mod's resubmission included) passes: no loop.
    if (e.origin.kind === 'plugin') return next(e)
    const attachments = e.attachments ?? []
    const images = attachments.filter(a => a.type === 'image')
    // A slash command or a hidden prompt: the engine does not apply a rewrite of its text,
    // so one that carries an image, or a T3 image line, is held back below (or withheld at
    // 04), never sent as pixels and never with a path.
    // Every other origin with images is read: an origin this mod did not expect must never
    // be a way for pixels to go through.
    const special = e.command !== undefined || e.isMeta === true

    // The person's own T3 lines only: a peer's, a channel's or a notice's text (which can
    // quote an attachment line) never counts as an attachment.
    const person = isPersonOrigin(e)
    // Markers count only in what the person typed this turn (not an auto-continuation).
    const markers = isMarkerOrigin(e)

    // T3's captured-window block (app, window title, accessibility text as JSON) can hold
    // anything on screen: it is removed at every level and never forwarded. A command's text
    // cannot be rewritten, so one that carries the block is held.
    const cleaned = stripCapturedWindow(e.text)
    if (cleaned !== e.text) {
      if (special) {
        toast(CAPTURED_HELD)
        return { drop: CAPTURED_HELD }
      }
      e = { ...e, text: cleaned }
    }

    // Attachment lines the mod cannot trust (attachmentTrouble: a line it cannot parse, a
    // marker in or below them, text between them, a count that does not match the images),
    // or one whose path is not confined to T3's attachments folder: nothing is guessed or
    // read, and the lines go nowhere. Checked only when there is an attachment or a line
    // shaped like T3's (so typed words such as "[Attached image of the bug]" pass). Held back
    // at every level, before any other early return; the resubmit carries the typed region
    // only, no `is saved at:` line.
    const t3Shaped = e.text.split('\n').some(l => ATTACHMENT_PREFIX.test(l))
    const untrusted = async (): Promise<boolean> => {
      if (attachmentTrouble(e.text, attachments.length > 0 ? images.length : undefined)) return true
      for (const l of attachmentLines(e.text)) if (!(await isConfined(l.path).catch(() => false))) return true
      return false
    }
    if (person && (attachments.length > 0 || t3Shaped) && (await untrusted())) {
      toast(UNREADABLE_DROP)
      if (hasNoBox(e) && !special) {
        const words = [heldWords(e.text), UNREADABLE_NOTICE].filter(t => t !== '').join('\n\n')
        void deps.submit({ text: words, ...asUserOf(e) }).catch(() => undefined)
      }
      return { drop: UNREADABLE_DROP }
    }

    const pathLines = person ? attachmentLines(e.text) : []
    // A command or hidden prompt with no attachment and no T3 line passes as it came.
    if (special && attachments.length === 0 && pathLines.length === 0) return next(e)
    const allowAsked = markers && hasAllowMarker(e.text)
    // Nothing for the mod: no attachment, no T3 attachment line, no #cheapshot-allow.
    if (attachments.length === 0 && pathLines.length === 0 && !allowAsked) return next(e)

    // The level (LEVEL_FILE), read on every paste. A failure reads as FAIL_CLOSED_LEVEL.
    const setting: Level = await readLevel().catch((): Level => FAIL_CLOSED_LEVEL)
    let level = runAs(setting)
    let text = e.text

    if (level === 4) {
      // The unlock window belongs to the session that opened it.
      const sid = await deps.sessionId?.().catch(() => undefined)
      // #cheapshot-allow opens the window (and this prompt goes through); else an open window does.
      const opened = allowAsked && !special && (await unlock(sid).catch(() => false))
      const unlocked = opened || (await isUnlocked(sid).catch(() => false))
      if (!unlocked) {
        const n = Math.max(attachments.length, pathLines.length)
        if (n === 0) {
          // #cheapshot-allow typed, but the window could not be opened: say so, send the words.
          const why = 'cheapturn: level 04, could not open the unlock window; attachments stay withheld'
          toast(why)
          const words = stripAllowMarker(text)
          return words === '' ? { drop: why } : next({ ...e, text: words })
        }
        // Only the typed words go on, with the notice: no attachment line, no path, nothing below.
        const withheld = [heldWords(text), withheldNotice(n, markers && hasPixelsMarker(text))]
          .filter(t => t !== '')
          .join('\n\n')
        const line = withheldLine(n)
        toast(line)
        // A command or hidden prompt is only dropped: its text is not the person's prompt to resend.
        if (!special) void deps.submit({ text: withheld, ...asUserOf(e) }).catch(() => undefined)
        return { drop: line }
      }
      if (opened) toast(`cheapturn: level 04 unlocked for ${UNLOCK_WINDOW_MS / 60_000} minutes`)
      // Unlocked: this prompt runs at level 01.
      level = 1
    }
    if (allowAsked && !special) {
      text = stripAllowMarker(text)
      e = { ...e, text }
      // A bare #cheapshot-allow is a switch, not a prompt: nothing to send the model.
      if (text === '' && attachments.length === 0) {
        return { drop: setting === 4 ? `cheapturn: level 04 unlocked for ${UNLOCK_WINDOW_MS / 60_000} minutes` : `cheapturn: #cheapturn-allow does nothing at level ${levelName(setting)}` }
      }
    }

    // T3's path-only image lines: an image T3 saved and named, with no image in the engine's
    // list (a command, a hidden prompt, or an SDK prompt without one). Read from T3's file at
    // 00 and 01 like any pasted image; dropped with a not-sent notice at 02 (no image, no path).
    const pathImages = images.length === 0 && !special ? pathLines.filter(isImageLine) : []
    const commandImages = special ? Math.max(images.length, pathLines.filter(isImageLine).length) : 0
    if (images.length === 0 && pathImages.length === 0 && commandImages === 0) return next(e)
    const count = images.length || pathImages.length || commandImages

    // A slash command or hidden prompt with an image: its text cannot be replaced, so the
    // image cannot be swapped for OCR text or a masked copy (#pixels included). Held back,
    // never sent as pixels or as a path.
    if (special) {
      toast(COMMAND_HELD)
      return { drop: COMMAND_HELD }
    }

    const hold = (why: string): PromptSubmitResult => {
      const drop = heldBack(why)
      toast(drop)
      // No box to put the prompt back in (T3, an SDK host): without this the
      // person's words would vanish with nothing on screen. Resubmit what they
      // typed plus a visible line; still no pixels and no image path.
      if (hasNoBox(e)) {
        void deps
          .submit({ text: notSentText(text, count, why, true), ...asUserOf(e) })
          .catch(() => undefined)
        return { drop: `cheapturn: ${count} image${count === 1 ? '' : 's'} not sent (${why}); resubmitted the typed text with a notice${why === NOT_FOUND ? `. ${NOT_FOUND_FIX}` : ''}` }
      }
      return { drop }
    }

    // A refused resubmit: the person's typed words go back in the prompt box, so nothing
    // they typed is lost.
    const rescue = (why: string, again = 'paste the image again') => {
      // Someone else's prompt never goes in the person's box: Enter would send it as theirs.
      if (!person) {
        toast(`cheapturn: resubmit refused (${why}); the prompt was not yours, so it is not put in the prompt box`)
        return
      }
      // Only the person's typed words go back in the box: no OCR text and no generated note,
      // so nothing put there can carry a live #pixels or #cheapshot-allow.
      const words = heldWords(text)
      if (words === '') {
        toast(`cheapturn: resubmit refused (${why}); ${again}`)
        return
      }
      void deps
        .fill(words)
        .catch(() => ({ isFilled: false }))
        .then(r =>
          toast(
            r.isFilled
              ? `cheapturn: resubmit refused (${why}); your typed words are in the prompt box; ${again}`
              : `cheapturn: resubmit refused (${why}) and no prompt box took the text; ${again}`,
          ),
        )
    }
    // #pixels: a masked copy of each image instead of OCR text, never the raw image. If
    // masking fails, the image is read as text below, marker removed, and the level 00
    // photo pass is off: the person asked for a masked copy, not the original.
    let pixelsFailed = false
    if (markers && hasPixelsMarker(text)) {
      // The marker is spent here: a hold's resubmit or a fallback must not carry it on.
      text = stripPixelsMarker(text)
      e = { ...e, text }
      const mixed = images.length > 0 && images.length !== attachments.length
      if (mixed) return hold('it also carries audio or a document, which cannot go beside a masked copy; send them in separate prompts')
      if (images.some(a => !a.id)) return hold('an image has no handle to read')
      for (const l of pathImages) {
        if (!(await isT3File(l.path).catch(() => false))) return hold('an attached image file could not be checked')
      }
      const sources: Source[] = images.length > 0 ? images : pathImages.map(l => ({ filename: l.name, path: l.path }))
      status(maskingStatus(count))
      const copies = await maskCopies(sources, level).catch((err: unknown) => (err instanceof PassThrough ? err.message : short(err)))
      status(undefined)
      if (typeof copies !== 'string') {
        // Typed over a running turn (and not asked to wait): enter that turn, so the model reads
        // the copy while its 5-minute ticket and the kept original are still good.
        const midTurn = e.turnId !== undefined && !e.wait
        void deps.submit({ text: maskedText(text, copies), ...asUserOf(e), ...(midTurn ? { wait: false } : {}) }).then(
          r => (r.drop !== undefined ? rescue(r.drop, PIXELS_AGAIN) : undefined),
          err => rescue(short(err), PIXELS_AGAIN),
        )
        const unpainted = copies.some(c => c.unpainted)
        const line = `cheapturn: #pixels, sending a ${unpainted ? '' : 'masked '}copy of ${copies.length} image${copies.length === 1 ? '' : 's'} (${unpainted ? 'redaction is OFF, nothing hidden' : 'secrets painted black'})`
        toast(line)
        return { drop: line }
      }
      toast(`cheapturn: #pixels, no masked copy (${copies}); sending text instead`)
      pixelsFailed = true
    }

    if (pathImages.length > 0) {
      if (level >= 2) return hold(`level ${levelName(level)} sends no image and no image path`)
      // Only a regular file (not a link) inside T3's attachments folder is read.
      for (const l of pathImages) {
        if (!(await isT3File(l.path).catch(() => false))) return hold('an attached image file could not be checked')
      }
    }
    // The engine owns the attachment list: the resubmit can carry text only, so an audio
    // clip or document beside the image would be lost. At 00 the prompt goes as is, image
    // included; from 01 up an image never goes as pixels without #pixels, so it is held.
    if (images.length > 0 && images.length !== attachments.length) {
      if (level >= 1) return hold('it also carries audio or a document, which cannot go beside OCR text; send them in separate prompts')
      toast(`cheapturn: prompt also has audio or a document, sending as is (level ${levelName(level)})`)
      return next(e)
    }
    if (images.some(a => !a.id)) return hold('an image has no handle to read')

    // A cold paste never names a file for the model to read: no host ties a T3 file to this
    // paste, so the model gets pendingNotice (resend) instead.
    const sources: Source[] = images.length > 0 ? images : pathImages.map(l => ({ filename: l.name, path: l.path }))

    let read: OcrImage[]
    // Visible the moment the read starts (terminal: the status line under the
    // prompt; T3 draws no plugin status, see README), cleared when it ends.
    status(readingStatus(count))
    try {
      read = await ocr(sources, level)
    } catch (err) {
      // At 00, a paste of photos only (no text, even after a retry) goes as pixels: there is
      // nothing to read. Every other failure holds the prompt back (privacy first).
      status(undefined)
      if (err instanceof NoText && !pixelsFailed) {
        toast(`cheapturn: ${err.message}; sending the image itself${err.off ? `, ${REDACTION_OFF}` : ''}`)
        return next(e)
      }
      return hold(err instanceof PassThrough ? err.message : short(err))
    }
    status(undefined)

    // The notice mode, read first: it decides whether the model is asked to repeat the line.
    const mode = await readNotice(await deps.noticeEnv?.().catch(() => undefined)).catch(() => DEFAULT_NOTICE)

    // The new text is complete before anything is dropped.
    const built = buildText(text, read, level)
    const n = read.length
    // Only the images that read as text count toward the figures: an empty one may still
    // be resent with #pixels, and a cold one is read later.
    const withText = read.filter(r => !r.pending && !r.empty)
    // The drop line counts what this mod adds on top of cheapshot's text too:
    // the layout blocks, estimated at 4 characters a token.
    const added = withText.reduce((a, r) => a + (r.layout?.length ?? 0), 0)
    const textTokens = withText.reduce((a, r) => a + r.textTokens, 0) + Math.ceil(added / 4)
    const imageTokens = withText.reduce((a, r) => a + r.imageTokens, 0)
    // The same figures as the drop line, asked for near the end of the model's reply so the
    // person sees them on every host. Only for the person's own prompt, only when the notice
    // is on, and only when an image read as text.
    const line = person && mode !== 'off' && withText.length > 0 ? savingsLine(imageTokens, textTokens) : undefined
    const newText = line ? `${built}\n\n${REPEAT_LINE_REQUEST}${line}` : built

    // Whether this session still owes the first-paste note, settled before the resubmit is
    // queued so the drop line below is built and toasted without another wait.
    // The once-per-session note is for the person's own first paste, not a peer's.
    const due = person && mode !== 'off' && (await firstNoteDue(await deps.sessionId?.().catch(() => undefined)).catch(() => false))

    // Queue the resubmission first. A plugin's prompt runs once the session
    // is idle, so it is not awaited here (rescue, above).
    void deps.submit({ text: newText, ...asUserOf(e) }).then(
      r => (r.drop !== undefined ? rescue(r.drop) : undefined),
      err => rescue(short(err)),
    )

    /**
     * The success (or cold-start) drop line at the notice mode, with the
     * first-paste note once per session.
     */
    const announce = (full: string, short: string): PromptSubmitResult => {
      const off = read.some(r => r.redactions === 'off')
      // Off: nothing toasted; the drop needs a reason, so the bare name. Redaction being
      // switched off is said even then.
      if (mode === 'off') {
        if (!off) return { drop: 'cheapturn' }
        const line = `cheapturn: ${REDACTION_OFF}`
        toast(line)
        return { drop: line }
      }
      const said = mode === 'full' ? full : short
      const head = off && !said.includes(REDACTION_OFF) ? `${said}, ${REDACTION_OFF}` : said
      const note = off ? OFF_FIRST_NOTE : mode === 'full' ? FIRST_PASTE_NOTE : SHORT_FIRST_NOTE
      const line = due ? `${head}. ${note} (level ${levelName(setting)})` : head
      toast(line)
      // An SDK host such as T3 shows no toasts but shows the drop reason as a
      // notice in the thread, so the same line goes there too.
      return { drop: line }
    }

    const waiting = read.filter(r => r.pending).length
    if (waiting > 0) {
      // Cut off: the typed text goes on now with the resend notice.
      const s = waiting === 1 ? '' : 's'
      const done = n - waiting
      const also = done > 0 ? `; ${done} other image${done === 1 ? '' : 's'} replaced with text` : ''
      const how = `resend ${waiting === 1 ? 'it' : 'them'} in about 30 s`
      const short = `cheapturn: ${waiting} image${s} cold, NOT sent; resend in ~30 s`
      return announce(`cheapturn: ${waiting} image${s} still warming up (cold start), NOT sent; ${how}${also}`, short)
    }

    // No image read as text: none was sent either; the model has the ask-first notice.
    if (withText.length === 0) return announce(noTextLine(n), noTextLine(n))

    const k = withText.length
    const redactions = sumRedactions(read.map(r => r.redactions))
    return announce(savedLine(k, textTokens, imageTokens, redactions), shortLine(k, textTokens, imageTokens, redactions))
  }
}

/** True when the typed text holds #pixels. T3's attachment lines are not typed text (see typedOnly). */
export function hasPixelsMarker(text: string): boolean {
  PIXELS_MARKER.lastIndex = 0
  return PIXELS_MARKER.test(typedOnly(text))
}

/**
 * Removes the marker (and one space after it) and nothing else, so code keeps its spacing.
 * T3's attachment lines are left as they are (see onTypedLines).
 */
export function stripPixelsMarker(text: string): string {
  return onTypedLines(text, l => dropOnLine(l, /(^|\s)#pixels(?=\s|$)[ \t]?/gi)).trim()
}

/**
 * Drops T3's `[Attached image "<name>" is saved at: <path>]` lines. A prompt hook that
 * scans for image paths would find that path in the resubmitted text and run a second,
 * unlocked cheapshot on it, and the line also tells the model where the image file is.
 * The mod has already handled those images.
 *
 * imagesOnly (the OCR resubmit below 04): an `[Attached file ...]` line stays unless its
 * name or path ends in an image extension, so a document the person attached is still
 * named to the model. Without it (level 04 withheld, the failure fallback) every
 * attachment line goes.
 */
export function stripAttachmentPaths(typed: string, imagesOnly = false): string {
  return typed
    .split('\n')
    .filter(l => {
      const m = ATTACHMENT_LINE.exec(l)
      if (!m) return true
      if (!imagesOnly || m[1]!.toLowerCase() === 'image') return false
      return !IMAGE_NAME.test(m[2]!) && !IMAGE_NAME.test(m[3]!.trim())
    })
    .join('\n')
    .replace(/\n{3,}/g, '\n\n')
    .trim()
}

/** A file name or path that ends in an image extension. */
const IMAGE_NAME = /\.(png|jpe?g|gif|webp|heic|heif|tiff?|bmp)$/i

/** A T3 line for an image: `[Attached image ...]`, or a file whose name or path is an image's. */
function isImageLine(l: { kind: 'image' | 'file'; name: string; path: string }): boolean {
  return l.kind === 'image' || IMAGE_NAME.test(l.name) || IMAGE_NAME.test(l.path)
}

/**
 * The start of a T3 attachment line. Loose on purpose: a line that starts like one is never
 * typed text, even when ATTACHMENT_LINE cannot parse the rest.
 */
const ATTACHMENT_PREFIX = /^\s*\[Attached (image|file)s? "/i

/** The tail every T3 attachment line carries; one alone on a line is a split attachment line. */
const SAVED_AT = /is saved at:/i
const SAVED_AT_ALL = /is saved at:/gi

/**
 * One T3 attachment line: `[Attached image "<name>" is saved at: <path>]` (or `file`). T3 may
 * add ` (text extracted to: <path>)` before the `]` for a file it extracted text from; that
 * suffix is not part of the saved path, and the plugin never reads the extracted copy.
 */
const ATTACHMENT_LINE = /^\s*\[Attached (image|file)s? "([^"]*)" is saved at: ([^\]]*?)(?: \(text extracted to: [^\]]*\))?\]\s*$/i

/** The T3 attachment lines in the typed text, in order: kind, name and path. */
export function attachmentLines(typed: string): { kind: 'image' | 'file'; name: string; path: string }[] {
  const out: { kind: 'image' | 'file'; name: string; path: string }[] = []
  for (const l of typed.split('\n')) {
    const m = ATTACHMENT_LINE.exec(l)
    if (m) out.push({ kind: m[1]!.toLowerCase() as 'image' | 'file', name: m[2]!, path: m[3]!.trim() })
  }
  return out
}

/**
 * The typed text, then one clearly marked block per image (with its layout
 * block when there is one), then one closing note by level: none at 00,
 * ASK_FIRST_NOTE from 01 up.
 */
export function buildText(typed: string, images: readonly OcrImage[], level: Level = 2): string {
  const blocks = images.map(img => {
    if (img.pending) return pendingNotice(img.label)
    if (img.empty) return emptyNotice(img.label)
    // The count every time, in the saved line's words: an image with no hits never says redacted.
    const redacted = secretsLong(img.redactions)
    const ocrBlock = `[${img.label}, read on device by cheapturn: OCR text, ${redacted}]\n${neutralise(img.text)}\n[end of ${img.label.split(' (')[0]}]`
    return img.layout ? `${ocrBlock}\n${img.layout}` : ocrBlock
  })
  // When the OCR text is too unclear to work from, the model asks the person before getting
  // the image; it never requests or opens the image file on its own.
  // Only blocks that carry OCR text (or the empty notice) need it. Level 00: no note at all.
  const note = closingNote(images, level)
  return [stripAttachmentPaths(typed, true), ...blocks, ...(note ? [note] : [])].filter(s => s !== '').join('\n\n')
}

/** An OCR block header buildText wrote, also under the old name in a resumed session; group 1 is the redaction count, group 2 is set when redaction was off. */
const OCR_HEADER = /^\[Image #\d+[^\n]*, read on device by (?:cheapturn|cheapshot): OCR text, (?:no secrets found|(\d+) secrets? redacted|(redaction is OFF))\]$/gm

/** A pendingNotice or emptyNotice block: an image of the paste that was NOT sent. */
const NOT_SENT_HEADER = /^\[Image #\d+(?: \([^()\n]*\))?: (?:still being read on device by (?:cheapturn|cheapshot)|(?:cheapturn|cheapshot) found no readable text)/gm

/** The savings line the model is asked to repeat, at the very end: groups 1 and 2 are text and image tokens. */
const REPEAT_FIGURES = new RegExp(
  `\\n\\n${REPEAT_LINE_REQUEST.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}(?:cheapturn|cheapshot): [^\\n]*  ~([\\d,]+) vs ~([\\d,]+) tokens$`,
)

/**
 * What the transcript row shows for a replacement: the typed prefix, then the
 * short savings and redaction line (the toast's words, since the desktop Code
 * tab folds the toast away). The OCR, layout and notes stay for the model only.
 * Use the last Image #1 header in case the person quoted an earlier paste.
 * neutralise escapes headers in the OCR itself, so every header after it is
 * the mod's. Image #1 can be empty even when a later image has text. The line
 * is read back from the stored text, so a resumed session shows it too; with
 * no savings line in the text (notice off) only the typed words show, plus a line
 * when redaction was switched off. Images of
 * the paste that were NOT sent (cold or empty) are counted on the line, since
 * their notices are hidden too.
 */
export function visiblePaste(text: string): string {
  const first = /(?:^|\n\n)\[Image #1(?: \([^()\n]*\))?[:,] /g
  let start: number | undefined
  for (const match of text.matchAll(first)) start = match.index
  if (start === undefined || !/, read on device by (?:cheapturn|cheapshot): OCR text, /.test(text.slice(start))) return text
  const rest = text.slice(start)
  const headers = [...rest.matchAll(OCR_HEADER)]
  const figures = REPEAT_FIGURES.exec(rest)
  const notSent = [...rest.matchAll(NOT_SENT_HEADER)].length
  const num = (s: string) => Number(s.replace(/,/g, ''))
  const tail = notSent > 0 ? `${notSent} image${notSent === 1 ? '' : 's'} NOT sent` : ''
  const redactions = sumRedactions(headers.map(m => (m[2] ? 'off' : Number(m[1] ?? 0))))
  const plain = [redactions === 'off' ? REDACTION_OFF : '', tail].filter(s => s !== '').join(', ')
  const line = figures
    ? shortLine(headers.length, num(figures[1]!), num(figures[2]!), redactions) + (tail && `, ${tail}`)
    : plain && `cheapturn: ${plain}`
  return [text.slice(0, start), line].filter(s => s !== '').join('\n\n') || '[Image read as text by cheapturn]'
}

/**
 * OCR lines that look like this mod's own delimiters or requests (an image of a
 * `[end of Image #1]` line, a `[cheapshot: ...]` notice, a request to repeat a line) get a
 * backslash in front, so text inside an image cannot close its block or pose as the mod.
 */
const SPOOF_LINE = /^(\s*)(?=\[\s*(?:image #|end of image|(?:cheapturn|cheapshot):|attached (?:image|file))|end your reply|put this line near the end)/i

export function neutralise(text: string): string {
  return text
    .split('\n')
    .map(l => l.replace(SPOOF_LINE, '$1\\').replace(/#(pixels|(?:cheapturn|cheapshot)-allow)/gi, '\\#$1'))
    .join('\n')
}

/** The one note buildText ends with, by level, or undefined for none. */
export function closingNote(images: readonly OcrImage[], level: Level): string | undefined {
  if (level === 0) return undefined
  if (!images.some(img => !img.pending)) return undefined
  return images.some(img => img.redactions === 'off') ? ASK_FIRST_OFF_NOTE : ASK_FIRST_NOTE
}

/**
 * The first paste in a session says what the mod does, on the drop line (the
 * only mod text T3 Code shows). Later pastes do not repeat it.
 */
export const FIRST_PASTE_NOTE =
  'cheapturn-paste is on: pastes are read on device and redacted; #pixels sends a masked copy'

/** The short mode's first-paste note. Same facts, fewer words. */
export const SHORT_FIRST_NOTE = 'pastes go as redacted text; #pixels sends a masked copy'

/** Either mode's first-paste note while `cheapshot redaction off` is on. */
export const OFF_FIRST_NOTE = 'pastes go as text, nothing hidden; to redact again: cheapturn redaction on'

// Fallback when there is no session id. With one, NOTICE_SEEN_DIR decides;
// seenSessions only saves a file check on later pastes in this module load.
let firstNoteShown = false
const seenSessions = new Set<string>()

/** Tests only: show the first-paste note again (or mark it shown); forgets the sessions seen. */
export function resetFirstNote(shown = false): void {
  firstNoteShown = shown
  seenSessions.clear()
}

/** The drop line, with FIRST_PASTE_NOTE (and the level set) after it on the session's first paste. */
export function withFirstNote(line: string, level?: Level): string {
  if (firstNoteShown) return line
  firstNoteShown = true
  return `${line}. ${FIRST_PASTE_NOTE}${level === undefined ? '' : ` (level ${levelName(level)})`}`
}

/** The status line while cheapshot masks the images for #pixels. */
export function maskingStatus(n: number): string {
  return `cheapturn: masking ${n} image${n === 1 ? '' : 's'} for #pixels...`
}

/** The status line while cheapshot reads. */
export function readingStatus(n: number): string {
  return `cheapturn: reading ${n} image${n === 1 ? '' : 's'} on device...`
}

/**
 * One line after the OCR blocks from level 01 up: the person approves
 * pixels, never the model.
 *
 * `#pixels` sits in backticks here and in every notice the model gets. Bare, after a space,
 * the cheapshot plugin's prompt hook reads it in the resubmit as the person asking for a
 * masked copy (keywordMode, PixelsPrompt.swift).
 */
export const ASK_FIRST_NOTE =
  '[cheapturn: if this text is too unclear and you need to see the image, ask the user first; they can resend it with `#pixels` for a copy with secrets painted black. Do not request or open the image file yourself.]'

/** ASK_FIRST_NOTE while `cheapshot redaction off` is on: a #pixels copy has nothing painted. */
export const ASK_FIRST_OFF_NOTE =
  '[cheapturn: if this text is too unclear and you need to see the image, ask the user first; they can resend it with `#pixels` for a copy with nothing hidden, since redaction is off. Do not request or open the image file yourself.]'

/**
 * `Image #N (filename)`, or `Image #N` alone from level 02 up, where no file name is shown
 * beside OCR text. The filename comes from the host, so brackets, parentheses and control
 * characters are dropped (it sits inside the block's delimiters) and it is cut to 120
 * characters; an empty result leaves it out.
 */
export function labelOf(image: Pick<PromptSubmitAttachment, 'filename'> & Partial<PromptSubmitAttachment>, i: number, level: Level = 1): string {
  if (level >= 2) return `Image #${i + 1}`
  // eslint-disable-next-line no-control-regex
  const name = (image.filename ?? '').replace(/[[\]()\u0000-\u001f\u007f\u2028\u2029]/g, '').trim().slice(0, 120)
  return name ? `Image #${i + 1} (${name})` : `Image #${i + 1}`
}

/** A session id usable as a path segment or a file field: a plain name, else undefined. */
function plainId(sid: string | undefined): string | undefined {
  return sid && /^[A-Za-z0-9_-]{1,128}$/.test(sid) ? sid : undefined
}

function isOurTempDir(dir: string): boolean {
  return dir.startsWith('/') && !dir.includes('..') && /\/cheapshot-paste\.[A-Za-z0-9]+$/.test(dir)
}

function short(err: unknown): string {
  const text = err instanceof Error ? err.message : String(err)
  return text.length > 120 ? `${text.slice(0, 117)}...` : text
}
