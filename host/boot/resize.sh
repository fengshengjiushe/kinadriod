#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Safe, lossless offline Android system image resizer (+500M / -500M) for kinadriod.
# Supports both fast resize2fs in-place grow/shrink AND universal copy-rebuild fallback.
# Always preserves original kinadriod-sys.img if any preflight or copy check fails.

TARGET_MB=${1:-}
VD=${VD:-/mnt/base-us/kinadriod}
. "$VD/boot/lib/common.sh"
for _m in settings squashfs framework; do
    . "$VD/boot/lib/$_m.sh"
done
settings_load

mkdir -p "$VD/logs" 2>/dev/null || true
LOG_RS="$VD/logs/resize.log"
: > "$LOG_RS" 2>/dev/null || LOG_RS=/tmp/kinadriod-resize.log
exec >>"$LOG_RS" 2>&1
echo "=== $(date) resize request target=${TARGET_MB}MB ==="

rs_say() {
    echo "[resize $(date +%H:%M:%S)] ($2%) $1"
    splash_progress "$1" "${2:-50}" "${3:-0}" 2>/dev/null || true
}

rs_finish_restart() {
    vd_timeout 5 lipc-set-prop com.lab126.powerd preventScreenSaver 0 2>/dev/null || true
    sync 2>/dev/null || true
    rm -f /tmp/kinadriod-resize.sh 2>/dev/null || true
    exec sh "$VD/boot/veradroid.sh" </dev/null >/dev/null 2>&1
}

rs_abort_restart() {
    echo "[resize] ABORT: $1"
    rs_say "空间调整已取消：$1" 100 1
    sleep 4
    rs_finish_restart
}

bytes_to_mb() {
    awk -v b="${1:-0}" 'BEGIN{printf "%d", b / 1048576}'
}
mb_to_bytes() {
    awk -v m="${1:-0}" 'BEGIN{printf "%.0f", m * 1048576}'
}

case "$TARGET_MB" in
    ''|*[!0-9]*) rs_abort_restart "目标容量无效" ;;
esac
[ "$TARGET_MB" -ge 700 ] && [ "$TARGET_MB" -le 16384 ] || rs_abort_restart "目标容量超出允许范围 (700-16384MB)"
[ -f "$SYSTEM_IMG" ] || rs_abort_restart "找不到系统镜像文件"

CUR_BYTES=$(wc -c < "$SYSTEM_IMG" 2>/dev/null | tr -d ' ' || echo 0)
CUR_MB=$(bytes_to_mb "$CUR_BYTES")
USED_MB=$(df -Pk "$SYS" 2>/dev/null | awk 'NR==2{print int($3/1024); exit}')
HOST_FREE_MB=$(df -Pk /mnt/base-us 2>/dev/null | awk 'NR==2{print int($4/1024); exit}')
echo "[resize] cur=${CUR_MB}MB (${CUR_BYTES}B) used=${USED_MB}MB target=${TARGET_MB}MB host_free=${HOST_FREE_MB}MB"

[ "${CUR_MB:-0}" -gt 0 ] || rs_abort_restart "无法读取当前镜像大小"
[ "$TARGET_MB" -ne "$CUR_MB" ] || rs_finish_restart

if [ "$TARGET_MB" -gt "$CUR_MB" ]; then
    DELTA_MB=$((TARGET_MB - CUR_MB))
    NEED_FREE=$((DELTA_MB + 200))
    [ "${HOST_FREE_MB:-0}" -ge "$NEED_FREE" ] || rs_abort_restart "Kindle 剩余空间不足（需 ${NEED_FREE}MB，当前 ${HOST_FREE_MB}MB）"
else
    MIN_SAFE=$(( ${USED_MB:-0} + 180 ))
    [ "$MIN_SAFE" -lt 700 ] && MIN_SAFE=700
    [ "$TARGET_MB" -ge "$MIN_SAFE" ] || rs_abort_restart "目标小于已用空间安全下限 (${MIN_SAFE}MB)"
fi

vd_timeout 5 lipc-set-prop com.lab126.powerd preventScreenSaver 1 2>/dev/null || true
touch "$W/restarting" 2>/dev/null || true

# Stop Android + veradroid-epd FIRST, then clear screen via fbink so desktop NEVER covers progress!
echo "[resize] stopping container..."
sh "$VD/boot/stop.sh" >>"$LOG_RS" 2>&1 || true
rs_say "正在调整安卓空间 (${CUR_MB}MB → ${TARGET_MB}MB)..." 12 1

sys_holders_kill 2>/dev/null || true
type sqsh_umount >/dev/null 2>&1 && sqsh_umount 2>/dev/null || true
storage_umount 2>/dev/null || true

