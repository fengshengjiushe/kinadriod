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

# Launch target app; when DUAL_APP_EXCLUSIVE=1, force-stop running other user apps to free 100% RAM
launch_app() {
    _target=$1
    _mode=${2:-switch}
    case "$_target" in ''|none|default|*[!A-Za-z0-9_.]*) return 1 ;; esac
    pkg_installed "$_target" || return 1
    if [ "${DUAL_APP_EXCLUSIVE:-1}" = 1 ]; then
        _kills=
        for _other in $(list_user_apps); do
            [ "$_other" = "$_target" ] && continue
            pidof "$_other" >/dev/null 2>&1 && _kills="$_kills am force-stop $_other;"
        done
        # Reclaim VeraIME (~15-20 MB RAM) when switching into WeRead reading mode (only if running)
        if [ "$_target" = "com.tencent.weread.eink" ] && pidof com.veradroid.ime >/dev/null 2>&1; then
            _kills="$_kills am force-stop com.veradroid.ime;"
        fi
        [ -n "$_kills" ] && adb_sh_t 15 "$_kills" >/dev/null 2>&1 || true
    fi
    ACTIVE_APP=$_target
    SINGLE_APP=$_target
    vd_conf_set "$SYS/settings.conf" ACTIVE_APP "$_target" 2>/dev/null || true
    vd_conf_set "$SYS/settings.conf" SINGLE_APP "$_target" 2>/dev/null || true
    [ -d "$X" ] && printf '%s\n' "$_target" > "$X/fg" 2>/dev/null || true
    settings_publish
    status_write
    # On cold boot, KioskActivity already launches SINGLE_APP in-process (zero extra JVM!).
    # Wait briefly for it before falling back to monkey.
    _running=0
    if [ "$_mode" = boot ]; then
        _w=0
        while [ $_w -lt 8 ]; do
            pidof "$_target" >/dev/null 2>&1 && { _running=1; break; }
            usleep 500000; _w=$((_w + 1))
        done
    fi
    if [ "$_running" = 0 ]; then
        adb_sh_t 15 "monkey -p $_target -c android.intent.category.LAUNCHER 1" >/dev/null 2>&1 || true
        _w=0
        while [ $_w -lt 8 ]; do
            pidof "$_target" >/dev/null 2>&1 && break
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
    cp -f "$_src" "$SYS/data/local/tmp/vdinst.apk" || { rm -f "$SYS/data/local/tmp/vdinst.apk"; return 1; }
    read -r _mp _ < /proc/self/stat 2>/dev/null || _mp=$$
    echo "$_mp" > "$W/installing"
    printf '1\n' > "$X/ctl/installing.apk" 2>/dev/null || true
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
    for _dir in "$KIN_USER/apks" /mnt/us/kinadriod/apks /mnt/us/veradroid-mini-apks /mnt/us/documents/veradroid-mini-apks "$VD/apps" "$SYS/preinstall"; do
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
    rm -f "$X/ctl/installing.apk" 2>/dev/null || true
    [ "$_did" = 1 ] && adb_sh_t 10 'cmd package set-home-activity com.veradroid.mini/.KioskActivity' >/dev/null 2>&1 || true
    sync_dual_apps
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

