# SPDX-License-Identifier: GPL-3.0-or-later
# Ultra-slim 2-App Manager, After-Boot, FIFO Command Listener & 60s Zero-JVM Watchdog

adb_sh() {
    [ -f "$W/idlefz" ] && [ -w "$FZ/freezer.state" ] && { echo THAWED > "$FZ/freezer.state" 2>/dev/null; rm -f "$W/idlefz"; }
    _pref=$(vd_in) || return 1
    [ -n "$_pref" ] || return 1
    ( vd_art_stack
      $_pref /system/bin/sh -c "export PATH=/system/bin:/system/xbin ANDROID_DATA=/data ANDROID_ROOT=/system; $*" )
}

adb_sh_t() {
    [ -f "$W/idlefz" ] && [ -w "$FZ/freezer.state" ] && { echo THAWED > "$FZ/freezer.state" 2>/dev/null; rm -f "$W/idlefz"; }
    _tt=$1; shift
    _pref=$(vd_in) || return 1
    [ -n "$_pref" ] || return 1
    ( vd_art_stack
      vd_timeout "$_tt" $_pref /system/bin/sh -c "export PATH=/system/bin:/system/xbin ANDROID_DATA=/data ANDROID_ROOT=/system; $*" )
}

ensure_installd_dirs() {
    mkdir -p "$SYS/data/misc/profiles/cur/0" "$SYS/data/misc/profiles/ref" \
             "$SYS/data/data" "$SYS/data/app" "$SYS/data/app-lib" "$SYS/data/dalvik-cache" 2>/dev/null
    chown 1000:1000 "$SYS/data/misc/profiles" "$SYS/data/misc/profiles/cur" \
                    "$SYS/data/misc/profiles/cur/0" "$SYS/data/misc/profiles/ref" 2>/dev/null
    chmod 0771 "$SYS/data/misc/profiles" "$SYS/data/misc/profiles/cur" \
               "$SYS/data/misc/profiles/cur/0" "$SYS/data/misc/profiles/ref" \
               "$SYS/data/data" "$SYS/data/app" 2>/dev/null
}

pkg_installed() {
    grep -q "^$1 " "$SYS/data/system/packages.list" 2>/dev/null
}

# Zero-JVM discovery of installed user APKs from /data/app/<pkg>-*/base.apk
list_user_apps() {
    [ -d "$SYS/data/app" ] || return 0
    for _d in "$SYS/data/app"/*; do
        [ -d "$_d" ] && [ -f "$_d/base.apk" ] || continue
        _bn=${_d##*/}
        _pkg=${_bn%-[0-9]*}
        case "$_pkg" in
            ''|com.veradroid.mini|com.veradroid.ime|*[!A-Za-z0-9_.]*) continue ;;
        esac
        pkg_installed "$_pkg" && echo "$_pkg"
    done | sort -u
}

# Sync up to 2 installed user apps into APP_1 / APP_2 / ACTIVE_APP and publish to /dev/kfb
sync_dual_apps() {
    _list=$(list_user_apps)
    _a1=; _a2=
    # Preserve user-configured APP_1/APP_2 if still installed
    [ -n "${APP_1:-}" ] && printf '%s\n' "$_list" | grep -qx "$APP_1" && _a1=$APP_1
    [ -n "${APP_2:-}" ] && [ "$APP_2" != "$_a1" ] && printf '%s\n' "$_list" | grep -qx "$APP_2" && _a2=$APP_2
    for _p in $_list; do
        [ "$_p" = "$_a1" ] || [ "$_p" = "$_a2" ] && continue
        if [ -z "$_a1" ]; then _a1=$_p
        elif [ -z "$_a2" ]; then _a2=$_p
        fi
    done
    APP_1=$_a1
    APP_2=$_a2
    if [ -z "${ACTIVE_APP:-}" ] || ! printf '%s\n' "$_list" | grep -qx "$ACTIVE_APP"; then
        ACTIVE_APP=${APP_1:-$APP_2}
    fi
    SINGLE_APP=$ACTIVE_APP
    vd_conf_set "$SYS/settings.conf" APP_1 "$APP_1" 2>/dev/null || true
    vd_conf_set "$SYS/settings.conf" APP_2 "$APP_2" 2>/dev/null || true
    vd_conf_set "$SYS/settings.conf" ACTIVE_APP "$ACTIVE_APP" 2>/dev/null || true
    vd_conf_set "$SYS/settings.conf" SINGLE_APP "$SINGLE_APP" 2>/dev/null || true
    settings_publish
    # Write machine-readable app list for MiniPanelActivity
    if [ -d "$X/ctl" ]; then
        printf '%s\n' "$_list" > "$X/ctl/apps.tmp" 2>/dev/null \
            && chmod 644 "$X/ctl/apps.tmp" 2>/dev/null \
            && mv -f "$X/ctl/apps.tmp" "$X/ctl/apps" 2>/dev/null || rm -f "$X/ctl/apps.tmp"
    fi
}

# Track packages currently undergoing AOT acceleration in /dev/kfb/ctl/aot.busy (blocks launch until ready)
aot_busy_set() {
    [ -d "$X/ctl" ] || return 0
    if [ $# -eq 0 ]; then
        rm -f "$X/ctl/aot.busy" 2>/dev/null || true
    else
        printf '%s\n' "$@" > "$X/ctl/aot.busy.tmp" 2>/dev/null \
            && chmod 644 "$X/ctl/aot.busy.tmp" 2>/dev/null \
            && mv -f "$X/ctl/aot.busy.tmp" "$X/ctl/aot.busy" 2>/dev/null || rm -f "$X/ctl/aot.busy.tmp"
    fi
}

# Launch target app; when DUAL_APP_EXCLUSIVE=1, force-stop running other user apps to free 100% RAM
launch_app() {
    _target=$1
    _mode=${2:-switch}
    case "$_target" in ''|none|default|*[!A-Za-z0-9_.]*) return 1 ;; esac
    pkg_installed "$_target" || return 1
    if [ -f "$X/ctl/installing.apk" ] || { [ -f "$X/ctl/aot.busy" ] && grep -qxE "(\*|$_target)" "$X/ctl/aot.busy" 2>/dev/null; }; then
        t "apps: blocked launch of $_target while installing/accelerating"
        return 1
    fi
    if [ "${DUAL_APP_EXCLUSIVE:-1}" = 1 ]; then
        _kills=
        for _other in $(list_user_apps); do
            [ "$_other" = "$_target" ] && continue
            pkg_pids "$_other" >/dev/null 2>&1 && _kills="$_kills am force-stop $_other;"
        done
        # Reclaim VeraIME (~15-20 MB RAM) when switching into WeRead reading mode (only if running)
        if [ "$_target" = "com.tencent.weread.eink" ] && pkg_pids com.veradroid.ime >/dev/null 2>&1; then
            _kills="$_kills am force-stop com.veradroid.ime;"
        fi
        [ -n "$_kills" ] && adb_sh_t 15 "$_kills" >/dev/null 2>&1 || true
    fi
    ACTIVE_APP=$_target
    SINGLE_APP=$_target
    LAST_READ_PKG=$_target
    vd_conf_set "$SYS/settings.conf" ACTIVE_APP "$_target" 2>/dev/null || true
    vd_conf_set "$SYS/settings.conf" SINGLE_APP "$_target" 2>/dev/null || true
    vd_conf_set "$SYS/settings.conf" LAST_READ_PKG "$_target" 2>/dev/null || true
    read_stats_start "$_target"
    [ -d "$X" ] && printf '%s\n' "$_target" > "$X/fg" 2>/dev/null || true
    [ -d "$X" ] && touch "$X/lasttouch" 2>/dev/null || true
    settings_publish
    status_write
    # On cold boot, KioskActivity already launches SINGLE_APP in-process (zero extra JVM!).
    # Wait briefly for it before falling back to monkey.
    _running=0
    if [ "$_mode" = boot ]; then
        _w=0
        while [ $_w -lt 8 ]; do
            pkg_pids "$_target" >/dev/null 2>&1 && { _running=1; break; }
            usleep 500000; _w=$((_w + 1))
        done
    fi
    if [ "$_running" = 0 ]; then
        adb_sh_t 15 "monkey -p $_target -c android.intent.category.LAUNCHER 1" >/dev/null 2>&1 || true
        _w=0
        while [ $_w -lt 8 ]; do
            pkg_pids "$_target" >/dev/null 2>&1 && break
            usleep 500000; _w=$((_w + 1))
        done
    fi
    app_protect "$_target"
    t "apps: launched $_target (mode=$_mode exclusive=${DUAL_APP_EXCLUSIVE:-1})"
}

