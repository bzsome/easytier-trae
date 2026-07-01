#!/bin/bash
# 停止 EasyTier
cd "$(dirname "$0")"

if pgrep -f "easytier-core.*config-bridge" > /dev/null 2>&1; then
    pkill -f "easytier-core.*config-bridge"
    sleep 1
    if pgrep -f "easytier-core.*config-bridge" > /dev/null 2>&1; then
        pkill -9 -f "easytier-core.*config-bridge" 2>/dev/null
    fi
    echo "easytier-core 已停止"
else
    echo "easytier-core 未在运行"
fi
