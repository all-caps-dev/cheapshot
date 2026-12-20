#!/bin/sh
# End-to-end check for `cheapshot mask` (NOV-95), POSIX sh. Renders a fake settings page with a
# fake token and phone number in headless Chrome at 2x, masks the screenshot with the binary given,
# checks by pixel sampling (never by looking) that the secret lines are fully black and normal
# lines are untouched, then runs the plugin's Read hook against the real binary: the original is
# denied with a pointer to #pixels, the masked copy is allowed once through a fresh checked copy
# (`updatedInput`), and a second Read is denied again. NOV-117: a JPEG of the same page tagged with
# a fake GPS position, camera, date, IPTC and XMP is masked, and exiftool must find none of it in
# the copy.
# CHE-242: a 1 x 13000 PNG is refused by the binary with the band-limit line, and the hook turns
# that into its too-tall message, not the reinstall advice.
# CHE-363: a read this script makes that times out retries once after a fresh warm-up
# (vision_read below).
#
# Usage: scripts/check-mask.sh <path to a cheapshot binary>   (default ./cheapshot)
# On a Mac that runs other Vision tests, take the Vision lock (scripts/vision-lock.sh) first:
#   CHEAPSHOT_VISION_LOCK=/Users/Shared/cheapshot-vision.lock scripts/vision-lock.sh scripts/check-mask.sh ./cheapshot
# Needs: Google Chrome, jq, swift, exiftool. Writes only to a temp dir it removes on exit.
set -u
here=$(cd "$(dirname "$0")" && pwd)
bin=$(cd "$(dirname "${1:-./cheapshot}")" && pwd)/$(basename "${1:-./cheapshot}")
chrome="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
[ -x "$bin" ] || { echo "no binary at $bin"; exit 2; }
[ -x "$chrome" ] || { echo "Google Chrome not found"; exit 2; }
command -v exiftool >/dev/null 2>&1 || { echo "exiftool not found (brew install exiftool)"; exit 2; }
W=$(mktemp -d)
trap 'rm -rf "${W:?}"' EXIT
fails=0
pass() { echo "ok  $1"; }
fail() { echo "FAIL $1"; fails=$((fails + 1)); }

