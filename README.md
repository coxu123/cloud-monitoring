# 云监控与可观测性平台（课程选题三）

基于 Prometheus + Grafana + Loki 的云监控与可观测性平台：一条 `sudo docker compose up -d` 拉起指标采集（node-exporter / cAdvisor）、日志采集（Promtail）、存储查询（Prometheus / Loki）与可视化告警（Grafana / 告警规则），并附带一个可压测的示例服务 demo-api，用于演示"指标曲线 → 告警触发 → 日志检索"的联动排查。

## 运行环境（与指导书一致）

| 项目 | 要求 |
| --- | --- |
| 操作系统 | Ubuntu 虚拟机（WSL2 差异见「WSL2 与虚拟机的差异」） |
| 项目根目录 | `/home/cloud-admin/cloud-monitoring/` |
| Docker | **29.7.1**（`docker --version`） |
| Docker Compose | **v5.3.1**（`docker compose version`） |
| 权限 | `cloud-admin` 不在 docker 组，**所有 `docker` / `docker compose` 命令都要加 `sudo`** |
| 内存 | ≥ 4GB（监控栈本身约占 1–2GB） |
| 磁盘 | ≥ 10GB（时序数据 + 日志） |
| 宿主机安装 | 只有 Docker 和 Compose；Prometheus / Grafana / Loki / node-exporter / cAdvisor / Promtail 全部用容器跑 |

环境验证：

```bash
docker --version          # 预期 Docker version 29.7.1, build e9452d6
docker compose version    # 预期 Docker Compose version v5.3.1
sudo systemctl status docker   # 预期 active (running)
```

## 组件与端口

| 组件 | 镜像 | 宿主机端口 | 作用 | 关键配置 |
| --- | --- | --- | --- | --- |
| Prometheus | prom/prometheus:v2.47.0 | 9090 | 指标存储、PromQL 查询、告警规则评估 | [prometheus.yml](prometheus/prometheus.yml) |
| Node Exporter | prom/node-exporter:v1.7.0 | 9100 | 宿主机 CPU / 内存 / 磁盘 / 网络指标 | compose `command` + `/proc`、`/sys`、`/` 挂载 |
| cAdvisor | gcr.m.daocloud.io/cadvisor/cadvisor:v0.47.2 | 8080 | 容器级 CPU / 内存 / 网络指标 | compose `volumes` |
| Grafana | grafana/grafana:10.2.2 | 3000 | 可视化面板、数据源与面板自动装配 | [datasources.yml](grafana/provisioning/datasources/datasources.yml) |
| Loki | grafana/loki:2.9.4 | 3100 | 日志存储与 LogQL 查询 | [local-config.yaml](loki/local-config.yaml) |
| Promtail | grafana/promtail:2.9.4 | 9080 | 采集容器日志（读 `/var/lib/docker/containers/*-json.log`）与 demo-api 日志文件 | [config.yml](promtail/config.yml) |
| demo-api（附加） | 本地构建（Python/FastAPI） | 8000 | 被监控示例服务，暴露业务指标与结构化日志 | [main.py](app/main.py) |

> 指导书的编排是 6 个监控组件；本项目多一个 `demo-api`（第 7 个容器），用于「创新项：监控自定义应用指标（业务代码埋点 /metrics）」，不影响 6 个监控组件的验收。

端口全部可在 `.env` 中覆盖，默认值与指导书一致。

## 镜像拉取与加速

- **cAdvisor 必须用 daocloud 镜像站**：官方镜像在 `gcr.io`，国内直连不通；且 Ubuntu 22.04+ 默认 cgroup v2，需要 v0.45 以上版本，所以固定用 `gcr.m.daocloud.io/cadvisor/cadvisor:v0.47.2`。
- 其余镜像走 Docker Hub（`prom/*`、`grafana/*`、`python:3.11-slim`）。若拉取慢或超时，给 Docker 配镜像加速再重试：

