#!/bin/bash
# Copy this model's two Wi-Fi tuning files out of stock firmware: they are Ubiquiti's, so they are not in this repository.
# From a router running stock: get_stock_firmware.sh root@192.168.1.1
# From a saved stock root filesystem: get_stock_firmware.sh backup/rootfs.squashfs
set -euo pipefail
from="${1:?router (root@address) or rootfs.squashfs}"
F="IPQ5018/UX/bdwlan.b23 qcn6122/UX/bdwlan.b60"
[ ! -f "$from" ] || from="$(cd "$(dirname "$from")" && pwd)/$(basename "$from")"
cd "$(dirname "$0")"; mkdir -p ref/stock-fw
if [ -f "$from" ]; then
  docker run --rm --network none -v "$from:/rootfs:ro" -v "$PWD/ref/stock-fw:/o" ux-tools sh -c "
    unsquashfs -q -n -no-xattrs -d /tmp/s /rootfs lib/firmware usr/lib/firmware >/dev/null 2>&1
    cd \$(find /tmp/s -type d -name firmware | head -1) && cp -L --parents $F /o"
else
  ssh "$from" "tar -C /lib/firmware -chf - $F" | tar -xf - -C ref/stock-fw
fi
for f in $F; do [ "$(wc -c < "ref/stock-fw/$f")" -eq 131072 ] || { echo "$f is not the file we expect"; exit 1; }; done
echo "both tuning files are in ref/stock-fw"
