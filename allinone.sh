#!/bin/sh
# ============================================================================
# allinone.sh  通用 apk 路由器「代理 + 风格化」插件管理
#   - 仅支持 apk（OpenWrt / ImmortalWrt / iStoreOS 25.12+）
#   - 不看品牌，按「包管理器 + 架构 + 版本」能力探测，机型名仅用于显示
#   - 代理插件动态复用 slobys/openclash-auto-installer 最新子脚本
#   - 风格化（Argon / iStore / 风扇）走官方签名 apk 临时源，不污染系统源
#   - 只精准升级指定包，绝不全局 upgrade；核心包（musl/libc/base-files/
#     kmod/nginx 等）不会被本脚本升级
# 纯手动，无定时任务。
# ============================================================================
set -eu

# ----------------------------- 常量定义 ------------------------------------
SLOBYS_REPO="slobys/openclash-auto-installer"
SLOBYS_BRANCH="main"
SLOBYS_DEFAULT_BASE="https://raw.githubusercontent.com/${SLOBYS_REPO}/${SLOBYS_BRANCH}"
GH_PROXY="https://gh-proxy.com"

# 版本归一化后的源目录（detect_environment 会按实际版本确认）
REL_DIR="25.12"
FANTASTIC_BASE="https://fantastic-packages.github.io/releases/${REL_DIR}"
ISTORE_BASE="https://istore.istoreos.com/repo-apk"

# 公钥期望 SHA256（防篡改 / 防换钥）
FANTASTIC_KEY_SHA="be448961f3d104b2c81a392ce424cac6aecd2182a1f0bfd6af998c034fa3e62d"
ISTORE_KEY_SHA="17d39c124a39a0f0bf54601073ddb3d42bad45b40be9ad28c17e805bee04db08"

LOCKDIR="/tmp/allinone.lock"
TMP_ROOT=""
LOCK_ACQUIRED=0
SLOBYS_RESOLVED=""

# 运行时填充
SYS_ARCH=""
SYS_RELEASE=""
SYS_TARGET=""
SYS_ID=""
MODEL_NAME="unknown"

# ----------------------------- 基础工具 ------------------------------------
log()  { printf '%s\n' "==> $*"; }
warn() { printf '%s\n' "[WARN] $*" >&2; }
die()  { printf '%s\n' "[ERROR] $*" >&2; exit 1; }

