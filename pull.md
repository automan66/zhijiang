# pull.sh 用法说明

与 `push.sh` 配对：push 上传、pull 下载。目标场景：从远端仓库把指定文件/文件夹同步到本地工作区
（`/workspace/zxl/zhijiang` 本身就是仓库工作副本，"clone 指定文件"即从 `origin/main` 检出指定路径）。

## 用法

```bash
/workspace/zxl/zhijiang/pull.sh <仓库内相对路径> [<路径> ...]
# 路径相对仓库根目录，如 figs/xxx.tif、notes.md
/workspace/zxl/zhijiang/pull.sh --all          # 常规同步整库（等价 git pull --ff-only）
/workspace/zxl/zhijiang/pull.sh --force <路径> # 本地有未提交改动时强制覆盖
```

## 示例

**1. 下载单个文件（更新为远端版本）**
```bash
./pull.sh notes.md
```

**2. 下载整个文件夹（保留内部结构）**
```bash
./pull.sh figs
# → figs/ 下所有文件更新为远端 main 的版本
```

**3. 混合路径**
```bash
./pull.sh figs/0_0_37040201_....tif qwen3.8_27B_Q4_report.md
```

**4. 整库同步**
```bash
./pull.sh --all
```

**5. 本地改过没提交，强制拉远端版本**
```bash
./pull.sh --force figs
# ⚠️ 本地未提交的改动会被覆盖，先确认或 git stash
```

## 行为设计（与 push.sh 对称）

| 保护 | 行为 |
|---|---|
| 路径校验 | 路径在远端不存在 → 中止报错 |
| 防误覆盖 | 工作区有未提交改动 → 中止（`--force` 显式跳过） |
| 快进保护 | 本地分支落后时先 `--ff-only`，避免产生意外 merge |
| 干净暂存 | 检出后 `git reset` 撤出暂存区，改动留在工作区，不产生提交 |
| 失败即停 | `set -euo pipefail` |

注意：pull.sh 走 fetch/checkout，不经网络代理（与 push 的 SSH 同一远端，无代理坑）；远端 remote 须为
`git@github.com:automan66/zhijiang.git`（push.sh 已保证）。
