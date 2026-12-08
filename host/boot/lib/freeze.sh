# SPDX-License-Identifier: GPL-3.0-or-later
# Minimal container freeze / thaw (signal mode for KV 3.0.35 + cgroup freezer for newer kernels)

freezer_setup() {
    mkdir -p "$W/freezer"
    if grep -qw freezer /proc/cgroups 2>/dev/null; then
        grep -q " $W/freezer " /proc/mounts || mount -t cgroup -o freezer freezer "$W/freezer" || return 1
        echo cgroup > "$W/fzmode"
    else
        echo signal > "$W/fzmode"
    fi
    mkdir -p "$FZ"
}
fz_signal() { [ "$(cat "$W/fzmode" 2>/dev/null)" = signal ]; }
freezer_enter() { freezer_setup || return 1; fz_signal || echo $$ > "$FZ/tasks"; }
freezer_leave() { fz_signal || echo $$ > "$W/freezer/tasks"; }
freezer_state() {
    if fz_signal; then cat "$FZ/state" 2>/dev/null || echo THAWED
    else cat "$FZ/freezer.state" 2>/dev/null; fi
}

ns_pids() {
    [ "$(cat "$W/mode" 2>/dev/null)" = chroot ] && { chroot_pids; return 0; }
    _ip=$(cat "$W/pid" 2>/dev/null); [ -n "$_ip" ] || return 0
    _ns=$(readlink "/proc/$_ip/ns/pid" 2>/dev/null); [ -n "$_ns" ] || return 0
    for _d in /proc/[0-9]*; do
        [ "$(readlink "$_d/ns/pid" 2>/dev/null)" = "$_ns" ] && echo "${_d#/proc/}"
    done
}

net_pause()  { _sp=$(cat "$W/slirp.pid" 2>/dev/null); [ -n "$_sp" ] && kill -STOP "$_sp" 2>/dev/null || true; }
net_resume() { _sp=$(cat "$W/slirp.pid" 2>/dev/null); [ -n "$_sp" ] && kill -CONT "$_sp" 2>/dev/null || true; }

vinput_reset() {
    alive "$W/input.pid" && [ -p "$W/inject" ] && echo "reset ${1:-host}" 1<>"$W/inject" 2>/dev/null || true
}

android_freeze() {
    freezer_setup || return 1
    vinput_reset freeze
    rm -f "$W/idlefz"
    ( sync ) </dev/null >/dev/null 2>&1 &
    if fz_signal; then
        _sp=$(ns_pids); [ -n "$_sp" ] || return 1
        kill -STOP $_sp 2>/dev/null
        usleep 100000
        _sp2=$(ns_pids); [ -n "$_sp2" ] && kill -STOP $_sp2 2>/dev/null
        echo FROZEN > "$FZ/state"
        net_pause
        cpu_gov_set powersave 2>/dev/null || true
        return 0
    fi
    echo FROZEN > "$FZ/freezer.state"
    _i=0; while [ "$(freezer_state)" != FROZEN ] && [ $_i -lt 40 ]; do usleep 100000; _i=$((_i + 1)); done
    if [ "$(freezer_state)" != FROZEN ]; then
        echo THAWED > "$FZ/freezer.state" 2>/dev/null
        return 1
    fi
    net_pause
    cpu_gov_set powersave 2>/dev/null || true
    return 0
}

android_thaw() {
    rm -f "$W/idlefz"
    vinput_reset thaw
    cpu_gov_restore 2>/dev/null || true
    net_resume
    freezer_setup || return 1
    if fz_signal; then
        kill -CONT $(ns_pids) 2>/dev/null
        echo THAWED > "$FZ/state"
        return 0
    fi
    idle_wd_hold
    echo THAWED > "$FZ/freezer.state"
    wd_release_later
}

wd_release() {
    [ -d "$FZ/wd" ] || return 0
    for _x in $(cat "$FZ/wd/tasks" 2>/dev/null); do echo "$_x" > "$FZ/tasks" 2>/dev/null; done
    echo THAWED > "$FZ/wd/freezer.state" 2>/dev/null
    rmdir "$FZ/wd" 2>/dev/null || true
}
wd_release_later() {
    [ -d "$FZ/wd" ] || return 0
    ( sleep 4; wd_release ) </dev/null >/dev/null 2>&1 &
}

freezer_cleanup() {
    if fz_signal; then
        [ -d "$FZ" ] && { android_thaw 2>/dev/null; rm -f "$FZ/state"; rmdir "$FZ" 2>/dev/null; }
    else
        wd_release 2>/dev/null
        [ -d "$FZ" ] && { echo THAWED > "$FZ/freezer.state" 2>/dev/null; rmdir "$FZ" 2>/dev/null; }
        grep -q " $W/freezer " /proc/mounts && umount "$W/freezer" 2>/dev/null
    fi
    rmdir "$W/freezer" 2>/dev/null
    rm -f "$W/fzmode"
}

pkg_busy() {
    alive "$W/installing" && return 0
    [ -f "$W/aot.running" ] && return 0
    pgrep -x dex2oat >/dev/null 2>&1 && return 0
    return 1
}

