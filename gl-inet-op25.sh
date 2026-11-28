#!/bin/sh
# ============================================================================
# GL-iNet MT-3000 / MT-6000 / MT-3600BE  OP25（apk）固件专用脚本
#   架构沿用 wukongdaily：公共库加载 + 菜单交互 + g 命令。
#   Argon 主题：从 jerrykuku 官方 GitHub 最新 Release 实时拉取（永远最新），
#               3.x 起主题与配置已合并，第三方签名用 --allow-untrusted。
#   iStore 商店：官方 apk 在线签名源实时安装（永远最新）。
#   已移除风扇、首页向导、UI 助手等；不写入任何系统源，不做全局升级。
# ============================================================================

HTTP_HOST="${HTTP_HOST:-}"
LIB_COMMON="/tmp/lib-common.sh"

# iStore 在线源
ISTORE_BASE="https://istore.istoreos.com/repo-apk"
ISTORE_KEY_SHA="17d39c124a39a0f0bf54601073ddb3d42bad45b40be9ad28c17e805bee04db08"

# Argon 上游
ARGON_API="https://api.github.com/repos/jerrykuku/luci-theme-argon/releases/latest"

SYS_ARCH=""
TMP_DIR="$(mktemp -d /tmp/gl-apk.XXXXXX)"

cleanup() { rm -rf "$TMP_DIR"; }
trap cleanup EXIT

# 设置全局命令 g
cp -f "$0" /usr/bin/g 2>/dev/null && chmod +x /usr/bin/g || true

# 下载并加载公共库
load_common_lib() {
    rm -f "$LIB_COMMON"
    if ! download_url "$HTTP_HOST/lib/lib-common.sh" "$LIB_COMMON"; then
        red "下载公共库失败"
        exit 1
    fi
    . "$LIB_COMMON"
}

# 通用下载：curl 重试 -> 跳证书 -> wget 兜底
download_url() {
    du_url="$1"; du_out="$2"
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --retry 3 --connect-timeout 15 "$du_url" -o "$du_out" && return 0
        curl -kfsSL --retry 2 --connect-timeout 15 "$du_url" -o "$du_out" && return 0
    fi
    if command -v wget >/dev/null 2>&1; then
        wget -q -O "$du_out" "$du_url" && return 0
        wget -q --no-check-certificate -O "$du_out" "$du_url" && return 0
    fi
    return 1
}

# 探测架构
detect_arch() {
    # shellcheck disable=SC1091
    . /etc/openwrt_release
    SYS_ARCH="${DISTRIB_ARCH:-}"
    [ -n "$SYS_ARCH" ] || { red "无法识别系统架构"; return 1; }
    return 0
}

# 确保签名公钥存在且摘要匹配：ensure_key <key_name> <key_url> <expect_sha>
ensure_key() {
    ek_name="$1"; ek_url="$2"; ek_sha="$3"
    ek_path="/etc/apk/keys/$ek_name"
    if [ -f "$ek_path" ]; then
        ek_cur="$(sha256sum "$ek_path" | awk '{print $1}')"
        if [ "$ek_cur" = "$ek_sha" ]; then
            green "签名公钥已存在: $ek_name"
            return 0
        fi
    fi
    ek_raw="$TMP_DIR/key.raw"
    ek_norm="$TMP_DIR/key.norm"
    green "下载签名公钥: $ek_name"
    download_url "$ek_url" "$ek_raw" || { red "公钥下载失败: $ek_name"; return 1; }
    # 规范化：去 CR、丢空行、统一 LF（与官方 .pem 字节一致）
    tr -d '\r' < "$ek_raw" | awk 'NF { print }' > "$ek_norm"
    ek_got="$(sha256sum "$ek_norm" | awk '{print $1}')"
    if [ "$ek_got" != "$ek_sha" ]; then
        red "公钥摘要不匹配: $ek_name"
        yellow "期望: $ek_sha"
        yellow "实际: $ek_got"
        return 1
    fi
    cp "$ek_norm" "$ek_path"
    green "已安装签名公钥: $ek_name"
}

refresh_luci() {
    rm -rf /tmp/luci-* /tmp/.luci* /var/run/luci-indexcache 2>/dev/null
    if [ -x /etc/init.d/rpcd ]; then
        /etc/init.d/rpcd restart >/dev/null 2>&1 || true
    fi
}