# Lightweight cache cap for WeRead (>40MB) and EinkBro WebView (>30MB) on boot (never touches books/databases/login)
app_cache_guard() {
    _wc=$SYS/data/data/com.tencent.weread.eink/cache
    if [ -d "$_wc" ] && [ "$(du -sk "$_wc" 2>/dev/null | awk '{print $1+0}')" -gt 40960 ] 2>/dev/null; then
        rm -rf "$_wc/image_cache"/* "$_wc/http_cache"/* "$_wc"/okhttp*/* 2>/dev/null || true
        t "apps: trimmed WeRead image/http cache"
    fi
    _ec=$SYS/data/data/info.plateaukao.einkbro/cache
    if [ -d "$_ec" ] && [ "$(du -sk "$_ec" 2>/dev/null | awk '{print $1+0}')" -gt 30720 ] 2>/dev/null; then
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
        epd_send BADGE 2000 t aot "DONE|ALL APPS READY" 2>/dev/null || true
        status_write
        return 0
    fi
    : > "$W/aot.running"
    status_write
    _tot=$(printf '%s\n' $_todo | wc -l | tr -d ' ')
    _idx=0
    _ok=0
    cpu_freq_cap_restore 2>/dev/null || true
    cpu_gov_set performance 2>/dev/null || true
    for _pkg in $_todo; do
        _p=$(cat "$W/pid" 2>/dev/null); [ -n "$_p" ] && kill -0 "$_p" 2>/dev/null || break
        _idx=$((_idx + 1))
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
    done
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
    sleep 35
    _p=$(cat "$W/pid" 2>/dev/null)
    [ -n "$_p" ] && kill -0 "$_p" 2>/dev/null || return 0
    [ -f "$W/frozen" ] || [ -f "$W/saver_frozen" ] || [ -f "$W/aot.running" ] && return 0

    # 1. Prioritize WeRead speed-profile AOT FIRST so hot reading/startup methods persist to base.odex!
    if pkg_installed com.tencent.weread.eink && [ ! -f "$SYS/data/.vd-aot-speed-com.tencent.weread.eink" ]; then
        if [ ! -f "$SYS/data/.vd-aot-prof-com.tencent.weread.eink" ] && _aot_mem_ok 100; then
            : > "$W/aot.running"
            t "aot: compiling com.tencent.weread.eink (speed-profile, nice 19)..."
            _out=$(adb_sh_t 240 'renice 19 $$ >/dev/null 2>&1; cmd package compile -m speed-profile -f com.tencent.weread.eink' 2>&1 | tr '\r\n' ' ')
            t "aot: weread speed-profile -> $_out"
            case "$_out" in *Success*) : > "$SYS/data/.vd-aot-prof-com.tencent.weread.eink" 2>/dev/null ;; esac
            rm -f "$W/aot.running"
        fi
    fi

    # 2. EinkBro (~4.8 MB): fast full speed AOT once (~10-15s, ~5 MB odex)
    _p=$(cat "$W/pid" 2>/dev/null); [ -n "$_p" ] && kill -0 "$_p" 2>/dev/null || return 0
    [ -f "$W/frozen" ] || [ -f "$W/saver_frozen" ] || [ -f "$W/aot.running" ] && return 0
    if pkg_installed info.plateaukao.einkbro && [ ! -f "$SYS/data/.vd-aot-speed-info.plateaukao.einkbro" ]; then
        if _aot_mem_ok 110; then
            : > "$W/aot.running"
            t "aot: compiling info.plateaukao.einkbro (speed, nice 19)..."
            _out=$(adb_sh_t 180 'renice 19 $$ >/dev/null 2>&1; cmd package compile -m speed -f info.plateaukao.einkbro' 2>&1 | tr '\r\n' ' ')
            t "aot: einkbro speed -> $_out"
            case "$_out" in
                *Success*)
                    _dir=$(ls -d "$SYS/data/app/info.plateaukao.einkbro"-* 2>/dev/null | head -1)
                    printf '%s\n' "${_dir##*/}" > "$SYS/data/.vd-aot-speed-info.plateaukao.einkbro" 2>/dev/null ;;
            esac
            rm -f "$W/aot.running"
            status_write
        fi
    fi

    # 3. Full speed AOT for WeRead automatically when charging & enough memory
    _p=$(cat "$W/pid" 2>/dev/null); [ -n "$_p" ] && kill -0 "$_p" 2>/dev/null || return 0
    [ -f "$W/frozen" ] || [ -f "$W/saver_frozen" ] || [ -f "$W/aot.running" ] && return 0
    if pkg_installed com.tencent.weread.eink && _aot_charging && _aot_mem_ok 130 && [ ! -f "$SYS/data/.vd-aot-speed-com.tencent.weread.eink" ]; then
        aot_compile_all 0
    fi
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
        adb_sh_t 12 "${_stop_audio} stop mediaserver; stop drmserver; setprop pm.dexopt.install verify-at-runtime; setprop pm.dexopt.bg-dexopt verify-at-runtime; service call activity 51 i32 ${PROC_LIMIT:-2}; service call trust 5; appops set com.veradroid.mini SYSTEM_ALERT_WINDOW allow" >/dev/null 2>&1 || true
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

    # Install any APKs dropped in /mnt/us/veradroid-mini-apks/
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

    # Pre-warm WeRead odex/.so in background & keep CPU turbo 12s for instant first app launch
    ( weread_prewarm ) </dev/null >/dev/null 2>&1 &
    # If frontlight is 0 at boot, squash KV hardware dim LED (FL_LIPC0_DIM=1) to true 0
    _fl0=$(lipc-get-prop com.lab126.powerd flIntensity 2>/dev/null)
    if [ "$_fl0" = 0 ]; then
        : > "$W/fl.off" 2>/dev/null || true
        fl_off_sysfs
    fi
    cpu_launch_boost 12
    status_write
    # Start smart one-time background AOT optimizer
    ( aot_compile_bg ) </dev/null >>"$LOG" 2>&1 &
}

