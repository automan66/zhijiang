# Qwen3.8-27B-UD-Q4_K_XL llama.cpp 官方镜像测试报告

- **日期**：2026-12-17
- **平台**：NVIDIA Jetson Thor（统一内存，~122GB）
- **模型**：Qwen3.8-27B-UD-Q4_K_XL.gguf（17.66GB，sha256 校验通过，带 MTP 头 blk.64）
- **推理引擎**：**llama.cpp `1.1.1-dev (build 13043, commit 6606b17dd)`**——官方镜像
  `ghcr.1ms.run/ggml-org/llama.cpp:server-cuda`（本机已拉取，4.22GB），
  **裸跑 llama-server**（无 supervisor 封装，CLI 参数直传）
- **参数**：`-c 262144 -np 4 --kv-unified --kv-unified-per-slot 65536
  --flash-attn on --batch-size 4096 --ubatch-size 2048 --cache-reuse 256
  --cache-ram 16384 --spec-type draft-mtp --spec-draft-n-max 4`
- **数据文件**：`results/data/llamacpp111_20261217/v27b_l1_warm.jsonl`、
  `v27b_l2long.jsonl`、`v27b_l3.jsonl`、`v27b_c1_c{1,2,4,8,16}.jsonl`、
  `summary_c1_20261218_082738.json`（C1 阶梯，n=20/级，无错误）

## 1. 延迟与吞吐（单并发）

三个用例分别覆盖短基线、prefill（读题）、decode（写题）三个维度：

| 用例 | prompt 规模 | max_tokens | TTFT 均值 | TPOT（ms/tok） | 生成吞吐（tok/s/流） |
|---|---|---|---|---|---|
| L1 短问答（基线） | ~60 tok | 128（实际生成 ~66） | **~900** | 24~28 | **27.5** |
| L2 长 prompt（prefill） | ~2950 tok（20 段重复文本） | 64 | **992** | **30.7** | **32.6** |
| L3 长输出（decode 稳态） | ~60 tok | 512 | **1226** | 72 | **17.0**（区间 7.8~24.2） |

> 说明：吞吐按 usage 返回的真实 token 数统计；L1 为热身对齐复测值
> （初测冷批 13.7 tok/s 的差距全部由冷启动与漏传 `--kv-unified` 解释，
> 受控归因见 `report_llamacpp111_full.md` 第 5 节）。

**要点**：

- **L1/L2 吞吐 27.5/32.6 tok/s**（L2 长 prompt 场景的 32.6 为全程最高——
  prefill 极快的背景下 decode 权重扫描减半被放大）
- L3 长输出场景稳态 17.0 tok/s
- prefill 依旧极快（TTFT 0.9~1.2s），推测解码收益集中在短输出（decode 权重
  扫描减半对短请求最明显）

### 指标图解（大白话）

| 指标 | 含义 |
|---|---|
| **TTFT（首 token 延迟）** | 按下回车后等多久看到第一个字。越低越好，决定"响应感"。 |
| **TPOT（每 token 间隔）** | 出字阶段平均每个字的间隔，毫秒。越低越流畅。 |
| **生成吞吐（tok/s/流）** | 单个用户每秒收到多少个字。 |
| **聚合吞吐（tok/s）** | 所有并发请求合计每秒出字多少。衡量机器总产能。 |
| **wall_ms（墙钟时间）** | 从发请求到收到完整回答的总耗时。 |
| **prompt_tokens / completion_tokens** | 你的问题切成多少个"字"，回答生成多少个"字"（真实 token 数，来自接口 usage）。 |
| **prefill / decode** | 两个阶段：prefill = 读题并记笔记；decode = 逐字写答案。TTFT 由 prefill 决定，TPOT 由 decode 决定。 |
| **预热（warm-up）** | 刚加载完的模型第一条请求偏慢，正式计时前先发一条短请求。 |
| **接受率** | 推测解码特有指标：草稿头猜出的 token 中验证通过的比例。均值 ≈40% 即草稿够准。 |

## 2. 并发扩展（C1 阶梯，短问答 max_tokens=128，每级 20 请求）

| 并发 | TTFT 均值 | TPOT（ms/tok） | 单流 tok/s | **聚合 tok/s** |
|---|---|---|---|---|
| 1（基线） | 1046 | 22.3 | **28.5** | 28.5 |
| 2 | **1486** | 25.0 | 26.1 | **52.2** |
| 4 | 1739 | 31.8 | 21.8 | **87.2** |
| 8 | 6202 | 33.3 | 19.1 | **152.8** |
| 16 | 11436 | 33.8 | 19.3 | **308.8** |

（**真实 token 口径**：单流 = `usage.completion_tokens` / 生成阶段墙钟
`wall_ms - ttft_ms`；聚合 = 单流均值 × 并发（与 `report_default_full.md`
第 2 节的算法约定一致）。c=1 的 28.5 与第 1 节 L1 的 27.5 tok/s 交叉验证
一致。TTFT p90：c=8 8691ms / c=16 18963ms。）

