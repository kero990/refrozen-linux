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
| 30 个运行时补丁干净应用到固定版本 x86recomp | 通过 |
| x86recomp 工具链构建（运行时、lifter、SoftFloat、着色器、测试） | 70/70 成功 |
| 上游 C++ 测试（ctest） | 21/22 通过；`guest_alloc` **仅在 WSL1 上超时**（见下文） |
| `scripts/linux/fetch_crt.sh` | 通过 —— 已校验精确 CRT 的 SHA-1 |
| `scripts/lift.sh`（针对 1.26a 安装） | 通过 —— **94,560 个函数、2,827,564 条指令、242 个 C++ 文件**（与作者记录的数字一致） |
| 完整 `refrozen` 链接（提升后的代码 + 运行时） | 通过 —— 246/246 个目标 |
| 启动 | 通过 —— **0 个 FATAL**；到达 `GameMain`、`gfx: SDL_GPU (vulkan)`，创建 800x600 后台缓冲（见已知问题） |

ARM64 Linux 尚未在实机上验证。运行时已包含上游 SwARc 的
`__linux__ && __aarch64__` 错误上下文分支（补丁 0029），但仍需在 arm64 机器上
按相同步骤跑通 SDL3 3.4+、Vulkan 和完整构建。

## 构建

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

Linux 宿主图形后端是 **通过 SDL_GPU 使用 Vulkan**（游戏仍使用自带的
OpenGL 渲染器，由运行时翻译）。验证时可以使用 Mesa lavapipe 这类软件
Vulkan 驱动：

```sh
VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json ./build/linux/refrozen --game <安装目录>
```

## Linux 侧改动

- `scripts/platform.sh` —— 统一的操作系统/架构/依赖探测；`rf_clone_dir`
  在 Linux 上使用 reflink 而非 APFS 克隆。
- 构建脚本不再硬编码 `/opt/homebrew`；Apple `Info.plist` 的嵌入由
  `if(APPLE)` 守卫。
- `scripts/linux/install.sh` —— 替代 Swift app/DMG 路径的命令行安装器。
- 补丁 0029 —— 回填 aarch64 错误上下文；非 macOS 增加 F11/Alt+Enter
  全屏；全屏 spaces 提示加 Apple 守卫。
- 补丁 0030 —— Winsock HLE 原本无条件使用 kqueue；Linux 上改为等价
  单次触发语义的 epoll 抽象，并将 `SO_NOSIGPIPE` 改为 `MSG_NOSIGNAL`、
  加入 `SO_LINGER_SEC` 别名、为 BSD 专用的 `sin_len` 加守卫。
- `tests/testenv.py` 与测试脚本 —— 可移植的编译器路径、`.so` 扩展名、
  跳过 Swift/Vision/Wine/APFS 专用测试。
- `.github/workflows/linux-port.yml` —— x86-64 与 arm64 runner 上的静态门禁。

## 已知问题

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
- **启动后弹窗应答即退出（未定位的启动 bug）。** 用正确 CRT，guest 能到达
  `GameMain`、初始化 SDL_GPU/Vulkan、创建 800x600 后台缓冲，然后弹出一个
  游戏自身的 `MessageBoxA`（`type=0`，MB_OK 单按钮）。用 `Xvfb -ac -nolisten
  tcp` 时该弹窗可被 `import -window root` 清晰截到，也可用 `xdotool click`
  点击；`REFROZEN_BACKGROUND=1` 会自动应答。但**无论点击还是自动应答，应答后
  游戏都走 CRT 正常退出流程**（TRACE 显示 `ExitProcess(0) from 78131720`，
  即 `main` 返回），不进入主菜单，`SHOT_EVERY` 一帧都存不到。这与上游 macOS 的
  M3 验收不一致 —— 上游同样的弹窗（"Unable to initialize base sound
  services, sound is disabled"）应答后会继续到主菜单。弹窗文本在本机显示为
  `????????III?????????Windows?`：运行时的 `GetACP()` 硬编码返回 1252，
  `WideCharToMultiByte` 把中文宽字符转成 `?`，这是 UnicodeToCp1252 的既定行为
  （en-US 模型），仅是显示乱码，不是退出的直接原因。此问题与显示/Xvfb 无关，
  是 Linux 启动路径上真正的待修 bug。
- M4–M7（离线 DotA、局域网、打包、回归门禁）尚未在 Linux 上验证。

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
安装**——参考之前 Montezuma 的成熟流程，交互验收一律用 Xvfb + xdotool +
`import` 全自动完成（`/root/mz/` 下留有整套脚本可作范例：`realclick.sh`、
`menu_click.sh`、`shots.sh`）。关键参数是 Xvfb 必须带 `-ac -nolisten tcp`，
否则 SDL 消息框截不到。一个自检脚本示例：

```sh
Xvfb :76 -screen 0 800x600x24 -nolisten tcp -ac >/tmp/x76.log 2>&1 &
export DISPLAY=:76 VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json \
  SDL_VIDEODRIVER=x11 REFROZEN_WATCHDOG_SECS=0
./build/linux/refrozen --game /root/war3-126a-install >/tmp/rf.log 2>&1 &
sleep 12
import -window root before.png          # 能看到弹窗和 OK 按钮（约 400,230）
xdotool mousemove 400 230 click 1       # 点 OK
sleep 6
import -window root after.png
tail /tmp/rf.log
```

注意：Xvfb 与游戏必须在**同一条 shell 命令**里启动和收尾——WSL1 会话结束时
后台进程会被清理，分多次调用会导致窗口失效（xdotool 报 BadWindow）。

请依次确认并反馈：

1. 是否弹出标题类似 "Warcraft III: ... Windows?" 的对话框；点击确认后
   程序是否继续，而不是退出或卡死。
2. 是否进入主菜单（M3）；把主菜单截图发回。
3. 主菜单的纹理、雾效、字体是否明显异常（花屏、纯黑、缺字、颜色错误）。
4. 如愿意继续，尝试进入一场自定义游戏或载入已有录像，观察能否进入游戏内
   画面；这一步用于覆盖 M4–M7 的起始路径。

不要使用 `REFROZEN_BACKGROUND=1` 替代上述交互运行：它会跳过窗口创建，
无法验证真实显示路径。
