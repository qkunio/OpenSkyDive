import AppKit
import SwiftUI

// MARK: - OpenAI Skydive Visual Design System & Liquid Glass Tokens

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

        // MARK: Native macOS Window Surfaces & Text
        public static let bgPage = adaptive(light: 0xF5F9FE, dark: 0x111419)
        public static let bgSurface = adaptive(light: 0xFFFFFF, dark: 0x1A1D24)
        public static let bgSubtle = adaptive(light: 0xEEF4FB, dark: 0x222630)
        public static let hairline = adaptive(light: 0x0B1626, dark: 0xFFFFFF, lightAlpha: 0.10, darkAlpha: 0.13)
        public static let specularRim = adaptive(light: 0xFFFFFF, dark: 0xFFFFFF, lightAlpha: 0.78, darkAlpha: 0.16)
        public static let textPrimary = adaptive(light: 0x111318, dark: 0xF4F5F8)
        public static let textSecondary = adaptive(light: 0x4E6078, dark: 0x99A7BA)
        public static let accentPrimary = adaptive(light: 0x0A66FF, dark: 0x3B82F6)

        // MARK: Idle Neutral Liquid Glass Bar (`Control computer`)
        public static let idleBarGlassTop = adaptive(light: 0xA2B4BA, dark: 0x344650, lightAlpha: 0.42, darkAlpha: 0.46)
        public static let idleBarGlassBottom = adaptive(light: 0xB7B8B9, dark: 0x46484F, lightAlpha: 0.36, darkAlpha: 0.50)
        public static let idleBarTint = adaptive(light: 0xA8B5B9, dark: 0x3A454D, lightAlpha: 0.24, darkAlpha: 0.34)
        public static let idleBarRimTop = adaptive(light: 0xEBFEFF, dark: 0xFFFFFF, lightAlpha: 0.94, darkAlpha: 0.28)
        public static let idleBarRimMid = adaptive(light: 0x8C9194, dark: 0x8C9194, lightAlpha: 0.52, darkAlpha: 0.22)
        public static let idleBarRimBottom = adaptive(light: 0xDEDEDD, dark: 0xFFFFFF, lightAlpha: 0.86, darkAlpha: 0.18)
        public static let idleBarInnerSheen = adaptive(light: 0xF6FBFB, dark: 0xFFFFFF, lightAlpha: 0.48, darkAlpha: 0.12)
        public static let idleBarFocusRing = adaptive(light: 0x3B82F6, dark: 0x60A5FA, lightAlpha: 0.78, darkAlpha: 0.72)
        public static let idleBarText = adaptive(light: 0x111824, dark: 0xF5F8FC)
        public static let idleBarPlaceholder = adaptive(light: 0x1D2838, dark: 0xE2E8F0, lightAlpha: 0.68, darkAlpha: 0.68)

        // MARK: Active Voice Iridescent Sky-Blue Glass Bar (`Talk or type`)
        public static let voiceBarGlassTop = adaptive(light: 0xA4C2D5, dark: 0x365675, lightAlpha: 0.54, darkAlpha: 0.56)
        public static let voiceBarGlassMid = adaptive(light: 0x96AFCB, dark: 0x304F71, lightAlpha: 0.50, darkAlpha: 0.54)
        public static let voiceBarGlassBottom = adaptive(light: 0xA7B4CF, dark: 0x484E7A, lightAlpha: 0.52, darkAlpha: 0.58)
        public static let voiceBarTint = adaptive(light: 0x8DB8DC, dark: 0x365675, lightAlpha: 0.30, darkAlpha: 0.42)
        public static let voiceBarLavenderGlint = adaptive(light: 0xACA7DF, dark: 0x7E76CC, lightAlpha: 0.43, darkAlpha: 0.28)
        public static let voiceBarRimTop = adaptive(light: 0xCAE0F7, dark: 0xCAE0F7, lightAlpha: 0.92, darkAlpha: 0.36)
        public static let voiceBarRimMid = adaptive(light: 0x788994, dark: 0x788994, lightAlpha: 0.44, darkAlpha: 0.24)
        public static let voiceBarRimBottom = adaptive(light: 0xD4DEEE, dark: 0xA5B4CF, lightAlpha: 0.84, darkAlpha: 0.24)
        public static let voiceBarInnerGlow = adaptive(light: 0xDCE7FF, dark: 0x93C5FD, lightAlpha: 0.52, darkAlpha: 0.22)
        public static let voiceBarWaveform = Color(red: 250.0 / 255.0, green: 252.0 / 255.0, blue: 255.0 / 255.0).opacity(0.89)

        // Backward-compatible aliases used by Wave-1 FloatingHUDView
        public static let hudSkyGlassTop = voiceBarGlassTop
        public static let hudSkyGlassBottom = voiceBarGlassBottom
        public static let hudSkyBorder = adaptive(light: 0x99B6D5, dark: 0xCAE0F7, lightAlpha: 0.68, darkAlpha: 0.24)
        public static let hudSkyText = adaptive(light: 0x0B1E38, dark: 0xF5F8FC)
        public static let hudSkyPlaceholder = adaptive(light: 0x102B4E, dark: 0xDCE7FF, lightAlpha: 0.72, darkAlpha: 0.76)

        // MARK: Compact Liquid Glass Status Pill (`Listening` / `Working` / `<Task>`)
        public static let compactPillTint = adaptive(light: 0xFFFFFF, dark: 0x1C1E24, lightAlpha: 0.84, darkAlpha: 0.76)
        public static let compactPillRim = adaptive(light: 0xFFFFFF, dark: 0xFFFFFF, lightAlpha: 0.88, darkAlpha: 0.16)
        public static let compactPillText = adaptive(light: 0x1A1B1E, dark: 0xF5F8FC)
        public static let compactStopCircleFill = adaptive(light: 0x1A1B1E, dark: 0xFFFFFF)
        public static let compactStopSquareFill = adaptive(light: 0xFFFFFF, dark: 0x1A1B1E)

        // Backward-compatible aliases
        public static let pillGlassTint = compactPillTint
        public static let pillBorder = adaptive(light: 0x0B1626, dark: 0xFFFFFF, lightAlpha: 0.12, darkAlpha: 0.16)

        // MARK: Frosted Glass Floating Cards (`glass annotations`)
        public static let glassCardTint = adaptive(light: 0xFFFFFF, dark: 0x1A1C22, lightAlpha: 0.98, darkAlpha: 0.82)
        public static let glassCardRim = adaptive(light: 0xFFFFFF, dark: 0xFFFFFF, lightAlpha: 0.92, darkAlpha: 0.18)

        // MARK: Contextual Safety Popover (Exact Skydive Dark Charcoal `#1A1B1E`)
        public static let safetyPopoverBg = Color(red: 26.0 / 255.0, green: 27.0 / 255.0, blue: 30.0 / 255.0)
        public static let safetyPopoverBorder = Color.white.opacity(0.14)

        // MARK: Semantic Full-Duplex & Action Status Colors
        public static let stateIdle = adaptive(light: 0x94A3B8, dark: 0x64748B)
        public static let stateSee = adaptive(light: 0x0EA5E9, dark: 0x38BDF8)
        public static let stateAnnotate = adaptive(light: 0x06B6D4, dark: 0x22D3EE)
        public static let stateAct = adaptive(light: 0x2563EB, dark: 0x4F83FF)
        public static let stateSpeaking = adaptive(light: 0x3F5CFF, dark: 0x6B8BFF)
        public static let stateMuted = adaptive(light: 0x8A98A8, dark: 0x6E7C8E)
        public static let stateVisionLive = adaptive(light: 0x06B6D4, dark: 0x22D3EE)
        public static let stateReady = adaptive(light: 0x16A34A, dark: 0x34C759)
        public static let stateGreenCheck = Color(red: 52.0 / 255.0, green: 199.0 / 255.0, blue: 89.0 / 255.0)
        public static let stateWarn = adaptive(light: 0xD97706, dark: 0xF59E0B)
        public static let stateAbort = adaptive(light: 0xDC2626, dark: 0xEF4444)
        public static let clickRing = adaptive(light: 0x216EE9, dark: 0x83C7FF)

        // MARK: Cloud-Orb Watercolor & Pointer Palette
        public static let orbCyanCore = Color(red: 90.0 / 255.0, green: 216.0 / 255.0, blue: 255.0 / 255.0)       // #5AD8FF
        public static let orbCyanFleck = Color(red: 201.0 / 255.0, green: 243.0 / 255.0, blue: 255.0 / 255.0)    // #C9F3FF
        public static let orbIndigoCore = Color(red: 63.0 / 255.0, green: 92.0 / 255.0, blue: 255.0 / 255.0)     // #3F5CFF
        public static let orbDeepFleck = Color(red: 82.0 / 255.0, green: 124.0 / 255.0, blue: 202.0 / 255.0)     // #527CCA
        public static let orbOuterStroke = Color(red: 150.0 / 255.0, green: 170.0 / 255.0, blue: 185.0 / 255.0)   // #96AAB9
        public static let orbPointerTop = Color(red: 13.0 / 255.0, green: 76.0 / 255.0, blue: 115.0 / 255.0)     // #0D4C73
        public static let orbPointerBottom = Color(red: 6.0 / 255.0, green: 10.0 / 255.0, blue: 82.0 / 255.0)    // #060A52

        // MARK: Shadows & Scrims
        public static let spotlightScrim = Color(red: 8.0 / 255.0, green: 16.0 / 255.0, blue: 28.0 / 255.0).opacity(0.36)
        public static let hudShadow = Color(red: 49.0 / 255.0, green: 51.0 / 255.0, blue: 57.0 / 255.0).opacity(0.18)
        public static let hudContactShadow = Color(red: 73.0 / 255.0, green: 82.0 / 255.0, blue: 90.0 / 255.0).opacity(0.08)
        public static let cardShadow = Color.black.opacity(0.16)
    }

    public enum Geometry {
        // Generous transparent shadow padding around floating NSPanels so drop shadows NEVER clip.
        public static let panelShadowPaddingH: CGFloat = 28
        public static let panelShadowPaddingV: CGFloat = 28

        // Slim Skydive command bar proportions (Wave-2) + preserved Wave-1 constants
        public static let idleBarWidth: CGFloat = 352
        public static let voiceBarWidth: CGFloat = 368
        public static let compactBarHeight: CGFloat = 44
        public static let compactPillHeight: CGFloat = 32
        public static let expandedBarWidth: CGFloat = 432
        public static let expandedBarHeight: CGFloat = 50
        public static let compactOrbSize: CGFloat = 46
        public static let screenEdgeMargin: CGFloat = 10
        public static let keycapCornerRadius: CGFloat = 6
        public static let cardCornerRadius: CGFloat = 18
        public static let safetyPopoverCornerRadius: CGFloat = 12
    }

    public enum Motion {
        public static let springSnappy = Animation.spring(response: 0.28, dampingFraction: 0.84)
        public static let springBouncy = Animation.spring(response: 0.34, dampingFraction: 0.72)
        public static let quickEaseOut = Animation.easeOut(duration: 0.18)

        // Exact OpenAI Skydive verified motion curves
        public static let skydiveMorphSpring = Animation.spring(response: 0.34, dampingFraction: 0.84)
        public static let skydiveMorphCurve = Animation.timingCurve(0.4, 0.0, 0.2, 1.0, duration: 0.35)
        public static let skydiveCrossfade = Animation.easeInOut(duration: 0.18)
        public static let skydiveBargeInSnap = Animation.spring(response: 0.22, dampingFraction: 0.68)
        public static let skydiveIconIn = Animation.timingCurve(0.4, 0.0, 0.2, 1.0, duration: 0.35)
        public static let skydiveIconOut = Animation.timingCurve(0.4, 0.0, 0.2, 1.0, duration: 0.16)
    }
}

