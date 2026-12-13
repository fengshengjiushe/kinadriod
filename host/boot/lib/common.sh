# SPDX-License-Identifier: GPL-3.0-or-later
# Ultra-slim common runtime for VeraDroid Mini (Kindle Voyage / 512MB Legacy)
PATH=/usr/bin:/bin:/usr/sbin:/sbin:$PATH
export PATH

VD=${VD:-/mnt/base-us/kinadriod}
KIN_USER=$VD
SYS=/mnt/base-us/system/kinadriod
SYSTEM_IMG=$VD/kinadriod-sys.img
[ ! -f "$SYSTEM_IMG" ] && [ -f /mnt/base-us/kinadriod-sys.img ] && SYSTEM_IMG=/mnt/base-us/kinadriod-sys.img
[ ! -f "$SYSTEM_IMG" ] && [ -f /mnt/base-us/veradroid-mini-sys.img ] && SYSTEM_IMG=/mnt/base-us/veradroid-mini-sys.img
W=/dev/shm/kinadriod
R=$SYS/rootfs
X=$W/kfb
FZ=$W/freezer/vd
LOG=$SYS/kinadriod.log
FB=/sys/class/graphics/fb0
VD_START_LOG=$VD/logs/start.log

# 2G/2G VMSPLIT (Linux 3.0.35 / 4.1.15): match ART boot image address layout
vd_art_stack() {
    case "$(uname -r)" in 3.*|4.1.*) ;; *) return 0 ;; esac
    if grep -q '^ro\.vd\.artbase=' "${1:-$R/system/build.prop}" 2>/dev/null; then
        ulimit -s 8192 2>/dev/null
    else
        ulimit -s unlimited 2>/dev/null
    fi
}
vd_art_stack

t() {
    read -r _tu _ < /proc/uptime 2>/dev/null || _tu=0
    echo "[$(date +%H:%M:%S) up=$_tu] $*"
}

_vd_uniq() {
    _vu_p=
    [ -r /proc/self/stat ] && read -r _vu_p _ < /proc/self/stat 2>/dev/null
    case "$_vu_p" in ''|*[!0-9]*) _vu_p=$$ ;; esac
    _VD_SEQ=$(( ${_VD_SEQ:-0} + 1 ))
    eval "$1=\"\$\$.\${_vu_p}.\${_VD_SEQ}\""
}

alive() {
    [ -f "$1" ] || return 1
    _ap=$(cat "$1" 2>/dev/null)
    [ -n "$_ap" ] && kill -0 "$_ap" 2>/dev/null
}

# Instant 0-byte-read file size via stat(2) (NEVER use wc -c on multi-GB images!)
file_size_bytes() {
    _fsb=$(stat -c %s "$1" 2>/dev/null)
    case "$_fsb" in ''|*[!0-9]*) _fsb=$(ls -ln "$1" 2>/dev/null | awk '{print $5; exit}') ;; esac
    echo "${_fsb:-0}"
}

# Exact Android package PID lookup via /proc/*/cmdline (immune to 15-char /proc/comm truncation on 5.18 procps!)
pkg_pids() {
    [ -n "$1" ] || return 1
    _pp_out=$(grep -Fl "$1" /proc/[0-9]*/cmdline 2>/dev/null | while IFS= read -r _pp_f; do
        _pp_c=$(tr '\0' '\n' < "$_pp_f" 2>/dev/null | head -n 1)
        if [ "$_pp_c" = "$1" ]; then
            _pp_p=${_pp_f#/proc/}
            echo "${_pp_p%/cmdline}"
        fi
    done)
    [ -n "$_pp_out" ] || return 1
    echo $_pp_out
    return 0
}

vd_lock_alive() {
    [ -n "$1" ] && kill -0 "$1" 2>/dev/null && grep -q "boot/veradroid.sh" "/proc/$1/cmdline" 2>/dev/null
}

# BusyBox 1.17-1.34 compatible timeout (KV 5.13 requires `timeout -t N`)
vd_timeout() {
    _vt_s=$1; shift
    if [ -z "${VD_TMO_STYLE:-}" ]; then
        if timeout 5 true 2>/dev/null; then VD_TMO_STYLE=new
        elif timeout -t 5 true 2>/dev/null; then VD_TMO_STYLE=old
        else VD_TMO_STYLE=none; fi
    fi
    case "$VD_TMO_STYLE" in
        new) timeout "$_vt_s" "$@" ;;
        old) timeout -t "$_vt_s" "$@" ;;
        *)   "$@" ;;
    esac
}

epd_send() {
    [ -p "$X/epd.fifo" ] && alive "$W/epd.pid" || return 1
    vd_timeout 3 sh -c 'echo "$1" > "$2"' sh "$*" "$X/epd.fifo"
}

