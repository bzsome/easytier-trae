#!/bin/bash
# 代理激活脚本
# 用法: source ./box-proxy/activate.sh（在项目根目录执行）
#
# 架构（统一入口 :28080，gost 智能路由）：
#   所有程序 → gost-router(:28080) → 自动选择：
#     虚拟网段 (10.101.x.x) → EasyTier SOCKS5(:10888)
#     公网                  → 沙箱 HTTP 代理(:18080)
#     本地                  → 直连（gost bypass）
#
# 实现方式：
#   curl/git/wget          → ALL_PROXY(socks5h://:28080) → gost-router
#   nc/python/其他程序     → LD_PRELOAD(proxychains) → gost-router(:28080)
#   SSH                    → ssh config ProxyCommand → EasyTier(:10888)（绕过 proxychains）

# 脚本目录
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
PROXYCHAINS_SO="/usr/lib/x86_64-linux-gnu/libproxychains.so.4"
GOST_BIN="${PROJECT_DIR}/bin/gost"
GOST_ROUTER_YAML="${SCRIPT_DIR}/gost-router.yaml"
GOST_ROUTER_PID_FILE="${SCRIPT_DIR}/gost-router.pid"
ROUTER_PORT=28080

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

# ====== 启动 gost-router（如果未运行）======
if [ -f "$GOST_ROUTER_PID_FILE" ]; then
    GOST_PID=$(cat "$GOST_ROUTER_PID_FILE" 2>/dev/null)
    if ! kill -0 "$GOST_PID" 2>/dev/null; then
        echo "[activate] 启动 gost-router..."
        nohup "$GOST_BIN" -C "$GOST_ROUTER_YAML" >/dev/null 2>&1 &
        echo $! > "$GOST_ROUTER_PID_FILE"
        sleep 1
    fi
else
    echo "[activate] 启动 gost-router..."
    nohup "$GOST_BIN" -C "$GOST_ROUTER_YAML" >/dev/null 2>&1 &
    echo $! > "$GOST_ROUTER_PID_FILE"
    sleep 1
fi

if ! ss -tlnp 2>/dev/null | grep -q ":${ROUTER_PORT}"; then
    export LD_PRELOAD="$_ACTIVATE_OLD_LD_PRELOAD"
    echo "[activate] 错误: gost-router 启动失败，:${ROUTER_PORT} 未监听"
    return 1
fi

# ====== proxychains 配置（只走 gost-router :28080）======
printf 'strict_chain\nproxy_dns\nremote_dns_subnet 224\ntcp_read_time_out 15000\ntcp_connect_time_out 8000\nlocalnet 127.0.0.0/255.0.0.0\nlocalnet ::1/128\n\n[ProxyList]\nsocks5 127.0.0.1 28080\n' > /etc/proxychains4.conf

# ====== SSH 包装脚本（排除 LD_PRELOAD）======
export PATH="${PROJECT_DIR}/bin:${PATH}"

# ====== 先清除所有旧代理变量（防止沙箱预置变量冲突）======
unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY all_proxy
unset no_proxy NO_PROXY

# ====== 显式代理（curl/git 等优先使用）======
export ALL_PROXY="socks5h://127.0.0.1:${ROUTER_PORT}"
export HTTP_PROXY="socks5h://127.0.0.1:${ROUTER_PORT}"
export HTTPS_PROXY="socks5h://127.0.0.1:${ROUTER_PORT}"
export http_proxy="socks5h://127.0.0.1:${ROUTER_PORT}"
export https_proxy="socks5h://127.0.0.1:${ROUTER_PORT}"
export all_proxy="socks5h://127.0.0.1:${ROUTER_PORT}"

# ====== no_proxy：只排除本地地址 ======
export NO_PROXY="localhost,127.0.0.1,::1"
export no_proxy="${NO_PROXY}"

# ====== LD_PRELOAD 透明代理（所有程序 → gost-router :28080）======
if [ -f "$PROXYCHAINS_SO" ]; then
    case ":${_ACTIVATE_OLD_LD_PRELOAD}:" in
        *":$PROXYCHAINS_SO:") ;;
        *) export LD_PRELOAD="$PROXYCHAINS_SO" ;;
    esac
fi
unset _ACTIVATE_OLD_LD_PRELOAD

# ====== SSH 配置（虚拟网段直连 EasyTier，绕过 gost-router）======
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
git config --global http.proxy "socks5h://127.0.0.1:${ROUTER_PORT}" 2>/dev/null
git config --global https.proxy "socks5h://127.0.0.1:${ROUTER_PORT}" 2>/dev/null

echo "代理已激活（统一入口 :${ROUTER_PORT}）"
echo ""
echo "  gost-router(:${ROUTER_PORT}) 智能路由（gost bypass 实现，零代码）："
echo "    虚拟网段 (10.101.x.x) → EasyTier SOCKS5(:10888)"
echo "    公网                  → 沙箱 HTTP 代理(:18080)"
echo "    本地                  → 直连"
echo ""
echo "  流量路径："
echo "    curl/git/wget    → ALL_PROXY(socks5h) → gost-router(:${ROUTER_PORT}) → 自动路由"
echo "    nc/python/其他   → LD_PRELOAD(proxychains) → gost-router(:${ROUTER_PORT}) → 自动路由"
echo "    SSH              → ssh config → EasyTier(:10888)（直连，绕过 gost-router）"
echo ""
echo "  无需任何前缀，直接使用："
echo "    curl http://10.101.5.239:80      # 自动走虚拟网段"
echo "    curl https://www.baidu.com       # 自动走公网"
echo "    ssh root@10.101.5.239            # 自动走虚拟网段"
echo ""
echo "  取消代理："
echo "    unset LD_PRELOAD ALL_PROXY HTTP_PROXY HTTPS_PROXY http_proxy https_proxy"
echo "    kill \$(cat $GOST_ROUTER_PID_FILE 2>/dev/null)   # 停止 gost-router"
