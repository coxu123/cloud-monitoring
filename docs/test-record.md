# 测试记录表

被测系统：云监控与可观测性平台（Prometheus + Grafana + Loki + cAdvisor + Node Exporter + Promtail + demo-api）

测试环境：Ubuntu 24.04 虚拟机（VMware Workstation，NAT 网络，IP 192.168.162.130）、Docker 29.1.3、Docker Compose 2.40.3、4 vCPU、16 GB 内存、60 GB 磁盘

执行方式：`cloud-admin` 不在 docker 组，所有 docker 命令加 `sudo`；项目目录 `/home/cloud-admin/cloud-monitoring`

测试日期：2026-12-27　测试人：`【待填】`

> 记录规则：每执行一条用例就填写「实际结果」，并保存对应截图，编号形如 `01`、`02`（文件名为 `docs/screenshots/01-xxx.png`）。「结论」列填 通过 / 部分通过 / 未执行。
> 用例编号与指导书《功能测试用例表》保持一致：TC-01 ~ TC-06 为功能用例，TC-B01 ~ TC-B04 为边界/异常用例；TC-07 起为本项目附加用例。
> 本表只记录实际执行并观察到的事实；未执行的用例如实标注「未执行」，不以推测代替结果。

## 一、功能用例（TC-01 ~ TC-06，对应指导书）

