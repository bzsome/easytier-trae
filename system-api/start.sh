#!/bin/bash
# 启动 system-api 服务
set -e
cd "$(dirname "$0")"

# 检查是否已在运行
if [ -f system-api.pid ] && kill -0 "$(cat system-api.pid)" 2>/dev/null; then
    echo "system-api 已在运行，pid=$(cat system-api.pid)"
    exit 1
fi

# 编译（如果需要）
if [ ! -x ./system-api ] || [ main.go -nt ./system-api ] || [ system_info.go -nt ./system-api ]; then
    echo "编译 system-api..."
    go build -o system-api .
fi

mkdir -p logs
nohup ./system-api > logs/system-api.log 2>&1 &
echo $! > system-api.pid
echo "system-api 已启动"
echo "  pid: $(cat system-api.pid)"
echo "  地址: http://localhost:8080"
echo "  日志: $(pwd)/logs/system-api.log"
echo ""
echo "接口："
echo "  http://localhost:8080/health"
echo "  http://localhost:8080/system"
echo "  http://localhost:8080/echo"
echo ""
echo "查看日志：tail -f logs/system-api.log"
echo "停止：bash stop.sh"
