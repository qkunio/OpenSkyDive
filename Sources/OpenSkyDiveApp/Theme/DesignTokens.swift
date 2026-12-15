import AppKit
import SwiftUI

// MARK: - Stratosphere Optical Glass & Aerodynamic Telemetry Tokens

public enum DesignTokens {
    // Adaptive Light / Dark Colors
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

        // Surfaces & Text
        public static let bgPage = adaptive(light: 0xF4F8FD, dark: 0x08111E)
        public static let bgSurface = adaptive(light: 0xFFFFFF, dark: 0x0F1C2E)
        public static let bgSubtle = adaptive(light: 0xEAF1FA, dark: 0x14243A)
        public static let bgGlassTint = adaptive(light: 0xFFFFFF, dark: 0x0C1626, lightAlpha: 0.56, darkAlpha: 0.62)
        public static let hairline = adaptive(light: 0x0B1626, dark: 0xD2E8FF, lightAlpha: 0.11, darkAlpha: 0.15)
        public static let specularRim = adaptive(light: 0xFFFFFF, dark: 0xD2E8FF, lightAlpha: 0.72, darkAlpha: 0.22)
        public static let textPrimary = adaptive(light: 0x0B1626, dark: 0xF0F6FC)
        public static let textSecondary = adaptive(light: 0x475A72, dark: 0x8EA6C2)
        public static let accentPrimary = adaptive(light: 0x0A66FF, dark: 0x3B82F6)

        // Canonical State Telemetry Colors (Shared 1:1 with docs/ Showcase)
        public static let stateIdle = adaptive(light: 0x94A3B8, dark: 0x64748B)
        public static let stateSee = adaptive(light: 0x0EA5E9, dark: 0x38BDF8)
        public static let stateAnnotate = adaptive(light: 0x06B6D4, dark: 0x22D3EE)
        public static let stateAct = adaptive(light: 0x3B5BFF, dark: 0x5B73FF)
        public static let stateReady = adaptive(light: 0x10B981, dark: 0x34D399)
        public static let stateWarn = adaptive(light: 0xD97706, dark: 0xF59E0B)
        public static let stateAbort = adaptive(light: 0xDC2626, dark: 0xEF4444)

        // Overlay Scrims & Shadows
        public static let spotlightScrim = Color(red: 8.0 / 255.0, green: 16.0 / 255.0, blue: 28.0 / 255.0).opacity(0.38)
        public static let capsuleShadow = Color(red: 4.0 / 255.0, green: 14.0 / 255.0, blue: 32.0 / 255.0).opacity(0.28)
    }

    public enum Geometry {
        public static let capsuleHeight: CGFloat = 44
        public static let capsuleCornerRadius: CGFloat = 22
        public static let capsuleExpandedWidth: CGFloat = 392
        public static let capsuleExpandedHeight: CGFloat = 94
        public static let screenEdgeMargin: CGFloat = 16
        public static let popoverCornerRadius: CGFloat = 18
        public static let tileCornerRadius: CGFloat = 14
        public static let keycapCornerRadius: CGFloat = 7
        public static let auraStrokeWidth: CGFloat = 2
        public static let auraCornerRadius: CGFloat = 10
    }

    public enum Motion {
        public static let springSnappy = Animation.spring(response: 0.28, dampingFraction: 0.82)
        public static let springBouncy = Animation.spring(response: 0.34, dampingFraction: 0.70)
        public static let quickEaseOut = Animation.easeOut(duration: 0.18)
        public static let auraFade = Animation.easeOut(duration: 0.22)
    }
}

// MARK: - Native NSVisualEffectView Optical Glass Bridge

public struct VisualEffectBlur: NSViewRepresentable {
    public var material: NSVisualEffectView.Material
    public var blendingMode: NSVisualEffectView.BlendingMode
    public var state: NSVisualEffectView.State

    public init(
        material: NSVisualEffectView.Material = .hudWindow,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow,
        state: NSVisualEffectView.State = .active
    ) {
        self.material = material
        self.blendingMode = blendingMode
        self.state = state
    }

    public func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        view.isEmphasized = true
        return view
    }

    public func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
    }
}

// MARK: - OpenSkyDive Vector Brand Mark (Zero-Asset Native Rendering)

public struct OpenSkyDiveLogoMark: View {
    public var size: CGFloat

    public init(size: CGFloat = 32) {
        self.size = size
    }

