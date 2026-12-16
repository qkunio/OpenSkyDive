import CoreGraphics
import OpenSkyDiveCore
import SwiftUI

// MARK: - Full-Screen OpenAI Skydive Spatial Overlay Canvas (ZERO Neon Edge Border!)

/// Transparent full-screen spatial overlay canvas rendering all Skydive visual primitives:
/// - Floating frosted-glass streaming text cards (true Liquid Glass / custom voice colors / resize marquee / trailing `●` / hover `×`)
/// - Vector pointer arrows & curved leader lines
/// - Circle, rounded box, and spotlight highlights
/// - Frosted-glass visual checklists with animated hand-drawn green checkmarks (`✓`)
/// - Freehand vector sketches with live circular drawing-tip dot
/// - AR floating badge labels
/// - Dedicated Skydive virtual dart pointer (`SkydiveVirtualCursorView`) + crisp blue click rings (`SkydiveClickRingView`)
/// - Transient drag vectors, scroll indicators, keycap HUD chips, near-cursor yield toast, and abort toast
///
/// NOTE: Real OpenAI Skydive has ZERO full-screen colored neon edge border.
/// When `renderInteractiveCardsInline` is `false` (used by the live click-through `SpatialOverlayPanel`),
/// `InteractiveOverlayCardCoordinator` renders the exact same `SkydiveTextCardView` & `SkydiveChecklistCardView`
/// inside gently draggable, hover-interactive per-card panels without blocking desktop clicks elsewhere.
public struct SpatialOverlayView: View {
    public let orchestrator: OpenSkyDiveOrchestrator
    public let renderInteractiveCardsInline: Bool
    public let onDismissOverlay: ((UUID) -> Void)?

    @State private var virtualCursorClickToken: Int = 0

    public init(
        orchestrator: OpenSkyDiveOrchestrator,
        renderInteractiveCardsInline: Bool = true,
        onDismissOverlay: ((UUID) -> Void)? = nil
    ) {
        self.orchestrator = orchestrator
        self.renderInteractiveCardsInline = renderInteractiveCardsInline
        self.onDismissOverlay = onDismissOverlay
    }

    private var latestClickEffectID: UUID? {
        orchestrator.overlayState.activeEffects.last {
            if case .clickRipple = $0.kind { return true }
            return false
        }?.id
    }

    private var latestKeycapEffect: (id: UUID, keys: [String], preview: String?)? {
        for effect in orchestrator.overlayState.activeEffects.reversed() {
            if case .keycapHUD(let keys, let preview) = effect.kind {
                return (effect.id, keys, preview)
            }
        }
        return nil
    }

    public var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let overlay = orchestrator.overlayState
            let shouldRenderVirtualCursor = overlay.ghostCursorVisible
                && (orchestrator.pointerStyle == .skydiveVirtual || latestClickEffectID != nil)

