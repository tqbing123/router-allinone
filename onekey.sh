#!/bin/sh
# ============================================================================
# 一键安装（GL-iNet apk 固件）
#   1) Argon 主题 + iStore 商店（jerrykuku 最新 Release + iStoreOS 官方签名源）
#   2) PassWall（xray-core 一并补装）
#   3) MosDNS
#   可选：--passwall2 / --homeproxy / --all
#   代理组件全部走 ImmortalWrt 25.12 国内镜像源，不从 GitHub Release 拉包
#   预检模式：DRY=1 sh onekey.sh（只下载并校验，不安装）
# ============================================================================
set -u

B="${B:-https://raw.githubusercontent.com/tqbing123/router-allinone/main}"
T="$(mktemp -d /tmp/onekey.XXXXXX)"
trap 'rm -rf "$T"' EXIT
trap 'exit 130' INT

say() { printf '\n==> %s\n' "$*"; }
warn() { printf '[WARN] %s\n' "$*" >&2; }
die() { printf '[ERROR] %s\n' "$*" >&2; exit 1; }

get() { # $1=相对路径 $2=输出文件
    for p in "$B/" "https://ghfast.top/$B/" "https://gh-proxy.com/$B/"; do
        curl -fsSL -m 40 -o "$2" "$p$1" 2>/dev/null && [ -s "$2" ] && return 0
    done
    return 1
}

command -v curl >/dev/null 2>&1 || die "缺少 curl（本固件的 wget 是 uclient-fetch，不可靠）"

say "下载组件"
get gl-inet-op25.sh "$T/o.sh" || die "主脚本下载失败（检查网络或换 B 镜像前缀）"
get slobys/menu.sh "$T/m.sh" || die "代理菜单下载失败"
sh -n "$T/o.sh" || die "主脚本语法校验失败"
sh -n "$T/m.sh" || die "代理菜单语法校验失败"

if [ "${DRY:-0}" = 1 ]; then
    say "DRY 校验通过：op25 $(wc -c <"$T/o.sh") 字节 / menu $(wc -c <"$T/m.sh") 字节"
    exit 0
fi

[ "$(id -u)" = 0 ] || die "请用 root 运行"

say "第 1 步 / 3：Argon 主题 + iStore 商店"
HTTP_HOST="$B" sh "$T/o.sh" --quick || die "Argon 或 iStore 安装失败"

say "第 2 步 / 3：PassWall（含 xray-core，镜像源）"
sh "$T/m.sh" --passwall || warn "PassWall 安装未成功，请保留上方 apk 日志"

say "第 3 步 / 3：MosDNS（镜像源）"
sh "$T/m.sh" --mosdns || warn "MosDNS 安装未成功，请保留上方 apk 日志"

case "${1:-}" in
    --passwall2) sh "$T/m.sh" --passwall2 ;;
    --homeproxy) sh "$T/m.sh" --homeproxy ;;
    --all)       sh "$T/m.sh" --passwall2 ; sh "$T/m.sh" --homeproxy ;;
esac

rm -f /tmp/luci-indexcache* 2>/dev/null || true
rm -rf /tmp/luci-modulecache 2>/dev/null || true
/etc/init.d/rpcd restart >/dev/null 2>&1 || true

say "完成：LuCI 里看 服务 → Argon 配置 / iStore / PassWall / MosDNS"