# Hold system_server watchdog thread in separate frozen subgroup so thaw never triggers 60s ANR/watchdog reset
idle_wd_hold() {
    case "$0" in *stop.sh) return 0 ;; esac
    [ -d "$FZ/wd" ] && return 0
    _ss=$(sed 's#^#/proc/#; s#$#/comm#' "$FZ/cgroup.procs" 2>/dev/null | xargs grep -lx system_server 2>/dev/null | head -n 1)
    _ss=${_ss#/proc/}; _ss=${_ss%/comm}
    [ -n "$_ss" ] || return 0
    _wt=$(grep -lx watchdog /proc/"$_ss"/task/*/comm 2>/dev/null | head -n 1)
    _wt=${_wt%/comm}; _wt=${_wt##*/}
    [ -n "$_wt" ] || return 0
    mkdir "$FZ/wd" 2>/dev/null || return 0
    { echo FROZEN > "$FZ/wd/freezer.state" && echo "$_wt" > "$FZ/wd/tasks"; } 2>/dev/null || { rmdir "$FZ/wd" 2>/dev/null; return 0; }
}

idle_net_bytes() {
    _inb_p=$(cat "$W/pid" 2>/dev/null) || { echo 0; return 0; }
    _inb_s=0
    [ -r "/proc/$_inb_p/net/dev" ] || { echo 0; return 0; }
    while IFS= read -r _inb_l; do
        case "$_inb_l" in
            *:*)
                _inb_if=${_inb_l%%:*}
                case "$_inb_if" in *lo) continue ;; esac
                set -- ${_inb_l#*:}
                case "$1$9" in ''|*[!0-9]*) continue ;; esac
                _inb_s=$((_inb_s + $1 + $9)) ;;
        esac
    done < "/proc/$_inb_p/net/dev"
    echo "$_inb_s"
}

# Reading idle auto-freeze (opt-in via IDLE_FREEZE_S>0; disabled by default on cgroup kernels to prevent
# TIME_TICK/InputDispatcher ANR during WeRead cold start or bookshelf loading; sleep_watch still handles full sleep freeze!)
idle_freeze_watch() {
    _ifs=${IDLE_FREEZE_S:-0}
    case "$_ifs" in ''|0|*[!0-9]*) return 0 ;; esac
    [ -w "$FZ/freezer.state" ] || return 0
    t "power: reading idle auto-freeze active (${_ifs}s, cgroup freezer)"
    _prev_nb=0
    while [ -f "$W/pid" ]; do
        sleep 5
        [ -f "$W/booted" ] || continue
        [ -f "$W/frozen" ] || [ -f "$W/saver_frozen" ] && continue
        _now=$(date +%s 2>/dev/null)
        # Grace period: never idle-freeze during first 45s after boot (cold app startup / bookshelf load)
        _bt=$(cat "$W/booted" 2>/dev/null || echo 0)
        _up=$(cut -d. -f1 /proc/uptime 2>/dev/null || echo 0)
        [ $((_up - ${_bt:-0})) -ge 45 ] 2>/dev/null || continue
        if [ -f "$W/idlefz" ]; then
            _ift=$(cat "$W/idlefz.t" 2>/dev/null || echo 0)
            if [ $((_now - ${_ift:-0})) -ge 120 ] 2>/dev/null; then
                rm -f "$W/idlefz"
                echo THAWED > "$FZ/freezer.state" 2>/dev/null || true
                net_resume
                wd_release_later
            fi
            continue
        fi
        pkg_busy && continue
        pidof dex2oat >/dev/null 2>&1 && continue
        _aud=0
        for _as_f in /proc/asound/card*/pcm*/sub*/status; do
            [ -r "$_as_f" ] || continue
            read -r _as_l < "$_as_f" 2>/dev/null || continue
            [ "$_as_l" = "state: RUNNING" ] && { _aud=1; break; }
        done
        [ "$_aud" = 1 ] && continue
        alive "$W/input.pid" || continue
        [ "$(cat "$X/fg" 2>/dev/null)" = "com.tencent.weread.eink" ] || continue
        pkg_pids com.tencent.weread.eink >/dev/null 2>&1 || continue
        _nb=$(idle_net_bytes)
        _dnb=$((_nb - _prev_nb)); _prev_nb=$_nb
        [ "$_dnb" -lt 4096 ] 2>/dev/null || continue
        _lt=$(stat -c %Y "$X/lasttouch" 2>/dev/null || echo 0)
        _le=$(stat -c %Y "$W/epd.log" 2>/dev/null || echo 0)
        _last=$_lt; [ "${_le:-0}" -gt "${_last:-0}" ] 2>/dev/null && _last=$_le
        [ "${_last:-0}" -gt 0 ] && [ -n "$_now" ] && [ $((_now - _last)) -ge "$_ifs" ] 2>/dev/null || continue
        idle_wd_hold
        printf '%s\n' "$_now" > "$W/idlefz.t" 2>/dev/null || true
        : > "$W/idlefz"
        echo FROZEN > "$FZ/freezer.state" 2>/dev/null || { rm -f "$W/idlefz"; continue; }
        _lt2=$(stat -c %Y "$X/lasttouch" 2>/dev/null || echo 0)
        if [ ! -f "$W/idlefz" ] || [ "$_lt2" != "$_lt" ]; then
            echo THAWED > "$FZ/freezer.state" 2>/dev/null || true
            rm -f "$W/idlefz"
        fi
    done
}
