import AppKit
import OpenSkyDiveCore
import SwiftUI

/// Standard active macOS Window (`520×600pt`) for OpenSkyDive's 4-step First-Launch Onboarding.
/// Uses a real `.titled` window under `NSApplication.ActivationPolicy.regular` so all native controls,
/// key fields, and buttons render with full active macOS blue focus state.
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
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = L10n.t("欢迎使用 OpenSkyDive", "Welcome to OpenSkyDive")
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isMovableByWindowBackground = true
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
    }

    public func windowWillClose(_ notification: Notification) {
        onClose?()
    }
}
