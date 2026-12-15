# ---- Build stage: install dependencies only ----
# The image does NOT download data or train. The trained model (rain_model.pkl and
# model_metrics.json) is committed to the repository and copied in below, so the build
# is fast and needs no external network beyond PyPI. To refresh the model, retrain
# outside the build: python -m src.model.data && python -m src.model.train
FROM python:3.12-slim AS builder

ENV PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

WORKDIR /app

RUN python -m venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH"

COPY requirements.txt .
RUN pip install -r requirements.txt

# ---- Runtime stage ----
FROM python:3.12-slim

ENV PATH="/opt/venv/bin:$PATH" \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PORT=8000 \
    FORWARDED_ALLOW_IPS="*"

RUN useradd --create-home --uid 10001 appuser

# Pick up Debian security fixes published after the base image was built (keeps the Trivy gate green).
# APT_REFRESH changes every day in CI, so the build cache cannot keep serving an old "apt-get upgrade" layer.
ARG APT_REFRESH=local
RUN echo "apt refresh: ${APT_REFRESH}" \
    && apt-get update \
    && apt-get upgrade -y --no-install-recommends \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

COPY --from=builder /opt/venv /opt/venv
COPY src/ src/
COPY rain_model.pkl model_metrics.json ./
COPY static/ static/

# Fail the build, not the first request, if the committed model cannot be served
# (missing, trained for other features, pickled with another scikit-learn, or below the quality gate).
RUN python -m src.model.check

USER appuser

EXPOSE 8000

HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
    CMD python -c "import os, urllib.request; urllib.request.urlopen(f'http://127.0.0.1:{os.environ[\"PORT\"]}/health', timeout=4)"

CMD ["sh", "-c", "exec uvicorn src.main:app --host 0.0.0.0 --port ${PORT:-8000}"]
