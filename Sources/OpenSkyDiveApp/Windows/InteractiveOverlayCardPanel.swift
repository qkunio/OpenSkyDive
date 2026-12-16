import AppKit
import CoreGraphics
import OpenSkyDiveCore
import SwiftUI

/// Lightweight interactive, gently draggable borderless `NSPanel` hosting a single floating Skydive Text Card or Checklist.
/// Keeps `SpatialOverlayPanel` 100% click-through while letting users hover ANY card to reveal its upper-left circular `×`
/// button or gently drag floating cards out of the way without blocking clicks elsewhere on the desktop!
@MainActor
public final class InteractiveOverlayCardPanel: NSPanel, NSWindowDelegate {
    public let overlayID: UUID
    private var hostingView: NSHostingView<AnyView>?
    private var isProgrammaticMove: Bool = false
    private var hasUserDragged: Bool = false
    private var lastModelNormalizedOrigin: NormalizedPoint?
    private var lastDisplayID: CGDirectDisplayID = 0

    public init<Content: View>(overlayID: UUID, rootView: Content) {
        self.overlayID = overlayID
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 140),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        configureWindowProperties()
        delegate = self
        updateContent(rootView)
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
        }
    }

    public func updateContent<Content: View>(_ view: Content) {
        let padded = AnyView(
            view
                .padding(.horizontal, DesignTokens.Geometry.panelShadowPaddingH)
                .padding(.vertical, DesignTokens.Geometry.panelShadowPaddingV)
                .fixedSize()
        )
        if let hosting = hostingView {
            hosting.rootView = padded
        } else {
            let hosting = NSHostingView(rootView: padded)
            hosting.wantsLayer = true
            hosting.layer?.backgroundColor = NSColor.clear.cgColor
            hosting.sizingOptions = [.intrinsicContentSize]
            contentView = hosting
            hostingView = hosting
        }
    }

    public func position(at normalizedCenter: NormalizedPoint, displayID: CGDirectDisplayID = CGMainDisplayID()) {
        guard let hosting = hostingView else { return }
        hosting.layoutSubtreeIfNeeded()
        let fitting = hosting.fittingSize
        let w = max(140, ceil(fitting.width))
        let h = max(84, ceil(fitting.height))

        let screen = SpatialOverlayPanel.screen(for: displayID) ?? NSScreen.main ?? NSScreen.screens.first
        let screenFrame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = screen?.visibleFrame ?? screenFrame
        let padH = DesignTokens.Geometry.panelShadowPaddingH
        let padV = DesignTokens.Geometry.panelShadowPaddingV
        let margin: CGFloat = 14

        let minX = visible.minX - padH + margin
        let maxX = max(minX, visible.maxX + padH - margin - w)
        let minY = visible.minY - padV + margin
        let maxY = max(minY, visible.maxY + padV - margin - h)

        let displayChanged = (lastDisplayID != 0 && lastDisplayID != displayID)
        let modelOriginChanged = (lastModelNormalizedOrigin != nil && lastModelNormalizedOrigin != normalizedCenter)
        if displayChanged || modelOriginChanged {
            hasUserDragged = false
        }
        lastModelNormalizedOrigin = normalizedCenter
        lastDisplayID = displayID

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
            let originY = min(max(cy - h / 2, minY), maxY)
            target = NSRect(x: originX, y: originY, width: w, height: h)
        }

        if frame != target {
            isProgrammaticMove = true
            setFrame(target, display: true)
            isProgrammaticMove = false
        }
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
    private var lastDisplayID: CGDirectDisplayID = 0

    public init() {}

    public func sync(
        textCards: [OverlayTextCard],
        checklists: [OverlayChecklist],
        displayID: CGDirectDisplayID = CGMainDisplayID(),
        onDismiss: @escaping (UUID) -> Void
    ) {
        let displayChanged = (lastDisplayID != displayID)
        let screen = SpatialOverlayPanel.screen(for: displayID) ?? NSScreen.main ?? NSScreen.screens.first
        let screenWidth = screen?.frame.width ?? 1440

        var activeIDs = Set<UUID>()

        for card in textCards {
            activeIDs.insert(card.id)
            let existingPanel = panelsByID[card.id]
            let previousCard = lastTextCardsByID[card.id]
            let needsUpdate = (existingPanel == nil) || (previousCard != card) || displayChanged

            if needsUpdate {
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
                    let created = InteractiveOverlayCardPanel(overlayID: card.id, rootView: view)
                    panelsByID[card.id] = created
                    return created
                }()
                if existingPanel != nil && (previousCard != card || displayChanged) {
                    panel.updateContent(view)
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
                let view = SkydiveChecklistCardView(
                    checklist: checklist,
                    alwaysShowCloseOnHover: true,
                    onDismiss: { onDismiss(checklist.id) }
                )
                let panel = existingPanel ?? {
                    let created = InteractiveOverlayCardPanel(overlayID: checklist.id, rootView: view)
                    panelsByID[checklist.id] = created
                    return created
                }()
                if existingPanel != nil && (previousChecklist != checklist || displayChanged) {
                    panel.updateContent(view)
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
        for id in staleIDs {
            panelsByID[id]?.orderOut(nil)
            panelsByID.removeValue(forKey: id)
            lastTextCardsByID.removeValue(forKey: id)
            lastChecklistsByID.removeValue(forKey: id)
        }

        lastDisplayID = displayID
    }

    public func dismissAll() {
        for panel in panelsByID.values {
            panel.orderOut(nil)
        }
        panelsByID.removeAll()
        lastTextCardsByID.removeAll()
        lastChecklistsByID.removeAll()
        lastDisplayID = 0
    }
}
