#!/usr/bin/env bash
# 逐项自检：容器状态 -> 各服务 HTTP 可用 -> 指标可查 -> 告警规则已加载 -> 日志已入库
# 输出 PASS / FAIL / WARN，任一 FAIL 时退出码非 0
set -uo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

HOST="${HOST:-127.0.0.1}"
PASS=0
FAIL=0
WARN=0
FAILED_ITEMS=()

green() { printf '\033[32m%s\033[0m' "$1"; }
red() { printf '\033[31m%s\033[0m' "$1"; }
yellow() { printf '\033[33m%s\033[0m' "$1"; }

pass() { PASS=$((PASS + 1)); printf '%s  %s\n' "$(green PASS)" "$1"; }
fail() { FAIL=$((FAIL + 1)); FAILED_ITEMS+=("$1"); printf '%s  %s%s\n' "$(red FAIL)" "$1" "${2:+  ($2)}"; }
warn() { WARN=$((WARN + 1)); printf '%s  %s%s\n' "$(yellow WARN)" "$1" "${2:+  ($2)}"; }

# ------------------------------------------------------------------ 读取端口
if [ -f .env ]; then
  # shellcheck disable=SC1091
  set -a
  . ./.env
  set +a
fi
PROM_PORT="${PROMETHEUS_PORT:-9090}"
NODE_PORT="${NODE_EXPORTER_PORT:-9100}"
CADVISOR_PORT="${CADVISOR_PORT:-8080}"
GRAFANA_PORT="${GRAFANA_PORT:-3000}"
LOKI_PORT="${LOKI_PORT:-3100}"
PROMTAIL_PORT="${PROMTAIL_PORT:-9080}"
DEMO_PORT="${DEMO_API_PORT:-8000}"
GRAFANA_USER="${GRAFANA_ADMIN_USER:-admin}"
GRAFANA_PASS="${GRAFANA_ADMIN_PASSWORD:-admin}"

# cloud-admin 不在 docker 组，访问 /var/run/docker.sock 需要 root
if docker info >/dev/null 2>&1; then
  DOCKER=(docker)
else
  DOCKER=(sudo docker)
fi

PROM="http://${HOST}:${PROM_PORT}"
DEMO="http://${HOST}:${DEMO_PORT}"
GRAFANA="http://${HOST}:${GRAFANA_PORT}"
LOKI="http://${HOST}:${LOKI_PORT}"

http_ok() { curl -fsS -o /dev/null --max-time 5 "$1" 2>/dev/null; }

prom_api() { curl -fsS --max-time 8 -G "${PROM}/api/v1/$1" --data-urlencode "query=$2" 2>/dev/null; }

has_result() {
  # $1 = PromQL，$2 = 说明
  local out
  out="$(prom_api query "$1")"
  printf '%s' "$out" | grep -q '"result":\[{'
}

up_is_one() {
  # $1 = job 名，判断 up{job="..."} 是否为 1
  local out
  out="$(prom_api query "up{job=\"$1\"}")"
  printf '%s' "$out" | grep -q '"value":\[[0-9.]*,"1"\]'
}

section() { printf '\n\033[36m== %s ==\033[0m\n' "$1"; }

# --------------------------------------------------------------- 1. 容器状态
section "容器状态"

if ! command -v docker >/dev/null 2>&1; then
  fail "docker 命令不可用，无法检查容器状态"
else
  running="$("${DOCKER[@]}" compose ps --services --status running 2>/dev/null | sort | tr '\n' ' ')"
  expected="cadvisor demo-api grafana loki node-exporter prometheus promtail"
  for svc in $expected; do
    if printf '%s' "$running" | grep -qw "$svc"; then
      pass "容器 ${svc} 处于 running"
    else
      fail "容器 ${svc} 未运行" "docker compose ps"
    fi
  done

  unhealthy="$("${DOCKER[@]}" compose ps --format '{{.Service}} {{.Health}}' 2>/dev/null | awk '$2=="unhealthy"{print $1}' | tr '\n' ' ')"
  if [ -z "$unhealthy" ]; then
    pass "所有容器健康检查均为 healthy"
  else
    fail "以下容器 health 为 unhealthy：${unhealthy}"
  fi
fi

# ---------------------------------------------------------- 2. 服务 HTTP 可用
section "服务端点可用性"

check_url() { # $1 名称 $2 URL
  if http_ok "$2"; then pass "$1 可访问（$2）"; else fail "$1 不可访问" "$2"; fi
}

