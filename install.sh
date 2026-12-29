#!/usr/bin/env bash
# ==============================================================================
# Sing-box (VLESS-Reality + Hysteria2) 二合一全功能一键管理脚本
# 支持系统: Alpine Linux (OpenRC) / Debian / Ubuntu (systemd)
# 特性: NAT 傻瓜式一键部署、检测到公网 IPv6 时优先使用、Hy2 主端口纳入跳跃区间、自动装 qrencode 与 Alpine 兼容
# ==============================================================================

RED="\033[31m"
GREEN="\033[32m"
YELLOW="\033[33m"
BLUE="\033[36m"
PLAIN="\033[0m"

CONFIG_DIR="/etc/sing-box"
CONFIG_FILE="${CONFIG_DIR}/config.json"
INFO_FILE="${CONFIG_DIR}/node_info.conf"
BIN_FILE="/usr/local/bin/sing-box"
SERVICE_FILE="/etc/systemd/system/sing-box.service"
OPENRC_FILE="/etc/init.d/sing-box"
SHORTCUT_BIN="/usr/local/bin/sb"
ALT_SHORTCUT_BIN="/usr/local/bin/hy2v"

# 默认优化参数（Hy2 默认主端口 24443，位于 20000-30000 跳跃区间内）
DEFAULT_HY2_PORT=24443
DEFAULT_HY2_SNI="bing.com"
DEFAULT_VLESS_PORT=443
DEFAULT_VLESS_SNI="www.microsoft.com"
DEFAULT_UP_MBPS=100
DEFAULT_DOWN_MBPS=500
DEFAULT_HOP_START=20000
DEFAULT_HOP_END=30000
HIGH_SEC_PWD_LEN=32

# NAT 傻瓜式默认单端口参数
NAT_DEFAULT_HY2_PORT=55555
NAT_DEFAULT_VLESS_PORT=55556

INIT_SYS="unknown"
OS="unknown"

check_root() {
    if [[ "$(id -u)" -ne 0 ]]; then
        echo -e "${RED}[错误] 请使用 root 用户运行此脚本！(Alpine 可用 su - 或 doas，Debian/Ubuntu 可用 sudo -i)${PLAIN}"
        exit 1
    fi
}

check_sys() {
    if [[ -f /etc/os-release ]]; then
        . /etc/os-release
        OS="${ID:-unknown}"
    else
        echo -e "${RED}[错误] 无法识别的操作系统！${PLAIN}"
        exit 1
    fi

    if [[ "$OS" == "alpine" ]]; then
        INIT_SYS="openrc"
    elif command -v systemctl >/dev/null 2>&1; then
        INIT_SYS="systemd"
    else
        INIT_SYS="other"
    fi

    if [[ "$OS" != "ubuntu" && "$OS" != "debian" && "$OS" != "alpine" ]]; then
        echo -e "${YELLOW}[警告] 当前系统为 $OS，本脚本重点适配 Alpine / Debian / Ubuntu。${PLAIN}"
    fi

    ARCH=$(uname -m)
    case "$ARCH" in
        x86_64|amd64)  SB_ARCH="amd64" ;;
        aarch64|arm64) SB_ARCH="arm64" ;;
        *)
            echo -e "${RED}[错误] 不支持的 CPU 架构: $ARCH${PLAIN}"
            exit 1
            ;;
    esac
}