# 安装 / 更新 Argon 主题（GitHub 官方最新 Release）
do_install_argon() {
    green "正在安装 / 更新 Argon 主题（GitHub 官方最新 Release）"
    rel="$TMP_DIR/release.json"
    download_url "$ARGON_API" "$rel" || { red "获取最新版本信息失败"; return 1; }

    all_urls=$(grep 'browser_download_url' "$rel" |
        sed 's/.*"browser_download_url":[[:space:]]*"\(.*\)".*/\1/')
    theme_url=$(printf '%s\n' "$all_urls" | grep -E 'luci-theme-argon-[0-9].*\.apk$' | head -1)
    zh_url=$(printf '%s\n' "$all_urls" | grep -E 'luci-i18n-argon-config-zh-cn-.*\.apk$' | head -1)
    [ -n "$theme_url" ] || { red "未找到主题 APK 地址"; return 1; }

    # 旧版独立配置插件（1.0）迁移：3.x 已合并，需先移除避免冲突
    if apk list --installed 2>/dev/null | grep -qE '^luci-app-argon-config-1\.0'; then
        yellow "检测到旧版独立配置插件，先移除以便迁移到 3.x"
        apk del luci-app-argon-config || true
    fi

    t_apk="$TMP_DIR/theme.apk"
    download_url "$theme_url" "$t_apk" || { red "主题下载失败"; return 1; }

    z_apk=""
    if [ -n "$zh_url" ]; then
        z_apk="$TMP_DIR/zh.apk"
        download_url "$zh_url" "$z_apk" || { warn "中文语言包下载失败，仅安装主题"; z_apk=""; }
    fi

    if [ -n "$z_apk" ]; then
        apk add --allow-untrusted "$t_apk" "$z_apk" || { red "Argon 安装失败"; return 1; }
    else
        apk add --allow-untrusted "$t_apk" || { red "Argon 安装失败"; return 1; }
    fi

    uci set luci.main.mediaurlbase='/luci-static/argon'
    uci commit luci
    refresh_luci
    green "Argon 主题处理完成（最新版）"
}

# 安装 / 更新 iStore 商店（官方 apk 在线源）
do_install_istore() {
    green "正在安装 / 更新 iStore 商店（官方 apk 在线源）"
    ensure_key "istore-apk.pem" "$ISTORE_BASE/istore-apk.pem" "$ISTORE_KEY_SHA" || return 1
    s_store="$ISTORE_BASE/all/store/packages.adb"
    s_compat="$ISTORE_BASE/all/compat/packages.adb"
    apk add --upgrade --cache-max-age 0 -X "$s_store" -X "$s_compat" \
        luci-app-store || { red "iStore 安装失败"; return 1; }
    refresh_luci
    green "iStore 商店处理完成"
}

# 一键：Argon + iStore
run_all() {
    detect_arch || return 1
    do_install_argon || return 1
    do_install_istore || return 1
    green "Argon + iStore 全部处理完成"
}

# 代理插件管理：原样调用 slobys menu.sh（独立子进程，内部跟随 slobys 上游）
do_open_proxy() {
    green "正在启动代理插件管理菜单..."
    pm="$TMP_DIR/menu.sh"
    if ! download_url "$HTTP_HOST/slobys/menu.sh" "$pm"; then
        red "代理菜单下载失败，请检查网络"
        return 1
    fi
    sh "$pm"
    green "已返回主工具箱"
}

# ============================================================================
# 主程序
# ============================================================================
detect_arch || exit 1
load_common_lib

# 非交互：--quick / -q 直接一键安装
if [ "$1" = "--quick" ] || [ "$1" = "-q" ]; then
    run_all
    exit $?
fi

while true; do
    clear
    gl_name=$(get_router_name)
    echo "***********************************************************************"
    echo "*      一键安装工具箱 (for GL-iNet Router · apk 在线源版)"
    echo "**********************************************************************"
    echo "*      当前路由器型号: $gl_name"
    echo "*      架构: $SYS_ARCH"
    echo
    light_magenta " 1. 一键安装（Argon 主题 + iStore 商店，均最新版）"
    echo
    echo " 2. 仅安装 / 更新 Argon 主题"
    echo " 3. 仅安装 / 更新 iStore 商店"
    echo
    echo " 4. 代理插件管理（OpenClash / PassWall / Nikki / DNS…）"
    echo
    echo " Q. 退出本程序"
    echo
    read -p "请选择一个选项: " choice

    case "$choice" in
        1) run_all ;;
        2) do_install_argon ;;
        3) do_install_istore ;;
        4) do_open_proxy ;;
        q | Q) red "退出"; exit 0 ;;
        *) yellow "无效选项，请重新选择。" ;;
    esac

    read -p "按 Enter 键继续..." dummy
done