switch_app() {
    sync_dual_apps
    if [ -z "$APP_1" ]; then
        adb_sh_t 10 'am start -n com.veradroid.mini/.InstallPromptActivity' >/dev/null 2>&1 || true
        return 0
    fi
    if [ -z "$APP_2" ]; then
        launch_app "$APP_1"
        return 0
    fi
    if [ "$ACTIVE_APP" = "$APP_1" ]; then
        _next=$APP_2
    else
        _next=$APP_1
    fi
    epd_send BADGE 900 t switch "SWITCH|切换应用" 2>/dev/null || true
    launch_app "$_next"
}

apk_install_file() { # $1 = host path to apk
    _src=$1
    [ -f "$_src" ] || return 1
    _sz=$(wc -c < "$_src" 2>/dev/null | tr -d ' ')
    [ "${_sz:-0}" -ge 1024 ] 2>/dev/null || { t "apps: skip tiny/empty ${_src##*/}"; return 1; }
    # ZIP header check (PK\x03\x04)
    case "$(dd if="$_src" bs=4 count=1 2>/dev/null | od -An -tx1 | tr -d ' \n')" in
        504b0304) ;;
        *) t "apps: not a valid APK (${_src##*/})"; mv -f "$_src" "$_src.failed" 2>/dev/null; return 1 ;;
    esac
    ensure_installd_dirs
    mkdir -p "$SYS/data/local/tmp" 2>/dev/null
    read -r _mp _ < /proc/self/stat 2>/dev/null || _mp=$$
    echo "$_mp" > "$W/installing"
    printf '1\n' > "$X/ctl/installing.apk" 2>/dev/null || true
    cp -f "$_src" "$SYS/data/local/tmp/vdinst.apk" || { rm -f "$SYS/data/local/tmp/vdinst.apk" "$W/installing"; return 1; }
    adb_sh_t 10 'setprop pm.dexopt.install verify-at-runtime' >/dev/null 2>&1 || true
    t "apps: installing ${_src##*/} (${_sz} bytes)..."
    _res=$(adb_sh_t 300 "cmd package install -r -d -g -S $_sz < /data/local/tmp/vdinst.apk" 2>&1 | tr '\r\n' ' ')
    case "$_res" in
        *INSTALL_FAILED_VERSION_DOWNGRADE*|*INSTALL_FAILED_UPDATE_INCOMPATIBLE*)
            _old=$(printf '%s' "$_res" | sed -n 's/.*Package \([A-Za-z][A-Za-z0-9_.]*\) .*/\1/p' | head -1)
            if [ -n "$_old" ] && pkg_installed "$_old"; then
                adb_sh_t 30 "cmd package uninstall $_old" >/dev/null 2>&1 || true
                _res=$(adb_sh_t 300 "cmd package install -r -g -S $_sz < /data/local/tmp/vdinst.apk" 2>&1 | tr '\r\n' ' ')
            fi ;;
    esac
    rm -f "$W/installing" "$SYS/data/local/tmp/vdinst.apk"
    t "apps: install ${_src##*/} -> $_res"
    case "$_res" in
        *Success*)
            rm -f "$_src" 2>/dev/null || mv -f "$_src" "$_src.installed" 2>/dev/null
            return 0 ;;
        *)
            mv -f "$_src" "$_src.failed" 2>/dev/null || true
            printf '%s\n' "$_res" > "$_src.failed.txt" 2>/dev/null || true
            return 1 ;;
    esac
}

install_pending_apks() {
    _did=0
    _seen=" "
    for _dir in "$VD/apks" /mnt/us/kinadriod/apks "$VD/apps" "$SYS/preinstall"; do
        [ -d "$_dir" ] && [ ! -L "$_dir" ] || continue
        for _apk in "$_dir"/*.apk; do
            [ -f "$_apk" ] || continue
            _bn=${_apk##*/}
            case "$_bn" in MiniStub.apk|VeraHome.apk|VeraIME.apk) continue ;; esac
            _sz=$(wc -c < "$_apk" 2>/dev/null | tr -d ' ')
            _key="${_bn}:${_sz}"
            case "$_seen" in
                *" $_key "*)
                    rm -f "$_apk" 2>/dev/null || true
                    continue ;;
            esac
            if apk_install_file "$_apk"; then
                _did=1
                _seen="$_seen$_key "
            fi
        done
    done
    [ "$_did" = 1 ] && adb_sh_t 10 'cmd package set-home-activity com.veradroid.mini/.KioskActivity' >/dev/null 2>&1 || true
    sync_dual_apps
    # Auto-accelerate any newly installed APK immediately; lock newly installed apps BEFORE clearing installing.apk (0ms gap!)
    if [ "$_did" = 1 ] && [ "${APP_COMPILE:-smart}" != off ]; then
        _pend=
        for _pkg in $(list_user_apps); do
            _dir=$(ls -d "$SYS/data/app/$_pkg"-* 2>/dev/null | head -1)
            _tag=${_dir##*/}
            [ -n "$_tag" ] && [ "$(cat "$SYS/data/.vd-aot-speed-$_pkg" 2>/dev/null)" = "$_tag" ] && continue
            _pend="$_pend $_pkg"
        done
        if [ -n "$_pend" ]; then
            aot_busy_set $_pend
            rm -f "$X/ctl/installing.apk" 2>/dev/null || true
            ( aot_compile_all 0 ) </dev/null >>"$LOG" 2>&1 &
            return 0
        fi
    fi
    rm -f "$X/ctl/installing.apk" 2>/dev/null || true
}

