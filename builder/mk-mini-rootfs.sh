#!/bin/sh
# Standalone Micro-AOSP rootfs builder for VeraDroid Mini.
# Supports three architecture/binder variants via ARCH_VARIANT:
#   ARCH_VARIANT=a7 (default): Cortex-A53/A7 64-bit binder v8 (pw6) from AOSP kindle product output
#                              -> $OUT_DIR/veradroid-mini-rootfs-a7.tar.gz
#   ARCH_VARIANT=k49:          Cortex-A7/A53 32-bit binder v7 (pw5/kt5/kt6/ks, kernel 4.9) from k49 rootfs
#                              -> $OUT_DIR/veradroid-mini-rootfs-k49.tar.gz
#   ARCH_VARIANT=a9:           Cortex-A9 no-idiv 32-bit binder v7 (legacy PW2/PW3/KV/KO1) from legacy A9 rootfs
#                              -> $OUT_DIR/veradroid-mini-rootfs-a9.tar.gz
#
# Reads sources strictly read-only, stages in /tmp/mini-rootfs-stage.*,
# removes VeraHome + unused system apps/media, installs MiniStub.apk + services-mini.jar,
# trims Zygote preloaded-classes, and outputs to $OUT_DIR.
#
# Usage:
#   ARCH_VARIANT=a7  sh builder/mk-mini-rootfs.sh [aosp_product_dir] [ministub_apk] [out_tar_gz]
#   ARCH_VARIANT=k49 sh builder/mk-mini-rootfs.sh [k49_bundle_or_rootfs_tar] [ministub_apk] [out_tar_gz]
#   ARCH_VARIANT=a9  sh builder/mk-mini-rootfs.sh [legacy_bundle_or_rootfs_tar] [ministub_apk] [out_tar_gz]
set -e

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
ARCH_VARIANT=${ARCH_VARIANT:-a7}
AOSP_DIR="${AOSP_DIR:-./aosp}"
OUT_DIR="${OUT_DIR:-./out}"
RELEASES_DIR="${RELEASES_DIR:-./releases}"
MINISTUB_APK=${2:-$SCRIPT_DIR/../android/MiniStub/MiniStub.apk}

case "$ARCH_VARIANT" in
    a7|pw6)
        OUT=${1:-$AOSP_DIR/out/target/product/kindle}
        if [ "$ARCH_VARIANT" = "pw6" ]; then
            OUT_TAR=${3:-$OUT_DIR/veradroid-mini-rootfs-pw6.tar.gz}
        else
            OUT_TAR=${3:-$OUT_DIR/veradroid-mini-rootfs-a7.tar.gz}
        fi
        ;;
    k49)
        if [ -n "${1:-}" ]; then
            OUT=$1
        elif [ -n "${K49_BASE_TAR:-}" ]; then
            OUT=$K49_BASE_TAR
        else
            OUT=$(ls -t "$RELEASES_DIR"/veradroid-k49-[0-9]*.tar.gz 2>/dev/null \
                | grep -v -e '\.parts\.tar\.gz$' -e '\.patch\.tar\.gz$' \
                | head -n 1 || true)
        fi
        OUT_TAR=${3:-$OUT_DIR/veradroid-mini-rootfs-k49.tar.gz}
        ;;
    a9)
        if [ -n "${1:-}" ]; then
            OUT=$1
        elif [ -n "${LEGACY_BASE_TAR:-}" ]; then
            OUT=$LEGACY_BASE_TAR
        else
            OUT=$(ls -t "$RELEASES_DIR"/veradroid-legacy-[0-9]*.tar.gz 2>/dev/null \
                | grep -v -e '\.parts\.tar\.gz$' -e '\.patch\.tar\.gz$' \
                | head -n 1 || true)
        fi
        OUT_TAR=${3:-$OUT_DIR/veradroid-mini-rootfs-a9.tar.gz}
        ;;
    *)
        echo "ERROR: unsupported ARCH_VARIANT='$ARCH_VARIANT' (expected 'a7', 'pw6', 'k49', or 'a9')" >&2
        exit 1
        ;;
