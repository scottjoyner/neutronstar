#!/usr/bin/env bash
# Install the staged ROCm 7.1 + rocWMMA + GTT tuning onto a TARGET machine.
#
# Run on the HX 370 (gfx1150, 96 GB) or Strix Halo (gfx1151, 128 GB). All media
# is pre-staged on the NAS — see docs/STRIXHALO-INSTALL.md §0. This is the
# "apply" counterpart to the download prep; it edits GRUB and needs a reboot.
#
#   ./install-rocm.sh hx370     # 96 GB GTT, gfx1150
#   ./install-rocm.sh halo      # 128 GB GTT, gfx1151
set -e
MACHINE="${1:-hx370}"
case "$MACHINE" in
  hx370)    GTT=98304;  PAGES=25165824; POOL=25165824; ARCH=gfx1150 ;;
  halo|strix) GTT=126976; PAGES=32505856; POOL=32505856; ARCH=gfx1151 ;;
  *) echo "usage: $0 [hx370|halo]"; exit 1 ;;
esac
NAS=/media/scott/NAS5/fileserver
echo "== installing ROCm 7.1 for $MACHINE (gfx$ARCH) =="
sudo dpkg -i "$NAS/rocm/7.1.1"/*.deb 2>/dev/null || sudo apt-get -f install -y
echo "== rocWMMA internal headers =="
sudo mkdir -p /usr/local/include
tmp=$(mktemp -d)
tar -xzf "$NAS/rocm/rocWMMA-rocm-7.1.0.tar.gz" -C "$tmp" --one-top-level=rocWMMA
sudo cp -a "$tmp/rocWMMA/library/include/rocwmma" /usr/local/include/
rm -rf "$tmp"
echo "== /opt/rocm compat links =="
sudo mkdir -p /opt/rocm/bin
[ -e /opt/rocm/bin/hipcc ] || sudo ln -sf /usr/bin/hipcc /opt/rocm/bin/hipcc
sudo ln -sfn /usr/lib/x86_64-linux-gnu /opt/rocm/lib
sudo ln -sfn /usr/include /opt/rocm/include
echo "== render/video group =="
sudo usermod -aG render,video "$USER"
echo "== GTT aperture (${GTT} MB) =="
sudo sed -i.bak 's/^GRUB_CMDLINE_LINUX_DEFAULT="\(.*\)"/GRUB_CMDLINE_LINUX_DEFAULT="\1 amd_iommu=off amdgpu.gttsize='"$GTT"' ttm.pages_limit='"$PAGES"' ttm.page_pool_size='"$POOL"'"/' /etc/default/grub
sudo update-grub
echo "REBOOT required. After reboot verify:"
echo "  rocminfo | grep -A80 'Name:.*gfx$ARCH'"
echo "  sudo dmesg | grep -Ei 'GTT|gttsize'"
