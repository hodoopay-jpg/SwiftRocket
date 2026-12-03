#!/usr/bin/env python3
"""
SOCKS5 UDP ASSOCIATE test client.

python 标准库没有现成的 SOCKS5 UDP 客户端，这里手写协议：

  1. TCP 连接代理，握手（无需认证）
  2. CMD=0x03 (UDP ASSOCIATE)，拿到中继地址
  3. 向中继地址发 UDP 包，包头为
        RSV(2) FRAG(1) ATYP(1) DST.ADDR DST.PORT + PAYLOAD
  4. 收包时同样剥掉包头

用法: udp_socks_test.py <proxy_host> <proxy_port> <target_host> <target_port> [payload]
"""
import socket
import struct
import sys


def read_exactly(sock, n):
    buf = b""
    while len(buf) < n:
        chunk = sock.recv(n - len(buf))
        if not chunk:
            raise ConnectionError("TCP 连接被关闭")
        buf += chunk
    return buf


def udp_associate(proxy_host, proxy_port):
    """建立 SOCKS5 UDP 会话，返回 (TCP 控制连接, 中继地址)。"""
    control = socket.create_connection((proxy_host, proxy_port), timeout=10)

    # 握手：VER=5, NMETHODS=1, METHODS=[0x00 无认证]
    control.sendall(b"\x05\x01\x00")
    if read_exactly(control, 2) != b"\x05\x00":
        raise ConnectionError("握手被拒绝")

    # UDP ASSOCIATE，DST.ADDR/DST.PORT 全 0 表示不限定来源
    control.sendall(b"\x05\x03\x00\x01" + bytes(4) + struct.pack("!H", 0))
    reply = read_exactly(control, 10)
    if reply[1] != 0x00:
        raise ConnectionError(f"UDP ASSOCIATE 失败，REP={reply[1]}")

    atyp = reply[3]
    if atyp == 0x01:
        relay_ip = socket.inet_ntoa(reply[4:8])
    elif atyp == 0x04:
        relay_ip = socket.inet_ntop(socket.AF_INET6, reply[4:20])
    else:
        raise ConnectionError(f"不支持的中继地址类型 {atyp}")
    relay_port = struct.unpack("!H", reply[8:10])[0]

    if relay_ip == "0.0.0.0":
        relay_ip = proxy_host
    return control, (relay_ip, relay_port)


def build_udp_header(host, port):
    """RSV(2) + FRAG(1) + ATYP(1) + ADDR + PORT"""
    if ":" in host:
        return b"\x00\x00\x00\x04" + socket.inet_pton(socket.AF_INET6, host) + struct.pack("!H", port)
    try:
        return b"\x00\x00\x00\x01" + socket.inet_aton(host) + struct.pack("!H", port)
    except OSError:
        raw = host.encode()
        return b"\x00\x00\x00\x03" + bytes([len(raw)]) + raw + struct.pack("!H", port)


def strip_udp_header(data):
    """剥掉 RSV(2) FRAG(1) ATYP(1) ADDR PORT(2)，返回 (payload, host, port)。"""
    atyp = data[3]
    if atyp == 0x01:
        offset = 4 + 4 + 2
    elif atyp == 0x04:
        offset = 4 + 16 + 2
    elif atyp == 0x03:
        offset = 4 + 1 + data[4] + 2
    else:
        raise ConnectionError(f"未知 ATYP {atyp}")
    host = data[4:offset - 2]
    port = struct.unpack("!H", data[offset - 2:offset])[0]
    return data[offset:], host, port


def main():
    if len(sys.argv) < 5:
        print(__doc__)
        return 2

    proxy_host, proxy_port = sys.argv[1], int(sys.argv[2])
    target_host, target_port = sys.argv[3], int(sys.argv[4])
    payload = (sys.argv[5] if len(sys.argv) > 5 else "hello-udp").encode()

    control, relay = udp_associate(proxy_host, proxy_port)
    print(f"  UDP 中继地址: {relay[0]}:{relay[1]}")

    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as udp:
        udp.settimeout(8)
        udp.sendto(build_udp_header(target_host, target_port) + payload, relay)

        reply, _ = udp.recvfrom(65535)
        body, host, port = strip_udp_header(reply)
        print(f"  收到 {len(body)} 字节，来源 {host.decode(errors='replace')}:{port}")
        print(f"  内容: {body[:60]!r}")

        ok = body == payload
        print(f"  回显一致: {'✓' if ok else '✗'}")

    control.close()
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
