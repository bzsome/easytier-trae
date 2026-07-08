#!/bin/bash
# 代理激活脚本
# 用法: source ./box-proxy/activate.sh（在项目根目录执行）
#
# 架构（两类代理）：
#   虚拟网段 (10.101.0.0/16) → EasyTier SOCKS5(:10888) → EasyTier 虚拟网络
#   公网                    → 沙箱 HTTP 代理(:18080) → 公网
#   本地 (localhost/127.0.0.1) → 直连
#
# 实现：
#   LD_PRELOAD(proxychains) → EasyTier SOCKS5，用于虚拟网段访问
#   ALL_PROXY                → 沙箱 HTTP 代理，用于公网访问
#   no_proxy                 → 排除本地地址和沙箱内网

# 脚本目录：box-proxy/ 子目录，bin 在根目录
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
PROXYCHAINS_SO="/usr/lib/x86_64-linux-gnu/libproxychains.so.4"

# ====== 确保 proxychains 已安装（沙箱 overlay 重启后可能丢失）======
if [ ! -f "$PROXYCHAINS_SO" ]; then
    echo "[activate] proxychains4 未安装，正在安装..."
    apt-get update -qq >/dev/null 2>&1 && apt-get install -y -qq proxychains4 >/dev/null 2>&1
    if [ ! -f "$PROXYCHAINS_SO" ]; then
        echo "[activate] 错误: 无法安装 proxychains4，虚拟网络代理不可用"
        return 1
    fi
    echo "[activate] proxychains4 安装完成"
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
export PATH="${PROJECT_DIR}/bin:${PATH}"

# ====== 核心：LD_PRELOAD 透明代理（用于虚拟网段）======
if [ -f "$PROXYCHAINS_SO" ]; then
    case ":$LD_PRELOAD:" in
        *":$PROXYCHAINS_SO:") ;;
        *) export LD_PRELOAD="${LD_PRELOAD:+$LD_PRELOAD:}$PROXYCHAINS_SO" ;;
    esac
fi

# ====== 公网代理：沙箱 HTTP 代理 ======
# curl/wget/python requests 等会读取这些环境变量走公网代理
export ALL_PROXY="http://127.0.0.1:18080"
export http_proxy="http://127.0.0.1:18080"
export https_proxy="http://127.0.0.1:18080"

# ====== no_proxy：排除本地和虚拟网段（不走公网代理）======
# 虚拟网段通过 LD_PRELOAD -> EasyTier 访问，不走 HTTP 代理
export NO_PROXY="localhost,127.0.0.1,::1,10.70.0.0/12,10.64.0.0/12,10.101.0.0/16,169.254.0.0/16"
export no_proxy="${NO_PROXY}"

# ====== SSH 配置（虚拟网段直连 EasyTier）======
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

# ====== Git 代理（公网）======
git config --global http.proxy "http://127.0.0.1:18080" 2>/dev/null
git config --global https.proxy "http://127.0.0.1:18080" 2>/dev/null

echo "代理已激活（双通道）"
echo ""
echo "  虚拟网段 (10.101.x.x):"
echo "    LD_PRELOAD -> EasyTier SOCKS5(:10888)"
echo "    用法: curl http://10.101.5.239 | ssh root@10.101.5.239"
echo ""
echo "  公网:"
echo "    HTTP_PROXY -> 沙箱 HTTP 代理(:18080)"
echo "    用法: curl https://www.baidu.com | git pull"
echo ""
echo "  本地: 直连（no_proxy 排除）"
echo ""
echo "  ssh config: 10.101.* -> ProxyCommand -> EasyTier"
echo ""
echo "  取消:"
echo "    unset LD_PRELOAD ALL_PROXY http_proxy https_proxy"
echo "    export PATH=\$(echo \$PATH | sed \"s|${PROJECT_DIR}/bin:||\")"
