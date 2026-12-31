#!/bin/bash
# On the UX: the travel page's backend must not use up ubusd's 1024 files. A page left open polls for hours.
ssh -o BatchMode=yes -o ConnectTimeout=8 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR root@"${UX_LAN:-10.213.87.1}" 'sh -s' <<'IN'
files() { ls "/proc/$(pidof ubusd)/fd" | wc -l; }
before=$(files)
for i in $(seq 200); do for m in status devices; do ubus -t 5 call ux.travel $m >/dev/null || { echo "FAIL $m, round $i"; exit 1; }; done; done
after=$(files); [ $((after - before)) -lt 10 ] && echo "ok   files $before -> $after after 400 calls" || { echo "FAIL files $before -> $after"; exit 1; }
IN