```bash
sudo mkdir -p /etc/docker
sudo tee /etc/docker/daemon.json > /dev/null <<'EOF'
{
  "registry-mirrors": ["https://docker.m.daocloud.io"]
}
EOF
sudo systemctl daemon-reload && sudo systemctl restart docker
```

- 镜像加速只影响拉取速度，不影响任何验收项；也可以先 `sudo docker compose pull` 单独预拉取。

## 快速开始

```bash
cd /home/cloud-admin/cloud-monitoring
sudo docker compose up -d --build     # 首次会拉取镜像并构建 demo-api
sudo docker compose ps                # 预期 7 个容器 Up（6 个监控组件 + demo-api）
curl http://localhost:9090/-/healthy  # 预期输出 Prometheus is Healthy.
```

也可以直接用脚本（自动做 sudo 适配、端口占用检查、配置语法校验、等待就绪）：

```bash
bash scripts/up.sh
```

`.env` 是可选的：不创建也能启动，Grafana 默认 `admin` / `admin`（与指导书一致）；需要改端口或密码时再 `cp .env.example .env`。

启动后浏览器访问：

- Prometheus：<http://localhost:9090>（指导书里是 VM 地址 `http://192.168.80.134:9090`）
- Grafana：<http://localhost:3000>，账号 `admin` / `admin`（若弹出"修改密码"提示，可点 Skip 保持默认口令）
- cAdvisor：<http://localhost:8080>，demo-api 指标：<http://localhost:8000/metrics>

## 启动后验证

```bash
bash scripts/verify.sh
```

脚本逐项打印 PASS / FAIL / WARN，任一项 FAIL 时退出码非 0。检查项如下：

| # | 检查内容 | 通过标准 |
| --- | --- | --- |
| 1 | 7 个容器均为 running 且无 unhealthy | `sudo docker compose ps` |
| 2 | 7 个 HTTP 端点可访问 | Prometheus `/-/healthy`、Loki `/ready`、promtail `/ready` 等均 200 |
| 3 | 抓取目标 | 存活目标 ≥ 6，且 `node-exporter`、`cadvisor` 明确为 UP（TC-02） |
| 4 | 指标可查询 | `up`、`node_cpu_seconds_total`、`container_cpu_usage_seconds_total{name=~".*demo-api.*"}` 有数据 |
| 5 | 业务指标 | `demo_api_requests_total`、`demo_api_request_duration_seconds_bucket`、`demo_api_errors_total` 存在 |
| 6 | 告警规则已加载 | `/api/v1/rules` 含 ServiceDown / HighCPUUsage / HighMemoryUsage / DemoApiHighErrorRate，且 `health=ok` |
| 7 | 日志已入库 | Loki 可用 `{service="demo-api"}` 与 `{job="docker"}` 查到日志 |
| 8 | Grafana 数据源 | Prometheus 与 Loki 均已装配 |
| 9 | Grafana 面板 | 搜索到 `cloud-monitoring-overview` |

手工核对入口：

1. Prometheus → Status → Targets：各 job 均为 UP。
2. Prometheus → Alerts：应能看到 7 条规则（无 Alertmanager 时状态为 `inactive`，属正常）。
3. Grafana → Dashboards → 云监控：面板「云监控总览」的 CPU / 内存 / 磁盘 / 网络 / 容器 / QPS / 耗时 / 错误率 / 告警 / 日志面板均有数据。

## 指导书验收项对照

