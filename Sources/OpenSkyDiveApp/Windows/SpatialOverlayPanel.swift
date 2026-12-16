import AppKit
import CoreGraphics
import SwiftUI

/// Full-screen, 100% click-through transparent spatial overlay canvas (`ignoresMouseEvents = true`, `level = .screenSaver`).
/// Keeps default `sharingType = .readOnly` so user screenshots and QA captures show Skydive annotations cleanly while
/// `ScreenCaptureService` excludes OpenSkyDive's own PID via `SCContentFilter`.
@MainActor
public final class SpatialOverlayPanel: NSPanel {
    public private(set) var targetDisplayID: CGDirectDisplayID
    private var hostingView: NSHostingView<AnyView>?
    nonisolated(unsafe) private var screenObserver: NSObjectProtocol?

    public init<Content: View>(displayID: CGDirectDisplayID = CGMainDisplayID(), rootView: Content) {
        self.targetDisplayID = displayID
        let targetFrame = Self.cocoaFrame(for: displayID)

        super.init(
            contentRect: targetFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        configureWindowProperties()
        setRootView(rootView)
        installScreenParametersObserver()
    }

    deinit {
        if let observer = screenObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func configureWindowProperties() {
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isFloatingPanel = true
        level = .screenSaver
        collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle
        ]
        // Keep default `sharingType = .readOnly` — ScreenCaptureService already excludes our PID cleanly.
        sharingType = .readOnly
    }

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }

    public func setRootView<Content: View>(_ view: Content) {
        let wrapped = AnyView(view)
        if let hosting = hostingView {
            hosting.rootView = wrapped
        } else {
            let hosting = NSHostingView(rootView: wrapped)
            hosting.wantsLayer = true
            hosting.layer?.backgroundColor = NSColor.clear.cgColor
            hosting.autoresizingMask = [.width, .height]
            hosting.frame = NSRect(origin: .zero, size: frame.size)
            contentView = hosting
            hostingView = hosting
        }
    }

    public func attach(to displayID: CGDirectDisplayID) {
        guard displayID != 0 else { return }
        targetDisplayID = displayID
        syncFrameToDisplay()
    }

    public func updateDisplay(_ displayID: CGDirectDisplayID) {
        attach(to: displayID)
    }

    public func syncFrameToDisplay() {
        let targetFrame = Self.cocoaFrame(for: targetDisplayID)
        if frame != targetFrame {
            setFrame(targetFrame, display: true)
            hostingView?.frame = NSRect(origin: .zero, size: targetFrame.size)
        }
    }

    private func installScreenParametersObserver() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncFrameToDisplay()
            }
        }
    }

    public static func displayID(for screen: NSScreen) -> CGDirectDisplayID? {
        guard let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        let id = CGDirectDisplayID(num.uint32Value)
        return id != 0 ? id : nil
    }

    public static func screen(for displayID: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first { screen in
            Self.displayID(for: screen) == displayID
        }
    }

    public static func cocoaFrame(for displayID: CGDirectDisplayID) -> NSRect {
        if let match = screen(for: displayID) {
            return match.frame
        }
        return NSScreen.main?.frame ?? NSScreen.screens.first?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    }
}
