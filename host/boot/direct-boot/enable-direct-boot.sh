#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Enable VeraDroid Mini Direct-Boot (reversible /etc/upstart/veradroid-mini-boot.conf).
# Mounts rootfs rw briefly, installs the upstart job, always remounts ro on exit.
set -eu

PATH=/usr/bin:/bin:/usr/sbin:/sbin:$PATH
export PATH

VD=${VD:-/mnt/base-us/veradroid-mini}
STATE="$VD/state"
SRC="$VD/boot/direct-boot/veradroid-mini-boot.conf"
DST=/etc/upstart/veradroid-mini-boot.conf

[ -f "$SRC" ] || { echo "ERROR: missing $SRC" >&2; exit 1; }
[ -f "$VD/boot/veradroid.sh" ] || { echo "ERROR: missing $VD/boot/veradroid.sh" >&2; exit 1; }

remount_ro() {
    if command -v mntroot >/dev/null 2>&1; then
        mntroot ro >/dev/null 2>&1 || true
    else
        mount -o remount,ro / >/dev/null 2>&1 || true
    fi
}

remount_rw() {
    if command -v mntroot >/dev/null 2>&1; then
        mntroot rw
    else
        mount -o remount,rw /
    fi
}

trap 'remount_ro' EXIT

remount_rw
cp -f "$SRC" "$DST"
chmod 0644 "$DST"
remount_ro
trap - EXIT

mkdir -p "$STATE"
: > "$STATE/direct-boot.on"
printf '0\n' > "$STATE/boot-fail-count"
rm -f "$STATE/boot-kindle-once"
sync 2>/dev/null || true

echo "VeraDroid Mini Direct-Boot enabled ($DST + $STATE/direct-boot.on)."
