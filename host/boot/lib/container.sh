# SPDX-License-Identifier: GPL-3.0-or-later
# Minimal Android 7.1 container setup (KV 3.0.35 mount-ns/pivot_root + HWC Y8 15Hz)

input_find() {
    awk -v pat="$1" '/^N: Name=/ { m = ($0 ~ pat) }
        m && /^H: Handlers=/ { for (i = 1; i <= NF; i++) if (match($i, /event[0-9]+$/)) { print "/dev/input/" substr($i, RSTART); exit } }' /proc/bus/input/devices
}

touch_setup() {
    KFB_KEYS=$(input_find '"kindle-input-pt"')
    [ -z "$KFB_KEYS" ] && [ -n "${PAGE_KEYS:-}" ] && KFB_KEYS=$(input_find "\"($PAGE_KEYS)\"")
    [ -n "$KFB_KEYS" ] && chmod 666 "$KFB_KEYS" 2>/dev/null
    export KFB_KEYS
    t "pt keys=${KFB_KEYS:-none} (map=${PAGE_KEYS_MAP:-volume} swap=${PAGE_KEYS_SWAP:-0})"
}

rot_deg() { case "${KFB_ROTATE:-0}" in 90|180|270) echo "$KFB_ROTATE" ;; *) echo 0 ;; esac; }
rot_args() {
    _r=$(rot_deg); _ra=
    if [ "$_r" != 0 ]; then
        _ra="--rotate $_r"
        [ -n "${viewVisWidth:-}" ] && [ "$viewVisWidth" != "${viewWidth:-1072}" ] && _ra="$_ra --vw $viewVisWidth"
    fi
    echo $_ra
}

y8_enabled() {
    [ "${KFB_HWC:-1}" = 1 ] && [ "${KFB_Y8:-1}" = 1 ] || return 1
    [ "$(cat /sys/class/graphics/fb0/bits_per_pixel 2>/dev/null)" = 32 ] && return 1
    return 0
}

kfb_home_chown() {
    _u=$(awk '$1 == "com.veradroid.mini" { print $2; exit }' "$SYS/data/system/packages.list" 2>/dev/null)
    case "$_u" in ''|*[!0-9]*) return 0 ;; esac
    mkdir -p "$X/home" 2>/dev/null || true
    chown "$_u:0" "$X/home" 2>/dev/null || true
    chmod 0700 "$X/home" 2>/dev/null || true
    [ -f "$X/fg" ] || : > "$X/fg"
    chown "$_u:0" "$X/fg" 2>/dev/null || true
    chmod 0644 "$X/fg" 2>/dev/null || true
}

vdshim_prepare() {
    case "${KFB_FASTIO:-2}" in 0) rm -f "$X/fastio" ;; 1) echo 1 > "$X/fastio" ;; *) echo 2 > "$X/fastio" ;; esac
    _dst=$R/system/lib/libvdshim.so
    [ -f "$VD/bin/libvdshim.so" ] && [ -f "$_dst" ] || return 0
    [ -f "$W/sqsh.mounted" ] && return 0
    cmp -s "$VD/bin/libvdshim.so" "$_dst" && return 0
    cp "$VD/bin/libvdshim.so" "$_dst.new" && chmod 644 "$_dst.new" && mv -f "$_dst.new" "$_dst" || rm -f "$_dst.new"
}

hwc_prepare() {
    if [ ! -f "$W/sqsh.mounted" ] && [ -f "$VD/bin/hwcomposer.kindle.so" ] && [ -d "$R/system/lib/hw" ]; then
        if ! cmp -s "$VD/bin/hwcomposer.kindle.so" "$R/system/lib/hw/hwcomposer.kindle.so"; then
            cp "$VD/bin/hwcomposer.kindle.so" "$R/system/lib/hw/hwcomposer.kindle.so.new" \
                && chmod 644 "$R/system/lib/hw/hwcomposer.kindle.so.new" \
                && mv -f "$R/system/lib/hw/hwcomposer.kindle.so.new" "$R/system/lib/hw/hwcomposer.kindle.so"
        fi
    fi
    if [ "${KFB_HWC:-1}" = 1 ] && [ -f "$R/system/lib/hw/hwcomposer.kindle.so" ]; then rm -f "$X/hwc.off"; else touch "$X/hwc.off"; fi
    case "${KFB_HZ:-30}" in 60|30|20|15|12) echo "$KFB_HZ" > "$X/hz" ;; *) echo 30 > "$X/hz" ;; esac
    case "${KFB_DIM:-20}" in off) echo -1 > "$X/hwc.dim" ;; ''|*[!0-9]*) echo 51 > "$X/hwc.dim" ;;
        *) _d=$KFB_DIM; [ "$_d" -gt 100 ] && _d=100; echo $((_d * 255 / 100)) > "$X/hwc.dim" ;; esac
    if [ "${KFB_HWC:-1}" = 1 ] && [ "${KFB_ONEPAGE:-1}" = 1 ]; then touch "$X/onepage"; else rm -f "$X/onepage"; fi
    if [ "${KFB_RGB565:-1}" = 1 ]; then touch "$X/rgb565"; else rm -f "$X/rgb565"; fi
    if y8_enabled; then touch "$X/y8"; else rm -f "$X/y8"; fi
}

