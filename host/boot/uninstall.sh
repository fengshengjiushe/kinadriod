#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Clean uninstaller for kinadriod

kin_uninstall_main() {
VD=/mnt/base-us/kinadriod
SYS=/mnt/base-us/system/kinadriod
SYSTEM_IMG=$VD/kinadriod-sys.img
W=/dev/shm/kinadriod

[ -f "$VD/boot/stop.sh" ] && sh "$VD/boot/stop.sh" >/dev/null 2>&1 || true
rm -f "$SYSTEM_IMG" /mnt/base-us/kinadriod-sys.img /mnt/base-us/veradroid-mini-sys.img \
      /mnt/us/documents/kinadriod.sh /mnt/base-us/documents/kinadriod.sh \
      /mnt/us/documents/kinadriod-Install.sh /mnt/base-us/documents/kinadriod-Install.sh \
      /mnt/us/documents/kinadriod-Migrate.sh /mnt/base-us/documents/kinadriod-Migrate.sh \
      /mnt/us/documents/VeraDroid-Mini.sh /mnt/base-us/documents/VeraDroid-Mini.sh 2>/dev/null || true
rm -rf "$SYS" "$VD" "$W" /mnt/base-us/system/veradroid-mini /dev/shm/veradroid-mini \
       /mnt/us/extensions/kinadriod /mnt/base-us/extensions/kinadriod 2>/dev/null || true
sync 2>/dev/null || true
( cd / && setsid sh -c 'sleep 3; lipc-set-prop com.lab126.scanner doFullScan 1 >/dev/null 2>&1 || true; rm -f /tmp/kinadriod-uninstall.sh 2>/dev/null || true' </dev/null >/dev/null 2>&1 & )
echo "kinadriod removed cleanly."
}

kin_uninstall_main "$@"
exit $?
