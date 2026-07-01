#!/bin/bash
# 停止 system-api 服务
cd "$(dirname "$0")"

if [ ! -f system-api.pid ]; then
    echo "未找到 system-api.pid，system-api 可能未运行"
    exit 0
fi

PID=$(cat system-api.pid)
if kill -0 "$PID" 2>/dev/null; then
    kill "$PID"
    sleep 1
    if kill -0 "$PID" 2>/dev/null; then
        kill -9 "$PID" 2>/dev/null
    fi
    echo "system-api 已停止，pid=$PID"
else
    echo "system-api 进程不存在（pid=$PID 可能已退出）"
fi
rm -f system-api.pid