media_lists_publish() {
    mkdir -p "$VD/fonts" "$VD/screensaver" "$VD/apks" 2>/dev/null || true
    [ -d "$X/ctl" ] || return 0
    _fl=$X/ctl/fonts.list.tmp
    : > "$_fl"
    if [ -d "$VD/fonts" ]; then
        for _f in "$VD/fonts"/*; do
            [ -f "$_f" ] || continue
            case "$_f" in *.[tT][tT][fF]|*.[oO][tT][fF]|*.[tT][tT][cC])
                printf '/sdcard/Fonts/%s\n' "${_f##*/}" >> "$_fl" ;;
            esac
        done
    fi
    if [ -d /usr/java/lib/fonts ]; then
        for _f in /usr/java/lib/fonts/*; do
            [ -f "$_f" ] || continue
            case "$_f" in *.[tT][tT][fF]|*.[oO][tT][fF]|*.[tT][tT][cC])
                printf '/sdcard/KindleFonts/%s\n' "${_f##*/}" >> "$_fl" ;;
            esac
        done
    fi
    chmod 644 "$_fl" 2>/dev/null && mv -f "$_fl" "$X/ctl/fonts.list" 2>/dev/null || rm -f "$_fl"

    _sl=$X/ctl/savers.list.tmp
    : > "$_sl"
    if [ -d "$VD/screensaver" ]; then
        for _f in "$VD/screensaver"/*; do
            [ -f "$_f" ] || continue
            case "${_f##*/}" in default.png|default.PNG) continue ;; esac
            case "$_f" in *.[pP][nN][gG]|*.[jJ][pP][gG]|*.[jJ][pP][eE][gG]|*.[bB][mM][pP])
                printf '%s\n' "${_f##*/}" >> "$_sl" ;;
            esac
        done
    fi
    chmod 644 "$_sl" 2>/dev/null && mv -f "$_sl" "$X/ctl/savers.list" 2>/dev/null || rm -f "$_sl"
}

display_prepare() {
    rm -rf "$X"; mkdir -p "$X/ctl"
    if [ -x "$FBINK" ]; then
        eval "$("$FBINK" -e 2>/dev/null)"
    else
        _v=$(cat /sys/class/graphics/fb0/virtual_size 2>/dev/null)
        _vw=${_v%%,*}; _vh=${_v#*,}
        _m=$(sed -n 's/.*U:\([0-9][0-9]*\)x\([0-9][0-9]*\)p.*/\1 \2/p' /sys/class/graphics/fb0/modes 2>/dev/null | awk '$2 >= $1 { print; exit }')
        _mw=; _mh=; [ -n "$_m" ] && { set -- $_m; _mw=$1; _mh=$2; }
        viewWidth=${_vw:-$_mw}; viewHeight=${_mh:-$_vh}
        case "$(uname -r)" in 3.*) [ -n "$_mw" ] && viewWidth=$_mw ;; esac
        viewVisWidth=${_mw:-$viewWidth}
    fi
    case "$(rot_deg)" in
        90|270) echo "${viewHeight:-1448} ${viewVisWidth:-${viewWidth:-1072}} ${deviceName:-Kindle Voyage}" > "$X/info" ;;
        *)      echo "${viewWidth:-1072} ${viewHeight:-1448} ${deviceName:-Kindle Voyage}" > "$X/info" ;;
    esac
    echo "${MODEL_SUB:-kv}" > "$X/model"
    hwc_prepare
    vdshim_prepare
    chown 0:0 "$X" "$X/ctl" 2>/dev/null || true
    chmod 0755 "$X" "$X/ctl"
    : > "$X/page"; chown 1000:1000 "$X/page" 2>/dev/null; chmod 0644 "$X/page" 2>/dev/null
    : > "$X/fb2";  chown 1000:1000 "$X/fb2"  2>/dev/null; chmod 0664 "$X/fb2"  2>/dev/null
    if y8_enabled; then
        : > "$X/fb.y8"; chown 1000:1000 "$X/fb.y8" 2>/dev/null; chmod 0664 "$X/fb.y8" 2>/dev/null
    fi
    chmod 0644 "$X/info" "$X/model" "$X/hwc.off" "$X/hz" "$X/hwc.dim" "$X/onepage" "$X/rgb565" "$X/y8" "$X/fastio" 2>/dev/null || true
    # Publish minimal upstream OEC E-Ink rules (disables inertial fling/scroll animations in WeRead & EinkBro) if ROM supports ro.vd.oec
    if grep -q '^ro\.vd\.oec=[1-9]' "$R/system/build.prop" 2>/dev/null; then
        printf 'com.tencent.weread.eink OEC_FLING=1;OEC_TOAST=1;OEC_DLGBORDER=1;OEC_SMOOTH=1\ncom.tencent.weread OEC_FLING=1;OEC_TOAST=1;OEC_DLGBORDER=1;OEC_SMOOTH=1\ninfo.plateaukao.einkbro OEC_FLING=1;OEC_TOAST=1;OEC_WBLACK=1\n' > "$X/appoec" 2>/dev/null \
            && chmod 644 "$X/appoec" 2>/dev/null || true
    fi
    kfb_home_chown
    media_lists_publish
}

