#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Minimal interactive / command shell inside the running Android container
VD=${VD:-$(cd "$(dirname "$0")/.." && pwd)}
. "$VD/boot/lib/common.sh"
P=$(cat "$W/pid" 2>/dev/null)
[ -n "$P" ] && kill -0 "$P" 2>/dev/null || { echo "VeraDroid Mini is not running" >&2; exit 1; }
PREF=$(vd_in) || exit 1
vd_art_stack
if [ $# -eq 0 ]; then
    exec $PREF /system/bin/sh -i
else
    exec $PREF /system/bin/sh -c "export PATH=/system/bin:/system/xbin ANDROID_DATA=/data ANDROID_ROOT=/system; $*"
fi
