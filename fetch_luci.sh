#!/bin/bash
# Install LuCI, WireGuard and the screen's SPI driver into OpenWrt's own root filesystem inside a container (arm64 host only) and save
# just the added files to build/luci.tar. Needs build/initramfs.cpio.
cd "$(dirname "$0")"
docker run --rm -i -v "$PWD/build:/b" ux-tools bash <<'IN'
set -e
mkdir /r; cd /r; cpio -idmu --quiet < /b/initramfs.cpio 2>/dev/null || true
mkdir -p proc dev tmp/run tmp/lock var; cp /etc/resolv.conf tmp/resolv.conf; ln -sf /tmp/resolv.conf etc/resolv.conf 2>/dev/null || true
[ -e dev/null ] || mknod -m 666 dev/null c 1 3; [ -e dev/urandom ] || mknod -m 444 dev/urandom c 1 9
find . -xdev \( -type f -o -type l \) -not -path './proc/*' -not -path './dev/*' -not -path './tmp/*' | sort | xargs -d '\n' md5sum 2>/dev/null | sort > /tmp/before
ok=; for i in 1 2 3 4 5 6; do chroot . /usr/bin/env IPKG_INSTROOT= apk --no-interactive --timeout 30 --update-cache add luci kmod-wireguard luci-proto-wireguard > /tmp/apk.log 2>&1 && ok=1 && break; tail -3 /tmp/apk.log; sleep 3; done
[ -n "$ok" ] || { echo "LuCI install failed"; tail -20 /tmp/apk.log; exit 1; }
find . -xdev \( -type f -o -type l \) -not -path './proc/*' -not -path './dev/*' -not -path './tmp/*' -not -path './etc/resolv.conf' | sort | xargs -d '\n' md5sum 2>/dev/null | sort > /tmp/after
comm -13 /tmp/before /tmp/after | cut -c35- > /tmp/new
tar -cf /b/luci.tar --numeric-owner -T /tmp/new
tail -3 /tmp/apk.log; wc -l < /tmp/new; ls -l /b/luci.tar; grep -vE '/www/|/luci|lib/apk' /tmp/new | head -60
IN
