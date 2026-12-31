#!/bin/bash
# Merge the overlay over OpenWrt's own root filesystem, as the kernel does, and exercise it (arm64 host only).
cd "$(dirname "$0")"
docker run --rm -i --network none -v "$PWD/build:/b:ro" -v "$PWD/test:/w/test:ro" ux-tools bash <<'IN'
set -e
dumpimage -T flat_dt -p 1 -o /tmp/dtb /b/openwrt.itb >/dev/null 2>&1
dumpimage -T flat_dt -p 2 -o /tmp/rd /b/openwrt.itb >/dev/null 2>&1
cmp /tmp/dtb /b/ux.dtb; cmp /tmp/rd /b/overlay.cpio.zst; echo "ok   FIT parts match the inputs"
mkdir /r; cd /r; cpio -idmu --quiet < /b/initramfs.cpio 2>/dev/null || true; zstd -dc /tmp/rd | cpio -idmu --quiet
[ "$(stat -c '%a %u' etc/dropbear) $(stat -c '%a %u' etc/dropbear/authorized_keys)" = "700 0 600 0" ] && echo "ok   ssh key permissions"
[ "$(stat -c %a tmp) $(stat -c %a etc) $(stat -c %a usr/sbin)" ] && stat -c '     %n %a %u' etc lib usr/sbin etc/init.d
mkdir -p tmp/sysinfo; echo ubnt,unifi-express > tmp/sysinfo/board_name; echo "Ubiquiti UniFi Express" > tmp/sysinfo/model
chroot . /bin/board_detect /tmp/board.json 2>/tmp/err; sed 's/"key": *"[^"]*"/"key": "***"/' tmp/board.json; head -3 /tmp/err
mkdir -p /r/fake/mmcblk0p1 /r/fake/mmcblk0p4; echo PARTNAME=kernel > /r/fake/mmcblk0p1/uevent; printf 'MAJOR=179\nPARTNAME=log\n' > /r/fake/mmcblk0p4/uevent
sed '/^trap/,$d' /r/usr/sbin/ux-first-boot > /r/t.sh; echo log_partition >> /r/t.sh
[ "$(chroot . /bin/busybox env UX_SYSFS=/fake sh /t.sh early)" = /dev/mmcblk0p4 ] && echo "ok   finds the log partition"
for f in lib/preinit/05_ux_first_boot usr/sbin/ux-first-boot etc/init.d/ux-first-boot etc/board.d/04-unifi-express etc/board.d/05-unifi-express-wifi etc/uci-defaults/99-unifi-express; do chroot . /bin/busybox ash -n /$f && echo "ok   parses $f"; done
[ -x etc/rc.d/S11ux-first-boot ] && echo "ok   service enabled"
for c in IPQ5018 QCN6122; do n=$(strings -n 12 lib/firmware/ath11k/$c/hw1.0/board-2.bin | grep -c 'Ubiquiti-UniFi-Express'); [ "$n" = 2 ] && echo "ok   $c board file"; done
sh -n etc/hotplug.d/firmware/10-unifi-express-caldata && echo "ok   parses caldata script"
mkdir -p net/lan net/wan; echo "phys_if 0: waiting" > glue; touch core
try() { echo $1 > net/lan/carrier; echo $2 > net/wan/carrier; chroot . /bin/busybox ash -c "GLUE_STATUS=/glue; nss_core_ready() { [ -r $3 ]; }; $(sed -n '/^unplugged()/p;/^fw_started()/p' usr/sbin/nss-dwmac-up | sed 's#/sys/class/net#/net#g'); fw_started && echo yes || echo no"; }
[ "$(try 0 0 /core) $(try 0 0 /none) $(try 1 0 /core) $(try 0 1 /core)" = "yes no no no" ] && chroot . /bin/busybox ash -n /usr/sbin/nss-dwmac-up && echo "ok   accelerator starts without cables"; rm -rf net glue core
[ -x etc/rc.d/S19nss ] && [ ! -e etc/modules.d/ath11k-ahb ] && echo "ok   accelerator service loads the Wi-Fi driver"
cp -a etc/config tmp/config.sav; for f in 94-ux-nss 99-nss-topology; do chroot . /bin/busybox ash /etc/uci-defaults/$f; done
[ "$(chroot . /sbin/uci -q get nss.general.trunk) $(chroot . /sbin/uci -q get nss.general.fw_mask) $(chroot . /sbin/uci -q get nss.general.fabric)" = "lan 0x3 none" ] && echo "ok   accelerator settings"
rm -rf etc/config; mv tmp/config.sav etc/config
mkdir -p overlay/upper/etc/config; echo w > overlay/upper/etc/config/wireless; echo s > overlay/upper/etc/shadow
chroot . /bin/busybox ash -c 'boot_hook_add() { :; }; . /lib/preinit/75_ux_settings; ux_seed'
[ "$(cat overlay/nss/upper/etc/config/wireless overlay/nss/upper/etc/shadow | tr -d '\n')" = ws ] && echo "ok   settings copied, originals kept"; rm -rf overlay
[ "$(tail -c 131072 lib/firmware/ath11k/QCN6122/hw1.0/board-2.bin | od -An -tx1 -j 1116 -N 1 | tr -d ' ')" = 00 ] && echo "ok   5 GHz tuning file is patched"
python3 - <<'PY'
import json
w=json.load(open('/r/tmp/board.json'))['wlan']['defaults']; n,k,c=open('/b/wifi').read().splitlines()
assert w['country']==c and all(w['ssids'][b]=={'ssid':n,'encryption':'psk2+ccmp','key':k} for b in ('2g','5g')), 'wlan defaults differ'
print('ok   Wi-Fi defaults')
PY
for f in etc/hotplug.d/iface/40-ux-vpn-nss lib/preinit/75_ux_settings etc/rc.button/reset usr/sbin/ux-boot usr/sbin/ux-screen-info etc/init.d/ux-screen usr/sbin/ux-sta-guard etc/init.d/ux-sta-guard etc/uci-defaults/98-ux-travel etc/uci-defaults/97-ux-lan etc/uci-defaults/96-ux-vpn-profiles usr/sbin/ux-clock etc/hotplug.d/iface/30-ux-clock; do chroot . /bin/busybox ash -n /$f && echo "ok   parses $f"; done
mkdir -p fake/mmcblk0p5; echo PARTNAME=persistent > fake/mmcblk0p5/uevent
[ "$(chroot . /bin/busybox env UX_SYSFS=/fake ash -c 'boot_hook_add() { :; }; . /lib/preinit/75_ux_settings; ux_persistent_partition')" = /dev/mmcblk0p5 ] && echo "ok   finds the persistent partition"
mkdir -p overlay/upper; echo mine > overlay/upper/f; mkdir -p overlay/nss/upper overlay/nss/upper.old overlay/nss/work; echo new > overlay/nss/upper/f; echo older > overlay/nss/upper.old/f; touch overlay/nss/reset overlay/other
chroot . /bin/busybox ash -c 'boot_hook_add() { :; }; . /lib/preinit/75_ux_settings; ux_apply_reset'
[ "$(cat overlay/nss/upper.old/f) $(cat overlay/upper/f)" = "new mine" ] && [ ! -e overlay/nss/upper ] && [ ! -e overlay/nss/reset ] && [ -e overlay/other ] && echo "ok   reset keeps one old copy"
chroot . /usr/bin/ucode -c -o /tmp/y.uc /usr/sbin/ux-travel-probe && echo "ok   travel probe compiles"
cp /b/openwrt.itb tmp/i; head -c 9000000 tmp/i > tmp/short; chroot . /usr/sbin/ux-boot check /tmp/i | grep -q '^version=20' && chroot . /usr/sbin/ux-boot check /tmp/short | grep -q '^error=' && echo "ok   image check accepts ours, refuses a cut one"; rm tmp/i tmp/short
sed 's/^return {/let api = {/' usr/share/rpcd/ucode/ux-travel.uc > tmp/t.uc; cat /w/test/vpn.uc >> tmp/t.uc
for f in network firewall ux-travel; do : > etc/config/$f; done; chroot . /bin/busybox ash -c 'for c in "network.ux_vpn=interface" "network.ux_vpn.private_key=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=" "network.ux_vpn_peer=wireguard_ux_vpn" "network.ux_vpn_peer.public_key=BAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=" "network.ux_vpn_peer.endpoint_host=192.0.2.1" "network.ux_vpn_peer.endpoint_port=51820" "network.ux_vpn_peer.persistent_keepalive=25" "network.ux_vpn.disabled=0" "firewall.ux_lan_vpn=forwarding" "firewall.ux_lan_wan=forwarding"; do uci set "$c"; done; uci add_list network.ux_vpn.addresses=10.8.0.2/24; uci add_list network.ux_vpn_peer.allowed_ips=0.0.0.0/0; uci add_list network.ux_vpn_peer.allowed_ips=::/0; uci commit; sh /etc/uci-defaults/96-ux-vpn-profiles'
chroot . /usr/bin/ucode /tmp/t.uc
chroot . /usr/bin/ucode -c -o /tmp/x.uc /usr/share/rpcd/ucode/ux-travel.uc && echo "ok   travel backend compiles"
python3 -m json.tool usr/share/rpcd/acl.d/ux-travel.json >/dev/null && echo "ok   travel permissions parse"
lan() { printf "config interface 'lan'\n\toption proto 'static'\n\tlist ipaddr '$1'\n" > etc/config/network; mkdir -p tmp/.uci var/lock tmp/lock; chroot . /bin/busybox ash /etc/uci-defaults/97-ux-lan; chroot . /sbin/uci -q get network.lan.ipaddr; }
[ "$(lan 192.168.1.1/24) $(lan 192.168.77.1/24)" = "10.213.87.1/24 192.168.77.1/24" ] && echo "ok   default address changed, a chosen one kept"
[ -x etc/rc.d/S50uhttpd ] && echo "ok   web server enabled"
mkdir -p dev proc; [ -e dev/null ] || mknod -m 666 dev/null c 1 3; [ -e dev/urandom ] || mknod -m 444 dev/urandom c 1 9
mkdir -p tmp/run var/run 2>/dev/null || true
chroot . /usr/sbin/uhttpd -f -h /www -p 127.0.0.1:8080 & sleep 2
python3 -c "import urllib.request as u; b=u.urlopen('http://127.0.0.1:8080/',timeout=5).read(); assert b'ux.travel' in b and b'cgi-bin/luci' in b; u.urlopen('http://127.0.0.1:8080/luci-static/resources/luci.js',timeout=5).read(); print('ok   web server serves LuCI')"
kill %1
IN
