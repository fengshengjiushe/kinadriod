#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# One-click in-place patcher to upgrade an existing VeraDroid Mini installation on Kindle Voyage (KV)
# to the Ultra-Slim 2-App runtime (keeps existing bin/, kmod/, and veradroid-mini-sys.img intact!).
#
# Usage on Kindle (copy `veradroid-ultraslim-patch/` containing `boot/` and `models/` to /mnt/us/):
#   1. Copy `host/boot`, `host/models`, and this script into `/mnt/us/veradroid-ultraslim-patch/`
#   2. Run via SSH or KUAL/bookshelf: `sh /mnt/us/veradroid-ultraslim-patch/VeraDroid-Mini-UltraSlim-Patch.sh`
set -eu

VD=/mnt/base-us/veradroid-mini
SYS=/mnt/base-us/system/veradroid-mini
SRC_DIR=$(cd "$(dirname "$0")" && pwd)

# Locate boot/ and models/ (supports running from repo root or standalone patch folder)
if [ -d "$SRC_DIR/boot" ] && [ -d "$SRC_DIR/models" ]; then
    PATCH_BOOT="$SRC_DIR/boot"
    PATCH_MODELS="$SRC_DIR/models"
elif [ -d "$SRC_DIR/../host/boot" ] && [ -d "$SRC_DIR/../host/models" ]; then
    PATCH_BOOT="$SRC_DIR/../host/boot"
    PATCH_MODELS="$SRC_DIR/../host/models"
else
    echo "ERROR: cannot find boot/ and models/ alongside this script." >&2
    exit 1
fi

[ -d "$VD" ] || { echo "ERROR: $VD not found. Please install base VeraDroid Mini first." >&2; exit 1; }

echo "[patch] Stopping running VeraDroid Mini (if any)..."
[ -f "$VD/boot/stop.sh" ] && sh "$VD/boot/stop.sh" >/dev/null 2>&1 || true

# Backup old boot/ once so user can always roll back
if [ -d "$VD/boot" ] && [ ! -d "$VD/boot.orig" ]; then
    echo "[patch] Backing up original boot/ -> $VD/boot.orig"
    mv "$VD/boot" "$VD/boot.orig"
else
    rm -rf "$VD/boot"
fi

echo "[patch] Installing Ultra-Slim 2-App boot/ and models/..."
cp -a "$PATCH_BOOT" "$VD/boot"
rm -rf "$VD/models"
cp -a "$PATCH_MODELS" "$VD/models"

# Strip CRLF if copied from Windows, and ensure executable bits
for _f in "$VD/boot/"*.sh "$VD/boot/lib/"*.sh "$VD/boot/"*.conf "$VD/models/"*.conf; do
    [ -f "$_f" ] || continue
    sed -i 's/\r$//' "$_f" 2>/dev/null || true
done
chmod 0755 "$VD/boot/"*.sh
chmod 0644 "$VD/boot/lib/"*.sh "$VD/boot/"*.conf "$VD/models/"*.conf

# Create APK drop-in, custom font, and wallpaper rotation folders on USB root
mkdir -p /mnt/us/veradroid-mini-apks "$VD/fonts" "$VD/screensaver" 2>/dev/null || true

# Reset one-time init marker so Android DB animations & slim flags apply on next boot
if [ -d "$SYS/data" ]; then
    rm -f "$SYS/data/.vd-ultraslim-init" 2>/dev/null || true
fi

echo "[patch] Done! Ultra-Slim 2-App runtime installed to $VD."
echo "[patch] Drop up to 2 ARM32 APKs into /mnt/us/veradroid-mini-apks/ and start VeraDroid-Mini."
