# Linux 移植（进行中）

本分支为 reFrozen 增加 Linux 宿主支持。macOS 路径保持不变：所有宿主探测集中在
`scripts/platform.sh`，所有仅 Apple 可用的行为都放在 `#if defined(__APPLE__)`
守卫内。

本文档以及本次移植新增的说明性内容均使用中文书写。

## 分工约定

- 非交互环节（依赖检查、补丁应用、编译、静态门禁、lift、启动探针、
  日志收集）由自动化脚本完成，我负责执行与诊断。
- 需要图形交互的环节（弹窗点击、主菜单目视、画面比对、游戏内操作）
  由你在实际显示器上完成。Xvfb / 无头环境下 SDL 消息框是独立 surface，
  无法用 `xdotool` 或截屏工具可靠操作，因此这部分不以自动化结果为准。
- 每次需要你介入时，我会给出明确的命令、预期现象和需要反馈的信息；
  你只需按步骤操作并把截图或现象发回即可。

## 已验证状态

2026-12-07 在 Ubuntu 26.04（x86-64，内核 4.4 WSL1）、clang 21、CMake 4.2、
SDL3 3.4.2 上验证：

| 步骤 | 结果 |
|---|---|
| 静态门禁（`scripts/check_linux_port.sh`） | 通过 |
| 31 个运行时补丁干净应用到固定版本 x86recomp | 通过（现为 37 个） |
| x86recomp 工具链构建（运行时、lifter、SoftFloat、着色器、测试） | 70/70 成功 |
| 上游 C++ 测试（ctest） | 21/22 通过；`guest_alloc` **仅在 WSL1 上超时**（见下文） |
| `scripts/linux/fetch_crt.sh` | 通过 —— 已校验精确 CRT 的 SHA-1 |
| `scripts/lift.sh`（针对 1.26a 安装） | 通过 —— **94,560 个函数、2,827,564 条指令、242 个 C++ 文件**（与作者记录的数字一致）；打语言检测补丁后为 **2,827,556 条**（少 8 条，见下） |
| 完整 `refrozen` 链接（提升后的代码 + 运行时） | 通过 —— 246/246 个目标 |
| 启动 | 通过 —— **0 个 FATAL**；到达 `GameMain`、`gfx: SDL_GPU (vulkan)`，创建 800x600 后台缓冲 |
| **M3 主菜单（中文版 1.26a）** | **通过** —— 打语言检测补丁后进入主菜单（版本 1.26.0.6401），3D 背景动画、全部按钮、中文文本正常；无音频时弹出"不能初始化声音设备"提示，点"确定"后继续 |
| **M3 验收 `scripts/m3_accept.sh 3 60`** | **3/3 通过** —— 每次启动 0 FATAL、无 watchdog 报告、到点仍存活、存下渲染帧；帧内容为完整主菜单、无提示框遮挡 |
| **M4 菜单交互与渲染** | **3/3 通过** —— 主菜单 → 新建档案 → 单人 → 自定义游戏 → Download → 选中 DotA → 取消 → 选项 → 图像 → 焦点移出/移入 → 最小化/还原 → 退出；每次 14 张截图全存、退出码 0、0 FATAL、无 watchdog，截图逐张目视核对界面到达正确。配置见"已知问题：帧率与验收时序"。<br>遗留一处渲染缺陷：图像选项面板的解析度显示为 `8CCxÉCCx16`（应为 `800x600x16`），三次运行稳定复现，见下 |
| **x86 上直接载入地图** | **通过** —— `refrozen --game <install> -loadfile "Maps\Download\harrow.w3m"` 越过菜单直接进图：单位、金矿、小地图、中文 HUD 全部渲染并持续跑帧。日志出现 `unaligned atomic on guest memory at 0x...0356`，正是崩溃报告里的 `0F360356`，说明补丁 0037 的串行化路径被真实走到（本次运行共 2 次，其余原子操作全走无锁快路径） |
| **x86 上点进局域网游戏** | **通过** —— 主菜单 → 局域网游戏：玩家名字、游戏列表、"加载游戏/创建游戏/加入游戏/取消"全部就位。日志出现同一处未对齐原子（`eax` 与 `ecx` 相差 `0x2C2`、故障地址尾数 `0356`，与地图加载那次完全一致），确认 arm64 上"点局域网即崩"和"点开始游戏即崩"是同一个访存点；全程只出现这一个地址，说明局域网界面没有第二个未对齐站点 |

