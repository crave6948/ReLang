#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="ReLang"
BUNDLE_ID="com.relang.app"
BUILD_DIR="$ROOT_DIR/build"
APP_DIR="$BUILD_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

echo "==> Building $APP_NAME (release)..."
cd "$ROOT_DIR"
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)/$APP_NAME"
if [[ ! -f "$BIN_PATH" ]]; then
  echo "Error: built binary not found at $BIN_PATH" >&2
  exit 1
fi

echo "==> Assembling $APP_DIR..."
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"
chmod +x "$MACOS_DIR/$APP_NAME"

echo "==> Generating AppIcon.icns..."
ICONSET_DIR="$BUILD_DIR/AppIcon.iconset"
rm -rf "$ICONSET_DIR"
mkdir -p "$ICONSET_DIR"

swift - "$ICONSET_DIR" <<'SWIFT'
import AppKit
import Foundation

let iconsetDir = CommandLine.arguments[1]

func renderIcon(size: Int) -> Data {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: s, height: s)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // macOS squircle background with deep indigo-to-teal gradient
    let inset = s * 0.08
    let bgRect = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = bgRect.width * 0.225
    let bgPath = NSBezierPath(roundedRect: bgRect, xRadius: cornerRadius, yRadius: cornerRadius)

    let gradient = NSGradient(colors: [
        NSColor(calibratedRed: 0.14, green: 0.19, blue: 0.42, alpha: 1.0),
        NSColor(calibratedRed: 0.08, green: 0.46, blue: 0.56, alpha: 1.0),
    ])!
    gradient.draw(in: bgPath, angle: -45)

    // Subtle inner highlight border
    NSColor.white.withAlphaComponent(0.18).setStroke()
    bgPath.lineWidth = max(1.0, s * 0.012)
    bgPath.stroke()

    // Upper-left keycap ("ก" - Thai)
    let capSize = bgRect.width * 0.44
    let thaiRect = NSRect(
        x: bgRect.minX + bgRect.width * 0.11,
        y: bgRect.minY + bgRect.height * 0.44,
        width: capSize,
        height: capSize
    )
    let thaiPath = NSBezierPath(roundedRect: thaiRect, xRadius: capSize * 0.22, yRadius: capSize * 0.22)
    NSColor.white.withAlphaComponent(0.95).setFill()
    thaiPath.fill()

    // Lower-right keycap ("A" - English)
    let engRect = NSRect(
        x: bgRect.minX + bgRect.width * 0.45,
        y: bgRect.minY + bgRect.height * 0.12,
        width: capSize,
        height: capSize
    )
    let engPath = NSBezierPath(roundedRect: engRect, xRadius: capSize * 0.22, yRadius: capSize * 0.22)
    NSColor(calibratedRed: 0.99, green: 0.78, blue: 0.28, alpha: 1.0).setFill()
    engPath.fill()

    // Draw "ก" centered in thaiRect
    let thaiAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: capSize * 0.58, weight: .bold),
        .foregroundColor: NSColor(calibratedRed: 0.11, green: 0.16, blue: 0.36, alpha: 1.0),
    ]
    let thaiStr = NSAttributedString(string: "ก", attributes: thaiAttrs)
    let thaiSize = thaiStr.size()
    thaiStr.draw(at: NSPoint(
        x: thaiRect.midX - thaiSize.width / 2,
        y: thaiRect.midY - thaiSize.height / 2
    ))

    // Draw "A" centered in engRect
    let engAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: capSize * 0.56, weight: .heavy),
        .foregroundColor: NSColor(calibratedRed: 0.11, green: 0.16, blue: 0.36, alpha: 1.0),
    ]
    let engStr = NSAttributedString(string: "A", attributes: engAttrs)
    let engSize = engStr.size()
    engStr.draw(at: NSPoint(
        x: engRect.midX - engSize.width / 2,
        y: engRect.midY - engSize.height / 2
    ))

    // Curved swap arcs in top-right and bottom-left corners
    NSColor.white.withAlphaComponent(0.9).setStroke()
    let arcWidth = max(1.5, s * 0.028)

    let topArc = NSBezierPath()
    topArc.lineWidth = arcWidth
    topArc.lineCapStyle = .round
    topArc.move(to: NSPoint(x: bgRect.minX + bgRect.width * 0.62, y: bgRect.minY + bgRect.height * 0.76))
    topArc.curve(
        to: NSPoint(x: bgRect.minX + bgRect.width * 0.77, y: bgRect.minY + bgRect.height * 0.62),
        controlPoint1: NSPoint(x: bgRect.minX + bgRect.width * 0.73, y: bgRect.minY + bgRect.height * 0.76),
        controlPoint2: NSPoint(x: bgRect.minX + bgRect.width * 0.77, y: bgRect.minY + bgRect.height * 0.72)
    )
    topArc.stroke()

    let bottomArc = NSBezierPath()
    bottomArc.lineWidth = arcWidth
    bottomArc.lineCapStyle = .round
    bottomArc.move(to: NSPoint(x: bgRect.minX + bgRect.width * 0.38, y: bgRect.minY + bgRect.height * 0.24))
    bottomArc.curve(
        to: NSPoint(x: bgRect.minX + bgRect.width * 0.23, y: bgRect.minY + bgRect.height * 0.38),
        controlPoint1: NSPoint(x: bgRect.minX + bgRect.width * 0.27, y: bgRect.minY + bgRect.height * 0.24),
        controlPoint2: NSPoint(x: bgRect.minX + bgRect.width * 0.23, y: bgRect.minY + bgRect.height * 0.28)
    )
    bottomArc.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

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

for (name, px) in specs {
    let url = URL(fileURLWithPath: iconsetDir).appendingPathComponent(name)
    try renderIcon(size: px).write(to: url)
}
SWIFT

iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns"
rm -rf "$ICONSET_DIR"

echo "==> Writing Info.plist..."
cat > "$CONTENTS_DIR/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>$APP_NAME</string>
    <key>CFBundleExecutable</key>
    <string>$APP_NAME</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

echo "==> Ad-hoc codesigning $APP_DIR..."
codesign --force --deep --sign - "$APP_DIR"

echo "==> Built successfully: $APP_DIR"
