FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

WORKDIR /srv

# LightGBM links against OpenMP, which the slim image does not ship.
RUN apt-get update && apt-get install -y --no-install-recommends libgomp1 \
    && rm -rf /var/lib/apt/lists/*

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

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
