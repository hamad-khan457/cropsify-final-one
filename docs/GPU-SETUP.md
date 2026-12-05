# Running the assistant's reranker on an NVIDIA GPU

The reranker (`ASSISTANT_USE_RERANK`, model `BAAI/bge-reranker-v2-m3`) rereads the search candidates
together with the question and drops the off-topic ones. It cut wrong passages from 36% to 30% and
raised the right content kept from 0.51 to 0.60 on the 20-question test. On a laptop CPU it takes about
**30 s per search** and **6-7 minutes** for a full guide ("wheat plan for Punjab"), which is too slow for
farmers. A GPU with **4 GB** is enough: in fp16 the model needs about 1.2 GB, in fp32 about 2.3 GB.

The code is the same on both machines. Only the settings differ:

| Setting | Laptop (CPU) | GPU machine |
|---|---|---|
| `KB_RERANK_DEVICE` | `cpu` (default) | `cuda` |
| torch build | CPU-only | CUDA 12.6 (`TORCH_INDEX`) |
| `ASSISTANT_USE_RERANK` | `0` | `1` |
| `RERANK_POOL` / `RERANK_MIN_SCORE` | (unused) | `10` / `0.8` |
| `KB_RERANK_FP16` | (ignored) | `auto`: fp16 on GTX 16xx / RTX and newer, fp32 on GTX 10xx |

`docker-compose.gpu.yml` sets every value in the GPU column, so `.env` can be copied unchanged.

## 1. Check the GPU (Windows)

1. Install or update the NVIDIA driver (GeForce Experience, or nvidia.com/drivers).
2. In PowerShell: `nvidia-smi`. It must list the card and show **CUDA Version: 12.6 or higher**.
   Lower, or command not found: update the driver.

## 2a. Docker route (recommended: the whole stack, one command)

Docker Desktop on Windows passes the GPU through WSL2 by itself. You need Docker Desktop with the
WSL2 backend (Settings → General → "Use the WSL 2 based engine") and a current NVIDIA driver. No CUDA
toolkit is needed: the torch wheel brings its own.

1. Check that Docker can see the GPU:
   ```powershell
   docker run --rm --gpus all nvidia/cuda:12.6.3-base-ubuntu24.04 nvidia-smi
   ```
   It must print the same table as step 1. If it fails, fix this first (update Docker Desktop and the
   driver, then restart Windows).
2. Give WSL2 enough memory: the model passes through RAM while loading. If the assistant container stops
   with exit code 137, raise the limit in `%UserProfile%\.wslconfig` (`[wsl2]` then `memory=8GB`), then
   run `wsl --shutdown`.
3. From the project folder, build and start. The first build downloads the CUDA torch wheel (about
   2.5 GB) and the reranking model (about 2.2 GB), so it takes a while:
   ```powershell
   docker compose -f docker-compose.yml -f docker-compose.gpu.yml up -d --build
   ```
   Always pass both `-f` files on this machine (for `up`, `logs`, `restart` and `down`). With
   `docker-compose.yml` alone the assistant is rebuilt without the reranker on CPU.
4. Check that it loaded on the GPU:
   ```powershell
   docker compose -f docker-compose.yml -f docker-compose.gpu.yml logs assistant-service | Select-String rerank
   ```
   Look for `reranking on NVIDIA ... (cuda fp16)` and `loaded on cuda fp16 in ...s`. The line
   `KB_RERANK_DEVICE=cuda but torch sees no CUDA GPU` means the image has CPU torch or Docker has no GPU
   (go back to step 1).
5. Measure the real time per search on this card:
   ```powershell
   docker compose -f docker-compose.yml -f docker-compose.gpu.yml exec assistant-service python scripts/time_rerank.py
   ```
   Target: **one search under 3-5 s**. Expected on a 4 GB card: about 1-3 s, and well under a minute for
   a full guide. These are estimates; this script gives the real figure.

## 2b. Python venv route (only the assistant outside Docker)

Use this if Docker cannot see the GPU, or to check the card quickly. In `ml\assistant-service`:

```powershell
py -3.12 -m venv .venv
.\.venv\Scripts\Activate.ps1
pip install --index-url https://download.pytorch.org/whl/cu126 torch
pip install -r requirements.txt
python -c "import torch; print(torch.cuda.is_available(), torch.cuda.get_device_name(0))"
```

The last line must print `True` and the card's name. `False` means a CPU torch was installed (uninstall
it with `pip uninstall torch`, then repeat the cu126 line) or the driver is too old (step 1).

Time the reranker (the first run downloads the model, about 2.2 GB):

```powershell
python scripts/time_rerank.py --device cuda
```

To serve from the venv, with Postgres still in Docker, set the variables in the same PowerShell window:

```powershell
$env:DATABASE_URL = "postgresql+psycopg://assistant_kb:<ASSISTANT_DB_PASSWORD>@127.0.0.1:5433/cropsify_assistant"
$env:ASSISTANT_SERVICE_TOKEN = "<the same value the backend uses>"
$env:KB_RERANK_DEVICE = "cuda"; $env:ASSISTANT_USE_RERANK = "1"
$env:RERANK_POOL = "10"; $env:RERANK_MIN_SCORE = "0.8"
# plus the language-model keys and flags from .env (GEMINI_API_KEY, GROQ_API_KEY, ASSISTANT_* ...)
alembic upgrade head
python scripts/load_knowledge_base.py
uvicorn app.main:app --host 0.0.0.0 --port 8002
```

The backend container then reaches it at `ASSISTANT_SERVICE_URL=http://host.docker.internal:8002`
(set this in the backend's environment and stop the `assistant-service` container). The Docker route
avoids all of this, so prefer it.

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `could not select device driver "nvidia"` | Docker has no GPU access: step 2a.1. Without a GPU, drop `-f docker-compose.gpu.yml`. |
| `/health` shows `"rerank": {"state": "loaded", "device": "cpu"}` | CPU torch in the image (rebuild with both `-f` files and `--build`), or no GPU in the container. |
| `CUDA out of memory` | Another program holds the GPU (games, browsers with hardware acceleration). Close them, or try `KB_RERANK_FP16=1`. |
| GTX 10xx, slow even on the GPU | Expected to be slower than RTX cards; fp32 is used there because fp16 is slower on those cards. Check `time_rerank.py`. |
| Very slow first question after start | The model loads in the background at startup (about 10-30 s). Questions after that are fast. |
| RTX 50xx: `no kernel image is available` | Build with `$env:TORCH_INDEX = "https://download.pytorch.org/whl/cu130"` before `up --build`. |
