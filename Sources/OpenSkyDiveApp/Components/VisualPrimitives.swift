import SwiftUI

// MARK: - OpenAI Skydive Vector Overlay Shapes & Kinesthetics

/// Organic hand-drawn-feel 385-degree vector ellipse for `overlay_circle_highlight`.
public struct HandDrawnCircleShape: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        let cx = rect.midX
        let cy = rect.midY
        let rx = rect.width / 2
        let ry = rect.height / 2
        let steps = 72
        var path = Path()

        for i in 0...steps {
            let frac = Double(i) / Double(steps)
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

/// Clean vector pointer arrow matching OpenAI Skydive tutorials (supports both gentle curved leader lines and crisp straight arrows).
public struct SkydivePointerArrowShape: Shape {
    public let from: CGPoint
    public let to: CGPoint
    public let curved: Bool

    public init(from: CGPoint, to: CGPoint, curved: Bool = true) {
        self.from = from
        self.to = to
        self.curved = curved
    }

    public func path(in rect: CGRect) -> Path {
        let dx = to.x - from.x
        let dy = to.y - from.y
        let dist = max(1, hypot(dx, dy))

        let ctrl: CGPoint
        if curved {
            let bend = min(48, dist * 0.19)
            let nx = -dy / dist
            let ny = dx / dist
            ctrl = CGPoint(
                x: (from.x + to.x) / 2 + nx * bend,
                y: (from.y + to.y) / 2 + ny * bend
            )
        } else {
            ctrl = CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
        }

        var path = Path()
        path.move(to: from)
        if curved {
            path.addQuadCurve(to: to, control: ctrl)
        } else {
            path.addLine(to: to)
        }

        // Open crisp V-shaped arrowhead aligned to end tangent
        let tx = to.x - ctrl.x
        let ty = to.y - ctrl.y
        let angle = atan2(ty, tx)
        let headLen: CGFloat = min(16, max(10, dist * 0.16))
        let spread: CGFloat = 0.50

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

/// Hand-drawn-feel checkmark `✓` that animates cleanly with `.trim(from: 0, to: progress)` inside visual checklists.
public struct HandDrawnCheckmarkShape: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + w * 0.12, y: rect.minY + h * 0.54))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + w * 0.42, y: rect.minY + h * 0.84),
            control: CGPoint(x: rect.minX + w * 0.28, y: rect.minY + h * 0.72)
        )
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + w * 0.90, y: rect.minY + h * 0.14),
            control: CGPoint(x: rect.minX + w * 0.64, y: rect.minY + h * 0.46)
        )
        return path
    }
}

/// Architectural corner-bracket reticle `[ ]` for `box` highlights.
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

/// Multi-stroke freehand vector sketch shape for `overlay_sketch`.
public struct FreehandSketchShape: Shape {
    public let strokes: [[CGPoint]]

    public init(strokes: [[CGPoint]]) {
        self.strokes = strokes
    }

    public func path(in rect: CGRect) -> Path {
        var path = Path()
        for stroke in strokes {
            guard let first = stroke.first else { continue }
            path.move(to: first)
            if stroke.count == 1 {
                path.addLine(to: CGPoint(x: first.x + 0.5, y: first.y + 0.5))
            } else if stroke.count == 2 {
                path.addLine(to: stroke[1])
            } else {
                for i in 1..<(stroke.count - 1) {
                    let mid = CGPoint(
                        x: (stroke[i].x + stroke[i + 1].x) * 0.5,
                        y: (stroke[i].y + stroke[i + 1].y) * 0.5
                    )
                    path.addQuadCurve(to: mid, control: stroke[i])
                }
                if let last = stroke.last {
                    path.addLine(to: last)
                }
            }
        }
        return path
    }
}

// MARK: - Directional Popover Caret (Supports Above-Target & Flipped Below-Target)

