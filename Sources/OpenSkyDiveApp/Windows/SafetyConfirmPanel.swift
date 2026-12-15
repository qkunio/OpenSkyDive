import AppKit
import CoreGraphics
import SwiftUI

/// Compact, interactive safety-confirmation panel (`level = .screenSaver + 2`, `sharingType = .none`)
/// anchored right next to the target `(x, y)` coordinate so `SpatialOverlayPanel` remains 100% click-through.
/// Supports both direct clicks (`[✕ Esc]` / `[✓ ⏎]`) and physical `Return` / `Escape` keyboard shortcuts.
@MainActor
public final class SafetyConfirmPanel: NSPanel {
    private var hostingView: NSHostingView<AnyView>?
    nonisolated(unsafe) private var localKeyMonitor: Any?
    nonisolated(unsafe) private var globalKeyMonitor: Any?

    public var onApprove: (() -> Void)?
    public var onReject: (() -> Void)?

    public init<Content: View>(rootView: Content) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 52),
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
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)
        collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle
        ]
        sharingType = .none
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

    /// Show panel cleanly near normalized `0–999` `(nx, ny)` on `displayID` (clamped inside visible bounds).
    /// When `nx` / `ny` are nil, docks cleanly at upper-center beneath the command capsule.
    public func present(
        nearNormalizedX nx: Int?,
        y ny: Int?,
        displayID: CGDirectDisplayID = CGMainDisplayID()
    ) {
        guard let hosting = hostingView else { return }
        hosting.layoutSubtreeIfNeeded()
        let fitting = hosting.fittingSize
        let panelW = max(240, ceil(fitting.width))
        let panelH = max(48, ceil(fitting.height))

        let screen = SpatialOverlayPanel.screen(for: displayID) ?? NSScreen.main ?? NSScreen.screens.first
        let screenFrame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = screen?.visibleFrame ?? screenFrame
        let margin: CGFloat = 16
        let reticleOffset: CGFloat = 46

        let desiredOrigin: NSPoint
        if let nx, let ny {
            let clampedX = min(max(CGFloat(nx), 0), 999)
            let clampedY = min(max(CGFloat(ny), 0), 999)
            let targetCocoaX = screenFrame.minX + (clampedX / 1000.0) * screenFrame.width
            let targetCocoaY = screenFrame.maxY - (clampedY / 1000.0) * screenFrame.height

            let belowY = targetCocoaY - reticleOffset - panelH
            let aboveY = targetCocoaY + reticleOffset
            let chosenY = (belowY >= visible.minY + margin) ? belowY : min(aboveY, visible.maxY - panelH - margin)

            let rawX = targetCocoaX - panelW / 2
            let chosenX = min(max(rawX, visible.minX + margin), max(visible.minX + margin, visible.maxX - panelW - margin))
            desiredOrigin = NSPoint(x: chosenX, y: chosenY)
        } else {
            desiredOrigin = NSPoint(
                x: visible.midX - panelW / 2,
                y: visible.maxY - panelH - 84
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
            if event.keyCode == 36 || event.keyCode == 76 { // Return / KP Enter
                self.onApprove?()
                return nil
            }
            if event.keyCode == 53 { // Escape
                self.onReject?()
                return nil
            }
            return event
        }

        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let code = event.keyCode
            guard code == 36 || code == 76 || code == 53 else { return }
            Task { @MainActor [weak self] in
                guard let self, self.isVisible else { return }
                if code == 36 || code == 76 {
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
