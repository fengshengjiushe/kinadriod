#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# KUAL action: Uninstall VeraDroid Mini (100% isolated from full VeraDroid).
trap '' PIPE
PATH=/usr/bin:/bin:/usr/sbin:/sbin:$PATH
export PATH

VD=/mnt/base-us/veradroid-mini
DOC=/mnt/us/documents

for _cand in "$DOC/VeraDroid-Mini-Uninstall.sh" "/mnt/base-us/documents/VeraDroid-Mini-Uninstall.sh" "$VD/entries/VeraDroid-Mini-Uninstall.sh"; do
    if [ -f "$_cand" ]; then
        exec sh "$_cand"
    fi
done

if [ -f "$VD/boot/uninstall.sh" ]; then
    cp "$VD/boot/uninstall.sh" /tmp/veradroid-mini-uninstall.sh 2>/dev/null || true
    cd / && VD_PURGE=1 sh /tmp/veradroid-mini-uninstall.sh </dev/null >/dev/null 2>&1 || true
    rm -f /tmp/veradroid-mini-uninstall.sh
    if command -v eips >/dev/null 2>&1; then
        eips -c >/dev/null 2>&1 || true
        eips 1 4 "VeraDroid Mini uninstalled." >/dev/null 2>&1 || true
    fi
    sleep 5
    exit 0
fi

if command -v eips >/dev/null 2>&1; then
    eips -c >/dev/null 2>&1 || true
    eips 1 4 "VeraDroid Mini is already uninstalled." >/dev/null 2>&1 || true
fi
sleep 5
exit 0
