#!/bin/bash
# 启动 EasyTier
set -e
cd "$(dirname "$0")"

ET_VERSION="v2.6.4"
ET_BIN="./easytier-linux-x86_64/easytier-core"
ET_CLI="./easytier-linux-x86_64/easytier-cli"
CONFIG="./config-bridge.toml"

# === 下载源（镜像 fallback 列表）===
# 国内网络优先用镜像，全部失败再回退到 GitHub 直连
BASE_URL="https://github.com/EasyTier/EasyTier/releases/download/${ET_VERSION}"
FILE_NAME="easytier-linux-x86_64-${ET_VERSION}.zip"

# 按优先级排列的镜像前缀（参考 https://easytier.cn/guide/download.html）
MIRRORS=(
    "https://v6.gh-proxy.org"     # IPv6 镜像，v6 环境首选
    "https://hk.gh-proxy.org"     # 香港节点
    "https://cdn.gh-proxy.org"    # CDN 加速
    "https://edgeone.gh-proxy.org" # EdgeOne 加速
    "https://ghfast.top"          # ghfast 镜像
)

download_easytier() {
    local target="/tmp/easytier-${ET_VERSION}.zip"
    local downloaded=false

    # 先尝试镜像（不走代理，让镜像自己加速）
    for mirror in "${MIRRORS[@]}"; do
        local url="${mirror}/${BASE_URL}/${FILE_NAME}"
        echo "  尝试镜像: ${mirror} ..."
        if curl -fsSL --connect-timeout 10 -o "$target" "$url" 2>/dev/null; then
            if [ -s "$target" ] && [ $(stat -c%s "$target" 2>/dev/null) -gt 1000000 ]; then
                echo "  ✓ 下载成功 (${mirror})"
                downloaded=true
                break
            fi
            rm -f "$target"
        fi
    done

    # 镜像都失败，回退 GitHub 直连（走代理）
    if [ "$downloaded" = false ]; then
        echo "  镜像均不可用，回退 GitHub 直连..."
        if https_proxy=http://127.0.0.1:18080 http_proxy=http://127.0.0.1:18080 \
           curl -fL --connect-timeout 30 -o "$target" "${BASE_URL}/${FILE_NAME}" 2>/dev/null; then
            downloaded=true
        fi
    fi

    if [ "$downloaded" = false ]; then
        echo "错误：所有下载源均不可用"
        echo "  请手动下载: ${BASE_URL}/${FILE_NAME}"
        echo "  放到 $(pwd)/${FILE_NAME}"
        return 1
    fi

    mkdir -p ./easytier-linux-x86_64
    unzip -o "$target" -d /tmp/et-extract > /dev/null 2>&1
    # 解压后的目录结构：easytier-linux-x86_64/easytier-core 等
    cp /tmp/et-extract/easytier-linux-x86_64/easytier-core "$ET_BIN"
    cp /tmp/et-extract/easytier-linux-x86_64/easytier-cli "$ET_CLI" 2>/dev/null || true
    chmod +x "$ET_BIN" "$ET_CLI" 2>/dev/null
    rm -rf "$target" /tmp/et-extract
    echo "✓ EasyTier ${ET_VERSION} 下载完成"
    return 0
}

# 检查 easytier-core 二进制，不存在则自动下载
if [ ! -x "$ET_BIN" ]; then
    echo "未找到 easytier-core 二进制，正在下载 ${ET_VERSION}..."
    download_easytier || { echo "下载失败，请检查网络或手动放置二进制文件"; exit 1; }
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
echo "等待 5 秒后查看 peer 列表..."
sleep 5
if [ -x "$ET_CLI" ]; then
    "$ET_CLI" peer 2>&1
fi
echo ""
echo "查看日志：tail -f logs/easytier.log"
echo "停止：bash stop.sh"