/// Adaptive directional triangle caret for contextual popovers (`SafetyConfirmView`).
/// - `.bottom`: downward-pointing caret (popover presented above target button).
/// - `.top`: upward-pointing caret (popover flipped below target button near top of display).
public struct PopoverCaretShape: Shape {
    public let edge: VerticalEdge

    public init(edge: VerticalEdge = .bottom) {
        self.edge = edge
    }

    public func path(in rect: CGRect) -> Path {
        var path = Path()
        switch edge {
        case .bottom:
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        case .top:
            path.move(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        }
        path.closeSubpath()
        return path
    }
}

/// Backward-compatible downward-pointing triangle caret used at the bottom of Skydive's dark safety confirmation popover.
public struct DownwardCaretShape: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        PopoverCaretShape(edge: .bottom).path(in: rect)
    }
}

// MARK: - Timed Safety Review Countdown Badge

/// Smooth circular countdown progress ring around Skydive's crisp white checkmark circle badge
/// for timed safety reviews (`confirm MILLISECONDS X,Y`).
public struct ReviewCountdownBadge: View {
    /// Remaining countdown fraction in `0...1`, or `nil` when review has no fixed timer.
    public let progress: Double?
    /// Highlights with a subtle pulsing cyan outer aura when voice approval ("yes / go ahead") is armed.
    public let isVoiceArmed: Bool
    public let badgeSize: CGFloat
    public let checkmarkColor: Color

    @State private var voicePulse: Bool = false

    public init(
        progress: Double? = nil,
        isVoiceArmed: Bool = false,
        badgeSize: CGFloat = 22,
        checkmarkColor: Color = DesignTokens.Colors.safetyPopoverBg
    ) {
        self.progress = progress.map { min(max($0, 0), 1) }
        self.isVoiceArmed = isVoiceArmed
        self.badgeSize = badgeSize
        self.checkmarkColor = checkmarkColor
    }

