# SPDX-License-Identifier: GPL-3.0-or-later
# KV / 512MB Ultra-Slim memory, swap, CPU & PagePress tuning (KSM disabled, zero background bloat)

overcommit_on() {
    _mt=$(awk '/^MemTotal:/{print $2}' /proc/meminfo)
    case "$(uname -r)" in [1-4].*) ;; *) [ -n "$_mt" ] && [ "$_mt" -lt 700000 ] || return 0 ;; esac
    [ -f "$W/overcommit.state" ] || cat /proc/sys/vm/overcommit_memory > "$W/overcommit.state" 2>/dev/null
    echo 1 > /proc/sys/vm/overcommit_memory 2>/dev/null
}
overcommit_restore() {
    [ -f "$W/overcommit.state" ] || return 0
    cat "$W/overcommit.state" > /proc/sys/vm/overcommit_memory 2>/dev/null
    rm -f "$W/overcommit.state"
}

LMK_SYS=/sys/module/lowmemorykiller/parameters
lmk_kernel_tune() {
    [ -f "$LMK_SYS/minfree" ] || return 0
    _lmt=$(awk '/^MemTotal:/{print $2}' /proc/meminfo 2>/dev/null)
    [ -n "$_lmt" ] && [ "$_lmt" -lt 700000 ] || return 0
    _mf=$LMK_SYS/minfree; _ad=$LMK_SYS/adj
    [ -f "$W/lmk.state" ] || { cat "$_mf"; [ -f "$_ad" ] && cat "$_ad"; } > "$W/lmk.state" 2>/dev/null
    read -r _cur < "$_mf" 2>/dev/null
    [ "$_cur" = "2048,3072,4096,8192,14336,16384" ] && return 0
    echo "2048,3072,4096,8192,14336,16384" > "$_mf" 2>/dev/null
    [ -f "$_ad" ] && echo "0,100,200,300,900,906" > "$_ad" 2>/dev/null || true
}
lmk_kernel_restore() {
    [ -f "$W/lmk.state" ] || return 0
    { read -r _mf; read -r _ad; } < "$W/lmk.state"
    [ -n "$_ad" ] && [ -f "$LMK_SYS/adj" ] && echo "$_ad" > "$LMK_SYS/adj" 2>/dev/null
    [ -n "$_mf" ] && echo "$_mf" > "$LMK_SYS/minfree" 2>/dev/null
    rm -f "$W/lmk.state"
}

lmk_tune() {
    lmk_kernel_tune 2>/dev/null || true
    [ -x "$VD/bin/vdlmk" ] || return 0
    _s=/proc/$P/root/dev/socket/lmkd
    _i=0; while [ ! -S "$_s" ] && [ $_i -lt 20 ]; do sleep 1; _i=$((_i + 1)); done
    if [ -S "$_s" ]; then
        _lmt=$(awk '/^MemTotal:/{print $2}' /proc/meminfo 2>/dev/null)
        if [ -n "$_lmt" ] && [ "$_lmt" -ge 700000 ] 2>/dev/null; then
            _lt="6144:0 8192:100 10240:200 12288:300 20480:900 24576:906"
        else
            _lt="2048:0 3072:100 4096:200 8192:300 14336:900 16384:906"
        fi
        "$VD/bin/vdlmk" "$_s" $_lt >>"$LOG" 2>&1 \
            && t "lmk: lmkd thresholds set ($_lt)"
    fi
}

heap_values() {
    _hm=$(awk '/^MemTotal:/{print $2}' /proc/meminfo)
    if [ -n "$_hm" ] && [ "$_hm" -ge 750000 ] 2>/dev/null; then
        _hg=256m; _hs=512m
    elif [ -n "$_hm" ] && [ "$_hm" -lt 400000 ] 2>/dev/null; then
        _hg=64m; _hs=128m
    else
        _hg=128m; _hs=192m
    fi
    echo "${HEAP_GROWTH:-$_hg} ${HEAP_SIZE:-$_hs}"
}

_bp_set() { # file key val
    if grep -q "^$2=" "$1"; then
        if type prop_sed_inplace >/dev/null 2>&1; then
            prop_sed_inplace "s|^$2=.*|$2=$3|" "$1"
        else
            sed -i "s|^$2=.*|$2=$3|" "$1"
        fi
    else
        echo "$2=$3" >> "$1"
    fi
}