ARM64 Linux 尚未在实机上验证。运行时已包含上游 SwARc 的
`__linux__ && __aarch64__` 错误上下文分支（补丁 0029），但仍需在 arm64 机器上
按相同步骤跑通 SDL3 3.4+、Vulkan 和完整构建。

## 构建

### 安装目录与文件名大小写

Windows 的文件名不区分大小写，安装包里的名字也就随发行版怎么写：`War3.exe`、
`Game.dll`、`War3.mpq` 都是常见写法。Linux 文件系统区分大小写，所以：

- 启动器（`src/main.cpp`）按 Windows 语义逐段解析 `--game` 给的路径与
  `war3.exe`，目录名或文件名大小写不对也能找到；找到后把**实际文件名**交给
  guest，`GetCommandLine` 里看到的就是 `War3.exe` 这个名字。
- 运行时（`hle::HostPath`）本来就按组件做大小写不敏感解析，`war3.mpq` 与
  `War3.mpq` 都能命中。
- 脚本层用 `scripts/platform.sh` 里的 `resolve_case`：`lift.sh` 与
  `install.sh` 都经它定位 `war3.exe` / `Game.dll`，所以 `install.sh` 不会再
  因为 `GAME.DLL` 这种写法而静默跳过语言检测补丁。

目录**含空格**没有问题：guest 侧的安装路径固定是
`C:\Program Files\Warcraft III`（本就带空格），命令行给 `argv[0]` 加了引号，
宿主侧的路径只做字符串拼接、不经过 shell。唯一要小心的是自己在 shell 里传参
时要加引号（`--game "/path/with space/war3"`），否则被截断的是 shell 而不是
reFrozen。

依赖（Debian/Ubuntu）：

```sh
sudo apt install python3 cmake ninja-build clang llvm-21-dev glslang-tools \
  glslang-dev libsdl3-dev libvulkan-dev libasound2-dev libx11-dev \
  libavformat-dev libavcodec-dev libavutil-dev libswscale-dev libstorm-dev \
  imagemagick
```

然后，在你自己拥有的 Warcraft III 1.26a 安装目录上执行：

```sh
scripts/linux/install.sh --roc <RoC 安装包> --tft <TFT 安装包> \
  --patch <War3TFT_126a_English.exe> --owner <所有者名称>
# 或者，对已经准备好的安装目录：
scripts/setup_tools.sh && scripts/lift.sh <安装目录>
cmake -S . -B build/linux -G Ninja -DCMAKE_BUILD_TYPE=RelWithDebInfo
cmake --build build/linux
```

`platform.sh` 会自动探测 LLVM、编译器、StormLib 和 Python；可用
`LLVM_ROOT`、`CC`/`CXX`、`STORM_ROOT`、`PYTHON`、`CMAKE_PRESET` 覆盖。
如果 CMake 配置阶段无法访问 GitHub，请把 Berkeley SoftFloat 和 Zydis
（含 `zycore` 子模块）放到 `deps/softfloat`、`deps/zydis`，或者用
`SOFTFLOAT_SRC` / `ZYDIS_SRC` 指向本地克隆。

### LLVM：只为了 demangler，但路径不能猜

