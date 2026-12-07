#!/usr/bin/env bash
# Lift every Warcraft III 1.26a module in one recomp_lift run (M1; msvcr80.dll added in M2,
# ijl15.dll in M3).
#
#   scripts/lift.sh [install dir] [out dir]   # defaults: game/native-install game/generated/war3
#
# Inputs per module, assembled in game/symbols-lift/<module>/:
#   - functions.tsv, jumptables.tsv: pinned in config/symbols/<module>/ (addresses and flags from
#     a Ghidra 12.2 analysis; Ghidra's analysis of game.dll varies between runs, so the lift
#     input is fixed here, see FEASIBILITY §7). Players need no Ghidra.
#   - exports.tsv, imports.tsv: from the player's own binary (tools/x86recomp/tools/pe_symbols.py).
#   - instructions.tsv, noncode.tsv: copied from game/symbols/<module>/ when present (development
#     only, for scripts/validate_lift.py).
#   - config/jumptable_corrections.tsv: case targets removed from the pinned jump tables, each
#     with the evidence that its index cannot occur (Ghidra over-reads some computed jumps).
# Manifests are config/<module>.manifest. The output is generated from the player's own files:
# git-ignored, never committed.
set -euo pipefail
. "$(dirname "$0")/platform.sh"
ROOT="$RF_ROOT"
INSTALL="${1:-$ROOT/game/native-install}"
OUT="${2:-$ROOT/game/generated/war3}"
PINNED="$ROOT/config/symbols"
LIFTSYM="$ROOT/game/symbols-lift"
DEVSYM="$ROOT/game/symbols"
CFG="$ROOT/config"
PYTHON="$RF_PYTHON"

# module file (relative to the install) : symbols/config name
MODULES=(
  "war3.exe:war3" "game.dll:game" "Storm.dll:storm" "Mss32.dll:mss32" "msvcr80.dll:msvcr80" "ijl15.dll:ijl15"
  "redist/miles/Mp3dec.asi:mp3dec_asi" "redist/miles/Mssfast.m3d:mssfast_m3d"
  "redist/miles/Msseax2.m3d:msseax2_m3d" "redist/miles/Mssdolby.m3d:mssdolby_m3d"
  "redist/miles/Reverb3.flt:reverb3_flt"
)
# macOS's default filesystem is case-insensitive, Linux's is not. Installers
# ship Game.dll/War3.exe with mixed case; resolve each pinned lowercase name
# to the actual file so the same symbols work on both hosts.
resolve_case() {
  local p="$1"
  [ -f "$p" ] && { printf '%s' "$p"; return 0; }
  local dir="${p%/*}" base="${p##*/}" f
  [ "$dir" = "$p" ] && dir="."
  for f in "$dir"/*; do
    [ -f "$f" ] && [ "${f##*/}" = "$base" ] || continue
    # ASCII-only case fold (module names are ASCII).
    local lc
    lc=$(printf '%s' "${f##*/}" | tr '[:upper:]' '[:lower:]')
    [ "$lc" = "$base" ] && { printf '%s' "$f"; return 0; }
  done
  printf '%s' "$p"  # let the caller report the missing file
}

# --- version fingerprint ---------------------------------------------------
# config/symbols/ carries addresses from 1.26a (build 1.26.0.6401). A different
# build lifts to code that still compiles but executes at the wrong addresses,
# which only shows up as a crash minutes later. Check the player's war3.exe
# first: the language patch never touches it, so its hash is stable across the
# Chinese and English releases (verified: both are 28173101...). Hashing tools
# are optional; without one we stay silent rather than guess.
WAR3_SHA256_126A=28173101fcbeb4cdcac0f83e0e724aa444209b479a2ac1c1784e0d4310889909
check_version() {
  local exe got
  exe=$(resolve_case "$INSTALL/war3.exe")
  [ -f "$exe" ] || return 0
  if command -v sha256sum >/dev/null 2>&1; then
    got=$(sha256sum "$exe" | cut -d' ' -f1)
  elif command -v shasum >/dev/null 2>&1; then
    got=$(shasum -a 256 "$exe" | cut -d' ' -f1)
  else
    return 0
  fi
  [ "$got" = "$WAR3_SHA256_126A" ] && return 0
  cat >&2 <<EOF
lift.sh: war3.exe 与固定的 1.26a 版本不一致
  文件 $exe
  期望 $WAR3_SHA256_126A
  实际 $got
config/symbols 里的地址是按 1.26a (build 1.26.0.6401) 固定的。其他版本或
patch 等级 lift 出来的代码能编译通过，但运行时会跳到错误的地址。请先确认
游戏版本是 1.26a。确实要继续（例如做版本对比实验）时，设
  RF_SKIP_VERSION_CHECK=1 scripts/lift.sh ...
EOF
  [ "${RF_SKIP_VERSION_CHECK:-0}" = "1" ] && return 0
  exit 3
}
check_version

args=()
for i in "${!MODULES[@]}"; do
  file="${MODULES[$i]%%:*}" name="${MODULES[$i]##*:}"
  src=$(resolve_case "$INSTALL/$file")
  [ -f "$src" ] || { echo "missing module: $INSTALL/$file" >&2; exit 2; }
  dir="$LIFTSYM/$name"
  rm -rf "$dir"
  mkdir -p "$dir"
  cp "$PINNED/$name/functions.tsv" "$dir/"
  "$PYTHON" -I "$ROOT/scripts/jumptable_corrections.py" "$PINNED/$name/jumptables.tsv" \
    "$CFG/jumptable_corrections.tsv" "$name" > "$dir/jumptables.tsv"
  PATH="$RF_LLVM_BIN:$PATH" "$PYTHON" -I "$ROOT/tools/x86recomp/tools/pe_symbols.py" \
    "$src" --out "$dir" > /dev/null
  for f in instructions.tsv noncode.tsv; do
    if [ -f "$DEVSYM/$name/$f" ]; then cp "$DEVSYM/$name/$f" "$dir/"; fi
  done
  [ "$i" = 0 ] && args+=(--exe "$src") || args+=(--module "$src")
  args+=(--symbols "$dir" --manifest "$CFG/$name.manifest")
done
rm -rf "$OUT"
mkdir -p "$OUT"
"$RF_RECOMP_BUILD_DIR/tools/lifter/recomp_lift" "${args[@]}" --out "$OUT"
