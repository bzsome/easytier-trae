# easytier

EasyTier 虚拟组网客户端，在 Trae 云沙箱中通过 gost 桥接器接入 `bzchao` 网络。

## 文件

```
easytier/
├── easytier-linux-x86_64/      # EasyTier v2.6.4 二进制
│   └── easytier-core           # 核心运行文件（入库）
├── config-bridge.toml          # EasyTier 配置（含 peer 列表）
├── start.sh                    # 启动脚本（自动检查/下载二进制）
├── stop.sh                     # 停止脚本
├── logs/                       # 日志目录（gitignore）
│   └── easytier.log
└── README.md
```

## 使用

### 前置条件

先启动 [peer-bridge](../peer-bridge/) 桥接器（gost），否则 easytier 无法连接到远程 peer：

```bash
bash ../peer-bridge/start.sh
```

确认 gost 日志显示 7 个 bridge service 已就绪：
```
listening on [::]:11001  bridge-11001-aliyun-gz
listening on [::]:11002  bridge-11002-sbgov
...
listening on [::]:11008  bridge-11008-bzchao-ws
```

### 启动 easytier

```bash
bash easytier/start.sh
```

脚本优先使用目录下的 `config-bridge.toml` 配置文件启动，二进制缺失时会自动下载。

#### 启动参数（已内置在 start.sh 中）

| 参数 | 值 | 说明 |
|------|---|------|
| `--config-file` | `config-bridge.toml` | 指定配置文件（含网络名、密码、peer 列表） |
| `--no-tun` | `true` | 沙箱无 `/dev/net/tun`，必须禁用 TUN 设备 |
| `--socks5` | `10888` | 启动 SOCKS5 代理，供 `--no-tun` 模式下 TCP 工具使用 |
| `--console-log-level` | `info` | 日志级别 |

#### 镜像下载（避免 GitHub 直连失败）

脚本内置了 **5 个 GitHub 加速镜像**，按优先级依次尝试：

| 优先级 | 镜像 | 说明 |
|--------|------|------|
| 1 | `v6.gh-proxy.org` | IPv6 环境首选 |
| 2 | `hk.gh-proxy.org` | 香港节点 |
| 3 | `cdn.gh-proxy.org` | CDN 加速 |
| 4 | `edgeone.gh-proxy.org` | EdgeOne 加速 |
| 5 | `ghfast.top` | ghfast 镜像 |

全部镜像失败才回退到 GitHub 直连（走 127.0.0.1:18080 代理）。

