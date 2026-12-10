#!/usr/bin/env bash
# Build the toolchain into tools/ and build/ (git-ignored). Safe to re-run.
#
#   scripts/setup_tools.sh
#
# - x86recomp at a pinned upstream commit + patches/x86recomp/*.patch
#   (branch "refrozen"): recomp_lift and the runtime libraries.
# - build/mpq_extract (scripts/mpq_extract.c on StormLib).
#
# Needs: git cmake ninja pkgconf LLVM (Demangle) SDL3 ffmpeg glslang StormLib.
# macOS additionally needs SPIRV-Cross. Ghidra is not needed: symbols are pinned.
# Overrides: CC, CXX, LLVM_ROOT, STORM_ROOT, STORM_CFLAGS, STORM_LIBS,
# CMAKE_PRESET (debug|release), RECOMP_URL, PYTHON.
# After changing a patch, delete the "refrozen" branch in tools/x86recomp and
# re-run: patches are applied only when the branch is missing.
set -euo pipefail
. "$(dirname "$0")/platform.sh"
ROOT="$RF_ROOT"
TOOLS="$ROOT/tools"
X86RECOMP_BASE=ad1b16b30b3cc049e47a1ebbf96e8066b32191e1   # JTM-rootstorm/x86recomp main, 2026-10-19

mkdir -p "$TOOLS" "$ROOT/build"

if [ ! -d "$TOOLS/x86recomp" ]; then
  git clone -q "$RF_RECOMP_URL" "$TOOLS/x86recomp"
fi
cd "$TOOLS/x86recomp"
if ! git rev-parse -q --verify refrozen >/dev/null; then
  git checkout -q -b refrozen "$X86RECOMP_BASE"
  for p in "$ROOT"/patches/x86recomp/*.patch; do git apply "$p"; done
  git add -A
  git -c user.name="reFrozen setup" -c user.email=setup@refrozen.invalid \
    commit -q -m "reFrozen patches"
fi
echo "host: $RF_PLATFORM/$RF_ARCH  compiler: $RF_CC / $RF_CXX"
echo "LLVM root: $RF_LLVM_ROOT  preset: $RF_CMAKE_PRESET  StormLib: ${RF_STORM_SOURCE:-not found}"
if [ -z "$RF_STORM_CFLAGS" ] && [ -z "$RF_STORM_LIBS" ]; then
  echo "warning: StormLib discovery failed; set STORM_ROOT/STORM_CFLAGS/STORM_LIBS" >&2
fi

offline_args=()
[ -n "$RF_SOFTFLOAT_SRC" ] && offline_args+=("-DFETCHCONTENT_SOURCE_DIR_SOFTFLOAT=$RF_SOFTFLOAT_SRC")
[ -n "$RF_ZYDIS_SRC" ] && offline_args+=("-DFETCHCONTENT_SOURCE_DIR_ZYDIS=$RF_ZYDIS_SRC")
if [ "${#offline_args[@]}" -gt 0 ]; then
  echo "offline deps: ${offline_args[*]}"
fi

cmake --preset "$RF_CMAKE_PRESET" \
  -DRECOMP_LLVM_ROOT="$RF_LLVM_ROOT" \
  -DCMAKE_C_COMPILER="$RF_CC" -DCMAKE_CXX_COMPILER="$RF_CXX" \
  "${offline_args[@]}"
cmake --build --preset "$RF_CMAKE_PRESET"

# StormLib API drift: upstream StormLib (and the vendored source build)
# declares SErrGetLastError(), while Debian's libstorm-dev (9.22) only
# declares GetLastError().  Probe the installed headers and map the name so
# mpq_extract.c builds against either without a source #ifdef.
RF_STORM_ERR_DEFINE=""
if ! printf '#include <StormLib.h>\nint main(void){return (int)SErrGetLastError();}\n' \
     | "$RF_CC" $RF_STORM_CFLAGS -x c - -c -o /dev/null 2>/dev/null; then
  RF_STORM_ERR_DEFINE="-DSErrGetLastError=GetLastError"
fi
"$RF_CC" -O2 -Wall $RF_STORM_CFLAGS $RF_STORM_ERR_DEFINE "$ROOT/scripts/mpq_extract.c" \
  $RF_STORM_LIBS -o "$ROOT/build/mpq_extract"
"$RF_CC" -O2 -Wall -Wextra "$ROOT/scripts/bnupdate_patch.c" \
  -o "$ROOT/build/bnupdate_patch"
