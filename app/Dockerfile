FROM python:3.11-slim

ENV PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    PIP_NO_CACHE_DIR=1 \
    LOG_FILE=/var/log/demo-api/demo-api.log

WORKDIR /app

COPY requirements.txt ./
RUN pip install --no-cache-dir -r requirements.txt

COPY main.py ./

# 非 root 运行；日志目录先建好并授权，命名卷首次挂载会继承该属主
RUN groupadd --system app \
    && useradd --system --gid app --no-create-home app \
    && mkdir -p /var/log/demo-api \
    && chown -R app:app /var/log/demo-api /app

USER app

EXPOSE 8000

HEALTHCHECK --interval=15s --timeout=3s --start-period=10s --retries=3 \
    CMD python -c "import urllib.request,sys; sys.exit(0 if urllib.request.urlopen('http://127.0.0.1:8000/health', timeout=2).status == 200 else 1)"

# 访问日志由应用自身的结构化日志承担，关闭 uvicorn 默认 access log 避免重复
CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8000", "--no-access-log"]
