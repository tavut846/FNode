#!/bin/bash

red='\033[0;31m'
green='\033[0;32m'
yellow='\033[0;33m'
plain='\033[0m'

# check root
[[ $EUID -ne 0 ]] && echo -e "${red}错误: ${plain} 必须使用root用户运行此脚本！\n" && exit 1

# check os
if [[ -f /etc/redhat-release ]]; then
    release="centos"
elif cat /etc/issue | grep -Eqi "alpine"; then
    release="alpine"
elif cat /etc/issue | grep -Eqi "debian"; then
    release="debian"
elif cat /etc/issue | grep -Eqi "ubuntu"; then
    release="ubuntu"
elif cat /etc/issue | grep -Eqi "centos|red hat|redhat|rocky|alma|oracle linux"; then
    release="centos"
elif cat /proc/version | grep -Eqi "debian"; then
    release="debian"
elif cat /proc/version | grep -Eqi "ubuntu"; then
    release="ubuntu"
elif cat /proc/version | grep -Eqi "centos|red hat|redhat|rocky|alma|oracle linux"; then
    release="centos"
elif cat /proc/version | grep -Eqi "arch"; then
    release="arch"
else
    echo -e "${red}未检测到系统版本，请联系脚本作者！${plain}\n" && exit 1
fi

# os version
if [[ -f /etc/os-release ]]; then
    os_version=$(awk -F'[= ."]' '/VERSION_ID/{print $3}' /etc/os-release)
fi
if [[ -z "$os_version" && -f /etc/lsb-release ]]; then
    os_version=$(awk -F'[= ."]+' '/DISTRIB_RELEASE/{print $2}' /etc/lsb-release)
fi

if [[ x"${release}" == x"centos" ]]; then
    if [[ ${os_version} -le 6 ]]; then
        echo -e "${red}请使用 CentOS 7 或更高版本的系统！${plain}\n" && exit 1
    fi
    if [[ ${os_version} -eq 7 ]]; then
        echo -e "${red}注意： CentOS 7 无法使用hysteria1/2协议！${plain}\n"
    fi
elif [[ x"${release}" == x"ubuntu" ]]; then
    if [[ ${os_version} -lt 16 ]]; then
        echo -e "${red}请使用 Ubuntu 16 或更高版本的系统！${plain}\n" && exit 1
    fi
elif [[ x"${release}" == x"debian" ]]; then
    if [[ ${os_version} -lt 8 ]]; then
        echo -e "${red}请使用 Debian 8 或更高版本的系统！${plain}\n" && exit 1
    fi
fi

# 检查系统是否有有效公网 IPv6 地址与路由
check_ipv6_support() {
    local has_global_ipv6=0
    local has_ipv6_route=0

    # 检查是否存在全局非保留 IPv6 地址 (排除 ::1 本地回环和 fe80:: 链路本地地址)
    if ip -6 addr show scope global 2>/dev/null | grep -q "inet6"; then
        has_global_ipv6=1
    fi

    # 检查是否存在 IPv6 默认路由网关
    if ip -6 route show default 2>/dev/null | grep -q "default"; then
        has_ipv6_route=1
    fi

    if [[ $has_global_ipv6 -eq 1 && $has_ipv6_route -eq 1 ]]; then
        echo "1"  # 支持并拥有可用公网 IPv6 (双栈网络)
    else
        echo "0"  # 纯 IPv4 (无有效公网 IPv6)
    fi
}

confirm() {
    if [[ $# > 1 ]]; then
        echo && read -rp "$1 [默认$2]: " temp
        if [[ x"${temp}" == x"" ]]; then
            temp=$2
        fi
    else
        read -rp "$1 [y/n]: " temp
    fi
    if [[ x"${temp}" == x"y" || x"${temp}" == x"Y" ]]; then
        return 0
    else
        return 1
    fi
}

confirm_restart() {
    confirm "是否重启FNode" "y"
    if [[ $? == 0 ]]; then
        restart
    else
        show_menu
    fi
}

before_show_menu() {
    echo && echo -n -e "${yellow}按回车返回主菜单: ${plain}" && read temp
    show_menu
}

# Version of this script (not of the FNode program): the release date, plus .2, .3
# for more releases on the same day. Raise it with every change that is pushed.
FNODE_SCRIPT_VERSION="2026.12.24"

# Branch of tavut846/FNode that holds these scripts (script files live at the branch root)
FNODE_BRANCH="${FNODE_BRANCH:-FNode-script}"
FNODE_RAW="${FNODE_RAW:-https://raw.githubusercontent.com/tavut846/FNode/${FNODE_BRANCH}}"

# run_remote_installer ARGS...: downloads install.sh and runs it. An empty or
# non-script download is an error (running an empty script would report
# success while nothing was installed).
run_remote_installer() {
    local tmp rc
    tmp=$(mktemp) || return 1
    if ! curl -fsSL -o "$tmp" "${FNODE_RAW}/install.sh" || [[ "$(head -c 2 "$tmp")" != "#!" ]]; then
        rm -f "$tmp"
        echo -e "${red}下载 install.sh 失败，未做任何更改 (could not download install.sh from ${FNODE_RAW}; nothing was changed)${plain}"
        return 1
    fi
    bash "$tmp" "$@"
    rc=$?
    rm -f "$tmp"
    return $rc
}

install() {
    # Extra arguments are passed to install.sh (e.g. --mode machine --panel ... --token ... --machine-id 3)
    [[ "$1" == "0" ]] && shift
    run_remote_installer "$@"
}

update() {
    local target_ver=""
    if [[ $# == 0 ]]; then
        echo -e "\n请选择更新版本类型:"
        echo -e "  ${green}1.${plain} 最新正式版 (Latest Release, 默认)"
        echo -e "  ${green}2.${plain} 预发布预览版 (Pre-release)"
        echo -e "  ${green}3.${plain} 自定义指定版本 (Specific Version)"
        echo -e "  ${green}0.${plain} 返回主菜单"
        echo && read -rp "请输入选择 [0-3] (默认 1): " update_choice
        case "${update_choice}" in
            0)
                show_menu
                return
                ;;
            2)
                target_ver="pre"
                ;;
            3)
                read -rp "请输入指定版本号 (例如 0.0.21 或 0.0.22-pre-1): " custom_ver
                if [[ -z "${custom_ver}" ]]; then
                    echo -e "${red}版本号不能为空${plain}"
                    before_show_menu
                    return
                fi
                target_ver="${custom_ver}"
                ;;
            1|"")
                target_ver="latest"
                ;;
            *)
                echo -e "${yellow}输入无效，默认更新至最新正式版${plain}"
                target_ver="latest"
                ;;
        esac
    else
        if [[ -z "$2" ]]; then
            echo -e "\n请选择更新版本类型:"
            echo -e "  ${green}1.${plain} 最新正式版 (Latest Release, 默认)"
            echo -e "  ${green}2.${plain} 预发布预览版 (Pre-release)"
            echo -e "  ${green}3.${plain} 自定义指定版本 (Specific Version)"
            echo -e "  ${green}0.${plain} 取消退出"
            echo && read -rp "请输入选择 [0-3] (默认 1): " update_choice
            case "${update_choice}" in
                0)
                    exit 0
                    ;;
                2)
                    target_ver="pre"
                    ;;
                3)
                    read -rp "请输入指定版本号 (例如 0.0.21 或 0.0.22-pre-1): " custom_ver
                    if [[ -z "${custom_ver}" ]]; then
                        echo -e "${red}版本号不能为空${plain}"
                        exit 1
                    fi
                    target_ver="${custom_ver}"
                    ;;
                1|"")
                    target_ver="latest"
                    ;;
                *)
                    echo -e "${yellow}输入无效，默认更新至最新正式版${plain}"
                    target_ver="latest"
                    ;;
            esac
        else
            target_ver="$2"
        fi
    fi

    echo -e "准备更新 FNode: ${green}${target_ver}${plain}"
    run_remote_installer "${target_ver}"
    if [[ $? == 0 ]]; then
        echo -e "${green}更新完成，已自动重启 FNode，请使用 FNode log 查看运行日志${plain}"
        exit 0
    fi

    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

config() {
    echo "FNode在修改配置后会自动尝试重启"
    vi /etc/FNode/config.json
    sleep 2
    restart
    check_status
    case $? in
        0)
            echo -e "FNode状态: ${green}已运行${plain}"
            ;;
        1)
            echo -e "检测到您未启动FNode或FNode自动重启失败，是否查看日志？[Y/n]" && echo
            read -e -rp "(默认: y):" yn
            [[ -z ${yn} ]] && yn="y"
            if [[ ${yn} == [Yy] ]]; then
               show_log
            fi
            ;;
        2)
            echo -e "FNode状态: ${red}未安装${plain}"
    esac
}

