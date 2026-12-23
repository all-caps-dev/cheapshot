#!/usr/bin/env node
// TypeScript, run directly by Node's built-in type stripping (Node 22.18 or newer, no build step).
// Only erasable syntax is used (no enums, no parameter properties), so Node can strip the types.
//
// cheapshot agy-proxy: a stdio pass-through in front of `agy acp` (CHE-926).
//
// ACP clients (T3, Zed, JetBrains) talk to `agy acp` over stdio, one JSON-RPC 2.0 message per line.
// This proxy sits in the middle and changes three things:
//   1. The `initialize` answer: `agentCapabilities.promptCapabilities.image` is set to true, so the
//      client sends a pasted or dragged image as an image block (with it false, T3 sends only a
//      path line the agent could open), and `_meta.cheapshotProxy` carries PROXY_MARKER so a
//      launcher can check that the proxy is the agent it talks to. Everything else, the protocol
//      version included, stays as agy sent it.
//   2. `session/prompt` requests: every image in `params.prompt` (an `image` block, a `resource`
//      whose blob is an image, a `resource_link` to a local image file) is read by cheapshot and
//      replaced with one text block of its redacted OCR text, in order. T3's generated
//      `[Attached image "<name>" is saved at: <path>]` line is removed from a prompt that carries
//      images, so agy gets no path to open. If any image cannot be read, the whole prompt is
//      answered with error 1001 and nothing of it is forwarded.
//   3. After conversion the client gets one counts-only ACP tool call.
// Every client line is checked at the one point it is written to agy, whatever its method: a line
// holding an image at any depth is blocked there, not sent. A request gets error 1001, an answer to
// an agent request goes to agy as an error, and a notification or a batch (a JSON array) is
// dropped. So the logged count of image items forwarded is 0 by construction.
//
// Everything else passes through unchanged, in order. A run without the `acp` subcommand, or with
// exactly `acp --help` or `acp -h`, runs the real binary directly. A `--login` run stays in the
// proxy, which then also forwards plain (non-JSON) lines: the sign-in code a client types.
//
// Environment:
//   CHEAPSHOT_AGY_BIN        the real agy binary (required; the proxy never guesses it)
//   CHEAPSHOT_BIN            the cheapshot binary (default: `cheapshot` on PATH)
//   CHEAPSHOT_AGY_PROXY_LOG  also append the log lines to this file (they always go to stderr)

