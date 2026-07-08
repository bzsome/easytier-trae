#!/bin/bash
# 启动所有服务
# 启动顺序：SSH → peer-bridge → easytier → system-api
set -e
cd "$(dirname "$0")"

echo "===== 1/4 配置 SSH 服务 ====="
if pgrep -x sshd > /dev/null 2>&1; then
    echo "sshd 已在运行"
else
    bash docs/setup-ssh.sh 1234
fi
echo ""

echo "===== 2/4 启动 peer-bridge（gost 桥接器）====="
bash peer-bridge/start.sh
echo ""

echo "===== 3/4 启动 easytier ====="
bash easytier/start.sh
echo ""

echo "===== 4/4 启动 system-api ====="
bash system-api/start.sh 2>/dev/null || echo "system-api 编译失败（缺少 Go），跳过"
echo ""

echo "===== 5/5 激活全局 SOCKS5 代理 ====="
source ./activate-proxy.sh
echo ""

echo "===== 所有服务已启动 ====="
echo ""
echo "验证："
echo "  SSH 本地：   ssh root@localhost（密码：1234）"
echo "  SSH 虚拟网： ssh root@10.101.5.239（自动走 SOCKS5 代理）"
echo "  桥接器状态： curl http://localhost:18082/api/config"
echo "  EasyTier：   easytier/easytier-linux-x86_64/easytier-cli peer"
echo "  SOCKS5：     curl -I http://10.101.5.239:9090"
echo ""
echo "全局代理说明："
echo "  当前 shell 已激活全局 SOCKS5 代理，以下命令无需前缀直接访问虚拟网络："
echo "    - ssh root@10.101.5.239"
echo "    - curl http://10.101.5.xxx:port"
echo "    - nc -zv 10.101.5.xxx port"
echo "    - Python urllib/requests"
echo "    - git clone / npm install / pip install 等"
echo ""
echo "新终端需要执行：source /workspace/easytier-trae/activate-proxy.sh"
echo ""
echo "停止所有服务：bash stop.sh"
