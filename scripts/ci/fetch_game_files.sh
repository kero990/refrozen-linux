#!/usr/bin/env bash
# Download the player's own War3 1.26a binaries from a WebDAV directory into
# game/native-install/.  No game files are ever committed or uploaded as CI
# artifacts; the directory is supplied via secrets at run time.
#
#   WEBDAV_URL=https://host/dav/refrozen \
#   WEBDAV_USER=... WEBDAV_PASS=... \
#   scripts/ci/fetch_game_files.sh [output dir]
#
# WebDAV servers (and Windows installers) are inconsistent about case, so each
# pinned module name is tried in a few common spellings.  lift.sh resolves the
# final names again with scripts/platform.sh:resolve_case.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="${1:-$ROOT/game/native-install}"
BASE="${WEBDAV_URL:?set WEBDAV_URL to the WebDAV directory holding your own game files}"
BASE="${BASE%/}"

AUTH=()
if [ -n "${WEBDAV_USER:-}" ] || [ -n "${WEBDAV_PASS:-}" ]; then
  AUTH=(--user "${WEBDAV_USER:-}:${WEBDAV_PASS:-}")
fi

CURL=(curl -fsSL --retry 3 --connect-timeout 20 "${AUTH[@]}")

# module path relative to the install : candidate spellings on the WebDAV side
SPELLINGS=(
  "war3.exe|war3.exe War3.exe WAR3.EXE"
  "game.dll|game.dll Game.dll GAME.DLL"
  "Storm.dll|Storm.dll storm.dll STORM.DLL"
  "Mss32.dll|Mss32.dll mss32.dll MSS32.DLL"
  "ijl15.dll|ijl15.dll Ijl15.dll IJL15.DLL"
  "redist/miles/Mp3dec.asi|Mp3dec.asi mp3dec.asi MP3DEC.ASI"
  "redist/miles/Mssfast.m3d|Mssfast.m3d mssfast.m3d MSSFAST.M3D"
  "redist/miles/Msseax2.m3d|Msseax2.m3d msseax2.m3d MSSEAX2.M3D"
  "redist/miles/Mssdolby.m3d|Mssdolby.m3d mssdolby.m3d MSSDOLBY.M3D"
  "redist/miles/Reverb3.flt|Reverb3.flt reverb3.flt REVERB3.FLT"
)
# WebDAV servers differ in directory case too; a Windows-format install is
# usually "Redist/Miles".  All downloads are saved under the lowercase pinned
# path -- lift.sh's resolve_case handles lookup from there.
DIR_VARIANTS=("redist/miles" "Redist/Miles" "REDIST/MILES" "Redist/miles" "redist/Miles")

mkdir -p "$OUT"
for entry in "${SPELLINGS[@]}"; do
  target="${entry%%|*}"
  candidates="${entry#*|}"
  dest="$OUT/$target"
  mkdir -p "$(dirname "$dest")"
  if [ -f "$dest" ]; then
    echo "already present: $target"
    continue
  fi
  found=""
  if [[ "$target" == redist/miles/* ]]; then
    for dir in "${DIR_VARIANTS[@]}"; do
      for candidate in $candidates; do
        if "${CURL[@]}" -I "$BASE/$dir/$candidate" >/dev/null 2>&1; then
          found="$dir/$candidate"
          break 2
        fi
      done
    done
  else
    for candidate in $candidates; do
      if "${CURL[@]}" -I "$BASE/$candidate" >/dev/null 2>&1; then
        found="$candidate"
        break
      fi
    done
  fi
  if [ -z "$found" ]; then
    echo "WebDAV missing module: $target (tried: $candidates)" >&2
    exit 2
  fi
  echo "fetch $target  <-  $found"
  "${CURL[@]}" "$BASE/$found" -o "$dest"
done

# The pinned symbols are for 1.26a build 1.26.0.6401.  lift.sh checks this too,
# but failing here makes a bad WebDAV upload obvious before lifting 11 modules.
EXPECTED=28173101fcbeb4cdcac0f83e0e724aa444209b479a2ac1c1784e0d4310889909
WAR3="$(find "$OUT" -maxdepth 1 -iname 'war3.exe' -print -quit)"
GOT="$(sha256sum "$WAR3" | cut -d' ' -f1)"
if [ "$GOT" != "$EXPECTED" ]; then
  echo "war3.exe SHA-256 mismatch: expected $EXPECTED, got $GOT" >&2
  exit 3
fi
# VC++ 2005 SP1 CRT 8.0.50727.762 (x86): freely redistributable runtime, not a
# game asset.  The lifted symbols are pinned to this exact byte layout, so a
# wrong build traps at startup.  It is hosted as a GitHub Release asset of this
# fork (stable public URL, no token required) rather than scraped from a DLL
# site -- those pages rotate download tokens and broke CI.  CRT_URL can be
# overridden by a fork that hosts its own copy.
CRT_EXPECT=9fd3a7f0522d36c2bf0e64fc510c6eea3603b564
CRT_URL="${CRT_URL:-https://github.com/kero990/refrozen-linux/releases/download/crt-8.0.50727.762/msvcr80.dll}"
CRT="$OUT/msvcr80.dll"
if [ ! -f "$CRT" ]; then
  echo "fetch msvcr80.dll  <-  $CRT_URL"
  "${CURL[@]}" "$CRT_URL" -o "$CRT"
fi
CRT_GOT="$(sha1sum "$CRT" | cut -d' ' -f1)"
if [ "$CRT_GOT" != "$CRT_EXPECT" ]; then
  echo "msvcr80.dll SHA-1 mismatch: expected $CRT_EXPECT, got $CRT_GOT" >&2
  echo "do NOT substitute another 8.0.50727 build; the pinned symbols require this exact file" >&2
  exit 4
fi
echo "game files ready in $OUT (war3.exe SHA-256 + msvcr80.dll SHA-1 verified)"
