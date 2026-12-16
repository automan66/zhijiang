# Qwen3.8-27B-UD-Q4_K_XL 推理性能测试报告

- **日期**：2026-12-16
- **平台**：NVIDIA Jetson Thor（统一内存，~122GB），llm-inference-benchmark:1.0 镜像
- **模型**：Qwen3.8-27B-UD-Q4_K_XL.gguf（17.66GB，sha256 校验通过）
- **配置**：镜像默认参数（`args: []`，未做并行/KV 优化），`--runtime nvidia --network host`
- **数据文件**：`results/summary_20261215_034118.json`、`results/tegrastats_20261215_034118.log`

## 1. 延迟与吞吐（单并发）

三个用例分别覆盖短基线、prefill（读题）、decode（写题）三个维度：

| 用例 | prompt 规模 | max_tokens | TTFT 均值 | TPOT（ms/tok） | 生成吞吐（tok/s/流） |
|---|---|---|---|---|---|
| L1 短问答（基线） | ~60 tok | 128（实际生成 ~65） | **3134**（p50 2950 / p90 5525 / p99 5868） | 114.0 | **8.8** |
| L2 长 prompt（prefill） | ~2950 tok（20 段重复文本） | 64 | **1732**（热态重测 1781） | **66.0** | **15.2** |
| L3 长输出（decode 稳态） | ~60 tok | 512（实际生成 ~507） | 3206 | 130.7 | **7.6** |

> 说明：吞吐按 usage 返回的真实 token 数统计（summary JSON 中的
> tpot_ms/out_tok_s 为字符级口径，仅供参考）。

**要点**：

- **prefill 不是瓶颈**：把 prompt 拉长到 2950 tok，TTFT 反而比短问答更低
  （1.7s vs 3.1s），说明读题极快。
- **decode 是短板**：短问答稳态出字 8.8 tok/s，写长文时进一步降到 7.6 tok/s
  （TPOT 114→131ms），交互场景偏慢。
- L2 原有一版"中等 prompt"用例数据与基线雷同、且原设计意图（长 prompt）
  已由本表 L2 覆盖，删除以保持表格简洁。

### 指标图解（大白话）

| 指标 | 含义 |
|---|---|
| **TTFT（首 token 延迟）** | 按下回车后等多久看到第一个字。越低越好，决定"响应感"。 |
| **TPOT（每 token 间隔）** | 出字阶段平均每个字的间隔，毫秒。66ms ≈ 每秒 15 个字。越低越流畅。 |
| **生成吞吐（tok/s/流）** | 单个用户每秒收到多少个字。 |
| **聚合吞吐（tok/s）** | 所有并发请求合计每秒出字多少。衡量机器总产能。 |
| **wall_ms（墙钟时间）** | 从发请求到收到完整回答的总耗时。 |
| **prompt_tokens / completion_tokens** | 你的问题切成多少个"字"，回答生成多少个"字"（真实 token 数，来自接口 usage）。 |
| **prefill / decode** | 两个阶段：prefill = 读题并记笔记；decode = 逐字写答案。TTFT 由 prefill 决定，TPOT 由 decode 决定。 |
| **预热（warm-up）** | 刚加载完的模型第一条请求偏慢（首推图优化、缓存初始化），正式计时前先发一条短请求。 |
| **p50 / p90 / p99** | 分位数：p90=90% 的请求在此时长内完成。p99 看最差情况，p50 看典型情况。 |

**要点**：

- TTFT 波动大（min 1.6s ~ max 5.9s），p90 以上明显劣化；长 prompt 的 TTFT（1.7s）
  与短 prompt 相当甚至更低，**prefill 不是瓶颈**。
- 稳态生成吞吐 7.6~8.8 tok/s/流；输出越长 TPOT 略升（114→131ms，7.6 vs 8.8 tok/s）。

## 2. 并发扩展（C1 阶梯，短问答 max_tokens=128，每级 20 请求）

| 并发 | TTFT 均值 | TPOT（ms/tok） | 单流 tok/s | **聚合 tok/s** |
|---|---|---|---|---|
| 1（基线） | 3134 | 114.0 | 8.8 | 8.8 |
| 2 | **2411** | **73.2** | **13.7** | **27.3** |
| 4 | 3234 | 104.3 | 9.6 | **38.3** |
| 8 | 11458 | 106.0 | 9.4 | 75.4 |
| 16 | 20499 | 103.5 | 9.7 | **154.6** |

**要点**：

- **并发 2 是单流体验甜点**：TTFT 反降（批处理收益），单流吞吐提升 55%。
- 聚合吞吐随并发近似线性扩展（c=16 时 154.6 tok/s，约基线的 17.6 倍）；
  但 TTFT 从 3s 劣化到 20s（排队 + KV 争用）。
- 若追求单请求低延迟：并发 2~4；若追求总吞吐：并发 8~16。

## 3. 资源占用（只计本次运行的容器 `llm-benchmark-qwen`）

| 指标 | 数值 | 来源 |
|---|---|---|
| 容器驻留内存 | **9.567 GiB** | docker stats（= llama-server 进程 RSS） |
| 模型权重 | 17.6 GB | GGUF mmap，计入系统 page cache，不算进程 RSS |
| **本次模型总占用** | **≈ 27 GB** | 两项之和 |
| CPU 平均占用（13 核均值） | 均值 20%（15%~38%） | tegrastats |

