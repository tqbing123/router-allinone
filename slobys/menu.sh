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
  sh menu.sh --check-update-nikki
  sh menu.sh --check-update-smartdns
  sh menu.sh --check-update-mosdns
  sh menu.sh --check-update-daed
  sh menu.sh --check-update-homeproxy
  sh menu.sh --check-update-sing-box
  sh menu.sh --openclash
  sh menu.sh --openclash-check-update
  sh menu.sh --openclash-plugin-only
  sh menu.sh --openclash-core-only
  sh menu.sh --openclash-meta-core
  sh menu.sh --openclash-smart-core
  sh menu.sh --passwall
  sh menu.sh --passwall2
  sh menu.sh --nikki
  sh menu.sh --smartdns
  sh menu.sh --mosdns
  sh menu.sh --daed
  sh menu.sh --homeproxy
  sh menu.sh --sing-box
  sh menu.sh --uninstall-passwall
  sh menu.sh --uninstall-passwall2
  sh menu.sh --uninstall-nikki
  sh menu.sh --uninstall-smartdns
  sh menu.sh --uninstall-mosdns
  sh menu.sh --uninstall-daed
  sh menu.sh --uninstall-openclash
  sh menu.sh --uninstall-homeproxy
  sh menu.sh --uninstall-sing-box

说明:
  不带参数时进入交互菜单
  带参数时直接执行对应动作，适合非交互环境
EOF_USAGE
}

parse_args() {
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --openclash)
                NONINTERACTIVE_ACTION="openclash"
                ;;
            --check-all-updates)
                NONINTERACTIVE_ACTION="check-all-updates"
                ;;
            --check-updates)
                NONINTERACTIVE_ACTION="check-updates"
                ;;
            --check-update-openclash)
                NONINTERACTIVE_ACTION="check-update-openclash"
                ;;
            --check-update-passwall)
                NONINTERACTIVE_ACTION="check-update-passwall"
                ;;
            --check-update-passwall2)
                NONINTERACTIVE_ACTION="check-update-passwall2"
                ;;
            --check-update-nikki)
                NONINTERACTIVE_ACTION="check-update-nikki"
                ;;
            --check-update-smartdns)
                NONINTERACTIVE_ACTION="check-update-smartdns"
                ;;
            --check-update-mosdns)
                NONINTERACTIVE_ACTION="check-update-mosdns"
                ;;
            --check-update-daed)
                NONINTERACTIVE_ACTION="check-update-daed"
                ;;
            --check-update-homeproxy)
                NONINTERACTIVE_ACTION="check-update-homeproxy"
                ;;
            --check-update-sing-box)
                NONINTERACTIVE_ACTION="check-update-sing-box"
                ;;
            --openclash-check-update)
                NONINTERACTIVE_ACTION="openclash-check-update"
                ;;
            --openclash-plugin-only)
                NONINTERACTIVE_ACTION="openclash-plugin-only"
                ;;
            --openclash-core-only)
                NONINTERACTIVE_ACTION="openclash-core-only"
                ;;
            --openclash-meta-core)
                NONINTERACTIVE_ACTION="openclash-meta-core"
                ;;
            --openclash-smart-core)
                NONINTERACTIVE_ACTION="openclash-smart-core"
                ;;
            --passwall)
                NONINTERACTIVE_ACTION="passwall"
                ;;
            --passwall2)
                NONINTERACTIVE_ACTION="passwall2"
                ;;
            --nikki)
                NONINTERACTIVE_ACTION="nikki"
                ;;
            --smartdns)
                NONINTERACTIVE_ACTION="smartdns"
                ;;
            --mosdns)
                NONINTERACTIVE_ACTION="mosdns"
                ;;
            --daed)
                NONINTERACTIVE_ACTION="daed"
                ;;
            --homeproxy)
                NONINTERACTIVE_ACTION="homeproxy"
                ;;
            --sing-box)
                NONINTERACTIVE_ACTION="sing-box"
                ;;
            --uninstall-passwall)
                NONINTERACTIVE_ACTION="uninstall-passwall"
                ;;
            --uninstall-passwall2)
                NONINTERACTIVE_ACTION="uninstall-passwall2"
                ;;
            --uninstall-nikki)
                NONINTERACTIVE_ACTION="uninstall-nikki"
                ;;
            --uninstall-smartdns)
                NONINTERACTIVE_ACTION="uninstall-smartdns"
                ;;
            --uninstall-mosdns)
                NONINTERACTIVE_ACTION="uninstall-mosdns"
                ;;
            --uninstall-daed)
                NONINTERACTIVE_ACTION="uninstall-daed"
                ;;
            --uninstall-openclash)
                NONINTERACTIVE_ACTION="uninstall-openclash"
                ;;
            --uninstall-homeproxy)
                NONINTERACTIVE_ACTION="uninstall-homeproxy"
                ;;
            --uninstall-sing-box)
                NONINTERACTIVE_ACTION="uninstall-sing-box"
                ;;
            -h|--help)
                usage
                exit 0
                ;;
            *)
                die "未知参数: $1"
                ;;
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

