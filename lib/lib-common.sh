#!/bin/sh
# ============================================================================
# GL-iNet 路由器工具箱公共函数库（apk 在线源版）
#   保留原 wukongdaily 架构：颜色输出 + 机型识别。
#   安装逻辑统一走官方在线签名 apk 源（实时最新），不再使用固定快照。
# ============================================================================

# ----------------------------- 颜色输出函数 --------------------------------
red() { printf "\033[31m\033[01m%s\033[0m\n" "$1"; }
green() { printf "\033[32m\033[01m%s\033[0m\n" "$1"; }
yellow() { printf "\033[33m\033[01m%s\033[0m\n" "$1"; }
blue() { printf "\033[34m\033[01m%s\033[0m\n" "$1"; }
light_magenta() { printf "\033[95m\033[01m%s\033[0m\n" "$1"; }
light_yellow() { printf "\033[93m\033[01m%s\033[0m\n" "$1"; }
cyan() { printf "\033[38;2;0;255;255m%s\033[0m\n" "$1"; }

# ----------------------------- 全局变量 ------------------------------------
HTTP_HOST="${HTTP_HOST:-}"

# ----------------------------- 路由器信息获取 ------------------------------
get_router_name() {
    model_info=""
    if [ -f /proc/gl-hw-info/model ]; then
        model_info=$(cat /proc/gl-hw-info/model)
    fi
    if [ -f /tmp/sysinfo/model ]; then
        model_info="$model_info $(cat /tmp/sysinfo/model)"
    fi
    echo "$model_info"
}