uninstall() {
    local assume_yes=false
    for a in "$@"; do
        [[ "$a" == "--yes" || "$a" == "-y" ]] && assume_yes=true
    done
    if [[ $assume_yes != true ]]; then
        confirm "确定要卸载 FNode 吗?" "n"
        if [[ $? != 0 ]]; then
            if [[ $# == 0 ]]; then
                show_menu
            fi
            return 0
        fi
    fi
    if [[ x"${release}" == x"alpine" ]]; then
        service FNode stop
        rc-update del FNode
        rm /etc/init.d/FNode -f
    else
        systemctl stop FNode
        systemctl disable FNode
        rm /etc/systemd/system/FNode.service -f
        systemctl daemon-reload
        systemctl reset-failed
    fi
    porthop_forget
    rm /etc/FNode/ -rf
    rm /usr/local/FNode/ -rf
    rm -f /etc/cron.d/FNode-cleanlog /etc/periodic/weekly/fnode-cleanlog
    (crontab -l 2>/dev/null | grep -v "FNode clearlog") | crontab - 2>/dev/null || true
    simpage_auto off >/dev/null

    echo ""
    echo -e "卸载成功，如果你想删除此脚本，则退出脚本后运行 ${green}rm /usr/bin/FNode -f${plain} 进行删除"
    echo ""

    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

start() {
    check_status
    if [[ $? == 0 ]]; then
        echo ""
        echo -e "${green}FNode已运行，无需再次启动，如需重启请选择重启${plain}"
    else
        if [[ x"${release}" == x"alpine" ]]; then
            service FNode start
        else
            systemctl start FNode
        fi
        sleep 2
        check_status
        if [[ $? == 0 ]]; then
            echo -e "${green}FNode 启动成功，请使用 FNode log 查看运行日志${plain}"
        else
            echo -e "${red}FNode可能启动失败，请稍后使用 FNode log 查看日志信息${plain}"
        fi
    fi

    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

stop() {
    if [[ x"${release}" == x"alpine" ]]; then
        service FNode stop
    else
        systemctl stop FNode
    fi
    sleep 2
    check_status
    if [[ $? == 1 ]]; then
        echo -e "${green}FNode 停止成功${plain}"
    else
        echo -e "${red}FNode停止失败，可能是因为停止时间超过了两秒，请稍后查看日志信息${plain}"
    fi

    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

restart() {
    if [[ x"${release}" == x"alpine" ]]; then
        service FNode restart
    else
        systemctl restart FNode
    fi
    sleep 2
    check_status
    if [[ $? == 0 ]]; then
        echo -e "${green}FNode 重启成功，请使用 FNode log 查看运行日志${plain}"
    else
        echo -e "${red}FNode可能启动失败，请稍后使用 FNode log 查看日志信息${plain}"
    fi
    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

# Panel, masked token and node tags of each config entry (FNode config status)
show_panel_info() {
    if [[ -x /usr/local/FNode/FNode && -f /etc/FNode/config.json ]]; then
        echo ""
        /usr/local/FNode/FNode config status -c /etc/FNode/config.json 2>/dev/null || echo -e "${yellow}无法读取面板信息 (this FNode version has no 'config status'; run FNode update)${plain}"
    fi
}

status() {
    if [[ x"${release}" == x"alpine" ]]; then
        service FNode status
    else
        systemctl status FNode --no-pager -l
    fi
    show_panel_info
    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

enable() {
    if [[ x"${release}" == x"alpine" ]]; then
        rc-update add FNode
    else
        systemctl enable FNode
    fi
    if [[ $? == 0 ]]; then
        echo -e "${green}FNode 设置开机自启成功${plain}"
    else
        echo -e "${red}FNode 设置开机自启失败${plain}"
    fi

    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

disable() {
    if [[ x"${release}" == x"alpine" ]]; then
        rc-update del FNode
    else
        systemctl disable FNode
    fi
    if [[ $? == 0 ]]; then
        echo -e "${green}FNode 取消开机自启成功${plain}"
    else
        echo -e "${red}FNode 取消开机自启失败${plain}"
    fi

    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

show_log() {
    if [[ x"${release}" == x"alpine" ]]; then
        echo -e "${red}alpine系统暂不支持日志查看${plain}\n" && exit 1
    else
        journalctl -u FNode.service -e --no-pager -f
    fi
    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

setup_cleanlog_cron() {
    # 自动配置每 7 天清理日志的计划任务
    if [[ -d "/etc/cron.d" ]]; then
        cat << 'EOF' > /etc/cron.d/FNode-cleanlog
# Auto clean up FNode logs every 7 days at 03:00
0 3 */7 * * root /usr/bin/FNode clearlog >/dev/null 2>&1
EOF
        chmod 644 /etc/cron.d/FNode-cleanlog
    elif [[ -d "/etc/periodic/weekly" ]]; then
        cat << 'EOF' > /etc/periodic/weekly/fnode-cleanlog
#!/bin/sh
/usr/bin/FNode clearlog >/dev/null 2>&1
EOF
        chmod +x /etc/periodic/weekly/fnode-cleanlog
    else
        (crontab -l 2>/dev/null | grep -v "FNode clearlog" ; echo "0 3 */7 * * /usr/bin/FNode clearlog >/dev/null 2>&1") | crontab - 2>/dev/null || true
    fi
}

clean_log() {
    echo -e "${yellow}正在清理 FNode 运行日志...${plain}"

    # 1. 清理 systemd journal 日志 (针对 FNode 与 Caddy)
    if [[ x"${release}" != x"alpine" ]] && command -v journalctl &>/dev/null; then
        echo -e "正在清理 systemd 日志 (FNode.service)..."
        journalctl --rotate &>/dev/null
        journalctl --vacuum-time=1s --unit=FNode.service &>/dev/null
        if systemctl list-unit-files 2>/dev/null | grep -q "caddy.service"; then
            journalctl --vacuum-time=1s --unit=caddy.service &>/dev/null
        fi
        journalctl --vacuum-size=20M &>/dev/null
    fi

    # 2. 清理配置文件中指定的日志文件 (Log.Output 及 Cores[].Log.Output)
    config_file="/etc/FNode/config.json"
    if [[ -f "${config_file}" ]]; then
        log_paths=$(grep -E '"Output":\s*"[^"]+"' "${config_file}" 2>/dev/null | sed -E 's/.*"Output":\s*"([^"]+)".*/\1/' | grep -v '^$')
        for lp in ${log_paths}; do
            if [[ -f "${lp}" ]]; then
                echo -e "正在截断日志文件: ${lp}"
                truncate -s 0 "${lp}" 2>/dev/null || : > "${lp}"
            fi
        done
    fi

    # 3. 清理常见的独立日志文件
    common_logs=(
        "/var/log/FNode.log"
        "/var/log/fnode.log"
        "/var/log/fnode.error.log"
        "/usr/local/FNode/box.log"
        "/usr/local/FNode/fnode.log"
        "/etc/FNode/box.log"
        "/etc/FNode/fnode.log"
        "/var/log/caddy/caddy.log"
        "/var/log/caddy/access.log"
    )

    for log_file in "${common_logs[@]}"; do
        if [[ -f "${log_file}" ]]; then
            echo -e "正在截断日志文件: ${log_file}"
            truncate -s 0 "${log_file}" 2>/dev/null || : > "${log_file}"
        fi
    done

    # 4. 清理超过 7 天的历史归档日志文件 (*.log.1, *.log.gz, 等)
    find /var/log/ -maxdepth 2 \( -name "fnode*.log*" -o -name "FNode*.log*" \) -mtime +7 -delete 2>/dev/null || true

    # 5. 确保每 7 天自动定时清理任务已启用
    setup_cleanlog_cron

    echo -e "${green}FNode 日志清理完成 (已配置每 7 天自动定时清理任务)！${plain}"
    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

install_bbr() {
    bash <(curl -L -s https://github.com/ylx2016/Linux-NetSpeed/raw/master/tcpx.sh)
}

# ---- script version helpers (tested by conf/script_version_test.go) ----

# script_version_of <file>: the FNODE_SCRIPT_VERSION written in an FNode.sh, or
# "未知" for one from before the script had a version
script_version_of() {
    local v
    v=$(sed -n 's/^FNODE_SCRIPT_VERSION="\([^"]*\)".*/\1/p' "$1" 2>/dev/null | head -n 1)
    echo "${v:-未知}"
}

# update_shell: download the newest script next to the installed one, check it and
# only then swap it in, so a failed download never damages the installed script
update_shell() {
    local target=/usr/bin/FNode tmp new
    tmp=$(mktemp "${target}.XXXXXX") || return 1
    if ! { curl -fsSL -o "$tmp" "${FNODE_RAW}/FNode.sh" || wget -q -O "$tmp" "${FNODE_RAW}/FNode.sh"; } ||
        [[ "$(head -c 2 "$tmp")" != "#!" ]] || ! bash -n "$tmp" 2>/dev/null; then
        rm -f "$tmp"
        echo ""
        echo -e "${red}下载脚本失败，现有脚本没有改动，请检查本机能否连接 Github${plain}"
        if [[ $# == 0 ]]; then before_show_menu; fi
        return 1
    fi
    new=$(script_version_of "$tmp")
    if cmp -s "$tmp" "$target"; then
        rm -f "$tmp"
        echo -e "${green}脚本已是最新版本: ${new}${plain}"
        exit 0
    fi
    if ! { chmod 755 "$tmp" && mv -f "$tmp" "$target"; }; then
        rm -f "$tmp"
        echo -e "${red}无法写入 ${target}，现有脚本没有改动${plain}"
        if [[ $# == 0 ]]; then before_show_menu; fi
        return 1
    fi
    echo -e "${green}升级脚本成功: ${FNODE_SCRIPT_VERSION} → ${new}，请重新运行脚本${plain}"
    exit 0
}

# ---- end script version helpers ----

# 0: running, 1: not running, 2: not installed
check_status() {
    if [[ ! -f /usr/local/FNode/FNode ]]; then
        return 2
    fi
    if [[ x"${release}" == x"alpine" ]]; then
        temp=$(service FNode status | awk '{print $3}')
        if [[ x"${temp}" == x"started" ]]; then
            return 0
        else
            return 1
        fi
    else
        temp=$(systemctl status FNode | grep Active | awk '{print $3}' | cut -d "(" -f2 | cut -d ")" -f1)
        if [[ x"${temp}" == x"running" ]]; then
            return 0
        else
            return 1
        fi
    fi
}

check_enabled() {
    if [[ x"${release}" == x"alpine" ]]; then
        temp=$(rc-update show | grep FNode)
        if [[ x"${temp}" == x"" ]]; then
            return 1
        else
            return 0
        fi
    else
        temp=$(systemctl is-enabled FNode)
        if [[ x"${temp}" == x"enabled" ]]; then
            return 0
        else
            return 1;
        fi
    fi
}

check_uninstall() {
    check_status
    if [[ $? != 2 ]]; then
        echo ""
        echo -e "${red}FNode已安装，请不要重复安装${plain}"
        if [[ $# == 0 ]]; then
            before_show_menu
        fi
        return 1
    else
        return 0
    fi
}

check_install() {
    check_status
    if [[ $? == 2 ]]; then
        echo ""
        echo -e "${red}请先安装FNode${plain}"
        if [[ $# == 0 ]]; then
            before_show_menu
        fi
        return 1
    else
        return 0
    fi
}

show_status() {
    check_status
    case $? in
        0)
            echo -e "FNode状态: ${green}已运行${plain}"
            show_enable_status
            ;;
        1)
            echo -e "FNode状态: ${yellow}未运行${plain}"
            show_enable_status
            ;;
        2)
            echo -e "FNode状态: ${red}未安装${plain}"
    esac
}

show_enable_status() {
    check_enabled
    if [[ $? == 0 ]]; then
        echo -e "是否开机自启: ${green}是${plain}"
    else
        echo -e "是否开机自启: ${red}否${plain}"
    fi
}

generate_x25519_key() {
    echo -n "正在生成 x25519 密钥："
    /usr/local/FNode/FNode x25519
    echo ""
    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

show_FNode_version() {
    echo -n "FNode 版本："
    /usr/local/FNode/FNode version
    echo ""
    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

add_node_config() {
    echo -e "${green}节点核心类型：singbox${plain}"
    core_type="1"
    core="sing"
    core_sing=true
    isreality=""
    istls=""
    echo -e "${yellow}请选择对接模式：${plain}"
    echo -e "${green}1. 机器模式 Machine（推荐：与面板「服务器机器」一致，一个 FNode 运行面板分配给该机器的全部节点，避免与面板节点冲突）${plain}"
    echo -e "${green}2. 单节点模式 Node（通讯密钥 server_token + 节点 ID）${plain}"
    read -rp "请输入 (默认 1)：" panel_mode
    if [[ "$panel_mode" == "2" ]]; then
        machine_mode=false
    else
        machine_mode=true
        NodeType=""
        while true; do
            read -rp "请输入机器 Machine ID：" MachineID
            if [[ "$MachineID" =~ ^[0-9]+$ ]] && [[ "$MachineID" -gt 0 ]]; then
                break
            else
                echo "错误：请输入正确的数字作为 Machine ID。"
            fi
        done
        echo -e "${yellow}机器模式：API Key 需填写该机器的 Token（面板 → 服务器机器）。节点协议由面板决定。${plain}"
    fi
    if [ "$machine_mode" != true ]; then
    while true; do
        read -rp "请输入节点Node ID：" NodeID
        # 判断NodeID是否为正整数
        if [[ "$NodeID" =~ ^[0-9]+$ ]]; then
            break
        else
            echo "错误：请输入正确的数字作为Node ID。"
        fi
    done

    echo -e "${yellow}请选择节点传输协议：${plain}"
    echo -e "${green}0. 自动识别（推荐，使用面板中该节点的协议，避免与面板配置冲突）${plain}"
    echo -e "${green}1. Shadowsocks${plain}"
    echo -e "${green}2. Vless${plain}"
    echo -e "${green}3. Vmess${plain}"
    echo -e "${green}4. Hysteria${plain}"
    echo -e "${green}5. Hysteria2${plain}"
    echo -e "${green}6. Trojan${plain}"  
    echo -e "${green}7. Tuic${plain}"
    echo -e "${green}8. AnyTLS${plain}"
    read -rp "请输入 (默认 0)：" NodeType
    case "$NodeType" in
        0 | "" ) NodeType="" ;;
        1 ) NodeType="shadowsocks" ;;
        2 ) NodeType="vless" ;;
        3 ) NodeType="vmess" ;;
        4 ) NodeType="hysteria" ;;
        5 ) NodeType="hysteria2" ;;
        6 ) NodeType="trojan" ;;
        7 ) NodeType="tuic" ;;
        8 ) NodeType="anytls" ;;
        * ) NodeType="shadowsocks" ;;
    esac
    fi
    fastopen=true
    if [ "$NodeType" == "vless" ]; then
        read -rp "请选择是否为reality节点？(y/n)" isreality
    elif [ "$NodeType" == "hysteria" ] || [ "$NodeType" == "hysteria2" ] || [ "$NodeType" == "tuic" ] || [ "$NodeType" == "anytls" ]; then
        fastopen=false
        istls="y"
    fi

    if [[ "$isreality" != "y" && "$isreality" != "Y" &&  "$istls" != "y" ]]; then
        read -rp "请选择是否进行TLS配置？(y/n)" istls
    fi

    certmode="none"
    certdomain="example.com"
    certfile="/etc/FNode/fullchain.cer"
    keyfile="/etc/FNode/cert.key"
    if [[ "$isreality" != "y" && "$isreality" != "Y" && ( "$istls" == "y" || "$istls" == "Y" ) ]]; then
        echo -e "${yellow}请选择证书申请模式：${plain}"
        echo -e "${green}1. http模式自动申请，节点域名已正确解析${plain}"
        echo -e "${green}2. dns模式自动申请，需填入正确域名服务商API参数${plain}"
        echo -e "${green}3. self模式，自签证书${plain}"
        echo -e "${green}4. file模式，使用已有证书文件 (支持自动检测 Caddy 证书)${plain}"
        read -rp "请输入：" certmode
        case "$certmode" in
            1 ) certmode="http" ;;
            2 ) certmode="dns" ;;
            3 ) certmode="self" ;;
            4 ) certmode="file" ;;
            * ) certmode="none" ;;
        esac

        caddy_base_dir="/root/.local/share/caddy/certificates/acme-v02.api.letsencrypt.org-directory"
        if [ "$certmode" == "file" ]; then
            if [ -d "$caddy_base_dir" ]; then
                echo -e "${green}检测到 Caddy 证书目录存在，发现以下已申请证书的域名：${plain}"
                ls -1 "$caddy_base_dir" 2>/dev/null
            fi
            read -rp "请输入节点证书域名 (例如: domain.com)：" certdomain
            caddy_cert="${caddy_base_dir}/${certdomain}/${certdomain}.crt"
            caddy_key="${caddy_base_dir}/${certdomain}/${certdomain}.key"
            if [ -f "$caddy_cert" ] && [ -f "$caddy_key" ]; then
                echo -e "${green}已成功检测并匹配到 Caddy 证书与私钥！${plain}"
                echo -e "${green}CertFile: ${caddy_cert}${plain}"
                echo -e "${green}KeyFile:  ${caddy_key}${plain}"
                certfile="$caddy_cert"
                keyfile="$caddy_key"
            else
                echo -e "${yellow}未在标准 Caddy 目录下检测到该域名的证书文件，请手动输入路径或使用默认路径：${plain}"
                read -rp "请输入证书文件路径 (默认: ${caddy_cert}): " input_certfile
                read -rp "请输入私钥文件路径 (默认: ${caddy_key}): " input_keyfile
                certfile="${input_certfile:-$caddy_cert}"
                keyfile="${input_keyfile:-$caddy_key}"
            fi
        else
            read -rp "请输入节点证书域名(example.com)：" certdomain
            if [ "$certmode" != "http" ]; then
                echo -e "${red}请手动修改配置文件后重启FNode！${plain}"
            fi
        fi
    fi
    ipv6_support=$(check_ipv6_support)
    listen_ip="0.0.0.0"
    disable_ipv6_node="true"
    if [ "$ipv6_support" -eq 1 ]; then
        listen_ip="::"
    fi
    node_config=""
    if [ "$machine_mode" = true ]; then
        panel_fields="\"MachineID\": $MachineID,"
    elif [ -n "$NodeType" ]; then
        panel_fields="\"NodeID\": $NodeID,
            \"NodeType\": \"$NodeType\","
    else
        panel_fields="\"NodeID\": $NodeID,"
    fi
    node_config=$(cat <<EOF
{
            "Core": "$core",
            "ApiHost": "$ApiHost",
            "ApiKey": "$ApiKey",
            $panel_fields
            "Timeout": 30,
            "ListenIP": "$listen_ip",
            "SendIP": "0.0.0.0",
            "DisableIPv6": $disable_ipv6_node,
            "DeviceOnlineMinTraffic": 200,
            "ReportMinTraffic": 0,
            "EnableTFO": $fastopen,
            "EnableSniff": true,
            "Masquerade": "$masquerade_target",
            "CertConfig": {
                "CertMode": "$certmode",
                "RejectUnknownSni": false,
                "CertDomain": "$certdomain",
                "CertFile": "$certfile",
                "KeyFile": "$keyfile",
                "Email": "fnode@github.com",
                "Provider": "cloudflare",
                "DNSEnv": {
                    "EnvName": "env1"
                }
            }
        },
EOF
)
    nodes_config+=("$node_config")
}

generate_config_file() {
    echo -e "${yellow}FNode 配置文件生成向导${plain}"
    echo -e "${red}请阅读以下注意事项：${plain}"
    echo -e "${red}1. 目前该功能正处测试阶段${plain}"
    echo -e "${red}2. 生成的配置文件会保存到 /etc/FNode/config.json${plain}"
    echo -e "${red}3. 原来的配置文件会保存到 /etc/FNode/config.json.bak${plain}"
    echo -e "${red}4. 目前仅部分支持TLS${plain}"
    read -rp "是否继续？(y/n): " continue_prompt
    if [[ "$continue_prompt" =~ ^[Nn][Oo]? ]]; then
        exit 0
    fi

    # 检测 VPS 网络环境 (IPv4 与 IPv6)
    ipv6_support=$(check_ipv6_support)
    if [ "$ipv6_support" -eq 1 ]; then
        echo -e "${green}[网络环境检测] 当前 VPS 具备 IPv4 + IPv6 双栈网络，入站已绑定 [::] 双栈。${plain}"
        echo -e "${green}默认启用 DisableIPv6: true（出站优先/独占 IPv4，彻底杜绝 IPv6 路由绕路与 AAAA DNS 超时）。${plain}"
        disable_ipv6_core="true"
        domain_strategy="prefer_ipv4"
    else
        echo -e "${yellow}[网络环境检测] 当前 VPS 仅具备 IPv4 网络 (未检测到有效公网 IPv6)。${plain}"
        echo -e "${green}已自动配置: DisableIPv6: true，防止客户端本地 IPv6 请求导致连接超时。${plain}"
        disable_ipv6_core="true"
        domain_strategy="prefer_ipv4"
    fi
    
    nodes_config=()
    first_node=true
    core_xray=false
    core_sing=false
    fixed_api_info=false
    check_api=false
    
    while true; do
        if [ "$first_node" = true ]; then
            read -rp "请输入机场网址(https://example.com)：" ApiHost
            read -rp "请输入面板对接API Key：" ApiKey
            read -rp "是否设置固定的机场网址和API Key？(y/n)" fixed_api
            if [ "$fixed_api" = "y" ] || [ "$fixed_api" = "Y" ]; then
                fixed_api_info=true
                echo -e "${red}成功固定地址${plain}"
            fi
            first_node=false
            add_node_config
        else
            read -rp "是否继续添加节点配置？(回车继续，输入n或no退出)" continue_adding_node
            if [[ "$continue_adding_node" =~ ^[Nn][Oo]? ]]; then
                break
            elif [ "$fixed_api_info" = false ]; then
                read -rp "请输入机场网址：" ApiHost
                read -rp "请输入面板对接API Key：" ApiKey
            fi
            add_node_config
        fi
    done

    # 初始化核心配置数组
    cores_config="[
    {
        \"Type\": \"sing\",
        \"Log\": {
            \"Level\": \"warn\",
            \"Timestamp\": true
        },
        \"DisableIPv6\": ${disable_ipv6_core},
        \"DomainStrategy\": \"${domain_strategy}\",
        \"NTP\": {
            \"Enable\": true,
            \"Server\": \"time.apple.com\",
            \"ServerPort\": 0
        },
        \"OriginalPath\": \"/etc/FNode/sing_origin.json\"
    }]"

    # 切换到配置文件目录
    cd /etc/FNode
    
    # 备份旧的配置文件
    [ -f config.json ] && cp -f config.json config.json.bak
    nodes_config_str="${nodes_config[*]}"
    formatted_nodes_config="${nodes_config_str%,}"

    # 创建 config.json 文件
    cat <<EOF > /etc/FNode/config.json
{
    "Log": {
        "Level": "info",
        "Output": ""
    },
    "Cores": $cores_config,
    "Nodes": [$formatted_nodes_config]
}
EOF
    
    # 创建 custom_outbound.json 文件
    cat <<EOF > /etc/FNode/custom_outbound.json
    [
        {
            "tag": "IPv4_out",
            "protocol": "freedom",
            "settings": {
                "domainStrategy": "UseIPv4v6"
            }
        },
        {
            "tag": "IPv6_out",
            "protocol": "freedom",
            "settings": {
                "domainStrategy": "UseIPv6"
            }
        },
        {
            "protocol": "blackhole",
            "tag": "block"
        }
    ]
EOF
    
    # 创建 route.json 文件
    cat <<EOF > /etc/FNode/route.json
    {
        "domainStrategy": "AsIs",
        "rules": [
            {
                "type": "field",
                "outboundTag": "block",
                "ip": [
                    "geoip:private"
                ]
            },
            {
                "type": "field",
                "outboundTag": "block",
                "domain": [
                    "regexp:(api|ps|sv|offnavi|newvector|ulog.imap|newloc)(.map|).(baidu|n.shifen).com",
                    "regexp:(.+.|^)(360|so).(cn|com)",
                    "regexp:(Subject|HELO|SMTP)",
                    "regexp:(torrent|.torrent|peer_id=|info_hash|get_peers|find_node|BitTorrent|announce_peer|announce.php?passkey=)",
                    "regexp:(^.@)(guerrillamail|guerrillamailblock|sharklasers|grr|pokemail|spam4|bccto|chacuo|027168).(info|biz|com|de|net|org|me|la)",
                    "regexp:(.?)(xunlei|sandai|Thunder|XLLiveUD)(.)",
                    "regexp:(..||)(dafahao|mingjinglive|botanwang|minghui|dongtaiwang|falunaz|epochtimes|ntdtv|falundafa|falungong|wujieliulan|zhengjian).(org|com|net)",
                    "regexp:(ed2k|.torrent|peer_id=|announce|info_hash|get_peers|find_node|BitTorrent|announce_peer|announce.php?passkey=|magnet:|xunlei|sandai|Thunder|XLLiveUD|bt_key)",
                    "regexp:(.+.|^)(360).(cn|com|net)",
                    "regexp:(.*.||)(guanjia.qq.com|qqpcmgr|QQPCMGR)",
                    "regexp:(.*.||)(rising|kingsoft|duba|xindubawukong|jinshanduba).(com|net|org)",
                    "regexp:(.*.||)(netvigator|torproject).(com|cn|net|org)",
                    "regexp:(..||)(visa|mycard|gash|beanfun|bank).",
                    "regexp:(.*.||)(gov|12377|12315|talk.news.pts.org|creaders|zhuichaguoji|efcc.org|cyberpolice|aboluowang|tuidang|epochtimes|zhengjian|110.qq|mingjingnews|inmediahk|xinsheng|breakgfw|chengmingmag|jinpianwang|qi-gong|mhradio|edoors|renminbao|soundofhope|xizang-zhiye|bannedbook|ntdtv|12321|secretchina|dajiyuan|boxun|chinadigitaltimes|dwnews|huaglad|oneplusnews|epochweekly|cn.rfi).(cn|com|org|net|club|net|fr|tw|hk|eu|info|me)",
                    "regexp:(.*.||)(miaozhen|cnzz|talkingdata|umeng).(cn|com)",
                    "regexp:(.*.||)(mycard).(com|tw)",
                    "regexp:(.*.||)(gash).(com|tw)",
                    "regexp:(.bank.)",
                    "regexp:(.*.||)(pincong).(rocks)",
                    "regexp:(.*.||)(taobao).(com)",
                    "regexp:(.*.||)(laomoe|jiyou|ssss|lolicp|vv1234|0z|4321q|868123|ksweb|mm126).(com|cloud|fun|cn|gs|xyz|cc)",
                    "regexp:(flows|miaoko).(pages).(dev)"
                ]
            },
            {
                "type": "field",
                "outboundTag": "block",
                "ip": [
                    "127.0.0.1/32",
                    "10.0.0.0/8",
                    "fc00::/7",
                    "fe80::/10",
                    "172.16.0.0/12"
                ]
            },
            {
                "type": "field",
                "outboundTag": "block",
                "protocol": [
                    "bittorrent"
                ]
            }
        ]
    }
EOF

    # 创建 sing_origin.json 文件（FNode 默认出站与路由，与内置默认一致）
    cat <<'EOF' > /etc/FNode/sing_origin.json
{
  "outbounds": [
    {
      "tag": "direct",
      "type": "direct",
      "domain_strategy": "prefer_ipv4"
    },
    {
      "tag": "direct6",
      "type": "direct",
      "domain_strategy": "prefer_ipv6"
    },
    {
      "type": "block",
      "tag": "block"
    }
  ],
  "route": {
    "auto_detect_interface": true,
    "rules": [
      {
        "ip_is_private": true,
        "outbound": "block"
      },
      {
        "protocol": [
          "bittorrent"
        ],
        "outbound": "block"
      },
      {
        "port": [
          25,
          465,
          587
        ],
        "network": [
          "tcp"
        ],
        "outbound": "block"
      },
      {
        "domain_regex": [
          "(api|ps|sv|offnavi|newvector|ulog.imap|newloc)(.map|).(baidu|n.shifen).com",
          "(.+.|^)(360|so).(cn|com)",
          "(Subject|HELO|SMTP)",
          "(torrent|.torrent|peer_id=|info_hash|get_peers|find_node|BitTorrent|announce_peer|announce.php?passkey=)",
          "(^.@)(guerrillamail|guerrillamailblock|sharklasers|grr|pokemail|spam4|bccto|chacuo|027168).(info|biz|com|de|net|org|me|la)",
          "(.?)(xunlei|sandai|Thunder|XLLiveUD)(.)",
          "(..||)(dafahao|mingjinglive|botanwang|minghui|dongtaiwang|falunaz|epochtimes|ntdtv|falundafa|falungong|wujieliulan|zhengjian).(org|com|net)",
          "(ed2k|.torrent|peer_id=|announce|info_hash|get_peers|find_node|BitTorrent|announce_peer|announce.php?passkey=|magnet:|xunlei|sandai|Thunder|XLLiveUD|bt_key)",
          "(.+.|^)(360).(cn|com|net)",
          "(.*.||)(guanjia.qq.com|qqpcmgr|QQPCMGR)",
          "(.*.||)(rising|kingsoft|duba|xindubawukong|jinshanduba).(com|net|org)",
          "(.*.||)(netvigator|torproject).(com|cn|net|org)",
          "(..||)(visa|mycard|gash|beanfun).",
          "(.*.||)(gov|12377|12315|talk.news.pts.org|creaders|zhuichaguoji|efcc.org|cyberpolice|aboluowang|tuidang|epochtimes|zhengjian|110.qq|mingjingnews|inmediahk|xinsheng|breakgfw|chengmingmag|jinpianwang|qi-gong|mhradio|edoors|renminbao|soundofhope|xizang-zhiye|bannedbook|ntdtv|12321|secretchina|dajiyuan|boxun|chinadigitaltimes|dwnews|huaglad|oneplusnews|epochweekly|cn.rfi).(cn|com|org|net|club|net|fr|tw|hk|eu|info|me)",
          "(.*.||)(miaozhen|cnzz|talkingdata|umeng).(cn|com)",
          "(.*.||)(mycard).(com|tw)",
          "(.*.||)(gash).(com|tw)",
          "(.*.||)(pincong).(rocks)",
          "(.*.||)(taobao).(com)",
          "(.*.||)(laomoe|jiyou|ssss|lolicp|vv1234|0z|4321q|868123|ksweb|mm126).(com|cloud|fun|cn|gs|xyz|cc)",
          "(flows|miaoko).(pages).(dev)"
        ],
        "outbound": "block"
      },
      {
        "outbound": "direct",
        "network": [
          "udp",
          "tcp"
        ]
      }
    ]
  }
}
EOF

    echo -e "${green}FNode 配置文件生成完成，正在重新启动 FNode 服务${plain}"
    restart 0
    before_show_menu
}

# 放开防火墙端口
open_ports() {
    systemctl stop firewalld.service 2>/dev/null
    systemctl disable firewalld.service 2>/dev/null
    setenforce 0 2>/dev/null
    ufw disable 2>/dev/null
    iptables -P INPUT ACCEPT 2>/dev/null
    iptables -P FORWARD ACCEPT 2>/dev/null
    iptables -P OUTPUT ACCEPT 2>/dev/null
    iptables -t nat -F 2>/dev/null
    iptables -t mangle -F 2>/dev/null
    iptables -F 2>/dev/null
    iptables -X 2>/dev/null
    porthop_apply   # the flush above also dropped the port hopping redirects
    netfilter-persistent save 2>/dev/null
    echo -e "${green}放开防火墙端口成功！${plain}"
}

# ---- port hopping helpers (tested by conf/porthop_script_test.go) ----
# iptables rules live in memory only. The ranges are kept in PORTHOP_CONF and a small
# service puts them back at boot and at every FNode start (`FNode porthop apply`).
PORTHOP_CONF="/etc/FNode/porthop.conf"   # one "10000:20000 443" per line
PORTHOP_UNIT="/etc/systemd/system/FNode-porthop.service"
PORTHOP_INIT="/etc/init.d/FNode-porthop"

# porthop_range <10000-20000|10000:20000>: the range as 10000:20000, fails when invalid
porthop_range() {
    [[ "$1" =~ ^([1-9][0-9]{0,4})[:-]([1-9][0-9]{0,4})$ ]] || return 1
    ((BASH_REMATCH[1] < BASH_REMATCH[2] && BASH_REMATCH[2] <= 65535)) || return 1
    printf '%s:%s' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
}

porthop_port() { [[ "$1" =~ ^[1-9][0-9]{0,4}$ ]] && (($1 <= 65535)); }

# porthop_redirect <iptables|ip6tables> <range> <port>: add the redirect unless it is
# there; the same range sent to another port is dropped, the first rule would win
porthop_redirect() {
    local tool="$1" range="$2" port="$3" old
    while read -r old; do
        [[ -z "$old" || "$old" == "$port" ]] || "$tool" -w -t nat -D PREROUTING -p udp --dport "$range" -j REDIRECT --to-ports "$old"
    done < <("$tool" -w -t nat -S PREROUTING 2>/dev/null | sed -n "s/^-A PREROUTING -p udp -m udp --dport ${range} -j REDIRECT --to-ports \([0-9]*\)\$/\1/p")
    "$tool" -w -t nat -C PREROUTING -p udp --dport "$range" -j REDIRECT --to-ports "$port" 2>/dev/null ||
        "$tool" -w -t nat -A PREROUTING -p udp --dport "$range" -j REDIRECT --to-ports "$port"
}

# porthop_ensure <range> <port>: IPv4 must work, IPv6 is best effort
porthop_ensure() {
    if ! command -v iptables &>/dev/null; then
        echo -e "${red}缺少 iptables，请先安装: apt install iptables / yum install iptables / apk add iptables ip6tables${plain}"
        return 1
    fi
    porthop_redirect iptables "$1" "$2" || return 1
    if command -v ip6tables &>/dev/null; then porthop_redirect ip6tables "$1" "$2" 2>/dev/null; fi
    return 0
}

# porthop_apply: put every saved redirect back
porthop_apply() {
    local r port range rc=0
    [[ -f "$PORTHOP_CONF" ]] || return 0
    while read -r r port _; do
        [[ -z "$r" || "$r" == \#* ]] && continue
        if ! range=$(porthop_range "$r") || ! porthop_port "$port"; then
            echo -e "${red}${PORTHOP_CONF} 中的无效行已忽略: ${r} ${port}${plain}"
            rc=1
            continue
        fi
        porthop_ensure "$range" "$port" || rc=1
    done < "$PORTHOP_CONF"
    return $rc
}

# porthop_service_on: run porthop_apply at boot, before FNode, and at each FNode start
porthop_service_on() {
    if [[ x"${release}" == x"alpine" ]]; then
        cat > "$PORTHOP_INIT" <<'EOF' || return 1
#!/sbin/openrc-run
description="FNode UDP port hopping redirects"

depend() {
        after net firewall iptables ip6tables nftables
        before FNode
}

start() {
        ebegin "Restoring the UDP port hopping redirects"
        /usr/bin/FNode porthop apply
        eend $?
}
EOF
        chmod +x "$PORTHOP_INIT" && rc-update add FNode-porthop default >/dev/null
        return
    fi
    # no RemainAfterExit: the unit goes back to inactive, so every FNode start runs it again
    cat > "$PORTHOP_UNIT" <<'EOF' || return 1
[Unit]
Description=FNode UDP port hopping redirects
After=network.target netfilter-persistent.service iptables.service ip6tables.service nftables.service firewalld.service ufw.service
Before=FNode.service

[Service]
Type=oneshot
ExecStart=/usr/bin/FNode porthop apply
TimeoutStartSec=60

[Install]
WantedBy=multi-user.target FNode.service
EOF
    systemctl daemon-reload && systemctl enable FNode-porthop.service >/dev/null 2>&1
}

porthop_service_off() {
    if [[ -f "$PORTHOP_INIT" ]]; then
        rc-update del FNode-porthop default >/dev/null 2>&1
        rm -f "$PORTHOP_INIT"
    fi
    if [[ -f "$PORTHOP_UNIT" ]]; then
        systemctl disable FNode-porthop.service >/dev/null 2>&1
        rm -f "$PORTHOP_UNIT"
        systemctl daemon-reload
    fi
    return 0
}

# porthop_save: where iptables-persistent is installed, keep its copy in step
porthop_save() {
    if command -v netfilter-persistent &>/dev/null; then netfilter-persistent save >/dev/null 2>&1; fi
    return 0
}

# porthop_add <range> <port>: redirect now, remember it, restore it at boot
porthop_add() {
    local range port="$2" keep=""
    if ! range=$(porthop_range "$1"); then
        echo -e "${red}端口范围无效: $1 (例如: 10000:20000 或 10000-20000)${plain}"
        return 1
    fi
    if ! porthop_port "$port"; then
        echo -e "${red}监听端口无效: ${port}${plain}"
        return 1
    fi
    if ! porthop_ensure "$range" "$port"; then
        echo -e "${red}添加 UDP 端口转发失败: ${range} -> ${port}${plain}"
        return 1
    fi
    [[ -f "$PORTHOP_CONF" ]] && keep=$(awk -v r="$range" '{ k = $1; sub(/-/, ":", k) } k != r' "$PORTHOP_CONF")
    if ! { mkdir -p "${PORTHOP_CONF%/*}" && printf '%s\n' ${keep:+"$keep"} "${range} ${port}" > "${PORTHOP_CONF}.tmp" &&
        mv -f "${PORTHOP_CONF}.tmp" "$PORTHOP_CONF" && porthop_service_on; }; then
        echo -e "${red}转发已生效，但无法设置开机恢复，重启 VPS 后会丢失: ${range} -> ${port}${plain}"
        return 1
    fi
    porthop_save
    echo -e "${green}成功配置 UDP 端口转发: ${range} -> ${port} (重启 VPS 后自动恢复)${plain}"
}

# porthop_forget: remove the saved redirects, their file and the service
porthop_forget() {
    local r port range tool
    if [[ -f "$PORTHOP_CONF" ]]; then
        while read -r r port _; do
            range=$(porthop_range "$r") && porthop_port "$port" || continue
            for tool in iptables ip6tables; do
                "$tool" -w -t nat -D PREROUTING -p udp --dport "$range" -j REDIRECT --to-ports "$port" 2>/dev/null
            done
        done < "$PORTHOP_CONF"
        rm -f "$PORTHOP_CONF"
        porthop_save
    fi
    porthop_service_off
}

porthop_show() {
    echo -e "${green}=== 已保存的转发 (重启后自动恢复) ===${plain}"
    if [[ -s "$PORTHOP_CONF" ]]; then
        cat "$PORTHOP_CONF"
    else
        echo -e "${yellow}无。下面若有手动或旧版脚本添加的规则，重启后可能丢失，请用选项 2 重新添加一次。${plain}"
    fi
    echo -e "${green}=== iptables NAT PREROUTING 规则 ===${plain}"
    iptables -t nat -L PREROUTING -n -v --line-numbers 2>/dev/null
    if command -v ip6tables &>/dev/null; then
        echo -e "${green}=== ip6tables NAT PREROUTING 规则 ===${plain}"
        ip6tables -t nat -L PREROUTING -n -v --line-numbers 2>/dev/null
    fi
}

# porthop_run [add <range> [port]|apply|show]: no argument opens the menu
porthop_run() {
    case "$1" in
        "") setup_hy2_port_hopping ;;
        add) porthop_add "$2" "${3:-443}" ;;
        apply) porthop_apply ;;
        show|list) porthop_show ;;
        *) echo "用法: FNode porthop [add 端口范围 [监听端口]|apply|show]"; return 1 ;;
    esac
}
# ---- end port hopping helpers ----

# Hysteria 2 多端口/端口跳跃 (Port Hopping) NAT 转发设置
setup_hy2_port_hopping() {
    echo -e "${green}=== Hysteria 2 多端口/跳跃 NAT 转发配置 ===${plain}"
    echo -e "${yellow}说明: 将客户端跳跃端口范围 (例如: 10000:20000) 自动转发重定向到 FNode 实际监听端口 (例如: 443)${plain}"
    echo -e " 1. 查看当前 UDP 端口转发规则"
    echo -e " 2. 添加/更新 UDP 端口跳跃转发规则"
    echo -e " 3. 清理所有 NAT 端口转发规则"
    echo -e " 0. 返回主菜单"
    read -rp "请输入选项 [0-3]: " opt
    case "$opt" in
        1)
            porthop_show
            ;;
        2)
            read -rp "请输入 FNode 实际监听的 UDP 端口 (默认: 443): " s_port
            [[ -z "$s_port" ]] && s_port="443"
            read -rp "请输入客户端跳跃端口范围 (例如: 10000:20000 或 10000-20000): " c_range
            if [[ -z "$c_range" ]]; then
                echo -e "${red}端口范围不能为空！${plain}"
                return
            fi
            porthop_add "$c_range" "$s_port"
            ;;
        3)
            echo -e "${yellow}正在清除 NAT PREROUTING 端口转发规则...${plain}"
            porthop_forget   # or the next boot brings them back
            iptables -t nat -F PREROUTING 2>/dev/null
            if command -v ip6tables &>/dev/null; then
                ip6tables -t nat -F PREROUTING 2>/dev/null
            fi
            if command -v netfilter-persistent &>/dev/null; then
                netfilter-persistent save 2>/dev/null
            fi
            echo -e "${green}端口转发规则已清理！${plain}"
            ;;
        *)
            return
            ;;
    esac
}

