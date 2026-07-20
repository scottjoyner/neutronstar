#!/usr/bin/env bash
# Build NeutronStar (ds4 / ds4-server) for the HX 370 (Radeon 890M, gfx1150, 96 GB).
#
# Mirrors `make strix-halo` (Strix Halo / gfx1151 target) but builds for gfx1150.
# Full bring-up is in docs/STRIXHALO-INSTALL.md; the staged offline media lives on
# the NAS (see section 0 there):
#   - ROCm 7.1 dev stack:  /media/scott/NAS5/fileserver/rocm/7.1.1/*.deb
#   - rocWMMA internals:   /media/scott/NAS5/fileserver/rocm/rocWMMA-rocm-7.1.0.tar.gz
#   - Kernel 7.0.0-28 debs: /media/scott/NAS5/fileserver/kernels/*.deb
#                           (already running on this box; staged for the other machine)
#
# Prereqs (install once from the staged media):
#   - ROCm 7.1 with hipcc on PATH or /opt/rocm (7.1 matches rocWMMA rocm-7.1.0)
#   - rocWMMA internal headers: tar -xzf <tarball> && cp -a */library/include/rocwmma /usr/local/include/
#   - GTT aperture kernel params for 96 GB: amd_iommu=off amdgpu.gttsize=98304
#     ttm.pages_limit=25165824 ttm.page_pool_size=25165824  (~96 GB GTT)
#     then verify `rocminfo` shows a gfx1150 pool ~100663296 KB.
set -e
cd "$(dirname "$0")"
export ROCM_ARCH="${ROCM_ARCH:-gfx1150}"
export HIPCC="${HIPCC:-/opt/rocm/bin/hipcc}"
if ! command -v "$HIPCC" >/dev/null 2>&1 && [ ! -x /usr/bin/hipcc ]; then
  echo "hipcc not found. Install staged ROCm 7.1 first (docs/STRIXHALO-INSTALL.md §0/§3)." >&2
  exit 1
fi
[ -d /usr/local/include/rocwmma/internal ] || \
  echo "WARN: rocWMMA internal headers missing at /usr/local/include/rocwmma/internal" >&2
echo "building for ROCM_ARCH=$ROCM_ARCH with HIPCC=$HIPCC"
make strix-halo -j"$(nproc)"
echo "build done. verify device with: rocminfo | grep -A80 'Name:.*gfx1150'"