    public var body: some View {
        Canvas { ctx, canvasSize in
            let s = min(canvasSize.width, canvasSize.height)
            let scale = s / 1024.0
            let ox = (canvasSize.width - s) / 2
            let oy = (canvasSize.height - s) / 2

            ctx.translateBy(x: ox, y: oy)
            ctx.scaleBy(x: scale, y: scale)

            // Squircle backdrop
            let sq = Path(roundedRect: CGRect(x: 64, y: 64, width: 896, height: 896), cornerRadius: 204)
            ctx.fill(
                sq,
                with: .linearGradient(
                    Gradient(colors: [
                        Color(red: 0.22, green: 0.74, blue: 0.97),
                        Color(red: 0.04, green: 0.40, blue: 1.0),
                        Color(red: 0.035, green: 0.10, blue: 0.26)
                    ]),
                    startPoint: CGPoint(x: 120, y: 80),
                    endPoint: CGPoint(x: 900, y: 940)
                )
            )
            ctx.stroke(sq, with: .color(.white.opacity(0.26)), lineWidth: 12)

            // Orbital telemetry ring
            let outerRing = Path(ellipseIn: CGRect(x: 512 - 310, y: 512 - 310, width: 620, height: 620))
            ctx.stroke(
                outerRing,
                with: .color(Color(red: 0.49, green: 0.83, blue: 0.99).opacity(0.55)),
                style: StrokeStyle(lineWidth: 18, lineCap: .round, dash: [310, 120, 220, 140])
            )

            // Click target ripple at tip
            let ripple1 = Path(ellipseIn: CGRect(x: 332 - 52, y: 320 - 52, width: 104, height: 104))
            ctx.stroke(ripple1, with: .color(Color(red: 0.73, green: 0.90, blue: 0.99).opacity(0.85)), lineWidth: 14)

            // Telemetry node
            let node = Path(ellipseIn: CGRect(x: 748 - 22, y: 677 - 22, width: 44, height: 44))
            ctx.fill(node, with: .color(Color(red: 0.88, green: 0.95, blue: 1.0)))

            // Delta-cursor upper-right wing facet
            var topFacet = Path()
            topFacet.move(to: CGPoint(x: 332, y: 320))
            topFacet.addLine(to: CGPoint(x: 691, y: 509))
            topFacet.addLine(to: CGPoint(x: 505, y: 527))
            topFacet.closeSubpath()
            ctx.fill(topFacet, with: .color(.white))

            // Delta-cursor lower-left wing facet
            var bottomFacet = Path()
            bottomFacet.move(to: CGPoint(x: 332, y: 320))
            bottomFacet.addLine(to: CGPoint(x: 505, y: 527))
            bottomFacet.addLine(to: CGPoint(x: 453, y: 707))
            bottomFacet.closeSubpath()
            ctx.fill(bottomFacet, with: .color(Color(red: 0.75, green: 0.89, blue: 1.0)))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Crisp 18x18 monochrome template image for macOS Menu Bar `NSStatusItem` / `MenuBarExtra`.
@MainActor
public enum MenuBarIconFactory {
    public static func makeTemplateImage(activeDotColor: NSColor? = nil) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: true) { _ in
            // Delta-cursor silhouette
            let cursor = NSBezierPath()
            cursor.move(to: NSPoint(x: 4.2, y: 3.8))
            cursor.line(to: NSPoint(x: 14.5, y: 9.2))
            cursor.line(to: NSPoint(x: 9.2, y: 9.8))
            cursor.line(to: NSPoint(x: 7.7, y: 15.0))
            cursor.close()
            NSColor.labelColor.setFill()
            cursor.fill()

            // Click arc around tip
            let tipArc = NSBezierPath()
            tipArc.appendArc(
                withCenter: NSPoint(x: 4.6, y: 4.2),
                radius: 3.1,
                startAngle: 155,
                endAngle: 285,
                clockwise: false
            )
            tipArc.lineWidth = 1.35
            tipArc.lineCapStyle = .round
            NSColor.labelColor.setStroke()
            tipArc.stroke()

            // Outer telemetry sweep
            let orbitArc = NSBezierPath()
            orbitArc.appendArc(
                withCenter: NSPoint(x: 9.5, y: 9.5),
                radius: 6.2,
                startAngle: -25,
                endAngle: 48,
                clockwise: false
            )
            orbitArc.lineWidth = 1.25
            orbitArc.lineCapStyle = .round
            NSColor.labelColor.withAlphaComponent(0.7).setStroke()
            orbitArc.stroke()

            if let dotColor = activeDotColor {
                dotColor.setFill()
                let dot = NSBezierPath(ovalIn: NSRect(x: 12.8, y: 1.6, width: 4.0, height: 4.0))
                dot.fill()
            }
            return true
        }
        image.isTemplate = (activeDotColor == nil)
        return image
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
            .padding(.horizontal, compact ? 5 : 7)
            .padding(.vertical, compact ? 2 : 3.5)
            .background(
                RoundedRectangle(cornerRadius: compact ? 5 : DesignTokens.Geometry.keycapCornerRadius, style: .continuous)
                    .fill((accent ?? DesignTokens.Colors.textPrimary).opacity(accent != nil ? 0.14 : 0.08))
            )
            .overlay(
                RoundedRectangle(cornerRadius: compact ? 5 : DesignTokens.Geometry.keycapCornerRadius, style: .continuous)
                    .strokeBorder((accent ?? DesignTokens.Colors.hairline).opacity(accent != nil ? 0.36 : 1), lineWidth: 0.75)
            )
    }
}

// MARK: - macOS Key Symbol Formatter (Canonical Gemini 4 Keys -> macOS Glyphs)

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