heap_fix() {
    _f=$R/system/build.prop
    [ -f "$_f" ] || return 0
    _hm=$(awk '/^MemTotal:/{print $2}' /proc/meminfo 2>/dev/null)
    set -- $(heap_values); _hg=$1; _hs=$2
    if [ -n "$_hm" ] && [ "$_hm" -ge 750000 ] 2>/dev/null; then
        # High-RAM (1 GB+) Kindles (Colorsoft / PW6 / PW7 / Scribe): match upstream pw6 (full RAM mode, generous heap & HWUI)
        _bp_set "$_f" dalvik.vm.heapgrowthlimit "$_hg"
        _bp_set "$_f" dalvik.vm.heapsize "$_hs"
        _bp_set "$_f" ro.config.low_ram false
        _bp_set "$_f" ro.config.max_starting_bg "${MAX_STARTING_BG:-2}"
        _bp_set "$_f" ro.sys.fw.bg_apps_limit 2
        _bp_set "$_f" dalvik.vm.jitmaxsize 8m
        _bp_set "$_f" ro.hwui.texture_cache_size 24
        _bp_set "$_f" ro.hwui.layer_cache_size 16
        _bp_set "$_f" ro.hwui.r_buffer_cache_size 2
        _hdesc="1GB high-ram $_hg/$_hs + HWUI(24m)"
    else
        # 512 MB / 256 MB Kindles (KV / PW3 / PW4 / KPW5 / KT6): ultra-slim heap & HWUI caches
        _bp_set "$_f" dalvik.vm.heapstartsize "${HEAP_START:-6m}"
        _bp_set "$_f" dalvik.vm.heapgrowthlimit "$_hg"
        _bp_set "$_f" dalvik.vm.heapsize "$_hs"
        _bp_set "$_f" dalvik.vm.heapminfree 512k
        _bp_set "$_f" dalvik.vm.heapmaxfree 2m
        _bp_set "$_f" dalvik.vm.heaptargetutilization 0.75
        _bp_set "$_f" ro.config.low_ram true
        _bp_set "$_f" ro.config.max_starting_bg "${MAX_STARTING_BG:-1}"
        _bp_set "$_f" ro.sys.fw.bg_apps_limit 1
        _bp_set "$_f" dalvik.vm.dex2oat-threads 1
        _bp_set "$_f" dalvik.vm.image-dex2oat-threads 1
        _bp_set "$_f" dalvik.vm.jitmaxsize 8m
        _bp_set "$_f" ro.hwui.texture_cache_size 8
        _bp_set "$_f" ro.hwui.layer_cache_size 4
        _bp_set "$_f" ro.hwui.path_cache_size 2
        _bp_set "$_f" ro.hwui.shape_cache_size 1
        _bp_set "$_f" ro.hwui.gradient_cache_size 0.5
        _bp_set "$_f" ro.hwui.drop_shadow_cache_size 1
        _bp_set "$_f" ro.hwui.r_buffer_cache_size 1
        _hdesc="low-ram 6m/$_hg/$_hs + slim HWUI(8m)"
    fi
    _bp_set "$_f" persist.sys.strictmode.disable true
    _bp_set "$_f" pm.dexopt.first-boot verify-at-runtime
    _bp_set "$_f" pm.dexopt.install verify-at-runtime
    _bp_set "$_f" pm.dexopt.bg-dexopt verify-at-runtime
    _bp_set "$_f" dalvik.vm.usejit true
    _bp_set "$_f" dalvik.vm.usejitprofiles true
    _bp_set "$_f" dalvik.vm.jitthreshold 1000
    _bp_set "$_f" debug.hwui.render_dirty_regions false
    _bp_set "$_f" persist.sys.scrollingcache 3
    _bp_set "$_f" ro.logd.size 16K
    _bp_set "$_f" persist.log.tag E
    _bp_set "$_f" debug.sf.nobootanimation 1
    # Device identity
    case "${MODEL_SUB:-kv}" in
        kv)  _mn="Kindle Voyage" ;;
        pw3) _mn="Kindle Paperwhite 3" ;;
        pw2) _mn="Kindle Paperwhite 2" ;;
        pw4) _mn="Kindle Paperwhite 4" ;;
        pw5) _mn="Kindle Paperwhite 5" ;;
        pw6) _mn="Kindle Paperwhite 6" ;;
        cs)  _mn="Kindle Colorsoft" ;;
        ksc) _mn="Kindle Scribe Colorsoft" ;;
        *)   _mn="Kindle" ;;
    esac
    _bp_set "$_f" ro.product.model "$_mn"
    _bp_set "$_f" ro.product.brand Kindle
    _bp_set "$_f" ro.product.manufacturer Amazon
    t "memory: $_hdesc (model=$_mn)"
}

