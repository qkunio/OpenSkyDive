import AppKit
import CoreGraphics
import SwiftUI

/// Borderless non-activating floating HUD panel hosting OpenAI Skydive's 3-state HUD
/// (`Control computer` idle bar <-> `Talk or type` voice bar <-> `Cloud-Orb + Status Pill`).
/// - Sets `becomesKeyOnlyIfNeeded = true` so clicking Orb, Waveform, Stop, Fold, or Minimize NEVER steals focus
///   or activates `OpenSkyDive`.
/// - Captures `previouslyActiveApp` (ignoring self) and restores focus via `restorePreviousAppFocus()` upon command
///   submission, `Esc` unfocus, or desktop actuation under `KeepFocusMode != .always`.
/// - Dynamically tracks the active display under the HUD/cursor (`currentDisplayID()`, `onActiveDisplayChanged`).
/// - Keeps default `sharingType = .readOnly` so screenshots capture the HUD cleanly while `ScreenCaptureService`
///   excludes our own PID via `SCContentFilter`.
/// - Strictly constrains `panel.frame.maxY <= safeTopBoundary - topScreenMargin` so the HUD NEVER overlaps
///   the macOS menu bar or MacBook Air/Pro display notch.
@MainActor
public final class FloatingHUDPanel: NSPanel, NSWindowDelegate {
    public enum LayoutMetrics {
        /// Transparent top buffer inside the NSPanel. Places the visible capsule & Compact Orb cleanly
        /// `12pt` below the macOS menu bar / MacBook notch while giving full unclipped clearance for the
        /// hover `×` badge (`y: -5`), Liquid Glass specular rim/glow, and Compact Orb atmospheric halo.
        public static let topPadding: CGFloat = 12
        public static let bottomPadding: CGFloat = 24
        public static let horizontalPadding: CGFloat = 24
        /// Strict vertical clearance below `min(visibleFrame.maxY, frame.maxY - safeAreaInsets.top)`.
        /// Combined with `topPadding` (`12pt`), the visible HUD top edge always sits cleanly `12pt`
        /// beneath the menu bar / notch while `panel.frame.maxY` stays strictly outside the menu bar.
        public static let topScreenMargin: CGFloat = 0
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
    public var onActiveDisplayChanged: ((CGDirectDisplayID) -> Void)?

    private weak var previouslyActiveApp: NSRunningApplication?
    private var hostingView: NSHostingView<AnyView>?
    private var programmaticMoveCount: Int = 0
    private var isResizingInProgress: Bool = false
    private var pendingResizeRequest: (size: CGSize, animated: Bool)?
    private var lastRequestedContentSize: CGSize = .zero
    private var lastReportedDisplayID: CGDirectDisplayID = 0
    private var dragSnapTask: Task<Void, Never>?

    nonisolated(unsafe) private var screenObserver: NSObjectProtocol?
    nonisolated(unsafe) private var workspaceAppObserver: NSObjectProtocol?

    public init<Content: View>(rootView: Content) {
        let initialWidth = DesignTokens.Geometry.idleBarWidth + LayoutMetrics.horizontalPadding * 2
        let initialHeight = DesignTokens.Geometry.compactBarHeight + LayoutMetrics.topPadding + LayoutMetrics.bottomPadding
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: initialWidth, height: initialHeight),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        configureWindowProperties()
        delegate = self
        capturePreviouslyActiveAppIfNeeded()
        installObservers()
        setRootView(rootView)
        snapToAnchor(.topCenter, on: screenContainingCursor(), animated: false)
    }