| 指导书条目 | 操作 | 截图/记录 |
| --- | --- | --- |
| TC-01 监控栈部署 | `sudo docker compose ps`；访问 9090 / 3000 | 容器列表 + 两个 UI |
| TC-02 指标采集 | Prometheus → Status → Targets | node-exporter、cadvisor 均 UP |
| TC-03 数据源连接 | Grafana → Connections → Data sources → 打开 Prometheus → Save & test | 绿色成功提示（数据源已由 provisioning 预置，`editable: true` 可直接点 Save & test） |
| TC-04 仪表盘 | 打开「云监控总览」，或自己新建面板执行下面的 PromQL | 曲线随负载变化 + 阈值线 |
| TC-05 告警 | `sudo apt-get install -y stress` → `stress --cpu 4 --timeout 300s` → Prometheus → Alerts | HighCPUUsage `inactive → pending → firing`，停压测后 resolved |
| TC-06 日志检索 | Grafana → Explore → Loki → `{job="docker"}`、`{job="docker"} \|~ "level=(?i)error"` | 能查到容器日志并按关键字过滤 |
| TC-B01 采集目标挂掉 | `sudo docker compose stop node-exporter` → Targets | 变 DOWN，`start` 后恢复 UP |
| TC-B02 阈值设太高 | 把 `alert.rules.yml` 的 `> 20` 改成 `> 99`，`restart prometheus` 后压测 | 不触发（说明阈值不合理） |
| TC-B03 数据源连不上 | 数据源 URL 改成 `http://localhost:9090` → Save & test | 失败（容器内必须用服务名 `prometheus:9090`），改回后恢复 |
| TC-B04 日志采集不到 | 注释掉 promtail 的 `/var/lib/docker/containers` 挂载后 `restart promtail` | Loki 查不到容器日志（说明依赖 json 日志文件），恢复挂载 |

指导书里用到的 PromQL：

```promql
# 宿主机 CPU 使用率
100 - (avg(rate(node_cpu_seconds_total{mode="idle"}[1m])) * 100)
# 宿主机内存使用率
(1 - node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes) * 100
# 磁盘使用率
(1 - node_filesystem_avail_bytes{fstype!~"tmpfs|overlay"} / node_filesystem_size_bytes) * 100
```

面板阈值线：「云监控总览」已内置阈值线（CPU > 70% 橙 / > 85% 红，内存 > 80 / > 90，磁盘 > 80 / > 90，错误率 > 5%，P95 > 1s，均以虚线显示）。想按指导书现场加一条，就在面板右侧 Panel options → Thresholds 里改数值或新增。

## 目录结构

```
/home/cloud-admin/cloud-monitoring/
├── docker-compose.yml              # 7 个服务、健康检查、依赖关系、命名卷
├── .env.example                    # 可选的端口与 Grafana 口令覆盖
├── .gitignore                      # 忽略 data/、*.log、.env、positions.yaml
├── README.md
├── prometheus/
│   ├── prometheus.yml              # 抓取配置 + rule_files
│   └── alert.rules.yml             # 7 条告警规则（可用性 / 主机 / 容器 / 业务）
├── loki/
│   └── local-config.yaml           # 单机 Loki，filesystem + TSDB 索引，7 天保留
├── promtail/
│   └── config.yml                  # 读容器 json-file 日志 + demo-api 日志文件
├── grafana/
│   ├── provisioning/
│   │   ├── datasources/datasources.yml   # Prometheus(uid=prometheus) / Loki(uid=loki)
│   │   └── dashboards/dashboards.yml     # 面板自动装载（目录扫描）
│   └── dashboards/
│       └── overview.json           # 「云监控总览」面板，可单独导入
├── app/
│   ├── main.py                     # FastAPI 服务：/metrics、/work、结构化日志
│   ├── requirements.txt
│   └── Dockerfile
├── scripts/
│   ├── up.sh                       # 一键启动（sudo 适配 + 自检 + 端口检查 + 等待就绪）
│   ├── verify.sh                   # 逐项自检，输出 PASS / FAIL
│   └── loadtest.sh                 # 压测 /work 造业务负载与异常
└── docs/
    ├── test-record.md              # 测试用例记录表（编号与指导书对齐）
    └── paper-outline.md            # 论文章节大纲与文件映射
```

## 关键配置说明

### Prometheus（改完必须重启）

