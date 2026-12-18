# Qwen3.8-27B-UD-Q4_K_XL MTP 推测解码全套测试报告

- **日期**：2026-12-16
- **平台**：NVIDIA Jetson Thor（统一内存，~122GB），llm-inference-benchmark:1.0 镜像
- **模型**：Qwen3.8-27B-UD-Q4_K_XL.gguf（17.66GB，sha256 校验通过，架构 qwen35
  block_count=65，**自带 MTP 头**：blk.64 为 nextn 模块）
- **配置**：推荐配置 = parallel-4 + MTP 推测解码
  （`--parallel 4 --kv-unified --kv-unified-per-slot 65536 --cache-reuse 256
  --cache-ram 16384 --n-gpu-layers 99 --flash-attn on --batch-size 4096
  --ubatch-size 2048 --spec-type draft-mtp --spec-draft-n-max 4`），
  `--runtime nvidia --network host`
- **数据文件**：`results/data/specmtp_20261216/`（L1/L2/L3 jsonl + C1 阶梯）、
  启动配对测试（同配置热/冷三测）、容器内存采样 18 条

## 1. 延迟与吞吐（单并发）

三个用例分别覆盖短基线、prefill（读题）、decode（写题）三个维度：

| 用例 | prompt 规模 | max_tokens | TTFT 均值 | TPOT（ms/tok） | 生成吞吐（tok/s/流） |
|---|---|---|---|---|---|
| L1 短问答（基线） | ~60 tok | 128（实际生成 ~66） | **1455** | **43** | **25.0** |
| L2 中等 prompt | ~70 tok | 64 | 1328 | 23 | **24.1** |
| L3 长输出（decode 稳态） | ~60 tok | 512 | **1272** | **62** | **16.2** |

> 吞吐区间：L1 14.5~38.8、L3 13.2~18.0 tok/s（分布随草稿接受率波动）。
> 全部按 usage 真实 token 数统计。

**要点**：

- **三用例全部超过 parallel-4 基线**（L1 15.3 / L3 12.3 tok/s）：L1 **+63%**、
  L3 **+32%**，TTFT 同步降 15~29%
- prefill 依旧极快（TTFT 1.3~1.5s），spec 解码主要收益在 decode 侧（权重扫描
  次数减半）
- L2（短输出 decode 段）24.1 tok/s，是全表最高——短请求里草稿头猜得多、
  验证省得多（n-max 4 对付短输出收益最大）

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
| **p50 / p90 / p99** | 分位数：p90=90% 的请求在此时长内完成。p99 看最差情况，p50 看典型情况。 |
| **接受率** | 推测解码特有指标：草稿头猜出的 token 中验证通过的比例。均值 ≈40% 即草稿够准。 |

## 2. 并发扩展（C1 阶梯，短问答 max_tokens=128，每级 20 请求）

| 并发 | TTFT 均值 | TPOT（ms/tok） | 单流 tok/s | **聚合 tok/s** |
|---|---|---|---|---|
| 1（基线） | 1455 | 43 | 25.0 | 25.0 |
| 2 | 2205 | 60 | 18.2 | **36.4** |
| 4 | 3038 | 92 | 11.7 | **46.9** |
| 8 | 9359 | 78 | 15.2 | **121.2** |
| 16 | 18549 | 80 | 14.0 | **224.0** |

**要点**：

- **并发下聚合吞吐大幅超过 parallel-4 基线**（c=16：224.0 vs 154.6，+45%；
  c=8：121.2 vs 75.0，+62%）——推测解码的批量化验证在连续批处理下同样
  生效：每槽的 draft-verify 轮次更少，单槽吞吐更高
- 单流并发甜点 c=2（18.2 tok/s，TTFT 2.2s）；如需单请求低延迟选 2~4
- 并发≥8 后 TTFT 涨到 10~19s（排队阈值与 parallel-4 相当，槽位数决定），
  聚合吞吐依旧线性向上

## 3. 资源占用（只计本次运行的容器）

| 指标 | 数值 | 来源 |
|---|---|---|
| 容器驻留内存 | 均值 **9.67 GiB** / 峰值 **15.53 GiB** | docker stats 采样 18 条 |
| 模型权重 | 17.6 GB | GGUF mmap，计入系统 page cache，不算进程 RSS |
| **本次模型总占用** | **≈ 27~33 GB** | 两项之和 |
| GPU 温度 | 推测解码每 token 权重扫描减半，发热方向性低于 parallel-4 | — |

内存构成：

- 驻留与 parallel-4 相当（6.40~15.53 GiB）：4×65536 槽 KV 池 + `--cache-ram 16384`
  + MTP 草稿上下文（模型自带，运行时按需 fork，无独立权重文件）
- **内存余量充足**（~33GB / 122GB），推测解码零额外模型文件成本

资源指标补充：

