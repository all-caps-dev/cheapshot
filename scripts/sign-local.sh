#!/bin/sh
# Sign a locally built cheapshot with the LLC's Developer ID, the way release.yml signs in CI.
#
# Usage: scripts/sign-local.sh [--notarize <keychain-profile>] [binary]
#   binary defaults to ./cheapshot (what `make build` leaves behind).
#
# - Developer ID identity in a keychain: codesign --options runtime --timestamp, then --verify.
# - Identity missing: ad-hoc signs instead and says so in one line, so a fresh clone still works.
# - --notarize <profile>: zips the signed binary and submits it with
#   `xcrun notarytool submit --keychain-profile <profile> --wait`. Create the profile once
#   yourself with `xcrun notarytool store-credentials <profile>`; it lives in your keychain,
#   so no key, password or Apple ID passes through this script's argv or the repo.
#   A bare binary cannot be stapled; Gatekeeper finds the ticket online.
#
# CHEAPSHOT_SIGN_IDENTITY overrides the identity (for a fork or another team): the full
# certificate name, or its 40-character SHA-1 from `security find-identity -v -p codesigning`.
# A name prefix is not accepted. When it is set and not found, the script fails instead of
# falling back to ad-hoc; so does a matching identity that is present but not valid.
# Exit codes: 0 ok, 1 signing, verify or notarization failed, 2 usage error.
set -eu

identity="${CHEAPSHOT_SIGN_IDENTITY:-Developer ID Application: ALL CAPS RESEARCH & DESIGN LLC (Z5SN8ZFB73)}"
profile=""

while [ $# -gt 0 ]; do
  case "$1" in
    --notarize)
      case "${2:-}" in
        ""|-*) echo "usage: sign-local.sh [--notarize <keychain-profile>] [binary]" >&2; exit 2 ;;
      esac
      profile="$2"; shift 2 ;;
    -h|--help)
      echo "usage: sign-local.sh [--notarize <keychain-profile>] [binary]"; exit 0 ;;
    -*)
      echo "sign-local.sh: unknown option $1" >&2; exit 2 ;;
    *)
      break ;;
  esac
done
[ $# -le 1 ] || { echo "usage: sign-local.sh [--notarize <keychain-profile>] [binary]" >&2; exit 2; }
bin="${1:-./cheapshot}"
test -f "$bin" || { echo "sign-local.sh: no binary at $bin (run make build first)" >&2; exit 1; }
test ! -L "$bin" || { echo "sign-local.sh: $bin is a symlink; pass the binary itself" >&2; exit 1; }

# Read-only lookup: -v lists only valid identities, -p codesigning only signing ones.
# Sign by the first match's SHA-1, not its name: a renewed certificate or a second copy
# from Xcode gives two valid identities with one name, and codesign rejects a name
# that matches both as ambiguous.
# Each lookup is its own command, so a broken keychain search list fails here under set -e.
# A line matches on the full quoted name or on its SHA-1 (column 2, upper-case hex).
find_hash() {
  awk -v id="\"$identity\"" -v h="$(printf '%s' "$identity" | tr '[:lower:]' '[:upper:]')" \
    '$2 == h || index($0, id) { print $2; exit }'
}
ids="$(security find-identity -v -p codesigning)"
hash="$(printf '%s\n' "$ids" | find_hash)"
# Without -v the list also holds expired, revoked or untrusted identities. One of those
# is a hard stop, so make sign never hands back an ad-hoc build as if nothing were wrong.
all="$(security find-identity -p codesigning)"
if [ -z "$hash" ] && [ -n "$(printf '%s\n' "$all" | find_hash)" ]; then
  echo "sign-local.sh: $identity is in a keychain but not valid (expired, revoked or missing its intermediate)" >&2
  exit 1
fi
if [ -n "$hash" ]; then
  codesign --force --timestamp --options runtime --sign "$hash" "$bin"
  codesign --verify --strict --verbose=2 "$bin"
  echo "signed $bin with $identity"
elif [ -n "${CHEAPSHOT_SIGN_IDENTITY:-}" ]; then
  echo "sign-local.sh: CHEAPSHOT_SIGN_IDENTITY \"$identity\" is not a valid signing identity in a keychain" >&2
  exit 1
else
  [ -z "$profile" ] || { echo "sign-local.sh: $identity is not in a keychain; an ad-hoc build cannot be notarized" >&2; exit 1; }
  codesign --force --sign - "$bin"
  codesign --verify --strict --verbose=2 "$bin"
  echo "no Developer ID identity in a keychain: ad-hoc signed $bin instead"
  exit 0
fi

[ -n "$profile" ] || exit 0

tmp="$(mktemp -d)"
trap 'rm -rf "${tmp:?}"' EXIT
zip="$tmp/cheapshot-local.zip"
ditto -c -k --norsrc "$bin" "$zip"
# notarytool exits 0 even for Invalid, so the status line decides, as in release.yml.
xcrun notarytool submit "$zip" --keychain-profile "$profile" --wait --timeout 30m \
  --output-format json > "$tmp/notary.json" || true
cat "$tmp/notary.json"
grep -qE '"status"[[:space:]]*:[[:space:]]*"Accepted"' "$tmp/notary.json" || { echo "notarization not Accepted" >&2; exit 1; }
echo "notarized $bin"