_w=0
while grep -q " $SYS " /proc/mounts 2>/dev/null || [ -n "$(img_loops)" ]; do
    echo "[resize] waiting unmount try=$_w mounts=$(grep " $SYS " /proc/mounts 2>/dev/null) loops=$(img_loops)"
    sys_holders_kill 2>/dev/null || true
    storage_umount 2>/dev/null || true
    _w=$((_w + 1))
    [ $_w -ge 6 ] && rs_abort_restart "镜像仍被占用，请重启 Kindle 后重试"
    sleep 1
done

R2FS=""
E2FS=""
for _c in "$VD/bin/resize2fs" /sbin/resize2fs /usr/sbin/resize2fs "$(command -v resize2fs 2>/dev/null || true)"; do
    [ -n "$_c" ] && [ -x "$_c" ] && { R2FS=$_c; break; }
done
for _c in "$VD/bin/e2fsck" /sbin/e2fsck /usr/sbin/e2fsck "$(command -v e2fsck 2>/dev/null || true)"; do
    [ -n "$_c" ] && [ -x "$_c" ] && { E2FS=$_c; break; }
done
echo "[resize] tools: r2fs=${R2FS:-none} e2fs=${E2FS:-none} truncate=$(command -v truncate 2>/dev/null || echo none)"

NICE_CMD=""
command -v nice >/dev/null 2>&1 && NICE_CMD="nice -n 19"

copy_rebuild() {
    _cr_target=$1
    _cr_free=$(df -Pk /mnt/base-us 2>/dev/null | awk 'NR==2{print int($4/1024); exit}')
    if [ "${_cr_free:-0}" -lt $((_cr_target + 180)) ]; then
        echo "[resize] copy_rebuild needs $((_cr_target + 180))MB free, have ${_cr_free}MB"
        return 1
    fi
    case "$(uname -r)" in 3.*) _fs=ext3 ;; *) _fs=ext4 ;; esac
    _new="$SYSTEM_IMG.new"
    _m_old=/tmp/kin-rs-old
    _m_new=/tmp/kin-rs-new
    rm -f "$_new" 2>/dev/null || true
    mkdir -p "$_m_old" "$_m_new" 2>/dev/null || return 1

    rs_say "正在重建安卓空间 (${_cr_target}MB，请勿断电)..." 20 1
    _cur=0
    while [ "$_cur" -lt "$_cr_target" ]; do
        _n=$((_cr_target - _cur)); [ "$_n" -le 8 ] || _n=8
        $NICE_CMD dd if=/dev/zero of="$_new" bs=1048576 seek="$_cur" count="$_n" conv=notrunc 2>/dev/null || { rm -f "$_new"; return 1; }
        _cur=$((_cur + _n))
        _pct=$((20 + _cur * 35 / _cr_target))
        [ $((_cur % 64)) -eq 0 ] && { sync 2>/dev/null || true; rs_say "正在重建安卓空间 (${_cr_target}MB，请勿断电)..." "$_pct" 0; }
    done
    sync 2>/dev/null || true

    rs_say "正在格式化新空间 ($_fs)..." 60 1
    if [ "$_fs" = ext3 ]; then
        $NICE_CMD mkfs.ext3 -F "$_new" >>"$LOG_RS" 2>&1 || { rm -f "$_new"; return 1; }
    else
        $NICE_CMD mkfs.ext4 -F -O ^metadata_csum "$_new" >>"$LOG_RS" 2>&1 \
            || $NICE_CMD mkfs.ext4 -F "$_new" >>"$LOG_RS" 2>&1 \
            || { rm -f "$_new"; return 1; }
    fi

    _ok=0
    _lo_old=""
    _lo_new=""
    for _d in /dev/loop/[0-9]* /dev/loop[0-9]*; do
        [ -b "$_d" ] || continue
        losetup "$_d" >/dev/null 2>&1 && continue
        if [ -z "$_lo_old" ]; then
            losetup "$_d" "$SYSTEM_IMG" 2>/dev/null && _lo_old="$_d"
        elif [ -z "$_lo_new" ]; then
            losetup "$_d" "$_new" 2>/dev/null && { _lo_new="$_d"; break; }
        fi
    done
    if [ -n "$_lo_old" ] && [ -n "$_lo_new" ]; then
        if mount -t "$_fs" -o ro "$_lo_old" "$_m_old" 2>/dev/null || mount -o ro "$_lo_old" "$_m_old" 2>/dev/null; then
            if mount -t "$_fs" "$_lo_new" "$_m_new" 2>/dev/null; then
                rs_say "正在无损迁移应用与数据，请勿断电..." 75 1
                if $NICE_CMD cp -a "$_m_old/." "$_m_new/" >>"$LOG_RS" 2>&1; then
                    sync 2>/dev/null || true
                    _ok=1
                fi
                umount "$_m_new" 2>/dev/null || umount -l "$_m_new" 2>/dev/null || true
            fi
            umount "$_m_old" 2>/dev/null || umount -l "$_m_old" 2>/dev/null || true
        fi
    fi
    [ -n "$_lo_new" ] && losetup -d "$_lo_new" 2>/dev/null || true
    [ -n "$_lo_old" ] && losetup -d "$_lo_old" 2>/dev/null || true
    for _l in $(img_loops); do losetup -d "$(loop_dev "$_l")" 2>/dev/null || true; done
    rmdir "$_m_old" "$_m_new" 2>/dev/null || true

    if [ "$_ok" = 1 ]; then
        mv -f "$_new" "$SYSTEM_IMG" && sync 2>/dev/null || true
        return 0
    fi
    rm -f "$_new" 2>/dev/null || true
    return 1
}

