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
  "DIRECTORY/Mp3dec.asi|Mp3dec.asi mp3dec.asi MP3DEC.ASI"
  "DIRECTORY/Mssfast.m3d|Mssfast.m3d mssfast.m3d MSSFAST.M3D"
  "DIRECTORY/Msseax2.m3d|Msseax2.m3d msseax2.m3d MSSEAX2.M3D"
  "DIRECTORY/Mssdolby.m3d|Mssdolby.m3d mssdolby.m3d MSSDOLBY.M3D"
  "DIRECTORY/Reverb3.flt|Reverb3.flt reverb3.flt REVERB3.FLT"
)
# WebDAV servers differ in directory case too; a Windows-format install is
# usually "Redist/Miles".  All downloads are saved under the lowercase pinned
# path -- lift.sh's resolve_case handles lookup from there.
DIR_VARIANTS=("redist/miles" "Redist/Miles" "REDIST/MILES" "Redist/miles" "redist/Miles")

mkdir -p "$OUT"
for entry in "${SPELLINGS[@]}"; do
  target="${entry%%|*}"
  candidates="${entry#*|}"
  dest="$OUT/${target#DIRECTORY/}"
  mkdir -p "$(dirname "$dest")"
  if [ -f "$dest" ]; then
    echo "already present: ${target#DIRECTORY/}"
    continue
  fi
  found=""
  if [[ "$target" == DIRECTORY/* ]]; then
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
    echo "WebDAV missing module: ${target#DIRECTORY/} (tried: $candidates)" >&2
    exit 2
  fi
  echo "fetch ${target#DIRECTORY/}  <-  $found"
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
echo "game files ready in $OUT (war3.exe SHA-256 verified)"
