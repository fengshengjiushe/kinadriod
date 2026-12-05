# SPDX-License-Identifier: GPL-3.0-or-later
# One-click online updater for VeraDroid Mini.
# Triggered via `mini-update` command from MiniPanelActivity (cmd.sh).
# Downloads manifest from https://veradroid.wenjin.jp/static/mini-latest.json,
# verifies SHA256 of boot bundle + MiniStub.apk, and atomically updates:
#   - $VD/boot/ (preserving mini-config.conf)
#   - $VD/models/ (if included in boot bundle)
#   - $SYS/rootfs/system/priv-app/MiniStub/MiniStub.apk (chmod 644)
#   - /mnt/us/documents/VeraDroid-Mini.sh (chmod 755)
#   - $VD/build
# NEVER touches $SYS/data (preserves WeRead login, books, and settings 100%).
#
# Writes result to $X/ctl/mini-update.result as:
#   OK|uptodate|<build>
#   OK|updated|<build>
#   ERR|<short-reason>

MINI_UPDATE_MANIFEST_URL="https://veradroid.wenjin.jp/static/mini-latest.json"

mini_update_write_res() {
    [ -n "${X:-}" ] && [ -d "$X/ctl" ] || return 0
    _mu_rtmp="$X/ctl/mini-update.result.tmp.$$"
    printf '%s\n' "$1" > "$_mu_rtmp" 2>/dev/null \
        && chmod 644 "$_mu_rtmp" 2>/dev/null \
        && mv -f "$_mu_rtmp" "$X/ctl/mini-update.result" 2>/dev/null \
        || rm -f "$_mu_rtmp" 2>/dev/null
}

_mu_json_get() {
    sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" "$2" 2>/dev/null | head -n 1
}

_mu_sha256() {
    sha256sum "$1" 2>/dev/null | awk '{print tolower($1); exit}'
}

_mu_valid_sha256() {
    case "$1" in
        ''|*[!0-9a-fA-F]*) return 1 ;;
    esac
    [ "${#1}" -eq 64 ]
}

_mu_valid_url() {
    case "$1" in
        https://veradroid.wenjin.jp/*)
            case "$1" in
                *[!A-Za-z0-9._:/?%=-]*) return 1 ;;
                *) return 0 ;;
            esac ;;
        *) return 1 ;;
    esac
}

_mu_fetch() { # url out max_time
    _mf_url=$1
    _mf_out=$2
    _mf_mt=${3:-30}
    rm -f "$_mf_out" 2>/dev/null || true
    if command -v curl >/dev/null 2>&1; then
        _mf_try=0
        while [ "$_mf_try" -lt 2 ]; do
            _mf_try=$((_mf_try + 1))
            _mf_rc=0
            curl $_mu_co $_mu_insec -fsSL --connect-timeout 10 --max-time "$_mf_mt" \
                "$_mf_url" -o "$_mf_out" >/dev/null 2>&1 || _mf_rc=$?
            if [ "$_mf_rc" = 0 ] && [ -s "$_mf_out" ]; then
                return 0
            fi
            rm -f "$_mf_out" 2>/dev/null || true
            if { [ "$_mf_rc" = 60 ] || [ "$_mf_rc" = 77 ]; } && [ -z "$_mu_insec" ]; then
                _mu_insec="-k"
                continue
            fi
            [ "$_mf_try" -lt 2 ] && sleep 1
        done
        return 1
    elif command -v wget >/dev/null 2>&1; then
        wget -q -T "$_mf_mt" -O "$_mf_out" "$_mf_url" >/dev/null 2>&1 && [ -s "$_mf_out" ]
        return $?
    fi
    return 1
}

