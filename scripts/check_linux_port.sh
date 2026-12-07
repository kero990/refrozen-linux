#!/usr/bin/env bash
# Static portability checks that need no game data and no Linux build.
#   scripts/check_linux_port.sh
# Set CHECK_PATCH_APPLY=1 to also re-apply every patch to the pinned upstream
# commit in a temporary clone of tools/x86recomp (needs that checkout).
set -uo pipefail
. "$(dirname "$0")/platform.sh"

fail=0
bad() { echo "FAIL: $*" >&2; fail=1; }
ok() { echo "ok: $*"; }

# 1. Shell and Python syntax across every script we may run on Linux.
for f in scripts/*.sh scripts/linux/*.sh scripts/release/make_source_bundle.sh; do
  bash -n "$f" || bad "shell syntax: $f"
done
if python3 -m compileall -q scripts tests >/dev/null; then
  ok "python syntax"
else
  bad "python syntax"
fi

# 2. No Homebrew paths in the active Linux entry points. macOS-only helpers
#    (platform.sh fallbacks, release/, poc/, Wine oracle) keep theirs.
ACTIVE=(scripts/setup_tools.sh scripts/lift.sh scripts/linux/install.sh
        scripts/m4_accept.sh scripts/m5_accept.sh scripts/m5_display_check.sh
        scripts/m6_accept.sh scripts/mpq_extract.c CMakeLists.txt src/main.cpp)
for f in "${ACTIVE[@]}"; do
  if grep -n '/opt/homebrew' "$RF_ROOT/$f" >/dev/null; then
    bad "hardcoded Homebrew path in $f"
  fi
done
[ "$fail" = 0 ] && ok "no hardcoded Homebrew paths in active scripts"

# 3. Patches are numbered contiguously (setup_tools.sh applies them by glob).
last=0
for p in "$RF_ROOT"/patches/x86recomp/*.patch; do
  n=$(basename "$p")
  n=${n%%-*}
  n=$((10#$n))
  if [ "$n" -ne $((last + 1)) ]; then bad "patch gap near $n"; fi
  last=$n
done
ok "patches 0001..$(printf '%04d' "$last") contiguous"

# 4. Platform detection really understands Linux and macOS names, not just
#    this host. A tiny uname shim exercises both branches.
SHIM=$(mktemp -d)
trap 'rm -rf "$SHIM"' EXIT
for spec in "Linux x86_64" "Linux aarch64" "Darwin arm64" "Darwin x86_64"; do
  set -- $spec
  printf '#!/bin/sh\ncase "$1" in -s) echo %s;; -m) echo %s;; esac\n' "$1" "$2" > "$SHIM/uname"
  chmod +x "$SHIM/uname"
  got=$(PATH="$SHIM:$PATH" RF_PLATFORM="" PYTHON=python3 CC=cc CXX=c++ \
        LLVM_ROOT=/tmp STORM_CFLAGS=-I/usr/include STORM_LIBS=-lstorm \
        bash -c '. "$1" >/dev/null 2>&1 || exit 1; printf "%s/%s" "$RF_PLATFORM" "$RF_ARCH"' \
        _ "$RF_ROOT/scripts/platform.sh" 2>/dev/null || true)
  case "$spec" in
    "Linux x86_64") want=linux/x86_64 ;;
    "Linux aarch64") want=linux/arm64 ;;
    "Darwin arm64") want=macos/arm64 ;;
    "Darwin x86_64") want=macos/x86_64 ;;
  esac
  [ "$got" = "$want" ] && ok "detect $spec -> $got" || bad "detect $spec -> '$got' (want $want)"
done
# Remove the shim before the optional deep check (which uses real git/uname).
rm -rf "$SHIM" && trap - EXIT

# 5. Optional: re-apply the whole patch chain to the pinned upstream commit.
if [ "${CHECK_PATCH_APPLY:-0}" = 1 ]; then
  X86="${X86RECOMP_DIR:-$RF_ROOT/tools/x86recomp}"
  if [ ! -d "$X86/.git" ]; then
    bad "CHECK_PATCH_APPLY set but $X86 is not a git checkout"
  else
    TMP=$(mktemp -d)
    git clone -q "$X86" "$TMP/recomp"
    git -C "$TMP/recomp" checkout -q -B patchcheck \
      ad1b16b30b3cc049e47a1ebbf96e8066b32191e1
    for p in "$RF_ROOT"/patches/x86recomp/*.patch; do
      git -C "$TMP/recomp" apply "$p" || bad "patch does not apply: $(basename "$p")"
    done
    rm -rf "$TMP"
    [ "$fail" = 0 ] && ok "all patches apply in order"
  fi
fi

if [ "$fail" = 0 ]; then
  echo "LINUX_PORT_STATIC_CHECK: PASS"
else
  echo "LINUX_PORT_STATIC_CHECK: FAIL" >&2
fi
exit "$fail"
