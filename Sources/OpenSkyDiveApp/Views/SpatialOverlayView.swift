import CoreGraphics
import OpenSkyDiveCore
import SwiftUI

/// Full-screen click-through spatial canvas (`SpatialOverlayPanel`, `ignoresMouseEvents = true`).
/// Renders the 2px telemetry edge aura, ghost delta-cursor + spline trail, click ripples, drag vectors,
/// scroll chevrons, keycap HUD, Guide/Annotate vector overlays, safety reticle, and takeover/abort toasts.
public struct SpatialOverlayView: View {
    public let orchestrator: OpenSkyDiveOrchestrator
    public let edgeGlowEnabled: Bool

    @State private var cursorTrail: [CGPoint] = []
    @State private var isCursorPressed: Bool = false

    public init(orchestrator: OpenSkyDiveOrchestrator, edgeGlowEnabled: Bool) {
        self.orchestrator = orchestrator
        self.edgeGlowEnabled = edgeGlowEnabled
    }

    public var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let overlay = orchestrator.overlayState

            ZStack {
                // 1. Spotlight ROI Dim-Mask (underneath annotations so target pops cleanly)
                ForEach(overlay.annotations.filter { $0.shape == .spotlight }) { annotation in
                    SpotlightAnnotationLayer(annotation: annotation, canvasSize: size)
                }

                // 2. Guide / Annotate Vector Primitives (circle, box, arrow)
                ForEach(overlay.annotations.filter { $0.shape != .spotlight }) { annotation in
                    VectorAnnotationLayer(annotation: annotation, canvasSize: size)
                }

                // 3. Action Kinesthetics (ripples, drag splines, scroll chevrons, keycap HUD)
                ForEach(overlay.activeEffects) { effect in
                    effectLayer(effect: effect, canvasSize: size)
                }

                // 4. Ghost Cursor Motion Trail + Aerodynamic Delta Cursor
                if overlay.ghostCursorVisible, let norm = overlay.ghostCursorNormalized {
                    let pt = denormalize(norm, in: size)
                    if cursorTrail.count >= 2 {
                        GhostCursorTrailCanvas(points: cursorTrail, tint: DesignTokens.Colors.stateAct)
                    }
                    GhostDeltaCursorView(accent: DesignTokens.Colors.stateAct, isPressed: isCursorPressed)
                        .position(x: pt.x + 11, y: pt.y + 11)
                        .animation(cursorAnimation, value: norm)
                        .transition(.opacity.combined(with: .scale(scale: 0.75)))
                }

                // 5. Pulsing Signal Amber Safety Reticle directly over high-risk target
                if let pending = orchestrator.pendingConfirmation, let norm = pending.normalizedPoint {
                    let pt = denormalize(norm, in: size)
                    PulsingSafetyReticleView()
                        .position(pt)
                        .transition(.opacity.combined(with: .scale(scale: 0.8)))
                }

                // 6. Near-Cursor Human Takeover Toast ("✋ Yielded")
                if let toastPoint = overlay.yieldedToastPoint {
                    let local = convertDisplayPoint(toastPoint, displayBounds: overlay.displayBounds, canvasSize: size)
                    let clampedX = min(max(local.x + 56, 76), max(76, size.width - 76))
                    let clampedY = min(max(local.y - 30, 44), max(44, size.height - 44))
                    YieldedToastPill()
                        .position(x: clampedX, y: clampedY)
                        .transition(.opacity.combined(with: .scale(scale: 0.88)))
                }

                // 7. Double-Escape Abort Pill
                if overlay.isAbortFlashing {
                    AbortStoppedPill()
                        .position(x: size.width / 2, y: max(80, size.height - 84))
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }

                // 8. 2px Screen-Border Telemetry Aura (and crimson Escx2 edge flash)
                if edgeGlowEnabled || overlay.isAbortFlashing {
                    TelemetryBorderAuraView(
                        lifecycleState: orchestrator.lifecycleState,
                        isAbortFlashing: overlay.isAbortFlashing
                    )
                }
            }
            .frame(width: size.width, height: size.height)
            .allowsHitTesting(false)
            .onChange(of: overlay.ghostCursorNormalized) { _, newNorm in
                guard let newNorm else {
                    cursorTrail.removeAll()
                    return
                }
                let pt = denormalize(newNorm, in: size)
                cursorTrail.append(pt)
                if cursorTrail.count > 7 {
                    cursorTrail.removeFirst(cursorTrail.count - 7)
                }
            }
            .onChange(of: overlay.ghostCursorVisible) { _, visible in
                if !visible {
                    cursorTrail.removeAll()
                }
            }
            .onChange(of: overlay.activeEffects.last?.id) { _, _ in
                if case .clickRipple = overlay.activeEffects.last?.kind {
                    isCursorPressed = true
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 140_000_000)
                        isCursorPressed = false
                    }
                }
            }
        }
        .ignoresSafeArea()
    }

    private var cursorAnimation: Animation {
        let dur = orchestrator.speedPreset.cursorGlideDuration
        if dur <= 0.01 {
            return .easeOut(duration: 0.045)
        }
        return .timingCurve(0.22, 1.0, 0.36, 1.0, duration: dur)
    }

    @ViewBuilder
    private func effectLayer(effect: OverlayEffect, canvasSize: CGSize) -> some View {
        switch effect.kind {
        case .cursorMove:
            EmptyView()

        case .clickRipple(let at, let count, let isRightClick):
            let pt = denormalize(at, in: canvasSize)
            AnimatedClickRippleView(count: count, isRightClick: isRightClick)
                .position(pt)

        case .dragVector(let from, let to):
            let p1 = denormalize(from, in: canvasSize)
            let p2 = denormalize(to, in: canvasSize)
            AnimatedDragVectorView(from: p1, to: p2)

        case .scrollPulse(let at, let direction):
            let pt = denormalize(at, in: canvasSize)
            AnimatedScrollPulseView(direction: direction)
                .position(pt)

        case .keycapHUD(let keys, let typedPreview):
            let anchor: CGPoint = {
                if let cursor = orchestrator.overlayState.ghostCursorNormalized {
                    let pt = denormalize(cursor, in: canvasSize)
                    let clampedX = min(max(pt.x, 120), max(120, canvasSize.width - 120))
                    let y = (pt.y + 52 < canvasSize.height - 60) ? pt.y + 52 : max(70, pt.y - 46)
                    return CGPoint(x: clampedX, y: y)
                }
                return CGPoint(x: canvasSize.width / 2, y: max(84, canvasSize.height - 104))
            }()
            KeycapHUDFloatingPill(keys: keys, typedPreview: typedPreview)
                .position(anchor)
                .transition(.opacity.combined(with: .scale(scale: 0.88)))

        case .yieldedToast, .abortFlash:
            EmptyView()
        }
    }

    private func denormalize(_ norm: NormalizedPoint, in size: CGSize) -> CGPoint {
        CGPoint(
            x: (CGFloat(norm.x) / 1000.0) * size.width,
            y: (CGFloat(norm.y) / 1000.0) * size.height
        )
    }

    private func convertDisplayPoint(_ displayPoint: CGPoint, displayBounds: CGRect, canvasSize: CGSize) -> CGPoint {
        let localX = displayPoint.x - displayBounds.origin.x
        let localY = displayPoint.y - displayBounds.origin.y
        guard displayBounds.width > 0, displayBounds.height > 0 else { return displayPoint }
        return CGPoint(
            x: (localX / displayBounds.width) * canvasSize.width,
            y: (localY / displayBounds.height) * canvasSize.height
        )
    }
}

