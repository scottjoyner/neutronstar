# NeutronStar Runbook — HX 370 bring-up, colibri repoint, KV port

**This is the procedure.** It is fully staged and scripted; follow it top to
bottom. Every phase has a *verify* step — **do not advance past a failed
verify.** Human checkpoints are flagged **[HUMAN]**.

Target box: **HX 370** (Radeon 890M, `gfx1150`, 96 GB). Kernel `7.0.0-28-generic`
is already installed and running — the install phase only adds ROCm + GTT
params, then reboots. For Strix Halo (`gfx1151`, 128 GB) replace `hx370` with
`halo` and `98304` with `126976` everywhere.

Companion docs (same repo): `STRIXHALO-INSTALL.md` (background),
`COLIBRI-INTEGRATION.md` (fleet wiring), `KV-PORT.md` (the KV port spec).
colibri side: `configs/colibri-ds4.toml.example`, `scripts/bench-fleet`, the
`glm neutronstar` CLI subcommand.

---

## 0. Current state (already done — do not repeat)
- ROCm 7.1 dev stack staged: `/media/scott/NAS5/fileserver/rocm/7.1.1/*.deb` (261)
- rocWMMA internals: `/media/scott/NAS5/fileserver/rocm/rocWMMA-rocm-7.1.0.tar.gz`
- Kernel `7.0.0-28` debs: `/media/scott/NAS5/fileserver/kernels/` (already running)
- Models downloading to `/media/scott/NAS5/fileserver/model-binaries/{deepseek-v4-flash,hy3,glm-5.2}/`
- Scripts present: `install-rocm.sh`, `build-hx370.sh`, `serve.sh`,
  `verify-staging.sh`, `bench-strix-halo.sh`, `ds4-server.service`.
- colibri: `glm neutronstar` subcommand + `scripts/bench-fleet` + `configs/colibri-ds4.toml.example`.

---

## 1. Human instructions (read before touching anything)
- **[HUMAN]** You (the operator) run the `sudo` install steps and the final
  reboot. The assistant prepped everything; the reboot is yours to authorize.
- **[HUMAN]** The colibri fleet is **DISARMED by default**. Live `glm` actions
  (serve/proxy/harness/train/`neutronstar serve|build`) require
  `export COLI_LIVE=1` in the shell. Read-only commands (`doctor`, `health`,
  `route`, `neutronstar status`, `neutronstar bench`) work without it.
- **[HUMAN]** The staged ROCm repo used `trusted=yes` (its signing key
  `NO_PUBKEY 9386B48A1A693C5C` differs from the published one). `dpkg -i` does
  **not** check signatures, so the install works; if `apt-get -f install` later
  complains, re-run it with `--allow-unauthenticated` or fix the key first.
- **[HUMAN]** On HX 370 (96 GB), **buffered page-cache reads only help models
  that fit in RAM** (~80 GB: Hy3 IQ2XXS, DeepSeek V4 Flash q2). The 200 GB GLM
  does **not** fit — running it buffered will thrash swap. For GLM on HX 370,
  force streaming (see Phase D guard).
- **[HUMAN]** Port rule: serve ds4-server on **8100**, not 8000, so it never
  collides with a local colibri `glm.c` primary (which defaults to 8000).

---

## 2. Phase A — Verify staging  *(no reboot, no install)*
```sh
cd ~/git/neutronstar
bash scripts/verify-staging.sh
```
**Verify:** ends with `STAGING OK (kernel common-headers bundled in -generic)`.
**If FAIL:** re-stage the missing piece (see `STRIXHALO-INSTALL.md` §0) and re-run.
Do not proceed until STAGING OK.

---

## 3. Phase B — Install ROCm + GTT  *([HUMAN] reboots)*
```sh
cd ~/git/neutronstar
sudo bash scripts/install-rocm.sh hx370
```
What it does (read the script first if unsure): `dpkg -i` the 261 ROCm debs,
installs rocWMMA internal headers to `/usr/local/include/rocwmma/internal`,
adds `/opt/rocm` compat links, adds you to `render`/`video`, and writes the GTT
kernel params (`amdgpu.gttsize=98304`, `ttm.pages_limit=25165824`,
`ttm.page_pool_size=25165824`) into GRUB then `update-grub`.

**[HUMAN]** The script prints `REBOOT required`. **Reboot now.**
```sh
sudo reboot
```

