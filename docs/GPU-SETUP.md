# Running the assistant's reranker on an NVIDIA GPU

The reranker (`ASSISTANT_USE_RERANK`, model `BAAI/bge-reranker-v2-m3`) rereads the search candidates
together with the question and drops the off-topic ones. It cut wrong passages from 36% to 30% and
raised the right content kept from 0.51 to 0.60 on the 20-question test. On a laptop CPU it takes about
**30 s per search** and **6-7 minutes** for a full guide ("wheat plan for Punjab"), which is too slow for
farmers. A GPU with **4 GB** is enough: in fp32 the model peaks at about 2.3 GB, in fp16 about 1.2 GB.
Measured on a laptop GTX 1650 (4 GB), on mains power: **2.25 s per search** and 12 s for a full guide
in fp32. On battery the same card was held at 300 MHz and took 6-11 s: plug the machine in.

The code is the same on both machines. Only the settings differ:

| Setting | Laptop (CPU) | GPU machine |
|---|---|---|
| `KB_RERANK_DEVICE` | `cpu` (default) | `cuda` |
| torch build | CPU-only | CUDA 12.6 (`TORCH_INDEX`) |
| `ASSISTANT_USE_RERANK` | `0` | `1` |
| `RERANK_POOL` / `RERANK_MIN_SCORE` | (unused) | `10` / `0.8` |
| `KB_RERANK_FP16` | (ignored) | `auto`: fp16 on RTX and newer (tensor cores), fp32 on every GTX |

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
   Look for `reranking on NVIDIA ... (cuda)` and `loaded on cuda in ...s` (`cuda fp16` on an RTX card). The line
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

## 2c. Permanent venv setup (where the GPU image cannot be built)

Use this when the image of 2a will not build: pip in Docker cannot resume a broken download, so an
unstable connection fails it on torch's large CUDA files, and the GPU image needs about 8 GB free on the
Docker drive. Here the assistant runs from the venv of 2b, starts by itself at logon, and the rest of
the stack stays in Docker.

1. Install the venv as in 2b. On a slow or unstable line, download the two large files with a download
   manager that resumes, then install from them:
   - torch: `https://download.pytorch.org/whl/cu126/torch-2.14.1%2Bcu126-cp312-cp312-win_amd64.whl`
     (2,602,768,778 bytes), then `pip install <that file>` and `pip install -r requirements.txt`;
   - the reranker: `https://huggingface.co/BAAI/bge-reranker-v2-m3/resolve/main/model.safetensors`
     (2,271,071,852 bytes) into a folder with the model's `config.json`, `tokenizer.json`,
     `tokenizer_config.json`, `special_tokens_map.json` and `sentencepiece.bpe.model`.
   The embedding model can be copied out of the CPU container instead of downloaded:
   `docker cp cropsify_assistant_service:/srv/models/. <hf-cache folder>`.
2. Check it: `python scripts/serve_gpu_host.py --model <reranker folder> --hf-home <hf-cache folder>`.
   It reads the assistant's settings from `docker-compose.yml` and `.env` (same token and keys as the
   container), waits for Docker's Postgres on 5433, and serves on `127.0.0.1:8002` with the reranker on
   `cuda`, pool 10, cut-off 0.8.
3. Point the backend at it and keep the CPU container off. Use this command from now on instead of a
   plain `docker compose up`:
   ```powershell
   docker compose -f docker-compose.yml -f docker-compose.gpu-host.yml up -d
   docker stop cropsify_assistant_service   # once: the override does not stop a running container
   ```