# 生成高熵强密码（默认32位大小写+数字，避免 @:/?#& 等破坏分享链接的符号）
generate_strong_password() {
    local len="${1:-$HIGH_SEC_PWD_LEN}"
    local pwd=""

    if command -v openssl >/dev/null 2>&1; then
        pwd=$(openssl rand -base64 96 2>/dev/null | tr -dc 'A-Za-z0-9' | head -c "$len")
    fi

    if [[ ${#pwd} -lt "$len" && -r /dev/urandom ]]; then
        pwd=$(LC_ALL=C tr -dc 'A-Za-z0-9' < /dev/urandom | head -c "$len")
    fi

    echo "$pwd"
}

verify_core_deps() {
    local missing=()
    local cmd
    for cmd in curl wget tar jq openssl ip; do
        if ! command -v "$cmd" >/dev/null 2>&1; then
            missing+=("$cmd")
        fi
    done

    if [[ ${#missing[@]} -gt 0 ]]; then
        echo -e "${RED}[错误] 以下核心依赖安装或检测失败: ${missing[*]}${PLAIN}"
        echo -e "${YELLOW}[提示] 请检查软件源配置或网络连接后重试。${PLAIN}"
        exit 1
    fi
}

ensure_qrencode() {
    if command -v qrencode >/dev/null 2>&1; then
        return 0
    fi

    echo -e "${BLUE}[信息] 未检测到 qrencode，正在自动安装...${PLAIN}"
    if [[ "$OS" == "alpine" ]]; then
        apk update >/dev/null 2>&1 || true
        apk add --no-cache libqrencode-tools >/dev/null 2>&1 || apk add --no-cache qrencode >/dev/null 2>&1 || true
    else
        export DEBIAN_FRONTEND=noninteractive
        apt-get update -y >/dev/null 2>&1 || true
        apt-get install -y -q qrencode >/dev/null 2>&1 || true
    fi

    if command -v qrencode >/dev/null 2>&1; then
        echo -e "${GREEN}[成功] qrencode 安装完成！${PLAIN}"
        return 0
    else
        echo -e "${YELLOW}[提示] qrencode 自动安装失败，请检查软件源或网络；可先复制上方分享链接使用。${PLAIN}"
        return 1
    fi
}

install_deps() {
    echo -e "${BLUE}[信息] 正在安装必要依赖 (${OS})...${PLAIN}"
    if [[ "$OS" == "alpine" ]]; then
        apk update >/dev/null 2>&1 || {
            echo -e "${RED}[错误] apk 索引更新失败，请检查网络或 /etc/apk/repositories。${PLAIN}"
            exit 1
        }
        apk add --no-cache bash curl wget tar jq openssl ca-certificates iproute2 iptables ip6tables gcompat libc6-compat >/dev/null 2>&1 ||         apk add --no-cache bash curl wget tar jq openssl ca-certificates iproute2 iptables ip6tables gcompat >/dev/null 2>&1 || true
    else
        export DEBIAN_FRONTEND=noninteractive
        apt-get update -y >/dev/null 2>&1 || {
            echo -e "${RED}[错误] apt 索引更新失败，请检查软件源或网络连接。${PLAIN}"
            exit 1
        }
        apt-get install -y -q curl wget tar jq openssl ca-certificates iproute2 >/dev/null 2>&1 || true
        apt-get install -y -q iptables iptables-persistent netfilter-persistent >/dev/null 2>&1 ||         apt-get install -y -q iptables >/dev/null 2>&1 || true
    fi

    verify_core_deps
    ensure_qrencode || true
    echo -e "${GREEN}[成功] 系统依赖检查与安装流程已完成。${PLAIN}"
}

enable_bbr() {
    echo -e "${BLUE}[信息] 正在配置系统 BBR 拥塞控制算法...${PLAIN}"
    if [[ $(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null) == "bbr" ]]; then
        echo -e "${GREEN}[成功] BBR 已经处于开启状态 (fq + bbr)！${PLAIN}"
        return
    fi

    modprobe tcp_bbr >/dev/null 2>&1 || true
    mkdir -p /etc/sysctl.d /etc/modules-load.d
    cat > /etc/sysctl.d/99-bbr.conf <<EOF
net.core.default_qdisc=fq
net.ipv4.tcp_congestion_control=bbr
EOF
    echo "tcp_bbr" > /etc/modules-load.d/bbr.conf 2>/dev/null || true

    sysctl --system >/dev/null 2>&1 || sysctl -p /etc/sysctl.d/99-bbr.conf >/dev/null 2>&1

    if [[ $(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null) == "bbr" ]]; then
        echo -e "${GREEN}[成功] BBR 加速已成功开启 (fq + bbr)！${PLAIN}"
    else
        echo -e "${YELLOW}[提示] 当前内核或容器环境不支持修改 BBR (可能是 LXC/OpenVZ 或旧内核)，已跳过。${PLAIN}"
    fi
}

install_singbox_core() {
    if [[ "$OS" == "alpine" ]]; then
        apk add --no-cache gcompat >/dev/null 2>&1 || true
    fi

    echo -e "${BLUE}[信息] 正在获取 Sing-box 最新版本信息...${PLAIN}"
    LATEST_VER=$(curl -sL "https://api.github.com/repos/SagerNet/sing-box/releases/latest" | jq -r .tag_name 2>/dev/null | sed 's/^v//')
    if [[ -z "$LATEST_VER" || "$LATEST_VER" == "null" ]]; then
        LATEST_VER="1.10.1"
        echo -e "${YELLOW}[警告] 获取最新版本号失败，将使用备用稳定版本 v${LATEST_VER}${PLAIN}"
    else
        echo -e "${GREEN}[信息] 检测到最新版本: v${LATEST_VER}${PLAIN}"
    fi

    DOWNLOAD_URL="https://github.com/SagerNet/sing-box/releases/download/v${LATEST_VER}/sing-box-${LATEST_VER}-linux-${SB_ARCH}.tar.gz"
    echo -e "${BLUE}[信息] 正在下载 Sing-box 核心...${PLAIN}"
    wget -qO /tmp/sing-box.tar.gz "$DOWNLOAD_URL"
    if [[ $? -ne 0 ]]; then
        echo -e "${RED}[错误] 下载失败，请检查服务器网络连接或 GitHub 访问状态！${PLAIN}"
        exit 1
    fi

    tar -xzf /tmp/sing-box.tar.gz -C /tmp/
    mv /tmp/sing-box-${LATEST_VER}-linux-${SB_ARCH}/sing-box "$BIN_FILE"
    chmod +x "$BIN_FILE"
    rm -rf /tmp/sing-box*

    if ! "$BIN_FILE" version >/dev/null 2>&1; then
        if [[ "$OS" == "alpine" ]]; then
            echo -e "${YELLOW}[提示] 官方预编译包在 Alpine 下无法直接执行，正在尝试安装 Alpine 原生 sing-box 包...${PLAIN}"
            apk add --no-cache sing-box >/dev/null 2>&1 || true
            if [[ -x /usr/bin/sing-box ]] && /usr/bin/sing-box version >/dev/null 2>&1; then
                cp -f /usr/bin/sing-box "$BIN_FILE"
                chmod +x "$BIN_FILE"
            fi
        fi
    fi

    if ! "$BIN_FILE" version >/dev/null 2>&1; then
        echo -e "${RED}[错误] Sing-box 二进制文件无法运行！请检查系统架构 (${SB_ARCH}) 或动态链接库 (gcompat)。${PLAIN}"
        exit 1
    fi

    local installed_ver
    installed_ver=$("$BIN_FILE" version 2>/dev/null | head -n 1)
    echo -e "${GREEN}[成功] Sing-box 核心安装完成 (${installed_ver})！${PLAIN}"
}

get_default_iface() {
    local iface=""
    if command -v ip >/dev/null 2>&1; then
        iface=$(ip route get 8.8.8.8 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev") print $(i+1)}')
        if [[ -z "$iface" ]]; then
            iface=$(ip -6 route get 2001:4860:4860::8888 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev") print $(i+1)}')
        fi
    fi
    [[ -z "$iface" ]] && iface="eth0"
    echo "$iface"
}

remove_hopping_rule() {
    local target_port=$1
    local start_p=$2
    local end_p=$3
    local iface
    iface=$(get_default_iface)

    if [[ -n "$target_port" && -n "$start_p" && -n "$end_p" ]] && command -v iptables >/dev/null 2>&1; then
        while iptables -t nat -D PREROUTING -i "$iface" -p udp --dport "${start_p}:${end_p}" -j REDIRECT --to-ports "$target_port" 2>/dev/null; do :; done
        if command -v ip6tables >/dev/null 2>&1; then
            while ip6tables -t nat -D PREROUTING -i "$iface" -p udp --dport "${start_p}:${end_p}" -j REDIRECT --to-ports "$target_port" 2>/dev/null; do :; done
        fi
        command -v netfilter-persistent >/dev/null 2>&1 && netfilter-persistent save >/dev/null 2>&1 || true
    fi
}

setup_port_hopping() {
    local hy2_port=$1
    local hop_start=$2
    local hop_end=$3
    local iface
    iface=$(get_default_iface)

    if ! command -v iptables >/dev/null 2>&1; then
        echo -e "${YELLOW}[提示] 未检测到 iptables，跳过端口跳跃防火墙规则配置。${PLAIN}"
        return
    fi

    remove_hopping_rule "$hy2_port" "$hop_start" "$hop_end"

    iptables -t nat -A PREROUTING -i "$iface" -p udp --dport "${hop_start}:${hop_end}" -j REDIRECT --to-ports "$hy2_port"
    if command -v ip6tables >/dev/null 2>&1; then
        ip6tables -t nat -A PREROUTING -i "$iface" -p udp --dport "${hop_start}:${hop_end}" -j REDIRECT --to-ports "$hy2_port" 2>/dev/null || true
    fi

    command -v netfilter-persistent >/dev/null 2>&1 && netfilter-persistent save >/dev/null 2>&1 || true
    echo -e "${GREEN}[成功] Hy2 已启用 UDP 端口跳跃 (${hop_start}-${hop_end} -> 主端口 ${hy2_port})，网卡: ${iface}${PLAIN}"
}

apply_hy2_port_mode() {
    local old_port=$1
    local old_start=$2
    local old_end=$3

    if [[ -n "$old_port" && -n "$old_start" && -n "$old_end" ]]; then
        remove_hopping_rule "$old_port" "$old_start" "$old_end"
    fi

    if [[ "$HY2_PORT_MODE" == "single" ]]; then
        HOP_START=""
        HOP_END=""
        echo -e "${GREEN}[成功] Hy2 已配置为单端口模式 (UDP ${HY2_PORT})。${PLAIN}"
    else
        HY2_PORT="${HY2_PORT:-$DEFAULT_HY2_PORT}"
        HOP_START="${HOP_START:-$DEFAULT_HOP_START}"
        HOP_END="${HOP_END:-$DEFAULT_HOP_END}"
        setup_port_hopping "$HY2_PORT" "$HOP_START" "$HOP_END"
    fi
}

clean_port_hopping() {
    if [[ -f "$INFO_FILE" ]]; then
        . "$INFO_FILE"
        remove_hopping_rule "$HY2_PORT" "$HOP_START" "$HOP_END"
    fi
}

format_host() {
    local addr="$1"
    if [[ "$addr" == *":"* && "$addr" != \[*\] ]]; then
        echo "[${addr}]"
    else
        echo "$addr"
    fi
}

print_qr() {
    local label="$1"
    local uri="$2"
    echo -e "\n${YELLOW}>>> ${label} 二维码:${PLAIN}"

    ensure_qrencode || return

    local cols=80
    if command -v tput >/dev/null 2>&1; then
        cols=$(tput cols 2>/dev/null || echo 80)
    fi

    if [[ "$cols" -lt 60 ]]; then
        echo -e "${YELLOW}[提示] 当前终端宽度仅 ${cols} 列（建议 >= 60 列），过窄可能导致二维码折行无法扫码；若无法识别请放大终端或直接复制链接。${PLAIN}"
    fi

    qrencode -t ANSIUTF8 -m 1 "$uri" 2>/dev/null || qrencode -t ANSI "$uri" 2>/dev/null || {
        echo -e "${YELLOW}[提示] 二维码输出失败，请直接复制上方分享链接使用。${PLAIN}"
    }
}

ensure_hy2_cert() {
    if [[ ! -f "${CONFIG_DIR}/hy2.crt" || ! -f "${CONFIG_DIR}/hy2.key" ]]; then
        echo -e "${BLUE}[信息] 正在为 ${HY2_SNI} 生成 ECDSA 自签 TLS 证书...${PLAIN}"
        openssl ecparam -genkey -name prime256v1 -out "${CONFIG_DIR}/hy2.key" >/dev/null 2>&1
        openssl req -new -x509 -days 3650 -key "${CONFIG_DIR}/hy2.key" -out "${CONFIG_DIR}/hy2.crt" -subj "/CN=${HY2_SNI}" >/dev/null 2>&1
    fi
}

write_config_and_info() {
    mkdir -p "$CONFIG_DIR"
    ensure_hy2_cert

    cat > "$CONFIG_FILE" <<EOF
{
  "log": {
    "level": "info",
    "timestamp": true
  },
  "inbounds": [
    {
      "type": "vless",
      "tag": "vless-reality-in",
      "listen": "::",
      "listen_port": ${VLESS_PORT},
      "users": [
        {
          "uuid": "${UUID}",
          "flow": "xtls-rprx-vision"
        }
      ],
      "tls": {
        "enabled": true,
        "server_name": "${VLESS_SNI}",
        "reality": {
          "enabled": true,
          "handshake": {
            "server": "${VLESS_SNI}",
            "server_port": 443
          },
          "private_key": "${PRIVATE_KEY}",
          "short_id": [
            "${SHORT_ID}"
          ]
        }
      }
    },
    {
      "type": "hysteria2",
      "tag": "hy2-in",
      "listen": "::",
      "listen_port": ${HY2_PORT},
      "up_mbps": ${UP_MBPS},
      "down_mbps": ${DOWN_MBPS},
      "obfs": {
        "type": "salamander",
        "password": "${HY2_OBFS}"
      },
      "users": [
        {
          "password": "${HY2_PWD}"
        }
      ],
      "masquerade": "https://${HY2_SNI}",
      "tls": {
        "enabled": true,
        "alpn": [
          "h3"
        ],
        "certificate_path": "${CONFIG_DIR}/hy2.crt",
        "key_path": "${CONFIG_DIR}/hy2.key"
      }
    }
  ],
  "outbounds": [
    {
      "type": "direct",
      "tag": "direct"
    }
  ]
}
EOF

    cat > "$INFO_FILE" <<EOF
DEPLOY_MODE="${DEPLOY_MODE:-standard}"
SERVER_IP4="${SERVER_IP4}"
SERVER_IP6="${SERVER_IP6}"
CUSTOM_DOMAIN="${CUSTOM_DOMAIN}"
CONNECT_ADDR="${CONNECT_ADDR}"
ADDR_TYPE="${ADDR_TYPE}"
VLESS_PORT="${VLESS_PORT}"
VLESS_SNI="${VLESS_SNI}"
UUID="${UUID}"
PRIVATE_KEY="${PRIVATE_KEY}"
PUBLIC_KEY="${PUBLIC_KEY}"
SHORT_ID="${SHORT_ID}"
HY2_PORT_MODE="${HY2_PORT_MODE}"
HY2_PORT="${HY2_PORT}"
HY2_SNI="${HY2_SNI}"
HY2_PWD="${HY2_PWD}"
HY2_OBFS="${HY2_OBFS}"
UP_MBPS="${UP_MBPS}"
DOWN_MBPS="${DOWN_MBPS}"
HOP_START="${HOP_START}"
HOP_END="${HOP_END}"
EOF
}

install_shortcuts() {
    local src_script=""
    if [[ -n "${BASH_SOURCE[0]:-}" && -f "${BASH_SOURCE[0]}" ]]; then
        src_script=$(readlink -f "${BASH_SOURCE[0]}" 2>/dev/null || echo "${BASH_SOURCE[0]}")
    elif [[ -f "$0" ]]; then
        src_script=$(readlink -f "$0" 2>/dev/null || echo "$0")
    fi

    if [[ -n "$src_script" && -f "$src_script" ]]; then
        cp -f "$src_script" "$SHORTCUT_BIN" 2>/dev/null || true
        cp -f "$src_script" "$ALT_SHORTCUT_BIN" 2>/dev/null || true
    fi
    chmod +x "$SHORTCUT_BIN" "$ALT_SHORTCUT_BIN" 2>/dev/null || true
}

ensure_service_and_shortcut() {
    if [[ "$INIT_SYS" == "openrc" ]]; then
        cat > "$OPENRC_FILE" <<EOF
#!/sbin/openrc-run

name="sing-box"
description="Sing-box Service"
command="${BIN_FILE}"
command_args="run -c ${CONFIG_FILE}"
command_background="yes"
pidfile="/run/\${RC_SVCNAME}.pid"
output_log="/var/log/sing-box.log"
error_log="/var/log/sing-box.log"

depend() {
    need net
    after firewall
}
EOF
        chmod +x "$OPENRC_FILE"
        rc-update add sing-box default >/dev/null 2>&1 || true
    else
        cat > "$SERVICE_FILE" <<EOF
[Unit]
Description=Sing-box Service
Documentation=https://sing-box.sagernet.org
After=network.target nss-lookup.target

[Service]
User=root
WorkingDirectory=${CONFIG_DIR}
CapabilityBoundingSet=CAP_NET_ADMIN CAP_NET_BIND_SERVICE CAP_SYS_PTRACE CAP_DAC_READ_SEARCH
AmbientCapabilities=CAP_NET_ADMIN CAP_NET_BIND_SERVICE CAP_SYS_PTRACE CAP_DAC_READ_SEARCH
ExecStart=${BIN_FILE} run -c ${CONFIG_FILE}
ExecReload=/bin/kill -HUP \$MAINPID
Restart=on-failure
RestartSec=10s
LimitNOFILE=infinity

[Install]
WantedBy=multi-user.target
EOF
        systemctl daemon-reload
        systemctl enable sing-box >/dev/null 2>&1 || true
    fi

    install_shortcuts
}

service_action() {
    local act="$1"
    if [[ "$INIT_SYS" == "openrc" ]]; then
        rc-service sing-box "$act"
    else
        systemctl "$act" sing-box
    fi
}

service_is_active() {
    if [[ "$INIT_SYS" == "openrc" ]]; then
        rc-service sing-box status >/dev/null 2>&1
    else
        systemctl is-active --quiet sing-box 2>/dev/null
    fi
}

detect_public_ips() {
    SERVER_IP4=$(curl -s4m8 ip.sb 2>/dev/null || curl -s4m8 ifconfig.me 2>/dev/null || true)
    SERVER_IP6=$(curl -s6m8 ip.sb 2>/dev/null || curl -s6m8 ifconfig.me 2>/dev/null || true)

    if [[ -z "$SERVER_IP6" ]] && command -v ip >/dev/null 2>&1; then
        SERVER_IP6=$(ip -6 addr show scope global 2>/dev/null | awk '/inet6 / {print $2}' | cut -d/ -f1 | grep -v '^fe80:' | head -n 1 || true)
    fi
}

select_preferred_ip_addr() {
    local prefix="${1:-公网}"
    if [[ -n "$SERVER_IP6" ]]; then
        CONNECT_ADDR="$SERVER_IP6"
        ADDR_TYPE="${prefix} IPv6 (${SERVER_IP6})"
    elif [[ -n "$SERVER_IP4" ]]; then
        CONNECT_ADDR="$SERVER_IP4"
        ADDR_TYPE="${prefix} IPv4 (${SERVER_IP4})"
    else
        CONNECT_ADDR="127.0.0.1"
        ADDR_TYPE="未检测到公网 IP (请稍后在修改参数中设置)"
    fi
}

choose_connect_addr() {
    detect_public_ips

    echo -e "  检测到公网 IPv4 : ${SERVER_IP4:-无}"
    echo -e "  检测到公网 IPv6 : ${SERVER_IP6:-无}"
    read -p "  是否使用自定义域名作为节点连接地址? (留空则自动优先使用 IPv6) [默认: 留空]: " CUSTOM_DOMAIN

    if [[ -n "$CUSTOM_DOMAIN" ]]; then
        CONNECT_ADDR="$CUSTOM_DOMAIN"
        ADDR_TYPE="域名 (${CUSTOM_DOMAIN})"
    else
        select_preferred_ip_addr "公网"
        if [[ -n "$SERVER_IP6" ]]; then
            echo -e "  ${GREEN}[信息] 检测到公网 IPv6，已自动优先选择 IPv6 连接地址: ${SERVER_IP6}${PLAIN}"
        elif [[ -n "$SERVER_IP4" ]]; then
            echo -e "  ${BLUE}[信息] 未检测到公网 IPv6，已自动使用 IPv4 连接地址: ${SERVER_IP4}${PLAIN}"
        fi
    fi
}

prompt_hy2_port_mode() {
    local default_mode=${1:-hopping}
    echo -e "  请选择 Hysteria 2 端口模式:"
    echo -e "    1) 默认优化端口跳跃 (主端口 ${DEFAULT_HY2_PORT} 包含在跳跃区间 ${DEFAULT_HOP_START}-${DEFAULT_HOP_END} 内)"
    echo -e "    2) 单端口模式 (仅使用单个 UDP 端口，不开启端口跳跃)"
    if [[ "$default_mode" == "single" ]]; then
        read -p "  请输入模式 [1/2, 默认 2]: " MODE_IN
        [[ -z "$MODE_IN" ]] && MODE_IN="2"
    else
        read -p "  请输入模式 [1/2, 默认 1]: " MODE_IN
        [[ -z "$MODE_IN" ]] && MODE_IN="1"
    fi

    if [[ "$MODE_IN" == "2" ]]; then
        HY2_PORT_MODE="single"
        read -p "  请输入 Hysteria 2 单端口 (UDP) [默认: ${DEFAULT_HY2_PORT}]: " IN_PORT
        HY2_PORT="${IN_PORT:-$DEFAULT_HY2_PORT}"
        HOP_START=""
        HOP_END=""
    else
        HY2_PORT_MODE="hopping"
        HOP_START="$DEFAULT_HOP_START"
        HOP_END="$DEFAULT_HOP_END"
        local suggested_port="$HY2_PORT"
        if [[ -z "$suggested_port" || "$suggested_port" -lt "$HOP_START" || "$suggested_port" -gt "$HOP_END" ]]; then
            suggested_port="$DEFAULT_HY2_PORT"
        fi
        read -p "  请输入 Hysteria 2 主端口 (建议在 ${HOP_START}-${HOP_END} 内) [默认: ${suggested_port}]: " IN_PORT
        HY2_PORT="${IN_PORT:-$suggested_port}"
        if [[ "$HY2_PORT" -lt "$HOP_START" || "$HY2_PORT" -gt "$HOP_END" ]]; then
            echo -e "  ${YELLOW}[提示] 所选主端口 ${HY2_PORT} 不在 ${HOP_START}-${HOP_END} 内，已自动调整主端口为 ${DEFAULT_HY2_PORT} 以纳入跳跃区间。${PLAIN}"
            HY2_PORT="$DEFAULT_HY2_PORT"
        fi
    fi
}

generate_vless_credentials() {
    UUID=$("$BIN_FILE" generate uuid 2>/dev/null)
    KEY_PAIR=$("$BIN_FILE" generate reality-keypair 2>/dev/null)
    PRIVATE_KEY=$(echo "$KEY_PAIR" | grep "PrivateKey" | awk '{print $2}')
    PUBLIC_KEY=$(echo "$KEY_PAIR" | grep "PublicKey" | awk '{print $2}')
    SHORT_ID=$(openssl rand -hex 8)

    if [[ -z "$UUID" || -z "$PRIVATE_KEY" || -z "$PUBLIC_KEY" ]]; then
        echo -e "${RED}[错误] 生成 VLESS UUID 或 Reality 密钥对失败，请确认 Sing-box 可正常运行！${PLAIN}"
        exit 1
    fi
}

nat_quick_install() {
    clear
    echo -e "${BLUE}================================================================${PLAIN}"
    echo -e "${GREEN}      NAT 傻瓜式一键部署 (单端口 UDP ${NAT_DEFAULT_HY2_PORT} / TCP ${NAT_DEFAULT_VLESS_PORT})      ${PLAIN}"
    echo -e "${BLUE}================================================================${PLAIN}"

    install_deps
    install_singbox_core
    detect_public_ips

    DEPLOY_MODE="nat"
    CUSTOM_DOMAIN=""
    select_preferred_ip_addr "NAT 公网"

    VLESS_PORT="$NAT_DEFAULT_VLESS_PORT"
    VLESS_SNI="$DEFAULT_VLESS_SNI"
    generate_vless_credentials

    HY2_PORT_MODE="single"
    HY2_PORT="$NAT_DEFAULT_HY2_PORT"
    HY2_SNI="$DEFAULT_HY2_SNI"
    HY2_PWD=$(generate_strong_password "$HIGH_SEC_PWD_LEN")
    HY2_OBFS=$(generate_strong_password "$HIGH_SEC_PWD_LEN")
    UP_MBPS="$DEFAULT_UP_MBPS"
    DOWN_MBPS="$DEFAULT_DOWN_MBPS"
    HOP_START=""
    HOP_END=""

    remove_hopping_rule "$DEFAULT_HY2_PORT" "$DEFAULT_HOP_START" "$DEFAULT_HOP_END"
    remove_hopping_rule "8443" "$DEFAULT_HOP_START" "$DEFAULT_HOP_END"

    enable_bbr
    write_config_and_info
    ensure_service_and_shortcut
    service_action restart

    sleep 2
    if service_is_active; then
        echo -e "\n${GREEN}================================================================${PLAIN}"
        echo -e "${GREEN}   恭喜！NAT 傻瓜式一键部署完成 (UDP ${HY2_PORT} / TCP ${VLESS_PORT})！    ${PLAIN}"
        echo -e "${GREEN}   随时输入 ${YELLOW}sb${GREEN} 或 ${YELLOW}hy2v${GREEN} 即可直接进入管理面板！                 ${PLAIN}"
        echo -e "${GREEN}================================================================${PLAIN}"
        show_nodes
    else
        echo -e "${RED}[错误] Sing-box 启动失败！请检查日志。${PLAIN}"
    fi
}

interactive_install() {
    clear
    echo -e "${BLUE}================================================================${PLAIN}"
    echo -e "${GREEN}      欢迎使用 VLESS-Reality + Hysteria2 一步步安装向导         ${PLAIN}"
    echo -e "${BLUE}================================================================${PLAIN}"

    install_deps
    install_singbox_core
    mkdir -p "$CONFIG_DIR"

    DEPLOY_MODE="standard"

    echo -e "\n${YELLOW}--- 第一步：连接地址选择 (域名 / 优先 IPv6 / 回退 IPv4) ---${PLAIN}"
    choose_connect_addr

    echo -e "\n${YELLOW}--- 第二步：配置 VLESS Reality (TCP) ---${PLAIN}"
    read -p "1. 请输入 VLESS Reality 监听端口 [默认: ${DEFAULT_VLESS_PORT}]: " VLESS_PORT
    [[ -z "$VLESS_PORT" ]] && VLESS_PORT="$DEFAULT_VLESS_PORT"

    read -p "2. 请输入 VLESS 伪装域名 (SNI) [默认: ${DEFAULT_VLESS_SNI}]: " VLESS_SNI
    [[ -z "$VLESS_SNI" ]] && VLESS_SNI="$DEFAULT_VLESS_SNI"

    generate_vless_credentials

    echo -e "\n${YELLOW}--- 第三步：配置 Hysteria 2 (默认优化参数 + 高强度密码 + 端口模式) ---${PLAIN}"
    HY2_SNI="$DEFAULT_HY2_SNI"
    HY2_PWD=$(generate_strong_password "$HIGH_SEC_PWD_LEN")
    HY2_OBFS=$(generate_strong_password "$HIGH_SEC_PWD_LEN")
    UP_MBPS="$DEFAULT_UP_MBPS"
    DOWN_MBPS="$DEFAULT_DOWN_MBPS"

    HY2_PORT="$DEFAULT_HY2_PORT"
    prompt_hy2_port_mode "hopping"
    apply_hy2_port_mode "" "" ""
    echo -e "  伪装域名 / 混淆 : ${HY2_SNI} / salamander"
    echo -e "  密码强度        : ${HIGH_SEC_PWD_LEN} 位高熵随机密码已自动生成"
    echo -e "  默认带宽上限    : 上行 ${UP_MBPS} Mbps / 下行 ${DOWN_MBPS} Mbps"

    echo -e "\n${YELLOW}--- 第四步：BBR 网络加速 ---${PLAIN}"
    read -p "3. 是否立即开启系统 BBR 加速? [Y/n, 默认 Y]: " ENABLE_BBR_OPT
    [[ -z "$ENABLE_BBR_OPT" ]] && ENABLE_BBR_OPT="y"
    if [[ "$ENABLE_BBR_OPT" =~ ^[Yy]$ ]]; then
        enable_bbr
    fi

    write_config_and_info
    ensure_service_and_shortcut
    service_action restart

    sleep 2
    if service_is_active; then
        echo -e "\n${GREEN}================================================================${PLAIN}"
        echo -e "${GREEN}   恭喜！Sing-box (VLESS Reality + Hysteria2) 部署成功！        ${PLAIN}"
        echo -e "${GREEN}   随时输入 ${YELLOW}sb${GREEN} 或 ${YELLOW}hy2v${GREEN} 即可直接呼出管理面板！                 ${PLAIN}"
        echo -e "${GREEN}================================================================${PLAIN}"
        show_nodes
    else
        echo -e "${RED}[错误] Sing-box 启动失败！请执行查看日志排查。${PLAIN}"
    fi
}

modify_params() {
    if [[ ! -f "$INFO_FILE" || ! -x "$BIN_FILE" ]]; then
        echo -e "${RED}[错误] 未检测到已安装的节点配置，请先执行安装！${PLAIN}"
        return
    fi

    . "$INFO_FILE"
    HY2_PORT_MODE="${HY2_PORT_MODE:-hopping}"
    HY2_PORT="${HY2_PORT:-$DEFAULT_HY2_PORT}"
    HY2_SNI="${HY2_SNI:-$DEFAULT_HY2_SNI}"
    UP_MBPS="${UP_MBPS:-$DEFAULT_UP_MBPS}"
    DOWN_MBPS="${DOWN_MBPS:-$DEFAULT_DOWN_MBPS}"

    while true; do
        if [[ "$HY2_PORT_MODE" == "single" ]]; then
            MODE_LABEL="单端口 (${HY2_PORT})"
        else
            MODE_LABEL="端口跳跃 (主端口 ${HY2_PORT}, 范围 ${HOP_START:-$DEFAULT_HOP_START}-${HOP_END:-$DEFAULT_HOP_END})"
        fi

        echo -e "\n${BLUE}==================== 修改节点参数 ====================${PLAIN}"
        echo -e "  ${GREEN}1.${PLAIN} 修改连接地址 (当前: ${ADDR_TYPE})"
        echo -e "  ${GREEN}2.${PLAIN} 修改 VLESS 端口 / 伪装域名 (当前: ${VLESS_PORT} / ${VLESS_SNI})"
        echo -e "  ${GREEN}3.${PLAIN} 重新生成 VLESS UUID 与 Reality 密钥对"
        echo -e "  ${GREEN}4.${PLAIN} 切换/修改 Hy2 端口模式 (当前: ${MODE_LABEL})"
        echo -e "  ${GREEN}5.${PLAIN} 修改/轮换 Hy2 高强度密码 / 带宽 (当前: ${UP_MBPS}M/${DOWN_MBPS}M)"
        echo -e "  ${GREEN}6.${PLAIN} 开启 / 检查系统 BBR 加速"
        echo -e "  ${GREEN}0.${PLAIN} 返回主菜单"
        echo -e "${BLUE}====================================================${PLAIN}"
        read -p "请选择要修改的项目 [0-6]: " MOD_CHOICE

        case "$MOD_CHOICE" in
            1)
                choose_connect_addr
                write_config_and_info
                service_action restart
                echo -e "${GREEN}[成功] 连接地址已更新并重启服务！${PLAIN}"
                show_nodes
                ;;
            2)
                read -p "请输入新的 VLESS 端口 [当前: ${VLESS_PORT}]: " NEW_V_PORT
                [[ -n "$NEW_V_PORT" ]] && VLESS_PORT="$NEW_V_PORT"
                read -p "请输入新的 VLESS 伪装域名 SNI [当前: ${VLESS_SNI}]: " NEW_V_SNI
                [[ -n "$NEW_V_SNI" ]] && VLESS_SNI="$NEW_V_SNI"
                write_config_and_info
                service_action restart
                echo -e "${GREEN}[成功] VLESS 参数已更新并重启服务！${PLAIN}"
                show_nodes
                ;;
            3)
                generate_vless_credentials
                write_config_and_info
                service_action restart
                echo -e "${GREEN}[成功] 已重新生成 VLESS 身份与 Reality 密钥对并重启服务！${PLAIN}"
                show_nodes
                ;;
            4)
                OLD_P="$HY2_PORT"
                OLD_S="$HOP_START"
                OLD_E="$HOP_END"
                prompt_hy2_port_mode "$HY2_PORT_MODE"
                apply_hy2_port_mode "$OLD_P" "$OLD_S" "$OLD_E"
                write_config_and_info
                service_action restart
                echo -e "${GREEN}[成功] Hy2 端口模式已更新并重启服务！${PLAIN}"
                show_nodes
                ;;
            5)
                read -p "请输入新的 Hy2 连接密码 (留空自动生成 ${HIGH_SEC_PWD_LEN} 位高熵密码，输入 keep 保留当前): " NEW_HY2_PWD
                if [[ "$NEW_HY2_PWD" != "keep" ]]; then
                    HY2_PWD="${NEW_HY2_PWD:-$(generate_strong_password "$HIGH_SEC_PWD_LEN")}"
                fi
                read -p "请输入新的 Hy2 混淆密码 (留空自动生成 ${HIGH_SEC_PWD_LEN} 位高熵密码，输入 keep 保留当前): " NEW_HY2_OBFS
                if [[ "$NEW_HY2_OBFS" != "keep" ]]; then
                    HY2_OBFS="${NEW_HY2_OBFS:-$(generate_strong_password "$HIGH_SEC_PWD_LEN")}"
                fi
                read -p "请输入新的上传带宽 Mbps [当前: ${UP_MBPS}]: " NEW_UP
                [[ -n "$NEW_UP" ]] && UP_MBPS="$NEW_UP"
                read -p "请输入新的下载带宽 Mbps [当前: ${DOWN_MBPS}]: " NEW_DOWN
                [[ -n "$NEW_DOWN" ]] && DOWN_MBPS="$NEW_DOWN"
                write_config_and_info
                service_action restart
                echo -e "${GREEN}[成功] Hysteria 2 参数已更新并重启服务！${PLAIN}"
                show_nodes
                ;;
            6)
                enable_bbr
                ;;
            0)
                return
                ;;
            *)
                echo -e "${RED}[错误] 请输入有效选项 (0-6)！${PLAIN}"
                ;;
        esac
    done
}