# One-time verified component slimming for WeRead E-Ink (disables :seg extra JVM, push, tinker hot-update, natmem)
weread_slim_once() {
    pkg_installed com.tencent.weread.eink || return 0
    [ -f "$SYS/data/.vd-weread-slim" ] && return 0
    adb_sh_t 45 '
        for c in \
            com.tencent.rmonitor.natmem.NatMemReceiver \
            com.tencent.android.tpush.service.XGVipPushService \
            com.tencent.android.tpush.XGPushReceiver \
            com.tencent.android.tpush.rpc.XGRemoteService \
            com.tencent.tinker.lib.service.TinkerPatchService \
            com.tencent.tinker.lib.service.TinkerPatchForeService \
            com.tencent.rfix.lib.engine.TinkerResultService \
            com.xiaomi.push.service.XMPushService \
            com.xiaomi.push.service.XMJobService \
            com.xiaomi.push.service.receivers.PingReceiver \
            com.huawei.hms.support.api.push.service.HmsMsgService \
            com.tencent.weread.reader.segment.aidl.SegmentService; do
            pm disable-user --user 0 "com.tencent.weread.eink/$c" >/dev/null 2>&1
        done
    ' >/dev/null 2>&1 && : > "$SYS/data/.vd-weread-slim" 2>/dev/null && t "apps: slimmed 12 WeRead background/push/:seg components" || true
}

# Lightweight cache cap for WeRead image/http cache (>80MB) and EinkBro WebView (>40MB) on boot
app_cache_guard() {
    _wc=$SYS/data/data/com.tencent.weread.eink/cache
    if [ -d "$_wc" ]; then
        _wsz=$(du -sk "$_wc/image_cache" "$_wc/http_cache" 2>/dev/null | awk '{s+=$1} END{print s+0}')
        if [ "${_wsz:-0}" -gt 81920 ] 2>/dev/null; then
            rm -rf "$_wc/image_cache"/* "$_wc/http_cache"/* "$_wc"/okhttp*/* 2>/dev/null || true
            t "apps: trimmed WeRead image/http cache (${_wsz}KB)"
        fi
    fi
    _ec=$SYS/data/data/info.plateaukao.einkbro/cache
    if [ -d "$_ec" ] && [ "$(du -sk "$_ec" 2>/dev/null | awk '{print $1+0}')" -gt 40960 ] 2>/dev/null; then
        rm -rf "$_ec/WebView/Default/HTTP Cache"/* "$_ec/org.chromium.android_webview"/* 2>/dev/null || true
        t "apps: trimmed EinkBro WebView HTTP cache"
    fi
}

# Ensure VeraIME is enabled & set as default IME (zero-JVM marker check on normal boots)
ensure_vera_ime() {
    pkg_installed com.veradroid.ime || return 0
    [ -f "$SYS/data/.vd-ime-ok" ] && return 0
    _ime='com.veradroid.ime/.VeraImeService'
    if grep -q "$_ime" "$SYS/data/system/users/0/settings_secure.xml" 2>/dev/null; then
        : > "$SYS/data/.vd-ime-ok" 2>/dev/null
        return 0
    fi
    adb_sh_t 15 "settings put secure enabled_input_methods '$_ime'; settings put secure default_input_method '$_ime'" >/dev/null 2>&1 \
        && : > "$SYS/data/.vd-ime-ok" 2>/dev/null \
        && t "apps: VeraIME enabled as default IME" || true
}

# Smart one-time background AOT compilation (native ARM speed without stalling active reading)
_aot_charging() {
    for _ps in /sys/class/power_supply/*/status; do
        [ -r "$_ps" ] || continue
        case "$(cat "$_ps" 2>/dev/null)" in Charging|Full) return 0 ;; esac
    done
    return 1
}
_aot_mem_ok() {
    _ma=$(awk '/^MemAvailable:/{print int($2/1024); f=1} /^MemFree:/{mf=$2} /^Buffers:/{bf=$2} /^Cached:/{ca=$2} END{if(!f) print int((mf+bf+ca)/1024)}' /proc/meminfo 2>/dev/null)
    [ "${_ma:-0}" -ge "${1:-120}" ] 2>/dev/null
}
# Short CPU performance boost (full 996 MHz for N seconds) -> drops into 792 MHz eco-voltage reading cap
cpu_launch_boost() {
    _sec=${1:-18}
    ( cpu_freq_cap_restore 2>/dev/null || true
      cpu_gov_set performance 2>/dev/null || true
      sleep "$_sec"
      [ -f "$W/aot.running" ] && exit 0
      cpu_gov_restore 2>/dev/null || true
      cpu_gov_tune_on 2>/dev/null || true
      cpu_freq_cap_on 2>/dev/null || true ) </dev/null >>"$LOG" 2>&1 &
}

# Gently pre-warm WeRead's AOT odex & native .so libs into RAM page cache while on desktop
weread_prewarm() {
    for _d in "$SYS/data/app"/com.tencent.weread.eink-*; do
        [ -d "$_d" ] || continue
        nice -n 19 cat "$_d"/oat/arm/base.odex "$_d"/lib/arm/*.so >/dev/null 2>&1 || true
        break
    done
}

# Check whether all installed user apps have already been full-speed AOT compiled
aot_all_done() {
    _apps=$(list_user_apps)
    [ -n "$_apps" ] || return 1
    for _pkg in $_apps; do
        _dir=$(ls -d "$SYS/data/app/$_pkg"-* 2>/dev/null | head -1)
        _tag=${_dir##*/}
        [ -n "$_tag" ] && [ "$(cat "$SYS/data/.vd-aot-speed-$_pkg" 2>/dev/null)" = "$_tag" ] || return 1
    done
    return 0
}

# One-time full native ARM AOT compile for ALL installed user apps (skips already-compiled unless --force)
aot_compile_all() {
    _force=${1:-0}
    [ -f "$W/aot.running" ] && { epd_send BADGE 1500 t aot "AOT|AOT RUNNING..." 2>/dev/null || true; return 0; }
    _apps=$(list_user_apps)
    [ -n "$_apps" ] || return 0
    _todo=
    for _pkg in $_apps; do
        _dir=$(ls -d "$SYS/data/app/$_pkg"-* 2>/dev/null | head -1)
        _tag=${_dir##*/}
        if [ "$_force" != 1 ] && [ -n "$_tag" ] && [ "$(cat "$SYS/data/.vd-aot-speed-$_pkg" 2>/dev/null)" = "$_tag" ]; then
            continue
        fi
        _todo="$_todo $_pkg"
    done
    if [ -z "$_todo" ]; then
        aot_busy_set
        epd_send BADGE 2000 t aot "DONE|ALL APPS READY" 2>/dev/null || true
        status_write
        return 0
    fi
    : > "$W/aot.running"
    aot_busy_set $_todo
    status_write
    _tot=$(printf '%s\n' $_todo | wc -l | tr -d ' ')
    _idx=0
    _ok=0
    _rem="$_todo"
    cpu_freq_cap_restore 2>/dev/null || true
    cpu_gov_set performance 2>/dev/null || true
    for _pkg in $_todo; do
        _p=$(cat "$W/pid" 2>/dev/null); [ -n "$_p" ] && kill -0 "$_p" 2>/dev/null || break
        _idx=$((_idx + 1))
        aot_busy_set $_rem
        epd_send BADGE 2500 t aot "AOT|AOT ${_idx}/${_tot}..." 2>/dev/null || true
        t "aot: full speed AOT compiling $_pkg ($_idx/$_tot)..."
        _out=$(adb_sh_t 600 "renice 10 \$\$ >/dev/null 2>&1; cmd package compile -m speed -f $_pkg" 2>&1 | tr '\r\n' ' ')
        t "aot: $_pkg -> $_out"
        case "$_out" in
            *Success*)
                _dir=$(ls -d "$SYS/data/app/$_pkg"-* 2>/dev/null | head -1)
                printf '%s\n' "${_dir##*/}" > "$SYS/data/.vd-aot-speed-$_pkg" 2>/dev/null
                _ok=$((_ok + 1)) ;;
        esac
        _next_rem=
        for _rp in $_rem; do [ "$_rp" = "$_pkg" ] || _next_rem="$_next_rem $_rp"; done
        _rem=$_next_rem
        aot_busy_set $_rem
    done
    aot_busy_set
    rm -f "$W/aot.running"
    cpu_gov_restore 2>/dev/null || true
    cpu_gov_tune_on 2>/dev/null || true
    cpu_freq_cap_on 2>/dev/null || true
    status_write
    if [ "$_ok" -gt 0 ]; then
        epd_send BADGE 2500 t aot "DONE|AOT OK (${_ok}/${_tot})" 2>/dev/null || true
    else
        epd_send BADGE 2000 t aot "ERR|AOT FAILED" 2>/dev/null || true
    fi
}

