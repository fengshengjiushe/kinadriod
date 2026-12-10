#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Standalone installer for VeraDroid Mini (100% isolated from full VeraDroid).
#   Install root:  /mnt/base-us/veradroid-mini
#   System image:  /mnt/base-us/veradroid-mini-sys.img (1280 MB default)
#   System mount:  /mnt/base-us/system/veradroid-mini
#   Runtime shm:   /dev/shm/veradroid-mini
#   Bookshelf:     /mnt/us/documents/VeraDroid-Mini.sh
#   Uninstaller:   /mnt/base-us/veradroid-mini/boot/uninstall.sh
#
# Supports both offline (veradroid-mini-*.tar.gz in /mnt/us/documents/ or /mnt/us/)
# and online (https://veradroid.wenjin.jp/bundles/veradroid-mini-<fam>-0.1.0.tar.gz).
set -eu

PATH=/usr/bin:/bin:/usr/sbin:/sbin:$PATH
export PATH

VD=/mnt/base-us/veradroid-mini
SYS=/mnt/base-us/system/veradroid-mini
SYSTEM_IMG=/mnt/base-us/veradroid-mini-sys.img
W=/dev/shm/veradroid-mini
MINI_VER=${MINI_VER:-0.1.0}
MINI_BUILD=${MINI_BUILD:-0.2.3}
MINI_IMG_MB=${MINI_IMG_MB:-auto}
MINI_BASE_URL=${MINI_BASE_URL:-https://veradroid.wenjin.jp/bundles}
MINI_MANIFEST_URL=${MINI_MANIFEST_URL:-https://veradroid.wenjin.jp/static/bootstrap-mini.json}
SCRIPT_DIR=${MINI_SCRIPT_DIR:-$(cd "$(dirname "$0")" 2>/dev/null && pwd || echo /mnt/us/documents)}

mkdir -p "$VD/logs" "$VD/state" "$VD/tmp" 2>/dev/null || true
LOG="$VD/logs/install.log"
exec >>"$LOG" 2>&1
echo "=== $(date) VeraDroid Mini bootstrap ($MINI_VER) ==="

# Prevent Kindle screensaver from sleeping and hiding install progress (3-6 min)
STAGE=
mini_restore_screensaver() {
    lipc-set-prop com.lab126.powerd preventScreenSaver 0 2>/dev/null || true
}
mini_cleanup() {
    [ -n "$STAGE" ] && rm -rf "$STAGE" 2>/dev/null || true
    if command -v mini_umount_sys >/dev/null 2>&1; then
        mini_umount_sys 2>/dev/null || true
    fi
    mini_restore_screensaver
}
lipc-set-prop com.lab126.powerd preventScreenSaver 1 2>/dev/null || true
trap mini_cleanup EXIT

# --- Screen helper (fbink preferred, eips ASCII fallback) ---
FBINK_BIN=
for _c in "$VD/bin/fbink" "$(command -v fbink 2>/dev/null || true)" /var/local/kmc/bin/fbink /mnt/us/libkh/bin/fbink /mnt/us/koreader/fbink; do
    [ -n "$_c" ] && [ -x "$_c" ] && "$_c" -e >/dev/null 2>&1 && { FBINK_BIN=$_c; break; }
done
FONT_BIN=
for _f in /usr/java/lib/fonts/STHeitiMedium.ttf /usr/java/lib/fonts/STSongMedium.ttf /usr/java/lib/fonts/MYingHeiSMedium.ttf; do
    [ -f "$_f" ] && { FONT_BIN=$_f; break; }
done

say() {
    _msg=$1
    _en=${2:-$1}
    _px=${3:-26}
    echo "[install] $_msg"
    if [ -n "$FBINK_BIN" ] && [ -x "$FBINK_BIN" ] && [ -n "$FONT_BIN" ]; then
        "$FBINK_BIN" -q -c -t regular="$FONT_BIN",px="$_px",top=40,left=30,right=30 "$_msg" >/dev/null 2>&1 && return 0
    fi
    if command -v eips >/dev/null 2>&1; then
        eips -c >/dev/null 2>&1 || true
        eips 1 4 "$_en" >/dev/null 2>&1 || true
    fi
}

die() {
    say "VeraDroid Mini 安装失败：$1" "VeraDroid Mini install failed: ${2:-$1}"
    sleep 8
    exit 1
}

# --- 1. Detect kernel family ---
KREL=$(uname -r)
if [ -n "${MINI_FAMILY:-}" ]; then
    FAM=$MINI_FAMILY
else
    case "$KREL" in
        3.*|4.1.*) FAM=legacy ;;
        4.9.*)     FAM=k49 ;;
        5.*)       FAM=pw6 ;;
        *)         FAM=k49 ;;
    esac
fi
echo "[install] kernel=$KREL family=$FAM"
say "正在准备安装 VeraDroid Mini ($FAM)..." "Preparing VeraDroid Mini ($FAM)..."

# --- 2. Locate offline bundle (pick newest across root & documents) or download online ---
BUNDLE=${MINI_BUNDLE:-}
DOWNLOADED=0
if [ -z "$BUNDLE" ]; then
    # Pick the newest matching family bundle across all candidate directories (avoids stale copy in documents/ shadowing fresh copy in root)
    for _dir in "$SCRIPT_DIR" /mnt/us /mnt/base-us /mnt/us/documents /mnt/base-us/documents "$VD/update"; do
        [ -d "$_dir" ] || continue
        for _cand in "$_dir"/veradroid-mini-"$FAM"-*.tar.gz; do
            [ -f "$_cand" ] || continue
            if [ -z "$BUNDLE" ] || [ "$_cand" -nt "$BUNDLE" ]; then
                BUNDLE=$_cand
            fi
        done
    done
fi
if [ -z "$BUNDLE" ]; then
    for _dir in "$SCRIPT_DIR" /mnt/us /mnt/base-us /mnt/us/documents /mnt/base-us/documents "$VD/update"; do
        [ -d "$_dir" ] || continue
        for _cand in "$_dir"/veradroid-mini-*.tar.gz; do
            [ -f "$_cand" ] || continue
            if [ -z "$BUNDLE" ] || [ "$_cand" -nt "$BUNDLE" ]; then
                BUNDLE=$_cand
            fi
        done
    done