show_nodes() {
    if [[ ! -f "$INFO_FILE" ]]; then
        echo -e "${RED}[错误] 未找到节点配置信息，请先执行安装！${PLAIN}"
        return
    fi
    . "$INFO_FILE"

    HOST_FMT=$(format_host "$CONNECT_ADDR")

    VLESS_LINK="vless://${UUID}@${HOST_FMT}:${VLESS_PORT}?encryption=none&flow=xtls-rprx-vision&security=reality&sni=${VLESS_SNI}&fp=chrome&pbk=${PUBLIC_KEY}&sid=${SHORT_ID}&type=tcp&headerType=none#VLESS-Reality"

    if [[ "$HY2_PORT_MODE" != "single" && -n "$HOP_START" && -n "$HOP_END" ]]; then
        HY2_PORT_STR="${HY2_PORT}&mport=${HOP_START}-${HOP_END}"
        HOP_DISPLAY="${HOP_START}-${HOP_END} (主端口 ${HY2_PORT} 已包含在跳跃区间内)"
    else
        HY2_PORT_STR="${HY2_PORT}"
        HOP_DISPLAY="单端口模式 (仅 ${HY2_PORT})"
    fi

    HY2_LINK="hysteria2://${HY2_PWD}@${HOST_FMT}:${HY2_PORT_STR}?obfs=salamander&obfs-password=${HY2_OBFS}&sni=${HY2_SNI}&insecure=1#Hysteria2"

    echo -e "\n${BLUE}==================== 节点详细配置信息 ====================${PLAIN}"
    echo -e "${YELLOW}系统 / 服务 :${PLAIN} ${OS} (${INIT_SYS})"
    echo -e "${YELLOW}连接地址类型:${PLAIN} ${ADDR_TYPE}"
    echo -e "${YELLOW}IPv4 / IPv6 :${PLAIN} ${SERVER_IP4:-无} / ${SERVER_IP6:-无}"
    echo -e "${YELLOW}BBR 状态    :${PLAIN} $(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo '未知')"
    echo -e "------------------------------------------------------------"
    echo -e "${GREEN}[1] VLESS - Reality 节点参数:${PLAIN}"
    echo -e "  地址 (Address)    : ${CONNECT_ADDR}"
    echo -e "  端口 (Port)       : ${VLESS_PORT}"
    echo -e "  用户 ID (UUID)    : ${UUID}"
    echo -e "  流控 (Flow)       : xtls-rprx-vision"
    echo -e "  伪装域名 (SNI)    : ${VLESS_SNI}"
    echo -e "  公钥 (PublicKey)  : ${PUBLIC_KEY}"
    echo -e "  短 ID (ShortId)   : ${SHORT_ID}"
    echo -e "  指纹 (Fingerprint): chrome"
    echo -e "------------------------------------------------------------"
    echo -e "${GREEN}[2] Hysteria 2 节点参数:${PLAIN}"
    echo -e "  地址 (Address)    : ${CONNECT_ADDR}"
    echo -e "  主端口 (Port)     : ${HY2_PORT}"
    echo -e "  端口模式          : ${HOP_DISPLAY}"
    echo -e "  连接密码 (Auth)   : ${HY2_PWD}"
    echo -e "  混淆类型 (Obfs)   : salamander"
    echo -e "  混淆密码          : ${HY2_OBFS}"
    echo -e "  伪装域名 (SNI)    : ${HY2_SNI} (客户端需开启跳过证书验证 insecure)"
    echo -e "  带宽限制          : 上行 ${UP_MBPS} Mbps / 下行 ${DOWN_MBPS} Mbps"
    echo -e "${BLUE}============================================================${PLAIN}"

    echo -e "\n${YELLOW}>>> VLESS Reality 分享链接:${PLAIN}"
    echo -e "${GREEN}${VLESS_LINK}${PLAIN}"
    print_qr "VLESS Reality" "$VLESS_LINK"

    echo -e "\n${YELLOW}>>> Hysteria 2 分享链接:${PLAIN}"
    echo -e "${GREEN}${HY2_LINK}${PLAIN}"
    print_qr "Hysteria 2" "$HY2_LINK"
    echo ""
}

