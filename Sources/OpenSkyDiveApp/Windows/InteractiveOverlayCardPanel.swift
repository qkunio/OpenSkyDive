import AppKit
import CoreGraphics
import OpenSkyDiveCore
import SwiftUI

/// Lightweight interactive, gently draggable borderless `NSPanel` hosting a single floating Skydive Text Card or Checklist.
/// Keeps `SpatialOverlayPanel` 100% click-through while letting users hover ANY card to reveal its upper-left circular `×`
/// button or gently drag floating cards out of the way without blocking clicks elsewhere on the desktop!
@MainActor
public final class InteractiveOverlayCardPanel: NSPanel, NSWindowDelegate {
    /// Top-center HUD exclusion zone beneath the macOS menu bar / notch so floating cards
    /// never collide with the Expanded Bar or Compact Cloud-Orb HUD.
    private enum HUDExclusionZone {
        static let topBandHeight: CGFloat = 116
        static let horizontalWidth: CGFloat = 520
        static let verticalGap: CGFloat = 18
    }

    public let overlayID: UUID
    internal private(set) var naturalFrame: NSRect = .zero
    internal var isUserDragged: Bool { hasUserDragged }
    internal var onNaturalFrameChanged: (() -> Void)?

    private var hostingView: NSHostingView<AnyView>?
    private var isProgrammaticMove: Bool = false
    private var isResizing: Bool = false
    private var hasUserDragged: Bool = false
    private var lastModelNormalizedOrigin: NormalizedPoint?
    private var lastDisplayID: CGDirectDisplayID = 0
    private var lastMeasuredContentSize: CGSize?
    private var deferredResizeTask: Task<Void, Never>?