fi

# Helper: compare dotted numeric versions (returns 0 if $1 < $2)
ver_lt() {
    _a=$(printf '%s' "${1:-0}" | tr -cd '0-9.')
    _b=$(printf '%s' "${2:-0}" | tr -cd '0-9.')
    [ "$_a" = "$_b" ] && return 1
    _a1=$(printf '%s' "$_a" | cut -d. -f1); _a2=$(printf '%s' "$_a" | cut -d. -f2); _a3=$(printf '%s' "$_a" | cut -d. -f3)
    _b1=$(printf '%s' "$_b" | cut -d. -f1); _b2=$(printf '%s' "$_b" | cut -d. -f2); _b3=$(printf '%s' "$_b" | cut -d. -f3)
    _a1=${_a1:-0}; _a2=${_a2:-0}; _a3=${_a3:-0}
    _b1=${_b1:-0}; _b2=${_b2:-0}; _b3=${_b3:-0}
    [ "$_a1" -ne "$_b1" ] && { [ "$_a1" -lt "$_b1" ]; return $?; }
    [ "$_a2" -ne "$_b2" ] && { [ "$_a2" -lt "$_b2" ]; return $?; }
    [ "$_a3" -lt "$_b3" ]
}

# Only warn/skip ancient pre-Turbo (< 0.2.0) leftover offline bundles; ALWAYS honor user's 0.2.x offline bundles immediately!
OFFLINE_FALLBACK=""
if [ -n "$BUNDLE" ] && [ -f "$BUNDLE" ] && [ "${MINI_FORCE_OFFLINE:-0}" != "1" ]; then
    _off_build=$(tar -xOzf "$BUNDLE" 'veradroid-mini/build' 2>/dev/null | tr -d '\r\n' || true)
    [ -z "$_off_build" ] && _off_build=$(tar -xOzf "$BUNDLE" './build' 2>/dev/null | tr -d '\r\n' || true)
    [ -z "$_off_build" ] && _off_build="0.1.0"
    if ver_lt "$_off_build" "0.2.0"; then
        echo "[install] ancient pre-Turbo offline bundle detected: $BUNDLE (build=$_off_build < 0.2.0); trying online first"
        say "检测到很老的 0.1.x 离线包 ($_off_build)，优先在线拉取最新版（断网将自动使用本地包）..." \
            "Ancient offline bundle ($_off_build); trying online first..."
        OFFLINE_FALLBACK="$BUNDLE"
        BUNDLE=""
    else
        echo "[install] honoring user offline bundle: $BUNDLE (build=$_off_build)"
    fi
fi

# Helper: resilient curl download with automatic resume across TCP resets (rc=56/18/28/52) & TLS -k fallback
mini_curl_dl() {
    _u=$1; _dst=$2; _label=$3; _en=$4
    _ok=0; _rc=0; _tls=""
    _att=0
    while [ "$_att" -lt 6 ]; do
        _att=$((_att + 1))
        (
            _el=0
            while :; do
                sleep 4
                _el=$((_el + 4))
                _sz=0
                [ -f "$_dst" ] && _sz=$(wc -c < "$_dst" 2>/dev/null || echo 0)
                _mb=$(( _sz / 1048576 ))
                say "${_label} 已下载 ${_mb} MB（第 ${_att}/6 次尝试，${_el}s）" \
                    "${_en} ${_mb} MB (try ${_att}/6, ${_el}s)"
            done
        ) >/dev/null 2>&1 &
        _pp=$!
        if curl -fSL $_tls -C - --speed-time 25 --speed-limit 2048 --connect-timeout 20 --max-time 300 "$_u" -o "$_dst"; then
            _ok=1; _rc=0
        else
            _rc=$?
        fi
        kill "$_pp" 2>/dev/null || true
        wait "$_pp" 2>/dev/null || true
        [ "$_ok" = 1 ] && return 0
        echo "[install] curl attempt $_att failed (rc=$_rc, tls='${_tls:-strict}')"
        case "$_rc" in
            35|60|77) [ -z "$_tls" ] && { _tls="-k"; continue; } ;;
            18|28|52|56) sleep 2; continue ;;
            33) rm -f "$_dst" 2>/dev/null || true; sleep 1; continue ;; # HTTP range mismatch: restart clean
        esac
        break
    done
    return "${_rc:-1}"
}

if [ -n "$BUNDLE" ] && [ -f "$BUNDLE" ]; then
    echo "[install] using offline bundle: $BUNDLE"
    say "使用本地离线包安装 VeraDroid Mini（无需重新下载系统包）..." "Using offline bundle for VeraDroid Mini..."
