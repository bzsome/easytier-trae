#!/usr/bin/env python3
"""
SOCKS5 智能路由代理
监听 :10800，根据目标地址自动选择上游：
  - 虚拟网段 10.101.0.0/16  → EasyTier SOCKS5 (:10888)
  - 本地 127.0.0.0/8, ::1   → 直连
  - 其他                    → 沙箱 HTTP 代理 (:18080)

用法:
  python3 box-proxy/router.py              # 前台运行
  python3 box-proxy/router.py --daemon     # 后台运行
  python3 box-proxy/router.py --stop       # 停止
"""

import asyncio
import ipaddress
import os
import signal
import socket
import struct
import sys

VIRTUAL_NET = ipaddress.ip_network("10.101.0.0/16")
LOCAL_NETS = [
    ipaddress.ip_network("127.0.0.0/8"),
    ipaddress.ip_network("::1/128"),
]

UPSTREAM_SOCKS5 = ("127.0.0.1", 10888)   # EasyTier
UPSTREAM_HTTP = ("127.0.0.1", 18080)      # 沙箱 HTTP 代理
PID_FILE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "router.pid")


def _is_virtual_net(host: str) -> bool:
    try:
        return ipaddress.ip_address(host) in VIRTUAL_NET
    except ValueError:
        return False


def _is_local(host: str) -> bool:
    try:
        ip = ipaddress.ip_address(host)
        return any(ip in net for net in LOCAL_NETS)
    except ValueError:
        return False


async def _resolve(host: str) -> str | None:
    """异步解析域名，返回 IPv4 地址或 None。"""
    try:
        loop = asyncio.get_event_loop()
        info = await asyncio.wait_for(
            asyncio.to_thread(socket.getaddrinfo, host, None, socket.AF_INET, socket.SOCK_STREAM),
            timeout=5,
        )
        for fam, _, _, _, addr in info:
            if fam == socket.AF_INET:
                return addr[0]
        return None
    except Exception:
        return None


async def _pipe(reader: asyncio.StreamReader, writer: asyncio.StreamWriter, name: str):
    """单向数据转发。"""
    try:
        while True:
            data = await reader.read(65536)
            if not data:
                break
            writer.write(data)
            await writer.drain()
    except (asyncio.CancelledError, ConnectionResetError, BrokenPipeError):
        pass
    finally:
        try:
            writer.close()
            await writer.wait_closed()
        except Exception:
            pass


async def _connect_socks5(target_host: str, target_port: int) -> tuple[asyncio.StreamReader, asyncio.StreamWriter]:
    """通过 EasyTier SOCKS5 上游建立连接。"""
    reader, writer = await asyncio.wait_for(
        asyncio.open_connection(*UPSTREAM_SOCKS5),
        timeout=8,
    )
    # handshake: no auth
    writer.write(b"\x05\x01\x00")
    await writer.drain()
    resp = await asyncio.wait_for(reader.read(2), timeout=5)
    if resp != b"\x05\x00":
        writer.close()
        raise ConnectionError("SOCKS5 upstream handshake failed")

    # CONNECT
    try:
        ip = ipaddress.ip_address(target_host)
        if isinstance(ip, ipaddress.IPv4Address):
            addr_bytes = b"\x01" + ip.packed
        else:
            addr_bytes = b"\x04" + ip.packed
    except ValueError:
        addr_bytes = b"\x03" + struct.pack("!B", len(target_host)) + target_host.encode()

    writer.write(b"\x05\x01\x00" + addr_bytes + struct.pack("!H", target_port))
    await writer.drain()

    resp = await asyncio.wait_for(reader.read(10), timeout=5)
    if len(resp) < 2 or resp[1] != 0x00:
        writer.close()
        raise ConnectionError(f"SOCKS5 upstream CONNECT failed: {resp.hex()}")

    return reader, writer


async def _connect_http(target_host: str, target_port: int) -> tuple[asyncio.StreamReader, asyncio.StreamWriter]:
    """通过沙箱 HTTP 代理上游建立 CONNECT 隧道。"""
    reader, writer = await asyncio.wait_for(
        asyncio.open_connection(*UPSTREAM_HTTP),
        timeout=8,
    )
    req = f"CONNECT {target_host}:{target_port} HTTP/1.1\r\nHost: {target_host}:{target_port}\r\n\r\n"
    writer.write(req.encode())
    await writer.drain()

    # read response header
    status_line = await asyncio.wait_for(reader.readline(), timeout=5)
    if b"200" not in status_line:
        writer.close()
        raise ConnectionError(f"HTTP upstream CONNECT failed: {status_line.strip()}")

    # skip remaining headers
    while True:
        line = await asyncio.wait_for(reader.readline(), timeout=5)
        if line == b"\r\n":
            break

    return reader, writer


