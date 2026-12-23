#!/usr/bin/env bash
# push.sh — 把指定的文件/文件夹推送到 GitHub（automan66/zhijiang）
# 用法: ./push.sh <文件或文件夹路径> [<路径> ...]
# 流程参考: mygit.md（身份、SSH remote、socks5 代理绕开的记录）
#
# 行为说明:
#   - 路径在工作区任何位置都可；不在仓库内的会按原文件名复制到仓库根目录
#   - 已在仓库内的路径就地使用（保留原目录结构）
#   - 目标名在仓库根目录已存在时中止，防止误覆盖
#   - 无改动时自动跳过提交

set -euo pipefail

REPO="/workspace/zxl/zhijiang"
GIT_USER="automan66"
GIT_EMAIL="37898969+automan66@users.noreply.github.com"
REMOTE_SSH="git@github.com:automan66/zhijiang.git"

if [[ $# -eq 0 ]]; then
  echo "用法: $0 <文件或文件夹路径> [<路径> ...]" >&2
  exit 1
fi

cd "$REPO"
git rev-parse --is-inside-work-tree >/dev/null 2>&1 \
  || { echo "错误: $REPO 不是 git 仓库" >&2; exit 1; }

# 1. 校验路径
for p in "$@"; do
  [[ -e "$p" ]] || { echo "错误: 路径不存在: $p" >&2; exit 1; }
done

# 2. 确保提交身份（首次自动配置，与仓库历史一致）
if ! git config user.name >/dev/null 2>&1; then
  git config user.name "$GIT_USER"
  git config user.email "$GIT_EMAIL"
fi

# 3. 确保 remote 是 SSH（https 走失效的 socks5 代理会失败）
remote_url=$(git remote get-url origin 2>/dev/null || true)
if [[ "$remote_url" != "git@github.com:"* ]]; then
  git remote set-url origin "$REMOTE_SSH"
  echo "remote 已切换为 SSH: $remote_url"
fi

# 4. 复制进仓库 / 直接使用
targets=()
for p in "$@"; do
  abs=$(realpath "$p")
  base=$(basename "$abs")
  if [[ "$abs" == "$REPO"/* ]]; then
    # 已在仓库内：保留相对路径
    targets+=("${abs#"$REPO"/}")
    echo "已在仓库内: ${abs#"$REPO"/}"
  else
    # 仓库外：按文件名复制到仓库根目录
    if [[ -e "$base" ]]; then
      echo "错误: 仓库内已存在同名目标: $base（防止误覆盖，请手动处理后重试）" >&2
      exit 1
    fi
    if [[ -d "$abs" ]]; then
      cp -r "$abs" "$base"
    else
      cp "$abs" "$base"
    fi
    echo "已复制: $p -> $base"
    targets+=("$base")
  fi
done

# 5. 暂存提交
git add -- "${targets[@]}"
if git diff --cached --quiet; then
  echo "没有改动，跳过提交"
  exit 0
fi

files=$(git diff --cached --name-only | tr '\n' ' ')
echo "待提交: $files"
git commit -m "Add: ${files}

Co-Authored-By: Claude Code <noreply@anthropic.com>"
git push origin main

echo "推送完成 ✅"
