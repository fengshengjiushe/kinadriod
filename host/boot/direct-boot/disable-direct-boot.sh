#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Disable VeraDroid Mini Direct-Boot and cleanly remove /etc/upstart/veradroid-mini-boot.conf.
# Safe to call repeatedly and from VeraDroid-Mini-Uninstall.sh.
set -eu

PATH=/usr/bin:/bin:/usr/sbin:/sbin:$PATH
export PATH

VD=${VD:-/mnt/base-us/veradroid-mini}
STATE="$VD/state"
W=/dev/shm/veradroid-mini
DST=/etc/upstart/veradroid-mini-boot.conf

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

rm -f "$STATE/direct-boot.on" "$STATE/boot-fail-count" "$STATE/boot-kindle-once" "$W/direct-boot.active" 2>/dev/null || true

if [ -f "$DST" ]; then
    trap 'remount_ro' EXIT
    remount_rw
    rm -f "$DST"
    remount_ro
    trap - EXIT
fi

sync 2>/dev/null || true
echo "VeraDroid Mini Direct-Boot disabled."
