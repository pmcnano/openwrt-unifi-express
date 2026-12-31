#!/bin/sh
# Runs on the UX under stock or OpenWrt, with openwrt.itb already on the kernel partition: boot it
# once from RAM. U-Boot restores and saves the stock boot command before trying, so any later
# boot is stock. Way back if that save fails: hold reset for 5 s while plugging in power.
set -e
[ "$(fw_printenv -n bootcmd_real)" = "run emmcdualfit" ] || { echo "unexpected bootcmd_real"; exit 1; }
# initrd_high: the default puts the ramdisk against TrustZone's reserved memory at 0x4a400000
fw_setenv ow_once 'setenv bootcmd_real run emmcdualfit; saveenv; ext4load mmc 0:1 0x50000000 openwrt.itb; fdt addr ${fdtcontroladdr}; fdt rm /signature; setenv initrd_high 0x4a000000; setenv bootargs console=ttyMSM0,115200 panic=3; bootm 0x50000000#openwrt'
fw_setenv bootcmd_real 'run ow_once; run emmcdualfit'
fw_printenv -n ow_once | grep -q 'initrd_high 0x4a000000.*bootm 0x50000000#openwrt$' || { fw_setenv bootcmd_real 'run emmcdualfit'; echo "env readback wrong"; exit 1; }
sync
echo "one-time boot armed"
