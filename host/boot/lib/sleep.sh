# SPDX-License-Identifier: GPL-3.0-or-later
# Minimal Kindle powerd sleep/wake handler with smart transparent-PNG wallpaper rotation
# Supports:
#   SAVER_MODE=rotate      rotate images in veradroid-mini/screensaver/ (transparent PNGs auto-overlay current page!)
#   SAVER_MODE=one         pin a single wallpaper (SAVER_ONE=filename)
#   SAVER_MODE=transparent keep current reading page as screensaver (pure transparent sleep)
#   SAVER_MODE=kindle      rotate Kindle built-in screensavers only

_saver_setting() { # key default
    _v=
    [ -r "$X/settings" ] && _v=$(sed -n "s/^$1=//p" "$X/settings" 2>/dev/null | tail -1)
    [ -n "$_v" ] || { [ -r "$SYS/settings.conf" ] && _v=$(sed -n "s/^$1=//p" "$SYS/settings.conf" 2>/dev/null | tail -1 | sed "s/^'//;s/'$//"); }
    echo "${_v:-$2}"
}

_saver_has_alpha() {
    case "$(dd if="$1" bs=1 skip=1 count=3 2>/dev/null)" in PNG) ;; *) return 1 ;; esac
    _ct=$(dd if="$1" bs=1 skip=25 count=1 2>/dev/null | od -An -tu1 2>/dev/null | tr -d ' ')
    [ "$_ct" = 4 ] || [ "$_ct" = 6 ] && return 0
    [ "$_ct" = 3 ] && dd if="$1" bs=4096 count=1 2>/dev/null | grep -q tRNS && return 0
    return 1
}

_saver_restore_page() {
    [ -p "$X/epd.fifo" ] && alive "$W/epd.pid" || return 0
    rm -f "$X/ctl/sleep"
    epd_send REDRAW >/dev/null 2>&1
    usleep 300000 2>/dev/null || true
    touch "$X/ctl/sleep"
}

_saver_draw() { # file allow_transparent(0|1)
    _f=$1; _tr=${2:-1}
    if [ -x "$FBINK" ]; then
        if [ "$_tr" = 1 ] && _saver_has_alpha "$_f"; then
            # Restore Android's current reading page first, then alpha-overlay PNG WITHOUT -c so page shines through!
            _saver_restore_page
            { "$FBINK" -q -g "file=$_f,w=-1,h=-1,halign=center,valign=center" >/dev/null 2>&1 \
                || "$FBINK" -q -i "$_f" -g w=-2,h=-2,halign=CENTER,valign=CENTER >/dev/null 2>&1; } \
                && return 0
        else
            { "$FBINK" -q -c -g "file=$_f,w=-1,h=-1,halign=center,valign=center" >/dev/null 2>&1 \
                || "$FBINK" -q -c -f -i "$_f" -g w=-2,h=-2,halign=CENTER,valign=CENTER >/dev/null 2>&1; } \
                && return 0
        fi
    fi
    case "$(dd if="$_f" bs=1 skip=1 count=3 2>/dev/null)" in
        PNG) /usr/sbin/eips -g "$_f" >/dev/null 2>&1 && return 0 ;;
    esac
    return 1
}

screensaver_show() {
    _mode=$(_saver_setting SAVER_MODE rotate)
    _trans=$(_saver_setting KFB_SAVER_TRANS 1)
    _one=$(_saver_setting SAVER_ONE "")

    # Pure transparent mode: keep current reading page on screen
    if [ "$_mode" = transparent ]; then
        _saver_restore_page
        t "screensaver: transparent (keeping current page)"
        return 0
    fi

    _list=$W/saver.list
    : > "$_list"
    _user=0

    # Pinned single wallpaper mode
    if [ "$_mode" = one ] && [ -n "$_one" ]; then
        for _d in "$VD/screensaver" "$SYS/data/media/0/Screensaver"; do
            if [ -f "$_d/$_one" ]; then
                echo "$_d/$_one" >> "$_list"
                _user=1
                break
            fi
        done
    fi

    # User wallpaper rotation list (kinadriod/screensaver)
    if [ "$_mode" != kindle ] && [ ! -s "$_list" ]; then
        for _d in "$VD/screensaver" "$SYS/data/media/0/Screensaver"; do
            [ -d "$_d" ] || continue
            # Avoid scanning same directory twice when bind-mounted
            [ "$_d" = "$SYS/data/media/0/Screensaver" ] && [ "$_d" -ef "$VD/screensaver" ] 2>/dev/null && continue
            for _f in "$_d"/*; do
                [ -f "$_f" ] || continue
                case "$_f" in
                    */default.png|*/default.PNG) continue ;;
                    *.[pP][nN][gG]|*.[jJ][pP][gG]|*.[jJ][pP][eE][gG]|*.[bB][mM][pP])
                        echo "$_f" >> "$_list"; _user=1 ;;
                esac
            done
        done
    fi

    # Fallback to Kindle built-in screensavers when user folder is empty or mode=kindle
    if [ ! -s "$_list" ]; then
        for _f in /usr/share/blanket/screensaver/bg_ss*.png; do
            [ -f "$_f" ] && echo "$_f" >> "$_list"
        done
        [ ! -s "$_list" ] && [ -f "$VD/screensaver/default.png" ] && echo "$VD/screensaver/default.png" >> "$_list"
    fi

    _n=$(wc -l < "$_list" 2>/dev/null | tr -d ' ')
    [ "${_n:-0}" -gt 0 ] || { splash "已休眠" 44; return 0; }

    # Persistent rotation index across sleeps & reboots
    _idx_f=$SYS/saver.index
    [ -d "$SYS" ] || _idx_f=$W/saver.index
    _i=$(cat "$_idx_f" 2>/dev/null || echo 0)
    case "$_i" in ''|*[!0-9]*) _i=0 ;; esac

    _allow_tr=0
    [ "$_user" = 1 ] && [ "$_trans" = 1 ] && _allow_tr=1

    _k=0
    while [ $_k -lt "$_n" ] && [ $_k -lt 6 ]; do
        _k=$((_k + 1))
        _i=$(( (_i % _n) + 1 ))
        _img=$(sed -n "${_i}p" "$_list")
        [ -n "$_img" ] || continue
        if _saver_draw "$_img" "$_allow_tr"; then
            echo "$_i" > "$_idx_f" 2>/dev/null || true
            t "screensaver: [$_i/$_n] ${_img##*/} (trans=$_allow_tr)"
            return 0
        fi
    done
    splash "已休眠" 44
}