aot_weread_full() { aot_compile_all 0; }

aot_compile_bg() {
    case "${APP_COMPILE:-smart}" in off|0|none) return 0 ;; esac
    sleep 20
    _p=$(cat "$W/pid" 2>/dev/null)
    [ -n "$_p" ] && kill -0 "$_p" 2>/dev/null || return 0
    [ -f "$W/frozen" ] || [ -f "$W/saver_frozen" ] || [ -f "$W/aot.running" ] && return 0

    # App-agnostic auto-AOT: automatically compile ANY newly installed user app (WeRead, Jinjiang, Qidian, EinkBro, etc.)
    _apps=$(list_user_apps)
    [ -n "$_apps" ] || return 0
    _need=
    for _pkg in $_apps; do
        _dir=$(ls -d "$SYS/data/app/$_pkg"-* 2>/dev/null | head -1)
        _tag=${_dir##*/}
        [ -n "$_tag" ] && [ "$(cat "$SYS/data/.vd-aot-speed-$_pkg" 2>/dev/null)" = "$_tag" ] && continue
        _need="$_need $_pkg"
    done
    [ -n "$_need" ] || return 0
    _aot_mem_ok 100 || return 0

    : > "$W/aot.running"
    aot_busy_set $_need
    status_write
    _rem="$_need"
    for _pkg in $_need; do
        _p=$(cat "$W/pid" 2>/dev/null); [ -n "$_p" ] && kill -0 "$_p" 2>/dev/null || break
        [ -f "$W/frozen" ] || [ -f "$W/saver_frozen" ] && break
        aot_busy_set $_rem
        t "aot: auto-compiling $_pkg (speed, nice 12)..."
        _out=$(adb_sh_t 600 "renice 12 \$\$ >/dev/null 2>&1; cmd package compile -m speed -f $_pkg" 2>&1 | tr '\r\n' ' ')
        t "aot: $_pkg -> $_out"
        case "$_out" in
            *Success*)
                _dir=$(ls -d "$SYS/data/app/$_pkg"-* 2>/dev/null | head -1)
                printf '%s\n' "${_dir##*/}" > "$SYS/data/.vd-aot-speed-$_pkg" 2>/dev/null ;;
        esac
        _next_rem=
        for _rp in $_rem; do [ "$_rp" = "$_pkg" ] || _next_rem="$_next_rem $_rp"; done
        _rem=$_next_rem
        aot_busy_set $_rem
    done
    aot_busy_set
    rm -f "$W/aot.running"
    status_write
}

trust_unlock() {
    adb_sh_t 15 'service call trust 5' >/dev/null 2>&1 || true
}

after_boot() {
    binder_repair 2>/dev/null || true
    _t0=$(cut -d. -f1 /proc/uptime 2>/dev/null || echo 0)
    _p0=$(cat "$W/pid" 2>/dev/null)
    _bpct=44
    while :; do
        P=$(cat "$W/pid" 2>/dev/null)
        [ -n "$P" ] && kill -0 "$P" 2>/dev/null || return 0
        [ -z "$_p0" ] || [ "$P" = "$_p0" ] || return 0
        [ "$(adb_sh_t 10 'getprop sys.boot_completed' 2>/dev/null | tr -d '\r\n')" = 1 ] && break
        _el=$(( $(cut -d. -f1 /proc/uptime 2>/dev/null || echo 0) - _t0 ))
        [ $_el -ge 900 ] && { cpu_gov_restore 2>/dev/null || true; t "after_boot: timeout (${_el}s)"; return 0; }
        # Smooth boot progress bar (44% -> 94% over ~25s typical boot)
        _bpct=$((44 + _el * 2))
        [ "$_bpct" -gt 94 ] && _bpct=94
        [ -f "$W/splash.on" ] && splash_progress "正在启动 kinadriod..." "$_bpct" 0
        sleep 2
    done
    t "after_boot: boot_completed in $(( $(cut -d. -f1 /proc/uptime 2>/dev/null || echo 0) - _t0 ))s"
    [ -f "$W/splash.on" ] && splash_progress "正在启动 kinadriod..." 100 0
    rm -f "$SYS/sysfont.try" 2>/dev/null || true
    cut -d. -f1 /proc/uptime > "$W/booted"
    rm -f "$W/splash.on" "$X/ctl/sleep"
    epd_send FULL

    # One-time Android DB setup (avoids spawning JVMs on subsequent boots)
    if [ ! -f "$SYS/data/.vd-ultraslim-init" ] && grep -q 'name="window_animation_scale" value="0"' "$SYS/data/system/users/0/settings_global.xml" 2>/dev/null; then
        : > "$SYS/data/.vd-ultraslim-init" 2>/dev/null || true
    fi
    if [ ! -f "$SYS/data/.vd-ultraslim-init" ]; then
        adb_sh_t 90 '
            settings put global hide_error_dialogs 1
            settings put global show_first_crash_dialog 0
            settings put global show_restart_in_crash_dialog 0
            settings put global device_provisioned 1
            settings put secure user_setup_complete 1
            settings put secure install_non_market_apps 1
            settings put secure backup_enabled 0
            settings put global wifi_scan_always_enabled 0
            settings put global window_animation_scale 0
            settings put global transition_animation_scale 0
            settings put global animator_duration_scale 0
            cmd package set-home-activity com.veradroid.mini/.KioskActivity >/dev/null 2>&1
            pm disable-user --user 0 android.ext.services >/dev/null 2>&1
            true
        ' >/dev/null 2>&1 && : > "$SYS/data/.vd-ultraslim-init" 2>/dev/null || true
    fi

    # Run non-blocking post-boot tuning asynchronously so desktop & first app launch have ZERO stall!
    (
        _stop_audio=
        [ "${SINGLE_APP_AUDIO:-1}" != 1 ] && _stop_audio="stop audioserver;"
        _fs_cmd=
        [ -n "${FONT_SCALE:-}" ] && _fs_cmd="settings put system font_scale $FONT_SCALE;"
        adb_sh_t 12 "${_stop_audio} stop mediaserver; stop drmserver; setprop pm.dexopt.install verify-at-runtime; setprop pm.dexopt.bg-dexopt verify-at-runtime; service call activity 51 i32 ${PROC_LIMIT:-2}; service call trust 5; appops set com.veradroid.mini SYSTEM_ALERT_WINDOW allow; ${_fs_cmd}" >/dev/null 2>&1 || true
        lmk_tune
        dns_apply
        app_cache_guard
    ) </dev/null >>"$LOG" 2>&1 &

    kfb_home_chown
    ensure_installd_dirs

    # Make standard storage dirs writable for apps
    mkdir -p "$SYS/data/media/0/Android/data" "$SYS/data/media/0/Download" "$SYS/data/media/0/Books" "$SYS/data/media/0/Screensaver" "$SYS/data/local/tmp" 2>/dev/null
    chmod 777 "$SYS/data/media" "$SYS/data/media/0" "$SYS/data/media/0/Android" "$SYS/data/media/0/Android/data" \
              "$SYS/data/media/0/Download" "$SYS/data/media/0/Books" "$SYS/data/media/0/Screensaver" 2>/dev/null
    # WebView software rasterizer flags (no GPU on Kindle)
    if [ -f "$R/system/lib/libGLESv2_vdnull.so" ]; then
        echo "webview --skip-gpu-data-loading --disable-accelerated-video-decode --disable-webrtc-hw-encoding --disable-webrtc-hw-decoding --disable-accelerated-2d-canvas --disable-webgl --disable-gpu-rasterization" > "$SYS/data/local/tmp/webview-command-line"
    else
        echo "webview --skip-gpu-data-loading --disable-gpu" > "$SYS/data/local/tmp/webview-command-line"
    fi
    chmod 644 "$SYS/data/local/tmp/webview-command-line" 2>/dev/null

    # Install any APKs dropped in kinadriod/apks/
    install_pending_apks
    ensure_vera_ime
    weread_slim_once

    # Land directly on the flat minimalist E-Ink desktop (KioskActivity) showing installed app icons
    if [ -n "${REQ_APP:-}" ] && pkg_installed "$REQ_APP"; then
        launch_app "$REQ_APP" boot
    else
        [ -d "$X" ] && printf 'com.veradroid.mini\n' > "$X/fg" 2>/dev/null || true
        t "apps: desktop ready (kinadriod flat e-ink home)"
    fi

    # Pre-warm WeRead odex/.so in background on low-RAM Kindles (KV); on 1GB KC avoid competing with first launch I/O
    if lowmem_ram 2>/dev/null; then
        ( weread_prewarm ) </dev/null >/dev/null 2>&1 &
    fi
    # If frontlight is 0 at boot, squash KV hardware dim LED (FL_LIPC0_DIM=1) to true 0
    _fl0=$(lipc-get-prop com.lab126.powerd flIntensity 2>/dev/null)
    if [ "$_fl0" = 0 ]; then
        : > "$W/fl.off" 2>/dev/null || true
        fl_off_sysfs
    fi
    cpu_launch_boost 12
    status_write
    ( weread_covers_sync ) </dev/null >/dev/null 2>&1 &
    # Start smart one-time background AOT optimizer
    ( aot_compile_bg ) </dev/null >>"$LOG" 2>&1 &
}

