import SwiftUI

// MARK: - Verified 6-Puff Organic Asymmetric Skydive Cloud Silhouette

/// Mathematically faithful 6-puff organic asymmetric cloud silhouette matching OpenAI Skydive's
/// official macOS brand mark (`#badge-shape`, normalized from its `809×809` bounding box).
/// Supports smooth organic radial breathing via `morphPhase` and `morphAmplitude`.
public struct SixPuffCloudShape: InsettableShape {
    public var morphPhase: Double
    public var morphAmplitude: Double
    public var insetAmount: CGFloat

    public init(morphPhase: Double = 0, morphAmplitude: Double = 0.018, insetAmount: CGFloat = 0) {
        self.morphPhase = morphPhase
        self.morphAmplitude = morphAmplitude
        self.insetAmount = insetAmount
    }

    public func inset(by amount: CGFloat) -> SixPuffCloudShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    public var animatableData: Double {
        get { morphPhase }
        set { morphPhase = newValue }
    }

    // Verified 12-cubic-segment cloud coordinates in 1024×1024 source space (bbox [107..916] × [108..917]).
    private static let startPoint = CGPoint(x: 603.735230, y: 168.269149)
    private static let segments: [(c1: CGPoint, c2: CGPoint, end: CGPoint)] = [
        (CGPoint(x: 672.363228, y: 149.957148), CGPoint(x: 748.612213, y: 167.718147), CGPoint(x: 802.444214, y: 221.551147)),
        (CGPoint(x: 856.279213, y: 275.387146), CGPoint(x: 874.038258, y: 351.640144), CGPoint(x: 855.726258, y: 420.262146)),
        (CGPoint(x: 905.904228, y: 470.543049), CGPoint(x: 928.643240, y: 545.455070), CGPoint(x: 908.939240, y: 618.997070)),
        (CGPoint(x: 889.237240, y: 692.535072), CGPoint(x: 832.083229, y: 746.043070), CGPoint(x: 763.494232, y: 764.497070)),
        (CGPoint(x: 745.042385, y: 833.084160), CGPoint(x: 691.538338, y: 890.238155), CGPoint(x: 617.996338, y: 909.940155)),
        (CGPoint(x: 544.460335, y: 929.644155), CGPoint(x: 469.542359, y: 906.897155), CGPoint(x: 419.266358, y: 856.729156)),
        (CGPoint(x: 350.638207, y: 875.041126), CGPoint(x: 274.389210, y: 857.280098), CGPoint(x: 220.555210, y: 803.449096)),
        (CGPoint(x: 166.722210, y: 749.613098), CGPoint(x: 148.959221, y: 673.358146), CGPoint(x: 167.272221, y: 604.736145)),
        (CGPoint(x: 117.097176, y: 554.459114), CGPoint(x: 94.357271, y: 479.549080), CGPoint(x: 114.060171, y: 406.007080)),
        (CGPoint(x: 133.763170, y: 332.469078), CGPoint(x: 190.920181, y: 278.961080), CGPoint(x: 259.506180, y: 260.507080)),
        (CGPoint(x: 277.959179, y: 191.922111), CGPoint(x: 331.461174, y: 134.765120), CGPoint(x: 405.005173, y: 115.062121)),
        (CGPoint(x: 478.547173, y: 95.354721), CGPoint(x: 553.457169, y: 118.099125), CGPoint(x: 603.735230, y: 168.269149))
    ]

