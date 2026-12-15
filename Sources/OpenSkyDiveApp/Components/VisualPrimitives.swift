import AppKit
import SwiftUI

// MARK: - Live State Orb Visual Descriptor (Decoupled Pure Visual Enum)

public enum OrbVisualState: Equatable, Sendable {
    case idle
    case listening
    case seeing
    case thinking
    case acting
    case annotating
    case yielded
    case confirming
    case aborted
}

/// 30x30pt optical state orb with live Canvas animations (zero CPU tick when idle).
public struct LiveStateOrbView: View {
    public let state: OrbVisualState
    public let audioLevel: Double
    public let isHovered: Bool

    public init(state: OrbVisualState, audioLevel: Double = 0, isHovered: Bool = false) {
        self.state = state
        self.audioLevel = min(max(audioLevel, 0), 1)
        self.isHovered = isHovered
    }

    private var needsAnimationTick: Bool {
        switch state {
        case .idle, .yielded: return false
        case .listening, .seeing, .thinking, .acting, .annotating, .confirming, .aborted: return true
        }
    }

    public var stateColor: Color {
        switch state {
        case .idle: return DesignTokens.Colors.stateIdle
        case .listening, .seeing: return DesignTokens.Colors.stateSee
        case .thinking: return DesignTokens.Colors.accentPrimary
        case .acting: return DesignTokens.Colors.stateAct
        case .annotating: return DesignTokens.Colors.stateAnnotate
        case .yielded, .confirming: return DesignTokens.Colors.stateWarn
        case .aborted: return DesignTokens.Colors.stateAbort
        }
    }

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !needsAnimationTick)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            ZStack {
                // Soft inner glow disc
                Circle()
                    .fill(stateColor.opacity(state == .idle ? (isHovered ? 0.16 : 0.10) : 0.18))

                orbGraphic(time: t)
            }
            .frame(width: 30, height: 30)
            .overlay(
                Circle()
                    .strokeBorder(stateColor.opacity(state == .idle ? 0.35 : 0.55), lineWidth: 1.25)
            )
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func orbGraphic(time t: TimeInterval) -> some View {
        switch state {
        case .idle:
            Image(systemName: isHovered ? "play.fill" : "circle.fill")
                .font(.system(size: isHovered ? 10 : 7, weight: .bold))
                .foregroundStyle(isHovered ? DesignTokens.Colors.accentPrimary : stateColor)
                .offset(x: isHovered ? 0.8 : 0)

        case .listening:
            Canvas { ctx, size in
                let barCount = 5
                let spacing: CGFloat = 2.2
                let barWidth: CGFloat = 2.2
                let totalW = CGFloat(barCount) * barWidth + CGFloat(barCount - 1) * spacing
                let startX = (size.width - totalW) / 2
                let weights: [Double] = [0.45, 0.82, 1.0, 0.78, 0.48]
                let baseBoost = max(audioLevel, 0.18)

                for i in 0..<barCount {
                    let phase = t * 7.5 + Double(i) * 1.15
                    let wave = (sin(phase) * 0.5 + 0.5)
                    let h = max(3.0, min(14.5, (3.2 + baseBoost * 11.0 * weights[i] * (0.45 + 0.55 * wave))))
                    let x = startX + CGFloat(i) * (barWidth + spacing)
                    let y = (size.height - h) / 2
                    let rect = CGRect(x: x, y: y, width: barWidth, height: h)
                    ctx.fill(Path(roundedRect: rect, cornerRadius: 1.1), with: .color(stateColor))
                }
            }

        case .seeing:
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let pulse = (t * 1.1).truncatingRemainder(dividingBy: 1.0)
                let r = 4.0 + pulse * 8.5
                let ring = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
                ctx.stroke(ring, with: .color(stateColor.opacity(1.0 - pulse)), lineWidth: 1.6)
                let core = Path(ellipseIn: CGRect(x: c.x - 3.5, y: c.y - 3.5, width: 7, height: 7))
                ctx.fill(core, with: .color(stateColor))
            }

        case .thinking:
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let r: CGFloat = 9.0
                let angle = Angle.radians(t * 5.2)
                var arc = Path()
                arc.addArc(center: c, radius: r, startAngle: angle, endAngle: angle + .degrees(235), clockwise: false)
                ctx.stroke(
                    arc,
                    with: .linearGradient(
                        Gradient(colors: [DesignTokens.Colors.stateAct, DesignTokens.Colors.stateSee]),
                        startPoint: CGPoint(x: 0, y: 0),
                        endPoint: CGPoint(x: size.width, y: size.height)
                    ),
                    style: StrokeStyle(lineWidth: 2.3, lineCap: .round)
                )
            }

        case .acting:
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let angle = t * 5.8
                let orbitR: CGFloat = 8.8
                var trail = Path()
                trail.addArc(
                    center: c,
                    radius: orbitR,
                    startAngle: .radians(angle - 1.7),
                    endAngle: .radians(angle),
                    clockwise: false
                )
                ctx.stroke(trail, with: .color(stateColor.opacity(0.65)), style: StrokeStyle(lineWidth: 2, lineCap: .round))

                let dotX = c.x + cos(angle) * orbitR
                let dotY = c.y + sin(angle) * orbitR
                ctx.fill(Path(ellipseIn: CGRect(x: dotX - 2.3, y: dotY - 2.3, width: 4.6, height: 4.6)), with: .color(stateColor))

                // Inner delta spark
                var spark = Path()
                spark.move(to: CGPoint(x: c.x - 3.2, y: c.y - 3.6))
                spark.addLine(to: CGPoint(x: c.x + 4.0, y: c.y + 0.2))
                spark.addLine(to: CGPoint(x: c.x + 0.1, y: c.y + 0.9))
                spark.addLine(to: CGPoint(x: c.x - 1.0, y: c.y + 4.4))
                spark.closeSubpath()
                ctx.fill(spark, with: .color(stateColor))
            }

        case .annotating:
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let sweep = (sin(t * 3.2) * 0.5 + 0.5)
                var arc = Path()
                arc.addArc(
                    center: c,
                    radius: 8.5,
                    startAngle: .degrees(-90),
                    endAngle: .degrees(-90 + 290 * (0.25 + 0.75 * sweep)),
                    clockwise: false
                )
                ctx.stroke(arc, with: .color(stateColor), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - 2.2, y: c.y - 2.2, width: 4.4, height: 4.4)), with: .color(stateColor))
            }

        case .yielded:
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(stateColor)

        case .confirming:
            let pulse = 0.85 + 0.18 * sin(t * 5.2)
            Image(systemName: "exclamationmark.shield.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(stateColor)
                .scaleEffect(pulse)

        case .aborted:
            Image(systemName: "xmark")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(stateColor)
        }
    }
}