            ZStack {
                // 1. Spotlight ROI cutouts (underneath all foreground annotations)
                ForEach(overlay.highlights.filter { $0.style == .spotlight }) { highlight in
                    SkydiveSpotlightLayer(highlight: highlight, canvasSize: size)
                }
                ForEach(overlay.annotations.filter { $0.shape == .spotlight }) { annotation in
                    LegacySpotlightLayer(annotation: annotation, canvasSize: size)
                }

                // 2. Circle & Box Highlights
                ForEach(overlay.highlights.filter { $0.style != .spotlight }) { highlight in
                    SkydiveHighlightLayer(highlight: highlight, canvasSize: size)
                }

                // 3. Vector Pointer Arrows & Curved Leader Lines
                ForEach(overlay.arrows) { arrow in
                    SkydiveArrowLayer(arrow: arrow, canvasSize: size)
                }

                // 4. Freehand Vector Sketches with live drawing-tip dot
                ForEach(overlay.sketches) { sketch in
                    SkydiveSketchLayer(sketch: sketch, canvasSize: size)
                }

                // 5. Legacy SpatialAnnotations (circle / box / arrow fallback)
                ForEach(overlay.annotations.filter { $0.shape != .spotlight }) { annotation in
                    LegacyVectorAnnotationLayer(annotation: annotation, canvasSize: size)
                }

                // 6. Floating Frosted-Glass Text Cards & Checklists (inline for previews/snapshots; hosted in interactive panels live)
                if renderInteractiveCardsInline {
                    ForEach(overlay.textCards) { card in
                        let pt = clampedCardCenter(
                            normalized: card.normalizedOrigin,
                            estimatedWidth: cardWidthPoints(card, canvasWidth: size.width),
                            canvasSize: size
                        )
                        SkydiveTextCardView(
                            card: card,
                            maxWidth: cardWidthPoints(card, canvasWidth: size.width),
                            alwaysShowCloseOnHover: true,
                            onDismiss: { onDismissOverlay?(card.id) }
                        )
                        .position(pt)
                        .transition(.opacity.combined(with: .scale(scale: 0.94)))
                    }

                    ForEach(overlay.checklists) { checklist in
                        let pt = clampedCardCenter(
                            normalized: checklist.normalizedOrigin,
                            estimatedWidth: 276,
                            canvasSize: size
                        )
                        SkydiveChecklistCardView(
                            checklist: checklist,
                            alwaysShowCloseOnHover: true,
                            onDismiss: { onDismissOverlay?(checklist.id) }
                        )
                        .position(pt)
                        .transition(.opacity.combined(with: .scale(scale: 0.94)))
                    }
                }

                // 7. AR Floating Badge Labels
                ForEach(overlay.badgeLabels) { badge in
                    let pt = denormalize(badge.normalizedOrigin, in: size)
                    SkydiveBadgeLabelView(badge: badge)
                        .position(
                            x: min(max(pt.x, 60), max(60, size.width - 60)),
                            y: min(max(pt.y, 40), max(40, size.height - 40))
                        )
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }

                // 8. Transient Desktop Action Feedback (Click Rings, Drag Vectors, Scroll Pulses)
                ForEach(overlay.activeEffects) { effect in
                    switch effect.kind {
                    case .clickRipple(let at, let count, let isRightClick):
                        if orchestrator.pointerStyle == .skydiveVirtual || orchestrator.actionSpeed == .deliberate {
                            let pt = denormalize(at, in: size)
                            let tint = isRightClick ? DesignTokens.Colors.stateWarn : DesignTokens.Colors.clickRing
                            SkydiveClickRingView(maxDiameter: count > 1 ? 42 : 34, tint: tint)
                                .position(pt)
                        }

                    case .dragVector(let from, let to):
                        DragVectorOverlayLayer(
                            from: denormalize(from, in: size),
                            to: denormalize(to, in: size)
                        )

                    case .scrollPulse(let at, let direction):
                        ScrollPulseBadge(direction: direction)
                            .position(denormalize(at, in: size))
                            .transition(.opacity.combined(with: .scale(scale: 0.85)))

                    case .cursorMove, .keycapHUD, .yieldedToast, .abortFlash:
                        EmptyView()
                    }
                }

                // 9. Dedicated Skydive Virtual Pointer Dart (`ghostCursorNormalized` + `ghostCursorVisible`)
                if shouldRenderVirtualCursor, let ghostPt = overlay.ghostCursorNormalized {
                    let screenPt = denormalize(ghostPt, in: size)
                    SkydiveVirtualCursorView(
                        size: CGSize(width: 20, height: 22),
                        clickToken: virtualCursorClickToken,
                        alignTipToPosition: true
                    )
                    .position(screenPt)
                    .animation(.spring(response: 0.16, dampingFraction: 0.86), value: ghostPt)
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
                }

                // 10. Keycap HUD pill when agent sends hotkeys or text actions
                if let keycap = latestKeycapEffect, (!keycap.keys.isEmpty || !(keycap.preview ?? "").isEmpty) {
                    KeycapHUDToastPill(keys: keycap.keys, typedPreview: keycap.preview)
                        .id(keycap.id)
                        .position(x: size.width / 2, y: max(84, size.height - 92))
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }

                // 11. Near-cursor Yield Toast (`You have control`)
                if let toastPoint = overlay.yieldedToastPoint {
                    let local = convertDisplayPoint(toastPoint, displayBounds: overlay.displayBounds, canvasSize: size)
                    let clampedX = min(max(local.x + 64, 96), max(96, size.width - 96))
                    let clampedY = min(max(local.y - 32, 46), max(46, size.height - 46))
                    SkydiveYieldedToastPill()
                        .position(x: clampedX, y: clampedY)
                        .transition(.opacity.combined(with: .scale(scale: 0.90)))
                }

                // 12. Brief non-intrusive Stopped pill on Esc×2 abort (`Stopped`)
                if overlay.isAbortFlashing {
                    SkydiveAbortToastPill()
                        .position(x: size.width / 2, y: max(84, size.height - 84))
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                }
            }
            .frame(width: size.width, height: size.height)
            .allowsHitTesting(renderInteractiveCardsInline)
        }
        .onChange(of: latestClickEffectID) { _, newID in
            if newID != nil {
                virtualCursorClickToken &+= 1
            }
        }
        .ignoresSafeArea()
    }

    private func denormalize(_ norm: NormalizedPoint, in size: CGSize) -> CGPoint {
        CGPoint(
            x: (CGFloat(norm.x) / 1000.0) * size.width,
            y: (CGFloat(norm.y) / 1000.0) * size.height
        )
    }

    private func cardWidthPoints(_ card: OverlayTextCard, canvasWidth: CGFloat) -> CGFloat {
        if let normW = card.normalizedWidth {
            return max(180, min((CGFloat(normW) / 1000.0) * canvasWidth, 540))
        }
        return 300
    }

    private func clampedCardCenter(normalized: NormalizedPoint, estimatedWidth: CGFloat, canvasSize: CGSize) -> CGPoint {
        let raw = denormalize(normalized, in: canvasSize)
        let halfW = estimatedWidth / 2 + 16
        let x = min(max(raw.x, halfW), max(halfW, canvasSize.width - halfW))
        var y = min(max(raw.y, 88), max(88, canvasSize.height - 88))

        // Mirror InteractiveOverlayCardPanel's top-center HUD exclusion zone (menu bar ~30pt + 116pt HUD band + 18pt gap)
        let estimatedHalfHeight: CGFloat = 56
        let exclusionHalfW: CGFloat = 520 * 0.5
        let exclusionMinX = canvasSize.width * 0.5 - exclusionHalfW
        let exclusionMaxX = canvasSize.width * 0.5 + exclusionHalfW
        let cardMinX = x - estimatedWidth * 0.5
        let cardMaxX = x + estimatedWidth * 0.5
        let hudBandBottomY: CGFloat = 30 + 116
        if (y - estimatedHalfHeight) < hudBandBottomY && cardMaxX > exclusionMinX && cardMinX < exclusionMaxX {
            let clearedCenterY = hudBandBottomY + 18 + estimatedHalfHeight
            y = min(max(y, clearedCenterY), max(88, canvasSize.height - 88))
        }

        return CGPoint(x: x, y: y)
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

// MARK: - Signature Skydive Frosted Glass Floating Streaming Text Card (`glass annotations`)

public struct SkydiveTextCardView: View {
    public let card: OverlayTextCard
    public let maxWidth: CGFloat
    public let alwaysShowCloseOnHover: Bool
    public let onDismiss: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered: Bool = false

    public init(
        card: OverlayTextCard,
        maxWidth: CGFloat = 300,
        alwaysShowCloseOnHover: Bool = true,
        onDismiss: (() -> Void)? = nil
    ) {
        self.card = card
        self.maxWidth = maxWidth
        self.alwaysShowCloseOnHover = alwaysShowCloseOnHover
        self.onDismiss = onDismiss
    }

    private var isSystemAdaptiveNeutral: Bool {
        card.usesSystemAdaptiveGlass
    }

    private var isCustomColor: Bool {
        if isSystemAdaptiveNeutral { return false }
        return !OverlayColorResolver.rgba(from: card.backgroundColorHex).isNeutralAchromatic
    }

    private var preferDarkGlass: Bool {
        if isSystemAdaptiveNeutral {
            return colorScheme == .dark
        }
        return !OverlayColorResolver.rgba(from: card.backgroundColorHex).isLight
    }

    private var baseFillColor: Color {
        if isSystemAdaptiveNeutral {
            return colorScheme == .dark
                ? Color(red: 26.0 / 255.0, green: 28.0 / 255.0, blue: 34.0 / 255.0)
                : Color.white
        }
        let rgba = OverlayColorResolver.rgba(from: card.backgroundColorHex)
        return Color(red: rgba.red, green: rgba.green, blue: rgba.blue)
    }

    private var inkColor: Color {
        let rgba = OverlayColorResolver.rgba(from: card.textColorHex)
        if isSystemAdaptiveNeutral && rgba.isNeutralAchromatic {
            return colorScheme == .dark
                ? Color(red: 244.0 / 255.0, green: 245.0 / 255.0, blue: 248.0 / 255.0)
                : Color(red: 17.0 / 255.0, green: 19.0 / 255.0, blue: 24.0 / 255.0)
        }
        return Color(red: rgba.red, green: rgba.green, blue: rgba.blue)
    }

    private var borderColor: Color {
        if isSystemAdaptiveNeutral {
            return colorScheme == .dark
                ? Color.white.opacity(0.18)
                : Color.white.opacity(0.68)
        }
        let bg = OverlayColorResolver.rgba(from: card.backgroundColorHex)
        if isCustomColor {
            return bg.isLight ? Color.black.opacity(0.10) : Color.white.opacity(0.22)
        }
        return bg.isLight ? Color.white.opacity(0.68) : Color.white.opacity(0.18)
    }

    public var body: some View {
        let fontSize = CGFloat(card.fontSize)
        ZStack(alignment: .topLeading) {
            // Card body with true frosted translucent glass backdrop (`glassCardSurface`) + inline streaming dot `●`
            BoundedWrappingLayout(minWidth: 120, maxWidth: maxWidth, alignment: .leading) {
                cardTextContent(fontSize: fontSize)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
            }
            .glassCardSurface(
                cornerRadius: DesignTokens.Geometry.cardCornerRadius,
                fillColor: baseFillColor,
                borderColor: borderColor,
                isCustomColor: isCustomColor,
                preferDarkGlass: preferDarkGlass
            )
            .overlay {
                if card.didResize {
                    DashedResizeMarqueeOverlay(cornerRadius: DesignTokens.Geometry.cardCornerRadius)
                        .transition(.opacity)
                }
            }
            .shadow(color: Color.black.opacity(0.06), radius: 2, x: 0, y: 1)
            .shadow(color: DesignTokens.Colors.cardShadow, radius: 18, x: 0, y: 8)
            .animation(DesignTokens.Motion.springSnappy, value: card.backgroundColorHex)
            .animation(DesignTokens.Motion.springSnappy, value: card.usesSystemAdaptiveGlass)
            .animation(DesignTokens.Motion.springSnappy, value: card.fontSize)
            .animation(.easeOut(duration: 0.22), value: card.didResize)

            // Signature hover upper-left circular `×` dismiss button (exact OpenAI Skydive Help Center spec!)
            if let onDismiss, alwaysShowCloseOnHover {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color.white)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color(red: 0.12, green: 0.13, blue: 0.16).opacity(0.88)))
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.28), lineWidth: 1))
                        .shadow(color: Color.black.opacity(0.25), radius: 5, x: 0, y: 2)
                }
                .buttonStyle(.plain)
                .offset(x: -8, y: -8)
                .opacity(isHovered ? 1.0 : 0.0)
                .scaleEffect(isHovered ? 1.0 : 0.85)
                .allowsHitTesting(isHovered)
                .animation(.easeOut(duration: 0.14), value: isHovered)
                .help(L10n.t("关闭卡片", "Dismiss card"))
            }
        }
        .onHover { isHovered = $0 }
    }

    @ViewBuilder
    private func cardTextContent(fontSize: CGFloat) -> some View {
        let bodyFont = Font.system(size: fontSize, weight: .medium)
        if card.isStreaming {
            // Inline solid circular streaming dot `●` right after the last streamed character!
            (Text(card.text).font(bodyFont).foregroundStyle(inkColor)
                + Text(" ")
                + Text("●").font(.system(size: max(10, fontSize * 0.72), weight: .black)).foregroundStyle(inkColor))
                .lineSpacing(3.5)
                .multilineTextAlignment(.leading)
        } else {
            Text(card.text)
                .font(bodyFont)
                .foregroundStyle(inkColor)
                .lineSpacing(3.5)
                .multilineTextAlignment(.leading)
        }
    }
}

