#!/usr/bin/env bash
# Assemble a relocatable tar package.  There is no patchelf step: DT_RUNPATH is
# written by the linker at build time (see the workflow's linker flags), so
# nothing rewrites the 100+ MB binary after the fact.  This script only checks
# that the RUNPATH is actually there.
#
# Layout: the executable sits at the archive root with RUNPATH $ORIGIN/lib,
# and the libraries live in ./lib next to it.
#
#   scripts/ci/package_tar.sh BUILD_DIR OUTPUT.tar.xz
set -euo pipefail

BUILD="${1:?usage: package_tar.sh BUILD_DIR OUTPUT.tar.xz}"
OUTPUT="${2:?usage: package_tar.sh BUILD_DIR OUTPUT.tar.xz}"
EXE="$BUILD/refrozen"
[ -f "$EXE" ] || { echo "no executable: $EXE" >&2; exit 1; }

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$STAGE/refrozen-linux/lib"

check_rpath() {
  local file="$1" want="$2" got
  got="$(readelf -d "$file" 2>/dev/null | grep -E '\((RPATH|RUNPATH)\)' || true)"
  if [ -z "$got" ]; then
    echo "no RPATH/RUNPATH in $file (expected $want)" >&2
    exit 1
  fi
  case "$got" in
    *"$want"*) ;;
    *) echo "wrong RUNPATH in $file: $got (expected $want)" >&2; exit 1 ;;
  esac
}

check_rpath "$EXE" '$ORIGIN/lib'
install -m 755 "$EXE" "$STAGE/refrozen-linux/refrozen"

count=0
while IFS= read -r -d '' lib; do
  check_rpath "$lib" '$ORIGIN'
  install -m 755 "$lib" "$STAGE/refrozen-linux/lib/$(basename "$lib")"
  count=$((count + 1))
done < <(find "$BUILD" -type f -name 'lib*.so' -print0)

[ "$count" -gt 0 ] || { echo "no shared libraries found under $BUILD" >&2; exit 1; }

# Safety net: a package must never contain game assets, whatever got dropped
# into the build tree (name check only; no file contents are copied).
if find "$STAGE" -type f \( \
    -iname '*.mpq' -o -iname '*.exe' -o -iname '*.dll' -o \
    -iname '*.w3m' -o -iname '*.w3x' -o -iname '*.blp' -o -iname '*.mdx' \
  \) | grep -q .; then
  echo "refusing to package: game assets found in build tree" >&2
  exit 1
fi

mkdir -p "$(dirname "$OUTPUT")"
tar -C "$STAGE" -cJf "$OUTPUT" refrozen-linux
sha256sum "$OUTPUT" > "$OUTPUT.sha256"
echo "packaged $count libraries + 1 executable: $OUTPUT"
