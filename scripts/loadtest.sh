#!/usr/bin/env bash
# 压测脚本：并发调用 demo-api 的 /work 接口，制造 QPS、延迟或错误
# 用法：
#   bash scripts/loadtest.sh                       # 默认：4 并发 30 秒，正常请求
#   bash scripts/loadtest.sh -d 60 -c 8            # 8 并发压 60 秒
#   bash scripts/loadtest.sh -m slow -d 30         # 慢请求（每次 800ms）
#   bash scripts/loadtest.sh -m error -d 30        # 50% 概率返回 503
#   bash scripts/loadtest.sh -m mixed -d 45        # 正常/慢/错误混合
set -uo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

DURATION=30
CONCURRENCY=4
MODE="normal"
BASE_URL=""

usage() {
  sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'
  exit 1
}

while getopts "d:c:m:u:h" opt; do
  case "$opt" in
    d) DURATION="$OPTARG" ;;
    c) CONCURRENCY="$OPTARG" ;;
    m) MODE="$OPTARG" ;;
    u) BASE_URL="$OPTARG" ;;
    *) usage ;;
  esac
done

if [ -f .env ]; then
  # shellcheck disable=SC1091
  set -a
  . ./.env
  set +a
fi
BASE_URL="${BASE_URL:-http://127.0.0.1:${DEMO_API_PORT:-8000}}"

command -v curl >/dev/null 2>&1 || { echo "需要 curl" >&2; exit 1; }
case "$DURATION" in ''|*[!0-9]*) echo "-d 必须是整数秒" >&2; exit 1 ;; esac
case "$CONCURRENCY" in ''|*[!0-9]*) echo "-c 必须是整数" >&2; exit 1 ;; esac
[ "$CONCURRENCY" -ge 1 ] || { echo "-c 至少为 1" >&2; exit 1; }

build_query() {
  case "$MODE" in
    normal) echo "duration_ms=50&fail_rate=0" ;;
    slow)   echo "duration_ms=800&fail_rate=0" ;;
    error)  echo "duration_ms=10&fail_rate=0.5" ;;
    mixed)
      case $((RANDOM % 3)) in
        0) echo "duration_ms=50&fail_rate=0" ;;
        1) echo "duration_ms=800&fail_rate=0" ;;
        *) echo "duration_ms=10&fail_rate=0.5" ;;
      esac
      ;;
    *) echo "未知 mode: ${MODE}（可选 normal|slow|error|mixed）" >&2; exit 1 ;;
  esac
}

# 记录起始指标，用于算差值
prom() {
  local prom_port="${PROMETHEUS_PORT:-9090}"
  curl -fsS --max-time 5 -G "http://127.0.0.1:${prom_port}/api/v1/query" \
    --data-urlencode "query=$1" 2>/dev/null
}
before="$(prom 'sum(demo_api_requests_total)')"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

END_AT=$(( $(date +%s) + DURATION ))

echo "压测目标 : ${BASE_URL}/work"
echo "模式     : ${MODE}"
echo "并发     : ${CONCURRENCY}"
echo "时长     : ${DURATION}s"
echo "开始时间 : $(date '+%F %T')"
echo "------------------------------------------------------------"

worker() {
  local id="$1"
  local count=0
  local code
  while [ "$(date +%s)" -lt "$END_AT" ]; do
    code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 15 "${BASE_URL}/work?$(build_query)")"
    count=$((count + 1))
    echo "$code" >> "${TMP_DIR}/codes"
  done
  echo "$count" > "${TMP_DIR}/count.${id}"
}

pids=()
for i in $(seq 1 "$CONCURRENCY"); do
  worker "$i" &
  pids+=("$!")
done

for pid in "${pids[@]}"; do wait "$pid"; done

TOTAL=0
for f in "${TMP_DIR}"/count.*; do
  [ -e "$f" ] || continue
  TOTAL=$((TOTAL + $(cat "$f")))
done

OK_2XX=0
ERR_5XX=0
OTHER=0
if [ -f "${TMP_DIR}/codes" ]; then
  OK_2XX="$(grep -c '^2' "${TMP_DIR}/codes" || true)"
  ERR_5XX="$(grep -c '^5' "${TMP_DIR}/codes" || true)"
  OTHER="$(grep -cv -E '^(2|5)' "${TMP_DIR}/codes" || true)"
fi

echo "------------------------------------------------------------"
echo "总请求数 : ${TOTAL}"
echo "2xx      : ${OK_2XX}"
echo "5xx      : ${ERR_5XX}"
echo "其他     : ${OTHER}"
if [ "$DURATION" -gt 0 ]; then
  awk -v t="$TOTAL" -v d="$DURATION" 'BEGIN{printf "平均 QPS : %.2f\n", t/d}'
fi

after="$(prom 'sum(demo_api_requests_total)')"
if [ -n "$before" ] && [ -n "$after" ]; then
  echo "Prometheus 记录增量（可能有 5~15s 抓取延迟）："
  awk -v b="$before" -v a="$after" 'BEGIN{print "  before:", b, "\n  after :", a}'
fi

cat <<EOF

在 Grafana「云监控总览」中观察：
  - demo-api 请求速率（QPS） / 响应耗时 P95
  - demo-api 错误率（error / mixed 模式下应明显上升）
  - 容器 CPU / 内存占用

常用 PromQL：
  sum(rate(demo_api_requests_total[1m]))
  histogram_quantile(0.95, sum by (le) (rate(demo_api_request_duration_seconds_bucket[5m])))
  sum(rate(demo_api_errors_total[5m])) / clamp_min(sum(rate(demo_api_requests_total[5m])), 1e-9)
EOF