cleanup() {
    if [ -n "$TMP_ROOT" ] && [ -d "$TMP_ROOT" ]; then rm -rf "$TMP_ROOT"; fi
    if [ "$LOCK_ACQUIRED" = "1" ]; then rmdir "$LOCKDIR" 2>/dev/null || true; fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

need_cmd() { command -v "$1" >/dev/null 2>&1 || die "缺少命令: $1"; }

# 通用下载：curl 重试 -> 跳证书重试 -> wget 兜底
download_file() {
    d_url="$1"; d_out="$2"
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --retry 1 --connect-timeout 15 --max-time 120 \
            --speed-time 10 --speed-limit 10240 "$d_url" -o "$d_out" && return 0
        curl -kfsSL --retry 1 --connect-timeout 15 --max-time 120 \
            --speed-time 10 --speed-limit 10240 "$d_url" -o "$d_out" && return 0
    fi
    if command -v wget >/dev/null 2>&1; then
        wget -qO "$d_out" "$d_url" && return 0
        wget --no-check-certificate -qO "$d_out" "$d_url" && return 0
    fi
    return 1
}

# GitHub 资源下载，失败经 gh-proxy 兜底（不使用任何 cpolar 内网穿透）
download_github() {
    g_url="$1"; g_out="$2"
    if download_file "$g_url" "$g_out"; then return 0; fi
    if download_file "${GH_PROXY}/${g_url}" "$g_out"; then
        warn "直连失败，已通过 gh-proxy 兜底下载"
        return 0
    fi
    if download_file "https://ghfast.top/${g_url}" "$g_out"; then
        warn "gh-proxy 失败，已通过 ghfast 兜底下载"
        return 0
    fi
    return 1
}

# ----------------------------- 环境探测 ------------------------------------
detect_environment() {
    command -v apk >/dev/null 2>&1 || die "未检测到 apk，本脚本仅支持 apk（OpenWrt 25.12+）系统。"
    [ -r /etc/openwrt_release ] || die "未找到 /etc/openwrt_release。"
    # shellcheck disable=SC1091
    . /etc/openwrt_release
    SYS_ARCH="${DISTRIB_ARCH:-}"
    SYS_RELEASE="${DISTRIB_RELEASE:-}"
    SYS_TARGET="${DISTRIB_TARGET:-}"
    SYS_ID="${DISTRIB_ID:-}"
    [ -n "$SYS_ARCH" ] || die "无法识别系统架构。"
    [ -n "$SYS_RELEASE" ] || die "无法识别系统版本。"

    case "$SYS_RELEASE" in
        25.*)
            REL_DIR="25.12"
            ;;
        *)
            die "本脚本仅适配 25.12 apk 源，当前系统版本 ${SYS_RELEASE} 暂不支持。"
            ;;
    esac
    FANTASTIC_BASE="https://fantastic-packages.github.io/releases/${REL_DIR}"

    # 机型名仅用于显示，不参与任何安装判断
    if [ -r /tmp/sysinfo/model ]; then
        MODEL_NAME="$(cat /tmp/sysinfo/model)"
    elif [ -r /proc/device-tree/model ]; then
        MODEL_NAME="$(tr -d '\0' < /proc/device-tree/model)"
    elif [ -r /proc/gl-hw-info/model ]; then
        MODEL_NAME="$(cat /proc/gl-hw-info/model)"
    fi
    [ -n "$MODEL_NAME" ] || MODEL_NAME="unknown"
}

# ----------------------------- slobys 动态加载 ------------------------------
resolve_slobys() {
    if [ -n "$SLOBYS_RESOLVED" ]; then printf '%s' "$SLOBYS_RESOLVED"; return 0; fi
    cj="$TMP_ROOT/commit.json"
    sha=""
    if download_file "https://api.github.com/repos/${SLOBYS_REPO}/commits/${SLOBYS_BRANCH}" "$cj"; then
        sha="$(sed -n 's/.*"sha":[[:space:]]*"\([0-9a-f]\{40\}\)".*/\1/p' "$cj" | head -n1 || true)"
    fi
    if [ -n "$sha" ]; then
        SLOBYS_RESOLVED="https://raw.githubusercontent.com/${SLOBYS_REPO}/${sha}"
    else
        SLOBYS_RESOLVED="$SLOBYS_DEFAULT_BASE"
    fi
    printf '%s' "$SLOBYS_RESOLVED"
}

# 下载并执行 slobys 最新子脚本：run_slobys <name> [args...]
run_slobys() {
    rs_name="$1"; shift || true
    rs_base="$(resolve_slobys)"
    rs_path="$TMP_ROOT/sl_${rs_name}"
    log "拉取最新脚本: ${rs_name}"
    download_github "${rs_base}/${rs_name}" "$rs_path" || die "下载失败: ${rs_name}"
    [ -s "$rs_path" ] || die "下载脚本为空: ${rs_name}"
    chmod +x "$rs_path"
    sh "$rs_path" "$@"
}

# --------------------- chinadns-ng 签名源兜底（PassWall 硬依赖） ---------------
# 部分第三方源无法提供 PassWall 的硬依赖 chinadns-ng。USTC 的 ImmortalWrt
# packages 源已实测直接提供该包；缺失时从临时签名源安装，不写系统源、不全局升级。
ensure_chinadns_ng() {
    if apk info -e chinadns-ng >/dev/null 2>&1; then
        return 0
    fi
    ensure_hp_key
    log "未检测到 chinadns-ng（PassWall 硬依赖），从 ImmortalWrt 签名源补装..."
    ec_ok=0
    for ec_base in $HP_BASE_URLS; do
        ec_src="$ec_base/releases/packages-25.12/${SYS_ARCH}/packages/packages.adb"
        if apk update -X "$ec_src" \
            && apk add --cache-max-age 0 -X "$ec_src" chinadns-ng; then
            ec_ok=1
            break
        fi
        warn "chinadns-ng 当前源失败，尝试下一来源"
    done
    [ "$ec_ok" -eq 1 ] || { warn "chinadns-ng 补装失败。"; return 1; }
    log "chinadns-ng 补装完成。"
}

