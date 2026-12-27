"""demo-api：被监控的示例服务。

暴露三类能力：
1. /metrics  —— Prometheus 自定义业务指标（请求数、耗时、错误数、并发数）
2. /work     —— 可控耗时与错误率的压测接口，用于造负载和造异常
3. 结构化日志 —— JSON 行输出到 stdout，同时落盘到 LOG_FILE（供 promtail 采集）
"""

import asyncio
import json
import logging
import os
import random
import sys
import time
import uuid
from datetime import datetime, timezone

from fastapi import FastAPI, Query
from fastapi.responses import JSONResponse, Response
from prometheus_client import (
    CONTENT_TYPE_LATEST,
    Counter,
    Gauge,
    Histogram,
    generate_latest,
)

SERVICE_NAME = "demo-api"
VERSION = os.getenv("SERVICE_VERSION", "1.0.0")
LOG_FILE = os.getenv("LOG_FILE", "/var/log/demo-api/demo-api.log")
LOG_LEVEL = os.getenv("LOG_LEVEL", "INFO").upper()
START_TIME = time.time()

# --------------------------------------------------------------------------- 日志


class JsonFormatter(logging.Formatter):
    """把日志渲染成单行 JSON，方便 Loki / jq / grep 检索。"""

    EXTRA_KEYS = (
        "request_id",
        "method",
        "path",
        "status",
        "duration_ms",
        "client",
        "reason",
        "query",
    )

    def format(self, record: logging.LogRecord) -> str:
        payload = {
            "timestamp": datetime.now(timezone.utc)
            .isoformat(timespec="milliseconds")
            .replace("+00:00", "Z"),
            "level": record.levelname,
            "service": SERVICE_NAME,
            "logger": record.name,
            "message": record.getMessage(),
        }
        for key in self.EXTRA_KEYS:
            value = getattr(record, key, None)
            if value is not None:
                payload[key] = value
        if record.exc_info:
            payload["exception"] = self.formatException(record.exc_info)
        return json.dumps(payload, ensure_ascii=False)


def build_logger() -> logging.Logger:
    logger = logging.getLogger(SERVICE_NAME)
    logger.setLevel(LOG_LEVEL)
    logger.propagate = False
    if logger.handlers:
        return logger

    formatter = JsonFormatter()
    stream_handler = logging.StreamHandler(sys.stdout)
    stream_handler.setFormatter(formatter)
    logger.addHandler(stream_handler)

    try:
        os.makedirs(os.path.dirname(LOG_FILE), exist_ok=True)
        file_handler = logging.FileHandler(LOG_FILE, encoding="utf-8")
        file_handler.setFormatter(formatter)
        logger.addHandler(file_handler)
    except OSError as exc:
        # 目录不可写时降级为仅 stdout，不影响服务启动
        logger.warning("日志文件不可写，仅输出到 stdout", extra={"reason": str(exc)})
    return logger


logger = build_logger()

# ------------------------------------------------------------------------- 指标

REQUEST_COUNT = Counter(
    "demo_api_requests_total",
    "HTTP 请求总数",
    ["method", "endpoint", "status"],
)
REQUEST_LATENCY = Histogram(
    "demo_api_request_duration_seconds",
    "HTTP 请求耗时（秒）",
    ["endpoint"],
    buckets=(0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1.0, 2.5, 5.0, 10.0),
)
ERROR_COUNT = Counter(
    "demo_api_errors_total",
    "错误总数（HTTP 4xx/5xx 与模拟业务失败）",
    ["endpoint", "reason"],
)
INFLIGHT = Gauge(
    "demo_api_inflight_requests",
    "当前正在处理中的请求数",
)
WORK_LATENCY = Histogram(
    "demo_api_work_duration_seconds",
    "/work 接口模拟的业务耗时（秒）",
    buckets=(0.01, 0.05, 0.1, 0.25, 0.5, 1.0, 2.0, 5.0, 10.0),
)
APP_INFO = Gauge(
    "demo_api_info",
    "服务信息，恒为 1",
    ["version"],
)
APP_INFO.labels(VERSION).set(1)

# --------------------------------------------------------------------------- 应用

app = FastAPI(
    title="demo-api",
    version=VERSION,
    description="云监控与可观测性平台的被监控示例服务",
)


@app.middleware("http")
async def observe_requests(request, call_next):
    """统一埋点：计数、耗时、错误、结构化访问日志。"""
    if request.url.path == "/metrics":
        return await call_next(request)

    endpoint = request.url.path
    request_id = request.headers.get("x-request-id") or uuid.uuid4().hex[:12]
    started = time.perf_counter()
    status = 500
    INFLIGHT.inc()
    try:
        response = await call_next(request)
        status = response.status_code
        response.headers["X-Request-ID"] = request_id
        return response
    finally:
        elapsed = time.perf_counter() - started
        INFLIGHT.dec()
        REQUEST_COUNT.labels(request.method, endpoint, str(status)).inc()
        REQUEST_LATENCY.labels(endpoint).observe(elapsed)
        # 错误计数统一在这里记，保证 errors_total <= requests_total
        if status >= 400:
            ERROR_COUNT.labels(endpoint, f"http_{status}").inc()
        log = logger.warning if status >= 400 else logger.info
        log(
            "http_request",
            extra={
                "request_id": request_id,
                "method": request.method,
                "path": endpoint,
                "status": status,
                "duration_ms": round(elapsed * 1000, 2),
                "client": request.client.host if request.client else "unknown",
                "query": str(request.url.query) or None,
            },
        )


@app.get("/", include_in_schema=False)
async def index():
    return {
        "service": SERVICE_NAME,
        "version": VERSION,
        "endpoints": ["/health", "/metrics", "/work?duration_ms=100&fail_rate=0.1"],
    }


@app.get("/health")
async def health():
    """Kubernetes / Docker healthcheck 探针使用。"""
    return {
        "status": "ok",
        "service": SERVICE_NAME,
        "version": VERSION,
        "uptime_s": round(time.time() - START_TIME, 1),
    }


@app.get("/metrics", include_in_schema=False)
async def metrics():
    """Prometheus 文本格式指标。"""
    return Response(content=generate_latest(), media_type=CONTENT_TYPE_LATEST)


@app.get("/work")
async def work(
    duration_ms: int = Query(50, ge=0, le=30000, description="模拟业务耗时（毫秒）"),
    fail_rate: float = Query(0.0, ge=0.0, le=1.0, description="随机失败概率 0~1"),
    status: int = Query(0, ge=0, le=599, description="强制返回的 HTTP 状态码，0 表示正常"),
):
    """可控耗时 + 可控错误率的压测接口。

    示例：
      /work?duration_ms=200&fail_rate=0           正常慢请求
      /work?duration_ms=10&fail_rate=0.3          30% 概率返回 503
      /work?duration_ms=0&status=500              强制 500
    """
    await asyncio.sleep(duration_ms / 1000)
    WORK_LATENCY.observe(duration_ms / 1000)

    if status:
        logger.warning(
            "work 强制返回状态码",
            extra={"reason": "manual_status", "status": status, "path": "/work"},
        )
        return JSONResponse(
            status_code=status,
            content={"ok": False, "reason": "manual_status", "status": status},
        )

    if random.random() < fail_rate:
        logger.error(
            "work 模拟业务失败",
            extra={
                "reason": "simulated_failure",
                "path": "/work",
                "duration_ms": duration_ms,
            },
        )
        return JSONResponse(
            status_code=503,
            content={"ok": False, "reason": "simulated_failure"},
        )

    return {"ok": True, "duration_ms": duration_ms, "fail_rate": fail_rate}
