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
    echo THAWED > "$FZ/freezer.state"
}

freezer_cleanup() {
    if fz_signal; then
        [ -d "$FZ" ] && { android_thaw 2>/dev/null; rm -f "$FZ/state"; rmdir "$FZ" 2>/dev/null; }
    else
        [ -d "$FZ/wd" ] && { echo THAWED > "$FZ/wd/freezer.state" 2>/dev/null; rmdir "$FZ/wd" 2>/dev/null; }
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

# Hold system_server watchdog thread in separate frozen subgroup so idle-freeze never triggers 60s ANR/watchdog reset
idle_wd_hold() {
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

# Reading idle auto-freeze (only active when kernel cgroup freezer is present so system_server + app freeze atomically
# with zero TIME_TICK ANR risk; veradroid-input thaws in <1ms on any touch or PagePress button press!)
idle_freeze_watch() {
    _ifs=${IDLE_FREEZE_S:-25}
    case "$_ifs" in ''|0|*[!0-9]*) return 0 ;; esac
    [ -w "$FZ/freezer.state" ] || return 0
    t "power: reading idle auto-freeze active (${_ifs}s, cgroup freezer)"
    while [ -f "$W/pid" ]; do
        sleep 5
        [ -f "$W/booted" ] || continue
        [ -f "$W/frozen" ] || [ -f "$W/saver_frozen" ] || [ -f "$W/idlefz" ] && continue
        pkg_busy && continue
        alive "$W/input.pid" || continue
        # Only idle-freeze while reading in WeRead (never interrupt EinkBro web loading or desktop)
        [ "$(cat "$X/fg" 2>/dev/null)" = "com.tencent.weread.eink" ] || continue
        _now=$(date +%s 2>/dev/null)
        _lt=$(stat -c %Y "$X/lasttouch" 2>/dev/null || echo 0)
        _fb="$X/fb.y8"; [ -f "$_fb" ] || _fb="$X/fb"
        _lfb=$(stat -c %Y "$_fb" 2>/dev/null || echo 0)
        _last=$_lt; [ "${_lfb:-0}" -gt "${_last:-0}" ] 2>/dev/null && _last=$_lfb
        [ -n "$_now" ] && [ -n "$_last" ] && [ $((_now - _last)) -ge "$_ifs" ] 2>/dev/null || continue
        idle_wd_hold
        # Mark first so veradroid-input immediately knows to thaw if input arrives mid-freeze
        : > "$W/idlefz"
        echo FROZEN > "$FZ/freezer.state" 2>/dev/null || { rm -f "$W/idlefz"; continue; }
        # Race check: if user touched during the freeze transition, thaw right away
        _lt2=$(stat -c %Y "$X/lasttouch" 2>/dev/null || echo 0)
        if [ ! -f "$W/idlefz" ] || [ "$_lt2" != "$_lt" ]; then
            echo THAWED > "$FZ/freezer.state" 2>/dev/null || true
            rm -f "$W/idlefz"
        fi
    done
}
