# SPDX-License-Identifier: GPL-3.0-or-later
# Minimal settings & gesture config for 2-App Ultra-Slim VeraDroid Mini
settings_defaults() {
    MAX_APPS=2
    APP_1=
    APP_2=
    ACTIVE_APP=
    SINGLE_APP=
    DUAL_APP_EXCLUSIVE=1
    PANEL_COMPONENT=com.veradroid.mini/.MiniPanelActivity

    RETURN_MODE=off
    KINDLE_UI=auto
    STOP_PILLOW=1
    LOWMEM=auto
    ZRAM_MB=256
    SWAPFILE_MB=128
    KSM_ENABLE=0
    VDMEMD=0
    VM_SWAPPINESS=100
    VM_MIN_FREE_KB=4096
    PROC_LIMIT=2
    MAX_STARTING_BG=1
    SINGLE_APP_AUDIO=1
    LOGD_DISABLE=0
    SLIM=1
    HIDE_SU=1
    APP_COMPILE=smart
    ANDROID_DNS="223.5.5.5 223.6.6.6"
    DNS_MODE=auto

    # E-Ink display pipeline (KV single-core A9 crisp & fast)
    LCD_DENSITY=300
    KFB_HWC=1
    KFB_Y8=1
    KFB_ONEPAGE=1
    KFB_RGB565=1
    KFB_HZ=15
    KFB_DIM=20
    KFB_FASTIO=2
    KFB_CONTRAST=1.3
    KFB_DITHER=0
    KFB_FLASH=12
    KFB_INVERT=0
    KFB_LIGHTF=0
    KFB_DARKEN=0
    KFB_MODE=1
    KFB_SETTLE=25
    KFB_HOLD=0
    KFB_SMOOTH=1
    KFB_ANIM_MODE=0
    KFB_ANIM_DIR=2
    KFB_ANIM_STEPS=12
    KFB_ANIM_MIN=45
    KFB_ROTATE=0
    KFB_AUTO_ROTATE=0
    KFB_SCROLLDELAY=500
    KFB_SCROLLSTYLE=1
    KFB_SCROLLWFM=0

    # 0ms touch passthrough + minimal gestures (top-edge panel, BL=Kindle, BR=switch app)
    CPU_MAX_KHZ=0
    BOOST_MS=110
    BOOST_KHZ=0
    FAST_DRAG=1
    PASS_PX=12
    SCROLL_PX=20
    KFB_EPD_NICE=-8
    INPUT_RT=5
    KFB_GESTURES=1
    KFB_EDGE_BACK=1
    G_EDGE_BACK=1
    G_BACK_EXCLUDE=com.tencent.weread.eink
    G_EDGE_PANEL=1
    G_TWO_TAP=0
    G_TWO_LONG=0
    G_TWO_BACK=0
    G_TWO_SLIDE=0
    G_EDGE_SENS=1
    G_EDGE_THIRDS=0
    G_TAP=0
    G_TAP_KEY=voldown
    G_WINDOW=0
    G_TL=none
    G_TR=none
    G_BL=kindle
    G_BR=home
    GESTURE_HINT=stuck
    PAGE_KEYS_MAP=volume
    PAGE_KEYS_SWAP=0

    WATCHDOG_S=120
    CACHE_DEDUP=1
    CACHE_DEDUP_S=120
    IDLE_FREEZE_S=0
    SYSTEM_FONT=
    SAVER_MODE=rotate
    SAVER_ONE=
    KFB_SAVER_TRANS=1
    HUD_CORNER=1
    HOME_TITLE=
    HOME_BG=
    HOME_BG_ALPHA=30
    HOME_CARD_RADIUS=10
    HOME_CARD_BORDER=1
    HOME_CARD_ALPHA=100
    HOME_CARDS="recentonly:1:0,motto:1:0,stats:1:0,clock:1:1,apps:0:1,timeonly:0:1"
    HOME_MOTTO=
    LAST_READ_PKG=
}