    public init<Content: View>(
        overlayID: UUID,
        rootView: Content,
        maxContentWidth: CGFloat = SkydiveChecklistCardView.maxCardWidth
    ) {
        self.overlayID = overlayID
        let initialWidth = max(140, ceil(maxContentWidth + DesignTokens.Geometry.panelShadowPaddingH * 2))
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: initialWidth, height: 140),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        configureWindowProperties()
        delegate = self
        updateContent(rootView, maxContentWidth: maxContentWidth)
    }

    deinit {
        deferredResizeTask?.cancel()
    }

    private func configureWindowProperties() {
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = false
        isMovable = true
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        isFloatingPanel = true
        acceptsMouseMovedEvents = true
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle
        ]
        // Keep default `sharingType = .readOnly` so screenshots and QA captures render floating cards cleanly!
        sharingType = .readOnly
    }

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }

    public func windowDidMove(_ notification: Notification) {
        if !isProgrammaticMove && isVisible {
            hasUserDragged = true
            naturalFrame = frame
        }
    }

    public func updateContent<Content: View>(
        _ view: Content,
        maxContentWidth: CGFloat = SkydiveChecklistCardView.maxCardWidth
    ) {
        lastMeasuredContentSize = nil
        let padH = DesignTokens.Geometry.panelShadowPaddingH
        let padV = DesignTokens.Geometry.panelShadowPaddingV
        let maxPanelWidth = max(140, maxContentWidth + padH * 2)
        let padded = AnyView(
            PanelContentWidthLayout(maxWidth: maxPanelWidth) {
                view
                    .padding(.horizontal, padH)
                    .padding(.vertical, padV)
            }
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGSize.self) { proxy in
                proxy.size
            } action: { [weak self] _, newSize in
                self?.handleMeasuredContentSize(newSize)
            }
        )
        if let hosting = hostingView {
            hosting.rootView = padded
            hosting.invalidateIntrinsicContentSize()
        } else {
            let hosting = NSHostingView(rootView: padded)
            hosting.wantsLayer = true
            hosting.layer?.backgroundColor = NSColor.clear.cgColor
            hosting.sizingOptions = [.intrinsicContentSize]
            contentView = hosting
            hostingView = hosting
        }
        scheduleDeferredRefit()
    }

    public func position(at normalizedCenter: NormalizedPoint, displayID: CGDirectDisplayID = CGMainDisplayID()) {
        let displayChanged = (lastDisplayID != 0 && lastDisplayID != displayID)
        let modelOriginChanged = (lastModelNormalizedOrigin != nil && lastModelNormalizedOrigin != normalizedCenter)
        if displayChanged || modelOriginChanged {
            hasUserDragged = false
        }
        lastModelNormalizedOrigin = normalizedCenter
        lastDisplayID = displayID

        guard let hosting = hostingView else { return }
        hosting.layoutSubtreeIfNeeded()
        let fitting = hosting.fittingSize
        let resolvedSize: CGSize
        if let measured = lastMeasuredContentSize, measured.width > 10, measured.height > 10 {
            resolvedSize = CGSize(
                width: max(measured.width, fitting.width),
                height: max(measured.height, fitting.height)
            )
        } else {
            resolvedSize = fitting
        }
        applyFrame(for: resolvedSize, normalizedCenter: normalizedCenter, displayID: displayID)
    }

    private func handleMeasuredContentSize(_ newSize: CGSize) {
        guard newSize.width > 10, newSize.height > 10 else { return }
        if let prev = lastMeasuredContentSize,
           abs(prev.width - newSize.width) < 0.5,
           abs(prev.height - newSize.height) < 0.5 {
            return
        }
        lastMeasuredContentSize = newSize
        guard let origin = lastModelNormalizedOrigin else { return }
        let displayID = lastDisplayID != 0 ? lastDisplayID : CGMainDisplayID()
        applyFrame(for: newSize, normalizedCenter: origin, displayID: displayID)
    }

    private func scheduleDeferredRefit() {
        deferredResizeTask?.cancel()
        deferredResizeTask = Task<Void, Never> { @MainActor [weak self] in
            // Allow SwiftUI to commit the updated rootView and complete its geometry pass.
            await Task.yield()
            guard let self, !Task.isCancelled, let hosting = self.hostingView,
                  let origin = self.lastModelNormalizedOrigin else { return }
            hosting.layoutSubtreeIfNeeded()
            let fitting = hosting.fittingSize
            let targetSize: CGSize
            if let measured = self.lastMeasuredContentSize, measured.width > 10, measured.height > 10 {
                targetSize = CGSize(
                    width: max(measured.width, fitting.width),
                    height: max(measured.height, fitting.height)
                )
            } else {
                targetSize = fitting
            }
            let displayID = self.lastDisplayID != 0 ? self.lastDisplayID : CGMainDisplayID()
            self.applyFrame(for: targetSize, normalizedCenter: origin, displayID: displayID)
        }
    }

    internal func applyResolvedFrame(_ target: NSRect) {
        if abs(frame.origin.x - target.origin.x) > 0.5
            || abs(frame.origin.y - target.origin.y) > 0.5
            || abs(frame.width - target.width) > 0.5
            || abs(frame.height - target.height) > 0.5 {
            isProgrammaticMove = true
            setFrame(target, display: true)
            isProgrammaticMove = false
        }
    }

    private func applyFrame(
        for contentSize: CGSize,
        normalizedCenter: NormalizedPoint,
        displayID: CGDirectDisplayID
    ) {
        guard !isResizing else { return }
        isResizing = true

        let w = max(140, ceil(contentSize.width))
        let h = max(84, ceil(contentSize.height))

        let screen = SpatialOverlayPanel.screen(for: displayID) ?? NSScreen.main ?? NSScreen.screens.first
        let screenFrame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = screen?.visibleFrame ?? screenFrame
        let safeTopBoundary: CGFloat
        if let screen {
            safeTopBoundary = min(visible.maxY, screenFrame.maxY - screen.safeAreaInsets.top)
        } else {
            safeTopBoundary = visible.maxY
        }
        let padH = DesignTokens.Geometry.panelShadowPaddingH
        let padV = DesignTokens.Geometry.panelShadowPaddingV
        let margin: CGFloat = 14

        let minX = visible.minX - padH + margin
        let maxX = max(minX, visible.maxX + padH - margin - w)
        let minY = visible.minY - padV + margin
        let maxY = max(minY, safeTopBoundary + padV - margin - h)

        let target: NSRect
        if hasUserDragged && isVisible {
            // Respect user's manual drag offset while keeping top-left pinned cleanly if streaming text grows!
            let pinnedTop = frame.maxY
            let originX = min(max(frame.origin.x, minX), maxX)
            let originY = min(max(pinnedTop - h, minY), maxY)
            target = NSRect(x: originX, y: originY, width: w, height: h)
        } else {
            let cx = screenFrame.minX + (CGFloat(normalizedCenter.x) / 1000.0) * screenFrame.width
            let cy = screenFrame.maxY - (CGFloat(normalizedCenter.y) / 1000.0) * screenFrame.height
            let originX = min(max(cx - w / 2, minX), maxX)
            var originY = min(max(cy - h / 2, minY), maxY)

            // Enforce top-center HUD exclusion zone: if the card's visible top edge enters the top
            // `116pt` band beneath the menu bar/notch AND horizontally overlaps the centered `520pt`
            // HUD zone, push the card cleanly down below the HUD safe zone with an `18pt` breathing gap.
            let cardMinX = originX + padH
            let cardMaxX = originX + w - padH
            let cardTopY = originY + h - padV
            let exclusionHalfW = HUDExclusionZone.horizontalWidth * 0.5
            let exclusionMinX = visible.midX - exclusionHalfW
            let exclusionMaxX = visible.midX + exclusionHalfW
            let hudBandBottomY = safeTopBoundary - HUDExclusionZone.topBandHeight

            if cardTopY > hudBandBottomY && cardMaxX > exclusionMinX && cardMinX < exclusionMaxX {
                let clearedCardTopY = hudBandBottomY - HUDExclusionZone.verticalGap
                let pushedOriginY = clearedCardTopY + padV - h
                originY = min(originY, max(minY, pushedOriginY))
            }

            target = NSRect(x: originX, y: originY, width: w, height: h)
        }

        let naturalChanged = abs(naturalFrame.origin.x - target.origin.x) > 0.5
            || abs(naturalFrame.origin.y - target.origin.y) > 0.5
            || abs(naturalFrame.width - target.width) > 0.5
            || abs(naturalFrame.height - target.height) > 0.5
        naturalFrame = target
        if naturalChanged || onNaturalFrameChanged == nil {
            applyResolvedFrame(target)
        }
        isResizing = false

        if naturalChanged {
            onNaturalFrameChanged?()
        }
    }
}