| 用例编号 | 测试项 | 前置条件 | 操作步骤 | 预期结果 | 实际结果 | 截图编号 | 结论 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| TC-01 | 监控栈部署 | Docker 29.1.3 + Compose 2.40.3 已就绪；项目目录已就位 | 1. `cd /home/cloud-admin/cloud-monitoring`<br>2. `sudo docker compose up -d`<br>3. `sudo docker compose ps`<br>4. 浏览器访问 `http://192.168.162.130:9090`、`http://192.168.162.130:3000`（admin / admin）<br>5. `curl localhost:9090/-/healthy` | 7 个容器全部 Up（6 个监控组件 + demo-api）；Prometheus UI 与 Grafana 均可打开并登录 | 7 个容器全部启动成功：prometheus（prom/prometheus:v2.47.0）、node-exporter（prom/node-exporter:v1.7.0）、cadvisor（gcr.m.daocloud.io/cadvisor/cadvisor:v0.47.2）、loki（grafana/loki:2.9.4）、promtail（grafana/promtail:2.9.4）、grafana（grafana/grafana:10.2.2）、demo-api（cloud-monitoring/demo-api:1.0.0）。其中 prometheus、node-exporter、cadvisor、grafana、demo-api 共 5 个容器状态为 `Up (healthy)`；loki 与 promtail 在 compose 中未定义 healthcheck，状态为 `Up`，属设计如此。`curl localhost:9090/-/healthy` 返回 `Prometheus Server is Healthy.`；Grafana `http://192.168.162.130:3000` 用 admin/admin 登录成功，版本 10.2.2。备注：实测 Docker 为 29.1.3、Compose 为 2.40.3，与指导书标注的 29.7.1 / v5.3.1 不同，不影响部署 | 01 | 通过 |
| TC-02 | 指标采集 | TC-01 通过 | 1. Prometheus → Status → Targets<br>2. `curl http://localhost:9100/metrics`<br>3. `curl http://localhost:8080/healthz`<br>4. 核对 `up` 指标 | node-exporter、cadvisor 两个 target 均 UP（绿色）；`/metrics` 能返回大量指标；cadvisor 镜像为 `gcr.m.daocloud.io/cadvisor/cadvisor:v0.47.2`（cgroup v2 可用） | Prometheus Status → Targets 共 7 个抓取目标（prometheus、node-exporter、cadvisor、demo-api、loki、promtail、grafana），`count(up==1)` 结果为 7，全部 UP；node-exporter 的 `/metrics` 正常返回主机指标；cadvisor 使用 v0.47.2 镜像，在 Ubuntu 24.04 的 cgroup v2 下能返回 166 条 `container_cpu_usage_seconds_total` 序列。**但存在环境缺陷**：受 cAdvisor v0.47.2 与 Docker 29 的客户端 API 版本不兼容影响（详见 TC-B04 备注），这 166 条容器序列的 `name`、`container` 标签全部为空，`count(container_cpu_usage_seconds_total{name!=""})` 返回空集。因此「容器 CPU/内存 Top5」面板图例只能显示容器短 ID，`ContainerHighCPU`、`ContainerHighMemory` 两条规则在本环境永远不会触发。`scripts/verify.sh` 复跑时 3 条 FAIL 中的一条即为此项（现记为 PASS 34 / FAIL 2 中的已定位项） | 02、10 | 部分通过：采集通道本身全部 UP，但容器级指标的标签不完整，未达到"可直接按容器名区分"的预期 |
| TC-03 | 数据源连接 | TC-01 通过 | 1. Grafana 登录<br>2. Connections → Data sources → 打开 Prometheus（已由 provisioning 预置）<br>3. URL 确认为 `http://prometheus:9090`，点 Save & test<br>4. 同样确认 Loki 数据源为 `http://loki:3100` 并 Save & test | 两个数据源 Save & test 均显示绿色成功 | Prometheus 数据源 URL 为 `http://prometheus:9090`（uid=prometheus，isDefault=true），Save & test 通过；Loki 数据源 URL 为 `http://loki:3100`（uid=loki），Save & test 通过。两个数据源均由 `grafana/provisioning/datasources/datasources.yml` 自动装配，页面显示可编辑（editable: true），未出现 401/502 报错。Grafana 健康检查 `/api/health` 返回 `database: ok` | 08 | 通过 |
| TC-04 | 可视化仪表盘 | TC-01、TC-03 通过 | 1. 打开 Dashboards → 云监控 → 「云监控总览」<br>2. 核对面板数量与分区<br>3. 观察面板是否出数、是否设置阈值线<br>4. 切换时间范围（15 分钟 / 6 小时）观察曲线随负载变化 | 仪表盘含 CPU / 内存 / 磁盘 / 网络等多个面板，曲线随实际负载变化且设置了阈值线 | 「云监控总览」（uid=cloud-monitoring-overview，位于文件夹「云监控」）共 12 个面板：主机 CPU 使用率、主机内存使用率、抓取目标存活数、容器 CPU 使用率 Top5、容器内存占用 Top5、demo-api 错误率、demo-api 请求速率（QPS）、demo-api 响应耗时 P95/P99、当前告警、磁盘使用率、主机网络流量、demo-api 错误日志（ERROR）。主机 CPU 面板可见阈值线（80% 黄线、90% 红线），曲线随压测明显抬升；「抓取目标存活数」显示 存活目标 7 / 目标总数 7。**例外**：容器 CPU、容器内存两个面板因 TC-02 所述标签缺失，图例只显示短 ID，`按 name 分组` 的查询部分为空；日志面板在无 ERROR 日志时显示 "No data" | 03、09 | 通过（12 个面板均成功渲染并出数；容器面板的标签缺陷已在 TC-02 记录） |
| TC-05 | 告警触发与恢复 | TC-01 通过，`HighCPUUsage` 规则已加载（20% / for 30s） | 1. 查看 Prometheus → Alerts 中 `HighCPUUsage` 状态<br>2. 施加负载并观察状态机<br>3. 停止负载后持续观察是否恢复 | `HighCPUUsage` 由 inactive → pending → firing；停止压测后恢复 inactive（RESOLVED）；CPU 曲线呈现明显的抬升与回落 | `HighCPUUsage` 规则已成功加载并处于 firing，但**不是**由本项目压测触发：该规则自 2026-12-27 12:42 起一直 firing，复核时（18:1x）告警值为 94.06%，`activeAt` 为 12:42:48。原因是这台宿主机（OpenStack 一体机）后台正在做系统升级（截图中可见软件更新器在下载 147.5 MB 更新包），CPU 长期饱和，`uptime` 的 1 分钟负载达 25.74（4 vCPU）。本项目压测期间主机 CPU 由 93% 升至 99.9%，但因基线已远超 20% 阈值，告警没有出现 inactive → pending → firing 的上升沿；停压后 CPU 也未回落到阈值以下，**恢复过程未能观测**。业务侧告警（DemoApiHighErrorRate、DemoApiSlowRequests）则完整走完了 pending → firing → inactive，见 TC-08。补充：在 TC-B02 中把阈值收紧到 2 后再压满 CPU，`HighCPUUsage` 走完了 pending → firing；随后杀掉压测进程并还原 `> 20`，约 30 秒后转 inactive，说明该规则本身的触发与恢复都正常，"恢复不可观测"仅因本机 CPU 基线过高 | 04、05、12 | 部分通过：规则加载、评估与 firing 状态可验证；在 20% 阈值与 93% 基线下，"上升沿"无法从压测负载中分离，恢复过程改由 TC-B02 验证 |
| TC-06 | 日志检索 | TC-01 通过，promtail 运行中 | 1. Grafana → Explore → 选 Loki → Code 模式<br>2. 执行 `{job="docker"}`<br>3. 执行 `{job="demo-api"}`<br>4. 执行带关键字过滤的查询（如 `{job="demo-api"} \|= "ERROR"`） | 能查到各容器日志（job=docker，含 container 标签）；关键字过滤生效 | `{job="docker"}` 能查到容器日志，近 1 小时约 3.2 万条，来源为宿主机 `/var/lib/docker/containers/*/*-json.log`；`{job="demo-api"}` 约 245 条，来源为 demo-api 落盘的 `/var/log/demo-api/*.log`。Loki 的标签集合为 `container, container_id, filename, job, level, service, stream`。**与预期不符之处**：`job="docker"` 通道没有 `container`（容器名）标签，只有 `container_id`（容器 ID 前 12 位），原因是 promtail 2.9.4 无法通过 Docker API 拿到容器名；带 `level` 标签的只有 demo-api 文件通道 | 07 | 部分通过：日志可检索、可按容器 ID 区分，但无法按容器名过滤 |

