#!/bin/sh
trap '' PIPE
PATH=/usr/bin:/bin:/usr/sbin:/sbin:$PATH
export PATH
VD=/mnt/base-us/kinadriod
if [ -f "$VD/boot/uninstall.sh" ]; then
    cp "$VD/boot/uninstall.sh" /tmp/kinadriod-uninstall.sh 2>/dev/null || true
    cd / && sh /tmp/kinadriod-uninstall.sh </dev/null >/dev/null 2>&1 || true
    rm -f /tmp/kinadriod-uninstall.sh
fi
exit 0