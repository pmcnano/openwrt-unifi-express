#!/bin/bash
# Fetch kuncy7's NSS build for a board with the same SoC, and OpenWrt's own spidev for the same kernel version.
# The unpacked kernel and root filesystem go to build/nss-Image and build/initramfs.cpio.
set -euo pipefail
cd "$(dirname "$0")"
TAG=ipq50xx-2026.12.21; REPO=kuncy7/openwrt-nss-edma; KERNEL=6.18.68
KMODS=https://downloads.openwrt.org/snapshots/targets/qualcommax/ipq50xx/kmods/$KERNEL-1-170ccc07fb701434aed3ea7ed4ef4ed7
mkdir -p dl/nss dl/spidev build
(cd dl/nss && gh release download $TAG -R $REPO -p '*ax55-v1-initramfs-factory.ubi' -p sha256sums-std.txt --clobber
 grep ax55-v1-initramfs sha256sums-std.txt | shasum -a 256 -c -)
curl -fsS $KMODS/kmod-spi-dev-$KERNEL-r1.apk -o dl/spidev/spi-dev.apk
[ -d src ] || { git clone -q --depth 1 --branch $TAG --filter=blob:none --sparse https://github.com/$REPO.git src
 git -C src sparse-checkout set target/linux/qualcommax; }
echo "{\"linux_kernel\":{\"version\":\"$KERNEL\"}}" > dl/profiles.json
docker run --rm --network none -v "$PWD:/w" -w /w ux-tools bash -euc '
  python3 -I unpack_nss.py dl/nss/*initramfs-factory.ubi build/nss-Image build/initramfs.cpio
  mkdir /r; cd /r; cpio -idm --quiet < /w/build/initramfs.cpio 2>/dev/null || true; mkdir -p x tmp
  cp /w/dl/spidev/spi-dev.apk tmp/a.apk; chroot . apk --allow-untrusted extract --destination /x /tmp/a.apk >/dev/null
  cp x/lib/modules/*/spidev.ko /w/dl/spidev/'