swapon_prio() {
    swapon -p "$1" "$2" 2>/dev/null || swapon "$2" 2>/dev/null
}

vm_tune_on() {
    for _kv in "page-cluster:0" "vfs_cache_pressure:60" "dirty_background_ratio:5" "dirty_ratio:15"; do
        _k=${_kv%%:*}; _v=${_kv#*:}; _f=/proc/sys/vm/$_k
        [ -w "$_f" ] || continue
        [ -f "$W/vm.$_k.orig" ] || cat "$_f" > "$W/vm.$_k.orig" 2>/dev/null
        echo "$_v" > "$_f" 2>/dev/null
    done
    # Keep KSM OFF on single-core A9 to avoid constant background CPU scanning
    [ "${KSM_ENABLE:-0}" = 0 ] && [ -w /sys/kernel/mm/ksm/run ] && echo 0 > /sys/kernel/mm/ksm/run 2>/dev/null || true
}
vm_tune_restore() {
    for _k in page-cluster vfs_cache_pressure dirty_background_ratio dirty_ratio; do
        [ -f "$W/vm.$_k.orig" ] || continue
        [ -w "/proc/sys/vm/$_k" ] && cat "$W/vm.$_k.orig" > "/proc/sys/vm/$_k" 2>/dev/null
        rm -f "$W/vm.$_k.orig"
    done
}

swapfile_on() {
    _hm=$(awk '/^MemTotal:/{print $2}' /proc/meminfo 2>/dev/null)
    if [ -n "$_hm" ] && [ "$_hm" -ge 750000 ] 2>/dev/null; then
        # 1 GB+ Kindles (Colorsoft / PW6): use fast in-RAM zram0 only; skip FUSE-backed loop swapfile to avoid iowait thrashing
        rm -f "$SYS/vdswap.img" 2>/dev/null || true
        return 0
    fi
    _n=${SWAPFILE_MB:-128}
    case "$_n" in ''|0|*[!0-9]*) return 0 ;; esac
    [ "$_n" -gt 256 ] && _n=256
    _sf=$SYS/vdswap.img
    grep -q "^$_sf " /proc/swaps 2>/dev/null && return 0
    _have=$(( $(stat -c %s "$_sf" 2>/dev/null || echo 0) / 1048576 ))
    if [ "$_have" != "$_n" ]; then
        rm -f "$_sf"
        _free=$(df -m "$SYS" 2>/dev/null | awk 'NR==2{print $4}')
        [ -n "$_free" ] && [ "$_free" -gt $((_n + 128)) ] 2>/dev/null || { t "swapfile: not enough free space (${_free:-?}MB)"; return 0; }
        t "swapfile: creating ${_n}MB $_sf"
        dd if=/dev/zero of="$_sf" bs=1048576 count="$_n" 2>/dev/null \
            && chmod 600 "$_sf" && mkswap "$_sf" >/dev/null 2>&1 \
            || { rm -f "$_sf"; return 0; }
    fi
    swapon_prio 10 "$_sf" || { mkswap "$_sf" >/dev/null 2>&1 && swapon_prio 10 "$_sf"; }
    t "swapfile: ${_n}MB active (prio 10)"
}
swapfile_off() {
    _sf=$SYS/vdswap.img
    grep -q "^$_sf " /proc/swaps 2>/dev/null && swapoff "$_sf" 2>/dev/null || true
}