RESIZE_OK=0

if [ "$TARGET_MB" -gt "$CUR_MB" ]; then
    # --- GROW ---
    if [ -n "$R2FS" ] && [ -n "$E2FS" ]; then
        _add=$((TARGET_MB - CUR_MB))
        _done=0
        _dd_ok=1
        rs_say "正在扩容安卓空间 (+${_add}MB)，请勿断电..." 25 1
        while [ "$_done" -lt "$_add" ]; do
            _n=$((_add - _done)); [ "$_n" -le 8 ] || _n=8
            if ! $NICE_CMD dd if=/dev/zero bs=1048576 count="$_n" >> "$SYSTEM_IMG" 2>/dev/null; then
                _dd_ok=0; break
            fi
            _done=$((_done + _n))
            _pct=$((25 + _done * 45 / _add))
            [ $((_done % 32)) -eq 0 ] && { sync 2>/dev/null || true; rs_say "正在扩容安卓空间 (+${_add}MB)，请勿断电..." "$_pct" 0; }
        done
        sync 2>/dev/null || true
        if [ "$_dd_ok" = 1 ]; then
            rs_say "正在检查并扩展文件系统..." 80 1
            "$E2FS" -fy "$SYSTEM_IMG" >>"$LOG_RS" 2>&1; _erc=$?
            echo "[resize] e2fsck rc=$_erc"
            if [ "$_erc" -lt 4 ] && "$R2FS" -f "$SYSTEM_IMG" >>"$LOG_RS" 2>&1; then
                sync 2>/dev/null || true
                RESIZE_OK=1
            fi
        fi
    else
        copy_rebuild "$TARGET_MB" && RESIZE_OK=1
    fi
else
    # --- SHRINK ---
    if [ -n "$R2FS" ] && [ -n "$E2FS" ]; then
        rs_say "正在检查文件系统..." 25 1
        "$E2FS" -fy "$SYSTEM_IMG" >>"$LOG_RS" 2>&1; _erc=$?
        echo "[resize] e2fsck rc=$_erc"
        if [ "$_erc" -lt 4 ]; then
            _inner=$((TARGET_MB - 8))
            rs_say "正在压缩文件系统至 ${TARGET_MB}MB，请勿断电..." 50 1
            if "$R2FS" -f "$SYSTEM_IMG" "${_inner}M" >>"$LOG_RS" 2>&1; then
                _want_bytes=$(mb_to_bytes "$TARGET_MB")
                _trunc_ok=0
                if command -v truncate >/dev/null 2>&1; then
                    truncate -s "$_want_bytes" "$SYSTEM_IMG" 2>/dev/null && _trunc_ok=1
                else
                    dd if=/dev/null of="$SYSTEM_IMG" bs=1048576 seek="$TARGET_MB" 2>/dev/null && _trunc_ok=1
                fi
                _got_bytes=$(wc -c < "$SYSTEM_IMG" 2>/dev/null | tr -d ' ' || echo 0)
                if [ "$_trunc_ok" = 1 ] && [ "$_got_bytes" = "$_want_bytes" ]; then
                    rs_say "正在对齐文件系统边界..." 85 1
                    "$R2FS" -f "$SYSTEM_IMG" >>"$LOG_RS" 2>&1 || true
                    "$E2FS" -fy "$SYSTEM_IMG" >>"$LOG_RS" 2>&1 || true
                    sync 2>/dev/null || true
                    RESIZE_OK=1
                else
                    echo "[resize] truncate failed (got=$_got_bytes want=$_want_bytes), restoring fs size"
                    "$R2FS" -f "$SYSTEM_IMG" >>"$LOG_RS" 2>&1 || true
                    copy_rebuild "$TARGET_MB" && RESIZE_OK=1
                fi
            else
                echo "[resize] resize2fs shrink failed, trying copy_rebuild"
                "$R2FS" -f "$SYSTEM_IMG" >>"$LOG_RS" 2>&1 || true
                copy_rebuild "$TARGET_MB" && RESIZE_OK=1
            fi
        fi
    else
        copy_rebuild "$TARGET_MB" && RESIZE_OK=1
    fi
fi

if [ "$RESIZE_OK" = 1 ]; then
    rs_say "安卓空间已调整为 ${TARGET_MB}MB，正在重启..." 100 1
    sleep 1
    rs_finish_restart
else
    rs_abort_restart "扩容失败或剩余空间不足（原数据完好，详见 logs/resize.log）"
fi