# PassWall / PassWall2 安装前先确保硬依赖就位，失败则中止本次安装
run_passwall() {
    ensure_chinadns_ng || { warn "chinadns-ng 未就绪，已取消 PassWall 安装。"; return 1; }
    run_slobys passwall.sh
}
run_passwall2() {
    ensure_chinadns_ng || { warn "chinadns-ng 未就绪，已取消 PassWall2 安装。"; return 1; }
    run_slobys passwall2.sh
}

# ----------------------------- 公钥与源 ------------------------------------
# 确保签名公钥存在且摘要匹配：ensure_key <key_name> <key_url> <expect_sha>
ensure_key() {
    ek_name="$1"; ek_url="$2"; ek_sha="$3"
    ek_path="/etc/apk/keys/${ek_name}"
    if [ -f "$ek_path" ]; then
        ek_cur="$(sha256sum "$ek_path" | awk '{print $1}')"
        if [ "$ek_cur" = "$ek_sha" ]; then return 0; fi
    fi
    ek_tmp="$TMP_ROOT/${ek_name}"
    download_file "$ek_url" "$ek_tmp" || die "下载公钥失败: ${ek_name}"
    ek_got="$(sha256sum "$ek_tmp" | awk '{print $1}')"
    [ "$ek_got" = "$ek_sha" ] || die "公钥摘要不匹配: ${ek_name}，请核实上游是否更换签名密钥。"
    cp "$ek_tmp" "$ek_path"
    log "已安装签名公钥: ${ek_name}"
}

refresh_luci() {
    rm -rf /tmp/luci-* /tmp/.luci* /var/run/luci-indexcache 2>/dev/null || true
    if [ -x /etc/init.d/rpcd ]; then
        /etc/init.d/rpcd restart >/dev/null 2>&1 || true
    fi
}

# ----------------------------- 风格化模块 ----------------------------------
# Argon 主题（fantastic 签名源，按架构动态拼路径）
install_argon() {
    ensure_key "fantastic-packages-20241123170031.pem" \
        "${FANTASTIC_BASE}/20241123170031.pub" "$FANTASTIC_KEY_SHA"
    a_src="${FANTASTIC_BASE}/packages/${SYS_ARCH}/luci/packages.adb"
    log "安装 / 更新 Argon 主题（fantastic 源）"
    apk add --upgrade --cache-max-age 0 -X "$a_src" \
        luci-theme-argon luci-app-argon-config
    refresh_luci
    log "Argon 处理完成。"
}

# iStore 商店（官方 apk 源，store + compat，依赖由 apk 自动解析）
install_istore() {
    ensure_key "istore-apk.pem" "${ISTORE_BASE}/istore-apk.pem" "$ISTORE_KEY_SHA"
    s_store="${ISTORE_BASE}/all/store/packages.adb"
    s_compat="${ISTORE_BASE}/all/compat/packages.adb"
    log "安装 / 更新 iStore（官方 apk 源）"
    apk add --upgrade --cache-max-age 0 -X "$s_store" -X "$s_compat" luci-app-store
    refresh_luci
    log "iStore 处理完成。"
}

