#!/bin/sh
# ============================================================================
# Argon 主题 + iStore 商店 一键安装（独立脚本）
#   只装这两样：不装代理插件、不装 KUCAT、不改系统源、不做全局升级
#   用法:  sh argon-istore.sh            # 安装/更新
#          sh argon-istore.sh --check    # 只读预检，什么都不装
# ============================================================================
set -u

ARGON_API="https://api.github.com/repos/jerrykuku/luci-theme-argon/releases/latest"
ARGON_LATEST="https://github.com/jerrykuku/luci-theme-argon/releases/latest"
ISTORE_BASE="https://istore.istoreos.com/repo-apk"
ISTORE_KEY_SHA="17d39c124a39a0f0bf54601073ddb3d42bad45b40be9ad28c17e805bee04db08"
T="$(mktemp -d /tmp/ai.XXXXXX)"
trap 'rm -rf "$T"' EXIT

say() { printf '\n==> %s\n' "$*"; }
die() { printf '[ERROR] %s\n' "$*" >&2; exit 1; }

CHK=0
[ "${1:-}" = "--check" ] && CHK=1

# ---------- 只读：现状 ----------
say "当前状态"
inst="$(apk list --installed 2>/dev/null | grep -E '^(luci-theme-argon|luci-app-argon-config|luci-app-store)-' || true)"
if [ -n "$inst" ]; then printf '%s\n' "$inst" | sed 's/^/  /'; else echo "  Argon / iStore 均未安装"; fi
echo "  主题指向: $(uci -q get luci.main.mediaurlbase 2>/dev/null || echo 未设置)"

# ---------- 只读：上游最新 ----------
say "查询 Argon 最新 Release"
argon_urls() {
    # 方式一：Release API（路由器 IP 正常时最快）
    if curl -fsSL -m 30 -H 'Accept: application/vnd.github+json' "$ARGON_API" -o "$T/rel.json" 2>/dev/null; then
        grep -o '"browser_download_url": *"[^"]*"' "$T/rel.json" | sed 's/.*"\(https[^"]*\)".*/\1/'
        return 0
    fi
    # 方式二：latest 重定向 + expanded_assets 页面（不受 API 限流影响）
    tag="$(curl -sSI -m 20 "$ARGON_LATEST" | tr -d '\r' | grep -i '^location:' | sed 's|.*/tag/||' | head -1)"
    [ -n "$tag" ] || return 1
    echo "  提示: API 不可用，改用发布页解析（版本 $tag）" >&2
    curl -fsSL -m 30 "https://github.com/jerrykuku/luci-theme-argon/releases/expanded_assets/$tag" \
        | grep -o '/jerrykuku/luci-theme-argon/releases/download/[^"]*\.apk' \
        | sed 's|^|https://github.com|' | sort -u
}

urls="$(argon_urls)" || true
[ -n "$urls" ] || die "拿不到 Argon 下载地址（API 与发布页都失败）"
t_url="$(printf '%s\n' "$urls" | grep -E 'luci-theme-argon-[0-9].*\.apk$' | head -1)"
z_url="$(printf '%s\n' "$urls" | grep -E 'luci-i18n-argon-config-zh-cn-.*\.apk$' | head -1)"
[ -n "$t_url" ] || die "Release 里没找到 luci-theme-argon 的 apk"
echo "  主题包: $(basename "$t_url")"
[ -n "$z_url" ] && echo "  汉化包: $(basename "$z_url")"
echo "  商店源: $ISTORE_BASE"

if [ "$CHK" = 1 ]; then
    say "预检完成：以上为将要安装的内容，未做任何改动"
    exit 0
fi

[ "$(id -u)" = 0 ] || die "需要 root 运行"
command -v apk >/dev/null 2>&1 || die "本机不是 apk 固件（opkg 固件请勿用本脚本）"

# ---------- 安装 Argon ----------
# 直连优先，失败走镜像
dl() {
    curl -fsSL -m 60 -o "$2" "$1" && [ -s "$2" ] && return 0
    for p in https://gh-proxy.com/ https://ghfast.top/; do
        curl -fsSL -m 60 -o "$2" "$p$1" && [ -s "$2" ] && return 0
    done
    return 1
}

say "安装 / 更新 Argon 主题"
dl "$t_url" "$T/theme.apk" || die "主题包下载失败"
apk add --allow-untrusted "$T/theme.apk" || die "Argon 主题安装失败（保留上方 apk 报错）"
if [ -n "$z_url" ]; then
    dl "$z_url" "$T/zh.apk" && apk add --allow-untrusted "$T/zh.apk" || echo "  [WARN] 汉化包未装上，可在 LuCI 里补装"
fi
uci set luci.main.mediaurlbase='/luci-static/argon' 2>/dev/null && uci commit luci 2>/dev/null || true
echo "  Argon 版本: $(apk list --installed 2>/dev/null | grep '^luci-theme-argon-' | head -1 || echo 未知)"

# ---------- 安装 iStore ----------
say "安装 / 更新 iStore 商店"
if [ ! -f /etc/apk/keys/istore-apk.pem ]; then
    curl -fsSL -m 30 -o /etc/apk/keys/istore-apk.pem "$ISTORE_BASE/istore-apk.pem" \
        || die "iStore 公钥下载失败"
    got="$(sha256sum /etc/apk/keys/istore-apk.pem | awk '{print $1}')"
    [ "$got" = "$ISTORE_KEY_SHA" ] || { rm -f /etc/apk/keys/istore-apk.pem; die "iStore 公钥校验失败"; }
    echo "  公钥已导入并校验通过"
fi
apk add --upgrade --cache-max-age 0 \
    -X "$ISTORE_BASE/all/store/packages.adb" \
    -X "$ISTORE_BASE/all/compat/packages.adb" luci-app-store \
    || die "iStore 安装失败（保留上方 apk 报错）"
echo "  iStore 版本: $(apk list --installed 2>/dev/null | grep '^luci-app-store-' | head -1 || echo 未知)"

rm -f /tmp/luci-indexcache* 2>/dev/null || true
rm -rf /tmp/luci-modulecache 2>/dev/null || true
/etc/init.d/rpcd restart >/dev/null 2>&1 || true

say "完成：LuCI 里可见 系统 → Argon 配置、iStore 商店"