# ---- caddy install helpers (tested by conf/caddy_install_test.go) ----

# caddy_has_cf [binary]: the binary exists and was built with the Cloudflare DNS
# module (a standard Caddy cannot parse `dns cloudflare` in a Caddyfile)
caddy_has_cf() {
    local bin="${1:-caddy}"
    command -v "$bin" >/dev/null 2>&1 || return 1
    "$bin" list-modules 2>/dev/null | grep -q '^dns\.providers\.cloudflare$'
}

# caddy_mask: stdin -> stdout with the Cloudflare token (when known) hidden
caddy_mask() {
    local tok=""
    [[ -f /etc/caddy/caddy.env ]] && tok=$(grep -E '^CLOUDFLARE_API_TOKEN=' /etc/caddy/caddy.env 2>/dev/null | cut -d '=' -f2-)
    tok="${cf_token:-$tok}"
    if [[ -n "$tok" ]]; then
        TOK="$tok" awk '{ t = ENVIRON["TOK"]; while ((i = index($0, t)) > 0) $0 = substr($0, 1, i - 1) "***" substr($0, i + length(t)); print }'
    else
        cat
    fi
}

# caddy_try_download <dest> <url>: one source, with retries (HTTP/1.1 avoids the
# "connection reset" seen on some paths); the file must run and carry the module
caddy_try_download() {
    local dest="$1" url="$2"
    rm -f "$dest"
    echo -e "${yellow}caddyserver.com 正在服务器端为您编译带 Cloudflare 模块的 Caddy，开头 10-60 秒可能没有数据，请耐心等待 (最长 5 分钟)...${plain}"
    curl -4 -fL --retry 5 --retry-all-errors --retry-delay 3 --connect-timeout 15 -m 300 -sS -o "$dest" "$url" || return 1
    # a real build is ~40 MB; anything under 10 MB is an error page or a cut download
    [[ "$(wc -c < "$dest" 2>/dev/null | tr -d ' ')" -gt 10000000 ]] || return 1
    chmod +x "$dest"
    caddy_has_cf "$dest"
}

# caddy_fetch_cf <dest>: get a Caddy build with dns.providers.cloudflare into
# <dest>, from (in order) CADDY_CF_BIN / CADDY_CF_URL, the official download API
# (twice, the second with a cache-buster), and xcaddy / go when installed.
caddy_fetch_cf() {
    local dest="$1" arch="${caddy_arch:-amd64}" api="https://caddyserver.com/api/download"
    if [[ -n "${CADDY_CF_BIN:-}" ]]; then
        if [[ -f "$CADDY_CF_BIN" ]] && cp -f "$CADDY_CF_BIN" "$dest" && chmod +x "$dest" && caddy_has_cf "$dest"; then return 0; fi
        echo -e "${red}CADDY_CF_BIN=${CADDY_CF_BIN} 不是带 Cloudflare 模块的 Caddy。${plain}"
    fi
    if [[ -n "${CADDY_CF_URL:-}" ]]; then
        echo -e "尝试 CADDY_CF_URL ..."
        caddy_try_download "$dest" "$CADDY_CF_URL" && return 0
        echo -e "${red}CADDY_CF_URL 下载失败或不含 Cloudflare 模块。${plain}"
    fi
    echo -e "尝试官方下载接口 ..."
    caddy_try_download "$dest" "${api}?os=linux&arch=${arch}&p=github.com%2Fcaddy-dns%2Fcloudflare" && return 0
    echo -e "${yellow}第一次失败，换一个请求再试 ...${plain}"
    sleep 3
    caddy_try_download "$dest" "${api}?os=linux&arch=${arch}&p=github.com%2Fcaddy-dns%2Fcloudflare&idempotency=${RANDOM}${RANDOM}" && return 0
    if command -v xcaddy >/dev/null 2>&1 || command -v go >/dev/null 2>&1; then
        echo -e "尝试用 xcaddy 本地编译 (需要几分钟) ..."
        local xc="xcaddy"
        if ! command -v xcaddy >/dev/null 2>&1; then
            GOBIN=/tmp/fnode-xcaddy go install github.com/caddyserver/xcaddy/cmd/xcaddy@latest >/dev/null 2>&1 && xc=/tmp/fnode-xcaddy/xcaddy
        fi
        "$xc" build --with github.com/caddy-dns/cloudflare --output "$dest" >/dev/null 2>&1 && chmod +x "$dest" && caddy_has_cf "$dest" && return 0
    fi
    # last resort: ask for a URL or a local path when run from a terminal
    if [[ -t 0 && -z "${CADDY_CF_ASKED:-}" ]]; then
        CADDY_CF_ASKED=1
        read -rp "自动获取失败。请输入带 Cloudflare 模块的 Caddy 的下载链接或本地路径 [回车放弃]: " src
        if [[ "$src" == http* ]]; then
            caddy_try_download "$dest" "$src" && return 0
        elif [[ -n "$src" && -f "$src" ]]; then
            cp -f "$src" "$dest" && chmod +x "$dest" && caddy_has_cf "$dest" && return 0
        fi
    fi
    return 1
}

# caddy_openrc_unit [old]: the OpenRC service file (Alpine). "old" is the one written
# up to 2026.12.23: it never loaded caddy.env, so Caddy exited right after the start.
caddy_openrc_unit() {
    cat <<'EOF'
#!/sbin/openrc-run

name="caddy"
description="Caddy web server"

command="/usr/bin/caddy"
command_args="run --config /etc/caddy/Caddyfile"
command_user="root"
pidfile="/run/caddy.pid"
command_background="yes"

depend() {
    need net
}
EOF
    [[ "$1" == "old" ]] && return 0
    cat <<'EOF'

# Put the KEY=value lines of caddy.env (the Cloudflare token) into Caddy's environment
# at every start. They are data and are never run as shell code. Only upper-case names
# are taken: the others, PATH and RC_* could change how this service itself runs.
start_pre() {
    local line key
    [ -f /etc/caddy/caddy.env ] || return 0
    while IFS= read -r line || [ -n "$line" ]; do
        key="${line%%=*}"
        case "$line" in *=*) ;; *) continue ;; esac
        case "$key" in ''|[0-9]*|*[!A-Z0-9_]*|PATH|IFS|ENV|LD_*|RC_*) continue ;; esac
        export "$key=${line#*=}"
    done < /etc/caddy/caddy.env
    return 0
}
EOF
}

# caddy_fix_openrc_unit: replace the service file an older FNode wrote. Any other file
# is only reported, unless it already mentions caddy.env.
caddy_fix_openrc_unit() {
    local unit=/etc/init.d/caddy now
    [[ -f "$unit" ]] || return 0
    now=$(cat "$unit")
    [[ "$now" != "$(caddy_openrc_unit)" ]] || return 0
    if [[ "$now" == "$(caddy_openrc_unit old)" ]]; then
        if caddy_openrc_unit > "$unit" && chmod +x "$unit"; then
            echo -e "${yellow}已修复 ${unit}: 启动时会读取 /etc/caddy/caddy.env (旧版本没有读取 Token，Caddy 启动后会立即退出)。${plain}"
            return 0
        fi
        echo -e "${red}无法写入 ${unit}。${plain}"
        return 1
    fi
    [[ "$now" == *"caddy.env"* ]] && return 0
    echo -e "${yellow}${unit} 不是 FNode 写入的内容 (手动修改过或来自其他软件包)，没有改动。它没有读取 /etc/caddy/caddy.env，Caddy 可能因缺少 Cloudflare Token 而无法启动。${plain}"
    echo -e "${yellow}请自行在该文件中加载 caddy.env；或删除该文件后运行 FNode install_caddy，由 FNode 重新生成。${plain}"
}

# caddy_fix_unit: drop `--environ` from the systemd unit's ExecStart (it prints
# every environment variable, the Cloudflare token included, into the journal);
# on Alpine repair the OpenRC service instead
caddy_fix_unit() {
    if [[ x"${release}" == x"alpine" ]]; then
        caddy_fix_openrc_unit
        return
    fi
    local unit=/etc/systemd/system/caddy.service
    [[ -f "$unit" ]] || return 0
    grep -q -- 'caddy run --environ' "$unit" || return 0
    sed -i 's/caddy run --environ /caddy run /' "$unit"
    systemctl daemon-reload >/dev/null 2>&1
    echo -e "${yellow}已从 caddy.service 去掉 --environ。旧日志 (journalctl -u caddy) 可能含有 Cloudflare API Token：请在 Cloudflare 重新生成 Token，并执行 journalctl --rotate && journalctl --vacuum-time=1s 清理。${plain}"
}

# caddy_read_secret <prompt>: read a secret from the terminal into CADDY_SECRET.
# The prompt gets its own line; the input line under it is redrawn on every key
# (and every pasted character) as first 5 + **** + last 5 characters and the
# length, so a paste can be checked at a glance. That line is short, so it never
# wraps on a narrow terminal. Backspace works, Enter (or a pasted newline) ends.
caddy_read_secret() {
    local c s="" junk
    printf '%s\n' "$1" >&2
    printf '  > ' >&2
    while IFS= read -rsn1 c; do
        if [[ -z "$c" || "$c" == $'\r' ]]; then break; fi
        if [[ "$c" == $'\177' || "$c" == $'\b' ]]; then
            [[ -n "$s" ]] && s="${s%?}"
        elif [[ "$c" == $'\e' ]]; then
            read -rsn2 -t 0.05 junk
            continue
        else
            s+="$c"
        fi
        if [[ -n "$s" ]]; then
            printf '\r\033[K  > %s (%d)' "$(caddy_mask_token "$s")" "${#s}" >&2
        else
            printf '\r\033[K  > ' >&2
        fi
    done
    printf '\n' >&2
    CADDY_SECRET="$s"
}

# caddy_clean_token <text>: drop whitespace, CR, quotes, braces and a pasted
# CLOUDFLARE_API_TOKEN= prefix; a mobile paste often carries such characters
caddy_clean_token() {
    local t="$1"
    t="${t#CLOUDFLARE_API_TOKEN=}"
    t=$(printf '%s' "$t" | tr -d '[:space:]\r"'"'"'{}')
    printf '%s' "$t"
}

# caddy_mask_token <token>: first 5 + **** + last 5 characters, so the person can
# check what was entered; a token of 12 characters or fewer is shown as stars only
caddy_mask_token() {
    local t="$1"
    if (( ${#t} <= 12 )); then printf '%s' "$(printf '%*s' "${#t}" '' | tr ' ' '*')"; return 0; fi
    printf '%s****%s' "${t:0:5}" "${t: -5}"
}

# caddy_token_legacy <token>: the old format, 35-50 chars of [A-Za-z0-9_-], which
# every version of the Caddy cloudflare module accepts
caddy_token_legacy() {
    [[ "$1" =~ ^[A-Za-z0-9_-]{35,50}$ ]]
}

# caddy_token_ok <token>: the old format, or Cloudflare's new one (cfut_ user /
# cfat_ account token, 40 chars and a checksum: 53 in all). Same rules as the
# Caddy cloudflare module v0.2.4+. Explains the problem without printing the token.
caddy_token_ok() {
    local t="$1" bad
    if caddy_token_legacy "$t" || [[ "$t" =~ ^cf(ut|at)_[A-Za-z0-9_-]{32,256}$ ]]; then return 0; fi
    bad=$(printf '%s' "$t" | tr -d 'A-Za-z0-9_-' | wc -c)
    echo -e "${red}Token 格式不对: 长度 ${#t} (旧格式约 40 位；新格式以 cfut_ 或 cfat_ 开头，约 53 位)，非法字符 ${bad} 个。${plain}" >&2
    echo -e "${yellow}请在 Cloudflare 复制完整的 API Token (不是 Global API Key，不要带引号/空格/花括号)。${plain}" >&2
    return 1
}

# caddy_with_env <command...>: run it in a subshell with caddy.env in the environment
caddy_with_env() (
    if [[ -f /etc/caddy/caddy.env ]]; then
        while IFS='=' read -r k v; do [[ "$k" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] && export "$k=$v"; done < /etc/caddy/caddy.env
    fi
    "$@"
)

# caddy_validate [file]: caddy validate on /etc/caddy/Caddyfile (or a copy of it) with
# the saved token in the environment; prints Caddy's (masked) error on failure
caddy_validate() {
    local out rc
    out=$(caddy_with_env caddy validate --config "${1:-/etc/caddy/Caddyfile}" --adapter caddyfile 2>&1)
    rc=$?
    if [[ $rc -ne 0 ]]; then
        echo "$out" | caddy_mask
    fi
    return $rc
}

# caddy_restart_checked: restart the service and make sure it is running; on
# failure show the masked last journal lines. Returns non-zero when it is not.
caddy_restart_checked() {
    if [[ x"${release}" == x"alpine" ]]; then
        service caddy restart >/dev/null 2>&1
        # OpenRC reports "started" at once, so watch for a Caddy that exits a little later
        local i
        for i in 1 2 3 4 5; do
            sleep 1
            service caddy status >/dev/null 2>&1 && continue
            echo -e "${red}Caddy 服务未运行 (service caddy status): 没有启动，或启动后退出。查看原因: caddy validate --config /etc/caddy/Caddyfile --envfile /etc/caddy/caddy.env${plain}"
            return 1
        done
        return 0
    fi
    systemctl restart caddy >/dev/null 2>&1
    sleep 2
    if systemctl is-active --quiet caddy; then return 0; fi
    echo -e "${red}Caddy 服务未能启动 (systemctl is-active caddy 不是 active)。最近日志:${plain}"
    local jlog bind_port holder
    jlog=$(journalctl -u caddy -n 30 --no-pager 2>&1 | caddy_mask)
    echo "$jlog"
    bind_port=$(echo "$jlog" | grep -o 'listen tcp [^ ]*: bind: address already in use' | tail -1 | sed -E 's/^listen tcp [^ ]*:([0-9]+):.*/\1/')
    if [[ -n "$bind_port" ]]; then
        holder=$(caddy_port_conflict "$bind_port")
        echo -e "${yellow}原因: 端口 ${bind_port} 已被其他程序占用${holder:+ (${holder})}。${plain}"
        echo -e "${yellow}查看: ss -ltnp | grep ':${bind_port} '    解决: FNode caddy-port 8443 (Caddy 改用 8443，443 留给 FNode / nginx)${plain}"
    fi
    return 1
}

# caddy_ensure: Caddy with the Cloudflare module is installed, else (re)install it.
# A Caddy without the module is replaced (the old binary is kept as caddy.bak-*).
caddy_ensure() {
    if caddy_has_cf caddy; then
        caddy_fix_unit
        return 0
    fi
    if command -v caddy >/dev/null 2>&1; then
        echo -e "${yellow}已安装的 Caddy 不含 dns.providers.cloudflare 模块 (标准版)，需要换成带 Cloudflare 模块的版本。${plain}"
    else
        echo -e "${yellow}未检测到 Caddy，正在为您自动安装 Caddy...${plain}"
    fi
    install_caddy || return 1
    caddy_has_cf caddy
}

# caddy_rejects_new_token [binary]: true when its cloudflare module is older than
# v0.2.4 and refuses cfut_/cfat_ tokens. Asks Caddy itself, with a made-up token
# (nothing is sent to Cloudflare); any other error does not count as a refusal.
caddy_rejects_new_token() {
    local bin="${1:-caddy}" d out
    d=$(mktemp -d /tmp/caddy-probe.XXXXXX) || return 1
    printf '%s' '{"apps":{"tls":{"automation":{"policies":[{"subjects":["example.com"],"issuers":[{"module":"acme","challenges":{"dns":{"provider":{"name":"cloudflare","api_token":"cfut_000000000000000000000000000000000000000000000000"}}}}]}]}}}}' > "$d/probe.json"
    out=$(XDG_DATA_HOME="$d" XDG_CONFIG_HOME="$d" "$bin" validate --config "$d/probe.json" 2>&1)
    rm -rf "$d"
    [[ "$out" == *"appears invalid"* ]]
}

# caddy_is_active: the caddy service is running
caddy_is_active() {
    if [[ x"${release}" == x"alpine" ]]; then
        service caddy status >/dev/null 2>&1
    else
        systemctl is-active --quiet caddy
    fi
}

# caddy_ensure_token_support <token>: a new-format token needs a Caddy whose
# cloudflare module knows it; an older build is replaced. A Caddy that was running
# is started again with its current config, so a later abort leaves no outage.
caddy_ensure_token_support() {
    caddy_token_legacy "$1" && return 0
    caddy_rejects_new_token caddy || return 0
    echo -e "${yellow}已安装的 Caddy 的 Cloudflare 模块太旧 (低于 v0.2.4)，不支持 cfut_/cfat_ 新格式 Token，正在更新 Caddy...${plain}"
    local was_active=""
    caddy_is_active && was_active=1
    install_caddy || return 1
    if [[ -n "$was_active" ]]; then
        caddy_restart_checked || return 1
    fi
    if caddy_rejects_new_token caddy; then
        echo -e "${red}更新后的 Caddy ($(command -v caddy)) 仍不支持新格式 Token。请检查 CADDY_CF_BIN / CADDY_CF_URL 是否为旧版本，或 PATH 中是否有另一个 caddy。${plain}"
        return 1
    fi
}

# 安装 Caddy (集成 Cloudflare DNS 模块)
install_caddy() {
    echo -e "${green}开始安装 Caddy (包含 Cloudflare DNS 模块)...${plain}"
    case "$(uname -m)" in
        x86_64|amd64) caddy_arch="amd64" ;;
        aarch64|arm64) caddy_arch="arm64" ;;
        s390x) caddy_arch="s390x" ;;
        *) caddy_arch="amd64" ;;
    esac

    mkdir -p /etc/caddy
    local tmpbin
    tmpbin=$(mktemp /tmp/caddy-cf.XXXXXX) || return 1
    if ! caddy_fetch_cf "$tmpbin"; then
        rm -f "$tmpbin"
        echo -e "${red}无法获得带 Cloudflare DNS 模块的 Caddy，已停止 (不会回退到标准版，标准版无法申请 DNS 证书)。${plain}"
        echo -e "可以: 1) 稍后重试  2) CADDY_CF_URL=<下载链接> FNode install_caddy  3) CADDY_CF_BIN=<本地文件，例如用 scp 拷到服务器> FNode install_caddy"
        return 1
    fi
    # replace the binary: stop the service first, keep the old binary
    if [[ x"${release}" == x"alpine" ]]; then
        service caddy stop >/dev/null 2>&1
    else
        systemctl stop caddy >/dev/null 2>&1
    fi
    local caddy_bak=""
    if [[ -f /usr/bin/caddy ]]; then
        caddy_bak="/usr/bin/caddy.bak-$(date +%Y%m%d-%H%M%S)"
        cp -f /usr/bin/caddy "$caddy_bak"
    fi
    # "command install" is coreutils install: this script defines its own install() function
    if ! command install -m 755 "$tmpbin" /usr/bin/caddy; then
        echo -e "${red}无法写入 /usr/bin/caddy，安装已中止 (下载的文件保留在 ${tmpbin})。${plain}"
        if [[ -n "$caddy_bak" ]]; then
            cp -f "$caddy_bak" /usr/bin/caddy 2>/dev/null
            if [[ x"${release}" == x"alpine" ]]; then service caddy start >/dev/null 2>&1; else systemctl start caddy >/dev/null 2>&1; fi
        fi
        return 1
    fi
    rm -f "$tmpbin"

    if [[ x"${release}" == x"alpine" ]]; then
        caddy_openrc_unit > /etc/init.d/caddy
        chmod +x /etc/init.d/caddy
        rc-update add caddy default >/dev/null 2>&1
    else
        cat <<EOF > /etc/systemd/system/caddy.service
[Unit]
Description=Caddy
Documentation=https://caddyserver.com/docs/
After=network.target network-online.target
Requires=network-online.target

[Service]
Type=notify
User=root
Group=root
EnvironmentFile=-/etc/caddy/caddy.env
ExecStart=/usr/bin/caddy run --config /etc/caddy/Caddyfile
ExecReload=/usr/bin/caddy reload --config /etc/caddy/Caddyfile --force
TimeoutStopSec=5s
LimitNOFILE=1048576
PrivateTmp=true
ProtectSystem=full
AmbientCapabilities=CAP_NET_ADMIN CAP_NET_BIND_SERVICE

[Install]
WantedBy=multi-user.target
EOF
        systemctl daemon-reload
        systemctl enable caddy >/dev/null 2>&1
    fi
    echo -e "${green}Caddy (含 Cloudflare DNS 模块) 安装完成，服务单元已写入 (尚未启动，配置向导会校验后启动)。${plain}"
}

# ---- end caddy install helpers ----

# ---- caddy https_port helpers (tested by conf/caddy_port_test.go; keep them free of side effects) ----

# caddy_valid_port <p>: a number from 1 to 65535
caddy_valid_port() {
    [[ "$1" =~ ^[0-9]+$ ]] && [ "$1" -ge 1 ] && [ "$1" -le 65535 ]
}

