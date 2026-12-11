#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Ultra-Slim clean stop & Kindle UI restore
VD=${VD:-$(cd "$(dirname "$0")/.." && pwd)}
. "$VD/boot/lib/common.sh"
for _m in settings squashfs memory freeze framework container input network; do
    . "$VD/boot/lib/$_m.sh"
done

STALE=; [ "$1" = "--stale" ] && STALE=1
SHUT=;  [ "$1" = "--shutdown" ] && SHUT=1
RS=;    [ -f "$W/restarting" ] && RS=1

# Fast exit for --stale if already completely clean
if [ -n "$STALE" ] && [ ! -f "$W/pid" ] && [ ! -d "$W/kfb" ] && [ ! -d "$FZ" ] && [ -z "$(chroot_pids)" ]; then
    exit 0
fi

[ -z "$STALE" ] && { echo $$ > /tmp/kinadriod-stop.pid; trap 'rm -f /tmp/kinadriod-stop.pid' EXIT; }
[ -z "$STALE" ] && read_stats_stop 2>/dev/null || true

# Log exact session battery drain into USB-visible kinadriod/logs/battery.log
if [ -z "$STALE" ] && [ -z "$RS" ] && [ -f "$W/bat.start" ]; then
    read -r _bt0 _bb0 < "$W/bat.start" 2>/dev/null
    _bt1=$(date +%s 2>/dev/null)
    _bb1=$(lipc-get-prop com.lab126.powerd battLevel 2>/dev/null)
    case "$_bt0:$_bb0:$_bt1:$_bb1" in
        [0-9]*:[0-9]*:[0-9]*:[0-9]*)
            _mins=$(( (_bt1 - _bt0) / 60 ))
            _drop=$(( _bb0 - _bb1 ))
            _rate="?"
            [ "$_mins" -gt 0 ] && _rate=$(awk -v d="$_drop" -v m="$_mins" 'BEGIN{printf "%.1f", d*60.0/m}')
            mkdir -p "$VD/logs" 2>/dev/null
            printf '%s | %d min | %d%% -> %d%% (drop %d%%, %s%%/h)\n' \
                "$(date '+%Y-%m-%d %H:%M')" "$_mins" "$_bb0" "$_bb1" "$_drop" "$_rate" >> "$VD/logs/battery.log" 2>/dev/null
            ;;
    esac
    rm -f "$W/bat.start"
fi

[ -d "$FZ" ] && android_thaw 2>/dev/null || true
net_resume 2>/dev/null || true

# Collect ancestor PIDs so stop.sh never kills its caller
_anc=" $$ "; _ap=$$; _ai=0
while [ $_ai -lt 12 ]; do
    _ap=$(awk '$1=="PPid:"{print $2; exit}' "/proc/$_ap/status" 2>/dev/null)
    case "$_ap" in ''|0|1|*[!0-9]*) break ;; esac
    _anc="$_anc$_ap "; _ai=$((_ai + 1))
done
in_anc() { case "$_anc" in *" $1 "*) return 0 ;; esac; return 1; }

for _f in watchdog sleep cmd afterboot slirp shutw dedup idlefz typing; do
    _p=$(cat "$W/$_f.pid" 2>/dev/null)
    [ -n "$_p" ] || continue
    for _c in $(pgrep -P "$_p" 2>/dev/null); do
        in_anc "$_c" || kill -9 "$_c" 2>/dev/null
    done
    in_anc "$_p" || kill -9 "$_p" 2>/dev/null
    rm -f "$W/$_f.pid"
done

_croot=$(chroot_root)
input_stop
display_stop
dedup_stop 2>/dev/null || true
[ -z "$STALE" ] && [ -z "$SHUT" ] && [ -z "$RS" ] && splash_progress "正在返回 Kindle 书架..." 15 1