// MARK: - 2px Screen-Border Telemetry Aura

private struct TelemetryBorderAuraView: View {
    let lifecycleState: AgentLifecycleState
    let isAbortFlashing: Bool

    private var auraConfig: (color: Color, opacity: Double, lineWidth: CGFloat, pulses: Bool) {
        if isAbortFlashing || lifecycleState == .aborted {
            return (DesignTokens.Colors.stateAbort, 0.95, 4.0, false)
        }
        switch lifecycleState {
        case .idle, .yielded, .error:
            return (.clear, 0.0, 2.0, false)
        case .connecting, .listening:
            return (DesignTokens.Colors.stateSee, 0.62, 2.0, false)
        case .thinking:
            return (DesignTokens.Colors.accentPrimary, 0.72, 2.0, true)
        case .acting:
            return (DesignTokens.Colors.stateAct, 0.92, 2.2, false)
        case .guiding:
            return (DesignTokens.Colors.stateAnnotate, 0.85, 2.0, false)
        case .awaitingConfirmation:
            return (DesignTokens.Colors.stateWarn, 0.92, 2.6, true)
        case .aborted:
            return (DesignTokens.Colors.stateAbort, 0.95, 4.0, false)
        }
    }

    var body: some View {
        let cfg = auraConfig
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !cfg.pulses)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let factor = cfg.pulses ? (0.62 + 0.38 * (0.5 + 0.5 * sin(t * 4.2))) : 1.0
            let effectiveOpacity = cfg.opacity * factor

