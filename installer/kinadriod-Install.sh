#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Name: kinadriod 一键安装
# Author: kinadriod
# DontUseFBInk
# Standalone 100% offline one-click installer for kinadriod (single /mnt/base-us/kinadriod/ folder).
# Supports legacy (3.0/4.1), k49 (4.9), and pw6 (5.x) Kindle kernels.
set -eu

PATH=/usr/bin:/bin:/usr/sbin:/sbin:$PATH
export PATH

VD=/mnt/base-us/kinadriod
SYS=/mnt/base-us/system/kinadriod
SYSTEM_IMG=$VD/kinadriod-sys.img
W=/dev/shm/kinadriod
KIN_VER=1.2.12
SCRIPT_DIR=$(cd "$(dirname "$0")" 2>/dev/null && pwd || echo /mnt/us/documents)

kin_install_main() {

mkdir -p "$VD/logs" "$VD/state" "$VD/tmp" "$VD/apks" "$VD/fonts" "$VD/screensaver" 2>/dev/null || true
LOG="$VD/logs/install.log"
exec >>"$LOG" 2>&1
echo "=== $(date) kinadriod $KIN_VER standalone install ==="

STAGE=
kin_restore_ss() { lipc-set-prop com.lab126.powerd preventScreenSaver 0 2>/dev/null || true; }
kin_cleanup() {
    [ -n "$STAGE" ] && rm -rf "$STAGE" 2>/dev/null || true
    command -v kin_umount_sys >/dev/null 2>&1 && kin_umount_sys 2>/dev/null || true
    kin_restore_ss
}
lipc-set-prop com.lab126.powerd preventScreenSaver 1 2>/dev/null || true
trap kin_cleanup EXIT

FBINK_BIN=
for _c in "$VD/bin/fbink" "$(command -v fbink 2>/dev/null || true)" /var/local/kmc/bin/fbink /mnt/us/libkh/bin/fbink /mnt/us/koreader/fbink; do
    [ -n "$_c" ] && [ -x "$_c" ] && "$_c" -e >/dev/null 2>&1 && { FBINK_BIN=$_c; break; }
done
FONT_BIN=
for _f in /usr/java/lib/fonts/STHeitiMedium.ttf /usr/java/lib/fonts/STSongMedium.ttf /usr/java/lib/fonts/MYingHeiSMedium.ttf; do
    [ -f "$_f" ] && { FONT_BIN=$_f; break; }
done

say() {
    _msg=$1; _en=${2:-$1}; _px=${3:-28}
    echo "[install] $_msg"
    if [ -n "$FBINK_BIN" ] && [ -x "$FBINK_BIN" ] && [ -n "$FONT_BIN" ]; then
        "$FBINK_BIN" -q -c -t "regular=$FONT_BIN,px=$_px,top=40,left=30,right=30" "$_msg" >/dev/null 2>&1 && return 0
    fi
    if command -v eips >/dev/null 2>&1; then
        eips -c >/dev/null 2>&1 || true
        eips 1 4 "$_en" >/dev/null 2>&1 || true
    fi
}

die() {
    say "kinadriod 安装失败：$1" "kinadriod install failed: ${2:-$1}"
    sleep 8
    exit 1
}

# 1. Detect kernel family
KREL=$(uname -r)
case "$KREL" in
    3.*|4.1.*) FAM=legacy ;;
    4.9.*)     FAM=k49 ;;
    5.*|6.*)   FAM=pw6 ;;
    *)         FAM=k49 ;;
esac
echo "[install] kernel=$KREL family=$FAM"
say "正在准备安装 kinadriod v$KIN_VER ($FAM)..." "Preparing kinadriod v$KIN_VER ($FAM)..."

