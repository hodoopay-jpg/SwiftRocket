#!/bin/bash
# 一键演示：启动本地 Shadowsocks 服务端 → 构建并安装 App → 自动开启代理 → 验证链路
set -uo pipefail
cd "$(dirname "$0")/.."
PROJECT_DIR=$(pwd)
WORKSPACE=$(dirname "$PROJECT_DIR")
DEVICE="iPhone 18 Pro"
BUNDLE_ID="com.example.swiftrocket"
SS_PORT=18388
SOCKS_PORT=1080

SSSERVER="$WORKSPACE/SSClient/.tools/ssserver"
if [ ! -x "$SSSERVER" ]; then
  echo "缺少 $SSSERVER，请先运行 SSClient/scripts/interop-test.sh 下载服务端二进制"
  exit 1
fi

echo "▸ 启动本地 Shadowsocks 服务端 (127.0.0.1:$SS_PORT)"
mkdir -p .run
cat > .run/ssserver.json <<EOF
{"server":"127.0.0.1","server_port":$SS_PORT,"password":"test-password","method":"aes-256-gcm","mode":"tcp_only"}
EOF
"$SSSERVER" -c .run/ssserver.json >.run/ssserver.log 2>&1 &
SSPID=$!
trap 'kill $SSPID 2>/dev/null' EXIT
sleep 0.8

echo "▸ 构建 App"
xcodebuild -project SwiftRocket.xcodeproj -scheme SwiftRocket -configuration Debug \
  -destination "platform=iOS Simulator,name=$DEVICE" \
  -derivedDataPath build CODE_SIGNING_ALLOWED=NO build 2>&1 | grep -E "error:|BUILD" | tail -2

echo "▸ 安装到模拟器"
xcrun simctl boot "$DEVICE" 2>/dev/null || true
xcrun simctl bootstatus "$DEVICE" -b >/dev/null 2>&1
xcrun simctl terminate "$DEVICE" "$BUNDLE_ID" 2>/dev/null
xcrun simctl install "$DEVICE" "build/Build/Products/Debug-iphonesimulator/SwiftRocket.app"

echo "▸ 启动 App 并自动开启代理"
xcrun simctl launch "$DEVICE" "$BUNDLE_ID" --autostart --listen-port "$SOCKS_PORT" >/dev/null
sleep 2.5

echo "▸ 验证链路"
CODE=$(curl -s --max-time 20 -o /dev/null -w "%{http_code}" \
  --socks5 "127.0.0.1:$SOCKS_PORT" https://example.com)
if [ "$CODE" = "200" ]; then
  echo "  ✓ HTTP $CODE — 代理链路正常"
else
  echo "  ✗ HTTP $CODE — 代理链路异常"
  exit 1
fi

echo
echo "App 已在模拟器中运行，可手动操作："
echo "  open -a Simulator"
echo "服务端日志：$PROJECT_DIR/.run/ssserver.log"
