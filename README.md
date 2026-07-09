# easytier-trae

在 Trae 云沙箱中通过 EasyTier 组网的方案。

## 架构

```
┌──────────────────────────────────────────────────────────────────┐
│                        Trae 云沙箱                               │
│                                                                  │
│  ┌──────────────┐  ┌──────────────┐  ┌─────────────────────┐    │
│  │ peer-bridge  │  │ easytier     │  │ box-proxy           │    │
│  │ (gost v3.2.6)│  │ (v2.6.4)     │  │ gost-router         │    │
│  │              │  │              │  │                     │    │
│  │ 11001-11008  │→→│ SOCKS5:10888 │  │ :28080              │    │
│  │ peer 桥接    │  │ 虚拟组网     │  │ 智能路由(多节点)      │    │
│  └──────┬───────┘  └──────┬───────┘  └──────────┬──────────┘    │
│         │                 │                      │               │
│         │                 │     ┌────────────────┘               │
│         │                 │     │ gost 多节点路由              │
│         │                 │  10.101.x.x → EasyTier(:10888)       │
│         │                 │  其他         → 沙箱代理(:18080)       │
│         │                 │  本地         → 直连                   │
└─────────┼─────────────────┼─────────────────────────────────────┘
          │                 │
          │    ┌────────────▼────────────┐
          └───▶│ 沙箱 HTTP 代理(:18080)   │
               │ (CONNECT 隧道)           │
               └────────────┬────────────┘
                            │
               ┌────────────▼────────────┐
               │ 远程 EasyTier peers     │
               │ (TCP/WS 公共服务器)      │
               └─────────────────────────┘
```

## 代理分类（统一入口 :28080）

激活代理后，所有程序通过 gost-router(`:28080`) 自动路由（gost 多节点链实现，零代码）：

| 类别 | 目标 | 路由 | 说明 |
|------|------|------|------|
| **虚拟网段** | 10.101.0.0/16 | gost-router(:28080) → EasyTier SOCKS5(:10888) | node-0 匹配，转发到 EasyTier |
| **公网** | 其他所有 | gost-router(:28080) → 沙箱 HTTP 代理(:18080) | node-0 跳过，node-1 接受 |
| **本地** | localhost / 127.0.0.1 | 直连 | 所有 node 都跳过，gost 直连 |
| **SSH** | 10.101.* | ssh config → EasyTier(:10888) | 绕过 gost-router，避免循环 |

## 子模块

| 模块 | 路径 | 说明 |
|------|------|------|
| **peer-bridge** | [peer-bridge/](./peer-bridge/) | 基于 gost v3.2.6 的端口桥接器，通过沙箱 HTTP 代理转发到远程 peer |
| **easytier** | [easytier/](./easytier/) | EasyTier v2.6.4 客户端，连接 `bzchao` 虚拟网络 |
| **box-proxy** | [box-proxy/](./box-proxy/) | 代理模块：gost-router 智能路由 + 激活 + 网络连通性测试 |

## 智能路由：gost-router

智能路由由 gost 的**多节点链**实现：请求依次经过 chain 中的每个 node，第一个接受该请求的 node 处理连接，其余 node 跳过。无需自定义代码。

配置文件：[box-proxy/gost-router.yaml](./box-proxy/gost-router.yaml)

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

## 网络环境

Trae 云沙箱网络限制：
- UDP 出站完全封锁
- TCP 直连非标准端口封锁
- 仅 HTTP 代理 `127.0.0.1:18080` 可出站（支持 CONNECT 隧道到任意 TCP 端口）
- 部分海外站点被代理策略限制（如 Google、httpbin.org）

因此 EasyTier 不能直连远程 peer，需要 peer-bridge 通过 HTTP 代理的 CONNECT 隧道中转。

## 启动与停止

```bash
# 一键启动（peer-bridge → easytier → gost-router → 阶段一验证 → 激活代理 → 阶段二验证）
bash start.sh

# 只启动，不验证
bash start.sh --no-test

# 一键停止（gost-router → easytier → peer-bridge）
bash stop.sh
```

也可单独启动/停止单个子模块：

