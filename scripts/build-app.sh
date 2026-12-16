#!/usr/bin/env bash
set -euo pipefail

# OpenSkyDive macOS .app bundle builder & signer
# Usage:
#   ./scripts/build-app.sh [--release|--debug] [--run] [--sign <identity>] [--no-werror]
# Environment:
#   SIGN_IDENTITY  Code-signing identity (auto-detects "OpenSkyDive Dev" or
#                  valid "Apple Development" cert; falls back to "-" ad-hoc)
#   GEMINI_API_KEY Forwarded to the launched app when --run is passed

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

CONFIG="release"
DO_RUN=false
SIGN_IDENTITY="${SIGN_IDENTITY:-}"
SIGN_EXPLICIT=false
if [[ -n "$SIGN_IDENTITY" ]]; then
  SIGN_EXPLICIT=true
fi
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
      SIGN_EXPLICIT=true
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
APP_VERSION="0.2.0"
BUILD_NUMBER="2"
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
import Foundation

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
let bgColors = [
    CGColor(red: 0.90, green: 0.96, blue: 1.00, alpha: 1.0),
    CGColor(red: 0.78, green: 0.91, blue: 1.00, alpha: 1.0)
] as CFArray
let bgGrad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0.0, 1.0])!
ctx.drawLinearGradient(bgGrad, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])

// Exact 6-puff organic asymmetric Skydive Cloud-Orb + 11-o'clock rounded macOS pointer dart (matching AppIcon.svg)
func svgPt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
    let sx = 512.0 + (x - 511.5) * 0.81
    let sy = 512.0 + (y - 512.5) * 0.81
    return CGPoint(x: sx, y: 1024.0 - sy)
}

let cloudPath = CGMutablePath()
cloudPath.move(to: svgPt(603.735, 168.269))
cloudPath.addCurve(to: svgPt(802.444, 221.551), control1: svgPt(672.363, 149.957), control2: svgPt(748.612, 167.718))
cloudPath.addCurve(to: svgPt(855.726, 420.262), control1: svgPt(856.279, 275.387), control2: svgPt(874.038, 351.640))
cloudPath.addCurve(to: svgPt(908.939, 618.997), control1: svgPt(905.904, 470.543), control2: svgPt(928.643, 545.455))
cloudPath.addCurve(to: svgPt(763.494, 764.497), control1: svgPt(889.237, 692.535), control2: svgPt(832.083, 746.043))
cloudPath.addCurve(to: svgPt(617.996, 909.940), control1: svgPt(745.042, 833.084), control2: svgPt(691.538, 890.238))
cloudPath.addCurve(to: svgPt(419.266, 856.729), control1: svgPt(544.460, 929.644), control2: svgPt(469.542, 906.897))
cloudPath.addCurve(to: svgPt(220.555, 803.449), control1: svgPt(350.638, 875.041), control2: svgPt(274.389, 857.280))
cloudPath.addCurve(to: svgPt(167.272, 604.736), control1: svgPt(166.722, 749.613), control2: svgPt(148.959, 673.358))
cloudPath.addCurve(to: svgPt(114.060, 406.007), control1: svgPt(117.097, 554.459), control2: svgPt(94.357, 479.549))
cloudPath.addCurve(to: svgPt(259.506, 260.507), control1: svgPt(133.763, 332.469), control2: svgPt(190.920, 278.961))
cloudPath.addCurve(to: svgPt(405.005, 115.062), control1: svgPt(277.959, 191.922), control2: svgPt(331.461, 134.765))
cloudPath.addCurve(to: svgPt(603.735, 168.269), control1: svgPt(478.547, 95.355), control2: svgPt(553.457, 118.099))
cloudPath.closeSubpath()