// MARK: - Signature Skydive Frosted Glass Visual Checklist Card (Animated Hand-Drawn Green Checkmarks ✓)

public struct SkydiveChecklistCardView: View {
    public static let minCardWidth: CGFloat = 220
    public static let maxCardWidth: CGFloat = 320

    public let checklist: OverlayChecklist
    public let alwaysShowCloseOnHover: Bool
    public let onDismiss: (() -> Void)?

    @State private var isHovered: Bool = false

    public init(
        checklist: OverlayChecklist,
        alwaysShowCloseOnHover: Bool = true,
        onDismiss: (() -> Void)? = nil
    ) {
        self.checklist = checklist
        self.alwaysShowCloseOnHover = alwaysShowCloseOnHover
        self.onDismiss = onDismiss
    }

    public var body: some View {
        ZStack(alignment: .topLeading) {
            BoundedWrappingLayout(
                minWidth: Self.minCardWidth,
                maxWidth: Self.maxCardWidth,
                alignment: .leading
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    if !checklist.title.isEmpty {
                        Text(checklist.title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(DesignTokens.Colors.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(checklist.items) { item in
                            ChecklistRowItemView(item: item)
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 15)
            }
            .glassCardSurface(
                cornerRadius: DesignTokens.Geometry.cardCornerRadius,
                fillColor: DesignTokens.Colors.glassCardTint,
                borderColor: DesignTokens.Colors.glassCardRim,
                isCustomColor: false
            )
            .shadow(color: Color.black.opacity(0.06), radius: 2, x: 0, y: 1)
            .shadow(color: DesignTokens.Colors.cardShadow, radius: 18, x: 0, y: 8)

            if let onDismiss, alwaysShowCloseOnHover {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color.white)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color(red: 0.12, green: 0.13, blue: 0.16).opacity(0.88)))
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.28), lineWidth: 1))
                        .shadow(color: Color.black.opacity(0.25), radius: 5, x: 0, y: 2)
                }
                .buttonStyle(.plain)
                .offset(x: -8, y: -8)
                .opacity(isHovered ? 1.0 : 0.0)
                .scaleEffect(isHovered ? 1.0 : 0.85)
                .allowsHitTesting(isHovered)
                .animation(.easeOut(duration: 0.14), value: isHovered)
                .help(L10n.t("关闭清单", "Dismiss checklist"))
            }
        }
        .onHover { isHovered = $0 }
    }
}