check_status() {
    echo -e "${BLUE}--- Sing-box 运行状态 (${INIT_SYS}) ---${PLAIN}"
    if [[ "$INIT_SYS" == "openrc" ]]; then
        rc-service sing-box status || true
        echo -e "\n${BLUE}--- 最近 15 条运行日志 ---${PLAIN}"
        tail -n 15 /var/log/sing-box.log 2>/dev/null || echo "暂无日志文件"
    else
        systemctl status sing-box --no-pager -l 2>/dev/null | head -n 15 || true
        echo -e "\n${BLUE}--- 最近 15 条运行日志 ---${PLAIN}"
        journalctl -u sing-box -n 15 --no-pager 2>/dev/null || true
    fi
}

uninstall_all() {
    read -p "确定要彻底卸载 Sing-box 并清理所有配置与规则吗？[y/N]: " CONFIRM
    if [[ "$CONFIRM" =~ ^[Yy]$ ]]; then
        service_action stop 2>/dev/null || true
        if [[ "$INIT_SYS" == "openrc" ]]; then
            rc-update del sing-box default 2>/dev/null || true
            rm -f "$OPENRC_FILE" /var/log/sing-box.log
        else
            systemctl disable sing-box 2>/dev/null || true
            rm -f "$SERVICE_FILE"
            systemctl daemon-reload 2>/dev/null || true
        fi
        clean_port_hopping
        rm -rf "$CONFIG_DIR" "$BIN_FILE" "$SHORTCUT_BIN" "$ALT_SHORTCUT_BIN" /etc/sysctl.d/99-bbr.conf
        echo -e "${GREEN}[成功] Sing-box 及所有相关配置已彻底清除！${PLAIN}"
    else
        echo -e "${YELLOW}[取消] 已取消卸载操作。${PLAIN}"
    fi
}