`dbghelp` 的 `UnDecorateSymbolName` 建在 LLVM 的 Microsoft demangler 上，所以
工具链需要一个带 `include/llvm/Demangle/Demangle.h` 且能链接
`llvm::microsoftDemangle` 的 LLVM。原来 `RECOMP_LLVM_ROOT` 在非 Apple 平台写死为
`/usr/lib/llvm/22`，而 Debian/Ubuntu 的布局是同级目录 `/usr/lib/llvm-21`（没有
`/usr/lib/llvm/` 这一层），直接跑 `cmake` 就会报：

```
CMake Error at tools/x86recomp/CMakeLists.txt:297 (find_library):
  Could not find RECOMP_LLVM_DEMANGLE using the following names: libLLVMDemangle.a
```

补丁 0033 改成自动探测：先看显式传入的 `RECOMP_LLVM_ROOT`，再用与编译器同版本的
`llvm-config --prefix`，最后扫 `/usr/lib/llvm-*`、`/opt/homebrew/opt/llvm*`、
`/usr/local/opt/llvm*` 等常见位置。每个候选都要真的把 `llvm::microsoftDemangle`
链接通过才接受——静态 `libLLVMDemangle.a` 优先，只提供单体 `libLLVM-<ver>.so`
的发行版会退回到共享库（该库导出同名符号，运行时按 SONAME 解析）。都找不到时
配置会列出试过的全部路径，并提示装 `llvm-<与编译器同主版本>-dev`。
`install.sh` 仍然会把 `platform.sh` 探测到的路径作为 `-DRECOMP_LLVM_ROOT` 传进去，
两条路一致。

Linux 宿主图形后端是 **通过 SDL_GPU 使用 Vulkan**（游戏仍使用自带的
OpenGL 渲染器，由运行时翻译）。验证时可以使用 Mesa lavapipe 这类软件
Vulkan 驱动：

```sh
VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json ./build/linux/refrozen --game <安装目录>
```

## Linux 侧改动

- `scripts/platform.sh` —— 统一的操作系统/架构/依赖探测；`rf_clone_dir`
  在 Linux 上使用 reflink 而非 APFS 克隆。新增 `RF_BUILD_DIR` / `RF_EXE`：
  macOS 为 `build/main`、Linux 为 `build/linux`，脚本不再各自硬编码构建路径。
- `scripts/run_attempt.sh` —— 改用 `$RF_EXE`，可执行文件缺失时给出明确报错。
- `scripts/m4_accept.sh` —— 安装源、地图目录、地图文件名可用
  `REFROZEN_M4_INSTALL` / `REFROZEN_M4_MAP_DIR` / `REFROZEN_M4_MAP` 覆盖
  （Linux 上没有 Wine oracle 安装，地图直接取自玩家目录）；新增
  `REFROZEN_M4_TIME_SCALE`，按帧率比例拉伸路径脚本的时间轴。
- `scripts/m6_accept.sh` —— 进程查找改用 `$RF_EXE`。
- 构建脚本不再硬编码 `/opt/homebrew`；Apple `Info.plist` 的嵌入由
  `if(APPLE)` 守卫。
- `scripts/linux/install.sh` —— 替代 Swift app/DMG 路径的命令行安装器。
- 补丁 0029 —— 回填 aarch64 错误上下文；非 macOS 增加 F11/Alt+Enter
  全屏；全屏 spaces 提示加 Apple 守卫。
- 补丁 0030 —— Winsock HLE 原本无条件使用 kqueue；Linux 上改为等价
  单次触发语义的 epoll 抽象，并将 `SO_NOSIGPIPE` 改为 `MSG_NOSIGNAL`、
  加入 `SO_LINGER_SEC` 别名、为 BSD 专用的 `sin_len` 加守卫。
- 补丁 0031 —— `waveOutOpen` 在无音频设备时不再 FATAL，改为按 Windows
  语义返回 `MMSYSERR_NODRIVER`，让 Miles 静音运行、游戏继续。