// MARK: - Native macOS 26 Liquid Glass Surface (with Crisp macOS 15 Frosted Fallback)

/// Applies native macOS 26 `.glassEffect(.regular.tint(...), in: shape)` when running on macOS 26+,
/// while backing Light-Mode pills/drawers/notices (`preferLuminousFrostedInLightMode == true`) with a luminous
/// frosted white surface (`.ultraThinMaterial` + white luminance veil + crisp light rim) so primary & secondary
/// text always stay high-contrast over dark macOS backdrops without the muddy `#7E7E7E` tint or dark 1px halo.
public struct SkydiveGlassSurface<S: InsettableShape>: ViewModifier {
    public let shape: S
    public let tint: Color
    public let rimColor: Color
    public let interactive: Bool
    public let fallbackGradient: LinearGradient?
    public let preferLuminousFrostedInLightMode: Bool

    @Environment(\.colorScheme) private var colorScheme

    public init(
        in shape: S,
        tint: Color,
        rimColor: Color = DesignTokens.Colors.specularRim,
        interactive: Bool = false,
        fallbackGradient: LinearGradient? = nil,
        preferLuminousFrostedInLightMode: Bool = true
    ) {
        self.shape = shape
        self.tint = tint
        self.rimColor = rimColor
        self.interactive = interactive
        self.fallbackGradient = fallbackGradient
        self.preferLuminousFrostedInLightMode = preferLuminousFrostedInLightMode
    }