# ---------------- HomeProxy + 独立 sing-box -------------------------------
# HomeProxy 只使用临时 apk 源，不改系统源；USTC 优先，ImmortalWrt 官方兜底。
# 当前 HomeProxy 生成的入站配置含旧字段，sing-box 1.13 起无法加载，故固定
# 已在 MT6000 实测兼容的 1.12.25-r1；独立新版入口必须避开此依赖冲突。
HP_KEY="/etc/apk/keys/immortalwrt-25.12.pem"
HP_BASE_URLS="https://mirrors.ustc.edu.cn/immortalwrt https://downloads.immortalwrt.org"
HP_SINGBOX_VERSION="1.12.25-r1"
SB_VERSION="1.14.6"
SB_MIRRORS="https://gh-proxy.com https://ghfast.top"
SB_DIRECT_CONNECT_TIMEOUT=10
SB_DOWNLOAD_MAX_TIME=120
SB_LOW_SPEED_TIME=10
SB_LOW_SPEED_LIMIT=10240

hp_set_feed_vars() {
    hp_base="$1"
    hp_luci="$hp_base/releases/packages-25.12/${SYS_ARCH}/luci/packages.adb"
    hp_pkgs="$hp_base/releases/packages-25.12/${SYS_ARCH}/packages/packages.adb"
}

# 内容与 ImmortalWrt 官方 keyring 逐字节一致，避免 GL 固件报签名不可信。
ensure_hp_key() {
    [ ! -f "$HP_KEY" ] || return 0
    log "导入 ImmortalWrt 官方签名公钥"
    cat > "$HP_KEY" <<'EOF_HP_KEY'
-----BEGIN PUBLIC KEY-----
MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEHWuRPmchzSKwenEyU7Og06A7Fi5s
kJ2yc3B/0+CboE4Gd2DLuJGdq2E7qX8fqyb2+EJgwmBUadshKA0hET7EjA==
-----END PUBLIC KEY-----
EOF_HP_KEY
    chmod 644 "$HP_KEY"
}

install_homeproxy() {
    ensure_hp_key
    log "安装 / 更新 HomeProxy（兼容 sing-box ${HP_SINGBOX_VERSION}，含简体中文）"
    hp_ok=0
    for hp_base in $HP_BASE_URLS; do
        hp_set_feed_vars "$hp_base"
        log "使用 HomeProxy 源: $hp_base"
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
    refresh_luci
    if /etc/init.d/homeproxy enabled; then
        /etc/init.d/homeproxy restart
    fi
    log "HomeProxy 处理完成。"
}

