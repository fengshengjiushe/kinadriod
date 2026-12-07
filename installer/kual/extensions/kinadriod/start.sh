#!/bin/sh
trap '' PIPE
PATH=/usr/bin:/bin:/usr/sbin:/sbin:$PATH
export PATH
VD=/mnt/base-us/kinadriod
if [ ! -f "$VD/boot/veradroid.sh" ]; then
    command -v eips >/dev/null 2>&1 && { eips -c >/dev/null 2>&1; eips 1 4 "kinadriod not found in /mnt/us/kinadriod" >/dev/null 2>&1; }
    sleep 5
    exit 1
fi
export VD
exec sh "$VD/boot/veradroid.sh" >/dev/null 2>&1 </dev/null