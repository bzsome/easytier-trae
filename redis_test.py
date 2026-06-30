"""
通过 HTTP 代理 CONNECT 隧道连接 Redis 并测试。
沙箱封锁直连，但允许走 127.0.0.1:18080 HTTP 代理的 CONNECT 隧道。
"""
import socket
import sys

REDIS_HOST = "www.bzchao.com"
REDIS_PORT = 6379
REDIS_PASS = "2026asdf"
PROXY_HOST = "127.0.0.1"
PROXY_PORT = 18080

def encode_cmd(*args):
    """正确编码 RESP 数组命令"""
    parts = [b"*" + str(len(args)).encode() + b"\r\n"]
    for a in args:
        a = a.encode() if isinstance(a, str) else a
        parts.append(b"$" + str(len(a)).encode() + b"\r\n" + a + b"\r\n")
    return b"".join(parts)

def send_recv(sock, cmd_bytes, timeout=8):
    sock.sendall(cmd_bytes)
    sock.settimeout(timeout)
    buf = b""
    try:
        while True:
            chunk = sock.recv(4096)
            if not chunk:
                break
            buf += chunk
            # bulk string 需读完整长度；简单策略：读到无新数据
            if buf.endswith(b"\r\n") and not buf.startswith(b"$"):
                break
            if buf.startswith(b"$") and b"\r\n" in buf:
                # 解析 bulk string 长度
                first_line = buf.split(b"\r\n", 1)[0]
                try:
                    n = int(first_line[1:])
                    if n >= 0:
                        # 期望总长 = len(first_line)+2 + n + 2
                        needed = len(first_line) + 2 + n + 2
                        if len(buf) >= needed:
                            break
                except ValueError:
                    break
    except socket.timeout:
        pass
    return buf

def main():
    print(f"=== 1. 通过代理 {PROXY_HOST}:{PROXY_PORT} 建立到 {REDIS_HOST}:{REDIS_PORT} 的 CONNECT 隧道 ===")
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    s.settimeout(10)
    try:
        s.connect((PROXY_HOST, PROXY_PORT))
    except Exception as e:
        print(f"连接代理失败: {e}")
        return

    connect_req = (
        f"CONNECT {REDIS_HOST}:{REDIS_PORT} HTTP/1.1\r\n"
        f"Host: {REDIS_HOST}:{REDIS_PORT}\r\n"
        f"Proxy-Connection: keep-alive\r\n\r\n"
    ).encode()
    s.sendall(connect_req)

    # 读代理响应
    resp = b""
    while b"\r\n\r\n" not in resp:
        chunk = s.recv(4096)
        if not chunk:
            break
        resp += chunk
    print("代理响应:")
    print(resp.decode(errors="replace").strip())

    if b"200" not in resp.split(b"\r\n")[0]:
        print("代理隧道建立失败")
        s.close()
        return

    print("\n=== 2. PING ===")
    r = send_recv(s, encode_cmd("PING"))
    print("PING ->", r.decode(errors="replace").strip())

    print("\n=== 3. AUTH ===")
    r = send_recv(s, encode_cmd("AUTH", REDIS_PASS))
    print("AUTH ->", r.decode(errors="replace").strip())

    print("\n=== 4. INFO server (部分) ===")
    info_cmd = b"*2\r\n$4\r\nINFO\r\n$6\r\nserver\r\n"
    s.sendall(info_cmd)
    s.settimeout(8)
    buf = b""
    try:
        while True:
            chunk = s.recv(8192)
            if not chunk:
                break
            buf += chunk
            # INFO 是 bulk string，读到足够内容
            if len(buf) > 500:
                break
    except socket.timeout:
        pass
    # 解析 bulk string
    text = buf.decode(errors="replace")
    lines = text.split("\r\n")
    for line in lines:
        if any(k in line for k in ["redis_version", "redis_mode", "os", "tcp_port", "uptime_in_days", "run_id"]):
            print("  ", line)

    print("\n=== 5. DBSIZE ===")
    r = send_recv(s, encode_cmd("DBSIZE"))
    print("DBSIZE ->", r.decode(errors="replace").strip())

    print("\n=== 6. CONFIG GET maxmemory (测试权限) ===")
    r = send_recv(s, encode_cmd("CONFIG", "GET", "maxmemory"))
    print("CONFIG GET maxmemory ->", r.decode(errors="replace").strip())

    print("\n=== 7. SET / GET 测试 ===")
    r = send_recv(s, encode_cmd("SET", "trae_test", "hello_from_trae"))
    print("SET trae_test ->", r.decode(errors="replace").strip())

    r = send_recv(s, encode_cmd("GET", "trae_test"))
    print("GET trae_test ->", r.decode(errors="replace").strip())

    print("\n=== 8. DEL 清理 ===")
    r = send_recv(s, encode_cmd("DEL", "trae_test"))
    print("DEL trae_test ->", r.decode(errors="replace").strip())

    s.close()
    print("\n=== 测试完成 ===")

if __name__ == "__main__":
    main()
