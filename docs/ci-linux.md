# Linux CI：低 glibc 二进制构建

本仓库是 `retronative/refrozen` 的 fork。CI 只做一件事：用玩家**自己提供**的
War3 1.26a 文件编出一份可在 Debian 10（glibc 2.28）上运行的绿色 tar 包。
仓库与 CI 产物都不含任何游戏资源：资源由 WebDAV 在运行时提供，用完即弃。

## 触发方式

**仅手动触发**（`workflow_dispatch`，GitHub 网页的 Actions 页点 "Run workflow"）。
刻意不绑定 `push`：改 README、文档或元数据不应触发一次昂贵的反编译 + 全量编译，
而构建又依赖 WebDAV secrets 和玩家自己的 1.26a 文件，不适合每次 push 都跑。
改完源码/补丁后如需验证，手动触发即可。

矩阵同时构建 `arm64`（`ubuntu-24.04-arm`）与 `x86_64`（`ubuntu-24.04`），
两者都在 `debian:10` 容器内**原生**编译，不交叉编译。

## 需要的仓库 secret

| Secret | 用途 |
| --- | --- |
| `WEBDAV_URL` | 玩家游戏文件所在的 WebDAV 目录（例如 `https://dav.example/refrozen`）。 |
| `WEBDAV_USER` / `WEBDAV_PASS` | 可选；WebDAV 需要 Basic 认证时填写。 |

WebDAV 目录需要包含 `scripts/lift.sh` 的 10 个模块文件（`war3.exe`、
`game.dll`、`Storm.dll`、`Mss32.dll`、`ijl15.dll`，以及
`redist/miles/` 下的 `Mp3dec.asi`/`Mssfast.m3d`/`Msseax2.m3d`/
`Mssdolby.m3d`/`Reverb3.flt`）。**大小写不敏感**：脚本会尝试几种常见写法，
包括首字母大写的 `War3.exe`/`Game.dll`/`Redist/Miles/...`，下载后统一保存为
`lift.sh` 使用的固定小写路径。`war3.exe` 会按 1.26a 的固定 SHA-256 校验。

`msvcr80.dll` 是 VC++ 2005 SP1 CRT（8.0.50727.762，x86），属于可自由再分发的
运行库、不是游戏资源，**不需要放进 WebDAV**。它作为本 fork 的 GitHub Release
asset 托管，CI 从固定公开 URL 下载（无需 token）：

```
https://github.com/kero990/refrozen-linux/releases/download/crt-8.0.50727.762/msvcr80.dll
```

这个特定 build 的符号与 lifted 代码逐字节绑定，因此 `fetch_game_files.sh`
按固定 SHA-1 `9fd3a7f0522d36c2bf0e64fc510c6eea3603b564` 校验，版本不对会立即
失败。设立 Release asset 的原因：原先的 `fetch_crt.sh` 依赖从 dll-files.com
页面正则抠取带 token 的下载直链，该站及同类 DLL 站（opendll 等）都已改为
动态发链、会过期改版，微软官方 8.0.50727.762 下载页也已下线，无法作为稳定
CI 源。fork 本项目者可设置 `CRT_URL` 指向自己托管的副本。

## 构建流程

1. **取游戏文件**：`scripts/ci/fetch_game_files.sh` 从 WebDAV 逐文件下载，
   校验 `war3.exe` 的 SHA-256，写入 `game/native-install/`（`.gitignore`）。
2. **工具链**：`scripts/ci/ppa_debs.py` 读取 `ubuntu-toolchain-r/test` 的
   `Packages.gz`，挑出每个包**最新的实包**（跳过只有几 KB 的过渡虚包）。
   `setup_toolchain.sh` 下载并用 `dpkg-deb -x` 解包到私有 prefix，
   同时下载 CMake 3.31 的官方 Linux 二进制（按架构选包，不源码编译）。
   **不执行 `dpkg -i`**，系统 glibc 与 `/usr/lib` 里的库保持不变。
3. **反编译**：打 Game.dll 语言补丁（仅中文版需要），
   `setup_tools.sh` 准备带 38 个补丁的 x86recomp，`lift.sh` 生成 lifted 代码。