sleep_raw_state() {
    _out=$(vd_timeout 8 lipc-get-prop -s com.lab126.powerd state 2>/dev/null)
    _rc=$?
    if [ -n "$_out" ]; then echo "$_out"
    elif [ $_rc -ne 0 ]; then echo __TIMEOUT__; fi
}

sleep_state() {
    case "$(sleep_raw_state)" in
        screenSaver|screenSaverOn|suspended|suspending|sleeping|readyToSuspend) echo saver ;;
        active|charging) echo active ;;
    esac
}

sleep_apply() {
    _cur=$(cat "$W/sleep.cur" 2>/dev/null)
    case "$1" in
        saver)
            echo saver > "$W/sleep.cur"
            [ "$_cur" = saver ] && return 0
            if [ -f "$W/read.start" ]; then
                read -r _ _rpkg < "$W/read.start" 2>/dev/null || true
                [ -n "$_rpkg" ] && printf '%s\n' "$_rpkg" > "$W/read.paused" 2>/dev/null || true
            fi
            read_stats_stop 2>/dev/null || true
            touch "$X/ctl/sleep"
            usleep 250000
            screensaver_show
            if pkg_busy; then
                rm -f "$W/saver_frozen"; touch "$W/saver_nofreeze"
            elif android_freeze; then
                rm -f "$W/saver_nofreeze"; touch "$W/saver_frozen"
            else
                rm -f "$W/saver_frozen"; touch "$W/saver_nofreeze"
            fi
            # Cut KV PagePress sensor & frontlight LED power immediately during pre-suspend window
            page_keys_sleep 2>/dev/null || true
            fl_off_sysfs 2>/dev/null || true
            _sb=$(lipc-get-prop com.lab126.powerd battLevel 2>/dev/null)
            t "sleep: saver ($([ -f "$W/saver_frozen" ] && echo frozen || echo running)) batt=${_sb:-?}%" ;;
        active)
            cpu_gov_restore 2>/dev/null || true
            cpu_gov_tune_on 2>/dev/null || true
            echo active > "$W/sleep.cur"
            if [ "$_cur" != saver ] && [ ! -f "$W/saver_frozen" ] && [ ! -f "$W/saver_nofreeze" ] && [ ! -f "$X/ctl/sleep" ]; then
                return 0
            fi
            page_keys_wake 2>/dev/null || true
            if [ -f "$W/saver_frozen" ] || [ "$(freezer_state)" != THAWED ]; then
                android_thaw 2>/dev/null || true
            fi
            rm -f "$W/saver_frozen" "$W/saver_nofreeze"
            [ -f "$W/splash.on" ] && return 0
            rm -f "$X/ctl/sleep"
            [ -x "$VD/bin/veradroid-epd" ] && ! alive "$W/epd.pid" && display_start 3>&-
            epd_send FULL
            net_refresh_on_wake
            if [ -f "$W/read.paused" ]; then
                _rpkg=$(cat "$W/read.paused" 2>/dev/null | tr -d ' \r\n')
                rm -f "$W/read.paused" 2>/dev/null || true
                _fgw=$(cat "$X/fg" 2>/dev/null | tr -d ' \r\n')
                [ -n "$_rpkg" ] && [ "$_fgw" = "$_rpkg" ] && read_stats_start "$_rpkg" 2>/dev/null || true
            fi
            # If user turned frontlight off, squash KV's wake dim-LED (FL_LIPC0_DIM=1) back to true 0
            if [ -f "$W/fl.off" ] || [ "$(lipc-get-prop com.lab126.powerd flIntensity 2>/dev/null)" = 0 ]; then
                ( usleep 250000 2>/dev/null || true; fl_off_sysfs ) </dev/null >/dev/null 2>&1 3>&- &
            fi
            _sb1=$(lipc-get-prop com.lab126.powerd battLevel 2>/dev/null)
            t "sleep: active (thawed) batt=${_sb1:-?}%" ;;
    esac
}