// MARK: - Spatial Overlay Vector Shapes & Kinesthetics

/// Aerodynamic folded delta-cursor (`26x26pt`) representing OpenSkyDive's software pointer.
public struct GhostDeltaCursorView: View {
    public var accent: Color
    public var isPressed: Bool

    public init(accent: Color = DesignTokens.Colors.stateAct, isPressed: Bool = false) {
        self.accent = accent
        self.isPressed = isPressed
    }

    public var body: some View {
        Canvas { ctx, _ in
            // Outer white rim for effortless contrast on both dark and light windows
            var silhouette = Path()
            silhouette.move(to: CGPoint(x: 2, y: 2))
            silhouette.addLine(to: CGPoint(x: 22.5, y: 12.8))
            silhouette.addLine(to: CGPoint(x: 12.2, y: 14.0))
            silhouette.addLine(to: CGPoint(x: 9.2, y: 23.8))
            silhouette.closeSubpath()

            ctx.stroke(
                silhouette,
                with: .color(.white),
                style: StrokeStyle(lineWidth: 3.2, lineCap: .round, lineJoin: .round)
            )

            // Upper wing facet
            var upper = Path()
            upper.move(to: CGPoint(x: 2, y: 2))
            upper.addLine(to: CGPoint(x: 22.5, y: 12.8))
            upper.addLine(to: CGPoint(x: 12.2, y: 14.0))
            upper.closeSubpath()
            ctx.fill(upper, with: .color(accent))

            // Lower wing facet (slightly brighter sky-indigo plane)
            var lower = Path()
            lower.move(to: CGPoint(x: 2, y: 2))
            lower.addLine(to: CGPoint(x: 12.2, y: 14.0))
            lower.addLine(to: CGPoint(x: 9.2, y: 23.8))
            lower.closeSubpath()
            ctx.fill(lower, with: .color(accent.opacity(0.76)))
        }
        .frame(width: 26, height: 26)
        .shadow(color: accent.opacity(0.45), radius: 7, x: 0, y: 3)
        .scaleEffect(isPressed ? 0.86 : 1.0, anchor: .topLeading)
        .animation(DesignTokens.Motion.springSnappy, value: isPressed)
    }
}