lowmem_ram() {
    _mt=$(awk '/^MemTotal:/{print $2}' /proc/meminfo 2>/dev/null)
    [ -n "$_mt" ] && [ "$_mt" -le 614400 ]
}

lowmem() {
    case "${LOWMEM:-auto}" in on|1) return 0 ;; off|0) return 1 ;; esac
    lowmem_ram
}

fb_short_side() {
    awk -F'[:x p]' '/^U:/ { w=$2; h=$3; if (w+0 > 0) { print (w < h ? w : h); exit } }' /sys/class/graphics/fb0/modes 2>/dev/null
}

model_sub() {
    [ -s "$VD/submodel" ] && { tr -cd 'a-z0-9' < "$VD/submodel"; return 0; }
    [ -n "$W" ] && [ -s "$W/submodel" ] && { cat "$W/submodel"; return 0; }
    _ms=
    case "$(uname -r)" in
        3.*)
            case "$(cut -c1-3 /proc/board_id 2>/dev/null)" in
                01A|01B|025|026|047|048) _ms=kv ;;
                027|02A|02E|02F) _ms=pw2 ;;
                051|052|053|054|055|056) _ms=kt2 ;;
                067|068|13G) _ms=pw3 ;;
                078|079|07F) _ms=oa1 ;;
            esac
            if [ -z "$_ms" ] && grep -q 'Name="fsr_keypad"' /proc/bus/input/devices 2>/dev/null; then
                _ms=kv
            fi ;;
        4.1.*)
            case "$(cut -c1-3 /proc/board_id 2>/dev/null)" in
                0G1|0G2|0G4|0G5|0G6|0G7|0KB|0KC|0KD|0KE|0KF|0KG|0LK|0LL) _ms=oa2 ;;
                0PP|0T1|0T2|0T3|0T4|0T5|0T6|0T7|0TJ|0TK|0TL|0TM|0TN|102|103|16Q|16R|16S|16T|16U|16V) _ms=pw4 ;;
                10L|0WF|0WG|0WH|0WJ|0VB) _ms=kt4 ;;
                11L|0WQ|0WP|0WN|0WM|0WL) _ms=ko3 ;;
            esac ;;
        4.9.*|5.*|6.*)
            _dt=$(tr '\0' ' ' < /proc/device-tree/compatible 2>/dev/null || true)
            case "$_dt" in
                *seabreeze*) _ms=cs ;;
                *sangria*) _ms=pw6 ;;
                *calvados*|*cs8*) _ms=ksc ;;
                *malbec*) _ms=pw5 ;;
                *rossini*) _ms=kt6 ;;
                *cava*) _ms=kt5 ;;
                *barolo*) _ms=ks ;;
                *pisco*) _ms=ks2 ;;
            esac
            _sn3=$(cut -c4-6 /proc/usid 2>/dev/null || true)
            [ -n "$_sn3" ] || _sn3=$(idme -g serial 2>/dev/null | cut -c4-6 || true)
            case "$_sn3" in
                6HQ|6HR|6HN|6HP|5W6|5W5|56T|56S|56U|56V) _ms=kt7 ;;
                33W|33X) _ms=pw6 ;;
                5R0|5R1|5R2|5R3|5R4|5R5|65N|65P|65Q) _ms=pw7 ;;
                4PG|4PE|4PL|4F8|4FA|454) _ms=ks3 ;;
                4VX|4PF|4PH|4F9|4FB|46P) _ms=ksc ;;
            esac
            _res=$(cat /sys/class/graphics/fb0/virtual_size 2>/dev/null || true)
            if [ -z "$_ms" ] && [ "${_res%%,*}" = 1272 ]; then
                if [ "$(cat /sys/class/graphics/fb0/bits_per_pixel 2>/dev/null)" = 32 ] || grep -q '^cfa ' /proc/modules 2>/dev/null; then
                    _ms=cs
                else
                    _ms=pw6
                fi
            fi
            if [ -z "$_ms" ]; then
                case "$(uname -r)" in
                    5.*|6.*)
                        case "$_res" in
                            1264,*|1272,*)
                                if [ "$(cat /sys/class/graphics/fb0/bits_per_pixel 2>/dev/null)" = 32 ]; then _ms=cs; else _ms=pw6; fi ;;
                            1072,*|1088,*) _ms=kt7 ;;
                        esac ;;
                esac
            fi ;;
    esac
    [ -n "$_ms" ] && [ -n "$W" ] && [ -d "$W" ] && echo "$_ms" > "$W/submodel" 2>/dev/null
    echo "$_ms"
}

