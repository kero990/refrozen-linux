#!/usr/bin/env bash
# 打一个「可直接编译」的源码包：仓库源码 + lifted 出的 C++ + x86recomp 工具链 + 离线依赖。
#
#   scripts/release/make_source_bundle.sh [-o OUT] [--repo DIR] [--generated DIR]
#                                         [--tools DIR] [--deps DIR] [--no-deps]
#                                         [--no-compress] [--allow-dirty] [--name NAME]
#
# 与 GitHub 仓库的区别只有一个：仓库里没有 game/generated/war3（lifted 代码在
# 玩家自己的二进制上生成，git 忽略），源码包把它和工具链一起装进去，解包后
# 不需要 setup_tools.sh、不需要 lift.sh、不需要联网，cmake 即可编译。
#
# 包里绝不包含游戏资源（MPQ/EXE/DLL/CRT/媒体文件）：脚本在打包前扫描暂存树，
# 命中即失败。lifted 代码本身是游戏二进制的衍生物，只可自用，见
# docs/source-bundle.md。
set -euo pipefail
. "$(dirname "$0")/../platform.sh"
ROOT="$RF_ROOT"

usage() {
  sed -n '2,12p' "$0" >&2
  exit 2
}

OUT=""            # 输出目录，默认 dist/
REPO="$ROOT"      # 仓库（用 git archive HEAD 取，不看工作区）
GENERATED="$ROOT/game/generated/war3"
TOOLS="$ROOT/tools/x86recomp"
DEPS="$ROOT/deps"
WITH_DEPS=1
COMPRESS=1
ALLOW_DIRTY=0
NAME=""

while [ $# -gt 0 ]; do
  case "$1" in
    -o|--out) OUT="${2:?--out needs a directory}"; shift 2 ;;
    --repo) REPO="${2:?--repo needs a directory}"; shift 2 ;;
    --generated) GENERATED="${2:?--generated needs a directory}"; shift 2 ;;
    --tools) TOOLS="${2:?--tools needs a directory}"; shift 2 ;;
    --deps) DEPS="${2:?--deps needs a directory}"; shift 2 ;;
    --no-deps) WITH_DEPS=0; shift ;;
    --no-compress) COMPRESS=0; shift ;;
    --allow-dirty) ALLOW_DIRTY=1; shift ;;
    --name) NAME="${2:?--name needs a value}"; shift 2 ;;
    -h|--help) usage ;;
    *) echo "unknown option: $1" >&2; usage ;;
  esac
done

die() { echo "error: $*" >&2; exit 1; }
note() { echo "==> $*"; }

# GNU coreutils on Linux, BSD on macOS: the sums must look the same either way.
if command -v sha256sum >/dev/null 2>&1; then
  HASH=(sha256sum)
else
  HASH=(shasum -a 256)
fi

# --- 输入检查 ---------------------------------------------------------------
[ -d "$REPO/.git" ] || die "not a git repository: $REPO"
VERSION="$(cat "$REPO/VERSION" 2>/dev/null || echo 0.0.0)"
COMMIT="$(git -C "$REPO" rev-parse HEAD)"
SHORT="$(git -C "$REPO" rev-parse --short=8 HEAD)"
SUBJECT="$(git -C "$REPO" log -1 --pretty=%s)"
DIRTY="$(git -C "$REPO" status --porcelain --untracked-files=no)"
if [ -n "$DIRTY" ] && [ "$ALLOW_DIRTY" -eq 0 ]; then
  echo "$DIRTY" >&2
  die "工作区有未提交的改动；源码包按 git HEAD 打包，先提交或用 --allow-dirty"
fi

[ -d "$GENERATED" ] || die "缺少 lifted 代码目录：$GENERATED（先跑 scripts/lift.sh）"
[ -f "$GENERATED/lift_report.txt" ] || die "缺少 $GENERATED/lift_report.txt"
GEN_COUNT="$(find "$GENERATED" -maxdepth 1 -name '*.cpp' | wc -l)"
[ "$GEN_COUNT" -ge 200 ] || die "lifted 代码只有 $GEN_COUNT 个 .cpp，不像完整产物，拒绝打包"