/// Organic hand-drawn-feel 385-degree vector ellipse for Guide/Annotate circle callouts.
public struct HandDrawnCircleShape: Shape {
    public func path(in rect: CGRect) -> Path {
        let cx = rect.midX
        let cy = rect.midY
        let rx = rect.width / 2
        let ry = rect.height / 2
        let steps = 72
        var path = Path()

        for i in 0...steps {
            let frac = Double(i) / Double(steps)
            // Overshoot past 360deg to 385deg for crisp hand-drawn loop energy
            let theta = -Double.pi * 0.62 + frac * (Double.pi * 2.14)
            let organic = 1.0 + 0.032 * sin(theta * 2.0 + 0.7) + 0.018 * cos(theta * 3.0)
            let x = cx + cos(theta) * rx * organic
            let y = cy + sin(theta) * ry * (organic * (1.0 - 0.025 * frac))
            if i == 0 {
                path.move(to: CGPoint(x: x, y: y))
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }
        return path
    }
}

/// Smooth quadratic curved directional arrow from `from` to `to`.
public struct CurvedArrowShape: Shape {
    public let from: CGPoint
    public let to: CGPoint

    public init(from: CGPoint, to: CGPoint) {
        self.from = from
        self.to = to
    }

    public func path(in rect: CGRect) -> Path {
        let dx = to.x - from.x
        let dy = to.y - from.y
        let dist = max(1, hypot(dx, dy))
        // Subtle aerodynamic perpendicular curve
        let bend = min(56, dist * 0.22)
        let nx = -dy / dist
        let ny = dx / dist
        let ctrl = CGPoint(
            x: (from.x + to.x) / 2 + nx * bend,
            y: (from.y + to.y) / 2 + ny * bend
        )

        var path = Path()
        path.move(to: from)
        path.addQuadCurve(to: to, control: ctrl)

        // Arrowhead aligned with tangent at endpoint (to - ctrl)
        let tx = to.x - ctrl.x
        let ty = to.y - ctrl.y
        let angle = atan2(ty, tx)
        let headLen: CGFloat = 14
        let spread: CGFloat = 0.46

        let p1 = CGPoint(
            x: to.x - headLen * cos(angle - spread),
            y: to.y - headLen * sin(angle - spread)
        )
        let p2 = CGPoint(
            x: to.x - headLen * cos(angle + spread),
            y: to.y - headLen * sin(angle + spread)
        )
        path.move(to: p1)
        path.addLine(to: to)
        path.addLine(to: p2)
        return path
    }
}

/// Architectural corner-bracket reticle `[ ]` for `box` spatial annotations.
public struct CornerBracketBoxShape: Shape {
    public let cornerLength: CGFloat
    public let radius: CGFloat

    public init(cornerLength: CGFloat = 16, radius: CGFloat = 10) {
        self.cornerLength = cornerLength
        self.radius = radius
    }

    public func path(in rect: CGRect) -> Path {
        let len = min(cornerLength, min(rect.width, rect.height) * 0.35)
        let r = min(radius, len * 0.6)
        var p = Path()

        // Top-Left
        p.move(to: CGPoint(x: rect.minX, y: rect.minY + len))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        p.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.minX + len, y: rect.minY))

        // Top-Right
        p.move(to: CGPoint(x: rect.maxX - len, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + r), control: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + len))

        // Bottom-Right
        p.move(to: CGPoint(x: rect.maxX, y: rect.maxY - len))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - r, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX - len, y: rect.maxY))

        // Bottom-Left
        p.move(to: CGPoint(x: rect.minX + len, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - r), control: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - len))

        return p
    }
}

/// Full-screen even-odd cutout mask illuminating only the rounded `spotlightRect`.
public struct SpotlightMaskShape: Shape {
    public let cutoutRect: CGRect
    public let cornerRadius: CGFloat