    public var body: some View {
        let ringSize = badgeSize + 6
        ZStack {
            if isVoiceArmed {
                Circle()
                    .stroke(DesignTokens.Colors.orbCyanCore.opacity(voicePulse ? 0.14 : 0.48), lineWidth: 1.5)
                    .frame(width: ringSize + (voicePulse ? 5 : 1), height: ringSize + (voicePulse ? 5 : 1))
                    .onAppear {
                        withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) {
                            voicePulse = true
                        }
                    }
                    .onDisappear {
                        voicePulse = false
                    }
            }

            if let progress {
                Circle()
                    .stroke(Color.white.opacity(0.20), lineWidth: 2.0)
                    .frame(width: ringSize, height: ringSize)

                Circle()
                    .trim(from: 0, to: CGFloat(progress))
                    .stroke(
                        LinearGradient(
                            colors: [DesignTokens.Colors.orbCyanCore, Color.white],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        style: StrokeStyle(lineWidth: 2.2, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .frame(width: ringSize, height: ringSize)
                    .animation(.linear(duration: 0.08), value: progress)
            }

            CheckmarkBadge(size: badgeSize, fillColor: .white, checkmarkColor: checkmarkColor)
        }
        .frame(width: ringSize + 4, height: ringSize + 4)
    }
}

/// Crisp circular checkmark badge usable in safety popovers and completed checklist steps.
public struct CheckmarkBadge: View {
    public let size: CGFloat
    public let fillColor: Color
    public let checkmarkColor: Color

    public init(
        size: CGFloat = 20,
        fillColor: Color = .white,
        checkmarkColor: Color = DesignTokens.Colors.safetyPopoverBg
    ) {
        self.size = size
        self.fillColor = fillColor
        self.checkmarkColor = checkmarkColor
    }

    public var body: some View {
        ZStack {
            Circle()
                .fill(fillColor)
                .frame(width: size, height: size)
            Image(systemName: "checkmark")
                .font(.system(size: max(9, size * 0.52), weight: .black))
                .foregroundStyle(checkmarkColor)
        }
    }
}

// MARK: - OpenAI Skydive Dedicated Virtual Pointer & Crisp Blue Click Ring

/// Crisp expanding blue click ring (`#216EE9` light / `#83C7FF` dark, `0.24s` ease-out)
/// verified from OpenAI Skydive's official `click-ring` interaction spec.
public struct SkydiveClickRingView: View {
    public let maxDiameter: CGFloat
    public let tint: Color

    @State private var expanded: Bool = false

    public init(
        maxDiameter: CGFloat = 34,
        tint: Color = DesignTokens.Colors.clickRing
    ) {
        self.maxDiameter = maxDiameter
        self.tint = tint
    }

    public var body: some View {
        Circle()
            .stroke(
                tint.opacity(expanded ? 0.0 : 0.88),
                lineWidth: expanded ? 1.0 : 2.2
            )
            .frame(width: expanded ? maxDiameter : 10, height: expanded ? maxDiameter : 10)
            .onAppear {
                withAnimation(.easeOut(duration: 0.24)) {
                    expanded = true
                }
            }
            .allowsHitTesting(false)
    }
}

/// Alias matching clean ripple naming for Wave-2 callers.
public typealias PulsingClickRipple = SkydiveClickRingView

/// OpenAI Skydive's dedicated virtual pointer dart (`#171819` fill + crisp `1.8pt` white stroke + soft drop shadow)
/// used when operating in parked-pointer mode so user and agent never fight over one macOS cursor.
/// - Position this view at the target screen point `(x, y)` (with `alignTipToPosition: true`, its top-left rounded tip
///   lands directly on `(x, y)`).
/// - Increment `clickToken` on every click action to fire the expanding blue click ring + tactile press scale.
public struct SkydiveVirtualCursorView: View {
    public let size: CGSize
    public let clickToken: Int
    public let alignTipToPosition: Bool

    @State private var isPressing: Bool = false
    @State private var ringBurstID: Int = 0
    @State private var showClickRing: Bool = false
    @State private var pressTask: Task<Void, Never>?

    public init(
        size: CGSize = CGSize(width: 20, height: 22),
        clickToken: Int = 0,
        alignTipToPosition: Bool = true
    ) {
        self.size = size
        self.clickToken = clickToken
        self.alignTipToPosition = alignTipToPosition
    }

    private var tipOffset: CGSize {
        guard alignTipToPosition else { return .zero }
        // Tip sits near upper-left (~18% x, ~15% y) of the tight pointer bounding box,
        // so shifting the glyph slightly down-right puts the hotspot squarely at (0, 0).
        return CGSize(width: size.width * 0.34, height: size.height * 0.36)
    }

    public var body: some View {
        ZStack {
            if showClickRing {
                SkydiveClickRingView()
                    .id(ringBurstID)
            }

            ZStack {
                // Crisp outer white outline stroke (rendered behind dark core so interior stays razor sharp)
                CloudOrbPointerShape(normalizedToCloudBounds: false)
                    .stroke(
                        Color.white,
                        style: StrokeStyle(lineWidth: 3.6, lineCap: .round, lineJoin: .round)
                    )

                // Deep charcoal Skydive dart core (`#171819`)
                CloudOrbPointerShape(normalizedToCloudBounds: false)
                    .fill(Color(red: 23.0 / 255.0, green: 24.0 / 255.0, blue: 25.0 / 255.0))
            }
            .frame(width: size.width, height: size.height)
            .shadow(color: Color(red: 24.0 / 255.0, green: 33.0 / 255.0, blue: 54.0 / 255.0).opacity(0.36), radius: 3.0, x: 0, y: 1.8)
            .scaleEffect(isPressing ? 0.88 : 1.0, anchor: .topLeading)
            .offset(tipOffset)
        }
        .onChange(of: clickToken) { _, newValue in
            triggerClickFeedback(token: newValue)
        }
        .onDisappear {
            pressTask?.cancel()
            pressTask = nil
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func triggerClickFeedback(token: Int) {
        pressTask?.cancel()
        ringBurstID = token
        showClickRing = true
        withAnimation(.easeOut(duration: 0.07)) {
            isPressing = true
        }
        pressTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 90_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(DesignTokens.Motion.springSnappy) {
                isPressing = false
            }
            try? await Task.sleep(nanoseconds: 210_000_000)
            guard !Task.isCancelled else { return }
            showClickRing = false
        }
    }
}

// MARK: - Inline Streaming Cursor Dot & Live Vision Indicator

/// Signature trailing solid circular streaming dot (`●`) for floating Skydive cards & live captions.
public struct StreamingCursorDot: View {
    public let size: CGFloat
    public let color: Color

    @State private var pulsing: Bool = false

    public init(size: CGFloat = 10, color: Color = DesignTokens.Colors.textPrimary) {
        self.size = size
        self.color = color
    }

    public var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .scaleEffect(pulsing ? 0.86 : 1.0)
            .opacity(pulsing ? 0.72 : 1.0)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.75).repeatForever(autoreverses: true)) {
                    pulsing = true
                }
            }
            .onDisappear {
                pulsing = false
            }
            .accessibilityHidden(true)
    }
}

