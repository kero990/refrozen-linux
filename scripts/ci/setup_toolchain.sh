#!/usr/bin/env bash
# Install the PPA gcc-14 libstdc++ into a PRIVATE prefix (never into the system),
# and build a CMake new enough for this project.  Both are cached by CI.
#
#   scripts/ci/setup_toolchain.sh PREFIX MANIFEST.json
#
# Debian 10 ships gcc 8 (no std::print) and cmake 3.13 (project needs 3.25).
# The PPA debs are downloaded from the archive's own manifest (see ppa_debs.py)
# and unpacked with dpkg-deb -x: no dpkg -i, so /usr/lib/x86_64-linux-gnu or
# /usr/lib/aarch64-linux-gnu and the system glibc are untouched.  Clang is
# pointed at the prefix with --gcc-install-dir / -isystem / -L.
set -euo pipefail

PREFIX="${1:?usage: setup_toolchain.sh PREFIX MANIFEST.json}"
MANIFEST="${2:?usage: setup_toolchain.sh PREFIX MANIFEST.json}"
BASE="https://ppa.launchpadcontent.net/ubuntu-toolchain-r/test/ubuntu"
CMAKE_VERSION="3.31.6"
case "$(uname -m)" in
  x86_64) CMAKE_ARCH=x86_64 ;;
  aarch64) CMAKE_ARCH=aarch64 ;;
  *) echo "unsupported architecture for CMake binary: $(uname -m)" >&2; exit 1 ;;
esac
# Kitware publishes self-contained Linux binaries for both architectures.
# They are built against an old glibc and run fine on buster's 2.28.
CMAKE_URL="https://github.com/Kitware/CMake/releases/download/v${CMAKE_VERSION}/cmake-${CMAKE_VERSION}-linux-${CMAKE_ARCH}.tar.gz"

mkdir -p "$PREFIX" "$PREFIX/lib" "$PREFIX/bin"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# --- 1. gcc-14 libstdc++ from the PPA, unpacked only -----------------------
python3 - "$MANIFEST" >"$WORK/debs.tsv" <<'PY'
import json, sys
m = json.load(open(sys.argv[1]))
for p in m["packages"]:
    print("\t".join([p["path"], p["sha256"], p["package"], p["version"]]))
PY

while IFS=$'\t' read -r path sha name version; do
  dest="$WORK/$(basename "$path")"
  echo "fetch $name $version"
  curl -fsSL --retry 3 "$BASE/$path" -o "$dest"
  printf '%s  %s\n' "$sha" "$dest" | sha256sum -c -
  dpkg-deb -x "$dest" "$PREFIX/gcc14"
done < "$WORK/debs.tsv"

# libstdc++-14-dev is the compiler-side headers + static lib.  The runtime
# libstdc++.so.6 comes from the PPA's newest libstdc++6 (16.x); it is for
# bionic/glibc 2.27, hence safe on buster's 2.28.  clang still needs gcc's
# internal headers and crt objects; those come from libgcc-14-dev.
GCC_DIR="$(find "$PREFIX/gcc14/usr/lib" -type d -name 14 -path '*gcc*' | head -1 || true)"
if [ -z "$GCC_DIR" ]; then
  echo "cannot locate gcc-14 install dir under $PREFIX/gcc14/usr/lib" >&2
  find "$PREFIX/gcc14/usr/lib" -maxdepth 3 -type d | head -30 >&2
  exit 1
fi
printf 'RF_GCC_INSTALL_DIR="%s"\n' "$GCC_DIR" > "$PREFIX/env.sh"
{
  printf 'export CPLUS_INCLUDE_PATH="%s/gcc14/usr/include/c++/14:%s/gcc14/usr/include/x86_64-linux-gnu/c++/14:%s/gcc14/usr/include/aarch64-linux-gnu/c++/14${CPLUS_INCLUDE_PATH:+:$CPLUS_INCLUDE_PATH}"\n' "$PREFIX" "$PREFIX" "$PREFIX"
  printf 'export LIBRARY_PATH="%s/gcc14/usr/lib/x86_64-linux-gnu:%s/gcc14/usr/lib/aarch64-linux-gnu${LIBRARY_PATH:+:$LIBRARY_PATH}"\n' "$PREFIX" "$PREFIX"
  printf 'export LD_LIBRARY_PATH="%s/gcc14/usr/lib/x86_64-linux-gnu:%s/gcc14/usr/lib/aarch64-linux-gnu${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"\n' "$PREFIX" "$PREFIX"
} >> "$PREFIX/env.sh"
echo "gcc install dir: $GCC_DIR"

# --- 2. CMake >= 3.25 ------------------------------------------------------
if [ -x "$PREFIX/bin/cmake" ]; then
  echo "cmake already present: $("$PREFIX/bin/cmake" --version | head -1)"
else
  echo "installing CMake $CMAKE_VERSION ($CMAKE_ARCH binary)"
  curl -fsSL --retry 3 "$CMAKE_URL" -o "$WORK/cmake.tar.gz"
  # The tarball has a single top-level cmake-<ver>-linux-<arch>/ directory.
  tar -xzf "$WORK/cmake.tar.gz" -C "$PREFIX" --strip-components=1
fi
"$PREFIX/bin/cmake" --version | head -1
