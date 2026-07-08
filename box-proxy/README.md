# box-proxy

代理模块，提供统一入口 `:28080`，根据目标地址自动路由到虚拟网段或公网。

## 文件

```
box-proxy/
├── router.py         # SOCKS5 智能路由代理（监听 :28080）
├── activate.sh       # 代理激活脚本（启动 router + 配置环境）
├── test.sh           # 网络连通性测试（国内 + 虚拟网络）
└── README.md
```

## 智能路由

`router(:28080)` 接收所有 SOCKS5 连接请求，根据目标地址自动选择上游：

| 目标 | 路由 | 上游 |
|------|------|------|
| `10.101.0.0/16` | router(:28080) → EasyTier(:10888) | EasyTier 虚拟网络 |
| 公网域名/IP | router(:28080) → 沙箱 HTTP(:18080) | 沙箱 HTTP 代理 |
| `127.0.0.0/8`, `::1` | router → 直连 | 本地 |

## 使用

### 激活代理

```bash
source ./box-proxy/activate.sh
```

激活后自动完成：
1. 启动 `router.py`（如果未运行），监听 `:28080`
2. 配置 `proxychains` 只走 `router(:28080)`
3. 设置 `ALL_PROXY=socks5h://127.0.0.1:28080`

激活后无需任何前缀即可使用 curl/wget 等工具：

```bash
curl http://10.101.5.239:80          # 自动走虚拟网段
curl https://www.baidu.com           # 自动走公网
wget https://example.com             # 自动走公网
python3 your_script.py               # socket 自动路由
```

> git 需要单独配置代理，参见下方 "各程序如何使用 router → git" 章节。

### 网络测试

```bash
bash box-proxy/test.sh
```

检测内容：
- **公网**：baidu.com、qq.com（通过 HTTP 代理 :18080）
- **虚拟网段**：10.101.5.239:80（通过 EasyTier SOCKS5 :10888 和 router :28080）

### 停止 router

```bash
python3 box-proxy/router.py --stop
```

### 取消代理

```bash
unset LD_PRELOAD ALL_PROXY HTTP_PROXY HTTPS_PROXY http_proxy https_proxy
```

## 各程序如何使用 router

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

git 有自己的代理配置，不读取 `ALL_PROXY` 环境变量，需要手动设置（只需配置一次）：

```bash
git config --global http.proxy "socks5h://127.0.0.1:28080"
git config --global https.proxy "socks5h://127.0.0.1:28080"
```

配置后直接使用：

```bash
git clone https://github.com/user/repo.git
```

### nc / python / 其他程序（通用 TCP 程序）

通过 `LD_PRELOAD=libproxychains.so.4` 透明代理，激活后无需额外配置：

```bash
# Python socket 程序自动路由
python3 your_script.py
```

> 注意：`nc` 在 `--no-tun` 模式下无代理直连不可用，请使用 curl 通过代理链路测试连通性。

### SSH（虚拟网段）

SSH 需要手动配置 `~/.ssh/config`，**绕过 router 直连 EasyTier SOCKS5(:10888)**，避免 proxychains 循环。

> 为什么要绕过 router？SSH 自身会处理 DNS 和连接，通过 LD_PRELOAD(proxychains) 会导致双重代理循环。

配置方法：将以下内容追加到 `~/.ssh/config`（只需配置一次）：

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

> 这条命令直连沙箱代理(:18080)，不经过 router，因为 SSH 不走 SOCKS5 环境变量。

## 原理

```
用户命令
    |
    ├── curl/git/wget
    |     └── ALL_PROXY → router(:28080) → 智能路由
    |
    ├── nc/python/其他程序
    |     └── LD_PRELOAD(proxychains) → router(:28080) → 智能路由
    |
    ├── SSH → 虚拟网段
    |     └── ~/.ssh/config ProxyCommand → EasyTier(:10888)（手动配置，绕过 router）
    |
    └── SSH → 公网
          └── ProxyCommand nc → 沙箱 HTTP(:18080)（手动指定，不经过 router）

router(:28080) 内部决策：
    目标 10.101.x.x  → 连接 EasyTier SOCKS5(:10888)
    目标 公网         → 连接 沙箱 HTTP(:18080)（CONNECT 隧道）
    目标 127.x.x.x    → 直连
```

## 注意事项

- router 是 Python asyncio 实现，单进程处理所有连接
- 沙箱 overlay 重启后 router 会丢失，需要重新 `source ./box-proxy/activate.sh`
- SSH 和 Git 配置为一次性手动操作，不属于 activate.sh 自动流程
