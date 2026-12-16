import SwiftUI

// MARK: - Iconic 7-Lobe Scalloped Cloud-Orb Silhouette (Exact Match to OpenAI Skydive)

/// Mathematically smooth 7-lobe scalloped cloud / blossom silhouette matching `AppIcon.svg`
/// and OpenAI Skydive's iconic floating Voice HUD Cloud-Orb.
public struct SevenLobeCloudShape: Shape {
    public var morphPhase: Double

    public init(morphPhase: Double = 0) {
        self.morphPhase = morphPhase
    }

    public var animatableData: Double {
        get { morphPhase }
        set { morphPhase = newValue }
    }

    public func path(in rect: CGRect) -> Path {
        let cx = rect.midX
        let cy = rect.midY
        let outerR = min(rect.width, rect.height) * 0.5
        let steps = 112
        var path = Path()

        for i in 0...steps {
            let theta = -Double.pi / 2 + (2.0 * Double.pi * Double(i)) / Double(steps)
            let phi = theta + Double.pi / 2
            let wave = 0.025 + 0.975 * (0.5 + 0.5 * cos(7.0 * phi))
            let organicBreath = morphPhase == 0 ? 0.0 : 0.022 * sin(3.0 * phi + morphPhase)
            let r = outerR * (0.815 + 0.185 * pow(wave, 0.62) + organicBreath)
            let pt = CGPoint(
                x: cx + CGFloat(r * cos(theta)),
                y: cy + CGFloat(r * sin(theta))
            )
            if i == 0 {
                path.move(to: pt)
            } else {
                path.addLine(to: pt)
            }
        }
        path.closeSubpath()
        return path
    }
}

/// Centered sleek rounded pointer arrowhead rendered inside the 7-lobe Cloud-Orb.
public struct CloudOrbPointerShape: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height)
        let ox = rect.midX
        let oy = rect.midY
        // Matches AppIcon.svg pointer coordinates normalized around center (512, 512) with outer cloud radius 306
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: ox + x * s, y: oy + y * s)
        }

        var path = Path()
        path.move(to: p(-0.105, -0.140))
        path.addCurve(to: p(-0.136, -0.116), control1: p(-0.123, -0.151), control2: p(-0.141, -0.135))
        path.addLine(to: p(-0.100, -0.010))
        path.addCurve(to: p(-0.100, 0.010), control1: p(-0.097, -0.003), control2: p(-0.097, 0.003))
        path.addLine(to: p(-0.136, 0.116))
        path.addCurve(to: p(-0.105, 0.140), control1: p(-0.141, 0.135), control2: p(-0.123, 0.151))
        path.addLine(to: p(0.158, 0.018))
        path.addCurve(to: p(0.158, -0.018), control1: p(0.178, 0.009), control2: p(0.178, -0.009))
        path.closeSubpath()
        return path
    }
}

// MARK: - Animated Skydive Cloud-Orb Visual States

public enum SkydiveOrbState: Equatable, Sendable {
    case idle
    case connecting
    case listening
    case working
    case paused
    case confirming
    case error
}

/// Signature OpenAI Skydive 7-lobe glowing cyan-to-cobalt Cloud-Orb.
/// Sizes: `22pt` mini for expanded `Talk or type` bar, `44pt` for Compact Voice HUD, `72pt` hero for Onboarding.
public struct SkydiveOrbView: View {
    public let state: SkydiveOrbState
    public let size: CGFloat
    public let audioLevel: Double

    public init(state: SkydiveOrbState, size: CGFloat = 44, audioLevel: Double = 0) {
        self.state = state
        self.size = size
        self.audioLevel = min(max(audioLevel, 0), 1)
    }

