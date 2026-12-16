import AppKit
import CoreGraphics
import SwiftUI

/// Contextual in-place Skydive Safety Confirmation Popover panel (`level = .screenSaver + 3`, `sharingType = .readOnly`).
/// Positioned directly ABOVE the target `(x, y)` button so its downward triangle caret aims straight at the hovered button.
/// Approves via `Tab` (exact OpenAI Skydive UX), click, or voice; rejects via `Esc` or click.
@MainActor
public final class SafetyConfirmPanel: NSPanel {
    private var hostingView: NSHostingView<AnyView>?
    nonisolated(unsafe) private var localKeyMonitor: Any?
    nonisolated(unsafe) private var globalKeyMonitor: Any?

    public var onApprove: (() -> Void)?
    public var onReject: (() -> Void)?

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

    deinit {
        if let local = localKeyMonitor {
            NSEvent.removeMonitor(local)
        }
        if let global = globalKeyMonitor {
            NSEvent.removeMonitor(global)
        }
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

    public override var canBecomeKey: Bool { true }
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

    /// Presents the dark confirmation popover directly ABOVE normalized `0..999` `(nx, ny)` so its downward caret points at the target.
    public func present(
        nearNormalizedX nx: Int?,
        y ny: Int?,
        displayID: CGDirectDisplayID = CGMainDisplayID()
    ) {
        guard let hosting = hostingView else { return }
        hosting.layoutSubtreeIfNeeded()
        let fitting = hosting.fittingSize
        let panelW = max(240, ceil(fitting.width))
        let panelH = max(92, ceil(fitting.height))

        let screen = SpatialOverlayPanel.screen(for: displayID) ?? NSScreen.main ?? NSScreen.screens.first
        let screenFrame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = screen?.visibleFrame ?? screenFrame
        let padV = DesignTokens.Geometry.panelShadowPaddingV
        let padH = DesignTokens.Geometry.panelShadowPaddingH
        let margin: CGFloat = 12
        let targetGap: CGFloat = 14

        let desiredOrigin: NSPoint
        if let nx, let ny {
            let clampedX = min(max(CGFloat(nx), 0), 999)
            let clampedY = min(max(CGFloat(ny), 0), 999)
            let targetCocoaX = screenFrame.minX + (clampedX / 1000.0) * screenFrame.width
            let targetCocoaY = screenFrame.maxY - (clampedY / 1000.0) * screenFrame.height

            // Downward caret tip sits `padV` above `frame.minY`, so set `minY = targetCocoaY + targetGap - padV`.
            let aboveOriginY = targetCocoaY + targetGap - padV
            let fitsAbove = (aboveOriginY + panelH - padV) <= (visible.maxY - margin)
            let chosenY = fitsAbove
                ? aboveOriginY
                : max(visible.minY - padV + margin, targetCocoaY - panelH + padV - targetGap)

            let rawX = targetCocoaX - panelW / 2
            let minX = visible.minX - padH + margin
            let maxX = max(minX, visible.maxX + padH - margin - panelW)
            let chosenX = min(max(rawX, minX), maxX)
            desiredOrigin = NSPoint(x: chosenX, y: chosenY)
        } else {
            desiredOrigin = NSPoint(
                x: visible.midX - panelW / 2,
                y: visible.maxY - panelH - 86
            )
        }

        setFrame(NSRect(origin: desiredOrigin, size: NSSize(width: panelW, height: panelH)), display: true)
        installKeyMonitors()
        orderFrontRegardless()
    }

    public func dismiss() {
        removeKeyMonitors()
        orderOut(nil)
    }

    private func installKeyMonitors() {
        removeKeyMonitors()

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isVisible else { return event }
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard mods.isDisjoint(with: [.command, .control, .option]) else { return event }
            if event.keyCode == 48 { // Plain Tab -> Exact Skydive approve key (never Cmd+Tab)
                self.onApprove?()
                return nil
            }
            if event.keyCode == 53 { // Plain Escape -> Reject
                self.onReject?()
                return nil
            }
            return event
        }

        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let code = event.keyCode
            guard code == 48 || code == 53 else { return }
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard mods.isDisjoint(with: [.command, .control, .option]) else { return }
            Task { @MainActor [weak self] in
                guard let self, self.isVisible else { return }
                if code == 48 {
                    self.onApprove?()
                } else if code == 53 {
                    self.onReject?()
                }
            }
        }
    }

    private func removeKeyMonitors() {
        if let local = localKeyMonitor {
            NSEvent.removeMonitor(local)
            localKeyMonitor = nil
        }
        if let global = globalKeyMonitor {
            NSEvent.removeMonitor(global)
            globalKeyMonitor = nil
        }
    }
}
