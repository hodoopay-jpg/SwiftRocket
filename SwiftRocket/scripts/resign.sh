#!/bin/bash
# 用你自己的证书重签 ipa
#
# 用法:
#   ./resign.sh <ipa> <证书名称> <描述文件.mobileprovision> [新的BundleID]
#
# 示例:
#   ./resign.sh SwiftRocket-unsigned.ipa "Apple Development: Your Name (ABC123)" \
#       ~/profile.mobileprovision
#
#   # 如果描述文件的 App ID 和包内 Bundle ID 不一致，传第 4 个参数改掉:
#   ./resign.sh SwiftRocket-unsigned.ipa "iPhone Distribution: X" profile.mobileprovision com.yourco.swiftrocket
set -euo pipefail

if [ $# -lt 3 ]; then
  sed -n '2,14p' "$0"
  exit 1
fi

IPA="$1"
IDENTITY="$2"
PROFILE="$3"
NEW_BUNDLE_ID="${4:-}"

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
OUT="$(cd "$(dirname "$IPA")" && pwd)/$(basename "${IPA%.ipa}")-resigned.ipa"

echo "▸ 解包"
unzip -q "$IPA" -d "$WORK"
APP=$(find "$WORK/Payload" -maxdepth 1 -name "*.app" -print -quit)
[ -n "$APP" ] || { echo "Payload 里没有 .app"; exit 1; }
echo "  $(basename "$APP")"

echo "▸ 替换描述文件"
cp "$PROFILE" "$APP/embedded.mobileprovision"

echo "▸ 提取 entitlements"
if security cms -D -i "$PROFILE" > "$WORK/profile.plist" 2>/dev/null; then
  :
else
  echo "  ⚠ 无法解析描述文件（ad-hoc 自测会走到这里）"
  : > "$WORK/profile.plist"
fi
if /usr/libexec/PlistBuddy -c 'Print :Entitlements' "$WORK/profile.plist" > "$WORK/entitlements.plist" 2>/dev/null; then
  echo "  已提取"
else
  echo "  描述文件无 entitlements，使用空集"
  printf '<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n<plist version="1.0"><dict/></plist>\n' > "$WORK/entitlements.plist"
fi

if [ -n "$NEW_BUNDLE_ID" ]; then
  echo "▸ 修改 Bundle ID → $NEW_BUNDLE_ID"
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $NEW_BUNDLE_ID" "$APP/Info.plist"
fi

echo "▸ 清理旧签名"
find "$APP" -name "_CodeSignature" -type d -exec rm -rf {} + 2>/dev/null || true
find "$APP" -name ".DS_Store" -delete 2>/dev/null || true
xattr -cr "$APP" 2>/dev/null || true

echo "▸ 签名"
# 先签嵌套的 framework / dylib（本工程没有，保留以备扩展）
if [ -d "$APP/Frameworks" ]; then
  while IFS= read -r bin; do
    codesign -f -s "$IDENTITY" "$bin"
  done < <(find "$APP/Frameworks" -type f -perm +111 2>/dev/null)
fi
codesign -f -s "$IDENTITY" --entitlements "$WORK/entitlements.plist" "$APP"

echo "▸ 校验"
codesign -dvv "$APP" 2>&1 | grep -E "Identifier|Authority|TeamIdentifier" | sed 's/^/  /'

echo "▸ 重新打包"
rm -f "$OUT"
(cd "$WORK" && zip -qr -X "$OUT" Payload)

echo
echo "✓ 完成: $OUT"
echo "  $(ls -lh "$OUT" | awk '{print $5}')"
shasum -a 256 "$OUT"