display_start() {
    [ -x "$VD/bin/veradroid-epd" ] || { t "display: veradroid-epd missing"; return 0; }
    : > "$W/epd.log"
    case "${KFB_SCROLLWFM:-0}" in 1|a2) _sa2=1 ;; *) _sa2=0 ;; esac
    case "$(uname -r 2>/dev/null)" in
        3.*|4.1.*)
            "$VD/bin/veradroid-epd" run "$X/fb" "$X/epd.fifo" "$X/ctl" \
                --w "${viewWidth:-1072}" --h "${viewHeight:-1448}" \
                --contrast "${KFB_CONTRAST:-1.3}" --dither "${KFB_DITHER:-0}" --flash "${KFB_FLASH:-12}" \
                --invert "${KFB_INVERT:-0}" --lightf "${KFB_LIGHTF:-0}" --darken "${KFB_DARKEN:-0}" \
                --y8 "$(y8_enabled && echo 1 || echo 0)" --mode "${KFB_MODE:-1}" --settle "${KFB_SETTLE:-25}" \
                --hold "${KFB_HOLD:-0}" --flip-input 2000 \
                --anim-mode "${KFB_ANIM_MODE:-0}" --anim-dir "${KFB_ANIM_DIR:-2}" --anim-steps "${KFB_ANIM_STEPS:-12}" --anim-min "${KFB_ANIM_MIN:-45}" \
                --scroll-delay "${KFB_SCROLLDELAY:-500}" --scroll-style "${KFB_SCROLLSTYLE:-1}" --scroll-a2 "$_sa2" \
                $(rot_args) >>"$W/epd.log" 2>&1 & ;;
        *)
            _epd_color=
            case "$(uname -r 2>/dev/null)" in 5.*|6.*) _epd_color="--color ${KFB_COLOR:-1}" ;; esac
            "$VD/bin/veradroid-epd" run "$X/fb" "$X/epd.fifo" "$X/ctl" \
                --w "${viewWidth:-1272}" --h "${viewHeight:-1696}" \
                --contrast "${KFB_CONTRAST:-1.3}" --dither "${KFB_DITHER:-3}" --flash "${KFB_FLASH:-8}" \
                --invert "${KFB_INVERT:-0}" --lightf "${KFB_LIGHTF:-0}" --darken "${KFB_DARKEN:-0}" $_epd_color \
                --y8 "$(y8_enabled && echo 1 || echo 0)" --mode "${KFB_MODE:-0}" --settle "${KFB_SETTLE:-40}" \
                --hold "${KFB_HOLD:-0}" --pace "${KFB_PACE:-1}" --clean "${KFB_CLEAN:-240}" \
                --scroll-delay "${KFB_SCROLLDELAY:-240}" --scroll-style "${KFB_SCROLLSTYLE:-1}" --scroll-a2 "$_sa2" \
                --scroll-du "${KFB_SCROLLDU:-240}" --img-gray "${KFB_IMG:-0}" --gcn "${KFB_GCN:-18}" \
                --mono 0 --max-defer 1200 --flip-input 2000 --reagl-min "${KFB_REAGL_MIN:-22}" \
                --anim-mode "${KFB_ANIM_MODE:-0}" --anim-dir "${KFB_ANIM_DIR:-2}" --anim-steps "${KFB_ANIM_STEPS:-12}" --anim-min "${KFB_ANIM_MIN:-45}" \
                --swipe 1 --pwrdown "${KFB_PWRDOWN:-1000}" \
                $(rot_args) >>"$W/epd.log" 2>&1 & ;;
    esac
    _epd_pid=$!
    echo "$_epd_pid" > "$W/epd.pid"
    renice -n "${KFB_EPD_NICE:--8}" "$_epd_pid" >/dev/null 2>&1 || true
    rot_deg > "$W/rotate"
    touch "$W/rotate.live"
    usleep 400000
    chmod 0664 "$X/fb" "$X/fb2" "$X/fb.y8" 2>/dev/null || true
    t "display: epd pid $_epd_pid (${viewWidth:-1072}x${viewHeight:-1448} ${KFB_HZ:-20}Hz mode=${KFB_MODE:-1} settle=${KFB_SETTLE:-25} pace=${KFB_PACE:-0} clean=${KFB_CLEAN:-0} gcn=${KFB_GCN:-0} scroll_du=${KFB_SCROLLDU:-0} color=${KFB_COLOR:-0} onepage=${KFB_ONEPAGE:-1} fastio=${KFB_FASTIO:-2})"
}
display_stop() { alive "$W/epd.pid" && kill "$(cat "$W/epd.pid")" 2>/dev/null; rm -f "$W/epd.pid" "$W/rotate" "$W/rotate.live"; }