# --- Host Exit / Stop / Restart ---
log_release() { exec >>/tmp/kinadriod-stop.log 2>&1; }
do_stop() { t "stop requested"; log_release; sh "$VD/boot/stop.sh" >/dev/null 2>&1; exit 0; }
do_restart() {
    t "restart requested"; touch "$W/restarting"
    log_release
    # Double-fork + setsid reparents the restart runner to PID 1 with no open FDs on $SYS ($LOG),
    # so stop.sh cleanly kills cmd_listen and unmounts $SYS without EBUSY / loop-still-busy.
    (
        cd /
        for _fd in $(ls /proc/$$/fd 2>/dev/null); do
            case "$_fd" in 0|1|2|*[!0-9]*) ;; *) eval "exec $_fd>&-" 2>/dev/null || true ;; esac
        done
        _rs_cmd='sleep 1; sh "$1/boot/stop.sh" >>/tmp/kinadriod-restart.log 2>&1; exec sh "$1/boot/veradroid.sh" </dev/null >/dev/null 2>&1'
        if command -v setsid >/dev/null 2>&1; then
            setsid sh -c "$_rs_cmd" sh "$VD" </dev/null >>/tmp/kinadriod-restart.log 2>&1 &
        else
            sh -c "$_rs_cmd" sh "$VD" </dev/null >>/tmp/kinadriod-restart.log 2>&1 &
        fi
    ) </dev/null >/dev/null 2>&1 &
    exit 0
}

typing_mode_set() {
    _tm_on=${1:-0}
    _oldp=$(cat "$W/typing.pid" 2>/dev/null || true)
    [ -n "$_oldp" ] && kill "$_oldp" 2>/dev/null || true
    rm -f "$W/typing.pid" 2>/dev/null || true
    if [ "$_tm_on" = 1 ]; then
        : > "$W/typing.on" 2>/dev/null || true
        # Upstream veradroid-epd values: MONO 128 (pure B&W threshold), MAXDEFER 0 (no 1.2s flush), FAST 120000 (native fast mode)
        cpu_gov_set performance 2>/dev/null || true
        for _ip in $(pkg_pids com.veradroid.ime 2>/dev/null); do
            renice -5 "$_ip" >/dev/null 2>&1 || renice -n -5 -p "$_ip" >/dev/null 2>&1 || true
        done
        epd_send SET "${KFB_CONTRAST:-1.3}" 0 0 "${KFB_INVERT:-0}" 2 10 0 0
        epd_send HOLD 0
        epd_send MONO 128
        epd_send MAXDEFER 0
        epd_send FAST 120000
        # 120s safety timeout so typing mode can never stay stuck if dialog closes abnormally
        ( sleep 120; [ -f "$W/typing.on" ] && typing_mode_set 0 ) </dev/null >/dev/null 2>&1 &
        echo $! > "$W/typing.pid" 2>/dev/null || true
    else
        [ -f "$W/typing.on" ] || return 0
        rm -f "$W/typing.on" 2>/dev/null || true
        cpu_gov_restore 2>/dev/null || true
        cpu_gov_tune_on 2>/dev/null || true
        settings_load
        # Wait for VeraIME hide animation to finish completely on single-core KV, then full-clear keyboard ghosting
        usleep 750000 2>/dev/null || sleep 1
        epd_send FAST 0
        epd_send SET "$KFB_CONTRAST" "$KFB_DITHER" "$KFB_FLASH" "$KFB_INVERT" "$KFB_MODE" "$KFB_SETTLE" "${KFB_LIGHTF:-0}" "${KFB_DARKEN:-0}"
        epd_send HOLD "${KFB_HOLD:-70}"
        epd_send_scroll
        epd_send FULL
    fi
}

op_state_set() {
    [ -d "$X/ctl" ] || return 0
    _op_tmp="$X/ctl/op.state.tmp.$$"
    {
        for _kv in "$@"; do
            printf '%s\n' "$_kv"
        done
    } > "$_op_tmp" 2>/dev/null \
        && chmod 644 "$_op_tmp" 2>/dev/null \
        && mv -f "$_op_tmp" "$X/ctl/op.state" 2>/dev/null \
        || rm -f "$_op_tmp" 2>/dev/null
}