esac

if [ ! -f "$MINISTUB_APK" ]; then
    echo "ERROR: MiniStub.apk not found at $MINISTUB_APK (run android/MiniStub/build.sh first)" >&2
    exit 1
fi

STAGE=$(mktemp -d /tmp/mini-rootfs-stage.XXXXXX)
trap 'rm -rf "$STAGE"' EXIT

FULL_TAR=""
if [ -d "$OUT" ]; then
    if [ ! -d "$OUT/root" ] || [ ! -d "$OUT/system" ]; then
        echo "ERROR: AOSP product output missing root/ or system/ under $OUT" >&2
        exit 1
    fi
    # Copy AOSP root/ and system/ read-only into stage
    cp -a "$OUT/root/." "$STAGE/"
    cp -a "$OUT/system/." "$STAGE/system/"
    FULL_TAR="$OUT/veradroid-rootfs.tar.gz"
elif [ -f "$OUT" ]; then
    # Source is either a legacy release bundle (containing */rootfs.tar.gz) or a standalone rootfs tarball
    INNER_ROOTFS=$(tar -tzf "$OUT" | grep -E '(^|/)veradroid-.*rootfs\.tar\.gz$|(^|/)rootfs\.tar\.gz$' | head -n 1 || true)
    if [ -n "$INNER_ROOTFS" ]; then
        echo "[mk-mini-rootfs] Extracting $INNER_ROOTFS from $OUT (ARCH_VARIANT=$ARCH_VARIANT)..."
        tar -xOzf "$OUT" "$INNER_ROOTFS" | tar -xzf - -C "$STAGE"
    else
        echo "[mk-mini-rootfs] Extracting rootfs tarball $OUT (ARCH_VARIANT=$ARCH_VARIANT)..."
        tar -xzf "$OUT" -C "$STAGE"
        FULL_TAR="$OUT"
    fi
else
    echo "ERROR: rootfs source not found: $OUT (ARCH_VARIANT=$ARCH_VARIANT)" >&2
    exit 1
fi

if [ ! -x "$STAGE/init" ] || [ ! -d "$STAGE/system" ]; then
    echo "ERROR: staged rootfs missing init or system/ (source=$OUT)" >&2
    exit 1
fi

# Verify Cortex-A9 no-idiv invariant on /init for a9 variant
if [ "$ARCH_VARIANT" = "a9" ] && command -v readelf >/dev/null 2>&1; then
    if readelf -A "$STAGE/init" | grep -qi 'Allowed in v7-A with integer division extension'; then
        echo "ERROR: ARCH_VARIANT=a9 source $OUT has ARMv7 idiv in /init (SIGILL on Cortex-A9)!" >&2
        readelf -A "$STAGE/init" | grep -E 'Tag_CPU|Tag_DIV' >&2 || true
        exit 1
    fi
    echo "[mk-mini-rootfs] Verified Cortex-A9 no-idiv on /init"
fi

for d in data cache mnt storage sdcard dev proc sys; do
    [ -e "$STAGE/$d" ] || [ -L "$STAGE/$d" ] || mkdir "$STAGE/$d"
done
mkdir -p "$STAGE/storage/emulated/0"