            ZStack {
                RoundedRectangle(cornerRadius: DesignTokens.Geometry.auraCornerRadius, style: .continuous)
                    .inset(by: cfg.lineWidth / 2)
                    .strokeBorder(cfg.color.opacity(effectiveOpacity), lineWidth: cfg.lineWidth)

                // Soft feathered inner perimeter bloom
                RoundedRectangle(cornerRadius: DesignTokens.Geometry.auraCornerRadius, style: .continuous)
                    .inset(by: 2)
                    .strokeBorder(cfg.color.opacity(effectiveOpacity * 0.36), lineWidth: isAbortFlashing ? 12 : 6)
                    .blur(radius: isAbortFlashing ? 10 : 6)
            }
            .animation(DesignTokens.Motion.auraFade, value: lifecycleState)
            .animation(.easeOut(duration: 0.16), value: isAbortFlashing)
        }
    }
}

// MARK: - Guide / Annotate Layers

private struct SpotlightAnnotationLayer: View {
    let annotation: SpatialAnnotation
    let canvasSize: CGSize
    @State private var revealed: Bool = false

    private var cutoutRect: CGRect {
        let cx = (CGFloat(annotation.normalizedPoint.x) / 1000.0) * canvasSize.width
        let cy = (CGFloat(annotation.normalizedPoint.y) / 1000.0) * canvasSize.height
        if let end = annotation.normalizedEndPoint {
            let ex = (CGFloat(end.x) / 1000.0) * canvasSize.width
            let ey = (CGFloat(end.y) / 1000.0) * canvasSize.height
            return CGRect(x: min(cx, ex), y: min(cy, ey), width: max(48, abs(ex - cx)), height: max(48, abs(ey - cy)))
        }
        let r = max(44, (CGFloat(annotation.normalizedRadius) / 1000.0) * min(canvasSize.width, canvasSize.height) * 1.4)
        return CGRect(x: cx - r, y: cy - r * 0.72, width: r * 2, height: r * 1.44)
    }