sb_curl_fetch() {
    sf_url="$1"; sf_out="$2"; sf_connect="$3"; sf_max="$4"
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
    gd_meta="$1"; gd_asset="$2"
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
    dsa_asset="sing-box_${SB_VERSION}_openwrt_${SYS_ARCH}.apk"
    dsa_direct="https://github.com/SagerNet/sing-box/releases/download/v${SB_VERSION}/${dsa_asset}"
    dsa_api="https://api.github.com/repos/SagerNet/sing-box/releases/tags/v${SB_VERSION}"
    dsa_meta="$TMP_ROOT/sing-box-release.json"
    dsa_expected=""
    log "获取 sing-box 官方校验信息"
    set -- "$dsa_api"
    for dsa_mirror in $SB_MIRRORS; do
        set -- "$@" "${dsa_mirror}/${dsa_api}"
    done
    dsa_meta_ok=0
    for dsa_meta_url in "$@"; do
        rm -f "$dsa_meta"
        if sb_curl_fetch "$dsa_meta_url" "$dsa_meta" 10 30; then
            dsa_expected="$(get_sb_digest "$dsa_meta" "$dsa_asset" || true)"
            if [ -n "$dsa_expected" ]; then
                dsa_meta_ok=1
                break
            fi
        fi
    done
    [ "$dsa_meta_ok" -eq 1 ] || die "无法取得官方 SHA256，停止安装未核验的 sing-box 安装包"
    log "官方 SHA256: $dsa_expected"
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
            if [ -n "$dsa_expected" ]; then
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

install_singbox() {
    if apk info -e luci-app-homeproxy >/dev/null 2>&1; then
        die "HomeProxy 已安装；独立 sing-box ${SB_VERSION} 会破坏 HomeProxy，请使用 HomeProxy 菜单管理匹配内核"
    fi
    sb_apk="$TMP_ROOT/sing-box-${SB_VERSION}.apk"
    log "下载 sing-box 官方稳定版 ${SB_VERSION}（架构 ${SYS_ARCH}）"
    download_singbox_apk "$sb_apk" || die "下载 sing-box 失败（直连与镜像均失败）"
    [ -s "$sb_apk" ] || die "下载的 sing-box 安装包为空"
    log "安装 / 升级 sing-box（独立服务，不触碰 HomeProxy 配置）"
    apk add --allow-untrusted "$sb_apk"
    sing-box version 2>/dev/null | head -n1 || true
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

check_homeproxy() {
    ensure_hp_key
    hp_info=""; hp_used_base=""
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
    hp_inst="${hp_info%%|*}"; hp_repo="${hp_info##*|}"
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
        printf '  状态: 有新版本可更新（代理插件菜单第 8 项）\n'
    fi
}

check_singbox() {
    log "检查 sing-box 更新（GitHub 最新稳定版）"
    sb_inst="$(sing-box version 2>/dev/null | sed -n 's/^sing-box version //p' | head -1 || true)"
    if [ -z "$sb_inst" ]; then
        sb_inst="$(apk list --installed sing-box 2>/dev/null | sed -n 's/^sing-box-\([^[:space:]]*\).*/\1/p' | head -1 | sed 's/-r[0-9][0-9]*$//' || true)"
    fi
    sb_json="$TMP_ROOT/sb-latest.json"; sb_latest=""
    if download_github "https://api.github.com/repos/SagerNet/sing-box/releases/latest" "$sb_json"; then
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
    elif apk info -e luci-app-homeproxy >/dev/null 2>&1; then
        printf '  状态: HomeProxy 兼容内核；保留 %s，禁止独立升级\n' "$HP_SINGBOX_VERSION"
    else
        printf '  状态: 与最新稳定版不一致（代理插件菜单第 9 项将安装 %s）\n' "$SB_VERSION"
    fi
}

check_all() {
    ca_rc=0
    run_slobys check-updates.sh || ca_rc=1
    check_homeproxy || ca_rc=1
    check_singbox || ca_rc=1
    return "$ca_rc"
}

# 卸载 HomeProxy（仅删包，保留 /etc/config/homeproxy 等配置；sing-box 由 apk 自动孤儿清理）
uninstall_homeproxy() {
    log "卸载 HomeProxy（保留配置）"
    apk del luci-app-homeproxy luci-i18n-homeproxy-zh-cn
    refresh_luci
    log "HomeProxy 已卸载。"
}

uninstall_singbox() {
    if apk info -e luci-app-homeproxy >/dev/null 2>&1; then
        die "HomeProxy 已安装且硬依赖 sing-box，请先卸载 HomeProxy 再卸载 sing-box"
    fi
    log "卸载独立 sing-box（保留 /etc/sing-box 配置）"
    apk del sing-box
    log "sing-box 已卸载。"
}

# 风扇设置（GL 专属；非 GL 设备无 gl_fan 服务则静默跳过）
setup_fan() {
    if [ ! -x /etc/init.d/gl_fan ]; then
        warn "未检测到 GL 风扇服务，跳过风扇设置。"
        return 0
    fi
    log "设置风扇启动温度 50℃"
    uci set glfan.@globals[0].temperature=50
    uci set glfan.@globals[0].warn_temperature=50
    uci set glfan.@globals[0].integration=4
    uci set glfan.@globals[0].differential=20
    uci commit glfan
    /etc/init.d/gl_fan restart
    log "风扇设置完成。"
}

style_all() {
    install_argon
    install_istore
    setup_fan
    log "界面风格化全部完成。"
}

# ----------------------------- 交互输入 ------------------------------------
read_tty() {
    rt_var="$1"
    if [ -r /dev/tty ] && [ -w /dev/tty ]; then
        read -r "$rt_var" < /dev/tty
    else
        die "当前环境不可交互，请改用非交互参数模式（--help 查看）。"
    fi
}

# 容错执行：失败回到菜单而非退出整个脚本
safe_action() {
    if "$@"; then return 0; else warn "操作失败（详见上方日志），可返回菜单重试。"; fi
}

# ----------------------------- 菜单定义 ------------------------------------
show_main() {
    cat <<EOF_MAIN
========== 通用插件管理（apk） ==========
 设备: ${MODEL_NAME}
 架构: ${SYS_ARCH}    系统: ${SYS_ID} ${SYS_RELEASE}
------------------------------------------
 1. 代理插件（安装 / 更新）
 2. 界面风格化
 3. 检查更新
 4. 卸载插件
 0. 退出
==========================================
EOF_MAIN
}

show_proxy_menu() {
    cat <<'EOF_PROXY'
------------ 代理插件 ------------
 1. OpenClash
 2. PassWall
 3. PassWall2
 4. Nikki
 5. SmartDNS
 6. MosDNS
 7. daed
 8. HomeProxy（sing-box 1.12.25 兼容内核，含中文）
 9. 独立 sing-box（官方稳定版，HomeProxy 已安装时禁止升级）
 0. 返回
----------------------------------
EOF_PROXY
}

show_style_menu() {
    cat <<'EOF_STYLE'
------------ 界面风格化 ------------
 1. 一键风格化（Argon + iStore + 风扇）
 2. 仅 Argon 主题
 3. 仅 iStore 商店
 4. 风扇设置（GL 专属，其他自动跳过）
 0. 返回
------------------------------------
EOF_STYLE
}

show_uninstall_menu() {
    cat <<'EOF_UNINST'
------------ 卸载插件 ------------
 1. OpenClash
 2. PassWall
 3. PassWall2
 4. Nikki
 5. SmartDNS
 6. MosDNS
 7. daed
 8. HomeProxy（保留配置）
 9. 独立 sing-box（保留配置）
 0. 返回
----------------------------------
EOF_UNINST
}

# ----------------------------- 菜单逻辑 ------------------------------------
proxy_menu_loop() {
    while true; do
        show_proxy_menu
        printf '请输入选项 [0-9]: ' > /dev/tty
        read_tty pc
        case "$pc" in
            1) safe_action run_slobys install.sh ;;
            2) safe_action run_passwall ;;
            3) safe_action run_passwall2 ;;
            4) safe_action run_slobys nikki.sh ;;
            5) safe_action run_slobys smartdns.sh ;;
            6) safe_action run_slobys mosdns.sh ;;
            7) safe_action run_slobys daed.sh ;;
            8) safe_action install_homeproxy ;;
            9) safe_action install_singbox ;;
            0) return 0 ;;
            *) warn "无效选项，请重新输入。" ;;
        esac
    done
}