    public func path(in rect: CGRect) -> Path {
        let insetRect = rect.insetBy(dx: insetAmount, dy: insetAmount)
        let side = max(0, min(insetRect.width, insetRect.height))
        let ox = insetRect.midX
        let oy = insetRect.midY
        let scale = side / 809.0
        let srcCenterX: CGFloat = 511.5
        let srcCenterY: CGFloat = 512.5
        let activeMorph = morphPhase != 0 && morphAmplitude > 0

        func mapPoint(_ p: CGPoint) -> CGPoint {
            let dx = p.x - srcCenterX
            let dy = p.y - srcCenterY
            let breathFactor: CGFloat
            if activeMorph {
                let angle = atan2(Double(dy), Double(dx))
                let harmonic = sin(3.0 * angle + morphPhase) * morphAmplitude
                    + cos(2.0 * angle - morphPhase * 0.65) * (morphAmplitude * 0.45)
                breathFactor = CGFloat(1.0 + harmonic)
            } else {
                breathFactor = 1.0
            }
            return CGPoint(
                x: ox + dx * scale * breathFactor,
                y: oy + dy * scale * breathFactor
            )
        }

        var path = Path()
        path.move(to: mapPoint(Self.startPoint))
        for seg in Self.segments {
            path.addCurve(
                to: mapPoint(seg.end),
                control1: mapPoint(seg.c1),
                control2: mapPoint(seg.c2)
            )
        }
        path.closeSubpath()
        return path
    }
}

/// Backward-compatible alias for any callers referencing the previous shape name.
public typealias SevenLobeCloudShape = SixPuffCloudShape

// MARK: - Verified Up-Left (~11 O'Clock) Tail-Less Rounded macOS Pointer Dart

/// OpenAI Skydive's plump, tail-less rounded macOS pointer dart pointing up-left (~11 o'clock)
/// with a smooth concave quadratic waist between the right and bottom wings.
/// - `normalizedToCloudBounds: true` (default) places the dart at its exact authentic proportion inside `SixPuffCloudShape`.
/// - `normalizedToCloudBounds: false` fills `rect` tightly for standalone virtual cursor rendering (`SkydiveVirtualCursorView`).
public struct CloudOrbPointerShape: Shape {
    public var normalizedToCloudBounds: Bool

    public init(normalizedToCloudBounds: Bool = true) {
        self.normalizedToCloudBounds = normalizedToCloudBounds
    }

    public func path(in rect: CGRect) -> Path {
        func mapPoint(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            if normalizedToCloudBounds {
                let side = min(rect.width, rect.height)
                let scale = side / 809.0
                return CGPoint(
                    x: rect.midX + (x - 511.5) * scale,
                    y: rect.midY + (y - 512.5) * scale
                )
            } else {
                // Tight pointer bounding box in 1024 space: x=[374.32, 670.32] (w=296.00), y=[369.57, 679.02] (h=309.45)
                let srcMinX: CGFloat = 374.32
                let srcMinY: CGFloat = 369.57
                let srcW: CGFloat = 296.00
                let srcH: CGFloat = 309.45
                let scale = min(rect.width / srcW, rect.height / srcH)
                let offsetX = rect.minX + (rect.width - srcW * scale) * 0.5
                let offsetY = rect.minY + (rect.height - srcH * scale) * 0.5
                return CGPoint(
                    x: offsetX + (x - srcMinX) * scale,
                    y: offsetY + (y - srcMinY) * scale
                )
            }
        }

        var path = Path()
        path.move(to: mapPoint(376.926, 449.171))

        // Top-left (~11 o'clock) rounded tip arc (exact 2-cubic split of r=61.714 circular arc)
        path.addCurve(
            to: mapPoint(393.233, 386.781),
            control1: mapPoint(370.200, 426.962),
            control2: mapPoint(376.500, 402.858)
        )
        path.addCurve(
            to: mapPoint(456.225, 372.980),
            control1: mapPoint(409.965, 370.704),
            control2: mapPoint(434.302, 365.372)
        )

        // Upper-right edge to right rounded wing
        path.addLine(to: mapPoint(628.845, 432.905))
        path.addCurve(
            to: mapPoint(670.324, 491.148),
            control1: mapPoint(653.655, 441.516),
            control2: mapPoint(670.298, 464.885)
        )
        path.addCurve(
            to: mapPoint(628.956, 549.470),
            control1: mapPoint(670.349, 517.410),
            control2: mapPoint(653.750, 540.812)
        )

        // Smooth concave quadratic waist between right wing and bottom wing
        path.addLine(to: mapPoint(581.616, 566.002))
        path.addQuadCurve(
            to: mapPoint(564.698, 584.351),
            control: mapPoint(568.264, 570.664)
        )

        // Lower edge to bottom rounded wing
        path.addLine(to: mapPoint(552.059, 632.874))
        path.addCurve(
            to: mapPoint(493.550, 679.020),
            control1: mapPoint(545.091, 659.623),
            control2: mapPoint(521.186, 678.477)
        )
        path.addCurve(
            to: mapPoint(433.274, 635.207),
            control1: mapPoint(465.913, 679.562),
            control2: mapPoint(441.286, 661.662)
        )

        path.closeSubpath()
        return path
    }
}