hostns() { [ ! -e /proc/self/ns/pid ] || [ ! -e /dev/net/tun ]; }
root_id() { stat -L -c %d:%i "$1/." 2>/dev/null; }
chroot_root() { _ip=$(cat "$W/pid" 2>/dev/null); [ -n "$_ip" ] && root_id "/proc/$_ip/root"; }
chroot_pids() {
    _r=${1:-$(chroot_root)}
    [ "$_r" = "$(root_id /)" ] && _r=
    _devs=" "
    for _l in $(img_loops); do
        _d=$(cat "/sys/block/$_l/dev" 2>/dev/null)
        [ -n "$_d" ] && _devs="$_devs$(( ${_d%%:*} * 256 + ${_d##*:} )) "
    done
    [ -n "$_r" ] || [ "$_devs" != " " ] || return 0
    stat -L -c '%d %i %n' /proc/[0-9]*/root 2>/dev/null | awk -v devs="$_devs" -v r="$_r" '
        { split($3, a, "/"); if (index(devs, " " $1 " ") > 0 || (r != "" && ($1 ":" $2) == r)) print a[3] }' | sort -un
}

fstrim_defuse() {
    [ -d "$SYS/data/system" ] || return 0
    touch "$SYS/data/system/last-fstrim" 2>/dev/null && chown 1000:1000 "$SYS/data/system/last-fstrim" 2>/dev/null
}

sysbin_wrap_mount() {
    for _n in dex2oat cmd; do
        [ -f "$VD/boot/$_n-wrap.sh" ] && [ -x "$R/system/bin/$_n" ] || continue
        mkdir -p "$R/dev/vdbin" || return 0
        if cp "$R/system/bin/$_n" "$R/dev/vdbin/$_n" && cp "$VD/boot/$_n-wrap.sh" "$R/dev/vdbin/$_n-wrap" && \
           chmod 755 "$R/dev/vdbin/$_n" "$R/dev/vdbin/$_n-wrap" && \
           mount --bind "$R/dev/vdbin/$_n-wrap" "$R/system/bin/$_n"; then :
        else rm -f "$R/dev/vdbin/$_n" "$R/dev/vdbin/$_n-wrap"; fi
    done
}

# AlarmManager timerfd patch (prevents handler fallback & wake-alarm EPERM)
ALARMFIX_LIB=system/lib/libandroid_servers.so
ALARMFIX_TAB=154856; ALARMFIX_TAB_OLD=080000000000000009000000070000000100000000000000; ALARMFIX_TAB_NEW=000000000000000007000000070000000100000000000000
ALARMFIX_EPW=52736;  ALARMFIX_EPW_OLD=c2f20005; ALARMFIX_EPW_NEW=aff30080
alarmfix_hex() { dd if="$1" bs=1 skip="$2" count="$3" 2>/dev/null | od -An -v -tx1 | tr -d ' \n'; }
alarmfix_put() { printf "$(awk -v s="$3" 'BEGIN{h="0123456789abcdef";s=tolower(s);for(i=1;i<=length(s);i+=2){v=(index(h,substr(s,i,1))-1)*16+index(h,substr(s,i+1,1))-1;printf "\\%03o",v}}')" | dd of="$1" bs=1 seek="$2" conv=notrunc 2>/dev/null; }
alarmfix_prepare() {
    rm -rf "$W/alarmfix"
    _src=$R/$ALARMFIX_LIB; [ -f "$_src" ] || return 0
    [ "$(alarmfix_hex "$_src" $ALARMFIX_TAB 24)" = $ALARMFIX_TAB_OLD ] && [ "$(alarmfix_hex "$_src" $ALARMFIX_EPW 4)" = $ALARMFIX_EPW_OLD ] || return 0
    mkdir -p "$W/alarmfix" && cp "$_src" "$W/alarmfix/lib.so" || { rm -rf "$W/alarmfix"; return 0; }
    alarmfix_put "$W/alarmfix/lib.so" $ALARMFIX_TAB $ALARMFIX_TAB_NEW
    alarmfix_put "$W/alarmfix/lib.so" $ALARMFIX_EPW $ALARMFIX_EPW_NEW
    chmod 644 "$W/alarmfix/lib.so"
}
alarmfix_mount() {
    [ -s "$W/alarmfix/lib.so" ] || return 0
    mkdir -p "$R/dev/vdlib" && cp "$W/alarmfix/lib.so" "$R/dev/vdlib/libandroid_servers.so" \
        && chmod 644 "$R/dev/vdlib/libandroid_servers.so" \
        && mount --bind "$R/dev/vdlib/libandroid_servers.so" "$R/$ALARMFIX_LIB" \
        && mount -o remount,ro,bind "$R/$ALARMFIX_LIB" 2>/dev/null || true
}