`prometheus/prometheus.yml` 与 `prometheus/alert.rules.yml` 以文件方式挂进容器，**修改宿主机文件不会自动生效**：

```bash
# 指导书方式：重启容器（数据在命名卷里，不会丢）
sudo docker compose restart prometheus

# 备选：热加载（compose 已开启 --web.enable-lifecycle，只重读配置与规则，不动 TSDB）
curl -X POST http://localhost:9090/-/reload
```

其它要点：

- 抓取间隔：全局 15s，demo-api 单独 5s（便于压测时快速看到曲线变化）。
- 告警阈值：`HighCPUUsage` 用 `> 20` + `for: 30s`（指导书原文），这样一次 `stress` 压测就能完整看到 `inactive → pending → firing → resolved`；生产环境应把这个数字调高（如 `> 80`、`for: 5m`）。
- 规则分组：`service-availability`（1 分钟窗口发现服务下线）、`host-resources`、`container-resources`、`business-metrics`。
- 告警只做「评估 + 记录」，发邮件/企业微信需要另接 Alertmanager（属于创新项，本骨架未包含）。

### Grafana 登录与数据源

- 默认账号 `admin` / `admin`（`GF_SECURITY_ADMIN_PASSWORD` 默认值即 admin，与指导书一致）。
- **没有开启匿名免登录**：指导书 TC-01 要求能截到登录页/登录后的界面，anonymous 会把登录页直接跳过。如果确实需要免登录（例如论文里用 iframe 嵌面板），在 compose 的 grafana 服务下追加：

```yaml
      GF_AUTH_ANONYMOUS_ENABLED: "true"
      GF_AUTH_ANONYMOUS_ORG_ROLE: Viewer
      GF_SECURITY_ALLOW_EMBEDDING: "true"
```

- 数据源由 `grafana/provisioning/datasources` 预置（URL 为容器内服务名 `http://prometheus:9090`、`http://loki:3100`），且 `editable: true`，方便按指导书点 Save & test、演示 TC-B03。

### demo-api

| 接口 | 说明 |
| --- | --- |
| `GET /health` | 健康检查，返回 uptime |
| `GET /metrics` | Prometheus 文本格式：请求数、耗时直方图、错误数、并发数 |
| `GET /work?duration_ms=200&fail_rate=0.3&status=500` | 可控耗时 / 错误率 / 强制状态码 |

指标清单：`demo_api_requests_total{method,endpoint,status}`、`demo_api_request_duration_seconds{endpoint}`、`demo_api_errors_total{endpoint,reason}`、`demo_api_inflight_requests`、`demo_api_work_duration_seconds`、`demo_api_info{version}`。

日志为单行 JSON，同时写 stdout 与 `/var/log/demo-api/demo-api.log`（命名卷 `cloud-monitoring-demo-api-logs`，由 promtail 采集）。

### 日志采集

`promtail/config.yml` 有两条抓取任务：

1. `docker`：直接读宿主机 `/var/lib/docker/containers/*/*-json.log`（compose 已把该目录只读挂进 promtail），用 pipeline_stages 的 `json` 把 docker json-file 的 `{"log":...,"stream":...,"time":...}` 拆开，只把真正的日志正文（`output`）推给 Loki，并附带 `job="docker"`、`stream`、`container_id`（容器 ID 前 12 位）标签。
   - **为什么不用 `docker_sd`**：promtail 2.9.4 内置的 Docker 客户端 API 版本是 1.42，而 Docker 29 要求 ≥ 1.44，`docker_sd` 会每 5s 报一次 `client version 1.42 is too old` 且发现不到任何容器；`DOCKER_API_VERSION` 环境变量在 2.9.4 里也不生效。所以改为读 json 日志文件这条路径（不升级镜像版本）。
2. `demo-api-file`：直接读 `/var/log/demo-api/*.log`，把 JSON 日志里的 `level`、`endpoint` 提取为标签。