// MARK: - Full-Duplex Skydive Cloud-Orb Visual States

public enum SkydiveOrbState: Equatable, Sendable {
    case idle
    case connecting
    case listening
    case working
    case speaking
    case interrupted
    case muted
    case yielded
    case paused
    case confirming
    case error
}

/// Signature OpenAI Skydive 6-puff pearlescent refractive Cloud-Orb with distinct full-duplex voice & action states.
/// - `audioLevel`: live user microphone RMS (`0...1`) driving `.listening` cyan bloom.
/// - `outputAudioLevel`: live assistant playback RMS (`0...1`) driving `.speaking` outward azure-indigo acoustic rings.
/// - `bargeInToken`: increment on barge-in / interruption to fire a crisp 220ms cyan-white snap contraction + single ripple.
public struct SkydiveOrbView: View {
    public let state: SkydiveOrbState
    public let size: CGFloat
    public let audioLevel: Double
    public let outputAudioLevel: Float
    public let bargeInToken: Int
    public let isAnimationEnabled: Bool

    @State private var bargeInScale: CGFloat = 1.0
    @State private var bargeInRippleProgress: CGFloat = 0.0
    @State private var bargeInRippleOpacity: Double = 0.0
    @State private var bargeInFlashOpacity: Double = 0.0
    @State private var bargeInTask: Task<Void, Never>?

    public init(
        state: SkydiveOrbState,
        size: CGFloat = 44,
        audioLevel: Double = 0,
        outputAudioLevel: Float = 0,
        bargeInToken: Int = 0,
        isAnimationEnabled: Bool = true
    ) {
        self.state = state
        self.size = size
        self.audioLevel = min(max(audioLevel, 0), 1)
        self.outputAudioLevel = min(max(outputAudioLevel, 0), 1)
        self.bargeInToken = bargeInToken
        self.isAnimationEnabled = isAnimationEnabled
    }

    private var needsAnimation: Bool {
        guard isAnimationEnabled else { return false }
        switch state {
        case .idle, .muted, .paused, .yielded:
            return false
        case .connecting, .listening, .working, .speaking, .interrupted, .confirming, .error:
            return true
        }
    }

    private var isDesaturatedQuietState: Bool {
        state == .muted || state == .paused || state == .yielded
    }

