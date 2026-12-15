import AppKit
import Observation
import OpenSkyDiveCore
import SwiftUI

// MARK: - Main Application Entry Point

@main
public struct OpenSkyDiveApp: App {
    @NSApplicationDelegateAdaptor(OpenSkyDiveAppDelegate.self) private var appDelegate
    @State private var runtime = AppRuntimeController.shared

    public init() {}

    public var body: some Scene {
        MenuBarExtra {
            MenuBarMenuContent(runtime: runtime)
        } label: {
            Image(nsImage: menuBarImage)
                .accessibilityLabel("OpenSkyDive")
        }
        .menuBarExtraStyle(.menu)
    }

    private var menuBarImage: NSImage {
        let dotColor: NSColor?
        switch runtime.orchestrator.lifecycleState {
        case .idle:
            dotColor = nil
        case .connecting, .listening, .thinking:
            dotColor = NSColor(red: 0.055, green: 0.647, blue: 0.914, alpha: 1) // Sky Cyan
        case .acting:
            dotColor = NSColor(red: 0.231, green: 0.357, blue: 1.0, alpha: 1) // Electric Indigo
        case .guiding:
            dotColor = NSColor(red: 0.024, green: 0.714, blue: 0.831, alpha: 1) // Laser Cyan
        case .awaitingConfirmation, .yielded:
            dotColor = NSColor(red: 0.961, green: 0.620, blue: 0.043, alpha: 1) // Signal Amber
        case .aborted, .error:
            dotColor = NSColor(red: 0.937, green: 0.267, blue: 0.267, alpha: 1) // Signal Crimson
        }
        return MenuBarIconFactory.makeTemplateImage(activeDotColor: dotColor)
    }
}

// MARK: - AppKit Lifecycle Delegate

@MainActor
public final class OpenSkyDiveAppDelegate: NSObject, NSApplicationDelegate {
    public func applicationDidFinishLaunching(_ notification: Notification) {
        let runtime = AppRuntimeController.shared
        NSApp.setActivationPolicy(runtime.showDockIcon ? .regular : .accessory)
        runtime.bootstrap()
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        AppRuntimeController.shared.showCapsule()
        return true
    }

    public func applicationWillTerminate(_ notification: Notification) {
        AppRuntimeController.shared.shutdown()
    }
}

// MARK: - Central Runtime & Panel Coordinator

@Observable
@MainActor
public final class AppRuntimeController {
    public static let shared = AppRuntimeController()