style_menu_loop() {
    while true; do
        show_style_menu
        printf '请输入选项 [0-4]: ' > /dev/tty
        read_tty sc
        case "$sc" in
            1) safe_action style_all ;;
            2) safe_action install_argon ;;
            3) safe_action install_istore ;;
            4) safe_action setup_fan ;;
            0) return 0 ;;
            *) warn "无效选项，请重新输入。" ;;
        esac
    done
}

uninstall_menu_loop() {
    while true; do
        show_uninstall_menu
        printf '请输入选项 [0-9]: ' > /dev/tty
        read_tty uc
        case "$uc" in
            1) safe_action run_slobys uninstall.sh openclash --delete-config ;;
            2) safe_action run_slobys uninstall.sh passwall --delete-config ;;
            3) safe_action run_slobys uninstall.sh passwall2 --delete-config ;;
            4) safe_action run_slobys uninstall.sh nikki --delete-config ;;
            5) safe_action run_slobys uninstall.sh smartdns --delete-config ;;
            6) safe_action run_slobys uninstall.sh mosdns --delete-config ;;
            7) safe_action run_slobys uninstall.sh daed --delete-config ;;
            8) safe_action uninstall_homeproxy ;;
            9) safe_action uninstall_singbox ;;
            0) return 0 ;;
            *) warn "无效选项，请重新输入。" ;;
        esac
    done
}

