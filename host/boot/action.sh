#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Minimal gesture action dispatcher called by veradroid-input
# Supports: panel (top pull-down), kindle (BL hold), switch (BR hold), clear, invert, light, poke
VD=${VD:-/mnt/base-us/kinadriod}
W=/dev/shm/kinadriod
X=$W/kfb
SYS=/mnt/base-us/system/kinadriod

# Fast path for touch poke & top-swipe panel (zero config sourcing, zero extra forks!)
if [ "$1" = poke ]; then
    lipc-set-prop -i com.lab126.powerd touchScreenSaverTimeout 1 2>/dev/null
    exit 0
fi
if [ "$1" = panel ]; then
    # Direct 2ms inotify wake to MiniStub QuickPanelOverlay (skips cmd_listen + pkg_pids round-trip!)
    if [ -d "$X/ctl" ]; then
        _pt="$$.$(cut -d' ' -f1 /proc/uptime 2>/dev/null || echo 0)"
        printf '%s\n' "$_pt" > "$X/ctl/panel.req.tmp" 2>/dev/null \
            && chmod 644 "$X/ctl/panel.req.tmp" 2>/dev/null \
            && mv -f "$X/ctl/panel.req.tmp" "$X/ctl/panel.req" 2>/dev/null
        (
            _i=0
            while [ $_i -lt 6 ]; do
                usleep 100000 2>/dev/null || sleep 1
                [ "$(cat "$X/home/panel.ack" 2>/dev/null)" = "$_pt" ] && exit 0
                _i=$((_i + 1))
            done
            [ -p "$X/ctl/cmd" ] && printf '\npanel\n' > "$X/ctl/cmd" 2>/dev/null
        ) </dev/null >/dev/null 2>&1 &
        exit 0
    fi
    [ -p "$X/ctl/cmd" ] && ( printf '\npanel\n' > "$X/ctl/cmd" ) </dev/null >/dev/null 2>&1 &
    exit 0
fi

[ -f "$VD/boot/mini-config.conf" ] && . "$VD/boot/mini-config.conf"
[ -f "$SYS/settings.conf" ] && . "$SYS/settings.conf"

send() {
    _p=$(cat "$W/cmd.pid" 2>/dev/null)
    [ -n "$_p" ] && kill -0 "$_p" 2>/dev/null || return 0
    ( printf '\n%s\n' "$1" > "$X/ctl/cmd" ) </dev/null >/dev/null 2>&1 &
}

fifo_put() {
    _p=$(cat "$W/epd.pid" 2>/dev/null)
    [ -p "$X/epd.fifo" ] && [ -n "$_p" ] && kill -0 "$_p" 2>/dev/null || return 0
    ( echo "$1" > "$X/epd.fifo" ) & _fp=$!
    ( sleep 2; kill "$_fp" 2>/dev/null ) </dev/null >/dev/null 2>&1 &
}

exit_send() {
    rm -f "$W/exit.ack"
    send exit
    # Safety net: if cmd_listen doesn't pick up exit within 6s, run --exit directly
    ( _i=0
      while [ $_i -lt 12 ]; do usleep 500000; [ -e "$W/exit.ack" ] && exit 0; _i=$((_i + 1)); done
      _p=$(cat "$W/pid" 2>/dev/null); [ -n "$_p" ] && kill -0 "$_p" 2>/dev/null || exit 0
      cd / && exec setsid sh "$VD/boot/veradroid.sh" --exit ) </dev/null >/dev/null 2>&1 &
}

run_action() {
    case "$1" in
        ''|none) ;;
        panel)   send panel ;;
        home)    send home ;;
        switch)  send switch ;;
        kindle|return) fifo_put "BADGE 1000 bl kindle KINDLE|正在返回 Kindle"; exit_send ;;
        clear|refresh) fifo_put FULL ;;
        invert)  send invert ;;
        stop)    send stop ;;
        restart) send restart ;;
        sleep)   lipc-set-prop -i com.lab126.powerd powerButton 1 2>/dev/null || powerd_test -p >/dev/null 2>&1 ;;
        app.*)
            _pkg=${1#app.}
            case "$_pkg" in ''|*[!A-Za-z0-9._]*) ;; *) send "launch $_pkg" ;; esac ;;
    esac
}

case "$1" in
    panel)  run_action panel ;;
    clear)  run_action "${G_TWO_TAP_ACT:-clear}" ;;
    invert) run_action "${G_TWO_LONG_ACT:-invert}" ;;
    tl)     run_action "${G_TL:-none}" ;;
    tr)     run_action "${G_TR:-none}" ;;
    bl)     run_action "${G_BL:-kindle}" ;;
    br)     run_action "${G_BR:-home}" ;;
    eb)     run_action "$2" ;;
    light)
        _p=com.lab126.powerd
        _cur=$(lipc-get-prop "$_p" flIntensity 2>/dev/null)
        _max=$(lipc-get-prop "$_p" flMaxIntensity 2>/dev/null)
        [ -n "$_cur" ] && [ -n "$_max" ] || exit 0
        [ "$2" = "+" ] && _n=$((_cur + 2)) || _n=$((_cur - 2))
        [ $_n -lt 0 ] && _n=0; [ $_n -gt "$_max" ] && _n=$_max
        lipc-set-prop -i "$_p" flIntensity "$_n" 2>/dev/null ;;
esac
