#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# KUAL action: Install or update VeraDroid Mini (online or offline).
trap '' PIPE
PATH=/usr/bin:/bin:/usr/sbin:/sbin:$PATH
export PATH

VD=/mnt/base-us/veradroid-mini
DOC=/mnt/us/documents
BS_URL=${MINI_BOOTSTRAP_URL:-https://veradroid.wenjin.jp/static/bootstrap-mini.sh}

lipc-set-prop com.lab126.powerd preventScreenSaver 1 2>/dev/null || true
trap 'lipc-set-prop com.lab126.powerd preventScreenSaver 0 2>/dev/null || true' EXIT

EXT_DIR=$(cd "$(dirname "$0")" && pwd)
if [ -f "$EXT_DIR/bootstrap-mini.sh" ]; then
    cp -f "$EXT_DIR/bootstrap-mini.sh" /tmp/vd-bootstrap-mini.sh 2>/dev/null \
        && chmod 755 /tmp/vd-bootstrap-mini.sh 2>/dev/null \
        && export MINI_FORCE_OFFLINE=1 \
        && exec sh /tmp/vd-bootstrap-mini.sh
fi
if [ -f "$DOC/VeraDroid-Mini-Install.sh" ]; then
    exec sh "$DOC/VeraDroid-Mini-Install.sh"
fi
if [ -f "$DOC/bootstrap-mini.sh" ]; then
    exec sh "$DOC/bootstrap-mini.sh"
fi
if [ -f "/mnt/base-us/documents/bootstrap-mini.sh" ]; then
    exec sh "/mnt/base-us/documents/bootstrap-mini.sh"
fi

mkdir -p "$VD/logs" "$VD/tmp" 2>/dev/null || true
B="$VD/tmp/bootstrap-mini.sh"
if command -v eips >/dev/null 2>&1; then
    eips -c >/dev/null 2>&1 || true
    eips 1 4 "Downloading VeraDroid Mini installer..." >/dev/null 2>&1 || true
fi

_ok=0
for _tls in "" "-k"; do
    if curl -fsSL $_tls --speed-time 25 --speed-limit 2048 --retry 2 --connect-timeout 20 --max-time 120 "$BS_URL" -o "$B.part" && [ -s "$B.part" ] && sh -n "$B.part"; then
        _ok=1
        break
    fi
done

if [ "$_ok" = 1 ]; then
    mv -f "$B.part" "$B"
    chmod 755 "$B"
    exec sh "$B"
fi

rm -f "$B.part"
if command -v eips >/dev/null 2>&1; then
    eips -c >/dev/null 2>&1 || true
    eips 1 4 "Failed to download bootstrap-mini.sh. Check Wi-Fi or use offline package." >/dev/null 2>&1 || true
fi
sleep 8
exit 1
