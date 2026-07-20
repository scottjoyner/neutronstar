#!/usr/bin/env bash
# Launch ds4-server for a model with DS4_CUDA_* tuned for the machine's RAM.
# The ds4 defaults assume the 16-core / 128 GB Strix Halo; on the 12-core /
# 96 GB HX 370 we shrink the host expert cache, match fetch threads to cores,
# and (critically) flip to buffered/page-cache reads because an ~80 GB model
# FITS in 96 GB RAM -> after warmup the whole model is in page cache (no SSD I/O).
#
#   ./serve.sh hx370 <model.gguf> [port]   # 96 GB, gfx1150
#   ./serve.sh halo  <model.gguf> [port]   # 128 GB, gfx1151
set -e
MACHINE="${1:-hx370}"; shift
M="${1:?usage: serve.sh [hx370|halo] <model.gguf> [port]}"
PORT="${2:-8000}"
[ -x ./ds4-server ] || { echo "ds4-server not built; run ./build-hx370.sh (hx370) or make strix-halo (halo)"; exit 1; }
case "$MACHINE" in
  hx370)
    export DS4_CUDA_HOST_EXPERT_CACHE_GB="${DS4_CUDA_HOST_EXPERT_CACHE_GB:-8}"
    export DS4_CUDA_PARALLEL_FETCH_THREADS="${DS4_CUDA_PARALLEL_FETCH_THREADS:-12}"
    export DS4_CUDA_ARENA_VRAM_RESERVE_GB="${DS4_CUDA_ARENA_VRAM_RESERVE_GB:-6}"
    # 96 GB: ~80 GB model fits in RAM -> buffered reads cache it, skip SSD
    export DS4_CUDA_FETCH_BUFFERED="${DS4_CUDA_FETCH_BUFFERED:-1}"
    ;;
  halo)
    export DS4_CUDA_HOST_EXPERT_CACHE_GB="${DS4_CUDA_HOST_EXPERT_CACHE_GB:-16}"
    export DS4_CUDA_PARALLEL_FETCH_THREADS="${DS4_CUDA_PARALLEL_FETCH_THREADS:-16}"
    export DS4_CUDA_ARENA_VRAM_RESERVE_GB="${DS4_CUDA_ARENA_VRAM_RESERVE_GB:-8}"
    # 128 GB: 196 GB GLM does NOT fit -> keep O_DIRECT streaming
    export DS4_CUDA_FETCH_BUFFERED="${DS4_CUDA_FETCH_BUFFERED:-0}"
    ;;
  *) echo "unknown machine $MACHINE"; exit 1 ;;
esac
export PORT="$PORT"
echo "serving $M on :$PORT (machine=$MACHINE)"
env | grep '^DS4_CUDA_' | sed 's/^/  /'
exec ./ds4-server -m "$M" --ssd-streaming --ssd-streaming-cache-experts 64
