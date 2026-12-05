#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# KUAL action: Run VeraDroid Mini diagnostics & repair (and upload logs if online).
trap '' PIPE
PATH=/usr/bin:/bin:/usr/sbin:/sbin:$PATH
export PATH

VD=/mnt/base-us/veradroid-mini
SYS=/mnt/base-us/system/veradroid-mini
SHM=/dev/shm/veradroid-mini
DOC=/mnt/us/documents
REPAIR_URL=${MINI_REPAIR_URL:-https://veradroid.wenjin.jp/static/VeraDroid-Mini-Repair.sh}

for _cand in "$DOC/VeraDroid-Mini-Repair.sh" "/mnt/base-us/documents/VeraDroid-Mini-Repair.sh" "$VD/entries/VeraDroid-Mini-Repair.sh"; do
    if [ -f "$_cand" ]; then
        exec sh "$_cand"
    fi
done

_tmp="/tmp/veradroid-mini-repair.sh"
if command -v curl >/dev/null 2>&1; then
    for _tls in "" "-k"; do
        if curl -fsSL $_tls --speed-time 20 --speed-limit 1024 --connect-timeout 15 --max-time 60 "$REPAIR_URL" -o "$_tmp.part" && [ -s "$_tmp.part" ] && sh -n "$_tmp.part"; then
            mv -f "$_tmp.part" "$_tmp"
            chmod 755 "$_tmp"
            exec sh "$_tmp"
        fi
    done
    rm -f "$_tmp.part"
fi

# Offline inline fallback repair
[ -f "$VD/boot/stop.sh" ] && sh "$VD/boot/stop.sh" >/dev/null 2>&1 || true
rm -rf "$SHM" /tmp/veradroid-mini-stop.pid 2>/dev/null || true
swapoff "$SYS/vdswap.img" 2>/dev/null || true
grep -q " $SYS " /proc/mounts 2>/dev/null && { umount "$SYS" 2>/dev/null || umount -l "$SYS" 2>/dev/null || true; }
mkdir -p "$VD/state" 2>/dev/null || true
echo 0 > "$VD/state/boot-fail-count" 2>/dev/null || true
touch "$VD/state/boot-kindle-once" 2>/dev/null || true
if command -v eips >/dev/null 2>&1; then
    eips -c >/dev/null 2>&1 || true
    eips 1 4 "VeraDroid Mini inline repair done (offline)." >/dev/null 2>&1 || true
fi
sleep 5
exit 0