# caddy_current_port <Caddyfile>: the https_port of its global block, empty when
# it has none (Caddy then uses 443)
caddy_current_port() {
    [[ -f "$1" ]] || return 0
    awk '
        function strip(s) { sub(/#.*/, "", s); gsub(/^[ \t\r]+|[ \t\r]+$/, "", s); return s }
        { t = strip($0) }
        state == 0 && t == "" { next }
        state == 0 { if (t != "{") exit; state = 1; depth = 1; next }
        state == 1 {
            if (depth == 1 && t ~ /^https_port[ \t]+[0-9]+$/) { split(t, a, /[ \t]+/); print a[2]; exit }
            n = gsub(/\{/, "{", t); m = gsub(/\}/, "}", t); depth += n - m
            if (depth <= 0) exit
        }
    ' "$1"
}

# caddy_global_state <Caddyfile>: "none" (no global block), "block" (a global
# block that can be edited) or "unsafe" (one this script does not dare to edit)
caddy_global_state() {
    [[ -f "$1" ]] || { echo none; return 0; }
    awk '
        function strip(s) { sub(/#.*/, "", s); gsub(/^[ \t\r]+|[ \t\r]+$/, "", s); return s }
        { t = strip($0) }
        state == 0 && t == "" { next }
        state == 0 {
            if (t == "{") { state = 1; depth = 1; next }
            if (substr(t, 1, 1) == "{") { print "unsafe"; found = 1; exit }
            print "none"; found = 1; exit
        }
        state == 1 {
            n = gsub(/\{/, "{", t); m = gsub(/\}/, "}", t); depth += n - m
            if (depth <= 0) { print "block"; found = 1; exit }
        }
        END { if (!found) print (state == 1 ? "unsafe" : "none") }
    ' "$1"
}

# caddy_global_block <port>: the global options block, nothing for 443
caddy_global_block() {
    [[ "$1" == "443" ]] && return 0
    printf '{\n    https_port %s\n}\n\n' "$1"
}

# caddy_set_https_port <Caddyfile> <port>: make the file's global block say
# https_port <port> (443 removes the option), without ever creating a second
# global block. Returns 1 and leaves the file alone when the existing global
# block cannot be edited safely.
caddy_set_https_port() {
    local file="$1" port="$2" state tmp
    state=$(caddy_global_state "$file")
    tmp=$(mktemp) || return 1
    case "$state" in
        none)
            if [[ "$port" == "443" ]]; then rm -f "$tmp"; return 0; fi
            { caddy_global_block "$port"; cat "$file" 2>/dev/null; } > "$tmp"
            ;;
        block)
            awk -v port="$port" '
                function strip(s) { sub(/#.*/, "", s); gsub(/^[ \t\r]+|[ \t\r]+$/, "", s); return s }
                { line[NR] = $0 }
                END {
                    state = 0
                    for (i = 1; i <= NR; i++) {
                        t = strip(line[i])
                        if (state == 0) { if (t == "") continue; start = i; state = 1; depth = 1; continue }
                        if (state == 1) {
                            if (depth == 1 && t ~ /^https_port[ \t]+[0-9]+$/) port_line = i
                            n = gsub(/\{/, "{", t); m = gsub(/\}/, "}", t); depth += n - m
                            if (depth <= 0) { endi = i; break }
                        }
                    }
                    # 443 restores the default: an https_port-only block goes away entirely
                    drop = 0
                    if (port == 443 && port_line && endi && strip(line[endi]) == "}") {
                        others = 0
                        for (i = start + 1; i < endi; i++) if (i != port_line && strip(line[i]) != "") others++
                        if (!others) drop = 1
                    }
                    for (i = 1; i <= NR; i++) {
                        if (drop && i >= start && i <= endi) { skipblank = 1; continue }
                        if (drop && skipblank && strip(line[i]) == "") continue
                        skipblank = 0
                        if (i == port_line) {
                            if (port != 443) { sub(/https_port[ \t]+[0-9]+/, "https_port " port, line[i]); print line[i] }
                            continue
                        }
                        print line[i]
                        if (i == start && !port_line && port != 443) print "    https_port " port
                    }
                }
            ' "$file" > "$tmp"
            ;;
        *)
            rm -f "$tmp"
            return 1
            ;;
    esac
    cat "$tmp" > "$file"
    rm -f "$tmp"
}

# caddy_port_conflict <port>: names of other programs listening on the port
# (empty when it is free, used by caddy itself, or ss is not available)
caddy_port_conflict() {
    command -v ss &>/dev/null || return 0
    ss -ltnpH 2>/dev/null | awk -v p=":$1" '
        { n = split($4, a, ":"); if (":" a[n] != p) next }
        $0 ~ /users:/ && $0 !~ /"caddy"/ { match($0, /\("[^"]+"/); print substr($0, RSTART + 2, RLENGTH - 3) }
        $0 !~ /users:/ { print "unknown" }
    ' | sort -u | tr '\n' ' '
}

# caddy_first_domain <Caddyfile>: the first site address (outside the global
# block and snippets), without scheme or port; empty when there is none

caddy_first_domain() {
    [[ -f "$1" ]] || return 0
    awk '
        function strip(s) { sub(/#.*/, "", s); gsub(/^[ \t\r]+|[ \t\r]+$/, "", s); return s }
        {
            t = strip($0)
            if (depth == 0 && t != "" && t != "{" && t ~ /\{$/ && t !~ /^\(/ && t !~ /^@/) {
                sub(/[ \t]*\{$/, "", t); split(t, a, /[ \t,]+/)
                d = a[1]; sub(/^[a-z]+:\/\//, "", d); sub(/:[0-9]+$/, "", d)
                if (d != "") { print d; exit }
            }
            n = gsub(/\{/, "{", t); m = gsub(/\}/, "}", t); depth += n - m
        }
    ' "$1"
}

# ---- end caddy https_port helpers ----

# ---- sim page helpers (tested by conf/simpage_test.go) ----
# Sim Page is the separate project that serves the camouflage ("simulate") sites.
# FNode reads its public host list with a read-only token: GET <address>/api/v1/hosts.
# Everything it returns is untrusted: ids, URLs and titles are checked here before
# they reach the terminal, the state files or the Caddyfile. Print API text with
# printf '%s', never with echo -e (a title may contain a literal \033).
SIMPAGE_CONF="/etc/FNode/simpage.conf"        # address and token
SIMPAGE_CACHE="/etc/FNode/simpage-hosts.tsv"  # last good list: id, url, title
SIMPAGE_SITES="/etc/FNode/simpage-sites.tsv"  # domain, mode (site|random), site id or -, url written by FNode
SIMPAGE_LOG="/etc/FNode/simpage-sync.log"     # results of the last syncs

# simpage_conf_get <key>: a value of the connection file
simpage_conf_get() {
    [[ -f "$SIMPAGE_CONF" ]] || return 0
    sed -n "s/^$1=//p" "$SIMPAGE_CONF" 2>/dev/null | head -n 1
}

# simpage_write <file>: stdin -> file, root-only (600), replaced in one step
simpage_write() {
    local f="$1" tmp
    mkdir -p "${f%/*}" || return 1
    tmp=$(mktemp "${f%/*}/.simpage.XXXXXX") || return 1
    if cat > "$tmp" && chmod 600 "$tmp" && mv -f "$tmp" "$f"; then return 0; fi
    rm -f "$tmp"
    return 1
}

simpage_valid_id() { [[ "$1" =~ ^[a-z0-9][a-z0-9-]{0,62}$ ]]; }
simpage_valid_token() { [[ "$1" =~ ^simp_[A-Za-z0-9]{49}$ ]]; }

# simpage_check_url <address>: the normalised Sim Page address on stdout. The token
# is sent there, so plain http is only accepted for this machine itself.
simpage_check_url() {
    local u host
    if [[ "$1" =~ ^http://\[::1\](:[0-9]{1,5})?/*$ ]]; then
        printf 'http://[::1]%s' "${BASH_REMATCH[1]}"
        return 0
    fi
    if ! u=$(caddy_normalize_proxy_dest "$1"); then
        echo -e "${red}Sim Page 地址无效 (需要 https://域名[:端口]，不含路径/空格)。${plain}" >&2
        return 1
    fi
    if [[ "$u" == http://* ]]; then
        host="${u#http://}"; host="${host%%:*}"
        if ! [[ "$host" == "localhost" || "$host" =~ ^127\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$ ]]; then
            echo -e "${red}Sim Page 地址必须用 https:// (只有本机 127.0.0.1 / localhost 可以用 http://)，否则 Token 会明文传输。${plain}" >&2
            return 1
        fi
    fi
    printf '%s' "$u"
}

# simpage_public_url <normalised url>: its host is a public name or address. A list
# entry such as http://127.0.0.1:2019 would publish a local service of this node
# (here Caddy's admin API) through the decoy site.
simpage_public_url() {
    local h="${1#*://}" port="" a b o
    if [[ "$h" == *:* ]]; then port="${h##*:}"; h="${h%:*}"; fi
    if [[ -n "$port" ]] && ! { ((10#$port >= 1)) && ((10#$port <= 65535)); }; then return 1; fi
    h="${h,,}"
    if [[ "$h" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        for o in ${h//./ }; do
            [[ "$o" =~ ^(0|[1-9][0-9]{0,2})$ ]] && ((o <= 255)) || return 1
        done
        a="${h%%.*}"; b="${h#*.}"; b="${b%%.*}"
        if ((a == 0 || a == 10 || a == 127 || a >= 224 || (a == 100 && b >= 64 && b <= 127) || (a == 169 && b == 254) || (a == 172 && b >= 16 && b <= 31) || (a == 192 && b == 168))); then return 1; fi
        return 0
    fi
    [[ "$h" == *.* && "$h" != *..* && ${#h} -le 253 ]] || return 1
    case "$h" in *.localhost|*.local|*.internal|*.lan|*.home.arpa) return 1 ;; esac
    # the last label of a real name starts with a letter (0x7f.1 and 127.1 do not)
    [[ "${h##*.}" =~ ^[a-z][a-z0-9-]*$ ]]
}

# simpage_parse <json file>: one checked "id<TAB>url<TAB>title" line per usable host,
# then "!<number of entries that were dropped>". Fails when it is not a v1 answer.
simpage_parse() {
    local raw id url title norm bad=0 seen="|"
    raw=$(jq -rs '
        # drop control, bidi, zero-width and tag characters
        def clean: explode | map(select(. >= 32 and (. < 127 or . > 159) and . != 173 and . != 1564
            and (. < 8203 or . > 8207) and (. < 8232 or . > 8238) and (. < 8288 or . > 8303)
            and . != 65279 and (. < 917504 or . > 917631))) | .[0:60] | implode;
        def plain: type == "string" and length > 0 and length <= 300 and (explode | map(select(. <= 32 or . >= 127)) | length == 0);
        if length == 1 and (.[0] | type == "object" and .version == 1 and (.hosts | type == "array")) then
            .[0].hosts[]
            | if type == "object" and (.id | plain) and (.url | plain)
              then [.id, .url, (.title | if type == "string" then clean else "" end)] | join("\t")
              else "!" end
        else error("not a version 1 answer") end' "$1" 2>/dev/null) || return 1
    while IFS=$'\t' read -r id url title; do
        [[ -n "$id" ]] || continue
        if ! simpage_valid_id "$id" || [[ "$seen" == *"|${id}|"* ]] ||
            ! norm=$(caddy_normalize_proxy_dest "$url") || ! simpage_public_url "$norm"; then
            bad=$((bad + 1))
            continue
        fi
        seen+="${id}|"
        printf '%s\t%s\t%s\n' "$id" "$norm" "${title:-$id}"
    done <<< "$raw"
    printf '!%s\n' "$bad"
}

# simpage_request <address> <token> [etag]: one API call. Prints four lines (status
# ok|same|empty|error, ETag, detail, number of dropped entries), then the hosts.
# Runs in a subshell, so its temp folder goes away on every exit. The token goes to
# curl in a root-only file, never on the command line; redirects are not followed.
simpage_request() (
    url="$1"; token="$2"; etag="$3"
    say() { printf '%s\n%s\n%s\n%s\n' "$1" "$2" "$(printf '%s' "$3" | tr -d '\000-\037\177' | cut -c 1-300)" "${4:-0}"; }
    command -v curl >/dev/null 2>&1 || { say error "" "缺少 curl"; exit 0; }
    command -v jq >/dev/null 2>&1 || { say error "" "缺少 jq，无法解析返回内容，请先安装: apt install jq / yum install jq / apk add jq"; exit 0; }
    umask 077
    tmp=$(mktemp -d) || { say error "" "无法创建临时目录"; exit 0; }
    trap 'rm -rf "$tmp"' EXIT
    trap 'exit 130' INT TERM HUP
    {
        printf 'header = "Authorization: Bearer %s"\n' "$token"
        printf 'header = "Accept: application/json"\n'
        [[ -z "$etag" ]] || printf 'header = "If-None-Match: %s"\n' "${etag//\"/\\\"}"
    } > "$tmp/curl.conf"
    opts=(--proto '=https')
    if [[ "$url" == http://* ]]; then opts=(--proto '=http' --noproxy '*'); fi
    ulimit -f 4096 2>/dev/null   # a reply without an end must not fill the disk
    code=$(curl -q -sS "${opts[@]}" -K "$tmp/curl.conf" --connect-timeout 10 -m 25 --max-filesize 1048576 \
        -D "$tmp/hdr" -o "$tmp/body" -w '%{http_code}' "${url}/api/v1/hosts" 2>"$tmp/err")
    rc=$?
    # header <name>: its value in the final answer (a proxy adds its own block before it)
    header() {
        awk -v k="$1" '{ sub(/\r$/, "") } /^HTTP\// { v = ""; next }
            { i = index($0, ":"); if (i && tolower(substr($0, 1, i - 1)) == k) { v = substr($0, i + 1); gsub(/^[ \t]+|[ \t]+$/, "", v) } }
            END { print v }' "$tmp/hdr" 2>/dev/null
    }
    if [[ $rc -ne 0 ]]; then
        say error "" "连接失败: $(head -n 1 "$tmp/err" | grep . || echo "curl 错误 ${rc}")"
        exit 0
    fi
    case "$code" in
        200)
            if ! list=$(simpage_parse "$tmp/body"); then
                say error "" "返回内容不是有效的 Sim Page v1 列表"
                exit 0
            fi
            bad="${list##*\!}"
            hosts=$(printf '%s\n' "$list" | sed '$d')
            tag=$(header etag)
            # kept only when complete: after a 304 the dropped entries would be forgotten
            if [[ "$bad" != "0" ]] || ! [[ "$tag" =~ ^(W/)?\"[A-Za-z0-9._:/+=-]{1,200}\"$ ]]; then tag=""; fi
            if [[ -n "$hosts" ]]; then
                say ok "$tag" "" "$bad"
                printf '%s\n' "$hosts"
            elif [[ "$bad" != "0" ]]; then
                say error "" "列表里的 ${bad} 个站点都无效 (网址或 id 不合规)"
            else
                say empty "" "Sim Page 目前没有启用且带公开网址的站点 (空列表)"
            fi
            ;;
        304)
            if [[ -n "$etag" ]]; then say same "$etag" ""; else say error "" "意外的 HTTP 304"; fi
            ;;
        401) say error "" "Token 无效、已过期或已撤销 (HTTP 401)，请在 Sim Page 管理页新建 Token 后重新连接" ;;
        429)
            wait_s=$(header retry-after)
            if [[ "$wait_s" =~ ^[0-9]{1,6}$ ]]; then wait_s="，请 ${wait_s} 秒后再试"; else wait_s="，请稍后再试"; fi
            say error "" "请求过于频繁 (HTTP 429)${wait_s}"
            ;;
        3??) say error "" "地址发生跳转 (HTTP ${code})，请填写最终的 https 地址" ;;
        404) say error "" "该地址没有主机列表接口 (HTTP 404)，请检查地址，或升级 Sim Page" ;;
        *) say error "" "HTTP ${code}" ;;
    esac
)

# simpage_cache_rows <address>: the cached hosts of that address, checked again
simpage_cache_rows() {
    local id url title
    [[ -f "$SIMPAGE_CACHE" ]] || return 0
    [[ "$(sed -n 's/^#url=//p' "$SIMPAGE_CACHE" | head -n 1)" == "$1" ]] || return 0
    while IFS=$'\t' read -r id url title; do
        [[ "$id" != \#* ]] && simpage_valid_id "$id" && [[ "$(caddy_normalize_proxy_dest "$url")" == "$url" ]] &&
            simpage_public_url "$url" && printf '%s\t%s\t%s\n' "$id" "$url" "${title:-$id}"
    done < "$SIMPAGE_CACHE"
    return 0
}

# simpage_take <address> <output of simpage_request>: fill SIMPAGE_HOSTS / SIMPAGE_ERR /
# SIMPAGE_SKIPPED and keep a good list. 0 = a live list, 1 = error, 2 = empty list.
simpage_take() {
    local url="$1" st etag detail hosts
    { IFS= read -r st; IFS= read -r etag; IFS= read -r detail; IFS= read -r SIMPAGE_SKIPPED; hosts=$(cat); } <<< "$2"
    SIMPAGE_HOSTS=""; SIMPAGE_ERR="$detail"
    case "$st" in
        ok)
            SIMPAGE_HOSTS="$hosts"
            { printf '#url=%s\n#etag=%s\n' "$url" "$etag"; printf '%s\n' "$hosts"; } | simpage_write "$SIMPAGE_CACHE"
            return 0
            ;;
        same) SIMPAGE_HOSTS=$(simpage_cache_rows "$url"); [[ -n "$SIMPAGE_HOSTS" ]]; return ;;
        empty) return 2 ;;
        *) SIMPAGE_ERR="${detail:-未知错误}"; return 1 ;;
    esac
}

# simpage_fetch: ask the connected Sim Page. 0 / 1 / 2 as above, 3 = not connected.
simpage_fetch() {
    local url token etag=""
    SIMPAGE_HOSTS=""; SIMPAGE_ERR=""; SIMPAGE_SKIPPED=0
    url=$(simpage_conf_get SIMPAGE_URL); token=$(simpage_conf_get SIMPAGE_TOKEN)
    if [[ -z "$url" || -z "$token" ]]; then
        SIMPAGE_ERR="尚未连接 Sim Page (连接: FNode simpage set)"
        return 3
    fi
    if ! url=$(simpage_check_url "$url" 2>/dev/null) || ! simpage_valid_token "$token"; then
        SIMPAGE_ERR="${SIMPAGE_CONF} 里的地址或 Token 无效，请重新连接: FNode simpage set"
        return 1
    fi
    if [[ -n "$(simpage_cache_rows "$url")" ]]; then
        etag=$(sed -n 's/^#etag=//p' "$SIMPAGE_CACHE" | head -n 1)
    fi
    simpage_take "$url" "$(simpage_request "$url" "$token" "$etag")"
}

# simpage_load_hosts: SIMPAGE_HOSTS for the menus, once per command (clear
# SIMPAGE_LOADED to ask again): the live list, else the last good one. Says why
# when it is not live. Returns 1 when only the built-in news / hub are left.
simpage_load_hosts() {
    local rc url
    if [[ -n "${SIMPAGE_LOADED:-}" ]]; then [[ -n "${SIMPAGE_HOSTS:-}" ]]; return; fi
    SIMPAGE_LOADED=1; SIMPAGE_SOURCE=""
    simpage_fetch; rc=$?
    if [[ $rc -eq 0 ]]; then
        SIMPAGE_SOURCE="live"
        if [[ "$SIMPAGE_SKIPPED" != "0" ]]; then echo -e "${yellow}已忽略 Sim Page 返回的 ${SIMPAGE_SKIPPED} 个无效站点。${plain}"; fi
        return 0
    fi
    if [[ $rc -ne 3 ]]; then
        printf "${yellow}无法读取 Sim Page 列表: %s${plain}\n" "$SIMPAGE_ERR"
        url=$(simpage_check_url "$(simpage_conf_get SIMPAGE_URL)" 2>/dev/null)
        [[ -z "$url" ]] || SIMPAGE_HOSTS=$(simpage_cache_rows "$url")
        if [[ -n "$SIMPAGE_HOSTS" ]]; then
            SIMPAGE_SOURCE="cache"
            echo -e "${yellow}改用上次成功读取的列表 ($(date -r "$SIMPAGE_CACHE" '+%F %T' 2>/dev/null))。${plain}"
            return 0
        fi
    else
        echo -e "${yellow}${SIMPAGE_ERR}${plain}"
    fi
    echo -e "${yellow}改用内置站点 simulate-news / simulate-hub。${plain}"
    return 1
}

# simpage_print_hosts: the loaded hosts as a list
simpage_print_hosts() {
    local id url title
    while IFS=$'\t' read -r id url title; do
        [[ -z "$id" ]] || printf '  - %s  %s  [%s]\n' "$title" "$url" "$id"
    done <<< "$SIMPAGE_HOSTS"
}

# simpage_sites_put <reset|merge>: stdin rows "domain<TAB>mode<TAB>id<TAB>url". merge
# keeps the records of other domains, reset forgets them. A row whose mode is not
# site or random only removes the domain's record (its target is then left alone).
simpage_sites_put() {
    local how="$1" dom mode id url out="" names="|"
    while IFS=$'\t' read -r dom mode id url; do
        [[ "$dom" =~ ^[A-Za-z0-9*._-]+$ ]] || continue
        names+="${dom}|"
        if [[ "$mode" == "site" || "$mode" == "random" ]]; then out+="${dom}"$'\t'"${mode}"$'\t'"${id:--}"$'\t'"${url}"$'\n'; fi
    done
    if [[ "$how" == "merge" && -f "$SIMPAGE_SITES" ]]; then
        while IFS=$'\t' read -r dom mode id url; do
            [[ -z "$dom" || "$names" == *"|${dom}|"* ]] || out+="${dom}"$'\t'"${mode}"$'\t'"${id}"$'\t'"${url}"$'\n'
        done < "$SIMPAGE_SITES"
    fi
    if [[ -z "$out" ]]; then rm -f "$SIMPAGE_SITES"; return 0; fi
    printf '%s' "$out" | simpage_write "$SIMPAGE_SITES"
}

# simpage_lock / simpage_unlock: one host change at a time (cron and a person)
simpage_lock() {
    local i
    command -v flock >/dev/null 2>&1 || return 0
    mkdir -p "${SIMPAGE_CONF%/*}"
    exec 9>"${SIMPAGE_CONF%/*}/.simpage.lock" || return 0
    for i in 1 2 3 4 5 6 7 8 9 10; do
        flock -n 9 && return 0
        sleep 1
    done
    exec 9>&-
    echo -e "${red}另一个 Sim Page 操作正在进行，请稍后再试。${plain}"
    return 1
}
simpage_unlock() { { exec 9>&-; } 2>/dev/null; return 0; }

# caddy_site_locate <Caddyfile> <domain>: where the domain's proxy target is written:
# "OK<TAB>line of reverse_proxy<TAB>line of header_up Host<TAB>url<TAB>host", or
# "ERR<TAB>none|dup|multi|edited" when there is no such site, two of them, a block
# shared by several addresses, or one without the shape the wizard writes.
caddy_site_locate() {
    DOM="$2" awk '
        function strip(s) { sub(/#.*/, "", s); gsub(/^[ \t\r]+|[ \t\r]+$/, "", s); return s }
        BEGIN { want = ENVIRON["DOM"] }
        {
            t = strip($0)
            if (depth == 0 && t ~ /,$/) { acc = acc t " "; next }
            if (depth == 0 && t != "" && t != "{" && t ~ /\{$/ && t !~ /^\(/ && t !~ /^@/) {
                a = acc t; acc = ""; sub(/[ \t]*\{$/, "", a)
                n = split(a, p, /[ \t,]+/); cnt = 0; mine = 0
                for (i = 1; i <= n; i++) {
                    d = p[i]; sub(/^[A-Za-z]+:\/\//, "", d); sub(/\/.*$/, "", d); sub(/:[0-9]+$/, "", d)
                    if (d != "") cnt++
                    if (d == want) mine = 1
                }
                if (mine) { blocks++; inside = 1; if (cnt > 1) multi = 1 }
            } else if (inside && t ~ /^reverse_proxy([ \t]|$)/) {
                np++; k = split(t, q, /[ \t]+/)
                if (depth == 1 && k == 3 && q[3] == "{" && q[2] ~ /^https?:\/\/[^{}]+$/) { pl = NR; url = q[2]; inproxy = 1 } else odd = 1
            } else if (inproxy && depth == 2 && t ~ /^header_up[ \t]+Host([ \t]|$)/) {
                nh++; k = split(t, q, /[ \t]+/)
                if (k == 3) { hl = NR; host = q[3] } else odd = 1
            }
            c = t; o = gsub(/\{/, "{", c); e = gsub(/\}/, "}", c); depth += o - e
            if (depth < 2) inproxy = 0
            if (depth <= 0) { depth = 0; inside = 0 }
        }
        END {
            if (!blocks) print "ERR\tnone"
            else if (blocks > 1) print "ERR\tdup"
            else if (multi) print "ERR\tmulti"
            else if (odd || np != 1 || nh != 1) print "ERR\tedited"
            else print "OK\t" pl "\t" hl "\t" url "\t" host
        }
    ' "$1"
}

# caddy_locate_text <reason>: caddy_site_locate's reason in words
caddy_locate_text() {
    case "$1" in
        none) echo "不在 Caddyfile 中" ;;
        dup) echo "在 Caddyfile 中出现了多次" ;;
        multi) echo "与其他域名共用一个站点块 (手动编写)" ;;
        *) echo "的站点块不是向导生成的格式 (手动修改过)" ;;
    esac
}

# caddy_site_retarget <Caddyfile> <domain> <url>: the file with only that domain's
# reverse_proxy target and Host header changed, on stdout
caddy_site_retarget() {
    local ok pl hl url host
    IFS=$'\t' read -r ok pl hl url host <<< "$(caddy_site_locate "$1" "$2")"
    [[ "$ok" == "OK" ]] || return 1
    PL="$pl" HL="$hl" OLDU="$url" NEWU="$3" OLDH="$host" NEWH="${3#*://}" awk '
        function put(re, old, new,   p) {
            match($0, re); p = RSTART + RLENGTH
            print substr($0, 1, p - 1) new substr($0, p + length(old))
        }
        BEGIN { pl = ENVIRON["PL"] + 0; hl = ENVIRON["HL"] + 0 }
        NR == pl { put("reverse_proxy[ \t]+", ENVIRON["OLDU"], ENVIRON["NEWU"]); next }
        NR == hl { put("header_up[ \t]+Host[ \t]+", ENVIRON["OLDH"], ENVIRON["NEWH"]); next }
        { print }
    ' "$1"
}

# caddy_reload_checked: load the new Caddyfile without dropping connections
caddy_reload_checked() {
    local out
    if [[ x"${release}" == x"alpine" ]] || ! systemctl reload caddy >/dev/null 2>&1; then
        if ! out=$(caddy_with_env caddy reload --config /etc/caddy/Caddyfile --adapter caddyfile --force 2>&1); then
            printf '%s\n' "$out" | tail -n 5 | caddy_mask
            return 1
        fi
    fi
    sleep 1
    caddy_is_active
}

# caddy_apply_targets: stdin rows "domain<TAB>url". Checks a changed copy with caddy
# validate, backs the Caddyfile up, swaps the copy in and reloads; any failure puts
# the old file back. A stopped Caddy is not started. Sets CADDY_LAST_BACKUP (so do
# not call it in a pipe).
caddy_apply_targets() {
    local cf=/etc/caddy/Caddyfile orig cand dom url
    CADDY_LAST_BACKUP=""
    command -v caddy >/dev/null 2>&1 || { echo -e "${red}没有找到 caddy，未做任何更改。${plain}"; return 1; }
    orig=$(mktemp /etc/caddy/.Caddyfile.fnode.XXXXXX) || return 1
    cand=$(mktemp /etc/caddy/.Caddyfile.fnode.XXXXXX) || { rm -f "$orig"; return 1; }
    cat "$cf" > "$orig" && cat "$cf" > "$cand" || { rm -f "$orig" "$cand"; return 1; }
    while IFS=$'\t' read -r dom url; do
        [[ -n "$dom" ]] || continue
        if ! caddy_site_retarget "$cand" "$dom" "$url" > "${cand}.new" || ! cat "${cand}.new" > "$cand"; then
            rm -f "$orig" "$cand" "${cand}.new"
            echo -e "${red}无法修改 ${dom} 的站点块，未做任何更改。${plain}"
            return 1
        fi
    done
    rm -f "${cand}.new"
    if ! caddy_validate "$cand"; then
        rm -f "$orig" "$cand"
        echo -e "${red}新的 Caddyfile 校验失败 (caddy validate)，未做任何更改。${plain}"
        return 1
    fi
    if ! cmp -s "$cf" "$orig"; then
        rm -f "$orig" "$cand"
        echo -e "${red}Caddyfile 刚被其他程序修改，未做任何更改，请重试。${plain}"
        return 1
    fi
    CADDY_LAST_BACKUP="${cf}.bak-$(date +%Y%m%d-%H%M%S)"
    if ! mv -f "$orig" "$CADDY_LAST_BACKUP" || ! cat "$cand" > "$cf"; then
        cat "$CADDY_LAST_BACKUP" > "$cf"
        rm -f "$cand"
        echo -e "${red}无法写入 ${cf}，已恢复原配置。${plain}"
        return 1
    fi
    rm -f "$cand"
    if ! caddy_is_active; then
        echo -e "${yellow}Caddy 服务没有运行，新目标在下次启动时生效。${plain}"
        return 0
    fi
    if caddy_reload_checked; then return 0; fi
    echo -e "${red}Caddy 重载失败，正在恢复原 Caddyfile ...${plain}"
    if cat "$CADDY_LAST_BACKUP" > "$cf"; then rm -f "$CADDY_LAST_BACKUP"; CADDY_LAST_BACKUP=""; fi
    if caddy_reload_checked >/dev/null 2>&1 || caddy_restart_checked 9>&-; then
        echo -e "${yellow}已恢复原 Caddyfile，Caddy 使用原配置运行。${plain}"
    else
        echo -e "${red}已恢复原 Caddyfile，但 Caddy 没有正常运行，请检查服务。${plain}"
    fi
    return 1
}

# simpage_say <colour> <text>: print a sync result and keep it for the log
simpage_say() {
    printf '%b%s%b\n' "$1" "$2" "$plain"
    SIMPAGE_LOG_NEW+="$(date '+%F %T') $2"$'\n'
}

simpage_log_save() {
    [[ -n "$SIMPAGE_LOG_NEW" ]] || return 0
    { [[ ! -f "$SIMPAGE_LOG" ]] || tail -n 200 "$SIMPAGE_LOG"; printf '%s' "$SIMPAGE_LOG_NEW"; } | tail -n 200 | simpage_write "$SIMPAGE_LOG"
}

# simpage_sync: compare the tracked domains with Sim Page and update the ones whose
# site moved. Only a complete, live, non-empty list may change anything.
simpage_sync() {
    local rc
    # cron has a short PATH
    PATH="${PATH}:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
    SIMPAGE_LOG_NEW=""
    simpage_lock || return 1
    simpage_sync_run; rc=$?
    simpage_log_save
    simpage_unlock
    return $rc
}

simpage_sync_run() {
    local cf=/etc/caddy/Caddyfile dom mode id old ok why host cur want key line
    local changes="" rows="" removed="" n_change=0 n_warn=0
    local -a pending=()
    local -A byid=() pick=()
    if [[ ! -s "$SIMPAGE_SITES" ]]; then
        echo -e "${yellow}没有由 Sim Page 管理的域名，无需同步 (选择站点: FNode caddy-host)。${plain}"
        return 0
    fi
    if [[ ! -f "$cf" ]]; then
        simpage_say "$red" "没有找到 ${cf}，未做任何更改"
        return 1
    fi
    if ! simpage_fetch; then
        simpage_say "$red" "同步失败，未做任何更改: ${SIMPAGE_ERR}"
        return 1
    fi
    if [[ "$SIMPAGE_SKIPPED" != "0" ]]; then simpage_say "$yellow" "已忽略 Sim Page 返回的 ${SIMPAGE_SKIPPED} 个无效站点"; fi
    while IFS=$'\t' read -r id want why; do byid[$id]="$want"; done <<< "$SIMPAGE_HOSTS"

    while IFS=$'\t' read -r dom mode id old; do
        [[ -n "$dom" && ( "$id" == "-" || "$id" =~ ^[a-z0-9][a-z0-9-]*$ ) ]] || continue
        line="${dom}"$'\t'"${mode}"$'\t'"${id}"$'\t'"${old}"$'\n'
        IFS=$'\t' read -r ok why key cur host <<< "$(caddy_site_locate "$cf" "$dom")"
        if [[ "$ok" != "OK" ]]; then
            if [[ "$why" == "none" ]]; then
                simpage_say "$yellow" "${dom} 已不在 Caddyfile 中，不再跟踪"
                removed+="${dom}"$'\t'"-"$'\n'
            else
                simpage_say "$yellow" "${dom} $(caddy_locate_text "$why")，跳过"
                n_warn=$((n_warn + 1))
            fi
            continue
        fi
        want=""
        [[ "$id" == "-" ]] || want="${byid[$id]:-}"
        if [[ "$host" != "${cur#*://}" || ( "$cur" != "$old" && ( -z "$want" || "$cur" != "$want" ) ) ]]; then
            simpage_say "$yellow" "${dom} 的目标被手动修改过 (${cur})，跳过 (重新选择: FNode caddy-host ${dom})"
            n_warn=$((n_warn + 1))
            continue
        fi
        if [[ -z "$want" ]]; then
            if [[ "$mode" != "random" ]]; then
                simpage_say "$yellow" "${dom} 的站点 ${id} 已在 Sim Page 停用或删除，保留当前目标 ${cur} (更换: FNode caddy-host ${dom})"
                n_warn=$((n_warn + 1))
                continue
            fi
            if [[ "$SIMPAGE_SKIPPED" != "0" ]]; then
                simpage_say "$yellow" "${dom} 的站点 ${id} 不在有效列表中，但列表含无效站点，保留当前目标 ${cur}"
                n_warn=$((n_warn + 1))
                continue
            fi
            # domains that shared a site keep sharing one
            key="${id}|${old}"
            if [[ -z "${pick[$key]:-}" ]]; then
                pick[$key]=$(awk -F '\t' -v u="$old" '$2 == u { print $1; exit }' <<< "$SIMPAGE_HOSTS")
                if [[ -z "${pick[$key]}" ]]; then
                    caddy_pick_random_proxy
                    pick[$key]="$proxy_site_id"
                fi
            fi
            id="${pick[$key]}"
            want="${byid[$id]}"
        fi
        if [[ "$cur" != "$want" ]]; then
            changes+="${dom}"$'\t'"${want}"$'\n'
            n_change=$((n_change + 1))
            pending+=("${dom}: ${cur} → ${want} [${id}]")
        fi
        line="${dom}"$'\t'"${mode}"$'\t'"${id}"$'\t'"${want}"$'\n'
        rows+="$line"
    done < "$SIMPAGE_SITES"

    if [[ -n "$changes" ]]; then
        if ! caddy_apply_targets <<< "$changes"; then
            simpage_say "$red" "更新失败，保留原目标: ${pending[*]}"
            return 1
        fi
        for line in "${pending[@]}"; do simpage_say "$green" "已更新 ${line}"; done
    fi
    if [[ -n "${rows}${removed}" ]] && ! printf '%s' "${rows}${removed}" | simpage_sites_put merge; then
        simpage_say "$red" "无法写入 ${SIMPAGE_SITES}"
        return 1
    fi
    simpage_say "$green" "同步完成: 更新 ${n_change} 个域名，警告 ${n_warn} 个"
}

# simpage_auto <on|off|status>: the opt-in job that runs `FNode simpage sync` every 15
# minutes (same places as the log cleanup job)
simpage_auto() {
    local cron=/etc/cron.d/FNode-simpage-sync periodic=/etc/periodic/15min/fnode-simpage-sync
    local cmd="/usr/bin/FNode simpage sync >/dev/null 2>&1" at="$((RANDOM % 15))-59/15 * * * *"
    case "$1" in
        on)
            if [[ -z "$(simpage_conf_get SIMPAGE_TOKEN)" ]]; then
                echo -e "${red}尚未连接 Sim Page，请先运行: FNode simpage set${plain}"
                return 1
            fi
            simpage_auto off >/dev/null
            # the random minute spreads the nodes; busybox crond does not read /etc/cron.d
            if [[ x"${release}" == x"alpine" && -d /etc/periodic/15min ]] || [[ ! -d /etc/cron.d && -d /etc/periodic/15min ]]; then
                printf '#!/bin/sh\n%s\n' "$cmd" > "$periodic" && chmod +x "$periodic" || return 1
            elif [[ -d /etc/cron.d ]]; then
                printf '# Follow the camouflage hosts of Sim Page every 15 minutes\n%s root %s\n' "$at" "$cmd" > "$cron" && chmod 644 "$cron" || return 1
            else
                (crontab -l 2>/dev/null; echo "${at} ${cmd}") | crontab - 2>/dev/null || { echo -e "${red}无法写入 crontab。${plain}"; return 1; }
            fi
            echo -e "${green}已启用自动同步 (每 15 分钟)。${plain}"
            # cron or crond; busybox pgrep -x does not match a program started by its path
            if ! pgrep cron >/dev/null 2>&1; then
                echo -e "${yellow}没有看到 cron 服务在运行，自动同步要等它启动后才会执行。${plain}"
            fi
            ;;
        off)
            rm -f "$cron" "$periodic"
            if crontab -l 2>/dev/null | grep -q "FNode simpage sync"; then
                (crontab -l 2>/dev/null | grep -v "FNode simpage sync") | crontab - 2>/dev/null
            fi
            echo -e "${green}已关闭自动同步。${plain}"
            ;;
        status|"")
            if [[ -f "$cron" || -f "$periodic" ]] || crontab -l 2>/dev/null | grep -q "FNode simpage sync"; then
                echo -e "自动同步: ${green}已启用 (每 15 分钟)${plain}"
            else
                echo -e "自动同步: ${yellow}未启用${plain} (启用: FNode simpage auto on)"
            fi
            ;;
        *) echo "用法: FNode simpage auto on|off|status"; return 1 ;;
    esac
}

# simpage_set [--url 地址] [--token-file 文件|-] [--no-check]: connect. Scripts use the
# options or SIMPAGE_URL with SIMPAGE_TOKEN / SIMPAGE_TOKEN_FILE; what is missing is asked.
# Nothing is saved unless Sim Page accepts the token (--no-check skips that call).
simpage_set() {
    local url="${SIMPAGE_URL:-}" token="${SIMPAGE_TOKEN:-}" file="${SIMPAGE_TOKEN_FILE:-}" check=1 old_url old_token rc
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --url) url="$2"; shift; shift ;;
            --token-file) file="$2"; token=""; shift; shift ;;
            --no-check) check=""; shift ;;
            --token|--token=*)
                echo -e "${red}不支持在命令行写 Token (会出现在进程列表和历史记录中)。请用 SIMPAGE_TOKEN 环境变量或 --token-file 文件 (- 表示标准输入)。${plain}"
                return 1 ;;
            *) echo -e "${red}未知参数。${plain}用法: FNode simpage set [--url https://地址] [--token-file 文件|-] [--no-check]"; return 1 ;;
        esac
    done
    old_url=$(simpage_conf_get SIMPAGE_URL); old_token=$(simpage_conf_get SIMPAGE_TOKEN)
    if [[ -z "$url" ]]; then
        read -rp "Sim Page 管理页地址 (例如 https://sim.example.com)${old_url:+ [默认: ${old_url}]}: " url
        url="${url:-$old_url}"
    fi
    url=$(simpage_check_url "$url") || return 1
    if [[ -z "$token" && -n "$file" ]]; then
        if [[ "$file" == "-" ]]; then
            IFS= read -r token
        elif [[ -r "$file" ]]; then
            IFS= read -r token < "$file"
        else
            printf "${red}无法读取 Token 文件: %s${plain}\n" "$file"
            return 1
        fi
    elif [[ -z "$token" ]]; then
        caddy_read_secret "请输入 Sim Page 只读 API Token (simp_ 开头，显示前5位+****+后5位)${old_token:+ [直接回车使用已保存的 Token]}:"
        token="${CADDY_SECRET:-$old_token}"
        CADDY_SECRET=""
    fi
    token=$(caddy_clean_token "$token")
    if ! simpage_valid_token "$token"; then
        echo -e "${red}Token 格式不对: 应为 simp_ 加 49 位字母数字 (共 54 位)，现在是 ${#token} 位。没有保存任何更改。${plain}"
        return 1
    fi
    if [[ -n "$check" ]]; then
        echo -e "正在连接 ${url} ..."
        simpage_take "$url" "$(simpage_request "$url" "$token")"; rc=$?
        if [[ $rc -eq 1 ]]; then
            printf "${red}连接失败，没有保存: %s${plain}\n" "$SIMPAGE_ERR"
            return 1
        fi
    fi
    if ! printf 'SIMPAGE_URL=%s\nSIMPAGE_TOKEN=%s\n' "$url" "$token" | simpage_write "$SIMPAGE_CONF"; then
        echo -e "${red}无法写入 ${SIMPAGE_CONF}。${plain}"
        return 1
    fi
    SIMPAGE_LOADED=""
    echo -e "${green}已连接 Sim Page: ${url}  Token: $(caddy_mask_token "$token") (保存在 ${SIMPAGE_CONF}，仅 root 可读)${plain}"
    if [[ -z "$check" ]]; then
        echo -e "${yellow}没有测试连接，可运行: FNode simpage test${plain}"
    elif [[ $rc -eq 2 ]]; then
        echo -e "${yellow}${SIMPAGE_ERR}${plain}"
    else
        echo -e "可用的伪装站点:"
        simpage_print_hosts
    fi
    if [[ -t 0 ]] && [[ "$(simpage_auto status)" == *未启用* ]]; then
        read -rp "是否每 15 分钟自动同步站点网址? [y/N]: " rc
        if [[ "$rc" == [Yy] ]]; then simpage_auto on; else echo -e "以后可用 FNode simpage auto on 启用。"; fi
    fi
    return 0
}

# simpage_test: ask Sim Page now and show the list; changes nothing in Caddy
simpage_test() {
    local rc
    simpage_fetch; rc=$?
    if [[ $rc -eq 0 ]]; then
        echo -e "${green}连接正常，可用的伪装站点:${plain}"
        simpage_print_hosts
        if [[ "$SIMPAGE_SKIPPED" != "0" ]]; then echo -e "${yellow}已忽略 ${SIMPAGE_SKIPPED} 个无效站点。${plain}"; fi
        return 0
    fi
    if [[ $rc -eq 2 ]]; then
        printf "${yellow}连接正常，但%s${plain}\n" "$SIMPAGE_ERR"
        return 0
    fi
    printf "${red}%s${plain}\n" "$SIMPAGE_ERR"
    return 1
}

# simpage_show: the saved connection, tracked domains and last sync, without a request
simpage_show() {
    local url token dom mode id old
    url=$(simpage_conf_get SIMPAGE_URL); token=$(simpage_conf_get SIMPAGE_TOKEN)
    if [[ -n "$url" && -n "$token" ]]; then
        printf 'Sim Page:  %s\nToken:     %s\n' "$url" "$(caddy_mask_token "$token")"
        printf '上次列表:  %s 个站点 %s\n' "$(simpage_cache_rows "$url" | wc -l | tr -d ' ')" "$([[ ! -f "$SIMPAGE_CACHE" ]] || date -r "$SIMPAGE_CACHE" '+(%F %T)' 2>/dev/null)"
    else
        echo -e "Sim Page:  ${yellow}未连接${plain} (连接: FNode simpage set)"
    fi
    simpage_auto status
    echo "由 Sim Page 管理的域名:"
    if [[ -s "$SIMPAGE_SITES" ]]; then
        while IFS=$'\t' read -r dom mode id old; do
            if [[ "$mode" == "random" ]]; then mode="随机/自动"; else mode="指定站点"; fi
            printf '  - %s  %s  [%s]  %s\n' "$dom" "$mode" "$id" "$old"
        done < "$SIMPAGE_SITES"
    else
        echo "  (无)"
    fi
    if [[ -s "$SIMPAGE_LOG" ]]; then echo "最近同步记录:"; tail -n 5 "$SIMPAGE_LOG" | sed 's/^/  /'; fi
}

# simpage_remove [--yes]: forget the address and token and stop the job. The domains
# keep their current targets and records, so connecting again picks up from there.
simpage_remove() {
    local go
    if [[ "$1" != "--yes" && "$1" != "-y" ]]; then
        read -rp "确定要删除 Sim Page 地址和 Token 吗? [y/N]: " go
        [[ "$go" == [Yy] ]] || { echo "已取消。"; return 1; }
    fi
    simpage_auto off
    rm -f "$SIMPAGE_CONF" "$SIMPAGE_CACHE"
    SIMPAGE_LOADED=""; SIMPAGE_HOSTS=""
    echo -e "${green}已删除 Sim Page 连接。各域名的伪装目标保持不变。${plain}"
}

# FNode simpage <子命令>
simpage_run() {
    case "$1" in
        set|connect) simpage_set "${@:2}" ;;
        show|status|"") simpage_show ;;
        test|hosts|list) simpage_test ;;
        remove|disconnect) simpage_remove "$2" ;;
        sync) simpage_sync ;;
        auto) simpage_auto "$2" ;;
        *) echo "用法: FNode simpage set|show|test|sync|auto on|auto off|remove"; return 1 ;;
    esac
}

simpage_menu() {
    local c
    echo -e "
  ${green}Sim Page 伪装站点 (从 Sim Page 读取可用站点，并跟随网址变化)${plain}
  ${green}1.${plain} 连接 / 修改地址和 Token
  ${green}2.${plain} 查看连接、域名与同步记录
  ${green}3.${plain} 测试连接并列出站点
  ${green}4.${plain} 更换某个域名的伪装站点
  ${green}5.${plain} 立即同步
  ${green}6.${plain} 启用自动同步 (每 15 分钟)
  ${green}7.${plain} 关闭自动同步
  ${green}8.${plain} 删除连接
  ${green}0.${plain} 返回
"
    read -rp "请输入选择 [0-8]: " c
    case "$c" in
        1) simpage_set ;;
        2) simpage_show ;;
        3) simpage_test ;;
        4) caddy_host 0 ;;
        5) simpage_sync ;;
        6) simpage_auto on ;;
        7) simpage_auto off ;;
        8) simpage_remove ;;
        0) ;;
        *) echo -e "${red}请输入正确的数字 [0-8]${plain}" ;;
    esac
    before_show_menu
}
# ---- end sim page helpers ----

