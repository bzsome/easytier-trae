#!/bin/bash
# 停止所有服务
# 停止顺序：test-api → easytier → peer-bridge
set -e
cd "$(dirname "$0")"

echo "===== 停止 test-api ====="
bash test-api/stop.sh
echo ""

echo "===== 停止 easytier ====="
bash easytier/stop.sh
echo ""

echo "===== 停止 peer-bridge ====="
bash peer-bridge/stop.sh
echo ""

echo "===== 所有服务已停止 ====="
