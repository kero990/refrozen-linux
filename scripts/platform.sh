#!/usr/bin/env bash
# Shared host detection for reFrozen's development scripts. Source it; never run it.
#
# Exports RF_PLATFORM (macos|linux), RF_ARCH (x86_64|arm64), RF_ROOT,
# RF_PYTHON, RF_CC, RF_CXX, RF_LLVM_ROOT, RF_LLVM_BIN, RF_STORM_CFLAGS,
# RF_STORM_LIBS, RF_STORM_SOURCE, RF_CMAKE_PRESET, RF_RECOMP_BUILD_DIR.
#
# Every value can be overridden from the environment before sourcing:
#   PYTHON, CC, CXX, LLVM_ROOT, STORM_ROOT, STORM_CFLAGS, STORM_LIBS,
#   CMAKE_PRESET, RECOMP_URL.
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
    _rf_storm_roots+=(/opt/homebrew/opt/stormlib /usr/local/opt/stormlib)
  else
    _rf_storm_roots+=(/usr/local /usr)
  fi
  for _rf_root in "${_rf_storm_roots[@]}"; do
    [ -z "$_rf_root" ] && continue
    if [ -d "$_rf_root/include" ]; then
      RF_STORM_CFLAGS="-I$_rf_root/include"
      RF_STORM_LIBS="-L$_rf_root/lib -L$_rf_root/lib64"
      if [ "$RF_PLATFORM" = linux ]; then
        RF_STORM_LIBS="$RF_STORM_LIBS -L$_rf_root/lib/x86_64-linux-gnu -L$_rf_root/lib/aarch64-linux-gnu"
      fi
      RF_STORM_LIBS="$RF_STORM_LIBS -lstorm"
      RF_STORM_SOURCE="fallback:$_rf_root"
      break
    fi
  done
fi

# --- Build layout -----------------------------------------------------------
RF_CMAKE_PRESET="${CMAKE_PRESET:-debug}"
RF_RECOMP_BUILD_DIR="$RF_ROOT/tools/x86recomp/out/build/$RF_CMAKE_PRESET"
RF_RECOMP_URL="${RECOMP_URL:-https://github.com/JTM-rootstorm/x86recomp.git}"

# APFS clones on macOS; reflink (CoW when the filesystem supports it) on Linux.
rf_clone_dir() {
  if [ "$RF_PLATFORM" = macos ]; then cp -cR "$1" "$2"; else cp -a --reflink=auto "$1" "$2"; fi
}
rf_clone_file() {
  if [ "$RF_PLATFORM" = macos ]; then cp -c "$1" "$2"; else cp -a "$1" "$2"; fi
}