import { spawn, execFile } from 'node:child_process'
import { randomUUID } from 'node:crypto'
import { appendFileSync, closeSync, mkdtempSync, openSync, readSync, realpathSync, rmSync, statSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { extname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

/** Added to the `initialize` result's `_meta`; a launcher checks for it. */
export const PROXY_MARKER = 'cheapshot-agy-proxy/1'

/** How long reading all of one prompt's images may take before the prompt is rejected. */
const DEADLINE_MS = 120_000

/**
 * JSON-RPC error code for every proxy refusal. Not -32000 (ACP: authentication required, which
 * clients treat as a sign-in prompt) and not -32602 (T3 reads it as "agent refused this value").
 */
const REFUSED_CODE = 1001
const REFUSED_MESSAGE = 'cheapshot: image not read, message not sent'

/** File extensions treated as an image on a `uri` or `name`. */
const IMAGE_EXTS = new Set(['.png', '.jpg', '.jpeg', '.gif', '.webp', '.bmp', '.tif', '.tiff', '.heic', '.heif', '.avif', '.jxl', '.ico'])

/** T3's generated line for an image attachment, with its optional " (text extracted to: ...)". */
const T3_IMAGE_LINE = /^\[Attached image "[^"\n]*" is saved at: [^\n]*\][ \t]*\r?$\n?/gm

type Json = Record<string, unknown>
// session/update kinds that only a running turn sends.
const TURN_UPDATES = new Set(['user_message_chunk', 'agent_message_chunk', 'agent_thought_chunk', 'tool_call', 'tool_call_update', 'plan'])
type Block = Json & { type?: unknown }

/** `unredacted`: a person ran `cheapshot redaction off`, so the text was sent as read. */
type Counts = { imageTokens: number; textTokens: number; redactions: number; unredacted?: boolean }
export type Read = Counts & { text: string; saved: number }

/** Match paste-plugin/hooks/core.ts shortLine while keeping this proxy standalone. */
function savingsLine(n: number, { imageTokens, textTokens, redactions, unredacted }: Counts): string {
  const many = n === 1 ? '' : `, ${n} imgs`
  const secrets = unredacted ? 'redaction is OFF' : redactions === 0 ? '0 secrets' : `${redactions} secret${redactions === 1 ? '' : 's'} redacted`
  if (imageTokens <= 0) return `cheapshot ${textTokens} tok of text${many}, ${secrets}`
  const diff = imageTokens - textTokens
  const pct = Math.floor((Math.abs(diff) * 100) / imageTokens)
  return `cheapshot ${diff >= 0 ? '-' : '+'}${pct}% (${imageTokens}→${textTokens} tok${many}), ${secrets}`
}

/** Reads one image file and returns its redacted text, or throws Refused. `signal` cancels it. */
export type Ocr = (file: string, signal?: AbortSignal) => Promise<Read>

/** Thrown when a prompt must not be forwarded. The reason goes to the log, never to the client. */
export class Refused extends Error {}

function log(line: string): void {
  const text = `cheapshot agy-proxy: ${line}\n`
  process.stderr.write(text)
  const file = process.env.CHEAPSHOT_AGY_PROXY_LOG
  if (file) {
    try { appendFileSync(file, text) } catch { /* the stderr copy still stands */ }
  }
}

/** A refusal as a JSON-RPC 2.0 error answer to request `id`. */
function refusal(id: unknown): Json {
  return { jsonrpc: '2.0', id, error: { code: REFUSED_CODE, message: REFUSED_MESSAGE } }
}

/**
 * Runs `cheapshot --json --session agy-proxy <file>` and returns the redacted text and the tokens
 * saved, or throws Refused. The reasons are fixed strings: no path, no OCR text.
 */
export const cheapshotOcr: Ocr = (file, signal) =>
  new Promise((resolve, reject) => {
    const bin = process.env.CHEAPSHOT_BIN || 'cheapshot'
    execFile(bin, ['--json', '--session', 'agy-proxy', file], { maxBuffer: 64 * 1024 * 1024, signal }, (err, stdout) => {
      if (signal?.aborted) {
        const timedOut = (signal.reason as Error | undefined)?.name === 'TimeoutError'
        return reject(new Refused(timedOut ? `reading the images took over ${DEADLINE_MS / 1000} s` : 'cancelled'))
      }
      if (err) return reject(new Refused(`cheapshot failed (exit ${(err as { code?: unknown }).code ?? 'unknown'})`))
      let out: {
        redacted?: unknown; redaction_switch?: unknown; image_tokens?: unknown; text_tokens?: unknown
        results?: Array<{ text?: unknown; error?: unknown; redactions?: Record<string, unknown> }>
      } | null
      try { out = JSON.parse(stdout) } catch { return reject(new Refused('cheapshot printed no JSON')) }
      // Only text cheapshot says it redacted goes on (cheapshot 0.7.1 and newer say so). JSON that
      // is not an object (`null`, a number) is refused here too, not read as a crash.
      // The one exception is a person's own `cheapshot redaction off`, which it names.
      const unredacted = out?.redacted === false && out.redaction_switch === 'off'
      if (out === null || typeof out !== 'object' || (out.redacted !== true && !unredacted)) return reject(new Refused('cheapshot did not say it redacted the text'))
      const r = out.results?.[0]
      if (!r || r.error || typeof r.text !== 'string') return reject(new Refused('cheapshot returned no text for the image'))
      // A plain read has no `saved` field; the ledger's formula is max(0, image - text).
      const img = typeof out.image_tokens === 'number' ? out.image_tokens : 0
      const txt = typeof out.text_tokens === 'number' ? out.text_tokens : 0
      let redactions = 0
      for (const count of Object.values(r.redactions ?? {})) {
        if (typeof count === 'number') redactions += count
      }
      resolve({ text: r.text, saved: Math.max(0, img - txt), imageTokens: img, textTokens: txt, redactions, ...(unredacted ? { unredacted } : {}) })
    })
  })

/** The image format of some bytes by signature (PNG, JPEG, GIF, WebP, BMP, TIFF), or undefined. */
function sniff(b: Buffer): string | undefined {
  const s = (start: number, end: number) => b.subarray(start, end).toString('latin1')
  if (s(0, 8) === '\x89PNG\r\n\x1a\n') return 'png'
  if (b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff) return 'jpg'
  if (s(0, 4) === 'GIF8') return 'gif'
  if (s(0, 4) === 'RIFF' && s(8, 12) === 'WEBP') return 'webp'
  // BMP: 'BM' alone is too short a signature, so also require a known DIB header size at offset 14.
  if (s(0, 2) === 'BM' && b.length >= 18 && [12, 16, 40, 52, 56, 64, 108, 124].includes(b.readUInt32LE(14))) return 'bmp'
  if (s(0, 4) === 'II*\0' || s(0, 4) === 'MM\0*') return 'tiff'
  // JPEG XL (bare codestream or ISO container) and ICO.
  if ((b[0] === 0xff && b[1] === 0x0a) || s(0, 12) === '\0\0\0\x0cJXL \r\n\x87\n') return 'jxl'
  if (s(0, 4) === '\0\0\x01\0') return 'ico'
  // HEIC, HEIF and AVIF: an ISO media file whose `ftyp` brand names an image format.
  if (s(4, 8) === 'ftyp' && /^(heic|heix|hevc|heim|heis|mif1|msf1|avif|avis)$/.test(s(8, 12))) return s(8, 11) === 'avi' ? 'avif' : 'heic'
  return undefined
}

/** True when a `uri` or file name ends in an image extension (query and fragment ignored). */
function hasImageExt(name: unknown): boolean {
  if (typeof name !== 'string') return false
  let path = name
  try { path = new URL(name).pathname } catch { /* a bare name, not a URL */ }
  return IMAGE_EXTS.has(extname(path).toLowerCase())
}

function isImageMime(mime: unknown): boolean {
  return typeof mime === 'string' && mime.toLowerCase().startsWith('image/')
}

/** True for a resource (`{uri, mimeType, blob}`) that holds an image by MIME, extension or bytes. */
function isImageResource(res: Json): boolean {
  if (isImageMime(res.mimeType) || hasImageExt(res.uri)) return true
  return typeof res.blob === 'string' && sniff(Buffer.from(res.blob, 'base64')) !== undefined
}

/** True for a `resource_link` block that points at an image. */
function isImageLink(block: Block): boolean {
  if (isImageMime(block.mimeType) || hasImageExt(block.uri) || hasImageExt(block.name)) return true
  // A local file with no image MIME type or extension: decide by its first bytes, as for blobs,
  // so the converter and the write-point guard agree on it.
  // A regular file whose first bytes cannot be read counts
  // as an image too: the read then fails and the prompt is refused, never forwarded as a raw path.
  if (typeof block.uri !== 'string' || !block.uri.startsWith('file:')) return false
  const first = head(block.uri)
  return first === undefined || sniff(first) !== undefined
}

/**
 * The first 32 bytes of a regular local file named by a `file:` URI; no bytes for anything that is
 * not a regular file (a folder, a missing path); undefined for a regular file that cannot be read.
 */
function head(uri: string): Buffer | undefined {
  let path: string
  try {
    path = fileURLToPath(uri)
    if (!statSync(path).isFile()) return Buffer.alloc(0)
  } catch {
    return Buffer.alloc(0)
  }
  try {
    const fd = openSync(path, 'r')
    try {
      const buf = Buffer.alloc(32)
      const n = readSync(fd, buf, 0, 32, 0)
      return buf.subarray(0, n)
    } finally {
      closeSync(fd)
    }
  } catch {
    return undefined
  }
}

/**
 * Counts images anywhere in a parsed message: the check on what actually leaves. An object typed
 * `image`, an object with an image `blob`, a `resource_link` to an image, or a string starting
 * `data:image/` each count once.
 */
export function countImages(value: unknown): number {
  if (typeof value === 'string') return value.startsWith('data:image/') ? 1 : 0
  if (Array.isArray(value)) return value.reduce((n: number, v) => n + countImages(v), 0)
  if (value === null || typeof value !== 'object') return 0
  const o = value as Block
  if (o.type === 'image') return 1
  if (o.type === 'resource_link' && isImageLink(o)) return 1
  if ('blob' in o && isImageResource(o)) return 1
  let n = 0
  for (const v of Object.values(o)) n += countImages(v)
  return n
}

/** Writes base64 image bytes to a private temp folder (mode 700), reads them, removes the folder. */
async function ocrBytes(base64: string, ext: string | undefined, ocr: Ocr, signal?: AbortSignal): Promise<Read> {
  const bytes = Buffer.from(base64, 'base64')
  if (bytes.length === 0) throw new Refused('an image has no bytes')
  const dir = mkdtempSync(join(tmpdir(), 'cheapshot-agy-proxy-'))
  try {
    const file = join(dir, `image.${sniff(bytes) ?? ext ?? 'png'}`)
    writeFileSync(file, bytes, { mode: 0o600 })
    return await ocr(file, signal)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
}

/** File extension for an image MIME type, as a hint; cheapshot reads by content. */
function extFor(mime: unknown): string | undefined {
  const sub = typeof mime === 'string' ? mime.split('/')[1] : undefined
  return sub && /^[a-z0-9.+-]{1,16}$/.test(sub) ? sub.replace('+xml', '') : undefined
}

/** Reads one image block of any of the three kinds. Throws Refused when it cannot be read. */
async function readImage(block: Block, ocr: Ocr, signal?: AbortSignal): Promise<Read> {
  if (block.type === 'image') {
    if (typeof block.data !== 'string') throw new Refused('an image block has no data')
    return ocrBytes(block.data, extFor(block.mimeType), ocr, signal)
  }
  if (block.type === 'resource') {
    const res = (block.resource ?? {}) as Json
    if (typeof res.blob !== 'string') throw new Refused('an image resource has no bytes')
    return ocrBytes(res.blob, extFor(res.mimeType), ocr, signal)
  }
  // resource_link: only a local file:// link is read, by path, and only a regular file.
  const uri = typeof block.uri === 'string' ? block.uri : ''
  if (!uri.startsWith('file:')) throw new Refused('an image link is not a local file')
  let path: string
  try { path = fileURLToPath(uri) } catch { throw new Refused('an image link is not a local file path') }
  let regular = false
  try { regular = statSync(path).isFile() } catch { /* missing: refused below */ }
  if (!regular) throw new Refused('an image link is not a regular file')
  return ocr(path, signal)
}

/** True for a prompt block this proxy reads as an image. */
function isImageBlock(block: Block): boolean {
  if (block.type === 'image') return true
  if (block.type === 'resource') return isImageResource((block.resource ?? {}) as Json)
  if (block.type === 'resource_link') return isImageLink(block)
  return false
}

/**
 * The converter for `session/prompt`: returns a copy of `prompt` with every image block replaced by
 * one numbered text block of cheapshot's redacted OCR text, in order. When the prompt holds any
 * image, T3's generated "is saved at:" lines are removed from its text blocks too. Throws Refused
 * when any image cannot be read, so the caller forwards nothing.
 */
export async function convertPrompt(prompt: readonly Block[], ocr: Ocr, signal?: AbortSignal): Promise<{
  prompt: Block[]; converted: number; saved: number; counts: Counts
}> {
  const hasImages = prompt.some(isImageBlock)
  const out: Block[] = []
  let n = 0
  let saved = 0
  const counts: Counts = { imageTokens: 0, textTokens: 0, redactions: 0 }
  for (const block of prompt) {
    if (!isImageBlock(block)) {
      if (hasImages && block.type === 'text' && typeof block.text === 'string') {
        const text = block.text.replace(T3_IMAGE_LINE, '')
        if (text === block.text) out.push(block)
        else if (text.trim() !== '') out.push({ ...block, text: text.replace(/\s+$/, '') })
        // A block that held only path lines is dropped.
        continue
      }
      out.push(block)
      continue
    }
    n += 1
    const read = await readImage(block, ocr, signal)
    saved += read.saved
    counts.imageTokens += read.imageTokens
    counts.textTokens += read.textTokens
    counts.redactions += read.redactions
    if (read.unredacted) counts.unredacted = true
    const body = read.text.trim() === '' ? '(no text found)' : read.text
    out.push({
      type: 'text',
      text: `[image ${n}, read on device by cheapshot: OCR text, ${read.unredacted ? 'NOT redacted: the user turned redaction off' : 'secrets redacted'}]\n${body}\n[end of image ${n}]`,
    })
  }
  return { prompt: out, converted: n, saved, counts }
}

/** Sets `image: true` in the prompt capabilities and adds the marker to `_meta`; keeps the rest. */
export function rewriteInitialize(result: Json): Json {
  const caps = (result.agentCapabilities && typeof result.agentCapabilities === 'object' ? result.agentCapabilities : {}) as Json
  const prompt = (caps.promptCapabilities && typeof caps.promptCapabilities === 'object' ? caps.promptCapabilities : {}) as Json
  const meta = (result._meta && typeof result._meta === 'object' ? result._meta : {}) as Json
  return {
    ...result,
    agentCapabilities: { ...caps, promptCapabilities: { ...prompt, image: true } },
    _meta: { ...meta, cheapshotProxy: PROXY_MARKER },
  }
}

/**
 * Calls onLine for each line of a stream, split on "\n" only. Node's readline also splits at
 * U+2028 and U+2029, which JSON allows raw inside strings, so it would cut a message in two.
 */
function eachLine(stream: NodeJS.ReadableStream, onLine: (line: string) => void, onEnd: () => void): void {
  let buf = ''
  stream.setEncoding('utf8') // keeps a multi-byte character split across chunks whole
  stream.on('data', (chunk: string) => {
    buf += chunk
    let i: number
    while ((i = buf.indexOf('\n')) >= 0) {
      const line = buf.slice(0, i).replace(/\r$/, '')
      buf = buf.slice(i + 1)
      if (line !== '') onLine(line)
    }
  })
  stream.on('end', () => {
    if (buf.replace(/\r$/, '') !== '') onLine(buf.replace(/\r$/, ''))
    onEnd()
  })
}

/** argv that runs the real binary directly: no `acp`, or exactly `acp --help` / `acp -h`. */
function passThrough(argv: readonly string[]): boolean {
  // Only the argv shape decides, never a flag's value: any run that names `acp` goes through the
  // proxy, except exactly `acp --help` or `acp -h`, which prints help and opens no session.
  if (!argv.includes('acp')) return true
  return argv.length === 2 && argv[0] === 'acp' && (argv[1] === '--help' || argv[1] === '-h')
}

/**
 * Runs the proxy between stdio and an agy process. Exported so the flow is the same in tests and
 * in use; the last lines of this file call it.
 */
export function runProxy(argv: readonly string[], ocr: Ocr = cheapshotOcr): void {
  const real = process.env.CHEAPSHOT_AGY_BIN
  if (!real) {
    process.stderr.write('cheapshot agy-proxy: set CHEAPSHOT_AGY_BIN to the real agy binary\n')
    process.exit(2)
  }
  // Refuse to start ourselves: that would loop forever.
  try {
    if (realpathSync(real) === realpathSync(fileURLToPath(import.meta.url))) {
      process.stderr.write('cheapshot agy-proxy: CHEAPSHOT_AGY_BIN names the proxy itself\n')
      process.exit(2)
    }
  } catch { /* a missing binary fails at spawn below */ }

  // Exit with the child's code once its streams are closed and our stdout has drained.
  const exitWith = (code: number | null, sig: NodeJS.Signals | null) => {
    process.stdout.write('', () => process.exit(code ?? (sig ? 1 : 0)))
  }

  if (passThrough(argv)) {
    const child = spawn(real, argv, { stdio: 'inherit' })
    child.on('error', e => { process.stderr.write(`cheapshot agy-proxy: ${e.message}\n`); process.exit(127) })
    child.on('close', exitWith)
    return
  }

  const agent = spawn(real, argv, { stdio: ['pipe', 'pipe', 'inherit'] })
  agent.on('error', e => { process.stderr.write(`cheapshot agy-proxy: ${e.message}\n`); process.exit(127) })
  agent.on('close', exitWith)
  for (const s of ['SIGINT', 'SIGTERM', 'SIGHUP'] as const) process.on(s, () => agent.kill(s))

  // T3 signs in with `acp ... --login` and writes the pasted code to stdin as a plain line.
  const loginRun = argv.includes('--login')
  const toClient = (msg: Json | string) => process.stdout.write((typeof msg === 'string' ? msg : JSON.stringify(msg)) + '\n')

  // Request ids of client `initialize` calls, so their answers can be rewritten.
  const initializeIds = new Set<string>()
  // Savings rows waiting for agy to take the prompt, by request id. A row goes out before agy's first
  // turn-content update for that session, but only when no earlier prompt there was still open (its
  // chunks would say nothing about this one); otherwise, and with no update, before a successful
  // answer. An error answer drops it.
  const pendingRows = new Map<string, { sessionId: string; row: Json; byUpdate: boolean }>()
  // Every forwarded session/prompt still waiting on agy's answer: request id to session id.
  const openPrompts = new Map<string, unknown>()
  let forwardedImages = 0

  /**
   * The one place client lines reach agy. A line holding an image is blocked here, whatever its
   * method: a request is answered with error 1001, an answer to an agent request goes to agy as
   * that error (so agy does not wait on it), anything else is dropped. A JSON array (a batch) is
   * never forwarded, and neither is a line that is not JSON. `msg` is the parsed line, or undefined
   * when it is not JSON.
   */
  const toAgent = (line: string, msg: unknown) => {
    // A line JSON.parse rejected is never forwarded: it cannot be checked. Nothing to answer. The
    // one exception is a `--login` run, where the client writes the sign-in code as a plain line;
    // JSON lines in that run are still checked below.
    if (msg === undefined && loginRun) { agent.stdin.write(line + '\n'); return }
    if (msg === undefined) { log(`message: blocked, nothing forwarded (not JSON); image items forwarded: ${forwardedImages}; tokens saved: 0`); return }
    const n = Array.isArray(msg) ? 0 : countImages(msg)
    if (n === 0 && !Array.isArray(msg)) {
      agent.stdin.write(line + '\n')
      return
    }
    const why = Array.isArray(msg) ? 'batches are not supported' : `it holds ${n} image item(s) the proxy does not convert`
    const m = (Array.isArray(msg) ? {} : msg) as Json
    const method = typeof m.method === 'string' ? m.method : m.id !== undefined ? 'response' : 'message'
    log(`${method}: blocked, nothing forwarded (${why}); image items forwarded: ${forwardedImages}; tokens saved: 0`)
    // Each request in a refused batch gets its own error, so the client does not wait on it.
    if (Array.isArray(msg)) for (const r of msg as Json[]) if (r && r.id !== undefined && r.method !== undefined) toClient(refusal(r.id))
    if (m.id !== undefined && m.method !== undefined) toClient(refusal(m.id))
    else if (m.id !== undefined) agent.stdin.write(JSON.stringify(refusal(m.id)) + '\n')
  }

  // Client to agy, in order: a prompt waits for its reads, and every later message waits behind it,
  // so nothing overtakes a rejected or converting prompt. Two exceptions: an answer to an agent
  // request (no method) goes at once, and a session/cancel also cancels that session's read.
  let queue = Promise.resolve()
  let reading: { controller: AbortController; sessionId: unknown; cancelled: boolean } | null = null
  eachLine(
    process.stdin,
    line => {
      let msg: unknown
      try { msg = JSON.parse(line) } catch { msg = undefined }
      const m = (msg && typeof msg === 'object' && !Array.isArray(msg) ? msg : {}) as Json
      if (m.method === undefined && m.id !== undefined) { toAgent(line, msg); return }
      if (m.method === 'session/cancel' && reading && reading.sessionId === (m.params as Json | undefined)?.sessionId) {
        reading.cancelled = true
        reading.controller.abort()
      }
      queue = queue.then(() => handleClientLine(line, msg)).catch(e => log(`internal error: ${(e as Error).message}`))
    },
    () => { queue = queue.then(() => { agent.stdin.end() }) },
  )

  async function handleClientLine(line: string, parsed: unknown): Promise<void> {
    if (typeof parsed !== 'object' || parsed === null || Array.isArray(parsed)) { toAgent(line, parsed); return }
    const msg = parsed as Json
    if (msg.method === 'initialize' && msg.id !== undefined) initializeIds.add(String(msg.id))
    if (msg.method !== 'session/prompt') { toAgent(line, msg); return }

    const params = (msg.params ?? {}) as Json
    const prompt = Array.isArray(params.prompt) ? (params.prompt as Block[]) : []
    const held = { controller: new AbortController(), sessionId: params.sessionId, cancelled: false }
    reading = held
    try {
      // One deadline for the whole prompt, however many images it holds.
      const signal = AbortSignal.any([held.controller.signal, AbortSignal.timeout(DEADLINE_MS)])
      const { prompt: next, converted, saved, counts } = await convertPrompt(prompt, ocr, signal)
      const out = { ...msg, params: { ...params, prompt: next } }
      // The check on what actually leaves: any image left means refuse, never forward.
      const leaving = countImages(out)
      if (leaving > 0) throw new Refused(`${leaving} image item(s) left after conversion`)
      if (converted > 0 && typeof params.sessionId === 'string' && msg.id !== undefined) {
        pendingRows.set(String(msg.id), {
          sessionId: params.sessionId,
          byUpdate: ![...openPrompts.values()].includes(params.sessionId),
          row: {
            jsonrpc: '2.0', method: 'session/update',
            params: {
              sessionId: params.sessionId,
              update: {
                sessionUpdate: 'tool_call', toolCallId: `cheapshot-${randomUUID()}`,
                kind: 'other', status: 'completed', title: savingsLine(converted, counts),
              },
            },
          },
        })
      }
      toAgent(JSON.stringify(out), out) // the whole replacement in one write
      if (msg.id !== undefined) openPrompts.set(String(msg.id), params.sessionId)
      forwardedImages += countImages(out) // 0: checked just above and again in toAgent
      if (converted > 0) log(`session/prompt: ${converted} image item(s) sent as ${counts.unredacted ? 'text, redaction OFF' : 'redacted text'}; image items forwarded: ${forwardedImages}; tokens saved: ${saved}`)
    } catch (e) {
      if (held.cancelled) {
        log(`session/prompt: cancelled, nothing forwarded; image items forwarded: ${forwardedImages}; tokens saved: 0`)
        if (msg.id !== undefined) toClient({ jsonrpc: '2.0', id: msg.id, result: { stopReason: 'cancelled' } })
        return
      }
      const why = e instanceof Refused ? e.message : 'unexpected error'
      log(`session/prompt: rejected, nothing forwarded (${why}); image items forwarded: ${forwardedImages}; tokens saved: 0`)
      if (msg.id !== undefined) toClient(refusal(msg.id))
    } finally {
      reading = null
    }
  }

  // agy to client: pass through, rewriting only the answers to our tracked initialize calls.
  eachLine(agent.stdout, line => {
    let msg: Json
    try { msg = JSON.parse(line) } catch { toClient(line); return }
    if (msg && typeof msg === 'object') {
      if (msg.id !== undefined && msg.method === undefined) {
        // The prompt's answer: a success with no update yet still gets the row, an error drops it.
        openPrompts.delete(String(msg.id))
        const pending = pendingRows.get(String(msg.id))
        pendingRows.delete(String(msg.id))
        if (pending && msg.error === undefined) toClient(pending.row)
      } else if (msg.method === 'session/update') {
        // agy's first turn-content update for the session shows it took the prompt: the row goes
        // just before it. Session-level updates (commands, mode) say nothing about the prompt.
        const params = (msg.params ?? {}) as Json
        const kind = ((params.update ?? {}) as Json).sessionUpdate
        for (const [id, pending] of pendingRows) {
          if (!pending.byUpdate || pending.sessionId !== params.sessionId || !TURN_UPDATES.has(kind as string)) continue
          pendingRows.delete(id)
          toClient(pending.row)
        }
      }
    }
    if (msg && typeof msg === 'object' && msg.id !== undefined && msg.method === undefined && initializeIds.delete(String(msg.id))) {
      if (msg.result && typeof msg.result === 'object') {
        process.stdout.write(JSON.stringify({ ...msg, result: rewriteInitialize(msg.result as Json) }) + '\n', err => {
          if (!err) log(`${PROXY_MARKER} initialized`)
        })
        return
      }
    }
    toClient(line)
  }, () => {})
}

// Run when executed directly, not when imported by the tests.
if (process.argv[1] && realpathSync(process.argv[1]) === realpathSync(fileURLToPath(import.meta.url))) {
  runProxy(process.argv.slice(2))
}
