#!/bin/bash
# 安装并配置 SSH 服务
# 用法：bash other/sshd/setup-sshd.sh [密码]
# 示例：bash other/sshd/setup-sshd.sh 123456
set -e

PASSWORD="${1:-}"

echo "===== 安装 openssh-server ====="
apt-get update -qq && apt-get install -y openssh-server

echo "===== 配置 root 登录 ====="
sed -i 's/^#PermitRootLogin.*/PermitRootLogin yes/' /etc/ssh/sshd_config
sed -i 's/^PermitRootLogin.*/PermitRootLogin yes/' /etc/ssh/sshd_config

echo "===== 启动 sshd ====="
mkdir -p /run/sshd
if ! pgrep -x sshd > /dev/null 2>&1; then
    /usr/sbin/sshd
    echo "sshd 已启动"
else
    echo "sshd 已在运行"
fi

if [ -n "$PASSWORD" ]; then
    echo "===== 设置 root 密码 ====="
    echo "root:$PASSWORD" | chpasswd
    echo "root 密码已设置"
fi

echo ""
echo "===== SSH 服务状态 ====="
pgrep -af sshd
ss -tlnp | grep :22
echo ""
echo "完成！连接方式：ssh root@localhost"
[ -n "$PASSWORD" ] && echo "密码：$PASSWORD"
