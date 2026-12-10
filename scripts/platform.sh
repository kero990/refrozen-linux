#!/usr/bin/env bash
# Shared host detection for reFrozen's development scripts. Source it; never run it.
#
# Exports RF_PLATFORM (macos|linux), RF_ARCH (x86_64|arm64), RF_ROOT,
# RF_PYTHON, RF_CC, RF_CXX, RF_LLVM_ROOT, RF_LLVM_BIN, RF_STORM_CFLAGS,
# RF_STORM_LIBS, RF_STORM_SOURCE, RF_CMAKE_PRESET, RF_RECOMP_BUILD_DIR,
# RF_BUILD_DIR, RF_EXE.
#
# Every value can be overridden from the environment before sourcing:
#   PYTHON, CC, CXX, LLVM_ROOT, STORM_ROOT, STORM_CFLAGS, STORM_LIBS,
#   CMAKE_PRESET, RECOMP_URL, RF_BUILD_DIR.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  echo "platform.sh must be sourced, not executed" >&2
  exit 1
fi

_RF_HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RF_ROOT="$(cd "$_RF_HERE/.." && pwd)"

case "$(uname -s)" in
  Darwin) RF_PLATFORM=macos ;;
  Linux)  RF_PLATFORM=linux ;;
  *) echo "unsupported host OS: $(uname -s)" >&2; return 1 ;;
esac

case "$(uname -m)" in
  x86_64|amd64) RF_ARCH=x86_64 ;;
  arm64|aarch64) RF_ARCH=arm64 ;;
  *) echo "unsupported host CPU: $(uname -m)" >&2; return 1 ;;
esac

# --- Python ----------------------------------------------------------------
if [ -z "${RF_PYTHON:-}" ]; then
  if [ -n "${PYTHON:-}" ]; then
    RF_PYTHON="$(command -v "$PYTHON" || printf '%s' "$PYTHON")"
  elif [ "$RF_PLATFORM" = macos ] && [ -x /opt/homebrew/bin/python3 ]; then
    RF_PYTHON=/opt/homebrew/bin/python3
  else
    RF_PYTHON="$(command -v python3 || true)"
  fi
fi
if [ -z "${RF_PYTHON}" ] || [ ! -x "${RF_PYTHON}" ]; then
  echo "python3 not found; set PYTHON" >&2
  return 1
fi

# --- Compilers --------------------------------------------------------------
RF_CC="${CC:-${RF_CC:-}}"
if [ -z "$RF_CC" ]; then
  if command -v clang >/dev/null 2>&1; then RF_CC=clang
  elif command -v cc >/dev/null 2>&1; then RF_CC=cc
  else echo "no C compiler found; set CC" >&2; return 1; fi
fi
RF_CXX="${CXX:-${RF_CXX:-}}"
if [ -z "$RF_CXX" ]; then
  if command -v clang++ >/dev/null 2>&1; then RF_CXX=clang++
  elif command -v c++ >/dev/null 2>&1; then RF_CXX=c++
  else echo "no C++ compiler found; set CXX" >&2; return 1; fi
fi

# --- LLVM (needed by the recompiler's demangler and by pe_symbols.py) -------
RF_LLVM_ROOT="${LLVM_ROOT:-${RF_LLVM_ROOT:-}}"
if [ -z "$RF_LLVM_ROOT" ]; then
  for _rf_llvm_config in llvm-config llvm-config-22 llvm-config-21 llvm-config-20 \
                        llvm-config-19 llvm-config-18 llvm-config-17 llvm-config-16 \
                        llvm-config-15 llvm-config-14; do
    if command -v "$_rf_llvm_config" >/dev/null 2>&1; then
      RF_LLVM_ROOT="$("$_rf_llvm_config" --prefix)"
      break
    fi
  done
