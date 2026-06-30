"""
向 Redis 写入多种类型的测试数据。
通过沙箱 HTTP 代理 CONNECT 隧道连接。
"""
import socket

REDIS_HOST = "www.bzchao.com"
REDIS_PORT = 6379
REDIS_PASS = "2026asdf"
PROXY_HOST = "127.0.0.1"
PROXY_PORT = 18080


def encode_cmd(*args):
    parts = [b"*" + str(len(args)).encode() + b"\r\n"]
    for a in args:
        if isinstance(a, int):
            a = str(a).encode()
        elif isinstance(a, str):
            a = a.encode()
        parts.append(b"$" + str(len(a)).encode() + b"\r\n" + a + b"\r\n")
    return b"".join(parts)


class RedisConn:
    def __init__(self, sock):
        self.sock = sock
        self.buf = b""

    def _read_more(self):
        self.sock.settimeout(8)
        chunk = self.sock.recv(8192)
        if not chunk:
            raise ConnectionError("连接关闭")
        self.buf += chunk

    def read_reply(self):
        # 确保至少有一个 \r\n
        while b"\r\n" not in self.buf:
            self._read_more()
        first, _, rest = self.buf.partition(b"\r\n")
        self.buf = rest
        t = first[:1]
        if t == b"+":  # simple string
            return first[1:].decode()
        if t == b"-":  # error
            return Exception(first[1:].decode())
        if t == b":":  # integer
            return int(first[1:])
        if t == b"$":  # bulk string
            n = int(first[1:])
            if n == -1:
                return None
            while len(self.buf) < n + 2:
                self._read_more()
            data = self.buf[:n]
            self.buf = self.buf[n + 2:]
            return data.decode(errors="replace")
        if t == b"*":  # array
            n = int(first[1:])
            if n == -1:
                return None
            arr = []
            for _ in range(n):
                arr.append(self.read_reply())
            return arr
        return first.decode(errors="replace")

    def cmd(self, *args):
        self.sock.sendall(encode_cmd(*args))
        return self.read_reply()


def connect():
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    s.settimeout(10)
    s.connect((PROXY_HOST, PROXY_PORT))
    req = (
        f"CONNECT {REDIS_HOST}:{REDIS_PORT} HTTP/1.1\r\n"
        f"Host: {REDIS_HOST}:{REDIS_PORT}\r\n"
        f"Proxy-Connection: keep-alive\r\n\r\n"
    ).encode()
    s.sendall(req)
    resp = b""
    while b"\r\n\r\n" not in resp:
        resp += s.recv(4096)
    assert b"200" in resp.split(b"\r\n")[0], f"代理失败: {resp!r}"
    c = RedisConn(s)
    c.cmd("AUTH", REDIS_PASS)
    return c


def main():
    c = connect()
    print("=== 已连接并认证 ===\n")

    # 前缀统一，便于后续查询/清理
    P = "trae:test:"

    # 先清理可能残留的旧测试数据
    old_keys = c.cmd("KEYS", f"{P}*")
    if isinstance(old_keys, list) and old_keys:
        for k in old_keys:
            c.cmd("DEL", k)
        print(f"(已清理 {len(old_keys)} 个旧 trae:test:* key)\n")

    print("--- 1. String 类型 ---")
    data = {
        f"{P}str:hello": "Hello Redis from Trae!",
        f"{P}str:counter": "100",
        f"{P}str:user:1001": "Alice",
        f"{P}str:user:1002": "Bob",
        f"{P}str:json": '{"id":1,"name":"测试","tags":["a","b"]}',
    }
    for k, v in data.items():
        print(f"  SET {k} = {v!r} -> {c.cmd('SET', k, v)}")

    print("\n--- 2. List 类型 ---")
    c.cmd("DEL", f"{P}list:tasks")
    for item in ["task1", "task2", "task3", "task4"]:
        r = c.cmd("RPUSH", f"{P}list:tasks", item)
    print(f"  RPUSH {P}list:tasks task1..task4")
    print(f"  LRANGE -> {c.cmd('LRANGE', f'{P}list:tasks', 0, -1)}")
    print(f"  LLEN   -> {c.cmd('LLEN', f'{P}list:tasks')}")

    print("\n--- 3. Hash 类型 ---")
    c.cmd("DEL", f"{P}hash:user:1001")
    fields = {"name": "Alice", "age": "28", "city": "Shanghai", "email": "alice@example.com"}
    for f, v in fields.items():
        c.cmd("HSET", f"{P}hash:user:1001", f, v)
    print(f"  HSET {P}hash:user:1001 (4 fields)")
    print(f"  HGETALL -> {c.cmd('HGETALL', f'{P}hash:user:1001')}")
    print(f"  HLEN    -> {c.cmd('HLEN', f'{P}hash:user:1001')}")

    print("\n--- 4. Set 类型 ---")
    c.cmd("DEL", f"{P}set:tags")
    for tag in ["python", "redis", "test", "trae", "cloud"]:
        c.cmd("SADD", f"{P}set:tags", tag)
    print(f"  SADD {P}set:tags (5 members)")
    print(f"  SMEMBERS -> {c.cmd('SMEMBERS', f'{P}set:tags')}")
    print(f"  SCARD    -> {c.cmd('SCARD', f'{P}set:tags')}")

    print("\n--- 5. Sorted Set 类型 ---")
    c.cmd("DEL", f"{P}zset:leaderboard")
    members = [("Alice", "100"), ("Bob", "85"), ("Charlie", "92"), ("David", "78"), ("Eve", "96")]
    for m, score in members:
        c.cmd("ZADD", f"{P}zset:leaderboard", score, m)
    print(f"  ZADD {P}zset:leaderboard (5 members with scores)")
    print(f"  ZRANGE (with scores) -> {c.cmd('ZRANGE', f'{P}zset:leaderboard', 0, -1, 'WITHSCORES')}")
    print(f"  ZCARD                -> {c.cmd('ZCARD', f'{P}zset:leaderboard')}")

    print("\n--- 6. 带 TTL 的 key (30秒过期) ---")
    c.cmd("SET", f"{P}ttl:temp", "I will expire in 30s")
    c.cmd("EXPIRE", f"{P}ttl:temp", 30)
    print(f"  SET {P}ttl:temp + EXPIRE 30")
    print(f"  TTL -> {c.cmd('TTL', f'{P}ttl:temp')} 秒")

    print("\n--- 7. INCR 计数器 ---")
    c.cmd("DEL", f"{P}counter:visits")
    for _ in range(5):
        c.cmd("INCR", f"{P}counter:visits")
    print(f"  INCR {P}counter:visits x5 -> {c.cmd('GET', f'{P}counter:visits')}")

    print("\n--- 8. 写入完成统计 ---")
    print(f"  trae:test:* 相关 key 数量 (SCAN 粗略):")
    # 用 KEYS 简单统计（数据量小可接受）
    keys = c.cmd("KEYS", f"{P}*")
    if isinstance(keys, list):
        print(f"  共写入 {len(keys)} 个 key:")
        for k in sorted(keys):
            t = c.cmd("TYPE", k)
            print(f"    [{t}] {k}")
    else:
        print(f"  KEYS 返回: {keys}")

    print("\n=== 写入完成 ===")


if __name__ == "__main__":
    main()
