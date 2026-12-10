# reFrozen-Linux（Linux 移植版）

把《魔兽争霸 III：冰封王座》1.26a 的 x86 代码静态重编译为原生 x86-64 / ARM64 Linux 可执行文件，无需 Wine 或虚拟机。仓库不含任何游戏资源，你需要自行提供合法的游戏副本，从源码编译也一样需要。

上游项目 [`retronative/refrozen`](https://github.com/retronative/refrozen) 已经完成了绝大部分游戏反编译工作，本项目只是在上游基础上做了Linux的适配，将图形栈迁移到vulkan，并跑通在Linux x86_64和arm64下的完整编译。
  
为了适配统信UOS等较旧的系统，采用了一些特殊编译方式，release目前支持在GLIBC=2.28下正常运行。

### 本项目完全使用AI修改上游项目。

## 使用方法

### 下载与解压

本仓库目前采用绿色化打包，请下载符合架构的 [Release](https://github.com/kero990/refrozen-linux/releases)解压到任何目录运行即可，无需安装到系统目录：

- `refrozen-linux-x86_64.tar.xz` / `.sha256`
- `refrozen-linux-arm64.tar.xz` / `.sha256`

```sh
tar -xJf refrozen-linux-x86_64.tar.xz
cd refrozen-linux
./refrozen --game <你的 War3 1.26a 安装目录>
```

### 运行参数

| 参数                                  | 作用                                            |
| ----------------------------------- | --------------------------------------------- |
| `--game <目录>`                       | 指定 War3 1.26a 安装目录（必需；目录名与文件名大小写不敏感，含空格请加引号）。 |
| `-loadfile "Maps\Download\xxx.w3m"` | 越过主菜单直接载入地图。反斜杠是游戏内部路径，必须保留并加引号。              |
| 其他参数                                | 原样传给游戏，与 1.26a 命令行一致。                         |

示例：

```sh
./refrozen --game "/path/with space/war3"
./refrozen --game ~/war3-126a -loadfile "Maps\Download\DotA.w3m"
```

### 需要自行准备的游戏资源

本仓库与绿色包都**不含**下列文件，需要你自己合法拥有：

1. **Warcraft III 1.26a 游戏资源**：原版（RoC）+ 冰封王座（TFT）+ 1.26a 补丁，从你合法持有的安装介质或账号获取。
2. **VC++ 2005 SP1 CRT 运行库 `msvcr80.dll`**（8.0.50727.762，x86）。由于上游仓库使用了这个精确版本的dll，本仓库沿用此设定，游戏必须用这个精确版本（SHA-1 `9fd3a7f0522d36c2bf0e64fc510c6eea3603b564`）才能运行，其他版本dll无法使用。可自行寻找或从本仓库的 Release asset 下载，**放到游戏安装目录**（与 `War3.exe` 同级）：
   ```
   https://github.com/kero990/refrozen-linux/releases/download/crt-8.0.50727.762/msvcr80.dll
   ```
   它是可自由再分发的运行库，不是游戏资源。下载后可校验：
   ```sh
   sha1sum msvcr80.dll   # 应为 9fd3a7f0522d36c2bf0e64fc510c6eea3603b564
   ```

## 3. 从源码编译

### 需要的游戏文件与放置位置

反编译需要你自己的《魔兽争霸 III：冰封王座》1.26a游戏副本，将下面的文件拷贝到仓库 `game/native-install/`：

```
war3.exe   game.dll   Storm.dll   Mss32.dll   ijl15.dll
redist/miles/Mp3dec.asi   redist/miles/Mssfast.m3d   redist/miles/Msseax2.m3d
redist/miles/Mssdolby.m3d   redist/miles/Reverb3.flt
msvcr80.dll   （上面那份精确 CRT，同级放入）
```

文件名大小写不敏感（`War3.exe`、`Game.dll`、`Redist/Miles/...` 都能识别），`lift.sh` 会按组件解析。`war3.exe` 会按 1.26a 固定哈希校验，CRT 按上面的 SHA-1 校验。中文版 1.26a 的语言检测补丁会在 lift 前自动打上。

### 编译流程

以 Debian / Ubuntu 为例，先安装依赖：

```sh
sudo apt install python3 cmake ninja-build clang llvm-dev glslang-tools \
  glslang-dev libsdl3-dev libvulkan-dev libasound2-dev libpulse-dev libx11-dev \
  libavformat-dev libavcodec-dev libavutil-dev libswscale-dev libstorm-dev
```

然后在你自己的 1.26a 安装目录上执行。工具链会自动 clone x86recomp、应用补丁链，再从你的副本提升代码：

```sh
scripts/linux/install.sh --roc <RoC 安装包> --tft <TFT 安装包> \
  --patch <War3TFT_126a.exe> --owner "<你的名字>"
```

如已将上述文件拷贝到指定路径，也可直接：

```sh
scripts/setup_tools.sh && scripts/lift.sh game/native-install
cmake -S . -B build/linux -G Ninja -DCMAKE_BUILD_TYPE=RelWithDebInfo
cmake --build build/linux
```

`platform.sh` 会自动探测 LLVM、编译器、StormLib 与 Python，可用 `LLVM_ROOT` / `CC` / `CXX` / `STORM_ROOT` / `PYTHON` 覆盖。无法联网获取 Berkeley SoftFloat / Zydis 时，可把它们放进 `deps/` 使用本地源码。

### 生成的文件

- `build/linux/refrozen` —— 可执行文件（绿色包里位于根目录）。
- `build/linux/*.so` —— 运行时共享库（绿色包里位于 `lib/`），如 `librecomp_runtime`、`librecomp_audio`、`librecomp_gfx` 等。
- `build/linux/tests/*` —— 测试程序。
- 打包：`scripts/ci/package_tar.sh build/linux <输出>.tar.xz` 生成绿色包并附 `.sha256`。

## 4. 免责声明

本项目（含上游与本次 fork）是**非官方的玩家技术项目**，与暴雪娱乐（Blizzard Entertainment）**没有任何关系，未获其授权、背书或赞助**。`Warcraft`、`Warcraft III`、`Reign of Chaos`、`The Frozen Throne` 等是暴雪娱乐的商标或注册商标；`DotA` / `DotA Allstars` 为各自社区作者的地图。此处仅为描述所支持的游戏而引用，权利归各自所有者。

**本项目不提供、不分发任何暴雪版权文件**：不含游戏本体、安装包、可执行文件或 DLL，不含游戏美术/音频/地图，不含 CD Key 或战网组件，也不含原始或重编译的游戏代码。重编译产物由使用者从自己合法拥有的 1.26a 副本在本机生成，从不随仓库分发。唯一的 `msvcr80.dll` 是可自由再分发的 VC++ 2005 SP1 运行库，不是游戏文件。请自行确保你拥有使用该游戏副本的合法权利，不要索取或分享游戏文件。

本仓库的软件按 [GPL-3.0-or-later](COPYING) 开源；第三方组件及其许可证见 [THIRD\_PARTY\_NOTICES.md](THIRD_PARTY_NOTICES.md)。本页内容不构成法律意见。
