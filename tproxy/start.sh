#!/bin/bash
# TProxy 透明代理方案 v4：unshare namespace + SOCKS5 bridge + iptables REDIRECT
#
# 架构：
#   EasyTier 运行在 unshare --user --net 隔离 namespace 中
#   → iptables REDIRECT 劫持所有 TCP 出站到 gost redirect (:12345)
#   → gost redirect 通过 SOCKS5 chain 连接到 fd-bridge-socks5 (UNIX socket)
#   → fd-bridge-socks5 解析 SOCKS5 CONNECT 请求
#   → 建立 HTTP CONNECT 隧道到 127.0.0.1:18080 (主 namespace 的 HTTP 代理)
#   → 透明转发 EasyTier 自定义协议数据到远程 peer
#
# 关键设计决策：
#   - SOCKS5 connector + unix dialer (gost 支持此组合)
#   - fd-bridge-socks5 充当 SOCKS5→HTTP CONNECT 协议转换网关
#   - loopback 路由 + iptables REDIRECT 在 unshare namespace 内完成
#
set -e
cd "$(dirname "$0")"
PROJECT_DIR="$(cd .. && pwd)"
Tproxy_DIR="$(pwd)"
PID_FILE="$Tproxy_DIR/tproxy.pid"
LOG_DIR="$Tproxy_DIR/logs"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

log_info()  { echo -e "${GREEN}[TProxy]${NC} $1"; }
log_warn()  { echo -e "${YELLOW}[TProxy]${NC} $1"; }
log_error() { echo -e "${RED}[TProxy]${NC} $1"; }

stop_tproxy() {
    log_info "正在停止 TProxy..."
    if [ -f "$Tproxy_DIR/bridge.pid" ]; then
        PID=$(cat "$Tproxy_DIR/bridge.pid")
        kill "$PID" 2>/dev/null; sleep 1; kill -9 "$PID" 2>/dev/null || true
        rm -f "$Tproxy_DIR/bridge.pid"
    fi
    if [ -f "$PID_FILE" ]; then
        PID=$(cat "$PID_FILE")
        kill -- -$PID 2>/dev/null; sleep 1; kill -9 -- -$PID 2>/dev/null || true
        rm -f "$PID_FILE"
    fi
    rm -f "$Tproxy_DIR/proxy.sock"
    log_info "TProxy 已停止"
}

if [ "$1" = "stop" ] || [ "$1" = "--stop" ]; then
    stop_tproxy
    exit 0
fi

log_info "TProxy v4: unshare + SOCKS5 bridge + iptables REDIRECT"

GOST_BIN="$PROJECT_DIR/bin/gost"
ET_BIN="$PROJECT_DIR/easytier/easytier-linux-x86_64/easytier-core"
ET_CLI="$PROJECT_DIR/easytier/easytier-linux-x86_64/easytier-cli"

[ ! -x "$GOST_BIN" ] && log_error "gost 不存在" && exit 1
[ ! -x "$ET_BIN" ] && log_error "easytier 不存在" && exit 1

mkdir -p "$LOG_DIR"
rm -f "$Tproxy_DIR/proxy.sock"

# ========== Step 1: 启动 fd-bridge-socks5 ==========
log_info "Step 1/4: 启动 fd-bridge-socks5 (SOCKS5→HTTP CONNECT 网关)..."

python3 "$Tproxy_DIR/fd_bridge_socks5.py" "$Tproxy_DIR/proxy.sock" > "$LOG_DIR/fd_bridge.log" 2>&1 &
BRIDGE_PID=$!
echo "$BRIDGE_PID" > "$Tproxy_DIR/bridge.pid"
sleep 1

if ! kill -0 "$BRIDGE_PID" 2>/dev/null; then
    log_error "fd-bridge-socks5 启动失败!"
    cat "$LOG_DIR/fd_bridge.log" | tail -10
    exit 1
fi

log_info "  fd-bridge-socks5 pid: $BRIDGE_PID"
log_info "  UNIX socket: $Tproxy_DIR/proxy.sock"

# ========== Step 2: 生成配置文件 ==========
log_info "Step 2/4: 生成 gost 和 EasyTier 配置..."

# gost redirect + socks5 chain
cat > "$Tproxy_DIR/gost-tproxy.yaml" << GOSTEOF
chains:
- name: socks5-proxy
  hops:
  - name: hop-0
    nodes:
    - name: bridge
      addr: "${Tproxy_DIR}/proxy.sock"
      connector:
        type: socks5
      dialer:
        type: unix

services:
- name: tproxy
  addr: ":12345"
  handler:
    type: red
    chain: socks5-proxy
    metadata:
      sniffing: false
  listener:
    type: red

api:
  addr: ":2290"
  pathPrefix: /api
  accesslog: false
GOSTEOF

# EasyTier 配置 (IP 地址，避免 DNS)
cat > "$Tproxy_DIR/config-tproxy.toml" << ETEOF
dhcp = true
listeners = []

[network_identity]
network_name = "bzchao"
network_secret = "123456"