- 补丁 0032 —— 实现 `EncodePointer` / `DecodePointer`。二者是 `/GS` 的
  cookie 辅助函数，由 CRT 在启动时用 `GetProcAddress` 动态解析；原先两者
  都返回 NULL 并各打一条警告（约 120 行），把启动日志刷长。现以固定 XOR
  实现配对编解码，实测警告归零、启动日志由 130+ 行降到 16 行。
- 补丁 0034 —— 兼容 FFmpeg 5.1 之前没有 `AVFrame::ch_layout` 的版本。
  Debian 10 自带 FFmpeg 4.1（libavutil 56），`ch_layout` 是 5.1
  （libavutil 57.28.100）才有的字段，4.x 与 5.0 上帧的声道数在
  `AVFrame::channels`。运行时只有 3 处用到它、且都只是"取声道数"，
  于是加 `src/runtime/audio/av_compat.h`，用 `RF_FRAME_CHANNELS(f)` 按
  版本切换；门限必须带 minor —— FFmpeg 5.0 也是 libavutil 57 但没有
  `ch_layout`，只判 major 会掉进另一个编译错误。
- 补丁 0035 —— `recomp_runtime` 显式链接 `${CMAKE_DL_LIBS}`。`dladdr` 在
  glibc < 2.34 上住在 `libdl.so.2`，2.34 起才并入 libc；而链接命令行带
  `-Wl,--no-undefined`，所以每个 `.so` 都得自己解析干净。在 glibc 2.39 的
  机器上编得出来、到 Debian 10（glibc 2.28）就报 `undefined symbol: dladdr`。
- 补丁 0036 —— 崩溃报告里写明 fault code（`BUS_ADRALN` / `SEGV_MAPERR`
  等）。arm64 上 SIGBUS 基本只有"未对齐访存"和"设备/文件映射越界"两种来源，
  二者的修法完全不同，原来只写 `SIGBUS` + 地址，分不清。
- 补丁 0037 —— guest 内存上的原子操作改为对齐安全（`src/runtime/guest_atomic.h`）。
  x86 允许任意地址上的 `lock` 前缀操作（split lock，慢但正确），Windows 因此
  允许 `CRITICAL_SECTION` 落在 4 字节非对齐的偏移上；War3 正是如此：地图加载
  时 `EnterCriticalSection` 拿到 `cs = 0F360352`，`LockCount` 在 `0F360356`
  （2 mod 4）。ARMv8 的独占监视器（`LDXR`/`STXR`）与 LSE 原子指令
  （`LDADD`/`CAS`）要求自然对齐，未对齐即对齐故障，内核报
  `SIGBUS/BUS_ADRALN`；clang 的 `-moutline-atomics` 把它变成对
  `__aarch64_ldadd4_acq_rel` 的调用，崩溃栈里就是这一帧。现在所有 RMW 走
  `ga::` ：对齐地址保留无锁快路径，未对齐地址在一个进程级互斥量上串行化、
  用 `memcpy` 搬（普通 `LDR`/`STR` 支持非对齐），语义等价于 x86 的 split lock。
  三处调用点是临界区、`Interlocked*` 与 `lift::CasSeen`（后者覆盖全部 lifted
  的 `lock cmpxchg`，**不需要重新 lift**）。
- 补丁 0038 —— 每个目标都链接线程库。glibc ≤ 2.33 上 `pthread_*` 还在
  `libpthread.so.0`，而所有 `.so` 都带 `-Wl,--no-undefined`；此前只有
  `recomp_runtime` 链了 `Threads::Threads`，实测 `recomp_audio`/`_gfx`/
  `_bink`/`_dsound`/`_mss32`/`_dinput8`/`_opengl`/`_xinput` 八个库都引用了
  `pthread_*`，在 Debian 10 上会逐个报未定义符号。改成 `x86recomp` 目录级
  `link_libraries(Threads::Threads)`（新目标自动继承）；顶层 `refrozen`
  也显式链接——共享库的依赖不会被用来解析 EXE 自己的未定义符号，而 lifted
  代码经 `guest_atomic.h` 用到了互斥量。glibc ≥ 2.34 上该目标展开为空，
  不产生任何额外参数。