# ---- caddy proxy target helpers (camouflage site menu) ----
# 内置站点: 没有连接 Sim Page、也没有上次列表时使用
CADDY_PROXY_NEWS="https://simulate-news.316293.xyz"
CADDY_PROXY_HUB="https://simulate-hub.316293.xyz"

# 0 或 1 (随机选 news / hub)；单独成函数，测试里可以替换
caddy_rand2() { echo $((RANDOM % 2)); }
# 0 到 n-1 (随机选 Sim Page 站点)
caddy_rand_n() { echo $((RANDOM % $1)); }

# 随机选择一个站点 (有 Sim Page 列表时从列表选，否则 news / hub)，
# 结果写入 proxy_dest、proxy_pick_name、proxy_mode、proxy_site_id
caddy_pick_random_proxy() {
    local n
    proxy_mode="random"; proxy_site_id="-"
    if [[ -n "${SIMPAGE_HOSTS:-}" ]]; then
        n=$(printf '%s\n' "$SIMPAGE_HOSTS" | wc -l)
        n=$(($(caddy_rand_n "$n") + 1))
        IFS=$'\t' read -r proxy_site_id proxy_dest proxy_pick_name <<< "$(printf '%s\n' "$SIMPAGE_HOSTS" | sed -n "${n}p")"
    elif [[ "$(caddy_rand2)" == "0" ]]; then
        proxy_dest="$CADDY_PROXY_NEWS"; proxy_pick_name="simulate-news"
    else
        proxy_dest="$CADDY_PROXY_HUB"; proxy_pick_name="simulate-hub"
    fi
}

caddy_say_random_pick() {
    printf "${green}已随机选择伪装目标: %s (%s)${plain}\n" "$proxy_pick_name" "$proxy_dest"
}