zram_algo_lz4() {
    [ -w "$1/comp_algorithm" ] || return 0
    for _za in lz4 lzo; do
        grep -qw "$_za" "$1/comp_algorithm" 2>/dev/null && { echo "$_za" > "$1/comp_algorithm" 2>/dev/null; break; }
    done
}

# Hot-add /dev/zram1 on >=700MB Kindles (Colorsoft/PW6) when Kindle OS already occupies tiny 128MB zram0
zram_extra() {
    _ze_want=${1:-512}
    _ze_mt=$(awk '/^MemTotal:/{print $2}' /proc/meminfo 2>/dev/null)
    [ -n "$_ze_mt" ] && [ "$_ze_mt" -ge 700000 ] 2>/dev/null || return 0
    [ "$_ze_want" -gt 0 ] 2>/dev/null || return 0
    [ -w /sys/class/zram-control/hot_add ] || return 0
    grep -q '^/dev/zram0 ' /proc/swaps 2>/dev/null || return 0
    awk '$1 ~ /^\/dev\/zram[1-9][0-9]*$/ { f = 1 } END { exit !f }' /proc/swaps 2>/dev/null && return 0
    _ze_have=$(awk '$1 == "/dev/zram0" { print int($3 / 1024) }' /proc/swaps 2>/dev/null)
    _ze_need=$((_ze_want - ${_ze_have:-0}))
    [ "$_ze_need" -ge 64 ] 2>/dev/null || return 0
    _ze_n=$(cat /sys/class/zram-control/hot_add 2>/dev/null)
    case "$_ze_n" in ''|*[!0-9]*) t "zram: hot_add failed"; return 0 ;; esac
    _ze_b=/sys/block/zram$_ze_n
    _ze_d=$(cat "$_ze_b/dev" 2>/dev/null)
    [ -e "/dev/zram$_ze_n" ] || { [ -n "$_ze_d" ] && mknod "/dev/zram$_ze_n" b "${_ze_d%%:*}" "${_ze_d#*:}" 2>/dev/null; }
    zram_algo_lz4 "$_ze_b"
    if echo "${_ze_need}M" > "$_ze_b/disksize" && mkswap "/dev/zram$_ze_n" >/dev/null 2>&1 && swapon_prio 100 "/dev/zram$_ze_n"; then
        t "zram: zram0 busy at ${_ze_have}MB, added zram${_ze_n} ${_ze_need}MB (prio 100, total ${_ze_want}MB)"
    else
        echo 1 > "$_ze_b/reset" 2>/dev/null || true
        echo "$_ze_n" > /sys/class/zram-control/hot_remove 2>/dev/null || true
        t "zram: could not add zram${_ze_n}"
    fi
}

zram_on() {
    overcommit_on
    heap_fix
    vm_tune_on
    tune_apply
    lmk_kernel_tune
    _Z=/sys/block/zram0
    _zhm=$(awk '/^MemTotal:/{print $2}' /proc/meminfo 2>/dev/null)
    if [ -n "$_zhm" ] && [ "$_zhm" -ge 700000 ] 2>/dev/null; then
        _zm=${ZRAM_MB:-512}
        [ "$_zm" -gt 512 ] 2>/dev/null && _zm=512
    else
        _zm=${ZRAM_MB:-256}
        [ "$_zm" -gt 256 ] 2>/dev/null && _zm=256
    fi
    if [ -e "$_Z/disksize" ] && [ "$_zm" -gt 0 ] 2>/dev/null; then
        if ! grep -q '^/dev/zram0 ' /proc/swaps; then
            [ "$(cat "$_Z/disksize")" != 0 ] && echo 1 > "$_Z/reset" 2>/dev/null
            if [ "$(cat "$_Z/disksize")" = 0 ]; then
                zram_algo_lz4 "$_Z"
                echo $((_zm * 1048576)) > "$_Z/disksize" && mkswap /dev/zram0 >/dev/null 2>&1 && swapon_prio 100 /dev/zram0
            fi
        fi
        [ -f "$W/zram.state" ] || cat /proc/sys/vm/swappiness > "$W/zram.state" 2>/dev/null
        if [ -n "$_zhm" ] && [ "$_zhm" -ge 700000 ] 2>/dev/null; then
            _zsw=40
        else
            _zsw=${VM_SWAPPINESS:-100}
        fi
        echo "$_zsw" > /proc/sys/vm/swappiness 2>/dev/null
        zram_extra "$_zm"
        _ztot=$(awk '$1 ~ /^\/dev\/zram/ { s += $3 } END { print int(s / 1024) }' /proc/swaps 2>/dev/null)
        t "zram: ${_ztot:-$_zm}MB active (swappiness=$_zsw)"
    fi
    swapfile_on
}
zram_restore() {
    overcommit_restore
    lmk_kernel_restore
    tune_restore
    vm_tune_restore
    swapfile_off
    if [ -f "$W/zram.state" ]; then
        cat "$W/zram.state" > /proc/sys/vm/swappiness 2>/dev/null
        rm -f "$W/zram.state"
    fi
}

