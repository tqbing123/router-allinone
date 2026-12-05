#!/bin/sh
# ============================================================================
# 代理插件管理（本地版）
#   保留：OpenClash / PassWall / PassWall2 / MosDNS / daed / HomeProxy
#   已移除：sing-box（独立项）、Nikki、SmartDNS
#   安装优先走 ImmortalWrt 25.12 国内镜像（USTC）apk 源，避开 GitHub
#   Release 直连失败问题；仅 OpenClash / daed 仍由上游脚本安装。
# ============================================================================
set -eu

HTTP_HOST="${HTTP_HOST:-}"
UP_BASE="https://raw.githubusercontent.com/slobys/openclash-auto-installer/main"
ARCH=""
TMP="$(mktemp -d /tmp/proxy-menu.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT
trap 'exit 130' INT

log()  { printf '%s\n' "==> $*"; }
warn() { printf '%s\n' "[WARN] $*" >&2; }
die()  { printf '%s\n' "[ERROR] $*" >&2; exit 1; }

PK=${PK:-}
FEEDS="https://mirrors.ustc.edu.cn/immortalwrt https://downloads.immortalwrt.org"
HP_KEY="/etc/apk/keys/immortalwrt-25.12.pem"
HP_SINGBOX="1.12.25-r1"

detect_arch() {
    [ -n "$ARCH" ] && return 0
    . /etc/openwrt_release
    ARCH="${DISTRIB_ARCH:-}"
    [ -n "$ARCH" ] || die "无法识别架构"
}

# 下载：直连 -> gh-proxy -> ghfast -> wget 兜底
dl() {
    d_url="$1"; d_out="$2"
    rm -f "$d_out"
    for d_p in "" "https://gh-proxy.com/" "https://ghfast.top/"; do
        if command -v curl >/dev/null 2>&1; then
            curl -fsSL --retry 2 --connect-timeout 15 --max-time 120 \
                -o "$d_out" "$d_p$d_url" 2>/dev/null && [ -s "$d_out" ] && return 0
        elif command -v wget >/dev/null 2>&1; then
            wget -q -O "$d_out" "$d_p$d_url" 2>/dev/null && [ -s "$d_out" ] && return 0
        fi
    done
    return 1
}

refresh_luci() {
    rm -rf /tmp/luci-* /tmp/.luci* /var/run/luci-indexcache 2>/dev/null || true
    [ -x /etc/init.d/rpcd ] && /etc/init.d/rpcd restart >/dev/null 2>&1 || true
}

ensure_key() {
    [ -f "$HP_KEY" ] && return 0
    log "导入 ImmortalWrt 官方签名公钥"
    cat > "$HP_KEY" <<'EOF_KEY'
-----BEGIN PUBLIC KEY-----
MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEHWuRPmchzSKwenEyU7Og06A7Fi5s
kJ2yc3B/0+CboE4Gd2DLuJGdq2E7qX8fqyb2+EJgwmBUadshKA0hET7EjA==
-----END PUBLIC KEY-----
EOF_KEY
    chmod 644 "$HP_KEY"
}

# apk 从镜像源安装：apk_feed_install <包名...>
apk_feed_install() {
    detect_arch; ensure_key
    for f_base in $FEEDS; do
        f_luci="$f_base/releases/packages-25.12/$ARCH/luci/packages.adb"
        f_pkgs="$f_base/releases/packages-25.12/$ARCH/packages/packages.adb"
        log "使用源: $f_base"
        if apk update -X "$f_luci" -X "$f_pkgs" >/dev/null 2>&1 && \
           apk add --upgrade --cache-max-age 0 -X "$f_luci" -X "$f_pkgs" "$@"; then
            refresh_luci
            return 0
        fi
        warn "该源失败，尝试下一个"
    done
    return 1
}

# ---------------- PassWall ----------------
# 原上游脚本依赖 GitHub Release 下载 xray 等组件，国内常中断导致“装了但不可用”。
# 这里改为从 ImmortalWrt 25.12 源整体安装，依赖由 apk 自动解析。
do_passwall() {
    log "安装 / 更新 PassWall（ImmortalWrt 25.12 源）"
    apk_feed_install luci-app-passwall luci-i18n-passwall-zh-cn || die "PassWall 安装失败"
    if ! command -v xray >/dev/null 2>&1; then
        log "补装 xray-core（PassWall 运行必需）"
        apk_feed_install xray-core || warn "xray-core 安装失败，PassWall 可能无法启动"
    fi
    if [ -x /etc/init.d/passwall ]; then
        /etc/init.d/passwall enable >/dev/null 2>&1 || true
        /etc/init.d/passwall restart >/dev/null 2>&1 || true
    fi
    if apk info -e luci-app-passwall >/dev/null 2>&1; then
        log "PassWall 已安装完成，入口：服务 -> PassWall"
    else
        die "PassWall 未安装成功"
    fi
}

