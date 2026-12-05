#!/bin/sh
# Name: VeraDroid Mini 排障自检
# Author: ajie / wenjin.jp
# DontUseFBInk
#
# Safe, non-destructive diagnostic & repair scriptlet for VeraDroid Mini.
# 100% isolated: NEVER deletes user books, Android data, or full VeraDroid.
{
trap '' PIPE
PATH=/usr/bin:/bin:/usr/sbin:/sbin:$PATH
export PATH

VD=/mnt/base-us/veradroid-mini
SYS=/mnt/base-us/system/veradroid-mini
SYSTEM_IMG=/mnt/base-us/veradroid-mini-sys.img
SHM=/dev/shm/veradroid-mini
US_ROOT=/mnt/us
[ -d "$US_ROOT" ] || US_ROOT=/mnt/base-us
APK_DIR="$US_ROOT/veradroid-mini-apks"
DIAG_FILE="$US_ROOT/veradroid-mini-diag.txt"

screen() {
    eips -c >/dev/null 2>&1 || true
    fb=
    for c in "$VD/bin/fbink" "$(command -v fbink 2>/dev/null || true)" /var/local/kmc/bin/fbink /mnt/us/libkh/bin/fbink; do
        [ -n "$c" ] && [ -x "$c" ] && "$c" -e >/dev/null 2>&1 && { fb=$c; break; }
    done
    ft=
    for c in /usr/java/lib/fonts/STHeitiMedium.ttf /usr/java/lib/fonts/STSongMedium.ttf /usr/java/lib/fonts/MYingHeiSMedium.ttf; do
        [ -f "$c" ] && { ft=$c; break; }
    done
    txt=$(printf '%s\n' "$@")
    if [ -n "$fb" ] && [ -n "$ft" ] && "$fb" -q -c -t regular="$ft",px=24,top=36,left=28,right=28 "$txt" >/dev/null 2>&1; then
        return 0
    fi
    r=1
    for l in "$@"; do
        eips 1 "$r" "$l" >/dev/null 2>&1 || true
        r=$((r + 2))
    done
}

screen "VeraDroid Mini 排障自检运行中..." \
    "正在安全停止残留容器、清理锁并收集诊断信息，请稍候..." \
    "Running VeraDroid Mini diagnostics & repair..."

# Capture logs BEFORE stop.sh deletes $SHM logs or unmounts $SYS.
# If $SYS is not currently mounted, temporarily mount $SYSTEM_IMG read-only to grab logs.
LOG_TAIL=""
DIAG_STAGE=$(mktemp -d /tmp/mini-repair-diag.XXXXXX 2>/dev/null || echo "")
_SYS_SRC=""
_TMP_RO_MNT=""
if grep -q " $SYS " /proc/mounts 2>/dev/null; then
    _SYS_SRC="$SYS"
elif [ -f "$SYSTEM_IMG" ]; then
    _TMP_RO_MNT=$(mktemp -d /tmp/mini-repair-sysro.XXXXXX 2>/dev/null || echo "")
    if [ -n "$_TMP_RO_MNT" ]; then
        if mount -t ext4 -o ro,loop,noload "$SYSTEM_IMG" "$_TMP_RO_MNT" >/dev/null 2>&1 \
            || mount -o ro,loop "$SYSTEM_IMG" "$_TMP_RO_MNT" >/dev/null 2>&1; then
            _SYS_SRC="$_TMP_RO_MNT"
        else
            rmdir "$_TMP_RO_MNT" 2>/dev/null || true
            _TMP_RO_MNT=""
        fi
    fi
fi

if [ -n "$_SYS_SRC" ] && [ -r "$_SYS_SRC/veradroid.log" ]; then
    LOG_TAIL=$(tail -n 40 "$_SYS_SRC/veradroid.log" 2>/dev/null || true)
    [ -n "$DIAG_STAGE" ] && tail -c 524288 "$_SYS_SRC/veradroid.log" > "$DIAG_STAGE/veradroid.log" 2>/dev/null || true
elif [ -r "$VD/logs/veradroid.log" ]; then
    LOG_TAIL=$(tail -n 40 "$VD/logs/veradroid.log" 2>/dev/null || true)
    [ -n "$DIAG_STAGE" ] && tail -c 524288 "$VD/logs/veradroid.log" > "$DIAG_STAGE/veradroid.log" 2>/dev/null || true
fi
if [ -n "$DIAG_STAGE" ]; then
    for _ll in "${_SYS_SRC:+$_SYS_SRC/veradroid-last.log}" "$VD/logs/veradroid-last.log"; do
        if [ -n "$_ll" ] && [ -r "$_ll" ]; then
            tail -c 307200 "$_ll" > "$DIAG_STAGE/veradroid-last.log" 2>/dev/null || true
            break
        fi
    done
    [ -r "$SHM/input.log" ] && tail -c 131072 "$SHM/input.log" > "$DIAG_STAGE/input.log" 2>/dev/null || true
    [ -r "$SHM/input.err" ] && tail -c 65536 "$SHM/input.err" > "$DIAG_STAGE/input.err" 2>/dev/null || true
    [ -r "$SHM/epd.log" ] && tail -c 262144 "$SHM/epd.log" > "$DIAG_STAGE/epd.log" 2>/dev/null || true
    [ -r "$VD/logs/start.log" ] && tail -c 131072 "$VD/logs/start.log" > "$DIAG_STAGE/start.log" 2>/dev/null || true
    [ -r "$VD/state/boot-fail.log" ] && tail -c 65536 "$VD/state/boot-fail.log" > "$DIAG_STAGE/boot-fail.log" 2>/dev/null || true
    for _bs in $(ls -t "$VD/state"/boot-stall-*.txt 2>/dev/null | head -n 3); do
        [ -r "$_bs" ] && tail -c 131072 "$_bs" > "$DIAG_STAGE/$(basename "$_bs")" 2>/dev/null || true
    done
    for _ls in "$VD/last-stop.log" "$VD/logs/last-stop.log" /tmp/veradroid-mini-stop.log; do
        if [ -r "$_ls" ]; then
            tail -c 65536 "$_ls" > "$DIAG_STAGE/last-stop.log" 2>/dev/null || true
            break
        fi
    done
    [ -r /proc/last_kmsg ] && tail -c 262144 /proc/last_kmsg > "$DIAG_STAGE/last_kmsg.txt" 2>/dev/null || true
    if [ -d /sys/fs/pstore ]; then
        for _ps in /sys/fs/pstore/*; do
            [ -f "$_ps" ] && [ -r "$_ps" ] && [ -s "$_ps" ] || continue
            mkdir -p "$DIAG_STAGE/pstore" 2>/dev/null || true
            tail -c 131072 "$_ps" > "$DIAG_STAGE/pstore/$(basename "$_ps")" 2>/dev/null || true
        done
    fi
    if [ -n "$_SYS_SRC" ]; then
        [ -r "$_SYS_SRC/device-id" ] && cp -f "$_SYS_SRC/device-id" "$DIAG_STAGE/.device-id" 2>/dev/null || true
        [ -r "$_SYS_SRC/version" ] && cp -f "$_SYS_SRC/version" "$DIAG_STAGE/.version" 2>/dev/null || true
        [ -r "$_SYS_SRC/model" ] && cp -f "$_SYS_SRC/model" "$DIAG_STAGE/.model" 2>/dev/null || true
    fi
fi

# Cleanly unmount temporary read-only mount before running stop.sh
if [ -n "$_TMP_RO_MNT" ]; then
    umount "$_TMP_RO_MNT" 2>/dev/null || umount -l "$_TMP_RO_MNT" 2>/dev/null || true
    rmdir "$_TMP_RO_MNT" 2>/dev/null || true
    _TMP_RO_MNT=""
fi

# 1. Safely stop any stuck Mini container, clean stale locks, swapoff & unmount $SYS
ACT_STOP="未发现 stop.sh（跳过）"
if [ -f "$VD/boot/stop.sh" ]; then
    if sh "$VD/boot/stop.sh" >/dev/null 2>&1; then
        ACT_STOP="已执行 stop.sh 安全停止容器"
    else
        ACT_STOP="已尝试 stop.sh（返回非零，已继续兜底清理）"
    fi
fi

# Clean stale /dev/shm/veradroid-mini locks and stray stop pid
rm -rf "$SHM" /tmp/veradroid-mini-stop.pid 2>/dev/null || true
ACT_LOCKS="已清理 /dev/shm/veradroid-mini 残留锁"

# Ensure swapoff for vdswap.img and any mini swap file
ACT_SWAP="无活动 Mini Swap"
for sw in "$SYS/vdswap.img" /mnt/base-us/veradroid-mini-swap /mnt/base-us/veradroid-mini-swap.img; do
    if grep -q "$sw" /proc/swaps 2>/dev/null; then
        swapoff "$sw" 2>/dev/null || true
        ACT_SWAP="已关闭 $sw"
    fi
done

# Ensure $SYS is unmounted cleanly & loop device detached
ACT_UMOUNT="$SYS 未挂载"
if grep -q " $SYS " /proc/mounts 2>/dev/null; then
    if umount "$SYS" 2>/dev/null || umount -l "$SYS" 2>/dev/null; then
        ACT_UMOUNT="已安全卸载 $SYS"
    else
        ACT_UMOUNT="警告：$SYS 卸载未完全成功"
    fi
fi
for b in /sys/block/loop*/loop/backing_file; do
    [ -r "$b" ] || continue
    case "$(cat "$b" 2>/dev/null || true)" in
        *veradroid-mini-sys.img)
            l=${b%/loop/backing_file}; l=${l##*/}; n=${l#loop}
            losetup -d "/dev/loop$n" 2>/dev/null || losetup -d "/dev/loop/$n" 2>/dev/null || true
            ;;
    esac
done

# 2. Reset Direct-Boot safety flags
mkdir -p "$VD/state" 2>/dev/null || true
FAIL_CNT=0
if [ -r "$VD/state/boot-fail-count" ]; then
    raw_fc=$(tr -dc '0-9' < "$VD/state/boot-fail-count" 2>/dev/null || echo 0)
    [ -n "$raw_fc" ] && FAIL_CNT=$raw_fc
fi
echo 0 > "$VD/state/boot-fail-count" 2>/dev/null || true

ACT_DB="保留原有 Direct-Boot 状态（失败计数已归零）"
if [ "${MINI_DISABLE_DB:-0}" = "1" ] || [ "$FAIL_CNT" -ge 2 ]; then
    if [ -f "$VD/state/direct-boot.on" ]; then
        rm -f "$VD/state/direct-boot.on" 2>/dev/null || true
        ACT_DB="已关闭 direct-boot.on（原因：失败次数=$FAIL_CNT / 手动关闭）"
    else
        ACT_DB="失败计数已归零（原未开启 direct-boot.on）"
    fi
fi
touch "$VD/state/boot-kindle-once" 2>/dev/null || true

# 3. Ensure /mnt/us/veradroid-mini-apks/ exists
mkdir -p "$APK_DIR" 2>/dev/null || true

# 4. Collect model & system diagnostics
MODEL="unknown"
if [ -r "$VD/state/model" ]; then
    MODEL=$(cat "$VD/state/model" 2>/dev/null || echo unknown)
elif [ -r /proc/usid ]; then
    MODEL="USID:$(cut -c1-6 /proc/usid 2>/dev/null || echo unknown)"
fi
FW=$(cat /etc/prettyversion.txt 2>/dev/null || echo "unknown")
UNAME=$(uname -a 2>/dev/null || echo "unknown")
APK_COUNT=$(ls -1 "$APK_DIR"/*.apk 2>/dev/null | wc -l | tr -d ' ')
AVAIL_SPACE=$(df -h /mnt/base-us 2>/dev/null | awk 'NR==2{print $4}')
MEM_FREE=$(awk '
    /^MemTotal:/ { tot = $2 }
    /^MemAvailable:/ { avail = $2; has_avail = 1 }
    /^MemFree:/ { mf = $2 }
    /^Buffers:/ { buf = $2 }
    /^Cached:/ { cac = $2 }
    END {
        if (!has_avail) avail = mf + buf + cac
        printf "%dMB 可用 / %dMB 总计", int(avail/1024), int(tot/1024)
    }
' /proc/meminfo 2>/dev/null || free -m 2>/dev/null | awk '/Mem:/{print $4"MB / "$2"MB"}')

{
    echo "============================================================"
    echo "VeraDroid Mini 排障自检报告 / Diagnostic Report"
    echo "生成时间: $(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null || echo unknown)"
    echo "============================================================"
    echo ""
    echo "[修复动作摘要]"
    echo "- 容器停止: $ACT_STOP"
    echo "- 锁清理:   $ACT_LOCKS"
    echo "- Swap:     $ACT_SWAP"
    echo "- 系统盘:   $ACT_UMOUNT"
    echo "- Direct-Boot: $ACT_DB (原失败次数: $FAIL_CNT, 已写入 boot-kindle-once)"
    echo "- APK 目录: $APK_DIR (已确保存在，发现 ${APK_COUNT:-0} 个 .apk)"
    echo ""
    echo "[设备与固件]"
    echo "Model:    $MODEL"
    echo "Firmware: $FW"
    echo "Kernel:   $UNAME"
    echo ""
    echo "[存储空间 df -h /mnt/base-us]"
    df -h /mnt/base-us 2>&1 || true
    echo ""
    echo "[内存状态 free -m]"
    free -m 2>&1 || true
    echo ""
    echo "[Swap 状态 /proc/swaps]"
    cat /proc/swaps 2>&1 || true
    echo ""
    echo "[VeraDroid Mini 文件与状态]"
    ls -lh "$SYSTEM_IMG" 2>&1 || echo "未找到 $SYSTEM_IMG"
    ls -la "$VD" 2>&1 || echo "未找到目录 $VD"
    echo "--- state ---"
    ls -la "$VD/state" 2>&1 || true
    echo "--- APKs ($APK_DIR) ---"
    ls -lh "$APK_DIR" 2>&1 || true
    echo ""
    echo "[veradroid.log 最后 40 行]"
    if [ -n "$LOG_TAIL" ]; then
        printf '%s\n' "$LOG_TAIL"
    else
        echo "(未在 $SYS/veradroid.log 读取到日志，可能系统盘当前未挂载或尚未启动过)"
    fi
    if [ -r "$VD/logs/start.log" ]; then
        echo ""
        echo "[veradroid-mini/logs/start.log 最后 20 行]"
        tail -n 20 "$VD/logs/start.log" 2>&1 || true
    fi
} > "$DIAG_FILE" 2>&1

sync 2>/dev/null || true

# 5. Best-effort cloud upload of diagnostic tarball if Wi-Fi is up
UPLOAD_LINE="云端上传: 未联网（已保存本地报告 veradroid-mini-diag.txt）"
if [ -n "$DIAG_STAGE" ] && [ -d "$DIAG_STAGE" ] && command -v curl >/dev/null 2>&1; then
    cp -f "$DIAG_FILE" "$DIAG_STAGE/veradroid-mini-diag.txt" 2>/dev/null || true
    dmesg 2>&1 | tail -n 500 > "$DIAG_STAGE/dmesg.txt" 2>/dev/null || true
    (ps -w 2>/dev/null || ps 2>/dev/null) > "$DIAG_STAGE/ps.txt" 2>/dev/null || true
    free -m > "$DIAG_STAGE/free.txt" 2>&1 || true
    cat /proc/swaps > "$DIAG_STAGE/swaps.txt" 2>&1 || true

    _up_model=$(cat "$DIAG_STAGE/.model" 2>/dev/null || echo "$MODEL")
    _up_model=$(printf 'mini-%s' "$_up_model" | tr -cd 'A-Za-z0-9_.-' | cut -c1-32)
    [ -n "$_up_model" ] || _up_model="mini-repair"

    _up_ver=$(cat "$DIAG_STAGE/.version" 2>/dev/null || cat "$VD/version" 2>/dev/null || echo "0.1.0")
    _up_ver=$(printf '%s' "$_up_ver" | tr -cd 'A-Za-z0-9_.-' | cut -c1-32)
    [ -n "$_up_ver" ] || _up_ver="0.1.0"

    _up_did=$(cat "$DIAG_STAGE/.device-id" 2>/dev/null | tr -cd 'A-Za-z0-9._-' | cut -c1-40)
    if [ -z "$_up_did" ] && [ -r /proc/usid ]; then
        _up_did=$(cut -c1-16 /proc/usid 2>/dev/null | tr -cd 'A-Za-z0-9._-')
    fi
    [ -n "$_up_did" ] || _up_did="mini-repair"
    rm -f "$DIAG_STAGE/.device-id" "$DIAG_STAGE/.version" "$DIAG_STAGE/.model" 2>/dev/null || true

    _up_tgz="/tmp/mini-repair-diag-$$.tgz"
    if tar -czf "$_up_tgz" -C "$DIAG_STAGE" . 2>/dev/null && [ -s "$_up_tgz" ]; then
        _up_co=""
        _up_nc="$VD/network.conf"
        if [ -f "$_up_nc" ] && [ ! -L "$_up_nc" ]; then
            while IFS= read -r _l || [ -n "$_l" ]; do
                _l=$(printf '%s' "$_l" | tr -d '\r')
                case "$_l" in
                    VD_PROXY=*) _v=$(printf '%s' "${_l#VD_PROXY=}" | sed 's/^[" ]*//; s/[" ]*$//'); case "$_v" in ''|*[!A-Za-z0-9._:/@-]*) ;; *) _up_co="$_up_co -x $_v" ;; esac ;;
                    VD_IP=*)    _v=$(printf '%s' "${_l#VD_IP=}"    | sed 's/^[" ]*//; s/[" ]*$//'); case "$_v" in ''|*[!0-9.]*) ;; *) _up_co="$_up_co --resolve veradroid.wenjin.jp:443:$_v --resolve veradroid.wenjin.jp:80:$_v" ;; esac ;;
                    VD_DNS=*)   _v=$(printf '%s' "${_l#VD_DNS=}"   | sed 's/^[" ]*//; s/[" ]*$//'); case "$_v" in ''|*[!0-9.,]*) ;; *) _up_co="$_up_co --dns-servers $_v" ;; esac ;;
                esac
            done < "$_up_nc"
        fi
        _up_file=""
        _up_insec=""
        for _up_try in 1 2; do
            _up_rc=0
            _up_resp=$(curl $_up_co $_up_insec -sS --connect-timeout 8 --max-time 25 -H "Expect:" \
                -F "file=@$_up_tgz" \
                -F "model=$_up_model" \
                -F "version=$_up_ver" \
                -F "device_id=$_up_did" \
                "https://veradroid.wenjin.jp/api/diag/upload" 2>&1) || _up_rc=$?
            _up_file=$(printf '%s' "$_up_resp" | sed -n 's/.*"file" *: *"\([A-Za-z0-9._-]\{1,80\}\)".*/\1/p' | head -n 1)
            [ -n "$_up_file" ] && break
            if { [ "$_up_rc" = 60 ] || [ "$_up_rc" = 77 ]; } && [ -z "$_up_insec" ]; then
                _up_insec="-k"
                continue
            fi
            break
        done
        if [ -n "$_up_file" ]; then
            UPLOAD_LINE="云端诊断已上传，编号: #$_up_file"
            printf '\n[云端诊断上传]\nID: #%s\n' "$_up_file" >> "$DIAG_FILE" 2>/dev/null || true
            sync 2>/dev/null || true
        fi
    fi
    rm -f "$_up_tgz" 2>/dev/null || true
fi
[ -n "$DIAG_STAGE" ] && rm -rf "$DIAG_STAGE" 2>/dev/null || true

screen "VeraDroid Mini 排障自检已完成" \
    "----------------------------------------" \
    "容器与锁: 已安全停止并清理残留锁" \
    "系统盘/Swap: $ACT_UMOUNT" \
    "开机保护: $ACT_DB" \
    "机型/剩余空间: $MODEL | 可用 ${AVAIL_SPACE:-?}" \
    "内存(空/总): ${MEM_FREE:-?} | APK 数量: ${APK_COUNT:-0}" \
    "$UPLOAD_LINE" \
    "----------------------------------------" \
    "本地报告已保存: veradroid-mini-diag.txt" \
    "（10 秒后自动返回书架）"

sleep 10
exit 0
}