cpu_gov_set() {
    [ -n "$1" ] || return 0
    for _g in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do
        [ -f "$_g" ] || continue
        [ -f "$W/cpu_gov.state" ] || cat "$_g" > "$W/cpu_gov.state" 2>/dev/null
        echo "$1" > "$_g" 2>/dev/null || true
    done
}
cpu_gov_restore() {
    [ -f "$W/cpu_gov.state" ] || return 0
    _prev=$(cat "$W/cpu_gov.state")
    for _g in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do
        [ -f "$_g" ] && echo "$_prev" > "$_g" 2>/dev/null || true
    done
    rm -f "$W/cpu_gov.state"
}
cpu_freq_cap_on() {
    _cap=${CPU_MAX_KHZ:-792000}
    case "$_cap" in ''|0|*[!0-9]*) return 0 ;; esac
    for _d in /sys/devices/system/cpu/cpu0/cpufreq /sys/devices/system/cpu/cpufreq/policy0; do
        [ -w "$_d/scaling_max_freq" ] || continue
        [ -f "$W/cpu_max.state" ] || cat "$_d/scaling_max_freq" > "$W/cpu_max.state" 2>/dev/null
        _orig=$(cat "$W/cpu_max.state" 2>/dev/null)
        _pick=$_cap
        if [ -r "$_d/scaling_available_frequencies" ]; then
            _best=
            for _f in $(cat "$_d/scaling_available_frequencies" 2>/dev/null); do
                case "$_f" in ''|*[!0-9]*) continue ;; esac
                if [ "$_f" -le "$_cap" ] 2>/dev/null; then
                    [ -z "$_best" ] || [ "$_f" -gt "$_best" ] 2>/dev/null && _best=$_f
                fi
            done
            [ -n "$_best" ] && _pick=$_best
        fi
        _min=$(cat "$_d/scaling_min_freq" 2>/dev/null || echo 0)
        [ "$_pick" -lt "${_min:-0}" ] 2>/dev/null && _pick=$_min
        echo "$_pick" > "$_d/scaling_max_freq" 2>/dev/null \
            && t "cpu: reading eco cap scaling_max_freq=${_pick} kHz (was ${_orig:-?})"
        break
    done
}
cpu_freq_cap_restore() {
    [ -f "$W/cpu_max.state" ] || return 0
    _orig=$(cat "$W/cpu_max.state" 2>/dev/null)
    for _d in /sys/devices/system/cpu/cpu0/cpufreq /sys/devices/system/cpu/cpufreq/policy0; do
        [ -w "$_d/scaling_max_freq" ] && [ -n "$_orig" ] && echo "$_orig" > "$_d/scaling_max_freq" 2>/dev/null || true
    done
}

cpu_gov_tune_on() {
    _gov=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2>/dev/null)
    case "$_gov" in
        ondemand)    _kvs="up_threshold:90 sampling_rate:80000 sampling_down_factor:1 io_is_busy:0" ;;
        interactive) _kvs="go_hispeed_load:88 min_sample_time:40000 timer_rate:50000" ;;
        *) return 0 ;;
    esac
    for _d in "/sys/devices/system/cpu/cpufreq/$_gov" "/sys/devices/system/cpu/cpu0/cpufreq/$_gov"; do
        [ -d "$_d" ] || continue
        for _kv in $_kvs; do
            _k=${_kv%%:*}; _v=${_kv#*:}
            [ -w "$_d/$_k" ] && echo "$_v" > "$_d/$_k" 2>/dev/null || true
        done
        break
    done
}

