#!/usr/bin/env python3
"""
tproxy-gateway: 轻量级透明代理网关 (select 多路复用版)
监听指定端口，从 SO_ORIGINAL_DST 获取原始目标地址，
通过 HTTP CONNECT 隧道转发到 127.0.0.1:18080。

链路: iptables REDIRECT → SO_ORIGINAL_DST → HTTP CONNECT → 18080 → 远程
比 gost 方案简化: 去掉 gost + SOCKS5 bridge + fd-bridge，单个 Python 进程搞定
"""
import socket
import struct
import os
import sys
import signal
import select
import time

LISTEN_PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 18080
PROXY_HOST = "127.0.0.1"
PROXY_PORT = 18080
BUFFER_SIZE = 65536

# 全局 fd → info 映射
# 每个客户端有两个 fd: client_sock 和 proxy_sock
# 映射: fd → { "peer": other_fd, "type": "client"|"proxy" }
fd_map = {}

def get_original_dst(client_sock):
    SO_ORIGINAL_DST = 80
    try:
        dst_bytes = client_sock.getsockopt(socket.SOL_IP, SO_ORIGINAL_DST, 16)
        port = struct.unpack('!H', dst_bytes[2:4])[0]
        addr = socket.inet_ntoa(dst_bytes[4:8])
        return f"{addr}:{port}"
    except Exception:
        return None

def http_connect(proxy_sock, target):
    request = f"CONNECT {target} HTTP/1.1\r\nHost: {target}\r\nProxy-Connection: keep-alive\r\n\r\n".encode()
    proxy_sock.sendall(request)
    response = b""
    while b"\r\n\r\n" not in response:
        chunk = proxy_sock.recv(4096)
        if not chunk:
            return False
        response += chunk
        if len(response) > 8192:
            return False
    return b"200" in response.split(b"\r\n")[0]

def main():
    server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    server.bind(("0.0.0.0", LISTEN_PORT))
    server.listen(200)
    server.setblocking(False)

    signal.signal(signal.SIGTERM, lambda *a: (server.close(), os._exit(0)))
    signal.signal(signal.SIGINT, lambda *a: (server.close(), os._exit(0)))
    
    import sys as _sys
    _sys.stderr.write(f"tproxy-gateway listening on :{LISTEN_PORT}\n")
    _sys.stderr.write(f"upstream: {PROXY_HOST}:{PROXY_PORT}\n")
    _sys.stderr.flush()

    all_fds = [server]
    counters = {"conns": 0, "active": 0}

    while True:
        try:
            readable, _, exceptional = select.select(all_fds, [], all_fds, 1.0)
        except (ValueError, OSError):
            # 清理无效 fd
            broken = [fd for fd in all_fds if fd not in fd_map and fd != server]
            for fd in broken:
                try:
                    all_fds.remove(fd)
                except ValueError:
                    pass
            continue

        for fd in exceptional:
            close_pair(fd)

        for fd in readable:
            if fd is server:
                try:
                    client_sock, client_addr = server.accept()
                    client_sock.setblocking(False)
                    
                    target = get_original_dst(client_sock)
                    if not target:
                        client_sock.close()
                        continue
                    
                    proxy_sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
                    proxy_sock.setblocking(True)
                    proxy_sock.connect((PROXY_HOST, PROXY_PORT))
                    
                    if not http_connect(proxy_sock, target):
                        client_sock.close()
                        proxy_sock.close()
                        continue
                    
                    proxy_sock.setblocking(False)
                    
                    client_sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
                    proxy_sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
                    
                    client_fileno = client_sock.fileno()
                    proxy_fileno = proxy_sock.fileno()
                    fd_map[client_fileno] = {"peer": proxy_fileno, "type": "client", "target": target}
                    fd_map[proxy_fileno] = {"peer": client_fileno, "type": "proxy", "target": target}
                    all_fds.append(client_sock)
                    all_fds.append(proxy_sock)
                    
                    counters["conns"] += 1
                    counters["active"] += 1
                    _sys.stderr.write(f"[{counters['conns']}] {client_addr} → {target}\n")
                    _sys.stderr.flush()
                except (ConnectionError, OSError):
                    continue
            else:
                try:
                    data = fd.recv(BUFFER_SIZE)
                    if not data:
                        close_pair(fd)
                        continue
                    
                    info = fd_map.get(fd.fileno())
                    if info:
                        peer_fd = None
                        for f in all_fds:
                            if f.fileno() == info["peer"]:
                                peer_fd = f
                                break
                        if peer_fd:
                            peer_fd.sendall(data)
                except (ConnectionError, OSError):
                    close_pair(fd)

def close_pair(fd):
    fileno = fd.fileno()
    info = fd_map.pop(fileno, None)
    if info:
        peer_fileno = info["peer"]
        fd_map.pop(peer_fileno, None)
        
        for f in list(all_fds):
            if f.fileno() in (fileno, peer_fileno):
                try:
                    f.close()
                except OSError:
                    pass
                if f in all_fds:
                    all_fds.remove(f)
        
        counters["active"] -= 1

if __name__ == "__main__":
    main()
