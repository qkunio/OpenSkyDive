import AppKit
import CoreGraphics
import OpenSkyDiveCore
import SwiftUI

/// Contextual in-place Skydive Safety Confirmation Popover panel (`level = .screenSaver + 3`, `sharingType = .readOnly`).
/// Positioned directly ABOVE the target `(x, y)` button (or flipped cleanly BELOW when near the top of the display),
/// passing the exact adaptive `caretEdge: VerticalEdge` (`.bottom` vs `.top`) and horizontal caret offset into
/// `SafetyConfirmView` so the caret ALWAYS points directly at the target control!
///
/// NOTE: Global and local `Tab` / `Esc` confirmation interception is handled centrally by `HumanControlService` —
/// this panel intentionally installs ZERO duplicate `NSEvent` key monitors.
@MainActor
public final class SafetyConfirmPanel: NSPanel {
    private var hostingView: NSHostingView<AnyView>?

    public private(set) var lastCaretEdge: VerticalEdge = .bottom

    public init<Content: View>(rootView: Content) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 112),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        configureWindowProperties()
        setRootView(rootView)
    }

    private func configureWindowProperties() {
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = false
        hidesOnDeactivate = false
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 3)
        collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle
        ]
        // Keep default `sharingType = .readOnly` so screenshots and QA captures include the popover cleanly.
        sharingType = .readOnly
    }

    /// Never steal key focus from the target app when the user clicks Approve or Cancel.
    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }

    public func setRootView<Content: View>(_ view: Content) {
        let wrapped = AnyView(view)
        if let hosting = hostingView {
            hosting.rootView = wrapped
        } else {
            let hosting = NSHostingView(rootView: wrapped)
            hosting.wantsLayer = true
            hosting.layer?.backgroundColor = NSColor.clear.cgColor
            hosting.sizingOptions = [.intrinsicContentSize]
            contentView = hosting
            hostingView = hosting
        }
    }

    /// Presents `SafetyConfirmView` anchored to `confirmation.normalizedPoint` on `displayID`,
    /// automatically flipping caret edge (`.bottom` above target, `.top` below target) and clamping
    /// inside visible screen bounds while keeping the caret aimed cleanly at the target coordinate.
    public func present(
        confirmation: PendingConfirmation,
        displayID: CGDirectDisplayID,
        countdownProgress: Double? = nil,
        isVoiceArmed: Bool = false,
        onApprove: @escaping () -> Void,
        onReject: @escaping () -> Void
    ) {
        // 1. Render initial layout with `.bottom` caret to measure exact popover dimensions
        setRootView(
            SafetyConfirmView(
                confirmation: confirmation,
                caretEdge: .bottom,
                caretHorizontalOffset: 0,
                countdownProgress: countdownProgress,
                isVoiceArmed: isVoiceArmed,
                onApprove: onApprove,
                onReject: onReject
            )
        )

        guard let hosting = hostingView else { return }
        hosting.layoutSubtreeIfNeeded()
        let fitting = hosting.fittingSize
        let panelW = max(240, ceil(fitting.width))
        let panelH = max(92, ceil(fitting.height))

        let placement = computePlacement(
            panelSize: NSSize(width: panelW, height: panelH),
            normalizedX: confirmation.normalizedPoint?.x,
            normalizedY: confirmation.normalizedPoint?.y,
            displayID: displayID
        )
        lastCaretEdge = placement.caretEdge

        // 2. Re-render with adaptive caret edge (`.top` when flipped below target) and horizontal offset if clamped
        if placement.caretEdge != .bottom || abs(placement.caretOffsetX) > 0.5 {
            setRootView(
                SafetyConfirmView(
                    confirmation: confirmation,
                    caretEdge: placement.caretEdge,
                    caretHorizontalOffset: placement.caretOffsetX,
                    countdownProgress: countdownProgress,
                    isVoiceArmed: isVoiceArmed,
                    onApprove: onApprove,
                    onReject: onReject
                )
            )
            hosting.layoutSubtreeIfNeeded()
        }

        setFrame(NSRect(origin: placement.origin, size: NSSize(width: panelW, height: panelH)), display: true)
        orderFrontRegardless()
    }

    /// Low-level positioning helper returning the resolved caret edge (`.bottom` above target, `.top` below target).
    @discardableResult
    public func present(
        nearNormalizedX nx: Int?,
        y ny: Int?,
        displayID: CGDirectDisplayID
    ) -> VerticalEdge {
        guard let hosting = hostingView else { return .bottom }
        hosting.layoutSubtreeIfNeeded()
        let fitting = hosting.fittingSize
        let panelW = max(240, ceil(fitting.width))
        let panelH = max(92, ceil(fitting.height))

        let placement = computePlacement(
            panelSize: NSSize(width: panelW, height: panelH),
            normalizedX: nx,
            normalizedY: ny,
            displayID: displayID
        )
        lastCaretEdge = placement.caretEdge
        setFrame(NSRect(origin: placement.origin, size: NSSize(width: panelW, height: panelH)), display: true)
        orderFrontRegardless()
        return placement.caretEdge
    }

    public func dismiss() {
        orderOut(nil)
    }

    private struct Placement {
        let origin: NSPoint
        let caretEdge: VerticalEdge
        let caretOffsetX: CGFloat
    }

    private func computePlacement(
        panelSize: NSSize,
        normalizedX nx: Int?,
        normalizedY ny: Int?,
        displayID: CGDirectDisplayID
    ) -> Placement {
        let panelW = panelSize.width
        let panelH = panelSize.height
        let screen = SpatialOverlayPanel.screen(for: displayID) ?? NSScreen.main ?? NSScreen.screens.first
        let screenFrame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = screen?.visibleFrame ?? screenFrame
        let padV = DesignTokens.Geometry.panelShadowPaddingV
        let padH = DesignTokens.Geometry.panelShadowPaddingH
        let margin: CGFloat = 12
        let targetGap: CGFloat = 14

        if let nx, let ny {
            let clampedX = min(max(CGFloat(nx), 0), 999)
            let clampedY = min(max(CGFloat(ny), 0), 999)
            let targetCocoaX = screenFrame.minX + (clampedX / 1000.0) * screenFrame.width
            let targetCocoaY = screenFrame.maxY - (clampedY / 1000.0) * screenFrame.height

            // Try placing ABOVE target (`.bottom` caret pointing down at target):
            // Downward caret tip sits `padV` above `frame.minY`.
            let aboveOriginY = targetCocoaY + targetGap - padV
            let fitsAbove = (aboveOriginY + panelH - padV) <= (visible.maxY - margin)

            let caretEdge: VerticalEdge
            let chosenY: CGFloat
            if fitsAbove {
                caretEdge = .bottom
                chosenY = aboveOriginY
            } else {
                // Flip BELOW target (`.top` caret pointing up at target):
                // Upward caret tip sits `padV` below `frame.maxY` -> `frame.maxY = targetCocoaY - targetGap + padV`.
                caretEdge = .top
                let belowOriginY = targetCocoaY - targetGap + padV - panelH
                let minY = visible.minY - padV + margin
                chosenY = max(minY, belowOriginY)
            }

            let rawX = targetCocoaX - panelW / 2
            let minX = visible.minX - padH + margin
            let maxX = max(minX, visible.maxX + padH - margin - panelW)
            let chosenX = min(max(rawX, minX), maxX)

            // Keep caret aimed squarely at `targetCocoaX` even when the popover body clamps near screen edges
            let popoverCenterX = chosenX + panelW / 2
            let maxCaretShift = max(0, (panelW - padH * 2) / 2 - 22)
            let caretOffsetX = min(max(targetCocoaX - popoverCenterX, -maxCaretShift), maxCaretShift)

            return Placement(
                origin: NSPoint(x: chosenX, y: chosenY),
                caretEdge: caretEdge,
                caretOffsetX: caretOffsetX
            )
        } else {
            return Placement(
                origin: NSPoint(
                    x: visible.midX - panelW / 2,
                    y: visible.maxY - panelH - 86
                ),
                caretEdge: .bottom,
                caretOffsetX: 0
            )
        }
    }
}
