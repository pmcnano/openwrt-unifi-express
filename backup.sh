#!/bin/bash
# Copy stock's firmware and this unit's calibration to ./backup and verify them. Only reads from the router.
# Calibration (in the NOR flash) is unique to each unit and cannot be downloaded again. Usage: backup.sh root@192.168.1.1
set -euo pipefail
umask 077
to="${1:?router running stock, as root@address}"
cd "$(dirname "$0")"; mkdir -p backup
r() { ssh -n -o ConnectTimeout=10 "$to" "$@"; }
save() { # DEVICE FILE
  r "cat $1" > "backup/$2"
  [ "$(r "sha256sum < $1" | cut -d' ' -f1)" = "$(shasum -a 256 < "backup/$2" | cut -d' ' -f1)" ] || { echo "$2 does not match, try again"; exit 1; }
  echo "ok $2"
}
r 'cat /proc/mtd' > backup/mtd.txt
for n in $(sed -n 's/^mtd\([0-9]*\):.*/\1/p' backup/mtd.txt); do save "/dev/mtd$n" "mtd$n.bin"; done
save /dev/mmcblk0p1 mmcblk0p1.bin
save /dev/mmcblk0p2 mmcblk0p2.bin
echo "Done. Keep ./backup private and somewhere safe: it identifies this router."
