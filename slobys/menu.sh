#!/bin/sh
set -eu

REPO="slobys/openclash-auto-installer"
BRANCH="main"
DEFAULT_BASE_URL="https://raw.githubusercontent.com/$REPO/$BRANCH"
BASE_URL="${OPENCLASH_AUTO_BASE_URL:-$DEFAULT_BASE_URL}"
RESOLVED_BASE_URL=""
TMP_ROOT=""
TMP_SCRIPT=""
NONINTERACTIVE_ACTION=""

cleanup() {
    [ -z "$TMP_ROOT" ] || rm -rf "$TMP_ROOT"
}

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

log() {
    printf '%s\n' "==> $*"
}

warn() {
    printf '%s\n' "[WARN] $*" >&2
}

die() {
    printf '%s\n' "[ERROR] $*" >&2
    exit 1
}

need_cmd() {
    command -v "$1" >/dev/null 2>&1 || die "缺少命令: $1"
}

need_downloader() {
    command -v curl >/dev/null 2>&1 && return 0
    command -v wget >/dev/null 2>&1 && return 0
    die "缺少 curl 或 wget，无法下载脚本"
}

download_file() {
    URL="$1"
    OUT="$2"

    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --retry 3 --connect-timeout 15 "$URL" -o "$OUT" && return 0
        curl -kfsSL --retry 2 --connect-timeout 15 "$URL" -o "$OUT" && return 0
    fi

    if command -v wget >/dev/null 2>&1; then
        wget -qO "$OUT" "$URL" && return 0
        wget --no-check-certificate -qO "$OUT" "$URL" && return 0
    fi

    return 1
}

usage() {
    cat <<'EOF_USAGE'
用法:
  sh menu.sh
  sh menu.sh --check-all-updates
  sh menu.sh --check-updates
  sh menu.sh --check-update-openclash
  sh menu.sh --check-update-passwall
  sh menu.sh --check-update-passwall2
  sh menu.sh --check-update-mosdns
  sh menu.sh --check-update-daed
  sh menu.sh --check-update-homeproxy
  sh menu.sh --openclash
  sh menu.sh --openclash-check-update
  sh menu.sh --openclash-plugin-only
  sh menu.sh --openclash-core-only
  sh menu.sh --openclash-meta-core
  sh menu.sh --openclash-smart-core
  sh menu.sh --passwall
  sh menu.sh --passwall2
  sh menu.sh --mosdns
  sh menu.sh --daed
  sh menu.sh --homeproxy
  sh menu.sh --uninstall-passwall
  sh menu.sh --uninstall-passwall2
  sh menu.sh --uninstall-mosdns
  sh menu.sh --uninstall-daed
  sh menu.sh --uninstall-openclash
  sh menu.sh --uninstall-homeproxy

说明:
  不带参数时进入交互菜单
  带参数时直接执行对应动作，适合非交互环境
EOF_USAGE
}

parse_args() {
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --openclash) NONINTERACTIVE_ACTION="openclash" ;;
            --check-all-updates) NONINTERACTIVE_ACTION="check-all-updates" ;;
            --check-updates) NONINTERACTIVE_ACTION="check-updates" ;;
            --check-update-openclash) NONINTERACTIVE_ACTION="check-update-openclash" ;;
            --check-update-passwall) NONINTERACTIVE_ACTION="check-update-passwall" ;;
            --check-update-passwall2) NONINTERACTIVE_ACTION="check-update-passwall2" ;;
            --check-update-mosdns) NONINTERACTIVE_ACTION="check-update-mosdns" ;;
            --check-update-daed) NONINTERACTIVE_ACTION="check-update-daed" ;;
            --check-update-homeproxy) NONINTERACTIVE_ACTION="check-update-homeproxy" ;;
            --openclash-check-update) NONINTERACTIVE_ACTION="openclash-check-update" ;;
            --openclash-plugin-only) NONINTERACTIVE_ACTION="openclash-plugin-only" ;;
            --openclash-core-only) NONINTERACTIVE_ACTION="openclash-core-only" ;;
            --openclash-meta-core) NONINTERACTIVE_ACTION="openclash-meta-core" ;;
            --openclash-smart-core) NONINTERACTIVE_ACTION="openclash-smart-core" ;;
            --passwall) NONINTERACTIVE_ACTION="passwall" ;;
            --passwall2) NONINTERACTIVE_ACTION="passwall2" ;;
            --mosdns) NONINTERACTIVE_ACTION="mosdns" ;;
            --daed) NONINTERACTIVE_ACTION="daed" ;;
            --homeproxy) NONINTERACTIVE_ACTION="homeproxy" ;;
            --uninstall-passwall) NONINTERACTIVE_ACTION="uninstall-passwall" ;;
            --uninstall-passwall2) NONINTERACTIVE_ACTION="uninstall-passwall2" ;;
            --uninstall-mosdns) NONINTERACTIVE_ACTION="uninstall-mosdns" ;;
            --uninstall-daed) NONINTERACTIVE_ACTION="uninstall-daed" ;;
            --uninstall-openclash) NONINTERACTIVE_ACTION="uninstall-openclash" ;;
            --uninstall-homeproxy) NONINTERACTIVE_ACTION="uninstall-homeproxy" ;;
            -h|--help) usage; exit 0 ;;
            *) die "未知参数: $1" ;;
        esac
        shift
    done
}

