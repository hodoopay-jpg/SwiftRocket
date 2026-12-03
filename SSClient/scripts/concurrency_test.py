#!/usr/bin/env python3
"""
End-to-end concurrency test for the Swift SOCKS5 -> Shadowsocks client.

Spawns a threaded TCP echo origin server, then drives N concurrent clients that
each perform a full SOCKS5 handshake, tunnel through the Swift sslocal, and
verify that random payloads round-trip byte-for-byte.
"""
import os
import socket
import struct
import sys
import threading
import time

ORIGIN_PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 18080
SOCKS_PORT = int(sys.argv[2]) if len(sys.argv) > 2 else 11080
CLIENTS = int(sys.argv[3]) if len(sys.argv) > 3 else 50
PAYLOAD_SIZE = int(sys.argv[4]) if len(sys.argv) > 4 else 64 * 1024

results = {"ok": 0, "fail": 0}
lock = threading.Lock()


def echo_server(port):
    srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind(("127.0.0.1", port))
    srv.listen(256)

    def serve(conn):
        try:
            while True:
                data = conn.recv(65536)
                if not data:
                    break
                conn.sendall(data)
        except OSError:
            pass
        finally:
            conn.close()

    while True:
        conn, _ = srv.accept()
        threading.Thread(target=serve, args=(conn,), daemon=True).start()


def read_exactly(sock, n):
    buf = b""
    while len(buf) < n:
        chunk = sock.recv(n - len(buf))
        if not chunk:
            raise ConnectionError("eof")
        buf += chunk
    return buf


def echo_roundtrip(socks_port, size):
    sock = socket.create_connection(("127.0.0.1", socks_port), timeout=30)
    try:
        # SOCKS5 greeting
        sock.sendall(b"\x05\x01\x00")
        greeting = read_exactly(sock, 2)
        if greeting != b"\x05\x00":
            raise ConnectionError(f"bad greeting {greeting!r}")

        # CONNECT to the echo origin (IPv4)
        sock.sendall(b"\x05\x01\x00\x01" + socket.inet_aton("127.0.0.1") + struct.pack("!H", ORIGIN_PORT))
        reply = read_exactly(sock, 10)
        if reply[1] != 0x00:
            raise ConnectionError(f"connect failed code {reply[1]}")

        payload = os.urandom(size)
        sock.sendall(payload)

        received = b""
        while len(received) < size:
            chunk = sock.recv(min(65536, size - len(received)))
            if not chunk:
                raise ConnectionError("eof before echo complete")
            received += chunk

        if received != payload:
            raise ConnectionError("payload mismatch")
    finally:
        sock.close()


def worker(index):
    try:
        echo_roundtrip(SOCKS_PORT, PAYLOAD_SIZE)
        with lock:
            results["ok"] += 1
    except Exception as exc:  # noqa: BLE001
        with lock:
            results["fail"] += 1
        print(f"  client {index}: {exc}", file=sys.stderr)


def main():
    threading.Thread(target=echo_server, args=(ORIGIN_PORT,), daemon=True).start()
    time.sleep(0.4)

    threads = [threading.Thread(target=worker, args=(i,)) for i in range(CLIENTS)]
    started = time.time()
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    elapsed = time.time() - started

    total_bytes = results["ok"] * PAYLOAD_SIZE
    print(f"  clients : {CLIENTS}  (payload {PAYLOAD_SIZE//1024} KiB each)")
    print(f"  passed  : {results['ok']}")
    print(f"  failed  : {results['fail']}")
    print(f"  elapsed : {elapsed:.2f}s")
    if elapsed > 0:
        print(f"  through : {total_bytes / elapsed / 1024 / 1024:.1f} MiB/s")
    return 0 if results["fail"] == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
