#!/bin/bash
# 三协议互通测试：Swift sslocal ⇄ sing-box (Shadowsocks / Trojan / VLESS) ⇄ 本机源站
set -uo pipefail
cd "$(dirname "$0")/.."
ROCKET=$(pwd)
SB="$ROCKET/.tools/sing-box-1.14.7-darwin-arm64/sing-box"
WORK="$ROCKET/.prototest"
SOCKS_PORT=11080
ORIGIN_PORT=18080
PASS=0
FAIL=0

if [ ! -x "$SB" ]; then
  echo "缺少 sing-box：请下载 https://github.com/SagerNet/sing-box/releases"
  exit 1
fi

rm -rf "$WORK"; mkdir -p "$WORK/www"
echo "hello-from-swift-protocol-test" > "$WORK/www/index.txt"

openssl req -x509 -newkey rsa:2048 -keyout "$WORK/key.pem" -out "$WORK/cert.pem" \
  -days 1 -nodes -subj "/CN=localhost" \
  -addext "subjectAltName=DNS:localhost,IP:127.0.0.1" 2>/dev/null

cat > "$WORK/server.json" <<EOF
{
  "log": { "level": "warn" },
  "inbounds": [
    { "type": "shadowsocks", "tag": "ss", "listen": "127.0.0.1", "listen_port": 18388,
      "method": "aes-256-gcm", "password": "test-password" },
    { "type": "trojan", "tag": "trojan", "listen": "127.0.0.1", "listen_port": 18443,
      "users": [{ "password": "trojan-pass" }],
      "tls": { "enabled": true, "certificate_path": "$WORK/cert.pem", "key_path": "$WORK/key.pem" } },
    { "type": "vless", "tag": "vless", "listen": "127.0.0.1", "listen_port": 18444,
      "users": [{ "uuid": "b831381d-6324-4d53-ad4f-8cda48b30811" }],
      "tls": { "enabled": true, "certificate_path": "$WORK/cert.pem", "key_path": "$WORK/key.pem" } }
  ],
  "outbounds": [{ "type": "direct" }]
}
EOF

"$SB" check -c "$WORK/server.json" >/dev/null 2>&1 || { echo "sing-box 配置无效"; exit 1; }
"$SB" run -c "$WORK/server.json" > "$WORK/singbox.log" 2>&1 &
SB_PID=$!
python3 scripts/origin_server.py "$ORIGIN_PORT" "$WORK/www" >/dev/null 2>&1 &
ORIGIN_PID=$!
trap 'kill $SB_PID $ORIGIN_PID ${CLIENT_PID:-} 2>/dev/null' EXIT
sleep 1.2

run_case() {
  local label="$1"; shift
  echo
  echo "═══ $label ═══"
  "$@" > "$WORK/client.log" 2>&1 &
  CLIENT_PID=$!
  sleep 1.5

  local code body
  code=$(curl -s --max-time 15 -o /dev/null -w "%{http_code}" --socks5 "127.0.0.1:$SOCKS_PORT" https://example.com)
  if [ "$code" = "200" ]; then
    echo "  ✓ 外部 HTTPS（TLS 穿透）   OK"
    PASS=$((PASS+1))
  else
    echo "  ✗ 外部 HTTPS  失败 (http $code)"
    FAIL=$((FAIL+1))
  fi

  body=$(curl -s --max-time 15 --socks5 "127.0.0.1:$SOCKS_PORT" "http://127.0.0.1:$ORIGIN_PORT/index.txt")
  if [ "$body" = "hello-from-swift-protocol-test" ]; then
    echo "  ✓ 本机目标 + 数据完整性    OK"
    PASS=$((PASS+1))
  else
    echo "  ✗ 本机目标  失败 ('$body')"
    FAIL=$((FAIL+1))
  fi

  kill "$CLIENT_PID" 2>/dev/null; wait "$CLIENT_PID" 2>/dev/null
  unset CLIENT_PID
  sleep 0.3
}

run_case "Shadowsocks (aes-256-gcm)" \
  .build/debug/sslocal -s 127.0.0.1:18388 -p shadowsocks -k test-password -m aes-256-gcm -l "127.0.0.1:$SOCKS_PORT"

run_case "Trojan" \
  .build/debug/sslocal -s 127.0.0.1:18443 -p trojan -k trojan-pass --sni localhost --insecure -l "127.0.0.1:$SOCKS_PORT"

run_case "VLESS" \
  .build/debug/sslocal -s 127.0.0.1:18444 -p vless -u b831381d-6324-4d53-ad4f-8cda48b30811 --sni localhost --insecure -l "127.0.0.1:$SOCKS_PORT"

echo
echo "════════════════════════════"
echo "  通过: $PASS   失败: $FAIL"
echo "════════════════════════════"
[ "$FAIL" -eq 0 ] || exit 1