4. **编译依赖并出包**：SDL3 / glslang 用同一套 clang + libstdc++ 静态编进缓存
   prefix，StormLib 直接使用 Debian 的 `libstorm-dev`（`platform.sh` 的
   系统库 fallback）；随后 configure + Ninja 全量构建。
   `package_tar.sh` 打 `refrozen-linux-<arch>.tar.xz` 并附 `.sha256`，同时把
   工具链 prefix 里的 `libstdc++.so.6` / `libgcc_s.so.1` 拷进包内 `lib/`
   （否则目标机加载的是宿主旧版 libstdc++，会报 GLIBCXX 版本不支持）。

SDL3 以 `SDL_STATIC=ON` 静态链进主二进制；音频后端需在编译期打开
`SDL_ALSA` / `SDL_PULSEAUDIO`（`*_SHARED=ON`，运行时 dlopen，不引入链接期
依赖）。CI 的 apt 列表含 `libasound2-dev` 与 `libpulse-dev`，`build_deps.sh`
会在配置后检查 `SDL_AUDIO_DRIVER_ALSA` / `SDL_AUDIO_DRIVER_PULSEAUDIO`
两个宏确实生成，缺头文件就直接失败，避免静默产出无声包。运行时加载的
`libpulse.so.0` 由原生 PulseAudio 或 PipeWire 的 `pipewire-pulse` 兼容层
提供，因此 Arch / Fedora 34+ 等新系统同样有声。

## 产物发布

矩阵两架构在 `build` job 各自出包，经短期 artifact（仅内部传递，`retention-days: 1`）
交给唯一的 `publish` job，用 `softprops/action-gh-release` 发布到 tag
**`v0.2.1`**（该 tag 从上游 fork 时继承，与上游版本号对齐；复用已有 tag，
只刷新资产与说明，不新建 tag、不触碰 CRT 的 `crt-8.0.50727.762` release）。
用户下载的是 Release 资产，而非会过期的 Actions 工件。发布 job 单独设
`concurrency` 串行化，避免并发写同一 release。

## 为什么不用 patchelf

Debian 10 的 patchelf 太老，对上百 MB 的二进制做 post-link 改写存在损坏风险。
这里在**链接阶段**直接把 RUNPATH 写进去，没有任何事后修补：

- 可执行文件（位于 tar 包根目录）：`-Wl,-rpath,$ORIGIN/lib`
- 共享库（位于 `lib/`）：`-Wl,-rpath,$ORIGIN`

`package_tar.sh` 用 `readelf -d` 校验 RUNPATH 确实存在，不存在就 fail，
而不是事后再改。tar 包内固定为 `refrozen-linux/refrozen` +
`refrozen-linux/lib/*.so` 的布局，解压即用。

## 缓存

| 缓存 | key 组成 | 失效条件 |
| --- | --- | --- |
| 工具链 prefix（gcc14 + CMake） | 架构 + PPA manifest SHA-256 + 脚本哈希 | PPA 轮换版本、脚本改动 |
| 依赖 prefix（SDL3/glslang） | 架构 + PPA manifest SHA-256 + 脚本哈希 | 工具链变化、脚本改动 |

PPA 版本是**动态发现**的：CI 不写死版本号，而是从 `Packages.gz` 拿当前
最新的实包及其 SHA-256；版本变了 manifest 哈希就变，缓存自然重建。
游戏文件不进缓存，也不进发布资产（Release 只有二进制 tar 与校验和；
短生命周期 artifact 仅作矩阵到发布 job 的内部传递）。

## 已知约束

- x86recomp 的 142 个源文件用了 24 处 `std::print`（C++23），因此必须
  GCC 14+ 的 libstdc++；不能用 buster 自带的 gcc8，也不能混用 libc++
  （会让所有依赖都得统一用 libc++ 重编）。
- `apt.llvm.org` 已停止维护 buster，但仓库目录仍在线；buster 目录里
  可用的最高版本是 **clang-20**（21/22 只有残留配置，无实际包）。
- 首次运行会下载 LLVM 20 与编译 SDL3/glslang/CMake，耗时较长；
  后续命中缓存后只有 lift + 游戏编译。
- 该 workflow 不会在 pull request 上运行（PR 拿不到 WebDAV secrets）。
