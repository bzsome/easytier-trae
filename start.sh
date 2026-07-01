#!/bin/bash
# 启动所有服务
# 启动顺序：SSH → peer-bridge → easytier → system-api
set -e
cd "$(dirname "$0")"

echo "===== 1/4 配置 SSH 服务 ====="
if pgrep -x sshd > /dev/null 2>&1; then
    echo "sshd 已在运行"
else
    bash docs/setup-ssh.sh 123456
fi
echo ""

echo "===== 2/4 启动 peer-bridge（gost 桥接器）====="
bash peer-bridge/start.sh
echo ""

echo "===== 3/4 启动 easytier ====="
bash easytier/start.sh
echo ""

echo "===== 4/4 启动 system-api ====="
bash system-api/start.sh
echo ""

echo "===== 所有服务已启动 ====="
echo ""
echo "验证："
echo "  SSH：       ssh root@localhost（密码：123456）"
echo "  桥接器状态：curl http://localhost:18082/api/config"
echo "  EasyTier：  easytier/easytier-linux-x86_64/easytier-cli peer"
echo "  系统 API：  curl http://localhost:8080/health"
echo ""
echo "停止所有服务：bash stop.sh"
