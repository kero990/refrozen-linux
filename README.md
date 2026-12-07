# reFrozen

Native recompilation of Warcraft III: The Frozen Throne (1.26a) for Apple Silicon, so that
*DotA Allstars* (v6.83) plays on macOS without Wine or a VM.

> [!IMPORTANT]
> **reFrozen is an unofficial fan project. It is not affiliated with, endorsed by or sponsored
> by Blizzard Entertainment, Inc.** *Warcraft* and *The Frozen Throne* are trademarks of
> Blizzard Entertainment, Inc. and are used here only to describe the game. *DotA Allstars* is
> a community map by its respective authors.
>
> **No game files are included or distributed.** You need your own legally obtained copy of
> Warcraft III: Reign of Chaos and The Frozen Throne. The repository contains no game code,
> assets, maps or executables. It does contain metadata from analysing the game's executables:
> function and jump-table addresses with auto-generated names (`config/symbols/`), lifter
> manifests (`config/*.manifest`) and the names of the system functions the game imports.
> Recompiled code is generated on your Mac from your own copy and is never committed. Please
> don't ask for, or share, game files.

## Status

**[reFrozen 0.2.1](https://github.com/retronative/refrozen/releases/tag/v0.2.1) is available** for Apple silicon Macs (macOS 14 or
later). It installs Warcraft III 1.26a from your own installers, builds the game for your Mac, and
plays offline custom games, including full DotA matches with computer players, with audio, Retina
displays and borderless fullscreen (Ctrl+Cmd+F). Since 0.2.0: LAN games between Macs (hosting,
finding and joining games, lobby and chat, custom map download); 0.2.1 guards against the
intermittent crash in long AI matches. To install it, follow
[Getting started](docs/getting-started.md); the [release notes](https://github.com/retronative/refrozen/releases/tag/v0.2.1) list its
known issues. Private servers, iCCup and Battle.net are not part of it.

Changes by release are in [CHANGELOG.md](CHANGELOG.md). The public status of each milestone is in [docs/status.md](docs/status.md). Milestones and their
gates are in [reference/ROADMAP.md](reference/ROADMAP.md), the release's gates in
[reference/RELEASE_PLAN.md](reference/RELEASE_PLAN.md), and open questions in
[reference/FEASIBILITY.md](reference/FEASIBILITY.md).

## Approach

reFrozen statically recompiles the game's executable code for arm64 and runs it on a native
runtime that reimplements the platform it was written for. Here the guest is **x86 Win32**
(`war3.exe` + `Game.dll` 1.26a and their DLLs), so the runtime replaces Win32, Direct3D 8/9,
DirectSound and Storm. The release ships only reFrozen's own tools (the recompiler, the runtime and
the native installer): the game is installed and recompiled on your Mac, from your own copy. See
[How it works](docs/how-it-works.md).

## Linux

Linux 版在 x86-64 与 arm64 上**原生编译**，不需要 Wine，也不做交叉编译：安装器用
你自己的 1.26a 副本，重编译器把它的代码提升成 C++，最终链接到 SDL3 的 Vulkan
后端。中文版 1.26a 需要额外一步——游戏启动时会比对系统语言 ID（`0x804` /
`0x1004` / `0xC04`），在非中文区域上会弹框并在应答后退出；安装器会在 lift
之前自动对 `Game.dll` 打好这个补丁（自动备份，可还原）。

依赖、精确的 VC++ 2005 CRT 要求、验收脚本与已知限制，见
[`docs/linux-port.md`](docs/linux-port.md)。安装目录里文件名的**大小写与空格**
都不影响使用（`War3.exe`、`GAME.DLL`、含空格的目录都行），详见该文档的
「安装目录与文件名大小写」一节。

不方便跑 lift 或没有网络时，可以改用「源码包」：一个 `tar.xz`，内含 lifted 出
的 C++、工具链与离线依赖，解包后 `cmake` 即可编译（仍不含任何游戏资源）。
生成方法与内容说明见 [`docs/source-bundle.md`](docs/source-bundle.md)。

```sh
sudo apt install build-essential cmake ninja-build pkg-config clang \
  libsdl3-dev libvulkan-dev vulkan-tools mesa-vulkan-drivers \
  libstorm-dev glslang-dev libavformat-dev libavcodec-dev libswscale-dev

scripts/linux/fetch_crt.sh
scripts/linux/install.sh --roc <RoC 目录> --tft <TFT 目录> \
  --patch <1.26a 补丁 exe> --owner "<你的名字>"
scripts/run_attempt.sh first-run 30        # 30 秒启动探针，看是否到达 GameMain
```

## Contributing and security

See [CONTRIBUTING.md](CONTRIBUTING.md). Report security problems privately, as described in
[SECURITY.md](SECURITY.md).

## Licence

reFrozen is free software under the GNU General Public License, version 3 or (at your option) any
later version (GPL-3.0-or-later): see [COPYING](COPYING) and [NOTICE](NOTICE). Third-party
components and their licences are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
