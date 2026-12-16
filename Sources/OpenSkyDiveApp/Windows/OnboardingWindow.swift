import AppKit
import OpenSkyDiveCore
import SwiftUI

/// Resizable native macOS First-Launch Onboarding Window (`540×720pt`, min `500×620pt`).
/// Uses a real `.titled` window under `NSApplication.ActivationPolicy.regular` with transparent titlebar
/// and `32pt` top safe clearance in `OnboardingView` so traffic lights never crowd content.
@MainActor
public final class OnboardingWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    public var onClose: (() -> Void)?

    public var isVisible: Bool {
        window?.isVisible ?? false
    }

    public func show<Content: View>(rootView: Content) {
        if let existing = window {
            existing.contentView = NSHostingView(rootView: AnyView(rootView))
            NSApp.activate(ignoringOtherApps: true)
            existing.center()
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = L10n.t("欢迎使用 OpenSkyDive", "Welcome to OpenSkyDive")
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isMovableByWindowBackground = true
        win.minSize = NSSize(width: 500, height: 620)
        win.maxSize = NSSize(width: 720, height: 860)
        win.isReleasedWhenClosed = false
        win.backgroundColor = NSColor.windowBackgroundColor
        win.delegate = self
        win.contentView = NSHostingView(rootView: AnyView(rootView))
        win.center()
        window = win

        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }

    public func close() {
        window?.orderOut(nil)
        // Tear down SwiftUI hosting hierarchy immediately so OnboardingView cancels its TCC polling `.task`
        // and stops animating its 6-puff hero orb while hidden (preventing 4x/sec TCC IPCs & ~30% background CPU).
        window?.contentView = NSView()
    }

    public func windowWillClose(_ notification: Notification) {
        window?.contentView = NSView()
        onClose?()
    }
}