# The fake token is assembled in the page's script so no whole token sits in this file. It is not
# a real credential. Large monospace text, like a terminal or a settings pane.
cat > "$W/page.html" <<'HTML'
<!doctype html><meta charset="utf-8">
<style>body{font:28px Menlo,monospace;margin:40px;background:#fff;color:#222} p{margin:0 0 28px}</style>
<p>Account settings</p>
<p>Display name: Demo User</p>
<p id="t"></p>
<p>Phone: (212) 555-0147</p>
<p>Theme: Dark</p>
<script>document.getElementById('t').textContent = 'API token: ' + 'ghp_' + 'Fake1234Test5678' + 'Demo9012Abcd';</script>
HTML

# Burst run, no server: a throwaway profile, one screenshot, exit. The mock keychain and no
# background networking or component updates keep Chrome from leaving state in the login
# keychain or ~/Library, which persists on a self-hosted runner.
"$chrome" --headless=new --disable-gpu --no-first-run --user-data-dir="$W/profile" \
  --use-mock-keychain --disable-background-networking --disable-component-update \
  --force-device-scale-factor=2 --window-size=1000,520 --screenshot="$W/page.png" "file://$W/page.html" >/dev/null 2>&1
[ -s "$W/page.png" ] || { echo "Chrome wrote no screenshot"; exit 1; }

# Two folders: the Read hook refuses a cheapshot home inside $TMPDIR (CHE-920), as for real.
export TMPDIR="$W/tmp"   # the agent temp dir; the default mask folder is under CHEAPSHOT_HOME (CHE-916)
export CHEAPSHOT_HOME="$W/home"   # the grants folder (CHE-798), masked copies (CHE-916) and the hook's ledger notes, never the real ones
mkdir -m 700 "$TMPDIR" "$CHEAPSHOT_HOME"

# The real hook, with this binary first on PATH.
hook="$here/../plugin/hooks/cheapshot-read.sh"
read_json() { printf '{"session_id":"e2e","hook_event_name":"PreToolUse","tool_name":"Read","tool_input":{"file_path":"%s"}}' "$1"; }
run_hook() { read_json "$1" | PATH="$(dirname "$bin"):$PATH" sh "$hook" 2>/dev/null; }

# CHE-242: the hook's too-tall message (band_limit_line in cheapshot-read.sh) matches the binary's
# stderr text, and test-hook.sh only feeds it a handwritten copy. Here the real binary refuses a
# real image over the 40-band limit (12992 px), so if OCR.swift's wording, prefix or path ever
# drifts, the hook falls back to the reinstall advice and this check fails. A 1 x 13000 white PNG:
# the refusal comes before any Vision request, so it costs no OCR time, and it runs before the
# OCR steps, so a Vision timeout there cannot hide its result.
# The 13000, 40 and 12992 below are Bands' numbers (maxBands, height): change them with Bands.
cat > "$W/tall.swift" <<'SWIFT'
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
let w = 1, h = 13000
// data: nil, so CoreGraphics owns the pixel buffer for the context's whole life.
let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
let url = URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL
let dest = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
exit(CGImageDestinationFinalize(dest) ? 0 : 1)
SWIFT
tall="$W/tall.png"
if swift "$W/tall.swift" "$tall" && [ -s "$tall" ]; then
  "$bin" --no-ledger "$tall" >/dev/null 2>"$W/tall.err"; te=$?
  [ "$te" != 0 ] && pass "binary refuses the 13000 px image (exit $te)" || fail "binary read the 13000 px image"
  want="cheapshot: $tall: vision: the image is 13000 px tall, over the 40-band limit (12992 px), so it was not read"
  /usr/bin/grep -qxF -- "$want" "$W/tall.err" && pass "binary's band-limit line is the text the hook matches" \
    || fail "binary's band-limit stderr: $(cat "$W/tall.err")"
  he=0; o=$(run_hook "$tall") || he=$?
  [ "$he" = 0 ] && pass "hook exits 0 on the too-tall image, so its JSON is used" || fail "hook exit $he on the too-tall image"
  [ "$(printf '%s' "$o" | jq -r '.hookSpecificOutput.permissionDecision // empty')" = deny ] \
    && pass "hook denies the too-tall image" || fail "hook on the too-tall image: $o"
  m=$(printf '%s' "$o" | jq -r '.systemMessage // empty')
  case "$m" in *"too tall to read: the image is 13000 px tall, over the 40-band limit (12992 px), so it was not read."*)
    pass "hook names the size limit in the binary's own words";; *) fail "hook too-tall message: $m";; esac
  case "$m" in *"brew reinstall"*|*"Fix the install"*) fail "hook gave reinstall advice for a too-tall image: $m";;
    *) pass "hook gives no reinstall advice for a too-tall image";; esac
else
  fail "could not write the 1 x 13000 PNG"
fi

# Load Vision's models first, as the plugin's warm-up hook does before a session's first Read.
# An image read has a 25 s budget (OCR.readBudget, CHE-201) and a cold start takes 27 to 52 s
# (seen on macOS 27 with a freshly built binary), so without this the first read below fails on a
# cold machine. `warm` has its own 60 s budget. Under load (several Vision test runs at once) a cold
# warm-up can itself fail with CRImageReaderError and pass on the next try, so it gets 3 tries. A
# failed warm-up is not fatal: the read still runs and reports its own error.
# Messages go to stderr, since vision_read runs inside $(...).
warm_up() {
  try=1
  while [ "$try" -le "$1" ]; do
    if "$bin" warm 2>"$W/warm.err"; then return 0; else rc=$?; fi
    echo "warm-up try $try failed (exit $rc): $(cat "$W/warm.err")" >&2
    [ "$try" -lt "$1" ] && sleep 2
    try=$((try + 1))
  done
  return 1
}
warm_up 3

