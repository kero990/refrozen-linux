#!/usr/bin/env bash
# 在没有 glslang 包、或仓库里 glslang 太旧的发行版（Debian 10、Ubuntu 18.04）上
# 自建 glslang：装到 deps/glslang，顶层 CMakeLists.txt 会自动使用它。
#
#   scripts/linux/build_glslang.sh [--tarball FILE] [--prefix DIR] [--jobs N]
#                                  [--sha256 HASH] [--force]
#
# 为什么不用发行版包：
# - Debian 10 的 glslang-dev 是 7.11（2018 年），既**没有 CMake 包配置**
#   （glslang-config.cmake），API 也缺 recomp 要用的 ResourceLimits.h /
#   GetDefaultResources，所以补一个 config 文件也编不过；
# - 发行版 glslang 与 glslangValidator 必须同版本，混用会编出错误的 SPIR-V。
#
# 版本与 macOS 发布依赖一致（scripts/release/build_deps.sh 的 pin，哈希来自
# Homebrew 同一版本的 formula，互为第二来源）。离线机器可以先传 tarball 进来：
#   scripts/linux/build_glslang.sh --tarball ~/glslang-16.6.0.tar.gz
# 归档来自镜像、哈希对不上时，用 --sha256 <你那份的哈希> 覆盖 pin。
set -euo pipefail
. "$(dirname "$0")/../platform.sh"
ROOT="$RF_ROOT"

VERSION=16.6.0
URL="https://github.com/KhronosGroup/glslang/archive/refs/tags/$VERSION.tar.gz"
# GitHub 的 tag 归档（archive/refs/tags）与 Homebrew formula 用的是同一个。
SHA256=9c09b901149c729df745057dafa815278aaa101b84d2b6e14f16a42de52f97f2

TARBALL=""
PREFIX="$ROOT/deps/glslang"
JOBS="${JOBS:-}"
FORCE=0
while [ $# -gt 0 ]; do
  case "$1" in
    --tarball) TARBALL="${2:?--tarball needs a file}"; shift 2 ;;
    --prefix) PREFIX="${2:?--prefix needs a directory}"; shift 2 ;;
    --jobs) JOBS="${2:?--jobs needs a number}"; shift 2 ;;
    --sha256) SHA256="${2:?--sha256 needs a hash}"; shift 2 ;;
    --force) FORCE=1; shift ;;
    -h|--help) sed -n '2,/^set -euo/p' "$0" | sed '$d'; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
done
[ -n "$JOBS" ] || JOBS="$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)"

die() { echo "error: $*" >&2; exit 1; }
note() { echo "==> $*"; }

if [ "$FORCE" -eq 0 ] && [ -f "$PREFIX/lib/cmake/glslang/glslang-config.cmake" ]; then
  echo "已经装过：$PREFIX（要重建加 --force）"
  exit 0
fi

for c in cmake; do command -v "$c" >/dev/null 2>&1 || die "缺少 $c（本项目要求 CMake >= 3.25）"; done
GEN=""; command -v ninja >/dev/null 2>&1 && GEN=(-G Ninja)

WORK="$(mktemp -d "${TMPDIR:-/tmp}/glslang-build.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# --- 取源码 ----------------------------------------------------------------
if [ -z "$TARBALL" ]; then
  TARBALL="$WORK/glslang-$VERSION.tar.gz"
  note "下载 $URL"
  if command -v curl >/dev/null 2>&1; then
    curl -fL --retry 3 --connect-timeout 20 -o "$TARBALL" "$URL" \
      || die "下载失败；离线的话用 --tarball <已下载的 glslang-$VERSION.tar.gz>"
  elif command -v wget >/dev/null 2>&1; then
    wget -O "$TARBALL" "$URL" \
      || die "下载失败；离线的话用 --tarball <已下载的 glslang-$VERSION.tar.gz>"
  else
    die "既没有 curl 也没有 wget；用 --tarball <文件> 指定已下载的归档"
  fi
fi
[ -f "$TARBALL" ] || die "找不到 $TARBALL"

note "校验和"
if command -v sha256sum >/dev/null 2>&1; then
  got="$(sha256sum "$TARBALL" | cut -d' ' -f1)"
else
  got="$(shasum -a 256 "$TARBALL" | cut -d' ' -f1)"
fi
if [ "$got" != "$SHA256" ]; then
  echo "  expected $SHA256" >&2
  echo "  got      $got" >&2
  die "归档与 pin 不符（版本不对或下载被截断）；换 --tarball 重试"
fi

note "解包"
mkdir -p "$WORK/src"
tar -xzf "$TARBALL" -C "$WORK/src" --strip-components=1

# --- 编译安装 --------------------------------------------------------------
note "构建 glslang $VERSION（静态库，不依赖 SPIRV-Tools 优化器）"
# ENABLE_OPT=OFF：优化器要 SPIRV-Tools，recomp 用不到，旧发行版上也少一个坑。
# BUILD_SHARED_LIBS=OFF：和 macOS 发布依赖一致，直接链进 librecomp_gfx。
cmake -S "$WORK/src" -B "$WORK/build" "${GEN[@]}" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="$PREFIX" \
  -DCMAKE_INSTALL_LIBDIR=lib \
  -DCMAKE_C_COMPILER="$RF_CC" -DCMAKE_CXX_COMPILER="$RF_CXX" \
  -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
  -DBUILD_SHARED_LIBS=OFF \
  -DGLSLANG_TESTS=OFF \
  -DGLSLANG_ENABLE_INSTALL=ON \
  -DENABLE_GLSLANG_BINARIES=ON \
  -DENABLE_OPT=OFF > "$WORK/configure.log" 2>&1 \
  || { tail -30 "$WORK/configure.log" >&2; die "glslang configure 失败（见上面的日志）"; }
cmake --build "$WORK/build" -j "$JOBS" > "$WORK/build.log" 2>&1 \
  || { tail -30 "$WORK/build.log" >&2; die "glslang 编译失败（见上面的日志）"; }
cmake --install "$WORK/build" > "$WORK/install.log" 2>&1 \
  || { tail -30 "$WORK/install.log" >&2; die "glslang 安装失败（见上面的日志）"; }

[ -f "$PREFIX/lib/cmake/glslang/glslang-config.cmake" ] \
  || die "装完没有 lib/cmake/glslang/glslang-config.cmake，检查 --prefix"
[ -x "$PREFIX/bin/glslangValidator" ] \
  || die "装完没有 bin/glslangValidator（-DENABLE_GLSLANG_BINARIES=ON 未生效）"

echo
echo "完成：$PREFIX"
echo "  glslangValidator: $("$PREFIX/bin/glslangValidator" --version 2>&1 | sed -n 's/^Glslang Version: //p' | head -1)"
echo "顶层 CMakeLists.txt 会自动用它，直接 configure 即可："
echo "  cmake -S . -B build/linux -G Ninja -DCMAKE_BUILD_TYPE=RelWithDebInfo"