vd_in() {
    _vp=$(cat "$W/pid" 2>/dev/null)
    if ! { [ -n "$_vp" ] && kill -0 "$_vp" 2>/dev/null; }; then
        _vp=$P
        [ -n "$_vp" ] && kill -0 "$_vp" 2>/dev/null || return 1
    fi
    P=$_vp
    if [ "$(cat "$W/mode" 2>/dev/null)" = chroot ]; then
        echo "chroot /proc/$_vp/root"
    else
        echo "nsenter -t $_vp -m -u -i -n -p -r -w"
    fi
}

# Ensure /mnt/base-us allows execution of host binaries
case "$(stat -f -c %T /mnt/base-us 2>/dev/null || true)" in
    vfat|msdos|exfat) mount -o remount,exec /mnt/base-us 2>/dev/null || true ;;
esac

FBINK=
fbink_probe() {
    for _f in "$VD/bin/fbink" /mnt/us/koreader/fbink /mnt/us/libkh/bin/fbink; do
        [ -x "$_f" ] && "$_f" -e >/dev/null 2>&1 && { FBINK=$_f; return 0; }
    done
    return 1
}
fbink_probe || true

KFONT=/usr/java/lib/fonts/STHeitiMedium.ttf
for _f in /usr/java/lib/fonts/STHeitiMedium.ttf /usr/java/lib/fonts/STSongMedium.ttf "$VD/fonts/DroidSansFallback.ttf"; do
    [ -f "$_f" ] && { KFONT=$_f; break; }
done

splash() {
    if [ -x "$FBINK" ]; then
        "$FBINK" -q -c -m -M -t "regular=$KFONT,px=${2:-40}" "$1" 2>/dev/null && return 0
    fi
    eips -c >/dev/null 2>&1; eips 2 10 "$1" >/dev/null 2>&1
}

# Flat monochrome E-Ink progress screen: splash_progress "Title" <0..100> [clear=1|0]
splash_progress() {
    _sp_title=$1
    _sp_pct=${2:-0}
    _sp_clr=${3:-0}
    case "$_sp_pct" in ''|*[!0-9]*) _sp_pct=0 ;; esac
    [ "$_sp_pct" -gt 100 ] && _sp_pct=100
    if [ -x "$FBINK" ]; then
        if [ "$_sp_clr" = 1 ]; then
            "$FBINK" -q -c -m -M -Y -70 -t "regular=$KFONT,px=38" "$_sp_title" 2>/dev/null || true
        fi
        "$FBINK" -q -M -Y 25 -P "$_sp_pct" 2>/dev/null || true
        "$FBINK" -q -m -p -M -Y 85 "${_sp_pct}%" 2>/dev/null || true
        return 0
    fi
    [ "$_sp_clr" = 1 ] && eips -c >/dev/null 2>&1
    eips 2 10 "$_sp_title (${_sp_pct}%)" >/dev/null 2>&1
}

vd_slog() {
    mkdir -p "${VD_START_LOG%/*}" 2>/dev/null
    [ -f "$VD_START_LOG" ] && [ "$(wc -c < "$VD_START_LOG" 2>/dev/null || echo 0)" -gt 32768 ] && \
        tail -c 16384 "$VD_START_LOG" > "$VD_START_LOG.tmp" 2>/dev/null && mv -f "$VD_START_LOG.tmp" "$VD_START_LOG"
    echo "[$(date '+%F %T')] $*" >> "$VD_START_LOG" 2>/dev/null
}

vd_notice() {
    t "notice: $2"
    vd_slog "NOT STARTED: $2 | $1"
    _vn_s=${3:-10}; _vn_i=0
    while :; do
        splash "$1

$2" 32
        [ $_vn_i -ge $_vn_s ] && break
        sleep 5; _vn_i=$((_vn_i + 5))
    done
}

