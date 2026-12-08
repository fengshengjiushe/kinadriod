# SPDX-License-Identifier: GPL-3.0-or-later
# Minimal networking: hostnet (KV 3.0.35 / chroot) + optional slirp4netns (ns kernels)
# Zero periodic net_watch_tick / net_probe background polling!
NET=10.168.77
SLIRP=$VD/bin/slirp4netns

net_setup() {
    { for _d in $ANDROID_DNS; do echo "nameserver $_d"; done
      grep '^nameserver' "$(readlink -f /etc/resolv.conf 2>/dev/null || echo /etc/resolv.conf)" 2>/dev/null; } > "$W/resolv.conf"
}

hostnet_write() {
    _dev=$(ip route 2>/dev/null | awk '$1 == "default" { for (i = 1; i < NF; i++) if ($i == "dev") { print $(i + 1); exit } }')
    _gw=$(ip route 2>/dev/null | awk '$1 == "default" { for (i = 1; i < NF; i++) if ($i == "via") { print $(i + 1); exit } }')
    [ -n "$_dev" ] || _dev=wlan0
    _addr=$(ip -4 addr show dev "$_dev" 2>/dev/null | awk '$1 == "inet" { print $2; exit }')
    {
        echo "iface=$_dev"
        [ -n "$_addr" ] && echo "addr=$_addr"
        [ -n "$_gw" ] && echo "gw=$_gw"
        for _d in $ANDROID_DNS; do echo "dns=$_d"; done
        sed -n 's/^nameserver[[:space:]]*\([0-9]\{1,3\}\.[0-9]\{1,3\}\.[0-9]\{1,3\}\.[0-9]\{1,3\}\)[[:space:]]*$/dns=\1/p' \
            "$(readlink -f /etc/resolv.conf 2>/dev/null || echo /etc/resolv.conf)" 2>/dev/null
    } > "$X/hostnet"
    chmod 644 "$X/hostnet"
    t "net: hostnet $_dev (${_addr:-no-ip})"
}

hostnet_fix_rules() {
    for _v in -4 -6; do
        ip $_v rule 2>/dev/null | grep -qE '^(1[0-9]{4}|2[0-9]{4}|3[01][0-9]{3}|32000):' || continue
        ip $_v rule 2>/dev/null | grep -q '^32766:' || ip $_v rule add pref 32766 lookup main 2>/dev/null
        ip $_v rule 2>/dev/null | grep -q '^32767:' || ip $_v rule add pref 32767 lookup default 2>/dev/null
        for _p in $(ip $_v rule 2>/dev/null | sed -n 's/^\([0-9]*\):.*/\1/p'); do
            [ "$_p" -ge 10000 ] && [ "$_p" -le 32000 ] && ip $_v rule del pref "$_p" 2>/dev/null
        done
    done
}

netd_hostnet_fix() {
    hostns || return 0
    [ -f "$VD/bin/netd-hostnet" ] && [ -f "$R/system/bin/netd" ] || return 0
    cmp -s "$VD/bin/netd-hostnet" "$R/system/bin/netd" && return 0
    cp "$VD/bin/netd-hostnet" "$R/system/bin/netd.new" && chmod 755 "$R/system/bin/netd.new" \
        && mv -f "$R/system/bin/netd.new" "$R/system/bin/netd" || rm -f "$R/system/bin/netd.new"
}

net_start() {
    if command -v iw >/dev/null 2>&1; then
        iw dev wlan0 set power_save on 2>/dev/null || true
    elif command -v iwconfig >/dev/null 2>&1; then
        iwconfig wlan0 power on 2>/dev/null || true
    fi
    if [ "$(cat "$W/mode" 2>/dev/null)" = chroot ] || hostns; then
        hostnet_fix_rules
        hostnet_write
        return 0
    fi
    [ -x "$SLIRP" ] || return 0
    rm -f "$W/slirp.sock" "$W/slirp.log"
    _tgt=$(readlink -f /etc/resolv.conf 2>/dev/null || echo /etc/resolv.conf)
    unshare -m sh -c "{ mount --make-rprivate / 2>/dev/null || true; } && \
        { [ -e '$_tgt' ] && mount --bind '$W/resolv.conf' '$_tgt'; true; } && \
        exec '$SLIRP' --mtu=1500 --cidr=$NET.0/24 --api-socket '$W/slirp.sock' '$P' eth0" > "$W/slirp.log" 2>&1 &
    echo $! > "$W/slirp.pid"
    _i=0; while [ $_i -lt 15 ] && ! grep -q 'sent tapfd' "$W/slirp.log" 2>/dev/null; do usleep 400000; _i=$((_i + 1)); done
    t "net: slirp4netns started"
}

net_refresh_on_wake() {
    if [ "$(cat "$W/mode" 2>/dev/null)" = chroot ] || hostns; then
        hostnet_write >/dev/null 2>&1
    fi
}
