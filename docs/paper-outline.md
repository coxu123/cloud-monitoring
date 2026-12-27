# 课程论文大纲（云监控与可观测性平台）

> 按《课程论文模板》章节顺序组织。每节末尾标注可直接引用的仓库文件，写作时对照实际配置与截图展开，避免空泛描述。
> 图 / 表编号按学校模板要求统一调整；建议正文 6000~8000 字。

## 摘要 / 关键词

- 内容：研究背景（容器化后监控盲区）、方法（Prometheus 指标 + Loki 日志 + Grafana 统一展示）、成果（一套一条命令可复现的七服务监控平台，含告警规则与压测演示）、结论（指标与日志联动的可观测性闭环）。
- 关键词：云监控；可观测性；Prometheus；Grafana；Loki；容器
- 引用文件：[README.md](../README.md)（一句话定位与组件表）

## Abstract / Keywords

- 与中文摘要一一对应，术语统一（observability / time-series metrics / log aggregation / alerting rules）。

## 第 1 章 绪论

| 小节 | 写作要点 | 引用文件 |
| --- | --- | --- |
| 1.1 研究背景与意义 | 微服务与容器化带来的三类问题：指标分散、日志难检索、故障发现滞后；可观测性三支柱（Metrics / Logs / Traces）定位本课题只做前两者 | [README.md](../README.md) |
| 1.2 国内外研究现状 | Prometheus 成为 CNCF 指标事实标准、Loki 的"低成本日志"路线、商业方案（云厂商监控）对比；说明自建平台的适用场景 | 参考文献 |
| 1.3 主要研究内容 | 指标采集（主机 + 容器 + 业务）、日志采集与检索、可视化面板、告警规则、一键部署与自检 | [prometheus/prometheus.yml](../prometheus/prometheus.yml)、[promtail/config.yml](../promtail/config.yml) |
| 1.4 论文结构安排 | 逐章一句话概括 | 本章目录 |

## 第 2 章 相关技术

| 小节 | 写作要点 | 引用文件 |
| --- | --- | --- |
| 2.1 Prometheus 与 PromQL | 拉模式抓取、TSDB 存储、四种指标类型（Counter/Gauge/Histogram/Summary）、`rate`/`histogram_quantile` 的用法 | [prometheus/prometheus.yml](../prometheus/prometheus.yml) |
| 2.2 主机与容器指标采集 | Node Exporter 通过 `/proc`、`/sys` 暴露主机指标；cAdvisor 读取 cgroup 得到容器指标，二者指标名差异 | [docker-compose.yml](../docker-compose.yml) |
| 2.3 Loki 与 Promtail | 只索引标签不索引正文的设计取舍、LogQL 基本语法、`docker_sd_configs` 服务发现与 `pipeline_stages` 解析 | [loki/local-config.yaml](../loki/local-config.yaml)、[promtail/config.yml](../promtail/config.yml) |
| 2.4 Grafana 可视化与自动化配置 | 数据源 provisioning、面板 JSON 模型（panels / gridPos / targets）、`uid` 与面板引用关系 | [grafana/provisioning/datasources/datasources.yml](../grafana/provisioning/datasources/datasources.yml)、[grafana/dashboards/overview.json](../grafana/dashboards/overview.json) |
| 2.5 FastAPI 与 Prometheus 客户端 | 中间件埋点、`prometheus_client` 的 Counter/Histogram 定义、结构化日志（JSON Lines） | [app/main.py](../app/main.py) |

## 第 3 章 需求分析

| 小节 | 写作要点 | 引用文件 |
| --- | --- | --- |
| 3.1 功能需求 | 指标采集、日志采集、可视化、告警、示例服务、一键部署与自检（用需求清单表列出 6~8 条） | [scripts/verify.sh](../scripts/verify.sh)（检查项即需求验收点） |
| 3.2 非功能需求 | 可复现性（一条命令启动）、资源占用（≥4G 内存）、数据保留（指标 15 天 / 日志 7 天）、端口可配置、口令可经 `.env` 覆盖（默认 `admin`/`admin` 以匹配课程验收） | [docker-compose.yml](../docker-compose.yml)、[.env.example](../.env.example)、[loki/local-config.yaml](../loki/local-config.yaml) |
| 3.3 用例分析 | 运维视角的"发现问题 → 定位问题"流程：告警触发 → 看板确认 → 日志检索 → 根因定位 | [docs/test-record.md](test-record.md) |

## 第 4 章 系统设计

| 小节 | 写作要点 | 引用文件 |
| --- | --- | --- |
| 4.1 总体架构 | 三层结构：采集层（Node Exporter / cAdvisor / Promtail）→ 存储计算层（Prometheus / Loki）→ 展示告警层（Grafana / 规则）；给出架构图与数据流箭头 | [docker-compose.yml](../docker-compose.yml) |
| 4.2 指标体系设计 | 主机、容器、业务三类指标清单表（指标名 / 类型 / 标签 / 用途）；标签设计原则（`service`、`tier`、`name`） | [prometheus/prometheus.yml](../prometheus/prometheus.yml)、[app/main.py](../app/main.py) |
| 4.3 告警规则设计 | 7 条规则的阈值依据与 `for` 取值理由（避免抖动）、severity 分级、annotation 模板；说明课程演示把 `HighCPUUsage` 设为 20% / 30s 以便一次压测看全状态流转，生产阈值应上调 | [prometheus/alert.rules.yml](../prometheus/alert.rules.yml) |
| 4.4 日志方案设计 | 双通道采集（容器 stdout + 业务落盘文件）、标签体系、保留策略与限流参数 | [promtail/config.yml](../promtail/config.yml)、[loki/local-config.yaml](../loki/local-config.yaml) |
| 4.5 可视化与部署设计 | 面板布局分区（主机 / 容器 / 业务 / 告警 / 日志）、健康检查与 `depends_on` 启动顺序、命名卷与数据持久化 | [grafana/dashboards/overview.json](../grafana/dashboards/overview.json)、[docker-compose.yml](../docker-compose.yml) |

