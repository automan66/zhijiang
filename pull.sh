#!/usr/bin/env bash
# pull.sh — 从远端（automan66/zhijiang）检出指定文件/文件夹到本地工作区
# 用法: ./pull.sh <仓库内相对路径> [<路径> ...]   （路径相对仓库根目录，如 figs/xxx.tif）
#       ./pull.sh --all                          （同步整个仓库）
# 与 push.sh 对应：push 上传、pull 下载；受保护的本地改动会中止
#
# 行为说明:
#   - 路径相对仓库根目录；工作区已有同名文件且与远端不同 → 中止（--force 强制覆盖）
#   - 拉取前先 fetch origin，比远程落后的本地分支会被 fast-forward 更新
#   - --all：git pull 常规同步整库

set -euo pipefail

REPO="/workspace/zxl/zhijiang"
REMOTE="origin"

if [[ $# -eq 0 ]]; then
  echo "用法: $0 <仓库内相对路径> [<路径> ...]   或   $0 --all" >&2
  exit 1
fi

cd "$REPO"
git rev-parse --is-inside-work-tree >/dev/null 2>&1 \
  || { echo "错误: $REPO 不是 git 仓库" >&2; exit 1; }

FORCE=false
[[ "${1:-}" == "--force" ]] && { FORCE=true; shift; }
[[ "${1:-}" == "--all" ]] && {
  git fetch "$REMOTE"
  git pull --ff-only "$REMOTE" main
  echo "整库同步完成 ✅"
  exit 0
}

if [[ $# -eq 0 ]]; then
  echo "用法: $0 <仓库内相对路径> [...]   或   $0 --all" >&2
  exit 1
fi

# 1. fetch 远端最新
git fetch "$REMOTE" >/dev/null

# 2. 校验路径存在于远端
for p in "$@"; do
  if ! git cat-file -e "$REMOTE/main:$p" 2>/dev/null; then
    echo "错误: 远端不存在该路径: $p" >&2
    exit 1
  fi
done

# 3. 本地有未提交改动则中止（防误覆盖；--force 跳过）
if ! $FORCE && ! git diff --quiet; then
  echo "错误: 工作区有未提交改动，请先 commit 或 stash；确要覆盖可加 --force" >&2
  exit 1
fi

# 4. fast-forward 本地分支（保证 checkout 取到的是最新 main）
git pull --ff-only "$REMOTE" main >/dev/null

# 5. 检出指定文件/文件夹
git checkout "$REMOTE/main" -- "$@"
echo "已检出: $(git diff --cached --name-only | tr '\n' ' ')"
git reset -q   # 撤出暂存区，保持改动在工作区

echo "完成 ✅（本地文件已更新为远端 main 的版本）"