async def _handle_client(client_reader: asyncio.StreamReader, client_writer: asyncio.StreamWriter):
    """处理单个 SOCKS5 客户端连接。"""
    peer = client_writer.get_extra_info("peername")
    try:
        # ---- SOCKS5 handshake ----
        data = await asyncio.wait_for(client_reader.read(257), timeout=5)
        if len(data) < 3 or data[0] != 0x05:
            client_writer.close()
            return

        nmethods = data[1]
        methods = data[2:2 + nmethods]
        if 0x00 not in methods:
            client_writer.write(b"\x05\xff")
            await client_writer.drain()
            client_writer.close()
            return

        client_writer.write(b"\x05\x00")
        await client_writer.drain()

        # ---- SOCKS5 request ----
        data = await asyncio.wait_for(client_reader.read(512), timeout=5)
        if len(data) < 10 or data[0] != 0x05 or data[1] != 0x01:
            client_writer.write(b"\x05\x07\x00\x01\x00\x00\x00\x00\x00\x00")
            await client_writer.drain()
            client_writer.close()
            return

        atyp = data[3]
        idx = 4
        if atyp == 0x01:       # IPv4
            host = socket.inet_ntoa(data[idx:idx + 4])
            idx += 4
        elif atyp == 0x03:     # Domain
            length = data[idx]
            idx += 1
            host = data[idx:idx + length].decode()
            idx += length
        elif atyp == 0x04:     # IPv6
            host = socket.inet_ntop(socket.AF_INET6, data[idx:idx + 16])
            idx += 16
        else:
            client_writer.write(b"\x05\x08\x00\x01\x00\x00\x00\x00\x00\x00")
            await client_writer.drain()
            client_writer.close()
            return

        port = struct.unpack("!H", data[idx:idx + 2])[0]

        # ---- 路由决策 ----
        route = "unknown"
        try:
            if _is_local(host):
                # 直连本地
                upstream_reader, upstream_writer = await asyncio.wait_for(
                    asyncio.open_connection(host, port),
                    timeout=5,
                )
                route = "local"
            elif _is_virtual_net(host):
                # 虚拟网段 → EasyTier SOCKS5
                upstream_reader, upstream_writer = await _connect_socks5(host, port)
                route = "easytier"
            else:
                # 域名需要先解析再判断
                if atyp == 0x03:
                    resolved = await _resolve(host)
                    if resolved and _is_virtual_net(resolved):
                        upstream_reader, upstream_writer = await _connect_socks5(host, port)
                        route = "easytier-dns"
                    else:
                        upstream_reader, upstream_writer = await _connect_http(host, port)
                        route = "http"
                else:
                    upstream_reader, upstream_writer = await _connect_http(host, port)
                    route = "http"
        except Exception as e:
            client_writer.write(b"\x05\x05\x00\x01\x00\x00\x00\x00\x00\x00")
            await client_writer.drain()
            client_writer.close()
            print(f"[router] {peer} -> {host}:{port} [{route}] FAILED: {e}")
            return

        # ---- 回复客户端成功 ----
        client_writer.write(b"\x05\x00\x00\x01\x00\x00\x00\x00\x00\x00")
        await client_writer.drain()

        print(f"[router] {peer} -> {host}:{port} [{route}] OK")

        # ---- 双向转发 ----
        await asyncio.gather(
            _pipe(client_reader, upstream_writer, "c2u"),
            _pipe(upstream_reader, client_writer, "u2c"),
            return_exceptions=True,
        )

    except asyncio.TimeoutError:
        pass
    except Exception as e:
        print(f"[router] {peer} error: {e}")
    finally:
        try:
            client_writer.close()
            await client_writer.wait_closed()
        except Exception:
            pass


async def _start_server():
    server = await asyncio.start_server(_handle_client, "127.0.0.1", 10800)
    print(f"[router] SOCKS5 router listening on 127.0.0.1:10800")
    print(f"[router]   virtual -> {UPSTREAM_SOCKS5} (EasyTier)")
    print(f"[router]   public  -> {UPSTREAM_HTTP} (sandbox HTTP)")
    print(f"[router]   local   -> direct")
    async with server:
        await server.serve_forever()


def _daemonize():
    """后台运行。"""
    pid = os.fork()
    if pid > 0:
        sys.exit(0)
    os.setsid()
    pid = os.fork()
    if pid > 0:
        sys.exit(0)
    os.umask(0)
    sys.stdout.flush()
    sys.stderr.flush()
    with open("/dev/null", "r") as f:
        os.dup2(f.fileno(), sys.stdin.fileno())
    with open("/dev/null", "a+") as f:
        os.dup2(f.fileno(), sys.stdout.fileno())
        os.dup2(f.fileno(), sys.stderr.fileno())


def _write_pid():
    with open(PID_FILE, "w") as f:
        f.write(str(os.getpid()))


def _read_pid() -> int | None:
    try:
        with open(PID_FILE) as f:
            return int(f.read().strip())
    except Exception:
        return None


def _stop():
    pid = _read_pid()
    if pid is None:
        print("[router] not running")
        return
    try:
        os.kill(pid, signal.SIGTERM)
        print(f"[router] stopped (pid={pid})")
    except ProcessLookupError:
        print("[router] not running")
    finally:
        if os.path.exists(PID_FILE):
            os.remove(PID_FILE)


def main():
    if "--stop" in sys.argv:
        _stop()
        return

    if "--daemon" in sys.argv:
        _daemonize()

    _write_pid()

    # 清理旧 PID 文件
    old_pid = _read_pid()
    if old_pid and old_pid != os.getpid():
        try:
            os.kill(old_pid, 0)
            print(f"[router] already running (pid={old_pid})")
            sys.exit(1)
        except ProcessLookupError:
            pass

    try:
        asyncio.run(_start_server())
    finally:
        if os.path.exists(PID_FILE):
            os.remove(PID_FILE)


if __name__ == "__main__":
    main()