main_loop() {
    while true; do
        show_main
        printf '请输入选项 [0-4]: ' > /dev/tty
        read_tty mc
        case "$mc" in
            1) proxy_menu_loop ;;
            2) style_menu_loop ;;
            3) safe_action check_all ;;
            4) uninstall_menu_loop ;;
            0) log "已退出。"; exit 0 ;;
            *) warn "无效选项，请重新输入。" ;;
        esac
    done
}

# ----------------------------- 非交互参数 ----------------------------------
usage() {
    cat <<'EOF_USAGE'
用法:
  sh allinone.sh                  # 进入交互菜单
代理插件（动态最新）:
  --proxy-openclash | --proxy-passwall | --proxy-passwall2 | --proxy-nikki
  --proxy-smartdns | --proxy-mosdns | --proxy-daed | --proxy-homeproxy
  --proxy-sing-box                # 独立 sing-box；与 HomeProxy 冲突时拒绝安装
  --check                         # 检查全部更新，含 HomeProxy / sing-box（只检测不升级）
  --check-homeproxy | --check-sing-box
界面风格化:
  --style-all | --style-argon | --style-istore | --style-fan
卸载:
  --uninstall-openclash | --uninstall-passwall | --uninstall-passwall2
  --uninstall-nikki | --uninstall-smartdns | --uninstall-mosdns | --uninstall-daed
  --uninstall-homeproxy | --uninstall-sing-box
  -h, --help
EOF_USAGE
}

run_noninteractive() {
    case "$1" in
        --proxy-openclash) run_slobys install.sh ;;
        --proxy-passwall)  run_passwall ;;
        --proxy-passwall2) run_passwall2 ;;
        --proxy-nikki)     run_slobys nikki.sh ;;
        --proxy-smartdns)  run_slobys smartdns.sh ;;
        --proxy-mosdns)    run_slobys mosdns.sh ;;
        --proxy-daed)      run_slobys daed.sh ;;
        --proxy-homeproxy) install_homeproxy ;;
        --proxy-sing-box)  install_singbox ;;
        --check)           check_all ;;
        --check-homeproxy) check_homeproxy ;;
        --check-sing-box)  check_singbox ;;
        --style-all)       style_all ;;
        --style-argon)     install_argon ;;
        --style-istore)    install_istore ;;
        --style-fan)       setup_fan ;;
        --uninstall-openclash)  run_slobys uninstall.sh openclash --delete-config ;;
        --uninstall-passwall)   run_slobys uninstall.sh passwall --delete-config ;;
        --uninstall-passwall2)  run_slobys uninstall.sh passwall2 --delete-config ;;
        --uninstall-nikki)      run_slobys uninstall.sh nikki --delete-config ;;
        --uninstall-smartdns)   run_slobys uninstall.sh smartdns --delete-config ;;
        --uninstall-mosdns)     run_slobys uninstall.sh mosdns --delete-config ;;
        --uninstall-daed)       run_slobys uninstall.sh daed --delete-config ;;
        --uninstall-homeproxy)  uninstall_homeproxy ;;
        --uninstall-sing-box)   uninstall_singbox ;;
        *) die "未知参数: $1（--help 查看用法）" ;;
    esac
}

# ----------------------------- 主流程 --------------------------------------
detect_environment
need_cmd apk
need_cmd sed
need_cmd awk
need_cmd sha256sum

if ! mkdir "$LOCKDIR" 2>/dev/null; then
    die "已有另一个 allinone 任务正在运行（${LOCKDIR}）。"
fi
LOCK_ACQUIRED=1
TMP_ROOT="$(mktemp -d /tmp/allinone.XXXXXX)"

if [ "$#" -gt 0 ]; then
    case "$1" in
        -h|--help) usage; exit 0 ;;
    esac
    run_noninteractive "$@"
    exit 0
fi

main_loop