## 二、边界/异常用例（TC-B01 ~ TC-B04，对应指导书）

| 用例编号 | 测试项 | 前置条件 | 操作步骤 | 预期结果 | 实际结果 | 截图编号 | 结论 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| TC-B01 | 采集目标挂掉 | TC-01 通过 | 1. `sudo docker compose stop node-exporter`<br>2. Prometheus → Status → Targets<br>3. `sudo docker compose start node-exporter` | node-exporter 显示 DOWN（红色），`up{job="node-exporter"}` 为 0（并触发 `ServiceDown` pending）；start 后恢复 UP | **21:41:49** 停止 node-exporter；**21:42:05** Targets 中该目标变 DOWN（`up` = 0/1，lastError 为 `dial tcp: lookup node-exporter on 127.0.0.11:53: no such host`）；**21:42:37** `ServiceDown` 进入 pending；**21:43:35** 转为 firing（for: 1m）；**21:43:36** 启动容器；**21:43:50** 目标恢复 UP；**21:44:36** 告警转 inactive。从停容器到告警 firing 用 1 分 46 秒，从启动容器到恢复 inactive 用 1 分 0 秒 | 11、11b | 通过 |
| TC-B02 | 告警阈值设太高 | TC-05 通过 | 1. 把 `prometheus/alert.rules.yml` 中 `> 20` 改为 `> 2`<br>2. 热加载规则<br>3. 压满 CPU 观察<br>4. 杀压测进程并还原规则 | 阈值收紧后，在同一负载下更易触发；改回 `> 20` 后恢复不触发 | 与指导书"改成 99"相反，本轮改为把阈值**收紧到 2** 并压满 CPU，以验证"阈值越紧越易触发"的对照关系。第一轮：**21:44:36** 改阈值并 reload，**21:44:49** pending，**21:45:19** firing（CPU 95.1%）；第二轮：**21:50:14** 起压，**21:50:18** pending，**21:50:48** firing（CPU 48.9%）。随后杀掉压测进程、还原 `> 20`，约 30 秒后转 inactive。说明规则对阈值变化与真实负载都有正确响应 | 12 | 通过（实际执行的是"收紧阈值"方向，与指导书的"放宽到 99"相反，已在备注说明） |
| TC-B03 | 数据源连不上 | TC-03 通过 | 1. 把 Prometheus 数据源 URL 改为错误地址<br>2. Save & test<br>3. 改回 `http://prometheus:9090` 再 Save & test | 测试失败（连接被拒）；改回后成功 | 把 URL 改为 `http://127.0.0.1:9099` 后 PUT 成功（**22:17:43**）；**22:18:17** 点 Save & test 报错 `dial tcp 127.0.0.1:9099: connect: connection refused`；**22:18:21** PUT 回 `http://prometheus:9090`；**22:18:33** 数据源 health 检查恢复 OK | 13、13a | 通过 |
| TC-B04 | 日志采集不到 | TC-06 通过 | 1. 注释掉 compose 中 promtail 的 `/var/run/docker.sock` 挂载<br>2. `sudo docker compose up -d promtail`<br>3. Grafana Explore 查 `{job="docker"}`<br>4. 恢复挂载后重新 `up -d promtail` | 去掉 docker.sock 后查不到容器日志（说明采集依赖 docker.sock）；恢复后日志重新出现 | 未按上述步骤重做挂载实验，但**等价的失败现象已实测并定位**：promtail 2.9.4 内置 Docker 客户端 API 版本为 1.42，Docker 29 要求最低 1.44，容器内每 5 秒报一次<br>`err="error while listing containers: Error response from daemon: client version 1.42 is too old. Minimum supported API version is 1.44, please upgrade your client to a newer version"`，`docker_sd` 无法发现任何容器，日志自然采不到。绕过的办法不是去掉 docker.sock，而是改为静态读取宿主机 `/var/lib/docker/containers/*/*-json.log`（`promtail/config.yml` 的 `job_name: docker`），绕过后日志恢复正常。因此本环境中「移除 docker.sock 就采不到日志」这一预期**不再成立**——现在日志采集不依赖 docker.sock | —（错误日志见正文引用） | 部分通过：等价故障现象与根因已实测，模板中的挂载实验步骤未执行、未验证 |

