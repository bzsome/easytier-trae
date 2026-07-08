#!/bin/bash
# 停止所有核心服务
# 停止顺序：easytier → peer-bridge
set -e
cd "$(dirname "$0")"

echo "===== 停止 easytier ====="
bash easytier/stop.sh
echo ""

echo "===== 停止 peer-bridge ====="
bash peer-bridge/stop.sh
echo ""

echo "===== 所有核心服务已停止 ====="
