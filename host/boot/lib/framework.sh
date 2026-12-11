# SPDX-License-Identifier: GPL-3.0-or-later
# Minimal Kindle UI pause/stop/restore (supports KV 5.13 soft-float vdkaf-sf & newer armhf Kindles)
FWD=$W/fw
FW_BASE="mtp stored webreader kfxreader kfxview todo tmd rcm archive scanner stackdumpd"
PM_PENDING=/var/local/platform-metrics/pending-notifications

pm_pending_guard() {
    [ -f "$PM_PENDING" ] && [ ! -L "$PM_PENDING" ] || return 0
    _sz=$(wc -c < "$PM_PENDING" 2>/dev/null | tr -d ' ')
    [ "${_sz:-0}" -gt 32768 ] 2>/dev/null || return 0
    tail -c 16384 "$PM_PENDING" 2>/dev/null | sed 1d > "$PM_PENDING.vd" 2>/dev/null \
        && cat "$PM_PENDING.vd" > "$PM_PENDING" 2>/dev/null
    rm -f "$PM_PENDING.vd"
}

vdkaf_bin() {
    if [ -e /lib/ld-linux-armhf.so.3 ]; then echo "$VD/bin/vdkaf"; else echo "$VD/bin/vdkaf-sf"; fi
}
vdkaf_id() {
    echo "$(head -1 /etc/prettyversion.txt 2>/dev/null) $(wc -c < "$(vdkaf_bin)" 2>/dev/null)"
}
vdkaf_start() {
    _vb=$(vdkaf_bin); [ -x "$_vb" ] || return 0
    alive "$W/vdkaf.pid" && return 0
    ( cd / && exec "$_vb" ) </dev/null >>"$W/vdkaf.log" 2>&1 &
    echo $! > "$W/vdkaf.pid"
    t "fw: vdkaf started (pid $!)"
}
vdkaf_stop() {
    _p=$(cat "$W/vdkaf.pid" 2>/dev/null); rm -f "$W/vdkaf.pid"
    [ -n "$_p" ] && kill "$_p" 2>/dev/null || true
}

fw_running() { initctl list 2>/dev/null | awk '$2 ~ /^start\// {print $1}'; }
framework_paused() { [ -f "$FWD/paused" ]; }

fw_services() {
    FW_SERVICES="$FW_BASE"
    [ -f /etc/upstart/statusbar.conf ] && FW_SERVICES="$FW_SERVICES statusbar"
    FW_MODE=$(kindle_ui_mode)
    if [ "$FW_MODE" = stop ]; then
        if [ ! -f /etc/upstart/framework.conf ] || [ ! -x "$(vdkaf_bin)" ] || \
           [ "$(cat "$SYS/vdkaf.bad" 2>/dev/null)" = "$(vdkaf_id)" ]; then
            FW_MODE=keep
        fi
    fi
    [ -f /etc/upstart/kppmainapp.conf ] && { lowmem || [ "$FW_MODE" = stop ]; } && FW_SERVICES="$FW_SERVICES kppmainapp"
    [ "$FW_MODE" = stop ] && [ "${STOP_PILLOW:-1}" = 1 ] && [ -f /etc/upstart/pillow.conf ] && FW_SERVICES="$FW_SERVICES pillow"
    [ "$FW_MODE" = stop ] && FW_SERVICES="$FW_SERVICES framework"
}

fw_clear_restart_counters() {
    for _s in $FW_BASE statusbar pillow kppmainapp framework $(cat "$FWD/stopped" "$FWD/restored" 2>/dev/null); do
        rm -f "/var/run/upstart/$_s.restarts" "/var/local/upstart/$_s.restarts" 2>/dev/null
    done
}

fw_chroot_dedupe() {
    _i=0; while [ $_i -lt 30 ] && initctl status chroot 2>/dev/null | grep -q "start/"; do usleep 200000; _i=$((_i + 1)); done
    for _m in $(awk '$2 ~ "^/var/tmp/chroot/" {print $2}' /proc/mounts | sort | uniq -d); do
        awk -v d="$_m/" 'index($2, d) == 1 { f = 1 } END { exit !f }' /proc/mounts && continue
        _c=$(awk -v m="$_m" '$2 == m' /proc/mounts | wc -l)
        while [ "$_c" -gt 1 ]; do umount -l "$_m" 2>/dev/null || break; _c=$((_c - 1)); done
    done
}