check_url "Prometheus  /-/healthy" "${PROM}/-/healthy"
check_url "node-exporter /metrics" "http://${HOST}:${NODE_PORT}/metrics"
check_url "cadvisor     /healthz" "http://${HOST}:${CADVISOR_PORT}/healthz"
check_url "Grafana      /api/health" "${GRAFANA}/api/health"
check_url "Loki         /ready" "${LOKI}/ready"
check_url "promtail     /ready" "http://${HOST}:${PROMTAIL_PORT}/ready"
check_url "demo-api     /health" "${DEMO}/health"

# ------------------------------------------------------------- 3. 抓取目标
section "Prometheus 抓取目标"

targets_out="$(curl -fsS --max-time 8 "${PROM}/api/v1/targets?state=active" 2>/dev/null)"
if [ -z "$targets_out" ]; then
  fail "无法获取 Prometheus targets"
else
  up_count="$(printf '%s' "$targets_out" | grep -o '"health":"up"' | wc -l | tr -d ' ')"
  down_count="$(printf '%s' "$targets_out" | grep -o '"health":"down"' | wc -l | tr -d ' ')"
  if [ "$up_count" -ge 6 ]; then
    pass "存活抓取目标 ${up_count} 个（${down_count} 个 down）"
  else
    fail "存活抓取目标仅 ${up_count} 个" "期望 >= 6"
  fi
  if [ "$down_count" -gt 0 ]; then
    warn "存在 ${down_count} 个 down 目标" "执行 ${DOCKER[*]} compose logs 查看；Grafana 版本若对 /metrics 鉴权则属预期"
  fi

  # 指导书 TC-02：node-exporter 与 cadvisor 必须 UP
  for job in node-exporter cadvisor; do
    if up_is_one "$job"; then
      pass "target ${job} 为 UP（指导书 TC-02）"
    else
      fail "target ${job} 不为 UP" "prometheus.yml 里目标应写服务名 ${job}"
    fi
  done
fi

# ------------------------------------------------------------- 4. 指标可查
section "指标可查询"

if has_result 'up{job="prometheus"}'; then pass "查询 up 指标返回数据"; else fail "查询 up 指标无数据"; fi
if has_result 'node_cpu_seconds_total{mode="idle"}'; then pass "主机 CPU 指标存在（node-exporter）"; else fail "主机 CPU 指标缺失" "node-exporter"; fi
if has_result 'node_memory_MemAvailable_bytes'; then pass "主机内存指标存在"; else fail "主机内存指标缺失"; fi
# cAdvisor 的 name 标签在不同版本下可能带前导斜杠（/demo-api），用正则兜底
if has_result 'container_cpu_usage_seconds_total{name=~".*demo-api.*"}'; then
  pass "容器 CPU 指标存在（cadvisor / demo-api）"
else
  fail "容器 CPU 指标缺失" "cadvisor 未采集到 demo-api，检查 /var/lib/docker、/sys 挂载与 cgroup v2"
fi

# 先访问一次 /work 生成业务流量，再断言业务指标
curl -fsS --max-time 5 "${DEMO}/work?duration_ms=20" >/dev/null 2>&1
sleep 6
if has_result 'demo_api_requests_total'; then
  pass "业务指标 demo_api_requests_total 有数据"
else
  fail "业务指标 demo_api_requests_total 无数据" "检查 /metrics 抓取间隔（5s）后重试"
fi
if has_result 'demo_api_request_duration_seconds_bucket'; then
  pass "耗时直方图 demo_api_request_duration_seconds 有数据"
else
  fail "耗时直方图无数据"
fi
if curl -fsS --max-time 5 "${DEMO}/metrics" 2>/dev/null | grep -q '^demo_api_errors_total'; then
  pass "错误计数指标 demo_api_errors_total 已暴露"
else
  fail "错误计数指标未暴露"
fi

# ------------------------------------------------------------ 5. 告警规则
section "告警规则加载"

rules_out="$(curl -fsS --max-time 8 "${PROM}/api/v1/rules" 2>/dev/null)"
if [ -z "$rules_out" ]; then
  fail "无法获取 /api/v1/rules"
