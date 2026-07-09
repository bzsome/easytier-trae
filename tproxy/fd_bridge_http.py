#!/usr/bin/env python3
"""
fd-bridge-http: HTTP CONNECT 代理
监听 UNIX socket，对每个收到的 TCP 连接充当 HTTP CONNECT 代理
从 fd-bridge 获取的数据是 gost 的 http connector 发来的 CONNECT 请求
转发到 127.0.0.1:18080 HTTP 代理
"""
import socket
import os
import signal
import sys
import select
import threading

SOCK_PATH = sys.argv[1] if len(sys.argv) > 1 else "/tmp/fd_bridge.sock"
PROXY_HOST = "127.0.0.1"
PROXY_PORT = 18080
BUFFER_SIZE = 65536

def handle_client(client_sock, bridge_sock):
    """在 client 和 bridge 之间透明转发 TCP 数据"""
    try:
        while True:
            readable, _, _ = select.select([client_sock, bridge_sock], [], [], 60.0)
            if not readable:
                continue
            for s in readable:
                data = s.recv(BUFFER_SIZE)
                if not data:
                    return
                if s is client_sock:
                    bridge_sock.sendall(data)
                else:
                    client_sock.sendall(data)
    except (ConnectionError, OSError):
        pass
    finally:
        client_sock.close()
        bridge_sock.close()

def main():
    if os.path.exists(SOCK_PATH):
        os.unlink(SOCK_PATH)
    
    server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    server.bind(SOCK_PATH)
    server.listen(100)
    os.chmod(SOCK_PATH, 0o777)  # 确保所有用户可访问
    
    signal.signal(signal.SIGTERM, lambda *a: (server.close(), os._exit(0)))
    signal.signal(signal.SIGINT, lambda *a: (server.close(), os._exit(0)))
    
    print(f"fd-bridge-http listening on {SOCK_PATH}", flush=True)
    
    while True:
        try:
            client_sock, _ = server.accept()
            # 为每个连接创建到 18080 HTTP 代理的 TCP 连接
            bridge_sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            bridge_sock.connect((PROXY_HOST, PROXY_PORT))
            
            t = threading.Thread(target=handle_client, args=(client_sock, bridge_sock), daemon=True)
            t.start()
        except (ConnectionError, OSError) as e:
            print(f"accept error: {e}", flush=True)

if __name__ == "__main__":
    main()
