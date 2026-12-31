# Qwen3.6-35B-A3B-UD-Q4_K_XL llama.cpp 官方镜像测试报告

- **日期**：2026-12-30
- **平台**：NVIDIA Jetson Thor（统一内存，~122GB）
- **模型**：Qwen3.6-35B-A3B-UD-Q4_K_XL.gguf（21.27GB，sha256 `55983c5a...fe9f1` 校验通过，
  **MoE 35B 总参 / ~3B 激活**，带 MTP 头 blk.64）
- **推理引擎**：**llama.cpp `1.1.1-dev (build 13043, commit 6606b17dd)`**——官方镜像
  `ghcr.1ms.run/ggml-org/llama.cpp:server-cuda`，裸跑 llama-server（无 supervisor 封装）
- **参数**：`-c 262144 -np 4 --kv-unified --kv-unified-per-slot 65536
  --flash-attn on --batch-size 4096 --ubatch-size 2048 --cache-reuse 256
  --cache-ram 16384 --spec-type draft-mtp --spec-draft-n-max 4`
- **口径**：qwen3.6 默认开 thinking，本次测试用 `chat_template_kwargs={"enable_thinking": false}`
  关闭（内容直接落在 content，token 统计干净）
- **数据文件**：`results/data/llamacpp111_20261230/v36b_l1.jsonl`、
  `v36b_l2long.jsonl`、`v36b_l3.jsonl`、`v36b_c1_c{2,4,8,16}.jsonl`、
  `summary_20261230_093414.json`（C1 阶梯，n=20/级，无错误）

## 1. 延迟与吞吐（单并发）

三个用例分别覆盖短基线、prefill（读题）、decode（写题）三个维度：

| 用例 | prompt 规模 | max_tokens | TTFT 均值 | TPOT（ms/tok） | 生成吞吐（tok/s/流，真实token口径） |
|---|---|---|---|---|---|
| L1 短问答（基线） | ~17 tok | 128（实际生成 128） | **1256** | 42.9 | **23.3** |
| L2 长 prompt（prefill） | ~481 tok | 64 | **2712**（首条 7847，后续 1024~1693） | 51.6 | **19.4** |
| L3 长输出（decode 稳态） | ~21 tok | 512 | 1277 | 59.1 | **16.9**（区间 15.1~18.5） |

> 口径修正（2026-12-30 补记）：初版报告吞吐按字符块数统计（out_tok_s 虚高
> ~3.5 倍），本表已改为 usage.completion_tokens / 生成阶段墙钟的真实 token
> 口径。TTFT 无受影响（它测的是流式首 token 到达，与字符统计无关）。

> 说明：吞吐按 usage 返回的真实 token 数统计。L2 为整文件 481-tok 口径补测
> （run_suite 的逐行 prompt 只有 ~39 字符，不符 prefill 用例意图，已单独补测）。

**要点**：

- **L1/L2/L3 稳态 23.3/19.4/16.9 tok/s**（真实 token 口径）——同机 dense
  27B 同配置为 27.5/32.6/17.0：短问答与长输出场景 MoE 与 dense 相当甚至略慢，
  长 prompt prefill 场景落后 40%。MoE 只激活 ~3B 权重的理论 decode 优势
  未在本机兑现，推测与 UD-Q4_K_XL 的 dequant 布局开销有关（或两次测试环境差异）
- TTFT 依旧快（1.3~2.7s），首字延迟不构成瓶颈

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
| 1（基线） | 1256 | 42.9 | **23.3** | 23.3 |
| 2 | 1841 | 65.4 | 15.3 | **30.6** |
| 4 | 3091 | 107.6 | 9.3 | **37.2** |
| 8 | 16401 | 104.2 | 9.6 | **76.8** |
| 16 | 32799 | 105.5 | 9.5 | **152.0** |

（**真实 token 口径（2026-12-30 口径修正）**：单流 = `usage.completion_tokens` /
生成阶段墙钟 `wall_ms - ttft_ms`；聚合 = 单流均值 × 并发。
c=1 的 23.3 与第 1 节 L1 的 23.3 交叉验证一致。TTFT p90：c=8 21244ms /
c=16 53071ms。）

**要点**：

- **聚合吞吐随并发扩展但远非线性**：c=16 达 **152.0 tok/s**，为单流基线的 6.5 倍；
  同口径 dense 27B 为 308.8 tok/s，**MoE 高并发总产能反而约为 dense 的一半**
  （与单流结论一致：本次 MoE 量化布局未兑现理论 decode 优势）
- **单流吞吐在 c=4 后雪崩式下降**：23.3 → 15.3（c=2）→ 9.3~9.6（c≥4），
  c=8/16 不再恢复——MoE expert 路由在批并发下的调度开销比 dense 更重