nocap_mount() {
    [ -f "$VD/bin/vdnocap" ] && [ -f "$R/sbin/healthd" ] && [ ! -L "$R/sbin/healthd" ] || return 0
    mkdir -p "$R/dev/vdlib" && cp "$VD/bin/vdnocap" "$R/dev/vdlib/vdnocap" && chmod 755 "$R/dev/vdlib/vdnocap" \
        && : > "$R/dev/vdlib/healthd.real" && mount --bind "$R/sbin/healthd" "$R/dev/vdlib/healthd.real" || return 0
    if "$R/dev/vdlib/vdnocap" /bin/sh -c 'exit 0' 2>/dev/null; then
        mount --bind "$R/dev/vdlib/vdnocap" "$R/sbin/healthd" && return 0
    fi
    umount "$R/dev/vdlib/healthd.real" 2>/dev/null; rm -f "$R/dev/vdlib/vdnocap" "$R/dev/vdlib/healthd.real"
}

binder_repair() {
    _p=$(cat "$W/pid" 2>/dev/null)
    if [ -n "$_p" ] && kill -0 "$_p" 2>/dev/null && [ -d "/proc/$_p/ns/mnt" ]; then
        nsenter -t "$_p" -m -- /bin/sh -c '
            [ -c /dev/binder ] && { chmod 666 /dev/binder 2>/dev/null; exit 0; }
            [ -e /dev/vndbinder ] && { chmod 666 /dev/vndbinder; rm -f /dev/binder; touch /dev/binder; mount --bind /dev/vndbinder /dev/binder && chmod 666 /dev/binder; }
        ' && return 0
    fi
    return 0
}

