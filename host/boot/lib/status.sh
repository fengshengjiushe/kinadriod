# SPDX-License-Identifier: GPL-3.0-or-later
# Minimal /dev/kfb/ctl/status writer (battery, frontlight, Wi-Fi, free RAM/disk, 2-app state)

status_write() {
    [ -d "$X/ctl" ] || return 0
    _p=com.lab126.powerd
    _bat=$(lipc-get-prop "$_p" battLevel 2>/dev/null)
    _chg=$(lipc-get-prop "$_p" isCharging 2>/dev/null)
    _fl=$(lipc-get-prop "$_p" flIntensity 2>/dev/null)
    _flmax=$(lipc-get-prop "$_p" flMaxIntensity 2>/dev/null)
    if [ "${FL_WARM:-lipc}" != none ] && [ "${HAS_WARMTH:-1}" != 0 ]; then
        _warm=$(lipc-get-prop "$_p" currentAmberLevel 2>/dev/null)
    else
        _warm=
    fi
    _haswarm=0
    case "$_warm" in [0-9]|[0-9][0-9]) _haswarm=1 ;; *) _warm=0 ;; esac
    _wifi=$(wifi_state)
    _hasbt=$(bt_available)
    _bt=0; [ "$_hasbt" = 1 ] && _bt=$(bt_state)
    _inv=$(sed -n 's/^KFB_INVERT=//p' "$X/settings" 2>/dev/null)
    _mem=$(awk '/^MemAvailable:/{a=$2} /^MemFree:/{f=$2} /^Cached:/{c=$2} END{print int((a ? a : f + c) / 1024)}' /proc/meminfo 2>/dev/null)
    _df_sys=$(df -Pk "$SYS" 2>/dev/null | awk 'NR==2{print int($2/1024), int($3/1024), int($4/1024); exit}')
    set -- ${_df_sys:-0 0 0}
    _disktot=${1:-0}; _diskused=${2:-0}; _disk=${3:-0}
    _hostfree=$(df -Pk /mnt/base-us 2>/dev/null | awk 'NR==2{print int($4/1024); exit}')
    _imgsz=0
    if [ -f "$SYSTEM_IMG" ]; then
        _imgb=$(file_size_bytes "$SYSTEM_IMG")
        _imgsz=$(awk -v b="${_imgb:-0}" 'BEGIN{printf "%d", b / 1048576}')
    fi
    [ "${_imgsz:-0}" -gt 0 ] || _imgsz=$_disktot
    _vd_uniq _su
    {
        echo "battery=${_bat:-0}"
        echo "charging=${_chg:-0}"
        echo "light=${_fl:-0}"
        echo "lightmax=${_flmax:-24}"
        echo "warmth=${_warm:-0}"
        echo "warmmax=24"
        echo "haswarmth=${_haswarm:-0}"
        echo "haslight=1"
        echo "hasanim=0"
        echo "wifi=${_wifi:-1}"
        echo "hasbt=${_hasbt:-0}"
        echo "bt=${_bt:-0}"
        echo "invert=${_inv:-0}"
        echo "lowmem=1"
        echo "kindleui=$(kindle_ui_mode)"
        echo "memfree_mb=${_mem:-0}"
        echo "diskfree_mb=${_disk:-0}"
        echo "diskused_mb=${_diskused:-0}"
        echo "disktotal_mb=${_disktot:-0}"
        echo "imgsize_mb=${_imgsz:-0}"
        echo "hostfree_mb=${_hostfree:-0}"
        echo "turbo=1"
        echo "minibuild=ultra-2app"
        _kv=$(tr -d ' \r\n' < "$VD/version" 2>/dev/null || true)
        echo "version=${_kv:-1.2.14}"
        echo "model=${MODEL_SUB:-kv}"
        echo "app1=${APP_1:-}"
        echo "app2=${APP_2:-}"
        echo "active_app=${ACTIVE_APP:-}"
        _ad=0; type aot_all_done >/dev/null 2>&1 && aot_all_done && _ad=1
        echo "aot_done=$_ad"
        echo "aot_running=$([ -f "$W/aot.running" ] && echo 1 || echo 0)"
        read_stats_values 2>/dev/null || { RS_TODAY_S=0; RS_WEEK_S=0; RS_TOTAL_S=0; }
        echo "read_today_s=${RS_TODAY_S:-0}"
        echo "read_week_s=${RS_WEEK_S:-0}"
        echo "read_total_s=${RS_TOTAL_S:-0}"
    } > "$X/ctl/status.tmp.$_su" && mv -f "$X/ctl/status.tmp.$_su" "$X/ctl/status" || rm -f "$X/ctl/status.tmp.$_su"
}