resolve_base_url() {
    if [ -n "$RESOLVED_BASE_URL" ]; then
        printf '%s' "$RESOLVED_BASE_URL"
        return 0
    fi

    if [ "${OPENCLASH_AUTO_BASE_URL:-}" != "" ]; then
        RESOLVED_BASE_URL="$BASE_URL"
        printf '%s' "$RESOLVED_BASE_URL"
        return 0
    fi

    COMMIT_JSON="$TMP_ROOT/commit.json"
    rm -f "$COMMIT_JSON"
    LATEST_SHA=""
    if download_file "https://api.github.com/repos/$REPO/commits/$BRANCH" "$COMMIT_JSON"; then
        LATEST_SHA="$(sed -n 's/.*"sha":[[:space:]]*"\([0-9a-f]\{40\}\)".*/\1/p' "$COMMIT_JSON" | head -n1 || true)"
        rm -f "$COMMIT_JSON"
    fi
    if [ -n "$LATEST_SHA" ]; then
        RESOLVED_BASE_URL="https://raw.githubusercontent.com/$REPO/$LATEST_SHA"
    else
        RESOLVED_BASE_URL="$BASE_URL"
    fi

    printf '%s' "$RESOLVED_BASE_URL"
}

download_and_run() {
    SCRIPT_NAME="$1"
    shift || true

    # 优先使用本地智能版本
    if [ -f "scripts/$SCRIPT_NAME" ]; then
        log "使用本地智能版本: scripts/$SCRIPT_NAME"
        sh "scripts/$SCRIPT_NAME" "$@"
        return
    elif [ -f "$SCRIPT_NAME-smart.sh" ]; then
        log "使用本地智能版本: $SCRIPT_NAME-smart.sh"
        sh "$SCRIPT_NAME-smart.sh" "$@"
        return
    fi

    URL="$(resolve_base_url)/$SCRIPT_NAME"

    log "下载脚本: $URL"
    download_file "$URL" "$TMP_SCRIPT" || die "下载脚本失败: $SCRIPT_NAME"
    [ -s "$TMP_SCRIPT" ] || die "下载的脚本为空: $SCRIPT_NAME"
    chmod +x "$TMP_SCRIPT"
    sh "$TMP_SCRIPT" "$@"
}

run_interactive_script() {
    # Keep a failed child action (including download errors) inside the menu.
    if (download_and_run "$@"); then
        return 0
    else
        ACTION_STATUS="$?"
        printf '%s\n' "[ERROR] 操作失败（退出码 $ACTION_STATUS），请保留上方日志；本次未确认完成，可返回菜单重试" >&2
    fi
}

# ---------------- HomeProxy（USTC 镜像优先，官方源兜底，基于 sing-box）--------
# slobys 上游无 homeproxy 子脚本，这里内联实现：走临时 apk 源，不污染系统源；
# 固定与 HomeProxy 兼容的 sing-box 1.12.25-r1。
HP_ARCH=""
HP_KEY="/etc/apk/keys/immortalwrt-25.12.pem"
HP_BASE_URLS="https://mirrors.ustc.edu.cn/immortalwrt https://downloads.immortalwrt.org"
HP_SINGBOX_VERSION="1.12.25-r1"
detect_hp_arch() {
    if [ -z "$HP_ARCH" ]; then
        # shellcheck disable=SC1091
        . /etc/openwrt_release
        HP_ARCH="${DISTRIB_ARCH:-}"
        [ -n "$HP_ARCH" ] || die "无法识别系统架构"
    fi
}

