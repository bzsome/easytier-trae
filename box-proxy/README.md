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
3. 设置 `ALL_PROXY=socks5://127.0.0.1:28080`
4. 配置 SSH config（虚拟网段直连 EasyTier `:10888`，绕过 router）

### 使用示例

激活后无需任何前缀：

```bash
curl http://10.101.5.239:80          # 自动走虚拟网段
ssh root@10.101.5.239                # 自动走虚拟网段
curl https://www.baidu.com           # 自动走公网
git clone https://github.com/...     # 自动走公网
python3 your_script.py               # socket 自动路由
nc -zv 10.101.5.239 22               # 自动走虚拟网段
```

### 网络测试

```bash
bash box-proxy/test.sh
```

检测内容：
- **公网**：baidu.com、qq.com
- **虚拟网段**：10.101.5.239:22 和 :80

### 停止 router

```bash
python3 box-proxy/router.py --stop
```

### 取消代理

```bash
unset LD_PRELOAD ALL_PROXY HTTP_PROXY HTTPS_PROXY
```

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
    └── SSH
          └── ~/.ssh/config ProxyCommand → EasyTier(:10888)（绕过 router）

router(:28080) 内部决策：
    目标 10.101.x.x  → 连接 EasyTier SOCKS5(:10888)
    目标 公网         → 连接 沙箱 HTTP(:18080)（CONNECT 隧道）
    目标 127.x.x.x    → 直连
```

## 注意事项

- SSH 通过 `~/.ssh/config` 中的 `ProxyCommand` 直连 EasyTier(:10888)，绕过 router 和 proxychains（避免循环）
- router 是 Python asyncio 实现，单进程处理所有连接
- 沙箱 overlay 重启后 router 会丢失，需要重新 `source ./box-proxy/activate.sh`