- `scripts/linux/patch_gamedll.py` —— 中文版语言检测补丁（扫描/打补丁/
  还原，自动备份），由 `install.sh` 在 lift 前调用。
- `scripts/lift.sh` —— lift 之前校验玩家 `war3.exe` 的 SHA-256。`config/symbols`
  里的地址按 1.26a (build 1.26.0.6401) 固定，其他版本或 patch 等级 lift 出的
  代码能编译，但会在错误地址上执行（表现为几分钟后崩溃，很难定位）；不匹配时
  打印期望/实际哈希并以 3 退出，`RF_SKIP_VERSION_CHECK=1` 可强制继续。
  校验只针对 `war3.exe`（语言补丁不动它，中英文版都是同一个文件）。
  顺带发现：上游 `reference/FEASIBILITY.md` 的 oracle 表把 `war3.exe` 的
  SHA-256 **抄漏了一位**（只有 63 个十六进制字符），实际值是
  `28173101fcbeb4cdcac0f83e0e724aa444209b479a2ac1c1784e0d4310889909`；
  同表的 `game.dll` 指纹经核对是正确的。
- `tests/testenv.py` 与测试脚本 —— 可移植的编译器路径、`.so` 扩展名、
  跳过 Swift/Vision/Wine/APFS 专用测试。
- `.github/workflows/linux-port.yml` —— x86-64 与 arm64 runner 上的静态门禁。

## 已知问题

- **arm64：lifted 代码里内联的 `lock` 指令仍是未对齐敏感的。** 补丁 0037 覆盖了
  运行时的全部原子操作与 `lift::CasSeen`（`lock cmpxchg` / `cmpxchg8b`），但
  `lock add`/`lock inc` 这类被 lifter 展开成内联 `__atomic_load_n` +
  `__atomic_compare_exchange_n` 循环，直接写在 `gen_*.cpp` 里（目前出现在
  `gen_004`、`gen_game_153` 以及 mss32/ijl15/msvcr80 的那几个模块）。若某个
  这样的指令打在非对齐地址上，arm64 仍会 `SIGBUS/BUS_ADRALN`。修法是把 lifter
  的发射改成调用 `ga::` 助手，代价是**必须重新 lift**（242 个文件），所以先不动；
  真遇到时崩溃报告的 host 栈会落在 `war3_lifted` 而不是 `librecomp_runtime.so`
  的 HLE 函数上，很容易区分。
- **运行时数据敏感性 —— 已解决。** 固定符号来自作者那份精确的 1.26a
  安装（含其 `msvcr80.dll`）。用另一个 8.0.50727 build（例如 WinSxS 里的
  版本）自行拼装的安装可以成功 lift，但会在跳转表目标 `781450F8` 处的
  `memcpy` 中陷入：pin 的 Ghidra 映射预期 `78145095` 处有表，而该 build
  在 `78145034` 处有不同的表。这是数据/符号不匹配，不是 Linux 专有故障。
  所需的 CRT 是可自由分发的
  **VC++ 2005 SP1 CRT，8.0.50727.762（x86），SHA-1
  `9fd3a7f0522d36c2bf0e64fc510c6eea3603b564`**（MD5
  `e4fece18310e23b1d8fee993e35e7a6f`）。`scripts/linux/fetch_crt.sh`
  负责校验或下载它，`install.sh` 会自动调用。使用正确文件后，lift 结果与
  作者数字完全一致 —— 94,560 个函数 / 2,827,564 条指令 / 242 个生成文件。
- **`guest_alloc` 测试在 WSL1 上超时。** 该测试申请 4 GiB 客户机地址空间；
  WSL1 的内存转换层使反复的大块映射超过 ctest 的 300 秒限制。在原生 Linux
  内核上重跑该测试后，才能判断它是否真的是回归。