# ---------------- sing-box（独立项，官方稳定版；纯命令行 / JSON 配置）--------
# 与 HomeProxy 完全分开的菜单与服务入口：独立安装/升级官方 OpenWrt apk，
# 使用自带的 /etc/init.d/sing-box + /etc/sing-box/config.json，不依赖 HomeProxy。
# 注意：HomeProxy 上游硬依赖 sing-box 包，若两者都装，底层共享同一内核二进制，
# 但服务入口、配置与本菜单管理相互独立。
SB_VERSION="1.14.6"
SB_ARCH=""
SB_GH_PROXY="https://gh-proxy.com"
SB_MIRRORS="https://gh-proxy.com https://ghfast.top"
SB_DIRECT_CONNECT_TIMEOUT=10
SB_DOWNLOAD_MAX_TIME=120
SB_LOW_SPEED_TIME=10
SB_LOW_SPEED_LIMIT=10240

sb_curl_fetch() {
    sf_url="$1"
    sf_out="$2"
    sf_connect="$3"
    sf_max="$4"
    if command -v curl >/dev/null 2>&1; then
        curl -4 -fsSL --connect-timeout "$sf_connect" --max-time "$sf_max" \
            --speed-time "$SB_LOW_SPEED_TIME" --speed-limit "$SB_LOW_SPEED_LIMIT" \
            "$sf_url" -o "$sf_out"
    elif command -v wget >/dev/null 2>&1; then
        wget -q --timeout="$sf_max" -O "$sf_out" "$sf_url"
    else
        return 1
    fi
}