# Atomic KEY=VAL updater for settings.conf
vd_conf_set() {
    _vcf=$1; _vck=$2; _vd_uniq _vcu; _vct="$_vcf.tmp.$_vcu"
    [ -f "$_vcf" ] || : > "$_vcf" 2>/dev/null || return 1
    grep -v "^${_vck}=" "$_vcf" > "$_vct" 2>/dev/null
    [ $? -le 1 ] || { rm -f "$_vct"; return 1; }
    if [ $# -ge 3 ]; then
        printf '%s=%s\n' "$_vck" "$3" >> "$_vct" 2>/dev/null || { rm -f "$_vct"; return 1; }
    fi
    mv -f "$_vct" "$_vcf"
}

# Kindle Wi-Fi control (toggles wlan0 without touching airplane mode)
wifi_dis() {
    lipc-hash-prop com.lab126.cmd disableInterfaces </dev/null 2>/dev/null \
        | sed -n "s/^[[:space:]]*$1 = (\([0-9]*\)).*/\1/p" | head -1
}
wifi_state() {
    # Instant zero-fork /sys check (avoids 10s com.lab126.cmd -> frozen volumd D-Bus timeout!)
    [ -d /sys/class/net/wlan0 ] || { echo 0; return 0; }
    _wf_fl=$(cat /sys/class/net/wlan0/flags 2>/dev/null)
    case "$_wf_fl" in
        '') echo 1 ;;
        *[13579bdfBDF]) echo 1 ;;
        *) echo 0 ;;
    esac
}
wifi_set() {
    if [ "$1" = 0 ]; then
        # Disable via disableInterfaces (5.18+) + wirelessEnable (all Kindles) + wifid enable 0 + interface down
        _wd=$(wifi_dis wifi)
        if [ -n "$_wd" ]; then
            _wn=$(wifi_dis wan)
            echo "{ wan = (${_wn:-0}), wifi = (1) }" | vd_timeout 8 lipc-hash-prop com.lab126.cmd disableInterfaces >/dev/null 2>&1 || true
        fi
        vd_timeout 10 lipc-set-prop -i com.lab126.cmd wirelessEnable 0 >/dev/null 2>&1 || true
        vd_timeout 5 lipc-set-prop -i com.lab126.wifid enable 0 >/dev/null 2>&1 || true
        sleep 1
        if [ -d /sys/class/net/wlan0 ]; then
            ip link set wlan0 down >/dev/null 2>&1 || ifconfig wlan0 down >/dev/null 2>&1 || true
        fi
    else
        _wd=$(wifi_dis wifi)
        if [ -n "$_wd" ] && [ "$_wd" != 0 ]; then
            _wn=$(wifi_dis wan)
            echo "{ wan = (${_wn:-0}), wifi = (0) }" | vd_timeout 10 lipc-hash-prop com.lab126.cmd disableInterfaces >/dev/null 2>&1 || true
        fi
        vd_timeout 5 lipc-set-prop -i com.lab126.wifid enable 1 >/dev/null 2>&1 || true
        vd_timeout 10 lipc-set-prop -i com.lab126.cmd wirelessEnable 1 >/dev/null 2>&1 || true
        vd_timeout 5 lipc-set-prop -s com.lab126.wifid ensureConnection "" >/dev/null 2>&1 || true
    fi
}
wifi_restore_iface() {
    # Always hand wifid back to Kindle OS on exit so native Kindle Wi-Fi settings can never get stuck off (5.18+ P0 fix)
    if [ "$(vd_timeout 5 lipc-get-prop com.lab126.wifid enable 2>/dev/null | tr -d ' \r\n')" = 0 ]; then
        vd_timeout 5 lipc-set-prop -i com.lab126.wifid enable 1 >/dev/null 2>&1 || true
    fi
    [ "$(wifi_dis wifi)" = 1 ] || return 0
    _wn=$(wifi_dis wan)
    echo "{ wan = (${_wn:-0}), wifi = (0) }" | vd_timeout 5 lipc-hash-prop com.lab126.cmd disableInterfaces >/dev/null 2>&1 || true
}

# Hardware auto-detected Kindle Host Bluetooth (0 overhead & hidden on non-BT models like KV/KPW3)
bt_available() {
    [ "${HAS_BT:-auto}" = 0 ] && { echo 0; return 0; }
    if [ -n "${W:-}" ] && [ -r "$W/hasbt" ]; then
        cat "$W/hasbt"
        return 0
    fi
    _hb=0
    # Only detect a real active kernel Bluetooth HCI adapter (KV/KPW3 have none)
    if [ -d /sys/class/bluetooth/hci0 ] || ls /sys/class/bluetooth/hci* >/dev/null 2>&1; then
        _hb=1
    fi
    [ -n "${W:-}" ] && [ -d "$W" ] && echo "$_hb" > "$W/hasbt" 2>/dev/null || true
    echo "$_hb"
}

bt_state() {
    [ "$(bt_available)" = 1 ] || { echo 0; return 0; }
    _bs=$(vd_timeout 3 lipc-get-prop com.lab126.btfd BTstate 2>/dev/null)
    case "$_bs" in
        1|on|ON|enabled|ENABLED|true|CONNECTED|DISCONNECTED) echo 1; return 0 ;;
        0|off|OFF|disabled|DISABLED|false) echo 0; return 0 ;;
    esac
    _be=$(vd_timeout 3 lipc-get-prop com.lab126.btfd ensureBTOn 2>/dev/null)
    case "$_be" in 1|0) echo "$_be"; return 0 ;; esac
    if command -v hciconfig >/dev/null 2>&1 && hciconfig hci0 2>/dev/null | grep -qw UP; then
        echo 1; return 0
    fi
    echo 0
}

