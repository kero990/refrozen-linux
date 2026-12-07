# Linux port (work in progress)

This branch adds Linux host support to reFrozen. The macOS path is unchanged;
all host detection lives in `scripts/platform.sh` and every Apple-only behaviour
is behind an `#if defined(__APPLE__)` guard.

## Validated state

Verified on Ubuntu 26.04 (x86-64, kernel 4.4 WSL1), clang 21, CMake 4.2,
SDL3 3.4.2, on 2026-12-07:

| Step | Result |
|---|---|
| Static gate (`scripts/check_linux_port.sh`) | PASS |
| 30 runtime patches apply clean to pinned x86recomp | PASS |
| x86recomp build (runtime, lifter, SoftFloat, shaders, tests) | 70/70 built |
| Upstream C++ tests (ctest) | 21/22 passed; `guest_alloc` **timed out on WSL1 only** (see below) |
| `scripts/linux/fetch_crt.sh` | PASS — exact CRT SHA-1 verified |
| `scripts/lift.sh` on a 1.26a install | PASS — **94,560 functions, 2,827,564 instructions, 242 C++ files** (matches the author's recorded numbers) |
| Full `refrozen` link (lifted code + runtime) | PASS — 246/246 targets |
| Launch | PASS — **0 FATAL**; reaches `GameMain`, `gfx: SDL_GPU (vulkan)`, 800x600 back buffer created (see Known issues) |

ARM64 Linux is **not** yet tested on real hardware. The runtime already contains
the upstream SwARc `__linux__ && __aarch64__` fault-context branch (patch 0029),
but SDL3 3.4+, Vulkan and the same build steps still need an arm64 run.

## Building

Dependencies (Debian/Ubuntu):

```sh
sudo apt install python3 cmake ninja-build clang llvm-21-dev glslang-tools \
  glslang-dev libsdl3-dev libvulkan-dev libasound2-dev libx11-dev \
  libavformat-dev libavcodec-dev libavutil-dev libswscale-dev libstorm-dev \
  imagemagick
```

Then, from a Warcraft III 1.26a install you own:

```sh
scripts/linux/install.sh --roc <RoC installer> --tft <TFT installer> \
  --patch <War3TFT_126a_English.exe> --owner <name>
# or, with an install already prepared:
scripts/setup_tools.sh && scripts/lift.sh <install dir>
cmake -S . -B build/linux -G Ninja -DCMAKE_BUILD_TYPE=RelWithDebInfo
cmake --build build/linux
```

`platform.sh` auto-detects LLVM, compilers, StormLib and Python; override with
`LLVM_ROOT`, `CC`/`CXX`, `STORM_ROOT`, `PYTHON`, `CMAKE_PRESET`. If GitHub is
unreachable at CMake configure time, place Berkeley SoftFloat and Zydis (with
the `zycore` submodule) under `deps/softfloat` and `deps/zydis`, or point
`SOFTFLOAT_SRC` / `ZYDIS_SRC` at local clones.

On Linux the host graphics backend is **Vulkan via SDL_GPU** (the game still
uses its own OpenGL renderer, translated by the runtime). A software Vulkan
driver such as Mesa lavapipe works for verification:

```sh
VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json ./build/linux/refrozen --game <install>
```

## What changed for Linux

- `scripts/platform.sh` — shared OS/arch/dependency detection; `rf_clone_dir`
  uses reflink on Linux instead of APFS clones.
- Build scripts no longer hardcode `/opt/homebrew`; Apple `Info.plist`
  embedding is guarded by `if(APPLE)`.
- `scripts/linux/install.sh` — CLI installer replacing the Swift app/DMG path.
- Patch 0029 — aarch64 fault context backport, F11/Alt+Enter fullscreen on
  non-macOS, Apple guard on the fullscreen-spaces hint.
- Patch 0030 — the Winsock HLE uses kqueue unconditionally; on Linux this is
  now an epoll abstraction with equivalent one-shot semantics, plus
  `MSG_NOSIGNAL` for `SO_NOSIGPIPE`, a `SO_LINGER_SEC` alias and a guarded
  `sin_len` (all BSD-only constructs).
- `tests/testenv.py` + test scripts — portable compiler paths, `.so` names,
  skips for Swift/Vision/Wine/APFS-only tests.
- `.github/workflows/linux-port.yml` — static gate on x86-64 and arm64 runners.

## Known issues

- **Runtime data sensitivity — resolved.** The pinned symbols were produced
  from the author's exact 1.26a install, including its `msvcr80.dll`. A locally
  assembled install with another 8.0.50727 build (e.g. the ones in WinSxS)
  lifts successfully but traps in `memcpy` on jump-table target `781450F8`:
  the pin's Ghidra map expects a table at `78145095`, but that build has a
  different table at `78145034`. This is a data/symbol mismatch, not a
  Linux-specific fault. The required CRT is the freely redistributable
  **VC++ 2005 SP1 CRT, 8.0.50727.762 (x86), SHA-1
  `9fd3a7f0522d36c2bf0e64fc510c6eea3603b564`** (MD5
  `e4fece18310e23b1d8fee993e35e7a6f`). `scripts/linux/fetch_crt.sh` verifies or
  downloads it; `install.sh` runs it automatically. With the correct file the
  lift produces exactly the author's numbers — 94,560 functions /
  2,827,564 instructions / 242 generated files.
- **`guest_alloc` test timeout on WSL1.** The test exercises a 4 GiB guest
  arena; the WSL1 memory-translation layer makes the repeated large mappings
  exceed ctest's 300 s limit. The same test should be re-run on a native Linux
  kernel before treating it as a regression.
- **Case-sensitive filesystems.** Installers ship `Game.dll` / `War3.exe`;
  `scripts/lift.sh` now resolves the pinned lowercase names case-insensitively.
- **Rendering parity is unverified.** reFrozen tuned texel precision, fog and
  anisotropy against Metal. The Vulkan path builds, but visual comparison
  against macOS screenshots is still outstanding.
- **Startup dialog blocks the menu in Xvfb.** With the correct CRT the guest
  reaches `GameMain`, initialises SDL_GPU/Vulkan and shows one game-own
  `MessageBoxA` ("Warcraft III: ... Windows?"), then waits for a click. In the
  WSL1 Xvfb session SDL's message box is a separate surface: `import -window
  root` captures only black and `xdotool key Return` does not reach it. On a
  real display this is a single click; M3's menu has not been visually confirmed
  here. `REFROZEN_BACKGROUND=1` auto-answers the dialog but skips window
  creation and trips a separate gfx fault in this build, so it is not a
  substitute for the interactive run.
- M4–M7 (offline DotA, LAN, packaging, regression gate) are not validated on
  Linux.