private struct ChecklistRowItemView: View {
    let item: OverlayChecklistItem
    @State private var checkProgress: CGFloat = 0

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                Circle()
                    .strokeBorder(
                        item.isChecked
                            ? DesignTokens.Colors.stateGreenCheck.opacity(0.40)
                            : DesignTokens.Colors.textPrimary.opacity(0.22),
                        lineWidth: 1.5
                    )
                    .background(
                        Circle().fill(item.isChecked ? DesignTokens.Colors.stateGreenCheck.opacity(0.14) : Color.clear)
                    )
                    .frame(width: 20, height: 20)

                if item.isChecked {
                    HandDrawnCheckmarkShape()
                        .trim(from: 0, to: checkProgress)
                        .stroke(
                            DesignTokens.Colors.stateGreenCheck,
                            style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round)
                        )
                        .frame(width: 13, height: 13)
                } else {
                    Text("\(item.index + 1)")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
            }
            .padding(.top, 1)

            Text(item.text)
                .font(.system(size: 14, weight: item.isChecked ? .medium : .regular))
                .foregroundStyle(
                    item.isChecked
                        ? DesignTokens.Colors.textSecondary
                        : DesignTokens.Colors.textPrimary
                )
                .strikethrough(item.isChecked, color: DesignTokens.Colors.stateGreenCheck.opacity(0.55))
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear {
            if item.isChecked {
                checkProgress = 1.0
            }
        }
        .onChange(of: item.isChecked) { _, checked in
            if checked {
                checkProgress = 0
                withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.36)) {
                    checkProgress = 1.0
                }
            } else {
                checkProgress = 0
            }
        }
    }
}