    var body: some View {
        let rect = cutoutRect
        ZStack {
            SpotlightMaskShape(cutoutRect: rect, cornerRadius: 16)
                .fill(DesignTokens.Colors.spotlightScrim, style: FillStyle(eoFill: true))
                .opacity(revealed ? 1 : 0)

            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(DesignTokens.Colors.stateAnnotate, lineWidth: 2.2)
                .frame(width: rect.width, height: rect.height)
                .shadow(color: DesignTokens.Colors.stateAnnotate.opacity(0.65), radius: 10)
                .position(x: rect.midX, y: rect.midY)
                .scaleEffect(revealed ? 1 : 1.05)

            if let label = annotation.label, !label.isEmpty {
                AnnotationCalloutPill(text: label)
                    .position(
                        x: min(max(rect.midX, 96), max(96, canvasSize.width - 96)),
                        y: rect.minY > 56 ? rect.minY - 22 : min(canvasSize.height - 40, rect.maxY + 22)
                    )
            }
        }
        .onAppear {
            withAnimation(.easeOut(duration: 0.24)) {
                revealed = true
            }
        }
    }
}

private struct VectorAnnotationLayer: View {
    let annotation: SpatialAnnotation
    let canvasSize: CGSize
    @State private var drawProgress: CGFloat = 0

    private var startPoint: CGPoint {
        CGPoint(
            x: (CGFloat(annotation.normalizedPoint.x) / 1000.0) * canvasSize.width,
            y: (CGFloat(annotation.normalizedPoint.y) / 1000.0) * canvasSize.height
        )
    }

    private var endPoint: CGPoint? {
        guard let end = annotation.normalizedEndPoint else { return nil }
        return CGPoint(
            x: (CGFloat(end.x) / 1000.0) * canvasSize.width,
            y: (CGFloat(end.y) / 1000.0) * canvasSize.height
        )
    }

    private var radiusPoints: CGFloat {
        max(26, (CGFloat(annotation.normalizedRadius) / 1000.0) * min(canvasSize.width, canvasSize.height))
    }

    var body: some View {
        let p = startPoint
        let r = radiusPoints
        let tint = DesignTokens.Colors.stateAnnotate

        ZStack {
            switch annotation.shape {
            case .circle:
                ZStack {
                    HandDrawnCircleShape()
                        .trim(from: 0, to: drawProgress)
                        .stroke(tint.opacity(0.35), style: StrokeStyle(lineWidth: 7, lineCap: .round))
                        .blur(radius: 3)
                    HandDrawnCircleShape()
                        .trim(from: 0, to: drawProgress)
                        .stroke(tint, style: StrokeStyle(lineWidth: 2.8, lineCap: .round))
                }
                .frame(width: r * 2.15, height: r * 1.75)
                .position(p)

                if let label = annotation.label, !label.isEmpty {
                    AnnotationCalloutPill(text: label)
                        .position(
                            x: min(max(p.x, 96), max(96, canvasSize.width - 96)),
                            y: (p.y - r - 22 > 36) ? p.y - r - 22 : min(canvasSize.height - 36, p.y + r + 22)
                        )
                }

            case .box:
                let rect: CGRect = {
                    if let end = endPoint {
                        return CGRect(x: min(p.x, end.x), y: min(p.y, end.y), width: max(40, abs(end.x - p.x)), height: max(36, abs(end.y - p.y)))
                    }
                    return CGRect(x: p.x - r * 1.25, y: p.y - r * 0.85, width: r * 2.5, height: r * 1.7)
                }()

                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(tint.opacity(0.08 * Double(drawProgress)))
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)

                CornerBracketBoxShape(cornerLength: 18, radius: 10)
                    .trim(from: 0, to: drawProgress)
                    .stroke(tint, style: StrokeStyle(lineWidth: 2.8, lineCap: .round, lineJoin: .round))
                    .frame(width: rect.width, height: rect.height)
                    .shadow(color: tint.opacity(0.55), radius: 8)
                    .position(x: rect.midX, y: rect.midY)

                if let label = annotation.label, !label.isEmpty {
                    AnnotationCalloutPill(text: label)
                        .position(
                            x: min(max(rect.midX, 96), max(96, canvasSize.width - 96)),
                            y: rect.minY > 44 ? rect.minY - 22 : min(canvasSize.height - 36, rect.maxY + 22)
                        )
                }

            case .arrow:
                let target = endPoint ?? p
                let tail: CGPoint = endPoint != nil ? p : CGPoint(
                    x: p.x > canvasSize.width * 0.5 ? p.x - 110 : p.x + 110,
                    y: p.y > canvasSize.height * 0.5 ? p.y - 76 : p.y + 76
                )

                ZStack {
                    CurvedArrowShape(from: tail, to: target)
                        .trim(from: 0, to: drawProgress)
                        .stroke(tint.opacity(0.35), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                        .blur(radius: 3)
                    CurvedArrowShape(from: tail, to: target)
                        .trim(from: 0, to: drawProgress)
                        .stroke(tint, style: StrokeStyle(lineWidth: 3.0, lineCap: .round, lineJoin: .round))
                }

                if let label = annotation.label, !label.isEmpty {
                    AnnotationCalloutPill(text: label)
                        .position(
                            x: min(max(tail.x, 96), max(96, canvasSize.width - 96)),
                            y: min(max(tail.y - 20, 36), max(36, canvasSize.height - 36))
                        )
                }

            case .spotlight:
                EmptyView()
            }
        }
        .onAppear {
            withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.32)) {
                drawProgress = 1.0
            }
        }
    }
}

