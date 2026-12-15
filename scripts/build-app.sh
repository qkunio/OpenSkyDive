#!/usr/bin/env bash
set -euo pipefail

# OpenSkyDive macOS .app bundle builder & signer
# Usage:
#   ./scripts/build-app.sh [--release|--debug] [--run] [--sign <identity>] [--no-werror]
# Environment:
#   SIGN_IDENTITY  Code-signing identity (defaults to "-" for ad-hoc signing)
#   GEMINI_API_KEY Forwarded to the launched app when --run is passed

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

CONFIG="release"
DO_RUN=false
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
WERROR=true

while [[ $# -gt 0 ]]; do
  case "$1" in
    --release)
      CONFIG="release"
      shift
      ;;
    --debug)
      CONFIG="debug"
      shift
      ;;
    --run)
      DO_RUN=true
      shift
      ;;
    --sign)
      SIGN_IDENTITY="${2:?Missing identity after --sign}"
      shift 2
      ;;
    --no-werror)
      WERROR=false
      shift
      ;;
    -h|--help)
      sed -n '3,10p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

APP_NAME="OpenSkyDive"
BUNDLE_ID="dev.openskydive.app"
APP_VERSION="0.1.0"
BUILD_NUMBER="1"
DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/${APP_NAME}.app"
SVG_ICON="$ROOT_DIR/Sources/OpenSkyDiveApp/Assets/AppIcon.svg"

echo "==> Building ${APP_NAME} (${CONFIG})..."
SWIFT_FLAGS=()
if [[ "$WERROR" == "true" ]]; then
  SWIFT_FLAGS+=(-Xswiftc -warnings-as-errors)
fi

swift build -c "$CONFIG" "${SWIFT_FLAGS[@]}"
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

BIN_PATH=""
for candidate in "OpenSkyDive" "OpenSkyDiveApp"; do
  if [[ -x "$BIN_DIR/$candidate" ]]; then
    BIN_PATH="$BIN_DIR/$candidate"
    break
  fi
done

if [[ -z "$BIN_PATH" ]]; then
  echo "Error: Could not locate built executable in $BIN_DIR" >&2
  ls -la "$BIN_DIR" >&2 || true
  exit 1
fi
echo "==> Located binary: $BIN_PATH"

TMP_WORK="$(mktemp -d "${TMPDIR:-/tmp}/openskydive-pkg.XXXXXX")"
trap 'rm -rf "$TMP_WORK"' EXIT

ICON_1024="$TMP_WORK/icon_1024.png"
ICONSET_DIR="$TMP_WORK/AppIcon.iconset"
mkdir -p "$ICONSET_DIR"

render_svg_with_webkit() {
  local svg_in="$1"
  local png_out="$2"
  local script_path="$TMP_WORK/render_svg.swift"
  cat > "$script_path" <<'SWIFT'
import AppKit
import WebKit

let args = CommandLine.arguments
guard args.count >= 3 else { exit(1) }
let svgPath = args[1]
let outPath = args[2]
let svgContent = try String(contentsOfFile: svgPath, encoding: .utf8)

@MainActor
final class SVGRenderer: NSObject, WKNavigationDelegate {
    let webView: WKWebView
    let outPath: String

    init(outPath: String) {
        self.outPath = outPath
        let config = WKWebViewConfiguration()
        self.webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1024, height: 1024), configuration: config)
        self.webView.setValue(false, forKey: "drawsBackground")
        super.init()
        self.webView.navigationDelegate = self
    }

    func start(svg: String) {
        let html = """
        <!doctype html><html><head><style>
        *{margin:0;padding:0}
        html,body{width:1024px;height:1024px;background:transparent;overflow:hidden}
        svg{width:1024px;height:1024px;display:block}
        </style></head><body>\(svg)</body></html>
        """
        webView.loadHTMLString(html, baseURL: nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let snapConfig = WKSnapshotConfiguration()
        snapConfig.rect = CGRect(x: 0, y: 0, width: 1024, height: 1024)
        snapConfig.snapshotWidth = 1024
        webView.takeSnapshot(with: snapConfig) { image, error in
            if let error {
                fputs("WebKit snapshot error: \(error)\n", stderr)
                exit(1)
            }
            guard let image else { exit(1) }
            guard let outRep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            ) else { exit(1) }
            outRep.size = NSSize(width: 1024, height: 1024)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: outRep)
            NSGraphicsContext.current?.imageInterpolation = .high
            image.draw(in: NSRect(x: 0, y: 0, width: 1024, height: 1024), from: .zero, operation: .copy, fraction: 1.0)
            NSGraphicsContext.restoreGraphicsState()
            guard let png = outRep.representation(using: .png, properties: [:]) else { exit(1) }
            do {
                try png.write(to: URL(fileURLWithPath: self.outPath))
                exit(0)
            } catch {
                fputs("PNG write error: \(error)\n", stderr)
                exit(1)
            }
        }
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    let renderer = SVGRenderer(outPath: outPath)
    renderer.start(svg: svgContent)
    DispatchQueue.main.asyncAfter(deadline: .now() + 12) {
        fputs("SVG render timed out\n", stderr)
        exit(1)
    }
    app.run()
}
SWIFT
  swift "$script_path" "$svg_in" "$png_out"
}