readahead_on() {
    : > "$W/readahead.saved"
    for _b in /sys/block/mmcblk[0-9] /sys/block/loop[0-9]*; do
        [ -w "$_b/queue/read_ahead_kb" ] || continue
        _old=$(cat "$_b/queue/read_ahead_kb" 2>/dev/null)
        [ -n "$_old" ] && [ "$_old" -lt 256 ] 2>/dev/null && {
            echo "$_b $_old" >> "$W/readahead.saved"
            echo 256 > "$_b/queue/read_ahead_kb" 2>/dev/null || true
        }
        [ -w "$_b/queue/scheduler" ] && grep -qw noop "$_b/queue/scheduler" 2>/dev/null && \
            echo noop > "$_b/queue/scheduler" 2>/dev/null || true
    done
}
readahead_restore() {
    [ -f "$W/readahead.saved" ] || return 0
    while read -r _b _old; do
        [ -w "$_b/queue/read_ahead_kb" ] && echo "$_old" > "$_b/queue/read_ahead_kb" 2>/dev/null
    done < "$W/readahead.saved"
    rm -f "$W/readahead.saved"
}

# Loop Direct I/O (Linux >= 4.4): eliminates double/triple page-caching of /mnt/base-us, kinadriod-sys.img & system.sqsh.
# Gracefully no-ops on Linux 3.0.35 / 4.1.15 (KV/PW4), where dedup_start handles cache deduplication.
loopdio_set() { # loopN 0|1
    _ldf=/sys/block/$1/loop/dio
    [ -r "$_ldf" ] || return 1
    [ "$(cat "$_ldf" 2>/dev/null)" = "$2" ] && return 0
    "$VD/bin/vdloopdio" "$(loop_dev "$1")" "$2" 2>>"$LOG"
}
loopdio_on() {
    [ "${LOOP_DIO:-1}" = 1 ] && [ -x "$VD/bin/vdloopdio" ] || return 0
    _ld_d=$(awk '$2 == "/mnt/base-us" {print $1}' /proc/mounts | tail -1)
    _ld_n=$(echo "${_ld_d##*/}" | sed 's/^loop//')
    case "$_ld_d" in /dev/loop*)
        if [ -n "$_ld_n" ] && [ "$(cat "/sys/block/loop$_ld_n/loop/dio" 2>/dev/null)" = 0 ] && loopdio_set "loop$_ld_n" 1; then
            echo "loop$_ld_n" > "$W/loopdio.base"
            t "loop dio: /mnt/base-us (loop$_ld_n) direct"
        fi ;;
    esac
    for _ld_l in $(img_loops); do
        loopdio_set "$_ld_l" 1 && t "loop dio: system image ($_ld_l) direct"
    done
    for _ld_bf in /sys/block/loop*/loop/backing_file; do
        [ -r "$_ld_bf" ] || continue
        case "$(cat "$_ld_bf" 2>/dev/null)" in
            *system.sqsh*)
                _ld_sl=${_ld_bf#/sys/block/}; _ld_sl=${_ld_sl%/loop/backing_file}
                loopdio_set "$_ld_sl" 1 && t "loop dio: system.sqsh ($_ld_sl) direct" || true ;;
        esac
    done
    return 0
}
loopdio_restore() {
    [ -f "$W/loopdio.base" ] || return 0
    _ld_l=$(cat "$W/loopdio.base" 2>/dev/null); rm -f "$W/loopdio.base"
    [ -n "$_ld_l" ] && [ -x "$VD/bin/vdloopdio" ] && loopdio_set "$_ld_l" 0 && t "loop dio: /mnt/base-us ($_ld_l) back to buffered"
    return 0
}

