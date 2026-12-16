#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
MAC_DIR="$ROOT_DIR/src/AntigravityQuotaWidget.Mac"
MAC_SRC="$MAC_DIR/Sources"
PLIST_SRC="$MAC_DIR/Resources/Info.plist"
DIST_DIR="$ROOT_DIR/dist"
APP_NAME="AI-quota-widget"
APP_BUNDLE="$DIST_DIR/${APP_NAME}.app"

UNIVERSAL=0
if [[ "${1:-}" == "--universal" ]]; then
  UNIVERSAL=1
fi

BUILD_DIR="$(mktemp -d)"
trap 'rm -rf "$BUILD_DIR"' EXIT

build_arch() {
  local arch="$1"
  local target="${arch}-apple-macosx13.0"
  local arch_dir="$BUILD_DIR/$arch"
  mkdir -p "$arch_dir"

  echo "Compiling AntigravityQuotaCore ($arch)..."
  swiftc -O -swift-version 6 -target "$target" \
    -whole-module-optimization -parse-as-library \
    -emit-module -emit-object -module-name AntigravityQuotaCore \
    "$MAC_SRC/AntigravityQuotaCore"/*.swift \
    -o "$arch_dir/AntigravityQuotaCore.o" \
    -emit-module-path "$arch_dir/AntigravityQuotaCore.swiftmodule"

  echo "Compiling $APP_NAME ($arch)..."
  swiftc -O -swift-version 6 -target "$target" -module-name AntigravityQuotaWidgetMac \
    -I "$arch_dir" -framework AppKit -framework Foundation \
    "$arch_dir/AntigravityQuotaCore.o" \
    "$MAC_SRC/AntigravityQuotaWidgetMac"/*.swift \
    -o "$arch_dir/$APP_NAME"
}

generate_icns() {
  local out_icns="$1"
  local iconset_dir="$BUILD_DIR/AppIcon.iconset"
  mkdir -p "$iconset_dir"

  cat > "$BUILD_DIR/gen_icon.swift" << 'EOF'
import AppKit

let outDir = CommandLine.arguments[1]
let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

let bgColor = NSColor(srgbRed: 20/255, green: 24/255, blue: 34/255, alpha: 1.0)
let borderColor = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.16)
let accentColor = NSColor(srgbRed: 52/255, green: 211/255, blue: 153/255, alpha: 1.0)

for (name, px) in specs {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { continue }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let size = CGFloat(px)
    let rect = NSRect(x: 0, y: 0, width: size, height: size)
    let inset = size * 0.06
    let cardRect = rect.insetBy(dx: inset, dy: inset)
    let radius = size * 0.22

    let bgPath = NSBezierPath(roundedRect: cardRect, xRadius: radius, yRadius: radius)
    bgColor.setFill()
    bgPath.fill()

    bgPath.lineWidth = max(1.0, size * 0.015)
    borderColor.setStroke()
    bgPath.stroke()

    let ringRect = rect.insetBy(dx: size * 0.24, dy: size * 0.24)
    let ringPath = NSBezierPath(ovalIn: ringRect)
    ringPath.lineWidth = max(1.5, size * 0.075)
    accentColor.setStroke()
    ringPath.stroke()

    let coreRect = rect.insetBy(dx: size * 0.39, dy: size * 0.39)
    let corePath = NSBezierPath(ovalIn: coreRect)
    accentColor.setFill()
    corePath.fill()

    NSGraphicsContext.restoreGraphicsState()

    if let pngData = rep.representation(using: .png, properties: [:]) {
        try? pngData.write(to: URL(fileURLWithPath: "\(outDir)/\(name)"))
    }
}
EOF

  swift "$BUILD_DIR/gen_icon.swift" "$iconset_dir"
  iconutil -c icns "$iconset_dir" -o "$out_icns"
}

if [[ "$UNIVERSAL" -eq 1 ]]; then
  build_arch "arm64"
  build_arch "x86_64"
  FINAL_BIN="$BUILD_DIR/$APP_NAME"
  lipo -create "$BUILD_DIR/arm64/$APP_NAME" "$BUILD_DIR/x86_64/$APP_NAME" -output "$FINAL_BIN"
else
  HOST_ARCH="$(uname -m)"
  if [[ "$HOST_ARCH" != "arm64" ]]; then
    HOST_ARCH="x86_64"
  fi
  build_arch "$HOST_ARCH"
  FINAL_BIN="$BUILD_DIR/$HOST_ARCH/$APP_NAME"
fi

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$FINAL_BIN" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
cp "$PLIST_SRC" "$APP_BUNDLE/Contents/Info.plist"
generate_icns "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

if command -v codesign >/dev/null 2>&1; then
  codesign --force --deep --sign - "$APP_BUNDLE" >/dev/null 2>&1 || true
fi

echo ""
echo "Built macOS app bundle: $APP_BUNDLE"
echo "Run directly: open \"$APP_BUNDLE\""