else
    # Fetch bootstrap-mini.json to pin URL & sha256 so curl -C - NEVER splices two different releases into a corrupt .part!
    _exp_url="${MINI_BASE_URL%/}/veradroid-mini-${FAM}-${MINI_VER}.tar.gz"
    _exp_sha=""
    _mj="$VD/tmp/bm-fam.json"
    rm -f "$_mj"
    if curl -fsSL --connect-timeout 10 --max-time 15 "$MINI_MANIFEST_URL" -o "$_mj" 2>/dev/null \
       || curl -fsSL -k --connect-timeout 10 --max-time 15 "$MINI_MANIFEST_URL" -o "$_mj" 2>/dev/null; then
        _fam_blk=$(sed -n "/\"$FAM\"/,/}/p" "$_mj" 2>/dev/null || true)
        _fu=$(printf '%s\n' "$_fam_blk" | sed -n 's/.*"url"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)
        _fs=$(printf '%s\n' "$_fam_blk" | sed -n 's/.*"sha256"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)
        [ -n "$_fu" ] && _exp_url="$_fu"
        [ -n "$_fs" ] && _exp_sha="$_fs"
    fi
    rm -f "$_mj"
    _tag=$(printf '%s' "${_exp_sha:-$MINI_BUILD}" | cut -c1-8)
    # Remove any stale .part from older releases so -C - can never corrupt gzip!
    for _oldp in "$VD/tmp"/veradroid-mini-"$FAM"-*.part; do
        [ -f "$_oldp" ] && [ "$_oldp" != "$VD/tmp/veradroid-mini-${FAM}-${_tag}.tar.gz.part" ] && rm -f "$_oldp" 2>/dev/null || true
    done
    URL="$_exp_url"
    BUNDLE="$VD/tmp/veradroid-mini-${FAM}-${_tag}.tar.gz"
    say "正在下载 VeraDroid Mini ($FAM)..." "Downloading VeraDroid Mini ($FAM)..."
    echo "[install] downloading $URL -> $BUNDLE (sha=${_exp_sha:-none})"
    _dl_rc=0
    if mini_curl_dl "$URL" "$BUNDLE.part" "正在下载 VeraDroid Mini ($FAM)..." "Downloading VeraDroid Mini ($FAM)..."; then
        mv -f "$BUNDLE.part" "$BUNDLE"
        if [ -n "$_exp_sha" ] && command -v sha256sum >/dev/null 2>&1; then
            _got_sha=$(sha256sum "$BUNDLE" | awk '{print $1}')
            if [ "$_got_sha" != "$_exp_sha" ]; then
                echo "[install] sha256 mismatch after download (want=$_exp_sha got=$_got_sha); deleting corrupt file"
                rm -f "$BUNDLE"
                die "下载的安装包校验不完整，已自动清理残片，请重新点一次安装（或改用离线包）" "Downloaded bundle SHA256 mismatch (cleaned)"
            fi
        fi
        DOWNLOADED=1
    else
        _dl_rc=$?
        if [ -n "$OFFLINE_FALLBACK" ] && [ -f "$OFFLINE_FALLBACK" ]; then
            echo "[install] online download failed (rc=$_dl_rc); falling back to offline bundle: $OFFLINE_FALLBACK"
            say "在线下载失败，回退使用本地离线包安装..." "Online download failed; using local offline bundle..."
            BUNDLE="$OFFLINE_FALLBACK"
        elif [ "$_dl_rc" = 28 ] || [ "$_dl_rc" = 56 ]; then
            die "当前网络连海外服务器断流/超时（错误码 $_dl_rc），已保留断点进度；再点一次安装可继续断点续传，或直接放官网离线包到 Kindle 根目录！" \
                "Network reset/timeout (curl rc=$_dl_rc). Retry to resume, or place offline bundle in Kindle root."
        else
            die "下载失败 (错误码 $_dl_rc)，请检查 Wi-Fi 或使用离线包" "Download failed (curl rc=$_dl_rc)"
        fi
    fi
fi

# Verify optional sha256 sidecar and gzip integrity (auto-delete corrupt downloaded file)
if [ -f "$BUNDLE.sha256" ] && command -v sha256sum >/dev/null 2>&1; then
    _exp=$(awk '{print $1; exit}' "$BUNDLE.sha256" 2>/dev/null || true)
    _got=$(sha256sum "$BUNDLE" | awk '{print $1}')
    if [ -n "$_exp" ] && [ "$_exp" != "$_got" ]; then
        [ "$DOWNLOADED" = 1 ] && rm -f "$BUNDLE"
        die "安装包校验失败 (SHA256 不匹配)" "Bundle SHA256 mismatch"
    fi
fi
if ! gzip -t "$BUNDLE" >/dev/null 2>&1; then
    [ "$DOWNLOADED" = 1 ] && rm -f "$BUNDLE"
    die "安装包损坏 (gzip 校验失败)，请重新下载完整离线包或再点一次安装" "Corrupt bundle (gzip check failed)"
fi

# --- 2b. Pre-install kernel compatibility guard (4.1.15-lab126 needs exact uname-v binder.ko) ---
case "$KREL" in
    4.1.*)
        if [ ! -e /dev/vndbinder ] \
            && ! grep -qw vndbinder /proc/misc 2>/dev/null \
            && ! grep -qw binder /proc/filesystems 2>/dev/null; then
            _kv=$(uname -v)
            _pv=$(cat /etc/prettyversion.txt 2>/dev/null | tr '\r\n' ' ' | sed 's/  */ /g; s/^ //; s/ $//' || true)
            echo "[install] checking 4.1 kmod compatibility: uname-r=$KREL uname-v=$_kv pretty=${_pv:-unknown}"
            _kmod_list=$(tar -tzf "$BUNDLE" 2>/dev/null || true)
            _uv_entries=$(printf '%s\n' "$_kmod_list" | grep "kmod/${KREL}/.*/uname-v\$" || true)
            _kmod_ok=0
            if [ -n "$_uv_entries" ]; then
                _kchk="$VD/tmp/kchk.$$"
                rm -rf "$_kchk"
                mkdir -p "$_kchk"
                if tar -xzf "$BUNDLE" -C "$_kchk" $_uv_entries 2>/dev/null; then
                    for _uv_ent in $_uv_entries; do
                        _uv_file="$_kchk/$_uv_ent"
                        _ko_ent="${_uv_ent%uname-v}binder.ko"
                        [ -f "$_uv_file" ] || continue
                        case "
$_kmod_list
" in
                            *"
$_ko_ent
"*) ;;
                            *) continue ;;
                        esac
                        while IFS= read -r _line || [ -n "$_line" ]; do
                            if [ "$_line" = "$_kv" ]; then
                                _kmod_ok=1
                                echo "[install] matched binder.ko set: ${_uv_ent%/uname-v}"
                                break
                            fi
                        done < "$_uv_file"
                        [ "$_kmod_ok" = 1 ] && break
                    done
                fi
                rm -rf "$_kchk"
            fi
            if [ "$_kmod_ok" != 1 ]; then
                echo "[install] ABORT: no matching binder.ko for $KREL | $_kv | ${_pv:-unknown}"
                [ "$DOWNLOADED" = 1 ] && rm -f "$BUNDLE"
                say "当前固件内核暂未适配 binder 模块，已安全退出，未改动任何文件" \
                    "Unsupported kernel build (no matching binder.ko). Exited safely without changes."
                sleep 5
                exit 1
            fi
        fi
        ;;