/// Measures a single child within `[minWidth, maxWidth]` so multi-line text wraps cleanly before
/// height measurement even when parents (such as `NSHostingView.fittingSize`) propose `width: nil`,
/// while hugging shorter single-line content instead of greedily stretching to `maxWidth`.
private struct BoundedWrappingLayout: Layout {
    let minWidth: CGFloat
    let maxWidth: CGFloat
    let alignment: Alignment

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let upperWidth: CGFloat
        if let proposedW = proposal.width, proposedW.isFinite {
            upperWidth = max(minWidth, min(proposedW, maxWidth))
        } else {
            upperWidth = maxWidth
        }
        let childSize = subview.sizeThatFits(ProposedViewSize(width: upperWidth, height: nil))
        let resolvedWidth = min(max(childSize.width, minWidth), upperWidth)
        return CGSize(width: resolvedWidth, height: childSize.height)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        guard let subview = subviews.first else { return }
        let anchor = UnitPoint(
            x: alignment.horizontal == .leading ? 0 : (alignment.horizontal == .trailing ? 1 : 0.5),
            y: alignment.vertical == .top ? 0 : (alignment.vertical == .bottom ? 1 : 0.5)
        )
        let origin = CGPoint(
            x: bounds.minX + bounds.width * anchor.x,
            y: bounds.minY + bounds.height * anchor.y
        )
        subview.place(
            at: origin,
            anchor: anchor,
            proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
        )
    }
}

// MARK: - Transient Desktop Action Overlays (Drag Vector, Scroll Pulse, Keycap HUD)

private struct DragVectorOverlayLayer: View {
    let from: CGPoint
    let to: CGPoint
    @State private var progress: CGFloat = 0

    var body: some View {
        ZStack {
            SkydivePointerArrowShape(from: from, to: to, curved: false)
                .trim(from: 0, to: progress)
                .stroke(
                    DesignTokens.Colors.clickRing.opacity(0.85),
                    style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round, dash: [6, 5])
                )
                .shadow(color: DesignTokens.Colors.clickRing.opacity(0.35), radius: 6)

            Circle()
                .fill(DesignTokens.Colors.clickRing)
                .frame(width: 8, height: 8)
                .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                .position(from)
        }
        .onAppear {
            withAnimation(.easeOut(duration: 0.28)) {
                progress = 1.0
            }
        }
        .allowsHitTesting(false)
    }
}

private struct ScrollPulseBadge: View {
    let direction: ScrollDirection

    private var arrowSymbol: String {
        switch direction {
        case .up: return "chevron.up"
        case .down: return "chevron.down"
        case .left: return "chevron.left"
        case .right: return "chevron.right"
        }
    }

    var body: some View {
        Image(systemName: arrowSymbol)
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(Color.white)
            .frame(width: 28, height: 28)
            .background(Circle().fill(DesignTokens.Colors.safetyPopoverBg.opacity(0.84)))
            .overlay(Circle().strokeBorder(DesignTokens.Colors.clickRing.opacity(0.55), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.25), radius: 8, x: 0, y: 3)
            .allowsHitTesting(false)
    }
}

private struct KeycapHUDToastPill: View {
    let keys: [String]
    let typedPreview: String?

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(KeyGlyphFormatter.symbols(for: keys).enumerated()), id: \.offset) { _, sym in
                KeycapChip(sym, accent: .white, compact: true)
            }
            if let preview = typedPreview?.trimmingCharacters(in: .whitespacesAndNewlines), !preview.isEmpty {
                Text(preview.count > 28 ? String(preview.prefix(27)) + "…" : preview)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.92))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 32)
        .background(Capsule().fill(DesignTokens.Colors.safetyPopoverBg.opacity(0.90)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.30), radius: 12, x: 0, y: 4)
        .allowsHitTesting(false)
    }
}

// MARK: - Pointer Arrows, Highlights, Sketches & AR Badges

private struct SkydiveArrowLayer: View {
    let arrow: OverlayArrow
    let canvasSize: CGSize
    @State private var drawProgress: CGFloat = 0

    private var strokeColor: Color {
        let rgba = OverlayColorResolver.rgba(from: arrow.colorHex)
        return Color(red: rgba.red, green: rgba.green, blue: rgba.blue)
    }