else
  for rule in ServiceDown HighCPUUsage HighMemoryUsage DemoApiHighErrorRate; do
    if printf '%s' "$rules_out" | grep -q "\"name\":\"${rule}\""; then
      pass "告警规则 ${rule} 已加载"
    else
      fail "告警规则 ${rule} 未加载" "检查 prometheus/alert.rules.yml"
    fi
  done
  rule_err="$(printf '%s' "$rules_out" | grep -o '"health":"err"' | wc -l | tr -d ' ')"
  if [ "$rule_err" -eq 0 ]; then
    pass "所有规则表达式语法 health=ok"
  else
    fail "存在 ${rule_err} 条规则语法错误" "查看 Prometheus /rules 页面"
  fi
fi

# ----------------------------------------------------------------- 6. 日志
section "日志入库（Loki）"

labels_out="$(curl -fsS --max-time 8 "${LOKI}/loki/api/v1/labels" 2>/dev/null)"
if printf '%s' "$labels_out" | grep -q '"status":"success"'; then
  pass "Loki 查询接口可用"
else
  fail "Loki 查询接口异常" "${LOKI}/loki/api/v1/labels"
fi

log_found=0
for _ in 1 2 3 4 5 6; do
  q_out="$(curl -fsS --max-time 8 -G "${LOKI}/loki/api/v1/query_range" \
    --data-urlencode 'query={service="demo-api"}' \
    --data-urlencode 'limit=5' 2>/dev/null)"
  if printf '%s' "$q_out" | grep -q '"values":\[\[\"'; then
    log_found=1
    break
  fi
  sleep 5
done
if [ "$log_found" -eq 1 ]; then
  pass "已查询到 demo-api 日志流 {service=\"demo-api\"}"
else
  warn "暂未查询到 demo-api 日志" "promtail 首次推送有延迟，可稍后重试；仍为空请查 ${DOCKER[*]} compose logs promtail"
fi

# 指导书 TC-06：{job="docker"} 能查到容器日志（依赖 docker.sock 采集）
docker_log=0
for _ in 1 2 3 4 5 6; do
  q_out="$(curl -fsS --max-time 8 -G "${LOKI}/loki/api/v1/query_range" \
    --data-urlencode 'query={job="docker"}' \
    --data-urlencode 'limit=5' 2>/dev/null)"
  if printf '%s' "$q_out" | grep -q '"values":\[\[\"'; then
    docker_log=1
    break
  fi
  sleep 5
done
if [ "$docker_log" -eq 1 ]; then
  pass "已查询到容器日志流 {job=\"docker\"}（指导书 TC-06）"
else
  warn "暂未查询到 {job=\"docker\"} 日志" "Promtail 只采集启动后新产生的日志，可先 ${DOCKER[*]} compose restart grafana 再重试"
fi

# -------------------------------------------------------------- 7. Grafana
section "Grafana 数据源与面板"

ds_out="$(curl -fsS --max-time 8 -u "${GRAFANA_USER}:${GRAFANA_PASS}" "${GRAFANA}/api/datasources" 2>/dev/null)"
if [ -z "$ds_out" ]; then
  fail "Grafana 数据源接口不可用" "检查 .env / compose 中 GRAFANA_ADMIN_PASSWORD 是否为 admin"
else
  for ds in Prometheus Loki; do
    if printf '%s' "$ds_out" | grep -q "\"name\":\"${ds}\""; then
      pass "数据源 ${ds} 已自动装配"
    else
      fail "数据源 ${ds} 未装配" "检查 grafana/provisioning/datasources"
    fi
  done
fi

dash_out="$(curl -fsS --max-time 8 -u "${GRAFANA_USER}:${GRAFANA_PASS}" \
  -G "${GRAFANA}/api/search" --data-urlencode 'query=云监控' 2>/dev/null)"
if printf '%s' "$dash_out" | grep -q 'cloud-monitoring-overview'; then
  pass "面板「云监控总览」已加载"
else
  fail "面板「云监控总览」未找到" "检查 grafana/dashboards/overview.json 与 provisioning/dashboards"
fi

# ------------------------------------------------------------------ 汇总
printf '\n\033[36m== 汇总 ==\033[0m\n'
printf 'PASS: %d    FAIL: %d    WARN: %d\n' "$PASS" "$FAIL" "$WARN"
if [ "$FAIL" -gt 0 ]; then
  printf '\n失败项：\n'
  for item in "${FAILED_ITEMS[@]}"; do printf '  - %s\n' "$item"; done
  exit 1
fi
printf '\n全部检查通过。\n'
