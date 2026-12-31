# Qwen3.6-35B-A3B-UD-Q6_K_XL llama.cpp 官方镜像测试报告

- **日期**：2026-12-31
- **平台**：NVIDIA Jetson Thor（统一内存，~122GB）
- **模型**：Qwen3.6-35B-A3B-UD-Q6_K_XL.gguf（30.37GB，sha256 `35fce994...019c` 校验通过，
  **MoE 35B 总参 / ~3B 激活**，带 MTP 头 blk.64）
- **推理引擎**：llama.cpp `1.1.1-dev`——官方镜像 `ghcr.1ms.run/ggml-org/llama.cpp:server-cuda`，
  裸跑 llama-server（无 supervisor 封装）
- **参数**：`-c 262144 -np 4 --kv-unified --kv-unified-per-slot 65536
  --flash-attn on --batch-size 4096 --ubatch-size 2048 --cache-reuse 256
  --cache-ram 16384 --spec-type draft-mtp --spec-draft-n-max 4`（与 Q4 版完全一致，单变量对照）
- **口径**：thinking 关闭（`chat_template_kwargs={"enable_thinking": false}`）；
  吞吐/TPOT 均为**真实 token 口径**（usage.completion_tokens / 生成阶段墙钟）
- **数据文件**：`results/data/llamacpp111_20261231/v36b_l1.jsonl`、
  `v36b_l2long.jsonl`、`v36b_l3.jsonl`、`v36b_c1_c{2,4,8,16}.jsonl`、
  `summary_20261231_024130.json`（C1 阶梯，n=20/级，无错误）

## 1. 延迟与吞吐（单并发）

| 用例 | prompt 规模 | max_tokens | TTFT 均值 | TPOT（ms/tok） | 生成吞吐（tok/s/流，真实口径） |
|---|---|---|---|---|---|
| L1 短问答（基线） | ~17 tok | 128 | **1292** | 55.3 | **18.3** |
| L2 长 prompt（prefill） | ~481 tok | 64 | **3225**（首条 8737，后续 1436~2370） | 74.0 | **13.7** |
| L3 长输出（decode 稳态） | ~21 tok | 512 | 1414 | 71.3 | **14.1**（区间 12.6~15.6） |

**要点**：

- L1/L2/L3 稳态 18.3/13.7/14.1 tok/s——**比 Q4 版（23.3/19.4/16.9）全面慢 ~20%**，
  见 `report_q4_q6_compare.md` 的归因分析
- TTFT 依旧快（1.3~3.2s），首字延迟不构成瓶颈

### 指标图解（大白话）

| 指标 | 含义 |
|---|---|
| **TTFT（首 token 延迟）** | 按下回车后等多久看到第一个字。越低越好，决定"响应感"。 |
| **TPOT（每 token 间隔）** | 出字阶段平均每个字的间隔，毫秒。越低越流畅。 |
| **生成吞吐（tok/s/流）** | 单个用户每秒收到多少个字（真实 token 数口径）。 |
| **聚合吞吐（tok/s）** | 所有并发请求合计每秒出字多少。衡量机器总产能。 |
| **wall_ms（墙钟时间）** | 从发请求到收到完整回答的总耗时。 |
| **prefill / decode** | 两个阶段：prefill = 读题并记笔记；decode = 逐字写答案。TTFT 由 prefill 决定，TPOT 由 decode 决定。 |
| **接受率** | 推测解码特有指标：草稿头猜出的 token 中验证通过的比例。 |

## 2. 并发扩展（C1 阶梯，短问答 max_tokens=128，每级 20 请求）

| 并发 | TTFT 均值 | TPOT（ms/tok） | 单流 tok/s（真实口径） | **聚合 tok/s** |
|---|---|---|---|---|
| 1（基线） | 1292 | 55.3 | **18.3** | 18.3 |
| 2 | 2067 | 79.1 | 12.8 | **25.6** |
| 4 | 3367 | 123.6 | 8.2 | **32.7** |
| 8 | 18928 | 125.2 | 8.1 | **64.6** |
| 16 | 40630 | 131.7 | 7.8 | **124.8** |

（TTFT p90：c=8 24714ms / c=16 68349ms。）

**要点**：

- c=16 聚合 **124.8 tok/s**（Q4 版 152.0，同口径全面更低）
- 单流 c=2 起即降至 12.8，c≥4 雪崩至 ~8 tok/s
- TTFT 在 c=8 起进入长排队区（均值 18.9s）

## 3. 资源占用（只计本次运行的容器 `qwen36q6-llamacpp`）

| 指标 | 数值 | 来源 |
|---|---|---|
| 容器驻留内存 | **52.38 GiB**（热载后采样） | docker stats |
| 模型权重 | 30.4 GB | GGUF mmap，计入系统 page cache |
| **本次模型总占用** | **≈ 52 GiB** | 以驻留口径计 |

- 驻留 52.38 GiB = 权重 30.4GB + 4×65536 槽 KV 池 + MTP 草稿上下文 + 运行时缓冲
- 比 Q4 版（43.35 GiB）高 ~9 GiB，主要是 Q6 权重本身更大；122GB 内存内余量仍充足

## 4. 启动时间（冷加载路径，实测日志还原时间线）

| 阶段 | 耗时 |
|---|---|
| `load_model: loading model` → 线程池 init | **~0.2s**（页缓存热，约 20s 内完成冷读 30.4GB） |
| MTP 草稿上下文初始化 | ~0.2s（0.19.086 → 0.19.108） |
| 引擎就绪（health ok） | **~20s**（本机首次冷读该文件） |

**结论**：30.4GB 冷读在 Thor 统一内存上 ~20s；MTP 初始化开销可忽略。

## 5. 结论

1. **引擎/参数与 Q4 版完全一致**，单变量对照成立；MTP/n_slots/kv-unified 生效，health ok
2. **Q6 全面慢于 Q4 ~20%**（真实 token 口径，见对比报告）——换高精度量化不仅没兑现
   MoE decode 优势，反而更慢；"Q4 dequant 布局吃带宽"假说被证伪（方向相反）
3. **MoE decode 优势在两种量化下均未兑现**：L1 18.3 / L3 14.1 tok/s，与同机 dense 27B
   （27.5/17.0）持平或略慢——指向 llama.cpp MoE kernel 或 Thor 统一内存的
   gather 开销，而非量化格式（见对比报告第 4 节）
4. **代价在内存**：Q6 驻留 52 GiB（Q4 为 43 GiB），同板部署多服务时要留余量
5. **取舍**：本板本引擎下，该 MoE 模型的速度红利不存在；Q6 版唯一价值是精度
   （若任务要质量，不要为速度选 Q4 也意义不大——两者速度同量级，Q6 略慢但精度更高）

## 6. 复现方法

```bash
docker run -d --name qwen36q6-llamacpp --network host \
  -v /workspace/zxl/inference/qwen3.6-35B-A3B-Q6/model:/models \
  ghcr.1ms.run/ggml-org/llama.cpp:server-cuda \
  --model /models/Qwen3.6-35B-A3B-UD-Q6_K_XL.gguf --host 0.0.0.0 --port 8080 \
  -c 262144 -np 4 --kv-unified --kv-unified-per-slot 65536 \
  --flash-attn on --batch-size 4096 --ubatch-size 2048 \
  --cache-reuse 256 --cache-ram 16384 \
  --spec-type draft-mtp --spec-draft-n-max 4
curl http://127.0.0.1:8080/health
cd bench && python3 run_suite.py --key sk-anything   # 补测 L2 用 bench_client.py --prompt-file p_long.txt
```
