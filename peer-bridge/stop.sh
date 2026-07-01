#!/bin/bash
# 停止 gost 桥接器
cd "$(dirname "$0")"

if [ ! -f gost.pid ]; then
    echo "未找到 gost.pid，gost 可能未运行"
    exit 0
fi

PID=$(cat gost.pid)
if kill -0 "$PID" 2>/dev/null; then
    kill "$PID"
    sleep 1
    if kill -0 "$PID" 2>/dev/null; then
        kill -9 "$PID" 2>/dev/null
    fi
    echo "gost 已停止，pid=$PID"
else
    echo "gost 进程不存在（pid=$PID 可能已退出）"
fi
rm -f gost.pid
