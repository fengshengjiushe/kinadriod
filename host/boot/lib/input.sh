# SPDX-License-Identifier: GPL-3.0-or-later
# Minimal touch input proxy (0ms passthrough + cpufreq boost; zero Bluetooth / accel bloat)

input_sysname() {
    for _d in /sys/class/input/input*; do
        [ "$(cat "$_d/name" 2>/dev/null)" = "$1" ] && { ls "$_d" | grep '^event'; return; }
    done
}

input_cpufreq_arg() {
    for _d in /sys/devices/system/cpu/cpu0/cpufreq /sys/devices/system/cpu/cpufreq/policy0; do
        [ -w "$_d/scaling_min_freq" ] && { echo "--cpufreq $_d"; return 0; }
    done
}

input_start() {
    REAL=$(input_find 'fts_ts|ft[0-9]|focal|touch|pt_mt|cyttsp|zforce|goodix|elan|synaptics|atmel|cypress|touchscreen')
    if [ -z "$REAL" ]; then
        REAL=$(awk '/^N: Name=/ { n=$0 } /^H: Handlers=/ { if (n !~ /key|power|hall|gpio|button|volume/) { for (i=1;i<=NF;i++) if (match($i,/event[0-9]+$/)) { print "/dev/input/" substr($i,RSTART); exit } } }' /proc/bus/input/devices)
    fi
    [ -n "$REAL" ] || { t "input: no touch screen"; return 1; }
    if [ ! -x "$VD/bin/veradroid-input" ]; then
        KFB_TOUCH=$REAL; chmod 666 "$KFB_TOUCH" 2>/dev/null; export KFB_TOUCH
        return 0
    fi
    chmod 666 /dev/input/uinput /dev/uinput 2>/dev/null
    : > "$W/input.log"
    if [ "${KFB_GESTURES:-1}" = 0 ]; then touch "$W/nogestures"; else rm -f "$W/nogestures"; fi
    gestures_write
    _ge=${TOUCH_EDGE_PX:-120}
    _fz_args=
    if [ "${IDLE_FREEZE_S:-0}" -gt 0 ] 2>/dev/null && grep -qw freezer /proc/cgroups 2>/dev/null; then
        freezer_setup 2>/dev/null || true
        [ -w "$FZ/freezer.state" ] && _fz_args="--idle-mark $W/idlefz --idle-freezer $FZ/freezer.state --slirp-pid $W/slirp.pid"
    fi
    "$VD/bin/veradroid-input" "$REAL" "$W/input.log" "$VD/boot/action.sh" \
        --w "${viewWidth:-1072}" --h "${viewHeight:-1448}" \
        --edge "$_ge" --edge-top $((_ge + _ge / 4)) --window "${G_WINDOW:-0}" --edge-hold 60 --edge-swipe $((_ge / 2)) \
        --edge-back "${KFB_EDGE_BACK:-1}" --corner-ms 2000 \
        --flag "$W/nogestures" --inject "$W/inject" --gconf "$W/gestures" \
        --fg "$X/fg" --touch-stamp "$X/lasttouch" $_fz_args \
        ${KFB_KEYS:+--ptkeys "$KFB_KEYS" --ptmap "${PAGE_KEYS_MAP:-volume}" --ptswap "${PAGE_KEYS_SWAP:-0}"} \
        --epd-fifo "$X/epd.fifo" \
        --rt "${INPUT_RT:-5}" $(input_cpufreq_arg) $(rot_args) >"$W/input.err" 2>&1 &
    echo $! > "$W/input.pid"
    _i=0; _vt=; _vk=
    while [ $_i -lt 20 ]; do
        _vt=$(input_sysname veradroid-touch); _vk=$(input_sysname veradroid-keys)
        [ -n "$_vt" ] && [ -n "$_vk" ] && break
        usleep 200000; _i=$((_i + 1))
    done
    if [ -z "$_vt" ]; then
        t "input: virtual touch missing, falling back to raw $REAL"
        input_stop
        KFB_TOUCH=$REAL; KFB_KEYS_VIRT=
        chmod 666 "$KFB_TOUCH" 2>/dev/null
        export KFB_TOUCH KFB_KEYS_VIRT
        return 0
    fi
    KFB_TOUCH=/dev/input/$_vt; KFB_KEYS_VIRT=/dev/input/$_vk
    for _n in $_vt $_vk; do
        [ -e "/dev/input/$_n" ] && continue
        _dev=$(cat "/sys/class/input/$_n/dev" 2>/dev/null)
        [ -n "$_dev" ] && mknod "/dev/input/$_n" c "${_dev%%:*}" "${_dev#*:}" 2>/dev/null
    done
    chmod 666 "$KFB_TOUCH" "$KFB_KEYS_VIRT" 2>/dev/null
    export KFB_TOUCH KFB_KEYS_VIRT
    t "input: $REAL -> $KFB_TOUCH, keys $KFB_KEYS_VIRT"
}

input_release() { alive "$W/input.pid" && kill -USR1 "$(cat "$W/input.pid")" 2>/dev/null || true; }
input_grab()    { alive "$W/input.pid" && kill -USR2 "$(cat "$W/input.pid")" 2>/dev/null || true; }
input_stop()    { alive "$W/input.pid" && kill "$(cat "$W/input.pid")" 2>/dev/null; rm -f "$W/input.pid"; }