# Gentle page-cache deduplication for Linux 3.0.35 / 4.1.15 (auto-skipped when LOOP_SET_DIRECT_IO is active)
dedup_start() {
    [ "${CACHE_DEDUP:-1}" = 1 ] && [ -x "$VD/bin/vdloopdio" ] && [ -f "$SYSTEM_IMG" ] || return 0
    _dd_dio=1; _dd_any=0
    for _dd_l in $(img_loops); do
        _dd_any=1
        [ "$(cat "/sys/block/$_dd_l/loop/dio" 2>/dev/null)" = 1 ] || { _dd_dio=0; break; }
    done
    [ "$_dd_any" = 1 ] && [ "$_dd_dio" = 1 ] && return 0
    alive "$W/dedup.pid" && return 0
    _d=$(awk '$2 == "/mnt/base-us" {print $1}' /proc/mounts | tail -1)
    _n=$(echo "${_d##*/}" | sed 's/^loop//')
    _bk=
    case "$_d" in /dev/loop*) _bk=$(cat "/sys/block/loop$_n/loop/backing_file" 2>/dev/null) ;; esac
    case "$_bk" in /dev/*) [ -b "$_bk" ] || _bk= ;; *) _bk= ;; esac
    (
        while [ -f "$W/pid" ]; do
            if [ -f "$W/saver_frozen" ]; then sleep 300; continue; fi
            if [ -f "$W/frozen" ] || [ -f "$W/idlefz" ]; then sleep 60; continue; fi
            "$VD/bin/vdloopdio" --drop "$SYSTEM_IMG" $_bk 2>/dev/null
            sleep "${CACHE_DEDUP_S:-45}"
        done
    ) </dev/null >/dev/null 2>&1 &
    echo $! > "$W/dedup.pid"
}
dedup_stop() {
    _p=$(cat "$W/dedup.pid" 2>/dev/null); rm -f "$W/dedup.pid"
    [ -n "$_p" ] && kill "$_p" 2>/dev/null || true
}

# KV PagePress (fsr_keypad) + LCD density + frontlight config
page_keys_enable() {
    [ -s "$W/pk.state" ] && return 0
    : > "$W/pk.state"
    for _k in ${PAGE_KEYS_ENABLE:-}; do
        _v=$(lipc-get-prop com.lab126.deviced "$_k" 2>/dev/null) || continue
        echo "$_k $_v" >> "$W/pk.state"
        lipc-set-prop -i com.lab126.deviced "$_k" 1 2>/dev/null && t "keys: deviced $_k=1 (was $_v)"
    done
}
page_keys_sleep() {
    for _k in ${PAGE_KEYS_ENABLE:-}; do
        lipc-set-prop -i com.lab126.deviced "$_k" 0 2>/dev/null || true
    done
}
page_keys_wake() {
    for _k in ${PAGE_KEYS_ENABLE:-}; do
        lipc-set-prop -i com.lab126.deviced "$_k" 1 2>/dev/null || true
    done
}
page_keys_layout() {
    PK_CHANGED=
    [ -n "${PAGE_KEYS:-}" ] && [ -d "$R/system/usr/keylayout" ] || return 0
    _pkname=$(awk -v pat="\"($PAGE_KEYS)\"" '/^N: Name=/ { if ($0 ~ pat) { s=$0; sub(/^N: Name="/, "", s); sub(/"$/, "", s); print s; exit } }' /proc/bus/input/devices 2>/dev/null)
    case "$_pkname" in ''|*[!A-Za-z0-9_.-]*) _pkname=${PAGE_KEYS%%|*} ;; esac
    case "${PAGE_KEYS_MAP:-volume}" in
        page) _up=PAGE_UP; _dn=PAGE_DOWN ;;
        dpad) _up=DPAD_LEFT; _dn=DPAD_RIGHT ;;
        *)    _up=VOLUME_UP; _dn=VOLUME_DOWN ;;
    esac
    _sw=0; [ "${PAGE_KEYS_SWAP:-0}" = 1 ] && _sw=1
    _r180=0; type rot_deg >/dev/null 2>&1 && [ "$(rot_deg)" = 180 ] && _r180=1
    if [ "$_sw" != "$_r180" ]; then _k104=$_dn; _k109=$_up; else _k104=$_up; _k109=$_dn; fi
    _f=$R/system/usr/keylayout/$_pkname.kl
    printf '# VeraDroid Mini\nkey 104   %s\nkey 109   %s\n' "$_k104" "$_k109" > "$W/kl.new"
    if ! cmp -s "$W/kl.new" "$_f" 2>/dev/null; then
        cp "$W/kl.new" "$_f" && chmod 644 "$_f" && PK_CHANGED=1 && t "keys: $_pkname.kl 104=$_k104 109=$_k109"
    fi
    rm -f "$W/kl.new"
}
page_keys_apply() {
    page_keys_layout
    [ -n "$PK_CHANGED" ] && [ -n "${PAGE_KEYS:-}" ] && alive "$W/pid" || return 0
    _pkn=$(awk -v pat="\"($PAGE_KEYS)\"" '/^N: Name=/ { m = ($0 ~ pat) }
        m && /^H: Handlers=/ { for (i = 1; i <= NF; i++) if (match($i, /event[0-9]+$/)) { print substr($i, RSTART); exit } }' /proc/bus/input/devices)
    _pkd=$(cat "/sys/class/input/$_pkn/dev" 2>/dev/null)
    case "$_pkd" in [0-9]*:[0-9]*)
        adb_sh "umount /dev/input/event2 2>/dev/null; rm -f /dev/input/event2 && mknod -m 666 /dev/input/event2 c ${_pkd%%:*} ${_pkd#*:}" >/dev/null 2>&1 ;;
    esac
}

tune_apply() {
    _f=$R/system/build.prop
    if [ -f "$_f" ] && [ -n "${LCD_DENSITY:-}" ]; then
        _bp_set "$_f" ro.sf.lcd_density "$LCD_DENSITY"
    fi
    page_keys_layout
    printf 'FL_COLD=%s\nFL_WARM=%s\nFL_LIPC0_DIM=%s\n' "${FL_COLD:-}" "${FL_WARM:-none}" "${FL_LIPC0_DIM:-0}" > "$W/fl.conf" 2>/dev/null
    page_keys_enable
}
tune_restore() {
    if [ -s "$W/pk.state" ]; then
        while read -r _k _v; do
            lipc-set-prop -i com.lab126.deviced "$_k" "$_v" 2>/dev/null
        done < "$W/pk.state"
    fi
    rm -f "$W/pk.state" "$W/fl.conf"
    cpu_freq_cap_restore 2>/dev/null || true
    rm -f "$W/cpu_max.state"
    cpu_gov_restore 2>/dev/null || true
}

fl_off_sysfs() {
    [ -n "${FL_COLD:-}" ] && [ -w "/sys/class/backlight/$FL_COLD/brightness" ] && \
        echo 0 > "/sys/class/backlight/$FL_COLD/brightness" 2>/dev/null || true
    for _bl in /sys/class/backlight/*/brightness; do
        [ -w "$_bl" ] && echo 0 > "$_bl" 2>/dev/null || true
    done
}