宿主机需要挂给 promtail 的目录：`/var/lib/docker/containers`（json-file 日志，`job="docker"` 用）、`/var/log/demo-api`（demo-api 落盘日志卷，`job="demo-api"` 用）、`/var/run/docker.sock`（仍挂载，但 promtail 2.9.4 用不上，见 TC-B04）。

### 数据持久化

| 命名卷 | 内容 |
| --- | --- |
| `cloud-monitoring-prometheus-data` | 指标数据（15 天保留） |
| `cloud-monitoring-grafana-data` | Grafana 配置、用户、密钥 |
| `cloud-monitoring-loki-data` | 日志块与索引（7 天保留） |
| `cloud-monitoring-promtail-positions` | 日志读取位点 |
| `cloud-monitoring-demo-api-logs` | demo-api 落盘日志 |

关机不丢数据；清空数据用 `sudo docker compose down -v`。下次开机 Docker 自启后，`restart: unless-stopped` 的容器跟着自启，再执行一次 `sudo docker compose up -d` 幂等确认即可。

## 日志检索示例

Grafana → Explore → 选择 Loki 数据源：

```logql
# 1. 所有容器日志（job="docker"，来自 /var/lib/docker/containers/*-json.log，日志正文已从 JSON 里解出）
{job="docker"}

# 2. 只看错误日志
#    promtail / node-exporter / loki 等容器是 level=error 的纯文本日志
{job="docker"} |~ "level=(?i)error"
#    demo-api 是结构化 JSON，错误级别在 "level": "ERROR" 上（/work?fail_rate=1 可造）
{job="docker"} |= "\"level\": \"ERROR\""
#    想只看某个容器，用 container_id（取前 12 位，值见下一段命令）
{job="docker", container_id="2e0696c531fc"}

# 3. demo-api 的全部日志 / 只看错误（文件采集，job="demo-api"，与容器 stdout 互补）
{service="demo-api"}
{service="demo-api"} | json | level="ERROR"

# 4. 日志速率（用于告警/图表）
sum(count_over_time({service="demo-api"} | json | level="ERROR" [1m]))
```

> 上面 `{job="docker"}` 之所以能查到数据，是因为容器日志走的是「读宿主机 `/var/lib/docker/containers/*/*-json.log`」这条路，而不是 `docker_sd`：promtail 2.9.4 内置的 Docker 客户端 API 版本是 1.42，Docker 29 要求 ≥ 1.44，`docker_sd` 会持续报 `client version 1.42 is too old` 且发现不到容器（`DOCKER_API_VERSION` 在 2.9.4 里也不生效）。
> 顺带一提：`{job="docker"} |= "ERROR"` 这种纯大写关键字过滤也能返回结果，但会把 Loki 自己查询语句里出现的 `ERROR` 一并匹配进来，按 `level=` 过滤更准。

命令行（无 logcli 时用 HTTP API）：

```bash
# 所有容器日志，最近 5 条
curl -sG http://localhost:3100/loki/api/v1/query_range \
  --data-urlencode 'query={job="docker"}' \
  --data-urlencode 'limit=5'

# 只看 demo-api 的 ERROR 日志
curl -sG http://localhost:3100/loki/api/v1/query_range \
  --data-urlencode 'query={job="docker"} |= "\"level\": \"ERROR\""' \
  --data-urlencode 'limit=5'

# 当前有哪些容器在写日志（container_id 取值）
curl -s http://localhost:3100/loki/api/v1/label/container_id/values
```

## 压测演示

### 1. 主机 CPU 压测（指导书 TC-05，验证告警触发/恢复）

```bash
sudo apt-get install -y stress
stress --cpu 4 --timeout 300s        # 4 个 worker 压 5 分钟，提前停按 Ctrl+C
```

同时观察：Grafana「主机 CPU 使用率」曲线上升 → Prometheus → Alerts 里 `HighCPUUsage` 从 `inactive → pending → firing` → 停压测后回到 `inactive`（RESOLVED）。

