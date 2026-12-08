#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Name: kinadriod 一键升级迁移
# Author: kinadriod
# DontUseFBInk
# One-tap migration: merges upstream veradroid-mini runtime (bin/kmod/sys.img/system.sqsh) into single kinadriod/ folder.

kin_migrate_main() {
PATH=/usr/bin:/bin:/usr/sbin:/sbin:$PATH
export PATH

US=/mnt/base-us
[ -d "$US" ] || US=/mnt/us
OLD=$US/veradroid-mini
NEW=$US/kinadriod
OLD_IMG=$US/veradroid-mini-sys.img
NEW_IMG=$NEW/kinadriod-sys.img

say() {
    if command -v eips >/dev/null 2>&1; then
        eips -c >/dev/null 2>&1 || true
        eips 2 8 "$1" >/dev/null 2>&1 || true
        [ -n "${2:-}" ] && eips 2 10 "$2" >/dev/null 2>&1 || true
        [ -n "${3:-}" ] && eips 2 12 "$3" >/dev/null 2>&1 || true
    fi
}

say "kinadriod v1.2.2" "Migrating runtime files..." "Please wait..."

# Stop any running instance first
[ -f "$OLD/boot/stop.sh" ] && sh "$OLD/boot/stop.sh" >/dev/null 2>&1 || true
[ -f "$NEW/boot/stop.sh" ] && sh "$NEW/boot/stop.sh" >/dev/null 2>&1 || true

mkdir -p "$NEW/apks" "$NEW/fonts" "$NEW/screensaver" "$NEW/logs" "$NEW/state" "$NEW/tmp" 2>/dev/null || true

# Copy/move upstream binaries, kernel modules, and metadata without overwriting kinadriod's boot/models/apps/entries
if [ -d "$OLD" ]; then
    for _sub in bin kmod user0 state logs; do
        if [ -d "$OLD/$_sub" ]; then
            mkdir -p "$NEW/$_sub" 2>/dev/null || true
            for _item in "$OLD/$_sub"/*; do
                [ -e "$_item" ] || continue
                _bn=${_item##*/}
                # Never overwrite kinadriod's rebuilt MiniStub.apk
                [ "$_sub" = bin ] && [ "$_bn" = MiniStub.apk ] && continue
                [ -e "$NEW/$_sub/$_bn" ] || mv -f "$_item" "$NEW/$_sub/$_bn" 2>/dev/null || cp -rf "$_item" "$NEW/$_sub/$_bn" 2>/dev/null || true
            done
        fi
    done
    for _meta in build kmod.id kmod.sets manifest.json user0.xml version system.sqsh libandroid_runtime.so; do
        [ -f "$OLD/$_meta" ] && [ ! -f "$NEW/$_meta" ] && mv -f "$OLD/$_meta" "$NEW/$_meta" 2>/dev/null || true
    done
    # Migrate any user fonts / screensavers / apks from old folders
    for _f in "$OLD/fonts"/*; do
        [ -f "$_f" ] && mv -f "$_f" "$NEW/fonts/" 2>/dev/null || true
    done
    for _f in "$OLD/screensaver"/*; do
        [ -f "$_f" ] && mv -f "$_f" "$NEW/screensaver/" 2>/dev/null || true
    done
    rm -rf "$OLD" 2>/dev/null || true
fi

if [ -d "$US/veradroid-mini-apks" ]; then
    for _f in "$US/veradroid-mini-apks"/*.apk; do
        [ -f "$_f" ] && mv -f "$_f" "$NEW/apks/" 2>/dev/null || true
    done
    rm -rf "$US/veradroid-mini-apks" 2>/dev/null || true
fi

# Move system image into kinadriod/kinadriod-sys.img
if [ -f "$OLD_IMG" ] && [ ! -f "$NEW_IMG" ]; then
    mv -f "$OLD_IMG" "$NEW_IMG" 2>/dev/null || true
fi

# Ensure MiniStub.apk is present in both apps/ and bin/
[ -f "$NEW/apps/MiniStub.apk" ] && cp -f "$NEW/apps/MiniStub.apk" "$NEW/bin/MiniStub.apk" 2>/dev/null || true

# Ensure kinadriod bookshelf launcher exists FIRST before removing old launchers
if [ -f "$NEW/entries/kinadriod.sh" ]; then
    cp -f "$NEW/entries/kinadriod.sh" /mnt/us/documents/kinadriod.sh 2>/dev/null || true
    chmod 755 /mnt/us/documents/kinadriod.sh 2>/dev/null || true
fi

# Clean old launchers & KUAL extension
rm -f /mnt/us/documents/VeraDroid-Mini.sh /mnt/base-us/documents/VeraDroid-Mini.sh 2>/dev/null || true
rm -rf /mnt/us/documents/VeraDroid-Mini.sh.sdr /mnt/base-us/documents/VeraDroid-Mini.sh.sdr /mnt/us/extensions/VeraDroid-Mini /mnt/base-us/extensions/VeraDroid-Mini 2>/dev/null || true

if [ -f "$NEW_IMG" ] && [ -x "$NEW/bin/veradroid-epd" ]; then
    say "kinadriod v1.2.2 ready!" "Tap 'kinadriod' in your library." "Migration script cleaned up."
    # Safe to delete self now because kin_migrate_main() is already parsed into RAM
    rm -f "$0" /mnt/us/documents/kinadriod-Migrate.sh /mnt/base-us/documents/kinadriod-Migrate.sh 2>/dev/null || true
    rm -rf /mnt/us/documents/kinadriod-Migrate.sh.sdr /mnt/base-us/documents/kinadriod-Migrate.sh.sdr 2>/dev/null || true
else
    say "Base package missing!" "Please use standalone kinadriod zip" "for your Kindle model."
fi
sleep 4
return 0
}

kin_migrate_main "$@"
exit $?
