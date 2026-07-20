# NeutronStar on Strix Halo / HX 370 — install & colibri-fleet wiring

Recipe for bringing up the ROCm engine on **two** APUs:
- **Strix Halo** (`gfx1151`, 128 GB) — original `STRIXHALO.md` target.
- **HX 370** (`gfx1150`, 96 GB) — this dev box; builds via `./build-hx370.sh`
  (mirrors `make strix-halo` with `ROCM_ARCH=gfx1150` + 96 GB GTT params).

ROCm **7.1** is the matched toolchain: the project's `STRIXHALO.md` pins
`rocWMMA` to the `rocm-7.1.0` branch, whose internal headers must match the
runtime. (Repo also has 7.2.x, but we stage 7.1.x to match those headers.)

## 0. Staged offline-install media (NAS)
The following are pre-downloaded to the NAS so either machine can be installed
without re-fetching. (The ROCm `.deb` set is produced by `apt-get install
--download-only` and copied out of `/var/cache/apt/archives`.)

| Artifact | Path |
|----------|------|
| ROCm 7.1 dev stack (`.deb`) | `/media/scott/NAS5/fileserver/rocm/7.1.1/` |
| rocWMMA `rocm-7.1.0` internal headers (tarball) | `/media/scott/NAS5/fileserver/rocm/rocWMMA-rocm-7.1.0.tar.gz` |
| Kernel `7.0.0-28` debs (image/modules/headers) | `/media/scott/NAS5/fileserver/kernels/` |

Staging commands used (run once; safe — download only, no system change):
```sh
# ROCm 7.1 apt source (noble/24.04). NOTE: the repo's current signing key
# (NO_PUBKEY 9386B48A1A693C5C) differs from the published rocm.gpg.key; for
# staging we used `trusted=yes`. For a real install, fetch the correct key or
# `apt-get install --allow-unauthenticated`.
echo 'deb [arch=amd64 trusted=yes] https://repo.radeon.com/rocm/apt/7.1/ noble main' \
  | sudo tee /etc/apt/sources.list.d/rocm.list
sudo apt-get update
sudo apt-get install --download-only -y rocm-dev hipcc rocminfo rocm-smi \
  libamdhip64-dev libhipblas-dev hipblaslt-dev librocblas-dev \
  rocwmma-dev libhipcub-dev
mkdir -p /media/scott/NAS5/fileserver/rocm/7.1.1
cp /var/cache/apt/archives/*.deb /media/scott/NAS5/fileserver/rocm/7.1.1/

# rocWMMA internal headers (no Ubuntu package ships rocwmma/internal/)
curl -fL -o /media/scott/NAS5/fileserver/rocm/rocWMMA-rocm-7.1.0.tar.gz \
  https://github.com/ROCm/rocWMMA/archive/refs/tags/rocm-7.1.0.tar.gz

# Kernel 7.0.0-28 debs (already running on the HX 370 box; staged for the
# other machine / offline reinstall)
base=http://archive.ubuntu.com/ubuntu/pool/main/l/linux; v=7.0.0-28.28~24.04.1
mkdir -p /media/scott/NAS5/fileserver/kernels
for p in linux-image-7.0.0-28-generic_${v}_amd64.deb \
         linux-modules-7.0.0-28-generic_${v}_amd64.deb \
         linux-headers-7.0.0-28-generic_${v}_amd64.deb \
         linux-headers-7.0.0-28_${v}_all.deb; do
  curl -fL -C - -o /media/scott/NAS5/fileserver/kernels/$p "$base/$p"
done
```

## 1. Engine (this repo)
Cloned at `~/git/neutronstar`. Build targets:
- `make strix-halo` — ROCm, `gfx1151` (Strix Halo).
- `./build-hx370.sh` — ROCm, `gfx1150` (HX 370), with 96 GB GTT notes.

## 2. Download the three models (NAS)
All via `./download_model.sh` except Hy3 (manual `hf`). See `STRIXHALO.md` /
the download logs. Gigantic MoE GGUFs live on the NAS, not the 4 TB SSD (which
keeps the colibri GLM snapshot + `.coli_kvdb`).

| Model | Path |
|-------|------|
| DeepSeek-V4-Flash q2 (~81 GB) | `/media/scott/NAS5/fileserver/model-binaries/deepseek-v4-flash/` |
| GLM-5.2 IQ2XXS (~200 GB) | `/media/scott/NAS5/fileserver/model-binaries/glm-5.2/` |
| Tencent Hy3 IQ2XXS (~80 GB) | `/media/scott/NAS5/fileserver/model-binaries/hy3/` |
| colibri GLM snapshot + KV | `/media/scott/SSD_4TB/models-fast/` (already present; `glm.c` path) |

