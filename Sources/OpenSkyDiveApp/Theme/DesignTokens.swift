import AppKit
import SwiftUI

// MARK: - OpenAI Skydive Visual Design System & Optical Glass Tokens

public enum DesignTokens {
    public enum Colors {
        public static func adaptive(light: UInt32, dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
            Color(nsColor: NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                let hex = isDark ? dark : light
                let alpha = isDark ? darkAlpha : lightAlpha
                return NSColor(
                    red: CGFloat((hex >> 16) & 0xFF) / 255.0,
                    green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                    blue: CGFloat(hex & 0xFF) / 255.0,
                    alpha: alpha
                )
            })
        }

        // Native macOS Window Surfaces & Text
        public static let bgPage = adaptive(light: 0xF5F9FE, dark: 0x111419)
        public static let bgSurface = adaptive(light: 0xFFFFFF, dark: 0x1A1D24)
        public static let bgSubtle = adaptive(light: 0xEEF4FB, dark: 0x222630)
        public static let hairline = adaptive(light: 0x0B1626, dark: 0xFFFFFF, lightAlpha: 0.10, darkAlpha: 0.13)
        public static let specularRim = adaptive(light: 0xFFFFFF, dark: 0xFFFFFF, lightAlpha: 0.78, darkAlpha: 0.16)
        public static let textPrimary = adaptive(light: 0x0B1524, dark: 0xF5F8FC)
        public static let textSecondary = adaptive(light: 0x4E6078, dark: 0x99A7BA)
        public static let accentPrimary = adaptive(light: 0x0A66FF, dark: 0x3B82F6)

        // Expanded `Talk or type` Bar (Sky-Blue liquid glass in Light / Charcoal frosted glass in Dark)
        public static let hudSkyGlassTop = adaptive(light: 0x96E3FF, dark: 0x1E2128, lightAlpha: 0.78, darkAlpha: 0.86)
        public static let hudSkyGlassBottom = adaptive(light: 0x69CBFF, dark: 0x16181E, lightAlpha: 0.72, darkAlpha: 0.88)
        public static let hudSkyBorder = adaptive(light: 0x1C7CF7, dark: 0xFFFFFF, lightAlpha: 0.42, darkAlpha: 0.15)
        public static let hudSkyText = adaptive(light: 0x08203E, dark: 0xF5F8FC)
        public static let hudSkyPlaceholder = adaptive(light: 0x0D3566, dark: 0x9AA7B8, lightAlpha: 0.62, darkAlpha: 0.72)

        // Compact Voice Pill & Dynamic Status Sub-Pill Frosted Glass
        public static let pillGlassTint = adaptive(light: 0xFFFFFF, dark: 0x1B1D23, lightAlpha: 0.80, darkAlpha: 0.84)
        public static let pillBorder = adaptive(light: 0x0B1626, dark: 0xFFFFFF, lightAlpha: 0.12, darkAlpha: 0.15)

        // Contextual Safety Popover (Exact Skydive Dark Charcoal `#1A1B1E`)
        public static let safetyPopoverBg = Color(red: 26.0 / 255.0, green: 27.0 / 255.0, blue: 30.0 / 255.0)
        public static let safetyPopoverBorder = Color.white.opacity(0.14)

        // Semantic Status Colors
        public static let stateIdle = adaptive(light: 0x94A3B8, dark: 0x64748B)
        public static let stateSee = adaptive(light: 0x0EA5E9, dark: 0x38BDF8)
        public static let stateAnnotate = adaptive(light: 0x06B6D4, dark: 0x22D3EE)
        public static let stateAct = adaptive(light: 0x2563EB, dark: 0x4F83FF)
        public static let stateReady = adaptive(light: 0x16A34A, dark: 0x34C759)
        public static let stateGreenCheck = Color(red: 52.0 / 255.0, green: 199.0 / 255.0, blue: 89.0 / 255.0)
        public static let stateWarn = adaptive(light: 0xD97706, dark: 0xF59E0B)
        public static let stateAbort = adaptive(light: 0xDC2626, dark: 0xEF4444)