kindle_ui_mode() {
    case "${KINDLE_UI:-stop}" in
        keep|normal|pause) echo keep ;;
        freeze) echo freeze ;;
        stop|nofw) echo stop ;;
        *) lowmem && echo stop || echo freeze ;;
    esac
}

single_app_active() {
    _sa=${ACTIVE_APP:-${APP_1:-$SINGLE_APP}}
    case "$_sa" in
        ''|none|default) return 1 ;;
        [A-Za-z]*) case "$_sa" in *[!A-Za-z0-9_.]*) return 1 ;; esac; return 0 ;;
        *) return 1 ;;
    esac
}

smooth_apply() {
    case "$(uname -r 2>/dev/null)" in
        4.9.*|5.*|6.*)
            # Mainline pw6/k49/Colorsoft smooth presets:
            # 1 (极速): single-pass crisp REAGL/GL16 on page turns (NO pale DU -> forced flash double-pass!),
            #           12ms ultra-low settle, fast A2/DU ONLY while scrolling, stretched GCN=24 anti-ghosting.
            # 2 (清晰): balanced 40ms settle + 240ms clean + GCN=18.
            case "$KFB_SMOOTH" in
                1) KFB_PACE=1; KFB_HOLD=0;  KFB_CLEAN=0;   KFB_REAGL_MIN=10; KFB_MODE=0; KFB_SETTLE=12; KFB_SCROLLWFM=1; KFB_SCROLLDU=160; KFB_SCROLLDELAY=200; KFB_IMG=0;  [ "${KFB_GCN:-0}" = 0 ] && [ "${KFB_FLASH:-8}" != 0 ] && KFB_GCN=24 ;;
                2) KFB_PACE=1; KFB_HOLD=0;  KFB_CLEAN=240; KFB_REAGL_MIN=22; KFB_MODE=0; KFB_SETTLE=40; KFB_SCROLLWFM=0; KFB_SCROLLDU=240; KFB_SCROLLDELAY=240; KFB_IMG=0;  [ "${KFB_GCN:-0}" = 0 ] && [ "${KFB_FLASH:-8}" != 0 ] && KFB_GCN=18 ;;
                3) KFB_PACE=0; KFB_HOLD=35; KFB_CLEAN=0;   KFB_REAGL_MIN=20; KFB_MODE=1; KFB_SETTLE=50; KFB_SCROLLWFM=0; KFB_SCROLLDU=0;   KFB_SCROLLDELAY=240; KFB_IMG=25 ;;
                4) KFB_PACE=1; KFB_HOLD=0;  KFB_CLEAN=0;   KFB_REAGL_MIN=15; KFB_MODE=0; KFB_SETTLE=10; KFB_SCROLLWFM=1; KFB_SCROLLDU=120; KFB_SCROLLDELAY=180; KFB_IMG=0;  [ "${KFB_GCN:-0}" = 0 ] && [ "${KFB_FLASH:-8}" != 0 ] && KFB_GCN=28 ;;
                *) KFB_SMOOTH=0 ;;
            esac ;;
        *)
            # Legacy 3.x/4.1 (KV/KPW2/KPW3/KT2/KOA1):
            # 1 (极速): single-pass crisp GL16 (MODE=1, zero pale DU -> delayed flash), 8ms settle,
            #           fast A2 ONLY while scrolling (SCROLLWFM=1), relaxed FLASH=20.
            case "$KFB_SMOOTH" in
                1) KFB_MODE=1; KFB_HOLD=0;  KFB_SETTLE=8;  KFB_SCROLLWFM=1; KFB_SCROLLDELAY=220; KFB_FLASH=20 ;;
                2) KFB_MODE=1; KFB_HOLD=0;  KFB_SETTLE=25; KFB_SCROLLWFM=0 ;;
                3) KFB_MODE=1; KFB_HOLD=0;  KFB_SETTLE=30; KFB_SCROLLWFM=0 ;;
                4) KFB_MODE=1; KFB_HOLD=0;  KFB_SETTLE=10; KFB_SCROLLWFM=1; KFB_SCROLLDELAY=200; KFB_FLASH=24 ;;
                *) KFB_SMOOTH=0 ;;
            esac ;;
    esac
}

