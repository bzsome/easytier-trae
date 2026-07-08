#!/bin/bash
# 启动 EasyTier
set -e
cd "$(dirname "$0")"

ET_VERSION="v2.6.4"
ET_URL="https://github.com/EasyTier/EasyTier/releases/download/${ET_VERSION}/easytier-linux-x86_64-${ET_VERSION}.zip"
ET_BIN="./easytier-linux-x86_64/easytier-core"
ET_CLI="./easytier-linux-x86_64/easytier-cli"
CONFIG="./config-bridge.toml"

# 检查 easytier-core 二进制，不存在则自动下载
if [ ! -x "$ET_BIN" ]; then
    echo "未找到 easytier-core 二进制，正在下载 ${ET_VERSION}..."
    https_proxy=http://127.0.0.1:18080 http_proxy=http://127.0.0.1:18080 \
      curl -L --progress-bar -o /tmp/easytier.zip "$ET_URL"
    mkdir -p ./easytier-linux-x86_64
    unzip -o /tmp/easytier.zip -d /tmp/et-extract > /dev/null 2>&1
    # 解压后的目录结构：easytier-linux-x86_64/easytier-core 等
    cp /tmp/et-extract/easytier-linux-x86_64/easytier-core "$ET_BIN"
    cp /tmp/et-extract/easytier-linux-x86_64/easytier-cli "$ET_CLI" 2>/dev/null || true
    chmod +x "$ET_BIN" "$ET_CLI" 2>/dev/null
    rm -rf /tmp/easytier.zip /tmp/et-extract
    echo "EasyTier ${ET_VERSION} 下载完成"
fi

if [ ! -f "$CONFIG" ]; then
    echo "错误：未找到配置文件 $CONFIG"
    exit 1
fi

# 检查是否已在运行
if pgrep -f "easytier-core.*config-bridge" > /dev/null 2>&1; then
    echo "easytier-core 已在运行"
    echo "  查看状态：$ET_CLI peer"
    exit 1
fi

mkdir -p logs
nohup "$ET_BIN" \
  --config-file "$CONFIG" \
  --no-tun true \
  --socks5 10888 \
  --console-log-level info \
  > logs/easytier.log 2>&1 &

ET_PID=$!
echo "easytier-core 已启动"
echo "  pid: $ET_PID"
echo "  配置: $CONFIG"
echo "  日志: $(pwd)/logs/easytier.log"
echo ""
echo "等待 15 秒后查看 peer 列表..."
sleep 15
if [ -x "$ET_CLI" ]; then
    "$ET_CLI" peer 2>&1 | head -20
fi
echo ""
echo "查看日志：tail -f logs/easytier.log"
echo "停止：bash stop.sh"
