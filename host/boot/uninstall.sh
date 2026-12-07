#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Clean uninstaller for VeraDroid Mini Ultra-Slim
VD=/mnt/base-us/veradroid-mini
SYS=/mnt/base-us/system/veradroid-mini
SYSTEM_IMG=/mnt/base-us/veradroid-mini-sys.img
W=/dev/shm/veradroid-mini

[ -f "$VD/boot/stop.sh" ] && sh "$VD/boot/stop.sh" >/dev/null 2>&1 || true
rm -f "$SYSTEM_IMG" /mnt/us/documents/VeraDroid-Mini.sh /mnt/base-us/documents/VeraDroid-Mini.sh
rm -rf "$SYS" "$VD" "$W"
echo "VeraDroid Mini removed cleanly."