settings_load() {
    settings_defaults
    [ -f "$VD/boot/mini-config.conf" ] && . "$VD/boot/mini-config.conf"
    MODEL_SUB=$(model_sub)
    case "$(uname -r 2>/dev/null)" in
        3.*|4.1.*)
            [ -f "$VD/models/old-base.conf" ] && . "$VD/models/old-base.conf" ;;
        4.9.*|5.*|6.*)
            # Modern k49/pw6/Colorsoft: double-buffered (ONEPAGE=0) for tear-free 32bpp CFA, 60Hz zero-idle-wakeup VSync,
            # full 2.0GHz burst (CPU_MAX_KHZ=0 + BOOST_MS=250 -> race-to-idle), 512MB total zram via zram_extra,
            # EPDC --pwrdown 1000 for idle screen power saving, FASTIO=2, SCROLLDELAY=240, PROC_LIMIT=4, KINDLE_UI=stop.
            ZRAM_MB=512
            KFB_ONEPAGE=0
            KFB_HZ=60
            KFB_FLASH=8
            KFB_DITHER=3
            KFB_FASTIO=2
            KFB_SCROLLDELAY=240
            KFB_PWRDOWN=1000
            PROC_LIMIT=4
            CPU_MAX_KHZ=0
            BOOST_MS=250
            IDLE_FREEZE_S=12
            KINDLE_UI=stop ;;
    esac
    [ -n "$MODEL_SUB" ] && [ -f "$VD/models/$MODEL_SUB.conf" ] && . "$VD/models/$MODEL_SUB.conf"
    [ -f "$SYS/settings.conf" ] && . "$SYS/settings.conf"
    # Keep SINGLE_APP synchronized with ACTIVE_APP (or APP_1) for MiniStub compatibility
    [ -z "$ACTIVE_APP" ] && ACTIVE_APP=${APP_1:-$SINGLE_APP}
    [ -z "$SINGLE_APP" ] && SINGLE_APP=$ACTIVE_APP
    if [ "${KFB_COLOR:-0}" = 1 ]; then KFB_Y8=0; KFB_RGB565=0; fi
    smooth_apply
    [ "$(kindle_ui_mode)" = stop ] && RETURN_MODE=off
}