# Lightweight system-wide font override (bind-mounted fonts.xml, zero rootfs mutation, 2-boot safety guard)
sysfont_host() {
    _fn=${1##*/}
    case "$_fn" in ''|.*|*..*) return 1 ;; esac
    case "${1%/*}" in
        /data/media/0/Fonts|/sdcard/Fonts|/storage/emulated/0/Fonts)
            if [ -f "$KIN_USER/fonts/$_fn" ]; then echo "$KIN_USER/fonts/$_fn"
            else echo "$VD/fonts/$_fn"; fi ;;
        /data/media/0/KindleFonts|/sdcard/KindleFonts|/storage/emulated/0/KindleFonts) echo "/usr/java/lib/fonts/$_fn" ;;
        /system/fonts) echo "$R/system/fonts/$_fn" ;;
        *) return 1 ;;
    esac
}
sysfont_ok() {
    [ -f "$1" ] && [ -r "$1" ] || return 1
    [ "$(wc -c < "$1" 2>/dev/null || echo 0)" -ge 16384 ] || return 1
    case "$(head -c 4 "$1" 2>/dev/null | od -An -tx1 | tr -d ' \n')" in
        00010000|4f54544f|74727565|74746366) ;;
        *) return 1 ;;
    esac
    # Reject variable fonts / CFF2 (unsupported on Android 7.1)
    head -c 4096 "$1" 2>/dev/null | LC_ALL=C tr -c 'A-Za-z0-9' '\n' | grep -Eq 'fvar|CFF2' && return 1
    return 0
}
sysfont_prepare() {
    rm -rf "$W/sysfont"
    _sf=${SYSTEM_FONT:-}
    if [ "$_sf" = auto ]; then
        _sf=
        for _fd in "$KIN_USER/fonts" "$VD/fonts"; do
            [ -d "$_fd" ] || continue
            for _cand in "$_fd"/*.[tT][tT][fF] "$_fd"/*.[oO][tT][fF] "$_fd"/*.[tT][tT][cC]; do
                [ -f "$_cand" ] && { _sf="/sdcard/Fonts/${_cand##*/}"; break 2; }
            done
        done
    fi
    case "$_sf" in ''|default|none) rm -f "$SYS/sysfont.try"; return 0 ;; esac
    _src=$(sysfont_host "$_sf") || return 0
    [ "$(cat "$SYS/sysfont.bad" 2>/dev/null)" = "$_sf" ] && { t "sysfont: skipped known-bad $_sf"; return 0; }
    _try=0
    if [ -f "$SYS/sysfont.try" ] && [ "$(sed -n 2p "$SYS/sysfont.try")" = "$_sf" ]; then
        _try=$(sed -n 1p "$SYS/sysfont.try")
    fi
    case "$_try" in ''|*[!0-9]*) _try=0 ;; esac
    if [ "$_try" -ge 2 ]; then
        printf '%s\n' "$_sf" > "$SYS/sysfont.bad"; rm -f "$SYS/sysfont.try"
        t "sysfont: $_sf failed to boot twice, reverted to stock fonts"
        return 0
    fi
    sysfont_ok "$_src" || { t "sysfont: $_src invalid or unsupported (variable font?)"; return 0; }
    _xml=$R/system/etc/fonts.xml; [ -f "$_xml" ] || return 0
    case "$_src" in
        *.[oO][tT][fF]) _name=system.otf; _idx= ;;
        *.[tT][tT][cC]) _name=system.ttc; _idx=' index="0"' ;;
        *)              _name=system.ttf; _idx= ;;
    esac
    mkdir -p "$W/sysfont" || return 0
    awk -v ref="../../dev/vdfont/$_name" -v idx="$_idx" '
        function fam(a) { return "    <family" a ">\n        <font weight=\"400\" style=\"normal\"" idx ">" ref "</font>\n    </family>" }
        st == 0 && /<family[^>]*name="sans-serif"[ >\/]/ && !/<\/family>/ {
            st = 1
            print "    <family name=\"sans-serif\">"
            print "        <font weight=\"400\" style=\"normal\"" idx ">" ref "</font>"
            print "        <font weight=\"400\" style=\"normal\">Roboto-Regular.ttf</font>"
            print "    </family>"
            print "    <family>"; next
        }
        st == 1 { print; if (/<\/family>/) { st = 2; print fam(" lang=\"zh-Hans\""); print fam(" lang=\"zh-Hant\""); print fam(" lang=\"ja\"") } next }
        { print }
        END { if (st != 2) exit 1 }
    ' "$_xml" > "$W/sysfont/fonts.xml" 2>/dev/null || { rm -rf "$W/sysfont"; return 0; }
    chmod 644 "$W/sysfont/fonts.xml"
    printf '%s\n' "$_src"  > "$W/sysfont/src"
    printf '%s\n' "$_name" > "$W/sysfont/name"
    printf '%s\n' "$_sf"   > "$W/sysfont/android"
    printf '%s\n%s\n' $((_try + 1)) "$_sf" > "$SYS/sysfont.try"
    t "sysfont: $_sf -> $_name (try $((_try + 1)))"
}
sysfont_mount() {
    [ -s "$W/sysfont/fonts.xml" ] && [ -s "$W/sysfont/src" ] || return 0
    _src=$(cat "$W/sysfont/src")
    _name=$(cat "$W/sysfont/name" 2>/dev/null)
    case "$_name" in system.ttf|system.otf|system.ttc) ;; *) _name=system.ttf ;; esac
    _dst=$R/dev/vdfont/$_name
    mkdir -p "$R/dev/vdfont" && chmod 755 "$R/dev/vdfont" || return 0
    _ok=0
    if touch "$_dst" && mount --bind "$_src" "$_dst" 2>/dev/null; then
        mount -o remount,ro,bind "$_dst" 2>/dev/null || true
        _ok=1
    elif cp "$_src" "$_dst" 2>/dev/null && chmod 644 "$_dst" 2>/dev/null; then
        _ok=1
    fi
    if [ "$_ok" = 1 ]; then
        mount --bind "$W/sysfont/fonts.xml" "$R/system/etc/fonts.xml" && return 0
        umount "$_dst" 2>/dev/null || true; rm -f "$_dst"
    fi
    return 0
}

# Block WeRead RDelivery/RConfig/Bugly/Beacon telemetry & silent hot-update hosts
hosts_prepare() {
    _hs=$R/system/etc/hosts
    [ -f "$_hs" ] || return 0
    cp "$_hs" "$W/hosts" 2>/dev/null || return 0
    for _hd in rdelivery.qq.com p.rdelivery.qq.com t.rdelivery.qq.com content.rconfig.qq.com t.rconfig.qq.com otheve.beacon.qq.com android.bugly.qq.com; do
        grep -q "[[:space:]]$_hd\$" "$W/hosts" 2>/dev/null || echo "0.0.0.0 $_hd" >> "$W/hosts"
    done
    chmod 644 "$W/hosts" 2>/dev/null || true
}
hosts_mount() {
    [ -s "$W/hosts" ] && [ -f "$R/system/etc/hosts" ] || return 0
    mount --bind "$W/hosts" "$R/system/etc/hosts" 2>/dev/null || true
}

container_start() {
    echo 0 > /proc/self/oom_score_adj 2>/dev/null
    alarmfix_prepare
    sysfont_prepare
    hosts_prepare
    fstrim_defuse
    if hostns; then
        freezer_setup && freezer_enter
        setsid unshare -m sh "$VD/boot/veradroid.sh" --in-chroot "$KFB_TOUCH" "$KFB_KEYS_VIRT" "$KFB_KEYS" </dev/null >>"$LOG" 2>&1 &
        P=$!
        [ -d "$FZ" ] && freezer_leave
        echo "$P" > "$W/pid"
        echo chroot > "$W/mode"
        t "container started (hostns): init=$P"
        return 0
    fi
    freezer_setup && freezer_enter
    unshare -m -u -i -n -p -f -- sh "$VD/boot/veradroid.sh" --in-ns "$KFB_TOUCH" "$KFB_KEYS_VIRT" "$KFB_KEYS" </dev/null >>"$LOG" 2>&1 &
    _up=$!
    [ -d "$FZ" ] && freezer_leave
    P=
    for _i in 1 2 3 4 5 6 7 8 9 10; do
        read -r P _ < "/proc/$_up/task/$_up/children" 2>/dev/null
        [ -n "$P" ] && break
        usleep 200000
    done
    [ -n "$P" ] || { t "container did not start"; return 1; }
    echo "$P" > "$W/pid"
    echo "$_up" > "$W/unshare.pid"
    t "container started (ns): init=$P"
}

