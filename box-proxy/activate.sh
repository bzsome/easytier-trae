#!/bin/bash
# 代理激活脚本
# 用法: source ./box-proxy/activate.sh（在项目根目录执行）
#
# 架构（统一入口 :28080，自动路由）：
#   所有程序 → router(:28080) → 自动选择：
#     虚拟网段 (10.101.x.x) → EasyTier SOCKS5(:10888)
#     公网                  → 沙箱 HTTP 代理(:18080)
#     本地                  → 直连
#
# 实现方式：
#   curl/git/wget          → ALL_PROXY(socks5://:28080) → router
#   nc/python/其他程序     → LD_PRELOAD(proxychains) → router(:28080)
#   SSH                    → ssh config ProxyCommand → EasyTier(:10888)（绕过 proxychains）

# 脚本目录
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
PROXYCHAINS_SO="/usr/lib/x86_64-linux-gnu/libproxychains.so.4"
ROUTER_PY="${SCRIPT_DIR}/router.py"

# ====== 确保 proxychains 已安装 ======
if [ ! -f "$PROXYCHAINS_SO" ]; then
    echo "[activate] proxychains4 未安装，正在安装..."
    apt-get update -qq >/dev/null 2>&1 && apt-get install -y -qq proxychains4 >/dev/null 2>&1
    if [ ! -f "$PROXYCHAINS_SO" ]; then
        echo "[activate] 错误: 无法安装 proxychains4"
        return 1
    fi
    echo "[activate] proxychains4 安装完成"
fi

# ====== 启动 router（如果未运行）======
if [ -f "${SCRIPT_DIR}/router.pid" ]; then
    ROUTER_PID=$(cat "${SCRIPT_DIR}/router.pid" 2>/dev/null)
    if ! kill -0 "$ROUTER_PID" 2>/dev/null; then
        echo "[activate] 启动 router..."
        nohup python3 "$ROUTER_PY" --daemon >/dev/null 2>&1 &
        sleep 1
    fi
else
    echo "[activate] 启动 router..."
    nohup python3 "$ROUTER_PY" --daemon >/dev/null 2>&1 &
    sleep 1
fi

if ! ss -tlnp 2>/dev/null | grep -q ":28080"; then
    echo "[activate] 错误: router 启动失败，:28080 未监听"
    return 1
fi

# ====== proxychains 配置（只走路由代理 :28080）======
cat > /etc/proxychains4.conf <<'EOF'
strict_chain
proxy_dns
remote_dns_subnet 224
tcp_read_time_out 15000
tcp_connect_time_out 8000
localnet 127.0.0.0/255.0.0.0
localnet ::1/128

[ProxyList]
socks5 127.0.0.1 28080
EOF

# ====== SSH 包装脚本（排除 LD_PRELOAD）======
export PATH="${PROJECT_DIR}/bin:${PATH}"

# ====== LD_PRELOAD 透明代理（所有程序 → router :28080）======
if [ -f "$PROXYCHAINS_SO" ]; then
    case ":$LD_PRELOAD:" in
        *":$PROXYCHAINS_SO:") ;;
        *) export LD_PRELOAD="${LD_PRELOAD:+$LD_PRELOAD:}$PROXYCHAINS_SO" ;;
    esac
fi

# ====== 显式代理（curl/git 等优先使用，绕过 proxychains）======
export ALL_PROXY="socks5://127.0.0.1:28080"
export HTTP_PROXY="socks5://127.0.0.1:28080"
export HTTPS_PROXY="socks5://127.0.0.1:28080"
export http_proxy="socks5://127.0.0.1:28080"
export https_proxy="socks5://127.0.0.1:28080"

# ====== no_proxy：只排除本地地址 ======
export NO_PROXY="localhost,127.0.0.1,::1"
export no_proxy="${NO_PROXY}"

# ====== SSH 配置（虚拟网段直连 EasyTier，绕过 router）======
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
git config --global http.proxy "socks5://127.0.0.1:28080" 2>/dev/null
git config --global https.proxy "socks5://127.0.0.1:28080" 2>/dev/null

echo "代理已激活（统一入口 :28080）"
echo ""
echo "  router(:28080) 智能路由："
echo "    虚拟网段 (10.101.x.x) → EasyTier SOCKS5(:10888)"
echo "    公网                  → 沙箱 HTTP 代理(:18080)"
echo "    本地                  → 直连"
echo ""
echo "  流量路径："
echo "    curl/git/wget    → ALL_PROXY → router(:28080) → 自动路由"
echo "    nc/python/其他   → LD_PRELOAD(proxychains) → router(:28080) → 自动路由"
echo "    SSH              → ssh config → EasyTier(:10888)（直连，绕过 router）"
echo ""
echo "  无需任何前缀，直接使用："
echo "    curl http://10.101.5.239:80      # 自动走虚拟网段"
echo "    curl https://www.baidu.com       # 自动走公网"
echo "    ssh root@10.101.5.239            # 自动走虚拟网段"
echo ""
echo "  取消代理："
echo "    unset LD_PRELOAD ALL_PROXY HTTP_PROXY HTTPS_PROXY"
echo "    python3 box-proxy/router.py --stop"
