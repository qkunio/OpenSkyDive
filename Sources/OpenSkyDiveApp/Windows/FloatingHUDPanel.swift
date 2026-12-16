import AppKit
import SwiftUI

/// Borderless floating HUD panel hosting OpenAI Skydive's dual-mode HUD (`Talk or type` bar <-> `Cloud-Orb + Status Pill`).
/// - Keeps default `sharingType = .readOnly` (never `.none`) so macOS screenshots capture the HUD cleanly while
///   `ScreenCaptureService` excludes our own PID via `SCContentFilter`.
/// - Uses `NSWindowDelegate` (`windowDidMove`) with drag-end detection to snap cleanly to Top-Left / Top-Center / Top-Right.
/// - Activates the app properly when focusing text input or summoning via `⌃Space` so typing works on the very first keystroke.
@MainActor
public final class FloatingHUDPanel: NSPanel, NSWindowDelegate {
    public enum DockAnchor: Sendable, Equatable {
        case topCenter
        case topLeft
        case topRight
        case custom
    }

    public var allowsKeyInput: Bool = true
    public private(set) var currentAnchor: DockAnchor = .topCenter
    public var onWindowDidCloseOrHide: (() -> Void)?

    private var hostingView: NSHostingView<AnyView>?
    private var isProgrammaticMove: Bool = false
    private var dragSnapTask: Task<Void, Never>?

