#!/bin/bash
# 独立健康检查脚本
# 不依赖 source activate.sh，可在任何时候运行
# 两层验证：阶段一（链头，无代理环境）+ 阶段二（透明代理，需先 source activate.sh）
#
# 用法:
#   bash health-check.sh              # 完整两层验证（阶段二仅当 ALL_PROXY 已设置时执行）
#   bash health-check.sh --phase1     # 只执行阶段一（基础设施）
#   bash health-check.sh --report     # 执行完整验证并生成 Markdown 报告

cd "$(dirname "$0")"

# ========== 参数 ==========
PHASE1_ONLY=false
GENERATE_REPORT=false
while [[ $# -gt 0 ]]; do
    case "$1" in
        --phase1) PHASE1_ONLY=true; shift ;;
        --report) GENERATE_REPORT=true; shift ;;
        -h|--help)
            echo "用法: bash health-check.sh [选项]"
            echo "  --phase1     只执行阶段一（基础设施，无代理环境）"
            echo "  --report     完整验证 + 生成 Markdown 报告"
            exit 0 ;;
        *) echo "未知参数: $1"; exit 1 ;;
    esac
done

START_TIME=$(date +%s.%N)

# 纯文本输出（不使用颜色）
PASS="通过"
FAIL="失败"
WARN="超时"

# 结果收集
RESULTS=()

add_result() {
    local phase="$1" name="$2" status="$3" detail="$4"
    RESULTS+=("${phase}|${name}|${status}|${detail}")
}

# =========================================================================
# 阶段一：代理基础设施验证（无 LD_PRELOAD，无 ALL_PROXY）
# 验证三个服务进程是否启动、端口是否监听、链路是否通畅
# =========================================================================
echo "===== 阶段一：代理基础设施（无代理环境）====="
echo ""

P1_PASS=0; P1_FAIL=0
ET_CLI="./easytier/easytier-linux-x86_64/easytier-cli"

# --- 1a. 端口监听 ---
echo "--- 端口监听 ---"
for svc in "gost API|:2280" "EasyTier SOCKS5|:10888" "router|:28080"; do
    name="${svc%%|*}"; port="${svc##*|}"
    if ss -tlnp 2>/dev/null | grep -q "$port"; then
        printf "  %-36s %s\n" "$name ($port)" "$PASS"
        add_result "阶段一" "$name 端口监听" "通过" ""
        ((P1_PASS++))
    else
        printf "  %-36s %s\n" "$name ($port)" "$FAIL"
        add_result "阶段一" "$name 端口监听" "失败" "端口未监听"
        ((P1_FAIL++))
    fi
done
echo ""

# --- 1b. gost API 功能 ---
echo "--- gost API 功能 ---"
GOST_CODE=$(curl -s -o /dev/null -w "%{http_code}" --connect-timeout 3 "http://localhost:2280/api/config" 2>/dev/null || echo "000")
if [ "$GOST_CODE" = "200" ]; then
    printf "  %-36s %s\n" "gost API 响应" "$PASS"
    add_result "阶段一" "gost API 功能" "通过" "HTTP $GOST_CODE"
    ((P1_PASS++))
else
    printf "  %-36s %s\n" "gost API 响应" "$FAIL"
    add_result "阶段一" "gost API 功能" "失败" "HTTP $GOST_CODE"
    ((P1_FAIL++))
fi
echo ""

# --- 1c. EasyTier peer ---
echo "--- EasyTier peer 列表 ---"
if [ -x "$ET_CLI" ]; then
    ET_OUT=$("$ET_CLI" peer 2>/dev/null || echo "获取失败")
    echo "$ET_OUT"
    PEER_COUNT=$(echo "$ET_OUT" | grep -c "10\.101\." || echo "0")
    echo "在线虚拟网络节点数: $PEER_COUNT"
    if [ "$PEER_COUNT" -gt 0 ]; then
        add_result "阶段一" "EasyTier 组网" "通过" "$PEER_COUNT 个节点"
        ((P1_PASS++))
    else
        echo "  注意: 未发现虚拟网络节点（可能 relay 尚未建立）"
        add_result "阶段一" "EasyTier 组网" "失败" "0 个节点"
        ((P1_FAIL++))
    fi
else
    echo "  easytier-cli 不存在，跳过"
    add_result "阶段一" "EasyTier 组网" "跳过" "easytier-cli 不存在"
fi
echo ""

# --- 1d. 链路连通性（显式 --proxy）---
echo "--- 链路连通性（显式 --proxy）---"

