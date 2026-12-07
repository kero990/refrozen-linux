#!/usr/bin/env python3
"""源码包脚本（scripts/release/make_source_bundle.sh）的打包行为测试：

  python3 -I tests/test_source_bundle.py

在一个假仓库上跑（不进真实源码树、不碰游戏数据），验证：
  1. 正例：仓库内容 + lifted 代码 + 工具链一起进包，BUILDINFO/SHA256SUMS 齐全，
     工具链的构建产物（tools/x86recomp/out）不进包；
  2. 包里一旦混进游戏资源（这里种一个 .mpq），脚本拒绝打包并非零退出；
  3. 工作区有未提交改动时默认拒绝，--allow-dirty 才放行。
"""
import os
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCRIPTS = os.path.join(ROOT, "scripts")
SCRIPT = os.path.join(SCRIPTS, "release", "make_source_bundle.sh")

fails = []


def check(cond, msg):
    if cond:
        print(f"ok: {msg}")
    else:
        fails.append(msg)
        print(f"FAIL: {msg}")


def git(repo, *args):
    subprocess.run(["git", "-C", repo, "-c", "user.name=test", "-c", "user.email=test@example.invalid",
                    *args], check=True, capture_output=True)


def make_repo(base):
    """一个最小仓库：脚本、platform.sh、VERSION、CMakeLists、文档。"""
    repo = os.path.join(base, "repo")
    os.makedirs(os.path.join(repo, "scripts", "release"))
    os.makedirs(os.path.join(repo, "docs"))
    shutil.copy(os.path.join(SCRIPTS, "platform.sh"), os.path.join(repo, "scripts", "platform.sh"))
    shutil.copy(os.path.join(SCRIPTS, "setup_tools.sh"), os.path.join(repo, "scripts", "setup_tools.sh"))
    shutil.copy(SCRIPT, os.path.join(repo, "scripts", "release", "make_source_bundle.sh"))
    shutil.copy(os.path.join(ROOT, "docs", "source-bundle.md"),
                os.path.join(repo, "docs", "source-bundle.md"))
    with open(os.path.join(repo, "VERSION"), "w", encoding="utf-8") as f:
        f.write("9.9.9\n")
    with open(os.path.join(repo, "CMakeLists.txt"), "w", encoding="utf-8") as f:
        f.write("project(fake)\n")
    git(repo, "init", "-q")
    git(repo, "add", "-A")
    git(repo, "commit", "-q", "-m", "fake tree")
    return repo


def make_lifted(base):
    gen = os.path.join(base, "generated")
    os.makedirs(gen)
    for i in range(200):
        with open(os.path.join(gen, f"gen_{i:03d}.cpp"), "w", encoding="utf-8") as f:
            f.write("// lifted\n")
    with open(os.path.join(gen, "lift_report.txt"), "w", encoding="utf-8") as f:
        f.write("functions 1\ninstructions 2\nfiles 200\n")
    return gen


def make_tools(base):
    tools = os.path.join(base, "tools", "x86recomp")
    os.makedirs(os.path.join(tools, "src"))
    with open(os.path.join(tools, "CMakeLists.txt"), "w", encoding="utf-8") as f:
        f.write("project(x86recomp)\n")
    with open(os.path.join(tools, "src", "runtime.cpp"), "w", encoding="utf-8") as f:
        f.write("// runtime\n")
    # 构建产物必须被排除
    os.makedirs(os.path.join(tools, "out", "build", "debug"))
    with open(os.path.join(tools, "out", "build", "debug", "junk.o"), "w", encoding="utf-8") as f:
        f.write("obj\n")
    return tools


def run_bundle(repo, gen, tools, out, *extra):
    return subprocess.run(
        ["bash", os.path.join(repo, "scripts", "release", "make_source_bundle.sh"),
         "--repo", repo, "--generated", gen, "--tools", tools,
         "--deps", os.path.join(os.path.dirname(tools), "deps-missing"),
         "--no-deps", "--no-compress", "-o", out, *extra],
        capture_output=True, text=True)


