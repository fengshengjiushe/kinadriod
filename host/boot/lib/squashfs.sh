# SPDX-License-Identifier: GPL-3.0-or-later
# Read-only SquashFS /system mount + writable single-file bind-mount overlays for kinadriod (k49/pw6).
# Zero overhead on legacy (3.0/4.1 ext3/ext4): if system.sqsh is absent, silently no-ops.

prop_sed_inplace() {
    _psi_tmp="$W/prop.sed.$$"
    sed "$1" "$2" > "$_psi_tmp" 2>/dev/null && cat "$_psi_tmp" > "$2" 2>/dev/null
    _psi_rc=$?
    rm -f "$_psi_tmp"
    return $_psi_rc
}

sqsh_find_image() {
    for _sq in "$SYS/system.sqsh" "$VD/system.sqsh"; do
        [ -f "$_sq" ] && { echo "$_sq"; return 0; }
    done
    return 1
}

sqsh_active() {
    [ -f "$W/sqsh.mounted" ] && grep -q " $R/system squashfs " /proc/mounts 2>/dev/null
}

sqsh_find_loop() {
    _sfl_img=$1
    for _sfl_bf in /sys/block/loop*/loop/backing_file; do
        [ -r "$_sfl_bf" ] || continue
        _sfl_cur=
        read -r _sfl_cur < "$_sfl_bf" 2>/dev/null || continue
        [ "$_sfl_cur" = "$_sfl_img" ] || continue
        _sfl_n=${_sfl_bf#/sys/block/loop}; _sfl_n=${_sfl_n%%/loop/backing_file}
        for _sfl_dev in "/dev/loop/$_sfl_n" "/dev/loop$_sfl_n"; do
            [ -b "$_sfl_dev" ] && { echo "$_sfl_dev"; return 0; }
        done
    done
    return 1
}

sqsh_loop_mount() {
    _slm_img=$1; _slm_dst=$2
    _slm_dev=
    [ -r "$W/sqsh.loop" ] && read -r _slm_dev < "$W/sqsh.loop" 2>/dev/null || true
    if [ -n "$_slm_dev" ] && [ -b "$_slm_dev" ]; then
        if mount -t squashfs -o ro "$_slm_dev" "$_slm_dst" 2>/dev/null; then
            return 0
        fi
    fi
    _slm_dev=$(sqsh_find_loop "$_slm_img" 2>/dev/null || true)
    if [ -n "$_slm_dev" ] && [ -b "$_slm_dev" ]; then
        if mount -t squashfs -o ro "$_slm_dev" "$_slm_dst" 2>/dev/null; then
            printf '%s\n' "$_slm_dev" > "$W/sqsh.loop" 2>/dev/null || true
            return 0
        fi
    fi
    if mount -t squashfs -o ro,loop "$_slm_img" "$_slm_dst" 2>/dev/null; then
        _slm_dev=$(sqsh_find_loop "$_slm_img" 2>/dev/null || true)
        [ -n "$_slm_dev" ] && printf '%s\n' "$_slm_dev" > "$W/sqsh.loop" 2>/dev/null || true
        return 0
    fi
    for _slm_dev in /dev/loop/[0-9]* /dev/loop[0-9]*; do
        [ -b "$_slm_dev" ] || continue
        losetup "$_slm_dev" >/dev/null 2>&1 && continue
        losetup "$_slm_dev" "$_slm_img" 2>/dev/null || continue
        if mount -t squashfs -o ro "$_slm_dev" "$_slm_dst" 2>/dev/null; then
            printf '%s\n' "$_slm_dev" > "$W/sqsh.loop" 2>/dev/null || true
            return 0
        fi
        losetup -d "$_slm_dev" 2>/dev/null || true
    done
    return 1
}

sqsh_mount() {
    _sq_in_ns=0
    [ "${1:-}" = "--in-ns" ] && _sq_in_ns=1
    _sq_img=$(sqsh_find_image) || return 0
    if ! grep -qw squashfs /proc/filesystems 2>/dev/null; then
        [ "$_sq_in_ns" = 1 ] || t "[sqsh] kernel lacks squashfs, using ext4 /system"
        return 0
    fi
    mkdir -p "$R/system" 2>/dev/null || true
    if [ "$_sq_in_ns" = 1 ]; then
        if ! sqsh_loop_mount "$_sq_img" "$R/system"; then
            echo "kinadriod: [sqsh] failed to mount $_sq_img on $R/system inside ns" >&2
            return 1
        fi
    elif ! grep -q " $R/system squashfs " /proc/mounts 2>/dev/null; then
        if ! sqsh_loop_mount "$_sq_img" "$R/system"; then
            t "[sqsh] failed to mount $_sq_img on $R/system, falling back to ext4"
            return 0
        fi
        t "[sqsh] mounted $_sq_img read-only on $R/system ($(cat "$W/sqsh.loop" 2>/dev/null || echo loop))"
    fi
    : > "$W/sqsh.mounted" 2>/dev/null || true

    # Bind-mount writable RAM copy of build.prop so slim.sh / memory.sh work transparently
    if [ -f "$R/system/build.prop" ]; then
        if [ "$_sq_in_ns" = 1 ]; then
            [ -f "$W/build.prop" ] || { cp -f "$R/system/build.prop" "$W/build.prop" 2>/dev/null && chmod 644 "$W/build.prop" 2>/dev/null; }
            [ -f "$W/build.prop" ] && mount --bind "$W/build.prop" "$R/system/build.prop" 2>/dev/null || true
        elif ! grep -q " $R/system/build.prop " /proc/mounts 2>/dev/null; then
            cp -f "$R/system/build.prop" "$W/build.prop" 2>/dev/null \
                && chmod 644 "$W/build.prop" 2>/dev/null \
                && mount --bind "$W/build.prop" "$R/system/build.prop" 2>/dev/null || true
        fi
    fi

    # Bind-mount writable RAM copy of /system/usr/keylayout so page_keys_layout() works over RO SquashFS
    if [ -d "$R/system/usr/keylayout" ]; then
        if [ "$_sq_in_ns" = 1 ]; then
            if [ ! -d "$W/keylayout" ]; then
                mkdir -p "$W/keylayout" 2>/dev/null \
                    && cp -a "$R/system/usr/keylayout"/. "$W/keylayout/" 2>/dev/null || true
            fi
            [ -d "$W/keylayout" ] && mount --bind "$W/keylayout" "$R/system/usr/keylayout" 2>/dev/null || true
        elif ! grep -q " $R/system/usr/keylayout " /proc/mounts 2>/dev/null; then
            mkdir -p "$W/keylayout" 2>/dev/null \
                && cp -a "$R/system/usr/keylayout"/. "$W/keylayout/" 2>/dev/null \
                && mount --bind "$W/keylayout" "$R/system/usr/keylayout" 2>/dev/null || true
        fi
    fi

    # Bind-mount kinadriod flat MiniStub.apk over read-only SquashFS
    _sq_ms=
    for _cand in "$VD/apps/MiniStub.apk" "$VD/bin/MiniStub.apk" "$SYS/apks/MiniStub.apk"; do
        [ -f "$_cand" ] && { _sq_ms=$_cand; break; }
    done
    if [ -n "$_sq_ms" ] && [ -f "$R/system/priv-app/MiniStub/MiniStub.apk" ]; then
        if [ "$_sq_in_ns" = 1 ] || ! grep -q " $R/system/priv-app/MiniStub/MiniStub.apk " /proc/mounts 2>/dev/null; then
            if [ "$_sq_in_ns" != 1 ]; then
                _ms_sig=$(wc -c < "$_sq_ms" 2>/dev/null | tr -d ' ')
                if [ -n "$_ms_sig" ] && [ "$(cat "$SYS/data/.vd-ministub-sz" 2>/dev/null)" != "$_ms_sig" ]; then
                    rm -rf "$SYS/data/dalvik-cache/arm/system@priv-app@MiniStub@"* \
                           "$SYS/data/dalvik-cache/profiles/com.veradroid.mini" 2>/dev/null || true
                    printf '%s\n' "$_ms_sig" > "$SYS/data/.vd-ministub-sz" 2>/dev/null || true
                fi
            fi
            mount --bind "$_sq_ms" "$R/system/priv-app/MiniStub/MiniStub.apk" 2>/dev/null \
                && { [ "$_sq_in_ns" = 1 ] || t "[sqsh] bound kinadriod MiniStub.apk"; } || true
        fi
    fi

    # Bind-mount updated libvdshim.so / hwcomposer.kindle.so over read-only SquashFS if newer
    if [ -f "$VD/bin/libvdshim.so" ] && [ -f "$R/system/lib/libvdshim.so" ] &&
       ! cmp -s "$VD/bin/libvdshim.so" "$R/system/lib/libvdshim.so"; then
        if [ "$_sq_in_ns" = 1 ] || ! grep -q " $R/system/lib/libvdshim.so " /proc/mounts 2>/dev/null; then
            mount --bind "$VD/bin/libvdshim.so" "$R/system/lib/libvdshim.so" 2>/dev/null || true
        fi
    fi
    if [ -f "$VD/bin/hwcomposer.kindle.so" ] && [ -f "$R/system/lib/hw/hwcomposer.kindle.so" ] &&
       ! cmp -s "$VD/bin/hwcomposer.kindle.so" "$R/system/lib/hw/hwcomposer.kindle.so"; then
        if [ "$_sq_in_ns" = 1 ] || ! grep -q " $R/system/lib/hw/hwcomposer.kindle.so " /proc/mounts 2>/dev/null; then
            mount --bind "$VD/bin/hwcomposer.kindle.so" "$R/system/lib/hw/hwcomposer.kindle.so" 2>/dev/null || true
        fi
    fi
    return 0
}

sqsh_umount() {
    for _mp in \
        "$R/system/build.prop" \
        "$R/system/usr/keylayout" \
        "$R/system/priv-app/MiniStub/MiniStub.apk" \
        "$R/system/lib/libvdshim.so" \
        "$R/system/lib/hw/hwcomposer.kindle.so" \
        "$R/system/bin/netd"; do
        grep -q " $_mp " /proc/mounts 2>/dev/null && { umount "$_mp" 2>/dev/null || umount -l "$_mp" 2>/dev/null || true; }
    done
    if grep -q " $R/system squashfs " /proc/mounts 2>/dev/null; then
        umount "$R/system" 2>/dev/null || umount -l "$R/system" 2>/dev/null || true
    fi
    _su_dev=
    [ -r "$W/sqsh.loop" ] && read -r _su_dev < "$W/sqsh.loop" 2>/dev/null || true
    [ -n "$_su_dev" ] && [ -b "$_su_dev" ] && losetup -d "$_su_dev" 2>/dev/null || true
    for _su_bf in /sys/block/loop*/loop/backing_file; do
        [ -r "$_su_bf" ] || continue
        _su_f=
        read -r _su_f < "$_su_bf" 2>/dev/null || continue
        case "$_su_f" in
            *system.sqsh*)
                _su_n=${_su_bf#/sys/block/loop}; _su_n=${_su_n%%/loop/backing_file}
                for _su_d in "/dev/loop/$_su_n" "/dev/loop$_su_n"; do
                    [ -b "$_su_d" ] && losetup -d "$_su_d" 2>/dev/null || true
                done ;;
        esac
    done
    rm -rf "$W/sqsh.mounted" "$W/build.prop" "$W/keylayout" "$W/sqsh.loop" 2>/dev/null || true
    return 0
}