esac

# --- 3. Stop any running VeraDroid Mini instance ---
if [ -f "$VD/boot/stop.sh" ]; then
    echo "[install] stopping existing VeraDroid Mini"
    VD="$VD" sh "$VD/boot/stop.sh" >/dev/null 2>&1 || true
fi
swapoff "$SYS/vdswap.img" 2>/dev/null || true

# --- 4. Loop mount helpers (3.0 ext3 user_xattr vs 4.1+/4.9+/5.x ext4) ---
LOOPOPT_TURBO=rw,noatime,nodiratime,barrier=0,commit=60
LOOPOPT=rw,noatime,nodiratime
LOOPOPT_BASE=rw,noatime
case "$KREL" in
    3.*)
        FS_TYPE=ext3
        LOOPOPT_TURBO=rw,noatime,nodiratime,barrier=0,commit=60,user_xattr
        LOOPOPT=rw,noatime,nodiratime,user_xattr
        LOOPOPT_BASE=rw,noatime,user_xattr
        ;;
    *)
        FS_TYPE=ext4
        ;;
esac

mini_img_loops() {
    for _b in /sys/block/loop*/loop/backing_file; do
        case "$(cat "$_b" 2>/dev/null || true)" in
            *veradroid-mini-sys.img)
                _d=${_b%/loop/backing_file}
                echo "${_d##*/}"
                ;;
        esac
    done
}