/// Subtle 6pt pulsing cyan indicator dot signifying live ScreenCaptureKit screen streaming (`isScreenStreaming`).
public struct VisionLiveIndicatorDot: View {
    public let isActive: Bool
    public let size: CGFloat

    @State private var pulsing: Bool = false

    public init(isActive: Bool = true, size: CGFloat = 6.5) {
        self.isActive = isActive
        self.size = size
    }

    public var body: some View {
        ZStack {
            if isActive {
                Circle()
                    .fill(DesignTokens.Colors.stateVisionLive.opacity(pulsing ? 0.0 : 0.42))
                    .frame(width: pulsing ? size * 2.3 : size, height: pulsing ? size * 2.3 : size)
            }
            Circle()
                .fill(isActive ? DesignTokens.Colors.stateVisionLive : DesignTokens.Colors.stateIdle.opacity(0.45))
                .frame(width: size, height: size)
        }
        .frame(width: size * 2.3, height: size * 2.3)
        .onAppear {
            if isActive {
                withAnimation(.easeOut(duration: 1.45).repeatForever(autoreverses: false)) {
                    pulsing = true
                }
            }
        }
        .onChange(of: isActive) { _, active in
            if active {
                pulsing = false
                withAnimation(.easeOut(duration: 1.45).repeatForever(autoreverses: false)) {
                    pulsing = true
                }
            } else {
                pulsing = false
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Resize Marquee & Subtle Deliberate Click Ripple

/// Subtle dashed resize marquee flashed briefly when the user resizes a floating card ("make it way bigger").
public struct DashedResizeMarqueeOverlay: View {
    public let cornerRadius: CGFloat
    public let tint: Color

    public init(cornerRadius: CGFloat = 18, tint: Color = Color(red: 0.14, green: 0.54, blue: 1.0)) {
        self.cornerRadius = cornerRadius
        self.tint = tint
    }

    public var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius + 4, style: .continuous)
                .stroke(tint.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                .padding(-5)

            // 4 tiny crisp resize corner handles
            GeometryReader { geo in
                let pts = [
                    CGPoint(x: -5, y: -5),
                    CGPoint(x: geo.size.width + 5, y: -5),
                    CGPoint(x: -5, y: geo.size.height + 5),
                    CGPoint(x: geo.size.width + 5, y: geo.size.height + 5)
                ]
                ForEach(0..<pts.count, id: \.self) { idx in
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(Color.white)
                        .overlay(
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .stroke(tint, lineWidth: 1.2)
                        )
                        .frame(width: 7, height: 7)
                        .position(pts[idx])
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// Subtle whisper-light click ripple used in Deliberate action speed so learners can track clicks.
public struct SubtleClickRippleView: View {
    public init() {}

    public var body: some View {
        SkydiveClickRingView(maxDiameter: 36, tint: DesignTokens.Colors.clickRing)
    }
}
