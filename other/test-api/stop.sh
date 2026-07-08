#!/bin/bash
# 停止 test-api 服务
cd "$(dirname "$0")"

if [ ! -f test-api.pid ]; then
    echo "未找到 test-api.pid，test-api 可能未运行"
    exit 0
fi

PID=$(cat test-api.pid)
if kill -0 "$PID" 2>/dev/null; then
    kill "$PID"
    sleep 1
    if kill -0 "$PID" 2>/dev/null; then
        kill -9 "$PID" 2>/dev/null
    fi
    echo "test-api 已停止，pid=$PID"
else
    echo "test-api 进程不存在（pid=$PID 可能已退出）"
fi
rm -f test-api.pid