    private var needsAnimation: Bool {
        switch state {
        case .idle, .paused, .error:
            return false
        case .connecting, .listening, .working, .confirming:
            return true
        }
    }

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !needsAnimation)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            orbContent(time: t)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func orbContent(time t: TimeInterval) -> some View {
        let breathScale: CGFloat = {
            switch state {
            case .listening:
                let ampBoost = CGFloat(audioLevel) * 0.085
                return 1.0 + 0.025 * CGFloat(sin(t * 3.4)) + ampBoost
            case .working:
                return 1.0 + 0.03 * CGFloat(sin(t * 5.2))
            case .connecting:
                return 0.96 + 0.04 * CGFloat(sin(t * 2.8))
            case .confirming:
                return 1.0 + 0.025 * CGFloat(sin(t * 4.4))
            default:
                return 1.0
            }
        }()

        let shimmerAngle: Angle = {
            switch state {
            case .working:
                return .radians(t * 0.85)
            case .listening:
                return .radians(sin(t * 1.1) * 0.14)
            default:
                return .zero
            }
        }()

        let morphPhase: Double = {
            switch state {
            case .working: return t * 4.0
            case .listening: return t * 2.2
            default: return 0
            }
        }()

        let cloudShape = SevenLobeCloudShape(morphPhase: morphPhase)

        ZStack {
            // Soft outer atmospheric bloom halo
            cloudShape
                .fill(outerHaloColor)
                .blur(radius: max(2.0, size * 0.12))
                .scaleEffect(1.06)

            // Main luminous cyan-to-cobalt watercolor cloud body
            ZStack {
                cloudShape
                    .fill(baseGradient)

                // Soft upper-left watercolor light bloom
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [.white.opacity(state == .paused ? 0.40 : 0.72), .clear],
                            center: .center,
                            startRadius: 0,
                            endRadius: size * 0.42
                        )
                    )
                    .frame(width: size * 0.76, height: size * 0.76)
                    .offset(x: -size * 0.16, y: -size * 0.18)

                // Subtle working shimmer accent
                if state == .working {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [Color(red: 0.45, green: 0.95, blue: 1.0).opacity(0.42), .clear],
                                center: .center,
                                startRadius: 0,
                                endRadius: size * 0.36
                            )
                        )
                        .frame(width: size * 0.65, height: size * 0.65)
                        .offset(
                            x: CGFloat(cos(t * 2.4)) * size * 0.16,
                            y: CGFloat(sin(t * 2.4)) * size * 0.16
                        )
                }

                // Ethereal luminous inner white rim
                cloudShape
                    .stroke(Color.white.opacity(state == .paused ? 0.45 : 0.78), lineWidth: max(1.2, size * 0.055))
                    .blur(radius: max(0.5, size * 0.025))
            }
            .clipShape(cloudShape)
            .rotationEffect(shimmerAngle)
            .overlay(
                cloudShape
                    .stroke(Color.white.opacity(0.76), lineWidth: max(0.8, size * 0.022))
                    .rotationEffect(shimmerAngle)
            )
            .shadow(color: shadowTint, radius: max(3, size * 0.18), x: 0, y: max(1.5, size * 0.08))

            // Centered dark-navy rounded pointer arrowhead (kept upright so it always reads crisply!)
            CloudOrbPointerShape()
                .fill(pointerGradient)
                .overlay(
                    CloudOrbPointerShape()
                        .stroke(Color(red: 0.56, green: 0.94, blue: 1.0).opacity(0.24), lineWidth: max(0.5, size * 0.012))
                )
                .shadow(color: Color(red: 0.03, green: 0.10, blue: 0.24).opacity(0.28), radius: max(1, size * 0.04), x: 0, y: max(0.5, size * 0.02))
        }
        .scaleEffect(breathScale)
        .opacity(state == .connecting ? (0.76 + 0.24 * sin(t * 3.0)) : 1.0)
        .saturation(state == .paused ? 0.38 : 1.0)
    }

    private var baseGradient: RadialGradient {
        switch state {
        case .paused:
            return RadialGradient(
                colors: [
                    Color(red: 0.74, green: 0.85, blue: 0.96),
                    Color(red: 0.45, green: 0.62, blue: 0.84),
                    Color(red: 0.30, green: 0.43, blue: 0.68)
                ],
                center: UnitPoint(x: 0.38, y: 0.32),
                startRadius: size * 0.04,
                endRadius: size * 0.60
            )
        case .confirming:
            return RadialGradient(
                colors: [
                    Color(red: 0.75, green: 0.95, blue: 1.0),
                    Color(red: 0.35, green: 0.78, blue: 1.0),
                    Color(red: 0.18, green: 0.48, blue: 0.96)
                ],
                center: UnitPoint(x: 0.38, y: 0.32),
                startRadius: size * 0.04,
                endRadius: size * 0.60
            )
        case .error:
            return RadialGradient(
                colors: [
                    Color(red: 1.0, green: 0.72, blue: 0.72),
                    Color(red: 0.95, green: 0.38, blue: 0.42),
                    Color(red: 0.75, green: 0.18, blue: 0.26)
                ],
                center: UnitPoint(x: 0.38, y: 0.32),
                startRadius: size * 0.04,
                endRadius: size * 0.60
            )
        default:
            return RadialGradient(
                colors: [
                    Color(red: 0.65, green: 0.96, blue: 1.0),
                    Color(red: 0.34, green: 0.79, blue: 1.0),
                    Color(red: 0.16, green: 0.54, blue: 1.0),
                    Color(red: 0.14, green: 0.34, blue: 0.96)
                ],
                center: UnitPoint(x: 0.38, y: 0.32),
                startRadius: size * 0.04,
                endRadius: size * 0.62
            )
        }
    }

    private var pointerGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color(red: 0.10, green: 0.22, blue: 0.46),
                Color(red: 0.04, green: 0.09, blue: 0.21)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var outerHaloColor: Color {
        switch state {
        case .error: return DesignTokens.Colors.stateAbort.opacity(0.38)
        case .confirming: return DesignTokens.Colors.stateWarn.opacity(0.45)
        case .paused: return Color(red: 0.55, green: 0.72, blue: 0.90).opacity(0.32)
        default: return Color(red: 0.48, green: 0.88, blue: 1.0).opacity(0.55)
        }
    }

    private var shadowTint: Color {
        switch state {
        case .error: return DesignTokens.Colors.stateAbort.opacity(0.30)
        case .confirming: return DesignTokens.Colors.stateWarn.opacity(0.35)
        default: return Color(red: 0.11, green: 0.40, blue: 0.91).opacity(0.30)
        }
    }
}

