#!/bin/bash

#########################################################################
# sing-box 一键安装脚本
#
# 功能说明:
#   - 自动检测系统环境并安装 sing-box 核心程序
#   - 支持 Ubuntu、Debian、CentOS 等主流 Linux 发行版
#   - 仅支持 64 位系统（amd64 和 arm64 架构）
#   - 自动配置 systemd 服务
#   - 自动生成默认配置文件
#
# 使用方法:
#   bash install.sh [选项]
#   选项:
#     -f <文件>    指定本地 sing-box 安装包
#     -l           使用本地脚本目录安装
#     -p <代理>    使用代理下载
#     -v <版本>    指定 sing-box 版本
#     -h           显示帮助信息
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

# 彩色输出辅助函数
_red() { echo -e "${red}$*${none}"; }
_blue() { echo -e "${blue}$*${none}"; }
_cyan() { echo -e "${cyan}$*${none}"; }
_green() { echo -e "${green}$*${none}"; }
_yellow() { echo -e "${yellow}$*${none}"; }
_magenta() { echo -e "${magenta}$*${none}"; }
_red_bg() { echo -e "\e[41m$*${none}"; }

is_err=$(_red_bg 错误!)
is_warn=$(_red_bg 警告!)

# ============ 错误和警告处理函数 ============

# 错误处理函数: 显示错误信息并退出程序
# 参数: $* - 错误信息
err() {
    echo -e "\n$is_err $*\n" && exit 1
}

# 警告处理函数: 显示警告信息但不退出程序
# 参数: $* - 警告信息
warn() {
    echo -e "\n$is_warn $*\n"
}

# ============ 系统环境检查 ============

# 检查是否为 root 用户
[[ $EUID != 0 ]] && err "当前非 ${yellow}ROOT用户.${none}"

# yum or apt-get, ubuntu/debian/centos
cmd=$(type -P apt-get || type -P yum)
[[ ! $cmd ]] && err "此脚本仅支持 ${yellow}(Ubuntu or Debian or CentOS)${none}."

# systemd
[[ ! $(type -P systemctl) ]] && {
    err "此系统缺少 ${yellow}(systemctl)${none}, 请尝试执行:${yellow} ${cmd} update -y;${cmd} install systemd -y ${none}来修复此错误."
}

# wget installed or none
is_wget=$(type -P wget)

# x64
case $(uname -m) in
amd64 | x86_64)
    is_arch=amd64
    ;;
*aarch64* | *armv8*)
    is_arch=arm64
    ;;
*)
    err "此脚本仅支持 64 位系统..."
    ;;
esac

# ============ 全局变量定义 ============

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
is_pkg="wget tar"
is_config_json=$is_core_dir/config.json
# 临时文件列表
tmp_var_lists=(
    tmpcore      # sing-box 核心临时文件
    tmpsh        # 脚本临时文件
    tmpjq        # jq 工具临时文件
    is_core_ok   # sing-box 下载成功标记
    is_sh_ok     # 脚本下载成功标记
    is_jq_ok     # jq 下载成功标记
    is_pkg_ok    # 依赖包安装成功标记
)

# ============ 临时目录管理 ============

# 创建安全的临时目录
tmpdir=$(mktemp -d) || {
    err "无法创建临时目录"
}
# 确保脚本退出时清理临时目录（防止临时文件泄露）
trap 'rm -rf "$tmpdir"' EXIT INT TERM

# 设置临时变量路径
for i in ${tmp_var_lists[*]}; do
    export $i=$tmpdir/$i
done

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

    # 如果设置了代理，则使用代理
    [[ $proxy ]] && export https_proxy=$proxy

    # 【安全修复】仅在明确允许时才禁用证书验证
    # 默认情况下保持安全的 HTTPS 连接
    if [[ "${ALLOW_INSECURE_DOWNLOAD:-0}" == "1" ]]; then
        warn "警告: 正在使用不安全的下载方式 (跳过证书验证)"
        wget_opts+=(--no-check-certificate)
    fi

    wget "${wget_opts[@]}" "$@"
}

