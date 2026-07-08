#!/bin/bash
# 网络连通性测试脚本
# 检测两类代理是否正常：公网（HTTP 代理）+ 虚拟网段（EasyTier）
# 所有测试均通过项目实现的代理链路进行，不测试无代理直连（no-tun 模式下不可用）
# 用法: bash box-proxy/test.sh

set -e
cd "$(dirname "$0")/.."

# 颜色输出
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

PASS="${GREEN}通过${NC}"
FAIL="${RED}失败${NC}"
WARN="${YELLOW}超时${NC}"

TIMEOUT=10

print_result() {
    local name="$1"
    local result="$2"
    printf "  %-36s %s\n" "$name" "$result"
}

echo "===== 网络连通性测试 ====="
echo ""

# ---------- 公网测试（通过沙箱 HTTP 代理 :18080） ----------
echo "--- 公网（HTTP 代理: 127.0.0.1:18080）---"

# 百度
if curl --proxy http://127.0.0.1:18080 -s --connect-timeout "$TIMEOUT" -o /dev/null -w "%{http_code}" https://www.baidu.com 2>/dev/null | grep -q "200"; then
    BAIDU_TIME=$(curl --proxy http://127.0.0.1:18080 -s --connect-timeout "$TIMEOUT" -o /dev/null -w "%{time_total}" https://www.baidu.com 2>/dev/null)
    print_result "baidu.com" "${PASS} (${BAIDU_TIME}s)"
else
    print_result "baidu.com" "$FAIL"
fi

# QQ
QQ_CODE=$(curl --proxy http://127.0.0.1:18080 -s --connect-timeout "$TIMEOUT" -o /dev/null -w "%{http_code}" https://www.qq.com 2>/dev/null || echo "000")
if [ "$QQ_CODE" = "200" ] || [ "$QQ_CODE" = "301" ] || [ "$QQ_CODE" = "302" ]; then
    print_result "qq.com" "$PASS"
else
    print_result "qq.com" "${FAIL} (HTTP ${QQ_CODE})"
fi

echo ""

# ---------- 虚拟网络测试（通过 EasyTier SOCKS5 :10888） ----------
echo "--- 虚拟网段（EasyTier SOCKS5: 127.0.0.1:10888）---"

# 注意：EasyTier 使用 --no-tun 模式，ICMP ping 和无代理直连均不可用
# 必须通过 SOCKS5 代理访问虚拟网段

# curl HTTP 测试（通过 SOCKS5 代理）
if curl --proxy socks5h://127.0.0.1:10888 -s --connect-timeout 5 -o /dev/null -w "%{http_code}" http://10.101.5.239 2>/dev/null | grep -q "200"; then
    print_result "10.101.5.239:80 (SOCKS5)" "$PASS"
else
    print_result "10.101.5.239:80 (SOCKS5)" "$WARN"
fi

# curl HTTP 测试（通过 router :28080 统一入口自动路由）
if curl --proxy socks5h://127.0.0.1:28080 -s --connect-timeout 5 -o /dev/null -w "%{http_code}" http://10.101.5.239 2>/dev/null | grep -q "200"; then
    print_result "10.101.5.239:80 (router)" "$PASS"
else
    print_result "10.101.5.239:80 (router)" "$WARN"
fi

echo ""
echo "===== 测试完成 ====="
