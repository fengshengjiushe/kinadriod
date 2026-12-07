# SPDX-License-Identifier: GPL-3.0-or-later
# Out-of-tree kernel module loader for legacy Kindles (KV 3.0.35 CONFIG_COMPAT_BRK + zram + uinput)
kmod_unamev_has() {
    while IFS= read -r _kul || [ -n "$_kul" ]; do
        [ "$_kul" = "$2" ] && return 0
    done < "$1"
    return 1
}

kmod_dir() {
    _d=$VD/kmod/$(uname -r)
    [ -d "$_d" ] || return 1
    if ls "$_d"/*.ko >/dev/null 2>&1; then echo "$_d"; return 0; fi
    _v=$(uname -v)
    for _s in "$_d"/*/; do
        [ -f "${_s}uname-v" ] && kmod_unamev_has "${_s}uname-v" "$_v" && { echo "${_s%/}"; return 0; }
    done
    return 1
}

kmod_load() {
    _d=$(kmod_dir) || { [ -d "$VD/kmod/$(uname -r)" ] && t "kmod: no modules for $(uname -r)"; return 0; }
    for _m in tun uinput binder zram; do
        [ -f "$_d/$_m.ko" ] || continue
        grep -q "^$_m " /proc/modules && continue
        case $_m in
            binder) grep -qw vndbinder /proc/misc && continue ;;
            tun)    grep -qw tun /proc/misc && continue ;;
            uinput) grep -qw uinput /proc/misc && continue ;;
            zram)   [ -e /sys/block/zram0 ] && continue ;;
        esac
        _a=; [ "$_m" = zram ] && _a="num_devices=1"
        _ko=$_d/$_m.ko
        # Kindle Voyage 5.13 kernel enables CONFIG_COMPAT_BRK (shifts task_struct offsets by 4 bytes)
        if [ "$_m" = binder ] && [ -f "$_d/binder-compatbrk.ko" ] && \
           zcat /proc/config.gz 2>/dev/null | grep -q '^CONFIG_COMPAT_BRK=y'; then
            _ko=$_d/binder-compatbrk.ko
        fi
        if insmod "$_ko" $_a 2>>"$LOG"; then
            t "kmod: loaded $_m (${_ko##*/})"
        else
            t "kmod: insmod ${_ko##*/} failed"
        fi
    done
    for _n in vndbinder:vndbinder tun:net/tun uinput:uinput; do
        _name=${_n%%:*}; _node=/dev/${_n#*:}
        [ -e "$_node" ] && continue
        _minor=$(awk -v m="$_name" '$2 == m {print $1}' /proc/misc 2>/dev/null)
        [ -n "$_minor" ] || continue
        mkdir -p "$(dirname "$_node")"
        mknod "$_node" c 10 "$_minor" && t "kmod: mknod $_node"
    done
    return 0
}