- **大小写敏感的文件系统。** 安装包提供 `Game.dll` / `War3.exe`；
  `scripts/lift.sh` 现在会以不区分大小写的方式解析固定名称。
- **渲染一致性未验证。** reFrozen 针对 Metal 调整过纹理精度、雾和各向异性。
  Vulkan 路径可以构建，但尚未与 macOS 截图做视觉比对。
- **中文版启动即退出的问题 —— 已解决。** 用正确 CRT，guest 能到达
  `GameMain`、初始化 SDL_GPU/Vulkan、创建 800x600 后台缓冲，随后弹出游戏
  自身的 `MessageBoxA`（`type=0`，MB_OK），应答后走 CRT 正常退出
  （`ExitProcess(0)`），进不到主菜单。
  根因是**中文版的语言检测**：`Game.dll` 在 `6F0076F8` 处比较
  `eax` 与 `0x804`/`0x1004`/`0xC04`（简体中文 / 新加坡中文 / 港台中文的
  语言 ID），全部不匹配时走失败分支并退出。reFrozen 运行时按 en-US 模拟
  （`GetUserDefaultLangID` 返回 `0x409`），所以中文版必然落到失败分支。
  社区通用的 1.22+ 改法有效：把该检测链第一处 `jz`（`0x74`）改成
  `jmp`（`0xEB`）。已脚本化为 `scripts/linux/patch_gamedll.py`
  （自动备份 `Game.dll.langpatch.orig`，`--restore` 可回滚），并接入
  `install.sh`，在 **lift 之前**自动执行。补丁后 M3 主菜单已实测通过
  （见下方验收记录）。

  注意 lift 数字会变化：改成无条件跳转后，紧随其后的 8 条指令
  （`0x6F0076FF`–`0x6F007718`，即另外两次语言比较）成为不可达代码，
  lifter 会把它们丢弃，于是指令数从 2,827,564 变为 **2,827,556**。函数数
  （94,560）和文件数（242）不变。这是预期结果，不是回归。

  一个关键证据：本次使用的中文版 `Game.dll` 与作者英文版**是同一个文件**。
  两者 SHA-256 都是
  `6d21bd9a0f9fbc8446f455c9e89ac994fed68174426fe608fcb9baefd4dec53c`
  （12,042,240 字节），`war3.exe` 也一致（`28173101…`，471,040 字节），
  与上游 `reference/FEASIBILITY.md` 记录的 oracle 指纹逐字节相同。可见 1.26a
  中英文差异**全部在 MPQ 资源**（`War3xLocal.mpq` 等）里，可执行代码没有区别
  ——这也解释了英文版为什么不需要这个补丁：语言检测是运行时按系统区域判断的，
  不是版本属性。
- **无音频设备时会 FATAL —— 已修复。** `waveOutOpen` 原本在 SDL 打不开
  播放设备时直接 `FatalF`；Windows 的真实语义是返回
  `MMSYSERR_NODRIVER(6)`，Miles 静音运行，游戏弹"不能初始化声音设备，
  声音将被取消"后继续。补丁 `0031-runtime-linux-audio-nodriver.patch`
  改为返回该错误码。现在无音频的 WSL 上前台运行也能进主菜单。
- **声音提示框需要点一次"确定"。** 无音频设备时游戏仍会弹自己的模态框；
  用运行时输入注入即可关闭（见"交互验收"），之后主菜单完全可用。
- **弹窗文本可能乱码。** 运行时的 `GetACP()` 返回 1252，
  `WideCharToMultiByte` 把中文宽字符转成 `?`，这是 en-US 模型的既定行为。
  仅影响显示，不影响逻辑；如需正确中文需实现代码页 936（GBK）支持。