bt_set() {
    [ "$(bt_available)" = 1 ] || return 0
    _v=0; [ "$1" = 1 ] && _v=1
    vd_timeout 5 lipc-set-prop -s com.lab126.btfd BTenable "${_v}:1" >/dev/null 2>&1 \
        || vd_timeout 5 lipc-set-prop -i com.lab126.btfd ensureBTOn "$_v" >/dev/null 2>&1 \
        || {
            if command -v hciconfig >/dev/null 2>&1; then
                [ "$_v" = 1 ] && hciconfig hci0 up 2>/dev/null || hciconfig hci0 down 2>/dev/null
            fi
        } || true
}

# --- Minimal Loop Image Storage (no dynamic resize/sysgrow bloat) ---
LOOPOPT_TURBO=rw,noatime,nodiratime,barrier=0,commit=60
LOOPOPT=rw,noatime,nodiratime
case "$(uname -r)" in
    3.*)
        # Linux 3.0.35 ext3 requires user_xattr for Android PackageManager user_de/0 xattrs
        LOOPOPT_TURBO=rw,noatime,nodiratime,barrier=0,commit=60,user_xattr
        LOOPOPT=rw,noatime,nodiratime,user_xattr ;;
esac

img_loops() {
    for _b in /sys/block/loop*/loop/backing_file; do
        case "$(cat "$_b" 2>/dev/null)" in
            *kinadriod-sys.img|*veradroid-mini-sys.img) _d=${_b%/loop/backing_file}; echo "${_d##*/}" ;;
        esac
    done
}
loop_dev() {
    _n=${1#loop}
    [ -b "/dev/loop$_n" ] && echo "/dev/loop$_n" || echo "/dev/loop/$_n"
}

loop_mount() {
    mount -o "loop,$LOOPOPT_TURBO" "$1" "$2" 2>/dev/null && return 0
    mount -o "loop,$LOOPOPT" "$1" "$2" 2>/dev/null && return 0
    mount -o loop "$1" "$2" 2>/dev/null && return 0
    for _d in /dev/loop/[0-9]* /dev/loop[0-9]*; do
        [ -b "$_d" ] || continue
        losetup "$_d" >/dev/null 2>&1 && continue
        losetup "$_d" "$1" 2>/dev/null || continue
        for _fs in ext4 ext3; do
            mount -t "$_fs" -o "$LOOPOPT_TURBO" "$_d" "$2" 2>/dev/null && return 0
            mount -t "$_fs" -o "$LOOPOPT" "$_d" "$2" 2>/dev/null && return 0
            mount -t "$_fs" "$_d" "$2" 2>/dev/null && return 0
        done
        losetup -d "$_d" 2>/dev/null
    done
    return 1
}

# Zero-polling event-driven reading time tracker (0% idle CPU/battery)
read_stats_is_app() {
    case "$1" in
        ''|com.veradroid.mini|com.veradroid.ime|none|default) return 1 ;;
        [A-Za-z]*) case "$1" in *[!A-Za-z0-9_.]*) return 1 ;; esac; return 0 ;;
        *) return 1 ;;
    esac
}

read_stats_start() {
    _rs_pkg=$1
    read_stats_is_app "$_rs_pkg" || return 0
    read_stats_stop
    [ -d "$W" ] || return 0
    _rs_now=$(date +%s 2>/dev/null)
    case "$_rs_now" in ''|*[!0-9]*) return 0 ;; esac
    printf '%s %s\n' "$_rs_now" "$_rs_pkg" > "$W/read.start" 2>/dev/null || true
}

