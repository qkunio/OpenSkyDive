import AppKit
import CoreGraphics
import OpenSkyDiveCore
import SwiftUI

/// Lightweight interactive borderless `NSPanel` hosting a single floating Skydive Text Card or Checklist.
/// Keeps `SpatialOverlayPanel` 100% click-through while letting users hover ANY card to reveal its
/// upper-left circular `×` button and dismiss just that card without blocking clicks elsewhere on the desktop!
@MainActor
public final class InteractiveOverlayCardPanel: NSPanel {
    public let overlayID: UUID
    private var hostingView: NSHostingView<AnyView>?

    public init<Content: View>(overlayID: UUID, rootView: Content) {
        self.overlayID = overlayID
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 140),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        configureWindowProperties()
        updateContent(rootView)
    }

    private func configureWindowProperties() {
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = false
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

        let cx = screenFrame.minX + (CGFloat(normalizedCenter.x) / 1000.0) * screenFrame.width
        let cy = screenFrame.maxY - (CGFloat(normalizedCenter.y) / 1000.0) * screenFrame.height

        let minX = visible.minX - padH + margin
        let maxX = max(minX, visible.maxX + padH - margin - w)
        let minY = visible.minY - padV + margin
        let maxY = max(minY, visible.maxY + padV - margin - h)

        let originX = min(max(cx - w / 2, minX), maxX)
        let originY = min(max(cy - h / 2, minY), maxY)
        let target = NSRect(x: originX, y: originY, width: w, height: h)
        if frame != target {
            setFrame(target, display: true)
        }
    }
}

/// Synchronizes the set of live `InteractiveOverlayCardPanel`s with `SpatialOverlayState.textCards` & `.checklists`.
@MainActor
public final class InteractiveOverlayCardCoordinator {
    private var panelsByID: [UUID: InteractiveOverlayCardPanel] = [:]

    public init() {}

    public func sync(
        textCards: [OverlayTextCard],
        checklists: [OverlayChecklist],
        displayID: CGDirectDisplayID = CGMainDisplayID(),
        onDismiss: @escaping (UUID) -> Void
    ) {
        let screen = SpatialOverlayPanel.screen(for: displayID) ?? NSScreen.main ?? NSScreen.screens.first
        let screenWidth = screen?.frame.width ?? 1440

        var activeIDs = Set<UUID>()

        for card in textCards {
            activeIDs.insert(card.id)
            let maxWidth: CGFloat = card.normalizedWidth.map {
                max(180, min((CGFloat($0) / 1000.0) * screenWidth, 540))
            } ?? 300
            let view = SkydiveTextCardView(
                card: card,
                maxWidth: maxWidth,
                alwaysShowCloseOnHover: true,
                onDismiss: { onDismiss(card.id) }
            )
            let panel = panelsByID[card.id] ?? {
                let created = InteractiveOverlayCardPanel(overlayID: card.id, rootView: view)
                panelsByID[card.id] = created
                return created
            }()
            panel.updateContent(view)
            panel.position(at: card.normalizedOrigin, displayID: displayID)
            if !panel.isVisible {
                panel.orderFrontRegardless()
            }
        }

        for checklist in checklists {
            activeIDs.insert(checklist.id)
            let view = SkydiveChecklistCardView(
                checklist: checklist,
                alwaysShowCloseOnHover: true,
                onDismiss: { onDismiss(checklist.id) }
            )
            let panel = panelsByID[checklist.id] ?? {
                let created = InteractiveOverlayCardPanel(overlayID: checklist.id, rootView: view)
                panelsByID[checklist.id] = created
                return created
            }()
            panel.updateContent(view)
            panel.position(at: checklist.normalizedOrigin, displayID: displayID)
            if !panel.isVisible {
                panel.orderFrontRegardless()
            }
        }

        // Remove stale panels
        let staleIDs = panelsByID.keys.filter { !activeIDs.contains($0) }
        for id in staleIDs {
            panelsByID[id]?.orderOut(nil)
            panelsByID.removeValue(forKey: id)
        }
    }

    public func dismissAll() {
        for panel in panelsByID.values {
            panel.orderOut(nil)
        }
        panelsByID.removeAll()
    }
}