/// Measures floating panel content at its target `maxWidth` budget (never unbounded single-line width
/// and never crushed by the panel's stale prior frame width) while hugging narrower single-line cards.
private struct PanelContentWidthLayout: Layout {
    let maxWidth: CGFloat

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let measured = subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
        return CGSize(width: min(measured.width, maxWidth), height: measured.height)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        guard let subview = subviews.first else { return }
        let targetWidth = min(bounds.width, maxWidth)
        subview.place(
            at: CGPoint(x: bounds.midX, y: bounds.midY),
            anchor: .center,
            proposal: ProposedViewSize(width: targetWidth, height: bounds.height)
        )
    }
}

/// Synchronizes the set of live `InteractiveOverlayCardPanel`s with `SpatialOverlayState.textCards` & `.checklists`.
/// Diffs `textCards`, `checklists`, and `displayID` by `Equatable` before touching panels so frequent
/// `ghostCursorNormalized` / effect updates NEVER flicker card hover state!
@MainActor
public final class InteractiveOverlayCardCoordinator {
    private var panelsByID: [UUID: InteractiveOverlayCardPanel] = [:]
    private var lastTextCardsByID: [UUID: OverlayTextCard] = [:]
    private var lastChecklistsByID: [UUID: OverlayChecklist] = [:]
    private var activeOrderedIDs: [UUID] = []
    private var lastDisplayID: CGDirectDisplayID = 0
    private var isSyncing: Bool = false
    private var isResolvingOverlaps: Bool = false

