#!/usr/bin/env bash
# 一键启动：环境自检 -> 准备 .env -> 端口检查 -> 拉起整套平台 -> 等待就绪
# 目标环境：Ubuntu 虚拟机，项目根目录 /home/cloud-admin/cloud-monitoring
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

info() { printf '\033[32m[INFO]\033[0m %s\n' "$*"; }
warn() { printf '\033[33m[WARN]\033[0m %s\n' "$*"; }
fail() { printf '\033[31m[FAIL]\033[0m %s\n' "$*" >&2; exit 1; }

# ------------------------------------------------------------------ 1. 环境自检
command -v docker >/dev/null 2>&1 || fail "未安装 docker，请先安装 Docker 29.7.1"

# cloud-admin 不在 docker 组，访问 /var/run/docker.sock 需要 root；
# 能免密直接跑就用 docker，否则自动加 sudo（首次会提示输入密码）
if docker info >/dev/null 2>&1; then
  DOCKER=(docker)
else
  command -v sudo >/dev/null 2>&1 || fail "当前用户无 docker 权限，且没有 sudo 可用，请把用户加入 docker 组或改用 root"
  DOCKER=(sudo docker)
  info "当前用户不能直接访问 /var/run/docker.sock，后续 docker 命令自动加 sudo"
fi

"${DOCKER[@]}" info >/dev/null 2>&1 || fail "Docker 守护进程未运行，请执行 sudo systemctl start docker"
"${DOCKER[@]}" compose version >/dev/null 2>&1 || fail "未检测到 docker compose，请安装 Docker Compose v5.3.1"

docker_ver="$("${DOCKER[@]}" version --format '{{.Server.Version}}' 2>/dev/null || true)"
compose_ver="$("${DOCKER[@]}" compose version --short 2>/dev/null || true)"
info "Docker ${docker_ver:-未知} / Compose ${compose_ver:-未知}（指导书环境：Docker 29.7.1 + Compose v5.3.1）"

# 内存检查（仅 Linux 有效，非 Linux 跳过）
if [ -r /proc/meminfo ]; then
  mem_mb=$(awk '/MemTotal/ {printf "%d", $2/1024}' /proc/meminfo)
  if [ "$mem_mb" -lt 3800 ]; then
    warn "当前内存 ${mem_mb}MB，低于指导书要求的 4GB，Prometheus + Loki 同时运行可能 OOM"
  fi
fi

# ------------------------------------------------------------------ 2. 准备 .env
if [ ! -f .env ]; then
  cp .env.example .env
  info "已从 .env.example 生成 .env（Grafana 默认 admin / admin，与指导书一致）"
fi

# shellcheck disable=SC1091
set -a
. ./.env
set +a

# ---------------------------------------------------------------- 3. 端口可用性
check_port() {
  local port="$1" name="$2"
  if command -v ss >/dev/null 2>&1 && ss -ltn "sport = :${port}" 2>/dev/null | grep -q LISTEN; then
    warn "端口 ${port}（${name}）已被占用，若容器启动失败请修改 .env 中的端口"
  elif command -v lsof >/dev/null 2>&1 && lsof -iTCP:"${port}" -sTCP:LISTEN >/dev/null 2>&1; then
    warn "端口 ${port}（${name}）已被占用，若容器启动失败请修改 .env 中的端口"
  fi
}

check_port "${PROMETHEUS_PORT:-9090}" prometheus
check_port "${NODE_EXPORTER_PORT:-9100}" node-exporter
check_port "${CADVISOR_PORT:-8080}" cadvisor
check_port "${GRAFANA_PORT:-3000}" grafana
check_port "${LOKI_PORT:-3100}" loki
check_port "${PROMTAIL_PORT:-9080}" promtail
check_port "${DEMO_API_PORT:-8000}" demo-api

# --------------------------------------------------------------- 4. 配置语法
info "校验 docker-compose.yml 语法"
"${DOCKER[@]}" compose config -q || fail "docker-compose.yml 解析失败"

# ------------------------------------------------------------------ 5. 启动
info "构建并启动 7 个服务（指导书 6 个监控组件 + demo-api，首次会拉取镜像，耗时取决于网络）"
"${DOCKER[@]}" compose up -d --build

# ------------------------------------------------------- 6. 等待 Prometheus 就绪
PROM_URL="http://127.0.0.1:${PROMETHEUS_PORT:-9090}"
info "等待 Prometheus 就绪 ..."
for i in $(seq 1 60); do
  if curl -fsS --max-time 2 "${PROM_URL}/-/ready" >/dev/null 2>&1; then
    info "Prometheus 已就绪（${i}x2s）"
    break
  fi
  sleep 2
  if [ "$i" -eq 60 ]; then
    warn "Prometheus 60 次探测仍未就绪，请执行 sudo docker compose logs prometheus 排查"
  fi
done

# ------------------------------------------------------------------ 7. 汇总
cat <<EOF

============================================================
 启动完成，访问入口：
   Grafana      ${GRAFANA_URL:-http://localhost:${GRAFANA_PORT:-3000}}   账号 ${GRAFANA_ADMIN_USER:-admin} / ${GRAFANA_ADMIN_PASSWORD:-admin}
   Prometheus   http://localhost:${PROMETHEUS_PORT:-9090}
   demo-api     http://localhost:${DEMO_API_PORT:-8000}/metrics
   cAdvisor     http://localhost:${CADVISOR_PORT:-8080}
   Loki         http://localhost:${LOKI_PORT:-3100}/ready
============================================================
 下一步：
   1) bash scripts/verify.sh                逐项自检
   2) sudo apt-get install -y stress        主机 CPU 压测（TC-05）
      stress --cpu 4 --timeout 300s
   3) bash scripts/loadtest.sh -d 30 -c 4   业务指标压测
============================================================

EOF
