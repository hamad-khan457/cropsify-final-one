FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

WORKDIR /srv

# OpenMP for torch and scikit-learn. These first layers match the image the agro service
# was built with before the split, so a machine that built that reuses them.
RUN apt-get update && apt-get install -y --no-install-recommends libgomp1 \
    && rm -rf /var/lib/apt/lists/*

# CPU-only torch for the embedding model; the default wheel bundles CUDA (gigabytes).
# A machine with an NVIDIA GPU builds with TORCH_INDEX=https://download.pytorch.org/whl/cu126
# (docker-compose.gpu.yml) so the reranker can run there (KB_RERANK_DEVICE).
ARG TORCH_INDEX=https://download.pytorch.org/whl/cpu
# WHEELS: a folder URL holding every wheel (torch, its CUDA libraries, requirements.txt), used
# instead of the internet. pip cannot resume a broken download, so an unstable connection fails
# the GPU build on torch's large CUDA files; a download manager can fetch them instead
# (docker-compose.gpu-local.yml, docs/GPU-SETUP.md section 2d). Plain http is allowed for its
# host (a folder served from the build machine). Empty: download as usual.
ARG WHEELS=""
RUN if [ -n "${WHEELS}" ]; then \
      pip install --no-cache-dir --no-index --find-links "${WHEELS}" --trusted-host "$(echo "${WHEELS}" | sed -E 's#^[a-z]+://([^/:]+).*#\1#')" torch; \
    else \
      pip install --no-cache-dir --default-timeout=300 --retries 10 --index-url ${TORCH_INDEX} torch; \
    fi

COPY requirements.txt .
RUN if [ -n "${WHEELS}" ]; then \
      pip install --no-cache-dir --no-index --find-links "${WHEELS}" --trusted-host "$(echo "${WHEELS}" | sed -E 's#^[a-z]+://([^/:]+).*#\1#')" -r requirements.txt; \
    else \
      pip install --no-cache-dir --default-timeout=120 --retries 10 -r requirements.txt; \
    fi

# Bake the embedding model into the image, then run offline: a container start never
# waits on, or fails for, a download. Changing KB_EMBED_MODEL means rebuilding.
ENV HF_HOME=/srv/models
# The hub's 10 s read timeout fails the build on a slow connection; only the build downloads.
ARG HF_HUB_DOWNLOAD_TIMEOUT=300
ARG HF_HUB_ETAG_TIMEOUT=60
ARG KB_EMBED_MODEL=intfloat/multilingual-e5-small
# KB_EMBED_BAKE=0: the model is not downloaded here; a volume provides /srv/models instead
# (docker-compose.gpu-local.yml).
ARG KB_EMBED_BAKE=1
RUN if [ "${KB_EMBED_BAKE}" = "1" ]; then \
      python -c "from sentence_transformers import SentenceTransformer as S; S('${KB_EMBED_MODEL}', device='cpu')"; \
    fi
# The reranking model (ASSISTANT_USE_RERANK) only when asked for: BAAI/bge-reranker-v2-m3 adds
# about 2 GB to the image. Without it, reranking is unavailable and search keeps the fused order.
ARG KB_RERANK_MODEL=""
RUN if [ -n "${KB_RERANK_MODEL}" ]; then       python -c "from sentence_transformers import CrossEncoder as C; C('${KB_RERANK_MODEL}', device='cpu')";     fi
ENV HF_HUB_OFFLINE=1 TRANSFORMERS_OFFLINE=1 KB_EMBED_MODEL=${KB_EMBED_MODEL}
ENV KB_RERANK_MODEL=${KB_RERANK_MODEL}

COPY alembic.ini .
COPY alembic ./alembic
COPY app ./app
COPY artifacts ./artifacts
COPY data ./data
COPY scripts ./scripts

EXPOSE 8002

# /health reads the passage count, so it reports the database; it never calls the model.
HEALTHCHECK --interval=30s --timeout=3s --start-period=30s --retries=3 \
  CMD python -c "import urllib.request,sys; sys.exit(0 if urllib.request.urlopen('http://localhost:8002/health').status==200 else 1)"

# Migrate, load the knowledge base (replaces only documents whose build changed), serve.
CMD ["sh", "-c", "alembic upgrade head && python scripts/load_knowledge_base.py && exec uvicorn app.main:app --host 0.0.0.0 --port 8002 --no-access-log"]