# --- Host Exit / Stop / Restart ---
log_release() { exec >>/tmp/veradroid-mini-stop.log 2>&1; }
do_stop() { t "stop requested"; log_release; sh "$VD/boot/stop.sh" >/dev/null 2>&1; exit 0; }
do_restart() {
    t "restart requested"; touch "$W/restarting"
    log_release; sh "$VD/boot/stop.sh" >/dev/null 2>&1
    sh "$VD/boot/veradroid.sh" </dev/null >/dev/null 2>&1 &
    exit 0
}
do_exit() {
    touch "$W/exit.ack" 2>/dev/null
    mkdir "$W/exiting" 2>/dev/null || return 0
    t "return to kindle requested"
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
            invert)
                _inv=$(sed -n 's/^KFB_INVERT=//p' "$X/settings" 2>/dev/null)
                [ "$_inv" = 1 ] && _n=0 || _n=1
                vd_conf_set "$SYS/settings.conf" KFB_INVERT "$_n"
                settings_load; settings_publish
                epd_send SET "$KFB_CONTRAST" "$KFB_DITHER" "$KFB_FLASH" "$KFB_INVERT" "$KFB_MODE" "$KFB_SETTLE" 0 0
                status_write ;;
            status)  media_lists_publish; status_write ;;
            apply)   settings_apply ;;
            light)   case "$_arg" in [0-9]|[0-9][0-9]) light_set "$_arg" ;; esac ;;
            wifi)    case "$_arg" in 0|1) wifi_set "$_arg"; status_write ;; esac ;;
            bt)      case "$_arg" in 0|1) bt_set "$_arg"; status_write ;; esac ;;
            home)
                ( [ -d "$X" ] && printf 'com.veradroid.mini\n' > "$X/fg" 2>/dev/null || true
                  adb_sh_t 10 'am start -f 0x10200000 -n com.veradroid.mini/.KioskActivity' >/dev/null 2>&1
                  status_write ) </dev/null >/dev/null 2>&1 3>&- & ;;
            prep)
                case "$_arg" in ''|*[!A-Za-z0-9_.]*) ;; *)
                    cpu_launch_boost 20
                    ( if [ "${DUAL_APP_EXCLUSIVE:-1}" = 1 ]; then
                          _kills=
                          for _other in $(list_user_apps); do
                              [ "$_other" = "$_arg" ] && continue
                              pidof "$_other" >/dev/null 2>&1 && _kills="$_kills am force-stop $_other;"
                          done
                          if [ "$_arg" = "com.tencent.weread.eink" ] && pidof com.veradroid.ime >/dev/null 2>&1; then
                              _kills="$_kills am force-stop com.veradroid.ime;"
                          fi
                          [ -n "$_kills" ] && adb_sh_t 15 "$_kills" >/dev/null 2>&1 || true
                      fi
                      ACTIVE_APP=$_arg; SINGLE_APP=$_arg
                      vd_conf_set "$SYS/settings.conf" ACTIVE_APP "$_arg" 2>/dev/null || true
                      sleep 2
                      app_protect "$_arg"
                      status_write ) </dev/null >>"$LOG" 2>&1 3>&- & ;;
                esac ;;
            aotall|aotweread)
                ( aot_compile_all 0 ) </dev/null >>"$LOG" 2>&1 3>&- & ;;
            aotforce)
                ( aot_compile_all 1 ) </dev/null >>"$LOG" 2>&1 3>&- & ;;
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
            scanapks)
                ( install_pending_apks; status_write ) </dev/null >>"$LOG" 2>&1 3>&- & ;;
            panel)
                # Instant ~0.2s panel: notify resident MiniStub via inotify (zero JVM spawn, zero blocking);
                # refresh status & font/wallpaper lists asynchronously in parallel; fallback to am start only if MiniStub was killed.
                _vd_uniq _pts
                ( status_write; media_lists_publish ) </dev/null >/dev/null 2>&1 3>&- &
                (
                    if pidof com.veradroid.mini >/dev/null 2>&1 && [ -d "$X/ctl" ]; then
                        printf '%s\n' "$_pts" > "$X/ctl/panel.req.tmp" 2>/dev/null \
                            && chmod 644 "$X/ctl/panel.req.tmp" 2>/dev/null \
                            && mv -f "$X/ctl/panel.req.tmp" "$X/ctl/panel.req" 2>/dev/null
                        _i=0
                        while [ $_i -lt 5 ]; do
                            usleep 100000 2>/dev/null || sleep 1
                            [ "$(cat "$X/home/panel.ack" 2>/dev/null)" = "$_pts" ] && exit 0
                            _i=$((_i + 1))
                        done
                    fi
                    # Fallback if MiniStub process wasn't resident
                    adb_sh_t 10 "am start -f 0x18080000 -n ${PANEL_COMPONENT:-com.veradroid.mini/.MiniPanelActivity}" >/dev/null 2>&1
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
    _vu=$(df -k /var 2>/dev/null | awk 'NR==2{sub("%","",$5); print $5+0}')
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
