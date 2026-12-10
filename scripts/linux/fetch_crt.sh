#!/usr/bin/env bash
# Obtain the exact msvcr80.dll build the pinned symbols were lifted from.
#
# reFrozen pins Ghidra's function/jumptable map for msvcr80.dll, so the DLL
# must be byte-identical to the one the author used. Any other 8.0.50727
# build (including the ones in Windows WinSxS) has different function
# boundaries and jump tables and will trap at startup with
# "indirect branch ... not a lifted function entry".
#
#   fetch_crt.sh [--out DIR] [local-file]
#
# With a local file: verify its SHA-1. Without one: download the matching
# build (8.0.50727.762, 32-bit) from dll-files.com and verify it. The file
# is a freely redistributable VC++ 2005 CRT, not a Warcraft III asset.
set -euo pipefail

SHA1_EXPECT=9fd3a7f0522d36c2bf0e64fc510c6eea3603b564
MD5_EXPECT=e4fece18310e23b1d8fee993e35e7a6f
OUT=""

while [ $# -gt 0 ]; do
  case "$1" in
    --out) OUT="${2:?--out needs a directory}"; shift 2 ;;
    -h|--help) sed -n '2,17p' "$0" >&2; exit 2 ;;
    *) break ;;
  esac
done
SRC="${1:-}"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="${OUT:-$ROOT/game/native-install}"

verify() {
  local f="$1" got
  got=$(sha1sum "$f" | cut -d' ' -f1)
  if [ "$got" != "$SHA1_EXPECT" ]; then
    echo "wrong msvcr80.dll: SHA-1 $got (expected $SHA1_EXPECT)" >&2
    echo "do NOT substitute another 8.0.50727 build - the pinned symbols require this exact file" >&2
    return 1
  fi
  echo "msvcr80.dll verified: $got"
}

if [ -n "$SRC" ]; then
  verify "$SRC"
else
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  page="$tmp/page.html"
  curl -fL --max-time 120 -o "$page" \
    "https://cn.dll-files.com/download/${MD5_EXPECT}/msvcr80.dll.html?c=YXlycFFIL0JHbnhaZXBjL3NVMHBFUT09"
  url=$(grep -oE 'https://download\.zip\.dll-files\.com/[^"?]+\.zip\?token=[^"&]+&amp;expires=[0-9]+' \
        "$page" | head -1 | sed 's/&amp;/\&/g')
  [ -n "$url" ] || { echo "cannot find the download link in dll-files.com page" >&2; exit 1; }
  curl -fL --max-time 120 -o "$tmp/msvcr80.zip" "$url"
  unzip -q -o "$tmp/msvcr80.zip" -d "$tmp/x"
  SRC=$(find "$tmp/x" -type f -iname 'msvcr80.dll' | head -1)
  [ -n "$SRC" ] || { echo "no msvcr80.dll in downloaded archive" >&2; exit 1; }
  verify "$SRC"
fi

mkdir -p "$OUT"
cp "$SRC" "$OUT/msvcr80.dll"
echo "installed: $OUT/msvcr80.dll"