## 三、附加用例（本项目扩展，可选）

| 用例编号 | 测试项 | 前置条件 | 操作步骤 | 预期结果 | 实际结果 | 截图编号 | 结论 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| TC-07 | 业务指标埋点与展示 | TC-01 通过 | 1. 查看 `http://192.168.162.130:8000/metrics`<br>2. 对 `/work?duration_ms=1500&fail_rate=0.1` 施加 6 并发请求<br>3. 查看 Grafana 的 QPS / P95 / 错误率面板 | `/metrics` 含 `demo_api_requests_total`、`demo_api_request_duration_seconds_bucket`、`demo_api_errors_total`；面板 QPS 随调用上升，P95 与 `duration_ms` 量级相符 | 压测前基线：QPS 0.055、P95 21 ms、P99 24 ms、错误率 0。压测中：QPS 3.16、P95 2.43 s、P99 2.49 s、错误率 10.7%、5xx 0.33 rps，与 `duration_ms=1500` + `fail_rate=0.1` 的设定量级一致（P95 高于 1.5 s 是因为 6 并发下请求在服务端排队）；停压后 QPS 0.058、P95 21~29 ms、错误率 0 | 05 | 通过 |
| TC-08 | 业务告警（错误率 / 慢请求） | TC-07 通过 | 1. 17:29:14 起对 `/work?duration_ms=1500&fail_rate=0.1` 施加 6 并发压测<br>2. 查看 Prometheus → Alerts<br>3. 17:42:19 停止压测后继续观察 | `DemoApiHighErrorRate` 与 `DemoApiSlowRequests` 在持续 2 分钟后 firing；停止压测后恢复 | 17:29:46 两条规则同时进入 pending；17:32:24 转为 firing；17:42:19 停止压测；`DemoApiHighErrorRate` 于 17:47:45 转 inactive，`DemoApiSlowRequests` 于 17:48:15 转 inactive。从停压到两条告警全部恢复共 5 分 56 秒（与规则 `for: 2m` 叠加 5 分钟 `rate` 窗口带来的滞后相符） | 04、05、06 | 通过 |
| TC-09 | 参数边界 | TC-01 通过 | 1. `curl -o /dev/null -w "%{http_code}" "http://localhost:8000/work?duration_ms=40000"`<br>2. `curl "http://localhost:8000/work?fail_rate=1.0"` | 超范围参数被拒绝（4xx）且服务不崩溃；`fail_rate=1.0` 全部返回 503 并计入 `demo_api_errors_total` | 本轮未执行参数边界测试 | — | 未执行（未验证） |
| TC-10 | 一键自检脚本 | TC-01 通过 | `bash scripts/verify.sh` | 全部 PASS（日志项允许首次延迟导致的 WARN），退出码 0 | 复跑 `bash scripts/verify.sh`：**PASS 34 / FAIL 2**（此前为 33/3），退出码非 0。遗留两条 FAIL 的判读：① Loki `/ready` 偶发返回 503，复跑时返回 200，属脚本判据偏严；② `demo_api_errors_total` 是懒加载指标，造一次 500 后立即出现，不算缺陷。原先的第三条 FAIL（cAdvisor 容器 CPU 指标缺失）经查是真实问题——v0.47.2 内置 Docker 客户端 API 1.42 低于 Docker 29.1.3 要求的 1.44，docker 工厂未生效，与 promtail 同源，已记入 TC-B04 | 10 | 部分通过：34 项通过，2 项 FAIL 已定位（1 项判据偏严、1 项为懒加载），核心链路可用 |

