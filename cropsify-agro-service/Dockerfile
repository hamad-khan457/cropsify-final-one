FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

WORKDIR /srv

# LightGBM links against OpenMP, which the slim image does not ship.
RUN apt-get update && apt-get install -y --no-install-recommends libgomp1 \
    && rm -rf /var/lib/apt/lists/*

# CPU-only torch for the embedding model; the default wheel bundles CUDA (gigabytes).
RUN pip install --no-cache-dir --index-url https://download.pytorch.org/whl/cpu torch

COPY requirements.txt .
RUN pip install --no-cache-dir --default-timeout=120 --retries 10 -r requirements.txt

# Bake the embedding model into the image, then run offline: a container start never
# waits on, or fails for, a download. Changing KB_EMBED_MODEL means rebuilding.
ENV HF_HOME=/srv/models
ARG KB_EMBED_MODEL=intfloat/multilingual-e5-small
RUN python -c "from sentence_transformers import SentenceTransformer as S; S('${KB_EMBED_MODEL}', device='cpu')"
ENV HF_HUB_OFFLINE=1 TRANSFORMERS_OFFLINE=1 KB_EMBED_MODEL=${KB_EMBED_MODEL}

COPY alembic.ini .
COPY alembic ./alembic
COPY app ./app
COPY artifacts ./artifacts
COPY data ./data
COPY scripts ./scripts

EXPOSE 8000

# /health loads the knowledge base, so it fails while the database is unreachable.
HEALTHCHECK --interval=30s --timeout=3s --start-period=20s --retries=3 \
  CMD python -c "import urllib.request,sys; sys.exit(0 if urllib.request.urlopen('http://localhost:8000/api/v1/health').status==200 else 1)"

# Migrate, seed only an empty database (never over admin edits), load the official
# district yields (adds only rows not already there), load the assistant's knowledge base
# (replaces only documents whose build changed), then serve.
CMD ["sh", "-c", "alembic upgrade head && python scripts/seed_from_json.py --if-empty && python scripts/seed_training_data.py --if-empty && python scripts/import_district_yields.py && python scripts/load_knowledge_base.py && exec uvicorn app.main:app --host 0.0.0.0 --port 8000"]