hp_set_feed_vars() {
    hp_base="$1"
    hp_luci="$hp_base/releases/packages-25.12/${HP_ARCH}/luci/packages.adb"
    hp_pkgs="$hp_base/releases/packages-25.12/${HP_ARCH}/packages/packages.adb"
}

# GL.iNet 等第三方固件默认不带 ImmortalWrt 签名公钥，会使官方源报
# UNTRUSTED signature、索引不可用而整体安装失败。这里幂等导入官方公钥，
# 内容与 ImmortalWrt 官方 keyring 逐字节一致。
ensure_hp_key() {
    if [ -f "$HP_KEY" ]; then
        return 0
    fi
    log "导入 ImmortalWrt 官方签名公钥"
    cat > "$HP_KEY" <<'EOF_HP_KEY'
-----BEGIN PUBLIC KEY-----
MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEHWuRPmchzSKwenEyU7Og06A7Fi5s
kJ2yc3B/0+CboE4Gd2DLuJGdq2E7qX8fqyb2+EJgwmBUadshKA0hET7EjA==
-----END PUBLIC KEY-----
EOF_HP_KEY
    chmod 644 "$HP_KEY"
}

refresh_hp_luci() {
    rm -rf /tmp/luci-* /tmp/.luci* /var/run/luci-indexcache 2>/dev/null || true
    if [ -x /etc/init.d/rpcd ]; then
        /etc/init.d/rpcd restart >/dev/null 2>&1 || true
    fi
}

do_homeproxy_install() {
    detect_hp_arch
    ensure_hp_key
    log "安装 / 更新 HomeProxy（兼容 sing-box ${HP_SINGBOX_VERSION}，含简体中文）"

    hp_ok=0
    for hp_base in $HP_BASE_URLS; do
        hp_set_feed_vars "$hp_base"
        log "使用 HomeProxy 源: $hp_base"
        # 先刷新临时源索引（签名通过后才会进缓存），再安装，避免找不到包
        if apk update -X "$hp_luci" -X "$hp_pkgs" \
            && apk add --upgrade --cache-max-age 0 -X "$hp_luci" -X "$hp_pkgs" \
                luci-app-homeproxy luci-i18n-homeproxy-zh-cn \
                "sing-box=${HP_SINGBOX_VERSION}"; then
            hp_ok=1
            break
        fi
        warn "该 HomeProxy 源失败，尝试下一来源"
    done

    [ "$hp_ok" -eq 1 ] || die "所有 HomeProxy 源均失败"
    refresh_hp_luci
    if /etc/init.d/homeproxy enabled; then
        /etc/init.d/homeproxy restart
    fi
    log "HomeProxy 处理完成。"
}

do_homeproxy_uninstall() {
    log "卸载 HomeProxy（保留配置）"
    apk del luci-app-homeproxy luci-i18n-homeproxy-zh-cn
    refresh_hp_luci
    log "HomeProxy 已卸载。"
}

# ---------------- PassWall / PassWall2 / MosDNS（ImmortalWrt 25.12 镜像源）--------
# 上游 passwall.sh / mosdns.sh 从 GitHub Release 拉包，SSL 易中断；
# 这里改为与 HomeProxy 相同的临时 apk 源方式，不污染系统源。
feed_install() {
    fi_pkgs="$1"
    fi_label="$2"
    detect_hp_arch
    ensure_hp_key
    log "安装 / 更新 ${fi_label}（ImmortalWrt 25.12 镜像源）"
    fi_ok=0
    for fi_base in $HP_BASE_URLS; do
        hp_set_feed_vars "$fi_base"
        log "使用 ${fi_label} 源: $fi_base"
        if apk update -X "$hp_luci" -X "$hp_pkgs" \
            && apk add --upgrade --cache-max-age 0 -X "$hp_luci" -X "$hp_pkgs" $fi_pkgs; then
            fi_ok=1
            break
        fi
        warn "该 ${fi_label} 源失败，尝试下一来源"
    done
    [ "$fi_ok" -eq 1 ] || die "所有 ${fi_label} 源均失败"
    refresh_hp_luci
}

do_passwall_install() {
    feed_install "luci-app-passwall luci-i18n-passwall-zh-cn" "PassWall"
    if ! apk info -e xray-core >/dev/null 2>&1; then
        log "补装 xray-core（PassWall 节点内核）"
        apk add --upgrade --cache-max-age 0 -X "$hp_luci" -X "$hp_pkgs" xray-core \
            || warn "xray-core 安装失败，PassWall 可能无法启动节点"
    fi
    [ -x /etc/init.d/passwall ] && /etc/init.d/passwall restart >/dev/null 2>&1 || true
    log "PassWall 处理完成。"
}

