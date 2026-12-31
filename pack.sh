#!/bin/bash
# Pack OpenWrt's kernel, the UX device tree and the first-boot overlay into build/openwrt.itb.
# Needs config.env, fetch.sh, fetch_luci.sh, screen/build.sh and get_stock_firmware.sh first.
set -euo pipefail
cd "$(dirname "$0")"
[ -f config.env ] || { echo "copy config.example.env to config.env first"; exit 1; }
. ./config.env
[ "$WIFI_PASSWORD" != change-me-please ] && [ ${#WIFI_PASSWORD} -ge 8 ] || { echo "set a WIFI_PASSWORD of 8 or more characters in config.env"; exit 1; }
KEY="$SSH_KEY"; [ -f "$KEY" ] || { echo "no SSH public key at $KEY"; exit 1; }
mkdir -p build
KERNEL="$(jq -r .linux_kernel.version dl/profiles.json)"
(umask 077; printf '%s\n' "$SSID" "$WIFI_PASSWORD" "$COUNTRY" > build/wifi)
python3 build_dtb.py >/dev/null
rm -rf build/board && python3 board2.py ref/stock-fw build/board
docker run --rm --network none -v "$PWD:/w" -v "$KEY:/key.pub:ro" -w /w ux-tools bash -euo pipefail -c "
  gzip -9nc build/nss-Image > build/kernel.gz
  mkdir /tmp/o
  tar -xf build/luci.tar -C /tmp/o
  cp -a build/board/. overlay/. /tmp/o/
  find /tmp/o -type d -exec chmod 755 {} +
  install -m 755 build/ux-screen /tmp/o/usr/sbin/ux-screen
  mkdir /tmp/root; (cd /tmp/root && cpio -idm --quiet usr/sbin/nss-dwmac-up < /w/build/initramfs.cpio)
  patch -s -d /tmp/root -p1 < patches/nss-dwmac-up.patch
  install -m 755 /tmp/root/usr/sbin/nss-dwmac-up /tmp/o/usr/sbin/nss-dwmac-up
  if [ -s dl/spidev/spidev.ko ]; then
    install -D -m 644 dl/spidev/spidev.ko /tmp/o/lib/modules/$KERNEL/spidev.ko
    echo spidev > /tmp/o/etc/modules.d/spi-dev
  fi
  install -d -m 700 /tmp/o/etc/dropbear
  install -m 600 /key.pub /tmp/o/etc/dropbear/authorized_keys
  install -m 600 build/wifi /tmp/o/etc/ux-wifi
  (cd /tmp/o && find . -mindepth 1 | sort | cpio -o -H newc -R 0:0 --quiet) | zstd -q -19 -f -o build/overlay.cpio.zst
  mkimage -f ux.its build/openwrt.itb >/dev/null
  dumpimage -l build/openwrt.itb | grep -E 'Image|Size'"
python3 - <<'PY'
import hashlib, subprocess, time
p = 'build/openwrt.itb'; d = open(p, 'rb').read()
rev = subprocess.run(['git', 'describe', '--always', '--dirty=+'], text=True, capture_output=True).stdout.strip()
open(p, 'ab').write(f'UXIMAGE1 {hashlib.sha256(d).hexdigest()} {time.strftime("%Y-%m-%d %H:%M")} ({rev})'.ljust(127).encode() + b'\n')
PY
ls -l build/openwrt.itb