read_stats_stop() {
    [ -f "$W/read.start" ] || return 0
    read -r _rs_t0 _rs_pkg < "$W/read.start" 2>/dev/null || true
    rm -f "$W/read.start" 2>/dev/null || true
    _rs_t1=$(date +%s 2>/dev/null)
    case "$_rs_t0:$_rs_t1" in [0-9]*:[0-9]*) ;; *) return 0 ;; esac
    _rs_dt=$(( _rs_t1 - _rs_t0 ))
    [ "$_rs_dt" -gt 0 ] && [ "$_rs_dt" -le 14400 ] || return 0
    [ -d "$SYS" ] || return 0
    RS_DAY=; RS_TODAY_S=0; RS_WEEK=; RS_WEEK_S=0; RS_TOTAL_S=0
    [ -f "$SYS/read_stats.conf" ] && . "$SYS/read_stats.conf" 2>/dev/null || true
    _rs_day=$(date +%Y-%m-%d 2>/dev/null)
    _rs_wk=$(date +%Y-W%W 2>/dev/null)
    [ "$RS_DAY" = "$_rs_day" ] || RS_TODAY_S=0
    [ "$RS_WEEK" = "$_rs_wk" ] || RS_WEEK_S=0
    RS_TODAY_S=$(awk -v a="${RS_TODAY_S:-0}" -v b="$_rs_dt" 'BEGIN{printf "%.0f", a+b}')
    RS_WEEK_S=$(awk -v a="${RS_WEEK_S:-0}" -v b="$_rs_dt" 'BEGIN{printf "%.0f", a+b}')
    RS_TOTAL_S=$(awk -v a="${RS_TOTAL_S:-0}" -v b="$_rs_dt" 'BEGIN{printf "%.0f", a+b}')
    _vd_uniq _rsu
    _rst="$SYS/read_stats.conf.tmp.$_rsu"
    {
        echo "RS_DAY=$_rs_day"
        echo "RS_TODAY_S=${RS_TODAY_S:-0}"
        echo "RS_WEEK=$_rs_wk"
        echo "RS_WEEK_S=${RS_WEEK_S:-0}"
        echo "RS_TOTAL_S=${RS_TOTAL_S:-0}"
    } > "$_rst" 2>/dev/null && mv -f "$_rst" "$SYS/read_stats.conf" 2>/dev/null || rm -f "$_rst" 2>/dev/null
}

read_stats_values() {
    RS_DAY=; RS_TODAY_S=0; RS_WEEK=; RS_WEEK_S=0; RS_TOTAL_S=0
    [ -f "$SYS/read_stats.conf" ] && . "$SYS/read_stats.conf" 2>/dev/null || true
    _rs_day=$(date +%Y-%m-%d 2>/dev/null)
    _rs_wk=$(date +%Y-W%W 2>/dev/null)
    [ "$RS_DAY" = "$_rs_day" ] || RS_TODAY_S=0
    [ "$RS_WEEK" = "$_rs_wk" ] || RS_WEEK_S=0
    _rs_live=0
    if [ -f "$W/read.start" ]; then
        read -r _rs_t0 _ < "$W/read.start" 2>/dev/null || true
        _rs_t1=$(date +%s 2>/dev/null)
        case "$_rs_t0:$_rs_t1" in [0-9]*:[0-9]*)
            _rs_d=$(( _rs_t1 - _rs_t0 ))
            [ "$_rs_d" -gt 0 ] && [ "$_rs_d" -le 14400 ] && _rs_live=$_rs_d ;;
        esac
    fi
    if [ "$_rs_live" -gt 0 ]; then
        RS_TODAY_S=$(awk -v a="${RS_TODAY_S:-0}" -v b="$_rs_live" 'BEGIN{printf "%.0f", a+b}')
        RS_WEEK_S=$(awk -v a="${RS_WEEK_S:-0}" -v b="$_rs_live" 'BEGIN{printf "%.0f", a+b}')
        RS_TOTAL_S=$(awk -v a="${RS_TOTAL_S:-0}" -v b="$_rs_live" 'BEGIN{printf "%.0f", a+b}')
    fi
}

# One-shot tmpfs snapshot of current reading framebuffer before switching back to Home (~5ms, 0% idle cost)
capture_home_fb_raw() {
    _dir="$X/home"
    [ -d "$_dir" ] || _dir="$X/ctl"
    [ -d "$_dir" ] || return 0
    _fg=$(cat "$X/fg" 2>/dev/null | tr -d ' \r\n')
    read_stats_is_app "$_fg" || return 0
    _src=
    _fmt=
    if [ -f "$X/y8" ] && [ -s "$X/fb.y8" ]; then
        _src="$X/fb.y8"; _fmt=y8
    else
        _pg=$(cat "$X/page" 2>/dev/null | tr -d ' \r\n')
        if [ "$_pg" = 1 ] && [ -s "$X/fb2" ]; then _src="$X/fb2"
        elif [ -s "$X/fb" ]; then _src="$X/fb"
        elif [ -s "$X/fb2" ]; then _src="$X/fb2"
        fi
        _fmt=fb
    fi
    [ -n "$_src" ] && [ -s "$_src" ] || return 0
    cp -f "$_src" "$_dir/last_fb.raw.tmp" 2>/dev/null || { rm -f "$_dir/last_fb.raw.tmp"; return 0; }
    chmod 666 "$_dir/last_fb.raw.tmp" 2>/dev/null || true
    mv -f "$_dir/last_fb.raw.tmp" "$_dir/last_fb.raw" 2>/dev/null || { rm -f "$_dir/last_fb.raw.tmp"; return 0; }
    printf 'fmt=%s\npkg=%s\n' "$_fmt" "$_fg" > "$_dir/last_fb.meta.tmp" 2>/dev/null \
        && chmod 666 "$_dir/last_fb.meta.tmp" 2>/dev/null \
        && mv -f "$_dir/last_fb.meta.tmp" "$_dir/last_fb.meta" 2>/dev/null || rm -f "$_dir/last_fb.meta.tmp"
}