- **代价在 TTFT 且比 dense 更陡**：c=8 均值 16.4s、c=16 均值 32.8s（p90 53s）
- **取舍**：追求单请求低延迟 → c=1~2（TTFT 1.3~1.8s，单流 15~23）；
  追求总吞吐 → c=8~16（聚合 77~152，需容忍 16s+ TTFT）。
  **本次配置下 dense 27B 在各并发档全面更优**

## 3. 资源占用（只计本次运行的容器 `qwen36-llamacpp`）

| 指标 | 数值 | 来源 |
|---|---|---|
| 容器驻留内存 | **43.35 GiB**（热载后采样） | docker stats |
| 模型权重 | 21.3 GB | GGUF mmap，计入系统 page cache |
| **本次模型总占用** | **≈ 43 GiB** | 以驻留口径计（mmap 页面计入容器驻留） |

内存构成：

- 驻留 43.35 GiB：裸 llama-server 单进程占用 = 权重常驻 + 4×65536 槽 KV 池
  （--kv-unified 全局池 262144 tok）+ MTP 草稿上下文 + 运行时缓冲
- 该模型权重 21.3GB 显著大于 27B 版（17.6GB）但激活仅 3B——MoE 权重占用高、
  激活低的特性在内存上体现为"常驻大、算力省"；热载后驻留 43GiB 在 122GB
  统一内存内余量充足
- 注：样本为压测后单次采样，非分阶段细粒度曲线
- 修正记录：早期版本吞吐按字符块数统计（虚高 ~3.5 倍），2026-12-30 全表已改为
  真实 token 口径；本文档全部吞吐/TPOT 数字均为真实 token 口径

## 4. 启动时间（冷加载路径，实测日志还原时间线）

| 阶段 | 耗时 |
|---|---|
| `load_model: loading model` → 线程池 init | **~0.2s**（页缓存热） |
| MTP 草稿上下文初始化 | ~0.2s（0.17.630 → 0.18.025） |
| 引擎就绪（health ok） | **~40s**（含容器拉起 + 模型校验） |

**结论**：本次页缓存热（刚下载完成即加载），模型加载本身 <0.5s；冷页缓存
（首次冷读 21.3GB）下预计 20~30s。MTP 初始化开销可忽略。

## 5. 结论

1. **llama.cpp 1.1.1-dev（官方 server-cuda 镜像）直跑 Qwen3.6-35B-A3B-Q4_K_XL
   + MTP 推测解码**：引擎版本与 GGUF 布局匹配，日志 `creating MTP draft context`，
   n_slots=4 / kv-unified 生效，health ok
2. **MoE decode 优势未兑现（真实 token 口径）**：L1/L2/L3 稳态 23.3/19.4/16.9
   tok/s，同机 dense 27B 为 27.5/32.6/17.0——短问答、长输出与 dense 相当
   （L1/L3 ±15%），长 prompt prefill 落后 40%。MoE 只激活 ~3B 权重的理论
   decode 优势未在本机兑现，推测与 UD-Q4_K_XL dequant 布局开销有关
   （注：初版按字符块口径呈现 3.2 倍系统计错误，已修正）
3. **高并发聚合产能约为 dense 的一半**：C1 阶梯 c=16 聚合 152.0 tok/s
   （vs dense 27B 308.8），单流 c=4 后雪崩至 ~9.5 tok/s
4. **取舍**：本次单流/聚合双口径下 dense 27B 全面更优；MoE 版的优势需靠
   Q6/Q8 量化或更小 MoE 模型兑现。若只要"跑起来"，此模型可用但非本机最优选
5. **资源占用中高**：热载驻留 43.35 GiB（含 KV 池 4×65536 + MTP 草稿上下文），
   122GB 统一内存内仍余量充足
6. **取舍**：官方镜像零封装即拉即用、CLI 直传参数；单模型直跑推荐此镜像。
   需要平台封装能力才用 llm-inference-benchmark:1.0

## 6. 复现方法

```bash
# 镜像：ghcr.1ms.run/ggml-org/llama.cpp:server-cuda（llama.cpp 1.1.1-dev）
docker run -d --name qwen36-llamacpp --network host \
  -v /workspace/zxl/inference/qwen3.6-35B-A3B-Q4/model:/models \
  ghcr.1ms.run/ggml-org/llama.cpp:server-cuda \
  --model /models/Qwen3.6-35B-A3B-UD-Q4_K_XL.gguf --host 0.0.0.0 --port 8080 \
  -c 262144 -np 4 --kv-unified --kv-unified-per-slot 65536 \
  --flash-attn on --batch-size 4096 --ubatch-size 2048 \
  --cache-reuse 256 --cache-ram 16384 \
  --spec-type draft-mtp --spec-draft-n-max 4
curl http://127.0.0.1:8080/health
cd bench && python3 run_suite.py --key sk-anything
# 补测 L2 整文件口径: bench_client.py --prompt-file p_long.txt
#   注意本模型需加 "chat_template_kwargs": {"enable_thinking": false} 关 thinking
```