    public func body(content: Content) -> some View {
        if preferLuminousFrostedInLightMode && colorScheme == .light {
            content
                .background(
                    ZStack {
                        shape.fill(.ultraThinMaterial)
                        shape.fill(Color.white.opacity(0.56))
                        if let fallbackGradient {
                            shape.fill(fallbackGradient)
                        } else {
                            shape.fill(tint.opacity(0.32))
                        }
                        shape.fill(
                            LinearGradient(
                                colors: [Color.white.opacity(0.18), Color.white.opacity(0.0)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    }
                    .clipShape(shape)
                )
                .overlay(
                    ZStack {
                        shape
                            .inset(by: 0.5)
                            .strokeBorder(rimColor.opacity(0.92), lineWidth: 1.0)
                        shape
                            .strokeBorder(Color.black.opacity(0.085), lineWidth: 0.5)
                    }
                    .allowsHitTesting(false)
                )
        } else if #available(macOS 26.0, *) {
            content
                .glassEffect(
                    interactive ? .regular.tint(tint).interactive() : .regular.tint(tint),
                    in: shape
                )
                .overlay(
                    shape
                        .strokeBorder(rimColor.opacity(0.42), lineWidth: 0.8)
                        .allowsHitTesting(false)
                )
        } else {
            content
                .background(
                    ZStack {
                        shape.fill(.ultraThinMaterial)
                        if let fallbackGradient {
                            shape.fill(fallbackGradient)
                        } else {
                            shape.fill(tint)
                        }
                    }
                    .clipShape(shape)
                )
                .overlay(
                    shape
                        .inset(by: 0.75)
                        .strokeBorder(rimColor, lineWidth: 1.0)
                        .allowsHitTesting(false)
                )
        }
    }
}

/// Applies Skydive's airy frosted glass surface to default white/dark floating cards (`glass annotations`),
/// backing Light-Mode cards with `.ultraThinMaterial` + balanced ~`0.65` luminous white veil + crisp specular
/// white hairline rim so floating cards feel genuinely translucent over bright & dark macOS backdrops while
/// preserving razor-sharp text contrast, and native `.glassEffect` elegance in Dark Mode / dark cards.
public struct SkydiveGlassCardSurface: ViewModifier {
    public let cornerRadius: CGFloat
    public let fillColor: Color
    public let borderColor: Color
    public let isCustomColor: Bool
    public let preferDarkGlass: Bool

    @Environment(\.colorScheme) private var colorScheme

    public init(
        cornerRadius: CGFloat = DesignTokens.Geometry.cardCornerRadius,
        fillColor: Color,
        borderColor: Color,
        isCustomColor: Bool,
        preferDarkGlass: Bool = false
    ) {
        self.cornerRadius = cornerRadius
        self.fillColor = fillColor
        self.borderColor = borderColor
        self.isCustomColor = isCustomColor
        self.preferDarkGlass = preferDarkGlass
    }

    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if isCustomColor {
            content
                .background(
                    ZStack {
                        shape.fill(.ultraThinMaterial)
                        shape.fill(fillColor.opacity(0.90))
                    }
                    .clipShape(shape)
                )
                .overlay(
                    shape
                        .strokeBorder(borderColor, lineWidth: 1.0)
                        .allowsHitTesting(false)
                )
        } else if colorScheme == .light && !preferDarkGlass {
            content
                .background(
                    ZStack {
                        shape.fill(.ultraThinMaterial)
                        shape.fill(fillColor.opacity(0.65))
                        shape.fill(
                            LinearGradient(
                                colors: [Color.white.opacity(0.16), Color.white.opacity(0.0)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    }
                    .clipShape(shape)
                )
                .overlay(
                    ZStack {
                        shape
                            .inset(by: 0.5)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(0.96),
                                        borderColor.opacity(0.62),
                                        Color.white.opacity(0.76)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 1.0
                            )
                        shape
                            .strokeBorder(Color.black.opacity(0.085), lineWidth: 0.5)
                    }
                    .allowsHitTesting(false)
                )
        } else {
            content
                .modifier(
                    SkydiveGlassSurface(
                        in: shape,
                        tint: fillColor.opacity(0.84),
                        rimColor: borderColor,
                        interactive: false,
                        preferLuminousFrostedInLightMode: false
                    )
                )
        }
    }
}

public extension View {
    /// Applies native macOS 26 Liquid Glass with luminous Light-Mode frosted contrast protection and macOS 15 fallback.
    func skydiveGlassSurface<S: InsettableShape>(
        in shape: S,
        tint: Color,
        rimColor: Color = DesignTokens.Colors.specularRim,
        interactive: Bool = false,
        fallbackGradient: LinearGradient? = nil,
        preferLuminousFrostedInLightMode: Bool = true
    ) -> some View {
        modifier(
            SkydiveGlassSurface(
                in: shape,
                tint: tint,
                rimColor: rimColor,
                interactive: interactive,
                fallbackGradient: fallbackGradient,
                preferLuminousFrostedInLightMode: preferLuminousFrostedInLightMode
            )
        )
    }

    /// Neutral frosted silver-slate Liquid Glass surface for OpenAI Skydive's Idle `Control computer` bar.
    func skydiveIdleBarSurface(cornerRadius: CGFloat = 22, isFocused: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let fallback = LinearGradient(
            colors: [DesignTokens.Colors.idleBarGlassTop, DesignTokens.Colors.idleBarGlassBottom],
            startPoint: .top,
            endPoint: .bottom
        )
        let rimGradient = LinearGradient(
            colors: [
                DesignTokens.Colors.idleBarRimTop,
                DesignTokens.Colors.idleBarRimMid,
                DesignTokens.Colors.idleBarRimBottom
            ],
            startPoint: .top,
            endPoint: .bottom
        )

        return modifier(
            SkydiveGlassSurface(
                in: shape,
                tint: DesignTokens.Colors.idleBarTint,
                rimColor: DesignTokens.Colors.idleBarRimTop,
                interactive: true,
                fallbackGradient: fallback,
                preferLuminousFrostedInLightMode: false
            )
        )
        .overlay(
            ZStack {
                shape
                    .inset(by: 1.2)
                    .strokeBorder(DesignTokens.Colors.idleBarInnerSheen, lineWidth: 1.4)
                    .blur(radius: 1.2)
                shape
                    .strokeBorder(rimGradient, lineWidth: 1.1)
                if isFocused {
                    shape
                        .strokeBorder(DesignTokens.Colors.idleBarFocusRing, lineWidth: 1.8)
                        .shadow(color: DesignTokens.Colors.idleBarFocusRing.opacity(0.35), radius: 5, x: 0, y: 0)
                }
            }
            .allowsHitTesting(false)
        )
        .shadow(color: DesignTokens.Colors.hudContactShadow, radius: 2, x: 0, y: 1)
        .shadow(color: DesignTokens.Colors.hudShadow, radius: 14, x: 0, y: 10)
    }

    /// Iridescent sky-blue / periwinkle Liquid Glass surface for OpenAI Skydive's active `Talk or type` voice bar.
    func skydiveVoiceBarSurface(cornerRadius: CGFloat = 22) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let fallback = LinearGradient(
            colors: [
                DesignTokens.Colors.voiceBarGlassTop,
                DesignTokens.Colors.voiceBarGlassMid,
                DesignTokens.Colors.voiceBarGlassBottom
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        let rimGradient = LinearGradient(
            colors: [
                DesignTokens.Colors.voiceBarRimTop,
                DesignTokens.Colors.voiceBarRimMid,
                DesignTokens.Colors.voiceBarRimBottom
            ],
            startPoint: .top,
            endPoint: .bottom
        )

        return modifier(
            SkydiveGlassSurface(
                in: shape,
                tint: DesignTokens.Colors.voiceBarTint,
                rimColor: DesignTokens.Colors.voiceBarRimTop,
                interactive: true,
                fallbackGradient: fallback,
                preferLuminousFrostedInLightMode: false
            )
        )
        .overlay(
            ZStack {
                // Soft bottom-right periwinkle / lavender glass glint matching OpenAI's `#blue-reflect`
                shape
                    .fill(
                        RadialGradient(
                            colors: [DesignTokens.Colors.voiceBarLavenderGlint, .clear],
                            center: UnitPoint(x: 0.68, y: 0.94),
                            startRadius: 2,
                            endRadius: 210
                        )
                    )
                shape
                    .inset(by: 1.5)
                    .strokeBorder(DesignTokens.Colors.voiceBarInnerGlow, lineWidth: 1.8)
                    .blur(radius: 1.4)
                shape
                    .strokeBorder(rimGradient, lineWidth: 1.15)
            }
            .allowsHitTesting(false)
        )
        .shadow(color: DesignTokens.Colors.hudContactShadow, radius: 2, x: 0, y: 1)
        .shadow(color: DesignTokens.Colors.hudShadow, radius: 14, x: 0, y: 10)
    }

    /// Frosted adaptive Liquid Glass capsule for Compact Voice HUD status pill (`Listening` / `Working` / `<Task>`).
    func skydiveCompactPillSurface(cornerRadius: CGFloat = 16) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return modifier(
            SkydiveGlassSurface(
                in: shape,
                tint: DesignTokens.Colors.compactPillTint,
                rimColor: DesignTokens.Colors.compactPillRim,
                interactive: true
            )
        )
        .shadow(color: DesignTokens.Colors.hudContactShadow, radius: 2, x: 0, y: 1)
        .shadow(color: DesignTokens.Colors.hudShadow, radius: 12, x: 0, y: 6)
    }

    /// Frosted glass surface for floating Skydive Text Cards & Checklists (`glass annotations`).
    func glassCardSurface(
        cornerRadius: CGFloat = DesignTokens.Geometry.cardCornerRadius,
        fillColor: Color = DesignTokens.Colors.glassCardTint,
        borderColor: Color = DesignTokens.Colors.glassCardRim,
        isCustomColor: Bool = false,
        preferDarkGlass: Bool = false
    ) -> some View {
        modifier(
            SkydiveGlassCardSurface(
                cornerRadius: cornerRadius,
                fillColor: fillColor,
                borderColor: borderColor,
                isCustomColor: isCustomColor,
                preferDarkGlass: preferDarkGlass
            )
        )
    }
}

// MARK: - Monochrome 6-Puff Cloud-Orb + 11 O'Clock Pointer Dart Menu Bar Template Icon

@MainActor
public enum MenuBarIconFactory {
    public static func makeTemplateImage(activeDotColor: NSColor? = nil) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: true) { _ in
            // Map official 809x809 cloud bounding box [107..916, 108..917] into an inset 15.2x15.2pt square
            let inset: CGFloat = 1.4
            let targetSize: CGFloat = 18.0 - inset * 2.0
            let scale = targetSize / 809.0
            func pt(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
                NSPoint(x: inset + (x - 107.0) * scale, y: inset + (y - 108.0) * scale)
            }

            // 1. Exact 6-puff organic asymmetric cloud silhouette
            let cloud = NSBezierPath()
            cloud.move(to: pt(603.735, 168.269))
            cloud.curve(to: pt(802.444, 221.551), controlPoint1: pt(672.363, 149.957), controlPoint2: pt(748.612, 167.718))
            cloud.curve(to: pt(855.726, 420.262), controlPoint1: pt(856.279, 275.387), controlPoint2: pt(874.038, 351.640))
            cloud.curve(to: pt(908.939, 618.997), controlPoint1: pt(905.904, 470.543), controlPoint2: pt(928.643, 545.455))
            cloud.curve(to: pt(763.494, 764.497), controlPoint1: pt(889.237, 692.535), controlPoint2: pt(832.083, 746.043))
            cloud.curve(to: pt(617.996, 909.940), controlPoint1: pt(745.042, 833.084), controlPoint2: pt(691.538, 890.238))
            cloud.curve(to: pt(419.266, 856.729), controlPoint1: pt(544.460, 929.644), controlPoint2: pt(469.542, 906.897))
            cloud.curve(to: pt(220.555, 803.449), controlPoint1: pt(350.638, 875.041), controlPoint2: pt(274.389, 857.280))
            cloud.curve(to: pt(167.272, 604.736), controlPoint1: pt(166.722, 749.613), controlPoint2: pt(148.959, 673.358))
            cloud.curve(to: pt(114.060, 406.007), controlPoint1: pt(117.097, 554.459), controlPoint2: pt(94.357, 479.549))
            cloud.curve(to: pt(259.506, 260.507), controlPoint1: pt(133.763, 332.469), controlPoint2: pt(190.920, 278.961))
            cloud.curve(to: pt(405.005, 115.062), controlPoint1: pt(277.959, 191.922), controlPoint2: pt(331.461, 134.765))
            cloud.curve(to: pt(603.735, 168.269), controlPoint1: pt(478.547, 95.355), controlPoint2: pt(553.457, 118.099))
            cloud.close()

            // 2. Subtract exact up-left (~11 o'clock) rounded macOS pointer dart using even-odd fill
            let dart = NSBezierPath()
            dart.move(to: pt(376.926, 449.171))
            // Top-left rounded tip arc
            dart.curve(to: pt(393.233, 386.781), controlPoint1: pt(370.200, 426.962), controlPoint2: pt(376.500, 402.858))
            dart.curve(to: pt(456.225, 372.980), controlPoint1: pt(409.965, 370.704), controlPoint2: pt(434.302, 365.372))
            dart.line(to: pt(628.845, 432.905))
            // Right rounded wing arc
            dart.curve(to: pt(670.324, 491.148), controlPoint1: pt(653.655, 441.516), controlPoint2: pt(670.298, 464.885))
            dart.curve(to: pt(628.956, 549.470), controlPoint1: pt(670.349, 517.410), controlPoint2: pt(653.750, 540.812))
            dart.line(to: pt(581.616, 566.002))
            // Concave quadratic waist expressed as exact cubic Bezier
            dart.curve(
                to: pt(564.698, 584.351),
                controlPoint1: pt(572.714, 569.110),
                controlPoint2: pt(567.075, 575.226)
            )
            dart.line(to: pt(552.059, 632.874))
            // Bottom rounded wing arc
            dart.curve(to: pt(493.550, 679.020), controlPoint1: pt(545.091, 659.623), controlPoint2: pt(521.186, 678.477))
            dart.curve(to: pt(433.274, 635.207), controlPoint1: pt(465.913, 679.562), controlPoint2: pt(441.286, 661.662))
            dart.close()

            cloud.append(dart)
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
            return Color(red: 52.0 / 255.0, green: 199.0 / 255.0, blue: 89.0 / 255.0)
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
