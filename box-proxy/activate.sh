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
#   curl/git/wget          → ALL_PROXY(socks5h://:28080) → router
#   nc/python/其他程序     → LD_PRELOAD(proxychains) → router(:28080)
#   SSH                    → ssh config ProxyCommand → EasyTier(:10888)（绕过 proxychains）

# 脚本目录
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
PROXYCHAINS_SO="/usr/lib/x86_64-linux-gnu/libproxychains.so.4"
ROUTER_PY="${SCRIPT_DIR}/router.py"

# ====== 确保 proxychains 已安装 ======
# 优先从项目 bin/ 目录安装，其次 apt-get
if [ ! -f "$PROXYCHAINS_SO" ]; then
    LOCAL_SO="${PROJECT_DIR}/bin/libproxychains4.so"
    if [ -f "$LOCAL_SO" ]; then
        echo "[activate] 从 bin/ 目录安装 proxychains4..."
        cp "$LOCAL_SO" "$PROXYCHAINS_SO"
    fi
fi
if [ ! -f "$PROXYCHAINS_SO" ]; then
    echo "[activate] proxychains4 未安装，正在通过 apt-get 安装..."
    apt-get update -qq >/dev/null 2>&1 && apt-get install -y -qq proxychains4 >/dev/null 2>&1
fi
if [ ! -f "$PROXYCHAINS_SO" ]; then
    echo "[activate] 错误: 无法安装 proxychains4（bin/ 和 apt-get 均不可用）"
    return 1
fi
echo "[activate] proxychains4 已就绪"

# ====== 临时释放 LD_PRELOAD，避免 ss/cat 等工具被 proxychains 干扰 ======
_ACTIVATE_OLD_LD_PRELOAD="$LD_PRELOAD"
export LD_PRELOAD=""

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
    export LD_PRELOAD="$_ACTIVATE_OLD_LD_PRELOAD"
    echo "[activate] 错误: router 启动失败，:28080 未监听"
    return 1
fi

# ====== proxychains 配置（只走路由代理 :28080）======
# 使用 printf 避免 heredoc 在 LD_PRELOAD 环境下的潜在问题
printf 'strict_chain\nproxy_dns\nremote_dns_subnet 224\ntcp_read_time_out 15000\ntcp_connect_time_out 8000\nlocalnet 127.0.0.0/255.0.0.0\nlocalnet ::1/128\n\n[ProxyList]\nsocks5 127.0.0.1 28080\n' > /etc/proxychains4.conf

# ====== SSH 包装脚本（排除 LD_PRELOAD）======
export PATH="${PROJECT_DIR}/bin:${PATH}"

# ====== 先清除所有旧代理变量（防止沙箱预置变量冲突）======
unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY all_proxy
unset no_proxy NO_PROXY

# ====== 显式代理（curl/git 等优先使用）======
# 使用 socks5h:// 协议，让 DNS 远端解析，避免本地解析失败
export ALL_PROXY="socks5h://127.0.0.1:28080"
export HTTP_PROXY="socks5h://127.0.0.1:28080"
export HTTPS_PROXY="socks5h://127.0.0.1:28080"
export http_proxy="socks5h://127.0.0.1:28080"
export https_proxy="socks5h://127.0.0.1:28080"
export all_proxy="socks5h://127.0.0.1:28080"

# ====== no_proxy：只排除本地地址 ======
export NO_PROXY="localhost,127.0.0.1,::1"
export no_proxy="${NO_PROXY}"

# ====== LD_PRELOAD 透明代理（所有程序 → router :28080）======
if [ -f "$PROXYCHAINS_SO" ]; then
    case ":${_ACTIVATE_OLD_LD_PRELOAD}:" in
        *":$PROXYCHAINS_SO:") ;;
        *) export LD_PRELOAD="$PROXYCHAINS_SO" ;;
    esac
fi
unset _ACTIVATE_OLD_LD_PRELOAD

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
git config --global http.proxy "socks5h://127.0.0.1:28080" 2>/dev/null
git config --global https.proxy "socks5h://127.0.0.1:28080" 2>/dev/null

echo "代理已激活（统一入口 :28080）"
echo ""
echo "  router(:28080) 智能路由："
echo "    虚拟网段 (10.101.x.x) → EasyTier SOCKS5(:10888)"
echo "    公网                  → 沙箱 HTTP 代理(:18080)"
echo "    本地                  → 直连"
echo ""
echo "  流量路径："
echo "    curl/git/wget    → ALL_PROXY(socks5h) → router(:28080) → 自动路由"
echo "    nc/python/其他   → LD_PRELOAD(proxychains) → router(:28080) → 自动路由"
echo "    SSH              → ssh config → EasyTier(:10888)（直连，绕过 router）"
echo ""
echo "  无需任何前缀，直接使用："
echo "    curl http://10.101.5.239:80      # 自动走虚拟网段"
echo "    curl https://www.baidu.com       # 自动走公网"
echo "    ssh root@10.101.5.239            # 自动走虚拟网段"
echo ""
echo "  取消代理："
echo "    unset LD_PRELOAD ALL_PROXY HTTP_PROXY HTTPS_PROXY http_proxy https_proxy"
echo "    python3 box-proxy/router.py --stop"