proc_limit_apply() {
    _pl=${PROC_LIMIT:-2}
    adb_sh "service call activity 51 i32 $_pl" >/dev/null 2>&1 || true
    t "am: background process limit=$_pl"
}

# Pure /proc protection for active foreground app (zero JVM overhead; uses pkg_pids for procps compatibility)
app_protect() {
    _pkg=${1:-${ACTIVE_APP:-$APP_1}}
    if [ -n "$_pkg" ]; then
        for _pid in $(pkg_pids "$_pkg" 2>/dev/null); do
            [ -w "/proc/$_pid/oom_score_adj" ] && echo -500 > "/proc/$_pid/oom_score_adj" 2>/dev/null || true
            renice -n -5 -p "$_pid" >/dev/null 2>&1 || renice -5 "$_pid" >/dev/null 2>&1 || true
        done
    fi
    # On 1 GB+ Kindles, keep MiniStub resident (0% idle CPU) so top-swipe panel opens in ~0.15s via inotify
    _ap_hm=$(awk '/^MemTotal:/{print $2}' /proc/meminfo 2>/dev/null)
    if [ -n "$_ap_hm" ] && [ "$_ap_hm" -ge 750000 ] 2>/dev/null; then
        for _mpid in $(pkg_pids com.veradroid.mini 2>/dev/null); do
            [ -w "/proc/$_mpid/oom_score_adj" ] && echo -300 > "/proc/$_mpid/oom_score_adj" 2>/dev/null || true
            renice -n -5 -p "$_mpid" >/dev/null 2>&1 || renice -5 "$_mpid" >/dev/null 2>&1 || true
        done
    fi
}
