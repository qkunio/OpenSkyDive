import AppKit
import OpenSkyDiveCore
import SwiftUI

/// Standard active macOS Window (`520×620pt`) for OpenSkyDive Settings (`⌘,` / `•••` / Menu Bar / Dock).
/// Using a real standard `NSWindow` under `NSApplication.ActivationPolicy.regular` guarantees every native
/// macOS Toggle switch renders vibrant active system blue (never inactive gray!).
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
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = L10n.t("OpenSkyDive 设置", "OpenSkyDive Settings")
        win.titleVisibility = .visible
        win.titlebarAppearsTransparent = false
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
}