_dir_kb() {
    _dk_sum=0
    for _dk_p in "$@"; do
        [ -d "$_dk_p" ] || continue
        _dk_v=$(du -sk "$_dk_p" 2>/dev/null | awk '{print $1+0; exit}')
        _dk_sum=$((_dk_sum + ${_dk_v:-0}))
    done
    echo "$_dk_sum"
}

_fmt_kb() {
    awk -v k="${1:-0}" 'BEGIN { if (k >= 1024) printf "%.1f MB", k / 1024.0; else printf "%d KB", k }'
}

clear_cache_action() {
    _cc_nonce=${1:-0}
    _cc_target=${2:-all}
    op_state_set "nonce=$_cc_nonce" "state=running" "msg=正在清理缓存，请稍候..."
    _cc_freed_kb=0
    if [ "$_cc_target" = "all" ]; then
        _df0=$(df -Pk "$SYS" 2>/dev/null | awk 'NR==2{print $3+0; exit}')
        _host_kb0=$(_dir_kb "$VD/tmp")
        for _pkg in $(list_user_apps); do
            [ -n "$_pkg" ] || continue
            rm -rf "$SYS/data/data/$_pkg/cache"/* "$SYS/data/data/$_pkg/code_cache"/* \
                   "$SYS/data/media/0/Android/data/$_pkg/cache"/* 2>/dev/null || true
        done
        rm -rf "$SYS/data/anr"/* "$SYS/data/tombstones"/* "$SYS/data/local/tmp"/*.apk \
               "$SYS/cache"/* "$VD/tmp"/* 2>/dev/null || true
        for _lf in "$VD/logs"/*.log; do
            [ -f "$_lf" ] || continue
            case "$(basename "$_lf")" in battery.log) continue ;; esac
            rm -f "$_lf" 2>/dev/null || true
        done
        adb_sh_t 10 "pm trim-caches 512M" >/dev/null 2>&1 || true
        sync 2>/dev/null || true
        _df1=$(df -Pk "$SYS" 2>/dev/null | awk 'NR==2{print $3+0; exit}')
        _host_kb1=$(_dir_kb "$VD/tmp")
        _d_sys=$(( ${_df0:-0} - ${_df1:-0} )); [ "$_d_sys" -lt 0 ] && _d_sys=0
        _d_host=$(( ${_host_kb0:-0} - ${_host_kb1:-0} )); [ "$_d_host" -lt 0 ] && _d_host=0
        _cc_freed_kb=$((_d_sys + _d_host))
        _fmt=$(_fmt_kb "$_cc_freed_kb")
        t "apps: cleared all caches (freed $_fmt)"
        status_write
        op_state_set "nonce=$_cc_nonce" "state=done" "msg=已清除 kinadriod 全部缓存，释放 $_fmt（登录与书籍数据完好保留）"
    else
        case "$_cc_target" in ''|*[!A-Za-z0-9_.]*)
            op_state_set "nonce=$_cc_nonce" "state=error" "msg=应用包名无效"
            return 1 ;;
        esac
        _d1="$SYS/data/data/$_cc_target/cache"
        _d2="$SYS/data/data/$_cc_target/code_cache"
        _d3="$SYS/data/media/0/Android/data/$_cc_target/cache"
        _kb0=$(_dir_kb "$_d1" "$_d2" "$_d3")
        rm -rf "$_d1"/* "$_d2"/* "$_d3"/* 2>/dev/null || true
        sync 2>/dev/null || true
        _kb1=$(_dir_kb "$_d1" "$_d2" "$_d3")
        _cc_freed_kb=$(( ${_kb0:-0} - ${_kb1:-0} ))
        [ "$_cc_freed_kb" -lt 0 ] && _cc_freed_kb=0
        _fmt=$(_fmt_kb "$_cc_freed_kb")
        t "apps: cleared cache for $_cc_target (freed $_fmt)"
        status_write
        op_state_set "nonce=$_cc_nonce" "state=done" "msg=已清除缓存，释放 $_fmt（账号与阅读数据已保留）"
    fi
}

do_uninstall_kinadriod() {
    t "uninstall kinadriod requested"
    cp -f "$VD/boot/uninstall.sh" /tmp/kinadriod-uninstall.sh 2>/dev/null || return 1
    chmod 755 /tmp/kinadriod-uninstall.sh 2>/dev/null || true
    log_release
    (
        cd /
        for _fd in $(ls /proc/$$/fd 2>/dev/null); do
            case "$_fd" in 0|1|2|*[!0-9]*) ;; *) eval "exec $_fd>&-" 2>/dev/null || true ;; esac
        done
        if command -v setsid >/dev/null 2>&1; then
            setsid sh /tmp/kinadriod-uninstall.sh </dev/null >/tmp/kinadriod-uninstall.log 2>&1 &
        else
            sh /tmp/kinadriod-uninstall.sh </dev/null >/tmp/kinadriod-uninstall.log 2>&1 &
        fi
    ) </dev/null >/dev/null 2>&1 &
    exit 0
}

do_resize_sys() {
    _rz_mb=$1
    case "$_rz_mb" in ''|*[!0-9]*) return 1 ;; esac
    t "resize system image requested -> ${_rz_mb}MB"
    cp -f "$VD/boot/resize.sh" /tmp/kinadriod-resize.sh 2>/dev/null || return 1
    chmod 755 /tmp/kinadriod-resize.sh 2>/dev/null || true
    log_release
    (
        cd /
        for _fd in $(ls /proc/$$/fd 2>/dev/null); do
            case "$_fd" in 0|1|2|*[!0-9]*) ;; *) eval "exec $_fd>&-" 2>/dev/null || true ;; esac
        done
        _rz_cmd='sleep 1; exec sh /tmp/kinadriod-resize.sh "$1"'
        if command -v setsid >/dev/null 2>&1; then
            setsid sh -c "$_rz_cmd" sh "$_rz_mb" </dev/null >/tmp/kinadriod-resize.log 2>&1 &
        else
            sh -c "$_rz_cmd" sh "$_rz_mb" </dev/null >/tmp/kinadriod-resize.log 2>&1 &
        fi
    ) </dev/null >/dev/null 2>&1 &
    exit 0
}
do_exit() {
    touch "$W/exit.ack" 2>/dev/null
    mkdir "$W/exiting" 2>/dev/null || return 0
    t "return to kindle requested"
    # Snapshot crash/warning logcat & host CPU/RAM state to USB-visible kinadriod/logs/ before container stops (0 idle cost)
    mkdir -p "$VD/logs" 2>/dev/null || true
    {
        echo "=== $(date '+%Y-%m-%d %H:%M:%S') load=$(cat /proc/loadavg 2>/dev/null) ==="
        free -m 2>/dev/null || head -n 6 /proc/meminfo 2>/dev/null
        echo "--- SWAPS ---"
        cat /proc/swaps 2>/dev/null
        echo "--- LOOP DIO ---"
        for _df in /sys/block/loop*/loop/dio; do [ -r "$_df" ] && echo "$_df=$(cat "$_df" 2>/dev/null) ($(cat "${_df%/dio}/backing_file" 2>/dev/null))"; done
        echo "--- TOP ---"
        top -bn1 2>/dev/null | head -n 25 || ps w 2>/dev/null | head -n 30
    } > "$VD/logs/host-diag.log" 2>/dev/null || true
    adb_sh_t 3 'echo "=== CRASH ==="; logcat -d -b crash -t 50 2>/dev/null; echo "=== DISPLAYED ==="; logcat -d -t 40 ActivityManager:I *:S 2>/dev/null | grep -E "START|Displayed|ANR|Died|Force" | tail -n 30; echo "=== MAIN(W/E) ==="; logcat -d -t 80 *:W 2>/dev/null' > "$VD/logs/android-last.log" 2>/dev/null || true
    log_release
    sh "$VD/boot/stop.sh" >/dev/null 2>&1
    exit 0
}