    var body: some View {
        let fromPt = CGPoint(
            x: (CGFloat(arrow.from.x) / 1000.0) * canvasSize.width,
            y: (CGFloat(arrow.from.y) / 1000.0) * canvasSize.height
        )
        let toPt = CGPoint(
            x: (CGFloat(arrow.to.x) / 1000.0) * canvasSize.width,
            y: (CGFloat(arrow.to.y) / 1000.0) * canvasSize.height
        )

        ZStack {
            // Subtle dark outline halo so bright white/green arrows read effortlessly on light AND dark apps
            SkydivePointerArrowShape(from: fromPt, to: toPt, curved: arrow.curved)
                .trim(from: 0, to: drawProgress)
                .stroke(
                    Color.black.opacity(0.24),
                    style: StrokeStyle(lineWidth: 6.5, lineCap: .round, lineJoin: .round)
                )
                .blur(radius: 2)

            SkydivePointerArrowShape(from: fromPt, to: toPt, curved: arrow.curved)
                .trim(from: 0, to: drawProgress)
                .stroke(
                    strokeColor,
                    style: StrokeStyle(lineWidth: 3.4, lineCap: .round, lineJoin: .round)
                )
        }
        .animation(DesignTokens.Motion.springSnappy, value: arrow.colorHex)
        .onAppear {
            withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.30)) {
                drawProgress = 1.0
            }
        }
    }
}

private struct SkydiveHighlightLayer: View {
    let highlight: OverlayHighlight
    let canvasSize: CGSize
    @State private var drawProgress: CGFloat = 0

    private var strokeColor: Color {
        let rgba = OverlayColorResolver.rgba(from: highlight.colorHex)
        return Color(red: rgba.red, green: rgba.green, blue: rgba.blue)
    }

    private var centerPt: CGPoint {
        CGPoint(
            x: (CGFloat(highlight.center.x) / 1000.0) * canvasSize.width,
            y: (CGFloat(highlight.center.y) / 1000.0) * canvasSize.height
        )
    }

    var body: some View {
        let c = centerPt
        let r = max(24, (CGFloat(highlight.normalizedRadius) / 1000.0) * min(canvasSize.width, canvasSize.height))
        let w = highlight.normalizedWidth.map { max(40, (CGFloat($0) / 1000.0) * canvasSize.width) } ?? (r * 2.3)
        let h = highlight.normalizedHeight.map { max(32, (CGFloat($0) / 1000.0) * canvasSize.height) } ?? (r * 1.65)

        ZStack {
            switch highlight.style {
            case .circle:
                ZStack {
                    HandDrawnCircleShape()
                        .trim(from: 0, to: drawProgress)
                        .stroke(strokeColor.opacity(0.32), style: StrokeStyle(lineWidth: 7, lineCap: .round))
                        .blur(radius: 3)
                    HandDrawnCircleShape()
                        .trim(from: 0, to: drawProgress)
                        .stroke(strokeColor, style: StrokeStyle(lineWidth: 3.0, lineCap: .round))
                }
                .frame(width: r * 2.15, height: r * 1.75)
                .position(c)

            case .box:
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(strokeColor.opacity(0.08 * Double(drawProgress)))
                    .frame(width: w, height: h)
                    .position(c)

                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .trim(from: 0, to: drawProgress)
                    .stroke(strokeColor, style: StrokeStyle(lineWidth: 2.8, lineCap: .round, lineJoin: .round))
                    .frame(width: w, height: h)
                    .shadow(color: strokeColor.opacity(0.45), radius: 8)
                    .position(c)

            case .spotlight:
                EmptyView()
            }

            if let label = highlight.label, !label.isEmpty {
                CompactCalloutPill(text: label, accent: strokeColor)
                    .position(
                        x: min(max(c.x, 96), max(96, canvasSize.width - 96)),
                        y: (c.y - max(r, h / 2) - 24 > 38)
                            ? c.y - max(r, h / 2) - 24
                            : min(canvasSize.height - 38, c.y + max(r, h / 2) + 24)
                    )
            }
        }
        .onAppear {
            withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.32)) {
                drawProgress = 1.0
            }
        }
    }
}

private struct SkydiveSpotlightLayer: View {
    let highlight: OverlayHighlight
    let canvasSize: CGSize
    @State private var revealed: Bool = false

    private var strokeColor: Color {
        let rgba = OverlayColorResolver.rgba(from: highlight.colorHex)
        return Color(red: rgba.red, green: rgba.green, blue: rgba.blue)
    }

