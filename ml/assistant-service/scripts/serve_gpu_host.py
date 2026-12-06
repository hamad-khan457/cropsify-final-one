"""Serve the assistant from this venv on the host's NVIDIA GPU, configured exactly as Docker would.

Used with docker-compose.gpu-host.yml (docs/GPU-SETUP.md, section 2c), where the GPU image cannot be
built. Run from ml/assistant-service with the venv that has the CUDA build of torch:

    .venv\\Scripts\\python.exe scripts\\serve_gpu_host.py --model B:\\models\\bge-reranker-v2-m3 \\
        --hf-home B:\\models\\hf-cache --log B:\\models\\assistant-gpu.log

The environment is the assistant-service block of docker-compose.yml as Compose resolves it from .env
(same token, keys and flags as the container), read in memory and never printed. On top of it: the
database through the host port 5433, the model locations, and the reranker values that
docker-compose.gpu.yml fixes (cuda, on, pool 10, cut-off 0.8). Waits for Docker's Postgres first, so
it can start at logon before Docker Desktop is up. Binds 127.0.0.1 only: the service is never public,
and Docker Desktop's host.docker.internal reaches the host's loopback.
"""
from __future__ import annotations

import argparse
import json
import os
import socket
import subprocess
import sys
import time
from pathlib import Path

SERVICE_DIR = Path(__file__).resolve().parent.parent
REPO_ROOT = SERVICE_DIR.parent.parent
DB_HOST, DB_PORT = "127.0.0.1", 5433

# The values docker-compose.gpu.yml writes in for a GPU machine.
GPU_SETTINGS = {
    "KB_RERANK_DEVICE": "cuda",
    "ASSISTANT_USE_RERANK": "1",
    "RERANK_POOL": "10",
    "RERANK_MIN_SCORE": "0.8",
}


def say(msg: str) -> None:
    print(time.strftime("%Y-%m-%d %H:%M:%S"), msg, flush=True)


def wait_for(what: str, ready, timeout: float) -> None:
    deadline = time.monotonic() + timeout
    while True:
        try:
            if ready():
                return
        except Exception:
            pass
        if time.monotonic() > deadline:
            sys.exit(f"gave up waiting for {what} after {timeout:.0f}s")
        time.sleep(5)


def compose_environment() -> dict[str, str]:
    """The assistant-service environment as `docker compose config` resolves it from .env."""
    out = subprocess.run(
        ["docker", "compose", "-f", str(REPO_ROOT / "docker-compose.yml"), "config", "--format", "json"],
        capture_output=True, text=True, check=True, cwd=REPO_ROOT).stdout
    env = json.loads(out)["services"]["assistant-service"].get("environment") or {}
    return {k: "" if v is None else str(v) for k, v in env.items()}


def db_open() -> bool:
    with socket.create_connection((DB_HOST, DB_PORT), timeout=3):
        return True


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--model", default=os.getenv("KB_RERANK_MODEL") or "BAAI/bge-reranker-v2-m3",
                    help="reranking model: a local folder or a Hugging Face id (default: KB_RERANK_MODEL)")
    ap.add_argument("--hf-home", default=os.getenv("HF_HOME"),
                    help="Hugging Face cache with the embedding model (offline once set)")
    ap.add_argument("--port", type=int, default=8002)
    ap.add_argument("--log", help="append output here (for a start without a console window)")
    ap.add_argument("--wait", type=float, default=600, help="seconds to wait for Docker and Postgres")
    args = ap.parse_args()

    if args.log:
        log = open(args.log, "a", encoding="utf-8", buffering=1)
        sys.stdout = sys.stderr = log

    say("waiting for Docker Compose and Postgres on 5433")
    wait_for("docker compose config", lambda: bool(compose_environment()), args.wait)
    wait_for(f"Postgres on {DB_HOST}:{DB_PORT}", db_open, args.wait)

    env = compose_environment()
    env["DATABASE_URL"] = env["DATABASE_URL"].replace("@postgres:5432/", f"@{DB_HOST}:{DB_PORT}/")
    env.update(GPU_SETTINGS)
    env["KB_RERANK_MODEL"] = args.model
    if args.hf_home:
        env["HF_HOME"] = args.hf_home
        env["HF_HUB_OFFLINE"] = env["TRANSFORMERS_OFFLINE"] = "1"
    # In this process, not a child: stopping the scheduled task then stops the service too.
    # app.config reads the environment when imported, so set it first.
    os.environ.update(env)
    os.chdir(SERVICE_DIR)
    sys.path.insert(0, str(SERVICE_DIR))

    import uvicorn

    say(f"starting the assistant on 127.0.0.1:{args.port}, reranker {args.model} on cuda")
    uvicorn.run("app.main:app", host="127.0.0.1", port=args.port)


if __name__ == "__main__":
    main()