        // Shadows & Scrims
        public static let spotlightScrim = Color(red: 8.0 / 255.0, green: 16.0 / 255.0, blue: 28.0 / 255.0).opacity(0.36)
        public static let hudShadow = Color(red: 6.0 / 255.0, green: 24.0 / 255.0, blue: 56.0 / 255.0).opacity(0.24)
        public static let cardShadow = Color.black.opacity(0.20)
    }

    public enum Geometry {
        // Generous transparent shadow padding around floating NSPanels so drop shadows NEVER clip!
        public static let panelShadowPaddingH: CGFloat = 28
        public static let panelShadowPaddingV: CGFloat = 28

        public static let expandedBarWidth: CGFloat = 432
        public static let expandedBarHeight: CGFloat = 50
        public static let compactOrbSize: CGFloat = 44
        public static let screenEdgeMargin: CGFloat = 10
        public static let keycapCornerRadius: CGFloat = 6
        public static let cardCornerRadius: CGFloat = 18
        public static let safetyPopoverCornerRadius: CGFloat = 12
    }

    public enum Motion {
        public static let springSnappy = Animation.spring(response: 0.28, dampingFraction: 0.84)
        public static let springBouncy = Animation.spring(response: 0.34, dampingFraction: 0.72)
        public static let quickEaseOut = Animation.easeOut(duration: 0.18)
    }
}

// MARK: - Properly Clipped NSVisualEffectView Bridge (Zero Gray Corner Slab Bleed!)

/// Native `NSVisualEffectView` subclass that applies BOTH CALayer corner clipping AND a pixel-accurate
/// `maskImage` matching the exact rounded rectangle / capsule geometry on every layout pass.
@MainActor
public final class ClippedVisualEffectNSView: NSVisualEffectView {
    public var clipCornerRadius: CGFloat = 0 {
        didSet {
            guard abs(clipCornerRadius - oldValue) > 0.1 else { return }
            updateMaskAndLayer()
        }
    }

    public var isCapsule: Bool = false {
        didSet {
            guard isCapsule != oldValue else { return }
            updateMaskAndLayer()
        }
    }

    private var lastMaskSize: CGSize = .zero
    private var lastMaskRadius: CGFloat = -1

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerCurve = .continuous
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerCurve = .continuous
    }

    public override func layout() {
        super.layout()
        updateMaskAndLayer()
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateMaskAndLayer()
    }

    public func updateMaskAndLayer() {
        wantsLayer = true
        let size = bounds.size
        let effectiveRadius: CGFloat
        if isCapsule {
            effectiveRadius = min(size.width, size.height) / 2.0
        } else {
            effectiveRadius = min(clipCornerRadius, min(size.width, size.height) / 2.0)
        }

        layer?.cornerRadius = effectiveRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true

        guard size.width > 1, size.height > 1 else { return }
        if abs(size.width - lastMaskSize.width) > 0.5
            || abs(size.height - lastMaskSize.height) > 0.5
            || abs(effectiveRadius - lastMaskRadius) > 0.25 {
            lastMaskSize = size
            lastMaskRadius = effectiveRadius
            let shapeMask = CAShapeLayer()
            shapeMask.path = CGPath(
                roundedRect: CGRect(origin: .zero, size: size),
                cornerWidth: effectiveRadius,
                cornerHeight: effectiveRadius,
                transform: nil
            )
            layer?.mask = shapeMask
            maskImage = Self.makeRoundedMaskImage(size: size, cornerRadius: effectiveRadius)
        }
    }

    private static func makeRoundedMaskImage(size: CGSize, cornerRadius: CGFloat) -> NSImage {
        NSImage(size: size, flipped: false) { rect in
            NSColor.clear.setFill()
            rect.fill()
            let insetRect = rect.insetBy(dx: 0.5, dy: 0.5)
            let clampedR = min(cornerRadius, min(insetRect.width, insetRect.height) / 2.0)
            let path = NSBezierPath(
                roundedRect: insetRect,
                xRadius: clampedR,
                yRadius: clampedR
            )
            NSColor.black.setFill()
            path.fill()
            return true
        }
    }
}

public struct VisualEffectBlur: NSViewRepresentable {
    public var material: NSVisualEffectView.Material
    public var blendingMode: NSVisualEffectView.BlendingMode
    public var state: NSVisualEffectView.State
    public var cornerRadius: CGFloat
    public var isCapsule: Bool

    public init(
        material: NSVisualEffectView.Material = .hudWindow,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow,
        state: NSVisualEffectView.State = .active,
        cornerRadius: CGFloat = 0,
        isCapsule: Bool = false
    ) {
        self.material = material
        self.blendingMode = blendingMode
        self.state = state
        self.cornerRadius = cornerRadius
        self.isCapsule = isCapsule
    }

    public func makeNSView(context: Context) -> ClippedVisualEffectNSView {
        let view = ClippedVisualEffectNSView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        view.isEmphasized = true
        view.clipCornerRadius = cornerRadius
        view.isCapsule = isCapsule
        view.updateMaskAndLayer()
        return view
    }

    public func updateNSView(_ nsView: ClippedVisualEffectNSView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
        nsView.clipCornerRadius = cornerRadius
        nsView.isCapsule = isCapsule
        nsView.updateMaskAndLayer()
    }
}