framework_stop() {
    mkdir -p "$FWD" "$SYS" || return 1
    pm_pending_guard
    framework_paused && return 0
    FB_STRIDE=$(cat "$FB/stride" 2>/dev/null)
    FB_PANY=$(cut -d, -f2 "$FB/pan" 2>/dev/null)
    FB_ROWS=$(sed -n 's/.*x\([0-9]*\)p.*/\1/p' "$FB/modes" 2>/dev/null | head -1)
    [ -n "$FB_STRIDE" ] && [ -n "$FB_ROWS" ] || { t "fw: cannot read fb geometry"; return 1; }
    echo "$FB_STRIDE $FB_PANY $FB_ROWS" > "$FWD/geom"
    dd if=/dev/fb0 of="$SYS/kindle-screen.raw" bs="$FB_STRIDE" skip="$FB_PANY" count="$FB_ROWS" 2>/dev/null
    cat /proc/sys/kernel/core_pattern > "$FWD/core_pattern" 2>/dev/null
    : > "$FWD/stopped"; rm -f "$FWD/stopdone" "$FWD/abort"; touch "$FWD/paused"
    echo "|/bin/true" > /proc/sys/kernel/core_pattern 2>/dev/null
    fw_services
    fw_running > "$FWD/running0"
    case " $FW_SERVICES " in
        *" kppmainapp "*)
            if grep -qx kppmainapp "$FWD/running0"; then
                echo kppmainapp >> "$FWD/stopped"
                vd_timeout 10 stop kppmainapp >/dev/null 2>&1 || true
            fi ;;
    esac
    lipc-set-prop com.lab126.pillow disableEnablePillow disable 2>/dev/null
    killall -STOP awesome volumd 2>/dev/null
    if [ "$FW_MODE" = freeze ]; then
        killall -STOP KPPMainApp 2>/dev/null && echo KPPMainApp > "$FWD/frozen.procs" || true
    fi
    DISPLAY=:0 xinput disable kindle-input-pt 2>/dev/null
    [ -n "${FRAMEWORK_AFTER_SAVE:-}" ] && eval "$FRAMEWORK_AFTER_SAVE"
    echo "$FW_MODE" > "$FWD/mode"
    (
        _run=" $(tr '\n' ' ' < "$FWD/running0") "
        for _s in $FW_SERVICES; do
            case "$_run" in *" $_s "*)
                grep -qx "$_s" "$FWD/stopped" || echo "$_s" >> "$FWD/stopped"
                ( stop "$_s" >/dev/null 2>&1 ) & ;;
            esac
        done
        wait
        fw_clear_restart_counters
        if [ "$FW_MODE" = stop ] && [ ! -f "$FWD/abort" ]; then
            _i=0; while pidof cvm >/dev/null 2>&1 && [ $_i -lt 20 ] && [ ! -f "$FWD/abort" ]; do usleep 250000; _i=$((_i + 1)); done
            vdkaf_start
            _i=0; _ok=
            while [ $_i -lt 12 ]; do
                alive "$W/vdkaf.pid" && [ "$(lipc-get-prop com.lab126.kaf frameworkStarted 2>/dev/null)" = 1 ] && { _ok=1; break; }
                [ -f "$FWD/abort" ] && { _ok=abort; break; }
                sleep 1; _i=$((_i + 1))
            done
            if [ -z "$_ok" ]; then
                t "fw: vdkaf failed self-test, restoring framework"
                vdkaf_stop; echo stopfail > "$FWD/mode"
                vdkaf_id > "$SYS/vdkaf.bad" 2>/dev/null
                rm -f /var/run/upstart/framework.restarts /var/local/upstart/framework.restarts 2>/dev/null
                start framework >/dev/null 2>&1
            fi
        fi
        touch "$FWD/stopdone"
    ) &
    echo $! > "$FWD/stopper"
    t "fw: paused (mode=$FW_MODE)"
}

launcher_ensure() {
    [ -f "$VD/entries/kinadriod.sh" ] || return 0
    for _d in /mnt/base-us/documents /mnt/us/documents; do
        [ -d "$_d" ] && [ ! -f "$_d/kinadriod.sh" ] && \
            cp -f "$VD/entries/kinadriod.sh" "$_d/kinadriod.sh" 2>/dev/null && chmod 755 "$_d/kinadriod.sh" 2>/dev/null
    done
    _le_f="/mnt/us/documents/kinadriod.sh"
    [ -f "$_le_f" ] || return 0
    if command -v sqlite3 >/dev/null 2>&1 && [ -f /var/local/cc.db ]; then
        _le_n=$(sqlite3 /var/local/cc.db "select count(*) from Entries where p_location='$_le_f'" 2>/dev/null)
        [ -n "$_le_n" ] && [ "$_le_n" -gt 0 ] 2>/dev/null && return 0
    fi
    # Single-file rescan ONLY (NEVER doFullScan, which re-scans /mnt/us/fonts and risks bookshelf catalog races!)
    lipc-set-prop com.lab126.scanner reScanFile "$_le_f" >/dev/null 2>&1 || true
}

