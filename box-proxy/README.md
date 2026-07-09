# box-proxy

代理模块，提供统一入口 `:28080`，使用 gost-router 根据目标地址自动路由到虚拟网段或公网。

## 文件

```
box-proxy/
├── gost-router.yaml   # gost 智能路由配置（节点匹配规则）
├── activate.sh         # 代理激活脚本（启动 gost-router + 配置环境）
├── test.sh             # 网络连通性测试（国内 + 虚拟网络）
└── README.md
```

## 智能路由

`gost-router(:28080)` 接收所有 SOCKS5 连接请求，通过 gost 多节点链根据目标地址自动选择上游：

| 目标 | 路由 | 上游 | 决策过程 |
|------|------|------|---------|
| `10.101.0.0/16` | gost-router(:28080) → EasyTier(:10888) | EasyTier 虚拟网络 | node-0 匹配，直接转发 |
| 公网域名/IP | gost-router(:28080) → 沙箱 HTTP(:18080) | 沙箱 HTTP 代理 | node-0 跳过，node-1 接受 |
| `127.0.0.0/8`, `::1` | 直连 | 本地 | 所有 node 都跳过，gost 直连 |

### 路由原理

请求依次经过 chain 中的每个 node，第一个接受该请求的 node 处理连接：

```
gost-router(:28080) ← SOCKS5 入口
  │
  ├── node-0 easytier（白名单：仅 10.101.0.0/16）
  │   └── 匹配 → 转发到 EasyTier SOCKS5(:10888)
  │   └── 不匹配 → 跳过，尝试下一个 node
  │
  ├── node-1 http-proxy（黑名单：排除虚拟网段和本地）
  │   └── 匹配（不在黑名单）→ 转发到沙箱代理(:18080)
  │   └── 匹配（在黑名单）→ 跳过
  │
  └── 所有 node 都跳过 → gost 直接连接目标（仅本地地址命中）
```

## 使用

### 激活代理

```bash
source ./box-proxy/activate.sh
```

激活后自动完成：
1. 启动 `gost-router`（如果未运行），监听 `:28080`
2. 配置 `proxychains` 只走 `gost-router(:28080)`
3. 设置 `ALL_PROXY=socks5h://127.0.0.1:28080`
4. 配置 `~/.ssh/config`（虚拟网段 SSH 直连 EasyTier）
5. 配置 `git` 全局代理

激活后无需任何前缀即可使用：

```bash
curl http://10.101.5.239:80          # 自动走虚拟网段
curl https://www.baidu.com           # 自动走公网
wget https://example.com             # 自动走公网
python3 your_script.py               # socket 自动路由
ssh root@10.101.5.239                # 自动走虚拟网段（SSH config）
```

### 网络测试

```bash
bash box-proxy/test.sh
```

检测内容：
- **公网**：baidu.com、qq.com（通过 HTTP 代理 :18080）
- **虚拟网段**：10.101.5.239:22、10.101.5.239:80（通过 EasyTier SOCKS5 :10888）

### 停止 gost-router

```bash
kill $(cat box-proxy/gost-router.pid)
```

或一键停止所有服务：

```bash
bash stop.sh
```

### 取消代理

```bash
unset LD_PRELOAD ALL_PROXY HTTP_PROXY HTTPS_PROXY http_proxy https_proxy
```

## 各程序如何使用 gost-router

### curl / wget（HTTP 客户端）

通过 `ALL_PROXY` 环境变量自动路由，激活后无需额外配置：

```bash
# 虚拟网段（自动走 EasyTier）
curl http://10.101.5.239:80

# 公网（自动走沙箱代理）
curl https://www.baidu.com
wget https://example.com
```

### git

git 代理由 `activate.sh` 自动配置（`git config --global`），也可手动设置：

```bash
git config --global http.proxy "socks5h://127.0.0.1:28080"
git config --global https.proxy "socks5h://127.0.0.1:28080"
```

### nc / python / 其他程序（通用 TCP 程序）

通过 `LD_PRELOAD=libproxychains.so.4` 透明代理，激活后无需额外配置：

```bash
# Python socket 程序自动路由
python3 your_script.py
```

> 注意：`nc` 在 `--no-tun` 模式下无代理直连不可用，请使用 curl 通过代理链路测试连通性。

### SSH（虚拟网段）

SSH 由 `activate.sh` 自动配置 `~/.ssh/config`，直连 EasyTier SOCKS5(:10888)，绕过 gost-router 避免 proxychains 循环。

也可手动配置：

```bash
mkdir -p ~/.ssh && chmod 700 ~/.ssh
cat >> ~/.ssh/config <<'EOF'

# === EasyTier Auto-Config ===
Host 10.101.*
    ProxyCommand env -u LD_PRELOAD nc -X 5 -x 127.0.0.1:10888 %h %p
    StrictHostKeyChecking no
    UserKnownHostsFile /dev/null
    ServerAliveInterval 30
    ServerAliveCountMax 3
# === End EasyTier Config ===
EOF
chmod 600 ~/.ssh/config
```

配置后直接使用：

```bash
ssh root@10.101.5.239
```

### SSH（公网出站）

连接公网 SSH 服务器时，通过沙箱 HTTP 代理的 CONNECT 隧道出站：

```bash
ssh -o ProxyCommand="nc -X connect -x 127.0.0.1:18080 %h %p" user@host
```

> 这条命令直连沙箱代理(:18080)，不经过 gost-router。

## 原理

```
用户命令
    |
    ├── curl/git/wget
    |     └── ALL_PROXY → gost-router(:28080) → 智能路由
    |
    ├── nc/python/其他程序
    |     └── LD_PRELOAD(proxychains) → gost-router(:28080) → 智能路由
    |
    ├── SSH → 虚拟网段
    |     └── ~/.ssh/config ProxyCommand → EasyTier(:10888)（自动配置，绕过 gost-router）
    |
    └── SSH → 公网
          └── ProxyCommand nc → 沙箱 HTTP(:18080)（手动指定，不经过 gost-router）

gost-router(:28080) 内部决策（多节点链）：
    目标 10.101.x.x  → node-0 匹配 → 连接 EasyTier SOCKS5(:10888)
    目标 公网         → node-0 跳过，node-1 匹配 → 连接 沙箱 HTTP(:18080)（CONNECT 隧道）
    目标 127.x.x.x    → 所有 node 跳过 → 直连
```

## 注意事项

- gost-router 是 gost v3 多节点链功能，纯配置零代码，比 Python 实现更稳定高效
- 沙箱 overlay 重启后 gost-router 会丢失，需要重新 `source ./box-proxy/activate.sh`
- SSH 和 Git 配置由 `activate.sh` 自动完成，无需手动操作