# 规范化并校验自定义目标网址：缺少协议时补 https://，去掉末尾 /，
# 只接受 http(s)://主机[:端口] (不接受路径、空格、引号、花括号，避免写坏 Caddyfile)。
# 成功: 规范化后的网址输出到 stdout；失败: 返回 1。
caddy_normalize_proxy_dest() {
    local u="$1"
    u="${u#"${u%%[![:space:]]*}"}"; u="${u%"${u##*[![:space:]]}"}"
    [[ -n "$u" ]] || return 1
    if ! [[ "$u" =~ ^[A-Za-z][A-Za-z0-9+.-]*:// ]]; then u="https://${u}"; fi
    while [[ "$u" == */ ]]; do u="${u%/}"; done
    [[ "$u" =~ ^https?://[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?(:[0-9]{1,5})?$ ]] || return 1
    printf '%s' "$u"
}

# caddy_pick_site_id <id>: 从已读取的 Sim Page 列表中按 id 选择
caddy_pick_site_id() {
    local id url title
    while IFS=$'\t' read -r id url title; do
        if [[ -n "$id" && "$id" == "$1" ]]; then
            proxy_mode="site"; proxy_site_id="$id"; proxy_dest="$url"; proxy_pick_name="$title"
            return 0
        fi
    done <<< "${SIMPAGE_HOSTS:-}"
    return 1
}

# caddy_resolve_proxy_choice <网址|news|hub|random|站点id>: 非交互选择
caddy_resolve_proxy_choice() {
    case "$1" in
        news) proxy_dest="$CADDY_PROXY_NEWS"; return 0 ;;
        hub) proxy_dest="$CADDY_PROXY_HUB"; return 0 ;;
        random)
            simpage_load_hosts
            caddy_pick_random_proxy
            caddy_say_random_pick
            return 0
            ;;
    esac
    # 没有点也没有协议的词是 Sim Page 站点 id，不是网址
    if simpage_valid_id "$1"; then
        simpage_load_hosts
        if caddy_pick_site_id "$1"; then return 0; fi
        echo -e "${red}Sim Page 列表中没有站点 id: ${1} (如果是主机名，请写完整网址，例如 http://${1})${plain}"
        if [[ -n "${SIMPAGE_HOSTS:-}" ]]; then echo "可用的站点:"; simpage_print_hosts; fi
        return 1
    fi
    if ! proxy_dest=$(caddy_normalize_proxy_dest "$1"); then
        proxy_dest=""
        printf "${red}伪装目标不是有效的网址: %s${plain}\n" "$1"
        return 1
    fi
}

# 选择反向代理伪装目标网站，结果写入:
#   proxy_dest     网址
#   proxy_mode     site (指定 Sim Page 站点) / random (随机，站点停用时自动更换) / custom (固定网址，不跟踪)
#   proxy_site_id  Sim Page 站点 id，没有则为 -
# 非交互: 环境变量 CADDY_PROXY_DEST = 网址 / news / hub / random / Sim Page 站点 id。
# 交互: 连接了 Sim Page 时列出它的全部站点，否则 news / hub；另有自定义，直接回车 = 随机。
caddy_choose_proxy_dest() {
    local choice custom norm i id url title random_text prompt
    local -a ids=()
    proxy_dest=""; proxy_pick_name=""; proxy_mode="custom"; proxy_site_id="-"
    if [[ -n "${CADDY_PROXY_DEST:-}" ]]; then
        caddy_resolve_proxy_choice "$CADDY_PROXY_DEST"
        return
    fi

    simpage_load_hosts
    if [[ -n "${SIMPAGE_HOSTS:-}" ]]; then
        echo -e "请选择反向代理伪装目标网站 (来自 Sim Page):"
        while IFS=$'\t' read -r id url title; do
            ids+=("$id")
            printf '  %s) %s  (%s)  [%s]\n' "${#ids[@]}" "$title" "$url" "$id"
        done <<< "$SIMPAGE_HOSTS"
        random_text="在以上站点中随机选一个 (该站点停用时，同步会自动换一个)"
        prompt="请选择 [1-$((${#ids[@]} + 1))，直接回车 = 随机]: "
    else
        ids=(news hub)
        echo -e "请选择反向代理伪装目标网站:"
        echo -e "  1) simulate-news  (${CADDY_PROXY_NEWS})"
        echo -e "  2) simulate-hub   (${CADDY_PROXY_HUB})"
        random_text="在 simulate-news / simulate-hub 中随机选一个"
        prompt="请选择 [1/2/3，直接回车 = 在 news / hub 中随机]: "
    fi
    custom=$((${#ids[@]} + 1))
    echo -e "  ${custom}) 自定义"
    echo -e "  直接回车 = ${random_text}"
    while true; do
        if ! read -rp "$prompt" choice; then choice=""; fi
        if [[ -z "$choice" ]]; then
            caddy_pick_random_proxy
            caddy_say_random_pick
            return 0
        fi
        i=0
        if [[ "$choice" =~ ^[0-9]{1,4}$ ]]; then i=$((10#$choice)); fi
        if ((i == custom)); then
            while true; do
                if ! read -rp "请输入伪装目标网址 (例如 https://example.com): " choice; then
                    echo -e "${red}未读取到输入，已中止。${plain}"
                    return 1
                fi
                if norm=$(caddy_normalize_proxy_dest "$choice"); then
                    proxy_dest="$norm"
                    return 0
                fi
                echo -e "${red}网址无效 (需要 http(s)://域名[:端口]，不含路径/空格)，请重新输入。${plain}"
            done
        elif ((i >= 1 && i < custom)); then
            choice="${ids[i - 1]}"
            if [[ -n "${SIMPAGE_HOSTS:-}" ]]; then caddy_pick_site_id "$choice"; else caddy_resolve_proxy_choice "$choice"; fi
            return
        fi
        printf "${red}无效选择: %s，请输入 1 到 %s 或直接回车。${plain}\n" "$choice" "$custom"
    done
}

# caddy_choose_for_domains <域名...>: 为每个域名选择目标 (多个域名时可以共用一个，也可以
# 分别选择)，结果写入 plan_dest / plan_mode / plan_site，下标与参数顺序一致
caddy_choose_for_domains() {
    local d i=0 each=""
    plan_dest=(); plan_mode=(); plan_site=()
    SIMPAGE_LOADED=""
    if [[ $# -gt 1 && -z "${CADDY_PROXY_DEST:-}" ]]; then
        echo -e "共有 $# 个域名，伪装站点:"
        echo -e "  1) 所有域名使用同一个 (默认)"
        echo -e "  2) 为每个域名分别选择"
        read -rp "请选择 [默认: 1]: " each || each=""
    fi
    for d in "$@"; do
        if [[ $i -eq 0 || "$each" == "2" ]]; then
            if [[ "$each" == "2" ]]; then printf "%b-- 域名 %s --%b\n" "$yellow" "$d" "$plain"; fi
            caddy_choose_proxy_dest && [[ -n "$proxy_dest" ]] || return 1
        fi
        plan_dest[i]="$proxy_dest"; plan_mode[i]="$proxy_mode"; plan_site[i]="$proxy_site_id"
        i=$((i + 1))
    done
}

# 更换已配置域名的伪装目标，不重走向导，也不需要 Cloudflare Token:
# 只改该域名的 reverse_proxy 目标与 Host 头，校验并重载 Caddy，失败自动恢复。
# 用法: FNode caddy-host [域名] [网址|news|hub|random|站点id]
caddy_host() {
    local cf=/etc/caddy/Caddyfile dom="${2:-}" pick ok why hl cur host d target i=0
    local CADDY_PROXY_DEST="${3:-${CADDY_PROXY_DEST:-}}"
    local -a doms=()
    if [[ ! -f "$cf" ]] || ! command -v caddy >/dev/null 2>&1; then
        echo -e "${red}未找到 Caddy 或 ${cf}，请先运行 Caddy 向导 (菜单 18 / FNode caddy)。${plain}"
        return 1
    fi
    if [[ -z "$dom" ]]; then
        echo -e "Caddyfile 中的域名:"
        while IFS=$'\t' read -r d target; do
            [[ -n "$d" ]] || continue
            i=$((i + 1)); doms+=("$d")
            printf '  %s) %s  → %s\n' "$i" "$d" "$target"
        done <<< "$(caddy_site_list "$cf")"
        if [[ $i -eq 0 ]]; then echo -e "${yellow}Caddyfile 里没有站点。${plain}"; return 1; fi
        read -rp "要更换哪个域名 (编号或域名，回车取消): " pick
        if [[ -z "$pick" ]]; then echo "已取消，未做任何更改。"; return 1; fi
        dom="$pick"
        if [[ "$pick" =~ ^[0-9]{1,4}$ ]] && ((10#$pick >= 1 && 10#$pick <= i)); then dom="${doms[10#$pick - 1]}"; fi
    fi
    IFS=$'\t' read -r ok why hl cur host <<< "$(caddy_site_locate "$cf" "$dom")"
    if [[ "$ok" != "OK" ]]; then
        printf "${red}%s %s，未做任何更改。${plain}\n" "$dom" "$(caddy_locate_text "$why")"
        return 1
    fi
    printf '%s 当前目标: %s\n' "$dom" "$cur"
    SIMPAGE_LOADED=""
    if ! caddy_choose_proxy_dest || [[ -z "$proxy_dest" ]]; then
        echo -e "${red}未能确定伪装目标，未做任何更改。${plain}"
        return 1
    fi
    simpage_lock || return 1
    if [[ "$cur" == "$proxy_dest" && "$host" == "${proxy_dest#*://}" ]]; then
        echo -e "${green}${dom} 已经在使用 ${proxy_dest}。${plain}"
    elif caddy_apply_targets <<< "${dom}"$'\t'"${proxy_dest}"; then
        echo -e "${green}已更换 ${dom}: ${cur} → ${proxy_dest}${plain} (旧配置备份: ${CADDY_LAST_BACKUP})"
    else
        simpage_unlock
        return 1
    fi
    printf '%s\t%s\t%s\t%s\n' "$dom" "$proxy_mode" "$proxy_site_id" "$proxy_dest" | simpage_sites_put merge ||
        echo -e "${red}无法写入 ${SIMPAGE_SITES}，该域名不会自动同步。${plain}"
    simpage_unlock
}
# ---- end caddy proxy target helpers ----

# ---- caddy domains and certificates view (read-only) ----

# 可能存放 Caddy 证书的数据目录 (其下有 certificates/)；CADDY_DATA_DIR 可指定唯一目录
caddy_cert_roots() {
    local r u home seen=""
    local -a cand=()
    if [[ -n "${CADDY_DATA_DIR:-}" ]]; then
        cand+=("$CADDY_DATA_DIR")
    else
        if [[ -n "${XDG_DATA_HOME:-}" ]]; then cand+=("${XDG_DATA_HOME}/caddy"); fi
        # systemd 服务用户不是 root 时 (例如 apt 安装的 caddy 用户)，数据在该用户的家目录下
        u=$(sed -n 's/^User=//p' /etc/systemd/system/caddy.service /lib/systemd/system/caddy.service /usr/lib/systemd/system/caddy.service 2>/dev/null | head -n1)
        if [[ -n "$u" && "$u" != "root" ]]; then
            home=$(getent passwd "$u" 2>/dev/null | cut -d: -f6)
            if [[ -n "$home" ]]; then cand+=("${home}/.local/share/caddy"); fi
        fi
        cand+=("/root/.local/share/caddy" "/var/lib/caddy/.local/share/caddy")
    fi
    for r in "${cand[@]}"; do
        [[ -d "${r}/certificates" ]] || continue
        case "|${seen}|" in *"|${r}|"*) continue ;; esac
        seen+="|${r}"
        echo "$r"
    done
}

# caddy_site_list <Caddyfile>: one line per site address, "域名<TAB>反代目标"
# (全局块、片段 (name) {} 和命名匹配器不算；逗号/空格分隔的多个地址各一行；
# 地址里的协议和端口被去掉；没有 reverse_proxy 时目标为 -)
caddy_site_list() {
    [[ -f "$1" ]] || return 0
    awk '
        function strip(s) { sub(/#.*/, "", s); gsub(/^[ \t\r]+|[ \t\r]+$/, "", s); return s }
        function flush(   i) { for (i = 1; i <= nd; i++) print doms[i] "\t" (proxy == "" ? "-" : proxy); nd = 0; proxy = "" }
        {
            t = strip($0)
            if (depth == 0 && t != "" && t != "{" && t ~ /\{$/ && t !~ /^\(/ && t !~ /^@/) {
                a = t; sub(/[ \t]*\{$/, "", a)
                n = split(a, p, /[ \t,]+/)
                for (i = 1; i <= n; i++) {
                    d = p[i]; sub(/^[A-Za-z]+:\/\//, "", d); sub(/\/.*$/, "", d); sub(/:[0-9]+$/, "", d)
                    if (d != "") doms[++nd] = d
                }
            } else if (nd > 0 && proxy == "" && t ~ /^reverse_proxy[ \t]/) {
                m = split(t, q, /[ \t]+/)
                for (i = 2; i <= m; i++) {
                    if (q[i] == "{" || q[i] == "") continue
                    if (substr(q[i], 1, 1) == "/") continue   # path matcher
                    proxy = q[i]; break
                }
            }
            c = t; o = gsub(/\{/, "{", c); e = gsub(/\}/, "}", c); depth += o - e
            if (depth <= 0) { depth = 0; flush() }
        }
        END { flush() }
    ' "$1"
}

# caddy_epoch <openssl notAfter 文本>: 秒数；date 不支持时输出为空
caddy_epoch() { date -d "$1" +%s 2>/dev/null; }

# caddy_cert_records: 扫描证书库，每张证书一行 (TAB 分隔):
# 域名  CA  到期日  剩余天数  状态(ok|soon|expired|bad|nossl)  证书文件
caddy_cert_records() {
    local root crt name dir domain ca enddate edate end now days status issuer
    now=$(date +%s)
    local have_ssl=1
    command -v openssl &>/dev/null || have_ssl=0
    local seen=""
    while IFS= read -r root; do
        [[ -n "$root" ]] || continue
        for crt in "$root"/certificates/*/*/*.crt; do
            [[ -f "$crt" ]] || continue
            case "|${seen}|" in *"|${crt}|"*) continue ;; esac
            seen+="|${crt}"
            name=$(basename "$(dirname "$crt")")
            dir=$(basename "$(dirname "$(dirname "$crt")")")
            domain="$name"
            if [[ "$domain" == wildcard_.* ]]; then domain="*.${domain#wildcard_.}"; fi
            if [[ $have_ssl == 0 ]]; then
                printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$domain" "$dir" "-" "-" "nossl" "$crt"
                continue
            fi
            enddate=$(openssl x509 -enddate -noout -in "$crt" 2>/dev/null | sed 's/^notAfter=//')
            if [[ -z "$enddate" ]]; then
                printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$domain" "$dir" "-" "-" "bad" "$crt"
                continue
            fi
            issuer=$(openssl x509 -issuer -noout -nameopt RFC2253 -in "$crt" 2>/dev/null | sed 's/^issuer=//')
            ca=$(printf '%s' "$issuer" | sed -n 's/.*\(^\|,\)O=\([^,]*\).*/\2/p')
            [[ -n "$ca" ]] || ca=$(printf '%s' "$issuer" | sed -n 's/.*\(^\|,\)CN=\([^,]*\).*/\2/p')
            [[ -n "$ca" ]] || ca="$dir"
            end=$(caddy_epoch "$enddate")
            edate="$enddate"; days="-"
            if [[ -n "$end" ]]; then
                edate=$(date -d "@${end}" +%F 2>/dev/null || echo "$enddate")
                days=$(( (end - now) / 86400 ))
                if (( end < now )); then days=$(( -((now - end) / 86400) )); fi
            fi
            # 状态用 openssl 判断，不依赖 date 的解析
            if ! openssl x509 -checkend 0 -noout -in "$crt" >/dev/null 2>&1; then
                status="expired"
            elif ! openssl x509 -checkend 1209600 -noout -in "$crt" >/dev/null 2>&1; then
                status="soon"
            else
                status="ok"
            fi
            printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$domain" "$ca" "$edate" "$days" "$status" "$crt"
        done
    done < <(caddy_cert_roots)
}

# 状态文字 (带颜色)
caddy_status_text() {
    case "$1" in
        ok) echo -e "${green}有效${plain}" ;;
        soon) echo -e "${yellow}即将过期 (<14天)${plain}" ;;
        expired) echo -e "${red}已过期${plain}" ;;
        nossl) echo -e "${yellow}未知 (缺少 openssl)${plain}" ;;
        *) echo -e "${red}无法解析${plain}" ;;
    esac
}

# 只读: 显示 Caddyfile 里的域名与 Caddy 证书库里的证书 (不改配置、不重启、不显示 Token)
caddy_domains() {
    local cf="/etc/caddy/Caddyfile" env_file="/etc/caddy/caddy.env"
    local sites recs port state dom proxy key hit wild found ca ed dl st crt n_nocert=0
    echo -e "${yellow}===== Caddy 域名与证书 =====${plain}"

    # Caddy 本身
    if command -v caddy &>/dev/null; then
        echo -e "Caddy:        ${green}已安装${plain} ($(caddy version 2>/dev/null | head -n1 | awk '{print $1}'))"
    else
        echo -e "Caddy:        ${yellow}未安装${plain} (菜单 18 / FNode caddy 可安装并配置)"
    fi
    if command -v systemctl &>/dev/null && systemctl cat caddy &>/dev/null; then
        state=$(systemctl is-active caddy 2>/dev/null)
        if [[ "$state" == "active" ]]; then
            echo -e "服务状态:     ${green}运行中${plain}"
        else
            echo -e "服务状态:     ${yellow}${state:-未知}${plain}"
        fi
    fi
    if [[ -f "$env_file" ]] && grep -qE '^CLOUDFLARE_API_TOKEN=.+' "$env_file" 2>/dev/null; then
        echo -e "Cloudflare Token: ${green}已保存${plain} (不显示内容)"
    else
        echo -e "Cloudflare Token: ${yellow}未保存${plain}"
    fi

    # 域名
    echo
    echo -e "${yellow}-- Caddyfile 站点 (${cf}) --${plain}"
    sites=""
    if [[ -f "$cf" ]]; then
        port=$(caddy_current_port "$cf")
        echo -e "HTTPS 端口:   ${green}${port:-443}${plain}$([[ -z "$port" ]] && echo ' (默认)')"
        sites=$(caddy_site_list "$cf")
    else
        echo -e "${yellow}没有找到 ${cf}，还没有配置过 Caddy。请先运行 Caddy 向导 (菜单 18 / FNode caddy)。${plain}"
    fi

    recs=$(caddy_cert_records)
    if ! command -v openssl &>/dev/null; then
        echo -e "${yellow}没有找到 openssl，无法读取证书到期时间 (安装: apt install openssl / yum install openssl)。${plain}"
    fi

    if [[ -f "$cf" && -z "$sites" ]]; then
        echo -e "${yellow}Caddyfile 里没有站点地址。${plain}"
    fi
    if [[ -n "$sites" ]]; then
        # 表头里的中文每个字占两列，按显示宽度手动补空格
        printf '  域名%*s 反代目标%*s 证书\n' 30 "" 30 ""
        while IFS=$'\t' read -r dom proxy; do
            [[ -n "$dom" ]] || continue
            key="$dom"
            hit=$(printf '%s\n' "$recs" | awk -F'\t' -v d="$key" '$1 == d { print; exit }')
            wild=""
            if [[ -z "$hit" && "$dom" == *.*.* && "$dom" != \*.* ]]; then
                hit=$(printf '%s\n' "$recs" | awk -F'\t' -v d="*.${dom#*.}" '$1 == d { print; exit }')
                [[ -n "$hit" ]] && wild=" (通配符证书)"
            fi
            if [[ -n "$hit" ]]; then
                st=$(printf '%s' "$hit" | cut -f5); ed=$(printf '%s' "$hit" | cut -f3); dl=$(printf '%s' "$hit" | cut -f4)
                printf '  %-34s %-38s %s\n' "$dom" "$proxy" "$(caddy_status_text "$st") ${ed} (剩 ${dl} 天)${wild}"
            else
                n_nocert=$((n_nocert + 1))
                printf '  %-34s %-38s %s\n' "$dom" "$proxy" "$(echo -e "${yellow}暂无证书${plain}")"
            fi
        done <<< "$sites"
        if [[ $n_nocert -gt 0 ]]; then
            echo -e "${yellow}有 ${n_nocert} 个域名还没有证书: 请检查域名解析和 Cloudflare Token，用 FNode caddy 重新配置，或查看 Caddy 日志 (journalctl -u caddy -n 50 --no-pager)。${plain}"
        fi
    fi

    # 证书库
    echo
    echo -e "${yellow}-- Caddy 证书库 --${plain}"
    if [[ -z "$recs" ]]; then
        echo -e "${yellow}没有找到任何证书。${plain}"
        echo -e "已查找: $(caddy_cert_roots | sed 's|$|/certificates|' | tr '\n' ' ')(默认 /root/.local/share/caddy 与 /var/lib/caddy/.local/share/caddy)"
    else
        printf '  域名%*s %-22s 到期日%*s 剩余天 状态\n' 30 "" "CA" 6 ""
        while IFS=$'\t' read -r dom ca ed dl st crt; do
            [[ -n "$dom" ]] || continue
            found=""
            if [[ -f "$cf" ]]; then
                found=$(printf '%s\n' "$sites" | awk -F'\t' -v d="$dom" '
                    $1 == d { print "y"; exit }
                    d ~ /^\*\./ { suf = substr(d, 2); if (length($1) > length(suf) && substr($1, length($1) - length(suf) + 1) == suf) { print "y"; exit } }')
            fi
            printf '  %-34s %-22s %-12s %-6s %s%s\n' "$dom" "${ca:0:22}" "$ed" "$dl" "$(caddy_status_text "$st")" \
                "$([[ -f "$cf" && -z "$found" ]] && echo -e " ${yellow}[不在 Caddyfile 中]${plain}")"
        done <<< "$recs"
    fi
    echo
    echo -e "只读视图: 没有修改任何 Caddy 配置，也没有重启服务。"
    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}
# ---- end caddy domains and certificates view ----

# 配置 Caddy 反向代理与证书申请 (支持多域名)
setup_caddy_reverse_proxy() {
    if ! caddy_ensure; then
        echo -e "${red}Caddy (含 Cloudflare DNS 模块) 不可用，配置已中止。${plain}"
        if [[ $# == 0 ]]; then before_show_menu; fi
        return 1
    fi

    echo -e "${yellow}===== Caddy 反向代理与 Cloudflare DNS 证书配置向导 =====${plain}"

    # 自动探测 /etc/FNode/config.json 中已配置的 CertDomain
    detected_domains=""
    if [[ -f "/etc/FNode/config.json" ]]; then
        detected_domains=$(grep -E '"CertDomain":\s*"[^"]+"' /etc/FNode/config.json 2>/dev/null | sed -E 's/.*"CertDomain":\s*"([^"]+)".*/\1/' | tr '\n' ' ' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
    fi
    if [[ -n "$detected_domains" ]]; then
        echo -e "${green}检测到 FNode 配置文件 (config.json) 中的域名: ${detected_domains}${plain}"
    fi

    echo -e "请输入需要配置的域名 (支持多个域名，用逗号或空格分隔，例如: domain1.com, domain2.com)"
    read -rp "域名 [默认: ${detected_domains:-domain.com}]: " input_domains
    caddy_domain_input="${input_domains:-$detected_domains}"
    if [ -z "$caddy_domain_input" ]; then
        echo -e "${red}域名不能为空！${plain}"
        if [[ $# == 0 ]]; then before_show_menu; fi
        return 1
    fi

    # 解析多个域名 (兼容逗号、分号、空格分隔)
    IFS=',; ' read -r -a domain_list <<< "$caddy_domain_input"
    valid_domains=()
    for d in "${domain_list[@]}"; do
        clean_d=$(echo "$d" | tr -d '"' | tr -d "'" | xargs)
        # accept a pasted URL or host:port, keep the bare host: the HTTPS port is
        # the global https_port (FNode caddy-port), a port in the site address
        # would make Caddy serve a different port than the certificate setup expects
        clean_d="${clean_d#http://}"; clean_d="${clean_d#https://}"; clean_d="${clean_d%%/*}"
        if [[ "$clean_d" == *:* ]]; then
            echo -e "${yellow}域名 ${clean_d} 带端口，已去掉端口，只用 ${clean_d%%:*} (HTTPS 端口请用菜单 20 / FNode caddy-port 设置)。${plain}"
            clean_d="${clean_d%%:*}"
        fi
        if [[ -n "$clean_d" ]]; then
            valid_domains+=("$clean_d")
        fi
    done

    if [[ ${#valid_domains[@]} -eq 0 ]]; then
        echo -e "${red}未能识别有效的域名输入！${plain}"
        if [[ $# == 0 ]]; then before_show_menu; fi
        return 1
    fi

    existing_token=""
    if [[ -f "/etc/caddy/caddy.env" ]]; then
        existing_token=$(grep -E '^CLOUDFLARE_API_TOKEN=' /etc/caddy/caddy.env 2>/dev/null | cut -d '=' -f2-)
    fi

    if [[ -n "$existing_token" ]]; then
        caddy_read_secret "请输入 Cloudflare API Token (显示前5位+****+后5位) [直接回车使用已保存的 Token]:"
        cf_token=$(caddy_clean_token "$CADDY_SECRET")
        cf_token="${cf_token:-$existing_token}"
    else
        caddy_read_secret "请输入 Cloudflare API Token (显示前5位+****+后5位，用于 DNS-01 验证申请证书):"
        cf_token=$(caddy_clean_token "$CADDY_SECRET")
    fi
    CADDY_SECRET=""

    if [ -z "$cf_token" ]; then
        echo -e "${red}Cloudflare API Token 不能为空！${plain}"
        if [[ $# == 0 ]]; then before_show_menu; fi
        return 1
    fi
    if ! caddy_token_ok "$cf_token"; then
        echo -e "${red}配置已中止，没有改动任何文件。${plain}"
        if [[ $# == 0 ]]; then before_show_menu; fi
        return 1
    fi
    if [[ "$cf_token" == "$existing_token" ]]; then
        echo -e "${green}使用已保存的 Token: $(caddy_mask_token "$cf_token") (长度 ${#cf_token}，格式检查通过)${plain}"
    else
        echo -e "${green}Token 格式检查通过 (长度 ${#cf_token})。${plain}"
    fi

    if ! caddy_choose_for_domains "${valid_domains[@]}"; then
        echo -e "${red}未能确定反向代理伪装目标网站，配置已中止。${plain}"
        if [[ $# == 0 ]]; then before_show_menu; fi
        return 1
    fi

    # asked last, right before writing: it may replace the Caddy binary
    if ! caddy_ensure_token_support "$cf_token"; then
        echo -e "${red}Caddy 更新失败，配置已中止，Caddyfile 和已保存的 Token 没有改动。${plain}"
        if [[ $# == 0 ]]; then before_show_menu; fi
        return 1
    fi

    mkdir -p /etc/caddy
    env_backup=""
    if [[ -f /etc/caddy/caddy.env ]]; then
        env_backup=$(mktemp /etc/caddy/.caddy.env.XXXXXX)
        cp -f /etc/caddy/caddy.env "$env_backup"
        chmod 600 "$env_backup"
    fi
    echo "CLOUDFLARE_API_TOKEN=${cf_token}" > /etc/caddy/caddy.env
    chmod 600 /etc/caddy/caddy.env

    caddyfile_content=""
    site_rows=""
    for i in "${!valid_domains[@]}"; do
        dom="${valid_domains[i]}"
        proxy_dest="${plan_dest[i]}"
        target_host="${proxy_dest#*://}"   # 目标网站的 Host (如 simulate-news.316293.xyz)
        site_rows+="${dom}"$'\t'"${plan_mode[i]}"$'\t'"${plan_site[i]}"$'\t'"${proxy_dest}"$'\n'
        caddyfile_content+="${dom} {
    encode gzip

    tls {
        dns cloudflare {env.CLOUDFLARE_API_TOKEN}
        protocols tls1.2 tls1.3
    }

    reverse_proxy ${proxy_dest} {
        header_up Host ${target_host}
        header_up X-Real-IP {http.request.remote}
        header_up X-Forwarded-Proto https
        header_up Cache-Control \"no-cache, no-store, must-revalidate\"
        header_up Pragma \"no-cache\"
        header_up Expires \"0\"

        header_down Cache-Control \"no-cache, no-store, must-revalidate\"
        header_down Pragma \"no-cache\"
        header_down Expires \"0\"
    }
}

"
    done

    caddy_backup=""
    caddy_write_mode=""
    keep_port=""
    if [[ -f "/etc/caddy/Caddyfile" ]]; then
        caddy_backup="/etc/caddy/Caddyfile.bak-$(date +%Y%m%d-%H%M%S)"
        cp -f /etc/caddy/Caddyfile "$caddy_backup"
        # overwriting must not lose a custom https_port (FNode caddy-port 8443): the
        # new file would fall back to 443 and fight FNode / nginx for it
        keep_port=$(caddy_current_port "$caddy_backup")
        echo -e "${yellow}检测到已存在 /etc/caddy/Caddyfile 配置文件 (已备份: ${caddy_backup})：${plain}"
        echo -e "1. 覆盖旧配置 (推荐)"
        echo -e "2. 追加新域名到现有配置后"
        read -rp "请选择 [默认: 1]: " caddy_write_mode
        if [[ "$caddy_write_mode" == "2" ]]; then
            echo -e "
${caddyfile_content}" >> /etc/caddy/Caddyfile
        else
            { [[ -n "$keep_port" ]] && caddy_global_block "$keep_port"; echo "${caddyfile_content}"; } > /etc/caddy/Caddyfile
            [[ -n "$keep_port" ]] && echo -e "${yellow}已保留原来的 Caddy HTTPS 端口: ${keep_port}${plain}"
        fi
    else
        echo "${caddyfile_content}" > /etc/caddy/Caddyfile
    fi

    # validate before starting; a bad Caddyfile is rolled back, never reported as success
    if ! caddy_validate; then
        echo -e "${red}Caddyfile 校验失败 (caddy validate)，已恢复原配置，未启动 Caddy。${plain}"
        if [[ -n "$caddy_backup" ]]; then cp -f "$caddy_backup" /etc/caddy/Caddyfile; else rm -f /etc/caddy/Caddyfile; fi
        # the previous saved token comes back too (it was overwritten above)
        if [[ -n "$env_backup" ]]; then mv -f "$env_backup" /etc/caddy/caddy.env; else rm -f /etc/caddy/caddy.env; fi
        if [[ $# == 0 ]]; then before_show_menu; fi
        return 1
    fi

    # port check before the restart: if another program (FNode Reality node, nginx, ...)
    # already holds Caddy's HTTPS port, move Caddy to 8443 instead of failing to bind.
    # DNS-01 certificates do not need 443, so this is safe for issuing certs.
    cur_port=$(caddy_current_port /etc/caddy/Caddyfile)
    cur_port="${cur_port:-443}"
    port_holder=$(caddy_port_conflict "$cur_port")
    if [[ -n "${port_holder// /}" ]]; then
        echo -e "${yellow}端口 ${cur_port} 已被其他程序占用: ${port_holder}。Caddy 无法再监听它。${plain}"
        if caddy_valid_port 8443 && [[ -z "$(caddy_port_conflict 8443 | tr -d ' ')" ]] && caddy_set_https_port /etc/caddy/Caddyfile 8443 && caddy_validate; then
            echo -e "${green}已把 Caddy 的 HTTPS 端口改为 8443 (证书用 DNS-01 申请，不受影响；443 继续留给 ${port_holder})。${plain}"
        else
            echo -e "${red}无法自动改端口。请先停止占用 ${cur_port} 的程序，或执行: FNode caddy-port 8443${plain}"
            if [[ -n "$caddy_backup" ]]; then cp -f "$caddy_backup" /etc/caddy/Caddyfile; fi
            [[ -n "$env_backup" ]] && rm -f "$env_backup"
            if [[ $# == 0 ]]; then before_show_menu; fi
            return 1
        fi
    fi

    # remember which Sim Page site each domain uses (FNode simpage sync); a rewritten
    # Caddyfile holds only these domains, an appended one keeps the others
    if ! printf '%s' "$site_rows" | simpage_sites_put "$([[ "$caddy_write_mode" == "2" ]] && echo merge || echo reset)"; then
        echo -e "${yellow}无法写入 ${SIMPAGE_SITES}，这些域名不会自动同步。${plain}"
    fi

    echo -e "${green}正在启动 Caddy 服务并申请证书...${plain}"
    if ! caddy_restart_checked; then
        [[ -n "$env_backup" ]] && rm -f "$env_backup"
        echo -e "${red}Caddy 启动失败，配置未完成。Caddyfile: /etc/caddy/Caddyfile${caddy_backup:+ (旧配置备份: ${caddy_backup})}${plain}"
        if [[ $# == 0 ]]; then before_show_menu; fi
        return 1
    fi

    [[ -n "$env_backup" ]] && rm -f "$env_backup"
    echo -e "${green}========================================${plain}"
    echo -e "${green}Caddy 多域名反向代理已成功配置！${plain}"
    echo -e "已配置域名列表:"
    for i in "${!valid_domains[@]}"; do
        dom="${valid_domains[i]}"
        echo -e "  - 域名: ${dom}"
        echo -e "    伪装反代目标: ${plan_dest[i]}"
        echo -e "    证书路径: /root/.local/share/caddy/certificates/acme-v02.api.letsencrypt.org-directory/${dom}/${dom}.crt"
        echo -e "    私钥路径: /root/.local/share/caddy/certificates/acme-v02.api.letsencrypt.org-directory/${dom}/${dom}.key"
    done
    echo -e "更换某个域名的伪装站点: FNode caddy-host <域名>"
    if [[ -s "$SIMPAGE_SITES" && -s "$SIMPAGE_CONF" ]] && [[ "$(simpage_auto status)" == *未启用* ]]; then
        echo -e "${yellow}站点网址变化时自动跟随: FNode simpage auto on (目前未启用)${plain}"
    fi
    echo -e "${green}现在你可以运行 FNode 生成配置，并在各节点中选择 'file' 模式自动对接对应域名的证书！${plain}"
    echo -e "${green}========================================${plain}"
    if [[ $# == 0 ]]; then
        before_show_menu
    fi
}

# 修改 Caddy 的 HTTPS 端口 (默认 8443，把 443 留给 FNode，用于 Reality 自偷的 dest)
# 用法: FNode caddy-port [端口]，也可用环境变量 CADDY_HTTPS_PORT
set_caddy_port() {
    local caddy_file="/etc/caddy/Caddyfile" arg_port="${2:-${CADDY_HTTPS_PORT:-}}"
    if [[ ! -f "$caddy_file" ]] || ! command -v caddy &>/dev/null; then
        echo -e "${red}未找到 Caddy 或 ${caddy_file}，请先运行 Caddy 向导 (菜单 18 / FNode caddy)。${plain}"
        if [[ $# == 0 ]]; then before_show_menu; fi
        return 1
    fi

    local current new_port conflict go
    current=$(caddy_current_port "$caddy_file")
    current="${current:-443}"
    echo -e "当前 Caddy HTTPS 端口: ${green}${current}${plain}"

    new_port="$arg_port"
    if [[ -z "$new_port" ]]; then
        if [[ -t 0 ]]; then
            read -rp "新的 Caddy HTTPS 端口 (默认 8443；443 = 恢复默认): " new_port
        fi
        new_port="${new_port:-8443}"
    fi
    if ! caddy_valid_port "$new_port"; then
        echo -e "${red}端口必须是 1-65535 之间的数字: ${new_port}${plain}"
        if [[ $# == 0 ]]; then before_show_menu; fi
        return 1
    fi
    if [[ "$new_port" == "$current" ]]; then
        echo -e "${green}Caddy 已经在使用端口 ${current}，无需修改。${plain}"
        if [[ $# == 0 ]]; then before_show_menu; fi
        return 0
    fi

    conflict=$(caddy_port_conflict "$new_port")
    if [[ -n "${conflict// /}" ]]; then
        echo -e "${yellow}警告: 端口 ${new_port} 已被其他进程监听: ${conflict}${plain}"
        if [[ -t 0 ]]; then
            read -rp "仍然继续? [y/N]: " go
            if [[ "$go" != "y" && "$go" != "Y" ]]; then
                if [[ $# == 0 ]]; then before_show_menu; fi
                return 1
            fi
        fi
    fi

    if [[ "$(caddy_global_state "$caddy_file")" == "unsafe" ]]; then
        echo -e "${yellow}Caddyfile 开头的全局选项块无法安全地自动修改，文件保持原样。请手动处理:${plain}"
        echo -e "  在文件开头唯一的全局块 { ... } 里加入一行: https_port ${new_port}  (443 = 删除该行)"
        if [[ $# == 0 ]]; then before_show_menu; fi
        return 1
    fi

    local backup
    backup="${caddy_file}.bak.$(date +%Y%m%d%H%M%S)"
    cp -f "$caddy_file" "$backup"
    if ! caddy_set_https_port "$caddy_file" "$new_port"; then
        cp -f "$backup" "$caddy_file"
        echo -e "${red}修改 Caddyfile 失败，已恢复备份 ${backup}${plain}"
        if [[ $# == 0 ]]; then before_show_menu; fi
        return 1
    fi

    local check_ok=0
    if [[ -f /etc/caddy/caddy.env ]]; then
        (set -a; . /etc/caddy/caddy.env; caddy validate --config "$caddy_file" --adapter caddyfile >/dev/null 2>&1) && check_ok=1
    else
        caddy validate --config "$caddy_file" --adapter caddyfile >/dev/null 2>&1 && check_ok=1
    fi
    if [[ $check_ok -ne 1 ]]; then
        cp -f "$backup" "$caddy_file"
        echo -e "${red}caddy validate 未通过，已恢复原 Caddyfile (备份: ${backup})。请检查后重试。${plain}"
        if [[ $# == 0 ]]; then before_show_menu; fi
        return 1
    fi

    echo -e "${green}正在重启 Caddy...${plain}"
    if [[ x"${release}" == x"alpine" ]]; then
        service caddy restart
    else
        systemctl restart caddy
    fi
    sleep 3
    if command -v ss &>/dev/null; then
        ss -ltnp 2>/dev/null | grep -E ":${new_port}[[:space:]]" || echo -e "${yellow}暂未看到端口 ${new_port} 在监听，请查看: systemctl status caddy${plain}"
    fi

    local domain
    domain=$(caddy_first_domain "$caddy_file")
    echo -e "${green}========================================${plain}"
    echo -e "Caddy HTTPS 端口: ${green}${new_port}${plain} (备份: ${backup})"
    if [[ "$new_port" != "443" ]]; then
        echo -e "${green}Reality in the panel: Destination Site = ${domain:-<域名>}, port = ${new_port}, Connection/Server port 443, flow xtls-rprx-vision, multiplex off. Caddy is on ${new_port}, FNode must be the one on 443.${plain}"
        if [[ "$current" == "443" ]]; then
            echo -e "${yellow}Caddy 之前在 443: 请确认现在 443 只被 FNode 占用 (ss -ltnp | grep ':443 ')，必要时重启 FNode。${plain}"
        fi
        echo -e "验证: curl -v https://${domain:-<域名>}:${new_port}/ (应返回带有效证书的伪装站点)"
    else
        echo -e "${yellow}已恢复默认: Caddy 占用 443，同机 FNode 不能再监听 443。${plain}"
    fi
    echo -e "${green}========================================${plain}"
    if [[ $# == 0 ]]; then before_show_menu; fi
}

# ---- ignore-panel-outbounds (tested by conf/ignore_panel_outbounds_test.go) ----

# ignore_panel_outbounds_read <config.json>: the first value written for the
# key (true, false or whatever else is there), empty when the key is absent
ignore_panel_outbounds_read() {
    grep -Eo '"IgnorePanelOutbounds"[[:space:]]*:[[:space:]]*[^],}[:space:]]+' "$1" 2>/dev/null | head -n 1 | sed -E 's/^.*:[[:space:]]*//; s/"//g'
}

# ignore_panel_outbounds_set <on|off> <config.json>: set the top-level
# "IgnorePanelOutbounds" key in place (comments stay), backup first.
# IGNORE_PANEL_BACKUP is set to the backup path, or empty when nothing needed
# changing ("off" while the key is absent)
ignore_panel_outbounds_set() {
    local val="false" f="$2" bak
    [[ "$1" == "on" ]] && val="true"
    IGNORE_PANEL_BACKUP=""
    if grep -q '"IgnorePanelOutbounds"' "$f"; then
        bak="${f}.bak-$(date +%Y%m%d-%H%M%S)"
        cp -f "$f" "$bak" || return 1
        # any current value form (true, false, "true", 1, ...) becomes the new one
        sed -i -E "s/(\"IgnorePanelOutbounds\"[[:space:]]*:[[:space:]]*)[^],}[:space:]]+/\1${val}/" "$f" || { cp -f "$bak" "$f"; return 1; }
    elif [[ "$val" == "true" ]]; then
        bak="${f}.bak-$(date +%Y%m%d-%H%M%S)"
        cp -f "$f" "$bak" || return 1
        # insert after the first "{" that is not on a comment line
        if ! awk -v v="$val" '!done && $0 !~ /^[[:space:]]*(\/\/|#|\/\*|\*)/ && index($0, "{") { sub(/[{]/, "{\n  \"IgnorePanelOutbounds\": " v ","); done = 1 } { print } END { exit !done }' "$f" > "${f}.tmp"; then
            rm -f "${f}.tmp"
            return 1
        fi
        # write through the original file so its mode (the config holds tokens) stays
        cat "${f}.tmp" > "$f" && rm -f "${f}.tmp" || return 1
    else
        return 0
    fi
    IGNORE_PANEL_BACKUP="$bak"
}

# ---- end ignore-panel-outbounds ----

# FNode ignore-panel-outbounds on|off|status: emergency switch for a landing node
# whose dashboard-synced outbounds point back at itself (works from SSH)
#
# The binary is asked what it will really use (FNode config ignore-panel-outbounds):
# a binary without that command is too old for the option, and the command
# then says so instead of claiming success.
ignore_panel_outbounds_binary_state() {
    [[ -x /usr/local/FNode/FNode ]] || return 1
    /usr/local/FNode/FNode config ignore-panel-outbounds -c "$1" 2>/dev/null
}

ignore_panel_outbounds_hint() {
    if [[ x"${release}" == x"alpine" ]] || ! command -v journalctl &>/dev/null; then
        echo "FNode log"
    else
        echo "journalctl -u FNode -e   (只看相关行: journalctl -u FNode -e | grep -i ignoring)"
    fi
}

# ignore_panel_outbounds_run <on|off|status>: 0 = done and verified
ignore_panel_outbounds_run() {
    local mode="$1" f="${FNODE_CONFIG:-/etc/FNode/config.json}" want pre post fileval rc
    if [[ ! -f "$f" ]]; then
        echo -e "${red}未找到 ${f}${plain}"
        return 1
    fi
    fileval=$(ignore_panel_outbounds_read "$f")
    case "$mode" in
        status|"")
            post=$(ignore_panel_outbounds_binary_state "$f")
            echo -e "config.json (${f}): IgnorePanelOutbounds = ${fileval:-未设置 (默认 off)}"
            if [[ -z "$post" ]]; then
                echo -e "${yellow}已安装的 FNode 不支持此选项或配置无法解析 (版本: $(/usr/local/FNode/FNode version --short 2>/dev/null || echo 未知))，请先运行: FNode update${plain}"
                return 1
            fi
            case "$post" in
                on) echo -e "FNode 将使用: ${red}on${plain} (面板同步的自定义出站及其路由被忽略)" ;;
                off) echo -e "FNode 将使用: ${green}off${plain}" ;;
                *) echo -e "FNode 将使用: ${yellow}${post}${plain}" ;;
            esac
            ;;
        on|off)
            want="$mode"
            pre=$(ignore_panel_outbounds_binary_state "$f")
            ignore_panel_outbounds_set "$mode" "$f" || { echo -e "${red}写入 ${f} 失败 (未找到顶层 { 或无权限)，请手动在最外层加入 \"IgnorePanelOutbounds\": true${plain}"; return 1; }
            if [[ -z "$pre" ]]; then
                # no output before the edit: binary lacks the command (too old) or the config never parsed
                echo -e "${yellow}已写入 ${f} 的 IgnorePanelOutbounds = ${mode} (备份: ${IGNORE_PANEL_BACKUP:-无})，但无法确认生效:${plain}"
                echo -e "${red}已安装的 FNode 过旧(不认识此选项)，或当前 config.json 本身无法解析 (版本: $(/usr/local/FNode/FNode version --short 2>/dev/null || echo 未知))。请先运行 FNode update，再重试。未重启 FNode。${plain}"
                return 1
            fi
            post=$(ignore_panel_outbounds_binary_state "$f")
            if [[ -z "$post" ]] || { [[ "$want" == "on" ]] && [[ "$post" != "on" ]]; } || { [[ "$want" == "off" ]] && [[ "$post" == "on" ]]; }; then
                [[ -n "$IGNORE_PANEL_BACKUP" ]] && cp -f "$IGNORE_PANEL_BACKUP" "$f"
                echo -e "${red}写入后 FNode 读到的状态是 \"${post:-无法解析}\"，与期望的 ${want} 不符，已恢复原配置 (${IGNORE_PANEL_BACKUP:-无需恢复})。请手动检查 ${f} 中的 IgnorePanelOutbounds 写法。${plain}"
                return 1
            fi
            restart 0
            check_status
            rc=$?
            echo -e "${green}========================================${plain}"
            echo -e "IgnorePanelOutbounds: ${post} (config.json: $(ignore_panel_outbounds_read "$f"); 备份: ${IGNORE_PANEL_BACKUP:-无变化})"
            if [[ $rc -eq 0 ]]; then
                echo -e "FNode 已重启并运行中: ${green}active${plain}"
            else
                echo -e "FNode ${red}未在运行${plain}，请查看日志"
            fi
            echo -e "日志: $(ignore_panel_outbounds_hint)"
            echo -e "${green}========================================${plain}"
            [[ $rc -eq 0 ]] || return 1
            ;;
        *)
            echo "用法: FNode ignore-panel-outbounds on|off|status"
            return 1
            ;;
    esac
}

# $1 = 0 when called from the command line (no menu afterwards), $2 = mode
ignore_panel_outbounds() {
    local rc
    ignore_panel_outbounds_run "$2"
    rc=$?
    if [[ "$1" != "0" ]]; then
        before_show_menu
    fi
    return $rc
}

# menu entry: on / off / status sub-choices
ignore_panel_outbounds_menu() {
    echo -e "
  ${green}落地机自救: 忽略面板同步的自定义出站 (Ignore panel outbounds)${plain}
  ${green}1.${plain} 开启 on  (忽略面板的所有自定义出站及其路由，并重启 FNode)
  ${green}2.${plain} 关闭 off (恢复使用面板的自定义出站，并重启 FNode)
  ${green}3.${plain} 查看状态 status
  ${green}0.${plain} 返回
"
    local c
    read -rp "请输入选择 [0-3]: " c
    case "$c" in
        1) ignore_panel_outbounds_run on ;;
        2) ignore_panel_outbounds_run off ;;
        3) ignore_panel_outbounds_run status ;;
        0) ;;
        *) echo -e "${red}请输入正确的数字 [0-3]${plain}" ;;
    esac
    before_show_menu
}

# ---- sni-split helpers (tested by conf/sni_split_test.go; keep them free of side effects) ----

# sni_valid_domain <d>: a host name with at least one dot, optionally "*." in front
sni_valid_domain() {
    [[ "$1" =~ ^(\*\.)?[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)+$ ]]
}

# sni_normalize_list <list>: split on commas/spaces, lowercase, drop empties and
# duplicates, one name per line
sni_normalize_list() {
    printf '%s\n' "$1" | tr ', \t' '\n\n\n' | tr 'A-Z' 'a-z' | awk 'NF && !seen[$0]++'
}

# sni_split_conf <sni list> <anytls port> <default port> <ipv6: 0|1>: the stream
# block that routes 443 by SNI. Names in the list go to the AnyTLS port, every
# other (or missing) name to the default port.
sni_split_conf() {
    local d
    echo "# Managed by FNode (FNode sni-split). Do not edit by hand; run: FNode sni-split"
    echo "stream {"
    echo "    map \$ssl_preread_server_name \$fnode_sni_backend {"
    echo "        hostnames;"
    while read -r d; do
        [[ -n "$d" ]] && echo "        $d 127.0.0.1:$2;"
    done < <(sni_normalize_list "$1")
    echo "        default 127.0.0.1:$3;"
    echo "    }"
    echo "    server {"
    echo "        listen 443;"
    [[ "$4" == "1" ]] && echo "        listen [::]:443;"
    echo "        ssl_preread on;"
    echo "        proxy_connect_timeout 10s;"
    echo "        proxy_pass \$fnode_sni_backend;"
    echo "    }"
    echo "}"
}

# sni_split_parse <file>: snis=, anytls_port=, default_port= of a file written by
# sni_split_conf (nothing when the file does not exist)
sni_split_parse() {
    [[ -f "$1" ]] || return 0
    awk '
        /ssl_preread_server_name/ { inmap = 1; next }
        inmap && /^[ \t]*}/ { inmap = 0 }
        inmap && $2 ~ /^127\.0\.0\.1:[0-9]+;$/ {
            p = $2; sub(/^127\.0\.0\.1:/, "", p); sub(/;$/, "", p)
            if ($1 == "default") def = p
            else { snis = snis (snis == "" ? "" : ",") $1; ap = p }
        }
        END { print "snis=" snis; print "anytls_port=" ap; print "default_port=" def }
    ' "$1"
}

# sni_split_has_include <nginx.conf> <file>: the config already includes <file>
sni_split_has_include() {
    [[ -f "$1" ]] && grep -Fq "include $2;" "$1"
}

# sni_split_with_include <nginx.conf> <file>: the config text with exactly one
# top-level include line for <file> (added at the end when missing)
sni_split_with_include() {
    cat "$1"
    if ! sni_split_has_include "$1" "$2"; then
        [[ -n "$(tail -c1 "$1")" ]] && echo
        echo "# FNode sni-split"
        echo "include $2;"
    fi
}

# sni_split_without_include <nginx.conf> <file>: the config text without our include
sni_split_without_include() {
    grep -vF -e "include $2;" -e "# FNode sni-split" "$1"
}

# ---- end sni-split helpers ----

SNI_SPLIT_INC="/etc/nginx/fnode-stream.conf"
SNI_NGINX_CONF="/etc/nginx/nginx.conf"

# sni_port_holders <port>: names of the processes listening on a TCP port
sni_port_holders() {
    command -v ss &>/dev/null || return 0
    ss -ltnpH 2>/dev/null | awk -v p=":$1" '
        { n = split($4, a, ":"); if (":" a[n] != p) next }
        $0 ~ /users:/ { match($0, /\("[^"]+"/); print substr($0, RSTART + 2, RLENGTH - 3) }
        $0 !~ /users:/ { print "unknown" }
    ' | sort -u | tr '\n' ' '
}

sni_nginx_active() {
    if [[ x"${release}" == x"alpine" ]]; then
        service nginx status 2>/dev/null | grep -q started
    else
        systemctl is-active --quiet nginx
    fi
}

# nginx must be able to load the stream module: install nginx and its stream package
sni_ensure_nginx() {
    case "${release}" in
        debian|ubuntu)
            if ! command -v nginx &>/dev/null; then
                echo -e "${green}安装 nginx 与 stream 模块...${plain}"
                apt-get update -y >/dev/null 2>&1
                DEBIAN_FRONTEND=noninteractive apt-get install -y nginx libnginx-mod-stream || return 1
            elif ! dpkg -s libnginx-mod-stream >/dev/null 2>&1; then
                echo -e "${green}安装 libnginx-mod-stream...${plain}"
                DEBIAN_FRONTEND=noninteractive apt-get install -y libnginx-mod-stream || return 1
            fi
            ;;
        centos)
            if ! command -v nginx &>/dev/null; then
                echo -e "${green}安装 nginx 与 stream 模块...${plain}"
                yum install -y nginx nginx-mod-stream || yum install -y nginx || return 1
            elif ! rpm -q nginx-mod-stream >/dev/null 2>&1; then
                yum install -y nginx-mod-stream >/dev/null 2>&1 || true
            fi
            ;;
        alpine)
            if ! command -v nginx &>/dev/null; then
                echo -e "${green}安装 nginx 与 stream 模块...${plain}"
                apk add nginx nginx-mod-stream || return 1
            elif ! apk info -e nginx-mod-stream >/dev/null 2>&1; then
                apk add nginx-mod-stream || return 1
            fi
            ;;
        *)
            command -v nginx &>/dev/null || { echo -e "${red}此系统请手动安装带 stream 模块的 nginx。${plain}"; return 1; }
            ;;
    esac
    command -v nginx &>/dev/null
}

# nginx's own default site must not fight another service for port 80
sni_free_default_site() {
    local held
    held=$(sni_port_holders 80)
    held="${held//nginx/}"
    [[ -n "${held// /}" ]] || return 0
    if [[ -e /etc/nginx/sites-enabled/default ]]; then
        rm -f /etc/nginx/sites-enabled/default
        echo -e "${yellow}端口 80 已被 ${held}占用: 已停用 nginx 默认站点 (删除 /etc/nginx/sites-enabled/default 链接，原文件 sites-available/default 保留)。${plain}"
    fi
    if [[ -f /etc/nginx/conf.d/default.conf ]]; then
        mv /etc/nginx/conf.d/default.conf /etc/nginx/conf.d/default.conf.disabled-by-fnode
        echo -e "${yellow}端口 80 已被 ${held}占用: 已停用 /etc/nginx/conf.d/default.conf (改名为 default.conf.disabled-by-fnode)。${plain}"
    fi
    if grep -Eq '^[[:space:]]*listen[[:space:]]+(\[::\]:)?80[[:space:]]*(default_server)?;' "$SNI_NGINX_CONF" 2>/dev/null; then
        echo -e "${yellow}nginx.conf 自带的 http server 监听 80，可能与 ${held}冲突；如 nginx -t 或启动失败，请注释掉其中 server { ... } 段。${plain}"
    fi
}

sni_nginx_apply() {
    if [[ x"${release}" == x"alpine" ]]; then
        rc-update add nginx default >/dev/null 2>&1
        service nginx restart
    else
        systemctl enable nginx >/dev/null 2>&1
        if systemctl is-active --quiet nginx; then
            systemctl reload nginx || systemctl restart nginx
        else
            systemctl start nginx
        fi
    fi
}

# the blanket rule people add to send 443 to the AnyTLS port: it would bypass nginx
sni_remove_redirect() {
    local port="$1" yes="$2" rule ans
    command -v iptables &>/dev/null || return 0
    while read -r rule; do
        [[ -n "$rule" ]] || continue
        echo -e "${yellow}发现 iptables 规则会把 443 直接转到 ${port}，绕过 SNI 分流 (网站和 Reality 都会被打断):${plain}"
        echo "  iptables -t nat ${rule}"
        ans="y"
        if [[ "$yes" != "1" && -t 0 ]]; then
            read -rp "删除该规则? [Y/n]: " ans
            ans="${ans:-y}"
        fi
        if [[ "$ans" == "y" || "$ans" == "Y" ]]; then
            # shellcheck disable=SC2086
            if iptables -t nat ${rule/#-A /-D } 2>/dev/null; then
                echo -e "${green}已删除。若要恢复: iptables -t nat ${rule}${plain}"
                if command -v netfilter-persistent &>/dev/null; then netfilter-persistent save >/dev/null 2>&1; fi
                echo -e "${yellow}如规则写在开机脚本/iptables-persistent/rc.local 中，请同时从那里删除，否则重启后会回来。${plain}"
            else
                echo -e "${red}删除失败，请手动执行: iptables -t nat ${rule/#-A /-D }${plain}"
            fi
        else
            echo -e "${yellow}保留了该规则: 443 的流量不会经过 nginx。${plain}"
        fi
    done < <(iptables -t nat -S PREROUTING 2>/dev/null | grep -E -- "--dport 443 .*-j REDIRECT --to-ports ${port}\$")
}

sni_split_status() {
    local info snis anytls def
    echo -e "${green}443 SNI 分流状态${plain}"
    if [[ ! -f "$SNI_SPLIT_INC" ]] || ! sni_split_has_include "$SNI_NGINX_CONF" "$SNI_SPLIT_INC"; then
        echo -e "未启用 (没有 ${SNI_SPLIT_INC} 或 nginx.conf 没有 include)。启用: FNode sni-split"
        return 0
    fi
    info=$(sni_split_parse "$SNI_SPLIT_INC")
    snis=$(echo "$info" | sed -n 's/^snis=//p')
    anytls=$(echo "$info" | sed -n 's/^anytls_port=//p')
    def=$(echo "$info" | sed -n 's/^default_port=//p')
    echo -e "  ${snis//,/ } -> 127.0.0.1:${anytls}  (AnyTLS)"
    echo -e "  其他/无 SNI -> 127.0.0.1:${def}"
    if sni_nginx_active; then
        echo -e "  nginx: ${green}运行中${plain}"
    else
        echo -e "  nginx: ${red}未运行${plain}  (systemctl status nginx)"
    fi
    echo -e "  443 监听: $(sni_port_holders 443)"
    echo -e "  ${anytls} 监听: $(sni_port_holders "$anytls")  ${def} 监听: $(sni_port_holders "$def")"
}

# FNode sni-split off: remove our include and file, keep nginx installed
sni_split_off() {
    local ts conf_bak out
    ts=$(date +%Y%m%d-%H%M%S)
    if [[ ! -f "$SNI_SPLIT_INC" ]] && ! sni_split_has_include "$SNI_NGINX_CONF" "$SNI_SPLIT_INC"; then
        echo -e "${green}SNI 分流本来就没有启用。${plain}"
        return 0
    fi
    conf_bak="${SNI_NGINX_CONF}.bak-${ts}"
    cp -f "$SNI_NGINX_CONF" "$conf_bak" || return 1
    sni_split_without_include "$SNI_NGINX_CONF" "$SNI_SPLIT_INC" > "${SNI_NGINX_CONF}.tmp" && cat "${SNI_NGINX_CONF}.tmp" > "$SNI_NGINX_CONF"
    rm -f "${SNI_NGINX_CONF}.tmp"
    [[ -f "$SNI_SPLIT_INC" ]] && mv -f "$SNI_SPLIT_INC" "${SNI_SPLIT_INC}.off-${ts}"
    if ! out=$(nginx -t 2>&1); then
        cp -f "$conf_bak" "$SNI_NGINX_CONF"
        [[ -f "${SNI_SPLIT_INC}.off-${ts}" ]] && mv -f "${SNI_SPLIT_INC}.off-${ts}" "$SNI_SPLIT_INC"
        echo -e "${red}nginx -t 未通过，已恢复原配置:${plain}\n${out}"
        return 1
    fi
    sni_nginx_apply
    echo -e "${green}已关闭 443 SNI 分流 (备份: ${conf_bak}, ${SNI_SPLIT_INC}.off-${ts})。nginx 仍保持安装并在运行；不再需要可执行: systemctl disable --now nginx${plain}"
    echo -e "${yellow}443 现在没有人监听。把 FNode 节点的 Server port 改回 443，或用 FNode 的 Reality 节点占用 443。${plain}"
}

# FNode sni-split on [--sni a,b] [--anytls-port 8444] [--reality[-port] 8445 | --no-reality] [--yes]
sni_split_on() {
    local sni_list="${SNI_SPLIT_SNI:-}" anytls_port="${SNI_SPLIT_ANYTLS_PORT:-}" reality="" reality_port="${SNI_SPLIT_REALITY_PORT:-}" yes=0
    local caddy_file="/etc/caddy/Caddyfile" caddy_port="" default_port d ans holders ts out
    local inc_bak="" conf_bak="" had_inc=0 site
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --sni) sni_list="${2:-}"; shift; [[ $# -gt 0 ]] && shift ;;
            --anytls-port) anytls_port="${2:-}"; shift; [[ $# -gt 0 ]] && shift ;;
            --reality-port) reality=1; reality_port="${2:-}"; shift; [[ $# -gt 0 ]] && shift ;;
            --reality) reality=1; shift ;;
            --no-reality) reality=0; shift ;;
            --yes|-y) yes=1; shift ;;
            *) echo -e "${red}未知参数: $1${plain}"; echo "用法: FNode sni-split [on|off|status] [--sni a.example.com,b.example.com] [--anytls-port 8444] [--reality[-port] 8445 | --no-reality] [--yes]"; return 1 ;;
        esac
    done

    # ---- inputs ----
    if [[ -z "$sni_list" ]]; then
        if [[ -t 0 ]]; then
            read -rp "AnyTLS 客户端使用的 SNI 域名 (可多个，逗号分隔，例如 jp-j35c-n.888833.best): " sni_list
        fi
    fi
    if [[ -z "$(sni_normalize_list "$sni_list")" ]]; then
        echo -e "${red}需要至少一个 AnyTLS SNI 域名 (--sni 或环境变量 SNI_SPLIT_SNI)。${plain}"
        return 1
    fi
    while read -r d; do
        if ! sni_valid_domain "$d"; then
            echo -e "${red}SNI 域名不合法: ${d}${plain}"
            return 1
        fi
    done < <(sni_normalize_list "$sni_list")
    if [[ -z "$anytls_port" ]]; then
        anytls_port=8444
        if [[ -t 0 ]]; then
            read -rp "AnyTLS 节点在本机真正监听的端口 [默认 8444]: " ans
            anytls_port="${ans:-8444}"
        fi
    fi
    if [[ -z "$reality" ]]; then
        reality=0
        if [[ -t 0 ]]; then
            read -rp "这台 VPS 上还有 Reality 节点要共用 443 吗? [y/N]: " ans
            [[ "$ans" == "y" || "$ans" == "Y" ]] && reality=1
        fi
    fi
    if [[ "$reality" == "1" && -z "$reality_port" ]]; then
        reality_port=8445
        if [[ -t 0 ]]; then
            read -rp "Reality 节点的真实监听端口 (面板 Server port) [默认 8445]: " ans
            reality_port="${ans:-8445}"
        fi
    fi
    caddy_port=$(caddy_current_port "$caddy_file")
    for d in "$anytls_port" ${reality_port:+"$reality_port"}; do
        if ! caddy_valid_port "$d" || [[ "$d" == "443" ]]; then
            echo -e "${red}端口必须是 1-65535 且不能是 443: ${d}${plain}"
            return 1
        fi
    done
    if [[ -f "$caddy_file" ]]; then
        if [[ -z "$caddy_port" || "$caddy_port" == "443" ]]; then
            echo -e "${red}Caddy 还在使用 443 (Caddyfile 没有 https_port)。nginx 要占用 443，请先: FNode caddy-port 8443${plain}"
            return 1
        fi
    else
        caddy_port=8443
        echo -e "${yellow}没有找到 ${caddy_file}: 假定网站 (Caddy) 将运行在 8443。先用菜单 18 配置 Caddy，否则访问网站会连接失败。${plain}"
    fi
    if [[ "$reality" == "1" ]]; then
        default_port="$reality_port"
    else
        default_port="$caddy_port"
    fi
    if [[ "$anytls_port" == "$default_port" || ( "$reality" == "1" && "$reality_port" == "$caddy_port" ) || "$anytls_port" == "$caddy_port" ]]; then
        echo -e "${red}端口冲突: AnyTLS ${anytls_port} / Reality ${reality_port:--} / Caddy ${caddy_port} 必须互不相同。${plain}"
        return 1
    fi

    # ---- who holds 443 (nothing is touched before this is clear) ----
    holders=$(sni_port_holders 443)
    holders="${holders% }"
    if [[ -n "$holders" ]]; then
        if [[ "$holders" == "nginx" ]] && sni_split_has_include "$SNI_NGINX_CONF" "$SNI_SPLIT_INC"; then
            :   # our own nginx: reconfigure it
        elif [[ "$holders" == *nginx* ]]; then
            echo -e "${red}443 已被 nginx 占用 (不是本脚本配置的)。请把你自己的 nginx 配置改成 stream + ssl_preread，或先停用它。未做任何修改。${plain}"
            return 1
        elif [[ "${holders,,}" == *fnode* ]]; then
            echo -e "${red}443 现在由 FNode 自己监听 (某个节点的 Server port = 443，通常是 Reality 或 AnyTLS)。${plain}"
            echo -e "请先在面板把该节点的 Server port 改成: Reality -> ${reality_port:-8445}，AnyTLS -> ${anytls_port} (Connection port 保持 443)，等 FNode 重新监听后再运行本命令。未做任何修改。"
            return 1
        elif [[ "${holders,,}" == *caddy* ]]; then
            echo -e "${red}443 现在由 Caddy 监听。请先: FNode caddy-port 8443，再重试。未做任何修改。${plain}"
            return 1
        else
            echo -e "${red}443 已被其他进程占用: ${holders} (例如 1Panel/openresty、apache、x-ui)。请先停掉或改到别的端口再重试。未做任何修改。${plain}"
            return 1
        fi
    fi

    # ---- nginx ----
    sni_ensure_nginx || { echo -e "${red}无法安装 nginx / stream 模块，已停止。${plain}"; return 1; }
    sni_free_default_site

    ts=$(date +%Y%m%d-%H%M%S)
    conf_bak="${SNI_NGINX_CONF}.bak-${ts}"
    cp -f "$SNI_NGINX_CONF" "$conf_bak" || return 1
    if [[ -f "$SNI_SPLIT_INC" ]]; then
        had_inc=1
        inc_bak="${SNI_SPLIT_INC}.bak-${ts}"
        cp -f "$SNI_SPLIT_INC" "$inc_bak"
    fi
    sni_split_conf "$sni_list" "$anytls_port" "$default_port" "$(check_ipv6_support)" > "$SNI_SPLIT_INC"
    sni_split_with_include "$SNI_NGINX_CONF" "$SNI_SPLIT_INC" > "${SNI_NGINX_CONF}.tmp" && cat "${SNI_NGINX_CONF}.tmp" > "$SNI_NGINX_CONF"
    rm -f "${SNI_NGINX_CONF}.tmp"
    if ! out=$(nginx -t 2>&1); then
        cp -f "$conf_bak" "$SNI_NGINX_CONF"
        if [[ $had_inc == 1 ]]; then cp -f "$inc_bak" "$SNI_SPLIT_INC"; else rm -f "$SNI_SPLIT_INC"; fi
        echo -e "${red}nginx -t 未通过，已恢复原配置:${plain}\n${out}"
        if [[ "$out" == *'unknown directive "stream"'* ]]; then
            echo -e "${yellow}nginx 没有加载 stream 模块: Debian/Ubuntu 需要 libnginx-mod-stream，CentOS 需要 nginx-mod-stream，Alpine 需要 nginx-mod-stream。${plain}"
        fi
        return 1
    fi
    if ! sni_nginx_apply; then
        cp -f "$conf_bak" "$SNI_NGINX_CONF"
        if [[ $had_inc == 1 ]]; then cp -f "$inc_bak" "$SNI_SPLIT_INC"; else rm -f "$SNI_SPLIT_INC"; fi
        echo -e "${red}nginx 启动/重载失败，已恢复原配置。查看: systemctl status nginx / journalctl -u nginx -e${plain}"
        return 1
    fi
    sleep 1
    sni_remove_redirect "$anytls_port" "$yes"

    # ---- summary ----
    site=$(caddy_first_domain "$caddy_file")
    echo -e "${green}========================================${plain}"
    echo -e "${green}443 SNI 分流已启用 (nginx stream + ssl_preread)${plain}"
    echo -e "路由表 (公网 443):"
    while read -r d; do
        echo -e "  SNI ${green}${d}${plain} -> 127.0.0.1:${anytls_port}  (AnyTLS)"
    done < <(sni_normalize_list "$sni_list")
    if [[ "$reality" == "1" ]]; then
        echo -e "  其他/无 SNI -> 127.0.0.1:${default_port}  (Reality 节点；非 Reality 访客由 Reality 转到 dest -> Caddy ${caddy_port}，仍看到正常网站)"
    else
        echo -e "  其他/无 SNI -> 127.0.0.1:${default_port}  (Caddy 网站)"
    fi
    echo -e "面板设置:"
    echo -e "  AnyTLS 节点: 连接端口(Connection port) ${green}443${plain}，服务端口(Server port) ${green}${anytls_port}${plain}；客户端 SNI = ${sni_list}"
    if [[ "$reality" == "1" ]]; then
        echo -e "  Reality 节点: 连接端口 ${green}443${plain}，服务端口 ${green}${reality_port}${plain}；dest = ${site:-<域名>}:${caddy_port}"
    else
        echo -e "  Reality 节点 (如有): 不要和 443 共用，除非重新运行: FNode sni-split --reality"
    fi
    echo -e "验证:"
    echo -e "  ss -ltnp | grep -E ':(443|${anytls_port}|${default_port})\\b'"
    echo -e "  openssl s_client -connect 127.0.0.1:443 -servername $(sni_normalize_list "$sni_list" | head -n 1) </dev/null 2>/dev/null | openssl x509 -noout -subject -issuer   # AnyTLS 证书"
    echo -e "  curl -svk --connect-to ${site:-<网站域名>}:443:127.0.0.1:443 https://${site:-<网站域名>}/ -o /dev/null   # 网站"
    echo -e "${yellow}注意: 经 nginx 转发后，FNode 看到的 AnyTLS 客户端地址都是 127.0.0.1 (按 IP 的限制/在线 IP 统计会失效)；sing-box 的 AnyTLS 不支持 PROXY protocol。${plain}"
    echo -e "备份: ${conf_bak}${inc_bak:+, ${inc_bak}}。关闭: FNode sni-split off"
    echo -e "${green}========================================${plain}"
}

# sni_split_run [on|off|status] [flags]; default on
sni_split_run() {
    local mode="on"
    if [[ $# -gt 0 && "$1" != -* ]]; then mode="$1"; shift; fi
    case "$mode" in
        on|setup) sni_split_on "$@" ;;
        off|uninstall) sni_split_off ;;
        status) sni_split_status ;;
        *) echo "用法: FNode sni-split [on|off|status] [--sni a.example.com] [--anytls-port 8444] [--reality[-port] 8445 | --no-reality] [--yes]"; return 1 ;;
    esac
}

# $1 = 0 when called from the command line (no menu afterwards), rest = sni_split_run args
sni_split() {
    local nonint="$1" rc
    shift
    sni_split_run "$@"
    rc=$?
    if [[ "$nonint" != "0" ]]; then before_show_menu; fi
    return $rc
}

sni_split_menu() {
    echo -e "
  ${green}443 SNI 分流 (nginx stream): 同一台 VPS 上 网站 + Reality + AnyTLS(443→8444) 共用 443${plain}
  ${green}1.${plain} 配置 / 更新分流
  ${green}2.${plain} 关闭分流
  ${green}3.${plain} 查看状态
  ${green}0.${plain} 返回
"
    local c
    read -rp "请输入选择 [0-3]: " c
    case "$c" in
        1) sni_split_run on ;;
        2) sni_split_run off ;;
        3) sni_split_run status ;;
        0) ;;
        *) echo -e "${red}请输入正确的数字 [0-3]${plain}" ;;
    esac
    before_show_menu
}

show_usage() {
    echo "FNode 管理脚本使用方法: "
    echo "------------------------------------------"
    echo "FNode              - 显示管理菜单 (功能更多)"
    echo "FNode start        - 启动 FNode"
    echo "FNode stop         - 停止 FNode"
    echo "FNode restart      - 重启 FNode"
    echo "FNode status       - 查看 FNode 状态 (含面板地址、令牌、节点标签)"
    echo "FNode enable       - 设置 FNode 开机自启"
    echo "FNode disable      - 取消 FNode 开机自启"
    echo "FNode log          - 查看 FNode 日志"
    echo "FNode clearlog     - 清理 FNode 日志"
    echo "FNode x25519       - 生成 x25519 密钥"
    echo "FNode generate     - 生成 FNode 配置文件"
    echo "FNode update       - 更新 FNode (交互式选择: 最新版/预发布版/指定版本)"
    echo "FNode update pre   - 更新 FNode 至最新预发布预览版"
    echo "FNode update x.x.x - 安装 FNode 指定版本"
    echo "FNode install      - 安装 FNode (可选: --mode machine|node --panel --token --machine-id|--node-id)"
    echo "FNode uninstall    - 卸载 FNode (--yes 跳过确认)"
    echo "FNode config show  - 查看生效配置与出站来源 (--node 标签 --summary)"
    echo "FNode config status - 查看面板地址、令牌(部分)与节点标签"
    echo "FNode caddy        - 安装/配置 Caddy (支持 Cloudflare DNS 反代与证书；伪装站可选 simulate-news / simulate-hub / 自定义，连接 Sim Page 后列出它的全部站点；回车随机；脚本用法: CADDY_PROXY_DEST=<网址|news|hub|random|站点id>)"
    echo "FNode caddy-host [域名] [网址|news|hub|random|站点id] - 更换已配置域名的伪装站点 (不重走向导，不需要 Cloudflare Token)"
    echo "FNode simpage set  - 连接 Sim Page (脚本: SIMPAGE_URL 与 SIMPAGE_TOKEN 环境变量，或 --url 地址 --token-file 文件|-)"
    echo "FNode simpage show|test|remove - 查看连接与域名 / 测试并列出站点 / 删除连接 (--yes 跳过确认)"
    echo "FNode simpage sync - 按 Sim Page 更新已变化的伪装网址 (auto on|off|status: 每 15 分钟自动同步，默认关闭)"
    echo "FNode caddy-domains - 查看 Caddyfile 里的域名、反代目标和 Caddy 证书 (到期日/剩余天数/状态，只读，不改配置)"
    echo "FNode caddy-port   - 修改 Caddy HTTPS 端口 (默认 8443，用于 Reality dest，443 留给 FNode；可带端口参数: FNode caddy-port 8443)"
    echo "FNode porthop      - Hysteria 2 端口跳跃转发 (add 10000-20000 [监听端口，默认 443]: 添加并在重启后自动恢复；show: 查看；apply: 重新应用)"
    echo "FNode ignore-panel-outbounds on|off|status - 落地机自救: 忽略面板同步的自定义出站 (改 config.json 并重启)"
    echo "FNode sni-split [on|off|status] - 443 SNI 分流 (nginx stream): AnyTLS 公网 443→本机 8444，网站(Caddy 8443)/Reality 共用 443 (--sni 域名 --anytls-port 8444 --reality 8445 --yes)"
    echo "FNode version      - 查看 FNode 版本"
    echo "FNode script-version - 查看管理脚本版本"
    echo "FNode update_shell - 升级管理脚本"
    echo "------------------------------------------"
}

show_menu() {
    fnode_version="未安装"
    if [[ -f /usr/local/FNode/FNode ]]; then
        fnode_version=$(/usr/local/FNode/FNode version --short 2>/dev/null || /usr/local/FNode/FNode version 2>/dev/null | grep "Version:" | awk '{print $2}')
    fi
    echo -e "
  ${green}FNode 后端管理脚本，${plain}${red}不适用于docker${plain}
  ${green}当前 FNode 版本: ${plain}${red}${fnode_version}${plain}
  ${green}管理脚本版本: ${plain}${red}${FNODE_SCRIPT_VERSION}${plain}
--- https://github.com/tavut846/FNode ---
  ${green}0.${plain} 修改配置
  ${green}1.${plain} 安装 FNode
  ${green}2.${plain} 更新 FNode
  ${green}3.${plain} 卸载 FNode
————————————————
  ${green}4.${plain} 启动 FNode
  ${green}5.${plain} 停止 FNode
  ${green}6.${plain} 重启 FNode
  ${green}7.${plain} 查看 FNode 状态
  ${green}8.${plain} 查看 FNode 日志
  ${green}9.${plain} 清理 FNode 日志 (已启用每7天自动清理)
————————————————
  ${green}10.${plain} 设置 FNode 开机自启
  ${green}11.${plain} 取消 FNode 开机自启
————————————————
  ${green}12.${plain} 查看 FNode 版本
  ${green}13.${plain} 生成 X25519 密钥
  ${green}14.${plain} 升级 FNode 维护脚本
  ${green}15.${plain} 生成 FNode 配置文件
  ${green}16.${plain} 放行 VPS 的所有网络端口
  ${green}17.${plain} 一键安装 bbr (最新内核)
  ${green}18.${plain} 安装/配置 Caddy 反代与证书
  ${green}19.${plain} 查看 Caddy 域名与证书 (只读)
  ${green}20.${plain} 修改 Caddy HTTPS 端口 (默认 8443，用于 Reality dest)
  ${green}21.${plain} 配置 Hysteria 2 多端口/跳跃 NAT 转发
  ${green}22.${plain} 配置 443 SNI 分流 (AnyTLS 443→8444，与网站/Reality 共用 443)
  ${green}23.${plain} 落地机自救: 忽略面板自定义出站
  ${green}24.${plain} Sim Page 伪装站点 (连接 / 更换域名站点 / 自动同步)
  ${green}25.${plain} 退出脚本
 "
 #后续更新可加入上方字符串中
    show_status
    echo && read -rp "请输入选择 [0-25]: " num

    case "${num}" in
        0) config ;;
        1) check_uninstall && install ;;
        2) check_install && update ;;
        3) check_install && uninstall ;;
        4) check_install && start ;;
        5) check_install && stop ;;
        6) check_install && restart ;;
        7) check_install && status ;;
        8) check_install && show_log ;;
        9) check_install && clean_log ;;
        10) check_install && enable ;;
        11) check_install && disable ;;
        12) check_install && show_FNode_version ;;
        13) check_install && generate_x25519_key ;;
        14) update_shell ;;
        15) generate_config_file ;;
        16) open_ports ;;
        17) install_bbr ;;
        18) setup_caddy_reverse_proxy ;;
        19) caddy_domains ;;
        20) set_caddy_port ;;
        21) setup_hy2_port_hopping ;;
        22) sni_split_menu ;;
        23) check_install && ignore_panel_outbounds_menu ;;
        24) simpage_menu ;;
        25) exit ;;
        *) echo -e "${red}请输入正确的数字 [0-25]${plain}" ;;
    esac
}


if [[ $# > 0 ]]; then
    case $1 in
        "start") check_install 0 && start 0 ;;
        "stop") check_install 0 && stop 0 ;;
        "restart") check_install 0 && restart 0 ;;
        "status") check_install 0 && status 0 ;;
        "enable") check_install 0 && enable 0 ;;
        "disable") check_install 0 && disable 0 ;;
        "log") check_install 0 && show_log 0 ;;
        "clearlog"|"cleanlog"|"clean_log") check_install 0 && clean_log 0 ;;
        "update") check_install 0 && update 0 $2 ;;
        "config")
            if [[ "$2" == "show" || "$2" == "status" ]]; then
                # FNode config show [--node tag] [--summary]: effective config per node
                # FNode config status: panel, masked token and node tags per entry
                /usr/local/FNode/FNode config "$2" -c /etc/FNode/config.json "${@:3}"
            else
                config $*
            fi
            ;;
        "generate") generate_config_file ;;
        "install") check_uninstall 0 && install 0 "${@:2}" ;;
        "uninstall") check_install 0 && uninstall 0 "${@:2}" ;;
        "x25519") check_install 0 && generate_x25519_key 0 ;;
        "version") check_install 0 && show_FNode_version 0 ;;
        "caddy") setup_caddy_reverse_proxy 0 || exit 1 ;;
        "caddy-domains"|"caddy_domains"|"caddy-certs") caddy_domains 0 ;;
        "caddy-host"|"caddy_host") caddy_host 0 "$2" "$3" || exit 1 ;;
        "simpage"|"sim-page") simpage_run "${@:2}" || exit 1 ;;
        "caddy-port"|"caddy_port") set_caddy_port 0 "$2" ;;
        "ignore-panel-outbounds"|"ignore_panel_outbounds") check_install 0 && { ignore_panel_outbounds 0 "$2" || exit 1; } ;;
        "sni-split"|"sni_split") sni_split 0 "${@:2}" || exit 1 ;;
        "install_caddy") install_caddy 0 || exit 1 ;;
        "porthop"|"port_hop"|"mport") porthop_run "${@:2}" || exit 1 ;;
        "script-version"|"script_version") echo "${FNODE_SCRIPT_VERSION}" ;;
        "update_shell") update_shell 0 || exit 1 ;;
        *) show_usage
    esac
else
    show_menu
fi
