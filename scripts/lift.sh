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
