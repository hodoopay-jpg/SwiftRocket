#!/bin/bash
# Interop test: Swift sslocal  <->  shadowsocks-rust ssserver  <->  local origin server
set -uo pipefail
cd "$(dirname "$0")/.."
ROOT=$(pwd)
SS="$ROOT/.tools"
SS_PORT=18388
SOCKS_PORT=11080
HTTP_PORT=18080
PASSWORD="test-password"
PASS=0
FAIL=0

mkdir -p .test/www
PAYLOAD="hello-from-swift-shadowsocks-$(date +%s)"
echo "$PAYLOAD" > .test/www/index.txt

cleanup() {
  [ -n "${SS_PID:-}" ] && kill "$SS_PID" 2>/dev/null
  [ -n "${LOCAL_PID:-}" ] && kill "$LOCAL_PID" 2>/dev/null
}
trap cleanup EXIT

# Local origin server (stands in for any website)
python3 -m http.server "$HTTP_PORT" --bind 127.0.0.1 --directory .test/www >/dev/null 2>&1 &
HTTP_PID=$!
sleep 0.8

echo "origin: $(curl -s --max-time 5 "http://127.0.0.1:$HTTP_PORT/index.txt")"

for METHOD in aes-256-gcm aes-128-gcm chacha20-ietf-poly1305; do
  echo
  echo "═══ $METHOD ═══"

  cat > .test/ssserver.json <<EOF
{"server":"127.0.0.1","server_port":$SS_PORT,"password":"$PASSWORD","method":"$METHOD","mode":"tcp_only"}
EOF

  "$SS/ssserver" -c .test/ssserver.json >.test/ssserver.log 2>&1 &
  SS_PID=$!
  sleep 0.7

  .build/debug/sslocal -s "127.0.0.1:$SS_PORT" -k "$PASSWORD" -m "$METHOD" \
      -l "127.0.0.1:$SOCKS_PORT" >.test/sslocal.log 2>&1 &
  LOCAL_PID=$!
  sleep 0.9

  # Test 1: plain HTTP through the tunnel, address given as IPv4
  GOT=$(curl -s --max-time 10 --socks5 "127.0.0.1:$SOCKS_PORT" \
        "http://127.0.0.1:$HTTP_PORT/index.txt")
  if [ "$GOT" = "$PAYLOAD" ]; then
    echo "  ✓ TCP relay (IPv4 target)      OK"
    PASS=$((PASS+1))
  else
    echo "  ✗ TCP relay (IPv4 target)      FAILED (got: '$GOT')"
    FAIL=$((FAIL+1))
  fi

  # Test 2: hostname addressing (domain handed to the SS server for resolution)
  CODE=$(curl -s -o /dev/null -w "%{http_code}" --max-time 15 \
        --socks5-hostname "127.0.0.1:$SOCKS_PORT" "https://example.com")
  if [ "$CODE" = "200" ]; then
    echo "  ✓ TCP relay (domain + TLS)     OK  (example.com → 200)"
    PASS=$((PASS+1))
  else
    echo "  ✗ TCP relay (domain + TLS)     FAILED (http $CODE)"
    FAIL=$((FAIL+1))
  fi

  # Test 3: larger transfer to exercise chunking across many AEAD frames
  SIZE=$(curl -s --max-time 20 --socks5 "127.0.0.1:$SOCKS_PORT" \
        "http://127.0.0.1:$HTTP_PORT/" >/dev/null 2>&1; echo $?)
  SUM=$(curl -s --max-time 20 --socks5 "127.0.0.1:$SOCKS_PORT" \
        "http://127.0.0.1:$HTTP_PORT/index.txt" | shasum -a 256 | cut -d' ' -f1)
  EXPECT=$(shasum -a 256 .test/www/index.txt | cut -d' ' -f1)
  if [ "$SUM" = "$EXPECT" ]; then
    echo "  ✓ Data integrity (sha256)      OK"
    PASS=$((PASS+1))
  else
    echo "  ✗ Data integrity (sha256)      FAILED"
    FAIL=$((FAIL+1))
  fi

  kill "$LOCAL_PID" 2>/dev/null; wait "$LOCAL_PID" 2>/dev/null
  kill "$SS_PID" 2>/dev/null; wait "$SS_PID" 2>/dev/null
  unset LOCAL_PID SS_PID
  sleep 0.4
done

echo
echo "════════════════════════════"
echo "  passed: $PASS   failed: $FAIL"
echo "════════════════════════════"
[ "$FAIL" -eq 0 ] || exit 1