# CHE-363: when other Vision runs share the Mac, the warm state can be evicted partway through,
# and a later read (the masked re-OCR, the tagged-JPEG mask) cold-starts past its 25 s budget
# (about 1 run in 3 to 4 under load on macOS 27). So every read this script makes itself goes
# through vision_read. Only a timeout is retried: stderr naming a spent budget (OCR.swift, "used
# up its") or a request that never returned (VisionGate.swift). A CRImageReaderError is not
# retried here: the binary already retries a cold one once in process (CHE-653), so one that
# reaches this script is the read's real answer. Then Vision is warmed again (2 tries, as a cold warm-up under load can fail once) and the read runs once
# more, and only the second result is checked. Any other failure returns its first exit code and
# output, as before, so an intermittent real fault still fails. The first try's stdout is dropped
# on a retry, never mixed into the second's; its stderr always reaches the log. Each retry is
# counted in $W/retries and the count is printed at the end.
vision_read() {
  "$bin" "$@" >"$W/read.out" 2>"$W/read.err"; rc=$?
  cat "$W/read.err" >&2
  if [ "$rc" = 0 ] || ! /usr/bin/grep -q -e 'used up its' -e 'never returned' "$W/read.err"; then
    cat "$W/read.out"
    return "$rc"
  fi
  echo "Vision read timed out (exit $rc), warming up and trying once more" >&2
  echo retry >>"$W/retries"
  warm_up 2 || true
  "$bin" "$@"
}

orig=$(vision_read --json --no-ledger "$W/page.png") || { echo "OCR of the original failed"; exit 1; }
echo "original redactions: $(printf '%s' "$orig" | jq -c '.results[0].redactions')"

