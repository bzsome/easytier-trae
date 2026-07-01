# peer-bridge

基于 [gost v3](https://github.com/go-gost/gost) 的 EasyTier peer 桥接器。

用于在受限网络环境（如 Trae 云沙箱，仅允许通过 HTTP 代理出站）中桥接 EasyTier 的 TCP/WS peer。

## 原理

```
easytier-core ──> 0.0.0.0:110xx ──> gost ──> 沙箱 HTTP 代理(127.0.0.1:18080) ──> 远程 peer
                                   │
                                   └─ 通过 HTTP CONNECT 隧道转发
```

- gost 在本地监听端口（11001-11008）
- 所有出站流量先走沙箱 HTTP 代理的 CONNECT 隧道
- 到达远程 EasyTier peer（TCP 或 WS）

## 文件结构

```
peer-bridge/
├── gost                # gost v3.2.6 二进制（入库）
├── gost.yaml           # 实际配置（入库，含具体 peer 地址）
├── gost.example.yaml   # 配置模板（入库）
├── start.sh            # 启动脚本
├── stop.sh             # 停止脚本
├── logs/               # 日志目录（gitignore）
└── README.md
```

> `gost` 二进制和 `gost.yaml` 配置均已入库。如 gost 二进制缺失，`start.sh` 会自动从 GitHub 下载。

## 使用

### 启动

```bash
bash start.sh
```

输出示例：
```
gost 已启动
  pid: 12345
  配置: /workspace/peer-bridge/gost.yaml
  日志: /workspace/peer-bridge/logs/gost.log
  管理 API: http://localhost:18082/api
  桥接端口: 11001-11008
```

### 停止

```bash
bash stop.sh
```

### 查看日志

```bash
tail -f logs/gost.log
```

### 热重载配置

修改 `gost.yaml` 后，无需重启进程：

```bash
curl -X POST http://localhost:18082/api/config/reload
```

或发送 HUP 信号：

```bash
kill -HUP $(cat gost.pid)
```

## 管理 API

gost 内置 REST API（默认 `:18082`），可查询运行状态：

```bash
# 配置和运行状态（包含每个 service 的 state/events）
curl http://localhost:18082/api/config

# 热重载配置（修改 gost.yaml 后执行）
curl -X POST http://localhost:18082/api/config/reload
```

## 配置说明

`gost.yaml` 核心结构：

```yaml
chains:
- name: sandbox-proxy          # 转发链：走沙箱 HTTP 代理
  hops:
  - name: hop-0
    nodes:
    - name: proxy
      addr: 127.0.0.1:18080    # HTTP 代理地址
      connector:
        type: http             # HTTP CONNECT
      dialer:
        type: tcp

services:
- name: bridge-11001-example   # 桥接服务
  addr: :11001                 # 本地监听端口
  handler:
    type: tcp
    chain: sandbox-proxy       # 使用转发链
  listener:
    type: tcp
  forwarder:
    nodes:
    - name: peer-example
      addr: peer.example.com:11010  # 远程 peer

api:
  addr: :18082                 # 管理 API 端口
  pathPrefix: /api
```

### 添加新 peer

在 `services:` 下追加一个 service 块即可，无需改代码：

```yaml
- name: bridge-11009-new-peer
  addr: :11009
  handler:
    type: tcp
    chain: sandbox-proxy
  listener:
    type: tcp
  forwarder:
    nodes:
    - name: peer-new
      addr: new-peer.example.com:11010
```

然后 `kill -HUP $(cat gost.pid)` 热重载。

## 支持的 peer 协议

| 协议 | 支持 | 说明 |
|------|------|------|
| TCP  | ✅   | 直接 tcp 转发 |
| WS   | ✅   | WS 基于 TCP，透明转发字节流 |
| UDP  | ❌   | HTTP CONNECT 无法桥接 UDP，沙箱 UDP 出站也被封锁 |

## 与 EasyTier 配合

EasyTier 配置（`easytier/config-bridge.toml`）中的 peer uri 指向本地桥接端口：

```toml
[[peer]]
uri = "tcp://0.0.0.0:11001"   # 指向本地 gost 监听端口
```

使用 `0.0.0.0` 而非 `127.0.0.1`，避免源地址绑定问题，配置跨机器通用。

启动顺序：
1. `bash peer-bridge/start.sh`（先启动桥接器）
2. 启动 `easytier-core`（连接本地桥接端口）
