# system-api

端口访问测试服务，基于 Go 标准库实现的 HTTP API。

## 功能

提供以下接口用于测试端口可达性和采集系统信息：

| 接口 | 方法 | 说明 |
|------|------|------|
| `/` | GET | 返回服务信息 |
| `/health` | GET | 健康检查，返回状态和时间 |
| `/echo` | GET | 回显请求的 method/path/query/host |
| `/system` | GET | 返回 CPU/内存/磁盘/负载/主机等系统信息 |

## 文件

```
system-api/
├── main.go           # HTTP 服务主程序，监听 :8080
├── system_info.go    # 系统信息采集（CPU/内存/磁盘/负载/uptime）
├── go.mod
├── start.sh          # 启动脚本（自动编译 + 后台启动）
├── stop.sh           # 停止脚本
├── logs/             # 日志目录（gitignore）
│   └── system-api.log
└── README.md
```

## 使用

### 启动

```bash
bash start.sh
```

脚本会自动编译（源码有更新时重新编译）并后台启动，日志写入 `logs/system-api.log`。

### 停止

```bash
bash stop.sh
```

### 测试接口

```bash
# 健康检查
curl http://localhost:8080/health
# {"status":"ok","time":"2026-07-01T02:00:00Z"}

# 系统信息
curl http://localhost:8080/system
# {"timestamp":"...","hostname":"...","cpu":{...},"memory":{...},...}

# 回显请求
curl "http://localhost:8080/echo?foo=bar"
# {"method":"GET","path":"/echo","query":"foo=bar","host":"localhost:8080"}
```

## 实现说明

- 纯 Go 标准库实现，无第三方依赖
- 系统信息通过 `/proc/cpuinfo`、`/proc/stat`、`/proc/meminfo`、`/proc/loadavg`、`/proc/uptime` 和 `syscall.Statfs` 采集
- CPU 占用率通过两次采样 `/proc/stat` 计算
