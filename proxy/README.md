# proxy

EasyTier 全局代理模块，提供 LD_PRELOAD 透明代理和一键网络测试。

## 文件

```
proxy/
├── activate.sh       # 全局代理激活脚本（LD_PRELOAD + ssh config）
├── test.sh           # 网络连通性测试（国内站点 + Google + 虚拟网络）
└── README.md
```

## 使用

### 激活代理

```bash
source ./proxy/activate.sh
```

激活后，当前 shell 中所有程序（ssh/nc/curl/python 等）无需任何配置即可访问虚拟网络。

### 网络测试

```bash
bash proxy/test.sh
```

检测内容：
- **国内站点**：baidu.com、qq.com（通过沙箱 HTTP 代理）
- **国外站点**：google.com（通过 EasyTier SOCKS5 代理）
- **虚拟网络**：10.101.5.239（通过 EasyTier SOCKS5 代理）

### 取消代理

```bash
unset LD_PRELOAD
```

## 原理

```
用户命令
    |
    v
LD_PRELOAD (proxychains) --> SOCKS5(:10888) --> EasyTier --> 虚拟网络 (10.101.x.x)
                          |
                          └--> localnet 排除 --> 沙箱直连 (localhost, 127.0.0.1, ...)

SSH 命令
    |
    v
~/.ssh/config ProxyCommand --> nc --> SOCKS5(:10888) --> EasyTier --> 虚拟网络
```

SSH 通过 `~/.ssh/config` 中的 `ProxyCommand` 直连 EasyTier SOCKS5，同时通过 `env -u LD_PRELOAD` 排除 proxychains 劫持，避免循环依赖。