    public init<Content: View>(rootView: Content) {
        let initialWidth = DesignTokens.Geometry.expandedBarWidth + DesignTokens.Geometry.panelShadowPaddingH * 2
        let initialHeight = DesignTokens.Geometry.expandedBarHeight + DesignTokens.Geometry.panelShadowPaddingV * 2
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: initialWidth, height: initialHeight),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        configureWindowProperties()
        delegate = self
        setRootView(rootView)
        snapToAnchor(.topCenter, animated: false)
    }

    deinit {
        dragSnapTask?.cancel()
    }

    private func configureWindowProperties() {
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = true
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = false
        acceptsMouseMovedEvents = true
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)
        collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle
        ]
        // Keep default `sharingType = .readOnly` so Cmd+Shift+4 and QA verification screenshots see the HUD cleanly.
        sharingType = .readOnly
    }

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
        updateSizeFittingContent(animated: false)
    }

    public override var canBecomeKey: Bool {
        allowsKeyInput
    }

    public override var canBecomeMain: Bool {
        false
    }

    /// Explicitly activates the application and promotes the HUD panel to key window so text fields accept the very first keystroke.
    public func activateForTextInput() {
        allowsKeyInput = true
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
    }

    public func presentAndFocus(focusTextInput: Bool = true) {
        if !isVisible {
            snapToAnchor(currentAnchor == .custom ? .topCenter : currentAnchor, animated: false)
        }
        if focusTextInput {
            activateForTextInput()
        } else {
            orderFrontRegardless()
        }
    }

    public func minimize() {
        orderOut(nil)
        onWindowDidCloseOrHide?()
    }

    public func toggleVisibility(focusTextInput: Bool = true) {
        if isVisible {
            minimize()
        } else {
            presentAndFocus(focusTextInput: focusTextInput)
        }
    }

    public func updateSizeFittingContent(animated: Bool = true) {
        guard let hosting = hostingView else { return }
        hosting.layoutSubtreeIfNeeded()
        let fitting = hosting.fittingSize
        guard fitting.width > 10, fitting.height > 10 else { return }

        let currentFrame = frame
        let newWidth = ceil(fitting.width)
        let newHeight = ceil(fitting.height)
        guard abs(currentFrame.width - newWidth) > 0.5 || abs(currentFrame.height - newHeight) > 0.5 else { return }

        // Keep horizontal center and visual top edge steady as sub-pills or compact/expanded modes animate.
        let newX = currentFrame.midX - newWidth / 2
        let newY = currentFrame.maxY - newHeight
        let target = clampedToScreen(NSRect(x: newX, y: newY, width: newWidth, height: newHeight))

        isProgrammaticMove = true
        if animated {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                animator().setFrame(target, display: true)
            }, completionHandler: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.isProgrammaticMove = false
                }
            })
        } else {
            setFrame(target, display: true)
            isProgrammaticMove = false
        }
    }

    public func snapToAnchor(_ anchor: DockAnchor, on targetScreen: NSScreen? = nil, animated: Bool = true) {
        let screen = targetScreen ?? self.screen ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return }
        let visible = screen.visibleFrame
        let padH = DesignTokens.Geometry.panelShadowPaddingH
        let padV = DesignTokens.Geometry.panelShadowPaddingV
        let margin = DesignTokens.Geometry.screenEdgeMargin
        let size = frame.size

        // Position the *visual* pill `margin` pt cleanly beneath the macOS menu bar while allowing transparent shadow padding above it.
        let topAnchorY = visible.maxY + padV - margin - size.height

        let origin: NSPoint
        switch anchor {
        case .topCenter:
            origin = NSPoint(x: visible.midX - size.width / 2, y: topAnchorY)
        case .topLeft:
            origin = NSPoint(x: visible.minX - padH + margin, y: topAnchorY)
        case .topRight:
            origin = NSPoint(x: visible.maxX + padH - margin - size.width, y: topAnchorY)
        case .custom:
            origin = clampedToScreen(frame).origin
        }

        currentAnchor = anchor
        let target = clampedToScreen(NSRect(origin: origin, size: size))
        isProgrammaticMove = true
        if animated {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.24
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                animator().setFrame(target, display: true)
            }, completionHandler: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.isProgrammaticMove = false
                }
            })
        } else {
            setFrame(target, display: true)
            isProgrammaticMove = false
        }
    }

    // MARK: - NSWindowDelegate (Reliable Drag-End Snapping)

    public func windowDidMove(_ notification: Notification) {
        guard !isProgrammaticMove else { return }
        dragSnapTask?.cancel()
        dragSnapTask = Task { @MainActor [weak self] in
            // Wait until mouse drag settles (button released + brief debounce)
            while !Task.isCancelled {
                if NSEvent.pressedMouseButtons == 0 {
                    try? await Task.sleep(nanoseconds: 90_000_000)
                    if !Task.isCancelled && NSEvent.pressedMouseButtons == 0 {
                        self?.snapAfterUserDrag()
                    }
                    return
                }
                try? await Task.sleep(nanoseconds: 45_000_000)
            }
        }
    }

    private func snapAfterUserDrag() {
        guard let screen = self.screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        let padH = DesignTokens.Geometry.panelShadowPaddingH
        let padV = DesignTokens.Geometry.panelShadowPaddingV
        let margin = DesignTokens.Geometry.screenEdgeMargin
        let topAnchorY = visible.maxY + padV - margin - frame.height

        let visualTop = frame.maxY - padV
        let distanceFromTopBar = abs(visible.maxY - visualTop)

        // If dragged anywhere near the upper display edge, snap neatly to Top-Left / Top-Center / Top-Right.
        if distanceFromTopBar <= 140 {
            let candidates: [(DockAnchor, CGFloat)] = [
                (.topLeft, visible.minX - padH + margin),
                (.topCenter, visible.midX - frame.width / 2),
                (.topRight, visible.maxX + padH - margin - frame.width)
            ]
            let closest = candidates.min(by: { abs(frame.origin.x - $0.1) < abs(frame.origin.x - $1.1) })
            if let anchor = closest?.0 {
                snapToAnchor(anchor, on: screen, animated: true)
                return
            }
        }

        // Also snap if within threshold of exact top anchor points
        let exactCandidates: [(DockAnchor, NSPoint)] = [
            (.topLeft, NSPoint(x: visible.minX - padH + margin, y: topAnchorY)),
            (.topCenter, NSPoint(x: visible.midX - frame.width / 2, y: topAnchorY)),
            (.topRight, NSPoint(x: visible.maxX + padH - margin - frame.width, y: topAnchorY))
        ]
        if let hit = exactCandidates.min(by: {
            hypot(frame.origin.x - $0.1.x, frame.origin.y - $0.1.y) < hypot(frame.origin.x - $1.1.x, frame.origin.y - $1.1.y)
        }), hypot(frame.origin.x - hit.1.x, frame.origin.y - hit.1.y) < 88 {
            snapToAnchor(hit.0, on: screen, animated: true)
        } else {
            currentAnchor = .custom
            let clamped = clampedToScreen(frame)
            if clamped != frame {
                isProgrammaticMove = true
                setFrame(clamped, display: true, animate: true)
                isProgrammaticMove = false
            }
        }
    }

    private func clampedToScreen(_ rect: NSRect) -> NSRect {
        guard let screen = self.screen ?? NSScreen.main ?? NSScreen.screens.first else { return rect }
        let visible = screen.visibleFrame
        let full = screen.frame
        let padH = DesignTokens.Geometry.panelShadowPaddingH
        let padV = DesignTokens.Geometry.panelShadowPaddingV
        let inset: CGFloat = 6

        let minX = visible.minX - padH + inset
        let maxX = max(minX, visible.maxX + padH - inset - rect.width)
        let minY = visible.minY - padV + inset
        // Allow transparent top shadow padding into the menu bar region without exceeding display top.
        let maxY = max(minY, min(full.maxY, visible.maxY + padV) - rect.height)
        return NSRect(
            x: min(max(rect.origin.x, minX), maxX),
            y: min(max(rect.origin.y, minY), maxY),
            width: rect.width,
            height: rect.height
        )
    }
}
