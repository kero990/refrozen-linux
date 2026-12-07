#!/usr/bin/env python3
"""为中文版 Warcraft III 的 Game.dll 打语言检测补丁。

背景
----
中文版 1.26a 在启动时会比较系统语言 ID（0x804 简体 / 0x1004 新加坡 /
0xC04 港台）。reFrozen 运行时按 en-US 模拟（GetUserDefaultLangID -> 0x409），
于是游戏判定"中文版跑在非中文系统上"，弹出提示框；在当前构建里应答后
游戏会直接退出，进不到主菜单。

把该检测链第一处 ``jz``（机器码 0x74）改成 ``jmp``（0xEB），即可跳过
语言检查。这是社区流传已久的 1.22+ 改法，本文档只把它脚本化、可回滚。

用法
----
    python3 scripts/linux/patch_gamedll.py <Game.dll>            # 扫描，不修改
    python3 scripts/linux/patch_gamedll.py <Game.dll> --patch     # 打补丁（自动备份）
    python3 scripts/linux/patch_gamedll.py <Game.dll> --restore   # 从备份还原

注意
----
reFrozen 是静态重编译：运行时执行的是 lift 生成的 C++，不是原始 DLL。
所以必须在 **lift 之前**打补丁，让 lift 直接生成带 EB 的代码；对已经
生成的 build 目录改 DLL 不会生效。打补丁后需要重新运行 ``scripts/lift.sh``。
"""

import argparse
import hashlib
import shutil
import sys
from pathlib import Path

# 1.22 以后（含 1.26a）的检测链：
#   cmp eax,0x804  / je +1B
#   cmp eax,0x1004 / je +14
#   cmp eax,0xC04  / je +0D
PATTERN_122 = bytes.fromhex("3D04080000741B3D0410000074143D040C0000740D")
# 1.20 / 1.21 的短模式
PATTERN_120 = bytes.fromhex("3D04080000742A3D04")

BACKUP_SUFFIX = ".langpatch.orig"


def find_all(buf: bytes, pat: bytes):
    out, i = [], 0
    while True:
        j = buf.find(pat, i)
        if j < 0:
            return out
        out.append(j)
        i = j + 1


def sha1(data: bytes) -> str:
    return hashlib.sha1(data).hexdigest()


def scan(data: bytes):
    return find_all(data, PATTERN_122), find_all(data, PATTERN_120)


def main() -> int:
    ap = argparse.ArgumentParser(description="为中文版 Game.dll 打语言检测补丁")
    ap.add_argument("dll", help="Game.dll 路径")
    g = ap.add_mutually_exclusive_group()
    g.add_argument("--patch", action="store_true", help="打补丁（自动备份）")
    g.add_argument("--restore", action="store_true", help="从备份还原")
    args = ap.parse_args()

    dll = Path(args.dll)
    if not dll.is_file():
        print(f"错误：找不到 {dll}")
        return 1
    bak = dll.with_name(dll.name + BACKUP_SUFFIX)

    if args.restore:
        if not bak.is_file():
            print(f"错误：没有备份 {bak}")
            return 1
        shutil.copy2(bak, dll)
        print(f"已从备份还原：{bak} -> {dll}")
        return 0

    data = dll.read_bytes()
    hits_122, hits_120 = scan(data)
    print(f"文件：{dll}  大小：{len(data)}   SHA-1：{sha1(data)}")
    print(f"1.22+ 特征码命中：{[hex(h) for h in hits_122]}")
    print(f"1.20/1.21 特征码命中：{[hex(h) for h in hits_120]}")

    if not hits_122 and not hits_120:
        print("未找到已知特征码：该文件可能不是受影响的版本，或已经打过补丁。")
        return 0

    if not args.patch:
        print("仅扫描，未修改。确认后加 --patch 打补丁。")
        return 0

    if hits_122:
        off = hits_122[0] + 5  # 第一处 74 位于特征码偏移 +5
        if data[off] != 0x74:
            print(f"错误：{off:#x} 处期望 0x74，实际 {data[off]:#x}，可能已打过补丁")
            return 1
        target = bytearray(data)
        target[off] = 0xEB
        desc = f"1.22+ 模式，偏移 {off:#x}"
    else:
        off = hits_120[0] + 5
        if data[off] != 0x74:
            print(f"错误：{off:#x} 处期望 0x74，实际 {data[off]:#x}，可能已打过补丁")
            return 1
        target = bytearray(data)
        target[off] = 0xEB
        desc = f"1.20/1.21 模式，偏移 {off:#x}"

    if not bak.is_file():
        shutil.copy2(dll, bak)
        print(f"已备份：{bak}")
    else:
        print(f"备份已存在，保留原备份：{bak}")

    dll.write_bytes(target)
    print(f"已打补丁（{desc}）：0x74 -> 0xEB")
    print("提醒：必须在 lift 之前打补丁；已生成的 build 需要重新运行 scripts/lift.sh。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
