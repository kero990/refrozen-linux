#!/usr/bin/env bash
# Build SDL3 / glslang / StormLib into a private prefix with the same clang and
# libstdc++ used for the game.  CI caches the prefix; a rebuild only happens
# when this script, the compiler version or the toolchain manifest changes.
#
#   scripts/ci/build_deps.sh PREFIX
set -euo pipefail

PREFIX="${1:?usage: build_deps.sh PREFIX}"
# CMake is installed into RF_DEPS/bin, while dependencies go into RF_DEPS/deps.
if [ -x "$PREFIX/bin/cmake" ]; then
  CMAKE="$PREFIX/bin/cmake"
elif [ -n "${RF_DEPS:-}" ] && [ -x "$RF_DEPS/bin/cmake" ]; then
  CMAKE="$RF_DEPS/bin/cmake"
else
  CMAKE="$PREFIX/../bin/cmake"
fi
[ -x "$CMAKE" ] || { echo "cmake not found (looked in $PREFIX/bin and ${RF_DEPS:-?}/bin)" >&2; exit 1; }
CC="${CC:-clang-20}"
CXX="${CXX:-clang++-20}"
# Callers normally source RF_DEPS/env.sh already (see build-linux.yml), so the
# needed variables are inherited.  Only fall back to reading the file when the
# script is invoked standalone.
if [ -z "${RF_GCC_INSTALL_DIR:-}" ]; then
  for ENV_FILE in "$PREFIX/../env.sh" "$PREFIX/env.sh" "${RF_DEPS:-}/env.sh"; do
    if [ -f "$ENV_FILE" ]; then
      # shellcheck source=/dev/null
      . "$ENV_FILE"
      break
    fi
  done
fi
: "${RF_GCC_INSTALL_DIR:?set RF_GCC_INSTALL_DIR or provide env.sh}"

SDL3_VERSION="3.2.28"
GLSLANG_VERSION="15.3.0"
STORMLIB_COMMIT="v3.12.4"
SDL3_URL="https://github.com/libsdl-org/SDL/releases/download/release-${SDL3_VERSION}/SDL3-${SDL3_VERSION}.tar.gz"
GLSLANG_URL="https://github.com/KhronosGroup/glslang/archive/refs/tags/${GLSLANG_VERSION}.tar.gz"
STORMLIB_URL="https://github.com/ladislav-zezula/StormLib/archive/refs/tags/${STORMLIB_COMMIT}.tar.gz"

if [ -f "$PREFIX/lib/libSDL3.a" ] && \
   [ -f "$PREFIX/lib/libglslang.a" ] && \
   [ -f "$PREFIX/lib/libstorm.a" ]; then
  echo "deps already present in $PREFIX"
  exit 0
fi

mkdir -p "$PREFIX/lib" "$PREFIX/include"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

COMMON=(
  -G Ninja
  -DCMAKE_INSTALL_PREFIX="$PREFIX"
  -DCMAKE_BUILD_TYPE=Release
  -DCMAKE_C_COMPILER="$CC"
  -DCMAKE_CXX_COMPILER="$CXX"
  -DCMAKE_CXX_FLAGS="--gcc-install-dir=$RF_GCC_INSTALL_DIR"
  -DCMAKE_POSITION_INDEPENDENT_CODE=ON
  -DBUILD_SHARED_LIBS=OFF
)
JOBS="$(nproc)"

# --- SDL3 ----------------------------------------------------------------
if [ ! -f "$PREFIX/lib/libSDL3.a" ]; then
  echo "building SDL3 $SDL3_VERSION"
  curl -fsSL --retry 3 "$SDL3_URL" -o "$WORK/sdl3.tar.gz"
  tar -xzf "$WORK/sdl3.tar.gz" -C "$WORK"
  "$CMAKE" -S "$WORK/SDL3-${SDL3_VERSION}" -B "$WORK/sdl3-build" \
    "${COMMON[@]}" \
    -DSDL_SHARED=OFF -DSDL_STATIC=ON -DSDL_TESTS=OFF -DSDL_EXAMPLES=OFF \
    -DSDL_INSTALL_TESTS=OFF -DSDL_ALSA=OFF -DSDL_PULSEAUDIO=OFF
  "$CMAKE" --build "$WORK/sdl3-build" -j "$JOBS"
  "$CMAKE" --install "$WORK/sdl3-build"
fi

# --- glslang ---------------------------------------------------------------
# ENABLE_OPT=OFF avoids SPIRV-Tools: x86recomp only needs the glslang front-end.
if [ ! -f "$PREFIX/lib/libglslang.a" ]; then
  echo "building glslang $GLSLANG_VERSION"
  curl -fsSL --retry 3 "$GLSLANG_URL" -o "$WORK/glslang.tar.gz"
  tar -xzf "$WORK/glslang.tar.gz" -C "$WORK"
  "$CMAKE" -S "$WORK/glslang-${GLSLANG_VERSION}" -B "$WORK/glslang-build" \
    "${COMMON[@]}" \
    -DENABLE_OPT=OFF -DENABLE_GLSLANG_BINARIES=ON \
    -DSPIRV_SKIP_TESTS=ON -DENABLE_CTEST=OFF -DBUILD_EXTERNAL=OFF
  "$CMAKE" --build "$WORK/glslang-build" -j "$JOBS"
  "$CMAKE" --install "$WORK/glslang-build"
fi

# --- StormLib --------------------------------------------------------------
if [ ! -f "$PREFIX/lib/libstorm.a" ]; then
  echo "building StormLib $STORMLIB_COMMIT"
  curl -fsSL --retry 3 "$STORMLIB_URL" -o "$WORK/stormlib.tar.gz"
  tar -xzf "$WORK/stormlib.tar.gz" -C "$WORK"
  # GitHub strips the leading "v" from tag archives (v3.12.4 -> StormLib-3.12.4).
  STORM_SRC="$(find "$WORK" -maxdepth 1 -type d -name 'StormLib-*' -print -quit)"
  [ -n "$STORM_SRC" ] || { echo "cannot locate StormLib source in archive" >&2; exit 1; }
  "$CMAKE" -S "$STORM_SRC" -B "$WORK/storm-build" \
    "${COMMON[@]}" -DBUILD_TESTING=OFF
  "$CMAKE" --build "$WORK/storm-build" -j "$JOBS"
  "$CMAKE" --install "$WORK/storm-build"
  # Some StormLib releases name the static archive libstorm.a already; others
  # install only a shared object.  Normalise the name expected by platform.sh.
  if [ ! -f "$PREFIX/lib/libstorm.a" ] && [ -f "$PREFIX/lib/libStorm.a" ]; then
    cp "$PREFIX/lib/libStorm.a" "$PREFIX/lib/libstorm.a"
  fi
fi

for f in "$PREFIX/lib/libSDL3.a" "$PREFIX/lib/libglslang.a" "$PREFIX/lib/libstorm.a"; do
  [ -f "$f" ] || { echo "missing dependency: $f" >&2; exit 1; }
done
echo "deps ready in $PREFIX"
