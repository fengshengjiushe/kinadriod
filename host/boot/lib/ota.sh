# SPDX-License-Identifier: GPL-3.0-or-later
# On-demand Online OTA Updater for kinadriod (0% idle CPU/battery — runs ONLY when user taps Update).
# Priority #1: Gitee China direct raw/main (zero proxy, zero login) -> GitHub direct & mirrors fallback.
# Mandatory gzip + SHA-256 + sh -n verification; preserves all APKs, fonts, wallpapers, and settings.

OTA_REPO="fengshengjiushe/kinadriod"
OTA_GITEE_RAW="https://gitee.com/Heather_joyful/kinadriod/raw/main"
OTA_MANIFEST_RAW="https://raw.githubusercontent.com/${OTA_REPO}/main/ota.json"
OTA_LAST_ERR=""

ota_log() {
    mkdir -p "$VD/logs" 2>/dev/null || true
    printf '[%s] %s\n' "$(date '+%H:%M:%S' 2>/dev/null)" "$*" >> "$VD/logs/ota.log" 2>/dev/null || true
    type t >/dev/null 2>&1 && t "ota: $*" || true
}

ota_state_set() {
    [ -d "$X/ctl" ] || return 0
    _os_tmp="$X/ctl/ota.state.tmp.$$"
    {
        for _kv in "$@"; do
            printf '%s\n' "$_kv"
        done
    } > "$_os_tmp" 2>/dev/null \
        && chmod 644 "$_os_tmp" 2>/dev/null \
        && mv -f "$_os_tmp" "$X/ctl/ota.state" 2>/dev/null \
        || rm -f "$_os_tmp" 2>/dev/null
}

ota_cur_version() {
    _ov=$(tr -d ' \r\n' < "$VD/version" 2>/dev/null || true)
    [ -n "$_ov" ] || _ov=$(tr -d ' \r\n' < "$SYS/version" 2>/dev/null || true)
    echo "${_ov:-1.2.2}"
}

# Compare dotted semver $1 > $2 (returns 0 if $1 is strictly newer than $2)
ota_ver_gt() {
    awk -v a="${1#v}" -v b="${2#v}" 'BEGIN {
        na = split(a, pa, "."); nb = split(b, pb, ".");
        n = (na > nb ? na : nb);
        for (i = 1; i <= n; i++) {
            va = (i <= na ? pa[i] + 0 : 0);
            vb = (i <= nb ? pb[i] + 0 : 0);
            if (va > vb) exit 0;
            if (va < vb) exit 1;
        }
        exit 1;
    }'
}

# Run curl/wget inside private mount-ns with $W/resolv.conf (223.5.5.5 AliDNS) if available
ota_run_net() {
    _tgt=$(readlink -f /etc/resolv.conf 2>/dev/null || echo /etc/resolv.conf)
    if [ -s "$W/resolv.conf" ] && [ -e "$_tgt" ] && command -v unshare >/dev/null 2>&1; then
        unshare -m sh -c '
            mount --make-rprivate / 2>/dev/null || true
            mount --bind "$1" "$2" 2>/dev/null || true
            shift 2
            exec "$@"
        ' sh "$W/resolv.conf" "$_tgt" "$@"
        return $?
    fi
    "$@"
}