参考：[EasyTier 官方下载页](https://easytier.cn/guide/download.html) 提供了以上镜像地址。

#### 手动下载（当所有镜像都不可用时）

```bash
# 手动下载 v2.6.4
curl -L -o easytier-linux-x86_64-v2.6.4.zip \
  https://github.com/EasyTier/EasyTier/releases/download/v2.6.4/easytier-linux-x86_64-v2.6.4.zip

# 解压到正确位置
unzip easytier-linux-x86_64-v2.6.4.zip
cp easytier-linux-x86_64/easytier-core ./easytier-linux-x86_64/
cp easytier-linux-x86_64/easytier-cli ./easytier-linux-x86_64/
chmod +x ./easytier-linux-x86_64/easytier-core ./easytier-linux-x86_64/easytier-cli
```

### 验证

```bash
# 查看 peer 列表
./easytier-linux-x86_64/easytier-cli peer

# 查看路由
./easytier-linux-x86_64/easytier-cli route

# 查看本节点信息
./easytier-linux-x86_64/easytier-cli node

# TCP 连通性测试（通过 SOCKS5 代理，--no-tun 模式下无代理直连不可用）
curl --proxy socks5h://127.0.0.1:10888 http://10.101.5.239:80
```

### 配置说明

`config-bridge.toml` 中的 peer uri 指向 `0.0.0.0:110xx`，即本地 gost 监听端口：

```toml
[[peer]]
uri = "tcp://0.0.0.0:11001"   # 通过 gost 桥接到远程 peer
```

#### peer url 写法对比

| peer url 写法 | 是否可移植 | 是否稳定 | 说明 |
|--------------|-----------|---------|------|
| `tcp://127.0.0.1:110XX` | ✅ 通用 | ⚠️ 不稳定 | 依赖内核对「非 loopback 源连 127.0.0.1」的处理，部分系统会被 rp_filter 丢弃 |
| `tcp://10.69.2.157:110XX` (eth0 IP) | ❌ 绑死机器 | ✅ 稳定 | 换机器/IP 就失效 |
| **`tcp://0.0.0.0:110XX`** | ✅ **通用** | ✅ **稳定** | 内核自动选合适本机地址回环，**推荐** |

`0.0.0.0` 表示「任意本机地址」。当 easytier 连接 `0.0.0.0:110XX` 时，内核识别目标是本机，自动走 loopback 回环，无论源地址是 eth0 IP 还是 127.0.0.1。配置完全不依赖任何具体 IP，复制到任何机器都能用。

## 成功标志

连接成功的标志（基于 2026-06-30 实际验证）：

1. **gost 日志** 显示 6 个桥接 service 已就绪并接受连接：
   ```
   service bridge-11001-aliyun-gz: listening on :11001
   service bridge-11002-sbgov:      listening on :11002
   service bridge-11003-sbgov2:     listening on :11003
   service bridge-11004-scpsl:      listening on :11004
   service bridge-11005-225284:     listening on :11005
   service bridge-11008-bzchao-ws:  listening on :11008
   ```

2. **easytier-cli peer** 显示公共服务器 P2P 直连（4 TCP + 1 WS）

3. **easytier-cli node** 显示虚拟 IP（DHCP 自动分配）

4. **easytier-cli route** 显示 8+ 个客户端节点通过中继可达（10.101.5.x 网段）

## 已知限制

### P2P 打洞失效
因流量经 HTTP 代理中转，对方看到的是代理 IP，无法与其他客户端 P2P 直连。只能通过公共服务器中转通信。

### UDP peer 不支持
HTTP CONNECT 只支持 TCP，沙箱 UDP 出站也被完全封锁。UDP peer 会持续报错但不影响 TCP/WS peer。

### 无 TUN 设备
`--no-tun true` 模式下无 TUN 网卡，ICMP ping 和无代理直连均不可用。请通过 SOCKS5 代理（:10888）或 router（:28080）使用 TCP 工具（curl）测试连通性。

### 虚拟 IP 需唯一
不同电脑用不同的 `ipv4` 值，避免冲突。开启 DHCP 时由网络自动分配，无需手动指定。

### 进程可能被清理
沙箱会话结束或长时间运行，后台进程可能被杀。重要场景需用前台 `long_running` 模式或守护进程。

## 故障排查

### 桥接器未收到连接（accepted=0）

**原因**：gost 未监听对应端口，或本地端口被占用。

**解决**：
```bash
# 确认 gost 进程在运行
curl http://localhost:2280/api/config
# 确认端口未被占用
ss -tlnp | grep 11001
```

### 隧道建立后立即关闭

**原因**：远程 peer 不可达或拒绝连接。

**排查**：
```bash
# 手动测试代理能否建立到远程的隧道
printf "CONNECT 39.108.52.138:11010 HTTP/1.1\r\nHost: 39.108.52.138:11010\r\n\r\n" | nc 127.0.0.1 18080
# 应返回 HTTP/1.1 200 OK
```

### easytier 连接超时

**原因**：可能旧进程未清理，端口被占用。

**解决**：
```bash
pkill -9 -f easytier-core; bash ../peer-bridge/stop.sh; sleep 2
# 确认无残留
pgrep -af "easytier|gost"
```

### 虚拟 IP 冲突

**现象**：`easytier-cli node` 显示的 Virtual IP 不是预期的值。

**原因**：该 IP 已被网络中其他节点占用。

**解决**：修改 `config-bridge.toml` 中的 `ipv4` 为未占用的 IP，或开启 DHCP 自动分配。
