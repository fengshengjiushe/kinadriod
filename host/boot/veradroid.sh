#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# VeraDroid Mini Ultra-Slim — Main Entry (2-App KV Optimized)
# Usage: sh veradroid.sh [pkg_name | --exit]
{
case "$1" in --in-ns|--in-chroot) ;; *)
    for _fd in $(ls /proc/$$/fd 2>/dev/null); do
        case "$_fd" in 0|1|2|*[!0-9]*) ;; *) eval "exec $_fd>&-" ;; esac
    done ;;
esac
umask 022
VD=${VD:-$(cd "$(dirname "$0")/.." && pwd)}
. "$VD/boot/lib/common.sh"
for _m in settings squashfs kmod slim memory framework container input network freeze sleep status ota apps; do
    . "$VD/boot/lib/$_m.sh"
done
mkdir -p "$SYS" "$W"
settings_load

if [ "$1" = "--in-ns" ]; then run_in_ns "$2" "$3" "$4"; exit 1; fi
if [ "$1" = "--in-chroot" ]; then HOSTNS=1 run_in_ns "$2" "$3" "$4"; exit 1; fi
if [ "$1" = "--exit" ]; then
    exec >>/tmp/kinadriod-stop.log 2>&1
    do_exit; exit 0
fi

# Keep log under 256 KB
[ -f "$LOG" ] && [ "$(wc -c < "$LOG" 2>/dev/null || echo 0)" -gt 262144 ] && \
    tail -c 131072 "$LOG" > "$LOG.tmp" 2>/dev/null && mv -f "$LOG.tmp" "$LOG"
if ( : >>"$LOG" ) 2>/dev/null; then exec >>"$LOG" 2>&1
else exec >>/tmp/kinadriod-start.log 2>&1; fi

if [ -z "${VERADROID_DETACHED:-}" ]; then
    echo 0 > /proc/$$/oom_score_adj 2>/dev/null
    if command -v setsid >/dev/null 2>&1 && command -v env >/dev/null 2>&1; then
        exec env -i VERADROID_DETACHED=1 PATH="$PATH" setsid sh "$0" "$@" </dev/null
    fi
    VERADROID_DETACHED=1
fi

echo "== $(date) start ultra-slim app=${1:-auto} =="
REQ_APP=${1:-}
case "$REQ_APP" in ''|home) REQ_APP= ;; esac

# Do not start while Kindle is shutting down
if [ -e /tmp/shutdown_in_progress ] && initctl status shutdown 2>/dev/null | grep -q 'start/'; then
    exit 0
fi

# Already running? Just launch/switch requested app
P=$(cat "$W/pid" 2>/dev/null)
if [ -n "$P" ] && kill -0 "$P" 2>/dev/null; then
    if [ -n "$REQ_APP" ]; then
        launch_app "$REQ_APP"
    fi
    exit 0
fi

# Prevent concurrent starts
if ! mkdir "$W/starting" 2>/dev/null; then
    _op=$(cat "$W/starting/pid" 2>/dev/null)
    if vd_lock_alive "$_op"; then exit 0; fi
fi
echo $$ > "$W/starting/pid"
trap 'rm -f "$W/starting/pid"; rmdir "$W/starting" 2>/dev/null' EXIT

# Clean any stale leftovers
sh "$VD/boot/stop.sh" --stale >/dev/null 2>&1
storage_mount || { vd_notice "系统镜像挂载失败，请重启 Kindle 后重试" "Failed to mount system image"; framework_paused && framework_start; exit 1; }
type sqsh_mount >/dev/null 2>&1 && sqsh_mount
settings_load
if [ -n "$REQ_APP" ]; then
    ACTIVE_APP=$REQ_APP
    SINGLE_APP=$REQ_APP
    vd_conf_set "$SYS/settings.conf" ACTIVE_APP "$REQ_APP" 2>/dev/null || true
    vd_conf_set "$SYS/settings.conf" SINGLE_APP "$REQ_APP" 2>/dev/null || true
fi

cpu_gov_set performance 2>/dev/null || true
kmod_load
[ -d "$R" ] && [ -e "$R/init" ] || { cpu_gov_restore 2>/dev/null || true; vd_notice "找不到 Android 系统文件，请重新安装" "System rootfs missing"; exit 1; }

FRAMEWORK_AFTER_SAVE='splash_progress "正在启动 kinadriod..." 10 1'
framework_stop || { cpu_gov_restore 2>/dev/null || true; vd_notice "无法暂停 Kindle 界面" "Could not pause Kindle UI"; exit 1; }

touch "$W/splash.on"
display_prepare
touch "$X/ctl/sleep"
rm -f "$W/epd.restarts"
display_start
settings_publish
page_keys_enable
touch_setup
input_start || { log_release; sh "$VD/boot/stop.sh" >/dev/null 2>&1; vd_notice "找不到触摸屏" "No touch screen"; exit 1; }
splash_progress "正在启动 kinadriod..." 25 0

if hostns; then
    echo "androidboot.hardware=kindle androidboot.zygote=zygote32 androidboot.vdhostnet=1" > "$W/cmdline"
else
    echo "androidboot.hardware=kindle androidboot.zygote=zygote32" > "$W/cmdline"
fi

# Sync simple timezone from Kindle if available
if [ -r /etc/localtime ] && [ -d "$SYS/data/property" ]; then
    [ -f "$SYS/data/property/persist.sys.timezone" ] || {
        printf 'Asia/Shanghai' > "$SYS/data/property/persist.sys.timezone" 2>/dev/null
        chmod 600 "$SYS/data/property/persist.sys.timezone" 2>/dev/null
    }
fi

zram_on
slim_apply
su_hide
readahead_on
loopdio_on
net_setup
netd_hostnet_fix
ensure_installd_dirs

container_start || { log_release; sh "$VD/boot/stop.sh" >/dev/null 2>&1; vd_notice "Android 容器启动失败" "Container failed to start"; exit 1; }
splash_progress "正在启动 kinadriod..." 40 0
net_start
dedup_start

# Start minimal background helpers (cmd, sleep, watchdog, idle-freeze, shutwatch)
cmd_listen &
echo $! > "$W/cmd.pid"
sleep_watch &
echo $! > "$W/sleep.pid"
watchdog &
echo $! > "$W/watchdog.pid"
idle_freeze_watch &
echo $! > "$W/idlefz.pid"
if [ -x "$VD/bin/vdshutwatch" ] && ! alive "$W/shutw.pid"; then
    cp "$VD/boot/stop.sh" "$W/stop-shutdown.sh"
    ( cd / && exec "$VD/bin/vdshutwatch" env VD="$VD" sh "$W/stop-shutdown.sh" --shutdown ) </dev/null >>"$W/shutw.log" 2>&1 &
    echo $! > "$W/shutw.pid"
fi
host_oom_protect

after_boot &
echo $! > "$W/afterboot.pid"
t "started (ultra-slim 2-app mode)"
# Record session start time & battery % for exact drain calculation on exit
_b0=$(lipc-get-prop com.lab126.powerd battLevel 2>/dev/null)
_t0=$(date +%s 2>/dev/null)
case "$_b0:$_t0" in [0-9]*:[0-9]*) printf '%s %s\n' "$_t0" "$_b0" > "$W/bat.start" 2>/dev/null ;; esac
exit 0
}
