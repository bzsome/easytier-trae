#!/bin/bash
# EasyTier Trae 启动脚本
# 默认执行流程：peer-bridge → easytier → 激活代理 → 快速健康检查
# SSH 服务和 test-api 作为可选项

set -e
cd "$(dirname "$0")"

# ========== 参数解析 ==========
WITH_SSH=false
WITH_TEST_API=false
TEST_NETWORK=true

usage() {
    echo "用法: bash start.sh [选项]"
    echo ""
    echo "默认流程：启动 peer-bridge → easytier → 激活代理 → 快速健康检查"
    echo ""
    echo "选项："
    echo "  -s, --with-ssh        启动 SSH 服务（默认不启动）"
    echo "  -a, --with-test-api   启动 test-api（默认不启动）"
    echo "  --no-test             跳过网络状态测试"
    echo "  -h, --help            显示帮助"
    echo ""
    echo "示例："
    echo "  bash start.sh                    # 默认流程"
    echo "  bash start.sh -s                 # 默认流程 + SSH"
    echo "  bash start.sh -s -a              # 默认流程 + SSH + test-api"
    echo "  bash start.sh --no-test          # 跳过网络测试"
    exit 0
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -s|--with-ssh)
            WITH_SSH=true
            shift
            ;;
        -a|--with-test-api)
            WITH_TEST_API=true
            shift
            ;;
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
echo "===== 1/4 启动 peer-bridge（gost 桥接器）====="
bash peer-bridge/start.sh
echo ""

# ========== 2. 启动 easytier ==========
echo "===== 2/4 启动 easytier ====="
bash easytier/start.sh
echo ""

# ========== 可选：启动 SSH 服务 ==========
if [[ "$WITH_SSH" == true ]]; then
    echo "===== [可选] 启动 SSH 服务 ====="
    if pgrep -x sshd > /dev/null 2>&1; then
        echo "sshd 已在运行"
    else
        bash docs/setup-ssh.sh 1234
    fi
    echo ""
fi

# ========== 可选：启动 test-api ==========
if [[ "$WITH_TEST_API" == true ]]; then
    echo "===== [可选] 启动 test-api ====="
    bash test-api/start.sh 2>/dev/null || echo "test-api 编译失败（缺少 Go），跳过"
    echo ""
fi

# ========== 3. 激活代理（双通道） ==========
echo "===== 3/4 激活代理 ====="
source ./box-proxy/activate.sh
echo ""

# ========== 4. 快速健康检查 ==========
if [[ "$TEST_NETWORK" == true ]]; then
    echo "===== 4/4 快速健康检查 ====="
    echo ""

    # 4.1 检查 EasyTier peer 列表
    echo "--- 4.1 EasyTier peer 列表 ---"
    ET_PEER_OUTPUT=$(./easytier/easytier-linux-x86_64/easytier-cli peer 2>/dev/null || echo "获取 peer 列表失败")
    echo "$ET_PEER_OUTPUT"
    PEER_COUNT=$(echo "$ET_PEER_OUTPUT" | grep -c "10\.101\." || echo "0")
    echo "在线虚拟网络节点数: $PEER_COUNT"
    echo ""

    # 4.2 本地服务状态检查
    echo "--- 4.2 本地服务状态 ---"
    if curl -s --connect-timeout 2 "http://localhost:18082/api/config" >/dev/null 2>&1; then
        echo "  gost API (localhost:18082): 正常"
    else
        echo "  gost API (localhost:18082): 异常"
    fi

    if ss -tlnp 2>/dev/null | grep -q ":10888"; then
        echo "  EasyTier SOCKS5 (localhost:10888): 正常"
    else
        echo "  EasyTier SOCKS5 (localhost:10888): 异常"
    fi

    if [[ "$WITH_SSH" == true ]]; then
        if pgrep -x sshd >/dev/null 2>&1; then
            echo "  SSH 服务 (localhost:22): 正常"
        else
            echo "  SSH 服务 (localhost:22): 未启动"
        fi
    fi

    if [[ "$WITH_TEST_API" == true ]]; then
        if curl -s --connect-timeout 2 "http://localhost:8080/health" >/dev/null 2>&1; then
            echo "  test-api (localhost:8080): 正常"
        else
            echo "  test-api (localhost:8080): 异常或未启动"
        fi
    fi

    # 4.3 虚拟网络 TCP 连通性快速测试（仅测试一个节点，最多 5 秒）
    echo ""
    echo "--- 4.3 虚拟网络连通性（TCP 10.101.5.239:22）---"
    if nc -zv -w 5 10.101.5.239 22 >/dev/null 2>&1; then
        echo "  10.101.5.239:22 连通"
    else
        echo "  10.101.5.239:22 不可达（可能 relay 尚未建立，稍后重试）"
    fi
    echo ""
fi

# ========== 完成提示 ==========
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
echo "===== 启动完成 ====="
echo ""
echo "智能路由代理（统一入口 :10800）："
echo "  虚拟网段 (10.101.x.x) → router(:10800) → EasyTier SOCKS5(:10888)"
echo "  公网                  → router(:10800) → 沙箱 HTTP 代理(:18080)"
echo "  本地                  → 直连"
echo ""
echo "核心服务："
echo "  peer-bridge:   curl http://localhost:18082/api/config"
echo "  EasyTier:      ./easytier/easytier-linux-x86_64/easytier-cli peer"
echo "  router:        python3 box-proxy/router.py --stop"
echo ""

if [[ "$WITH_SSH" == true ]]; then
    echo "SSH 服务："
    echo "  本地登录:      ssh root@localhost（密码：1234）"
    echo ""
fi

echo "激活后无需前缀，直接使用："
echo "  curl http://10.101.5.239:80        # 自动走虚拟网段"
echo "  ssh root@10.101.5.239              # 自动走虚拟网段"
echo "  curl https://www.baidu.com         # 自动走公网"
echo ""
echo "注意：EasyTier 使用 --no-tun 模式，无虚拟网卡，ICMP ping 不可用。"
echo "      请使用 TCP 工具（nc/curl/ssh）测试虚拟网络连通性。"
echo ""
echo "代理已激活（当前 shell）"
echo "新终端执行:    source ${SCRIPT_DIR}/box-proxy/activate.sh"
echo "网络测试:      bash ${SCRIPT_DIR}/box-proxy/test.sh"
echo ""
echo "停止:          bash stop.sh"
