import AppKit
import SwiftUI

/// Borderless floating HUD panel hosting OpenAI Skydive's dual-mode HUD (`Talk or type` bar <-> `Cloud-Orb + Status Pill`).
/// - Keeps default `sharingType = .readOnly` (never `.none`) so macOS screenshots capture the HUD cleanly while
///   `ScreenCaptureService` excludes our own PID via `SCContentFilter`.
/// - Strictly constrains `panel.frame.maxY <= safeTopBoundary - topScreenMargin` so the HUD NEVER overlaps
///   the macOS menu bar or MacBook Air/Pro display notch.
/// - Dynamically resizes to exact SwiftUI content dimensions while ALWAYS pinning the top edge (`maxY`) so
///   expanding content (Welcome Card, status sub-pill, error banner) grows strictly downward with zero clipping.
/// - Uses `NSWindowDelegate` (`windowDidMove`) with drag-end detection to snap cleanly to Top-Left / Top-Center / Top-Right.
/// - Activates the app properly when focusing text input or summoning via `⌃Space` so typing works on the very first keystroke.
@MainActor
public final class FloatingHUDPanel: NSPanel, NSWindowDelegate {
    public enum LayoutMetrics {
        /// Modest top padding inside the transparent NSPanel. Shadows fall downward (`y: +8`), so `8pt`
        /// clears the hover `×` button (`y: -5`) while placing the visible blue bar `4 + 8 = 12pt`
        /// cleanly beneath the macOS menu bar & notch.
        public static let topPadding: CGFloat = 8
        public static let bottomPadding: CGFloat = 24
        public static let horizontalPadding: CGFloat = 24
        /// Strict vertical clearance below `min(visibleFrame.maxY, frame.maxY - safeAreaInsets.top)`.
        public static let topScreenMargin: CGFloat = 4
        /// Horizontal clearance between screen edge and visible HUD pill for `.topLeft` / `.topRight` anchors.
        public static let horizontalScreenMargin: CGFloat = 12
        /// Minimum bottom clearance from `screen.visibleFrame.minY`.
        public static let bottomScreenMargin: CGFloat = 6
    }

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
    private var programmaticMoveCount: Int = 0
    private var isResizingInProgress: Bool = false
    private var lastRequestedContentSize: CGSize = .zero
    private var dragSnapTask: Task<Void, Never>?