main_menu() {
    check_root
    check_sys
    [[ -f "$INFO_FILE" ]] && install_shortcuts
    while true; do
        echo -e "\n${BLUE}================================================================${PLAIN}"
        echo -e "${GREEN}   Sing-box (VLESS-Reality + Hysteria2) 中文管理面板 [sb/hy2v]  ${PLAIN}"
        echo -e "${BLUE}================================================================${PLAIN}"
        if service_is_active; then
            echo -e " 当前运行状态: ${GREEN}运行中 (Running)${PLAIN} | 系统: ${OS} (${INIT_SYS})"
        else
            echo -e " 当前运行状态: ${RED}未运行 (Stopped)${PLAIN} | 系统: ${OS} (${INIT_SYS})"
        fi
        echo -e "----------------------------------------------------------------"
        echo -e "  ${GREEN}1.${PLAIN} NAT 傻瓜式一键部署 (单端口 UDP 55555 / TCP 55556)"
        echo -e "  ${GREEN}2.${PLAIN} 一步步自定义安装 / 重新安装节点"
        echo -e "  ${GREEN}3.${PLAIN} 查看节点配置信息、分享链接与二维码"
        echo -e "  ${GREEN}4.${PLAIN} 修改节点参数 (地址 / VLESS / Hy2 / BBR)"
        echo -e "  ${GREEN}5.${PLAIN} 重启 Sing-box 服务"
        echo -e "  ${GREEN}6.${PLAIN} 停止 Sing-box 服务"
        echo -e "  ${GREEN}7.${PLAIN} 查看运行状态与实时日志"
        echo -e "  ${GREEN}8.${PLAIN} 更新 Sing-box 核心到最新版本"
        echo -e "  ${GREEN}9.${PLAIN} 彻底卸载并清理所有规则"
        echo -e "  ${GREEN}0.${PLAIN} 退出管理面板"
        echo -e "${BLUE}================================================================${PLAIN}"
        read -p "请输入选项 [0-9]: " CHOICE

        case "$CHOICE" in
            1) nat_quick_install ;;
            2) interactive_install ;;
            3) show_nodes ;;
            4) modify_params ;;
            5) service_action restart && echo -e "${GREEN}[成功] 服务已重启！${PLAIN}" ;;
            6) service_action stop && echo -e "${YELLOW}[信息] 服务已停止！${PLAIN}" ;;
            7) check_status ;;
            8) install_singbox_core && service_action restart ;;
            9) uninstall_all && exit 0 ;;
            0) exit 0 ;;
            *) echo -e "${RED}[错误] 请输入有效的数字选项 (0-9)！${PLAIN}" ;;
        esac
    done
}

case "${1:-menu}" in
    menu|"")
        main_menu
        ;;
    nat|quick)
        check_root
        check_sys
        nat_quick_install
        ;;
    info|show|link|qr)
        check_root
        check_sys
        show_nodes
        ;;
    status|log)
        check_root
        check_sys
        check_status
        ;;
    restart)
        check_root
        check_sys
        service_action restart && echo -e "${GREEN}[成功] Sing-box 服务已重启！${PLAIN}"
        ;;
    *)
        main_menu
        ;;
esac