    public let orchestrator: OpenSkyDiveOrchestrator
    public var edgeGlowEnabled: Bool = true
    public var isCapsuleVisible: Bool = true
    public var showDockIcon: Bool = false {
        didSet {
            guard showDockIcon != oldValue else { return }
            NSApp.setActivationPolicy(showDockIcon ? .regular : .accessory)
            if showDockIcon {
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }

    private var capsulePanel: FloatingCapsulePanel?
    private var overlayPanel: SpatialOverlayPanel?
    private var safetyConfirmPanel: SafetyConfirmPanel?
    private var isBootstrapped: Bool = false

    private init() {
        self.orchestrator = OpenSkyDiveOrchestrator(services: NativeServiceBundle.makeLive())
    }

    public func bootstrap() {
        guard !isBootstrapped else { return }
        isBootstrapped = true

        // 1. Full-screen click-through Spatial Overlay Panel (`level = .screenSaver`)
        let overlay = SpatialOverlayPanel(
            displayID: CGMainDisplayID(),
            rootView: SpatialOverlayContainer(runtime: self)
        )
        overlay.orderFrontRegardless()
        overlayPanel = overlay

        // 2. Floating Command Capsule Panel (`level = .screenSaver + 1`)
        let capsule = FloatingCapsulePanel(
            rootView: CommandCapsuleContainer(
                runtime: self,
                onTextExpansionChanged: { [weak self] expanded in
                    self?.capsulePanel?.allowsKeyInput = expanded
                },
                onLayoutChanged: { [weak self] in
                    self?.capsulePanel?.updateSizeFittingContent(animated: true)
                }
            )
        )
        capsule.orderFrontRegardless()
        capsulePanel = capsule
        isCapsuleVisible = true

        // 3. Dedicated interactive Safety Confirm Panel (`level = .screenSaver + 2`)
        let confirm = SafetyConfirmPanel(rootView: EmptyView())
        confirm.onApprove = { [weak self] in
            guard let self else { return }
            Task<Void, Never> { @MainActor in
                await self.orchestrator.approveConfirmation()
            }
        }
        confirm.onReject = { [weak self] in
            guard let self else { return }
            Task<Void, Never> { @MainActor in
                await self.orchestrator.rejectConfirmation()
            }
        }
        safetyConfirmPanel = confirm

        // 4. Global Control+Space Hotkey Callback
        orchestrator.onToggleCapsuleHotkey = { [weak self] in
            self?.toggleCapsuleVisibility()
        }

        // 5. Observe `pendingConfirmation` to present / dismiss `SafetyConfirmPanel` right over target
        observePendingConfirmation()

        // 6. Start TCC refresh + global human-in-the-loop controls (`Control+Space`, `Escx2`, mouse yield)
        orchestrator.refreshPermissions()
        orchestrator.startMonitoringControls()
    }

    public func showCapsule() {
        guard let capsulePanel else { return }
        capsulePanel.orderFrontRegardless()
        isCapsuleVisible = true
    }

    public func toggleCapsuleVisibility() {
        guard let capsulePanel else { return }
        capsulePanel.toggleVisibility()
        isCapsuleVisible = capsulePanel.isVisible
    }

    public func snapCapsule(_ anchor: FloatingCapsulePanel.DockAnchor) {
        capsulePanel?.snapToAnchor(anchor, animated: true)
    }

    public func shutdown() {
        safetyConfirmPanel?.dismiss()
        capsulePanel?.orderOut(nil)
        overlayPanel?.orderOut(nil)
        Task<Void, Never> { @MainActor [orchestrator] in
            await orchestrator.stopSession()
        }
    }

    private func observePendingConfirmation() {
        withObservationTracking {
            syncSafetyConfirmPanel(with: orchestrator.pendingConfirmation)
        } onChange: { [weak self] in
            Task<Void, Never> { @MainActor [weak self] in
                self?.observePendingConfirmation()
            }
        }
    }

    private func syncSafetyConfirmPanel(with confirmation: PendingConfirmation?) {
        guard let confirmPanel = safetyConfirmPanel else { return }
        guard let confirmation else {
            confirmPanel.dismiss()
            return
        }

        confirmPanel.setRootView(
            SafetyConfirmView(
                confirmation: confirmation,
                onApprove: { [weak self] in
                    guard let self else { return }
                    Task<Void, Never> { @MainActor in
                        await self.orchestrator.approveConfirmation()
                    }
                },
                onReject: { [weak self] in
                    guard let self else { return }
                    Task<Void, Never> { @MainActor in
                        await self.orchestrator.rejectConfirmation()
                    }
                }
            )
        )
        confirmPanel.present(
            nearNormalizedX: confirmation.normalizedPoint?.x,
            y: confirmation.normalizedPoint?.y,
            displayID: CGMainDisplayID()
        )
    }
}

// MARK: - Reactive Panel Containers

private struct CommandCapsuleContainer: View {
    @Bindable var runtime: AppRuntimeController
    let onTextExpansionChanged: (Bool) -> Void
    let onLayoutChanged: () -> Void

    var body: some View {
        CommandCapsuleView(
            orchestrator: runtime.orchestrator,
            edgeGlowEnabled: $runtime.edgeGlowEnabled,
            showDockIcon: $runtime.showDockIcon,
            onTextExpansionChanged: onTextExpansionChanged,
            onLayoutChanged: onLayoutChanged
        )
    }
}

private struct SpatialOverlayContainer: View {
    let runtime: AppRuntimeController

    var body: some View {
        SpatialOverlayView(
            orchestrator: runtime.orchestrator,
            edgeGlowEnabled: runtime.edgeGlowEnabled
        )
    }
}

// MARK: - Menu Bar Quick Controls

private struct MenuBarMenuContent: View {
    @Bindable var runtime: AppRuntimeController

    private var statusTitle: String {
        switch runtime.orchestrator.lifecycleState {
        case .idle: return "Ready"
        case .connecting: return "Connecting"
        case .listening: return "Listening"
        case .thinking: return "Thinking"
        case .acting: return "Acting"
        case .guiding: return "Guiding"
        case .awaitingConfirmation: return "Awaiting Confirm"
        case .yielded: return "Yielded"
        case .aborted: return "Stopped"
        case .error: return "Error"
        }
    }

    var body: some View {
        Text("OpenSkyDive · \(statusTitle)")

        Divider()

        Button(runtime.isCapsuleVisible ? "Hide Capsule  ⌃Space" : "Show Capsule  ⌃Space") {
            runtime.toggleCapsuleVisibility()
        }

        if runtime.orchestrator.lifecycleState == .yielded {
            Button("Resume Control") {
                Task { await runtime.orchestrator.resumeFromYield() }
            }
        } else if runtime.orchestrator.lifecycleState.isSessionActive {
            Button("Stop Session  Esc×2") {
                Task { await runtime.orchestrator.emergencyStop() }
            }
        } else {
            Button("Start Session") {
                Task { await runtime.orchestrator.startSession() }
            }
        }

        Divider()

        Menu("Mode") {
            Button {
                Task { await runtime.orchestrator.setMode(.act) }
            } label: {
                Label("Act", systemImage: runtime.orchestrator.mode == .act ? "checkmark" : "cursorarrow.motionlines")
            }
            Button {
                Task { await runtime.orchestrator.setMode(.guide) }
            } label: {
                Label("Guide", systemImage: runtime.orchestrator.mode == .guide ? "checkmark" : "scope")
            }
            Button {
                Task { await runtime.orchestrator.setMode(.voice) }
            } label: {
                Label("Voice", systemImage: runtime.orchestrator.mode == .voice ? "checkmark" : "waveform")
            }
        }

        Menu("Snap Capsule") {
            Button("Top Center") { runtime.snapCapsule(.topCenter) }
            Button("Top Left") { runtime.snapCapsule(.topLeft) }
            Button("Top Right") { runtime.snapCapsule(.topRight) }
            Button("Bottom Center") { runtime.snapCapsule(.bottomCenter) }
        }

        Button(runtime.orchestrator.isDemoPreviewRunning ? "Stop Demo Preview" : "Demo Preview") {
            runtime.orchestrator.triggerDemoPreview()
        }

        if !runtime.orchestrator.overlayState.annotations.isEmpty {
            Button("Clear Annotations") {
                runtime.orchestrator.clearAnnotations()
            }
        }

        Divider()

        Toggle("Edge Glow", isOn: $runtime.edgeGlowEnabled)
        Toggle("Show Dock Icon", isOn: $runtime.showDockIcon)

        Divider()

        Button("Quit OpenSkyDive") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q", modifiers: [.command])
    }
}
