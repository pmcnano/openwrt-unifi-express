#!/bin/bash
# Download everything the build needs: the latest NSS build of OpenWrt from kuncy7 (or the release in $TAG), its
# source, OpenWrt's SPI module for the same kernel, the QR code library and the screen fonts. Then unpack it.
# The release has a RAM image for the TP-Link Archer AX55 v1, which has the same SoC: its kernel is what we use.
set -euo pipefail
cd "$(dirname "$0")"; mkdir -p dl/nss dl/qrcodegen dl/font build
REPO=kuncy7/openwrt-nss-edma
KMODS=https://downloads.openwrt.org/snapshots/targets/qualcommax/ipq50xx/kmods
get() { curl -fsSL --retry 5 --max-time 180 -o "$2" "$1"; }
TAG="${TAG:-$(curl -fsSL --retry 3 "https://api.github.com/repos/$REPO/releases/latest" | jq -r .tag_name)}"
F=openwrt-qualcommax-ipq50xx-tplink_archer-ax55-v1-initramfs-factory.ubi
R="https://github.com/$REPO/releases/download/$TAG"
get "$R/sha256sums-std.txt" dl/nss/sums
want="$(awk -v f="$F" '{ sub(/^\*/, "", $2) } $2 == f { print $1 }' dl/nss/sums)"
ok() { [ -n "$want" ] && [ "$(shasum -a 256 dl/nss/image.ubi 2>/dev/null | cut -d' ' -f1)" = "$want" ]; }
ok || get "$R/$F" dl/nss/image.ubi
ok || { echo "the image did not download correctly"; exit 1; }

docker build -q -t ux-tools docker >/dev/null
docker run --rm --network none -v "$PWD:/w" -w /w ux-tools python3 -I unpack_nss.py dl/nss/image.ubi build/nss-Image build/initramfs.cpio
kernel="$(docker run --rm --network none -v "$PWD/build:/b:ro" ux-tools sh -c 'cpio -t --quiet < /b/initramfs.cpio' | sed -n 's#^lib/modules/\([0-9.]*\)$#\1#p' | head -1)"
[ -n "$kernel" ]; echo "{\"linux_kernel\":{\"version\":\"$kernel\"}}" > dl/profiles.json
echo "$TAG, kernel $kernel: checksum matches"

if [ "$(git -C src describe --tags --exact-match 2>/dev/null || true)" != "$TAG" ]; then
  [ -d src/.git ] || git clone -q --filter=blob:none --no-checkout --depth 1 "https://github.com/$REPO.git" src
  git -C src sparse-checkout set target/linux/qualcommax
  git -C src fetch -q --depth 1 --filter=blob:none origin "refs/tags/$TAG:refs/tags/$TAG"; git -C src checkout -q "$TAG"
fi

# their module repository has no spidev. OpenWrt's fits when the kernel version is the same
rm -rf dl/spidev; mkdir dl/spidev
for d in $(curl -fsSL --retry 3 "$KMODS/" | grep -oE "$kernel-1-[0-9a-f]+" | sort -u); do
  get "$KMODS/$d/kmod-spi-dev-$kernel-r1.apk" dl/spidev/spi-dev.apk 2>/dev/null && break
done
if [ -s dl/spidev/spi-dev.apk ]; then
  docker run --rm --network none -v "$PWD:/w" ux-tools bash -euc '
    mkdir /r; cd /r; cpio -idm --quiet < /w/build/initramfs.cpio 2>/dev/null || true; mkdir -p x tmp
    cp /w/dl/spidev/spi-dev.apk tmp/a.apk; chroot . apk --allow-untrusted extract --destination /x /tmp/a.apk >/dev/null
    cp x/lib/modules/*/spidev.ko /w/dl/spidev/
    size() { readelf -SW "$1" | grep -A1 this_module | tr -s " \n" " "  | grep -oE "PROGBITS [0-9a-f]+ [0-9a-f]+ [0-9a-f]+" | cut -d" " -f4; }
    [ "$(size x/lib/modules/*/spidev.ko)" = "$(size $(ls lib/modules/*/ecm.ko))" ] || { echo "spidev does not fit this kernel"; exit 1; }'
else
  echo "NOTE: OpenWrt has no SPI module for kernel $kernel, so the screen will stay on the logo. Try an older release with TAG="
fi

for f in c h; do get "https://raw.githubusercontent.com/nayuki/QR-Code-generator/master/c/qrcodegen.$f" "dl/qrcodegen/qrcodegen.$f"; done
for f in 8x16 6x10; do get "https://raw.githubusercontent.com/gregkh/linux/v$kernel/lib/fonts/font_$f.c" "dl/font/font$f.c"; done
