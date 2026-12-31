#!/bin/bash
# Download everything the build needs: OpenWrt's current GL-B3000 snapshot (same SoC), the OpenWrt source it was
# built from, the QR code library and the screen fonts. Then unpack the snapshot's root filesystem.
set -euo pipefail
cd "$(dirname "$0")"; mkdir -p dl/qrcodegen dl/font build
U=https://downloads.openwrt.org/snapshots/targets/qualcommax/ipq50xx
F=openwrt-qualcommax-ipq50xx-glinet_gl-b3000-initramfs-uImage.itb
get() { curl -fsSL --retry 5 --max-time 120 -o "$2" "$1"; }
get "$U/profiles.json" dl/profiles.json
want="$(jq -r --arg f "$F" '.profiles["glinet_gl-b3000"].images[] | select(.name == $f) | .sha256' dl/profiles.json)"
commit="$(jq -r .version_code dl/profiles.json | sed 's/.*-//')"
kernel="$(jq -r .linux_kernel.version dl/profiles.json)"
ok() { [ "$(shasum -a 256 dl/image.itb 2>/dev/null | cut -d' ' -f1)" = "$want" ]; }
ok || rm -f dl/image.itb
for _ in 1 2 3 4 5 6 7 8; do ok && break; curl --http1.1 -fsS -C - --speed-limit 1000 --speed-time 20 -o dl/image.itb "$U/$F" || true; done
ok || { echo "the kernel image did not download correctly"; exit 1; }
echo "snapshot $commit, kernel $kernel: checksum matches"

[ -d src/.git ] || git clone -q --filter=blob:none --no-checkout --depth 1 https://github.com/openwrt/openwrt.git src
full="$(gh api "repos/openwrt/openwrt/commits/$commit" --jq .sha 2>/dev/null || curl -fsS "https://api.github.com/repos/openwrt/openwrt/commits/$commit" | jq -r .sha)"
git -C src sparse-checkout set target/linux/qualcommax
git -C src fetch -q --depth 1 --filter=blob:none origin "$full"; git -C src checkout -q "$full"

for f in c h; do get "https://raw.githubusercontent.com/nayuki/QR-Code-generator/master/c/qrcodegen.$f" "dl/qrcodegen/qrcodegen.$f"; done
for f in 8x16 6x10; do get "https://raw.githubusercontent.com/gregkh/linux/v$kernel/lib/fonts/font_$f.c" "dl/font/font$f.c"; done

docker build -q -t ux-tools docker >/dev/null
docker run --rm --network none -v "$PWD:/w" -w /w ux-tools python3 unpack_initramfs.py dl/image.itb build/initramfs.cpio