do_passwall2_install() {
    feed_install "luci-app-passwall2 luci-i18n-passwall2-zh-cn" "PassWall2"
    [ -x /etc/init.d/passwall2 ] && /etc/init.d/passwall2 restart >/dev/null 2>&1 || true
    log "PassWall2 处理完成。"
}

do_mosdns_install() {
    feed_install "luci-app-mosdns luci-i18n-mosdns-zh-cn mosdns" "MosDNS"
    [ -x /etc/init.d/mosdns ] && /etc/init.d/mosdns restart >/dev/null 2>&1 || true
    log "MosDNS 处理完成。"
}

check_feed_plugin() {
    cf_pkg="$1"
    cf_label="$2"
    detect_hp_arch
    ensure_hp_key
    cf_inst=""
    cf_repo=""
    cf_base_used=""
    for cf_base in $HP_BASE_URLS; do
        hp_set_feed_vars "$cf_base"
        if apk update -X "$hp_luci" -X "$hp_pkgs" >/dev/null 2>&1; then
            cf_info="$(apk policy -X "$hp_luci" -X "$hp_pkgs" "$cf_pkg" 2>/dev/null | awk '
                /^[[:space:]]+[0-9A-Za-z].*:[[:space:]]*$/ { v=$1; sub(/:$/,"",v) }
                /lib\/apk\/db\/installed/ { inst=v }
                /packages\.adb/ { repo=v }
                END { print inst"|"repo }')"
            cf_base_used="$cf_base"
            break
        fi
    done
    cf_inst="${cf_info%%|*}"
    cf_repo="${cf_info##*|}"
    printf '\n[%s]\n' "$cf_label"
    printf '  使用源: %s\n' "${cf_base_used:-unavailable}"
    printf '  当前版本: %s\n' "${cf_inst:-not installed}"
    printf '  源最新版本: %s\n' "${cf_repo:-unknown}"
    if [ -z "$cf_repo" ]; then
        printf '  状态: 无法获取源版本\n'
    elif [ -z "$cf_inst" ]; then
        printf '  状态: 未安装\n'
    elif [ "$cf_inst" = "$cf_repo" ]; then
        printf '  状态: 已是最新\n'
    else
        printf '  状态: 有新版本可更新（安装菜单对应项）\n'
    fi
}

# ---------------- 检查更新（真实源比对）----------------
# 仅检测不更新；HomeProxy 比对 USTC 镜像，PassWall / PassWall2 / MosDNS 同样走镜像源比对。
check_homeproxy() {
    detect_hp_arch
    ensure_hp_key
    hp_info=""
    hp_used_base=""

    for hp_base in $HP_BASE_URLS; do
        hp_set_feed_vars "$hp_base"
        log "检查 HomeProxy 更新: $hp_base"
        if apk update -X "$hp_luci" -X "$hp_pkgs" >/dev/null 2>&1; then
            hp_info="$(apk policy -X "$hp_luci" -X "$hp_pkgs" luci-app-homeproxy 2>/dev/null | awk '
                /^[[:space:]]+[0-9A-Za-z].*:[[:space:]]*$/ { v=$1; sub(/:$/,"",v) }
                /lib\/apk\/db\/installed/ { inst=v }
                /packages\.adb/ { repo=v }
                END { print inst"|"repo }')"
            hp_used_base="$hp_base"
            break
        fi
    done

    hp_inst="${hp_info%%|*}"
    hp_repo="${hp_info##*|}"
    printf '\n[HomeProxy]\n'
    printf '  使用源: %s\n' "${hp_used_base:-unavailable}"
    printf '  当前版本: %s\n' "${hp_inst:-not installed}"
    printf '  源最新版本: %s\n' "${hp_repo:-unknown}"
    printf '  兼容内核: sing-box %s\n' "$HP_SINGBOX_VERSION"
    if [ -z "$hp_repo" ]; then
        printf '  状态: 无法获取源版本\n'
    elif [ -z "$hp_inst" ]; then
        printf '  状态: 未安装\n'
    elif [ "$hp_inst" = "$hp_repo" ]; then
        printf '  状态: 已是最新\n'
    else
        printf '  状态: 有新版本可更新（安装菜单第 10 项）\n'
    fi
}