m=$(vision_read mask --json "$W/page.png") || { echo "mask failed"; exit 1; }
masked=$(printf '%s' "$m" | jq -r '.masked')
echo "mask: $(printf '%s' "$m" | jq -c '{box_count, redactions, width, height, rounds}')"
[ -s "$masked" ] && pass "masked copy written under \$CHEAPSHOT_HOME/cheapshot-masked" || fail "no masked copy"
case "$masked" in "$CHEAPSHOT_HOME"/cheapshot-masked/*|/private"$CHEAPSHOT_HOME"/cheapshot-masked/*) ;; *) fail "masked path outside the scratch folder: $masked";; esac

sample() { swift "$here/mask-sample.swift" "$W/page.png" "$masked" "$@"; }

# Every redacted line in the original's OCR (its text holds a [RULE] marker) is fully black.
n=0
for box in $(printf '%s' "$orig" | jq -r '.results[0].lines[] | select(.text | test("\\[[A-Z_0-9]+\\]")) | .bbox | join(",")'); do
  n=$((n + 1))
  set -- $(printf '%s' "$box" | tr ',' ' ')
  f=$(sample black "$@")
  [ "$f" = "1.0000" ] && pass "redacted line at $box is fully black" || fail "redacted line at $box is $f black"
done
[ "$n" -ge 2 ] && pass "found $n redacted lines (token and phone)" || fail "expected 2+ redacted lines, found $n"

# Normal lines are pixel-identical to the original.
for word in "Account settings" "Theme"; do
  box=$(printf '%s' "$orig" | jq -r --arg w "$word" '[.results[0].lines[] | select(.text | contains($w))][0].bbox | join(" ")')
  [ -n "$box" ] && [ "$box" != null ] || { fail "no OCR line for $word"; continue; }
  c=$(sample changed $box)
  [ "$c" = 0 ] && pass "normal line \"$word\" untouched" || fail "normal line \"$word\": $c pixels changed"
done

# A plain OCR of the masked copy finds nothing to redact.
again=$(vision_read --json --no-ledger "$masked" | jq -c '.results[0].redactions')
[ "$again" = "{}" ] && pass "re-OCR of the masked copy finds no redactions" || fail "masked copy still redacts: $again"

# The hook's own reads are not vision_reads: warm Vision first, so a warm state evicted by now
# does not turn the read of the original into a timeout deny. The hook's read of the masked copy
# below runs straight after it with no warm-up or retry of its own.
warm_up 1 || true
echo '{"session_id":"e2e"}' | PATH="$(dirname "$bin"):$PATH" CHEAPSHOT_NO_WARM=1 sh "$here/../plugin/hooks/cheapshot-warm.sh" session
r=$(run_hook "$W/page.png" | jq -r '.hookSpecificOutput.permissionDecisionReason // empty')
case "$r" in *"cheapshot mask "*) fail "hook offered a shell command";; *"#pixels"*) pass "hook asks for #pixels";; *) fail "hook reason: $r";; esac
# The first copy came from a non-terminal mask and has no ticket.
d=$(run_hook "$masked" | jq -r '.hookSpecificOutput.permissionDecision // empty')
[ "$d" = deny ] && pass "no pixels for a legacy mask entry" || fail "unticketed Read: $d"
# prompt-pixels warms Vision and masks inside one fixed 40 s budget (PromptPixels.budget). On a
# hosted macOS VM that run takes 35 to 40 s, so a slow one reports status "timeout" and no copy.
# Same treatment as vision_read: only a timeout is retried, once, after warming Vision again; any
# other status fails on the first answer. The binary's budget is unchanged.
pixels_run() { printf '#pixels %s/page.png' "$W" | "$bin" prompt-pixels --cwd "$W" --session e2e --tool Read; }
px=$(pixels_run)
if [ "$(printf '%s' "$px" | jq -r '.images[0].status // empty')" = timeout ]; then
  echo "prompt-pixels timed out, warming up and trying once more" >&2
  echo retry >>"$W/retries"
  warm_up 2 || true
  px=$(pixels_run)
fi
masked=$(printf '%s' "$px" | jq -r '.images[0].masked // empty')
[ -s "$masked" ] || { echo "no ticketed copy: $px"; exit 1; }
o=$(run_hook "$masked")
f=$(printf '%s' "$o" | jq -r 'select(.hookSpecificOutput.permissionDecision == "allow") | .hookSpecificOutput.updatedInput.file_path // empty')
[ -n "$f" ] && [ "$f" != "$masked" ] && cmp -s "$f" "$masked" && pass "hook allows the masked copy once, via a fresh copy with the same bytes" || fail "hook on masked copy: $o"
d=$(run_hook "$masked" | jq -r '.hookSpecificOutput.permissionDecision // empty')
[ "$d" = deny ] && pass "second Read of the masked copy is denied (one-shot)" || fail "second Read: $d"

# NOV-117: location and device metadata. A JPEG of the page, tagged with fake values, then masked.
sips -s format jpeg "$W/page.png" --out "$W/photo.jpg" >/dev/null 2>&1 || fail "sips could not make a JPEG"
exiftool -q -overwrite_original -GPSLatitude=40.7557 -GPSLatitudeRef=N -GPSLongitude=73.8831 -GPSLongitudeRef=W \
  -Make=FakeCamMake -Model=FakeCamModel9 -Software=FakeCamOS -DateTimeOriginal='2026:11:24 01:03:00' \
  -IPTC:City=FakeTownIPTC -XMP-photoshop:City=FakeTownXMP "$W/photo.jpg"
tags() { exiftool -s -s -s -a -G1 -GPS:all -Make -Model -Software -DateTimeOriginal -IPTC:all -XMP:all -MakerNotes:all "$1" 2>/dev/null; }
[ "$(tags "$W/photo.jpg" | /usr/bin/grep -c .)" -ge 8 ] && pass "tagged JPEG carries GPS, camera, date, IPTC and XMP" || fail "tagging the JPEG failed: $(tags "$W/photo.jpg")"
pm=$(vision_read mask --json "$W/photo.jpg" | jq -r '.masked // empty')
[ -s "$pm" ] && pass "mask of the tagged JPEG wrote a copy" || fail "mask of the tagged JPEG failed"
left=$(tags "$pm")
[ -z "$left" ] && pass "exiftool finds no GPS, camera, date, IPTC, XMP or MakerNote in the masked copy" || fail "metadata in the masked copy: $left"
chunks=$(exiftool -s -s -s -PNG:all -EXIF:all "$pm" 2>/dev/null | /usr/bin/grep -c .)
echo "masked copy PNG/EXIF tags exiftool lists: $chunks ($(exiftool -s -PNG:all -EXIF:all "$pm" 2>/dev/null | cut -d: -f1 | tr -s ' ' | tr '\n' ' '))"

PIXELS_RETRIES="$W/retries" PIXELS_BIN="$bin" sh "$here/../plugin/tests/test-pixels.sh" || fail "real prompt and Read hooks (CHE-836)"

echo "$fails failure(s), $( [ -f "$W/retries" ] && /usr/bin/grep -c . "$W/retries" || echo 0) timed-out read(s) retried"
echo "rerun: sh scripts/check-mask.sh $bin"
[ "$fails" = 0 ]
