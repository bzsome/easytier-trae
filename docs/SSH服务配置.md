# Trae 云沙箱 SSH 服务配置

沙箱默认未安装 SSH 服务端，需手动安装和配置。

## 安装

使用脚本一键安装（推荐）：

```bash
bash docs/setup-ssh.sh
```

或手动执行：

```bash
apt-get update && apt-get install -y openssh-server
sed -i 's/^#PermitRootLogin.*/PermitRootLogin yes/' /etc/ssh/sshd_config
sed -i 's/^PermitRootLogin.*/PermitRootLogin yes/' /etc/ssh/sshd_config
mkdir -p /run/sshd
/usr/sbin/sshd
```

## 配置说明

| 配置项 | 值 | 说明 |
|--------|------|------|
| PermitRootLogin | yes | 允许 root 登录 |
| 监听端口 | 22（默认） | 可按需修改 |
| 密码认证 | 默认开启 | 通过 `chpasswd` 设置密码 |

## 修改密码

```bash
echo "root:新密码" | chpasswd
```

## 注意事项

- **入站限制**：沙箱外部无法直接访问沙箱 IP，SSH 仅限沙箱内部或 IDE 终端使用
- **出站 SSH**：可通过 HTTP 代理连接外部 SSH 服务器：
  ```bash
  ssh -o ProxyCommand="nc -X connect -x 127.0.0.1:18080 %h %p" user@host
  ```
- **容器重启**：overlay 文件系统重启后丢失，SSH 服务需重新安装和启动