# 内联动作的菜单容错（与 run_interactive_script 风格一致）
run_inline() {
    if ("$@"); then
        return 0
    else
        INLINE_STATUS="$?"
        printf '%s\n' "[ERROR] 操作失败（退出码 $INLINE_STATUS），可返回菜单重试" >&2
    fi
}

show_menu() {
    cat <<'EOF_MENU'
================ 代理插件管理菜单 ================
1. 检查插件更新
2. 安装插件
3. 卸载插件
0. 退出
==================================================
EOF_MENU
}

show_install_menu() {
    cat <<'EOF_INSTALL_MENU'
================ 安装插件 ================
1. 安装 / 更新 OpenClash（自动识别 Meta / Smart）
2. 只更新 OpenClash 插件
3. 只安装 OpenClash 核心（自动识别 Meta / Smart）
4. 只安装 OpenClash 普通 Meta 内核
5. 只安装 OpenClash Smart Meta 内核
6. 安装 / 更新 PassWall
7. 安装 / 更新 PassWall2
8. 安装 / 更新 MosDNS
9. 安装 / 更新 daed
10. 安装 / 更新 HomeProxy（sing-box，含中文）
0. 返回上一级
==========================================
EOF_INSTALL_MENU
}

show_uninstall_menu() {
    cat <<'EOF_UNINSTALL_MENU'
================ 卸载插件 ================
1. 卸载 PassWall
2. 卸载 PassWall2
3. 卸载 MosDNS
4. 卸载 OpenClash
5. 卸载 daed
6. 卸载 HomeProxy（保留配置）
0. 返回上一级
==========================================
EOF_UNINSTALL_MENU
}

show_check_update_menu() {
    cat <<'EOF_CHECK_MENU'
================ 检查插件更新 ================
1. 检查所有插件
2. 检查 OpenClash
3. 检查 PassWall
4. 检查 PassWall2
5. 检查 MosDNS
6. 检查 daed
7. 检查 HomeProxy
0. 返回上一级
==============================================
EOF_CHECK_MENU
}

read_from_tty() {
    if [ -r /dev/tty ]; then
        read -r "$1" </dev/tty
    else
        die "当前环境不可交互，请改用非交互参数模式"
    fi
}

run_action() {
    action="$1"
    case "$action" in
        1|check-updates)
            run_check_update_menu
            SKIP_MAIN_PAUSE="1"
            ;;
        check-all-updates)
            download_and_run check-updates.sh
            ;;
        check-update-openclash)
            download_and_run check-updates.sh --openclash
            ;;
        check-update-passwall)
            check_feed_plugin luci-app-passwall "PassWall"
            ;;
        check-update-passwall2)
            check_feed_plugin luci-app-passwall2 "PassWall2"
            ;;
        check-update-mosdns)
            check_feed_plugin luci-app-mosdns "MosDNS"
            ;;
        check-update-daed)
            download_and_run check-updates.sh --daed
            ;;
        check-update-homeproxy)
            check_homeproxy
            ;;
        2|install-plugins)
            run_install_menu
            SKIP_MAIN_PAUSE="1"
            ;;
        3|uninstall-plugins)
            run_uninstall_menu
            SKIP_MAIN_PAUSE="1"
            ;;
        openclash)
            download_and_run install.sh
            ;;
        openclash-check-update)
            download_and_run install.sh --check-update --skip-pkg-update
            ;;
        openclash-plugin-only)
            download_and_run install.sh --plugin-only
            ;;
        openclash-core-only)
            download_and_run install.sh --core-only
            ;;
        openclash-meta-core)
            download_and_run install.sh --core-only --meta-core --skip-pkg-update
            ;;
        openclash-smart-core)
            download_and_run install.sh --core-only --smart-core --skip-pkg-update
            ;;
        passwall)
            do_passwall_install
            ;;
        passwall2)
            do_passwall2_install
            ;;
        mosdns)
            do_mosdns_install
            ;;
        daed)
            download_and_run daed.sh
            ;;
        homeproxy)
            do_homeproxy_install
            ;;
        uninstall-passwall)
            download_and_run uninstall.sh passwall --delete-config
            ;;
        uninstall-passwall2)
            download_and_run uninstall.sh passwall2 --delete-config
            ;;
        uninstall-mosdns)
            download_and_run uninstall.sh mosdns --delete-config
            ;;
        uninstall-daed)
            download_and_run uninstall.sh daed --delete-config
            ;;
        uninstall-openclash)
            download_and_run uninstall.sh openclash --delete-config
            ;;
        uninstall-homeproxy)
            do_homeproxy_uninstall
            ;;
        0)
            log "已退出"
            exit 0
            ;;
        *)
            printf '%s\n' '[WARN] 无效选项，请重新输入'
            ;;
    esac
}