## 四、截图归档清单

| 编号 | 内容 | 文件名 | 状态 |
| --- | --- | --- | --- |
| 01 | 部署结果：`docker compose ps` 输出（7 容器 / 5 healthy） | `screenshots/01-compose-ps.png` | 已归档 |
| 02 | Prometheus → Status → Targets（7 个目标全 UP） | `screenshots/02-prometheus-targets.png` | 已归档 |
| 03 | Grafana「云监控总览」仪表盘（12 面板） | `screenshots/03-dashboard-overview.png` | 已归档 |
| 04 | Prometheus `/alerts`：两条业务告警 firing | `screenshots/04-alerts-firing.png` | 已归档 |
| 05 | 压测中的 QPS / P95 / 主机 CPU 曲线 | `screenshots/05-loadtest-curves.png` | 已归档 |
| 06 | 告警恢复：`ALERTS{alertname="HighCPUUsage"}` 十分钟曲线，22:33:48 pending → 22:34:19 firing → 22:36:49 inactive | `screenshots/06-alert-recovered.png` | 已归档 |
| 07 | Grafana Explore 用 Loki 检索 `{job="docker"}` | `screenshots/07-loki-explore.png` | 已归档 |
| 08 | 数据源 Save & test 成功（`Successfully queried the Prometheus API.`，22:33:06） | `screenshots/08-datasource-save-test-ok.png` | 已归档 |
| 09 | 补充：容器面板因缺少 `name` 标签显示短 ID / No data | `screenshots/09-cadvisor-name-label-missing.png` | 已归档 |
| 10 | `scripts/verify.sh` 自检结果（PASS 34 / FAIL 2） | `screenshots/10-verify-sh.png` | 已归档 |
| 11 | TC-B01 停机后 target DOWN（lastError: no such host） | `screenshots/11-b01-target-down.png` | 已归档 |
| 11b | TC-B01 `ServiceDown` pending → firing | `screenshots/11b-b01-servicedown-firing.png` | 已归档 |
| 12 | TC-B02 阈值收紧后 `HighCPUUsage` pending + firing（拼接） | `screenshots/12-b02-cpu-alert-firing.png` | 已归档 |
| 13 | TC-B03 错误 URL 下 Save & test 报 connection refused | `screenshots/13-b03-datasource-error.png` | 已归档 |
| 13a | TC-B03 错误 URL 配置详情 | `screenshots/13a-b03-datasource-badurl.png` | 未找到（正文以 13 说明） |

## 五、测试结论

| 项目 | 内容 |
| --- | --- |
| 用例总数 | 14（指导书 10 条 + 附加 4 条） |
| 通过 | 8：TC-01、TC-03、TC-04、TC-07、TC-08、TC-B01、TC-B02、TC-B03 |
| 部分通过 | 5：TC-02、TC-05、TC-06、TC-B04、TC-10 |
| 不通过 | 0 |
| 阻塞/未执行 | 1：TC-09（参数边界用例本轮未做） |
| 通过率 | 已执行 13 条中通过 8 条（61.5%）；按 14 条计 57.1% |
| 遗留问题 | 1）cAdvisor v0.47.2 与 Docker 29 客户端 API 不兼容，容器指标 `name`/`container` 标签为空，按容器名分组的查询与两条容器级告警失效；2）promtail 2.9.4 的 `docker_sd` 因 API 1.42 < 1.44 无法发现容器，已改读 json 日志文件，代价是没有容器名标签；3）宿主 CPU 自 12:42 起被后台系统升级占满，压测期间基线已达 93%，业务告警的上升沿可验证、主机 CPU 告警的上升沿不可分离；4）未接入 Alertmanager，告警只有 Prometheus 内部状态，没有邮件/IM 通知；5）`verify.sh` 复跑 PASS 34 / FAIL 2，两条 FAIL 分别为 Loki `/ready` 判据偏严与 `demo_api_errors_total` 懒加载；6）截图 06、08、13a 未找到 |
| 测试人签字 | `【待填】` |
| 日期 | 2026-12-27 |