// MARK: - Monochrome 7-Lobe Cloud-Orb Menu Bar Template Icon

@MainActor
public enum MenuBarIconFactory {
    public static func makeTemplateImage(activeDotColor: NSColor? = nil) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: true) { _ in
            let cx: CGFloat = 9.0
            let cy: CGFloat = 9.0
            let outerR: CGFloat = 7.4

            // 7-lobe scalloped cloud silhouette
            let cloud = NSBezierPath()
            let steps = 84
            for i in 0...steps {
                let theta = -CGFloat.pi / 2 + (2 * CGFloat.pi * CGFloat(i)) / CGFloat(steps)
                let phi = theta + CGFloat.pi / 2
                let wave = 0.03 + 0.97 * (0.5 + 0.5 * cos(7.0 * phi))
                let r = outerR * (0.81 + 0.19 * pow(wave, 0.62))
                let pt = NSPoint(x: cx + r * cos(theta), y: cy + r * sin(theta))
                if i == 0 {
                    cloud.move(to: pt)
                } else {
                    cloud.line(to: pt)
                }
            }
            cloud.close()

            // Subtract centered rounded right-pointing pointer arrowhead using even-odd fill
            let ptr = NSBezierPath()
            ptr.move(to: NSPoint(x: 6.9, y: 6.3))
            ptr.line(to: NSPoint(x: 7.7, y: 9.0))
            ptr.line(to: NSPoint(x: 6.9, y: 11.7))
            ptr.line(to: NSPoint(x: 12.1, y: 9.0))
            ptr.close()

            cloud.append(ptr)
            cloud.windingRule = .evenOdd
            NSColor.labelColor.setFill()
            cloud.fill()

            if let dotColor = activeDotColor {
                dotColor.setFill()
                let dot = NSBezierPath(ovalIn: NSRect(x: 13.4, y: 1.4, width: 4.0, height: 4.0))
                dot.fill()
            }
            return true
        }
        image.isTemplate = (activeDotColor == nil)
        return image
    }
}

// MARK: - Live Voice/Text Overlay Color Parser

public enum SkydiveColorParser {
    /// Parses named colors ("green", "red", "white", "black", "blue", etc.) or hex ("#34C759") into SwiftUI `Color`.
    public static func parse(_ raw: String?, fallback: Color) -> Color {
        guard let raw else { return fallback }
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !clean.isEmpty else { return fallback }

        switch clean {
        case "green", "emerald", "lime":
            return Color(red: 52.0 / 255.0, green: 199.0 / 255.0, blue: 89.0 / 255.0) // Skydive v1_ps_08 bright green
        case "red", "crimson", "rose":
            return Color(red: 239.0 / 255.0, green: 56.0 / 255.0, blue: 56.0 / 255.0)
        case "blue", "sky", "skyblue", "azure":
            return Color(red: 41.0 / 255.0, green: 139.0 / 255.0, blue: 255.0 / 255.0)
        case "cyan", "aqua", "teal":
            return Color(red: 14.0 / 255.0, green: 185.0 / 255.0, blue: 224.0 / 255.0)
        case "yellow", "gold":
            return Color(red: 255.0 / 255.0, green: 214.0 / 255.0, blue: 10.0 / 255.0)
        case "orange", "amber":
            return Color(red: 255.0 / 255.0, green: 149.0 / 255.0, blue: 0.0 / 255.0)
        case "purple", "violet", "indigo":
            return Color(red: 139.0 / 255.0, green: 92.0 / 255.0, blue: 246.0 / 255.0)
        case "pink", "magenta":
            return Color(red: 255.0 / 255.0, green: 55.0 / 255.0, blue: 130.0 / 255.0)
        case "white", "light":
            return Color.white
        case "black", "dark", "charcoal":
            return Color(red: 20.0 / 255.0, green: 21.0 / 255.0, blue: 24.0 / 255.0)
        case "gray", "grey":
            return Color(red: 100.0 / 255.0, green: 112.0 / 255.0, blue: 128.0 / 255.0)
        default:
            break
        }

        var hexStr = clean
        if hexStr.hasPrefix("#") {
            hexStr.removeFirst()
        }
        if hexStr.count == 3 {
            hexStr = hexStr.map { "\($0)\($0)" }.joined()
        }
        guard hexStr.count == 6, let value = UInt32(hexStr, radix: 16) else {
            return fallback
        }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }

