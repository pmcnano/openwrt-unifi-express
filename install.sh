#!/bin/sh
# Runs on the UX under stock or OpenWrt: put /tmp/openwrt.itb (sha256 $WANT) beside stock's kernels.
set -e
ok() { [ "$(sha256sum < "$1" | cut -d' ' -f1)" = "$WANT" ]; }
ok /tmp/openwrt.itb
D=/dev/mmcblk0p1
grep -qx PARTNAME=kernel /sys/block/mmcblk0/mmcblk0p1/uevent
grep -q "^$D " /proc/mounts && { echo "kernel partition is already mounted"; exit 1; }
mkdir -p /tmp/k; mount -t ext4 $D /tmp/k; trap 'umount /tmp/k 2>/dev/null' EXIT
before=$(sha256sum /tmp/k/uImage /tmp/k/uImage.bkp)
rm -f /tmp/k/openwrt.itb; sync; cp /tmp/openwrt.itb /tmp/k/; sync; umount /tmp/k
echo 3 > /proc/sys/vm/drop_caches; mount -t ext4 -o ro $D /tmp/k
ok /tmp/k/openwrt.itb
[ "$before" = "$(sha256sum /tmp/k/uImage /tmp/k/uImage.bkp)" ]
rm -f /tmp/openwrt.itb
echo "image verified on eMMC, stock kernels unchanged"