    deinit {
        dragSnapTask?.cancel()
        if let observer = screenObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let appObserver = workspaceAppObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(appObserver)
        }
    }

    private func configureWindowProperties() {
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = true
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        isFloatingPanel = true
        // Non-activating click behavior: clicking Orb, Waveform, Stop, Fold, or Minimize NEVER steals app focus!
        becomesKeyOnlyIfNeeded = true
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

    private func installObservers() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleScreenParametersDidChange()
            }
        }

        workspaceAppObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let activatedApp = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            Task { @MainActor [weak self] in
                guard let self, let app = activatedApp else { return }
                if app.bundleIdentifier != Bundle.main.bundleIdentifier {
                    self.previouslyActiveApp = app
                }
            }
        }
    }

    public func setRootView<Content: View>(_ view: Content) {
        let wrapped = AnyView(view)
        if let hosting = hostingView {
            hosting.rootView = wrapped
        } else {
            let hosting = NSHostingView(rootView: wrapped)
            hosting.wantsLayer = true
            hosting.layer?.backgroundColor = NSColor.clear.cgColor
            // We manage exact top-pinned window sizing via `resizeKeepingTopPinned(to:)` driven by SwiftUI's
            // `onGeometryChange`, so disable AppKit auto-resizing constraints that can fight `maxY` pinning.
            hosting.sizingOptions = []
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

    // MARK: - Focus Management & Non-Intrusive Activation

    private func capturePreviouslyActiveAppIfNeeded() {
        guard let frontmost = NSWorkspace.shared.frontmostApplication,
              frontmost.bundleIdentifier != Bundle.main.bundleIdentifier else {
            return
        }
        previouslyActiveApp = frontmost
    }

    /// Explicitly activates the panel for text entry while preserving the previously active macOS application
    /// so focus can be restored cleanly once the user submits a command or desktop actuation begins.
    public func activateForTextInput() {
        capturePreviouslyActiveAppIfNeeded()
        allowsKeyInput = true
        NSApp.activate()
        makeKeyAndOrderFront(nil)
    }

    /// Yields text focus and re-activates the previously focused macOS application without hiding the floating HUD.
    public func restorePreviousAppFocus(force: Bool = false) {
        guard force || isKeyWindow || NSApp.isActive else { return }
        makeFirstResponder(nil)
        resignKey()

        if let prev = previouslyActiveApp,
           !prev.isTerminated,
           prev.bundleIdentifier != Bundle.main.bundleIdentifier {
            prev.activate()
        } else {
            NSApp.deactivate()
        }

        if isVisible {
            orderFrontRegardless()
        }
    }

    public func presentAndFocus(focusTextInput: Bool = true) {
        capturePreviouslyActiveAppIfNeeded()
        // Re-measure SwiftUI content BEFORE anchoring so state changes while hidden never clip.
        updateSizeFittingContent(animated: false)
        if !isVisible {
            let targetScreen = screenContainingCursor() ?? preferredScreen(for: frame)
            snapToAnchor(currentAnchor == .custom ? .topCenter : currentAnchor, on: targetScreen, animated: false)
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
        notifyActiveDisplayIfChanged()
        // Catch any deferred SwiftUI Observation layout update right after ordering onto screen.
        Task { @MainActor [weak self] in
            self?.updateSizeFittingContent(animated: false)
        }
    }

    public func minimize() {
        let hadFocus = isKeyWindow || NSApp.isActive
        orderOut(nil)
        if hadFocus {
            restorePreviousAppFocus(force: true)
        }
        onWindowDidCloseOrHide?()
    }

    public func toggleVisibility(focusTextInput: Bool = true) {
        if isVisible {
            minimize()
        } else {
            presentAndFocus(focusTextInput: focusTextInput)
        }
    }

    // MARK: - Dynamic Active Display Tracking

    public func currentDisplayID() -> CGDirectDisplayID {
        if let screen = preferredScreen(for: frame),
           let displayID = Self.displayID(for: screen) {
            return displayID
        }
        if let cursorScreen = screenContainingCursor(),
           let displayID = Self.displayID(for: cursorScreen) {
            return displayID
        }
        return CGMainDisplayID()
    }

    public static func displayID(for screen: NSScreen) -> CGDirectDisplayID? {
        guard let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        let id = CGDirectDisplayID(num.uint32Value)
        return id != 0 ? id : nil
    }

    private func notifyActiveDisplayIfChanged() {
        let displayID = currentDisplayID()
        guard displayID != 0, displayID != lastReportedDisplayID else { return }
        lastReportedDisplayID = displayID
        onActiveDisplayChanged?(displayID)
    }

    // MARK: - Top-Pinned Dynamic Sizing & Snapping

    /// Resizes the panel to `targetSize` while strictly pinning the TOP edge (`maxY`), so growing
    /// content (Welcome Card, live captions, transcript drawer, error pill) ALWAYS expands downward
    /// and NEVER pushes the HUD bar up into the macOS menu bar or display notch.
    public func resizeKeepingTopPinned(to targetSize: CGSize, animated: Bool = false) {
        let newWidth = ceil(targetSize.width)
        let newHeight = ceil(targetSize.height)
        guard newWidth > 10, newHeight > 10 else { return }

        if isResizingInProgress {
            pendingResizeRequest = (CGSize(width: newWidth, height: newHeight), animated)
            return
        }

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

        if let pending = pendingResizeRequest {
            pendingResizeRequest = nil
            resizeKeepingTopPinned(to: pending.size, animated: pending.animated)
        }
    }

    public func updateSizeFittingContent(animated: Bool = true) {
        guard !isResizingInProgress else { return }
        if lastRequestedContentSize.width > 10, lastRequestedContentSize.height > 10 {
            resizeKeepingTopPinned(to: lastRequestedContentSize, animated: animated)
            return
        }
        if let hosting = hostingView, !hosting.inLiveResize {
            let fitting = hosting.fittingSize
            if fitting.width > 10, fitting.height > 10 {
                resizeKeepingTopPinned(to: fitting, animated: animated)
            }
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
        notifyActiveDisplayIfChanged()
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

    private func screenContainingCursor() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouseLocation) }
    }

    private func preferredScreen(for rect: NSRect, explicit: NSScreen? = nil) -> NSScreen? {
        if let explicit { return explicit }
        let center = NSPoint(x: rect.midX, y: rect.midY)
        if let match = NSScreen.screens.first(where: { $0.frame.contains(center) }) {
            return match
        }
        return self.screen ?? screenContainingCursor() ?? NSScreen.main ?? NSScreen.screens.first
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

    private func handleScreenParametersDidChange() {
        if currentAnchor != .custom {
            snapToAnchor(currentAnchor, animated: false)
        } else {
            let clamped = clampedToScreen(frame)
            if clamped != frame {
                applyFrame(clamped, animated: false)
            }
        }
        notifyActiveDisplayIfChanged()
    }

    // MARK: - NSWindowDelegate (Reliable Drag-End Snapping & Multi-Display Tracking)

    public func windowDidMove(_ notification: Notification) {
        notifyActiveDisplayIfChanged()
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
            notifyActiveDisplayIfChanged()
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