    public static func isDarkColor(_ raw: String?) -> Bool {
        guard let raw else { return false }
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if ["black", "dark", "charcoal", "navy", "indigo", "purple", "blue", "red"].contains(clean) {
            return true
        }
        var hexStr = clean
        if hexStr.hasPrefix("#") { hexStr.removeFirst() }
        if hexStr.count == 3 { hexStr = hexStr.map { "\($0)\($0)" }.joined() }
        guard hexStr.count == 6, let value = UInt32(hexStr, radix: 16) else { return false }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
        return luminance < 0.44
    }
}

// MARK: - Vibrant Always-Active macOS Switch & Primary Button Styles

/// Crisp native-proportioned macOS switch (38×22pt) that ALWAYS renders vibrant system blue when ON,
/// even when the Settings window is rendered offscreen or another macOS app has foreground focus.
public struct SkydiveSwitchToggleStyle: ToggleStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        Button {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.82)) {
                configuration.isOn.toggle()
            }
        } label: {
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule()
                    .fill(
                        configuration.isOn
                            ? DesignTokens.Colors.accentPrimary
                            : DesignTokens.Colors.textPrimary.opacity(0.18)
                    )
                    .frame(width: 38, height: 22)
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                configuration.isOn
                                    ? Color.white.opacity(0.18)
                                    : DesignTokens.Colors.hairline,
                                lineWidth: 0.75
                            )
                    )

                Circle()
                    .fill(Color.white)
                    .frame(width: 18, height: 18)
                    .shadow(color: Color.black.opacity(0.22), radius: 2, x: 0, y: 1)
                    .padding(2)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(configuration.isOn ? "On" : "Off")
    }
}

/// Explicit vibrant macOS blue CTA button that never washes out to dull gray when the window isn't key.
public struct SkydivePrimaryButtonStyle: ButtonStyle {
    public var compact: Bool

    public init(compact: Bool = false) {
        self.compact = compact
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 12 : 13.5, weight: .semibold))
            .foregroundStyle(Color.white)
            .padding(.horizontal, compact ? 11 : 16)
            .frame(height: compact ? 26 : 34)
            .background(
                RoundedRectangle(cornerRadius: compact ? 7 : 9, style: .continuous)
                    .fill(DesignTokens.Colors.accentPrimary.opacity(configuration.isPressed ? 0.82 : 1.0))
            )
            .overlay(
                RoundedRectangle(cornerRadius: compact ? 7 : 9, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75)
            )
            .shadow(color: DesignTokens.Colors.accentPrimary.opacity(0.28), radius: 6, x: 0, y: 2)
    }
}

// MARK: - Tactile Sculpted macOS Keycap Chip

public struct KeycapChip: View {
    public let text: String
    public var accent: Color?
    public var compact: Bool

    public init(_ text: String, accent: Color? = nil, compact: Bool = false) {
        self.text = text
        self.accent = accent
        self.compact = compact
    }

    public var body: some View {
        Text(text)
            .font(.system(size: compact ? 10.5 : 12, weight: .semibold, design: .monospaced))
            .foregroundStyle(accent ?? DesignTokens.Colors.textPrimary)
            .padding(.horizontal, compact ? 6 : 8)
            .padding(.vertical, compact ? 2.5 : 4)
            .background(
                RoundedRectangle(cornerRadius: compact ? 5 : DesignTokens.Geometry.keycapCornerRadius, style: .continuous)
                    .fill((accent ?? DesignTokens.Colors.textPrimary).opacity(accent != nil ? 0.14 : 0.07))
            )
            .overlay(
                RoundedRectangle(cornerRadius: compact ? 5 : DesignTokens.Geometry.keycapCornerRadius, style: .continuous)
                    .strokeBorder((accent ?? DesignTokens.Colors.hairline).opacity(accent != nil ? 0.36 : 1), lineWidth: 0.75)
            )
    }
}

// MARK: - macOS Key Symbol Formatter

public enum KeyGlyphFormatter {
    public static func symbol(for rawKey: String) -> String {
        switch rawKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "command", "cmd", "meta", "super": return "⌘"
        case "control", "ctrl": return "⌃"
        case "option", "alt": return "⌥"
        case "shift": return "⇧"
        case "return", "enter": return "↩"
        case "escape", "esc": return "⎋"
        case "tab": return "⇥"
        case "space", " ": return "␣"
        case "backspace", "delete": return "⌫"
        case "forwarddelete", "del": return "⌦"
        case "up", "arrowup": return "↑"
        case "down", "arrowdown": return "↓"
        case "left", "arrowleft": return "←"
        case "right", "arrowright": return "→"
        case "capslock": return "⇪"
        default:
            return rawKey.count == 1 ? rawKey.uppercased() : rawKey
        }
    }

    public static func symbols(for keys: [String]) -> [String] {
        keys.map(symbol(for:))
    }
}