private struct AnnotationCalloutPill: View {
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(DesignTokens.Colors.stateAnnotate)
                .frame(width: 6.5, height: 6.5)
            Text(text)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
        }
        .padding(.horizontal, 11)
        .frame(height: 28)
        .frame(maxWidth: 200)
        .background(
            Capsule()
                .fill(Color(red: 8.0 / 255.0, green: 18.0 / 255.0, blue: 32.0 / 255.0).opacity(0.86))
        )
        .overlay(
            Capsule()
                .strokeBorder(DesignTokens.Colors.stateAnnotate.opacity(0.65), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.28), radius: 10, x: 0, y: 4)
    }
}

// MARK: - Action Effect Animations

private struct GhostCursorTrailCanvas: View {
    let points: [CGPoint]
    let tint: Color

    var body: some View {
        Canvas { ctx, _ in
            guard points.count >= 2 else { return }
            for i in 1..<points.count {
                let frac = Double(i) / Double(points.count)
                var seg = Path()
                seg.move(to: points[i - 1])
                seg.addLine(to: points[i])
                ctx.stroke(
                    seg,
                    with: .color(tint.opacity(0.32 * frac)),
                    style: StrokeStyle(lineWidth: CGFloat(1.5 + 3.0 * frac), lineCap: .round)
                )
            }
        }
    }
}

private struct AnimatedClickRippleView: View {
    let count: Int
    let isRightClick: Bool
    @State private var expanded: Bool = false

    var body: some View {
        let rings = max(1, min(count, 3))
        ZStack {
            // Core spark
            Circle()
                .fill(DesignTokens.Colors.stateAct)
                .frame(width: 8, height: 8)
                .scaleEffect(expanded ? 0.3 : 1.0)
                .opacity(expanded ? 0 : 0.9)

            ForEach(0..<rings, id: \.self) { idx in
                Circle()
                    .stroke(
                        DesignTokens.Colors.stateAct.opacity(expanded ? 0 : 0.88),
                        style: StrokeStyle(
                            lineWidth: expanded ? 1.0 : 2.6,
                            dash: isRightClick ? [5, 4] : []
                        )
                    )
                    .frame(width: expanded ? 48 : 10, height: expanded ? 48 : 10)
                    .animation(
                        .easeOut(duration: 0.38).delay(Double(idx) * 0.10),
                        value: expanded
                    )
            }

            if isRightClick {
                Image(systemName: "list.bullet.rectangle")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(4)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(DesignTokens.Colors.stateAct.opacity(0.9))
                    )
                    .offset(x: 18, y: 18)
                    .opacity(expanded ? 0 : 1)
                    .animation(.easeOut(duration: 0.44), value: expanded)
            }
        }
        .onAppear {
            expanded = true
        }
    }
}