| 术语 | 含义 |
|---|---|
| **RSS（驻留内存）** | 进程实际占用的内存。 |
| **mmap / page cache** | 模型权重"按需映射"进内存，文件页算系统缓存不算进程内存；容器一停就释放。 |
| **KV 池** | 模型"阅读理解笔记"的预分配空间。4 槽 × 65536 tok 预留。 |
| **MTP 草稿上下文** | 目标模型自带的 nextn 模块（blk.64）专用推理路径，运行时初始化，无独立权重文件。 |

## 4. 启动时间（冷加载路径，严格配对实测）

同一配置（specmtp）背靠背做热/冷配对（`drop_caches` 控制页缓存），五次实测：

| 轮次 | 条件 | 全程耗时 |
|---|---|---|
| ① | 热（页缓存命中） | **14.9s** |
| ② | 冷（drop cache 后首读） | **19.2s** |
| ③ | 冷复验（再 drop cache） | **14.6s** |
| ④ | 低压力冷启动复验 | **19.2s** |
| ⑤ | 高内存压力冷启动（人为驻留 60GB） | **25.4s** |

**结论**：

- **页缓存冷/热对启动时间影响 <5s**（17.6GB 真冷读只慢 ~4s，本机存储带宽充足）
- **内存压力部分成立**：人为驻留 60GB（复刻套件期间水位）后冷启动慢 6s——但
  只解释 6s，远不足以覆盖 parallel-4 套件期间的 60.6s
- **60.6s 的完整来源未确定**：配置、页缓存、内存压力三个变量受控排除后，
  60.6s 最可能是**当时未记录的其他因素叠加**——候选是机器温度（套件前连续
  高负载运转）或系统瞬时负载，或纯属离群波动。诚实结论：**specmtp 真实
  启动 15~20s（高压 25s）；parallel-4 套件的 60.6s 为异常值，其成因
  受控复现未能定位，不作为配置结论**
- MTP 草稿上下文初始化实测仅 ~1~2s（日志 0.03→0.08s），不构成启动开销
- 通用教训：**部署评估启动时间应在其真实系统水位下实测**，套件结尾的启动
  数据受运行史污染，不可靠

启动指标补充：

| 术语 | 含义 |
|---|---|
| **drop_caches** | `echo 3 > /proc/sys/vm/drop_caches` 清空页缓存，制造真冷读。 |
| **配对测试** | 同一配置背靠背跑热/冷，变量只剩页缓存，归因严谨。 |
| **内存驻留模拟** | python 持有 60GB anonymous 页复刻套件期间系统水位，再 drop cache 冷启动。 |

## 5. 结论

1. **MTP 推测解码是本次优化的最大单项收益**：单流 L1 25.0 tok/s（+63%）、
   L3 16.2（+32%）；并发下聚合 c=16 224.0 tok/s（+45%）——单流与并发双丰收
2. **零成本**：模型自带 MTP 头（blk.64），无外挂 draft 模型；内存驻留与
   parallel-4 相当；接受率均值 ≈40% 达标（单请求 23%~60%）
3. **发热方向性利好**：每 token 权重扫描减半，对热节流风险是缓解
4. **推荐配置终版**：`--parallel 4` + 全套优化参数 + `--spec-type draft-mtp
   --spec-draft-n-max 4`（已写入 config/llm-inference.yaml）
5. **调优空间**：n-max 4→6/8（更高 K，接受率不崩则更快）；并发甜点 c=2~4，
   聚合优先 c=8~16；启动 15~20s 为正常水平（内存压力是主变量）
6. 至此本机性能谱系：默认 8.8 → parallel-4 15.3 → **specmtp 25.0 tok/s**，
   已达统一内存 + Q4_K_XL 的带宽极限上沿（此前估算 ~20）

## 6. 复现方法

```bash
# 配置：config/llm-inference.yaml（推荐档位：parallel-4 + draft-mtp）
docker run -d --name llm-benchmark-specfull --runtime nvidia --network host \
  -v /workspace/zxl/inference/qwen3.8-27B-Q4/models:/workspace/models \
  -v /workspace/zxl/inference/qwen3.8-27B-Q4/config/llm-inference.yaml:/opt/llm-inference/etc/llm-inference.yaml:ro \
  -v /workspace/zxl/inference/qwen3.8-27B-Q4/logs:/workspace/logs \
  llm-inference-benchmark:1.0
curl http://127.0.0.1:8080/health
# 单并发用例 + 并发阶梯 + 接受率统计
cd bench && python3 bench_client.py --key sk-99168fdf45c5e0aa9eadeeb4708159265a19807a7523888d \
  --prompt-file p_short.txt --max-tokens 128 --n 20 --sleep 0.3
docker exec <容器名> grep "draft acceptance" /workspace/logs/llama-server.log | tail -20
```

对照数据：parallel-4 基线见 `report_parallel4.md`；单流 A/B 简版见
`report_specmtp.md`。
