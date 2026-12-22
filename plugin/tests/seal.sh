# Sourced by the hook tests (POSIX sh). Seals a hand-written fixture as cheapshot seals the
# approval files it writes: the SHA-256 of the bytes, in an extended attribute (Seal.swift).
# $1 the file; a missing file or a link is left alone.
seal_xattr=/usr/bin/xattr
[ -x "$seal_xattr" ] || { seal_xattr="$seal_dir/linux-bin/xattr"; PATH="$seal_dir/linux-bin:$PATH"; export PATH; }
seal() {
  [ -f "$1" ] && [ ! -L "$1" ] && [ -r "$1" ] || return 0
  "$seal_xattr" -w dev.all-caps.cheapshot.seal "$(shasum -a 256 "$1" | cut -d' ' -f1)" "$1" 2>/dev/null
}
