#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Clean uninstaller for kinadriod
VD=/mnt/base-us/kinadriod
SYS=/mnt/base-us/system/kinadriod
SYSTEM_IMG=$VD/kinadriod-sys.img
W=/dev/shm/kinadriod

[ -f "$VD/boot/stop.sh" ] && sh "$VD/boot/stop.sh" >/dev/null 2>&1 || true
rm -f "$SYSTEM_IMG" /mnt/base-us/kinadriod-sys.img /mnt/base-us/veradroid-mini-sys.img \
      /mnt/us/documents/kinadriod.sh /mnt/base-us/documents/kinadriod.sh \
      /mnt/us/documents/VeraDroid-Mini.sh /mnt/base-us/documents/VeraDroid-Mini.sh
rm -rf "$SYS" "$VD" "$W" /mnt/base-us/system/veradroid-mini /dev/shm/veradroid-mini
echo "kinadriod removed cleanly."
