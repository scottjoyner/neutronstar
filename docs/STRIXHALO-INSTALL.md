# NeutronStar on Strix Halo — install & colibri-fleet wiring

Document-only recipe. Nothing here is downloaded or built by the assistant; run the
commands on the **Strix Halo** machine (gfx1151, 128 GB). The dev box used to author
this is an HX 370 (gfx1150, no ROCm) and **cannot** build/run the ROCm engine, so all
build/run steps belong on the Strix Halo.

## Storage layout (keep the 4 TB SSD for the GLM snapshot + KV cache)
The giant MoE GGUFs go on the NAS, not the 4 TB SSD (which only has ~1.2 TB free and
must keep the colibri GLM snapshot + its `.coli_kvdb`).

| What | Where | Why |
|------|-------|-----|
| DeepSeek-V4-Flash q2 (~81 GB) | `/media/scott/NAS5/fileserver/model-binaries/deepseek-v4-flash/` | fits resident in 126 GB GTT; NAS has 62 TB free |
| GLM-5.2 GGUF (~200–434 GB) | `/media/scott/NAS5/fileserver/model-binaries/glm-5.2/` (or `models-fast` if room) | big; avoid SSD |
| Tencent Hy3 (~TBD) | `/media/scott/NAS5/fileserver/model-binaries/hy3/` | big; avoid SSD |
| colibri GLM snapshot + KV | `/media/scott/SSD_4TB/models-fast/` (already present) | leave alone; that's the `glm.c` path |

Point downloads and runtime at these with `DS4_GGUF_DIR`.

## 1. Engine (this repo)
Already cloned at `~/git/neutronstar`. Build target is `make strix-halo` (ROCm, gfx1151).
See `STRIXHALO.md` for the full ROCm bring-up.

## 2. Download the three models
All via `./download_model.sh` in this repo. Hy3 has **no script target** (manual `hf`).

### DeepSeek-V4-Flash — recommended for 128 GB (resident)
```sh
cd ~/git/neutronstar
export DS4_GGUF_DIR=/media/scott/NAS5/fileserver/model-binaries/deepseek-v4-flash
./download_model.sh q2-imatrix      # DeepSeek-V4-Flash-IQ2XXS-...-chat-v2-imatrix.gguf (~81 GB)
./download_model.sh mtp             # optional speculative head (~3.5 GB)
```
Other Flash quants: `q2-q4-imatrix` (~98 GB), `q4-imatrix` (~153 GB).

### GLM-5.2 (743B)
Recommended reduced-memory quant (streams on 128 GB):
```sh
export DS4_GGUF_DIR=/media/scott/SSD_4TB/models-fast   # or the NAS path above
./download_model.sh glm-antirez-iq2xxs                 # ~200 GB, reduced-mem test build
```
Bigger alternatives: `glm-antirez-q2` (~262 GB), `glm-antirez-q4` (~434 GB),
`glm-unsloth-q4` (11 shards, ~434 GB). Note `models-fast/GLM-5.2-colibri-int4-with-int8-mtp`
is the **colibri `glm.c` snapshot** (different format) — this GGUF is for `ds4`.

### Tencent Hy3 (295 B) — manual, no script target
```sh
export DS4_GGUF_DIR=/media/scott/NAS5/fileserver/model-binaries/hy3
hf download giannisan/Hy3-ds4-gguf --repo-type model --local-dir "$DS4_GGUF_DIR"
# use the Hy3-ds4-IQ2XXS-AttnQ8.gguf (or per-card quant from the card)
```
Hy3's MTP head tests weak (~30% accept) — **do not** enable speculative decode for Hy3.

## 3. ROCm + Strix Halo setup (from `STRIXHALO.md`)
1. `apt-get install -y hipcc rocminfo rocm-smi libamdhip64-dev libhipblas-dev
   libhipblaslt-dev librocblas-dev librocwmma-dev libhipcub-dev`
2. Install the **rocWMMA internal headers** (no Ubuntu package ships them):
   `git clone --depth 1 --branch rocm-7.1.0 https://github.com/ROCm/rocWMMA.git`,
   copy `library/include/rocwmma` into `/usr/local/include`.
3. `/opt/rocm` compat links if tooling expects it; `usermod -aG render,video $USER`.
4. Kernel params for the GTT aperture:
   `amd_iommu=off amdgpu.gttsize=126976 ttm.pages_limit=32505856 ttm.page_pool_size=32505856`
   then `update-grub` + reboot. Verify `rocminfo` shows a gfx1151 pool ~130 GB and
   `amdgpu: 126976M of GTT memory ready`.

## 4. Build
```sh
make strix-halo -j"$(nproc)"     # alias: make rocm
```
Builds the `ds4` / `ds4-server` binaries; the ROCm backend is selected automatically.

## 5. Run
Resident model (DeepSeek V4 Flash q2 fits the 126 GB GTT):
```sh
./ds4 -m /media/scott/NAS5/fileserver/model-binaries/deepseek-v4-flash/<file>.gguf
```
Streaming models (GLM / Hy3 on 128 GB) — the `DS4_CUDA_*` knobs apply on ROCm too
(the `rocm/` backend aliases cuda→hip via `ds4_rocm.h`):
```sh
DS4_CUDA_HOST_EXPERT_CACHE_GB=16 DS4_CUDA_PARALLEL_FETCH_THREADS=16 \
./ds4 -m <glm-or-hy3 gguf> --ssd-streaming --ssd-streaming-cache-experts 64
```
OpenAI-compatible server (what the colibri fleet talks to):
```sh
./ds4-server --ctx 100000 --port 8100     # run --help for all flags
```

## 6. Wire into the colibri fleet
The colibri `glm` CLI — proxy (token-budget routing), tier-3 harness
(orchestrator→subagents), `glm doctor` pre-flight, and the `COLI_LIVE` arming gate —
is engine-agnostic and carries over. Repoint the endpoints at `ds4-server`:
- `[primary]`: drop `model=` and set `base_url = "http://localhost:8100/v1"` so
  `glm opencode` proxies to `ds4-server` instead of launching `glm.c`.
- `[helper]` / `[tiny.<name>]`: `ds4-server` instances for the smaller/faster models
  (Hy3, DeepSeek V4 Flash) on the helper device.
- `[harness].subagents`: `ds4-server` endpoints.
- `glm doctor` already validates ports/endpoints/deps; run it after repointing.
- The colibri KVDB/kvhot prefill-memcpy idea can later be ported into `ds4_server.c`'s
  disk-KV policy (`ds4_kvstore.c` / `ds4_ssd.c`) for extra speed on repeated prefixes.

## Caveats
- This HX 370 dev box (gfx1150, 96 GB, no ROCm) cannot build/run the ROCm engine;
  steps 3–5 run on the Strix Halo only.
- Downloads are resumable (`hf download` and curl `-C -`); re-run the same command if
  interrupted.
- GLM on 128 GB **streams** (196 GB+ file); DeepSeek V4 Flash q2 (~81 GB) fits **resident**
  in the 126 GB GTT aperture.
- Hy3 has no `download_model.sh` target — manual `hf download` only.
