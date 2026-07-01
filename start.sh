#!/bin/bash
# 启动所有子模块
# 启动顺序：peer-bridge → easytier → system-api
set -e
cd "$(dirname "$0")"

echo "===== 1/3 启动 peer-bridge（gost 桥接器）====="
bash peer-bridge/start.sh
echo ""

echo "===== 2/3 启动 easytier ====="
bash easytier/start.sh
echo ""

echo "===== 3/3 启动 system-api ====="
bash system-api/start.sh
echo ""

echo "===== 所有服务已启动 ====="
echo ""
echo "验证："
echo "  桥接器状态：curl http://localhost:18082/api/config"
echo "  EasyTier：  easytier/easytier-linux-x86_64/easytier-cli peer"
echo "  系统 API：  curl http://localhost:8080/health"
echo ""
echo "停止所有服务：bash stop.sh"