## 第 5 章 系统实现

| 小节 | 写作要点 | 引用文件 |
| --- | --- | --- |
| 5.1 部署编排实现 | 七个服务的镜像、端口映射、`healthcheck`（prometheus / node-exporter / grafana / demo-api）、`depends_on` 启动顺序、统一日志轮转；贴关键片段并解释 | [docker-compose.yml](../docker-compose.yml) |
| 5.2 指标采集实现 | 抓取任务配置、`metrics_path`、业务指标 5s 抓取、`external_labels` | [prometheus/prometheus.yml](../prometheus/prometheus.yml) |
| 5.3 告警实现 | 规则 YAML 写法、`ALERTS` 时序、面板中展示 firing/pending 的做法 | [prometheus/alert.rules.yml](../prometheus/alert.rules.yml)、[grafana/dashboards/overview.json](../grafana/dashboards/overview.json) |
| 5.4 日志管道实现 | `docker_sd_configs` 通过 docker.sock 自动发现容器、`relabel_configs` 提取 container/service/stream 标签并统一 `job=docker`、`match` + `json` 阶段解析 demo-api 日志、`positions` 位点 | [promtail/config.yml](../promtail/config.yml) |
| 5.5 示例服务实现 | 中间件埋点代码结构、`/work` 的可控耗时/错误率实现、JSON 日志格式与落盘 | [app/main.py](../app/main.py)、[app/Dockerfile](../app/Dockerfile) |
| 5.6 运维脚本实现 | `up.sh` 的环境自检与端口检查、`verify.sh` 的 PASS/FAIL 判定逻辑、`loadtest.sh` 的并发模型 | [scripts/up.sh](../scripts/up.sh)、[scripts/verify.sh](../scripts/verify.sh)、[scripts/loadtest.sh](../scripts/loadtest.sh) |

## 第 6 章 系统测试

| 小节 | 写作要点 | 引用文件 |
| --- | --- | --- |
| 6.1 测试环境与方法 | 软硬件环境、黑盒功能测试 + 故障注入测试 | [docs/test-record.md](test-record.md) 表头 |
| 6.2 功能测试 | TC-01~TC-06 的执行结果与截图（监控栈部署、指标采集 Targets、数据源连接、仪表盘、告警触发/恢复、日志检索），用例定义与指导书一致 | [docs/test-record.md](test-record.md) |
| 6.3 异常与边界测试 | TC-B01~TC-B04（采集目标挂掉、告警阈值过高、数据源连不上、日志采集不到），含告警状态变化截图 | [docs/test-record.md](test-record.md)、[prometheus/alert.rules.yml](../prometheus/alert.rules.yml) |
| 6.4 性能与资源占用 | 压测下的 QPS / P95 / 错误率曲线，各容器 CPU 与内存占用，采集延迟（5~15s）说明；主机 CPU 压测用 `stress --cpu 4 --timeout 300s` | [scripts/loadtest.sh](../scripts/loadtest.sh)、[grafana/dashboards/overview.json](../grafana/dashboards/overview.json) |
| 6.5 测试结论 | 通过率、遗留问题（如 Grafana `/metrics` 鉴权导致该 target down、WSL2 使用 Docker Desktop 后端时 cAdvisor 指标不全） | [README.md](../README.md) 常见问题 |

## 第 7 章 总结与展望

| 小节 | 写作要点 | 引用文件 |
| --- | --- | --- |
| 7.1 工作总结 | 对照第 3 章需求逐条说明完成情况 | [scripts/verify.sh](../scripts/verify.sh) |
| 7.2 不足与改进 | 未接入 Alertmanager 通知渠道、未做链路追踪（Tempo/OpenTelemetry）、单机 Loki 无高可用、未做基于 SLO 的多窗口告警 | [prometheus/alert.rules.yml](../prometheus/alert.rules.yml) |
| 7.3 展望 | 引入分布式追踪、接入企业微信/邮件告警、Grafana 告警与 OnCall 流程 | — |

## 参考文献（示例格式，按学校要求调整）

1. Prometheus 官方文档. Configuration / Alerting rules[EB/OL]. https://prometheus.io/docs/
2. Grafana Labs. Loki documentation: Labels, LogQL, Promtail[EB/OL]. https://grafana.com/docs/loki/
3. Google. cAdvisor: Analyzing resource usage and performance characteristics of running containers[EB/OL]. https://github.com/google/cadvisor
4. CNCF. Observability Whitepaper[R]. 2023.
5. 相关期刊/会议论文 2~3 篇（云原生监控、日志聚合方向）

## 致谢

- `<指导教师>`、`<课程助教>`、同学与开源社区。

## 附录

| 附录 | 内容 | 引用文件 |
| --- | --- | --- |
| 附录 A | 完整目录结构 | [README.md](../README.md) 目录结构章节 |
| 附录 B | 关键配置全文（compose、prometheus、promtail、loki） | [docker-compose.yml](../docker-compose.yml)、[prometheus/prometheus.yml](../prometheus/prometheus.yml)、[promtail/config.yml](../promtail/config.yml)、[loki/local-config.yaml](../loki/local-config.yaml) |
| 附录 C | 测试记录表与截图 | [docs/test-record.md](test-record.md) |
| 附录 D | 自检输出（`scripts/verify.sh` 的 PASS 列表） | [scripts/verify.sh](../scripts/verify.sh) |
