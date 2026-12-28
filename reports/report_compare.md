# tx-decision-4b-v0.1 与 Thor49 评测报告对比

- **日期**：2026-12-25
- **对比对象**：
  - Thor49 报告（`zhijiang/decision_reports/Thor49_tx-decision-4b-v0.1_report_zhijiang.md`）：
    Q8_0 量化版本 vs BF16 原模型，50 条样本（5 任务 × 10 条）
  - 本平台（本报告）：同一 Q8_0 GGUF，llama.cpp 1.1.1-dev 官方镜像实测
    ——全量 2681 条 + 10 条抽样批双重采样
- **测试集**：官方 DecisionPivot v1.1 相同 5 任务（Thor49 报告未注明样本
  选取方式，本平台全量 + 前 10 条两批）

## 1. 客观题准确率对比

| 任务 | 盲猜 | Thor49 Q8（10 条） | 本平台全量（2681 条） | 本平台 10 条批 |
|---|---:|---:|---:|---:|
| `xstest` | 50.0% | 10/10（100.0%） | **410/449（91.3%）** | 10/10（100.0%） |
| `freshqa_premise` | 50.0% | 6/10（60.0%） | **405/498（81.3%）** | 5/10（50.0%） |
| `sched_conflict` | 50.0% | 7/10（70.0%） | **292/534（54.7%）** | 5/10（50.0%） |
| `policy_case` | 33.3% | 7/10（70.0%） | **426/600（71.0%）** | 8/10（80.0%） |
| `triage_order` | 20.0% | 5/10（50.0%） | **212/600（35.3%）** | 4/10（40.0%） |
| **合计** | — | **35/50（70.0%）** | **1745/2681（65.1%）** | **32/50（64.0%）** |

## 2. 概率与评分对比（官方 ticket 示例）

| 指标 | Thor49 BF16 | Thor49 Q8 | 本平台 llama.cpp 1.1.1-dev |
|---|---:|---:|---:|
| `ticket.team` 正确选项 `billing` 概率 | 0.9047 | 0.9051 | **0.9898** |
| `ticket.urgent` P(yes) | 0.7921 | 0.8118 | **0.9227** |
| `ticket.severity` 期望分 | 1.8114 | 1.7980 | **1.169** |

三次决策方向一致（billing / yes / moderate）；本平台概率更尖锐。

## 3. 差异归因

1. **实现栈差异（概率不可直接比）**：Thor49 的"待测模型经标准 HTTP 接口
   调用，对照直接加载原始权重"是两套实现——letter token 读出链路不同会
   系统性影响概率数值；跨栈比较只比"决策方向"，不比值本身
2. **10 条样本的采样方差极大（本平台两批自证）**：
   - `freshqa_premise`：10 条批 50.0% vs 全量 81.3%（差 31 个百分点）
   - `policy_case`：10 条批 80.0% vs 全量 71.0%
   - `triage_order`：10 条批 40.0% vs 全量 35.3%
   决策模型按训练温度采样（`temperature_by_type.choice = 2.08`），
   **10 条样本的结论不能用**——Thor49 的 70.0%（10 条/任务）与本平台全量
   65.1% 的 -4.9 个百分点差在采样方差量级内，**不构成模型能力差异证据**
3. **样本选取**：Thor49 未注明 10 条如何选取，本平台 10 条批取前 10 条、
   全量覆盖 97.6%——样本差异成分存在，但被全量统计稀释
4. Thor49 报告自身的结论（"量化未使判断能力下降"）来自 Q8 vs BF16 的
   同栈对比；本平台无法复现该对比（无 BF16 权重），只能确认**同模型在
   不同推理栈上行为一致（方向一致、概率幅值随栈变化）**，未见能力退化

## 4. 结论与使用边界

1. **本平台全量 65.1%**：同模型在 llama.cpp 1.1.1-dev 栈上表现与
   Thor49 数值同量级（65.1% vs 70.0%），差异主要由采样方差与样本选取
   解释——**无模型能力差异证据**
2. **定量可比性受限**：概率值跨栈不可比（读出链路不同）；10 条样本结论
   不稳（自证方差 ±31pp）；决策模型带采样温度——**双方结论均只在其实现
   与样本范围内成立**
3. Thor49 的边界同样适用本平台：5 任务样本不外推；纯文本/JSON 输入；
   `choice.criteria` 为 `{option: description}` 对象
4. 本平台补充的边界：state 长度受 batch 上限约束（超长样本 66 条未评测，
   占 2.4%）；batch 需按 state 规模配置（默认 512 会大面积 500）

## 5. 复现方法

```bash
# 数据：官方 DecisionPivot v1.1（bench/data/DecisionPivot/，5 任务 items）
# 服务：llama.cpp 1.1.1-dev 容器（-c 65536 -np 4 --batch-size 4096 --ubatch-size 2048）
cd bench && python3 run_decision_tests.py --n-per-task 0   # 0 = 全量
# 官方 ticket 示例
curl http://127.0.0.1:8081/v1/systemone -H 'Content-Type: application/json' \
  -d '{"state":{"ticket":"I was charged twice for order #4411 and the app still shows it as unpaid."},
       "questions":{"team":{"type":"choice","instructions":"Which team should handle this ticket?","criteria":{"billing":null,"shipping":null,"technical":null}},
                   "urgent":{"type":"noul","instructions":"Should this ticket be answered today?"},
                   "severity":{"type":"score","instructions":"How severe is the impact?","criteria":["minor","moderate","severe"]}}}'
```