[ -f "$TOOLS/CMakeLists.txt" ] || die "缺少工具链源码：$TOOLS（先跑 scripts/setup_tools.sh）"
TOOLS_COMMIT="$(git -C "$TOOLS" rev-parse --short=12 HEAD 2>/dev/null || echo unknown)"
TOOLS_SUBJECT="$(git -C "$TOOLS" log -1 --pretty=%s 2>/dev/null || echo 'unknown (no git)')"
TOOLS_DIRTY="$(git -C "$TOOLS" status --porcelain --untracked-files=no 2>/dev/null || true)"
if [ -n "$TOOLS_DIRTY" ] && [ "$ALLOW_DIRTY" -eq 0 ]; then
  echo "$TOOLS_DIRTY" >&2
  die "工具链工作区有改动（补丁之外的修改会进包）；先提交或用 --allow-dirty"
fi

BASE_SHA="$(sed -n 's/^X86RECOMP_BASE=\([0-9a-f]\{40\}\).*/\1/p' "$REPO/scripts/setup_tools.sh" | head -1)"
PATCHES="$( { find "$REPO/patches/x86recomp" -maxdepth 1 -name '*.patch' 2>/dev/null || true; } | wc -l )"

DATE="$(date -u +%Y%m%d)"
[ -n "$NAME" ] || NAME="refrozen-linux-src-$VERSION-$SHORT-$DATE"
OUT="${OUT:-$ROOT/dist}"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"

STAGE_PARENT="$(mktemp -d "${TMPDIR:-/tmp}/rf-srcbundle.XXXXXX")"
STAGE="$STAGE_PARENT/$NAME"
mkdir -p "$STAGE"
cleanup() { rm -rf "$STAGE_PARENT"; }
trap cleanup EXIT

# GNU tar 1.35 的解包在 WSL1 上会以 ENOSYS 失败（openat 走不通），python 的
# tarfile 没有这个限制；python3 本来就是本仓库脚本的硬依赖。打包（-c）不受影响。
extract_into() {
  mkdir -p "$1"
  "$RF_PYTHON" -I -c 'import sys, tarfile
tarfile.open(fileobj=sys.stdin.buffer, mode="r|").extractall(sys.argv[1])' "$1"
}

# --- 1. 仓库源码（只取提交里的内容） ----------------------------------------
note "仓库源码：$REPO @ $SHORT ($VERSION)"
git -C "$REPO" archive --format=tar HEAD | extract_into "$STAGE"
[ -f "$STAGE/CMakeLists.txt" ] || die "git archive 之后没有 CMakeLists.txt"

# --- 2. lifted 代码 ---------------------------------------------------------
note "lifted 代码：$GEN_COUNT 个 .cpp（$(du -sh "$GENERATED" | cut -f1)）"
tar -C "$GENERATED" -cf - --exclude='__pycache__' . | extract_into "$STAGE/game/generated/war3"

# --- 3. x86recomp 工具链（去掉 .git 和构建产物） ----------------------------
note "工具链：$TOOLS @ $TOOLS_COMMIT"
tar -C "$(dirname "$TOOLS")" -cf - \
  --exclude='x86recomp/.git' \
  --exclude='x86recomp/out' \
  --exclude='x86recomp/build' \
  --exclude='x86recomp/.cache' \
  --exclude='__pycache__' \
  "$(basename "$TOOLS")" | extract_into "$STAGE/tools"

# --- 4. 离线依赖（Berkeley SoftFloat / Zydis） ------------------------------
if [ "$WITH_DEPS" -eq 1 ]; then
  for d in softfloat zydis; do
    [ -d "$DEPS/$d" ] || { note "离线依赖 $d 不存在，跳过（configure 时会联网 FetchContent）"; continue; }
    note "离线依赖：$d（$(du -sh "$DEPS/$d" | cut -f1)）"
    tar -C "$DEPS" -cf - --exclude="$d/.git" --exclude="$d/build" --exclude="$d/out" "$d" \
      | extract_into "$STAGE/deps"
  done
fi

# --- 5. 包内说明 -----------------------------------------------------------
LIFT_SUMMARY="$(sed -n '1,3p' "$GENERATED/lift_report.txt" | tr '\n' ' ')"
GEN_SIZE="$(du -sh "$STAGE/game/generated/war3" | cut -f1)"
TOOLS_SIZE="$(du -sh "$STAGE/tools/x86recomp" | cut -f1)"