# 消息输出函数
msg() {
    case $1 in
    warn)
        local color=$yellow
        ;;
    err)
        local color=$red
        ;;
    ok)
        local color=$green
        ;;
    esac

    echo -e "${color}$(date +'%T')${none}) ${2}"
}

# show help msg
show_help() {
    echo -e "Usage: $0 [-f xxx | -l | -p xxx | -v xxx | -h]"
    echo -e "  -f, --core-file <path>          自定义 $is_core_name 文件路径, e.g., -f /root/$is_core-linux-amd64.tar.gz"
    echo -e "  -l, --local-install             本地获取安装脚本, 使用当前目录"
    echo -e "  -p, --proxy <addr>              使用代理下载, e.g., -p http://127.0.0.1:2333"
    echo -e "  -v, --core-version <ver>        自定义 $is_core_name 版本, e.g., -v v1.8.13"
    echo -e "  -h, --help                      显示此帮助界面\n"

    exit 0
}

# ============ 依赖包管理 ============

# 安装所需的依赖包
# 参数: $* - 需要安装的包名列表
install_pkg() {
    cmd_not_found=
    # 检查哪些包未安装
    for i in $*; do
        [[ ! $(type -P $i) ]] && cmd_not_found="$cmd_not_found,$i"
    done
    if [[ $cmd_not_found ]]; then
        pkg=$(echo $cmd_not_found | sed 's/,/ /g')
        msg warn "安装依赖包 >${pkg}"
        $cmd install -y $pkg &>/dev/null
        if [[ $? != 0 ]]; then
            # 如果是 yum，先安装 EPEL 源
            [[ $cmd =~ yum ]] && yum install epel-release -y &>/dev/null
            $cmd update -y &>/dev/null
            $cmd install -y $pkg &>/dev/null
            [[ $? == 0 ]] && >$is_pkg_ok
        else
            >$is_pkg_ok
        fi
    else
        # 所有包都已安装
        >$is_pkg_ok
    fi
}

# ============ 文件下载 ============

# 下载核心文件、脚本、jq 工具
# 参数: $1 - 下载类型 (core/sh/jq)
download() {
    case $1 in
    core)
        # 如果未指定版本，则获取最新版本
        [[ ! $is_core_ver ]] && is_core_ver=$(_wget -qO- "https://api.github.com/repos/${is_core_repo}/releases/latest?v=$RANDOM" | grep tag_name | grep -E -o 'v([0-9.]+)')
        [[ $is_core_ver ]] && link="https://github.com/${is_core_repo}/releases/download/${is_core_ver}/${is_core}-${is_core_ver:1}-linux-${is_arch}.tar.gz"
        name=$is_core_name
        tmpfile=$tmpcore
        is_ok=$is_core_ok
        ;;
    sh)
        # 下载管理脚本
        link=https://github.com/${is_sh_repo}/releases/latest/download/code.tar.gz
        name="$is_core_name 脚本"
        tmpfile=$tmpsh
        is_ok=$is_sh_ok
        ;;
    jq)
        # 下载 JSON 处理工具
        link=https://github.com/jqlang/jq/releases/download/jq-1.7.1/jq-linux-$is_arch
        name="jq"
        tmpfile=$tmpjq
        is_ok=$is_jq_ok
        ;;
    esac

    [[ $link ]] && {
        msg warn "下载 ${name} > ${link}"
        # 最多重试 3 次
        if _wget -t 3 -q -c $link -O $tmpfile; then
            mv -f $tmpfile $is_ok
        fi
    }
}

# 获取服务器 IP 地址（优先 IPv4，其次 IPv6）
get_ip() {
    # 先尝试获取 IPv4 地址
    export "$(_wget -4 -qO- https://one.one.one.one/cdn-cgi/trace | grep ip=)" &>/dev/null
    # 如果没有 IPv4，则获取 IPv6 地址
    [[ -z $ip ]] && export "$(_wget -6 -qO- https://one.one.one.one/cdn-cgi/trace | grep ip=)" &>/dev/null
}

