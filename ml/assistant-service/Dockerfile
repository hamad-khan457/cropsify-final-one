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
RUN pip install --no-cache-dir --default-timeout=300 --retries 10 --index-url ${TORCH_INDEX} torch

COPY requirements.txt .
RUN pip install --no-cache-dir --default-timeout=120 --retries 10 -r requirements.txt

# Bake the embedding model into the image, then run offline: a container start never
# waits on, or fails for, a download. Changing KB_EMBED_MODEL means rebuilding.
ENV HF_HOME=/srv/models
# The hub's 10 s read timeout fails the build on a slow connection; only the build downloads.
ARG HF_HUB_DOWNLOAD_TIMEOUT=300
ARG HF_HUB_ETAG_TIMEOUT=60
ARG KB_EMBED_MODEL=intfloat/multilingual-e5-small
RUN python -c "from sentence_transformers import SentenceTransformer as S; S('${KB_EMBED_MODEL}', device='cpu')"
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