内存构成：

- llama-server 进程驻留 ~9.7GB：按默认 `n_ctx_slot = 262144` 预留的 KV 池
  （unified KV 按需 commit）+ 计算缓冲；压测期间 prompt cache 条目
  （每条 ~600MB）与计算缓冲使驻留进一步上升
- 模型权重 17.6GB 走 mmap，计入系统 page cache，容器停止后即释放
- 注意：tegrastats 的 "RAM used"（均值 70.5GB / 峰值 75.8GB）是**整板**
  口径，混有板卡上其他长期容器的占用，不能作为本模型的资源结论；本模型
  的准确口径是上表（总占用 ~27GB / 122GB，余量充足，未触及
  `mem_headroom_gb: 8` 的拒绝线）。

资源指标补充：

| 术语 | 含义 |
|---|---|
| **RSS（驻留内存）** | 进程实际占用的内存。llama-server 的 ~9.7GB 就是它。 |
| **mmap / page cache** | 模型权重"按需映射"进内存，文件页算系统缓存不算进程内存；容器一停就释放。 |
| **KV 池** | 模型"阅读理解笔记"（键值缓存）的预分配空间，按上下文长度预留、按需占用。 |
| **mem_headroom_gb** | 配置的内存安全余量，可用内存低于"模型占用 + 8GB"时服务拒载防 OOM。 |
| **CPU 平均占用** | 13 个核的平均忙碌度，衡量 CPU 侧负载（本机瓶颈实际在 GPU/内存带宽）。 |

## 4. 启动时间（冷加载路径，实测日志还原时间线）

| 阶段 | 时刻 | 耗时 |
|---|---|---|
| `llm_inference` 进程启动 | 03:37:25.3 | — |
| 组件就绪、autoload 开始 | 03:37:29.3 | +4.0s |
| 模型 ready（8 轮轮询确认） | 03:37:43.9 | **+14.6s** |
| `/health` 返回 loaded、可服务 | 03:37:44~45 | **全程 ~18.6s** |

拆解：

- **进程启动 → 开始加载 ~4s**：组件初始化、路由/网关就绪
- **模型加载本身 ~14.6s**：其中 llama-server 启动到 `load_model` 入口就花了
  **13.5s**——解析 17.6GB GGUF 的文件头与 tensor 元数据是主要开销；权重走
  mmap，几乎瞬时（本次文件页缓存是热的）
- **ready → 可接受请求**：立即；首请求 TTFT 1.7~5.4s 属首次推理预热，与加载无关

**结论**：Thor 上 17.6GB 的 Q4 模型冷启动约 **15~19s**，属于很快的水平。
若模型文件首次从磁盘冷读（无页缓存），加载时间会明显增加。

启动指标补充：

| 术语 | 含义 |
|---|---|
| **autoload** | 配置项：容器启动后自动把模型加载就绪，不用手工发 load 请求。 |
| **ready（轮询确认）** | 加载进程反复探测 llama-server 的就绪状态，探测通过才算数。 |
| **GGUF 头部解析** | 读模型文件头部的结构与 tensor 清单。17.6GB 文件这一步就要 13.5s，是加载的主要开销。 |
| **页缓存（热/冷）** | 模型文件被读过的话就留在系统缓存里，再加载几乎是"零成本"；首次冷读则要真读一遍磁盘。 |

另：日志显示 `auto_unload.idle_s: 0`，模型就绪后不因空闲卸载，常驻内存
即第 3 节的 ~54GB 口径。

## 5. 结论

1. **生成速度是主要短板**：单流 ~8-9 tok/s 属 Q4 27B 级模型在 Thor 上的正常水平，
   但对交互式场景偏慢；批处理（并发≥2）能摊薄固定开销。
2. **TTFT 优秀**：短/长 prompt 均在 1.7~3.5s，长文本 prefill 不是瓶颈。
3. **并发扩展性好**：聚合吞吐近线性至 c=16（154 tok/s），值得按业务并发量选择档位。
4. **内存余量充足**，`mem_headroom_gb: 8` 配置对本模型无风险。
5. 本测试未启用文档中 Qwen3.6-35B 的并行/KV 优化参数；若需更高吞吐，
   可试 `aliases.model.args` 加 `--parallel N --kv-unified --cache-reuse 256` 等验证。

## 6. 复现方法

```bash
# 1. 环境：模型+manifest 在 models/，配置 llm-inference.yaml（业务 key 已替换）
# 2. 启动
docker run -d --name llm-benchmark-qwen --runtime nvidia --network host \
  -v /workspace/zxl/inference/qwen3.8-27B-Q4/models:/workspace/models \
  -v /workspace/zxl/inference/qwen3.8-27B-Q4/llm-inference.yaml:/opt/llm-inference/etc/llm-inference.yaml:ro \
  -v /workspace/zxl/inference/qwen3.8-27B-Q4/logs:/workspace/logs \
  llm-inference-benchmark:1.0
# 3. 等待 loaded
curl http://127.0.0.1:8080/health
# 4. 跑套件（tegrastats 自动后台采样）
cd bench && python3 run_suite.py --key ***REDACTED*** \
  --results ../results
```
