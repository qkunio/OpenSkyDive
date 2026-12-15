import AppKit
import SwiftUI

/// Borderless, non-activating floating pill panel (`level = .screenSaver + 1`, `sharingType = .none`).
/// - Clicks in pill mode never steal focus from the active target macOS application (`canBecomeKey = false`).
/// - Expanding the inline text bar flips `allowsKeyInput = true` so typing works immediately without moving windows.
/// - Supports smooth drag-to-reposition with magnetic edge snapping to top-center, top-left, top-right, or bottom-center.
@MainActor
public final class FloatingCapsulePanel: NSPanel {
    public enum DockAnchor: Sendable {
        case topCenter
        case topLeft
        case topRight
        case bottomCenter
        case custom
    }

    public var allowsKeyInput: Bool = false {
        didSet {
            if allowsKeyInput {
                makeKeyAndOrderFront(nil)
            } else if isKeyWindow {
                resignKey()
            }
        }
    }

    public private(set) var currentAnchor: DockAnchor = .topCenter
    private var hostingView: NSHostingView<AnyView>?

    public init<Content: View>(rootView: Content) {
        let initialRect = NSRect(x: 0, y: 0, width: 340, height: DesignTokens.Geometry.capsuleHeight)
        super.init(
            contentRect: initialRect,
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        configureWindowProperties()
        setRootView(rootView)
        snapToAnchor(.topCenter, animated: false)
    }

    private func configureWindowProperties() {
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = true
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        acceptsMouseMovedEvents = true
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle
        ]
        // Defense-in-depth so ScreenCaptureKit never mirrors the capsule back to Gemini 4 Live.
        sharingType = .none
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

    public func updateSizeFittingContent(animated: Bool = true) {
        guard let hosting = hostingView else { return }
        hosting.layoutSubtreeIfNeeded()
        let fitting = hosting.fittingSize
        guard fitting.width > 10, fitting.height > 10 else { return }

        let currentFrame = frame
        let newWidth = ceil(fitting.width)
        let newHeight = ceil(fitting.height)
        guard abs(currentFrame.width - newWidth) > 0.5 || abs(currentFrame.height - newHeight) > 0.5 else { return }

        // Keep horizontal center and top-edge anchor steady as the text bar expands/collapses.
        let newX = currentFrame.midX - newWidth / 2
        let newY: CGFloat
        if currentAnchor == .bottomCenter {
            newY = currentFrame.minY
        } else {
            newY = currentFrame.maxY - newHeight
        }

        let target = clampedToScreen(NSRect(x: newX, y: newY, width: newWidth, height: newHeight))
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                animator().setFrame(target, display: true)
            }
        } else {
            setFrame(target, display: true)
        }
    }

    public func snapToAnchor(_ anchor: DockAnchor, on targetScreen: NSScreen? = nil, animated: Bool = true) {
        let screen = targetScreen ?? self.screen ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return }
        let visible = screen.visibleFrame
        let margin = DesignTokens.Geometry.screenEdgeMargin
        let size = frame.size

        let origin: NSPoint
        switch anchor {
        case .topCenter:
            origin = NSPoint(
                x: visible.midX - size.width / 2,
                y: visible.maxY - size.height - margin
            )
        case .topLeft:
            origin = NSPoint(
                x: visible.minX + margin,
                y: visible.maxY - size.height - margin
            )
        case .topRight:
            origin = NSPoint(
                x: visible.maxX - size.width - margin,
                y: visible.maxY - size.height - margin
            )
        case .bottomCenter:
            origin = NSPoint(
                x: visible.midX - size.width / 2,
                y: visible.minY + margin
            )
        case .custom:
            origin = clampedToScreen(frame).origin
        }

        currentAnchor = anchor
        let target = clampedToScreen(NSRect(origin: origin, size: size))
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.26
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                animator().setFrame(target, display: true)
            }
        } else {
            setFrame(target, display: true)
        }
    }

    public override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        snapToNearestMagneticEdgeIfClose()
    }

    private func snapToNearestMagneticEdgeIfClose() {
        guard let screen = self.screen ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        let margin = DesignTokens.Geometry.screenEdgeMargin
        let snapThreshold: CGFloat = 68

        let candidates: [(DockAnchor, NSPoint)] = [
            (.topCenter, NSPoint(x: visible.midX - frame.width / 2, y: visible.maxY - frame.height - margin)),
            (.topLeft, NSPoint(x: visible.minX + margin, y: visible.maxY - frame.height - margin)),
            (.topRight, NSPoint(x: visible.maxX - frame.width - margin, y: visible.maxY - frame.height - margin)),
            (.bottomCenter, NSPoint(x: visible.midX - frame.width / 2, y: visible.minY + margin))
        ]

        var best: (DockAnchor, CGFloat)?
        for (anchor, pt) in candidates {
            let dist = hypot(frame.origin.x - pt.x, frame.origin.y - pt.y)
            if dist < snapThreshold, best == nil || dist < best!.1 {
                best = (anchor, dist)
            }
        }

        if let (anchor, _) = best {
            snapToAnchor(anchor, on: screen, animated: true)
        } else {
            currentAnchor = .custom
            let clamped = clampedToScreen(frame)
            if clamped != frame {
                setFrame(clamped, display: true, animate: true)
            }
        }
    }

    private func clampedToScreen(_ rect: NSRect) -> NSRect {
        guard let screen = self.screen ?? NSScreen.main ?? NSScreen.screens.first else { return rect }
        let visible = screen.visibleFrame
        let inset: CGFloat = 8
        let minX = visible.minX + inset
        let maxX = max(minX, visible.maxX - rect.width - inset)
        let minY = visible.minY + inset
        let maxY = max(minY, visible.maxY - rect.height - inset)
        return NSRect(
            x: min(max(rect.origin.x, minX), maxX),
            y: min(max(rect.origin.y, minY), maxY),
            width: rect.width,
            height: rect.height
        )
    }

    public func toggleVisibility() {
        if isVisible {
            orderOut(nil)
        } else {
            orderFrontRegardless()
            snapToAnchor(currentAnchor == .custom ? .custom : currentAnchor, animated: false)
        }
    }
}
