#!/bin/bash

#########################################################################
# sing-box 初始化脚本
#
# 功能说明:
#   - 初始化全局变量和环境配置
#   - 设置颜色输出函数
#   - 检测系统架构
#   - 检查核心程序和服务状态
#   - 加载核心脚本模块
#
# 作者: tsukikage7
# 项目地址: https://github.com/tsukikage7/sing-box
#########################################################################

# 严格模式: 遇到未定义变量时退出
set -u

author=tsukikage7
# github=https://github.com/tsukikage7/sing-box

# ============ 终端颜色定义 ============
red='\e[31m'
yellow='\e[33m'
gray='\e[90m'
green='\e[92m'
blue='\e[94m'
magenta='\e[95m'
cyan='\e[96m'
none='\e[0m'

# ============ 彩色输出辅助函数 ============

_red() { echo -e "${red}$*${none}"; }
_blue() { echo -e "${blue}$*${none}"; }
_cyan() { echo -e "${cyan}$*${none}"; }
_green() { echo -e "${green}$*${none}"; }
_yellow() { echo -e "${yellow}$*${none}"; }
_magenta() { echo -e "${magenta}$*${none}"; }
_red_bg() { echo -e "\e[41m$*${none}"; }

# ============ 文件操作辅助函数 ============

# 安全删除文件/目录（使用引号防止路径中的空格导致问题）
_rm() {
    rm -rf "$@"
}

# 安全复制文件/目录
_cp() {
    cp -rf "$@"
}

# 安全的 sed 操作（就地编辑）
_sed() {
    sed -i "$@"
}

# 安全创建目录
_mkdir() {
    mkdir -p "$@"
}

is_err=$(_red_bg 错误!)
is_warn=$(_red_bg 警告!)

# ============ 错误和警告处理函数 ============

# 错误处理函数: 显示错误信息并退出（除非设置了 is_dont_auto_exit）
# 参数: $* - 错误信息
err() {
    echo -e "\n$is_err $*\n"
    [[ $is_dont_auto_exit ]] && return
    exit 1
}

# 警告处理函数: 显示警告信息但不退出
# 参数: $* - 警告信息
warn() {
    echo -e "\n$is_warn $*\n"
}

# ============ 工具函数 ============

# 加载其他脚本模块
# 参数: $1 - 脚本文件名
load() {
    . $is_sh_dir/src/$1
}

# 安全的 wget 下载函数（支持可选的不安全模式）
# 【安全修复】默认启用证书验证，仅在明确允许时才跳过验证
_wget() {
    local wget_opts=()

    # 注意: 代理配置已被注释，如需使用请取消注释
    # [[ $proxy ]] && export https_proxy=$proxy

    # 【安全修复】仅在明确允许时才禁用证书验证
    # 默认情况下保持安全的 HTTPS 连接
    if [[ "${ALLOW_INSECURE_DOWNLOAD:-0}" == "1" ]]; then
        warn "警告: 正在使用不安全的下载方式 (跳过证书验证)"
        wget_opts+=(--no-check-certificate)
    fi

    wget "${wget_opts[@]}" "$@"
}

# ============ 系统环境检测 ============

# 检测包管理器 (支持 apt-get 或 yum)
cmd=$(type -P apt-get || type -P yum)

# 检测系统架构 (仅支持 64 位系统)
case $(arch) in
amd64 | x86_64)
    is_arch="amd64"
    ;;
*aarch64* | *armv8*)
    is_arch="arm64"
    ;;
*)
    err "此脚本仅支持 64 位系统..."
    ;;
esac

# ============ 全局变量定义 ============

# 核心程序配置
is_core=sing-box
is_core_name=sing-box
is_core_dir=/etc/$is_core
is_core_bin=$is_core_dir/bin/$is_core
is_core_repo=SagerNet/$is_core
is_conf_dir=$is_core_dir/conf
is_log_dir=/var/log/$is_core
is_sh_bin=/usr/local/bin/$is_core
is_sh_dir=$is_core_dir/sh
is_sh_repo=$author/$is_core
is_pkg="wget unzip tar qrencode"
is_config_json=$is_core_dir/config.json
is_caddy_bin=/usr/local/bin/caddy
is_caddy_dir=/etc/caddy
is_caddy_repo=caddyserver/caddy
is_caddyfile=$is_caddy_dir/Caddyfile
is_caddy_conf=$is_caddy_dir/$author
is_caddy_service=$(systemctl list-units --full -all | grep caddy.service)
is_http_port=80
is_https_port=443

# ============ 获取当前版本信息 ============

# 获取 sing-box 核心版本
is_core_ver=$($is_core_bin version | head -n1 | cut -d " " -f3)

# ============ TLS 证书管理 ============

# 临时 TLS 证书和密钥配置
is_tls_cer=$is_core_dir/bin/tls.cer
is_tls_key=$is_core_dir/bin/tls.key

# 如果 TLS 证书不存在，则自动生成
[[ ! -f $is_tls_cer || ! -f $is_tls_key ]] && {
    is_tls_tmp=${is_tls_key/key/tmp}
    # 生成临时 TLS 密钥对（有效期 456 天）
    $is_core_bin generate tls-keypair tls -m 456 >$is_tls_tmp
    # 提取私钥
    awk '/BEGIN PRIVATE KEY/,/END PRIVATE KEY/' $is_tls_tmp >$is_tls_key
    # 提取证书
    awk '/BEGIN CERTIFICATE/,/END CERTIFICATE/' $is_tls_tmp >$is_tls_cer
    rm $is_tls_tmp
}

# ============ 服务状态检测 ============

# 检测 sing-box 核心服务状态
if [[ $(pgrep -f $is_core_bin) ]]; then
    is_core_status=$(_green running)
else
    is_core_status=$(_red_bg stopped)
    is_core_stop=1
fi

# 检测 Caddy 服务状态
if [[ -f $is_caddy_bin && -d $is_caddy_dir && $is_caddy_service ]]; then
    is_caddy=1
    # 【安全修复】修复 Caddy 服务配置（版本 >= 2.8.2）
    # 确保 systemd 服务文件包含正确的 adapter 参数
    [[ ! $(grep '\-\-adapter caddyfile' /lib/systemd/system/caddy.service) ]] && {
        load systemd.sh
        install_service caddy
        systemctl restart caddy &
    }
    # 获取 Caddy 版本
    is_caddy_ver=$($is_caddy_bin version | head -n1 | cut -d " " -f1)
    # 从 Caddyfile 读取端口配置（支持缩进格式）
    is_tmp_http_port=$(grep -E '^ {2,}http_port|^http_port' $is_caddyfile | grep -E -o [0-9]+)
    is_tmp_https_port=$(grep -E '^ {2,}https_port|^https_port' $is_caddyfile | grep -E -o [0-9]+)
    [[ $is_tmp_http_port ]] && is_http_port=$is_tmp_http_port
    [[ $is_tmp_https_port ]] && is_https_port=$is_tmp_https_port
    # 检查 Caddy 运行状态
    if [[ $(pgrep -f $is_caddy_bin) ]]; then
        is_caddy_status=$(_green running)
    else
        is_caddy_status=$(_red_bg stopped)
        is_caddy_stop=1
    fi
fi

# ============ 脚本入口 ============

# 加载核心脚本模块
load core.sh
# 设置默认参数（如果没有参数则进入主菜单）
[[ ! $args ]] && args=main
# 执行主函数
main $args