# --- Minimal FIFO Command Listener (0% CPU while idle) ---
light_set() {
    _p=com.lab126.powerd
    if [ "$1" = 0 ]; then
        : > "$W/fl.off" 2>/dev/null || true
        vd_timeout 5 lipc-set-prop -i "$_p" flAuto 0 >/dev/null 2>&1 || true
        vd_timeout 5 lipc-set-prop -i "$_p" flIntensity 0 >/dev/null 2>&1 || true
        usleep 80000 2>/dev/null || true
        fl_off_sysfs
    else
        rm -f "$W/fl.off" 2>/dev/null || true
        [ "$(vd_timeout 5 lipc-get-prop "$_p" flAuto 2>/dev/null)" = 1 ] && vd_timeout 5 lipc-set-prop -i "$_p" flAuto 0 2>/dev/null
        vd_timeout 5 lipc-set-prop -i "$_p" flIntensity "$1" >/dev/null 2>&1 || true
    fi
    status_write
}

cmd_listen() {
    rm -f "$X/ctl/cmd"
    mkfifo "$X/ctl/cmd" 2>/dev/null || return 1
    chmod 666 "$X/ctl/cmd"
    exec 3<>"$X/ctl/cmd"
    while IFS= read -r _line <&3; do
        _line=$(printf '%s' "$_line" | tr -d '\r')
        [ -n "$_line" ] || continue
        _cmd=${_line%% *}
        _arg=
        case "$_line" in *" "*) _arg=${_line#* } ;; esac
        case "$_cmd" in
            exit)    do_exit ;;
            stop)    do_stop ;;
            restart) do_restart ;;
            clear)   epd_send FULL ;;
            redraw)  epd_send REDRAW ;;
            invert)
                _inv=$(sed -n 's/^KFB_INVERT=//p' "$X/settings" 2>/dev/null)
                [ "$_inv" = 1 ] && _n=0 || _n=1
                vd_conf_set "$SYS/settings.conf" KFB_INVERT "$_n"
                settings_load; settings_publish
                epd_send SET "$KFB_CONTRAST" "$KFB_DITHER" "$KFB_FLASH" "$KFB_INVERT" "$KFB_MODE" "$KFB_SETTLE" 0 0
                status_write ;;
            color)
                case "$_arg" in 0|1|2)
                    vd_conf_set "$SYS/settings.conf" KFB_COLOR "$_arg"
                    settings_load; settings_publish
                    epd_send COLOR "$_arg"
                    status_write ;;
                esac ;;
            status)  ( media_lists_publish; status_write ) </dev/null >/dev/null 2>&1 3>&- & ;;
            typing)
                case "$_arg" in 0|1)
                    ( typing_mode_set "$_arg" ) </dev/null >/dev/null 2>&1 3>&- & ;;
                esac ;;
            apply)   settings_apply ;;
            light)   case "$_arg" in [0-9]|[0-9][0-9]) light_set "$_arg" ;; esac ;;
            warmth)
                case "$_arg" in [0-9]|[0-9][0-9])
                    vd_timeout 5 lipc-set-prop -i com.lab126.powerd currentAmberLevel "$_arg" >/dev/null 2>&1 || true
                    status_write ;;
                esac ;;
            wifi)
                case "$_arg" in 0|1)
                    # Optimistically update status file immediately so reopening panel reflects user toggle right away
                    [ -f "$X/ctl/status" ] && sed "s/^wifi=.*/wifi=$_arg/" "$X/ctl/status" > "$X/ctl/status.w" 2>/dev/null && mv -f "$X/ctl/status.w" "$X/ctl/status" 2>/dev/null || true
                    ( wifi_set "$_arg"; sleep 2; status_write ) </dev/null >/dev/null 2>&1 3>&- & ;;
                esac ;;
            bt)      case "$_arg" in 0|1) bt_set "$_arg"; status_write ;; esac ;;
            home)
                ( capture_home_fb_raw 2>/dev/null || true
                  read_stats_stop 2>/dev/null || true
                  [ -d "$X" ] && printf 'com.veradroid.mini\n' > "$X/fg" 2>/dev/null || true
                  adb_sh_t 10 'am start -f 0x10200000 -n com.veradroid.mini/.KioskActivity' >/dev/null 2>&1
                  status_write
                  weread_covers_sync 2>/dev/null || true ) </dev/null >/dev/null 2>&1 3>&- & ;;
            onhome)
                ( read_stats_stop 2>/dev/null || true
                  media_lists_publish
                  status_write
                  weread_covers_sync 2>/dev/null || true ) </dev/null >/dev/null 2>&1 3>&- & ;;
            prep)
                case "$_arg" in ''|*[!A-Za-z0-9_.]*) ;; *)
                    [ -d "$X" ] && touch "$X/lasttouch" 2>/dev/null || true
                    read_stats_start "$_arg" 2>/dev/null || true
                    cpu_launch_boost 20
                    ( if [ "${DUAL_APP_EXCLUSIVE:-1}" = 1 ]; then
                          _kills=
                          for _other in $(list_user_apps); do
                              [ "$_other" = "$_arg" ] && continue
                              pkg_pids "$_other" >/dev/null 2>&1 && _kills="$_kills am force-stop $_other;"
                          done
                          if [ "$_arg" = "com.tencent.weread.eink" ] && pkg_pids com.veradroid.ime >/dev/null 2>&1; then
                              _kills="$_kills am force-stop com.veradroid.ime;"
                          fi
                          [ -n "$_kills" ] && adb_sh_t 15 "$_kills" >/dev/null 2>&1 || true
                      fi
                      ACTIVE_APP=$_arg; SINGLE_APP=$_arg; LAST_READ_PKG=$_arg
                      vd_conf_set "$SYS/settings.conf" ACTIVE_APP "$_arg" 2>/dev/null || true
                      vd_conf_set "$SYS/settings.conf" LAST_READ_PKG "$_arg" 2>/dev/null || true
                      settings_publish
                      sleep 3
                      if pkg_pids "$_arg" >/dev/null 2>&1; then
                          app_protect "$_arg"
                      else
                          t "apps: $_arg not running 3s after tap, dumping diagnostics"
                          mkdir -p "$VD/logs" 2>/dev/null || true
                          {
                              echo "=== $(date '+%Y-%m-%d %H:%M:%S') launch check failed: $_arg ==="
                              echo "aot.busy=$(cat "$X/ctl/aot.busy" 2>/dev/null || echo none) installing=$(ls "$X/ctl/installing.apk" 2>/dev/null || echo none)"
                              adb_sh_t 6 "pm path $_arg 2>&1; echo '--- CRASH ---'; logcat -d -b crash -t 50 2>&1; echo '--- MAIN(W/E) ---'; logcat -d -t 60 *:W 2>&1"
                          } > "$VD/logs/launch-err.log" 2>/dev/null || true
                      fi
                      status_write ) </dev/null >>"$LOG" 2>&1 3>&- & ;;
                esac ;;
            aotall|aotweread)
                ( aot_compile_all 0 ) </dev/null >>"$LOG" 2>&1 3>&- & ;;
            aotforce)
                ( aot_compile_all 1 ) </dev/null >>"$LOG" 2>&1 3>&- & ;;
            checkupdate)
                ( ota_check "$_arg" ) </dev/null >>"$LOG" 2>&1 3>&- & ;;
            doupdate)
                ( ota_apply "$_arg" ) </dev/null >>"$LOG" 2>&1 3>&- & ;;
            switch)  ( switch_app ) </dev/null >>"$LOG" 2>&1 3>&- & ;;
            launch)
                case "$_arg" in ''|*[!A-Za-z0-9_.]*) ;; *)
                    ( launch_app "$_arg" ) </dev/null >>"$LOG" 2>&1 3>&- & ;;
                esac ;;
            uninstallapp)
                case "$_arg" in ''|com.veradroid.mini|com.veradroid.ime|*[!A-Za-z0-9_.]*) ;; *)
                    ( adb_sh_t 60 "cmd package uninstall $_arg" >/dev/null 2>&1
                      sync_dual_apps
                      status_write
                      t "apps: uninstalled $_arg" ) </dev/null >>"$LOG" 2>&1 3>&- & ;;
                esac ;;
            uninstallkinadriod)
                ( do_uninstall_kinadriod ) </dev/null >>"$LOG" 2>&1 3>&- & ;;
            clearcache)
                _cc_n=${_arg%% *}
                _cc_t=${_arg#* }
                [ "$_cc_t" = "$_cc_n" ] && _cc_t=all
                ( clear_cache_action "$_cc_n" "$_cc_t" ) </dev/null >>"$LOG" 2>&1 3>&- & ;;
            resizesys)
                case "$_arg" in ''|*[!0-9]*) ;; *)
                    ( do_resize_sys "$_arg" ) </dev/null >>"$LOG" 2>&1 3>&- & ;;
                esac ;;
            scanapks)
                ( install_pending_apks; status_write ) </dev/null >>"$LOG" 2>&1 3>&- & ;;
            panel)
                # Instant 0ms-delay panel via inotify (uses pkg_pids so 18-char com.veradroid.mini matches on 5.18 procps!)
                _vd_uniq _pts
                (
                    if pkg_pids com.veradroid.mini >/dev/null 2>&1 && [ -d "$X/ctl" ]; then
                        printf '%s\n' "$_pts" > "$X/ctl/panel.req.tmp" 2>/dev/null \
                            && chmod 644 "$X/ctl/panel.req.tmp" 2>/dev/null \
                            && mv -f "$X/ctl/panel.req.tmp" "$X/ctl/panel.req" 2>/dev/null
                        ( status_write; media_lists_publish ) </dev/null >/dev/null 2>&1 &
                        _i=0
                        while [ $_i -lt 10 ]; do
                            usleep 100000 2>/dev/null || sleep 1
                            [ "$(cat "$X/home/panel.ack" 2>/dev/null)" = "$_pts" ] && exit 0
                            _i=$((_i + 1))
                        done
                    else
                        ( status_write; media_lists_publish ) </dev/null >/dev/null 2>&1 &
                    fi
                    # Fallback if MiniStub process wasn't resident
                    adb_sh_t 10 "am start -f 0x10810000 -n ${PANEL_COMPONENT:-com.veradroid.mini/.MiniPanelActivity}" >/dev/null 2>&1
                ) </dev/null >/dev/null 2>&1 3>&- & ;;
        esac
    done
}