### Post-reboot verify  *(after the box comes back)*
```sh
hipcc --version | head -1            # expect: ... 1.1.1.70100 (ROCm 7.1.0)
ls /usr/local/include/rocwmma/internal >/dev/null 2>&1 && echo "rocWMMA OK"
sudo dmesg | grep -Ei 'GTT|gttsize' | head
rocminfo | grep -A80 'Name:.*gfx1150' | head -40
```
**Verify:**
- `hipcc --version` reports ROCm 7.1.0.
- `amdgpu: 98304M of GTT memory ready` in dmesg.
- `rocminfo` shows a `gfx1150` agent with a pool of **~100663296 KB** (96 GB).
- If `gfx1150` is absent or GTT < 96 GB: the GRUB edit didn't take — re-check
  `cat /proc/cmdline` for `amdgpu.gttsize=98304`; if missing, the reboot didn't
  pick up the new GRUB (re-run `sudo update-grub` + reboot). A GRUB backup was
  written to `/etc/default/grub.bak`.

---

## 4. Phase C — Build ds4 / ds4-server  *(no reboot)*
```sh
cd ~/git/neutronstar
./build-hx370.sh
```
`build-hx370.sh` pre-checks `hipcc` and the rocWMMA internal headers, then runs
`make strix-halo`.

**Verify:**
```sh
ls -la ds4 ds4-server                 # both binaries exist
file ds4-server                       # ELF, dynamically linked
rocminfo | grep -c gfx1150            # >0 (toolchain targets this GPU)
```
**If build fails:** most likely missing rocWMMA internals (`/usr/local/include/
rocwmma/internal` must exist) or `hipcc` not on PATH. Re-run Phase B verify.
Do not proceed with a failed build.

---

## 5. Phase D — Run ds4-server  *(launches the model; needs a finished download)*
**[HUMAN]** Confirm the chosen model finished downloading (verify-staging shows
the GGUF, or `du -h` the path; a `.part` means still downloading).

```sh
cd ~/git/neutronstar
# Models that FIT in 96 GB -> buffered page-cache reads (zero SSD I/O after warmup):
./scripts/serve.sh hx370 /media/scott/NAS5/fileserver/model-binaries/hy3/<Hy3-ds4-IQ2XXS-AttnQ8.gguf> 8100
# or DeepSeek V4 Flash q2 (~81 GB, fits):
# ./scripts/serve.sh hx370 /media/scott/NAS5/fileserver/model-binaries/deepseek-v4-flash/<file>.gguf 8100
```
**GUARD (HX 370):** the 200 GB GLM does **not** fit 96 GB. For GLM on this box
force streaming (do NOT let buffered cache 200 GB):
```sh
DS4_CUDA_FETCH_BUFFERED=0 ./scripts/serve.sh hx370 /media/scott/NAS5/fileserver/model-binaries/glm-5.2/<GLM-IQ2XXS>.gguf 8100
# or use a smaller GLM quant that fits RAM.
```

**Verify (new shell):**
```sh
curl -s localhost:8100/health | head
curl -s localhost:8100/v1/models | python3 -m json.tool
```
**Verify:** `/health` returns OK and `/v1/models` lists the model alias
(`glm-5.2-chat` / `deepseek-chat` / `zai/glm-5.2-chat`). The server logs should
show it loaded the model and is listening on 8100. Leave it running.

---

## 6. Phase E — Repoint the colibri fleet  *([HUMAN] arms with COLI_LIVE)*
Copy the example blocks into your colibri config (default
`~/git/colibri/configs/colibri.toml`, or `$COLI_CONFIG`). The example is at
`~/git/colibri/configs/colibri-ds4.toml.example`; paste its `[primary]`/
`[helper]`/`[tiny.*]`/`[harness]` blocks, setting `endpoint` to
`http://localhost:8100/v1` (port **8100** to match Phase D).

```sh
cd ~/git/colibri
./glm doctor            # read-only pre-flight; expect no FAIL
```
**Verify:** `glm doctor` reports the new endpoints as reachable (ds4-server is up
on 8100). Resolve any FAIL before arming.

**[HUMAN]** Arm the fleet, then smoke-test:
```sh
export COLI_LIVE=1
./glm health            # ds4-server should appear OK
./glm route "summarize ROCm in one sentence"   # prints which backend a request hits
# optional: run the proxy in the background, then a test chat
./glm proxy &           # then: ./glm opencode chat "hello"
```
**Guard:** if a local colibri `glm.c` primary is *also* running on 8000, decide
which "primary" is authoritative. The ds4-server is the heavy hitter now; either
stop the local glm.c primary or keep it only as a fallback on a different port.

---

## 7. Phase F — Benchmark
Compare the in-tree colibri engine vs ds4-server, and measure raw ds4 tok/s:
```sh
cd ~/git/colibri
./glm neutronstar bench --prompt "Explain the difference between a GPU and an APU." --runs 3
# equivalently, directly:
python3 scripts/bench-fleet --a-url http://localhost:8000/v1 --a-model glm-5.2-chat \
  --b-url http://localhost:8100/v1 --b-model glm-5.2-chat --prompt "..." --runs 3
# raw ds4 tok/s (no proxy):
cd ~/git/neutronstar && ./bench-strix-halo.sh <model.gguf>
```
**Record:** TTFT (ms) and tok/s for A (colibri) and B (neutronstar), plus the
ratio. These are the baseline before the KV port.

