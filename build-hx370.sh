#!/usr/bin/env bash
# Build NeutronStar (ds4 / ds4-server) for the HX 370 (Radeon 890M, gfx1150, 96 GB).
#
# This is the "port for this machine": it mirrors `make strix-halo` (the Strix
# Halo / gfx1151 target) but builds for gfx1150. Prereqs (installed separately,
# ROCm 7.0 + new kernel planned to mirror the other machine):
#   - ROCm >= 6.3 (gfx1150 / Strix Point support) with hipcc on PATH or /opt/rocm
#   - rocWMMA internal headers (no Ubuntu package; see STRIXHALO.md: clone
#     rocm-7.1.0 and copy library/include/rocwmma into /usr/local/include)
#   - GTT aperture kernel params at boot, sized for 96 GB (NOT the 128 GB values
#     in STRIXHALO.md): e.g. amd_iommu=off amdgpu.gttsize=98304
#     ttm.pages_limit=25165824 ttm.page_pool_size=25165824  (~96 GB GTT)
#     then verify `rocminfo` shows a gfx1150 pool ~98 GB.
set -e
cd "$(dirname "$0")"
export ROCM_ARCH="${ROCM_ARCH:-gfx1150}"
export HIPCC="${HIPCC:-/opt/rocm/bin/hipcc}"
echo "building for ROCM_ARCH=$ROCM_ARCH with HIPCC=$HIPCC"
exec make strix-halo -j"$(nproc)"