    public var body: some View {
        Group {
            if needsAnimation {
                TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: false)) { timeline in
                    let t = timeline.date.timeIntervalSinceReferenceDate
                    orbContent(time: t)
                }
            } else {
                // Bypass TimelineView completely when idle/static so zero display-link ticks fire
                // (prevents 24% idle CPU in static windows like Onboarding).
                orbContent(time: 0)
            }
        }
        .frame(width: size, height: size)
        .onChange(of: bargeInToken) { _, _ in
            triggerBargeInSnap()
        }
        .onChange(of: state) { oldValue, newValue in
            if newValue == .interrupted && oldValue != .interrupted {
                triggerBargeInSnap()
            }
        }
        .onDisappear {
            bargeInTask?.cancel()
            bargeInTask = nil
        }
        .accessibilityHidden(true)
    }

    private func triggerBargeInSnap() {
        bargeInTask?.cancel()
        bargeInRippleProgress = 0.0
        bargeInRippleOpacity = 0.92
        bargeInFlashOpacity = 0.65

        withAnimation(.easeOut(duration: 0.08)) {
            bargeInScale = 0.87
        }
        withAnimation(.easeOut(duration: 0.28)) {
            bargeInRippleProgress = 1.0
            bargeInRippleOpacity = 0.0
            bargeInFlashOpacity = 0.0
        }

        bargeInTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 85_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(DesignTokens.Motion.skydiveBargeInSnap) {
                bargeInScale = 1.04
            }
            try? await Task.sleep(nanoseconds: 110_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(DesignTokens.Motion.skydiveBargeInSnap) {
                bargeInScale = 1.0
            }
        }
    }

    @ViewBuilder
    private func orbContent(time t: TimeInterval) -> some View {
        let outLevel = Double(outputAudioLevel)
        let breathScale: CGFloat = {
            switch state {
            case .listening:
                let micBoost = CGFloat(audioLevel) * 0.095
                return 1.0 + 0.022 * CGFloat(sin(t * 3.1)) + micBoost
            case .working:
                return 1.0 + 0.026 * CGFloat(sin(t * 4.8))
            case .speaking:
                let speakBoost = CGFloat(outLevel) * 0.08
                return 1.01 + 0.024 * CGFloat(sin(t * 4.2)) + speakBoost
            case .connecting:
                return 0.96 + 0.04 * CGFloat(sin(t * 2.8))
            case .confirming:
                return 1.0 + 0.025 * CGFloat(sin(t * 4.0))
            case .error:
                return 1.0 + 0.020 * CGFloat(sin(t * 5.0))
            case .interrupted:
                return 0.96 + 0.03 * CGFloat(sin(t * 8.0))
            default:
                return 1.0
            }
        }()

        let morphPhase: Double = {
            switch state {
            case .working: return t * 4.2
            case .speaking: return t * 3.0 + outLevel * 1.4
            case .listening: return t * 2.1 + audioLevel * 1.1
            case .connecting: return t * 1.6
            default: return 0
            }
        }()

        let morphAmplitude: Double = {
            switch state {
            case .working: return 0.024
            case .speaking: return 0.018 + outLevel * 0.016
            case .listening: return 0.015 + audioLevel * 0.014
            case .connecting: return 0.012
            default: return 0
            }
        }()

        // Pool orbit speed: gentle on listening, 1.8x accelerated on working, warm outward pulse on speaking
        let poolSpeed: Double = {
            switch state {
            case .working: return 2.45
            case .speaking: return 1.85
            case .listening: return 1.35
            default: return 0.6
            }
        }()

        let cloudShape = SixPuffCloudShape(morphPhase: morphPhase, morphAmplitude: morphAmplitude)

        ZStack {
            // 1. State-specific ambient rings (Speaking outward acoustic rings / Error pulse / Barge-in ripple)
            if state == .speaking {
                speakingAcousticRings(time: t, outputLevel: outLevel, shape: cloudShape)
            } else if state == .error {
                errorPulseRing(time: t, shape: cloudShape)
            }

            if bargeInRippleOpacity > 0.01 {
                cloudShape
                    .stroke(
                        LinearGradient(
                            colors: [.white, DesignTokens.Colors.orbCyanCore],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: max(1.4, size * 0.055 * (1.0 - bargeInRippleProgress * 0.6))
                    )
                    .scaleEffect(0.96 + bargeInRippleProgress * 0.56)
                    .opacity(bargeInRippleOpacity)
            }

            // 2. Soft outer atmospheric halo bloom (radial gradient — zero CoreImage per-frame Gaussian blur cost)
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            outerHaloColor,
                            outerHaloColor.opacity(0.36),
                            .clear
                        ],
                        center: .center,
                        startRadius: size * 0.24,
                        endRadius: size * 0.68
                    )
                )
                .frame(width: size * 1.36, height: size * 1.36)
                .scaleEffect(haloScale(outputLevel: outLevel))

            // 3. Main 6-puff luminous pearlescent glass cloud body
            ZStack {
                // Base cyan-to-cobalt watercolor core
                cloudShape
                    .fill(baseGradient)

                // Orbiting internal watercolor pool 1: cool icy cyan fleck (`#C9F3FF`)
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [coolFleckColor.opacity(isDesaturatedQuietState ? 0.35 : 0.86), .clear],
                            center: .center,
                            startRadius: 0,
                            endRadius: size * 0.42
                        )
                    )
                    .frame(width: size * 0.88, height: size * 0.88)
                    .offset(
                        x: size * 0.11 + CGFloat(cos(t * poolSpeed)) * size * (state == .working ? 0.16 : 0.10),
                        y: -size * 0.14 + CGFloat(sin(t * poolSpeed * 0.85)) * size * (state == .working ? 0.14 : 0.09)
                    )

                // Orbiting internal watercolor pool 2: deep cobalt-indigo fleck (`#527CCA` / `#3F5CFF`)
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [deepFleckColor.opacity(isDesaturatedQuietState ? 0.32 : 0.76), .clear],
                            center: .center,
                            startRadius: 0,
                            endRadius: size * 0.40
                        )
                    )
                    .frame(width: size * 0.84, height: size * 0.84)
                    .offset(
                        x: -size * 0.06 + CGFloat(sin(t * poolSpeed * 0.95 + 1.2)) * size * (state == .working ? 0.16 : 0.10),
                        y: size * 0.18 + CGFloat(cos(t * poolSpeed * 0.80 + 0.8)) * size * (state == .working ? 0.13 : 0.08)
                    )

                // Speaking warm azure-indigo core boost
                if state == .speaking {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    Color(red: 0.44, green: 0.56, blue: 1.0).opacity(0.32 + outLevel * 0.36),
                                    .clear
                                ],
                                center: .center,
                                startRadius: 0,
                                endRadius: size * 0.44
                            )
                        )
                        .frame(width: size * 0.84, height: size * 0.84)
                }

                // Signature pearlescent white outer rim melting seamlessly inward (feathered layered strokes, zero CI blur)
                cloudShape
                    .stroke(
                        Color.white.opacity(isDesaturatedQuietState ? 0.20 : 0.34),
                        lineWidth: max(2.6, size * 0.18)
                    )

                cloudShape
                    .stroke(
                        Color.white.opacity(isDesaturatedQuietState ? 0.36 : 0.62),
                        lineWidth: max(1.6, size * 0.105)
                    )

                cloudShape
                    .stroke(
                        Color.white.opacity(isDesaturatedQuietState ? 0.56 : 0.90),
                        lineWidth: max(0.9, size * 0.045)
                    )

                // Rotating pearlescent rim sheen on `.working`
                if state == .working {
                    cloudShape
                        .stroke(
                            AngularGradient(
                                colors: [
                                    .white.opacity(0.0),
                                    .white.opacity(0.84),
                                    DesignTokens.Colors.orbCyanFleck.opacity(0.65),
                                    .white.opacity(0.0)
                                ],
                                center: .center,
                                angle: .radians(t * 2.2)
                            ),
                            lineWidth: max(1.4, size * 0.06)
                        )
                }

                // Barge-in crisp cyan-white flash overlay
                if bargeInFlashOpacity > 0.01 {
                    cloudShape
                        .fill(Color.white.opacity(bargeInFlashOpacity))
                }
            }
            .clipShape(cloudShape)
            .drawingGroup()
            .overlay(
                ZStack {
                    // Crisp cool-silver outer refractive contour hairline
                    cloudShape
                        .stroke(outerStrokeColor, lineWidth: max(0.75, size * 0.022))
                    cloudShape
                        .inset(by: max(0.4, size * 0.012))
                        .stroke(Color.white.opacity(isDesaturatedQuietState ? 0.38 : 0.72), lineWidth: max(0.5, size * 0.014))
                }
            )
            .shadow(color: shadowTint, radius: max(3, size * 0.18), x: 0, y: max(1.5, size * 0.08))

            // 4. Centered up-left (~11 o'clock) rounded macOS pointer dart (always upright!)
            CloudOrbPointerShape(normalizedToCloudBounds: true)
                .fill(pointerGradient)
                .overlay(
                    CloudOrbPointerShape(normalizedToCloudBounds: true)
                        .stroke(Color(red: 0.56, green: 0.94, blue: 1.0).opacity(0.22), lineWidth: max(0.4, size * 0.011))
                )
                .shadow(
                    color: DesignTokens.Colors.orbPointerBottom.opacity(0.28),
                    radius: max(1.0, size * 0.04),
                    x: 0,
                    y: max(0.5, size * 0.02)
                )
        }
        .scaleEffect(breathScale * bargeInScale)
        .opacity(state == .connecting ? (0.76 + 0.24 * sin(t * 3.0)) : 1.0)
        .saturation(orbSaturation)
    }

    @ViewBuilder
    private func speakingAcousticRings(time t: TimeInterval, outputLevel: Double, shape: SixPuffCloudShape) -> some View {
        let gain = max(0.32, outputLevel)
        ForEach(0..<2, id: \.self) { idx in
            let phase = (t * 0.95 + Double(idx) * 0.5).truncatingRemainder(dividingBy: 1.0)
            let ringScale = 0.98 + CGFloat(phase) * (0.42 + CGFloat(gain) * 0.22)
            let ringOpacity = (1.0 - phase) * (0.48 + gain * 0.34)
            shape
                .stroke(
                    LinearGradient(
                        colors: [
                            DesignTokens.Colors.stateSpeaking,
                            DesignTokens.Colors.orbCyanCore
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: max(1.1, size * 0.042 * CGFloat(1.0 - phase * 0.5))
                )
                .scaleEffect(ringScale)
                .opacity(ringOpacity)
        }
    }

    @ViewBuilder
    private func errorPulseRing(time t: TimeInterval, shape: SixPuffCloudShape) -> some View {
        let phase = (t * 1.15).truncatingRemainder(dividingBy: 1.0)
        shape
            .stroke(DesignTokens.Colors.stateAbort, lineWidth: max(1.2, size * 0.045))
            .scaleEffect(1.0 + CGFloat(phase) * 0.36)
            .opacity((1.0 - phase) * 0.72)
    }

    private func haloScale(outputLevel: Double) -> CGFloat {
        switch state {
        case .listening:
            return 1.08 + CGFloat(audioLevel) * 0.14
        case .speaking:
            return 1.10 + CGFloat(outputLevel) * 0.16
        case .working:
            return 1.10
        case .muted:
            return 1.02
        default:
            return 1.06
        }
    }

    private var orbSaturation: Double {
        switch state {
        case .muted: return 0.42
        case .paused, .yielded: return 0.46
        default: return 1.0
        }
    }

    private var baseGradient: RadialGradient {
        switch state {
        case .muted:
            return RadialGradient(
                colors: [
                    Color(red: 0.78, green: 0.85, blue: 0.93),
                    Color(red: 0.54, green: 0.66, blue: 0.82),
                    Color(red: 0.38, green: 0.49, blue: 0.68)
                ],
                center: UnitPoint(x: 0.56, y: 0.38),
                startRadius: size * 0.04,
                endRadius: size * 0.60
            )
        case .paused, .yielded:
            return RadialGradient(
                colors: [
                    Color(red: 0.98, green: 0.88, blue: 0.68),
                    Color(red: 0.82, green: 0.70, blue: 0.56),
                    Color(red: 0.54, green: 0.54, blue: 0.66)
                ],
                center: UnitPoint(x: 0.50, y: 0.36),
                startRadius: size * 0.04,
                endRadius: size * 0.60
            )
        case .speaking:
            return RadialGradient(
                colors: [
                    Color(red: 0.56, green: 0.88, blue: 1.0),
                    Color(red: 0.30, green: 0.62, blue: 1.0),
                    Color(red: 0.25, green: 0.36, blue: 1.0),
                    Color(red: 0.32, green: 0.28, blue: 0.96)
                ],
                center: UnitPoint(x: 0.52, y: 0.38),
                startRadius: size * 0.04,
                endRadius: size * 0.62
            )
        case .error:
            return RadialGradient(
                colors: [
                    Color(red: 1.0, green: 0.74, blue: 0.74),
                    Color(red: 0.96, green: 0.38, blue: 0.42),
                    Color(red: 0.76, green: 0.18, blue: 0.26)
                ],
                center: UnitPoint(x: 0.44, y: 0.34),
                startRadius: size * 0.04,
                endRadius: size * 0.60
            )
        default:
            return RadialGradient(
                colors: [
                    Color(red: 0.56, green: 0.94, blue: 1.0),
                    DesignTokens.Colors.orbCyanCore,
                    Color(red: 0.22, green: 0.60, blue: 1.0),
                    DesignTokens.Colors.orbIndigoCore
                ],
                center: UnitPoint(x: 0.56, y: 0.36),
                startRadius: size * 0.04,
                endRadius: size * 0.62
            )
        }
    }

    private var coolFleckColor: Color {
        switch state {
        case .error: return Color(red: 1.0, green: 0.84, blue: 0.82)
        case .paused, .yielded: return Color(red: 1.0, green: 0.92, blue: 0.76)
        default: return DesignTokens.Colors.orbCyanFleck
        }
    }

    private var deepFleckColor: Color {
        switch state {
        case .error: return Color(red: 0.82, green: 0.16, blue: 0.24)
        case .paused, .yielded: return DesignTokens.Colors.stateWarn
        case .speaking: return Color(red: 0.36, green: 0.32, blue: 0.98)
        default: return DesignTokens.Colors.orbDeepFleck
        }
    }

    private var pointerGradient: LinearGradient {
        LinearGradient(
            colors: [
                DesignTokens.Colors.orbPointerTop,
                DesignTokens.Colors.orbPointerBottom
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var outerStrokeColor: Color {
        switch state {
        case .error: return DesignTokens.Colors.stateAbort.opacity(0.75)
        case .confirming, .yielded, .paused: return DesignTokens.Colors.stateWarn.opacity(0.60)
        case .muted: return DesignTokens.Colors.orbOuterStroke.opacity(0.55)
        default: return DesignTokens.Colors.orbOuterStroke.opacity(0.84)
        }
    }

    private var outerHaloColor: Color {
        switch state {
        case .error: return DesignTokens.Colors.stateAbort.opacity(0.42)
        case .confirming: return DesignTokens.Colors.stateWarn.opacity(0.46)
        case .paused, .yielded: return DesignTokens.Colors.stateWarn.opacity(0.36)
        case .muted: return DesignTokens.Colors.stateMuted.opacity(0.24)
        case .speaking: return DesignTokens.Colors.stateSpeaking.opacity(0.56)
        case .interrupted: return Color.white.opacity(0.72)
        default: return DesignTokens.Colors.orbCyanCore.opacity(0.54)
        }
    }

    private var shadowTint: Color {
        switch state {
        case .error: return DesignTokens.Colors.stateAbort.opacity(0.32)
        case .confirming, .yielded, .paused: return DesignTokens.Colors.stateWarn.opacity(0.32)
        case .speaking: return DesignTokens.Colors.stateSpeaking.opacity(0.38)
        default: return Color(red: 0.11, green: 0.36, blue: 0.88).opacity(0.28)
        }
    }
}

// MARK: - Pale Icy-Blue HIG Squircle App Icon Badge (Onboarding & Draggable Accessibility Helper)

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
                            Color(red: 0.973, green: 0.984, blue: 1.0),
                            Color(red: 0.929, green: 0.957, blue: 0.996),
                            Color(red: 0.863, green: 0.910, blue: 0.976)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: corner, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.92), lineWidth: max(1, size * 0.02))
                )
                .shadow(color: Color(red: 0.12, green: 0.35, blue: 0.75).opacity(0.18), radius: size * 0.14, x: 0, y: size * 0.06)

            SkydiveOrbView(state: .idle, size: size * 0.76, isAnimationEnabled: false)
                .allowsHitTesting(false)
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Official Skydive 4-Bar Staggered Pill Waveform (`Talk or type` Bar Control)

/// Exact OpenAI Skydive 4-bar vertical pill waveform (`#FAFCFF @ 89%`, staggered `0.64s` cadence
/// with phase offsets `0s, -0.21s, -0.39s, -0.54s`), dynamically modulated by live `inputAudioLevel`.
public struct SkydiveWaveformView: View {
    public let inputAudioLevel: Float
    public let isActive: Bool
    public let tint: Color
    public let barWidth: CGFloat
    public let barSpacing: CGFloat
    public let maxHeight: CGFloat

    private static let phaseOffsets: [Double] = [0.0, 0.21, 0.39, 0.54]
    private static let barWeights: [Double] = [0.68, 1.0, 0.88, 0.62]

    public init(
        inputAudioLevel: Float = 0,
        isActive: Bool = true,
        tint: Color = DesignTokens.Colors.voiceBarWaveform,
        barWidth: CGFloat = 2.6,
        barSpacing: CGFloat = 3.0,
        maxHeight: CGFloat = 15.5
    ) {
        self.inputAudioLevel = min(max(inputAudioLevel, 0), 1)
        self.isActive = isActive
        self.tint = tint
        self.barWidth = barWidth
        self.barSpacing = barSpacing
        self.maxHeight = maxHeight
    }

    public var body: some View {
        let totalWidth = barWidth * 4 + barSpacing * 3
        Group {
            if isActive {
                TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: false)) { timeline in
                    waveformCanvas(time: timeline.date.timeIntervalSinceReferenceDate, totalWidth: totalWidth)
                }
            } else {
                waveformCanvas(time: 0, totalWidth: totalWidth)
            }
        }
        .accessibilityHidden(true)
    }

    private func waveformCanvas(time t: TimeInterval, totalWidth: CGFloat) -> some View {
        let level = Double(inputAudioLevel)
        // Zero-layout SwiftUI Canvas: eliminates 20-30Hz HStack layout invalidation inside Liquid Glass NSPanel.
        return Canvas { context, size in
            let cornerRadius = barWidth * 0.5
            for idx in 0..<4 {
                let h = barHeight(for: idx, time: t, level: level)
                let x = CGFloat(idx) * (barWidth + barSpacing)
                let y = (size.height - h) * 0.5
                let rect = CGRect(x: x, y: y, width: barWidth, height: h)
                let path = Path(roundedRect: rect, cornerRadius: cornerRadius, style: .continuous)
                context.fill(path, with: .color(tint))
            }
        }
        .frame(width: totalWidth, height: maxHeight)
    }

    /// Evaluates OpenAI's verified `breathe-dot` 0.64s alternating cadence (`1.0 -> 2.25 -> 1.2 -> 1.64`)
    /// scaled cleanly by live microphone RMS amplitude.
    private func barHeight(for idx: Int, time t: TimeInterval, level: Double) -> CGFloat {
        let baseHeight: Double = max(3.6, Double(maxHeight) * 0.28)
        guard isActive else { return CGFloat(baseHeight) }

        let period: Double = 0.64
        let shifted = (t + Self.phaseOffsets[idx]).truncatingRemainder(dividingBy: period * 2.0)
        let cycle = shifted <= period ? (shifted / period) : (2.0 - shifted / period)

        // Piecewise smooth interpolation matching OpenAI CSS keyframes (0%:1.0, 34%:2.25, 64%:1.2, 80%:1.64, 100%:1.0)
        let keyScale: Double
        if cycle < 0.34 {
            keyScale = lerp(1.0, 2.25, easeInOut(cycle / 0.34))
        } else if cycle < 0.64 {
            keyScale = lerp(2.25, 1.20, easeInOut((cycle - 0.34) / 0.30))
        } else if cycle < 0.80 {
            keyScale = lerp(1.20, 1.64, easeInOut((cycle - 0.64) / 0.16))
        } else {
            keyScale = lerp(1.64, 1.00, easeInOut((cycle - 0.80) / 0.20))
        }

        let gain = 0.58 + level * 1.15
        let dynamic = baseHeight * (1.0 + (keyScale - 1.0) * Self.barWeights[idx] * gain)
        return CGFloat(min(Double(maxHeight), max(baseHeight, dynamic)))
    }

    private func easeInOut(_ x: Double) -> Double {
        let clamped = min(max(x, 0), 1)
        return clamped * clamped * (3.0 - 2.0 * clamped)
    }

    private func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double {
        a + (b - a) * t
    }
}

// MARK: - Backward-Compatible Live 4-Bar Audio Waveform Wrapper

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
        SkydiveWaveformView(
            inputAudioLevel: Float(audioLevel),
            isActive: isActive,
            tint: tint,
            barWidth: 2.4,
            barSpacing: 2.4,
            maxHeight: 15.0
        )
        .frame(width: 18, height: 18)
    }
}