# Supplement modern CA certs if available (do not overwrite existing certs)
CA=${CACERTS_EXTRA:-$AOSP_DIR/cacerts-extra}
if [ -d "$CA" ]; then
    mkdir -p "$STAGE/system/etc/security/cacerts"
    for f in "$CA"/*.[0-9]; do
        [ -f "$f" ] || continue
        b=$(basename "$f")
        [ -e "$STAGE/system/etc/security/cacerts/$b" ] || cp "$f" "$STAGE/system/etc/security/cacerts/$b"
    done
fi

# Remove full VeraHome launcher completely (-6.1 MB on disk, -24.5 MB RAM)
rm -rf "$STAGE/system/priv-app/VeraHome" "$STAGE/system/app/VeraHome"

# Install ultra-lightweight MiniStub.apk
mkdir -p "$STAGE/system/priv-app/MiniStub"
cp -f "$MINISTUB_APK" "$STAGE/system/priv-app/MiniStub/MiniStub.apk"
chmod 755 "$STAGE/system/priv-app/MiniStub"
chmod 644 "$STAGE/system/priv-app/MiniStub/MiniStub.apk"

# Remove unused system apps, providers, Bluetooth, TTS, audio, and CTS shims.
# NOTE: Keep system/priv-app/StatementService (~35 KB, 0 MB RAM) — AOSP
# PackageManagerService requires at least one intent filter verifier at boot.
for _p in \
    system/priv-app/MediaProvider \
    system/priv-app/DownloadProvider \
    system/app/DownloadProviderUi \
    system/priv-app/BackupRestoreConfirmation \
    system/priv-app/CtsShimPrivPrebuilt \
    system/priv-app/ManagedProvisioning \
    system/priv-app/CalendarProvider \
    system/priv-app/SharedStorageBackup \
    system/priv-app/ContactsProvider \
    system/priv-app/TeleService \
    system/priv-app/Telecom \
    system/app/WallpaperBackup \
    system/app/WallpaperCropper \
    system/app/LiveWallpapersPicker \
    system/app/HTMLViewer \
    system/app/CtsShimPrebuilt \
    system/app/Bluetooth \
    system/app/PrintSpooler \
    system/app/PrintRecommendationService \
    system/app/BookmarkProvider \
    system/app/Calendar \
    system/app/Camera2 \
    system/app/Gallery2 \
    system/app/Gallery3D \
    system/app/Music \
    system/app/Browser2 \
    system/app/QuickSearchBox \
    system/app/DeskClock \
    system/app/Email \
    system/app/Exchange2 \
    system/app/Contacts \
    system/app/Dialer \
    system/app/Mms \
    system/app/PicoTts \
    system/app/PhotoTable \
    system/app/BasicDreams \
    system/tts \
    system/lib/hw/bluetooth.default.so \
    system/etc/permissions/android.hardware.bluetooth.xml; do
    rm -rf "$STAGE/$_p"
done

if [ ! -f "$STAGE/system/priv-app/StatementService/StatementService.apk" ]; then
    echo "ERROR: staged rootfs missing system/priv-app/StatementService/StatementService.apk" >&2
    exit 1
fi

# Keep system/usr/hyphen-data/ intact if present (<1.5 MB) to avoid Zygote Hyphenator ENOENT noise

# Remove unused audio assets
rm -rf "$STAGE/system/media/audio"

# Trim xbin (keep su / vdsu / busybox)
if [ -d "$STAGE/system/xbin" ]; then
    for _xb in "$STAGE/system/xbin"/*; do
        [ -e "$_xb" ] || [ -L "$_xb" ] || continue
        case "$(basename "$_xb")" in
            su|vdsu|busybox) ;;
            *) rm -rf "$_xb" ;;
        esac
    done
fi

# Keep base rootfs pre-dexpreopted system/framework/services.jar + oat/arm/services.odex!
# Replacing services.jar without a matching services.odex forces system_server into
# interpreter mode or stalls first boot +60s re-dexopting services.jar on slow eMMC.
# If the base tarball omitted services.odex (e.g. k49 release), dexpreopt services.jar
# directly against the staged rootfs's own boot.art using AOSP host dex2oat.
if [ ! -f "$STAGE/system/framework/oat/arm/services.odex" ] && [ -f "$STAGE/system/framework/services.jar" ] && [ -f "$STAGE/system/framework/arm/boot.art" ] && command -v docker >/dev/null 2>&1; then
    echo "[mk-mini-rootfs] Generating matching oat/arm/services.odex via host dex2oat..."
    mkdir -p "$STAGE/system/framework/oat/arm"
    _isa_var="cortex-a53"
    [ "$ARCH_VARIANT" = "a9" ] && _isa_var="cortex-a9"
    docker run --rm -u 0 \
        -v "$AOSP_DIR:/aosp:ro" \
        -v "$STAGE:/stage" \
        "${DOCKER_IMAGE:-vdaosp:7.1}" \
        /aosp/out/host/linux-x86/bin/dex2oat \
        --runtime-arg -Xms64m --runtime-arg -Xmx512m \
        --runtime-arg -Xnorelocate \
        --boot-image=/stage/system/framework/boot.art \
        --dex-file=/stage/system/framework/services.jar \
        --dex-location=/system/framework/services.jar \
        --oat-file=/stage/system/framework/oat/arm/services.odex \
        --android-root=/stage/system \
        --instruction-set=arm \
        --instruction-set-variant="$_isa_var" \
        --instruction-set-features=default \
        --include-patch-information \
        --no-generate-debug-info \
        --abort-on-hard-verifier-error \
        --no-inline-from=core-oj.jar \
        --compile-pic
    chmod 644 "$STAGE/system/framework/oat/arm/services.odex"
fi
if [ ! -f "$STAGE/system/framework/oat/arm/services.odex" ]; then
    echo "ERROR: staged rootfs missing system/framework/oat/arm/services.odex (source=$OUT)" >&2
    exit 1
fi
echo "[mk-mini-rootfs] Verified pre-dexpreopted services.jar + oat/arm/services.odex ($(wc -c < "$STAGE/system/framework/oat/arm/services.odex" | tr -d ' ') bytes)"

# Trim Zygote preloaded-classes for e-ink reading only
if [ -f "$STAGE/system/etc/preloaded-classes" ] && [ -f "$SCRIPT_DIR/trim-preloaded-classes.py" ] && command -v python3 >/dev/null 2>&1; then
    python3 "$SCRIPT_DIR/trim-preloaded-classes.py" \
        "$STAGE/system/etc/preloaded-classes" \
        "$STAGE/system/etc/preloaded-classes"
    chmod 644 "$STAGE/system/etc/preloaded-classes"
fi

# Patch build.prop for VeraDroid Mini Ultra-Slim (KV 512MB 2-App)
BP="$STAGE/system/build.prop"
if [ -f "$BP" ]; then
    printf '\n# VeraDroid Mini Ultra-Slim\n' >> "$BP"
    for _kv in \
        ro.vd.mini=1 \
        ro.logd.size=16K \
        persist.log.tag=E \
        debug.sf.nobootanimation=1 \
        persist.sys.strictmode.disable=true \
        ro.zygote.disable_gl_preload=true \
        dalvik.vm.usejit=true \
        dalvik.vm.usejitprofiles=false \
        windowsmgr.max_events_per_sec=30; do
        _k=${_kv%%=*}
        grep -q "^${_k}=" "$BP" || printf '%s\n' "$_kv" >> "$BP"
    done
fi

# Pack rootfs tarball with root:root numeric ownership
mkdir -p "$(dirname "$OUT_TAR")"
tar --owner=0 --group=0 --numeric-owner -czf "$OUT_TAR" -C "$STAGE" .

# Print exact size comparison vs full veradroid-rootfs.tar.gz
MINI_BYTES=$(stat -c %s "$OUT_TAR" 2>/dev/null || wc -c < "$OUT_TAR" | tr -d ' ')
echo "=== VeraDroid Mini Rootfs Build Summary ($ARCH_VARIANT) ==="
echo "Output: $OUT_TAR"
awk -v m="$MINI_BYTES" 'BEGIN { printf "Mini rootfs size: %d bytes (%.2f MB)\n", m, m / 1048576 }'
if [ -n "$FULL_TAR" ] && [ -f "$FULL_TAR" ]; then
    FULL_BYTES=$(stat -c %s "$FULL_TAR" 2>/dev/null || wc -c < "$FULL_TAR" | tr -d ' ')
    awk -v m="$MINI_BYTES" -v f="$FULL_BYTES" 'BEGIN {
        diff = f - m;
        pct = (f > 0) ? (diff * 100.0 / f) : 0;
        printf "Full rootfs size: %d bytes (%.2f MB)\n", f, f / 1048576;
        printf "Saved:            %d bytes (%.2f MB, -%.2f%%)\n", diff, diff / 1048576, pct;
    }'
fi
