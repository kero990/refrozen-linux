# 源码包：一条命令编译，不带任何游戏资源

GitHub 上的 reFrozen 仓库只带**重编译器 + 补丁 + 脚本**。真正跑起来的游戏代码（lifted C++，约 242 个源文件、2,827,556 条指令）是构建时在玩家自己的 1.26a 二进制上生成的，属于衍生代码，**不入库**。

有些场景没有 Windows 二进制、没有 Ghidra、也不方便联网，但需要直接产出可执行文件，于是提供「源码包」：一个 `tar.xz`，解包后 `cmake` 就能编译出 `refrozen`，不需要 `scripts/setup_tools.sh`，不需要 `scripts/lift.sh`，不需要网络。

## 包里有什么

| 路径 | 内容 | 仓库里是否有 |
| --- | --- | --- |
| 仓库源码 | 该提交的完整源码树 | 有 |
| `game/generated/war3/*.cpp` | lifted 出的游戏/运行时 C++（242 个文件） | 无（`.gitignore`） |
| `tools/x86recomp/` | 固定上游提交 + `patches/x86recomp/0001..0038` 的工具链源码 | 无（`setup_tools.sh` 拉取） |
| `deps/softfloat`、`deps/zydis` | configure 期不再联网的 FetchContent 源 | 无 |
| `BUILDINFO.txt` | 提交号、工具链提交、lift 统计、生成时间 | — |
| `SHA256SUMS` | 包内每个文件的校验和 | — |

包内**没有**：`war3.exe`、`Game.dll`、`Storm.dll`、`msvcr80.dll`、`*.mpq`、CRT 运行库、任何贴图/音频/地图。打包脚本会在压缩前扫描暂存树，命中即中止。

## 编译

系统依赖与仓库文档一致（Debian/Ubuntu）：

```sh
sudo apt install build-essential cmake ninja-build clang python3 glslang-tools glslang-dev \
                 libsdl3-dev libavformat-dev libavcodec-dev libavutil-dev libswscale-dev \
                 libvulkan-dev libstorm-dev libasound2-dev libx11-dev
```

然后：

```sh
tar -xf refrozen-linux-src-*.tar.xz
cd refrozen-linux-src-*
cmake -S . -B build/linux -G Ninja -DCMAKE_BUILD_TYPE=RelWithDebInfo
cmake --build build/linux -j"$(nproc)"
```

产物：`build/linux/refrozen`（以及 `build/linux/x86recomp/librecomp_*.so`，运行时按 rpath 找到，不安装也能跑）。

`deps/` 存在时顶层 `CMakeLists.txt` 会把它接到 `FETCHCONTENT_SOURCE_DIR_SOFTFLOAT` / `FETCHCONTENT_SOURCE_DIR_ZYDIS`，因此**不需要联网**。若把 `deps/` 删掉，configure 会退回到从 GitHub 拉 SoftFloat 与 Zydis。

在 Debian 10 / Ubuntu 18.04 这类老平台上，包里的补丁 0033–0038 已经把已知的坑堵上了：LLVM demangler 自动探测（不再写死 `/usr/lib/llvm/22`）、FFmpeg 5.0 及更早的 `AVFrame` 声道数、glibc ≤ 2.33 的 `libdl` 与 `libpthread`。仍然需要自己准备的只有 **glslang**（Debian 10 自带的是 7.x，既没有 CMake 包配置也缺 `ResourceLimits.h`），用 vcpkg 或新版本自编后经 `-DCMAKE_PREFIX_PATH` / `-Dglslang_DIR` 指进来即可。

## 运行

游戏数据由使用者自备，指向自己的 1.26a 安装目录：

```sh
./build/linux/refrozen --game /path/to/Warcraft\ III
```

包内 lifted 代码是在**打过语言检测补丁**的 `Game.dll` 上生成的（`6F0076FD jmp`），所以无论中文版还是英文版安装都能直接进主菜单，不需要再对自己的 DLL 打补丁。想换成未打补丁的原始逻辑，就在自己的安装目录上跑 `scripts/lift.sh` 重新生成（那一步需要二进制，源码包里没有）。

## 与公开仓库的关系

- 公开仓库按设计**不含** lifted 代码，也不含游戏资源；玩家 `scripts/lift.sh` 自己生成。
- 源码包是同一份源码 + lifted 产出 + 工具链的封装，差别只是「省掉 lift 和联网」。
- 因此源码包**不适合**作为 GitHub 发布物；需要公开的是仓库本身。

## 版权与分发

lifted 代码是 Warcraft III 1.26a 二进制的反编译衍生物，版权仍属原权利人。源码包仅供**自用、研究、私下传递**，不要上传到 GitHub、网盘、论坛或任何公开位置；公开仓库里也绝不能出现 `game/generated/`。

包内不含任何游戏数据文件，运行需要自备正版安装。

## 自己重新打包

在准备好「仓库 + `game/generated/war3` + `tools/x86recomp` + `deps/`」的机器上：

```sh
scripts/release/make_source_bundle.sh              # 输出 dist/refrozen-linux-src-<版本>-<提交>-<日期>.tar.xz
scripts/release/make_source_bundle.sh --no-deps    # 不塞离线依赖，包更小但 configure 要联网
scripts/release/make_source_bundle.sh --no-compress # 只留目录，便于检查
```

脚本按 `git archive HEAD` 取源码（不看工作区），工具链与 lifted 目录可以用 `--tools` / `--generated` 指到别处；工作区有未提交改动时默认拒绝，`--allow-dirty` 可跳过。

## 验证记录

在本机（WSL1 / Ubuntu，x86-64，clang 21，CMake 4.2，Ninja）按上面的命令跑过一次完整验证：

- 包 `refrozen-linux-src-0.2.1-*.tar.xz`，33 MB，2,650 个文件（242 个 lifted `.cpp` + 工具链 + 离线依赖 + 仓库源码）；
- 解包到空目录后 `sha256sum -c SHA256SUMS` 全部匹配，`find` 查不到 `*.mpq` / `*.exe` / `*.dll`；
- `deps/` 生效，configure 没有访问网络；`cmake --build` 全量成功（714 个目标，约 10 分钟），产出 `build/linux/refrozen`（126 MB）；
- Xvfb 里 `--game <1.26a 安装目录>` 启动到主菜单：版本 1.26.0.6401、中文界面正常；没有音频设备时只弹一次「不能初始化声音设备，声音将被取消」，点确定后继续（补丁 0031 的预期行为）；
- 点「局域网游戏」进入局域网界面（玩家名字、游戏列表、加载/创建/加入/取消）——正是 arm64 上点这一项会 SIGBUS 的那条路径，包里已含 0037，日志出现 2 行 `unaligned atomic on guest memory`（走了串行化），0 FATAL；
- `-loadfile "Maps\Download\harrow.w3m"` 直接进图：单位、金矿、小地图、中文 HUD 全部渲染并持续跑帧，0 FATAL。