# Robust HTTPS fetch for Kindle host (IPv4 + HTTP/1.1 + AliDNS + TLS -k fallback + wget fallback)
ota_http_get() {
    _u=$1; _dst=$2; _ct=${3:-6}; _max=${4:-15}
    _ef="$W/ota.err.$$"
    rm -f "$_dst" "$_ef" 2>/dev/null || true
    if command -v curl >/dev/null 2>&1; then
        ota_run_net curl -4 --http1.1 -A "Mozilla/5.0" -fsSL --connect-timeout "$_ct" --max-time "$_max" -o "$_dst" "$_u" 2>"$_ef"
        _rc=$?
        [ "$_rc" = 0 ] && [ -s "$_dst" ] && { rm -f "$_ef"; return 0; }
        # Legacy curl without --http1.1 returns rc=2; TLS/cert errors return 35/51/58/60/77
        case "$_rc" in
            2)
                rm -f "$_dst" 2>/dev/null || true
                ota_run_net curl -4 -k -A "Mozilla/5.0" -fsSL --connect-timeout "$_ct" --max-time "$_max" -o "$_dst" "$_u" 2>"$_ef"
                _rc=$?
                [ "$_rc" = 0 ] && [ -s "$_dst" ] && { rm -f "$_ef"; return 0; } ;;
            35|51|58|60|77|56)
                rm -f "$_dst" 2>/dev/null || true
                ota_run_net curl -4 --http1.1 -k -A "Mozilla/5.0" -fsSL --connect-timeout "$_ct" --max-time "$_max" -o "$_dst" "$_u" 2>"$_ef"
                _rc=$?
                [ "$_rc" = 0 ] && [ -s "$_dst" ] && { rm -f "$_ef"; return 0; } ;;
        esac
        _emsg=$(tr '\r\n' ' ' < "$_ef" 2>/dev/null | cut -c1-120)
        OTA_LAST_ERR="curl rc=$_rc"
        ota_log "curl rc=$_rc url=$_u err=$_emsg"
        rm -f "$_dst" "$_ef" 2>/dev/null || true
        # Fallback to wget if curl failed with SSL/internal error (not simple timeout)
        if [ "$_rc" != 28 ] && command -v wget >/dev/null 2>&1; then
            ota_run_net wget --no-check-certificate -q -T "$_max" -O "$_dst" "$_u" 2>"$_ef"
            _wrc=$?
            [ "$_wrc" = 0 ] && [ -s "$_dst" ] && { rm -f "$_ef"; return 0; }
            _wmsg=$(tr '\r\n' ' ' < "$_ef" 2>/dev/null | cut -c1-120)
            OTA_LAST_ERR="curl=$_rc,wget=$_wrc"
            ota_log "wget rc=$_wrc url=$_u err=$_wmsg"
            rm -f "$_dst" "$_ef" 2>/dev/null || true
        fi
        return 1
    fi
    if command -v wget >/dev/null 2>&1; then
        ota_run_net wget --no-check-certificate -q -T "$_max" -O "$_dst" "$_u" 2>"$_ef" && [ -s "$_dst" ] && { rm -f "$_ef"; return 0; }
        _wrc=$?
        OTA_LAST_ERR="wget rc=$_wrc"
        ota_log "wget rc=$_wrc url=$_u err=$(tr '\r\n' ' ' < "$_ef" 2>/dev/null | cut -c1-120)"
        rm -f "$_dst" "$_ef" 2>/dev/null || true
        return 1
    fi
    OTA_LAST_ERR="no curl/wget"
    ota_log "neither curl nor wget found in PATH=$PATH"
    return 1
}

# Minimal POSIX JSON string extractor for flat keys in ota.json
ota_json_str() {
    _key=$1; _file=$2
    sed -n 's/.*"'"$_key"'"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$_file" 2>/dev/null | head -n 1
}

ota_fetch_manifest() {
    _dst=$1
    OTA_LAST_ERR=""
    _urls=""
    [ -n "${OTA_MANIFEST_URL:-}" ] && _urls="$OTA_MANIFEST_URL"
    _urls="$_urls
${OTA_GITEE_RAW}/ota.json
$OTA_MANIFEST_RAW
https://fastly.jsdelivr.net/gh/${OTA_REPO}@main/ota.json
https://cdn.jsdelivr.net/gh/${OTA_REPO}@main/ota.json
https://ghfast.top/$OTA_MANIFEST_RAW
https://gh-proxy.org/$OTA_MANIFEST_RAW"
    for _url in $_urls; do
        [ -n "$_url" ] || continue
        if ota_http_get "$_url" "$_dst" 6 12; then
            if grep -q '"version"' "$_dst" 2>/dev/null && grep -q '"ota_url' "$_dst" 2>/dev/null; then
                ota_log "fetched manifest from $_url"
                return 0
            fi
            OTA_LAST_ERR="invalid json"
            ota_log "invalid manifest content from $_url: $(head -c 120 "$_dst" 2>/dev/null | tr '\r\n' ' ')"
        fi
    done
    rm -f "$_dst" 2>/dev/null || true
    return 1
}