    public init<Content: View>(rootView: Content) {
        let initialWidth = DesignTokens.Geometry.expandedBarWidth + LayoutMetrics.horizontalPadding * 2
        let initialHeight = DesignTokens.Geometry.expandedBarHeight + LayoutMetrics.topPadding + LayoutMetrics.bottomPadding
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: initialWidth, height: initialHeight),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        configureWindowProperties()
        delegate = self
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleScreenParametersDidChange(_:)),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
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
        // Floats above SpatialOverlayPanel (.screenSaver) & InteractiveOverlayCardPanel (.screenSaver + 1),
        // while staying strictly below screen.visibleFrame.maxY so it NEVER fights the macOS menu bar or notch.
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
            hosting.autoresizingMask = [.width, .height]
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

    public override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        clampedToScreen(frameRect, on: screen)
    }

    /// Explicitly activates the application and promotes the HUD panel to key window so text fields accept the very first keystroke.
    public func activateForTextInput() {
        allowsKeyInput = true
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
    }

    public func presentAndFocus(focusTextInput: Bool = true) {
        // Re-measure SwiftUI content BEFORE anchoring so state changes while hidden (e.g. Welcome Card after onboarding)
        // never present with a stale clipped panel height.
        updateSizeFittingContent(animated: false)
        if !isVisible {
            snapToAnchor(currentAnchor == .custom ? .topCenter : currentAnchor, animated: false)
        } else {
            let clamped = clampedToScreen(frame)
            if clamped != frame {
                applyFrame(clamped, animated: false)
            }
        }
        if focusTextInput {
            activateForTextInput()
        } else {
            orderFrontRegardless()
        }
        // Catch any deferred SwiftUI Observation layout update right after ordering onto screen.
        Task { @MainActor [weak self] in
            self?.updateSizeFittingContent(animated: false)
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

    /// Resizes the panel to `targetSize` while strictly pinning the TOP edge (`maxY`), so growing
    /// content (Welcome Card, status sub-pill, error banner) ALWAYS expands downward and NEVER
    /// pushes the HUD bar up into the macOS menu bar or display notch.
    public func resizeKeepingTopPinned(to targetSize: CGSize, animated: Bool = false) {
        guard !isResizingInProgress else { return }
        let newWidth = ceil(targetSize.width)
        let newHeight = ceil(targetSize.height)
        guard newWidth > 10, newHeight > 10 else { return }

        lastRequestedContentSize = CGSize(width: newWidth, height: newHeight)

        let currentFrame = frame
        let screen = preferredScreen(for: currentFrame)

        let newX: CGFloat
        if let screen {
            newX = anchorOriginX(
                for: currentAnchor,
                width: newWidth,
                on: screen,
                fallbackMidX: currentFrame.midX
            )
        } else {
            newX = currentFrame.midX - newWidth / 2
        }

        // Always pin TOP edge (maxY) so height growth expands strictly DOWNWARD.
        let pinnedMaxY: CGFloat
        if let screen {
            let maxTopY = maxPanelTopY(for: screen)
            switch currentAnchor {
            case .topCenter, .topLeft, .topRight:
                pinnedMaxY = maxTopY
            case .custom:
                pinnedMaxY = min(currentFrame.maxY, maxTopY)
            }
        } else {
            pinnedMaxY = currentFrame.maxY
        }

        let candidate = NSRect(
            x: newX,
            y: pinnedMaxY - newHeight,
            width: newWidth,
            height: newHeight
        )
        let target = clampedToScreen(candidate, on: screen)

        guard abs(currentFrame.origin.x - target.origin.x) > 0.5
            || abs(currentFrame.origin.y - target.origin.y) > 0.5
            || abs(currentFrame.width - target.width) > 0.5
            || abs(currentFrame.height - target.height) > 0.5 else {
            return
        }

        // Never lag behind when growing (or while hidden) so SwiftUI cards & shadows NEVER clip mid-frame!
        let isGrowing = target.height > currentFrame.height + 0.5 || target.width > currentFrame.width + 0.5
        let shouldAnimate = animated && isVisible && !isGrowing

        isResizingInProgress = true
        applyFrame(target, animated: shouldAnimate, duration: 0.18)
        isResizingInProgress = false
    }

    public func updateSizeFittingContent(animated: Bool = true) {
        guard let hosting = hostingView else { return }
        hosting.needsLayout = true
        hosting.layoutSubtreeIfNeeded()
        let fitting = hosting.fittingSize
        if fitting.width > 10, fitting.height > 10 {
            resizeKeepingTopPinned(to: fitting, animated: animated)
        } else if lastRequestedContentSize.width > 10, lastRequestedContentSize.height > 10 {
            resizeKeepingTopPinned(to: lastRequestedContentSize, animated: animated)
        }
    }

    public func snapToAnchor(_ anchor: DockAnchor, on targetScreen: NSScreen? = nil, animated: Bool = true) {
        guard let screen = preferredScreen(for: frame, explicit: targetScreen) else { return }
        let size = frame.size
        let topAnchorY = topAnchorOriginY(forHeight: size.height, on: screen)
        let originX = anchorOriginX(for: anchor, width: size.width, on: screen, fallbackMidX: frame.midX)

        let candidate: NSRect
        switch anchor {
        case .topCenter, .topLeft, .topRight:
            candidate = NSRect(x: originX, y: topAnchorY, width: size.width, height: size.height)
        case .custom:
            candidate = frame
        }

        currentAnchor = anchor
        let target = clampedToScreen(candidate, on: screen)
        applyFrame(target, animated: animated, duration: 0.24)
    }

    // MARK: - Frame Application & Screen Geometry

    private func applyFrame(_ target: NSRect, animated: Bool, duration: TimeInterval = 0.22) {
        programmaticMoveCount += 1
        if animated {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = duration
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                animator().setFrame(target, display: true)
            }, completionHandler: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.programmaticMoveCount = max(0, self.programmaticMoveCount - 1)
                }
            })
        } else {
            setFrame(target, display: true)
            programmaticMoveCount = max(0, programmaticMoveCount - 1)
        }
    }

    private func preferredScreen(for rect: NSRect, explicit: NSScreen? = nil) -> NSScreen? {
        if let explicit { return explicit }
        let center = NSPoint(x: rect.midX, y: rect.midY)
        if let match = NSScreen.screens.first(where: { $0.frame.contains(center) }) {
            return match
        }
        return self.screen ?? NSScreen.main ?? NSScreen.screens.first
    }

    /// Exact Y coordinate of the bottom edge of the menu bar / display notch (whichever is lower).
    private func safeTopBoundary(for screen: NSScreen) -> CGFloat {
        min(screen.visibleFrame.maxY, screen.frame.maxY - screen.safeAreaInsets.top)
    }

    /// Strict upper limit for `panel.frame.maxY` so the entire `NSPanel` sits strictly inside `screen.visibleFrame`.
    private func maxPanelTopY(for screen: NSScreen) -> CGFloat {
        safeTopBoundary(for: screen) - LayoutMetrics.topScreenMargin
    }

    private func topAnchorOriginY(forHeight height: CGFloat, on screen: NSScreen) -> CGFloat {
        maxPanelTopY(for: screen) - height
    }

    private func anchorOriginX(
        for anchor: DockAnchor,
        width: CGFloat,
        on screen: NSScreen,
        fallbackMidX: CGFloat
    ) -> CGFloat {
        let visible = screen.visibleFrame
        let padH = LayoutMetrics.horizontalPadding
        let marginH = LayoutMetrics.horizontalScreenMargin
        switch anchor {
        case .topCenter:
            return visible.midX - width / 2
        case .topLeft:
            return visible.minX - padH + marginH
        case .topRight:
            return visible.maxX + padH - marginH - width
        case .custom:
            return fallbackMidX - width / 2
        }
    }

    @objc private func handleScreenParametersDidChange(_ notification: Notification) {
        if currentAnchor != .custom {
            snapToAnchor(currentAnchor, animated: false)
        } else {
            let clamped = clampedToScreen(frame)
            if clamped != frame {
                applyFrame(clamped, animated: false)
            }
        }
    }

    // MARK: - NSWindowDelegate (Reliable Drag-End Snapping)

    public func windowDidMove(_ notification: Notification) {
        guard programmaticMoveCount == 0 else { return }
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
        guard let screen = preferredScreen(for: frame) else { return }
        let visible = screen.visibleFrame
        let padH = LayoutMetrics.horizontalPadding
        let marginH = LayoutMetrics.horizontalScreenMargin
        let topAnchorY = topAnchorOriginY(forHeight: frame.height, on: screen)
        let distanceFromTopBar = abs(maxPanelTopY(for: screen) - frame.maxY)

        // If dragged anywhere near the upper display edge, snap neatly to Top-Left / Top-Center / Top-Right.
        if distanceFromTopBar <= 140 {
            let candidates: [(DockAnchor, CGFloat)] = [
                (.topLeft, visible.minX - padH + marginH),
                (.topCenter, visible.midX - frame.width / 2),
                (.topRight, visible.maxX + padH - marginH - frame.width)
            ]
            if let anchor = candidates.min(by: { abs(frame.origin.x - $0.1) < abs(frame.origin.x - $1.1) })?.0 {
                snapToAnchor(anchor, on: screen, animated: true)
                return
            }
        }

        // Also snap if within threshold of exact top anchor points
        let exactCandidates: [(DockAnchor, NSPoint)] = [
            (.topLeft, NSPoint(x: visible.minX - padH + marginH, y: topAnchorY)),
            (.topCenter, NSPoint(x: visible.midX - frame.width / 2, y: topAnchorY)),
            (.topRight, NSPoint(x: visible.maxX + padH - marginH - frame.width, y: topAnchorY))
        ]
        if let hit = exactCandidates.min(by: {
            hypot(frame.origin.x - $0.1.x, frame.origin.y - $0.1.y) < hypot(frame.origin.x - $1.1.x, frame.origin.y - $1.1.y)
        }), hypot(frame.origin.x - hit.1.x, frame.origin.y - hit.1.y) < 88 {
            snapToAnchor(hit.0, on: screen, animated: true)
        } else {
            currentAnchor = .custom
            let clamped = clampedToScreen(frame, on: screen)
            if clamped != frame {
                applyFrame(clamped, animated: true, duration: 0.2)
            }
        }
    }

    private func clampedToScreen(_ rect: NSRect, on explicitScreen: NSScreen? = nil) -> NSRect {
        guard let screen = preferredScreen(for: rect, explicit: explicitScreen) else { return rect }
        let visible = screen.visibleFrame
        let padH = LayoutMetrics.horizontalPadding
        let inset: CGFloat = 6

        let minX = visible.minX - padH + inset
        let maxX = max(minX, visible.maxX + padH - inset - rect.width)

        // Strictly keep panel.frame.maxY <= safeTopBoundary - topScreenMargin so the HUD NEVER overlaps
        // the macOS menu bar or notch on any MacBook Air/Pro display.
        let maxOriginY = maxPanelTopY(for: screen) - rect.height
        let minOriginY = visible.minY - LayoutMetrics.bottomPadding + LayoutMetrics.bottomScreenMargin
        let clampedY: CGFloat
        if maxOriginY >= minOriginY {
            clampedY = min(max(rect.origin.y, minOriginY), maxOriginY)
        } else {
            clampedY = maxOriginY
        }

        return NSRect(
            x: min(max(rect.origin.x, minX), maxX),
            y: clampedY,
            width: rect.width,
            height: rect.height
        )
    }
}