settings_publish() {
    [ -d "$X" ] || return 0
    _vd_uniq _spu
    _spt="$X/settings.tmp.$_spu"
    _sa=${ACTIVE_APP:-${APP_1:-$SINGLE_APP}}
    {
        for _k in KFB_CONTRAST KFB_DITHER KFB_FLASH KFB_INVERT KFB_LIGHTF KFB_DARKEN KFB_COLOR \
                  KFB_MODE KFB_SETTLE KFB_HOLD KFB_SMOOTH KFB_HWC KFB_HZ KFB_DIM \
                  KFB_ANIM_MODE KFB_GESTURES KFB_ROTATE KFB_AUTO_ROTATE \
                  RETURN_MODE KINDLE_UI APP_1 APP_2 ACTIVE_APP DUAL_APP_EXCLUSIVE MAX_APPS \
                  SINGLE_APP_AUDIO SWAPFILE_MB DNS_MODE G_BL G_BR G_EDGE_PANEL \
                  BOOST_MS PAGE_KEYS_MAP PAGE_KEYS_SWAP SAVER_MODE KFB_SAVER_TRANS HUD_CORNER; do
            eval "echo $_k=\$$_k"
        done
        echo "SINGLE_APP=$_sa"
        echo "SYSTEM_FONT=${SYSTEM_FONT:-}"
        echo "SYSTEM_FONT_LIVE=$(cat "$W/sysfont/android" 2>/dev/null)"
        echo "SAVER_ONE=${SAVER_ONE:-}"
        echo "HOME_TITLE=${HOME_TITLE:-}"
        echo "HOME_BG=${HOME_BG:-}"
        echo "HOME_BG_ALPHA=${HOME_BG_ALPHA:-30}"
        echo "HOME_CARD_RADIUS=${HOME_CARD_RADIUS:-10}"
        echo "HOME_CARD_BORDER=${HOME_CARD_BORDER:-1}"
        echo "HOME_CARD_ALPHA=${HOME_CARD_ALPHA:-100}"
        echo "HOME_CARDS=${HOME_CARDS:-recentonly:1:0,motto:1:0,stats:1:0,clock:1:1,apps:0:1,timeonly:0:1}"
        echo "HOME_MOTTO=${HOME_MOTTO:-}"
        echo "LAST_READ_PKG=${LAST_READ_PKG:-}"
        echo "PAGE_KEYS_HW=$([ -n "${PAGE_KEYS:-}" ] && echo 1 || echo 0)"
        echo "ACCEL_HW=0"
    } > "$_spt" && mv -f "$_spt" "$X/settings" || rm -f "$_spt"
}

epd_scroll_lines() {
    case "${KFB_SCROLLWFM:-0}" in 1|a2) _sw=1 ;; *) _sw=0 ;; esac
    printf 'SCROLLDELAY %s\nSCROLLSTYLE %s\nSCROLLWFM %s\nMONO 0\nMAXDEFER 1200\nFLIPINPUT 2000\n' \
        "${KFB_SCROLLDELAY:-500}" "${KFB_SCROLLSTYLE:-1}" "$_sw"
}

epd_send_scroll() {
    [ -p "$X/epd.fifo" ] && alive "$W/epd.pid" || return 0
    vd_timeout 3 sh -c 'printf "%s\n" "$1" > "$2"' sh "$(epd_scroll_lines)" "$X/epd.fifo"
}

gestures_write() {
    _vd_uniq _gwu
    _gwt="$W/gestures.tmp.$_gwu"
    _cs=
    for _c in TL:tl TR:tr BL:bl BR:br; do
        _ck=${_c%%:*}; eval "_ca=\${G_${_ck}:-none}"
        [ "$_ca" = none ] || _cs="$_cs${_cs:+,}${_c#*:}"
    done
    _pp=${PASS_PX:-12}; [ "${FAST_DRAG:-1}" = 0 ] && _pp=0
    {
        echo "G_EDGE_BACK=${G_EDGE_BACK:-1}"
        echo "G_EDGE_PANEL=${G_EDGE_PANEL:-1}"
        echo "G_TWO_TAP=${G_TWO_TAP:-0}"
        echo "G_TWO_LONG=${G_TWO_LONG:-0}"
        echo "G_TWO_BACK=${G_TWO_BACK:-0}"
        echo "G_TWO_SLIDE=${G_TWO_SLIDE:-0}"
        echo "G_EDGE_SENS=${G_EDGE_SENS:-1}"
        echo "G_BACK_EXCLUDE=${G_BACK_EXCLUDE:-com.tencent.weread.eink}"
        echo "G_TAP=0"
        echo "G_TAP_KEY=voldown"
        echo "G_EDGE_THIRDS=0"
        echo "PT_MAP=${PAGE_KEYS_MAP:-volume}"
        echo "PT_SWAP=${PAGE_KEYS_SWAP:-0}"
        echo "BOOST_MS=${BOOST_MS:-140}"
        echo "BOOST_KHZ=${BOOST_KHZ:-0}"
        echo "SCROLL_PX=${SCROLL_PX:-20}"
        echo "PASS_PX=$_pp"
        echo "FAST_DRAG=${FAST_DRAG:-1}"
        echo "G_CORNERS=${_cs:-bl,br}"
        echo "ROTATE=$(rot_deg)"
        echo "AUTO_ROTATE=0"
    } > "$_gwt" && mv -f "$_gwt" "$W/gestures" || rm -f "$_gwt"
}