ctx.saveGState()
ctx.addPath(cloudPath)
ctx.clip()
let orbColors = [
    CGColor(red: 0.55, green: 0.94, blue: 1.00, alpha: 1.0),
    CGColor(red: 0.35, green: 0.85, blue: 1.00, alpha: 1.0),
    CGColor(red: 0.22, green: 0.61, blue: 1.00, alpha: 1.0),
    CGColor(red: 0.25, green: 0.36, blue: 1.00, alpha: 1.0)
] as CFArray
let orbGrad = CGGradient(colorsSpace: cs, colors: orbColors, locations: [0.0, 0.32, 0.68, 1.0])!
ctx.drawRadialGradient(
    orbGrad,
    startCenter: svgPt(560, 400),
    startRadius: 0,
    endCenter: svgPt(512, 512),
    endRadius: 372,
    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
)
// Signature luminous pearlescent inner rim
ctx.addPath(cloudPath)
ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.55))
ctx.setLineWidth(54)
ctx.strokePath()
ctx.addPath(cloudPath)
ctx.setStrokeColor(CGColor(red: 0.96, green: 0.98, blue: 1.0, alpha: 0.85))
ctx.setLineWidth(18)
ctx.strokePath()
ctx.restoreGState()

// Crisp cool-silver refractive outer contour hairline
ctx.addPath(cloudPath)
ctx.setStrokeColor(CGColor(red: 0.57, green: 0.69, blue: 0.84, alpha: 0.82))
ctx.setLineWidth(6)
ctx.strokePath()