    public init() {}

    public func sync(
        textCards: [OverlayTextCard],
        checklists: [OverlayChecklist],
        displayID: CGDirectDisplayID = CGMainDisplayID(),
        onDismiss: @escaping (UUID) -> Void
    ) {
        isSyncing = true
        defer { isSyncing = false }

        let displayChanged = (lastDisplayID != displayID)
        let screen = SpatialOverlayPanel.screen(for: displayID) ?? NSScreen.main ?? NSScreen.screens.first
        let screenWidth = screen?.frame.width ?? 1440

        var activeIDs = Set<UUID>()
        var anyLayoutDirty = displayChanged

        for card in textCards {
            activeIDs.insert(card.id)
            let existingPanel = panelsByID[card.id]
            let previousCard = lastTextCardsByID[card.id]
            let needsUpdate = (existingPanel == nil) || (previousCard != card) || displayChanged

            if needsUpdate {
                anyLayoutDirty = true
                let maxWidth: CGFloat = card.normalizedWidth.map {
                    max(180, min((CGFloat($0) / 1000.0) * screenWidth, 540))
                } ?? 300
                let view = SkydiveTextCardView(
                    card: card,
                    maxWidth: maxWidth,
                    alwaysShowCloseOnHover: true,
                    onDismiss: { onDismiss(card.id) }
                )
                let panel = existingPanel ?? {
                    let created = InteractiveOverlayCardPanel(
                        overlayID: card.id,
                        rootView: view,
                        maxContentWidth: maxWidth
                    )
                    created.onNaturalFrameChanged = { [weak self] in
                        self?.handlePanelNaturalFrameChanged()
                    }
                    panelsByID[card.id] = created
                    return created
                }()
                if existingPanel != nil && (previousCard != card || displayChanged) {
                    panel.updateContent(view, maxContentWidth: maxWidth)
                }
                panel.position(at: card.normalizedOrigin, displayID: displayID)
                if !panel.isVisible {
                    panel.orderFrontRegardless()
                }
                lastTextCardsByID[card.id] = card
            }
        }

        for checklist in checklists {
            activeIDs.insert(checklist.id)
            let existingPanel = panelsByID[checklist.id]
            let previousChecklist = lastChecklistsByID[checklist.id]
            let needsUpdate = (existingPanel == nil) || (previousChecklist != checklist) || displayChanged

            if needsUpdate {
                anyLayoutDirty = true
                let maxWidth = SkydiveChecklistCardView.maxCardWidth
                let view = SkydiveChecklistCardView(
                    checklist: checklist,
                    alwaysShowCloseOnHover: true,
                    onDismiss: { onDismiss(checklist.id) }
                )
                let panel = existingPanel ?? {
                    let created = InteractiveOverlayCardPanel(
                        overlayID: checklist.id,
                        rootView: view,
                        maxContentWidth: maxWidth
                    )
                    created.onNaturalFrameChanged = { [weak self] in
                        self?.handlePanelNaturalFrameChanged()
                    }
                    panelsByID[checklist.id] = created
                    return created
                }()
                if existingPanel != nil && (previousChecklist != checklist || displayChanged) {
                    panel.updateContent(view, maxContentWidth: maxWidth)
                }
                panel.position(at: checklist.normalizedOrigin, displayID: displayID)
                if !panel.isVisible {
                    panel.orderFrontRegardless()
                }
                lastChecklistsByID[checklist.id] = checklist
            }
        }

        // Remove stale panels & diff cache entries
        let staleIDs = panelsByID.keys.filter { !activeIDs.contains($0) }
        if !staleIDs.isEmpty {
            anyLayoutDirty = true
        }
        for id in staleIDs {
            panelsByID[id]?.orderOut(nil)
            panelsByID.removeValue(forKey: id)
            lastTextCardsByID.removeValue(forKey: id)
            lastChecklistsByID.removeValue(forKey: id)
        }

        // Chronological order across all active cards & checklists so newer panels yield cleanly below older ones.
        var orderedRefs: [(id: UUID, createdAt: Date, index: Int)] = []
        orderedRefs.reserveCapacity(textCards.count + checklists.count)
        for (i, card) in textCards.enumerated() {
            orderedRefs.append((card.id, card.createdAt, i))
        }
        let checklistOffset = textCards.count
        for (i, checklist) in checklists.enumerated() {
            orderedRefs.append((checklist.id, checklist.createdAt, checklistOffset + i))
        }
        orderedRefs.sort { lhs, rhs in
            if lhs.createdAt != rhs.createdAt {
                return lhs.createdAt < rhs.createdAt
            }
            return lhs.index < rhs.index
        }
        let updatedOrder = orderedRefs.map(\.id)
        if updatedOrder != activeOrderedIDs {
            activeOrderedIDs = updatedOrder
            anyLayoutDirty = true
        }

        lastDisplayID = displayID

        if anyLayoutDirty {
            resolvePanelOverlaps(displayID: displayID)
        }
    }