```bash
bash peer-bridge/start.sh    # 启动桥接器
bash easytier/start.sh       # 启动 EasyTier
bash peer-bridge/stop.sh     # 停止桥接器
bash easytier/stop.sh        # 停止 EasyTier

# 启动/停止 gost-router
./bin/gost -C box-proxy/gost-router.yaml
kill $(cat box-proxy/gost-router.pid)
```

## 重要说明

EasyTier 使用 `--no-tun true` 模式（无 TUN 虚拟网卡），因此：
- **ICMP ping 和无代理直连均不可用**
- 请使用 **curl 通过 SOCKS5 代理或 gost-router** 测试连通性
- 本机虚拟 IP 由 DHCP 自动分配（通常为 `10.101.5.x`）

## 快速验证

验证分两个阶段，按顺序执行：

```
阶段一（无代理环境）           阶段二（透明代理环境）
  验证 gost/easytier 端口监听     验证 ALL_PROXY 自动路由
  验证 gost API 功能            验证 LD_PRELOAD 透明代理
  验证 EasyTier peer 列表        curl 无 --proxy 即可访问
  显式 --proxy 测试每段链路
          ↓
    source activate.sh（设置 LD_PRELOAD + ALL_PROXY）
```

### 方式一：一键启动（推荐）

```bash
bash start.sh
# 自动执行：启动 → 阶段一验证 → 激活代理 → 阶段二验证 → 输出汇总
```

### 方式二：独立验证脚本

不需要 `source activate.sh`，可在任何时候运行：

```bash
# 完整两层验证（阶段二仅当 ALL_PROXY 已设置时执行）
bash health-check.sh

# 只验证基础设施（不依赖代理环境）
bash health-check.sh --phase1

# 完整验证 + 生成 Markdown 报告
bash health-check.sh --report
```

### 方式三：手动验证（逐步排查）

```bash
# 1. 启动服务
bash start.sh --no-test

# 2. 阶段一：检查服务端口（无代理环境）
ss -tlnp | grep -E ':(2280|10888|28080)'

# 3. 阶段一：显式 --proxy 测试链路（不依赖 ALL_PROXY）
curl --proxy socks5h://127.0.0.1:10888 -s http://10.101.5.239              # EasyTier 直连虚拟网段
curl --proxy socks5h://127.0.0.1:28080 -s http://10.101.5.239              # gost-router 路由虚拟网段
curl --proxy http://127.0.0.1:18080 -s https://www.baidu.com -o /dev/null  # 沙箱代理公网

# 4. 激活代理
source ./box-proxy/activate.sh

# 5. 阶段二：无 --proxy 验证透明代理（ALL_PROXY 自动路由）
curl http://10.101.5.239:80           # 应自动走 gost-router → EasyTier
curl https://www.baidu.com             # 应自动走 gost-router → 沙箱代理
curl http://localhost:2280/api/config  # 应直连（不走代理）
ssh root@10.101.5.239                 # 应自动走 EasyTier（SSH config）

# 6. 其他常用命令
./easytier/easytier-linux-x86_64/easytier-cli peer   # peer 列表
bash ./box-proxy/test.sh                                 # 详细网络测试
```

## 依赖版本

| 组件 | 版本 |
|------|------|
| EasyTier | 2.6.4 |
| gost | 3.2.6 |

## 详细文档

- [网络环境分析](./docs/网络环境分析.md) — 网络限制、预装服务、开发影响
- [虚拟网络探索结果](./docs/虚拟网络探索结果.md) — EasyTier `bzchao` 网络节点详情、探索方法、测试记录
- [代理使用说明](./docs/代理使用说明.md) — SOCKS5 代理、端口转发、LD_PRELOAD 全局代理的使用方式
- [easytier README](./easytier/README.md) — 配置说明、成功标志、已知限制、故障排查
- [peer-bridge README](./peer-bridge/README.md) — gost 配置和使用说明
- [box-proxy README](./box-proxy/README.md) — 代理激活、各程序使用 gost-router 的方式、网络测试

## other 目录（可选功能）

非核心功能的脚本和文档，不影响主流程运行：

| 目录 | 说明 |
|------|------|
| [other/sshd/](./other/sshd/) | SSH 服务端安装配置脚本和说明文档 |
| [other/test-api/](./other/test-api/) | Go HTTP 测试服务（健康检查、系统信息），需要 Go 编译环境 |
