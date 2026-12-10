# reFrozen（Linux fork）

这是 [`retronative/refrozen`](https://github.com/retronative/refrozen) 的 Linux 移植 fork：把《魔兽争霸 III：冰封王座》1.26a 的 x86 代码**静态重编译**为原生 x86-64 / ARM64 Linux 可执行文件，无需 Wine 或虚拟机。仓库**不含任何游戏资源**；反编译在你自己的机器（或 CI）上从你合法拥有的副本生成，生成的 C++ 从不入库。

> [!IMPORTANT]
> 本 fork 与上游一样，是**非官方的玩家项目**，与暴雪娱乐没有任何关联、背书或赞助关系，也不提供任何暴雪版权文件。详见下方「免责声明」。

## 1. 简述：这是什么，与上游的关系

**项目性质**：reFrozen 是一个静态重编译器（基于 [`x86recomp`](https://github.com/JTM-rootstorm/x86recomp)）加一套原生运行时。它把 `war3.exe` / `Game.dll` 1.26a 的 x86 Win32 机器码提升（lift）成 C++，再链接到一个重新实现 Win32 / Direct3D 8/9 / DirectSound / Storm 的运行时上；图形走 SDL3 的 Vulkan 后端。本 fork 让这条链路在 **Linux** 上原生跑通，并产出可在 **glibc 2.28（Debian 10）** 上运行的绿色包。

**与上游的关系**：本仓库是上游 `retronative/refrozen` 的 fork，历史直接接在上游 `main` 之上，尽量贴近上游、不重复造轮子。所有 Linux 专属改动要么集中在 `scripts/platform.sh` 的宿主探测，要么放在 `#if defined(__linux__)` 守卫内；macOS 路径保持不变。新增/维护的说明文档一律用中文书写，上游原有 `.md` 保持原样以便同步。

**在上游基础上做的修改**（相对上游主要是平台化、测试与构建/运行修复）：

- **原生 Linux 支持**：x86-64 与 ARM64 原生编译，不交叉编译；统一的 `scripts/platform.sh`（含大小写不敏感路径解析 `resolve_case`）、`scripts/linux/install.sh` 安装器、启动器路径解析（`--game` 目录/文件名大小写与空格都能识别）。
- **低 glibc 构建链**：CI 在 `debian:10` 容器内用 clang-20 + GCC 14 的 libstdc++（解包到私有 prefix，不动系统库）编译，覆盖 glibc 2.28；CMake / SDL3 / glslang 预编译缓存。绿色包会随附工具链的 `libstdc++.so.6` / `libgcc_s.so.1`，不依赖宿主机的旧版 libstdc++。
- **x86recomp 补丁链**：在原有补丁之上新增/维护 39 个补丁（如 0033 LLVM demangler 自动探测、0034 FFmpeg 4.x 兼容、0035/0038 `libdl`/`pthread` 链接、0037 非对齐原子安全、0039 测试的 `WarnF` 桩）。
- **运行时修复**：`guest_atomic.h` 把非对齐原子走互斥量串行化，解决 ARM64 上加载地图 / 进入局域网时的 `SIGBUS`（x86 的 split-lock 语义）；中文版 1.26a 的语言检测补丁在安装时自动打；无音频设备时按 Windows 语义返回 `MMSYSERR_NODRIVER`，游戏静音继续。SDL3 静态编入时开启 ALSA / PulseAudio 后端，运行时 `dlopen libpulse.so.0`，兼容原生 PulseAudio 与 PipeWire 的 `pipewire-pulse` 兼容层（Arch / Fedora 34+ 等新系统）。
- **构建与打包**：不靠 patchelf，链接期写入 `$ORIGIN` RUNPATH；CI 用 WebDAV 提供玩家自有游戏文件、GitHub Release 提供固定哈希的 VC++ 运行库，绿色包里只有二进制；CI 改为**仅手动触发**，改文档不会触发一次昂贵的重编译。构建产物以 GitHub Release（tag `v0.2.1`，与上游版本号对齐）发布，不依赖 Actions 工件定期过期。

详细的根因、验证记录与已知限制见 [`docs/linux-port.md`](docs/linux-port.md) 与 [`docs/ci-linux.md`](docs/ci-linux.md)。

## 2. 使用方法（二进制绿色包）

从本仓库的 **GitHub Release**（[`v0.2.1`](https://github.com/kero990/refrozen-linux/releases/tag/v0.2.1)，与上游版本号对齐）下载对应架构的绿色包 `refrozen-linux-x86_64.tar.xz` / `refrozen-linux-arm64.tar.xz`（各带 `.sha256`），解压即用：

```sh
tar -xJf refrozen-linux-x86_64.tar.xz
cd refrozen-linux
./refrozen --game <你的 War3 1.26a 安装目录>
```

包内布局固定为：`refrozen`（可执行文件）在根目录，`lib/*.so` 在 `lib/` 下（运行时库 + 随附的 `libstdc++.so.6` / `libgcc_s.so.1`），RUNPATH 已写好，整体可 relocation，不需要安装到系统目录，也不需要 patchelf。校验和可用 `sha256sum -c refrozen-linux-x86_64.tar.xz.sha256` 检查。

**运行参数**

| 参数 | 作用 |
| --- | --- |
| `--game <目录>` | 指定你的 War3 1.26a 安装目录（必需；目录名/文件名大小写不敏感，含空格请加引号）。 |
| `-loadfile "Maps\Download\xxx.w3m"` | 越过主菜单直接载入地图（反斜杠是游戏内部路径，必须保留并加引号）。 |
| 其他参数 | 原样传给游戏，与 1.26a 命令行一致。 |

示例：

```sh
./refrozen --game "/path/with space/war3"
./refrozen --game ~/war3-126a -loadfile "Maps\Download\DotA.w3m"
```

**你需要自行准备的东西**（本仓库与绿色包都不含这些）：

1. **正版 Warcraft III 1.26a 游戏资源**：原版（RoC）+ 冰封王座（TFT）+ 1.26a 补丁，从你合法拥有的安装介质/账号获取。
2. **VC++ 2005 SP1 CRT 运行库** `msvcr80.dll`（8.0.50727.762，x86）。由于 lifted 代码与其符号逐字节绑定，必须用这个精确版本（SHA-1 `9fd3a7f0522d36c2bf0e64fc510c6eea3603b564`），不能用系统里其他 8.0.50727 build 顶替。从本 fork 的 Release asset 下载并放到你的**游戏安装目录**（与 `War3.exe` 同级）：

   ```
   https://github.com/kero990/refrozen-linux/releases/download/crt-8.0.50727.762/msvcr80.dll
   ```

   它是可自由再分发的运行库，不是游戏资源。下载后可校验：

   ```sh
   sha1sum msvcr80.dll   # 应为 9fd3a7f0522d36c2bf0e64fc510c6eea3603b564
   ```

图形后端为 SDL3 + Vulkan；无独立 GPU 可用 Mesa lavapipe 软件驱动：

```sh
VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json ./refrozen --game <目录>
```

音频走 SDL3 的 PulseAudio 后端，运行时加载系统的 `libpulse.so.0`：原生 PulseAudio 和 PipeWire 的 `pipewire-pulse` 兼容层都可用（Arch / Fedora 34+ / Ubuntu 22.10+ / Debian 12+ 默认走后者）。无音频设备时游戏会提示"声音将被取消"并继续，不影响进入游戏。

## 3. 从源码编译

### 需要的游戏文件与放置位置

反编译（lift）需要你自己副本里的这些模块，统一放到 `game/native-install/`（已被 `.gitignore` 排除）：

```
war3.exe   game.dll   Storm.dll   Mss32.dll   ijl15.dll
redist/miles/Mp3dec.asi   redist/miles/Mssfast.m3d   redist/miles/Msseax2.m3d
redist/miles/Mssdolby.m3d   redist/miles/Reverb3.flt
msvcr80.dll   （上面的精确 CRT，同级放入）
```

文件名大小写不敏感（`War3.exe`、`Game.dll`、`Redist/Miles/...` 都可），`lift.sh` 会按组件解析。`war3.exe` 会按 1.26a 固定哈希校验，CRT 按上面的 SHA-1 校验。中文版 1.26a 的语言检测补丁会在 lift 前自动打（自动备份，可还原）。

### 编译流程

依赖（Debian / Ubuntu 示例）：

```sh
sudo apt install python3 cmake ninja-build clang llvm-dev glslang-tools \
  glslang-dev libsdl3-dev libvulkan-dev libasound2-dev libx11-dev \
  libavformat-dev libavcodec-dev libavutil-dev libswscale-dev libstorm-dev
```

在你自己的 1.26a 安装目录上执行（工具链会自动 clone x86recomp 并应用补丁链，再从你的副本提升代码）：

```sh
scripts/linux/install.sh --roc <RoC 安装包> --tft <TFT 安装包> \
  --patch <War3TFT_126a.exe> --owner "<你的名字>"
# 或对已准备好的目录：
scripts/setup_tools.sh && scripts/lift.sh game/native-install
cmake -S . -B build/linux -G Ninja -DCMAKE_BUILD_TYPE=RelWithDebInfo
cmake --build build/linux
```

`platform.sh` 自动探测 LLVM、编译器、StormLib 与 Python，可用 `LLVM_ROOT` / `CC` / `CXX` / `STORM_ROOT` / `PYTHON` 覆盖。无法联网取 Berkeley SoftFloat / Zydis 时，可用离线源码包（见 [`docs/source-bundle.md`](docs/source-bundle.md)）或把它们放到 `deps/`。CI 的端到端步骤（WebDAV、PPA 工具链、缓存、手动触发）见 [`docs/ci-linux.md`](docs/ci-linux.md)。

### 生成的文件

- `build/linux/refrozen` —— 可执行文件（绿色包里位于根目录）。
- `build/linux/*.so` —— 运行时共享库（绿色包里位于 `lib/`），如 `librecomp_runtime`、`librecomp_audio`、`librecomp_gfx` 等。
- `build/linux/tests/*` —— 上游与移植的测试程序。
- 打包：`scripts/ci/package_tar.sh build/linux <输出>.tar.xz` 生成绿色包并附 `.sha256`。

## 4. 免责声明

本项目（上游及本 fork）是**非官方的玩家技术项目**，与暴雪娱乐（Blizzard Entertainment）**没有任何关系，未获其授权、背书或赞助**。`Warcraft`、`Warcraft III`、`Reign of Chaos`、`The Frozen Throne` 等是暴雪娱乐的商标或注册商标，`DotA` / `DotA Allstars` 为各自社区作者的地图；此处仅为描述所支持的游戏而引用，权利归各自所有者。

**本项目不提供、不分发任何暴雪版权文件**：不含游戏本体、安装包、可执行文件或 DLL（唯一的 `msvcr80.dll` 是可自由再分发的 VC++ 运行库，非游戏文件）、不含游戏美术/音频/地图、不含 CD Key 或战网组件，也不含原始或重编译的游戏代码。重编译产物由使用者从**自己合法拥有**的 1.26a 副本在本机生成，从不随仓库分发。请自行确保你拥有使用游戏副本的合法权利，不要索取或分享游戏文件。

本仓库的软件按 [GPL-3.0-or-later](COPYING) 开源；第三方组件及其许可证见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。本页内容不构成法律意见。

---

<details>
<summary>以下为上游 retronative/refrozen 的原始说明（保持原文，便于同步）</summary>

# reFrozen (upstream)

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

</details>
