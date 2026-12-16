import AppKit
import OpenSkyDiveCore
import SwiftUI

/// Resizable native macOS Settings Window (`540×680pt`, min `500×560pt`) for OpenSkyDive (`⌘,` / `•••` / Menu Bar / Dock).
/// Uses a standard active `NSWindow` under `NSApplication.ActivationPolicy.regular` so native macOS controls,
/// shortcut recorders, and focus rings render cleanly in both Light and Dark appearances.
@MainActor
public final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?

    public var isVisible: Bool {
        window?.isVisible ?? false
    }

    public func show<Content: View>(rootView: Content) {
        if let existing = window {
            existing.contentView = NSHostingView(rootView: AnyView(rootView))
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = L10n.t("OpenSkyDive 设置", "OpenSkyDive Settings")
        win.titleVisibility = .visible
        win.titlebarAppearsTransparent = false
        win.toolbarStyle = .unified
        win.minSize = NSSize(width: 500, height: 560)
        win.maxSize = NSSize(width: 820, height: 1200)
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
        // Release SwiftUI SettingsView immediately when hidden so its orb/elapsed timers consume 0% background CPU.
        window?.contentView = NSView()
    }

    public func windowWillClose(_ notification: Notification) {
        window?.contentView = NSView()
    }
}
