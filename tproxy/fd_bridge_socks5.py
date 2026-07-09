#!/usr/bin/env python3
"""
fd-bridge-socks5: SOCKS5 代理服务器
监听 UNIX socket，接收 gost 的 SOCKS5 连接请求
解析 SOCKS5 handshake 后，建立到 127.0.0.1:18080 HTTP 代理的 CONNECT 隧道

工作流程：
1. gost redirect 获取原始目标地址 (如 39.108.52.138:11010)
2. gost 通过 SOCKS5 连接到 fd-bridge-socks5 (UNIX socket)
3. fd-bridge-socks5 收到 SOCKS5 CONNECT 请求
4. fd-bridge-socks5 建立到 127.0.0.1:18080 的 TCP 连接
5. fd-bridge-socks5 向 18080 发送 HTTP CONNECT 请求
6. 隧道建立后透明转发
"""
import socket
import struct
import os
import sys
import signal
import select
import threading

SOCK_PATH = sys.argv[1] if len(sys.argv) > 1 else "/tmp/fd_bridge_socks5.sock"
PROXY_HOST = "127.0.0.1"
PROXY_PORT = 18080
BUFFER_SIZE = 65536

def socks5_handshake(conn):
    """处理 SOCKS5 握手"""
    # 读取版本和方法选择
    data = conn.recv(256)
    if not data or data[0] != 0x05:
        return None
    
    # 无需认证
    conn.sendall(b'\x05\x00')
    
    # 读取 CONNECT 请求
    data = conn.recv(256)
    if not data or data[0] != 0x05 or data[1] != 0x01:
        return None
    
    # 解析目标地址
    addr_type = data[3]
    if addr_type == 0x01:  # IPv4
        target_addr = f"{data[4]}.{data[5]}.{data[6]}.{data[7]}"
        target_port = struct.unpack('!H', data[8:10])[0]
    elif addr_type == 0x03:  # Domain
        domain_len = data[4]
        target_addr = data[5:5+domain_len].decode()
        target_port = struct.unpack('!H', data[5+domain_len:5+domain_len+2])[0]
    elif addr_type == 0x04:  # IPv6
        import socket as s
        target_addr = s.inet_ntop(s.AF_INET6, data[4:20])
        target_port = struct.unpack('!H', data[20:22])[0]
    else:
        return None
    
    return f"{target_addr}:{target_port}"

def http_connect(proxy_sock, target):
    """通过 HTTP CONNECT 建立隧道"""
    host, port = target.rsplit(':', 1)
    request = f"CONNECT {target} HTTP/1.1\r\nHost: {target}\r\n\r\n".encode()
    proxy_sock.sendall(request)
    
    # 读取响应
    response = b""
    while b"\r\n\r\n" not in response:
        chunk = proxy_sock.recv(4096)
        if not chunk:
            return False
        response += chunk
        if len(response) > 8192:
            return False
    
    # 检查 200 响应
    first_line = response.split(b"\r\n")[0]
    return b"200" in first_line

def relay(sock1, sock2):
    """双向透明转发"""
    try:
        while True:
            readable, _, _ = select.select([sock1, sock2], [], [], 120.0)
            if not readable:
                continue
            for s in readable:
                data = s.recv(BUFFER_SIZE)
                if not data:
                    return
                other = sock2 if s is sock1 else sock1
                other.sendall(data)
    except (ConnectionError, OSError):
        pass

def handle_client(client_sock):
    """处理单个客户端连接"""
    proxy_sock = None
    try:
        # SOCKS5 握手获取目标地址
        target = socks5_handshake(client_sock)
        if not target:
            client_sock.close()
            return
        
        # 通过 HTTP CONNECT 连接到 18080 代理
        proxy_sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        proxy_sock.connect((PROXY_HOST, PROXY_PORT))
        
        if not http_connect(proxy_sock, target):
            # 发送 SOCKS5 错误响应
            client_sock.sendall(b'\x05\x05\x00\x00\x01\x00\x00\x00\x00\x00')
            proxy_sock.close()
            client_sock.close()
            return
        
        # 发送 SOCKS5 成功响应
        client_sock.sendall(b'\x05\x00\x00\x01\x00\x00\x00\x00\x00\x00')
        
        # 透明转发
        relay(client_sock, proxy_sock)
    except (ConnectionError, OSError) as e:
        pass
    finally:
        client_sock.close()
        if proxy_sock:
            proxy_sock.close()

def main():
    if os.path.exists(SOCK_PATH):
        os.unlink(SOCK_PATH)
    
    server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    server.bind(SOCK_PATH)
    server.listen(100)
    os.chmod(SOCK_PATH, 0o777)
    
    signal.signal(signal.SIGTERM, lambda *a: (server.close(), os._exit(0)))
    signal.signal(signal.SIGINT, lambda *a: (server.close(), os._exit(0)))
    
    print(f"fd-bridge-socks5 listening on {SOCK_PATH}", flush=True)
    
    while True:
        try:
            client_sock, _ = server.accept()
            t = threading.Thread(target=handle_client, args=(client_sock,), daemon=True)
            t.start()
        except (ConnectionError, OSError) as e:
            print(f"accept error: {e}", flush=True)

if __name__ == "__main__":
    main()
