#!/usr/bin/env bash
# One-command Linux setup for reFrozen: install/patch the player's own War3
# 1.26a, lift its code, compile the recompiler and the launcher.
#
#   scripts/linux/install.sh --roc DIR --tft DIR --patch EXE --owner NAME
#                            [--verify DIR] [--skip-install] [--skip-build]
#                            [--no-lang-patch]
#
# The game data is supplied by the player and stays under game/ (git-ignored).
# Environment overrides are the same as scripts/platform.sh: PYTHON, CC, CXX,
# LLVM_ROOT, STORM_ROOT, CMAKE_PRESET, JOBS.
#
# 中文版 1.26a 启动时会比较系统语言 ID（0x804/0x1004/0xC04）。reFrozen 按
# en-US 模拟，游戏会因此弹框并在应答后退出。默认在 lift 之前对 Game.dll 打
# 语言检测补丁（scripts/linux/patch_gamedll.py，自动备份、可 --restore 回滚）；
# 用 --no-lang-patch 可关闭。
set -euo pipefail
. "$(dirname "$0")/../platform.sh"

usage() {
  sed -n '2,12p' "$0" >&2
  exit 2
}

ROC=""; TFT=""; PATCH=""; OWNER=""; VERIFY=""
SKIP_INSTALL=0; SKIP_BUILD=0; LANG_PATCH=1
while [ $# -gt 0 ]; do
  case "$1" in
    --roc) ROC="${2:?--roc needs a directory}"; shift 2 ;;
    --tft) TFT="${2:?--tft needs a directory}"; shift 2 ;;
    --patch) PATCH="${2:?--patch needs the 1.26a patch exe}"; shift 2 ;;
    --owner) OWNER="${2:?--owner needs a name}"; shift 2 ;;
    --verify) VERIFY="$2"; shift 2 ;;
    --skip-install) SKIP_INSTALL=1; shift ;;
    --skip-build) SKIP_BUILD=1; shift ;;
    --no-lang-patch) LANG_PATCH=0; shift ;;
    -h|--help) usage ;;
    *) echo "unknown option: $1" >&2; usage ;;
  esac
done

if [ "$SKIP_INSTALL" -eq 0 ]; then
  [ -n "$ROC" ] && [ -n "$TFT" ] && [ -n "$PATCH" ] && [ -n "$OWNER" ] || usage
fi

missing=()
need_cmd() { command -v "$1" >/dev/null 2>&1 || missing+=("$1"); }
for c in "$RF_PYTHON" cmake ninja "$RF_CC" "$RF_CXX" glslangValidator pkg-config; do
  need_cmd "$c"
done
if command -v pkg-config >/dev/null 2>&1; then
  for pc in sdl3 libavformat libavcodec libavutil libswscale vulkan; do
    pkg-config --exists "$pc" 2>/dev/null || missing+=("pkg-config: $pc")
  done
fi
if [ -z "$RF_STORM_SOURCE" ] && [ -z "$RF_STORM_CFLAGS" ] && [ -z "$RF_STORM_LIBS" ]; then
  missing+=("StormLib (set STORM_ROOT or install libstorm-dev)")
fi
if [ "${#missing[@]}" -gt 0 ]; then
  echo "missing dependencies:" >&2
  printf '  %s\n' "${missing[@]}" >&2
  echo "Debian/Ubuntu: sudo apt install python3 cmake ninja-build clang glslang-tools glslang-dev" >&2
  echo "               libsdl3-dev libavformat-dev libavcodec-dev libavutil-dev" >&2
  echo "               libswscale-dev libvulkan-dev libstorm-dev libasound2-dev libx11-dev" >&2
  exit 1
fi

echo "host=$RF_PLATFORM/$RF_ARCH  python=$RF_PYTHON  cc=$RF_CC  cxx=$RF_CXX"
echo "llvm=$RF_LLVM_ROOT  stormlib=$RF_STORM_SOURCE  preset=$RF_CMAKE_PRESET"

if [ "$SKIP_INSTALL" -eq 0 ]; then
  verify_arg=()
  [ -n "$VERIFY" ] && verify_arg=(--verify "$VERIFY")
  "$RF_PYTHON" -I "$RF_ROOT/scripts/native_install.py" \
    --roc "$ROC" --tft "$TFT" --patch "$PATCH" \
    --out "$RF_ROOT/game/native-install" --owner "$OWNER" "${verify_arg[@]}"
fi

# The pinned symbols require the exact VC++ 2005 CRT build the author lifted.
# The game install itself does not ship it, and other 8.0.50727 builds make
# the lifted CRT trap at startup. Always verify (and fetch if missing).
if [ -f "$RF_ROOT/game/native-install/msvcr80.dll" ]; then
  "$RF_ROOT/scripts/linux/fetch_crt.sh" --out "$RF_ROOT/game/native-install" \
    "$RF_ROOT/game/native-install/msvcr80.dll"
else
  "$RF_ROOT/scripts/linux/fetch_crt.sh" --out "$RF_ROOT/game/native-install"
fi

if [ "$SKIP_BUILD" -eq 0 ]; then
  # 中文版语言检测补丁：必须在 lift 之前打，lift 才会生成跳过检测的代码。
  if [ "$LANG_PATCH" -eq 1 ]; then
    # native_install.py writes the names the Windows install used ("Game.dll",
    # "GAME.DLL", ...) and Linux is case-sensitive: resolve, don't guess.
    GAME_DLL="$(resolve_case "$RF_ROOT/game/native-install/Game.dll")"
    if [ -f "$GAME_DLL" ]; then
      "$RF_PYTHON" -I "$RF_ROOT/scripts/linux/patch_gamedll.py" "$GAME_DLL" --patch
    else
      echo "warning: Game.dll 未找到，跳过语言检测补丁" >&2
    fi
  fi
  "$RF_ROOT/scripts/setup_tools.sh"
  "$RF_ROOT/scripts/lift.sh"
  cmake -S "$RF_ROOT" -B "$RF_ROOT/build/linux" -G Ninja \
    -DCMAKE_BUILD_TYPE=RelWithDebInfo \
    -DCMAKE_C_COMPILER="$RF_CC" -DCMAKE_CXX_COMPILER="$RF_CXX" \
    -DRECOMP_LLVM_ROOT="$RF_LLVM_ROOT"
  cmake --build "$RF_ROOT/build/linux" ${JOBS:+-j "$JOBS"}
fi

echo
echo "built: $RF_ROOT/build/linux/refrozen"
echo "run:   $RF_ROOT/build/linux/refrozen --game $RF_ROOT/game/native-install"