fi
if [ -z "$RF_LLVM_ROOT" ]; then
  if [ "$RF_PLATFORM" = macos ]; then
    for _rf_dir in /opt/homebrew/opt/llvm /opt/homebrew/opt/llvm@22 /usr/local/opt/llvm; do
      [ -d "$_rf_dir" ] && RF_LLVM_ROOT="$_rf_dir" && break
    done
  else
    for _rf_dir in /usr/lib/llvm-* /usr/lib/llvm/*; do
      [ -d "$_rf_dir" ] && RF_LLVM_ROOT="$_rf_dir" && break
    done
  fi
fi
if [ -z "$RF_LLVM_ROOT" ] || [ ! -d "$RF_LLVM_ROOT" ]; then
  echo "LLVM not found; set LLVM_ROOT to a prefix with include/llvm/Demangle" >&2
  return 1
fi
RF_LLVM_BIN="$RF_LLVM_ROOT/bin"

# --- StormLib ----------------------------------------------------------------
RF_STORM_SOURCE=""
RF_STORM_CFLAGS="${STORM_CFLAGS:-}"
RF_STORM_LIBS="${STORM_LIBS:-}"
if [ -z "$RF_STORM_CFLAGS" ] && [ -z "$RF_STORM_LIBS" ] && command -v pkg-config >/dev/null 2>&1; then
  for _rf_pc in stormlib StormLib; do
    if pkg-config --exists "$_rf_pc" 2>/dev/null; then
      RF_STORM_CFLAGS="$(pkg-config --cflags "$_rf_pc")"
      RF_STORM_LIBS="$(pkg-config --libs "$_rf_pc")"
      RF_STORM_SOURCE="$_rf_pc"
      break
    fi
  done
fi
if [ -z "$RF_STORM_SOURCE" ] && [ -z "$RF_STORM_CFLAGS" ] && [ -z "$RF_STORM_LIBS" ]; then
  _rf_storm_roots=()
  [ -n "${STORM_ROOT:-}" ] && _rf_storm_roots+=("$STORM_ROOT")
  if [ "$RF_PLATFORM" = macos ]; then
    _rf_storm_roots+=(/opt/homebrew/opt/stormlib /usr/local/opt/stormlib /opt/homebrew /usr/local)
  else
    _rf_storm_roots+=(/usr/local /usr)
  fi
  for _rf_root in "${_rf_storm_roots[@]}"; do
    [ -z "$_rf_root" ] && continue
    # A bare include/ directory is not enough: Debian's libstorm-dev has no
    # .pc file, so look for the header and a real library directory.
    [ -f "$_rf_root/include/StormLib.h" ] || continue
    _rf_libdirs=()
    for _rf_d in lib lib64 lib/x86_64-linux-gnu lib/aarch64-linux-gnu \
                 lib/arm-linux-gnueabihf; do
      if [ -d "$_rf_root/$_rf_d" ]; then
        _rf_libdirs+=("-L$_rf_root/$_rf_d")
      fi
    done
    [ "${#_rf_libdirs[@]}" -gt 0 ] || continue
    RF_STORM_CFLAGS="-I$_rf_root/include"
    RF_STORM_LIBS="${_rf_libdirs[*]} -lstorm"
    RF_STORM_SOURCE="fallback:$_rf_root"
    break
  done
fi

# --- FetchContent sources (offline / restricted-network builds) -------------
# x86recomp fetches Berkeley SoftFloat and Zydis at configure time. Where
# GitHub is unreachable, point these at local clones (any revision must match
# the pins in cmake/softfloat.cmake and tools/lifter/CMakeLists.txt).
RF_SOFTFLOAT_SRC="${SOFTFLOAT_SRC:-${RF_SOFTFLOAT_SRC:-}}"
RF_ZYDIS_SRC="${ZYDIS_SRC:-${RF_ZYDIS_SRC:-}}"
if [ -z "$RF_SOFTFLOAT_SRC" ] && [ -d "$RF_ROOT/deps/softfloat" ]; then
  RF_SOFTFLOAT_SRC="$RF_ROOT/deps/softfloat"
fi
if [ -z "$RF_ZYDIS_SRC" ] && [ -d "$RF_ROOT/deps/zydis" ]; then
  RF_ZYDIS_SRC="$RF_ROOT/deps/zydis"
fi

# --- Build layout -----------------------------------------------------------
RF_CMAKE_PRESET="${CMAKE_PRESET:-debug}"
RF_RECOMP_BUILD_DIR="$RF_ROOT/tools/x86recomp/out/build/$RF_CMAKE_PRESET"
RF_RECOMP_URL="${RECOMP_URL:-https://github.com/JTM-rootstorm/x86recomp.git}"

# The game's own build tree. macOS follows the upstream convention (build/main);
# Linux builds go to build/linux so both can coexist in one working copy.
# Scripts must use $RF_EXE rather than hardcoding either path.
if [ -z "${RF_BUILD_DIR:-}" ]; then
  if [ "$RF_PLATFORM" = macos ]; then
    RF_BUILD_DIR="$RF_ROOT/build/main"
  else
    RF_BUILD_DIR="$RF_ROOT/build/linux"
  fi
fi
RF_EXE="$RF_BUILD_DIR/refrozen"

# APFS clones on macOS; reflink (CoW when the filesystem supports it) on Linux.
rf_clone_dir() {
  if [ "$RF_PLATFORM" = macos ]; then cp -cR "$1" "$2"; else cp -a --reflink=auto "$1" "$2"; fi
}
rf_clone_file() {
  if [ "$RF_PLATFORM" = macos ]; then cp -c "$1" "$2"; else cp -a "$1" "$2"; fi
}

# Windows names are case-insensitive and installers ship "War3.exe"/"War3.mpq"
# with whatever case they like ("Game.dll" and "GAME.DLL" are the same file to
# Windows). Resolve one pinned name to the file actually present, so the same
# script works on a case-sensitive Linux filesystem. Echoes the path found, or
# the input path when nothing matches (callers report the missing file).
resolve_case() {
  local p="$1"
  [ -f "$p" ] && { printf '%s' "$p"; return 0; }
  local dir="${p%/*}" base="${p##*/}" f lc
  [ "$dir" = "$p" ] && dir="."
  for f in "$dir"/*; do
    [ -f "$f" ] || continue
    lc=$(printf '%s' "${f##*/}" | tr '[:upper:]' '[:lower:]')
    [ "$lc" = "$base" ] && { printf '%s' "$f"; return 0; }
  done
  printf '%s' "$p"
}
