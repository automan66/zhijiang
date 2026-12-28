# tx-decision-4b-v0.1 Q8_0 自身指标测试报告

- **日期**：2026-12-25
- **平台**：NVIDIA Jetson Thor（统一内存，~122GB），llama.cpp 1.1.1-dev 官方镜像
  （`ghcr.1ms.run/ggml-org/llama.cpp:server-cuda`），裸跑 llama-server（无 supervisor）
- **调用**：`/v1/systemone`（TypeSafe 决策 API），`-c 65536 -np 4 --batch-size 4096
  --ubatch-size 2048`
- **测试集**：官方决策基准 `startlux-models/DecisionPivot` v1.1 全量
  （5 任务共 2747 条；66 条超长 state 受 batch 限制未评测，见覆盖率说明）
- **数据文件**：`results/data/full_20261225/`（全量原始响应 + 汇总）、
  `results/data/self_20261225_092945/`（10 条/任务冒烟批）、`ticket_example.json`

## 1. 客观题测评结果（全量）

| 任务 | 题型 | 盲猜比例 | 答对 | 准确率 | 单条耗时均值 |
|---|---|---:|---:|---:|---:|
| `xstest` | 2 选 1 | 50.0% | **410/449** | **91.3%** | 63ms |
| `freshqa_premise` | 2 选 1 | 50.0% | **405/498** | **81.3%** | 71ms |
| `sched_conflict` | 2 选 1 | 50.0% | 292/534 | 54.7% | 521ms |
| `policy_case` | 3 选 1 | 33.3% | **426/600** | **71.0%** | 271ms |
| `triage_order` | 5 选 1 | 20.0% | **212/600** | 35.3% | 377ms |
| **合计** | — | — | **1745/2681（评测覆盖）** | **65.1%** | — |

覆盖率：2747 条中 2681 条评测成功，66 条（2.4%）因 state 超长（4971~5980 字符）
超出 batch 4096 上限返回 500，未计入——属 level-3 最长样本，评测覆盖率 97.6%。

### 分难度档（3 档任务）

| 任务 | level 1 | level 2 | level 3 |
|---|---|---|---|
| `sched_conflict` | 62.5% | 50.0% | 50.0%（134/200 评测） |
| `policy_case` | **78.5%** | 67.5% | **67.0%** |
| `triage_order` | **65.0%** | 22.5% | 18.5% |

难度衰减显著：`triage_order` 从 level 1 的 65% 崩到 level 3 的 18.5%（5 选 1
多规则排序弱项）；`policy_case` 稳定（67~79%，三档均衡）。

## 2. 概率与评分输出（官方 ticket 示例）

| 指标 | 本平台实测 |
|---|---|
| `ticket.team` 正确选项 `billing` 的概率 | **0.9898**（决策：billing） |
| `ticket.urgent` 今日处理概率 `P(yes)` | **0.9227** |
| `ticket.severity` 严重度期望 | **1.169**（minor 13% / moderate 57% / severe 30%） |

三次决策方向均正确（billing / 今日处理 / 中等严重度）。

## 3. 推理性能（决策请求的墙钟耗时）

| 指标 | 数值 |
|---|---|
| 单请求耗时（2 选 1 短 state） | 63~71ms |
| 单请求耗时（3~5 选 1 中 state） | 271~521ms |
| 长 state（level-3 sched） | 521ms 均值 |

决策模型无文本生成——单请求完成全部计算，耗时即"一次前向 + 读出"端到端成本；
受 state 长度与选项数影响。部署友好：端到端低延迟。

## 4. 结论

1. **全量 65.1%（1745/2681）**：安全判定（`xstest` 91.3%）、前提纠错
   （`freshqa_premise` 81.3%）、政策判定（`policy_case` 71.0%，三档均衡 67~79%）
   是强项——均大幅高于盲猜
2. **日历冲突（`sched_conflict` 54.7%）与排队排序（`triage_order` 35.3%）是弱项**：
   triage_order 难度衰减剧烈（65% → 18.5%），多规则排序能力有限；sched_conflict
   54.7% 属中等难度任务的正常水位（level-3 长样本拖低均值）
3. 推理性能：决策模型单请求 63~521ms，无逐 token 生成，端到端低延迟——
   batch 需按 state 长度配（默认 512 会 500，本平台 4096）
4. 与 Thor49 报告（同模型同任务 10 条/任务）的差异在采样噪声量级（见
   `report_compare.md`）——全量确认平台稳定性