# 2. Locate offline kinadriod-bundle-$FAM.tar.gz (strict family guard prevents wrong-arch install!)
BUNDLE=
WRONG_BUNDLE=
for _dir in /mnt/base-us /mnt/us "$VD" "$SCRIPT_DIR" /mnt/us/documents /mnt/base-us/documents; do
    [ -d "$_dir" ] || continue
    for _cand in "$_dir"/kinadriod-bundle-"$FAM"*.tar.gz; do
        [ -f "$_cand" ] || continue
        BUNDLE=$_cand
        break 2
    done
    for _cand in "$_dir"/kinadriod-bundle-*.tar.gz; do
        [ -f "$_cand" ] && [ -z "$WRONG_BUNDLE" ] && WRONG_BUNDLE=$_cand
    done
done
if [ -z "$BUNDLE" ] && [ -n "$WRONG_BUNDLE" ]; then
    die "离线包型号不匹配：当前设备需要 $FAM 包，检测到的是 ${WRONG_BUNDLE##*/}，请下载对应 $FAM 版本" "Wrong bundle family: need $FAM, got ${WRONG_BUNDLE##*/}"
fi
[ -n "$BUNDLE" ] && [ -f "$BUNDLE" ] || die "找不到离线安装文件 kinadriod-bundle-$FAM.tar.gz，请确认已完整解压压缩包到 Kindle 根目录" "Missing kinadriod-bundle-$FAM.tar.gz"
echo "[install] bundle=$BUNDLE"

if ! gzip -t "$BUNDLE" >/dev/null 2>&1; then
    die "离线包损坏（gzip 校验失败），请重新下载解压" "Corrupt bundle (gzip check failed)"
fi

# 2b. 4.1.x binder.ko compatibility guard
case "$KREL" in
    4.1.*)
        if [ ! -e /dev/vndbinder ] && ! grep -qw vndbinder /proc/misc 2>/dev/null && ! grep -qw binder /proc/filesystems 2>/dev/null; then
            _kv=$(uname -v)
            _kmod_list=$(tar -tzf "$BUNDLE" 2>/dev/null || true)
            _uv_entries=$(printf '%s\n' "$_kmod_list" | grep "kmod/${KREL}/.*/uname-v\$" || true)
            _kmod_ok=0
            if [ -n "$_uv_entries" ]; then
                _kchk="$VD/tmp/kchk.$$"; rm -rf "$_kchk"; mkdir -p "$_kchk"
                if tar -xzf "$BUNDLE" -C "$_kchk" $_uv_entries 2>/dev/null; then
                    for _uv_ent in $_uv_entries; do
                        _uv_file="$_kchk/$_uv_ent"
                        [ -f "$_uv_file" ] || continue
                        while IFS= read -r _line || [ -n "$_line" ]; do
                            [ "$_line" = "$_kv" ] && { _kmod_ok=1; break; }
                        done < "$_uv_file"
                        [ "$_kmod_ok" = 1 ] && break
                    done
                fi
                rm -rf "$_kchk"
            fi
            [ "$_kmod_ok" = 1 ] || die "当前 4.1 固件内核暂未匹配 binder 模块，已安全退出" "Unsupported 4.1 kernel build"
        fi ;;
esac

# 3. Stop any existing kinadriod or legacy veradroid-mini
[ -f "$VD/boot/stop.sh" ] && VD="$VD" sh "$VD/boot/stop.sh" >/dev/null 2>&1 || true
[ -f /mnt/base-us/veradroid-mini/boot/stop.sh ] && sh /mnt/base-us/veradroid-mini/boot/stop.sh >/dev/null 2>&1 || true
swapoff "$SYS/vdswap.img" 2>/dev/null || true

# 4. Loop mount helpers (3.0 ext3 user_xattr vs 4.1+/4.9+/5.x ext4)
LOOPOPT_TURBO=rw,noatime,nodiratime,barrier=0,commit=60
LOOPOPT=rw,noatime,nodiratime
LOOPOPT_BASE=rw,noatime
case "$KREL" in
    3.*)
        FS_TYPE=ext3
        LOOPOPT_TURBO=rw,noatime,nodiratime,barrier=0,commit=60,user_xattr
        LOOPOPT=rw,noatime,nodiratime,user_xattr
        LOOPOPT_BASE=rw,noatime,user_xattr ;;
    *)
        FS_TYPE=ext4 ;;
