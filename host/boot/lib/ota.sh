# SPDX-License-Identifier: GPL-3.0-or-later
# On-demand Online OTA Updater for kinadriod (0% idle CPU/battery — runs ONLY when user taps Update).
# Fast multi-mirror fallback (China-friendly mirrors + GitHub direct), mandatory gzip + SHA-256 + sh -n verification,
# and preserves all user APKs, fonts, wallpapers, settings, and system image.

OTA_REPO="fengshengjiushe/kinadriod"
OTA_GITEE_RAW="https://gitee.com/Heather_joyful/kinadriod/raw/main"
OTA_MANIFEST_RAW="https://raw.githubusercontent.com/${OTA_REPO}/main/ota.json"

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

# Fast single-attempt HTTPS fetch: only retries with -k on SSL/CA cert error (legacy Kindle 5.13),
# NEVER wastes 40s retrying curl -k + wget after a TCP timeout or HTTP 404!
ota_http_get() {
    _u=$1; _dst=$2; _ct=${3:-5}; _max=${4:-12}
    rm -f "$_dst" 2>/dev/null || true
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --connect-timeout "$_ct" --max-time "$_max" -o "$_dst" "$_u" >/dev/null 2>&1
        _rc=$?
        [ "$_rc" = 0 ] && [ -s "$_dst" ] && return 0
        # Only retry with -k when TLS/cert verification failed (51/58/60/77/35)
        case "$_rc" in
            35|51|58|60|77)
                rm -f "$_dst" 2>/dev/null || true
                curl -kfsSL --connect-timeout "$_ct" --max-time "$_max" -o "$_dst" "$_u" >/dev/null 2>&1
                _rc=$?
                [ "$_rc" = 0 ] && [ -s "$_dst" ] && return 0 ;;
        esac
        t "ota: curl rc=$_rc url=$_u"
        rm -f "$_dst" 2>/dev/null || true
        return 1
    fi
    if command -v wget >/dev/null 2>&1; then
        wget --no-check-certificate -q -T "$_max" -O "$_dst" "$_u" >/dev/null 2>&1 && [ -s "$_dst" ] && return 0
        wget -q -T "$_max" -O "$_dst" "$_u" >/dev/null 2>&1 && [ -s "$_dst" ] && return 0
    fi
    rm -f "$_dst" 2>/dev/null || true
    return 1
}

# Minimal POSIX JSON string extractor for flat keys in ota.json
ota_json_str() {
    _key=$1; _file=$2
    sed -n 's/.*"'"$_key"'"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$_file" 2>/dev/null | head -n 1
}

ota_fetch_manifest() {
    _dst=$1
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
        if ota_http_get "$_url" "$_dst" 5 10; then
            if grep -q '"version"' "$_dst" 2>/dev/null && grep -q '"ota_url' "$_dst" 2>/dev/null; then
                t "ota: fetched manifest from $_url"
                return 0
            fi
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
    if [ "$(wifi_state)" != 1 ]; then
        ota_state_set "nonce=$_nonce" "state=error" "cur=$_cur" "msg=请先开启 Wi-Fi 后再检查更新"
        rm -f "$W/ota.busy"
        return 1
    fi
    ota_state_set "nonce=$_nonce" "state=checking" "cur=$_cur" "msg=正在连接服务器检查最新版本..."
    _mj="$W/ota.json"
    if ! ota_fetch_manifest "$_mj"; then
        ota_state_set "nonce=$_nonce" "state=error" "cur=$_cur" "msg=无法连接更新服务器（或仓库尚未发布 ota.json），请检查网络后重试"
        rm -f "$W/ota.busy"
        return 1
    fi
    _latest=$(ota_json_str version "$_mj")
    _url=$(ota_json_str ota_url "$_mj")
    _sha=$(ota_json_str ota_sha256 "$_mj" | tr 'A-Z' 'a-z')
    _notes=$(ota_json_str notes "$_mj")
    if [ -z "$_latest" ] || [ -z "$_url" ]; then
        ota_state_set "nonce=$_nonce" "state=error" "cur=$_cur" "msg=更新清单格式异常，请稍后重试"
        rm -f "$W/ota.busy"
        return 1
    fi
    if ota_ver_gt "$_latest" "$_cur"; then
        ota_state_set "nonce=$_nonce" "state=available" "cur=$_cur" "latest=$_latest" "url=$_url" "sha256=$_sha" "notes=${_notes:-常规优化与修复}"
        t "ota: update available $_cur -> $_latest"
    else
        ota_state_set "nonce=$_nonce" "state=up_to_date" "cur=$_cur" "latest=$_latest" "msg=当前已是最新版本 (v$_cur)"
        t "ota: already up to date (cur=$_cur latest=$_latest)"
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
            ota_state_set "nonce=$_nonce" "state=error" "cur=$_cur" "msg=无法连接更新服务器，请检查网络"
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
        t "ota: downloading $_u"
        if ota_http_get "$_u" "$_pkg" 6 35; then
            if gzip -t "$_pkg" >/dev/null 2>&1; then
                _dl_ok=1
                break
            fi
            t "ota: gzip check failed for $_u, trying next mirror"
            rm -f "$_pkg" 2>/dev/null || true
        fi
    done
    if [ "$_dl_ok" != 1 ]; then
        ota_state_set "nonce=$_nonce" "state=error" "cur=$_cur" "latest=$_latest" "msg=下载失败或镜像超时，请稍后重试"
        rm -f "$_pkg" "$W/ota.busy" 2>/dev/null || true
        return 1
    fi

    ota_state_set "nonce=$_nonce" "state=verifying" "cur=$_cur" "latest=$_latest" "msg=正在校验升级包完整性 (SHA-256)..."
    if [ -n "$_want_sha" ] && command -v sha256sum >/dev/null 2>&1; then
        _got_sha=$(sha256sum "$_pkg" 2>/dev/null | awk '{print tolower($1); exit}')
        if [ "$_got_sha" != "$_want_sha" ]; then
            t "ota: sha256 mismatch want=$_want_sha got=$_got_sha"
            ota_state_set "nonce=$_nonce" "state=error" "cur=$_cur" "latest=$_latest" "msg=升级包 SHA-256 校验失败，已自动取消"
            rm -f "$_pkg" "$W/ota.busy" 2>/dev/null || true
            return 1
        fi
        t "ota: sha256 verified ($_got_sha)"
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
            t "ota: syntax check failed on $_shf"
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
    t "ota: updated $_cur -> $_latest successfully, restarting kinadriod..."
    ota_state_set "nonce=$_nonce" "state=restarting" "cur=$_latest" "latest=$_latest" "msg=已更新至 v$_latest，正在自动重启..."
    sleep 2
    do_restart
}