# Kill container init & all container processes
_ip=$(cat "$W/pid" 2>/dev/null)
[ -n "$_ip" ] && kill -9 "$_ip" 2>/dev/null || true
_up=$(cat "$W/unshare.pid" 2>/dev/null)
[ -n "$_up" ] && kill -9 "$_up" 2>/dev/null || true
for _p in $(pgrep -f "sh .*--in-ns|sh .*--in-chroot" 2>/dev/null); do
    in_anc "$_p" || kill -9 "$_p" 2>/dev/null
done

if [ "$(cat "$W/mode" 2>/dev/null)" = chroot ] || [ ! -e /proc/self/ns/pid ]; then
    _i=0
    while [ $_i -lt 15 ]; do
        _cp=$(chroot_pids "$_croot")
        [ -n "$_cp" ] || break
        kill -CONT $_cp 2>/dev/null; kill -9 $_cp 2>/dev/null
        usleep 200000; _i=$((_i + 1))
    done
    awk -v r="$R/" 'index($2, r) == 1 { print length($2), $2 }' /proc/mounts | sort -rn | while read -r _ _m; do
        umount "$_m" 2>/dev/null || umount -l "$_m" 2>/dev/null
    done
fi

awk -v d="$SYS" 'index($2, d "/") == 1 {print length($2), $2}' /proc/mounts | sort -rn | while read -r _ _m; do
    umount -l "$_m" 2>/dev/null || true
done
while grep -q " $R " /proc/mounts; do umount -l "$R" || break; done
freezer_cleanup

# Copy recent boot/EPD logs to USB-visible kinadriod/logs/ on clean exit for zero-SSH troubleshooting
if [ -z "$STALE" ] && [ -z "$RS" ]; then
    mkdir -p "$VD/logs" 2>/dev/null || true
    [ -f "$LOG" ] && tail -c 65536 "$LOG" > "$VD/logs/kinadriod.log" 2>/dev/null || true
    [ -f "$W/epd.log" ] && tail -c 16384 "$W/epd.log" > "$VD/logs/epd.log" 2>/dev/null || true
    [ -f "$W/input.err" ] && tail -c 8192 "$W/input.err" > "$VD/logs/input.log" 2>/dev/null || true
    [ -f "$SYS/data/anr/traces.txt" ] && head -n 180 "$SYS/data/anr/traces.txt" > "$VD/logs/anr-traces.txt" 2>/dev/null || true
fi

rm -f "$W/pid" "$W/unshare.pid" "$W/mode" "$W/frozen" "$W/saver_frozen" "$W/saver_nofreeze" \
      "$W/booted" "$W/splash.on" "$W/cmdline" "$W/sleep.cur" "$W/sleep.ev."* "$W/typing.on" \
      "$W/epd.log" "$W/input.log" "$W/input.err" "$W/slirp.sock" "$W/slirp.log" "$W/exit.ack"
rm -rf "$W/exiting" "$W/kfb"

if [ -n "$STALE" ]; then
    loopdio_restore 2>/dev/null || true
    zram_restore 2>/dev/null || true
    type sqsh_umount >/dev/null 2>&1 && sqsh_umount
    storage_umount
    exit 0
fi

readahead_restore 2>/dev/null || true
loopdio_restore 2>/dev/null || true
zram_restore 2>/dev/null || true
[ -z "$SHUT" ] && [ -z "$RS" ] && splash_progress "正在返回 Kindle 书架..." 35 0
[ -z "$RS" ] && wifi_restore_iface

if [ -n "$RS" ]; then
    rm -f "$W/restarting"
elif [ -z "$SHUT" ]; then
    framework_start
else
    vdkaf_stop 2>/dev/null || true
fi

sys_holders_kill
type sqsh_umount >/dev/null 2>&1 && sqsh_umount
# On hot-restart (RS=1, e.g. OTA apply), keep $SYS mounted so veradroid.sh immediately reuses it
# without hitting loop-still-busy even when invoked by older in-memory do_restart (< v1.2.7).
[ -z "$RS" ] && storage_umount
[ -z "$SHUT" ] && [ -z "$RS" ] && userstore_check
echo stopped