def bundle_dir(out):
    names = [n for n in os.listdir(out) if n.startswith("refrozen-linux-src-")]
    return os.path.join(out, names[0]) if names else None


def main():
    if shutil.which("git") is None:
        print("SKIP test_source_bundle.py: git not found")
        return 0
    base = tempfile.mkdtemp(prefix="rf-srcbundle-test.")
    try:
        repo = make_repo(base)
        gen = make_lifted(base)
        tools = make_tools(base)
        out = os.path.join(base, "dist")

        r = run_bundle(repo, gen, tools, out)
        check(r.returncode == 0, f"正例打包成功（退出码 {r.returncode}）")
        if r.returncode != 0:
            print(r.stdout, r.stderr)
            return 1
        pkg = bundle_dir(out)
        check(pkg is not None, "输出目录里有 refrozen-linux-src-* 目录")
        check(pkg is not None and os.path.isfile(os.path.join(pkg, "game", "generated", "war3", "gen_000.cpp")),
              "lifted 代码进包")
        check(pkg is not None and os.path.isfile(os.path.join(pkg, "tools", "x86recomp", "CMakeLists.txt")),
              "工具链源码进包")
        check(pkg is not None and not os.path.exists(os.path.join(pkg, "tools", "x86recomp", "out")),
              "工具链构建产物不进包")
        check(pkg is not None and not os.path.exists(os.path.join(pkg, "tools", "x86recomp", ".git")),
              "工具链 .git 不进包")
        check(pkg is not None and os.path.isfile(os.path.join(pkg, "BUILDINFO.txt")),
              "BUILDINFO.txt 存在")
        check(pkg is not None and os.path.isfile(os.path.join(pkg, "SOURCE-BUNDLE.md")),
              "包根目录有 SOURCE-BUNDLE.md")
        sums = os.path.join(pkg, "SHA256SUMS") if pkg else ""
        check(bool(sums) and os.path.isfile(sums), "SHA256SUMS 存在")
        if sums and os.path.isfile(sums):
            lines = [ln for ln in open(sums, encoding="utf-8") if ln.strip()]
            check(len(lines) >= 200, f"SHA256SUMS 覆盖全部文件（{len(lines)} 行）")

        # 2. 混进游戏资源 → 拒绝
        evil = os.path.join(gen, "evil.mpq")
        with open(evil, "wb") as f:
            f.write(b"MPQ\x1a")
        shutil.rmtree(out, ignore_errors=True)
        r = run_bundle(repo, gen, tools, out)
        check(r.returncode != 0, "含 .mpq 时拒绝打包")
        check("拒绝打包" in (r.stdout + r.stderr), "拒绝理由打印在输出里")
        check(bundle_dir(out) is None, "拒绝时不留半成品包")
        os.remove(evil)

        # 3. 未提交改动 → 默认拒绝，--allow-dirty 放行
        with open(os.path.join(repo, "CMakeLists.txt"), "a", encoding="utf-8") as f:
            f.write("# dirty\n")
        shutil.rmtree(out, ignore_errors=True)
        r = run_bundle(repo, gen, tools, out)
        check(r.returncode != 0, "工作区有改动时拒绝（未加 --allow-dirty）")
        shutil.rmtree(out, ignore_errors=True)
        r = run_bundle(repo, gen, tools, out, "--allow-dirty")
        check(r.returncode == 0, "--allow-dirty 放行")
        git(repo, "checkout", "--", "CMakeLists.txt")

        # 4. lifted 代码不像完整产物 → 拒绝
        thin = os.path.join(base, "thin")
        os.makedirs(thin)
        for i in range(3):
            open(os.path.join(thin, f"gen_{i}.cpp"), "w").close()
        open(os.path.join(thin, "lift_report.txt"), "w").close()
        shutil.rmtree(out, ignore_errors=True)
        r = run_bundle(repo, thin, tools, out)
        check(r.returncode != 0, "lifted 代码过少时拒绝打包")
    finally:
        shutil.rmtree(base, ignore_errors=True)
    print(f"\n{'FAILURES: %d' % len(fails) if fails else 'all checks passed'}")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
