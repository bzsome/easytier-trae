"""
EasyTier 本地 TCP 桥接器：通过沙箱 HTTP 代理的 CONNECT 隧道，
把本地端口转发到远程 peer，让 easytier-core 能在沙箱内连接 peers。

每个 (本地端口, 远程host, 远程port) 启动一个转发线程。
easytier 连接本地端口 -> 我们通过 HTTP CONNECT 建立到远程的隧道 -> 双向转发字节。
"""
import socket
import threading
import select
import sys

PROXY_HOST = "127.0.0.1"
PROXY_PORT = 18080

# 桥接映射: 本地端口 -> (远程host, 远程端口)
# 仅 TCP peer 可桥接；UDP peer 无法走 HTTP CONNECT 隧道
# WS peer 也是 TCP 之上的，可桥接
BRIDGES = {
    11001: ("39.108.52.138", 11010),
    11002: ("et.sbgov.cn", 11010),
    11003: ("et2.sbgov.cn", 11010),
    11004: ("ros.scpsl.com.cn", 11010),
    11005: ("225284.xyz", 11010),
    11008: ("et.bzchao.com", 11011),
}

# 统计
stats = {port: {"accepted": 0, "active": 0, "bytes_up": 0, "bytes_down": 0} for port in BRIDGES}
stats_lock = threading.Lock()


def log(port, msg):
    print(f"[bridge:{port}] {msg}", flush=True)


def open_tunnel_via_proxy(remote_host, remote_port, timeout=10):
    """通过 HTTP CONNECT 建立到远程的 TCP 隧道，返回已就绪的 socket"""
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    s.settimeout(timeout)
    s.connect((PROXY_HOST, PROXY_PORT))
    req = (
        f"CONNECT {remote_host}:{remote_port} HTTP/1.1\r\n"
        f"Host: {remote_host}:{remote_port}\r\n"
        f"Proxy-Connection: keep-alive\r\n\r\n"
    ).encode()
    s.sendall(req)
    resp = b""
    while b"\r\n\r\n" not in resp:
        chunk = s.recv(4096)
        if not chunk:
            raise ConnectionError("代理无响应")
        resp += chunk
    first_line = resp.split(b"\r\n", 1)[0]
    if b"200" not in first_line:
        raise ConnectionError(f"代理拒绝: {first_line!r}")
    s.settimeout(None)
    return s


def forward(a, b):
    """双向转发字节"""
    try:
        while True:
            r, _, _ = select.select([a, b], [], [])
            for s in r:
                data = s.recv(65536)
                if not data:
                    return
                other = b if s is a else a
                other.sendall(data)
    except Exception:
        pass
    finally:
        try: a.close()
        except: pass
        try: b.close()
        except: pass


def handle_client(client_sock, local_port, remote_host, remote_port):
    remote = remote_host
    # DNS 预解析（避免代理侧 DNS 问题；代理侧也会再解析）
    try:
        ip = socket.gethostbyname(remote_host)
        remote = ip
    except Exception:
        pass

    try:
        tunnel = open_tunnel_via_proxy(remote, remote_port)
    except Exception as e:
        log(local_port, f"建立隧道失败 -> {remote_host}:{remote_port}: {e}")
        try: client_sock.close()
        except: pass
        with stats_lock:
            stats[local_port]["active"] = max(0, stats[local_port]["active"] - 1)
        return

    log(local_port, f"隧道建立 -> {remote_host}:{remote_port}")
    forward(client_sock, tunnel)
    log(local_port, f"连接关闭 <- {remote_host}:{remote_port}")
    with stats_lock:
        stats[local_port]["active"] = max(0, stats[local_port]["active"] - 1)


def start_bridge(local_port, remote_host, remote_port):
    srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind(("0.0.0.0", local_port))
    srv.listen(64)
    log(local_port, f"监听 0.0.0.0:{local_port} -> {remote_host}:{remote_port}")

    def loop():
        while True:
            try:
                client_sock, addr = srv.accept()
            except Exception:
                break
            with stats_lock:
                stats[local_port]["accepted"] += 1
                stats[local_port]["active"] += 1
            t = threading.Thread(
                target=handle_client,
                args=(client_sock, local_port, remote_host, remote_port),
                daemon=True,
            )
            t.start()

    threading.Thread(target=loop, daemon=True).start()


def stats_loop():
    import time
    while True:
        time.sleep(20)
        with stats_lock:
            print(f"\n[stats] {time.strftime('%H:%M:%S')}", flush=True)
            for p, s in stats.items():
                print(f"  :{p} accepted={s['accepted']} active={s['active']}", flush=True)


def main():
    print(f"=== EasyTier TCP 桥接器启动 ===")
    print(f"HTTP 代理: {PROXY_HOST}:{PROXY_PORT}")
    print(f"桥接数: {len(BRIDGES)}\n")

    for local_port, (remote_host, remote_port) in BRIDGES.items():
        try:
            start_bridge(local_port, remote_host, remote_port)
        except Exception as e:
            log(local_port, f"启动失败: {e}")

    threading.Thread(target=stats_loop, daemon=True).start()
    print("\n桥接器运行中，等待 easytier 连接... (Ctrl+C 退出)")
    try:
        while True:
            import time
            time.sleep(3600)
    except KeyboardInterrupt:
        print("\n退出")


if __name__ == "__main__":
    main()