- **帧率与验收时序。** lavapipe 软件 Vulkan 在 800x600 下只有 10–16 fps
  （median 帧间隔 60–70 ms），而作者验收用的 M1 是 178 fps（5.6 ms）。
  菜单的过渡动画按呈现帧推进，于是脚本里"隔 3 秒按键"在低帧率主机上会
  落在过渡中间被游戏丢弃：实测 `m4_accept.sh` 用原始时间轴时，`sp2` 是一张
  过渡中的空帧、`main2`/`options`/`video` 仍停在单人模式菜单（脚本只检查
  文件是否存在，因此照样报 PASS），一次运行还丢过 `unfocused` 截图——**验收
  脚本的 PASS 不等于画面正确，M4 必须逐张目视**。改用
  `REFROZEN_M4_TIME_SCALE=4` 后 14 张截图全部正确。这是主机算力差异，不是
  移植缺陷；有真实 GPU 的 Linux 上比例会小得多。
- **图像选项的解析度数字右侧被裁。** 视频设置面板里 `800x600x16` 显示为
  `8CCxECCx1E`，三次运行完全一致，是确定性缺陷。把该行像素打印成字符画后
  可以确认：`8` 的腰部收窄完整、`x`/`1` 正常，而 `0` 只剩左侧竖线与上下弧的
  起笔（成 `C` 形）、`6` 只剩左上部分（成 `E` 形）——**每个字形都是右侧被
  切掉约 2–3 列像素**，不是整字替换。字距均匀为 7 px，可见字形宽 4–5 px。
  已排除的可能：
  - 字符串生成错误：该串由 `_snprintf(buf, 0x40, "%dx%dx%d", w, h, bpp)`
    生成（`6F558CCF` / `6F337F2E` 两处调用），走 msvcr80 的真实 x86 CRT，
    整数格式化不可能产出 `C`/`E`。
  - 字体数据损坏或全角字形：同一面板的亮度值 `1.0`、主菜单版本号
    `1.26.0.6401` 里的 `0` 与 `6` 都是完整闭合环，说明该字体能正确画出这些
    字形；字距 7 px 也排除了全角（应为 14 px）假设。
  - 编码转换：`C`(0x43) 与 `E`(0x45) 相对 `0`(0x30)/`6`(0x36) 的偏移量不一致，
    且同一串里两个 `6` 一个错一个对，不符合任何单字节/GBK/UTF-16 误解码。
  因此缺陷位于**该下拉框控件特有的文本渲染**（宽度/裁切/纹理坐标），而非
  字体资源或编码。运行时只有 SDL_GPU 一套图形后端，做不了后端二分。
  下一步：等英文版 1.26a 资源到位后跑同一面板——若英文版正常，说明与
  中文版字体/UI 定义相关；若同样被裁，则是移植路径里的字形四边形宽度问题。
  不影响交互逻辑。
- M5–M7（离线完整对局、AI 长局、局域网、打包）尚未在 Linux 上验证。

## 交互验收（由你实际操作）

本机实际布局如下，务必注意：**构建产物不在 `/mnt/e` 的源码副本里，而在 WSL 原生盘**：

- 工程与构建产物：`/root/refrozen-linux`，可执行文件
  `/root/refrozen-linux/build/linux/refrozen`。`/mnt/e/temp/refrozen-linux`
  只是源码副本，没有 `build` 目录。
- 游戏数据目录：`/root/war3-126a-install`，含精确 CRT 8.0.50727.762，
  MPQ 用软链指向 `E:\单机\Warcraft III`。**不要**用
  `/mnt/e/单机/Warcraft III` 作为 `--game`：那份缺 CRT，会触发跳转表 FATAL。

启动命令：

```sh
export VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json
DISPLAY=:0 /root/refrozen-linux/build/linux/refrozen --game /root/war3-126a-install
```

本机是 WSL1，没有内置图形服务，Windows 侧也未安装 X server，**不需要也不必
安装**——参考之前 Montezuma 的成熟流程，交互验收一律用 Xvfb + `import`
全自动完成（`/root/mz/` 下留有整套脚本可作范例：`realclick.sh`、
`menu_click.sh`、`shots.sh`）。关键参数是 Xvfb 必须带 `-ac -nolisten tcp`，
否则 SDL 消息框截不到。