sleep_poll_saver() {
    _i=0; _to=0
    while kill -0 "$me" 2>/dev/null && [ -f "$W/sleep.pid" ]; do
        read -r _c < "$W/sleep.cur" 2>/dev/null
        [ "$_c" = saver ] || [ -f "$W/saver_frozen" ] || return 0
        if [ $_i -lt 60 ]; then sleep 1; _i=$((_i + 1)); else sleep 2; fi
        [ -f "$W/sleep.pid" ] || return 1
        case "$(sleep_raw_state)" in
            active|charging) sleep_apply active; return 0 ;;
            __TIMEOUT__)
                _to=$((_to + 1))
                [ $_to -ge 3 ] && { sleep_apply active; return 0; } ;;
            *) _to=0 ;;
        esac
    done
    return 1
}

sleep_watch() {
    rm -f "$W/sleep.cur"
    me=$(exec sh -c 'echo $PPID')
    _s=$(sleep_state); [ -n "$_s" ] && sleep_apply "$_s"
    _fifo=$W/sleep.ev.$me
    if command -v lipc-wait-event >/dev/null 2>&1 && { rm -f "$_fifo"; mkfifo "$_fifo" 2>/dev/null; }; then
        while kill -0 "$me" 2>/dev/null && [ -f "$W/sleep.pid" ]; do
            read -r _cur < "$W/sleep.cur" 2>/dev/null
            rm -f "$_fifo"; mkfifo "$_fifo" 2>/dev/null || break
            exec 3<>"$_fifo"
            _kp=
            _ev=
            if [ "$_cur" = saver ] || [ -f "$W/saver_frozen" ]; then
                # Event-driven wait while locked: ZERO polling & ZERO timers so powerd enters true Suspend-to-RAM (mem)
                ( lipc-wait-event com.lab126.powerd outOfScreenSaver,exitingScreenSaver </dev/null >&3 2>/dev/null; echo __EOF__ >&3 ) </dev/null >/dev/null 2>&1 &
                _lw=$!
            else
                ( lipc-wait-event com.lab126.powerd goingToScreenSaver,outOfScreenSaver,exitingScreenSaver </dev/null >&3 2>/dev/null; echo __EOF__ >&3 ) </dev/null >/dev/null 2>&1 &
                _lw=$!
                ( sleep 60; echo __TICK__ >&3 ) </dev/null >/dev/null 2>&1 &
                _kp=$!
            fi
            while read -r _ev _ <&3; do
                kill -0 "$me" 2>/dev/null || break
                case "$_ev" in
                    goingToScreenSaver) sleep_apply saver; break ;;
                    outOfScreenSaver|exitingScreenSaver) sleep_apply active; break ;;
                    __TICK__|__EOF__) break ;;
                esac
            done
            if [ -n "$_kp" ]; then
                for _c in $(pgrep -P "$_kp" 2>/dev/null); do kill -9 "$_c" 2>/dev/null; done
                kill -9 "$_kp" 2>/dev/null
                wait "$_kp" 2>/dev/null
            fi
            for _c in $(pgrep -P "$_lw" 2>/dev/null); do kill -9 "$_c" 2>/dev/null; done
            kill -9 "$_lw" 2>/dev/null
            wait "$_lw" 2>/dev/null
            exec 3>&-
            [ -f "$W/sleep.pid" ] || break
            _st=$(sleep_state)
            read -r _cur < "$W/sleep.cur" 2>/dev/null
            [ -n "$_st" ] && [ "$_st" != "$_cur" ] && sleep_apply "$_st"
            [ "$_ev" = __EOF__ ] && [ "$_cur" = saver ] && sleep 2
        done
        rm -f "$_fifo"
        return 0
    fi
    while [ -f "$W/sleep.pid" ]; do
        _s=$(sleep_state); [ -n "$_s" ] && sleep_apply "$_s"
        sleep 2
    done
}

sleep_watch_stop() {
    _sp=$(cat "$W/sleep.pid" 2>/dev/null); [ -n "$_sp" ] || return 0
    for _c in $(pgrep -P "$_sp" 2>/dev/null); do
        for _gc in $(pgrep -P "$_c" 2>/dev/null); do kill "$_gc" 2>/dev/null; done
        kill "$_c" 2>/dev/null
    done
    kill "$_sp" 2>/dev/null
    rm -f "$W/sleep.pid" "$W/sleep.ev."*
}