// MARK: - Pale Icy-Blue HIG Squircle App Icon Badge (Used in Onboarding & Draggable Accessibility Helper)

public struct SkydiveAppIconBadge: View {
    public let size: CGFloat

    public init(size: CGFloat = 56) {
        self.size = size
    }

    public var body: some View {
        let corner = size * 0.225
        ZStack {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.965, green: 0.985, blue: 1.0),
                            Color(red: 0.90, green: 0.955, blue: 1.0),
                            Color(red: 0.81, green: 0.91, blue: 1.0)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: corner, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.9), lineWidth: max(1, size * 0.02))
                )
                .shadow(color: Color(red: 0.12, green: 0.35, blue: 0.75).opacity(0.18), radius: size * 0.14, x: 0, y: size * 0.06)

            SkydiveOrbView(state: .idle, size: size * 0.74)
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Live 4-Bar Audio Waveform (Expanded Bar Mic Control)

public struct LiveWaveformBarsView: View {
    public let audioLevel: Double
    public let isActive: Bool
    public let tint: Color

    public init(audioLevel: Double, isActive: Bool, tint: Color) {
        self.audioLevel = min(max(audioLevel, 0), 1)
        self.isActive = isActive
        self.tint = tint
    }

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isActive)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let weights: [Double] = [0.55, 1.0, 0.82, 0.50]
            let boost = max(audioLevel, 0.22)

            HStack(spacing: 2.2) {
                ForEach(0..<4, id: \.self) { idx in
                    let wave = isActive ? (0.45 + 0.55 * (0.5 + 0.5 * sin(t * 8.2 + Double(idx) * 1.25))) : 0.35
                    let h = max(3.5, min(15.0, 3.5 + boost * 11.5 * weights[idx] * wave))
                    Capsule()
                        .fill(tint)
                        .frame(width: 2.4, height: h)
                }
            }
            .frame(width: 18, height: 18)
        }
        .accessibilityHidden(true)
    }
}