# --- Ultra-Light 60s Zero-JVM Watchdog ---
host_oom_protect() {
    for _n in cmd watchdog sleep input epd slirp vdkaf shutw; do
        _p=$(cat "$W/$_n.pid" 2>/dev/null)
        [ -n "$_p" ] && [ -w "/proc/$_p/oom_score_adj" ] && echo -800 > "/proc/$_p/oom_score_adj" 2>/dev/null || true
    done
}

var_guard() {
    _vu=$(df -Pk /var 2>/dev/null | awk 'NR==2{sub("%","",$5); print $5+0; exit}')
    [ "${_vu:-0}" -ge 70 ] 2>/dev/null || return 0
    for _f in $(ls /var/tmp/fm-out-[0-9]* 2>/dev/null | head -n 40); do
        rm -f "$_f" 2>/dev/null
    done
}

log_cap() {
    [ -f "$1" ] || return 0
    _sz=$(wc -c < "$1" 2>/dev/null || echo 0)
    [ "$_sz" -gt "$2" ] 2>/dev/null && { tail -c $(($2 / 2)) "$1" > "$1.tmp" 2>/dev/null && cat "$1.tmp" > "$1"; rm -f "$1.tmp"; }
}

watchdog() {
    while :; do
        if [ -f "$W/saver_frozen" ]; then
            sleep 300
            kill -0 "$P" 2>/dev/null || { t "container exited"; log_release; sh "$VD/boot/stop.sh" >/dev/null 2>&1; break; }
            continue
        fi
        sleep "${WATCHDOG_S:-60}"
        kill -0 "$P" 2>/dev/null || { t "container exited"; log_release; sh "$VD/boot/stop.sh" >/dev/null 2>&1; break; }
        [ -f "$W/saver_frozen" ] && continue
        lmk_kernel_tune 2>/dev/null || true
        host_oom_protect
        var_guard
        pm_pending_guard
        log_cap "$W/epd.log" 131072
        log_cap "$W/input.log" 65536
        if [ ! -f "$W/frozen" ] && [ ! -f "$W/saver_frozen" ]; then
            alive "$W/cmd.pid" || { cmd_listen & echo $! > "$W/cmd.pid"; }
            if [ -x "$VD/bin/veradroid-epd" ] && [ -f "$W/epd.pid" ] && ! alive "$W/epd.pid"; then
                _n=$(cat "$W/epd.restarts" 2>/dev/null || echo 0)
                [ "$_n" -lt 3 ] && { echo $((_n + 1)) > "$W/epd.restarts"; display_start; epd_send REDRAW; }
            fi
            if [ "$(cat "$FWD/mode" 2>/dev/null)" = stop ] && [ -f "$W/vdkaf.pid" ] && ! alive "$W/vdkaf.pid"; then
                vdkaf_start
            fi
            app_protect
        fi
        # Fallback control files
        for _f in exit stop restart; do
            if [ -f "$X/home/$_f" ] || [ -f "$X/ctl/$_f" ]; then
                rm -f "$X/home/$_f" "$X/ctl/$_f"
                case "$_f" in exit) do_exit ;; stop) do_stop ;; restart) do_restart ;; esac
            fi
        done
    done
}
