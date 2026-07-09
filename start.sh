#!/bin/bash
# EasyTier Trae 启动脚本
# 流程：peer-bridge → easytier → gost-router → 阶段一验证(链头) → 激活代理 → 阶段二验证(透明代理)

set -e
cd "$(dirname "$0")"

# ========== 参数解析 ==========
TEST_NETWORK=true

usage() {
    echo "用法: bash start.sh [选项]"
    echo ""
    echo "流程：启动 peer-bridge → easytier → gost-router → 阶段一验证 → 激活代理 → 阶段二验证"
    echo ""
    echo "选项："
    echo "  --no-test             跳过所有验证"
    echo "  -h, --help            显示帮助"
    echo ""
    echo "示例："
    echo "  bash start.sh                    # 完整流程 + 两层验证"
    echo "  bash start.sh --no-test          # 只启动，不验证"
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
echo "===== 1/4 启动 peer-bridge（gost 桥接器）====="
bash peer-bridge/start.sh
echo ""

# ========== 2. 启动 easytier ==========
echo "===== 2/4 启动 easytier ====="
bash easytier/start.sh
echo ""

# ========== 2.5 启动 gost-router（阶段一需要测试 router 链路）==========
echo "===== 2.5/4 启动 gost-router ====="
GOST_ROUTER_PID_FILE="./box-proxy/gost-router.pid"
GOST_ROUTER_YAML="./box-proxy/gost-router.yaml"
if [ ! -f "$GOST_ROUTER_PID_FILE" ] || ! kill -0 "$(cat "$GOST_ROUTER_PID_FILE" 2>/dev/null)" 2>/dev/null; then
    nohup ./bin/gost -C "$GOST_ROUTER_YAML" >/dev/null 2>&1 &
    echo $! > "$GOST_ROUTER_PID_FILE"
    sleep 1
    echo "gost-router 已启动 (pid: $(cat $GOST_ROUTER_PID_FILE))"
else
    echo "gost-router 已在运行 (pid: $(cat $GOST_ROUTER_PID_FILE))"
fi
if ss -tlnp 2>/dev/null | grep -q ":28080"; then
    echo "  监听: :28080 (SOCKS5 智能路由)"
else
    echo "  错误: :28080 未监听"
fi
echo ""

# ========== 3. 阶段一验证：代理链头（无 LD_PRELOAD，无 ALL_PROXY）==========
# 在激活代理之前验证：三个服务进程是否启动成功，每段链路是否通畅
if [[ "$TEST_NETWORK" == true ]]; then
    echo "===== 3/4 阶段一验证：代理基础设施（无代理环境）====="
    echo ""

    ET_CLI="./easytier/easytier-linux-x86_64/easytier-cli"
    PHASE1_PASS=0
    PHASE1_FAIL=0

    # --- 3a. 端口监听检查（用 ss，不经过任何代理）---
    echo "--- 端口监听检查 ---"
    for svc in "gost API|:2280" "EasyTier SOCKS5|:10888" "gost-router|:28080"; do
        name="${svc%%|*}"; port="${svc##*|}"
        if ss -tlnp 2>/dev/null | grep -q "$port"; then
            echo "  $name ($port): 正常"
            ((PHASE1_PASS++))
        else
            echo "  $name ($port): 异常"
            ((PHASE1_FAIL++))
        fi
    done
    echo ""

    # --- 3b. gost API 功能验证（显式 --proxy 不需要，直连 localhost）---
    echo "--- gost API 功能验证 ---"
    GOST_CODE=$(curl -s -o /dev/null -w "%{http_code}" --connect-timeout 3 "http://localhost:2280/api/config" 2>/dev/null || echo "000")
    if [ "$GOST_CODE" = "200" ]; then
        echo "  gost API 响应: 正常 (HTTP $GOST_CODE)"
        ((PHASE1_PASS++))
    else
        echo "  gost API 响应: 异常 (HTTP $GOST_CODE)"
        ((PHASE1_FAIL++))
    fi
    echo ""

    # --- 3c. EasyTier peer 列表 ---
    echo "--- EasyTier peer 列表 ---"
    if [ -x "$ET_CLI" ]; then
        ET_PEER_OUTPUT=$("$ET_CLI" peer 2>/dev/null || echo "获取失败")
        echo "$ET_PEER_OUTPUT"
        PEER_COUNT=$(echo "$ET_PEER_OUTPUT" | grep -c "10\.101\." || echo "0")
        echo "在线虚拟网络节点数: $PEER_COUNT"
        if [ "$PEER_COUNT" -gt 0 ]; then
            ((PHASE1_PASS++))
        else
            echo "  注意: 未发现虚拟网络节点（可能 relay 尚未建立）"
            ((PHASE1_FAIL++))
        fi
    else
        echo "  easytier-cli 不存在，跳过"
    fi
    echo ""

    # --- 3d. 链路连通性（显式 --proxy，不走 ALL_PROXY）---
    echo "--- 链路连通性（显式 --proxy）---"

    # EasyTier SOCKS5 → 虚拟网络
    ET_SOCKS_CODE=$(curl --proxy socks5h://127.0.0.1:10888 -s --connect-timeout 8 -o /dev/null -w "%{http_code}" http://10.101.5.239 2>/dev/null || echo "000")
    if [ "$ET_SOCKS_CODE" = "200" ]; then
        echo "  EasyTier SOCKS5 → 10.101.5.239:80: 正常 (HTTP $ET_SOCKS_CODE)"
        ((PHASE1_PASS++))
    else
        echo "  EasyTier SOCKS5 → 10.101.5.239:80: 异常 (HTTP $ET_SOCKS_CODE，可能 relay 尚未建立)"
        ((PHASE1_FAIL++))
    fi

    # gost-router → 虚拟网络
    ROUTER_VNET_CODE=$(curl --proxy socks5h://127.0.0.1:28080 -s --connect-timeout 8 -o /dev/null -w "%{http_code}" http://10.101.5.239 2>/dev/null || echo "000")
    if [ "$ROUTER_VNET_CODE" = "200" ]; then
        echo "  gost-router → 10.101.5.239:80: 正常 (HTTP $ROUTER_VNET_CODE，智能路由生效)"
        ((PHASE1_PASS++))
    else
        echo "  gost-router → 10.101.5.239:80: 异常 (HTTP $ROUTER_VNET_CODE)"
        ((PHASE1_FAIL++))
    fi

    # 沙箱 HTTP 代理 → 公网
    HTTP_PROXY_CODE=$(curl --proxy http://127.0.0.1:18080 -s --connect-timeout 8 -o /dev/null -w "%{http_code}" https://www.baidu.com 2>/dev/null || echo "000")
    if [ "$HTTP_PROXY_CODE" = "200" ]; then
        echo "  沙箱 HTTP 代理 → baidu.com: 正常 (HTTP $HTTP_PROXY_CODE)"
        ((PHASE1_PASS++))
    else
        echo "  沙箱 HTTP 代理 → baidu.com: 异常 (HTTP $HTTP_PROXY_CODE)"
        ((PHASE1_FAIL++))
    fi

    # gost-router → 公网（验证 gost-router 公网路由）
    ROUTER_PUB_CODE=$(curl --proxy socks5h://127.0.0.1:28080 -s --connect-timeout 8 -o /dev/null -w "%{http_code}" https://www.baidu.com 2>/dev/null || echo "000")
    if [ "$ROUTER_PUB_CODE" = "200" ]; then
        echo "  gost-router → baidu.com: 正常 (HTTP $ROUTER_PUB_CODE，公网路由生效)"
        ((PHASE1_PASS++))
    else
        echo "  gost-router → baidu.com: 异常 (HTTP $ROUTER_PUB_CODE)"
        ((PHASE1_FAIL++))
    fi

    echo ""
    echo "--- 阶段一结果: $PHASE1_PASS 通过, $PHASE1_FAIL 失败 ---"
    echo ""
fi

# ========== 4. 激活代理（设置 LD_PRELOAD + ALL_PROXY）==========
echo "===== 4/4 激活代理 ====="
source ./box-proxy/activate.sh
echo ""

# ========== 阶段二验证：透明代理（LD_PRELOAD + ALL_PROXY 已生效）==========
# 在 activate 之后验证：ALL_PROXY 自动路由 + LD_PRELOAD 透明代理
if [[ "$TEST_NETWORK" == true ]]; then
    echo "===== 阶段二验证：透明代理（LD_PRELOAD + ALL_PROXY 已生效）====="
    echo ""

    PHASE2_PASS=0
    PHASE2_FAIL=0

    # --- 4a. ALL_PROXY 自动路由验证（curl 不带 --proxy）---
    echo "--- ALL_PROXY 自动路由验证（curl 无 --proxy）---"

    # 虚拟网段 → 应自动走 gost-router → EasyTier SOCKS5
    VNET_CODE=$(curl -s --connect-timeout 8 -o /dev/null -w "%{http_code}" http://10.101.5.239 2>/dev/null || echo "000")
    if [ "$VNET_CODE" = "200" ]; then
        echo "  虚拟网段 10.101.5.239:80: 正常 (HTTP $VNET_CODE, 自动路由生效)"
        ((PHASE2_PASS++))
    else
        echo "  虚拟网段 10.101.5.239:80: 异常 (HTTP $VNET_CODE)"
        ((PHASE2_FAIL++))
    fi

    # 公网 → 应自动走 gost-router → 沙箱 HTTP 代理
    PUB_CODE=$(curl -s --connect-timeout 8 -o /dev/null -w "%{http_code}" https://www.baidu.com 2>/dev/null || echo "000")
    if [ "$PUB_CODE" = "200" ]; then
        echo "  公网 baidu.com: 正常 (HTTP $PUB_CODE, 自动路由生效)"
        ((PHASE2_PASS++))
    else
        echo "  公网 baidu.com: 异常 (HTTP $PUB_CODE)"
        ((PHASE2_FAIL++))
    fi

    # 本地 → 应直连（不走代理）
    LOCAL_CODE=$(curl -s --connect-timeout 3 -o /dev/null -w "%{http_code}" http://localhost:2280/api/config 2>/dev/null || echo "000")
    if [ "$LOCAL_CODE" = "200" ]; then
        echo "  本地 localhost:2280: 正常 (HTTP $LOCAL_CODE, 直连生效)"
        ((PHASE2_PASS++))
    else
        echo "  本地 localhost:2280: 异常 (HTTP $LOCAL_CODE)"
        ((PHASE2_FAIL++))
    fi

    echo ""

    # --- 4b. LD_PRELOAD 透明代理验证（python3 被 proxychains 劫持）---
    echo "--- LD_PRELOAD 透明代理验证 ---"
    if [ -n "$LD_PRELOAD" ]; then
        echo "  LD_PRELOAD=$LD_PRELOAD: 已设置"
        ((PHASE2_PASS++))
    else
        echo "  LD_PRELOAD: 未设置（透明代理不生效）"
        ((PHASE2_FAIL++))
    fi

    if [ "$ALL_PROXY" = "socks5h://127.0.0.1:28080" ]; then
        echo "  ALL_PROXY=$ALL_PROXY: 正确"
        ((PHASE2_PASS++))
    else
        echo "  ALL_PROXY=$ALL_PROXY: 异常"
        ((PHASE2_FAIL++))
    fi

    echo ""
    echo "--- 阶段二结果: $PHASE2_PASS 通过, $PHASE2_FAIL 失败 ---"
    echo ""

    # 汇总
    TOTAL_PASS=$((PHASE1_PASS + PHASE2_PASS))
    TOTAL_FAIL=$((PHASE1_FAIL + PHASE2_FAIL))
    echo "========================================="
    echo "  验证汇总: $TOTAL_PASS 通过, $TOTAL_FAIL 失败"
    echo "  阶段一（基础设施）: $PHASE1_PASS 通过, $PHASE1_FAIL 失败"
    echo "  阶段二（透明代理）: $PHASE2_PASS 通过, $PHASE2_FAIL 失败"
    echo "========================================="
    echo ""
fi

# ========== 完成提示 ==========
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
echo "===== 启动完成 ====="
echo ""
echo "智能路由 gost-router（统一入口 :28080）："
echo "  虚拟网段 (10.101.x.x) → gost-router(:28080) → EasyTier SOCKS5(:10888)"
echo "  公网                  → gost-router(:28080) → 沙箱 HTTP 代理(:18080)"
echo "  本地                  → 直连（gost bypass）"
echo ""
echo "核心服务："
echo "  peer-bridge:   curl http://localhost:2280/api/config"
echo "  EasyTier:      ./easytier/easytier-linux-x86_64/easytier-cli peer"
echo "  gost-router:   ./bin/gost -C box-proxy/gost-router.yaml"
echo ""
echo "激活后无需前缀，直接使用："
echo "  curl http://10.101.5.239:80        # 自动走虚拟网段"
echo "  curl https://www.baidu.com         # 自动走公网"
echo ""
echo "注意：EasyTier 使用 --no-tun 模式，无虚拟网卡，ICMP ping 和无代理直连均不可用。"
echo "      请使用 curl 通过 SOCKS5 代理(:10888) 或 gost-router(:28080) 测试虚拟网络连通性。"
echo ""
echo "代理已激活（当前 shell）"
echo "新终端执行:    source ${SCRIPT_DIR}/box-proxy/activate.sh"
echo "独立验证:      bash ${SCRIPT_DIR}/health-check.sh"
echo "网络测试:      bash ${SCRIPT_DIR}/box-proxy/test.sh"
echo ""
echo "停止:          bash stop.sh"