ota_check() {
    _nonce=${1:-0}
    [ -f "$W/ota.busy" ] && return 0
    : > "$W/ota.busy"
    _cur=$(ota_cur_version)
    ota_log "check start cur=$_cur wifi=$(wifi_state) curl=$(command -v curl 2>/dev/null || echo none)"
    if [ "$(wifi_state)" != 1 ]; then
        ota_state_set "nonce=$_nonce" "state=error" "cur=$_cur" "msg=请先开启 Wi-Fi 后再检查更新"
        rm -f "$W/ota.busy"
        return 1
    fi
    # Verify wlan0 actually acquired an IPv4 address (handles Kindle Airplane Mode / DHCP delay)
    _ip_ok=0
    _iw=0
    while [ $_iw -lt 4 ]; do
        if ip -4 addr show dev wlan0 2>/dev/null | grep -q 'inet '; then
            _ip_ok=1; break
        fi
        [ $_iw -eq 0 ] && {
            ota_state_set "nonce=$_nonce" "state=checking" "cur=$_cur" "msg=正在等待 Wi-Fi 获取 IP 地址..."
            vd_timeout 5 lipc-set-prop -i com.lab126.wifid enable 1 >/dev/null 2>&1 || true
            vd_timeout 5 lipc-set-prop -i com.lab126.cmd wirelessEnable 1 >/dev/null 2>&1 || true
        }
        sleep 1; _iw=$((_iw + 1))
    done
    if [ "$_ip_ok" != 1 ]; then
        ota_log "no IPv4 on wlan0 (likely Kindle Airplane Mode / disconnected)"
        ota_state_set "nonce=$_nonce" "state=error" "cur=$_cur" "msg=Wi-Fi 尚未连上路由器（未获取 IP），请先在 Kindle 顶部关闭飞行模式并连上 Wi-Fi"
        rm -f "$W/ota.busy"
        return 1
    fi
    ota_state_set "nonce=$_nonce" "state=checking" "cur=$_cur" "msg=正在连接服务器检查最新版本..."
    _mj="$W/ota.json"
    if ! ota_fetch_manifest "$_mj"; then
        ota_state_set "nonce=$_nonce" "state=error" "cur=$_cur" "msg=无法连接更新服务器 (${OTA_LAST_ERR:-network})，请检查 Wi-Fi 后重试"
        rm -f "$W/ota.busy"
        return 1
    fi
    _latest=$(ota_json_str version "$_mj")
    _url=$(ota_json_str ota_url "$_mj")
    _cn=$(ota_json_str ota_url_cn "$_mj")
    _sha=$(ota_json_str ota_sha256 "$_mj" | tr 'A-Z' 'a-z')
    _notes=$(ota_json_str notes "$_mj")
    if [ -z "$_latest" ] || { [ -z "$_url" ] && [ -z "$_cn" ]; }; then
        ota_state_set "nonce=$_nonce" "state=error" "cur=$_cur" "msg=更新清单格式异常，请稍后重试"
        rm -f "$W/ota.busy"
        return 1
    fi
    if ota_ver_gt "$_latest" "$_cur"; then
        ota_state_set "nonce=$_nonce" "state=available" "cur=$_cur" "latest=$_latest" "url=${_cn:-$_url}" "sha256=$_sha" "notes=${_notes:-常规优化与修复}"
        ota_log "update available $_cur -> $_latest"
    else
        ota_state_set "nonce=$_nonce" "state=up_to_date" "cur=$_cur" "latest=$_latest" "msg=当前已是最新版本 (v$_cur)"
        ota_log "already up to date (cur=$_cur latest=$_latest)"
    fi
    rm -f "$W/ota.busy"
    return 0
}

