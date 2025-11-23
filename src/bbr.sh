#########################################################################
# BBR 拥塞控制优化模块
#
# 功能说明:
#   - 启用 TCP BBR 拥塞控制算法
#   - 优化网络传输性能
#   - 检查内核版本兼容性
#   - 自动配置系统参数
#
# BBR 要求: Linux 内核版本 >= 4.9
#
# 作者: tsukikage7
#########################################################################

# 启用 BBR 优化
# 修改系统配置以启用 BBR 算法
_open_bbr() {
	sed -i '/net.ipv4.tcp_congestion_control/d' /etc/sysctl.conf
	sed -i '/net.core.default_qdisc/d' /etc/sysctl.conf
	echo "net.ipv4.tcp_congestion_control = bbr" >>/etc/sysctl.conf
	echo "net.core.default_qdisc = fq" >>/etc/sysctl.conf
	sysctl -p &>/dev/null
	echo
	_green "..已经启用 BBR 优化...."
	echo
}

# 尝试启用 BBR
# 检查内核版本是否支持 BBR，支持则启用
_try_enable_bbr() {
	local _test1=$(uname -r | cut -d\. -f1)
	local _test2=$(uname -r | cut -d\. -f2)
	if [[ $_test1 -eq 4 && $_test2 -ge 9 ]] || [[ $_test1 -ge 5 ]]; then
		_open_bbr
	else
		err "不支持启用 BBR 优化."
	fi
}
