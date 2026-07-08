# box-proxy

代理模块，提供双通道网络访问：虚拟网段走 EasyTier，公网走沙箱 HTTP 代理。

## 文件

```
box-proxy/
├── activate.sh       # 代理激活脚本（双通道：虚拟网段 + 公网）
├── test.sh           # 网络连通性测试（2 个国内站点 + 虚拟网络）
└── README.md
```

## 代理分类

| 类别 | 目标 | 代理方式 | 端口 | 说明 |
|------|------|----------|------|------|
| **虚拟网段** | 10.101.0.0/16 | EasyTier SOCKS5 | :10888 | EasyTier 虚拟组网 |
| **公网** | 其他所有 | 沙箱 HTTP 代理 | :18080 | 支持 CONNECT 隧道 |
| **本地** | localhost/127.0.0.1 | 直连 | - | no_proxy 排除 |

## 使用

### 激活代理

```bash
source ./box-proxy/activate.sh
```

激活后自动配置双通道：
- `LD_PRELOAD` → proxychains → EasyTier SOCKS5（虚拟网段）
- `ALL_PROXY` / `http_proxy` / `https_proxy` → 沙箱 HTTP 代理（公网）
- `no_proxy` → 排除本地和虚拟网段（虚拟网段由 LD_PRELOAD 处理）

### 网络测试

```bash
bash box-proxy/test.sh
```

检测内容：
- **公网**：baidu.com、qq.com（通过 HTTP 代理 :18080）
- **虚拟网段**：10.101.5.239:22 和 :80（通过 EasyTier SOCKS5 :10888）

### 取消代理

```bash
unset LD_PRELOAD ALL_PROXY http_proxy https_proxy
```

## 原理

```
程序发起连接
    |
    ├── 虚拟网段 (10.101.x.x)
    |     |
    |     ├── SSH → ~/.ssh/config ProxyCommand → nc → EasyTier SOCKS5(:10888)
    |     └── nc/curl/python → LD_PRELOAD(proxychains) → EasyTier SOCKS5(:10888)
    |
    ├── 公网 (baidu.com, github.com, ...)
    |     |
    |     └── curl/git/python → ALL_PROXY → 沙箱 HTTP 代理(:18080)
    |
    └── 本地 (localhost, 127.0.0.1)
          |
          └── no_proxy → 直连
```

## 注意事项

- SSH 连接虚拟网段时，自动通过 `~/.ssh/config` 中的 `ProxyCommand` 直连 EasyTier（绕过 LD_PRELOAD，避免循环）
- 公网访问使用 `ALL_PROXY` 环境变量，curl/wget/git 等工具原生支持
- 部分 HTTP 代理不支持 `CONNECT` 到非标准端口，如遇问题可直接用 SOCKS5 显式代理