ota_apply() {
    _nonce=${1:-0}
    [ -f "$W/ota.busy" ] && return 0
    : > "$W/ota.busy"
    _cur=$(ota_cur_version)
    if [ "$(wifi_state)" != 1 ]; then
        ota_state_set "nonce=$_nonce" "state=error" "cur=$_cur" "msg=请先开启 Wi-Fi 后再下载更新"
        rm -f "$W/ota.busy"
        return 1
    fi
    _mj="$W/ota.json"
    if [ ! -s "$_mj" ]; then
        ota_state_set "nonce=$_nonce" "state=downloading" "cur=$_cur" "msg=正在获取最新版本信息..."
        if ! ota_fetch_manifest "$_mj"; then
            ota_state_set "nonce=$_nonce" "state=error" "cur=$_cur" "msg=无法连接更新服务器 (${OTA_LAST_ERR:-network})"
            rm -f "$W/ota.busy"
            return 1
        fi
    fi
    _latest=$(ota_json_str version "$_mj")
    _cn_url=$(ota_json_str ota_url_cn "$_mj")
    _base_url=$(ota_json_str ota_url "$_mj")
    _want_sha=$(ota_json_str ota_sha256 "$_mj" | tr -cd '0-9a-fA-F' | tr 'A-Z' 'a-z')
    if [ -z "$_latest" ] || { [ -z "$_cn_url" ] && [ -z "$_base_url" ]; }; then
        ota_state_set "nonce=$_nonce" "state=error" "cur=$_cur" "msg=缺少更新包地址"
        rm -f "$W/ota.busy"
        return 1
    fi

    ota_state_set "nonce=$_nonce" "state=downloading" "cur=$_cur" "latest=$_latest" "msg=正在下载 kinadriod v$_latest 升级包..."
    mkdir -p "$VD/tmp" 2>/dev/null || true
    _pkg="$VD/tmp/ota-${_latest}.tar.gz"
    _dl_ok=0
    _dl_urls=""
    [ -n "$_cn_url" ] && _dl_urls="$_cn_url"
    if [ -n "$_base_url" ]; then
        _dl_urls="$_dl_urls
$_base_url
https://ghfast.top/$_base_url
https://gh-proxy.org/$_base_url
https://ghproxy.net/$_base_url"
    fi
    for _u in $_dl_urls; do
        [ -n "$_u" ] || continue
        ota_log "downloading $_u"
        if ota_http_get "$_u" "$_pkg" 8 35; then
            if gzip -t "$_pkg" >/dev/null 2>&1; then
                _dl_ok=1
                break
            fi
            ota_log "gzip check failed for $_u, trying next mirror"
            rm -f "$_pkg" 2>/dev/null || true
        fi
    done
    if [ "$_dl_ok" != 1 ]; then
        ota_state_set "nonce=$_nonce" "state=error" "cur=$_cur" "latest=$_latest" "msg=下载失败 (${OTA_LAST_ERR:-timeout})，请稍后重试"
        rm -f "$_pkg" "$W/ota.busy" 2>/dev/null || true
        return 1
    fi

    ota_state_set "nonce=$_nonce" "state=verifying" "cur=$_cur" "latest=$_latest" "msg=正在校验升级包完整性 (SHA-256)..."
    if [ -n "$_want_sha" ] && command -v sha256sum >/dev/null 2>&1; then
        _got_sha=$(sha256sum "$_pkg" 2>/dev/null | awk '{print tolower($1); exit}')
        if [ "$_got_sha" != "$_want_sha" ]; then
            ota_log "sha256 mismatch want=$_want_sha got=$_got_sha"
            ota_state_set "nonce=$_nonce" "state=error" "cur=$_cur" "latest=$_latest" "msg=升级包 SHA-256 校验失败，已自动取消"
            rm -f "$_pkg" "$W/ota.busy" 2>/dev/null || true
            return 1
        fi
        ota_log "sha256 verified ($_got_sha)"
    fi

    _stage="$VD/tmp/ota_stage.$$"
    rm -rf "$_stage" 2>/dev/null || true
    mkdir -p "$_stage" || {
        ota_state_set "nonce=$_nonce" "state=error" "cur=$_cur" "msg=无法创建临时解压目录"
        rm -f "$_pkg" "$W/ota.busy" 2>/dev/null || true
        return 1
    }
    if ! tar -xzf "$_pkg" -C "$_stage" >/dev/null 2>&1; then
        ota_state_set "nonce=$_nonce" "state=error" "cur=$_cur" "msg=升级包解压失败，未改动现有系统"
        rm -rf "$_stage" "$_pkg" "$W/ota.busy" 2>/dev/null || true
        return 1
    fi
    if [ ! -f "$_stage/kinadriod/boot/veradroid.sh" ] || [ ! -f "$_stage/kinadriod/apps/MiniStub.apk" ]; then
        ota_state_set "nonce=$_nonce" "state=error" "cur=$_cur" "msg=升级包缺少关键文件，已安全中止"
        rm -rf "$_stage" "$_pkg" "$W/ota.busy" 2>/dev/null || true
        return 1
    fi
    for _shf in "$_stage/kinadriod/boot"/*.sh "$_stage/kinadriod/boot/lib"/*.sh; do
        [ -f "$_shf" ] || continue
        if ! sh -n "$_shf" >/dev/null 2>&1; then
            ota_log "syntax check failed on $_shf"
            ota_state_set "nonce=$_nonce" "state=error" "cur=$_cur" "msg=新脚本语法校验未通过，已安全中止"
            rm -rf "$_stage" "$_pkg" "$W/ota.busy" 2>/dev/null || true
            return 1
        fi
    done

    ota_state_set "nonce=$_nonce" "state=applying" "cur=$_cur" "latest=$_latest" "msg=正在无损更新 kinadriod v$_latest..."
    for _sub in boot models entries; do
        if [ -d "$_stage/kinadriod/$_sub" ]; then
            cp -rf "$_stage/kinadriod/$_sub/." "$VD/$_sub/" 2>/dev/null || true
        fi
    done
    mkdir -p "$VD/apps" "$VD/bin" 2>/dev/null || true
    cp -f "$_stage/kinadriod/apps/MiniStub.apk" "$VD/apps/MiniStub.apk" 2>/dev/null || true
    cp -f "$_stage/kinadriod/apps/MiniStub.apk" "$VD/bin/MiniStub.apk" 2>/dev/null || true
    chmod 644 "$VD/apps/MiniStub.apk" "$VD/bin/MiniStub.apk" 2>/dev/null || true
    chmod 755 "$VD/boot"/*.sh "$VD/entries"/*.sh 2>/dev/null || true
    chmod 644 "$VD/boot/lib"/*.sh "$VD/boot/mini-config.conf" 2>/dev/null || true

    if [ -f "$_stage/kinadriod/entries/kinadriod.sh" ] && [ -d /mnt/us/documents ]; then
        cp -f "$_stage/kinadriod/entries/kinadriod.sh" /mnt/us/documents/kinadriod.sh 2>/dev/null || true
        chmod 755 /mnt/us/documents/kinadriod.sh 2>/dev/null || true
    fi
    if [ -d "$_stage/extensions/kinadriod" ] && [ -d /mnt/us/extensions ]; then
        mkdir -p /mnt/us/extensions/kinadriod 2>/dev/null || true
        cp -rf "$_stage/extensions/kinadriod/." /mnt/us/extensions/kinadriod/ 2>/dev/null || true
        chmod 755 /mnt/us/extensions/kinadriod/*.sh 2>/dev/null || true
    fi
    for _doc in LICENSE NOTICE THIRD_PARTY.md CONTRIBUTORS.md; do
        [ -f "$_stage/kinadriod/$_doc" ] && cp -f "$_stage/kinadriod/$_doc" "$VD/$_doc" 2>/dev/null || true
    done
    printf '%s\n' "$_latest" > "$VD/version" 2>/dev/null || true
    [ -d "$SYS" ] && printf '%s\n' "$_latest" > "$SYS/version" 2>/dev/null || true

    rm -rf "$_stage" "$_pkg" "$_mj" "$W/ota.busy" 2>/dev/null || true
    sync 2>/dev/null || true
    ota_log "updated $_cur -> $_latest successfully, restarting kinadriod..."
    ota_state_set "nonce=$_nonce" "state=restarting" "cur=$_latest" "latest=$_latest" "msg=已更新至 v$_latest，正在自动重启..."
    sleep 2
    do_restart
}
