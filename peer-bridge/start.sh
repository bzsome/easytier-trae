#!/bin/bash
# 启动 gost 桥接器
set -e
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$SCRIPT_DIR"

GOST_VERSION="v3.2.6"
GOST_URL="https://github.com/go-gost/gost/releases/download/${GOST_VERSION}/gost_3.2.6_linux_amd64.tar.gz"
GOST_BIN="$PROJECT_DIR/bin/gost"

# 检查 gost 二进制，不存在则自动下载
if [ ! -x "$GOST_BIN" ]; then
    echo "未找到 gost 二进制，正在下载 ${GOST_VERSION}..."
    https_proxy=http://127.0.0.1:18080 http_proxy=http://127.0.0.1:18080 \
      curl -L --progress-bar -o /tmp/gost.tar.gz "$GOST_URL"
    tar xzf /tmp/gost.tar.gz -C /tmp gost
    mv /tmp/gost "$GOST_BIN"
    chmod +x "$GOST_BIN"
    rm -f /tmp/gost.tar.gz
    echo "gost ${GOST_VERSION} 下载完成"
fi

if [ ! -f gost.yaml ]; then
    echo "错误：未找到 gost.yaml 配置文件"
    echo "  请复制 gost.example.yaml 为 gost.yaml 并修改"
    exit 1
fi

if [ -f gost.pid ] && kill -0 "$(cat gost.pid)" 2>/dev/null; then
    echo "gost 已在运行，pid=$(cat gost.pid)"
    exit 1
fi

mkdir -p logs
nohup "$GOST_BIN" -C gost.yaml > logs/gost.log 2>&1 &
echo $! > gost.pid
echo "gost 已启动"
echo "  pid: $(cat gost.pid)"
echo "  配置: $(pwd)/gost.yaml"
echo "  日志: $(pwd)/logs/gost.log"
echo "  管理 API: http://localhost:2280/api"
echo "  桥接端口: 11001-11008"
echo ""
echo "查看日志：tail -f logs/gost.log"
echo "停止：bash stop.sh"