mini_loop_dev() {
    _n=${1#loop}
    [ -b "/dev/loop$_n" ] && echo "/dev/loop$_n" || echo "/dev/loop/$_n"
}

mini_umount_sys() {
    if grep -q " $SYS " /proc/mounts 2>/dev/null; then
        umount "$SYS" 2>/dev/null || umount -l "$SYS" 2>/dev/null || true
    fi
    for _l in $(mini_img_loops); do
        losetup -d "$(mini_loop_dev "$_l")" 2>/dev/null || true
    done
}

mini_mount_sys() {
    mkdir -p "$SYS" 2>/dev/null || true
    grep -q " $SYS " /proc/mounts 2>/dev/null && return 0
    if mount -t "$FS_TYPE" -o "loop,$LOOPOPT_TURBO" "$SYSTEM_IMG" "$SYS" 2>/dev/null; then
        echo "[install] mounted $SYS ($FS_TYPE turbo: $LOOPOPT_TURBO)"
        return 0
    elif mount -t "$FS_TYPE" -o "loop,$LOOPOPT" "$SYSTEM_IMG" "$SYS" 2>/dev/null; then
        echo "[install] mounted $SYS ($FS_TYPE noatime: $LOOPOPT)"
        return 0
    elif mount -t "$FS_TYPE" -o "loop,$LOOPOPT_BASE" "$SYSTEM_IMG" "$SYS" 2>/dev/null; then
        echo "[install] mounted $SYS ($FS_TYPE base: $LOOPOPT_BASE)"
        return 0
    elif mount -t "$FS_TYPE" -o loop "$SYSTEM_IMG" "$SYS" 2>/dev/null; then
        echo "[install] mounted $SYS ($FS_TYPE plain)"
        return 0
    fi
    for _dev in /dev/loop/[0-9]* /dev/loop[0-9]*; do
        [ -b "$_dev" ] || continue
        losetup "$_dev" >/dev/null 2>&1 && continue
        losetup "$_dev" "$SYSTEM_IMG" 2>/dev/null || continue
        if mount -t "$FS_TYPE" -o "$LOOPOPT_TURBO" "$_dev" "$SYS" 2>/dev/null; then
            echo "[install] mounted $SYS ($FS_TYPE turbo: $LOOPOPT_TURBO on $_dev)"
            return 0
        elif mount -t "$FS_TYPE" -o "$LOOPOPT" "$_dev" "$SYS" 2>/dev/null; then
            echo "[install] mounted $SYS ($FS_TYPE noatime: $LOOPOPT on $_dev)"
            return 0
        elif mount -t "$FS_TYPE" -o "$LOOPOPT_BASE" "$_dev" "$SYS" 2>/dev/null; then
            echo "[install] mounted $SYS ($FS_TYPE base: $LOOPOPT_BASE on $_dev)"
            return 0
        elif mount -t "$FS_TYPE" "$_dev" "$SYS" 2>/dev/null; then
            echo "[install] mounted $SYS ($FS_TYPE plain on $_dev)"
            return 0
        fi
        losetup -d "$_dev" 2>/dev/null || true
    done
    return 1
}

# --- 5. Detect in-place update vs fresh install (auto-size image so WeRead never hits low-storage) ---
UPDATE_MODE=0
_free_kb=$(df -k /mnt/base-us | awk 'NR==2{print $4}')
_free_mb=$(( ${_free_kb:-0} / 1024 ))
if [ "$MINI_IMG_MB" = "auto" ]; then
    # Sized cleanly for Ultra-Slim Micro-AOSP + user apps + +500M headroom
    if [ "$_free_mb" -ge 3000 ]; then
        MINI_IMG_MB=1780
    elif [ "$_free_mb" -ge 2000 ]; then
        MINI_IMG_MB=1460
    elif [ "$_free_mb" -ge 1500 ]; then
        MINI_IMG_MB=1152
    else
        MINI_IMG_MB=832
    fi
fi
if [ -f "$SYSTEM_IMG" ]; then
    UPDATE_MODE=1
    echo "[install] existing $SYSTEM_IMG detected -> update mode (preserving $SYSTEM_IMG and $SYS/data)"
    say "检测到已有安装，正在无损更新 VeraDroid Mini（保留微信读书与书库数据）..." \
        "Updating VeraDroid Mini in-place (preserving WeRead & user data)..."
    # Safely expand legacy 1280 MB image by +512 MB if /mnt/base-us has >= 1200 MB free
    _img_bytes=$(stat -c %s "$SYSTEM_IMG" 2>/dev/null || ls -ln "$SYSTEM_IMG" 2>/dev/null | awk '{print $5; exit}')
    _img_mb=$(awk -v b="${_img_bytes:-0}" 'BEGIN{printf "%d", b / 1048576}')
    _r2fs=""
    _e2fs=""
    for _c in "$VD/bin/resize2fs" "$(command -v resize2fs 2>/dev/null || true)"; do [ -n "$_c" ] && [ -x "$_c" ] && { _r2fs=$_c; break; }; done
    for _c in "$VD/bin/e2fsck" "$(command -v e2fsck 2>/dev/null || true)"; do [ -n "$_c" ] && [ -x "$_c" ] && { _e2fs=$_c; break; }; done
    if [ "$_img_mb" -gt 0 ] && [ "$_img_mb" -lt 1500 ] && [ "$_free_mb" -ge 1200 ] && [ -n "$_r2fs" ] && [ -n "$_e2fs" ]; then
        _add_mb=512
        echo "[install] growing $SYSTEM_IMG (${_img_mb}MB -> $((_img_mb + _add_mb))MB) to prevent WeRead low-storage warnings"
        say "正在无损扩容系统盘（+${_add_mb} MB，避免微信读书提示空间不足）..." \
            "Expanding system image (+${_add_mb} MB)..."
        mini_umount_sys
        if dd if=/dev/zero bs=1048576 count="$_add_mb" >> "$SYSTEM_IMG" 2>/dev/null; then
            sync 2>/dev/null || true
            "$_e2fs" -fp "$SYSTEM_IMG" >/dev/null 2>&1 || true
            "$_r2fs" -f "$SYSTEM_IMG" >/dev/null 2>&1 || true
            echo "[install] system image expanded successfully"
        fi
    fi
else
    _need_mb=$((MINI_IMG_MB + 350))
    [ "$_need_mb" -lt 1450 ] && _need_mb=1450
    _need_kb=$((_need_mb * 1024))
    if [ "${_free_kb:-0}" -lt "$_need_kb" ]; then
        die "Kindle 存储空间不足（需要 ${_need_mb} MB，剩余 $(( ${_free_kb:-0} / 1024 )) MB）" \
            "Not enough free space (need ${_need_mb} MB)"
    fi
    say "正在创建系统镜像 0%（约需 3–5 分钟，请勿断电）" \
        "Creating ${MINI_IMG_MB} MB system image 0% (3-5 min, do not power off)..."
    rm -f "$SYSTEM_IMG.tmp"
    # Write in 8 MB chunks under nice -n 19 + sync/yield so 512 MB Kindles (PW3/PW4) never starve cvm/pmond
    _nice=""
    command -v nice >/dev/null 2>&1 && _nice="nice -n 19"
    _cur=0
    _last_pct=0
    while [ "$_cur" -lt "$MINI_IMG_MB" ]; do
        _n=$((MINI_IMG_MB - _cur))
        [ "$_n" -le 8 ] || _n=8
        $_nice dd if=/dev/zero of="$SYSTEM_IMG.tmp" bs=1048576 seek="$_cur" count="$_n" conv=notrunc 2>/dev/null \
            || die "创建系统镜像失败" "Failed to allocate system image"
        sync 2>/dev/null || true
        _cur=$((_cur + _n))
        _pct=$((_cur * 100 / MINI_IMG_MB))
        _bucket=$((_pct / 10 * 10))
        if [ "$_bucket" -gt "$_last_pct" ]; then
            _last_pct=$_bucket
            say "正在创建系统镜像 ${_bucket}%（约需 3–5 分钟，请勿断电）" \
                "Creating system image ${_bucket}% (3-5 min, do not power off)..."
        fi
        if [ $((_cur % 64)) -eq 0 ]; then
            sleep 1
        else
            usleep 100000 2>/dev/null || true
        fi
    done
    say "正在格式化系统镜像 ($FS_TYPE)..." "Formatting system image ($FS_TYPE)..."
    if [ "$FS_TYPE" = ext3 ]; then
        $_nice mkfs.ext3 -F "$SYSTEM_IMG.tmp" >/dev/null 2>&1 \
            || die "格式化 ext3 失败" "mkfs.ext3 failed"
    else
        $_nice mkfs.ext4 -F -O ^metadata_csum "$SYSTEM_IMG.tmp" >/dev/null 2>&1 \
            || $_nice mkfs.ext4 -F "$SYSTEM_IMG.tmp" >/dev/null 2>&1 \
            || die "格式化 ext4 失败" "mkfs.ext4 failed"
    fi
    sync 2>/dev/null || true
    mv -f "$SYSTEM_IMG.tmp" "$SYSTEM_IMG"
fi

mini_umount_sys
mini_mount_sys || die "无法挂载系统镜像 $SYSTEM_IMG" "Failed to mount $SYSTEM_IMG"

# --- 6. Extract host files into /mnt/base-us/veradroid-mini/ ---
say "正在安装 VeraDroid Mini 宿主组件..." "Installing VeraDroid Mini host files..."
_nice=""
command -v nice >/dev/null 2>&1 && _nice="nice -n 19"
STAGE="$VD/tmp/extract.$$"
rm -rf "$STAGE"
mkdir -p "$STAGE"

# Detect top-level prefix inside bundle (veradroid-mini/ or ./)
TOP=$(tar -tzf "$BUNDLE" | head -n 1 | cut -d/ -f1)
[ "$TOP" = "." ] && TOP=$(tar -tzf "$BUNDLE" | sed -n '2p' | cut -d/ -f2)

# Preserve user-edited mini-config.conf across upgrades
SAVED_CONF=
if [ -f "$VD/boot/mini-config.conf" ]; then
    SAVED_CONF="$VD/tmp/mini-config.conf.saved"
    cp "$VD/boot/mini-config.conf" "$SAVED_CONF"
fi

# Extract everything except the large rootfs tarball (streamed separately into $SYS)
$_nice tar -xzf "$BUNDLE" -C "$STAGE" --exclude='*veradroid-mini-rootfs.tar.gz' \
    || die "解压宿主组件失败" "Failed to extract host files"

SRC="$STAGE"
[ -d "$STAGE/veradroid-mini" ] && SRC="$STAGE/veradroid-mini"

for _d in boot bin models entries kmod user0 apks kual; do
    if [ -d "$SRC/$_d" ]; then
        rm -rf "$VD/$_d"
        cp -r "$SRC/$_d" "$VD/$_d"
    fi
done
for _f in version build manifest.json kmod.id kmod.sets user0.xml libandroid_runtime.so LICENSE NOTICE; do
    [ -f "$SRC/$_f" ] && cp -f "$SRC/$_f" "$VD/$_f"
done
if [ ! -s "$SRC/build" ]; then
    printf '%s\n' "$MINI_BUILD" > "$VD/build"
fi
chmod 644 "$VD/build" 2>/dev/null || true

# Free staging directory immediately so /mnt/base-us stays clean on 4 GB Kindles
rm -rf "$STAGE"

chmod 755 "$VD/bin/"* "$VD/boot/"*.sh "$VD/entries/"*.sh 2>/dev/null || true
chmod 644 "$VD/boot/lib/"*.sh 2>/dev/null || true
[ -f "$VD/boot/lib/auto-update.sh" ] && chmod 755 "$VD/boot/lib/auto-update.sh" 2>/dev/null || true

# Update FBINK_BIN now that $VD/bin/fbink is installed
[ -x "$VD/bin/fbink" ] && "$VD/bin/fbink" -e >/dev/null 2>&1 && FBINK_BIN="$VD/bin/fbink"

# Restore user mini-config.conf or write clean defaults
if [ -n "$SAVED_CONF" ] && [ -f "$SAVED_CONF" ]; then
    cp -f "$SAVED_CONF" "$VD/boot/mini-config.conf"
    rm -f "$SAVED_CONF"
elif [ ! -f "$VD/boot/mini-config.conf" ]; then
    cat > "$VD/boot/mini-config.conf" <<'EOF'
# VeraDroid Mini — Standalone Runtime Configuration
SINGLE_APP=com.tencent.weread.eink
PANEL_COMPONENT=com.veradroid.mini/.MiniPanelActivity
SWAPFILE_MB=auto
ZRAM_MB=auto
KINDLE_UI=auto
RETURN_MODE=freeze
SINGLE_APP_AUDIO=1
SINGLE_APP_AUTOWIFI=0
SLIM=1
BOOT_BLOCK=1
HIDE_SU=1
AUTO_UPDATE=0
EOF
fi
chmod 644 "$VD/boot/mini-config.conf" 2>/dev/null || true

# Create custom fonts & screensaver directories with short Chinese readmes
mkdir -p "$VD/fonts" "$VD/screensaver" 2>/dev/null || true
if [ ! -f "$VD/fonts/README.txt" ]; then
    cat > "$VD/fonts/README.txt" 2>/dev/null <<'EOF' || true
VeraDroid Mini 自定义字体
把 .ttf / .otf / .ttc 字体放进这个文件夹，在 boot/mini-config.conf 中设置
SYSTEM_FONT=auto 或 SYSTEM_FONT=/sdcard/Fonts/文件名.ttf 即可全局生效。
EOF
fi
if [ ! -f "$VD/screensaver/README.txt" ]; then
    cat > "$VD/screensaver/README.txt" 2>/dev/null <<'EOF' || true
VeraDroid Mini 息屏壁纸轮换
把 PNG / JPG / JPEG / BMP 图片放进这个文件夹，每次锁屏将自动按顺序轮换显示。
不放图片或清空后，自动恢复使用 Kindle 原生屏保轮换。
EOF
fi

# --- 7. Stream rootfs directly into $SYS/rootfs (preserving $SYS/data in update mode) ---
say "正在解压 Micro-AOSP 系统镜像（约 1-2 分钟）..." "Extracting Micro-AOSP rootfs (1-2 min)..."
ROOTFS_ENTRY=$(tar -tzf "$BUNDLE" | grep 'veradroid-mini-rootfs\.tar\.gz$' | head -n 1 || true)
[ -n "$ROOTFS_ENTRY" ] || die "安装包缺少 veradroid-mini-rootfs.tar.gz" "Bundle missing veradroid-mini-rootfs.tar.gz"

# Free transient caches/swapfile if needed so in-place update never hits ENOSPC (never touches $SYS/data user files)
rm -rf "$SYS/rootfs.old" "$SYS/data/dalvik-cache"/* 2>/dev/null || true
_sys_free_kb=$(df -k "$SYS" 2>/dev/null | awk 'NR==2{print $4}' || echo 0)
if [ "${_sys_free_kb:-0}" -lt 358400 ] && [ -f "$SYS/vdswap.img" ]; then
    echo "[install] freeing transient $SYS/vdswap.img before rootfs update (free=${_sys_free_kb}KB)"
    rm -f "$SYS/vdswap.img" 2>/dev/null || true
fi

rm -rf "$SYS/rootfs.new"
mkdir -p "$SYS/rootfs.new"
$_nice tar -xOzf "$BUNDLE" "$ROOTFS_ENTRY" | $_nice tar -xzf - -C "$SYS/rootfs.new" \
    || die "解压 rootfs 失败" "Failed to extract rootfs"

rm -rf "$SYS/rootfs.old"
[ -d "$SYS/rootfs" ] && mv "$SYS/rootfs" "$SYS/rootfs.old"
mv "$SYS/rootfs.new" "$SYS/rootfs"
rm -rf "$SYS/rootfs.old"

# Prepare Android data, installd profile, & cache dirs (preserve existing $SYS/data across upgrades)
mkdir -p "$SYS/data/media/0" "$SYS/data/local/tmp" \
    "$SYS/data/misc/profiles/cur/0" "$SYS/data/misc/profiles/ref" \
    "$SYS/data/data" "$SYS/data/app" "$SYS/data/app-lib" "$SYS/data/dalvik-cache" \
    "$SYS/cache" "$VD/apps" 2>/dev/null || true
chmod 777 "$SYS/data/media" "$SYS/data/media/0" 2>/dev/null || true
chown 1000:1000 "$SYS/data/misc/profiles" "$SYS/data/misc/profiles/cur" \
    "$SYS/data/misc/profiles/cur/0" "$SYS/data/misc/profiles/ref" 2>/dev/null || true
chmod 0771 "$SYS/data/misc/profiles" "$SYS/data/misc/profiles/cur" \
    "$SYS/data/misc/profiles/cur/0" "$SYS/data/misc/profiles/ref" \
    "$SYS/data/data" "$SYS/data/app" 2>/dev/null || true
rm -rf "$SYS/data/dalvik-cache"/* 2>/dev/null || true
[ -f "$VD/version" ] && cp -f "$VD/version" "$SYS/version"

# --- 8. Create user APK drop folder & stage preinstall APKs ---
if mkdir -p /mnt/us/veradroid-mini-apks 2>/dev/null; then
    printf '%s\n' "把最多 2 个 32 位 ARM (.apk) 软件（合计约 150MB 以内）复制到本文件夹，弹出 Kindle 后在书架或 KUAL 中启动「VeraDroid Mini」即可自动快速安装。" \
        > /mnt/us/veradroid-mini-apks/请把最多2个APK放这里.txt 2>/dev/null || true
    echo "[install] ensured /mnt/us/veradroid-mini-apks/ with readme"
fi
_pre_n=0
_seen_apks=" "
for _apkdir in \
    /mnt/us/veradroid-mini-apks \
    /mnt/us/documents/veradroid-mini-apks \
    /mnt/base-us/veradroid-mini-apks \
    /mnt/base-us/documents/veradroid-mini-apks \
    "$VD/apks"; do
    [ -n "$_apkdir" ] && [ -d "$_apkdir" ] || continue
    for _apk in "$_apkdir"/*.apk; do
        [ -f "$_apk" ] || continue
        _base=$(basename "$_apk")
        case "$_seen_apks" in
            *" $_base "*) continue ;;
        esac
        mkdir -p "$SYS/preinstall"
        if cp -f "$_apk" "$SYS/preinstall/$_base"; then
            chmod 644 "$SYS/preinstall/$_base" 2>/dev/null || true
            _seen_apks="$_seen_apks$_base "
            _pre_n=$((_pre_n + 1))
            echo "[install] staged preinstall APK: $_base (from $_apkdir)"
        fi
    done
done
[ "$_pre_n" -gt 0 ] && echo "[install] staged $_pre_n APK(s) into $SYS/preinstall/"

# --- 8b. Auto-download official WeRead E-Ink APK if no user APK staged ---
_pre_count=0
for _existing_apk in "$SYS/preinstall"/*.apk; do
    [ -f "$_existing_apk" ] && _pre_count=$((_pre_count + 1))
done
_weread_installed=0
for _inst_dir in "$SYS/data/app"/com.tencent.weread.eink-*; do
    [ -d "$_inst_dir" ] && _weread_installed=1
done
[ -d "$SYS/data/data/com.tencent.weread.eink" ] && _weread_installed=1

_json_get() {
    sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" "$2" 2>/dev/null | head -n 1
}

# --- 8b. Ultra-Slim 2-App edition: skip forced WeRead auto-download so user chooses their own 2 APKs ---
if [ "${MINI_AUTO_WEREAD:-0}" = "1" ] && [ "$_pre_count" -eq 0 ] && [ "$_weread_installed" -eq 0 ]; then
    _mjson="$VD/tmp/bootstrap-mini.json"
    rm -f "$_mjson"
    _fetch_ok=0
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --retry 2 --connect-timeout 10 --max-time 20 "$MINI_MANIFEST_URL" -o "$_mjson" 2>/dev/null && _fetch_ok=1 || true
    elif command -v wget >/dev/null 2>&1; then
        wget -q -T 20 -O "$_mjson" "$MINI_MANIFEST_URL" 2>/dev/null && _fetch_ok=1 || true
    fi
    _wr_url=""
    _wr_sha=""
    if [ "$_fetch_ok" = 1 ] && [ -s "$_mjson" ]; then
        _wr_url=$(_json_get "weread_url" "$_mjson" || true)
        _wr_sha=$(_json_get "weread_sha256" "$_mjson" || true)
    fi
    rm -f "$_mjson"
    if [ -n "$_wr_url" ]; then
        mkdir -p "$SYS/preinstall"
        _wr_part="$SYS/preinstall/weread.apk.part"
        _wr_dest="$SYS/preinstall/weread.apk"
        rm -f "$_wr_part"
        say "系统已装好！正在补充下载微信读书 1.9.7 轻量去更新版（仅 37 MB）..." \
            "Downloading WeRead 1.9.7 light no-update APK (~37 MB)..."
        echo "[install] auto-downloading WeRead APK: $_wr_url -> $_wr_dest"
        _dl_ok=0
        if command -v curl >/dev/null 2>&1; then
            mini_curl_dl "$_wr_url" "$_wr_part" "正在补充下载微信读书 1.9.7（仅 37 MB）..." "Downloading WeRead 1.9.7 (~37 MB)..." && _dl_ok=1 || true
        elif command -v wget >/dev/null 2>&1; then
            for _try in 1 2 3; do
                wget -q -T 60 -O "$_wr_part" "$_wr_url" && { _dl_ok=1; break; } || rm -f "$_wr_part"
                sleep 2
            done
        fi
        if [ "$_dl_ok" = 1 ] && [ -s "$_wr_part" ]; then
            _sha_ok=1
            if [ -n "$_wr_sha" ] && command -v sha256sum >/dev/null 2>&1; then
                _got_sha=$(sha256sum "$_wr_part" 2>/dev/null | awk '{print $1}' || true)
                if [ "$_got_sha" != "$_wr_sha" ]; then
                    echo "[install] WARN: WeRead APK sha256 mismatch (want=$_wr_sha got=$_got_sha); removing partial file"
                    _sha_ok=0
                fi
            fi
            if [ "$_sha_ok" = 1 ]; then
                mv -f "$_wr_part" "$_wr_dest"
                chmod 644 "$_wr_dest" 2>/dev/null || true
                echo "[install] auto-downloaded WeRead APK -> $_wr_dest"
            else
                rm -f "$_wr_part"
                say "微信读书自动下载校验失败，已跳过（可稍后手动放入 APK）" \
                    "WeRead APK verify failed, skipped (you can drop APK later)"
            fi
        else
            rm -f "$_wr_part"
            echo "[install] WARN: WeRead APK download failed; continuing system install"
            say "微信读书自动下载失败，已跳过（系统安装继续，可稍后放入 APK）" \
                "WeRead APK download failed, skipped (continuing system install)"
        fi
    else
        echo "[install] skip WeRead auto-download (manifest unreachable or no weread_url)"
    fi
elif [ "$_pre_count" -gt 0 ]; then
    echo "[install] using user-provided APK(s); skipping WeRead auto-download"
else
    echo "[install] WeRead already installed in data/app; skipping WeRead auto-download"
fi

# --- 9. Clean old installer/clutter entries & place ONLY ONE pure-ASCII launcher ---
# Kindle's sh_integration launcher requires pure ASCII filenames; Chinese title & cover
# are rendered from "# Name:" (line 2) and "# Icon:" (line 4) inside VeraDroid-Mini.sh.
for _doc in /mnt/us/documents /mnt/base-us/documents; do
    [ -d "$_doc" ] || continue
    for _old in \
        "VeraDroid Mini 安装.sh" \
        "VeraDroid Mini 启动.sh" \
        "VeraDroid-Mini-Install.sh" \
        "VeraDroid-Mini-Uninstall.sh" \
        "VeraDroid-Mini.sh" \
        "bootstrap-mini.sh"; do
        rm -f "$_doc/$_old" 2>/dev/null || true
        rm -rf "$_doc/$_old.sdr" "$_doc/${_old%.sh}.sdr" 2>/dev/null || true
    done
done

if [ -d /mnt/us/documents ]; then
    if [ -f "$VD/entries/VeraDroid-Mini.sh" ]; then
        cp -f "$VD/entries/VeraDroid-Mini.sh" "/mnt/us/documents/VeraDroid-Mini.sh"
    else
        cat > "/mnt/us/documents/VeraDroid-Mini.sh" <<'EOF'
#!/bin/sh
# Name: VeraDroid Mini
# Author: ajie / wenjin.jp
# DontUseFBInk
export VD=/mnt/base-us/veradroid-mini
exec sh /mnt/base-us/veradroid-mini/boot/veradroid.sh >/dev/null 2>&1 </dev/null
EOF
    fi
    chmod 755 "/mnt/us/documents/VeraDroid-Mini.sh" 2>/dev/null || true
fi

if [ -d /mnt/us/extensions ]; then
    mkdir -p /mnt/us/extensions/VeraDroid-Mini 2>/dev/null || true
    if [ -d "$VD/kual/VeraDroid-Mini" ]; then
        cp -rf "$VD/kual/VeraDroid-Mini/." /mnt/us/extensions/VeraDroid-Mini/ 2>/dev/null || true
    fi
    cat > /mnt/us/extensions/VeraDroid-Mini/config.xml 2>/dev/null <<'EOF' || true
<?xml version="1.0" encoding="UTF-8"?>
<extension>
	<information>
		<name>VeraDroid Mini</name>
		<version>0.3.0</version>
		<author>ajie / wenjin.jp</author>
		<id>VeraDroid-Mini</id>
	</information>
	<menus>
		<menu type="json" dynamic="false">menu.json</menu>
	</menus>
</extension>
EOF
    cat > /mnt/us/extensions/VeraDroid-Mini/menu.json 2>/dev/null <<'EOF' || true
{
  "items": [
    {
      "name": "VeraDroid Mini",
      "priority": 1,
      "items": [
        { "name": "Install VeraDroid Mini (Offline)", "priority": 1, "action": "/bin/sh", "params": "/mnt/us/extensions/VeraDroid-Mini/install.sh", "exitmenu": true },
        { "name": "Start VeraDroid Mini", "priority": 2, "action": "/bin/sh", "params": "/mnt/us/extensions/VeraDroid-Mini/start.sh", "exitmenu": true },
        { "name": "Uninstall VeraDroid Mini", "priority": 3, "action": "/bin/sh", "params": "/mnt/us/extensions/VeraDroid-Mini/uninstall.sh", "exitmenu": true }
      ]
    }
  ]
}
EOF
    chmod 755 /mnt/us/extensions/VeraDroid-Mini/*.sh 2>/dev/null || true
fi

# --- 10. Clean up temporary files & unmount system image ---
rm -rf "$STAGE"
[ "$DOWNLOADED" = 1 ] && rm -f "$BUNDLE"
sync 2>/dev/null || true
mini_umount_sys

lipc-set-prop com.lab126.scanner doFullScan 1 >/dev/null 2>&1 || true

if [ "${MINI_NO_AUTOLAUNCH:-0}" = "1" ]; then
    if [ "$UPDATE_MODE" = 1 ]; then
        say "无损更新完成！已保留微信读书与书库数据，请在书架点击「VeraDroid Mini」。" \
            "Update complete (data preserved)! Tap 'VeraDroid Mini' in your library." 32
    else
        say "安装完成！请在书架点击「VeraDroid Mini」。" \
            "Install complete! Tap 'VeraDroid Mini' in your library." 32
    fi
    echo "=== $(date) VeraDroid Mini bootstrap completed (update=$UPDATE_MODE MINI_NO_AUTOLAUNCH=1) ==="
    exit 0
fi

if [ "$UPDATE_MODE" = 1 ]; then
    say "无损更新完成！已保留微信读书与书库数据，3 秒后自动进入 VeraDroid Mini..." \
        "Update complete (data preserved)! Launching VeraDroid Mini in 3s..." 32
else
    say "安装完成！3 秒后自动进入 VeraDroid Mini..." \
        "Install complete! Launching VeraDroid Mini in 3s..." 32
fi
echo "=== $(date) VeraDroid Mini bootstrap completed (update=$UPDATE_MODE); auto-launching ==="
sleep 3
mini_restore_screensaver
trap - EXIT
export VD=/mnt/base-us/veradroid-mini
exec sh /mnt/base-us/veradroid-mini/boot/veradroid.sh >/dev/null 2>&1 </dev/null