    private var cutoutRect: CGRect {
        let cx = (CGFloat(highlight.center.x) / 1000.0) * canvasSize.width
        let cy = (CGFloat(highlight.center.y) / 1000.0) * canvasSize.height
        let r = max(44, (CGFloat(highlight.normalizedRadius) / 1000.0) * min(canvasSize.width, canvasSize.height) * 1.4)
        let w = highlight.normalizedWidth.map { max(48, (CGFloat($0) / 1000.0) * canvasSize.width) } ?? (r * 2.0)
        let h = highlight.normalizedHeight.map { max(48, (CGFloat($0) / 1000.0) * canvasSize.height) } ?? (r * 1.44)
        return CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h)
    }

    var body: some View {
        let rect = cutoutRect
        ZStack {
            SpotlightMaskShape(cutoutRect: rect, cornerRadius: 16)
                .fill(DesignTokens.Colors.spotlightScrim, style: FillStyle(eoFill: true))
                .opacity(revealed ? 1 : 0)

            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(strokeColor, lineWidth: 2.4)
                .frame(width: rect.width, height: rect.height)
                .shadow(color: strokeColor.opacity(0.55), radius: 10)
                .position(x: rect.midX, y: rect.midY)
                .scaleEffect(revealed ? 1 : 1.04)

            if let label = highlight.label, !label.isEmpty {
                CompactCalloutPill(text: label, accent: strokeColor)
                    .position(
                        x: min(max(rect.midX, 96), max(96, canvasSize.width - 96)),
                        y: rect.minY > 56 ? rect.minY - 24 : min(canvasSize.height - 40, rect.maxY + 24)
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

private struct SkydiveSketchLayer: View {
    let sketch: OverlaySketch
    let canvasSize: CGSize
    @State private var drawProgress: CGFloat = 0

    private var strokeColor: Color {
        let rgba = OverlayColorResolver.rgba(from: sketch.colorHex)
        return Color(red: rgba.red, green: rgba.green, blue: rgba.blue)
    }

    private var pixelStrokes: [[CGPoint]] {
        sketch.paths.map { stroke in
            stroke.map { pt in
                CGPoint(
                    x: (CGFloat(pt.x) / 1000.0) * canvasSize.width,
                    y: (CGFloat(pt.y) / 1000.0) * canvasSize.height
                )
            }
        }
    }

    private var tipPoint: CGPoint? {
        pixelStrokes.last?.last
    }

    private var strokesBounds: CGRect? {
        let allPoints = pixelStrokes.flatMap { $0 }
        guard let first = allPoints.first else { return nil }
        var minX = first.x
        var maxX = first.x
        var minY = first.y
        var maxY = first.y
        for pt in allPoints {
            minX = min(minX, pt.x)
            maxX = max(maxX, pt.x)
            minY = min(minY, pt.y)
            maxY = max(maxY, pt.y)
        }
        return CGRect(x: minX, y: minY, width: max(1, maxX - minX), height: max(1, maxY - minY))
    }

    var body: some View {
        let strokes = pixelStrokes
        let originPt = CGPoint(
            x: (CGFloat(sketch.normalizedOrigin.x) / 1000.0) * canvasSize.width,
            y: (CGFloat(sketch.normalizedOrigin.y) / 1000.0) * canvasSize.height
        )
        let bounds = strokesBounds
        let captionAnchor: CGPoint = {
            if let bounds {
                let cx = min(max(bounds.midX, 96), max(96, canvasSize.width - 96))
                let belowY = bounds.maxY + 24
                let chosenY = (belowY <= canvasSize.height - 32)
                    ? belowY
                    : max(36, bounds.minY - 24)
                return CGPoint(x: cx, y: chosenY)
            }
            return CGPoint(
                x: min(max(originPt.x, 96), max(96, canvasSize.width - 96)),
                y: min(max(originPt.y + 28, 36), max(36, canvasSize.height - 36))
            )
        }()

        ZStack {
            // Subtle shadow stroke so white/colored freehand drawings pop over any window
            FreehandSketchShape(strokes: strokes)
                .trim(from: 0, to: drawProgress)
                .stroke(
                    Color.black.opacity(0.22),
                    style: StrokeStyle(lineWidth: 6.0, lineCap: .round, lineJoin: .round)
                )
                .blur(radius: 2)

            FreehandSketchShape(strokes: strokes)
                .trim(from: 0, to: drawProgress)
                .stroke(
                    strokeColor,
                    style: StrokeStyle(lineWidth: 3.0, lineCap: .round, lineJoin: .round)
                )

            // Live circular drawing-tip dot
            if let tip = tipPoint, sketch.isDrawing || drawProgress < 0.99 {
                Circle()
                    .fill(strokeColor)
                    .frame(width: 11, height: 11)
                    .overlay(Circle().stroke(Color.black.opacity(0.28), lineWidth: 1.5))
                    .shadow(color: Color.black.opacity(0.30), radius: 4)
                    .position(tip)
            }

            if let label = sketch.label, !label.isEmpty {
                CompactCalloutPill(text: label, accent: strokeColor)
                    .position(captionAnchor)
            }
        }
        .onAppear {
            withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.65)) {
                drawProgress = 1.0
            }
        }
    }
}

private struct SkydiveBadgeLabelView: View {
    let badge: OverlayBadgeLabel

    private var bgColor: Color {
        let rgba = OverlayColorResolver.rgba(from: badge.colorHex)
        return Color(red: rgba.red, green: rgba.green, blue: rgba.blue).opacity(0.90)
    }

    private var textColor: Color {
        OverlayColorResolver.rgba(from: badge.colorHex).isLight ? Color(red: 0.08, green: 0.10, blue: 0.14) : Color.white
    }

    var body: some View {
        Text(badge.text)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(textColor)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 13)
            .padding(.vertical, 7)
            .background(Capsule().fill(bgColor))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
            .shadow(color: Color.black.opacity(0.24), radius: 10, x: 0, y: 4)
    }
}

/// Fixed compact callout pill (`.fixedSize(horizontal: true, vertical: false)` so short text NEVER stretches).
private struct CompactCalloutPill: View {
    let text: String
    let accent: Color

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(accent)
                .frame(width: 6.5, height: 6.5)
            Text(text)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
        }
        .padding(.horizontal, 11)
        .frame(height: 27)
        .fixedSize(horizontal: true, vertical: false)
        .background(
            Capsule()
                .fill(Color(red: 0.10, green: 0.11, blue: 0.13).opacity(0.90))
        )
        .overlay(
            Capsule()
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.26), radius: 10, x: 0, y: 4)
    }
}

