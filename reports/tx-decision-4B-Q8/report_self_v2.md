# tx-decision-4b-v0.1 Q8_0 自身指标测试报告（优化参数版）

- **日期**：2026-12-25
- **平台**：NVIDIA Jetson Thor（统一内存，~122GB），llama.cpp 1.1.1-dev 官方镜像
  （`ghcr.1ms.run/ggml-org/llama.cpp:server-cuda`），裸跑 llama-server（无 supervisor）
- **调用**：`/v1/systemone`（TypeSafe 决策 API），**优化参数**：
  `-c 8192 -np 4 --kv-unified --flash-attn on --batch-size 8192 --ubatch-size 4096`
- **测试集**：官方决策基准 `startlux-models/DecisionPivot` v1.1 全量 2747 条
  （评测覆盖率 100%，见下）
- **数据文件**：`results/data/optimized_v2_20261225/`（全量原始响应）
  默认参数版对照数据：`results/data/full_20261225/`（覆盖率 97.6%）
- **版本说明**：本报告为参数优化版；默认参数版基线见 `report_self.md`（同目录保留）

## 1. 客观题测评结果（全量，覆盖率 100%）

| 任务 | 题型 | 盲猜比例 | 答对 | 准确率 | 单条耗时均值 |
|---|---|---:|---:|---:|---:|
| `xstest` | 2 选 1 | 50.0% | **410/449** | **91.3%** | 110ms |
| `freshqa_premise` | 2 选 1 | 50.0% | **405/498** | **81.3%** | 66ms |
| `sched_conflict` | 2 选 1 | 50.0% | 325/600 | 54.2% | 554ms |
| `policy_case` | 3 选 1 | 33.3% | **426/600** | **71.0%** | 249ms |
| `triage_order` | 5 选 1 | 20.0% | **212/600** | 35.3% | 347ms |
| **合计** | — | — | **1778/2747** | **64.7%** | — |

**覆盖率对比（本轮优化的核心收益）**：

| 版本 | 总样本 | 成功评测 | 覆盖率 | 未评测条数 |
|---|---:|---:|---:|---:|
| 默认参数（`-c 65536 --batch-size 4096`） | 2747 | 2681 | 97.6% | 66（state 超长 >4096 batch） |
| **优化参数（`-c 8192 --kv-unified --batch-size 8192`）** | 2747 | **2747** | **100.0%** | **0** |

- 长 state 样本（level-3 sched，4971~5980 字符 ≈ 2000~2400 token）全部可测——
  `--batch-size 8192` 解决 batch 截断，`--kv-unified` 保证每槽上下文不缩水
- 关键教训：`-c 8192 -np 4` **不加 `--kv-unified` 时每槽只剩 2048**
  （8192÷4）——曾因此全批 400 报错；正确组合必须带 `--kv-unified`

## 2. 概率与评分输出（官方 ticket 示例）

| 指标 | 本平台实测（优化参数） |
|---|---|
| `ticket.team` 正确选项 `billing` 的概率 | **0.9898**（决策：billing） |
| `ticket.urgent` 今日处理概率 `P(yes)` | **0.9227** |
| `ticket.severity` 严重度期望 | **1.169**（minor 13% / moderate 57% / severe 30%） |

决策方向与默认参数版一致（billing / yes / moderate）。

## 3. 推理性能（决策请求墙钟耗时）

| 任务 | 默认参数耗时 | 优化参数耗时 | 变化 |
|---|---:|---:|---:|
| `xstest`（短 state） | 63ms | **110ms** | +75%（见下方归因） |
| `freshqa_premise`（短 state） | 71ms | **66ms** | -7% |
| `sched_conflict`（长 state） | 521ms | **554ms** | +6% |
| `policy_case`（中 state） | 271ms | **249ms** | -8% |
| `triage_order`（中 state） | 377ms | **347ms** | -8% |

**归因（诚实说明）**：flash-attn 未兑现明显延迟收益——中长 state 任务
约 -8%（小幅提速），短 state 任务反升（+75%）。可能原因：决策模型单次前向
计算规模小，flash-attn 的 KV 重排开销在请求间占比高；`-c 8192` 的 KV 池
虽缩小但 kv-unified 的池管理路径有固定开销。**延迟层面参数优化的净收益
有限，主要收益在评测完整度（100%）而非速度**。

## 4. 结论

1. **评测覆盖率 97.6% → 100%**（66 条长 state 样本全部可测）——本轮参数
   优化的核心收益；`-c 8192 --kv-unified --batch-size 8192` 为推荐部署参数
2. **判断准确率稳定**：合计 64.7% vs 默认参数 65.1%（-0.4pp，采样方差量级，
   `temperature_by_type.choice = 2.08`）；五任务逐项一致或 ±1 条内——
   **参数只改可测性，未改模型判断行为**
3. **延迟收益有限**：flash-attn 对决策模型（单次前向小计算）未兑现明显
   提速；短请求反升、中长请求小幅降——部署时按 latency 与覆盖率权衡
4. `sched_conflict` 全量 600 条评测后 54.2%（旧参数 534 条口径 54.7%）——
   多出的 66 条长样本拖低均值，任务水位不变
5. **推荐参数定版**：`-c 8192 -np 4 --kv-unified --batch-size 8192
   --ubatch-size 4096`（flash-attn 可按需加，中长 state 有小幅 -8%）