---

## 8. Phase G — KV HOT-RAM port  *(implementation; fully specified in KV-PORT.md)*
This edits `ds4_kvstore.c` / `ds4_kvstore.h` only. **Do it on a branch:**
```sh
cd ~/git/neutronstar && git checkout -b kvhot
```
Follow `docs/KV-PORT.md` exactly:
1. Add `kv_hot_entry` + `hot`/`hot_len`/`hot_cap`/`hot_used_bytes`/`hot_budget_bytes`
   to `ds4_kvstore` (ds4_kvstore.h). `hot_budget_bytes` from `KVHOT_GB` env
   (default 0.5; use ~4 on HX 370).
2. **Load:** in `ds4_kvstore_try_load_text`, after the disk prefix lookup, check
   the RAM map by `sha`; on hit call `ds4_session_load_snapshot()` (ds4.c:38209 —
   it wraps `ptr/len` in `fmemopen` and reuses `ds4_session_load_payload`), then
   `ds4_kvstore_build_prompt_from_exact_prefix_and_text_suffix()` exactly like the
   disk-hit path. Fall through to disk on miss.
3. **Store:** in `ds4_kvstore_store_live_prefix_text`, after the `.kv` file is
   renamed into place, read the payload region
   (`off = DS4_KVSTORE_FIXED_HEADER + 4 + text_bytes`, `len = payload_bytes`) back
   from `path` into a malloc'd buffer and `kv_hot_insert()` (LRU-evict by budget).
   (`ds4_session_payload_file` is only `{path, bytes}` — the bytes are in the file.)
4. **Lifecycle:** init/free the hot map in `ds4_kvstore_open`/`close`/`clear`.

Rebuild and A/B benchmark with the tier off vs on:
```sh
./build-hx370.sh
DS4_KVHOT_GB=0 ./scripts/serve.sh hx370 <model> 8100     # baseline
DS4_KVHOT_GB=4 ./scripts/serve.sh hx370 <model> 8100     # HOT-RAM on
# watch ds4-kvstore log lines: "kv cache hit text ... load=%.1f ms"
```
**Verify:** with `KVHOT_GB>0`, repeated prompts sharing a static prefix show
`kv cache hit` with load times dropping to RAM speed; correctness unchanged
(same SHA1-prefix guarantee as the disk cache). Commit the `kvhot` branch when
green.

---

## 9. Rollback / troubleshooting
- **Undo GTT / ROCm:** `sudo cp /etc/default/grub.bak /etc/default/grub &&
  sudo update-grub && sudo reboot` removes the GTT params. Uninstall ROCm with
  `sudo apt-get purge 'rocm-*' 'hip*' 'roc*'` (caution: also removes the
  documented 5.7.1 packages). Re-run Phase B verify after any change.
- **Stop ds4-server:** `pkill -f ds4-server`. Disable autostart:
  `sudo systemctl disable --now ds4-server`.
- **colibri revert:** unset `COLI_LIVE`; restore the previous `colibri.toml`
  (keep a `.bak`). `./glm doctor` should go back to the local/remote setup.
- **Common failure — gfx1150 not visible after reboot:** GRUB didn't apply;
  confirm `cat /proc/cmdline` contains `amdgpu.gttsize=98304`; if not, re-run
  `sudo update-grub` and reboot.
- **Common failure — ds4-server OOM on HX 370:** a model larger than RAM was run
  buffered. Kill it, re-run with `DS4_CUDA_FETCH_BUFFERED=0` (Phase D guard).
- **Common failure — port 8100 already in use:** a stale ds4-server or colibri
  primary holds it. `pkill -f ds4-server`; pick a free port and use it
  consistently in Phase D + E.

---

## 10. Command index
| Phase | command |
|-------|---------|
| A verify | `bash scripts/verify-staging.sh` |
| B install | `sudo bash scripts/install-rocm.sh hx370` → reboot |
| B verify | `hipcc --version`; `sudo dmesg \| grep GTT`; `rocminfo \| grep gfx1150` |
| C build | `./build-hx370.sh` |
| D run | `./scripts/serve.sh hx370 <model> 8100` |
| D verify | `curl localhost:8100/health`; `curl localhost:8100/v1/models` |
| E repoint | paste `configs/colibri-ds4.toml.example`; `./glm doctor`; `export COLI_LIVE=1` |
| F bench | `./glm neutronstar bench` / `./bench-strix-halo.sh <model>` |
| G kvport | edit per `docs/KV-PORT.md` on branch `kvhot`; `DS4_KVHOT_GB=4` |
