#!/bin/bash
# 编译通用二进制（Apple Silicon + Intel），打包成 dist/FingerEnglish.app 和 dist/FingerEnglish.zip
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=$(sed -n 's/.*"version": *"\([^"]*\)".*/\1/p' package.json | head -1)
APP=dist/FingerEnglish.app
rm -rf dist build
mkdir -p "$APP/Contents/MacOS" build

for ARCH in arm64 x86_64; do
  swiftc -O -swift-version 5 -target "$ARCH-apple-macos14.0" Sources/*.swift -o "build/FingerEnglish-$ARCH"
done
lipo -create build/FingerEnglish-arm64 build/FingerEnglish-x86_64 -output "$APP/Contents/MacOS/FingerEnglish"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>dev.fingerenglish.app</string>
  <key>CFBundleName</key><string>FingerEnglish</string>
  <key>CFBundleDisplayName</key><string>指尖英语</string>
  <key>CFBundleExecutable</key><string>FingerEnglish</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>CFBundleURLTypes</key>
  <array>
    <dict>
      <key>CFBundleURLName</key><string>dev.fingerenglish.app</string>
      <key>CFBundleURLSchemes</key><array><string>fingerenglish</string></array>
    </dict>
  </array>
</dict>
</plist>
EOF

# 钥匙串里有固定签名证书就用它：签名身份稳定，更新后系统权限保持有效。
# 其他环境回落到临时签名（每次重新编译后需要重新授权）。
IDENTITY="${FE_SIGN_IDENTITY:-FingerEnglish Local Signing}"
if security find-identity -p codesigning | grep -q "\"$IDENTITY\""; then
  codesign --force --sign "$IDENTITY" "$APP"
else
  codesign --force --sign - "$APP"
fi
ditto -c -k --keepParent "$APP" dist/FingerEnglish.zip
echo "OK: $(pwd)/$APP  (v$VERSION)"