# Validate image magic bytes (JPEG/PNG/WebP) and min size >= 512 B
_wr_img_ok() {
    [ -f "$1" ] || return 1
    _sz=$(file_size_bytes "$1")
    [ "${_sz:-0}" -ge 512 ] 2>/dev/null || return 1
    case "$(dd if="$1" bs=4 count=1 2>/dev/null | od -An -tx1 2>/dev/null | tr -d ' \n')" in
        ffd8ff*|89504e47|52494646) return 0 ;;
    esac
    return 1
}

# Zero-polling, read-only WeRead bookshelf cover sync (0% idle battery, never writes WeRead DB)
# Copies WRReader (+wal/-shm) to tmpfs before querying, resolves covers from local Glide cache first,
# then one-shot public CDN fetch (no auth/cookies) only when Wi-Fi is on, cached permanently in $SYS/weread_covers/.
weread_covers_sync() {
    [ -d "$X/ctl" ] && [ -d "$SYS" ] || return 0
    command -v sqlite3 >/dev/null 2>&1 || return 0
    _wr_root="$SYS/data/data/com.tencent.weread.eink"
    [ -d "$_wr_root/databases" ] || return 0

    # Pick most recently modified WRReader DB across any user VID folder
    _wr_db=
    _wr_best=0
    for _cand in "$_wr_root"/databases/[0-9]*/WRReader; do
        [ -f "$_cand" ] || continue
        _m1=$(stat -c %Y "$_cand" 2>/dev/null || echo 0)
        _m2=0; [ -f "$_cand-wal" ] && _m2=$(stat -c %Y "$_cand-wal" 2>/dev/null || echo 0)
        [ "${_m2:-0}" -gt "${_m1:-0}" ] 2>/dev/null && _m1=$_m2
        if [ -z "$_wr_db" ] || [ "${_m1:-0}" -gt "${_wr_best:-0}" ] 2>/dev/null; then
            _wr_db=$_cand; _wr_best=${_m1:-0}
        fi
    done
    [ -n "$_wr_db" ] || return 0

    mkdir "$W/wr.lock" 2>/dev/null || return 0

    _sig=$(stat -c '%Y:%s' "$_wr_db" "$_wr_db-wal" 2>/dev/null | tr '\n' ';')
    _wifi=$(wifi_state 2>/dev/null || echo 0)
    if [ -s "$X/ctl/weread.books" ] && [ "$_sig" = "$(cat "$W/wr.sig" 2>/dev/null)" ]; then
        if [ "$_wifi" != 1 ] || ! grep -q '|0$' "$X/ctl/weread.books" 2>/dev/null; then
            rmdir "$W/wr.lock" 2>/dev/null || true
            return 0
        fi
    fi

    _wr_tmp="$W/wr_ro.$$"
    rm -rf "$_wr_tmp" 2>/dev/null || true
    mkdir -p "$_wr_tmp" "$X/covers" "$SYS/weread_covers" 2>/dev/null || { rmdir "$W/wr.lock" 2>/dev/null || true; return 0; }
    chmod 755 "$X/covers" 2>/dev/null || true

    cp -f "$_wr_db" "$_wr_tmp/WRReader" 2>/dev/null || { rm -rf "$_wr_tmp"; rmdir "$W/wr.lock" 2>/dev/null || true; return 0; }
    [ -f "$_wr_db-wal" ] && cp -f "$_wr_db-wal" "$_wr_tmp/WRReader-wal" 2>/dev/null || true
    [ -f "$_wr_db-shm" ] && cp -f "$_wr_db-shm" "$_wr_tmp/WRReader-shm" 2>/dev/null || true

    _tab=$(printf '\t')
    sqlite3 -separator "$_tab" "$_wr_tmp/WRReader" \
        "SELECT b.bookId, b.title, b.cover FROM ShelfItem s JOIN Book b ON s.book = b.id WHERE s.readUpdateTime > 0 AND b.bookId != '' AND b.cover != '' ORDER BY s.readUpdateTime DESC, s.idx DESC LIMIT 10;" \
        > "$_wr_tmp/rows.txt" 2>/dev/null || true
    rm -f "$_wr_tmp/WRReader" "$_wr_tmp/WRReader-wal" "$_wr_tmp/WRReader-shm" 2>/dev/null || true

    if [ ! -s "$_wr_tmp/rows.txt" ]; then
        rm -rf "$_wr_tmp"; rmdir "$W/wr.lock" 2>/dev/null || true
        return 0
    fi

    _out="$X/ctl/weread.books.tmp.$$"
    : > "$_out"
    _idx=0
    _seen_ids=" "
    while IFS="$_tab" read -r _bid _title _url; do
        [ "$_idx" -ge 5 ] && break
        _key=$(printf '%s' "$_bid" | tr -cd 'A-Za-z0-9_-')
        [ -n "$_key" ] || continue
        case "$_seen_ids" in *" $_key "*) continue ;; esac
        _seen_ids="$_seen_ids$_key "

        _ctitle=$(printf '%s' "$_title" | tr '\r\n|' '   ' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
        _pf="$SYS/weread_covers/${_key}.img"

        if [ ! -s "$_pf" ]; then
            # Priority 1: WeRead local Glide DiskLruCache (0 network, exact SHA-256 of cover URL)
            _h=$(printf '%s' "$_url" | sha256sum 2>/dev/null | awk '{print $1}')
            if [ -n "$_h" ] && [ -s "$_wr_root/cache/dataImage/${_h}.0" ]; then
                cp -f "$_wr_root/cache/dataImage/${_h}.0" "$_pf.tmp" 2>/dev/null || true
                if _wr_img_ok "$_pf.tmp"; then
                    mv -f "$_pf.tmp" "$_pf" 2>/dev/null || rm -f "$_pf.tmp"
                else
                    rm -f "$_pf.tmp" 2>/dev/null || true
                fi
            fi
        fi

        if [ ! -s "$_pf" ] && [ "$_wifi" = 1 ]; then
            # Priority 2: One-shot public CDN cover fetch (zero auth/cookies/tokens)
            case "$_url" in
                https://*|http://*)
                    case "$_url" in
                        *[[:space:]\'\"\`\$\\]*) ;;
                        *)
                            if type ota_http_get >/dev/null 2>&1; then
                                ota_http_get "$_url" "$_pf.tmp" 4 8 >/dev/null 2>&1 || true
                            elif command -v curl >/dev/null 2>&1; then
                                curl -4 -k -fsSL --connect-timeout 4 --max-time 8 -o "$_pf.tmp" "$_url" >/dev/null 2>&1 || true
                            fi
                            if _wr_img_ok "$_pf.tmp"; then
                                mv -f "$_pf.tmp" "$_pf" 2>/dev/null || rm -f "$_pf.tmp"
                            else
                                rm -f "$_pf.tmp" 2>/dev/null || true
                            fi ;;
                    esac ;;
            esac
        fi

        if [ -s "$_pf" ]; then
            cp -f "$_pf" "$X/covers/${_idx}.img.tmp" 2>/dev/null \
                && chmod 644 "$X/covers/${_idx}.img.tmp" 2>/dev/null \
                && mv -f "$X/covers/${_idx}.img.tmp" "$X/covers/${_idx}.img" 2>/dev/null \
                || rm -f "$X/covers/${_idx}.img.tmp" 2>/dev/null
            printf '%s|%s|%s|1\n' "$_idx" "$_key" "$_ctitle" >> "$_out"
            _idx=$((_idx + 1))
        elif [ "$_idx" = 0 ]; then
            # Always publish slot 0 title even if offline without cached cover yet (falls back to page preview)
            rm -f "$X/covers/0.img" 2>/dev/null || true
            printf '0|%s|%s|0\n' "$_key" "$_ctitle" >> "$_out"
            _idx=1
        fi
    done < "$_wr_tmp/rows.txt"

    # Remove stale cover slots beyond published count
    _k=$_idx
    while [ "$_k" -lt 5 ]; do
        rm -f "$X/covers/${_k}.img" 2>/dev/null || true
        _k=$((_k + 1))
    done

    chmod 644 "$_out" 2>/dev/null && mv -f "$_out" "$X/ctl/weread.books" 2>/dev/null || rm -f "$_out"
    printf '%s\n' "$_sig" > "$W/wr.sig" 2>/dev/null || true

    # Cap persistent cover cache at 30 most-recent books (< 2 MB)
    _old=$(ls -t "$SYS/weread_covers"/*.img 2>/dev/null | sed -n '31,$p')
    [ -n "$_old" ] && rm -f $_old 2>/dev/null || true

    rm -rf "$_wr_tmp" 2>/dev/null || true
    rmdir "$W/wr.lock" 2>/dev/null || true
}

storage_mount() {
    [ -f "$SYSTEM_IMG" ] || return 0
    if grep -q " $SYS " /proc/mounts; then
        case "$LOOPOPT" in *user_xattr*)
            grep " $SYS " /proc/mounts | grep -q user_xattr || mount -o remount,user_xattr "$SYS" 2>/dev/null ;;
        esac
        return 0
    fi
    mkdir -p "$SYS" 2>/dev/null || true
    _i=0
    while [ -n "$(img_loops)" ]; do
        for _l in $(img_loops); do losetup -d "$(loop_dev "$_l")" 2>/dev/null; done
        [ -z "$(img_loops)" ] && break
        _i=$((_i + 1)); [ $_i -ge 20 ] && { t "storage: image still busy ($(img_loops))"; return 1; }
        usleep 200000
    done
    if command -v e2fsck >/dev/null 2>&1; then
        mkdir -p "$VD/logs" 2>/dev/null
        e2fsck -p "$SYSTEM_IMG" >"$VD/logs/fsck.log" 2>&1; _rc=$?
        [ $_rc -ge 4 ] && e2fsck -y "$SYSTEM_IMG" >>"$VD/logs/fsck.log" 2>&1
    fi
    loop_mount "$SYSTEM_IMG" "$SYS" || return 1
    for _l in $(img_loops); do
        [ -w "/sys/block/$_l/queue/read_ahead_kb" ] && echo "${LOOP_READAHEAD_KB:-128}" > "/sys/block/$_l/queue/read_ahead_kb" 2>/dev/null || true
    done
}

sys_holders_kill() {
    _anc=" $$ "; _p=$$
    while [ -n "$_p" ] && [ "$_p" -gt 1 ] 2>/dev/null; do
        read -r _l < "/proc/$_p/stat" 2>/dev/null || break
        _l=${_l##*) }; set -- $_l; _p=$2; _anc="$_anc$_p "
    done
    for _d in /proc/[0-9]*; do
        _p=${_d#/proc/}
        case "$_anc" in *" $_p "*) continue ;; esac
        _c=$(tr '\000' ' ' 2>/dev/null < "$_d/cmdline") || continue
        case "$_c" in *"$VD/boot/"*|sh\ *|/bin/sh\ *|sleep\ *|usleep\ *|/bin/sleep\ *) ;; *) continue ;; esac
        ls -l "$_d/cwd" "$_d/root" "$_d/fd" 2>/dev/null | grep -q -- "-> $SYS\(/\|\$\)" || continue
        kill -9 "$_p" 2>/dev/null
    done
}

storage_umount() {
    sync 2>/dev/null || true
    awk -v d="$SYS" 'index($2, d "/") == 1 {print length($2), $2}' /proc/mounts | sort -rn | while read -r _ _m; do
        umount -l "$_m" 2>/dev/null || true
    done
    _dev=$(awk -v m="$SYS" '$2 == m {print $1}' /proc/mounts | tail -1)
    if [ -n "$_dev" ]; then
        _i=0
        while ! umount "$SYS" 2>/dev/null; do
            _i=$((_i + 1)); [ $_i -ge 25 ] && { umount -l "$SYS" 2>/dev/null; break; }
            usleep 200000
        done
        case "$_dev" in /dev/loop*) losetup -d "$_dev" 2>/dev/null || true ;; esac
    fi
    for _l in $(img_loops); do losetup -d "$(loop_dev "$_l")" 2>/dev/null || true; done
}

upload_dir_fix() {
    _ud=$SYS/data/media/0/.upload
    [ -d "$SYS/data" ] || return 0
    [ -L "$_ud" ] && rm -f "$_ud"
    mkdir -p "$_ud" 2>/dev/null
    chmod 777 "$SYS/data/media" "$SYS/data/media/0" "$_ud" 2>/dev/null
}

userstore_check() {
    for _n in volumd awesome; do
        for _p in $(pidof "$_n" 2>/dev/null); do
            [ "$(awk '/^State:/ {print $2}' "/proc/$_p/status" 2>/dev/null)" = T ] && kill -CONT "$_p" 2>/dev/null
        done
    done
    if [ -f /etc/upstart/mtp.conf ] && initctl status mtp 2>/dev/null | grep -q 'stop/waiting'; then
        rm -f /var/run/upstart/mtp.restarts /var/local/upstart/mtp.restarts 2>/dev/null
        start mtp >/dev/null 2>&1
    fi
}

storage_mount