# ============ 后台任务状态检查 ============

# 检查后台任务的执行状态
check_status() {
    # 检查依赖包是否安装成功
    [[ ! -f $is_pkg_ok ]] && {
        msg err "安装依赖包失败"
        msg err "请尝试手动安装依赖包: $cmd update -y; $cmd install -y $is_pkg"
        is_fail=1
    }

    # 检查文件下载状态
    if [[ $is_wget ]]; then
        [[ ! -f $is_core_ok ]] && {
            msg err "下载 ${is_core_name} 失败"
            is_fail=1
        }
        [[ ! -f $is_sh_ok ]] && {
            msg err "下载 ${is_core_name} 脚本失败"
            is_fail=1
        }
        [[ ! -f $is_jq_ok ]] && {
            msg err "下载 jq 失败"
            is_fail=1
        }
    else
        # wget 已安装，开始下载文件
        [[ ! $is_fail ]] && {
            is_wget=1
            [[ ! $is_core_file ]] && download core &
            [[ ! $local_install ]] && download sh &
            [[ $jq_not_found ]] && download jq &
            get_ip
            wait
            # 递归检查状态
            check_status
        }
    fi

    # 如果发现失败，清理并退出
    [[ $is_fail ]] && {
        exit_and_del_tmpdir
    }
}

# ============ 参数解析 ============

# 解析命令行参数
pass_args() {
    while [[ $# -gt 0 ]]; do
        case $1 in
        -f | --core-file)
            # 指定本地 sing-box 文件
            [[ -z $2 ]] && {
                err "($1) 缺少必需参数, 正确使用示例: [$1 /root/$is_core-linux-amd64.tar.gz]"
            } || [[ ! -f $2 ]] && {
                err "($2) 不是一个常规的文件."
            }
            is_core_file=$2
            shift 2
            ;;
        -l | --local-install)
            # 使用本地脚本安装
            [[ ! -f ${PWD}/src/core.sh || ! -f ${PWD}/$is_core.sh ]] && {
                err "当前目录 (${PWD}) 非完整的脚本目录."
            }
            local_install=1
            shift 1
            ;;
        -p | --proxy)
            # 设置下载代理
            [[ -z $2 ]] && {
                err "($1) 缺少必需参数, 正确使用示例: [$1 http://127.0.0.1:2333 or -p socks5://127.0.0.1:2333]"
            }
            proxy=$2
            shift 2
            ;;
        -v | --core-version)
            # 指定 sing-box 版本
            [[ -z $2 ]] && {
                err "($1) 缺少必需参数, 正确使用示例: [$1 v1.8.13]"
            }
            is_core_ver=v${2//v/}
            shift 2
            ;;
        -h | --help)
            show_help
            ;;
        *)
            echo -e "\n${is_err} ($@) 为未知参数...\n"
            show_help
            ;;
        esac
    done
    # 不允许同时指定版本和文件
    [[ $is_core_ver && $is_core_file ]] && {
        err "无法同时自定义 ${is_core_name} 版本和 ${is_core_name} 文件."
    }
}

# 清理临时目录并退出
# 参数: $1 - 成功标记（如果存在则表示成功）
exit_and_del_tmpdir() {
    rm -rf $tmpdir
    [[ ! $1 ]] && {
        msg err "哦豁.."
        msg err "安装过程出现错误..."
        echo -e "反馈问题) https://github.com/${is_sh_repo}/issues"
        echo
        exit 1
    }
    exit
}

# ============ 主安装流程 ============

