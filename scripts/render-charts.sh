#!/bin/sh
# POSIX sh. Makes the README chart images from their sources, light and dark:
#   site/src/charts/<name>.svg  ->  docs/images/<name>-light.png and <name>-dark.png
# Run it after any change to a source, and commit the images with it. It needs Chrome or
# Chromium: set CHROME to its path if it is not found. The text uses the fonts of the machine
# it runs on. An image is 1600 x 900 pixels, twice the 800 x 450 the README shows it at.
set -e
cd "$(dirname "$0")/.."
if [ -z "$CHROME" ]; then
  for c in google-chrome chromium chromium-browser "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"; do
    if command -v "$c" > /dev/null 2>&1; then CHROME=$c; break; fi
  done
fi
[ -n "$CHROME" ] || { echo "render-charts: no Chrome or Chromium found, set CHROME to its path"; exit 1; }
tmp=$(mktemp -d "${TMPDIR:-/tmp}/charts.XXXXXX")
trap 'rm -rf "${tmp:?}"' EXIT
# Light is the colours written in the sources.
light=
dark='--chart-paper:#0f1724;--chart-tint:#1b2a4a;--chart-ink:#f3f5f9;--chart-muted:#b6c1d0;--chart-grid:#465468;--chart-blue:#8db0ff;--chart-rust:#ff9b7a'
for name in cost-repeats on-your-mac; do
  for theme in light dark; do
    eval "colors=\$$theme"
    out="docs/images/$name-$theme.png"
    { printf '<!doctype html><meta charset="utf-8"><style>:root{%s}body{margin:0}svg{display:block;width:800px}</style>' "$colors"
      cat "site/src/charts/$name.svg"; } > "$tmp/chart.html"
    rm -f "$out"
    "$CHROME" --headless --disable-gpu --hide-scrollbars --force-device-scale-factor=2 --window-size=800,450 \
      --user-data-dir="$tmp/profile" --screenshot="$PWD/$out" "file://$tmp/chart.html" > "$tmp/log" 2>&1 || true
    [ -s "$out" ] || { cat "$tmp/log"; echo "render-charts: $out was not made"; exit 1; }
    echo "$out: $(wc -c < "$out" | tr -d ' ') bytes"
  done
done