framework_start() {
    pm_pending_guard
    framework_paused || return 0
    if [ ! -f "$FWD/stopdone" ] && [ -f "$FWD/stopper" ]; then
        touch "$FWD/abort"
        _i=0; while [ ! -f "$FWD/stopdone" ] && [ $_i -lt 50 ]; do usleep 200000; _i=$((_i + 1)); done
        [ -f "$FWD/stopdone" ] || { _sp=$(cat "$FWD/stopper" 2>/dev/null); [ -n "$_sp" ] && kill "$_sp" 2>/dev/null; }
    fi
    set -- $(cat "$FWD/geom" 2>/dev/null)
    if [ -f "$SYS/kindle-screen.raw" ] && [ -n "$1" ]; then
        dd if="$SYS/kindle-screen.raw" of=/dev/fb0 bs="$1" seek="$2" count="$3" 2>/dev/null
    fi
    [ -x "$FBINK" ] && "$FBINK" -q -s 2>/dev/null
    DISPLAY=:0 xinput enable kindle-input-pt 2>/dev/null
    if [ -s "$FWD/frozen.procs" ]; then
        for _fp in $(cat "$FWD/frozen.procs" 2>/dev/null); do
            killall -CONT "$_fp" 2>/dev/null || true
        done
    fi
    killall -CONT awesome 2>/dev/null
    if grep -qx mtp "$FWD/stopped" 2>/dev/null; then
        rm -f /var/run/upstart/mtp.restarts /var/local/upstart/mtp.restarts 2>/dev/null
        start mtp >/dev/null 2>&1
        _mi=0; while [ $_mi -lt 15 ]; do
            lipc-get-prop com.lab126.mtp isMtpStarted >/dev/null 2>&1; [ $? = 3 ] || break
            usleep 200000; _mi=$((_mi + 1))
        done
    fi
    killall -CONT volumd 2>/dev/null
    if grep -qx pillow "$FWD/stopped" 2>/dev/null; then
        rm -f /var/run/upstart/pillow.restarts /var/local/upstart/pillow.restarts 2>/dev/null
        vd_timeout 10 start pillow >/dev/null 2>&1 || true
    fi
    lipc-set-prop com.lab126.pillow disableEnablePillow enable 2>/dev/null
    fw_clear_restart_counters
    _nofw=; case "$(cat "$FWD/mode" 2>/dev/null)" in stop|stopfail) _nofw=1 ;; esac
    _svc=
    for _s in $(cat "$FWD/stopped" 2>/dev/null); do
        case "$_s" in framework) continue ;; kppmainapp) [ -n "$_nofw" ] && continue ;; esac
        _svc="$_svc $_s"
    done
    if [ -n "$_nofw" ]; then
        vdkaf_stop
        killall vdkaf vdkaf-sf 2>/dev/null || true
        ( grep -qx framework "$FWD/stopped" 2>/dev/null && start framework >/dev/null 2>&1
          for _s in $_svc; do start "$_s" >/dev/null 2>&1; done ) &
        splash_progress "正在返回 Kindle 书架..." 45 0
        _i=0
        while [ $_i -lt 90 ]; do
            if [ -f /etc/upstart/kppmainapp.conf ]; then
                lipc-probe com.lab126.KPPMainApp 2>/dev/null | grep -qw go && break
            else
                [ "$(lipc-get-prop com.lab126.kaf frameworkStarted 2>/dev/null)" = 1 ] && break
            fi
            _ep=$((45 + _i * 5))
            [ "$_ep" -gt 95 ] && _ep=95
            splash_progress "正在返回 Kindle 书架..." "$_ep" 0
            sleep 2; _i=$((_i + 1))
        done
        splash_progress "正在返回 Kindle 书架..." 100 0
        if [ -s "$FWD/running0" ]; then
            _now=" $(fw_running | tr '\n' ' ') "
            for _s in $(cat "$FWD/running0"); do
                case "$_now" in *" $_s "*) continue ;; esac
                rm -f "/var/run/upstart/$_s.restarts" "/var/local/upstart/$_s.restarts" 2>/dev/null
                echo "$_s" >> "$FWD/restored"
                vd_timeout 10 start "$_s" >/dev/null 2>&1 || true
            done
        fi
        fw_chroot_dedupe
    else
        for _s in $_svc; do vd_timeout 15 start "$_s" >/dev/null 2>&1 || true; done
    fi
    launcher_ensure 2>/dev/null || true
    sleep 1
    if [ -f /etc/upstart/kppmainapp.conf ]; then
        lipc-set-prop com.lab126.appmgrd start "app://com.lab126.KPPMainApp?view=KPP_HOME" 2>/dev/null
    else
        lipc-set-prop com.lab126.appmgrd start "app://com.lab126.booklet.home" 2>/dev/null
    fi
    [ -f "$FWD/core_pattern" ] && cat "$FWD/core_pattern" > /proc/sys/kernel/core_pattern 2>/dev/null
    rm -rf "$FWD"
    # Only re-index the single kinadriod.sh entry if missing in cc.db (NEVER call doFullScan 1!)
    ( cd / && setsid sh -c 'sleep 10; [ -f "$1" ] || exit 0; if command -v sqlite3 >/dev/null 2>&1 && [ -f /var/local/cc.db ]; then _n=$(sqlite3 /var/local/cc.db "$2" 2>/dev/null); [ -n "$_n" ] && [ "$_n" -gt 0 ] 2>/dev/null && exit 0; fi; lipc-set-prop com.lab126.scanner reScanFile "$1" >/dev/null 2>&1 || true' sh "/mnt/us/documents/kinadriod.sh" "select count(*) from Entries where p_location='/mnt/us/documents/kinadriod.sh'" </dev/null >/dev/null 2>&1 & )
    t "fw: kindle ui resumed"
}
