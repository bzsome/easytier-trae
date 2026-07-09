#!/bin/bash
# 停止所有核心服务
# 停止顺序：gost-router → easytier → peer-bridge
set -e
cd "$(dirname "$0")"

GOST_ROUTER_PID_FILE="./box-proxy/gost-router.pid"

# ====== 停止 gost-router ======
if [ -f "$GOST_ROUTER_PID_FILE" ]; then
    PID=$(cat "$GOST_ROUTER_PID_FILE" 2>/dev/null)
    if kill -0 "$PID" 2>/dev/null; then
        echo "===== 停止 gost-router (pid: $PID) ====="
        kill "$PID" 2>/dev/null
        sleep 1
    fi
    rm -f "$GOST_ROUTER_PID_FILE"
fi

# ====== 停止 easytier ======
echo "===== 停止 easytier ====="
bash easytier/stop.sh
echo ""

# ====== 停止 peer-bridge ======
echo "===== 停止 peer-bridge ====="
bash peer-bridge/stop.sh
echo ""

echo "===== 所有核心服务已停止 ====="