    public init(cutoutRect: CGRect, cornerRadius: CGFloat = 16) {
        self.cutoutRect = cutoutRect
        self.cornerRadius = cornerRadius
    }

    public func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRect(rect)
        path.addRoundedRect(in: cutoutRect, cornerSize: CGSize(width: cornerRadius, height: cornerRadius))
        return path
    }
}

/// Pulsing Signal Amber double target reticle drawn directly on the spatial overlay over a pending high-risk target.
public struct PulsingSafetyReticleView: View {
    public init() {}

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let pulse = 0.5 + 0.5 * sin(t * 4.5)
            let outerScale = 0.96 + 0.14 * pulse

            ZStack {
                Circle()
                    .stroke(DesignTokens.Colors.stateWarn.opacity(0.32 + 0.35 * (1 - pulse)), lineWidth: 2)
                    .frame(width: 72, height: 72)
                    .scaleEffect(outerScale)

                Circle()
                    .fill(DesignTokens.Colors.stateWarn.opacity(0.12))
                    .frame(width: 48, height: 48)

                Circle()
                    .stroke(DesignTokens.Colors.stateWarn, lineWidth: 2.2)
                    .frame(width: 48, height: 48)

                // Precision 4-axis crosshair ticks
                Canvas { ctx, size in
                    let c = CGPoint(x: size.width / 2, y: size.height / 2)
                    let inner: CGFloat = 18
                    let outer: CGFloat = 29
                    let ticks: [(CGPoint, CGPoint)] = [
                        (CGPoint(x: c.x, y: c.y - outer), CGPoint(x: c.x, y: c.y - inner)),
                        (CGPoint(x: c.x, y: c.y + inner), CGPoint(x: c.x, y: c.y + outer)),
                        (CGPoint(x: c.x - outer, y: c.y), CGPoint(x: c.x - inner, y: c.y)),
                        (CGPoint(x: c.x + inner, y: c.y), CGPoint(x: c.x + outer, y: c.y))
                    ]
                    for (a, b) in ticks {
                        var p = Path()
                        p.move(to: a)
                        p.addLine(to: b)
                        ctx.stroke(p, with: .color(DesignTokens.Colors.stateWarn), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    }
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: c.x - 3, y: c.y - 3, width: 6, height: 6)),
                        with: .color(DesignTokens.Colors.stateWarn)
                    )
                }
                .frame(width: 68, height: 68)
            }
            .shadow(color: DesignTokens.Colors.stateWarn.opacity(0.45), radius: 10)
        }
    }
}

/// Cascading directional scroll chevrons rendered briefly at `(x, y)` during `scroll`.
public struct ScrollChevronsView: View {
    public let direction: String // "up" | "down" | "left" | "right"
    public let progress: Double

    public init(direction: String, progress: Double) {
        self.direction = direction.lowercased()
        self.progress = progress
    }

    private var rotationAngle: Angle {
        switch direction {
        case "up": return .degrees(0)
        case "right": return .degrees(90)
        case "down": return .degrees(180)
        case "left": return .degrees(270)
        default: return .degrees(180)
        }
    }

    public var body: some View {
        VStack(spacing: -2) {
            ForEach(0..<3, id: \.self) { idx in
                let delay = Double(idx) * 0.14
                let local = max(0, min(1, (progress - delay) * 1.4))
                Image(systemName: "chevron.up")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(DesignTokens.Colors.stateAct)
                    .opacity(sin(local * .pi))
                    .offset(y: -CGFloat(local) * 8)
            }
        }
        .rotationEffect(rotationAngle)
        .shadow(color: DesignTokens.Colors.stateAct.opacity(0.45), radius: 6)
    }
}

/// Native macOS subtle tactile chime when previewing a voice or completing a mode switch.
@MainActor
public enum SoundChimePlayer {
    private static let voiceSounds: [String: String] = [
        "Kore": "Glass",
        "Puck": "Pop",
        "Zephyr": "Blow",
        "Fenrir": "Hero",
        "Aoede": "Morse",
        "Charon": "Purr"
    ]

    public static func playPreview(for voiceName: String) {
        let soundName = voiceSounds[voiceName] ?? "Tink"
        if let sound = NSSound(named: NSSound.Name(soundName)) {
            sound.volume = 0.25
            sound.play()
        }
    }
}