    private func handlePanelNaturalFrameChanged() {
        guard !isSyncing, !isResolvingOverlaps else { return }
        let displayID = lastDisplayID != 0 ? lastDisplayID : CGMainDisplayID()
        resolvePanelOverlaps(displayID: displayID)
    }

    /// Final anti-overlap pass across all active card/checklist frames (after HUD-exclusion clamping):
    /// if any two separate card frames still intersect, automatically push the newer card cleanly below
    /// the existing frame with a `14pt` gap (clamped within visible screen).
    private func resolvePanelOverlaps(displayID: CGDirectDisplayID) {
        guard !isResolvingOverlaps else { return }

        if activeOrderedIDs.count <= 1 {
            if let soleID = activeOrderedIDs.first,
               let panel = panelsByID[soleID],
               !panel.isUserDragged,
               panel.naturalFrame.width > 10 {
                isResolvingOverlaps = true
                defer { isResolvingOverlaps = false }
                panel.applyResolvedFrame(panel.naturalFrame)
            }
            return
        }

        isResolvingOverlaps = true
        defer { isResolvingOverlaps = false }

        let screen = SpatialOverlayPanel.screen(for: displayID) ?? NSScreen.main ?? NSScreen.screens.first
        let screenFrame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = screen?.visibleFrame ?? screenFrame
        let safeTopBoundary: CGFloat
        if let screen {
            safeTopBoundary = min(visible.maxY, screenFrame.maxY - screen.safeAreaInsets.top)
        } else {
            safeTopBoundary = visible.maxY
        }

        let padH = DesignTokens.Geometry.panelShadowPaddingH
        let padV = DesignTokens.Geometry.panelShadowPaddingV
        let margin: CGFloat = 14
        let minOriginY = visible.minY - padV + margin
        let maxFrameTopY = safeTopBoundary + padV - margin

        let layoutItems: [OverlayPanelLayoutItem] = activeOrderedIDs.compactMap { id in
            guard let panel = panelsByID[id] else { return nil }
            let baseFrame = panel.isUserDragged
                ? panel.frame
                : (panel.naturalFrame.width > 10 ? panel.naturalFrame : panel.frame)
            return OverlayPanelLayoutItem(
                id: id,
                frame: baseFrame,
                isFixed: panel.isUserDragged
            )
        }

        let resolved = OverlayCardLayoutResolver.resolveNonOverlappingFrames(
            items: layoutItems,
            paddingH: padH,
            paddingV: padV,
            minOriginY: minOriginY,
            maxFrameTopY: maxFrameTopY,
            verticalGap: 14
        )

        for id in activeOrderedIDs {
            guard let panel = panelsByID[id],
                  !panel.isUserDragged,
                  let target = resolved[id] else { continue }
            panel.applyResolvedFrame(target)
        }
    }

    public func dismissAll() {
        for panel in panelsByID.values {
            panel.orderOut(nil)
        }
        panelsByID.removeAll()
        lastTextCardsByID.removeAll()
        lastChecklistsByID.removeAll()
        activeOrderedIDs.removeAll()
        lastDisplayID = 0
    }
}
