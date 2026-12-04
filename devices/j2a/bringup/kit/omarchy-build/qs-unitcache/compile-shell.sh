#!/bin/bash
# Compiles every .qml/.js/.mjs under SRC with qmlcachegen --only-bytecode into OUT/<path>c, each given its
# source's mtime (run in the target root, or on the iPad).
set -u
SRC=${1:?src} OUT=${2:?out}
ok=0 fail=0
cd "$SRC"
# a list file, not process substitution: a bare chroot has no /dev/fd
mkdir -p "$OUT"
find . \( -name '*.qml' -o -name '*.js' -o -name '*.mjs' \) -printf '%P\0' > "$OUT/.list"
while IFS= read -r -d '' f; do
  mkdir -p "$OUT/$(dirname "$f")"
  if /usr/lib/qt6/qmlcachegen --only-bytecode -o "$OUT/${f}c" "$f" >>"${QMLC_LOG:-/dev/null}" 2>&1; then ok=$((ok+1)); else fail=$((fail+1)); echo "qmlcachegen failed: $f" >&2; rm -f "$OUT/${f}c"; fi
  rm -f "$OUT/${f}c.aotstats"
  # the source's exact mtime: qs-unitcache serves a compiled file only while the two match
  [[ -f "$OUT/${f}c" ]] && touch -r "$f" "$OUT/${f}c"
done < "$OUT/.list"
rm -f "$OUT/.list"
echo "compiled $ok, failed $fail"