### 2. 业务指标压测（验证 QPS / P95 / 错误率面板）

```bash
# 正常流量：4 并发 30 秒
bash scripts/loadtest.sh -d 30 -c 4

# 慢请求：每次 800ms，观察 P95 上升与 DemoApiSlowRequests 告警
bash scripts/loadtest.sh -m slow -d 60 -c 8

# 故障注入：50% 概率 503，观察错误率与 DemoApiHighErrorRate 告警
bash scripts/loadtest.sh -m error -d 60 -c 4
```

配合观察：Grafana 面板第 3 行「QPS / P95 / 错误率」，Prometheus → Alerts（`for` 2~3 分钟后 firing），同时间窗切到「demo-api 实时日志」面板按 `level="ERROR"` 过滤，对照指标与日志。

## WSL2 与虚拟机的差异

指导书按 Ubuntu 虚拟机（VMware/VirtualBox，桥接网卡 IP 如 `192.168.80.134`）编写，在 WSL2 上跑大部分步骤一样，但下面这些点会不同：

| 差异点 | 虚拟机（指导书环境） | WSL2 |
| --- | --- | --- |
| Docker 安装方式 | 发行版内直接装 Docker Engine | **推荐在 WSL2 发行版内装 Docker Engine**；用 Docker Desktop 的 WSL2 后端会导致 cAdvisor 无容器指标、promtail 读不到 `/var/lib/docker/containers`（该路径在发行版内不存在） |
| `systemctl` / 开机自启 | 原生 systemd，`sudo systemctl status docker` 直接可用 | 需在 `/etc/wsl.conf` 写 `[boot] systemd=true` 并 `wsl --shutdown` 重启；否则 `systemctl` 不可用，容器也不会开机自启，每次都要手动 `sudo service docker start` |
| 访问地址 | `http://192.168.80.134:9090` 等 VM IP | Windows 浏览器用 `http://localhost:9090`（WSL2 自动端口转发）；局域网其他机器访问需在 Windows 侧加 `netsh interface portproxy` 并放行防火墙 |
| 项目路径 | `/home/cloud-admin/cloud-monitoring` | 放在 WSL2 内部家目录（如 `~/cloud-monitoring`）；**不要放在 `/mnt/c/...`**，跨文件系统 IO 慢且文件权限/inode 语义不同，容易出现 promtail 读日志失败、构建极慢 |
| 内存/磁盘 | 按虚拟机配置（≥4GB / 10GB） | 默认最多用宿主内存的 50%，可在 `C:\Users\<你>\.wslconfig` 里设 `memory=4GB` 以上；磁盘占用看 `df -h /`（虚拟磁盘会增长但不会自动收缩） |
| `sudo` | `cloud-admin` 不在 docker 组，必须 `sudo docker ...` | 若把 WSL2 用户加入 docker 组，可以直接 `docker ...`；`scripts/*.sh` 会自动判断是否加 sudo，两种都适用 |
| `/proc`、`/sys`、cgroup | 真实宿主机数据 | node-exporter 看到的是 **WSL2 虚拟机**的 `/proc`、`/sys`（不是你 Windows 主机的），CPU/内存数值对应 WSL2 的资源，属正常现象；cgroup v2 在 WSL2 内核里可用，cAdvisor 能采到容器指标 |
| 时间/时区 | 与宿主机一致 | 长时间休眠后 WSL2 时钟可能漂移，Grafana 时间轴对不上时执行 `sudo hwclock -s` 或重启 WSL |
| `stress` 压测 | `sudo apt-get install -y stress` | 同样可用，但压的是 WSL2 的 CPU，`--cpu 4` 会与 Windows 争抢资源，压测时长建议缩短 |

## 常用命令（服务管理速查）

