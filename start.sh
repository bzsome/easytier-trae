#!/bin/bash
# EasyTier Trae 启动脚本
# 默认执行流程：peer-bridge → easytier → 激活代理 → 快速健康检查

set -e
cd "$(dirname "$0")"

# ========== 参数解析 ==========
TEST_NETWORK=true

usage() {
    echo "用法: bash start.sh [选项]"
    echo ""
    echo "默认流程：启动 peer-bridge → easytier → 激活代理 → 快速健康检查"
    echo ""
    echo "选项："
    echo "  --no-test             跳过网络状态测试"
    echo "  -h, --help            显示帮助"
    echo ""
    echo "示例："
    echo "  bash start.sh                    # 默认流程"
    echo "  bash start.sh --no-test          # 跳过网络测试"
    exit 0
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --no-test)
            TEST_NETWORK=false
            shift
            ;;
        -h|--help)
            usage
            ;;
        *)
            echo "未知参数: $1"
            usage
            ;;
    esac
done

# ========== 1. 启动 peer-bridge（gost 桥接器）==========
echo "===== 1/3 启动 peer-bridge（gost 桥接器）====="
bash peer-bridge/start.sh
echo ""

# ========== 2. 启动 easytier ==========
echo "===== 2/3 启动 easytier ====="
bash easytier/start.sh
echo ""

# ========== 3. 激活代理 ==========
echo "===== 3/3 激活代理 ====="
source ./box-proxy/activate.sh
echo ""

# ========== 快速健康检查 ==========
if [[ "$TEST_NETWORK" == true ]]; then
    echo "===== 快速健康检查 ====="
    echo ""

    # 检查 EasyTier peer 列表
    echo "--- EasyTier peer 列表 ---"
    ET_PEER_OUTPUT=$(./easytier/easytier-linux-x86_64/easytier-cli peer 2>/dev/null || echo "获取 peer 列表失败")
    echo "$ET_PEER_OUTPUT"
    PEER_COUNT=$(echo "$ET_PEER_OUTPUT" | grep -c "10\.101\." || echo "0")
    echo "在线虚拟网络节点数: $PEER_COUNT"
    echo ""

    # 本地服务状态检查
    echo "--- 本地服务状态 ---"
    if curl -s --connect-timeout 2 "http://localhost:2280/api/config" >/dev/null 2>&1; then
        echo "  gost API (localhost:2280): 正常"
    else
        echo "  gost API (localhost:2280): 异常"
    fi

    if ss -tlnp 2>/dev/null | grep -q ":10888"; then
        echo "  EasyTier SOCKS5 (localhost:10888): 正常"
    else
        echo "  EasyTier SOCKS5 (localhost:10888): 异常"
    fi

    # 虚拟网络连通性测试（通过 SOCKS5 代理，no-tun 模式下无代理直连不可用）
    echo ""
    echo "--- 虚拟网络连通性（SOCKS5 → 10.101.5.239:80）---"
    if curl --proxy socks5h://127.0.0.1:10888 -s --connect-timeout 5 -o /dev/null -w "%{http_code}" http://10.101.5.239 2>/dev/null | grep -q "200"; then
        echo "  10.101.5.239:80 连通（通过 EasyTier SOCKS5）"
    else
        echo "  10.101.5.239:80 不可达（可能 relay 尚未建立，稍后重试）"
    fi
    echo ""
fi

# ========== 完成提示 ==========
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
echo "===== 启动完成 ====="
echo ""
echo "智能路由代理（统一入口 :28080）："
echo "  虚拟网段 (10.101.x.x) → router(:28080) → EasyTier SOCKS5(:10888)"
echo "  公网                  → router(:28080) → 沙箱 HTTP 代理(:18080)"
echo "  本地                  → 直连"
echo ""
echo "核心服务："
echo "  peer-bridge:   curl http://localhost:2280/api/config"
echo "  EasyTier:      ./easytier/easytier-linux-x86_64/easytier-cli peer"
echo "  router:        python3 box-proxy/router.py --stop"
echo ""
echo "激活后无需前缀，直接使用："
echo "  curl http://10.101.5.239:80        # 自动走虚拟网段"
echo "  curl https://www.baidu.com         # 自动走公网"
echo ""
echo "注意：EasyTier 使用 --no-tun 模式，无虚拟网卡，ICMP ping 和无代理直连均不可用。"
echo "      请使用 curl 通过 SOCKS5 代理(:10888) 或 router(:28080) 测试虚拟网络连通性。"
echo ""
echo "代理已激活（当前 shell）"
echo "新终端执行:    source ${SCRIPT_DIR}/box-proxy/activate.sh"
echo "网络测试:      bash ${SCRIPT_DIR}/box-proxy/test.sh"
echo ""
echo "停止:          bash stop.sh"
