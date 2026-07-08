#!/bin/bash
# 启动 test-api 服务
set -e
cd "$(dirname "$0")"

# 检查是否已在运行
if [ -f test-api.pid ] && kill -0 "$(cat test-api.pid)" 2>/dev/null; then
    echo "test-api 已在运行，pid=$(cat test-api.pid)"
    exit 1
fi

# 编译（如果需要）
if [ ! -x ./test-api ] || [ main.go -nt ./test-api ] || [ system_info.go -nt ./test-api ]; then
    echo "编译 test-api..."
    go build -o test-api .
fi

mkdir -p logs
nohup ./test-api > logs/test-api.log 2>&1 &
echo $! > test-api.pid
echo "test-api 已启动"
echo "  pid: $(cat test-api.pid)"
echo "  地址: http://localhost:8080"
echo "  日志: $(pwd)/logs/test-api.log"
echo ""
echo "接口："
echo "  http://localhost:8080/health"
echo "  http://localhost:8080/system"
echo "  http://localhost:8080/echo"
echo ""
echo "查看日志：tail -f logs/test-api.log"
echo "停止：bash stop.sh"