settings_apply() {
    _vd_uniq _sau
    _sf=$W/settings.apply.$_sau
    mv -f "$X/home/settings.new" "$_sf" 2>/dev/null || mv -f "$X/ctl/settings.new" "$_sf" 2>/dev/null || return 0
    if [ -s "$_sf" ]; then
        while IFS='=' read -r _k _v; do
            case "$_k" in
                KFB_CONTRAST|KFB_DITHER|KFB_FLASH|KFB_INVERT|KFB_MODE|KFB_SETTLE|KFB_HOLD|KFB_SMOOTH|\
                KFB_ANIM_MODE|KFB_ANIM_DIR|KFB_ANIM_STEPS|KFB_ANIM_MIN|\
                KFB_ROTATE|KFB_HZ|KFB_FASTIO|SINGLE_APP|APP_1|APP_2|ACTIVE_APP|DUAL_APP_EXCLUSIVE|\
                SINGLE_APP_AUDIO|PAGE_KEYS_MAP|PAGE_KEYS_SWAP|G_BL|G_BR|G_EDGE_BACK|BOOST_MS|\
                SAVER_MODE|KFB_SAVER_TRANS|HUD_CORNER)
                    case "$_v" in *[!0-9A-Za-z._-]*) continue ;; esac
                    if [ -z "$_v" ] || [ "$_v" = default ]; then
                        vd_conf_set "$SYS/settings.conf" "$_k"
                    else
                        vd_conf_set "$SYS/settings.conf" "$_k" "$_v"
                    fi ;;
                SYSTEM_FONT)
                    case "$_v" in
                        ''|default|none)
                            vd_conf_set "$SYS/settings.conf" SYSTEM_FONT
                            rm -f "$SYS/sysfont.bad" "$SYS/sysfont.try" ;;
                        auto)
                            vd_conf_set "$SYS/settings.conf" SYSTEM_FONT auto
                            rm -f "$SYS/sysfont.bad" "$SYS/sysfont.try" ;;
                        *[\'\"\$\`\\]*) ;;
                        *)
                            if type sysfont_host >/dev/null 2>&1 && sysfont_host "$_v" >/dev/null 2>&1; then
                                vd_conf_set "$SYS/settings.conf" SYSTEM_FONT "'$_v'"
                                rm -f "$SYS/sysfont.bad" "$SYS/sysfont.try"
                            fi ;;
                    esac ;;
                SAVER_ONE)
                    case "$_v" in
                        ''|default|none)
                            vd_conf_set "$SYS/settings.conf" SAVER_ONE ;;
                        *[\'\"\$\`\\\/]*) ;;
                        *)
                            vd_conf_set "$SYS/settings.conf" SAVER_ONE "'$_v'" ;;
                    esac ;;
                HOME_TITLE)
                    case "$_v" in
                        ''|default|none|kinadriod)
                            vd_conf_set "$SYS/settings.conf" HOME_TITLE ;;
                        *[\'\"\$\`\\]*) ;;
                        *)
                            [ "${#_v}" -le 64 ] && vd_conf_set "$SYS/settings.conf" HOME_TITLE "'$_v'" ;;
                    esac ;;
                HOME_BG)
                    case "$_v" in
                        ''|default|none)
                            vd_conf_set "$SYS/settings.conf" HOME_BG ;;
                        *[\'\"\$\`\\\/]*) ;;
                        *)
                            vd_conf_set "$SYS/settings.conf" HOME_BG "'$_v'" ;;
                    esac ;;
                HOME_BG_ALPHA|HOME_CARD_RADIUS|HOME_CARD_BORDER|HOME_CARD_ALPHA)
                    case "$_v" in ''|*[!0-9]*) continue ;; esac
                    vd_conf_set "$SYS/settings.conf" "$_k" "$_v" ;;
                HOME_CARDS)
                    case "$_v" in
                        ''|default)
                            vd_conf_set "$SYS/settings.conf" HOME_CARDS ;;
                        *[!A-Za-z0-9_:,]*) ;;
                        *)
                            [ "${#_v}" -le 128 ] && vd_conf_set "$SYS/settings.conf" HOME_CARDS "'$_v'" ;;
                    esac ;;
                HOME_MOTTO)
                    case "$_v" in
                        ''|default|none)
                            vd_conf_set "$SYS/settings.conf" HOME_MOTTO ;;
                        *[\'\"\$\`\\]*) ;;
                        *)
                            [ "${#_v}" -le 160 ] && vd_conf_set "$SYS/settings.conf" HOME_MOTTO "'$_v'" ;;
                    esac ;;
                LAST_READ_PKG)
                    case "$_v" in ''|*[!A-Za-z0-9_.]*) continue ;; esac
                    vd_conf_set "$SYS/settings.conf" LAST_READ_PKG "$_v" ;;
            esac
        done < "$_sf"
    fi
    rm -f "$_sf"
    _pk_before=$PAGE_KEYS_MAP
    _pks_before=${PAGE_KEYS_SWAP:-0}
    settings_load
    settings_publish
    if [ "$KFB_GESTURES" = 0 ]; then touch "$W/nogestures"; else rm -f "$W/nogestures"; fi
    gestures_write
    if [ "$PAGE_KEYS_MAP" != "$_pk_before" ] || [ "${PAGE_KEYS_SWAP:-0}" != "$_pks_before" ]; then
        type page_keys_apply >/dev/null 2>&1 && page_keys_apply
    fi
    epd_send SET "$KFB_CONTRAST" "$KFB_DITHER" "$KFB_FLASH" "$KFB_INVERT" "$KFB_MODE" "$KFB_SETTLE" "${KFB_LIGHTF:-0}" "${KFB_DARKEN:-0}"
    epd_send HOLD "${KFB_HOLD:-70}"
    epd_send ANIM "${KFB_ANIM_MODE:-0}" "${KFB_ANIM_DIR:-2}" "${KFB_ANIM_STEPS:-12}" "${KFB_ANIM_MIN:-45}"
    case "$(uname -r 2>/dev/null)" in
        4.9.*|5.*|6.*)
            epd_send PACE "${KFB_PACE:-1}"
            epd_send CLEAN "${KFB_CLEAN:-240}"
            epd_send REAGL "${KFB_REAGL_MIN:-22}"
            epd_send SCROLLDU "${KFB_SCROLLDU:-240}"
            epd_send IMG "${KFB_IMG:-0}"
            epd_send GCN "${KFB_GCN:-18}" ;;
    esac
    epd_send_scroll
    t "settings applied: smooth=$KFB_SMOOTH contrast=$KFB_CONTRAST flash=$KFB_FLASH invert=$KFB_INVERT"
}

dns_apply() {
    [ -f "$W/frozen" ] || [ -f "$W/saver_frozen" ] && return 0
    case "$DNS_MODE" in
        aliyun)  _d1=223.5.5.5; _d2=223.6.6.6 ;;
        tencent) _d1=119.29.29.29; _d2=182.254.116.116 ;;
        google)  _d1=8.8.8.8; _d2=8.8.4.4 ;;
        *)
            if [ -s "$X/hostnet" ]; then
                _d1=$(sed -n 's/^dns=//p' "$X/hostnet" | sed -n 1p)
                _d2=$(sed -n 's/^dns=//p' "$X/hostnet" | sed -n 2p)
            else
                _d1=10.168.77.3; _d2=
            fi ;;
    esac
    [ -n "$_d1" ] || return 0
    _pref=$(vd_in) || return 0
    vd_timeout 10 $_pref /system/bin/ndc resolver setnetdns 100 '' "$_d1" $_d2 >/dev/null 2>&1 || true
}
