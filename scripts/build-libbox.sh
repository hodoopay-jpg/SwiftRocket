#!/bin/bash
# 构建 sing-box 内核的 XCFramework（约 138 MB，不进仓库，需本地生成）
#
# 产物: tools/SingBox.xcframework + SwiftRocket/Frameworks/SingBox.xcframework
set -euo pipefail

SING_BOX_TAG="${SING_BOX_TAG:-v1.14.7}"
GO_VERSION="${GO_VERSION:-1.26.11}"
BUILD_TAGS="${BUILD_TAGS:-with_quic,with_wireguard,with_utls,with_clash_api}"
ARCH="${ARCH:-darwin-arm64}"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TOOLS="$ROOT/tools"
GO_DIR="$TOOLS/go"
GOPATH_DIR="$TOOLS/gopath"

echo "▸ 项目根: $ROOT"

# ── 1. Go ────────────────────────────────────────────────
if [ ! -x "$GO_DIR/bin/go" ]; then
  echo "▸ 下载 Go $GO_VERSION（约 65 MB）"
  mkdir -p "$TOOLS"
  curl -L "https://go.dev/dl/go${GO_VERSION}.${ARCH}.tar.gz" -o /tmp/go-$$.tar.gz
  tar xzf "/tmp/go-$$.tar.gz" -C "$TOOLS"
  rm -f "/tmp/go-$$.tar.gz"
fi
export PATH="$GO_DIR/bin:$GOPATH_DIR/bin:$PATH"
export GOPATH="$GOPATH_DIR"
export GOTOOLCHAIN=local
echo "  $(go version)"

# ── 2. sing-box 源码 ─────────────────────────────────────
if [ ! -d "$TOOLS/sing-box" ]; then
  echo "▸ 克隆 sing-box $SING_BOX_TAG"
  git clone --depth 1 --branch "$SING_BOX_TAG" \
    https://github.com/SagerNet/sing-box.git "$TOOLS/sing-box"
fi

# ── 3. gomobile ──────────────────────────────────────────
if ! command -v gomobile >/dev/null 2>&1; then
  echo "▸ 安装 gomobile / gobind"
  go install golang.org/x/mobile/cmd/gomobile@latest
  go install golang.org/x/mobile/cmd/gobind@latest
fi

# ── 4. 编译 ──────────────────────────────────────────────
cd "$ROOT/tools/bridge"
echo "▸ 解析依赖（首次约 400 个模块）"
go get -tool golang.org/x/mobile/cmd/gobind >/dev/null 2>&1 || true
go mod tidy

echo "▸ gomobile bind（首次约 1–3 分钟）"
gomobile bind \
  -target=ios \
  -tags "$BUILD_TAGS" \
  -ldflags="-s -w" \
  -o "$TOOLS/SingBox.xcframework" \
  .

# ── 5. 放入工程 ──────────────────────────────────────────
mkdir -p "$ROOT/SwiftRocket/Frameworks"
rm -rf "$ROOT/SwiftRocket/Frameworks/SingBox.xcframework"
cp -R "$TOOLS/SingBox.xcframework" "$ROOT/SwiftRocket/Frameworks/"

echo
echo "✓ 完成"
du -sh "$ROOT/SwiftRocket/Frameworks/SingBox.xcframework"
echo "  现在可以: open SwiftRocket/SwiftRocket.xcodeproj"