# EasyTier SOCKS5 → 虚拟网络
ET_CODE=$(curl --proxy socks5h://127.0.0.1:10888 -s --connect-timeout 8 -o /dev/null -w "%{http_code}" http://10.101.5.239 2>/dev/null || echo "000")
if [ "$ET_CODE" = "200" ]; then
    printf "  %-36s %s\n" "EasyTier → 10.101.5.239:80" "$PASS"
    add_result "阶段一" "EasyTier → 虚拟网络" "通过" "HTTP $ET_CODE"
    ((P1_PASS++))
else
    printf "  %-36s %s\n" "EasyTier → 10.101.5.239:80" "$WARN"
    add_result "阶段一" "EasyTier → 虚拟网络" "超时" "HTTP $ET_CODE"
    ((P1_FAIL++))
fi

# router → 虚拟网络
ROUTER_VNET=$(curl --proxy socks5h://127.0.0.1:28080 -s --connect-timeout 8 -o /dev/null -w "%{http_code}" http://10.101.5.239 2>/dev/null || echo "000")
if [ "$ROUTER_VNET" = "200" ]; then
    printf "  %-36s %s\n" "router → 10.101.5.239:80" "$PASS"
    add_result "阶段一" "router → 虚拟网络" "通过" "HTTP $ROUTER_VNET"
    ((P1_PASS++))
else
    printf "  %-36s %s\n" "router → 10.101.5.239:80" "$WARN"
    add_result "阶段一" "router → 虚拟网络" "超时" "HTTP $ROUTER_VNET"
    ((P1_FAIL++))
fi

# 沙箱 HTTP 代理 → 公网
HTTP_PUB=$(curl --proxy http://127.0.0.1:18080 -s --connect-timeout 8 -o /dev/null -w "%{http_code}" https://www.baidu.com 2>/dev/null || echo "000")
if [ "$HTTP_PUB" = "200" ]; then
    printf "  %-36s %s\n" "沙箱代理 → baidu.com" "$PASS"
    add_result "阶段一" "沙箱代理 → 公网" "通过" "HTTP $HTTP_PUB"
    ((P1_PASS++))
else
    printf "  %-36s %s\n" "沙箱代理 → baidu.com" "$FAIL"
    add_result "阶段一" "沙箱代理 → 公网" "失败" "HTTP $HTTP_PUB"
    ((P1_FAIL++))
fi

# router → 公网（验证 router 公网路由）
ROUTER_PUB=$(curl --proxy socks5h://127.0.0.1:28080 -s --connect-timeout 8 -o /dev/null -w "%{http_code}" https://www.baidu.com 2>/dev/null || echo "000")
if [ "$ROUTER_PUB" = "200" ]; then
    printf "  %-36s %s\n" "router → baidu.com" "$PASS"
    add_result "阶段一" "router → 公网" "通过" "HTTP $ROUTER_PUB"
    ((P1_PASS++))
else
    printf "  %-36s %s\n" "router → baidu.com" "$FAIL"
    add_result "阶段一" "router → 公网" "失败" "HTTP $ROUTER_PUB"
    ((P1_FAIL++))
fi

echo ""
echo "--- 阶段一结果: $P1_PASS 通过, $P1_FAIL 失败 ---"
echo ""

if [[ "$PHASE1_ONLY" == true ]]; then
    END_TIME=$(date +%s.%N)
    ELAPSED=$(echo "$END_TIME - $START_TIME" | bc)
    echo "总耗时: ${ELAPSED}s"
    exit 0
fi

# =========================================================================
# 阶段二：透明代理验证（LD_PRELOAD + ALL_PROXY）
# 验证 ALL_PROXY 自动路由、LD_PRELOAD 透明代理是否生效
# =========================================================================
echo "===== 阶段二：透明代理验证（LD_PRELOAD + ALL_PROXY 已生效）====="
echo ""

P2_PASS=0; P2_FAIL=0

if [ -z "$ALL_PROXY" ]; then
    echo "ALL_PROXY 未设置，跳过阶段二"
    echo "如需测试透明代理，请先执行: source ./box-proxy/activate.sh"
    echo ""
    P2_SKIP=true
else
    P2_SKIP=false

    # --- 2a. ALL_PROXY 自动路由 ---
    echo "--- ALL_PROXY 自动路由验证（curl 无 --proxy）---"

    # 虚拟网段
    VNET=$(curl -s --connect-timeout 8 -o /dev/null -w "%{http_code}" http://10.101.5.239 2>/dev/null || echo "000")
    if [ "$VNET" = "200" ]; then
        printf "  %-36s %s\n" "虚拟网段 10.101.5.239:80" "$PASS"
        add_result "阶段二" "ALL_PROXY 虚拟网段" "通过" "HTTP $VNET"
        ((P2_PASS++))
    else
        printf "  %-36s %s\n" "虚拟网段 10.101.5.239:80" "$FAIL"
        add_result "阶段二" "ALL_PROXY 虚拟网段" "失败" "HTTP $VNET"
        ((P2_FAIL++))
    fi

    # 公网
    PUB=$(curl -s --connect-timeout 8 -o /dev/null -w "%{http_code}" https://www.baidu.com 2>/dev/null || echo "000")
    if [ "$PUB" = "200" ]; then
        printf "  %-36s %s\n" "公网 baidu.com" "$PASS"
        add_result "阶段二" "ALL_PROXY 公网" "通过" "HTTP $PUB"
        ((P2_PASS++))
    else
        printf "  %-36s %s\n" "公网 baidu.com" "$FAIL"
        add_result "阶段二" "ALL_PROXY 公网" "失败" "HTTP $PUB"
        ((P2_FAIL++))
    fi

    # 本地直连
    LOC=$(curl -s --connect-timeout 3 -o /dev/null -w "%{http_code}" http://localhost:2280/api/config 2>/dev/null || echo "000")
    if [ "$LOC" = "200" ]; then
        printf "  %-36s %s\n" "本地 localhost:2280" "$PASS"
        add_result "阶段二" "ALL_PROXY 本地直连" "通过" "HTTP $LOC"
        ((P2_PASS++))
    else
        printf "  %-36s %s\n" "本地 localhost:2280" "$FAIL"
        add_result "阶段二" "ALL_PROXY 本地直连" "失败" "HTTP $LOC"
        ((P2_FAIL++))
    fi
    echo ""

    # --- 2b. LD_PRELOAD ---
    echo "--- LD_PRELOAD 透明代理验证 ---"
    if [ -n "$LD_PRELOAD" ]; then
        printf "  %-36s %s\n" "LD_PRELOAD 已设置" "$PASS"
        add_result "阶段二" "LD_PRELOAD" "通过" "$LD_PRELOAD"
        ((P2_PASS++))
    else
        printf "  %-36s %s\n" "LD_PRELOAD" "$FAIL"
        add_result "阶段二" "LD_PRELOAD" "失败" "未设置"
        ((P2_FAIL++))
    fi

    if [ "$ALL_PROXY" = "socks5h://127.0.0.1:28080" ]; then
        printf "  %-36s %s\n" "ALL_PROXY 正确" "$PASS"
        add_result "阶段二" "ALL_PROXY 配置" "通过" "$ALL_PROXY"
        ((P2_PASS++))
    else
        printf "  %-36s %s\n" "ALL_PROXY" "$FAIL"
        add_result "阶段二" "ALL_PROXY 配置" "失败" "值为 $ALL_PROXY"
        ((P2_FAIL++))
    fi

    echo ""
    echo "--- 阶段二结果: $P2_PASS 通过, $P2_FAIL 失败 ---"
    echo ""
fi

# =========================================================================
# 汇总
# =========================================================================
END_TIME=$(date +%s.%N)
ELAPSED=$(echo "$END_TIME - $START_TIME" | bc)

TOTAL_PASS=$((P1_PASS + P2_PASS))
TOTAL_FAIL=$((P1_FAIL + P2_FAIL))

echo "========================================="
echo "  验证汇总: $TOTAL_PASS 通过, $TOTAL_FAIL 失败"
echo "  阶段一（基础设施）: $P1_PASS 通过, $P1_FAIL 失败"
if [[ "$P2_SKIP" != true ]]; then
    echo "  阶段二（透明代理）: $P2_PASS 通过, $P2_FAIL 失败"
else
    echo "  阶段二（透明代理）: 跳过"
fi
echo "  总耗时: ${ELAPSED}s"
echo "========================================="

# =========================================================================
# 生成 Markdown 报告
# =========================================================================
if [[ "$GENERATE_REPORT" == true ]]; then
    REPORT_FILE="/workspace/health-check-report.md"
    {
        echo "# EasyTier-Trae 健康检查报告"
        echo ""
        echo "**检查时间**: $(date '+%Y-%m-%d %H:%M:%S')"
        echo "**总耗时**: ${ELAPSED}s"
        echo ""
        echo "## 阶段一：代理基础设施"
        echo ""
        echo "| 检查项 | 结果 | 详情 |"
        echo "|--------|------|------|"
        for r in "${RESULTS[@]}"; do
            IFS='|' read -r phase name status detail <<< "$r"
            if [ "$phase" = "阶段一" ]; then
                case "$status" in
                    通过) mark="[OK]" ;;
                    失败) mark="[FAIL]" ;;
                    超时) mark="[WARN]" ;;
                    *)    mark="[SKIP]" ;;
                esac
                echo "| $name | $mark | $detail |"
            fi
        done
        echo ""
        echo "## 阶段二：透明代理"
        echo ""
        echo "| 检查项 | 结果 | 详情 |"
        echo "|--------|------|------|"
        for r in "${RESULTS[@]}"; do
            IFS='|' read -r phase name status detail <<< "$r"
            if [ "$phase" = "阶段二" ]; then
                case "$status" in
                    通过) mark="[OK]" ;;
                    失败) mark="[FAIL]" ;;
                    超时) mark="[WARN]" ;;
                    *)    mark="[SKIP]" ;;
                esac
                echo "| $name | $mark | $detail |"
            fi
        done
        echo ""
        echo "## 汇总"
        echo ""
        echo "| 维度 | 通过 | 失败 |"
        echo "|------|------|------|"
        echo "| 阶段一（基础设施） | $P1_PASS | $P1_FAIL |"
        if [[ "$P2_SKIP" != true ]]; then
            echo "| 阶段二（透明代理） | $P2_PASS | $P2_FAIL |"
        else
            echo "| 阶段二（透明代理） | - | - (跳过) |"
        fi
        echo "| **总计** | **$TOTAL_PASS** | **$TOTAL_FAIL** |"
    } > "$REPORT_FILE"
    echo ""
    echo "报告已生成: $REPORT_FILE"
fi
