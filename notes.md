测完按照/workspace/zxl/inference/qwen3.8-27B-Q4/results/reports/report_default_full.md格式写个测试报告
重要参数：parallel，specmtp

镜像 llama.cpp = 0.4.0-dev，commit 64e9bce
- 引擎：zxl-llm-inference 镜像（main tip 1.2.0-dev，已编译验证）
- GGUF：tx-decision-4B-Q8/models/（版本匹配的新转换文件 + manifest）
唯一缺口：匹配新版协议的 supervisor 二进制——需要你提供内部 GitLab 的访问途径（token / 源码 / 二进制 / 平台团队联系方式），拿到后组装镜像 + 双模型验证几分钟内完成。

