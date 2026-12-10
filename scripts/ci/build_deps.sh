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
SDL3_URL="https://github.com/libsdl-org/SDL/releases/download/release-${SDL3_VERSION}/SDL3-${SDL3_VERSION}.tar.gz"
GLSLANG_URL="https://github.com/KhronosGroup/glslang/archive/refs/tags/${GLSLANG_VERSION}.tar.gz"

# StormLib comes from Debian's libstorm-dev; platform.sh finds -lstorm in the
# system multiarch library directories.

# A restored cache may hold an SDL3 built before the audio backends were
# enabled.  The stamp records the configure options; if it is missing or
# stale, rebuild SDL3 even though the .a file exists.
SDL_STAMP="$PREFIX/lib/.sdl3-audio-backends"
SDL_WANT="alsa=on,pulseaudio=on,shared=on"
if [ -f "$PREFIX/lib/libSDL3.a" ] && \
   [ -f "$PREFIX/lib/libglslang.a" ] && \
   [ -f "$SDL_STAMP" ] && \
   [ "$(cat "$SDL_STAMP")" = "$SDL_WANT" ]; then
  echo "deps already present in $PREFIX (SDL audio stamp ok)"
  exit 0
fi
# Drop a stale SDL3 so the build step below actually reconfigures it.
if [ -f "$PREFIX/lib/libSDL3.a" ] && \
   { [ ! -f "$SDL_STAMP" ] || [ "$(cat "$SDL_STAMP")" != "$SDL_WANT" ]; }; then
  echo "cached SDL3 lacks audio backends; rebuilding"
  rm -f "$PREFIX/lib/libSDL3.a" "$SDL_STAMP"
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
    -DSDL_INSTALL_TESTS=OFF \
    -DSDL_ALSA=ON -DSDL_PULSEAUDIO=ON \
    -DSDL_ALSA_SHARED=ON -DSDL_PULSEAUDIO_SHARED=ON
  # A missing dev header makes SDL silently drop that backend (warning only).
  # Fail here instead of shipping a silent binary.
  for macro in SDL_AUDIO_DRIVER_ALSA SDL_AUDIO_DRIVER_PULSEAUDIO; do
    if ! grep -REq "^#define[[:space:]]+${macro}([[:space:]]|$)" \
        "$WORK/sdl3-build" --include='*.h'; then
      echo "SDL3 was built without ${macro}: check libasound2-dev / libpulse-dev" >&2
      exit 1
    fi
  done
  "$CMAKE" --build "$WORK/sdl3-build" -j "$JOBS"
  "$CMAKE" --install "$WORK/sdl3-build"
  printf '%s' "$SDL_WANT" > "$SDL_STAMP"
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

for f in "$PREFIX/lib/libSDL3.a" "$PREFIX/lib/libglslang.a"; do
  [ -f "$f" ] || { echo "missing dependency: $f" >&2; exit 1; }
done
echo "deps ready in $PREFIX"