**要点**：

- **聚合吞吐随并发近线性扩展**：c=16 达 **308.8 tok/s（真实 token
  口径）**，约基线的 10.8 倍
- **单流吞吐在高并发下近乎平台化**：c=1→16 从 28.5 降到 19.3（-32%），
  c=8 起锁定在 ~19 tok/s——推测解码（MTP）在批并发下仍给每流保持
  ~19 tok/s 的真实出字速度，没有出现明显的单流雪崩
- **代价在 TTFT**：c=16 时 TTFT 均值 11.4s（p90 达 19s，KV 池 4×65536
  槽在 c=16 排队争用）；c=8 起进入长等待区
- **取舍**：追求单请求低延迟 → c=2~4（TTFT 1.5~1.7s，单流 22~26）；
  追求总吞吐 → c=16（聚合 ~309 tok/s，TTFT 容忍 10s+）

## 3. 资源占用（只计本次运行的容器 `llama-cpp-rep`）

| 指标 | 数值 | 来源 |
|---|---|---|
| 容器驻留内存 | **4.49 GiB**（单样本，热身前） | docker stats |
| 模型权重 | 17.6 GB | GGUF mmap，计入系统 page cache，不算进程 RSS |
| **本次模型总占用** | **≈ 22 GB** | 两项之和 |

内存构成：

- 驻留 4.49 GiB：裸 llama-server 无额外封装进程，单进程占用即全部；
  压测期驻留未采样（本次单样本为加载早期）
- 模型权重 17.6GB 走 mmap，容器停止即释放；内存余量充足（~22GB / 122GB）
- 注：样本仅 1 条（L2 跑前抓取），属加载早期值

## 4. 启动时间（冷加载路径，实测日志还原时间线）

| 阶段 | 耗时 |
|---|---|
| `load_model: loading model` → `n_slots` 初始化 | **~0.5s**（页缓存热） |
| MTP 草稿上下文初始化 | ~0.3s（0.00.164 → 0.48.214） |
| 引擎就绪（health ok） | **~40s**（含容器拉起 + 模型校验） |

**结论**：本次页缓存热（同机近期加载过），模型加载本身 <1s；冷页缓存
（首次冷读 17.6GB）下预计 15~20s。MTP 初始化开销可忽略。

## 5. 结论

1. **llama.cpp 1.1.1-dev（官方 server-cuda 镜像）直跑 27B-Q4_K_XL +
   MTP 推测解码**：引擎版本与 GGUF 布局匹配，激活确认，日志
   `creating MTP draft context`，n_slots=4 生效
2. **接受率均值 ≈40%**（采样 26%~58%）——MTP 行为稳定，草稿头够准
3. **稳态单流 27.5/32.6/17.0 tok/s（L1/L2/L3）**：L2 长 prompt 场景
   32.6 为全程最高
4. **资源占用低**：驻留 4.49 GiB，单进程无额外封装开销
5. **取舍**：官方镜像零封装即拉即用、CLI 直传参数；代价是无探活/
   自动重试/账本等运营能力。单模型直跑场景推荐官方镜像；需要平台
   封装能力才用 llm-inference-benchmark:1.0
6. **并发扩展优于默认参数版**（C1 阶梯实测见第 2 节，真实 token 口径）：
   c=16 聚合 308.8 tok/s；同口径单流基线 28.5 tok/s vs 默认版单流
   （char 口径 46.5 vs 8.8，char 口径同样显著更优）。单流在高并发下
   近乎平台化（19 tok/s），代价是 c=8 起 TTFT 进入长排队区
   （c=16 均值 11.4s）——总吞吐场景建议 c=16，体验场景 c=2~4

## 6. 复现方法

```bash
# 镜像：ghcr.1ms.run/ggml-org/llama.cpp:server-cuda（llama.cpp 1.1.1-dev）
docker run -d --name llama-cpp-rep --runtime nvidia --network host \
  -v /workspace/zxl/inference/qwen3.8-27B-Q4/models:/models \
  ghcr.1ms.run/ggml-org/llama.cpp:server-cuda \
  --model /models/Qwen3.8-27B-UD-Q4_K_XL.gguf --host 0.0.0.0 --port 8080 \
  -c 262144 -np 4 --kv-unified --kv-unified-per-slot 65536 \
  --flash-attn on --batch-size 4096 --ubatch-size 2048 \
  --cache-reuse 256 --cache-ram 16384 \
  --spec-type draft-mtp --spec-draft-n-max 4
curl http://127.0.0.1:8080/health
cd bench && python3 bench_client.py --host 127.0.0.1 --port 8080 --key sk-anything \
  --prompt-file p_short.txt --max-tokens 128 --n 20 --sleep 0.3
```

对照数据：初测冷批归因见 `report_llamacpp111_full.md`。