4. Start it at logon with a scheduled task (no console window; runs on battery too, restarts on a crash).
   In `ml\assistant-service`, with your own folders:
   ```powershell
   $svc = (Get-Location).Path
   $action = New-ScheduledTaskAction -Execute "$svc\.venv\Scripts\pythonw.exe" -WorkingDirectory $svc `
     -Argument 'scripts\serve_gpu_host.py --model "B:\models\bge-reranker-v2-m3" --hf-home "B:\models\hf-cache" --log "B:\models\assistant-gpu.log"'
   $trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
   $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
     -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 5 -RestartInterval (New-TimeSpan -Minutes 1)
   Register-ScheduledTask -TaskName "Cropsify GPU assistant" -Action $action -Trigger $trigger -Settings $settings
   ```
   `Start-ScheduledTask` / `Stop-ScheduledTask -TaskName "Cropsify GPU assistant"` start and stop it by
   hand; the log file shows what it does. After a restart the models take 30-100 s to load (Windows
   reads and scans torch's CUDA libraries); `/health` shows `"state": "not loaded"` until then, and a
   question arriving meanwhile waits for them.

Back to the CPU assistant: `Disable-ScheduledTask -TaskName "Cropsify GPU assistant"`, stop it, then
`docker compose up -d backend assistant-service`.

## 2d. Docker route without a stable connection (wheels fetched beforehand)

The route of 2a, but nothing is downloaded during the build, so an unstable line cannot break it.

1. Fetch torch's Linux wheels with a download manager that resumes, into one folder (here
   `B:\finalapp\linux-wheels`): torch `2.14.1+cu126` for `cp312 manylinux_2_28_x86_64` and its CUDA
   wheels (cuDNN, cuBLAS, NCCL, cuSPARSELt, triton, cuSPARSE, cuFFT, cuSOLVER, NVSHMEM, cuRAND,
   nvJitLink, NVRTC; about 3.6 GB). A failed build's log lists their exact URLs. Check that the
   download manager kept the `.whl` extension.
2. Add the rest from the venv of 2b. pip evaluates conditions for Windows, so name the Linux-only
   packages explicitly as well:
   ```powershell
   $tags = "manylinux_2_36_x86_64 manylinux_2_28_x86_64 manylinux_2_27_x86_64 manylinux_2_24_x86_64 manylinux_2_17_x86_64 manylinux2014_x86_64 manylinux_2_12_x86_64 linux_x86_64".Split() | % { "--platform", $_ }
   python -m pip download -r requirements.txt "torch==2.14.1+cu126" --find-links $W -d $W @tags --python-version 3.12 --implementation cp --only-binary=:all:
   python -m pip download --no-deps -d $W @tags --python-version 3.12 --implementation cp --only-binary=:all: --extra-index-url https://pypi.nvidia.com uvloop cuda-bindings==12.9.7 cuda-pathfinder==1.6.0 cuda-toolkit==12.6.3 nvidia-cuda-cupti-cu12==12.6.80 nvidia-cuda-runtime-cu12==12.6.77 nvidia-cufile-cu12==1.11.1.6 nvidia-nvtx-cu12==12.6.77
   ```
   (`$W` is the wheel folder.) Local files are preferred, so the large ones are not fetched again.
3. The models are mounted, not baked in: the reranker folder of 2c and the embedding model's cache
   (`docker cp cropsify_assistant_service:/srv/models/. <folder>` from the CPU image). The folders are
   set in `docker-compose.gpu-local.yml` (`GPU_HF_CACHE_DIR`, `GPU_RERANK_MODEL_DIR`).
4. Serve the wheel folder while building, then build and start:
   ```powershell
   python -m http.server 8765 --bind 127.0.0.1 --directory B:\finalapp\linux-wheels
   docker compose -f docker-compose.yml -f docker-compose.gpu.yml -f docker-compose.gpu-local.yml up -d --build
   ```
   Use all three `-f` files from then on. The image is about 11 GB: Docker's drive needs about 15 GB
   free while it is saved. A full disk at that moment can leave Docker Desktop unable to start; free
   space, quit it, run `wsl --shutdown`, and open it again.

Measured on the laptop GTX 1650 in this container: the reranker loads on `cuda` in about 30 s, and a
full answer (rewrite, search with reranking, answer) took 8.6 s on battery. On a laptop keep the charger in: on battery the GPU is
held at its lowest clock and a search takes 6-11 s instead of about 2.

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `could not select device driver "nvidia"` | Docker has no GPU access: step 2a.1. Without a GPU, drop `-f docker-compose.gpu.yml`. |
| `/health` shows `"rerank": {"state": "loaded", "device": "cpu"}` | CPU torch in the image (rebuild with both `-f` files and `--build`), or no GPU in the container. |
| `CUDA out of memory` | Another program holds the GPU (games, browsers with hardware acceleration). Close them, or try `KB_RERANK_FP16=1`. |
| GTX card, slow even on the GPU | fp32 is used on every GTX: without tensor cores fp16 is slower (GTX 1650: 9.5 s fp16 vs 2.3 s fp32). On a laptop, run on mains power: on battery the GPU is held at its lowest clock. Check `time_rerank.py`. |
| Very slow first question after start | The model loads in the background at startup (about 10-30 s). Questions after that are fast. |
| RTX 50xx: `no kernel image is available` | Build with `$env:TORCH_INDEX = "https://download.pytorch.org/whl/cu130"` before `up --build`. |
