# 推送过程记录（zxl-files → automan66/zhijiang）

日期：2026-12-18
操作者：Claude Code（会话内执行，用户要求记录以便复现）

## 背景

- 源目录：`/workspace/zxl/zxl-files/`，含 3 个文件：
  - `notes.md`
  - `report_llamacpp111.md`
  - `report_specmtp_full.md`
- 目标仓库：`https://github.com/automan66/zhijiang.git`（本机工作副本在 `/workspace/zxl/zhijiang/`，分支 `main`）

## 关键前提

1. **代理问题**：全局 git 配置了 `http.proxy=socks5h://127.0.0.1:1080`，但该代理未运行，
   HTTPS 方式 clone/push 会报 `Failed to connect to 127.0.0.1 port 1080`。
   **解决办法**：SSH 方式推送（不走 http 代理），或临时用
   `git -c http.proxy= -c https.proxy=` 绕过。
2. **认证方式**：本机没有 gh CLI，也没有存好的 HTTPS 凭据；
   `~/.ssh/id_ed25519` 已绑定 GitHub 账号 automan66（`ssh -T git@github.com` 验证通过），
   因此把 remote 切到 SSH 再推送。

## 复现步骤

```bash
# 1. 进入仓库工作副本
cd /workspace/zxl/zhijiang

# 2. 把源目录里的文件复制进仓库（复制而非移动，源文件保留）
cp /workspace/zxl/zxl-files/*.md .

# 3. 本地提交身份与仓库历史保持一致
git config user.name  "automan66"
git config user.email "37898969+automan66@users.noreply.github.com"

# 4. remote 切到 SSH（避开失效的 socks5 代理，并使用本机 SSH 密钥认证）
git remote set-url origin git@github.com:automan66/zhijiang.git
git remote -v   # 应显示 git@github.com:automan66/zhijiang.git (fetch/push)

# 5. 暂存、提交
git add notes.md report_llamacpp111.md report_specmtp_full.md mygit.md
git commit -m "Add reports from zxl-files: notes, llama.cpp 1.1.1 report, specmtp full report"

# 6. 推送
git push -u origin main
```

## 实际执行结果

- `git remote set-url origin git@github.com:automan66/zhijiang.git` ✅
- 提交：`00b9c98`（3 个报告文件 + 本说明文件一起提交）✅
- `git push -u origin main` ✅，远端 `origin/main` 已更新到本机 HEAD。

## 验证

```bash
# 本机
git log --oneline -3
git status            # 应为 clean

# 远端（另开终端或在 GitHub 网页上确认）
git ls-remote origin main
```

## 备注

- 若以后代理恢复或改用 HTTPS，凭据方式不同，需要 PAT：
  `git remote set-url origin https://github.com/automan66/zhijiang.git`
  然后 `git push` 时按提示输入 Personal Access Token（或事先配置 credential helper）。
- 本文件 `mygit.md` 已随本次提交一并推送，仓库内也保留了一份。