do_passwall2() {
    log "安装 / 更新 PassWall2（ImmortalWrt 25.12 源）"
    apk_feed_install luci-app-passwall2 luci-i18n-passwall2-zh-cn || die "PassWall2 安装失败"
    command -v xray >/dev/null 2>&1 || apk_feed_install xray-core || true
    [ -x /etc/init.d/passwall2 ] && /etc/init.d/passwall2 restart >/dev/null 2>&1 || true
    log "PassWall2 处理完成"
}

# ---------------- MosDNS ----------------
do_mosdns() {
    log "安装 / 更新 MosDNS（ImmortalWrt 25.12 源）"
    apk_feed_install luci-app-mosdns luci-i18n-mosdns-zh-cn mosdns || die "MosDNS 安装失败"
    [ -x /etc/init.d/mosdns ] && /etc/init.d/mosdns restart >/dev/null 2>&1 || true
    log "MosDNS 处理完成"
}

# ---------------- HomeProxy ----------------
do_homeproxy() {
    log "安装 / 更新 HomeProxy（兼容 sing-box $HP_SINGBOX）"
    apk_feed_install luci-app-homeproxy luci-i18n-homeproxy-zh-cn \
        "sing-box=$HP_SINGBOX" || die "HomeProxy 安装失败"
    [ -x /etc/init.d/homeproxy ] && /etc/init.d/homeproxy restart >/dev/null 2>&1 || true
    log "HomeProxy 处理完成"
}

# ---------------- 走上游脚本的项 ----------------
do_upstream() {
    us_name="$1"; shift || true
    us_script="$TMP/$us_name.sh"
    log "获取上游脚本 $us_name.sh"
    dl "$UP_BASE/$us_name.sh" "$us_script" || die "脚本下载失败: $us_name.sh"
    sh "$us_script" "$@"
}

do_openclash() { do_upstream install; }
do_daed()      { do_upstream daed; }

# ---------------- 菜单 ----------------
show_menu() {
    cat <<'EOF_MENU'
======= 代理插件管理（sing-box/Nikki/SmartDNS 已移除）=======
1. 安装 / 更新 OpenClash
2. 安装 / 更新 PassWall
3. 安装 / 更新 PassWall2
4. 安装 / 更新 MosDNS
5. 安装 / 更新 daed
6. 安装 / 更新 HomeProxy（sing-box 内核）
0. 退出
============================================================
EOF_MENU
}

read_tty() {
    if [ -r /dev/tty ]; then read -r "$1" </dev/tty
    else die "当前环境不可交互"; fi
}

run_action() {
    case "$1" in
        1|openclash) do_openclash ;;
        2|passwall)  do_passwall ;;
        3|passwall2) do_passwall2 ;;
        4|mosdns)    do_mosdns ;;
        5|daed)      do_daed ;;
        6|homeproxy) do_homeproxy ;;
        0|q|Q) log "已退出"; exit 0 ;;
        *) warn "无效选项" ;;
    esac
}

main() {
    NEED=0
    command -v curl >/dev/null 2>&1 || command -v wget >/dev/null 2>&1 || NEED=1
    [ "$NEED" = 0 ] || die "缺少 curl / wget"
    case "${1:-}" in
        --openclash) run_action openclash; exit 0 ;;
        --passwall)  run_action passwall;  exit 0 ;;
        --passwall2) run_action passwall2; exit 0 ;;
        --mosdns)    run_action mosdns;    exit 0 ;;
        --daed)      run_action daed;      exit 0 ;;
        --homeproxy) run_action homeproxy; exit 0 ;;
        -h|--help)   show_menu; exit 0 ;;
    esac
    while true; do
        show_menu
        printf '请输入选项 [0-6]: ' >/dev/tty
        read_tty ch
        run_action "$ch"
        printf '\n按回车键返回菜单...' >/dev/tty
        read_tty _d
        printf '\n'
    done
}

main "$@"
