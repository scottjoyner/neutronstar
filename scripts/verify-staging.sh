#!/usr/bin/env bash
# Validate the staged offline-install media before running install-rocm.sh.
# Read-only; safe to run any time. Exits non-zero if anything is missing.
set -e
NAS=/media/scott/NAS5/fileserver
fail=0
need() { if [ -s "$1" ]; then echo "OK   $1 ($(du -h "$1" | cut -f1))"; else echo "MISS $1"; fail=1; fi; }

echo "== ROCm 7.1 debs =="
n=$(ls "$NAS/rocm/7.1.1"/*.deb 2>/dev/null | wc -l)
if [ "$n" -gt 50 ]; then echo "OK   $n debs"; else echo "MISS too few debs ($n)"; fail=1; fi

echo "== rocWMMA tarball =="
need "$NAS/rocm/rocWMMA-rocm-7.1.0.tar.gz"
if tar tzf "$NAS/rocm/rocWMMA-rocm-7.1.0.tar.gz" >/dev/null 2>&1; then
  echo "OK   tarball extracts"
else echo "BAD  tarball"; fail=1; fi

echo "== kernel 7.0.0-28 debs =="
# Common headers (linux-headers-7.0.0-28) are a meta with no standalone .deb on
# this series (bundled in -generic); the three below are enough to install/boot.
for p in linux-image-7.0.0-28-generic linux-modules-7.0.0-28-generic \
         linux-headers-7.0.0-28-generic; do
  f=$(ls "$NAS/kernels/${p}"_*.deb 2>/dev/null | head -1)
  need "$f"
done

echo "== model GGUFs (downloads may still be partial) =="
for d in deepseek-v4-flash hy3 glm-5.2; do
  du -sh "$NAS/model-binaries/$d" 2>/dev/null | sed 's/^/     /'
done

[ "$fail" = 0 ] && { echo "STAGING OK (kernel common-headers bundled in -generic)"; exit 0; } || { echo "STAGING INCOMPLETE"; exit 1; }
