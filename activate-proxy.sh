#!/bin/bash
# EasyTier 全局代理激活脚本
# 用法: source /data/user/work/easytier-trae/activate-proxy.sh
# 或在项目根目录: source ./activate-proxy.sh
#
# 架构：
#   Python/nc/curl/任意程序 --LD_PRELOAD(proxychains)--> EasyTier SOCKS5(:10888) --> 虚拟网络
#   SSH                   --ssh config ProxyCommand--> EasyTier SOCKS5(:10888) --> 虚拟网络
#   本地/沙箱             --proxychains localnet 排除--> 直连
#
# source 后，当前 shell 中所有程序无需任何配置即可访问虚拟网络。
# SSH 使用自定义包装脚本自动排除 LD_PRELOAD（避免劫持 ProxyCommand）。

# 脚本目录：使用 SOURCE 路径动态解析，兼容任意安装位置
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GOST_ADDR="127.0.0.1:1080"
ET_SOCKS5="127.0.0.1:10888"
PROXYCHAINS_SO="/usr/lib/x86_64-linux-gnu/libproxychains.so.4"

# ====== 确保 proxychains 已安装（沙箱 overlay 重启后可能丢失）======
if [ ! -f "$PROXYCHAINS_SO" ]; then
    echo "[activate-proxy] proxychains4 未安装，正在安装..."
    apt-get update -qq >/dev/null 2>&1 && apt-get install -y -qq proxychains4 >/dev/null 2>&1
    if [ ! -f "$PROXYCHAINS_SO" ]; then
        echo "[activate-proxy] 错误: 无法安装 proxychains4，全局代理不可用"
        return 1
    fi
    echo "[activate-proxy] proxychains4 安装完成"
fi

# ====== 确保 proxychains 配置文件存在（overlay 重启后 /etc 会丢失）======
if [ ! -f /etc/proxychains4.conf ] || ! grep -q "127.0.0.1 10888" /etc/proxychains4.conf 2>/dev/null; then
    cat > /etc/proxychains4.conf <<'EOF'
strict_chain
proxy_dns
remote_dns_subnet 224
tcp_read_time_out 15000
tcp_connect_time_out 8000
localnet 127.0.0.0/255.0.0.0
localnet ::1/128

[ProxyList]
socks5 127.0.0.1 10888
EOF
fi

# ====== SSH 包装脚本（排除 LD_PRELOAD）======
# SSH 通过 ssh config 的 ProxyCommand(nc) 直连 EasyTier SOCKS5
# LD_PRELOAD 会劫持 nc 的 connect()，导致 ProxyCommand 连接失败
# 因此 SSH 必须排除 LD_PRELOAD
export PATH="${SCRIPT_DIR}/bin:${PATH}"

# ====== 核心：LD_PRELOAD 透明代理 ======
if [ -f "$PROXYCHAINS_SO" ]; then
    case ":$LD_PRELOAD:" in
        *":$PROXYCHAINS_SO:") ;;
        *) export LD_PRELOAD="${LD_PRELOAD:+$LD_PRELOAD:}$PROXYCHAINS_SO" ;;
    esac
fi

# ====== 不设置 HTTP_PROXY/ALL_PROXY ======
# 避免 LD_PRELOAD 与程序内置代理逻辑冲突
unset ALL_PROXY all_proxy HTTP_PROXY HTTPS_PROXY http_proxy https_proxy 2>/dev/null

# ====== no_proxy 排除 ======
export NO_PROXY="localhost,127.0.0.1,::1,10.70.0.0/12,10.64.0.0/12,10.101.0.0/16,169.254.0.0/16"
export no_proxy="${NO_PROXY}"

# ====== SSH 配置 ======
SSH_CONFIG="${HOME}/.ssh/config"
mkdir -p "${HOME}/.ssh" && chmod 700 "${HOME}/.ssh"
if ! grep -q "# === EasyTier Auto-Config ===" "$SSH_CONFIG" 2>/dev/null; then
    cat >> "$SSH_CONFIG" <<'EOF'

# === EasyTier Auto-Config ===
Host 10.101.*
    ProxyCommand env -u LD_PRELOAD nc -X 5 -x 127.0.0.1:10888 %h %p
    StrictHostKeyChecking no
    UserKnownHostsFile /dev/null
    ServerAliveInterval 30
    ServerAliveCountMax 3
# === End EasyTier Config ===
EOF
    chmod 600 "$SSH_CONFIG"
fi

# ====== Git 代理 ======
git config --global http.proxy "socks5://${GOST_ADDR}" 2>/dev/null
git config --global https.proxy "socks5://${GOST_ADDR}" 2>/dev/null

echo "EasyTier 全局代理已激活"
echo ""
echo "  LD_PRELOAD  = proxychains -> EasyTier SOCKS5(:10888)"
echo "  PATH        = ${SCRIPT_DIR}/bin (ssh 包装脚本)"
echo "  ssh config  = 10.101.* -> ProxyCommand -> EasyTier"
echo ""
echo "  无需任何前缀:"
echo "    ssh root@10.101.5.239       # 自动通过 ssh config"
echo "    curl http://10.101.5.239:9090  # 自动通过 LD_PRELOAD"
echo "    python3 your_script.py         # 自动通过 LD_PRELOAD"
echo "    nc -zv 10.101.5.50 22          # 自动通过 LD_PRELOAD"
echo ""
echo "  curl 显式代理:"
echo "    curl --proxy socks5h://127.0.0.1:1080 URL"
echo ""
echo "  取消: unset LD_PRELOAD; export PATH=\$(echo \$PATH | sed \"s|${SCRIPT_DIR}/bin:||\")"