get_sb_digest() {
    gd_meta="$1"
    gd_asset="$2"
    awk -v target="$gd_asset" '
        /"assets"[[:space:]]*:[[:space:]]*\[/ { in_assets=1 }
        in_assets && /"name"[[:space:]]*:/ {
            asset_name=$0
            sub(/.*"name"[[:space:]]*:[[:space:]]*"/, "", asset_name)
            sub(/".*$/, "", asset_name)
            if (asset_name == target) found=1
        }
        found && /"digest"[[:space:]]*:[[:space:]]*"sha256:/ {
            asset_digest=$0
            sub(/.*"digest"[[:space:]]*:[[:space:]]*"sha256:/, "", asset_digest)
            sub(/".*$/, "", asset_digest)
            print asset_digest
            exit
        }
    ' "$gd_meta"
}

download_singbox_apk() {
    dsa_out="$1"
    dsa_asset="sing-box_${SB_VERSION}_openwrt_${SB_ARCH}.apk"
    dsa_direct="https://github.com/SagerNet/sing-box/releases/download/v${SB_VERSION}/${dsa_asset}"
    dsa_api="https://api.github.com/repos/SagerNet/sing-box/releases/tags/v${SB_VERSION}"
    dsa_meta="$TMP_ROOT/sing-box-release.json"
    dsa_expected=""

    log "获取 sing-box 官方校验信息"
    if sb_curl_fetch "$dsa_api" "$dsa_meta" 10 30; then
        dsa_expected="$(get_sb_digest "$dsa_meta" "$dsa_asset" || true)"
        [ -z "$dsa_expected" ] || log "官方 SHA256: $dsa_expected"
    else
        warn "无法获取 GitHub API 校验信息，将继续尝试下载并做基础校验"
    fi

    set -- "$dsa_direct"
    for dsa_mirror in $SB_MIRRORS; do
        set -- "$@" "${dsa_mirror}/${dsa_direct}"
    done

    dsa_index=0
    for dsa_url in "$@"; do
        dsa_index=$((dsa_index + 1))
        rm -f "$dsa_out"
        if [ "$dsa_index" -eq 1 ]; then
            log "尝试 GitHub 直连（10 秒连接/低速探测）"
        else
            log "尝试镜像: $dsa_url"
        fi

        if sb_curl_fetch "$dsa_url" "$dsa_out" "$SB_DIRECT_CONNECT_TIMEOUT" "$SB_DOWNLOAD_MAX_TIME" \
            && [ -s "$dsa_out" ]; then
            if [ -n "$dsa_expected" ] && command -v sha256sum >/dev/null 2>&1; then
                dsa_got="$(sha256sum "$dsa_out" | awk '{print $1}')"
                if [ "$dsa_got" != "$dsa_expected" ]; then
                    warn "SHA256 不匹配，丢弃该下载文件"
                    rm -f "$dsa_out"
                    continue
                fi
                log "SHA256 校验通过"
            else
                warn "未取得官方 SHA256，仅完成非空校验"
            fi
            log "sing-box 安装包下载完成（$(wc -c < "$dsa_out" | awk '{print $1}') 字节）"
            return 0
        fi
    done
    return 1
}

detect_sb_arch() {
    if [ -z "$SB_ARCH" ]; then
        # shellcheck disable=SC1091
        . /etc/openwrt_release
        SB_ARCH="${DISTRIB_ARCH:-}"
        [ -n "$SB_ARCH" ] || die "无法识别系统架构"
    fi
}

do_singbox_install() {
    if apk info -e luci-app-homeproxy >/dev/null 2>&1; then
        die "HomeProxy 已安装；独立 sing-box ${SB_VERSION} 会破坏 HomeProxy，请使用 HomeProxy 菜单管理匹配内核"
    fi
    detect_sb_arch
    sb_url="https://github.com/SagerNet/sing-box/releases/download/v${SB_VERSION}/sing-box_${SB_VERSION}_openwrt_${SB_ARCH}.apk"
    sb_apk="$TMP_ROOT/sing-box-${SB_VERSION}.apk"

    log "下载 sing-box 官方稳定版 ${SB_VERSION}（架构 ${SB_ARCH}）"
    download_singbox_apk "$sb_apk" || die "下载 sing-box 失败（直连与镜像均失败）"
    [ -s "$sb_apk" ] || die "下载的 sing-box 安装包为空"

    # 官方 apk 签名不在设备密钥库，需 --allow-untrusted；包名同为 sing-box，
    # 这里直接升级现有内核，不写系统源、不做全局 upgrade。
    log "安装 / 升级 sing-box（独立服务，不触碰 HomeProxy 配置）"
    apk add --allow-untrusted "$sb_apk"
    sing-box version 2>/dev/null | head -n1 || true

    # 安装后处理：验证独立服务能否真正运行。官方默认 config.json 是示例，
    # 在本机可能因入站端口（默认 8080，与 LuCI/uhttpd 冲突）而启动失败。
    sb_cfg="$(uci -q get sing-box.main.conffile 2>/dev/null || echo /etc/sing-box/config.json)"
    if [ "$(uci -q get sing-box.main.enabled 2>/dev/null || echo 0)" = "1" ]; then
        /etc/init.d/sing-box restart >/dev/null 2>&1 || true
        sleep 1
        if pgrep -f "sing-box run -c $sb_cfg" >/dev/null 2>&1; then
            log "独立 sing-box 已启用并正常运行。"
        else
            log "当前配置无法启动（常见：入站端口被占用，如默认 8080 与 LuCI 冲突）。"
            log "已将独立服务保持为禁用，避免反复重启；不影响 HomeProxy。"
            uci set sing-box.main.enabled=0
            uci commit sing-box
            /etc/init.d/sing-box disable >/dev/null 2>&1 || true
        fi
    else
        log "独立 sing-box 服务当前未启用。"
    fi
    log "配置文件：$sb_cfg；写好后执行以下命令启用："
    log "  uci set sing-box.main.enabled=1 && /etc/init.d/sing-box enable && /etc/init.d/sing-box start"
    log "sing-box 处理完成。"
}

do_singbox_uninstall() {
    # HomeProxy 硬依赖 sing-box，apk 会阻止在 HomeProxy 存在时移除该包
    if apk info -e luci-app-homeproxy >/dev/null 2>&1; then
        die "HomeProxy 已安装且硬依赖 sing-box，请先卸载 HomeProxy 再卸载 sing-box"
    fi
    log "卸载独立 sing-box（保留 /etc/sing-box 配置）"
    apk del sing-box
    log "sing-box 已卸载。"
}

# ---------------- 检查更新（HomeProxy / sing-box，真实源 / 联网比对）-----------
# 仅检测不更新；HomeProxy 优先比对 USTC 镜像，sing-box 比对 GitHub 最新稳定版。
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
        printf '  状态: 有新版本可更新（安装菜单第 12 项）\n'
    fi
}

check_singbox() {
    detect_sb_arch
    log "检查 sing-box 更新（GitHub 最新稳定版）"
    sb_inst="$(sing-box version 2>/dev/null | sed -n 's/^sing-box version //p' | head -1 || true)"
    if [ -z "$sb_inst" ]; then
        sb_inst="$(apk list --installed sing-box 2>/dev/null | sed -n 's/^sing-box-\([^[:space:]]*\).*/\1/p' | head -1 | sed 's/-r[0-9][0-9]*$//' || true)"
    fi
    sb_json="$TMP_ROOT/sb-latest.json"
    sb_latest=""
    if download_file "https://api.github.com/repos/SagerNet/sing-box/releases/latest" "$sb_json"; then
        sb_pre="$(sed -n 's/.*"prerelease":[[:space:]]*\([a-z]*\).*/\1/p' "$sb_json" | head -1)"
        if [ "$sb_pre" = "false" ]; then
            sb_latest="$(sed -n 's/.*"tag_name":[[:space:]]*"\([^"]*\)".*/\1/p' "$sb_json" | head -1)"
        fi
    fi
    sb_latest="${sb_latest#v}"
    printf '\n[sing-box]\n'
    printf '  当前版本: %s\n' "${sb_inst:-not installed}"
    printf '  上游最新稳定版: %s\n' "${sb_latest:-unknown}"
    printf '  脚本目标版本: %s\n' "$SB_VERSION"
    if [ -z "$sb_latest" ]; then
        printf '  状态: 无法获取上游版本\n'
    elif [ -z "$sb_inst" ]; then
        printf '  状态: 未安装\n'
    elif [ "$sb_inst" = "$sb_latest" ]; then
        printf '  状态: 已是最新稳定版\n'
    else
        printf '  状态: 与最新稳定版不一致（安装菜单第 13 项将安装 %s）\n' "$SB_VERSION"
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
8. 安装 / 更新 Nikki
9. 安装 / 更新 SmartDNS
10. 安装 / 更新 MosDNS
11. 安装 / 更新 daed
12. 安装 / 更新 HomeProxy（sing-box，含中文）
13. 安装 / 更新 sing-box（独立项，官方最新稳定版）
0. 返回上一级
==========================================
EOF_INSTALL_MENU
}

show_uninstall_menu() {
    cat <<'EOF_UNINSTALL_MENU'
================ 卸载插件 ================
1. 卸载 PassWall
2. 卸载 PassWall2
3. 卸载 Nikki
4. 卸载 SmartDNS
5. 卸载 MosDNS
6. 卸载 OpenClash
7. 卸载 daed
8. 卸载 HomeProxy（保留配置）
9. 卸载 sing-box（独立项，保留配置）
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
5. 检查 Nikki
6. 检查 SmartDNS
7. 检查 MosDNS
8. 检查 daed
9. 检查 HomeProxy
10. 检查 sing-box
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
            download_and_run check-updates.sh --passwall
            ;;
        check-update-passwall2)
            download_and_run check-updates.sh --passwall2
            ;;
        check-update-nikki)
            download_and_run check-updates.sh --nikki
            ;;
        check-update-smartdns)
            download_and_run check-updates.sh --smartdns
            ;;
        check-update-mosdns)
            download_and_run check-updates.sh --mosdns
            ;;
        check-update-daed)
            download_and_run check-updates.sh --daed
            ;;
        check-update-homeproxy)
            check_homeproxy
            ;;
        check-update-sing-box)
            check_singbox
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
            download_and_run passwall.sh
            ;;
        passwall2)
            download_and_run passwall2.sh
            ;;
        nikki)
            download_and_run nikki.sh
            ;;
        smartdns)
            download_and_run smartdns.sh
            ;;
        mosdns)
            download_and_run mosdns.sh
            ;;
        daed)
            download_and_run daed.sh
            ;;
        homeproxy)
            do_homeproxy_install
            ;;
        sing-box)
            do_singbox_install
            ;;
        uninstall-passwall)
            download_and_run uninstall.sh passwall --delete-config
            ;;
        uninstall-passwall2)
            download_and_run uninstall.sh passwall2 --delete-config
            ;;
        uninstall-nikki)
            download_and_run uninstall.sh nikki --delete-config
            ;;
        uninstall-smartdns)
            download_and_run uninstall.sh smartdns --delete-config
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
        uninstall-sing-box)
            do_singbox_uninstall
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
        printf '请输入选项 [0-10]: ' >/dev/tty
        read_from_tty subchoice
        case "$subchoice" in
            1)
                run_interactive_script check-updates.sh
                run_inline check_homeproxy
                run_inline check_singbox
                ;;
            2)
                run_interactive_script check-updates.sh --openclash
                ;;
            3)
                run_interactive_script check-updates.sh --passwall
                ;;
            4)
                run_interactive_script check-updates.sh --passwall2
                ;;
            5)
                run_interactive_script check-updates.sh --nikki
                ;;
            6)
                run_interactive_script check-updates.sh --smartdns
                ;;
            7)
                run_interactive_script check-updates.sh --mosdns
                ;;
            8)
                run_interactive_script check-updates.sh --daed
                ;;
            9)
                run_inline check_homeproxy
                ;;
            10)
                run_inline check_singbox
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
        printf '请输入选项 [0-13]: ' >/dev/tty
        read_from_tty subchoice
        case "$subchoice" in
            1)
                run_interactive_script install.sh
                ;;
            2)
                run_interactive_script install.sh --plugin-only
                ;;
            3)
                run_interactive_script install.sh --core-only
                ;;
            4)
                run_interactive_script install.sh --core-only --meta-core --skip-pkg-update
                ;;
            5)
                run_interactive_script install.sh --core-only --smart-core --skip-pkg-update
                ;;
            6)
                run_interactive_script passwall.sh
                ;;
            7)
                run_interactive_script passwall2.sh
                ;;
            8)
                run_interactive_script nikki.sh
                ;;
            9)
                run_interactive_script smartdns.sh
                ;;
            10)
                run_interactive_script mosdns.sh
                ;;
            11)
                run_interactive_script daed.sh
                ;;
            12)
                run_inline do_homeproxy_install
                ;;
            13)
                run_inline do_singbox_install
                ;;
            0)
                return 0
                ;;
            *)
                printf '%s\n' '[WARN] 无效选项，请重新输入'
                ;;
        esac
        printf '\n按回车键返回安装插件菜单...' >/dev/tty
        read_from_tty _subdummy
        printf '\n'
    done
}

run_uninstall_menu() {
    while true; do
        show_uninstall_menu
        printf '请输入选项 [0-9]: ' >/dev/tty
        read_from_tty subchoice
        case "$subchoice" in
            1)
                run_interactive_script uninstall.sh passwall --delete-config
                ;;
            2)
                run_interactive_script uninstall.sh passwall2 --delete-config
                ;;
            3)
                run_interactive_script uninstall.sh nikki --delete-config
                ;;
            4)
                run_interactive_script uninstall.sh smartdns --delete-config
                ;;
            5)
                run_interactive_script uninstall.sh mosdns --delete-config
                ;;
            6)
                run_interactive_script uninstall.sh openclash --delete-config
                ;;
            7)
                run_interactive_script uninstall.sh daed --delete-config
                ;;
            8)
                run_inline do_homeproxy_uninstall
                ;;
            9)
                run_inline do_singbox_uninstall
                ;;
            0)
                return 0
                ;;
            *)
                printf '%s\n' '[WARN] 无效选项，请重新输入'
                ;;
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