**关闭游戏自带的声音提示框**优先用运行时输入注入（直接投递 SDL 事件，
比 xdotool 可靠；xdotool 的窗口坐标点击不一定被游戏接收）：

```sh
cat > /tmp/rf_input.txt <<'EOF'
1.0 goto 400 373     # 把游戏光标移到“确定”
3.0 click left
5.0 key Return
EOF

Xvfb :76 -screen 0 800x600x24 -nolisten tcp -ac >/tmp/x76.log 2>&1 &
export DISPLAY=:76 VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json \
  SDL_VIDEODRIVER=x11 REFROZEN_WATCHDOG_SECS=0 \
  REFROZEN_BACKGROUND=1 REFROZEN_TEST_INPUT=/tmp/rf_input.txt
REFROZEN_SHOT_EVERY=100 REFROZEN_SHOT_DIR=/tmp/rf_shots \
  ./build/linux/refrozen --game /root/war3-126a-install >/tmp/rf.log 2>&1 &
sleep 25
import -window root /tmp/rf_menu.png     # 应为主菜单，无提示框
```

`REFROZEN_SHOT_EVERY=N` 会把每第 N 帧存成 BMP，是比截屏更可靠的证据
（来自渲染管线本身）。

注意：Xvfb 与游戏必须在**同一条 shell 命令**里启动和收尾——WSL1 会话结束时
后台进程会被清理，分多次调用会导致窗口失效（xdotool 报 BadWindow）。

### 自动化验收（M3 / M4）

M3 与 M4 已全部脚本化，不再是手点。两者都需要一个 X 显示（Xvfb 即可）和
游戏目录环境变量：

```sh
Xvfb :80 -screen 0 800x600x24 -nolisten tcp -ac >/tmp/x80.log 2>&1 &
export DISPLAY=:80 VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json \
  SDL_VIDEODRIVER=x11 REFROZEN_WATCHDOG_SECS=0 \
  REFROZEN_GAME_DIR=/root/war3-126a-install

# M3：3 次启动各 60 秒，0 FATAL、无 watchdog、到点存活、有帧
scripts/m3_accept.sh 3 60

# M4：14 步菜单路径，逐张截图落盘
REFROZEN_M4_INSTALL=/root/war3-126a-install \
REFROZEN_M4_MAP_DIR=/root/rf-maps \
REFROZEN_M4_MAP=DotA_v6.83g_LoD_CN.w3x \
REFROZEN_M4_TIME_SCALE=4 \
  scripts/m4_accept.sh 1 110
```

`REFROZEN_M4_TIME_SCALE` 必须按主机帧率调：本机只有 10–16 fps（软件
Vulkan），用 4 才稳定；有真实 GPU 的机器上可先用 1 试。判据和原因见
"已知问题：帧率与验收时序"。

**脚本 PASS 只保证"截图都存下来了"，不保证画面内容正确。** M4 必须把
`game/attempts/m4-accept-*/shots/*.bmp` 逐张看一眼，重点核对
`main2`/`options`/`video` 是否真的到了对应界面。

### 仍需人眼判断的部分

1. 渲染细节是否符合预期（雾效、纹理过滤、字形），例如"图像选项"里的
   解析度数字字形，见已知问题。
2. 进入一场自定义游戏或载入录像（M5 起步路径）；WSL1 上帧率和算力不足，
   这部分建议放到原生 Linux 机器上做。
3. ARM64 实机的构建与运行结果。

**不要**跳过语言检测补丁直接跑：中文版会弹语言提示框并在应答后退出。
如果游戏安装目录里的 `Game.dll` 是原生未打补丁的版本，可手动执行：

```sh
python3 scripts/linux/patch_gamedll.py game/native-install/Game.dll --patch
# 回滚：
python3 scripts/linux/patch_gamedll.py game/native-install/Game.dll --restore
```
