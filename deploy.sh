#!/bin/bash
# Install build/openwrt.itb beside stock's kernel and boot it once from RAM. Runs from whichever
# firmware is up: straight from OpenWrt when it can write U-Boot's env, otherwise through stock.
# Ethernet to the LAN port; stock at 192.168.1.1 (or $UX_STOCK), OpenWrt at 10.213.87.1 (or $UX_LAN).
set -uo pipefail
cd "$(dirname "$0")"
say() { echo "$(date +%T) $*"; }
stock() { ssh -o BatchMode=yes -o ConnectTimeout=5 root@"${UX_STOCK:-192.168.1.1}" "$@"; }
# OpenWrt runs from RAM, so its host key changes on every boot
owrt() { ssh -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR root@"${UX_LAN:-10.213.87.1}" "$@"; }
wait_for() { local end=$((SECONDS + $2)); while [ $SECONDS -lt $end ]; do "$1" true 2>/dev/null && return 0; sleep 3; done; return 1; }

want="$(shasum -a 256 build/openwrt.itb | cut -d' ' -f1)"
via=stock; old=
if owrt true 2>/dev/null; then
  if owrt '[ -s /etc/fw_env.config ] && case "$(fw_printenv -n bootcmd_real)" in "run emmcdualfit"|"run ow_try1"|"run ow_try3") ;; *) false ;; esac' 2>/dev/null; then
    via=owrt; old="$(owrt 'cat /proc/sys/kernel/random/boot_id')"
  else
    say "this OpenWrt image cannot set boot settings, going through stock"
    owrt '(sleep 1; reboot) >/dev/null 2>&1 &'; sleep 10
  fi
fi
wait_for $via 600 || { say "$via did not come up"; exit 1; }
say "installing from $via"
$via 'cat > /tmp/openwrt.itb' < build/openwrt.itb || exit 1
if [ $via = owrt ] && owrt '[ -x /usr/sbin/ux-boot ] && [ -d /overlay/upper ]'; then
  owrt "ux-boot install /tmp/openwrt.itb $want && rm /tmp/openwrt.itb && ux-boot try" || { say "install failed"; exit 1; }
else
  # also refreshes the known-good copy
  $via "WANT=$want sh -s" < install.sh || { say "install failed, boot settings not changed"; exit 1; }
  $via 'sh -s' < boot-once.sh || { say "could not arm the one-time boot"; exit 1; }
fi
$via '(sleep 1; reboot) >/dev/null 2>&1 &'; say "rebooting into OpenWrt"; sleep 10
# the first image with a new default address comes back somewhere else
UX_LAN="${UX_LAN_AFTER:-${UX_LAN:-}}"
start=$SECONDS
while [ $((SECONDS - start)) -lt 900 ]; do
  new="$(owrt 'cat /proc/sys/kernel/random/boot_id' 2>/dev/null)"
  if [ -n "$new" ] && [ "$new" != "$old" ]; then owrt 'touch /tmp/stay'; say "OPENWRT IS UP (automatic reboot cancelled)"; exit 0; fi
  [ $((SECONDS - start)) -gt 110 ] && stock true 2>/dev/null && { say "stock came back instead"; exit 2; }
  sleep 2
done
say "nothing answered within 15 minutes"; exit 3