run_in_ns() {
    TOUCH=$1; KEYS=$2; PTKEYS=$3
    mount --make-rprivate / 2>/dev/null
    mount --rbind "$R" "$R" || mount --bind "$R" "$R" || exit 1
    mount -o remount,ro,bind "$R" 2>/dev/null || true
    # Defense-in-depth: if $R/system was shadowed on non-recursive bind fallback, re-mount SquashFS inside ns
    if [ ! -e "$R/system/bin/app_process32" ] && [ ! -e "$R/system/bin/app_process" ] && type sqsh_mount >/dev/null 2>&1; then
        sqsh_mount --in-ns || exit 1
    fi
    [ -d "$R/acct" ] && mount -t tmpfs -o rw,size=64k tmpfs "$R/acct" 2>/dev/null || true
    mount -t tmpfs -o nosuid,mode=755 tmpfs "$R/dev" || exit 1
    for _n in null zero full tty random urandom kmsg fuse; do
        [ -e "/dev/$_n" ] && touch "$R/dev/$_n" && mount --bind "/dev/$_n" "$R/dev/$_n"
    done
    _bok=
    if [ -e /dev/vndbinder ]; then
        chmod 666 /dev/vndbinder
        touch "$R/dev/binder" && mount --bind /dev/vndbinder "$R/dev/binder" && _bok=1
    fi
    if [ -z "$_bok" ] && grep -qw binder /proc/filesystems 2>/dev/null; then
        mkdir -p "$R/dev/binderfs" && mount -t binder binder "$R/dev/binderfs" 2>/dev/null && \
            [ -e "$R/dev/binderfs/binder" ] && ln -sf binderfs/binder "$R/dev/binder" && _bok=1
    fi
    [ -n "$_bok" ] && [ -c "$R/dev/binder" ] || { echo "veradroid: no binder device" >&2; exit 1; }
    chmod 666 "$R/dev/binder" 2>/dev/null || true
    [ -z "${HOSTNS:-}" ] && [ -e /dev/net/tun ] && { touch "$R/dev/tun"; mount --bind /dev/net/tun "$R/dev/tun"; }
    [ -n "${HOSTNS:-}" ] && touch "$R/dev/vdchroot"
    mkdir -p "$R/dev/socket" "$R/dev/input" "$R/dev/kfb" "$R/dev/pts" "$R/dev/__properties__" "$R/dev/vdshm"
    chmod 1777 "$R/dev/vdshm"
    for _d in "$TOUCH" "$KEYS" "$PTKEYS"; do [ -c "$_d" ] && chmod 666 "$_d" 2>/dev/null; done
    [ -n "$TOUCH" ]  && { touch "$R/dev/input/event0"; mount --bind "$TOUCH"  "$R/dev/input/event0"; }
    [ -n "$KEYS" ]   && { touch "$R/dev/input/event1"; mount --bind "$KEYS"   "$R/dev/input/event1"; }
    # Only direct-bind raw page keys when veradroid-input (--ptkeys) is not active; avoids duplicate/raw/repeat events
    [ -n "$PTKEYS" ] && [ -z "$KEYS" ] && { touch "$R/dev/input/event2"; mount --bind "$PTKEYS" "$R/dev/input/event2"; }
    mount --bind "$X" "$R/dev/kfb"
    [ -e /dev/fb0 ] && { touch "$R/dev/fb0"; mount --bind /dev/fb0 "$R/dev/fb0"; }
    mount -t devpts -o mode=620,ptmxmode=666,newinstance devpts "$R/dev/pts" && ln -s pts/ptmx "$R/dev/ptmx"

    mount -t proc proc "$R/proc" || exit 1
    [ -f "$W/cmdline" ] && mount --bind "$W/cmdline" "$R/proc/cmdline"
    [ -z "${HOSTNS:-}" ] && mount --bind "$R/proc/sys/net" "$R/proc/sys/net"
    mount --rbind "$R/proc/sys" "$R/proc/sys" && mount -o remount,ro,bind "$R/proc/sys"
    _f=vm/mmap_rnd_compat_bits; [ -e "/proc/sys/$_f" ] || _f=vm/mmap_rnd_bits
    [ -e "/proc/sys/$_f" ] && mount --bind "/proc/sys/$_f" "$R/proc/sys/$_f" && mount -o remount,rw,bind "$R/proc/sys/$_f"
    for _f in sysrq-trigger cpu/alignment; do
        [ -e "$R/proc/$_f" ] && mount --bind "$R/proc/$_f" "$R/proc/$_f" && mount -o remount,ro,bind "$R/proc/$_f"
    done

    mount -t sysfs -o ro sysfs "$R/sys" || exit 1
    for _d in sys/fs/selinux sys/fs/bpf sys/fs/pstore sys/kernel/tracing; do
        [ -d "$R/$_d" ] && mount -t tmpfs -o ro,size=4k tmpfs "$R/$_d"
    done
    if [ -d "$R/sys/kernel/debug" ] && mount -t tmpfs -o rw,size=4k tmpfs "$R/sys/kernel/debug"; then
        if [ ! -e /proc/wakelocks ]; then
            printf 'name\tactive_count\tevent_count\twakeup_count\texpire_count\tactive_since\ttotal_time\tmax_time\tlast_change\tprevent_suspend_time\nveradroid\t1\t0\t0\t0\t0\t1\t0\t0\t0\n' \
                > "$R/sys/kernel/debug/wakeup_sources" 2>/dev/null && chmod 444 "$R/sys/kernel/debug/wakeup_sources" 2>/dev/null
        fi
        mount -t tmpfs -o remount,ro,size=4k tmpfs "$R/sys/kernel/debug" 2>/dev/null || true
    fi

    mkdir -p "$SYS/data" && mount --bind "$SYS/data" "$R/data" && mount -o remount,bind,nosuid,nodev,noatime "$R/data"
    # Mount tiny RAM tmpfs on WeRead telemetry/log dirs so page-turn logs never stall KV eMMC
    _wx=$R/data/data/com.tencent.weread.eink
    if [ -d "$_wx" ] && [ ! -L "$_wx" ]; then
        _ug=$(stat -c '%u:%g' "$_wx" 2>/dev/null)
        _u=${_ug%%:*}; _g=${_ug#*:}
        case "$_u:$_g" in
            [0-9]*:[0-9]*)
                mkdir -p "$_wx/files/xlog" 2>/dev/null || true
                chown "$_u:$_g" "$_wx/files" "$_wx/files/xlog" 2>/dev/null || true
                chmod 0700 "$_wx/files" "$_wx/files/xlog" 2>/dev/null || true
                for _sp in files/xlog:4m files/tlog:1m files/bugly:1m files/beacon:1m files/mars:1m code_cache:2m; do
                    _rel=${_sp%%:*}; _sz=${_sp#*:}; _d=$_wx/$_rel
                    [ -d "$_d" ] && [ ! -L "$_d" ] && mount -t tmpfs -o "size=$_sz,mode=0700,uid=$_u,gid=$_g" tmpfs "$_d" 2>/dev/null || true
                done ;;
        esac
    fi
    mkdir -p "$R/data/cache" "$R/data/media/0/Books" "$R/data/media/0/Download" "$R/data/local/tmp"
    chmod 777 "$R/data/media" "$R/data/media/0" "$R/data/media/0/Books" "$R/data/media/0/Download" "$R/data/local/tmp" 2>/dev/null
    upload_dir_fix 2>/dev/null
    # Expose Kindle built-in fonts, user custom fonts & screensaver wallpapers (single kinadriod/ folder)
    mkdir -p "$R/data/media/0/KindleFonts" "$R/data/media/0/Fonts" "$R/data/media/0/Screensaver"
    [ -d /usr/java/lib/fonts ] && mount --bind /usr/java/lib/fonts "$R/data/media/0/KindleFonts"
    mkdir -p "$VD/fonts" "$VD/screensaver" "$VD/apks" 2>/dev/null || true
    [ -d "$VD/fonts" ] && mount --bind "$VD/fonts" "$R/data/media/0/Fonts"
    [ -d "$VD/screensaver" ] && mount --bind "$VD/screensaver" "$R/data/media/0/Screensaver"
    mkdir -p "$R/dev/vdsavers" 2>/dev/null || true
    if [ -d "$VD/screensaver" ] && mount --bind "$VD/screensaver" "$R/dev/vdsavers" 2>/dev/null; then
        mount -o remount,ro,bind "$R/dev/vdsavers" 2>/dev/null || true
    fi
    chmod 777 "$R/data/media/0/Fonts" "$R/data/media/0/Screensaver" 2>/dev/null
    sysfont_mount
    hosts_mount
    sysbin_wrap_mount
    alarmfix_mount
    nocap_mount
    umount -l "$R/storage/emulated" 2>/dev/null
    mkdir -p "$R/storage/emulated/0"
    mount --bind "$R/data/media/0" "$R/storage/emulated/0"

    vd_art_stack "$R/system/build.prop"
    exec "$VD/bin/pivot_init" "$R" mnt /init --second-stage
}
