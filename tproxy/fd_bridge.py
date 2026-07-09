#!/usr/bin/env python3
"""
fd-bridge: 将 UNIX socket 连接桥接到 TCP fd (127.0.0.1:18080)
每个 UNIX socket 客户端连接会创建一个新的 TCP 连接到 18080
"""
import socket
import socketserver
import struct
import os
import signal
import sys
import select
import threading

SOCK_PATH = sys.argv[1] if len(sys.argv) > 1 else "/tmp/fd_bridge.sock"
PROXY_HOST = "127.0.0.1"
PROXY_PORT = 18080

class BridgeHandler(socketserver.BaseRequestHandler):
    def handle(self):
        try:
            # 为每个连接创建新的 TCP 连接到代理
            tcp_sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            tcp_sock.connect((PROXY_HOST, PROXY_PORT))
            tcp_sock.setblocking(False)
            self.request.setblocking(False)
            
            BUFFER_SIZE = 65536
            while True:
                readable, _, _ = select.select(
                    [self.request, tcp_sock], [], [], 30.0)
                if not readable:
                    continue
                    
                for s in readable:
                    if s is self.request:
                        data = self.request.recv(BUFFER_SIZE)
                        if not data:
                            return
                        tcp_sock.sendall(data)
                    elif s is tcp_sock:
                        data = tcp_sock.recv(BUFFER_SIZE)
                        if not data:
                            return
                        self.request.sendall(data)
        except (ConnectionError, OSError):
            pass
        finally:
            self.request.close()
            tcp_sock.close()

class BridgeServer(socketserver.UnixStreamServer):
    allow_reuse_address = True
    request_queue_size = 100

def main():
    # 清理旧 socket
    if os.path.exists(SOCK_PATH):
        os.unlink(SOCK_PATH)
    
    server = BridgeServer(SOCK_PATH, BridgeHandler)
    signal.signal(signal.SIGTERM, lambda *a: (server.shutdown(), os._exit(0)))
    signal.signal(signal.SIGINT, lambda *a: (server.shutdown(), os._exit(0)))
    server.serve_forever()

if __name__ == "__main__":
    main()