```sh
# DeepSeek (recommended resident on 96/128 GB)
export DS4_GGUF_DIR=/media/scott/NAS5/fileserver/model-binaries/deepseek-v4-flash
./download_model.sh q2-imatrix
# GLM (streams on 96/128 GB)
export DS4_GGUF_DIR=/media/scott/NAS5/fileserver/model-binaries/glm-5.2
./download_model.sh glm-antirez-iq2xxs
# Hy3 — manual, no script target
export DS4_GGUF_DIR=/media/scott/NAS5/fileserver/model-binaries/hy3
hf download giannisan/Hy3-ds4-gguf --repo-type model --local-dir "$DS4_GGUF_DIR"
```
Hy3 MTP head accepts weakly (~30%) — **do not** enable speculative decode for Hy3.

## 3. ROCm + kernel bring-up
1. Install the staged 7.1 dev stack:
   ```sh
   sudo dpkg -i /media/scott/NAS5/fileserver/rocm/7.1.1/*.deb || \
     sudo apt-get -f install -y
   # or, online: sudo apt-get install -y rocm-dev hipcc rocminfo rocm-smi \
   #   libamdhip64-dev libhipblas-dev hipblaslt-dev librocblas-dev \
   #   rocwmma-dev libhipcub-dev
   ```
2. Install the **rocWMMA internal headers**:
   ```sh
   sudo mkdir -p /usr/local/include
   tar -xzf /media/scott/NAS5/fileserver/rocm/rocWMMA-rocm-7.1.0.tar.gz \
     -C /tmp --one-top-level=rocWMMA-rocm-7.1.0
   sudo cp -a /tmp/rocWMMA-rocm-7.1.0/library/include/rocwmma /usr/local/include/
   ```
3. `/opt/rocm` compat links if tooling expects it; `sudo usermod -aG render,video $USER`.
4. Kernel: `7.0.0-28-generic` is already installed/running on the HX 370 box.
   For a clean/offline install use the staged debs:
   `sudo dpkg -i /media/scott/NAS5/fileserver/kernels/*.deb`.
5. **GTT aperture** (size to your RAM — see §7). Set GRUB params, `update-grub`,
   reboot, then verify (see §7 verify commands).

## 4. Build
```sh
make strix-halo -j"$(nproc)"     # gfx1151 (Strix Halo); alias: make rocm
./build-hx370.sh                 # gfx1150 (HX 370) — 96 GB GTT notes inside
```
Builds `ds4` / `ds4-server`; the ROCm backend is selected automatically.

## 5. Run
Resident model (DeepSeek V4 Flash q2 fits the GTT aperture):
```sh
./ds4 -m /media/scott/NAS5/fileserver/model-binaries/deepseek-v4-flash/<file>.gguf
```
Streaming models (GLM / Hy3) — the `DS4_CUDA_*` knobs apply on ROCm too:
```sh
DS4_CUDA_HOST_EXPERT_CACHE_GB=16 DS4_CUDA_PARALLEL_FETCH_THREADS=16 \
./ds4 -m <glm-or-hy3 gguf> --ssd-streaming --ssd-streaming-cache-experts 64
```
OpenAI-compatible server (what the colibri fleet talks to):
```sh
./ds4-server --ctx 100000 --port 8100     # run --help for all flags
```
For boot autostart, install the systemd unit: copy `scripts/ds4-server.default`
to `/etc/default/ds4-server` (set `DS4_MODEL`), then
`sudo cp scripts/ds4-server.service /etc/systemd/system/ &&
sudo systemctl enable --now ds4-server`. This runs the `serve.sh` wrapper, which
sets the per-machine `DS4_CUDA_*` knobs (incl. the HX 370 buffered-read win).

## 6. Wire into the colibri fleet
The colibri `glm` CLI (proxy token-budget routing, tier-3 harness,
`glm doctor` pre-flight, `COLI_LIVE` arming gate) is engine-agnostic and carries
over. Repoint endpoints at `ds4-server`:
- `[primary]`: `base_url = "http://localhost:8100/v1"` (drop `model=` launch of `glm.c`).
- `[helper]` / `[tiny.<name>]`: `ds4-server` for smaller/faster models (Hy3, DeepSeek).
- `[harness].subagents`: `ds4-server` endpoints.
- `glm doctor` validates ports/endpoints/deps after repointing.
- The colibri KVDB/kvhot prefill-memcpy idea ports into `ds4_server.c`'s disk-KV
  policy (`ds4_kvstore.c` / `ds4_ssd.c`) for speed on repeated prefixes.

## 7. Hardware-specific tuning & improvements
### GTT aperture (kernel cmdline) — size to RAM
| Machine | RAM | `amdgpu.gttsize` | `ttm.pages_limit` | `ttm.page_pool_size` | expected GTT |
|---------|-----|------------------|-------------------|----------------------|--------------|
| HX 370 | 96 GB | `98304` (96 GiB) | `25165824` (96 GiB) | `25165824` | ~98 GB |
| Strix Halo | 128 GB | `126976` (124 GiB) | `32505856` (124 GiB) | `32505856` | ~130 GB |