[[peer]]
uri = "tcp://39.108.52.138:11010"
[[peer]]
uri = "tcp://101.251.161.10:11010"
[[peer]]
uri = "tcp://115.193.125.180:11010"
[[peer]]
uri = "tcp://116.237.137.38:11010"
[[peer]]
uri = "tcp://47.108.222.19:11010"
[[peer]]
uri = "ws://47.108.222.19:11011/"
ETEOF

# ========== Step 3: 在 unshare namespace 中启动 gost + EasyTier ==========
log_info "Step 3/4: 在 unshare namespace 中启动 gost + EasyTier..."

setsid bash -c '
exec unshare --user --net --map-root-user bash -c "
set -e
echo \"[unshare] CapEff: \$(cat /proc/self/status | grep CapEff)\"

# 配置 loopback + 默认路由
ip link set lo up
ip addr add 10.255.255.1/32 dev lo 2>/dev/null
ip route add default dev lo scope link 2>/dev/null
echo \"[unshare] 默认路由: default dev lo\"

# iptables REDIRECT
iptables -t nat -N TPROXY_OUT 2>/dev/null || iptables -t nat -F TPROXY_OUT
iptables -t nat -A TPROXY_OUT -d 127.0.0.0/8 -j RETURN
iptables -t nat -A TPROXY_OUT -d 10.255.255.0/24 -j RETURN
iptables -t nat -A TPROXY_OUT -p tcp --dport 12345 -j RETURN
iptables -t nat -A TPROXY_OUT -p tcp --dport 2290 -j RETURN
iptables -t nat -A TPROXY_OUT -p tcp -j REDIRECT --to-ports 12345
iptables -t nat -A OUTPUT -p tcp -j TPROXY_OUT
echo \"[unshare] iptables REDIRECT 已配置\"

# 启动 gost redirect
nohup '"$GOST_BIN"' -C '"$Tproxy_DIR/gost-tproxy.yaml"' \
    > '"$LOG_DIR/gost-tproxy.log"' 2>&1 &
GOST_PID=\$!
sleep 2
if ! kill -0 \$GOST_PID 2>/dev/null; then
    echo \"[unshare] gost 启动失败!\"
    cat '"$LOG_DIR/gost-tproxy.log"' | tail -20
    exit 1
fi
echo \"[unshare] gost pid: \$GOST_PID\"

# 启动 EasyTier
nohup '"$ET_BIN"' \
    --config-file '"$Tproxy_DIR/config-tproxy.toml"' \
    --no-tun true \
    --socks5 10888 \
    --console-log-level info \
    > '"$LOG_DIR/easytier-tproxy.log"' 2>&1 &
ET_PID=\$!
echo \"[unshare] EasyTier pid: \$ET_PID\"
sleep 2

# 等待连接
echo \"[unshare] 等待 8 秒...\"
sleep 8

# 检查 peer 列表
echo \"[unshare] === EasyTier peer 列表 ===\"
'"$ET_CLI"' peer 2>&1 || echo \"获取 peer 列表失败\"

# 检查 gost
echo \"\"
echo \"[unshare] === gost 状态 ===\"
curl -s --connect-timeout 2 http://localhost:2290/api/config 2>&1 | head -5 || echo \"gost API 异常\"

# iptables 计数
echo \"\"
echo \"[unshare] === iptables ===\"
iptables -t nat -L TPROXY_OUT -n -v 2>&1

echo \"\"
echo \"[unshare] 保持运行...\"
wait
" 2>&1
' > "$LOG_DIR/unshare.log" 2>&1 &

UNSHARE_GROUP_PID=$!
echo "$UNSHARE_GROUP_PID" > "$PID_FILE"
log_info "  unshare 进程组 pid: $UNSHARE_GROUP_PID"

# ========== Step 4: 等待并检查 ==========
log_info "Step 4/4: 等待连接建立 (15 秒)..."
sleep 15

log_info "=== 运行状态 ==="
echo "--- unshare 日志 (最后 30 行) ---"
tail -30 "$LOG_DIR/unshare.log" 2>/dev/null

echo ""
echo "--- gost 日志 (最后 15 行) ---"
tail -15 "$LOG_DIR/gost-tproxy.log" 2>/dev/null

echo ""
echo "--- fd-bridge 日志 ---"
cat "$LOG_DIR/fd_bridge.log" 2>/dev/null

echo ""
log_info "===== TProxy v4 启动完成 ====="
echo ""
echo "架构: EasyTier(ns) → iptables REDIRECT → gost(redir) → SOCKS5 → fd-bridge → HTTP CONNECT → 18080 → peer"
echo ""
echo "对比原方案:"
echo "  原: easytier → gost(bridge,多端口) → HTTP代理 → peer"
echo "  新: easytier(ns) → iptables REDIRECT → gost(redir) → SOCKS5 bridge → 18080 → peer"
echo "  优势: 新增 peer 无需修改 gost 配置，流量劫持对应用透明"
echo ""
echo "日志: tail -f $LOG_DIR/{unshare,gost-tproxy,fd_bridge}.log"
echo "停止: bash $0 stop"
