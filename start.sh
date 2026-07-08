#!/bin/bash
# EasyTier Trae 启动脚本
# 默认执行流程：peer-bridge → easytier → 激活全局代理 → 测试网络状态
# SSH 服务和 system-api 作为可选项

set -e
cd "$(dirname "$0")"

# ========== 参数解析 ==========
WITH_SSH=false
WITH_SYSTEM_API=false
TEST_NETWORK=true

usage() {
    echo "用法: bash start.sh [选项]"
    echo ""
    echo "默认流程：启动 peer-bridge → easytier → 激活全局代理 → 测试网络"
    echo ""
    echo "选项："
    echo "  -s, --with-ssh        启动 SSH 服务（默认不启动）"
    echo "  -a, --with-system-api 启动 system-api（默认不启动）"
    echo "  --no-test             跳过网络状态测试"
    echo "  -h, --help            显示帮助"
    echo ""
    echo "示例："
    echo "  bash start.sh                    # 默认流程"
    echo "  bash start.sh -s                 # 默认流程 + SSH"
    echo "  bash start.sh -s -a              # 默认流程 + SSH + system-api"
    echo "  bash start.sh --no-test          # 跳过网络测试"
    exit 0
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -s|--with-ssh)
            WITH_SSH=true
            shift
            ;;
        -a|--with-system-api)
            WITH_SYSTEM_API=true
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

# ========== 可选：启动 system-api ==========
if [[ "$WITH_SYSTEM_API" == true ]]; then
    echo "===== [可选] 启动 system-api ====="
    bash system-api/start.sh 2>/dev/null || echo "system-api 编译失败（缺少 Go），跳过"
    echo ""
fi

# ========== 3. 激活全局 SOCKS5 代理 ==========
echo "===== 3/4 激活全局 SOCKS5 代理 ====="
source ./activate-proxy.sh
echo ""

# ========== 4. 测试网络状态 ==========
if [[ "$TEST_NETWORK" == true ]]; then
    echo "===== 4/4 测试网络状态 ====="
    echo ""

    # 4.1 检查 EasyTier peer 列表
    echo "--- 4.1 EasyTier peer 列表 ---"
    ET_PEER_OUTPUT=$(./easytier/easytier-linux-x86_64/easytier-cli peer 2>/dev/null || echo "获取 peer 列表失败")
    echo "$ET_PEER_OUTPUT"
    PEER_COUNT=$(echo "$ET_PEER_OUTPUT" | grep -c "10\.101\." || echo "0")
    echo "在线虚拟网络节点数: $PEER_COUNT"
    echo ""

    # 4.2 等待 relay 连接建立（部分 peer 通过 relay 连接，需要更长时间）
    echo "--- 4.2 等待虚拟网络连接稳定（10秒）---"
    sleep 10
    echo "  等待完成"
    echo ""

    # 4.3 测试 SSH 连接到关键节点（使用显式 ProxyCommand，不依赖包装脚本）
    echo "--- 4.3 SSH 连接测试 ---"
    SSH_TEST_IP="10.101.5.239"
    if command -v sshpass >/dev/null 2>&1 && command -v nc >/dev/null 2>&1; then
        SSH_RETRY=0
        SSH_MAX_RETRY=3
        while [[ $SSH_RETRY -lt $SSH_MAX_RETRY ]]; do
            # 显式指定 ProxyCommand，绕过 ssh config 和包装脚本
            if sshpass -p '1234' ssh \
                -o ConnectTimeout=8 \
                -o StrictHostKeyChecking=no \
                -o UserKnownHostsFile=/dev/null \
                -o ProxyCommand="nc -X 5 -x 127.0.0.1:10888 %h %p" \
                root@$SSH_TEST_IP "echo '  SSH_OK: $(hostname)'" 2>/dev/null; then
                echo "  结果: $SSH_TEST_IP SSH 连接成功"
                break
            fi
            SSH_RETRY=$((SSH_RETRY + 1))
            if [[ $SSH_RETRY -lt $SSH_MAX_RETRY ]]; then
                echo "  第 $SSH_RETRY 次尝试失败，5秒后重试..."
                sleep 5
            else
                echo "  结果: $SSH_TEST_IP SSH 连接失败（已重试 $SSH_MAX_RETRY 次）"
            fi
        done
    else
        echo "  sshpass 或 nc 未安装，跳过 SSH 测试"
    fi
    echo ""

    # 4.4 测试虚拟网络端口连通性
    echo "--- 4.4 虚拟网络端口扫描 ---"
    VIRTUAL_IPS=("10.101.5.239" "10.101.5.50" "10.101.5.80")
    for ip in "${VIRTUAL_IPS[@]}"; do
        NC_RETRY=0
        NC_MAX_RETRY=3
        while [[ $NC_RETRY -lt $NC_MAX_RETRY ]]; do
            if nc -zv -w 5 "$ip" 22 >/dev/null 2>&1; then
                echo "  $ip:22  开放"
                break
            fi
            NC_RETRY=$((NC_RETRY + 1))
            if [[ $NC_RETRY -lt $NC_MAX_RETRY ]]; then
                sleep 3
            else
                echo "  $ip:22  不可达（已重试 $NC_MAX_RETRY 次）"
            fi
        done
    done
    echo ""

    # 4.5 测试本地服务状态
    echo "--- 4.5 本地服务状态 ---"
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

    if [[ "$WITH_SYSTEM_API" == true ]]; then
        if curl -s --connect-timeout 2 "http://localhost:8080/health" >/dev/null 2>&1; then
            echo "  system-api (localhost:8080): 正常"
        else
            echo "  system-api (localhost:8080): 异常或未启动"
        fi
    fi
    echo ""
fi

# ========== 完成提示 ==========
echo "===== 启动完成 ====="
echo ""
echo "核心服务："
echo "  peer-bridge:   curl http://localhost:18082/api/config"
echo "  EasyTier:      ./easytier/easytier-linux-x86_64/easytier-cli peer"
echo "  SOCKS5 代理:   socks5://127.0.0.1:10888 (EasyTier 直连)"
echo "  gost 代理:     socks5://127.0.0.1:1080 (gost 透传)"
echo ""

if [[ "$WITH_SSH" == true ]]; then
    echo "SSH 服务："
    echo "  本地登录:      ssh root@localhost（密码：1234）"
    echo ""
fi

echo "虚拟网络访问："
echo "  SSH:           ssh root@10.101.5.239"
echo "  curl:          curl --proxy socks5h://127.0.0.1:10888 http://10.101.5.239:9090"
echo "  Python/nc:     已激活全局代理，直接使用"
echo ""
echo "全局代理：当前 shell 已激活（LD_PRELOAD + ssh config）"
echo "新终端执行:    source /workspace/easytier-trae/activate-proxy.sh"
echo ""
echo "停止:          bash stop.sh"
