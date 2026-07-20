#!/usr/bin/env bash
# Benchmark scaffold for NeutronStar on Strix-Halo-family APUs (gfx1150 / gfx1151).
#
# Measures generation + prefill tok/s for a fixed prompt, so we can compare the
# HX 370 (gfx1150, 96 GB) vs the full Strix Halo (gfx1151, 128 GB) and tune the
# streaming-expert cache / GTT aperture. Runs once ds4 is built (see
# build-hx370.sh / STRIXHALO.md). Not executed during download/prep.
#
# Usage:  ./bench-strix-halo.sh <model.gguf> [prompt]
set -e
M="${1:?usage: bench-strix-halo.sh <model.gguf> [prompt]}"
P="${2:-Tell me something surprising about Suriname.}"
CTX="${CTX:-4096}"
TOK="${TOK:-200}"
DS4="./ds4"
[ -x "$DS4" ] || { echo "ds4 not built yet (run build-hx370.sh or make strix-halo)"; exit 1; }
# Expert-cache / fetch tuning (DS4_CUDA_* names apply on ROCm too).
export DS4_CUDA_HOST_EXPERT_CACHE_GB="${DS4_CUDA_HOST_EXPERT_CACHE_GB:-16}"
export DS4_CUDA_PARALLEL_FETCH_THREADS="${DS4_CUDA_PARALLEL_FETCH_THREADS:-16}"
echo "== bench: $(basename "$M") ctx=$CTX tokens=$TOK =="
/usr/bin/time -v "$DS4" -m "$M" --ssd-streaming --ssd-streaming-cache-experts 64 \
  --ctx "$CTX" --tokens "$TOK" --nothink -p "$P" 2>bench-time.log
grep -E 'Elapsed|Maximum resident' bench-time.log || true