esac

kin_img_loops() {
    for _b in /sys/block/loop*/loop/backing_file; do
        case "$(cat "$_b" 2>/dev/null || true)" in
            *kinadriod-sys.img|*veradroid-mini-sys.img) _d=${_b%/loop/backing_file}; echo "${_d##*/}" ;;
        esac
    done
}
kin_loop_dev() { _n=${1#loop}; [ -b "/dev/loop$_n" ] && echo "/dev/loop$_n" || echo "/dev/loop/$_n"; }
kin_umount_sys() {
    grep -q " $SYS " /proc/mounts 2>/dev/null && { umount "$SYS" 2>/dev/null || umount -l "$SYS" 2>/dev/null || true; }
    for _l in $(kin_img_loops); do losetup -d "$(kin_loop_dev "$_l")" 2>/dev/null || true; done
}
kin_mount_sys() {
    mkdir -p "$SYS" 2>/dev/null || true
    grep -q " $SYS " /proc/mounts 2>/dev/null && return 0
    for _o in "loop,$LOOPOPT_TURBO" "loop,$LOOPOPT" "loop,$LOOPOPT_BASE" "loop"; do
        mount -t "$FS_TYPE" -o "$_o" "$SYSTEM_IMG" "$SYS" 2>/dev/null && return 0
    done
    for _dev in /dev/loop/[0-9]* /dev/loop[0-9]*; do
        [ -b "$_dev" ] || continue
        losetup "$_dev" >/dev/null 2>&1 && continue
        losetup "$_dev" "$SYSTEM_IMG" 2>/dev/null || continue
        for _o in "$LOOPOPT_TURBO" "$LOOPOPT" "$LOOPOPT_BASE" ""; do
            if [ -n "$_o" ]; then mount -t "$FS_TYPE" -o "$_o" "$_dev" "$SYS" 2>/dev/null && return 0
            else mount -t "$FS_TYPE" "$_dev" "$SYS" 2>/dev/null && return 0; fi
        done
        losetup -d "$_dev" 2>/dev/null || true
    done
    return 1
}

# 5. Create or reuse system image inside /mnt/base-us/kinadriod/kinadriod-sys.img
UPDATE_MODE=0
_free_kb=$(df -Pk /mnt/base-us 2>/dev/null | awk 'NR==2{print $4; exit}')
[ -n "$_free_kb" ] || _free_kb=$(df -k /mnt/base-us 2>/dev/null | awk 'NR==2{print $4; exit}')
_free_mb=$(( ${_free_kb:-0} / 1024 ))
if [ "$_free_mb" -ge 3000 ]; then
    KIN_IMG_MB=1780
elif [ "$_free_mb" -ge 2000 ]; then
    KIN_IMG_MB=1460
elif [ "$_free_mb" -ge 1500 ]; then
    KIN_IMG_MB=1152
else
    KIN_IMG_MB=832
fi

if [ ! -f "$SYSTEM_IMG" ] && [ -f /mnt/base-us/veradroid-mini-sys.img ]; then
    mv -f /mnt/base-us/veradroid-mini-sys.img "$SYSTEM_IMG" 2>/dev/null || true
fi

if [ -f "$SYSTEM_IMG" ]; then
    UPDATE_MODE=1
    say "检测到已有系统镜像，正在无损更新 kinadriod（保留已装软件与数据）..." "Updating kinadriod in-place (data preserved)..."
else
    _need_mb=$((KIN_IMG_MB + 260))
    if [ "$_free_mb" -lt "$_need_mb" ]; then
        die "Kindle 剩余空间不足（需要 ${_need_mb} MB，当前剩余 ${_free_mb} MB）" "Not enough free space (need ${_need_mb} MB)"
    fi
    say "正在创建 ${KIN_IMG_MB} MB 系统镜像 0%（约 2–4 分钟，请勿断电）..." "Creating ${KIN_IMG_MB} MB image 0%..."
    rm -f "$SYSTEM_IMG.tmp"
    _nice=""; command -v nice >/dev/null 2>&1 && _nice="nice -n 19"
    _cur=0; _last_pct=0
    while [ "$_cur" -lt "$KIN_IMG_MB" ]; do
        _n=$((KIN_IMG_MB - _cur)); [ "$_n" -le 8 ] || _n=8
        $_nice dd if=/dev/zero of="$SYSTEM_IMG.tmp" bs=1048576 seek="$_cur" count="$_n" conv=notrunc 2>/dev/null \
            || die "创建系统镜像失败" "dd failed"
        sync 2>/dev/null || true
        _cur=$((_cur + _n))
        _pct=$((_cur * 100 / KIN_IMG_MB))
        _bucket=$((_pct / 10 * 10))
        if [ "$_bucket" -gt "$_last_pct" ]; then
            _last_pct=$_bucket
            say "正在创建系统镜像 ${_bucket}%（约 2–4 分钟，请勿断电）..." "Creating image ${_bucket}%..."
        fi
        [ $((_cur % 64)) -eq 0 ] && sleep 1 || usleep 80000 2>/dev/null || true
    done
    say "正在格式化系统镜像 ($FS_TYPE)..." "Formatting ($FS_TYPE)..."
    if [ "$FS_TYPE" = ext3 ]; then
        $_nice mkfs.ext3 -F "$SYSTEM_IMG.tmp" >/dev/null 2>&1 || die "格式化 ext3 失败" "mkfs.ext3 failed"
    else
        $_nice mkfs.ext4 -F -O ^metadata_csum "$SYSTEM_IMG.tmp" >/dev/null 2>&1 \
            || $_nice mkfs.ext4 -F "$SYSTEM_IMG.tmp" >/dev/null 2>&1 \
            || die "格式化 ext4 失败" "mkfs.ext4 failed"
    fi
    sync 2>/dev/null || true
    mv -f "$SYSTEM_IMG.tmp" "$SYSTEM_IMG"
fi

kin_umount_sys
kin_mount_sys || die "无法挂载系统镜像 $SYSTEM_IMG" "Failed to mount system image"

# 6. Extract host runtime files into /mnt/base-us/kinadriod/
say "正在安装 kinadriod 宿主组件..." "Installing kinadriod host files..."
_nice=""; command -v nice >/dev/null 2>&1 && _nice="nice -n 19"
STAGE="$VD/tmp/extract.$$"; rm -rf "$STAGE"; mkdir -p "$STAGE"
$_nice tar -xzf "$BUNDLE" -C "$STAGE" --exclude='*rootfs.tar.gz' --exclude='*system.sqsh' \
    || die "解压宿主组件失败" "Failed to extract host files"

SRC="$STAGE"
[ -d "$STAGE/kinadriod" ] && SRC="$STAGE/kinadriod"
[ -d "$STAGE/veradroid-mini" ] && SRC="$STAGE/veradroid-mini"

for _d in boot bin models entries kmod user0 apps kual; do
    if [ -d "$SRC/$_d" ]; then
        rm -rf "$VD/$_d"
        cp -r "$SRC/$_d" "$VD/$_d"
    fi
done
for _f in version build manifest.json kmod.id kmod.sets user0.xml libandroid_runtime.so LICENSE NOTICE THIRD_PARTY.md CONTRIBUTORS.md; do
    [ -f "$SRC/$_f" ] && cp -f "$SRC/$_f" "$VD/$_f"
done
rm -rf "$STAGE"

chmod 755 "$VD/bin/"* "$VD/boot/"*.sh "$VD/entries/"*.sh 2>/dev/null || true
chmod 644 "$VD/boot/lib/"*.sh "$VD/boot/mini-config.conf" 2>/dev/null || true
[ -x "$VD/bin/fbink" ] && "$VD/bin/fbink" -e >/dev/null 2>&1 && FBINK_BIN="$VD/bin/fbink"

# Friendly user drop folders inside single kinadriod/ folder
mkdir -p "$VD/apks" "$VD/fonts" "$VD/screensaver" 2>/dev/null || true
[ -f "$VD/apks/把想要安装的APK放这里.txt" ] || printf '%s\n' "把任意 32 位 ARM 安卓软件安装包（.apk）拖进这个文件夹，下次进入 kinadriod 会自动安装并后台完成加速。" > "$VD/apks/把想要安装的APK放这里.txt" 2>/dev/null || true
[ -f "$VD/fonts/把自定义字体放这里.txt" ] || printf '%s\n' "把静态字重 .ttf / .otf / .ttc 字体放入此文件夹（勿放 VariableFont 可变字体），在控制面板点「字体」即可切换。" > "$VD/fonts/把自定义字体放这里.txt" 2>/dev/null || true
[ -f "$VD/screensaver/把壁纸放这里.txt" ] || printf '%s\n' "把 .png / .jpg 壁纸放入此文件夹。带透明通道（RGBA）的 PNG 锁屏时会自动叠加透出当前阅读页面！" > "$VD/screensaver/把壁纸放这里.txt" 2>/dev/null || true

# 7. Stream native kinadriod rootfs (+ optional SquashFS system.sqsh on k49/pw6) into $SYS (preserving $SYS/data)
SQSH_ENTRY=$(tar -tzf "$BUNDLE" | grep 'system\.sqsh$' | head -n 1 || true)
ROOTFS_ENTRY=$(tar -tzf "$BUNDLE" | grep 'rootfs\.tar\.gz$' | head -n 1 || true)
[ -n "$ROOTFS_ENTRY" ] || die "安装包缺少系统镜像数据" "Bundle missing rootfs"
if [ -n "$SQSH_ENTRY" ] && ! grep -qw squashfs /proc/filesystems 2>/dev/null; then
    die "当前内核不支持 SquashFS，请改用 legacy 离线包" "Kernel lacks SquashFS support"
fi

rm -rf "$SYS/rootfs.old" "$SYS/system.sqsh.new" "$SYS/data/dalvik-cache"/* 2>/dev/null || true
_sys_free_kb=$(df -Pk "$SYS" 2>/dev/null | awk 'NR==2{print $4; exit}' || echo 0)
[ -n "$_sys_free_kb" ] || _sys_free_kb=$(df -k "$SYS" 2>/dev/null | awk 'NR==2{print $4; exit}' || echo 0)
[ "${_sys_free_kb:-0}" -lt 358400 ] && [ -f "$SYS/vdswap.img" ] && rm -f "$SYS/vdswap.img" 2>/dev/null || true

if [ -n "$SQSH_ENTRY" ]; then
    say "正在写入 SquashFS 只读系统镜像（约 30 秒）..." "Writing SquashFS system.sqsh (~30s)..."
    $_nice tar -xOzf "$BUNDLE" "$SQSH_ENTRY" > "$SYS/system.sqsh.new" \
        || die "写入 system.sqsh 失败" "Failed to extract system.sqsh"
    chmod 644 "$SYS/system.sqsh.new" 2>/dev/null || true
    mv -f "$SYS/system.sqsh.new" "$SYS/system.sqsh"
else
    say "正在解压 kinadriod 精简系统（约 1–2 分钟）..." "Extracting kinadriod rootfs (1-2 min)..."
    rm -f "$SYS/system.sqsh" 2>/dev/null || true
fi

rm -rf "$SYS/rootfs.new"; mkdir -p "$SYS/rootfs.new"
$_nice tar -xOzf "$BUNDLE" "$ROOTFS_ENTRY" | $_nice tar -xzf - -C "$SYS/rootfs.new" \
    || die "解压系统镜像失败" "Failed to extract rootfs"

[ -d "$SYS/rootfs" ] && mv "$SYS/rootfs" "$SYS/rootfs.old"
mv "$SYS/rootfs.new" "$SYS/rootfs"
rm -rf "$SYS/rootfs.old"

mkdir -p "$SYS/data/media/0" "$SYS/data/local/tmp" \
    "$SYS/data/misc/profiles/cur/0" "$SYS/data/misc/profiles/ref" \
    "$SYS/data/data" "$SYS/data/app" "$SYS/data/app-lib" "$SYS/data/dalvik-cache" \
    "$SYS/cache" 2>/dev/null || true
chmod 777 "$SYS/data/media" "$SYS/data/media/0" 2>/dev/null || true
chown 1000:1000 "$SYS/data/misc/profiles" "$SYS/data/misc/profiles/cur" "$SYS/data/misc/profiles/cur/0" "$SYS/data/misc/profiles/ref" 2>/dev/null || true
chmod 0771 "$SYS/data/misc/profiles" "$SYS/data/misc/profiles/cur" "$SYS/data/misc/profiles/cur/0" "$SYS/data/misc/profiles/ref" "$SYS/data/data" "$SYS/data/app" 2>/dev/null || true
[ -f "$VD/version" ] && cp -f "$VD/version" "$SYS/version"

# 8. Install clean bookshelf launcher & KUAL extension FIRST, then clean up old/installer scripts safely
if [ -d /mnt/us/documents ] && [ -f "$VD/entries/kinadriod.sh" ]; then
    cp -f "$VD/entries/kinadriod.sh" /mnt/us/documents/kinadriod.sh
    chmod 755 /mnt/us/documents/kinadriod.sh 2>/dev/null || true
fi

if [ -d /mnt/us/extensions ] && [ -d "$VD/kual/kinadriod" ]; then
    rm -rf /mnt/us/extensions/VeraDroid-Mini /mnt/us/extensions/kinadriod 2>/dev/null || true
    mkdir -p /mnt/us/extensions/kinadriod 2>/dev/null || true
    cp -rf "$VD/kual/kinadriod/." /mnt/us/extensions/kinadriod/ 2>/dev/null || true
    chmod 755 /mnt/us/extensions/kinadriod/*.sh 2>/dev/null || true
fi

# Safe to remove old/installer scripts now because kin_install_main() is already parsed in RAM
for _doc in /mnt/us/documents /mnt/base-us/documents; do
    [ -d "$_doc" ] || continue
    for _old in VeraDroid-Mini.sh VeraDroid-Mini-Install.sh VeraDroid-Mini-Uninstall.sh kinadriod-Install.sh kinadriod-Migrate.sh; do
        rm -f "$_doc/$_old" 2>/dev/null || true
        rm -rf "$_doc/$_old.sdr" "$_doc/${_old%.sh}.sdr" 2>/dev/null || true
    done
done

# Free ~150 MB offline bundle tarball now that install succeeded
rm -f "$BUNDLE" 2>/dev/null || true
sync 2>/dev/null || true
kin_umount_sys
lipc-set-prop com.lab126.scanner doFullScan 1 >/dev/null 2>&1 || true

say "kinadriod v$KIN_VER 安装完成！3 秒后自动启动..." "kinadriod v$KIN_VER installed! Launching in 3s..." 30
sleep 3
kin_restore_ss
trap - EXIT
export VD=/mnt/base-us/kinadriod
exec sh /mnt/base-us/kinadriod/boot/veradroid.sh >/dev/null 2>&1 </dev/null
}

kin_install_main "$@"
exit $?