Append (GRUB, then `update-grub` + reboot), with `amd_iommu=off`:
```
# HX 370 (96 GB)
amd_iommu=off amdgpu.gttsize=98304 ttm.pages_limit=25165824 ttm.page_pool_size=25165824
# Strix Halo (128 GB)
amd_iommu=off amdgpu.gttsize=126976 ttm.pages_limit=32505856 ttm.page_pool_size=32505856
```
Verify after reboot:
```sh
grep -Ei 'GTT|gttsize' /proc/cmdline /dev/null; sudo dmesg | grep -Ei 'GTT|gttsize|TTM|VRAM'
rocminfo | grep -A80 'Name:.*gfx1150'   # HX 370
rocminfo | grep -A80 'Name:.*gfx1151'   # Strix Halo
# expected: amdgpu: 98304M (or 126976M) of GTT memory ready
#           rocminfo pool ~100663296 KB (96 GB) / ~130023424 KB (128 GB)
```

### Expert-cache / fetch sizing per RAM
The `ds4` defaults assume the 16-core / 128 GB Strix Halo. Tune per machine
(see `scripts/serve.sh`, which sets these automatically):

| Knob | HX 370 (96 GB) | Strix Halo (128 GB) | Why |
|------|----------------|---------------------|-----|
| `DS4_CUDA_HOST_EXPERT_CACHE_GB` | `8` | `16` | after ~80 GB model + runtime, only ~16 GB left for OS + cache |
| `DS4_CUDA_PARALLEL_FETCH_THREADS` | `12` | `16` | match the CPU core count (12 vs 16 Zen5) |
| `DS4_CUDA_ARENA_VRAM_RESERVE_GB` | `6` | `8` | headroom for batch kernels on the smaller APU |
| `DS4_CUDA_FETCH_BUFFERED` | `1` | `0` | **see below** |
| `DS4_CUDA_FETCH_QD` | `64` | `64` | io_uring queue depth (fine on PCIe4 NVMe) |

**Buffered reads are the big HX 370 win.** `DS4_CUDA_FETCH_BUFFERED=1` switches
the fetch engine from O_DIRECT streaming to buffered/page-cache reads. On 96 GB,
an ~80 GB model (Hy3, DeepSeek V4 Flash) **fits in RAM** — after the first load
the whole model sits in the page cache, so every subsequent load/run does **zero
SSD I/O**. Keep O_DIRECT streaming (`FETCH_BUFFERED=0`) on 128 GB for the 196 GB
GLM, which cannot fit. (`DS4_CUDA_HOST_CACHE_STATE=file` persists the warm
expert cache across runs.)

Other knobs (defaults fine to start): `DS4_CUDA_FETCH_URING` (io_uring on),
`DS4_CUDA_SSD_STREAMING_CACHE_EXPERTS` (per-run, 64), `DS4_GLM_CUDA_UNSAFE=1`
needed for the GLM path (matches the project's run examples).

### OS / CPU hints (HX 370)
- Pin the server to the CPU cores to keep the iGPU's compute lanes unencumbered
  by scheduler migration: `taskset -c 0-11 ./ds4-server ...`.
- Optional hugepages for TTM/GTT: `echo 4096 | sudo tee /proc/sys/vm/nr_hugepages`
  (or enable `madvise` transparent hugepages) — helps large contiguous GTT maps.
- APU shares one power/thermal budget between CPU and iGPU; ensure cooling headroom
  under sustained token generation.

### ds4 engine TODOs (gfx1150-specific, once building)
- Confirm `ds4_rocm.cu` workgroup/launch params are happy on `gfx1150` (Strix
  Point) vs the `gfx1151` (Strix Halo) it was tuned for; adjust if ROCm reports
  suboptimal occupancy.
- Benchmark `DS4_CUDA_PARALLEL_FETCH_THREADS` / `--ssd-streaming-cache-experts`
  on 12 cores; the 16-thread default assumes the 16-core Halo.
- After benchmarks, port the colibri HOT-RAM KV prefill-skip (see `docs/KV-PORT.md`)
  into `ds4_server.c` to cut TTFT on repeated system/tool-schema prefixes.

## Caveats
- This HX 370 box **can** build/run for `gfx1150` once ROCm 7.1 + the
  rocWMMA internal headers + the 7.0.0-28 kernel are installed (kernel already
  present; ROCm staging in progress). `build-hx370.sh` is the entry point.
- The repo's signing key mismatch (NO_PUBKEY 9386B48A1A693C5C) must be resolved
  for a clean `apt` install; staging used `trusted=yes`.
- Downloads are resumable (`hf download`, curl `-C -`, `apt` cache); re-run the
  same command if interrupted.
- GLM on 96/128 GB **streams**; DeepSeek V4 Flash q2 (~81 GB) fits **resident**
  in the GTT aperture on both machines.
- Hy3 has no `download_model.sh` target — manual `hf download` only.