```bash
sudo docker compose up -d             # 启动所有组件（幂等，已在跑的容器不动）
sudo docker compose ps                # 查看状态
sudo docker compose logs -f prometheus # 看某个组件日志
sudo docker compose restart prometheus # 改了 prometheus.yml / alert.rules.yml 后重载
sudo docker compose stop node-exporter # TC-B01：制造采集目标 DOWN
sudo docker compose down              # 停止（保留数据卷）
sudo docker compose down -v           # 停止并清空数据卷
curl http://localhost:9090/-/healthy  # Prometheus 健康
curl http://localhost:3100/ready      # Loki 健康
curl http://localhost:9080/targets    # Promtail 采集目标
```

## 常见问题

**1. 启动报 `port is already allocated`**
宿主机 9090/3000/8000/8080/3100 可能被占用（例如之前装过别的 Prometheus）。`cp .env.example .env` 后改对应端口并 `sudo docker compose up -d`；`scripts/verify.sh` 会自动读取 `.env` 里的新端口。

**2. cAdvisor 的 target 是 UP 但没有容器指标**
确认镜像用的是 `gcr.m.daocloud.io/cadvisor/cadvisor:v0.47.2`（v0.45 以下不支持 cgroup v2），并确认 `/var/lib/docker`、`/sys`、`/var/run` 三段挂载都在；Ubuntu 22.04+ 若仍为空，`sudo docker logs cadvisor 2>&1 | head -30` 看 cgroup 相关报错。

**3. 改了告警规则但不生效 / 面板显示 No data**
规则文件改了要 `sudo docker compose restart prometheus`（或 `curl -X POST http://localhost:9090/-/reload`）；面板 No data 先看 Prometheus → Status → Targets 是否有 down，再确认时间范围和指标名大小写。

**4. Grafana 里查不到 Loki 日志**
按指导书排查：`curl http://localhost:9080/targets`（promtail 已映射该端口）看采集目标；`curl http://localhost:3100/ready` 看 Loki 状态。容器日志来自 `/var/lib/docker/containers/*/*-json.log`：promtail 首次发现某个日志文件时会从头读，之后只读新增行，所以想现场制造可查的容器日志，先 `sudo docker compose restart grafana` 再查 `{job="docker"}`。

**5. Grafana 首登录要求改密码**
指导书要求用 `admin` / `admin`，弹出改密提示时点 Skip 即可；也可在 `.env` 里指定 `GRAFANA_ADMIN_PASSWORD`。

**6. 构建 demo-api 卡在 pip install**
`app/Dockerfile` 里 `pip install -r requirements.txt` 走 PyPI，国内网络可能超时。把该行改成
`RUN pip install --no-cache-dir -i https://pypi.tuna.tsinghua.edu.cn/simple -r requirements.txt` 后重新 `sudo docker compose up -d --build` 即可。demo-api 是附加服务，若只想先跑通 6 个监控组件，可先 `sudo docker compose up -d prometheus grafana node-exporter cadvisor loki promtail`。

## 提交物清单

| 提交物 | 说明 |
| --- | --- |
| 课程论文 | 按学校模板撰写，提交到学习通「课程设计作业」；素材见 [docs/paper-outline.md](docs/paper-outline.md) |
| 项目文件 | `/home/cloud-admin/cloud-monitoring` 下所有文件推送到远程仓库（`.env`、日志、`positions.yaml` 已由 `.gitignore` 排除） |
| 验收截图 | 至少：`docker compose ps`、Targets 全 UP、仪表盘（含阈值线）、Alerts 的 firing/resolved、Loki 日志检索、压测前后曲线对比 |
| 测试记录 | 填写 [docs/test-record.md](docs/test-record.md)（用例编号与指导书 TC-01~TC-06 / TC-B01~TC-B04 对齐） |

## 作者信息

| 项目 | 内容 |
| --- | --- |
| 姓名 | `<填写姓名>` |
| 学号 | `<填写学号>` |
| 班级 | `<填写班级>` |
| 课程 | 云计算应用技术 |
| 指导教师 | 罗健 |
| 完成日期 | `<YYYY-MM-DD>` |
