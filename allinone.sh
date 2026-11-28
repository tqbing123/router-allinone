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
        curl -fsSL --retry 3 --connect-timeout 15 "$d_url" -o "$d_out" && return 0
        curl -kfsSL --retry 2 --connect-timeout 15 "$d_url" -o "$d_out" && return 0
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

# --------------------- chinadns-ng 兜底（PassWall 硬依赖） ------------------
# PassWall 元数据把 chinadns-ng 列为硬依赖；部分第三方源（如被封锁的
# SourceForge 镜像）无法提供该包，会导致整条安装被阻断。缺失时从本仓库
# parts/ 目录拉取已验证的 aarch64 v3 包，走 apk 正规流程，数据库一致。
# 该包仅覆盖 aarch64；其他架构明确报错跳过，绝不安装错误架构的包。
ensure_chinadns_ng() {
    if apk info -e chinadns-ng >/dev/null 2>&1; then
        return 0
    fi
    case "$SYS_ARCH" in
        aarch64*) ;;
        *)
            warn "chinadns-ng 缺失，且可用包仅含 aarch64（当前架构 ${SYS_ARCH}）。"
            warn "请先在当前架构的可用源中手动安装 chinadns-ng，再执行 PassWall。"
            return 1
            ;;
    esac
    log "未检测到 chinadns-ng（PassWall 硬依赖），从仓库获取 v3 包..."
    ec_apk="$TMP_ROOT/chinadns-ng.apk"
    ec_b64="$TMP_ROOT/cdn.b64"
    ec_base="https://raw.githubusercontent.com/tqbing123/router-allinone/main/parts"
    ec_count=13
    : > "$ec_b64"
    ec_i=0
    while [ "$ec_i" -lt "$ec_count" ]; do
        ec_name="$(printf '%02d' "$ec_i")"
        download_github "${ec_base}/${ec_name}.b64" "$TMP_ROOT/part${ec_name}" \
            || { warn "分片 ${ec_name} 下载失败。"; return 1; }
        cat "$TMP_ROOT/part${ec_name}" >> "$ec_b64"
        ec_i=$((ec_i + 1))
    done
    base64 -d "$ec_b64" > "$ec_apk" 2>/dev/null \
        || { warn "分片解码失败。"; return 1; }
    [ -s "$ec_apk" ] || { warn "解码后 v3 包为空。"; return 1; }
    apk add --allow-untrusted --force-non-repository "$ec_apk" \
        || { warn "chinadns-ng 安装失败。"; return 1; }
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
 0. 返回
----------------------------------
EOF_UNINST
}

# ----------------------------- 菜单逻辑 ------------------------------------
proxy_menu_loop() {
    while true; do
        show_proxy_menu
        printf '请输入选项 [0-7]: ' > /dev/tty
        read_tty pc
        case "$pc" in
            1) safe_action run_slobys install.sh ;;
            2) safe_action run_passwall ;;
            3) safe_action run_passwall2 ;;
            4) safe_action run_slobys nikki.sh ;;
            5) safe_action run_slobys smartdns.sh ;;
            6) safe_action run_slobys mosdns.sh ;;
            7) safe_action run_slobys daed.sh ;;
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
        printf '请输入选项 [0-7]: ' > /dev/tty
        read_tty uc
        case "$uc" in
            1) safe_action run_slobys uninstall.sh openclash --delete-config ;;
            2) safe_action run_slobys uninstall.sh passwall --delete-config ;;
            3) safe_action run_slobys uninstall.sh passwall2 --delete-config ;;
            4) safe_action run_slobys uninstall.sh nikki --delete-config ;;
            5) safe_action run_slobys uninstall.sh smartdns --delete-config ;;
            6) safe_action run_slobys uninstall.sh mosdns --delete-config ;;
            7) safe_action run_slobys uninstall.sh daed --delete-config ;;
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
            3) safe_action run_slobys check-updates.sh ;;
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
  --proxy-smartdns | --proxy-mosdns | --proxy-daed
  --check                         # 检查更新（只检测不升级）
界面风格化:
  --style-all | --style-argon | --style-istore | --style-fan
卸载:
  --uninstall-openclash | --uninstall-passwall | --uninstall-passwall2
  --uninstall-nikki | --uninstall-smartdns | --uninstall-mosdns | --uninstall-daed
  -h, --help
EOF_USAGE
}

run_noninteractive() {
    case "$1" in
        --proxy-openclash) run_slobys install.sh ;;
        --proxy-passwall)  run_passwall ;;
        --proxy-passwall2) run_passwall2 ;;
        --proxy-nikki)     run_slobys nikki.sh ;;
        --proxy-smartdns) run_slobys smartdns.sh ;;
        --proxy-mosdns)    run_slobys mosdns.sh ;;
        --proxy-daed)      run_slobys daed.sh ;;
        --check)           run_slobys check-updates.sh ;;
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
