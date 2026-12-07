#!/usr/bin/env python3
"""中文版 Game.dll 语言检测补丁脚本的三态测试：

  python3 -I tests/test_patch_gamedll.py

构造一个只含特征码的最小文件，验证：
  1. 扫描能命中 1.22+ 模式，且不改动文件；
  2. --patch 把第一处 0x74 改成 0xEB，并留下备份；
  3. 重复 --patch 不会二次改写（特征码已不匹配）；
  4. --restore 还原后与原始字节完全一致。
"""
import os
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCRIPT = os.path.join(ROOT, "scripts", "linux", "patch_gamedll.py")

PATTERN = bytes.fromhex("3D04080000741B3D0410000074143D040C0000740D")

fails = []


def check(cond, msg):
    if not cond:
        fails.append(msg)
        print(f"FAIL: {msg}")
    else:
        print(f"ok: {msg}")


def run(args):
    return subprocess.run([sys.executable, "-I", SCRIPT] + args,
                          capture_output=True, text=True)


with tempfile.TemporaryDirectory() as td:
    dll = os.path.join(td, "Game.dll")
    # 特征码前留一点填充，模拟真实 DLL 的偏移
    original = b"\x90" * 0x100 + PATTERN + b"\xCC" * 0x40
    with open(dll, "wb") as f:
        f.write(original)

    # 1. 只扫描
    p = run([dll])
    check(p.returncode == 0, "扫描退出码为 0")
    check("0x100" in p.stdout, "扫描命中偏移 0x100")
    check(open(dll, "rb").read() == original, "扫描不修改文件")

    # 2. 打补丁
    p = run([dll, "--patch"])
    check(p.returncode == 0, "打补丁退出码为 0")
    patched = open(dll, "rb").read()
    check(patched[0x105] == 0xEB, "偏移 0x105 已改为 0xEB")
    check(patched[:0x105] == original[:0x105], "补丁点之前字节未变")
    check(patched[0x106:] == original[0x106:], "补丁点之后字节未变")
    check(os.path.exists(dll + ".langpatch.orig"), "已生成备份文件")
    check(open(dll + ".langpatch.orig", "rb").read() == original,
          "备份内容等于原始字节")

    # 3. 重复打补丁：特征码已被破坏，应安全退出
    p = run([dll, "--patch"])
    check(p.returncode == 0, "重复打补丁不报错")
    check("未找到已知特征码" in p.stdout, "重复打补丁识别为已打过")
    check(open(dll, "rb").read() == patched, "重复打补丁不再改动文件")

    # 4. 还原
    p = run([dll, "--restore"])
    check(p.returncode == 0, "还原退出码为 0")
    check(open(dll, "rb").read() == original, "还原后与原始字节一致")

print()
if fails:
    print(f"PATCH_GAMEDLL_TEST: FAIL ({len(fails)})")
    sys.exit(1)
print("PATCH_GAMEDLL_TEST: PASS")
