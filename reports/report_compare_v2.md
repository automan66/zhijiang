# tx-decision-4b-v0.1 与 Thor49 评测报告对比（优化参数版）

- **日期**：2026-12-25
- **对比对象**：
  - Thor49 报告（`zhijiang/decision_reports/Thor49_tx-decision-4b-v0.1_report_zhijiang.md`）：
    Q8_0 vs BF16，50 条样本（5 任务 × 10 条）
  - 本平台默认参数版（`report_compare.md`）：`-c 65536 --batch-size 4096`，覆盖率 97.6%
  - 本平台优化参数版（本报告）：`-c 8192 --kv-unified --batch-size 8192`，
    覆盖率 100%（`report_self_v2.md` 为详细数据）
- **测试集**：官方 DecisionPivot v1.1（Thor49 报告未注明样本选取方式）

## 1. 客观题准确率对比

| 任务 | 盲猜 | Thor49 Q8（10 条） | 本平台默认参数 | **本平台优化参数（2747 条全量）** |
|---|---:|---:|---:|---:|
| `xstest` | 50.0% | 10/10（100.0%） | 410/449（91.3%） | **410/449（91.3%）** |
| `freshqa_premise` | 50.0% | 6/10（60.0%） | 405/498（81.3%） | **405/498（81.3%）** |
| `sched_conflict` | 50.0% | 7/10（70.0%） | 292/534（54.7%） | **325/600（54.2%）** |
| `policy_case` | 33.3% | 7/10（70.0%） | 426/600（71.0%） | **426/600（71.0%）** |
| `triage_order` | 20.0% | 5/10（50.0%） | 212/600（35.3%） | **212/600（35.3%）** |
| **合计（评测覆盖口径）** | — | **35/50（70.0%）** | **1745/2681（65.1%）** | **1778/2747（64.7%）** |

## 2. 概率与评分对比（官方 ticket 示例）

| 指标 | Thor49 BF16 | Thor49 Q8 | 本平台（优化参数） |
|---|---:|---:|---:|
| `ticket.team` 正确选项 `billing` 概率 | 0.9047 | 0.9051 | **0.9898** |
| `ticket.urgent` P(yes) | 0.7921 | 0.8118 | **0.9227** |
| `ticket.severity` 期望分 | 1.8114 | 1.7980 | **1.169** |

决策方向与默认参数版一致；概率幅值跨实现栈不可直接比（见第 3 节）。

## 3. 差异归因

1. **实现栈（概率不可比）**：Thor49 的"待测经 HTTP 接口 / 对照直接加载权重"
   是两套实现，letter token 读出链路不同——概率值只比方向不比值；本平台
   三个版本（默认/优化/抽测）决策方向全部一致
2. **参数切换已确认不影响判断**：默认参数 65.1% vs 优化参数 64.7%
   （-0.4pp，采样方差量级）；`sched_conflict` 54.7%→54.2% 的差异来自
   66 条长样本补测（534→600 条口径变化）而非参数效应——**参数只改可测性，
   不改判断行为**（`report_self_v2.md` 第 1 节）
3. **10 条样本的方差警示（沿用 report_compare.md 自证）**：本平台
   `freshqa_premise` 10 条批 50.0% vs 全量 81.3%——Thor49 的 70.0%（10 条/任务）
   与本平台全量 64.7% 的差在采样方差量级，**不构成模型能力差异证据**
4. Thor49 报告结论（"量化未使判断能力下降"）在其同栈对比内成立；本平台
   无法复现 Q8 vs BF16（无 BF16 权重），只能确认**同模型跨栈行为一致**

## 4. 结论与使用边界

1. **优化参数版定版推荐**：覆盖率 100%（vs 97.6%）、准确率持平
   （64.7% vs 65.1%）、`sched_conflict` 全量 600 条口径统一——
   部署参数推荐 `-c 8192 --kv-unified --batch-size 8192`（详见
   `report_self_v2.md` 第 4 节）
2. **跨平台结论稳健**：Thor49 平台（70.0%，10 条）vs 本平台全量
   （64.7%，2747 条）——采样方差 + 样本选取 + 实现栈差异均解释得掉，
   未见模型能力差异
3. 边界沿用：5 任务不外推；纯文本/JSON 输入；`choice.criteria` 为
   `{option: description}`；超长样本不再有（覆盖率 100%）
4. 平台补充：`-c 8192 -np 4` 必须配 `--kv-unified`（否则每槽 2048 上下文，
   全批 400）；batch 默认 512 会因长 state 大面积 500

## 5. 复现方法

```bash
# 数据：bench/data/DecisionPivot/（官方 v1.1，5 任务 items）
# 服务：优化参数容器（-c 8192 -np 4 --kv-unified --batch-size 8192 --ubatch-size 4096）
cd bench && python3 run_decision_tests.py --n-per-task 0
# 官方 ticket 示例（决策方向与默认参数版一致）
curl http://127.0.0.1:8081/v1/systemone -H 'Content-Type: application/json' \
  -d '{"state":{"ticket":"I was charged twice for order #4411 and the app still shows it as unpaid."},
       "questions":{"team":{"type":"choice","instructions":"Which team should handle this ticket?","criteria":{"billing":null,"shipping":null,"technical":null}},
                   "urgent":{"type":"noul","instructions":"Should this ticket be answered today?"},
                   "severity":{"type":"score","instructions":"How severe is the impact?","criteria":["minor","moderate","severe"]}}}'
```
