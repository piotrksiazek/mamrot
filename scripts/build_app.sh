#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_SRC="$ROOT_DIR/app"
ENGINE_DIR="$ROOT_DIR/engine"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/Mamrot.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RESOURCES_DIR="$CONTENTS/Resources"

echo "==> Kompiluję Mamrot (Swift release)..."
cd "$APP_SRC"
swift build -c release

BIN_PATH="$APP_SRC/.build/release/Mamrot"
if [[ ! -x "$BIN_PATH" ]]; then
  echo "Błąd: nie znaleziono skompilowanej binarki w $BIN_PATH"
  exit 1
fi

echo "==> Tworzę paczkę $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$BIN_PATH" "$MACOS_DIR/Mamrot"

# Generowanie eleganckiej ikony AppIcon.icns za pomocą Swift + AppKit
ICONSET_DIR="$BUILD_DIR/AppIcon.iconset"
rm -rf "$ICONSET_DIR"
mkdir -p "$ICONSET_DIR"

swift - "$ICONSET_DIR" << 'SWIFT'
import AppKit

let outDir = CommandLine.arguments[1]
let sizes: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (filename, px) in sizes {
    let rep = NSBitmapImageRep(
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
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let size = CGFloat(px)
    let inset = size * 0.08
    let rect = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let radius = size * 0.22
    let bgPath = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

    let gradient = NSGradient(
        starting: NSColor(calibratedRed: 0.25, green: 0.24, blue: 0.78, alpha: 1.0),
        ending: NSColor(calibratedRed: 0.11, green: 0.11, blue: 0.22, alpha: 1.0)
    )!
    gradient.draw(in: bgPath, angle: -55)

    // Delikatna obwódka
    NSColor(calibratedWhite: 1.0, alpha: 0.16).setStroke()
    bgPath.lineWidth = max(1.0, size * 0.014)
    bgPath.stroke()

    // 7 symetrycznych słupków fali dźwiękowej
    let heights: [CGFloat] = [0.18, 0.34, 0.50, 0.30, 0.56, 0.36, 0.18]
    let barCount = CGFloat(heights.count)
    let totalW = size * 0.54
    let step = totalW / barCount
    let barW = step * 0.54
    let startX = (size - totalW) / 2.0 + (step - barW) / 2.0

    NSColor.white.setFill()
    for (i, hNorm) in heights.enumerated() {
        let h = size * hNorm
        let x = startX + CGFloat(i) * step
        let y = (size - h) / 2.0
        let barRect = NSRect(x: x, y: y, width: barW, height: h)
        let barPath = NSBezierPath(roundedRect: barRect, xRadius: barW / 2, yRadius: barW / 2)
        barPath.fill()
    }

    NSGraphicsContext.restoreGraphicsState()

    if let png = rep.representation(using: .png, properties: [:]) {
        let url = URL(fileURLWithPath: outDir).appendingPathComponent(filename)
        try? png.write(to: url)
    }
}
SWIFT

iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns"
rm -rf "$ICONSET_DIR"

cat > "$CONTENTS/Info.plist" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>pl</string>
    <key>CFBundleDisplayName</key>
    <string>Mamrot</string>
    <key>CFBundleExecutable</key>
    <string>Mamrot</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>app.mamrot.desktop</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Mamrot</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>Mamrot potrzebuje dostępu do mikrofonu, aby nagrywać dyktowanie lokalnie na Twoim Macu.</string>
    <key>MamrotEngineDir</key>
    <string>${ENGINE_DIR}</string>
</dict>
</plist>
PLIST

# Jeśli w pęku kluczy istnieje lokalny certyfikat "Apple Development", podpisujemy nim paczkę,
# dzięki czemu macOS zachowuje uprawnienia (Mikrofon / Ułatwienia dostępu) po kolejnych przebudowach.
SIGN_IDENTITY="${MAMROT_CODESIGN_IDENTITY:-}"
if [[ -z "$SIGN_IDENTITY" ]]; then
  SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development:/ {print $2; exit}' || true)"
fi

if [[ -n "$SIGN_IDENTITY" ]]; then
  echo "==> Podpisuję paczkę certyfikatem deweloperskim (stabilne uprawnienia macOS)..."
  codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
else
  echo "==> Podpisuję paczkę (ad-hoc)..."
  codesign --force --deep --sign - "$APP_BUNDLE" >/dev/null 2>&1 || true
fi

echo "==> Gotowe: $APP_BUNDLE"

if [[ "${1:-}" == "--install" ]]; then
  INSTALL_DEST="/Applications/Mamrot.app"
  echo "==> Instaluję do $INSTALL_DEST..."
  rm -rf "$INSTALL_DEST"
  cp -R "$APP_BUNDLE" "$INSTALL_DEST"
  echo "==> Zainstalowano: $INSTALL_DEST"
  echo "Uruchom aplikację z folderu Aplikacje lub poleceniem: open \"$INSTALL_DEST\""
else
  echo "Uruchom aplikację poleceniem: open \"$APP_BUNDLE\""
  echo "Aby zainstalować do /Applications, uruchom: ./scripts/build_app.sh --install"
fi