render_fallback_icon() {
  local png_out="$1"
  local script_path="$TMP_WORK/fallback_icon.swift"
  cat > "$script_path" <<'SWIFT'
import AppKit
import CoreGraphics

let outPath = CommandLine.arguments[1]
let size = 1024
let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext
let squircle = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.addPath(squircle)
ctx.clip()
let cs = CGColorSpaceCreateDeviceRGB()
let colors = [
    CGColor(red: 0.22, green: 0.74, blue: 0.97, alpha: 1.0),
    CGColor(red: 0.04, green: 0.40, blue: 1.00, alpha: 1.0),
    CGColor(red: 0.035, green: 0.10, blue: 0.26, alpha: 1.0)
] as CFArray
let grad = CGGradient(colorsSpace: cs, colors: colors, locations: [0.0, 0.5, 1.0])!
ctx.drawLinearGradient(grad, start: CGPoint(x: 160, y: 924), end: CGPoint(x: 864, y: 100), options: [])
ctx.restoreGState()
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.85))
ctx.setLineWidth(36)
ctx.strokeEllipse(in: CGRect(x: 272, y: 272, width: 480, height: 480))
NSGraphicsContext.restoreGraphicsState()
let png = rep.representation(using: .png, properties: [:])!
try png.write(to: URL(fileURLWithPath: outPath))
SWIFT
  swift "$script_path" "$png_out"
}

echo "==> Generating AppIcon.icns..."
if [[ -f "$SVG_ICON" ]]; then
  if ! render_svg_with_webkit "$SVG_ICON" "$ICON_1024"; then
    echo "Warning: WebKit SVG render failed; falling back to CoreGraphics icon." >&2
    render_fallback_icon "$ICON_1024"
  fi
else
  echo "Warning: $SVG_ICON not found; generating CoreGraphics fallback icon." >&2
  render_fallback_icon "$ICON_1024"
fi

for sz in 16 32 128 256 512; do
  sips -z "$sz" "$sz" "$ICON_1024" --out "$ICONSET_DIR/icon_${sz}x${sz}.png" >/dev/null
  sz2=$((sz * 2))
  sips -z "$sz2" "$sz2" "$ICON_1024" --out "$ICONSET_DIR/icon_${sz}x${sz}@2x.png" >/dev/null
done

echo "==> Assembling $APP_DIR..."
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/$APP_NAME"
chmod +x "$APP_DIR/Contents/MacOS/$APP_NAME"
iconutil -c icns "$ICONSET_DIR" -o "$APP_DIR/Contents/Resources/AppIcon.icns"

# Copy any SwiftPM resource bundles if present
for bundle in "$BIN_DIR"/*.bundle; do
  if [[ -e "$bundle" ]]; then
    cp -R "$bundle" "$APP_DIR/Contents/Resources/"
  fi
done

cat > "$APP_DIR/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>OpenSkyDive listens to your voice so you can speak naturally with Gemini 4 Live while it sees and operates your Mac.</string>
    <key>NSScreenCaptureUsageDescription</key>
    <string>OpenSkyDive captures your display so Gemini 4 Live can see your screen, draw spatial guides, and execute Computer Use actions.</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>OpenSkyDive uses macOS automation events to assist across applications.</string>
</dict>
</plist>
PLIST

plutil -lint "$APP_DIR/Contents/Info.plist"

echo "==> Code-signing with identity: ${SIGN_IDENTITY}..."
codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_DIR"
codesign --verify --deep --strict --verbose=2 "$APP_DIR"

echo "==> Built successfully: $APP_DIR"
ls -lh "$APP_DIR/Contents/MacOS/$APP_NAME" "$APP_DIR/Contents/Resources/AppIcon.icns"

if [[ "$DO_RUN" == "true" ]]; then
  echo "==> Launching ${APP_NAME}.app..."
  if [[ -n "${GEMINI_API_KEY:-}" ]]; then
    open --env "GEMINI_API_KEY=${GEMINI_API_KEY}" "$APP_DIR"
  else
    open "$APP_DIR"
  fi
fi
