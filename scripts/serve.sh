#!/usr/bin/env bash
# Launch ds4-server for a model. Prep only — requires `./build-hx370.sh` first.
# Once built, this is how the colibri fleet's [primary]/[helper]/[tiny.*]/[harness]
# tiers get pointed at NeutronStar (see docs/COLIBRI-INTEGRATION.md).
set -e
M="${1:?usage: serve.sh <model.gguf> [port]}"
PORT="${2:-8000}"
[ -x ./ds4-server ] || { echo "ds4-server not built yet; run ./build-hx370.sh"; exit 1; }
# Expert-cache / fetch tuning (DS4_CUDA_* names apply on ROCm too).
export DS4_CUDA_HOST_EXPERT_CACHE_GB="${DS4_CUDA_HOST_EXPERT_CACHE_GB:-16}"
export DS4_CUDA_PARALLEL_FETCH_THREADS="${DS4_CUDA_PARALLEL_FETCH_THREADS:-16}"
export PORT="$PORT"
echo "serving $M on :$PORT (OpenAI-compatible /v1)"
exec ./ds4-server -m "$M" --ssd-streaming --ssd-streaming-cache-experts 64