run_check_update_menu() {
    subchoice=""
    while true; do
        show_check_update_menu
        printf '请输入选项 [0-7]: ' >/dev/tty
        read_from_tty subchoice
        case "$subchoice" in
            1)
                run_interactive_script check-updates.sh
                run_inline check_feed_plugin luci-app-passwall "PassWall"
                run_inline check_feed_plugin luci-app-passwall2 "PassWall2"
                run_inline check_feed_plugin luci-app-mosdns "MosDNS"
                run_inline check_homeproxy
                ;;
            2)
                run_interactive_script check-updates.sh --openclash
                ;;
            3)
                run_inline check_feed_plugin luci-app-passwall "PassWall"
                ;;
            4)
                run_inline check_feed_plugin luci-app-passwall2 "PassWall2"
                ;;
            5)
                run_inline check_feed_plugin luci-app-mosdns "MosDNS"
                ;;
            6)
                run_interactive_script check-updates.sh --daed
                ;;
            7)
                run_inline check_homeproxy
                ;;
            0)
                return 0
                ;;
            *)
                printf '%s\n' '[WARN] 无效选项，请重新输入'
                ;;
        esac
        printf '\n按回车键返回检查插件更新菜单...' >/dev/tty
        read_from_tty _subdummy
        printf '\n'
    done
}

run_install_menu() {
    while true; do
        show_install_menu
        printf '请输入选项 [0-10]: ' >/dev/tty
        read_from_tty subchoice
        case "$subchoice" in
            1) run_interactive_script install.sh ;;
            2) run_interactive_script install.sh --plugin-only ;;
            3) run_interactive_script install.sh --core-only ;;
            4) run_interactive_script install.sh --core-only --meta-core --skip-pkg-update ;;
            5) run_interactive_script install.sh --core-only --smart-core --skip-pkg-update ;;
            6) run_inline do_passwall_install ;;
            7) run_inline do_passwall2_install ;;
            8) run_inline do_mosdns_install ;;
            9) run_interactive_script daed.sh ;;
            10) run_inline do_homeproxy_install ;;
            0) return 0 ;;
            *) printf '%s\n' '[WARN] 无效选项，请重新输入' ;;
        esac
        printf '\n按回车键返回安装插件菜单...' >/dev/tty
        read_from_tty _subdummy
        printf '\n'
    done
}

run_uninstall_menu() {
    while true; do
        show_uninstall_menu
        printf '请输入选项 [0-6]: ' >/dev/tty
        read_from_tty subchoice
        case "$subchoice" in
            1) run_interactive_script uninstall.sh passwall --delete-config ;;
            2) run_interactive_script uninstall.sh passwall2 --delete-config ;;
            3) run_interactive_script uninstall.sh mosdns --delete-config ;;
            4) run_interactive_script uninstall.sh openclash --delete-config ;;
            5) run_interactive_script uninstall.sh daed --delete-config ;;
            6) run_inline do_homeproxy_uninstall ;;
            0) return 0 ;;
            *) printf '%s\n' '[WARN] 无效选项，请重新输入' ;;
        esac
        printf '\n按回车键返回卸载插件菜单...' >/dev/tty
        read_from_tty _subdummy
        printf '\n'
    done
}

main() {
    parse_args "$@"
    need_downloader
    TMP_ROOT="$(mktemp -d /tmp/openclash-menu.XXXXXX)"
    TMP_SCRIPT="$TMP_ROOT/action.sh"
    choice=""

    if [ -n "$NONINTERACTIVE_ACTION" ]; then
        run_action "$NONINTERACTIVE_ACTION"
        exit 0
    fi

    while true; do
        show_menu
        printf '请输入选项 [0-3]: ' >/dev/tty
        read_from_tty choice
        SKIP_MAIN_PAUSE="0"
        run_action "$choice"
        if [ "$SKIP_MAIN_PAUSE" != "1" ]; then
            printf '\n按回车键返回菜单...' >/dev/tty
            read_from_tty _dummy
            printf '\n'
        fi
    done
}

main "$@"