// Up-left (~11 o'clock) tail-less rounded macOS pointer dart
let pointer = CGMutablePath()
pointer.move(to: svgPt(376.926, 449.171))
pointer.addCurve(to: svgPt(393.233, 386.781), control1: svgPt(370.200, 426.962), control2: svgPt(376.500, 402.858))
pointer.addCurve(to: svgPt(456.225, 372.980), control1: svgPt(409.965, 370.704), control2: svgPt(434.302, 365.372))
pointer.addLine(to: svgPt(628.845, 432.905))
pointer.addCurve(to: svgPt(670.324, 491.148), control1: svgPt(653.655, 441.516), control2: svgPt(670.298, 464.885))
pointer.addCurve(to: svgPt(628.956, 549.470), control1: svgPt(670.349, 517.410), control2: svgPt(653.750, 540.812))
pointer.addLine(to: svgPt(581.616, 566.002))
pointer.addCurve(to: svgPt(564.698, 584.351), control1: svgPt(572.714, 569.110), control2: svgPt(567.075, 575.226))
pointer.addLine(to: svgPt(552.059, 632.874))
pointer.addCurve(to: svgPt(493.550, 679.020), control1: svgPt(545.091, 659.623), control2: svgPt(521.186, 678.477))
pointer.addCurve(to: svgPt(433.274, 635.207), control1: svgPt(465.913, 679.562), control2: svgPt(441.286, 661.662))
pointer.closeSubpath()

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 16, color: CGColor(red: 0.02, green: 0.04, blue: 0.32, alpha: 0.24))
ctx.addPath(pointer)
ctx.clip()
let ptrColors = [
    CGColor(red: 0.051, green: 0.298, blue: 0.451, alpha: 1.0),
    CGColor(red: 0.031, green: 0.141, blue: 0.369, alpha: 1.0),
    CGColor(red: 0.024, green: 0.039, blue: 0.322, alpha: 1.0)
] as CFArray
let ptrGrad = CGGradient(colorsSpace: cs, colors: ptrColors, locations: [0.0, 0.56, 1.0])!
ctx.drawLinearGradient(ptrGrad, start: svgPt(385, 372), end: svgPt(558, 668), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
ctx.restoreGState()
ctx.restoreGState()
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
    <key>CFBundleLocalizations</key>
    <array>
        <string>en</string>
        <string>zh-Hans</string>
    </array>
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
    <false/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>OpenSkyDive listens to your voice so you can speak naturally with Gemini 4 Live while it sees and operates your Mac.</string>
    <key>NSScreenCaptureUsageDescription</key>
    <string>OpenSkyDive captures your display so Gemini 4 Live can see your screen, draw spatial guides, and execute Computer Use actions.</string>
    <key>NSCameraUsageDescription</key>
    <string>OpenSkyDive optionally accesses your camera when you ask it to read physical notes or objects via the floating camera preview.</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>OpenSkyDive uses macOS automation events to assist across applications.</string>
</dict>
</plist>
PLIST

mkdir -p "$APP_DIR/Contents/Resources/en.lproj" "$APP_DIR/Contents/Resources/zh-Hans.lproj"

cat > "$APP_DIR/Contents/Resources/en.lproj/InfoPlist.strings" <<'STRINGS'
"CFBundleDisplayName" = "OpenSkyDive";
"CFBundleName" = "OpenSkyDive";
"NSMicrophoneUsageDescription" = "OpenSkyDive listens to your voice so you can speak naturally with Gemini 4 Live while it sees and operates your Mac.";
"NSScreenCaptureUsageDescription" = "OpenSkyDive captures your display so Gemini 4 Live can see your screen, draw spatial guides, and execute Computer Use actions.";
"NSCameraUsageDescription" = "OpenSkyDive optionally accesses your camera when you ask it to read physical notes or objects via the floating camera preview.";
"NSAppleEventsUsageDescription" = "OpenSkyDive uses macOS automation events to assist across applications.";
STRINGS

cat > "$APP_DIR/Contents/Resources/zh-Hans.lproj/InfoPlist.strings" <<'STRINGS'
"CFBundleDisplayName" = "OpenSkyDive";
"CFBundleName" = "OpenSkyDive";
"NSMicrophoneUsageDescription" = "OpenSkyDive 需要访问麦克风，以便你通过自然语音与 Gemini 4 Live 实时交流并操控 Mac。";
"NSScreenCaptureUsageDescription" = "OpenSkyDive 需要屏幕录制权限，以便 Gemini 4 Live 实时查看屏幕内容、绘制视觉引导并执行桌面操作。";
"NSCameraUsageDescription" = "当你希望 OpenSkyDive 通过浮动实时镜头识别纸质笔记或实物时，需要访问摄像头。";
"NSAppleEventsUsageDescription" = "OpenSkyDive 使用 macOS 自动化事件跨应用协助完成你的指令。";
STRINGS

plutil -lint "$APP_DIR/Contents/Info.plist"
plutil -lint "$APP_DIR/Contents/Resources/en.lproj/InfoPlist.strings"
plutil -lint "$APP_DIR/Contents/Resources/zh-Hans.lproj/InfoPlist.strings"

detect_signing_identity() {
  local identities
  identities="$(security find-identity -v -p codesigning 2>/dev/null || true)"

  # 1. Prefer dedicated local self-signed dev certificate ("OpenSkyDive Dev")
  if printf '%s\n' "$identities" | grep -q '"OpenSkyDive Dev"'; then
    printf '%s\n' "OpenSkyDive Dev"
    return 0
  fi

  # 2. Otherwise use the first valid Apple Development certificate in Keychain
  local apple_dev
  apple_dev="$(printf '%s\n' "$identities" | sed -n 's/.*"\(Apple Development:[^"]*\)".*/\1/p' | head -n 1 || true)"
  if [[ -n "$apple_dev" ]]; then
    printf '%s\n' "$apple_dev"
    return 0
  fi

  # 3. Fallback to ad-hoc signing
  printf '%s\n' "-"
}

if [[ "$SIGN_EXPLICIT" != "true" ]]; then
  SIGN_IDENTITY="$(detect_signing_identity)"
fi

if [[ "$SIGN_IDENTITY" == "-" ]]; then
  echo "==> Code-signing with ad-hoc identity (-)..."
  echo "    Note: Ad-hoc signatures change CDHash on every rebuild, which resets macOS"
  echo "          Screen Recording & Accessibility (TCC) permissions."
  echo "    Tip:  Create a local self-signed Code Signing certificate named"
  echo "          \"OpenSkyDive Dev\" in Keychain Access (Certificate Assistant ->"
  echo "          Create a Certificate -> Code Signing) and re-run this script"
  echo "          so permissions persist automatically across rebuilds."
else
  echo "==> Code-signing with persistent identity: ${SIGN_IDENTITY}..."
  echo "    (macOS TCC permissions will persist across rebuilds)"
fi
codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_DIR"
codesign --verify --deep --strict --verbose=2 "$APP_DIR"

echo "==> Built successfully: $APP_DIR"
ls -lh "$APP_DIR/Contents/MacOS/$APP_NAME" "$APP_DIR/Contents/Resources/AppIcon.icns"

if [[ "$DO_RUN" == "true" ]]; then
  echo "==> Stopping any running ${APP_NAME} instance..."
  pkill -x "$APP_NAME" 2>/dev/null || true
  sleep 0.3
  echo "==> Launching ${APP_NAME}.app..."
  if [[ -n "${GEMINI_API_KEY:-}" ]]; then
    open --env "GEMINI_API_KEY=${GEMINI_API_KEY}" "$APP_DIR"
  else
    open "$APP_DIR"
  fi
fi
