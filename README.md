# easytier-trae

在 Trae 云沙箱中通过 EasyTier 组网的完整方案，包含三个子模块。

## 架构

```
┌─────────────────────────────────────────────────────────────┐
│                    Trae 云沙箱                               │
│                                                             │
│  ┌──────────────┐    ┌─────────────┐    ┌───────────────┐  │
│  │ system-api   │    │ easytier    │    │ peer-bridge   │  │
│  │ (Go :8080)   │    │ (v2.6.4)    │    │ (gost v3.2.6) │  │
│  │              │    │             │    │               │  │
│  │ /health      │    │ 连接本地    │    │ 监听 11001-   │  │
│  │ /system      │───▶│ gost 端口   │───▶│ 11008,通过    │  │
│  │ /echo        │    │ 11001-11008 │    │ HTTP 代理转发 │  │
│  └──────────────┘    └─────────────┘    └───────┬───────┘  │
│                                                 │          │
└─────────────────────────────────────────────────┼──────────┘
                                                  │
                                    ┌─────────────▼─────────────┐
                                    │  沙箱 HTTP 代理            │
                                    │  127.0.0.1:18080          │
                                    │  (CONNECT 隧道)            │
                                    └─────────────┬─────────────┘
                                                  │
                                    ┌─────────────▼─────────────┐
                                    │  远程 EasyTier peers       │
                                    │  (TCP/WS 公共服务器)       │
                                    └───────────────────────────┘
```

## 子模块

| 模块 | 路径 | 说明 |
|------|------|------|
| **system-api** | [system-api/](./system-api/) | Go HTTP 服务（:8080），提供健康检查和系统信息接口 |
| **peer-bridge** | [peer-bridge/](./peer-bridge/) | 基于 gost v3.2.6 的端口桥接器，通过沙箱 HTTP 代理转发到远程 peer |
| **easytier** | [easytier/](./easytier/) | EasyTier v2.6.4 客户端，连接 `bzchao` 虚拟网络 |

## 网络环境

Trae 云沙箱网络限制：
- UDP 出站完全封锁
- TCP 直连非标准端口封锁
- 仅 HTTP 代理 `127.0.0.1:18080` 可出站（支持 CONNECT 隧道到任意 TCP 端口）
- 部分海外站点被代理策略限制（如 Google、httpbin.org）

因此 EasyTier 不能直连远程 peer，需要 peer-bridge 通过 HTTP 代理的 CONNECT 隧道中转。

## 启动与停止

```bash
# 一键启动（按顺序：peer-bridge → easytier → 激活全局代理 → 快速健康检查）
bash start.sh

# 一键停止
bash stop.sh
```

也可单独启动/停止单个子模块：

```bash
bash peer-bridge/start.sh    # 启动桥接器
bash easytier/start.sh       # 启动 EasyTier
bash system-api/start.sh     # 启动系统 API

bash peer-bridge/stop.sh     # 停止桥接器
bash easytier/stop.sh        # 停止 EasyTier
bash system-api/stop.sh      # 停止系统 API
```

## 重要说明

EasyTier 使用 `--no-tun true` 模式（无 TUN 虚拟网卡），因此：
- **ICMP ping 不可用**，虚拟网络 IP 之间无法互相 ping
- 请使用 **TCP 工具**（nc、curl、ssh）测试连通性
- 本机虚拟 IP 由 DHCP 自动分配（通常为 `10.101.5.x`）

## 快速验证

```bash
# 桥接器状态
curl http://localhost:18082/api/config

# EasyTier peer 列表
./easytier/easytier-linux-x86_64/easytier-cli peer

# 虚拟网络 TCP 连通性测试（替代 ping）
nc -zv -w 5 10.101.5.239 22

# 通过 SOCKS5 代理访问虚拟网络节点
curl --proxy socks5h://127.0.0.1:10888 http://10.101.5.239:80

# 系统 API
curl http://localhost:8080/health
curl http://localhost:8080/system
```

## 依赖版本

| 组件 | 版本 |
|------|------|
| EasyTier | 2.6.4 |
| gost | 3.2.6 |
| Go | 1.21+ |

## 详细文档

- [网络环境分析](./docs/网络环境分析.md) — 网络限制、预装服务、开发影响
- [SSH 服务配置](./docs/SSH服务配置.md) — SSH 安装、root 登录、密码设置
- [虚拟网络探索结果](./docs/虚拟网络探索结果.md) — EasyTier `bzchao` 网络节点详情、探索方法、测试记录
- [代理使用说明](./docs/代理使用说明.md) — SOCKS5 代理、端口转发、LD_PRELOAD 全局代理的使用方式
- [easytier README](./easytier/README.md) — 配置说明、成功标志、已知限制、故障排查
- [peer-bridge README](./peer-bridge/README.md) — gost 配置和使用说明
- [system-api README](./system-api/README.md) — API 接口说明