private struct AnimatedDragVectorView: View {
    let from: CGPoint
    let to: CGPoint
    @State private var progress: CGFloat = 0

    var body: some View {
        ZStack {
            CurvedArrowShape(from: from, to: to)
                .trim(from: 0, to: progress)
                .stroke(
                    DesignTokens.Colors.stateAct,
                    style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round, dash: [7, 5])
                )
                .shadow(color: DesignTokens.Colors.stateAct.opacity(0.5), radius: 6)

            Circle()
                .fill(DesignTokens.Colors.stateAct)
                .frame(width: 9, height: 9)
                .overlay(Circle().stroke(.white, lineWidth: 1.5))
                .position(from)
        }
        .onAppear {
            withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.34)) {
                progress = 1.0
            }
        }
    }
}

private struct AnimatedScrollPulseView: View {
    let direction: ScrollDirection
    @State private var startDate = Date()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let elapsed = timeline.date.timeIntervalSince(startDate)
            let progress = min(1.0, elapsed / 0.46)
            ScrollChevronsView(direction: direction.rawValue, progress: progress)
        }
        .onAppear {
            startDate = Date()
        }
    }
}

private struct KeycapHUDFloatingPill: View {
    let keys: [String]
    let typedPreview: String?

    var body: some View {
        HStack(spacing: 6) {
            if !keys.isEmpty {
                let symbols = KeyGlyphFormatter.symbols(for: keys)
                HStack(spacing: 4) {
                    ForEach(Array(symbols.enumerated()), id: \.offset) { _, sym in
                        Text(sym)
                            .font(.system(size: 13.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .frame(minWidth: 28, minHeight: 28)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Color.white.opacity(0.14))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.28), lineWidth: 0.8)
                            )
                    }
                }
            }

            if let preview = typedPreview, !preview.isEmpty {
                let clipped = preview.count > 28 ? String(preview.prefix(27)) + "…" : preview
                HStack(spacing: 5) {
                    Image(systemName: "keyboard")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(DesignTokens.Colors.stateSee)
                    Text("\"\(clipped)\"")
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(red: 9.0 / 255.0, green: 18.0 / 255.0, blue: 32.0 / 255.0).opacity(0.86))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(DesignTokens.Colors.stateAct.opacity(0.55), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.32), radius: 14, x: 0, y: 6)
    }
}

// MARK: - Takeover & Abort Feedback Pills

private struct YieldedToastPill: View {
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(DesignTokens.Colors.stateWarn)
            Text("Yielded")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 12)
        .frame(height: 32)
        .background(
            Capsule()
                .fill(Color(red: 14.0 / 255.0, green: 20.0 / 255.0, blue: 32.0 / 255.0).opacity(0.88))
        )
        .overlay(
            Capsule()
                .strokeBorder(DesignTokens.Colors.stateWarn.opacity(0.75), lineWidth: 1.2)
        )
        .shadow(color: DesignTokens.Colors.stateWarn.opacity(0.32), radius: 12, x: 0, y: 4)
    }
}

private struct AbortStoppedPill: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "stop.circle.fill")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(DesignTokens.Colors.stateAbort)
            Text("Stopped")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(.white)
            HStack(spacing: 3) {
                KeycapChip("Esc", accent: .white, compact: true)
                KeycapChip("Esc", accent: .white, compact: true)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 36)
        .background(
            Capsule()
                .fill(Color(red: 28.0 / 255.0, green: 10.0 / 255.0, blue: 14.0 / 255.0).opacity(0.90))
        )
        .overlay(
            Capsule()
                .strokeBorder(DesignTokens.Colors.stateAbort.opacity(0.8), lineWidth: 1.2)
        )
        .shadow(color: DesignTokens.Colors.stateAbort.opacity(0.4), radius: 14, x: 0, y: 4)
    }
}