# 主函数: 执行完整的安装流程
main() {

    # 检查是否已安装（防止重复安装）
    [[ -f $is_sh_bin && -d $is_core_dir/bin && -d $is_sh_dir && -d $is_conf_dir ]] && {
        err "检测到脚本已安装, 如需重装请使用${green} ${is_core} reinstall ${none}命令."
    }

    # 解析命令行参数
    [[ $# -gt 0 ]] && pass_args $@

    # 显示欢迎信息
    clear
    echo
    echo "........... $is_core_name script by $author .........."
    echo

    # 开始安装流程
    msg warn "开始安装..."
    [[ $is_core_ver ]] && msg warn "${is_core_name} 版本: ${yellow}$is_core_ver${none}"
    [[ $proxy ]] && msg warn "使用代理: ${yellow}$proxy${none}"
    # 创建临时目录
    mkdir -p $tmpdir
    # 如果指定了本地文件，直接复制
    [[ $is_core_file ]] && {
        cp -f $is_core_file $is_core_ok
        msg warn "${yellow}${is_core_name} 文件使用 > $is_core_file${none}"
    }
    # 如果是本地安装，标记脚本已就绪
    [[ $local_install ]] && {
        >$is_sh_ok
        msg warn "${yellow}本地获取安装脚本 > $PWD ${none}"
    }

    # 启用 NTP 时间同步
    timedatectl set-ntp true &>/dev/null
    [[ $? != 0 ]] && {
        is_ntp_on=1
    }

    # 后台安装依赖包
    install_pkg $is_pkg &

    # 检查 jq 工具
    if [[ $(type -P jq) ]]; then
        >$is_jq_ok
    else
        jq_not_found=1
    fi
    # 如果 wget 已安装，开始下载所需文件
    [[ $is_wget ]] && {
        [[ ! $is_core_file ]] && download core &
        [[ ! $local_install ]] && download sh &
        [[ $jq_not_found ]] && download jq &
        get_ip
    }

    # 等待所有后台任务完成
    wait

    # 检查后台任务状态
    check_status

    # 测试 sing-box 文件是否有效
    if [[ $is_core_file ]]; then
        mkdir -p $tmpdir/testzip
        tar zxf $is_core_ok --strip-components 1 -C $tmpdir/testzip &>/dev/null
        [[ $? != 0 ]] && {
            msg err "${is_core_name} 文件无法通过测试."
            exit_and_del_tmpdir
        }
        [[ ! -f $tmpdir/testzip/$is_core ]] && {
            msg err "${is_core_name} 文件无法通过测试."
            exit_and_del_tmpdir
        }
    fi

    # 确认获取到服务器 IP
    [[ ! $ip ]] && {
        msg err "获取服务器 IP 失败."
        exit_and_del_tmpdir
    }

    # 创建脚本目录
    mkdir -p $is_sh_dir

    # 安装脚本文件
    if [[ $local_install ]]; then
        cp -rf $PWD/* $is_sh_dir
    else
        tar zxf $is_sh_ok -C $is_sh_dir
    fi

    # 创建核心程序目录
    mkdir -p $is_core_dir/bin
    # 安装核心程序文件
    if [[ $is_core_file ]]; then
        cp -rf $tmpdir/testzip/* $is_core_dir/bin
    else
        tar zxf $is_core_ok --strip-components 1 -C $is_core_dir/bin
    fi

    # 添加命令别名到 bashrc
    echo "alias sb=$is_sh_bin" >>/root/.bashrc
    echo "alias $is_core=$is_sh_bin" >>/root/.bashrc

    # 创建命令软链接
    ln -sf $is_sh_dir/$is_core.sh $is_sh_bin
    ln -sf $is_sh_dir/$is_core.sh ${is_sh_bin/$is_core/sb}

    # 安装 jq 工具
    [[ $jq_not_found ]] && mv -f $is_jq_ok /usr/bin/jq

    # 设置可执行权限
    chmod +x $is_core_bin $is_sh_bin /usr/bin/jq ${is_sh_bin/$is_core/sb}

    # 创建日志目录
    mkdir -p $is_log_dir

    # 提示用户
    msg ok "生成配置文件..."

    # 创建 systemd 服务
    load systemd.sh
    is_new_install=1
    install_service $is_core &>/dev/null

    # 创建配置目录
    mkdir -p $is_conf_dir

    load core.sh
    # 创建默认的 REALITY 配置
    add reality
    # 清理临时目录并退出
    exit_and_del_tmpdir ok
}

# ============ 脚本入口 ============

# 执行主函数
main $@