mini_update_run() {
    _mu_lock="/tmp/mini-upd.lock"
    if ! mkdir "$_mu_lock" 2>/dev/null; then
        _mu_lpid=$(cat "$_mu_lock/pid" 2>/dev/null || true)
        if [ -n "$_mu_lpid" ] && kill -0 "$_mu_lpid" 2>/dev/null; then
            mini_update_write_res "ERR|更新正在进行中"
            return 1
        fi
        rm -rf "$_mu_lock" 2>/dev/null || true
        mkdir "$_mu_lock" 2>/dev/null || {
            mini_update_write_res "ERR|无法获取更新锁"
            return 1
        }
    fi
    echo "$$" > "$_mu_lock/pid" 2>/dev/null || true

    _mu_tmp="/tmp/mini-upd.$$"
    rm -rf "$_mu_tmp" 2>/dev/null || true
    if ! mkdir -p "$_mu_tmp" 2>/dev/null; then
        rm -rf "$_mu_lock" 2>/dev/null || true
        mini_update_write_res "ERR|临时目录创建失败"
        return 1
    fi

    _mu_cleanup() {
        rm -rf "$_mu_tmp" "$_mu_lock" 2>/dev/null || true
    }

    # Optional network.conf overrides (same whitelist as mini-diag.sh)
    _mu_co=""
    _mu_insec=""
    _mu_nc="/mnt/base-us/veradroid-mini/network.conf"
    if [ -f "$_mu_nc" ] && [ ! -L "$_mu_nc" ]; then
        while IFS= read -r _mu_l || [ -n "$_mu_l" ]; do
            _mu_l=$(printf '%s' "$_mu_l" | tr -d '\r')
            case "$_mu_l" in
                VD_PROXY=*) _mu_v=$(printf '%s' "${_mu_l#VD_PROXY=}" | sed 's/^[" ]*//; s/[" ]*$//'); case "$_mu_v" in ''|*[!A-Za-z0-9._:/@-]*) ;; *) _mu_co="$_mu_co -x $_mu_v" ;; esac ;;
                VD_IP=*)    _mu_v=$(printf '%s' "${_mu_l#VD_IP=}"    | sed 's/^[" ]*//; s/[" ]*$//'); case "$_mu_v" in ''|*[!0-9.]*) ;; *) _mu_co="$_mu_co --resolve veradroid.wenjin.jp:443:$_mu_v --resolve veradroid.wenjin.jp:80:$_mu_v" ;; esac ;;
                VD_DNS=*)   _mu_v=$(printf '%s' "${_mu_l#VD_DNS=}"   | sed 's/^[" ]*//; s/[" ]*$//'); case "$_mu_v" in ''|*[!0-9.,]*) ;; *) _mu_co="$_mu_co --dns-servers $_mu_v" ;; esac ;;
            esac
        done < "$_mu_nc"
    fi

    # 1. Fetch remote manifest
    _mu_manifest="$_mu_tmp/mini-latest.json"
    if ! _mu_fetch "$MINI_UPDATE_MANIFEST_URL" "$_mu_manifest" 30; then
        _mu_cleanup
        mini_update_write_res "ERR|连接更新服务器失败，请检查 Wi-Fi"
        type t >/dev/null 2>&1 && t "mini-update: failed to fetch manifest"
        return 1
    fi

    _mu_ver=$(_mu_json_get "version" "$_mu_manifest")
    _mu_build=$(_mu_json_get "build" "$_mu_manifest")
    _mu_boot_url=$(_mu_json_get "boot_url" "$_mu_manifest")
    _mu_boot_sha=$(_mu_json_get "boot_sha256" "$_mu_manifest" | tr 'A-Z' 'a-z')
    _mu_apk_url=$(_mu_json_get "ministub_url" "$_mu_manifest")
    _mu_apk_sha=$(_mu_json_get "ministub_sha256" "$_mu_manifest" | tr 'A-Z' 'a-z')

    case "$_mu_build" in
        ''|*[!A-Za-z0-9._-]*)
            _mu_cleanup
            mini_update_write_res "ERR|更新清单格式无效"
            type t >/dev/null 2>&1 && t "mini-update: invalid build in manifest"
            return 1 ;;
    esac

    # 2. Compare remote build against local $VD/build
    _mu_local=$(head -n 1 "$VD/build" 2>/dev/null | tr -cd 'A-Za-z0-9._-')
    if [ -n "$_mu_local" ] && [ "$_mu_local" = "$_mu_build" ]; then
        _mu_cleanup
        mini_update_write_res "OK|uptodate|$_mu_build"
        type t >/dev/null 2>&1 && t "mini-update: already up to date ($_mu_build)"
        return 0
    fi

    # 3. Validate download URLs & SHA256 hashes
    if ! _mu_valid_url "$_mu_boot_url" || ! _mu_valid_url "$_mu_apk_url"; then
        _mu_cleanup
        mini_update_write_res "ERR|更新地址无效"
        type t >/dev/null 2>&1 && t "mini-update: invalid url in manifest"
        return 1
    fi
    if ! _mu_valid_sha256 "$_mu_boot_sha" || ! _mu_valid_sha256 "$_mu_apk_sha"; then
        _mu_cleanup
        mini_update_write_res "ERR|更新校验信息无效"
        type t >/dev/null 2>&1 && t "mini-update: invalid sha256 in manifest"
        return 1
    fi
    if ! command -v sha256sum >/dev/null 2>&1; then
        _mu_cleanup
        mini_update_write_res "ERR|系统缺少 sha256sum"
        return 1
    fi

    # 4. Download boot bundle + MiniStub.apk
    _mu_boot_tgz="$_mu_tmp/veradroid-mini-boot.tgz"
    _mu_apk="$_mu_tmp/MiniStub.apk"
    if ! _mu_fetch "$_mu_boot_url" "$_mu_boot_tgz" 60; then
        _mu_cleanup
        mini_update_write_res "ERR|下载系统脚本包失败"
        type t >/dev/null 2>&1 && t "mini-update: failed to download boot bundle"
        return 1
    fi
    if ! _mu_fetch "$_mu_apk_url" "$_mu_apk" 60; then
        _mu_cleanup
        mini_update_write_res "ERR|下载 MiniStub 失败"
        type t >/dev/null 2>&1 && t "mini-update: failed to download MiniStub.apk"
        return 1
    fi

    # 5. Verify SHA256 hashes & archive integrity
    _mu_got_boot=$(_mu_sha256 "$_mu_boot_tgz")
    if [ "$_mu_got_boot" != "$_mu_boot_sha" ]; then
        _mu_cleanup
        mini_update_write_res "ERR|系统脚本包校验失败"
        type t >/dev/null 2>&1 && t "mini-update: boot sha256 mismatch (got=$_mu_got_boot want=$_mu_boot_sha)"
        return 1
    fi
    _mu_got_apk=$(_mu_sha256 "$_mu_apk")
    if [ "$_mu_got_apk" != "$_mu_apk_sha" ]; then
        _mu_cleanup
        mini_update_write_res "ERR|MiniStub 校验失败"
        type t >/dev/null 2>&1 && t "mini-update: MiniStub sha256 mismatch (got=$_mu_got_apk want=$_mu_apk_sha)"
        return 1
    fi

    _mu_stage="$_mu_tmp/stage"
    mkdir -p "$_mu_stage"
    if ! gzip -t "$_mu_boot_tgz" >/dev/null 2>&1 || ! tar -xzf "$_mu_boot_tgz" -C "$_mu_stage" 2>/dev/null; then
        _mu_cleanup
        mini_update_write_res "ERR|解压更新包失败"
        type t >/dev/null 2>&1 && t "mini-update: extract boot bundle failed"
        return 1
    fi
    if [ ! -f "$_mu_stage/boot/veradroid.sh" ] || ! sh -n "$_mu_stage/boot/veradroid.sh" 2>/dev/null; then
        _mu_cleanup
        mini_update_write_res "ERR|更新包内容不完整"
        type t >/dev/null 2>&1 && t "mini-update: boot/veradroid.sh missing or invalid"
        return 1
    fi

    # 6. Atomically update $VD/boot/ (preserving user mini-config.conf)
    if [ -f "$VD/boot/mini-config.conf" ]; then
        cp -f "$VD/boot/mini-config.conf" "$_mu_stage/boot/mini-config.conf" 2>/dev/null || true
    fi
    find "$_mu_stage/boot" -type d -exec chmod 755 {} + 2>/dev/null || true
    find "$_mu_stage/boot" -type f -exec chmod 644 {} + 2>/dev/null || true
    chmod 755 "$_mu_stage/boot/"*.sh "$_mu_stage/boot/direct-boot/"*.sh 2>/dev/null || true
    [ -f "$_mu_stage/boot/lib/auto-update.sh" ] && chmod 755 "$_mu_stage/boot/lib/auto-update.sh" 2>/dev/null || true

    _mu_boot_new="$VD/boot.new.$$"
    rm -rf "$_mu_boot_new" "$VD/boot.old" 2>/dev/null || true
    if ! cp -r "$_mu_stage/boot" "$_mu_boot_new" 2>/dev/null; then
        rm -rf "$_mu_boot_new" 2>/dev/null || true
        _mu_cleanup
        mini_update_write_res "ERR|写入启动脚本失败（空间不足？）"
        type t >/dev/null 2>&1 && t "mini-update: failed to stage $VD/boot"
        return 1
    fi
    if [ -d "$VD/boot" ]; then
        if ! mv "$VD/boot" "$VD/boot.old" 2>/dev/null || ! mv "$_mu_boot_new" "$VD/boot" 2>/dev/null; then
            [ ! -d "$VD/boot" ] && [ -d "$VD/boot.old" ] && mv "$VD/boot.old" "$VD/boot" 2>/dev/null || true
            rm -rf "$_mu_boot_new" 2>/dev/null || true
            _mu_cleanup
            mini_update_write_res "ERR|替换启动脚本失败"
            type t >/dev/null 2>&1 && t "mini-update: atomic swap of $VD/boot failed"
            return 1
        fi
        rm -rf "$VD/boot.old" 2>/dev/null || true
    else
        mv "$_mu_boot_new" "$VD/boot" 2>/dev/null || true
    fi

    # Optional: update $VD/models/ if present in bundle
    if [ -d "$_mu_stage/models" ]; then
        _mu_mod_new="$VD/models.new.$$"
        rm -rf "$_mu_mod_new" "$VD/models.old" 2>/dev/null || true
        if cp -r "$_mu_stage/models" "$_mu_mod_new" 2>/dev/null; then
            [ -d "$VD/models" ] && mv "$VD/models" "$VD/models.old" 2>/dev/null || true
            if mv "$_mu_mod_new" "$VD/models" 2>/dev/null; then
                rm -rf "$VD/models.old" 2>/dev/null || true
            else
                [ ! -d "$VD/models" ] && [ -d "$VD/models.old" ] && mv "$VD/models.old" "$VD/models" 2>/dev/null || true
                rm -rf "$_mu_mod_new" 2>/dev/null || true
            fi
        fi
    fi

    # 7. Atomically update MiniStub.apk (NEVER touches $SYS/data)
    _mu_apk_dir=""
    if [ -d "$SYS/rootfs/system/priv-app" ]; then
        _mu_apk_dir="$SYS/rootfs/system/priv-app/MiniStub"
    elif [ -d "$SYS/system/priv-app" ]; then
        _mu_apk_dir="$SYS/system/priv-app/MiniStub"
    fi
    if [ -z "$_mu_apk_dir" ]; then
        _mu_cleanup
        mini_update_write_res "ERR|找不到 MiniStub 系统目录"
        type t >/dev/null 2>&1 && t "mini-update: priv-app dir not found under $SYS"
        return 1
    fi
    mkdir -p "$_mu_apk_dir" 2>/dev/null || true
    chmod 755 "$_mu_apk_dir" 2>/dev/null || true
    _mu_apk_tmp="$_mu_apk_dir/MiniStub.apk.new.$$"
    if ! cp -f "$_mu_apk" "$_mu_apk_tmp" 2>/dev/null \
        || ! chmod 644 "$_mu_apk_tmp" 2>/dev/null \
        || ! mv -f "$_mu_apk_tmp" "$_mu_apk_dir/MiniStub.apk" 2>/dev/null; then
        rm -f "$_mu_apk_tmp" 2>/dev/null || true
        _mu_cleanup
        mini_update_write_res "ERR|替换 MiniStub.apk 失败"
        type t >/dev/null 2>&1 && t "mini-update: failed to replace $_mu_apk_dir/MiniStub.apk"
        return 1
    fi
    chown 0:0 "$_mu_apk_dir/MiniStub.apk" 2>/dev/null || true

    # 8. Update bookshelf launch script /mnt/us/documents/VeraDroid-Mini.sh
    if [ -f "$_mu_stage/entries/VeraDroid-Mini.sh" ]; then
        mkdir -p "$VD/entries" 2>/dev/null || true
        cp -f "$_mu_stage/entries/VeraDroid-Mini.sh" "$VD/entries/VeraDroid-Mini.sh" 2>/dev/null || true
        chmod 755 "$VD/entries/VeraDroid-Mini.sh" 2>/dev/null || true
        if [ -d /mnt/us/documents ]; then
            cp -f "$_mu_stage/entries/VeraDroid-Mini.sh" "/mnt/us/documents/VeraDroid-Mini.sh" 2>/dev/null || true
            chmod 755 "/mnt/us/documents/VeraDroid-Mini.sh" 2>/dev/null || true
        fi
    fi

    # 9. Stamp $VD/build (and $VD/version if present) & mark pending cold-stop on next exit
    printf '%s\n' "$_mu_build" > "$VD/build.tmp.$$" 2>/dev/null \
        && chmod 644 "$VD/build.tmp.$$" 2>/dev/null \
        && mv -f "$VD/build.tmp.$$" "$VD/build" 2>/dev/null \
        || rm -f "$VD/build.tmp.$$" 2>/dev/null
    if [ -n "$_mu_ver" ]; then
        printf '%s\n' "$_mu_ver" > "$VD/version.tmp.$$" 2>/dev/null \
            && chmod 644 "$VD/version.tmp.$$" 2>/dev/null \
            && mv -f "$VD/version.tmp.$$" "$VD/version" 2>/dev/null \
            || rm -f "$VD/version.tmp.$$" 2>/dev/null
    fi
    [ -n "${W:-}" ] && [ -d "$W" ] && touch "$W/update.pending" 2>/dev/null || true
    sync 2>/dev/null || true

    _mu_cleanup
    type status_write >/dev/null 2>&1 && status_write >/dev/null 2>&1 || true
    mini_update_write_res "OK|updated|$_mu_build"
    type t >/dev/null 2>&1 && t "mini-update: updated ${_mu_local:-unknown} -> $_mu_build${_mu_insec:+ (tls-fallback)}"
    return 0
}