// MARK: - Legacy SpatialAnnotation Fallback Layers

private struct LegacySpotlightLayer: View {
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
                .stroke(DesignTokens.Colors.stateSee, lineWidth: 2.2)
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)

            if let label = annotation.label, !label.isEmpty {
                CompactCalloutPill(text: label, accent: DesignTokens.Colors.stateSee)
                    .position(
                        x: min(max(rect.midX, 96), max(96, canvasSize.width - 96)),
                        y: rect.minY > 56 ? rect.minY - 22 : min(canvasSize.height - 40, rect.maxY + 22)
                    )
            }
        }
        .onAppear {
            withAnimation(.easeOut(duration: 0.24)) { revealed = true }
        }
    }
}

private struct LegacyVectorAnnotationLayer: View {
    let annotation: SpatialAnnotation
    let canvasSize: CGSize
    @State private var drawProgress: CGFloat = 0

    var body: some View {
        let p = CGPoint(
            x: (CGFloat(annotation.normalizedPoint.x) / 1000.0) * canvasSize.width,
            y: (CGFloat(annotation.normalizedPoint.y) / 1000.0) * canvasSize.height
        )
        let endPt = annotation.normalizedEndPoint.map {
            CGPoint(x: (CGFloat($0.x) / 1000.0) * canvasSize.width, y: (CGFloat($0.y) / 1000.0) * canvasSize.height)
        }
        let r = max(26, (CGFloat(annotation.normalizedRadius) / 1000.0) * min(canvasSize.width, canvasSize.height))
        let tint = DesignTokens.Colors.stateSee

        ZStack {
            switch annotation.shape {
            case .circle:
                HandDrawnCircleShape()
                    .trim(from: 0, to: drawProgress)
                    .stroke(tint, style: StrokeStyle(lineWidth: 2.8, lineCap: .round))
                    .frame(width: r * 2.15, height: r * 1.75)
                    .position(p)

            case .box:
                let rect = endPt.map {
                    CGRect(x: min(p.x, $0.x), y: min(p.y, $0.y), width: max(40, abs($0.x - p.x)), height: max(36, abs($0.y - p.y)))
                } ?? CGRect(x: p.x - r * 1.25, y: p.y - r * 0.85, width: r * 2.5, height: r * 1.7)
                CornerBracketBoxShape(cornerLength: 18, radius: 10)
                    .trim(from: 0, to: drawProgress)
                    .stroke(tint, style: StrokeStyle(lineWidth: 2.8, lineCap: .round, lineJoin: .round))
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)

            case .arrow:
                let target = endPt ?? p
                let tail = endPt != nil ? p : CGPoint(x: p.x - 100, y: p.y - 68)
                SkydivePointerArrowShape(from: tail, to: target, curved: true)
                    .trim(from: 0, to: drawProgress)
                    .stroke(tint, style: StrokeStyle(lineWidth: 3.0, lineCap: .round, lineJoin: .round))

            case .spotlight:
                EmptyView()
            }

            if let label = annotation.label, !label.isEmpty {
                CompactCalloutPill(text: label, accent: tint)
                    .position(
                        x: min(max(p.x, 96), max(96, canvasSize.width - 96)),
                        y: (p.y - r - 24 > 38) ? p.y - r - 24 : min(canvasSize.height - 38, p.y + r + 24)
                    )
            }
        }
        .onAppear {
            withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.30)) {
                drawProgress = 1.0
            }
        }
    }
}

private struct SkydiveYieldedToastPill: View {
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 12.5, weight: .bold))
                .foregroundStyle(DesignTokens.Colors.stateWarn)
            Text(L10n.t("已交还控制权", "You have control"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 13)
        .frame(height: 32)
        .background(Capsule().fill(DesignTokens.Colors.safetyPopoverBg.opacity(0.94)))
        .overlay(Capsule().strokeBorder(DesignTokens.Colors.stateWarn.opacity(0.65), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.30), radius: 12, x: 0, y: 4)
    }
}

private struct SkydiveAbortToastPill: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "stop.circle.fill")
                .font(.system(size: 13.5, weight: .bold))
                .foregroundStyle(DesignTokens.Colors.stateAbort)
            Text(L10n.t("已停止", "Stopped"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .fixedSize(horizontal: true, vertical: false)
            KeycapChip("Esc ×2", accent: .white, compact: true)
        }
        .padding(.horizontal, 14)
        .frame(height: 34)
        .background(Capsule().fill(DesignTokens.Colors.safetyPopoverBg.opacity(0.95)))
        .overlay(Capsule().strokeBorder(DesignTokens.Colors.stateAbort.opacity(0.65), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.32), radius: 14, x: 0, y: 4)
    }
}