cat > "$STAGE/BUILDINFO.txt" <<EOF
reFrozen 源码包（可直接编译，无需 lift、无需联网）
==================================================

包名            $NAME
版本            $VERSION
生成时间(UTC)   $(date -u +%Y-%m-%dT%H:%M:%SZ)
生成主机        $RF_PLATFORM/$RF_ARCH

仓库提交        $COMMIT
                 $SUBJECT
工具链          x86recomp $TOOLS_COMMIT —— $TOOLS_SUBJECT
                上游基线 ${BASE_SHA:-unknown} + patches/x86recomp/*.patch（共 $PATCHES 个）
lift 摘要       $LIFT_SUMMARY
lifted 代码     $GEN_COUNT 个 .cpp，$GEN_SIZE
工具链源码      $TOOLS_SIZE

不含游戏资源：包内没有 war3.exe / Game.dll / *.mpq / CRT / 媒体文件。
运行需要使用者自备 Warcraft III 1.26a 安装目录。
EOF

# 包内 README 与仓库文档同源，避免两份说明走样
if [ -f "$STAGE/docs/source-bundle.md" ]; then
  cp "$STAGE/docs/source-bundle.md" "$STAGE/SOURCE-BUNDLE.md"
fi

# --- 6. 版权资源扫描（命中即失败） ----------------------------------------
note "扫描游戏资源……"
BAD_PATTERNS=( '*.exe' '*.EXE' '*.dll' '*.DLL' '*.mpq' '*.MPQ' '*.w3x' '*.w3m' '*.w3g'
               '*.mix' '*.blp' '*.mdx' '*.m3d' '*.asi' '*.flt' '*.pdb' '*.lib' '*.dylib' )
find_args=()
for p in "${BAD_PATTERNS[@]}"; do find_args+=( -o -iname "$p" ); done
FOUND="$(find "$STAGE" -type f \( "${find_args[@]:1}" \) -print 2>/dev/null || true)"
if [ -n "$FOUND" ]; then
  echo "$FOUND" >&2
  die "包内出现游戏/二进制文件，拒绝打包（见上）"
fi
BIG="$(find "$STAGE" -type f -size +24M -print 2>/dev/null || true)"
[ -n "$BIG" ] && { echo "warning: 有超过 24MB 的文件，请确认不是游戏资源：" >&2; echo "$BIG" >&2; }

# --- 7. 包内校验和 ---------------------------------------------------------
note "生成 SHA256SUMS（$(find "$STAGE" -type f | wc -l) 个文件）"
( cd "$STAGE" && find . -type f ! -name SHA256SUMS -print0 | xargs -0 "${HASH[@]}" > SHA256SUMS )

# --- 8. 打包 ---------------------------------------------------------------
if [ "$COMPRESS" -eq 1 ]; then
  command -v xz >/dev/null 2>&1 || die "需要 xz（或用 --no-compress 只留目录）"
  ARCHIVE="$OUT/$NAME.tar.xz"
  note "压缩：$ARCHIVE"
  tar -C "$STAGE_PARENT" -cf - "$NAME" | xz -T0 -6 > "$ARCHIVE"
  ( cd "$OUT" && "${HASH[@]}" "$(basename "$ARCHIVE")" > "$(basename "$ARCHIVE").sha256" )
  echo
  echo "完成："
  ls -lh "$ARCHIVE" | awk '{print "  " $9 "  " $5}'
  echo "  $(cat "$OUT/$NAME.tar.xz.sha256")"
else
  ARCHIVE="$OUT/$NAME"
  note "不压缩，保留目录：$ARCHIVE"
  rm -rf "$ARCHIVE"
  cp -a "$STAGE" "$ARCHIVE"
fi

cat <<EOF

包内容：
  仓库源码（$COMMIT 的内容）  + game/generated/war3（$GEN_COUNT 个 .cpp）
  tools/x86recomp（$TOOLS_COMMIT）$([ "$WITH_DEPS" -eq 1 ] && for d in softfloat zydis; do [ -d "$STAGE/deps/$d" ] && printf '  + deps/%s' "$d"; done)

编译：
  tar -xf $(basename "$ARCHIVE") && cd "$NAME"
  cmake -S . -B build/linux -G Ninja -DCMAKE_BUILD_TYPE=RelWithDebInfo
  cmake --build build/linux -j\$(nproc)
EOF
