import AppKit
import CoreGraphics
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
            MenuBarPopoverView(runtime: runtime)
        } label: {
            Image(nsImage: menuBarImage)
                .accessibilityLabel("OpenSkyDive")
        }
        .menuBarExtraStyle(.window)
    }

    private var menuBarImage: NSImage {
        let orch = runtime.orchestrator
        let dotColor: NSColor?
        switch orch.lifecycleState {
        case .idle:
            dotColor = orch.isDemoPreviewRunning
                ? NSColor(red: 0.16, green: 0.54, blue: 1.0, alpha: 1)
                : nil
        case .connecting:
            dotColor = NSColor(red: 0.055, green: 0.647, blue: 0.914, alpha: 1)
        case .listening:
            if orch.isModelSpeaking {
                dotColor = NSColor(red: 0.247, green: 0.361, blue: 1.0, alpha: 1)
            } else if orch.isMicMuted || orch.isOutputOnlyAudio {
                dotColor = NSColor(red: 0.54, green: 0.60, blue: 0.66, alpha: 1)
            } else {
                dotColor = NSColor(red: 0.055, green: 0.647, blue: 0.914, alpha: 1)
            }
        case .speaking:
            dotColor = NSColor(red: 0.247, green: 0.361, blue: 1.0, alpha: 1)
        case .thinking, .acting, .guiding:
            dotColor = NSColor(red: 0.145, green: 0.388, blue: 0.922, alpha: 1)
        case .awaitingConfirmation, .yielded:
            dotColor = NSColor(red: 0.961, green: 0.620, blue: 0.043, alpha: 1)
        case .aborted, .error:
            dotColor = NSColor(red: 0.937, green: 0.267, blue: 0.267, alpha: 1)
        }
        return MenuBarIconFactory.makeTemplateImage(activeDotColor: dotColor)
    }
}

// MARK: - AppKit Lifecycle Delegate (First-Class Dock App + Clean Graceful Termination)

@MainActor
public final class OpenSkyDiveAppDelegate: NSObject, NSApplicationDelegate {
    public func applicationDidFinishLaunching(_ notification: Notification) {
        // Real macOS Dock App with Cmd+Tab presence and vibrant active native windows
        NSApp.setActivationPolicy(.regular)
        AppRuntimeController.shared.bootstrap()
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        AppRuntimeController.shared.handleDockIconReopen()
        return true
    }

    public func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu(title: "OpenSkyDive")

        let openItem = NSMenuItem(
            title: L10n.t("显示 / 隐藏悬浮栏", "Open OpenSkyDive"),
            action: #selector(dockOpenHUD),
            keyEquivalent: ""
        )
        openItem.target = self
        menu.addItem(openItem)

        let settingsItem = NSMenuItem(
            title: L10n.t("设置…", "Settings…"),
            action: #selector(dockOpenSettings),
            keyEquivalent: ""
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        let clearItem = NSMenuItem(
            title: L10n.t("清除屏幕标注", "Clear Screen Drawings"),
            action: #selector(dockClearDrawings),
            keyEquivalent: ""
        )
        clearItem.target = self
        menu.addItem(clearItem)

        menu.addItem(.separator())

        let demoItem = NSMenuItem(
            title: L10n.t("播放交互演示", "Try Visual Demo"),
            action: #selector(dockTryVisualDemo),
            keyEquivalent: ""
        )
        demoItem.target = self
        menu.addItem(demoItem)

        return menu
    }

    /// Gracefully closes active Gemini Live WebSockets (WS 1000) & audio/screen pipelines with a 1.5s safety cap.
    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task { @MainActor in
            await AppRuntimeController.shared.shutdownGracefully()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    @objc private func dockOpenHUD() {
        AppRuntimeController.shared.showHUD(focusTextInput: true)
    }

    @objc private func dockOpenSettings() {
        AppRuntimeController.shared.openSettingsWindow()
    }

    @objc private func dockClearDrawings() {
        AppRuntimeController.shared.orchestrator.clearAllOverlays()
    }

    @objc private func dockTryVisualDemo() {
        AppRuntimeController.shared.runVisualDemo()
    }
}

// MARK: - Central Runtime & Multi-Display Multi-Panel Coordinator

@Observable
@MainActor
public final class AppRuntimeController {
    public static let shared = AppRuntimeController()

    public let orchestrator: OpenSkyDiveOrchestrator
    public var isHUDVisible: Bool = false

    private var hudPanel: FloatingHUDPanel?
    private var overlayPanel: SpatialOverlayPanel?
    private var interactiveCardCoordinator = InteractiveOverlayCardCoordinator()
    private var safetyConfirmPanel: SafetyConfirmPanel?
    private var cameraPreviewPanel: CameraPreviewPanel?
    private var onboardingWindowController = OnboardingWindowController()
    private var settingsWindowController = SettingsWindowController()
    private var isBootstrapped: Bool = false
    private var isShuttingDown: Bool = false

    private init() {
        self.orchestrator = OpenSkyDiveOrchestrator(services: NativeServiceBundle.makeLive())
    }

    public func bootstrap() {
        guard !isBootstrapped else { return }
        isBootstrapped = true

        let initialDisplayID = orchestrator.activeDisplayID

        // 1. Full-screen click-through Spatial Overlay Canvas (NO neon edge border; virtual pointer/arrows/highlights/sketches/badges)
        let overlay = SpatialOverlayPanel(
            displayID: initialDisplayID,
            rootView: SpatialOverlayContainer(runtime: self)
        )
        overlay.orderFrontRegardless()
        overlayPanel = overlay

        // 2. Authentic 3-State Non-Activating Floating HUD Panel
        let hud = FloatingHUDPanel(
            rootView: FloatingHUDContainer(
                runtime: self,
                onRequestTextFocus: { [weak self] in
                    self?.hudPanel?.activateForTextInput()
                },
                onYieldTextFocus: { [weak self] in
                    self?.hudPanel?.restorePreviousAppFocus()
                },
                onMinimize: { [weak self] in
                    self?.hideHUD()
                },
                onOpenSettings: { [weak self] in
                    self?.openSettingsWindow()
                },
                onOpenOnboarding: { [weak self] in
                    self?.openOnboardingWindow()
                },
                onLayoutChanged: { [weak self] in
                    self?.hudPanel?.updateSizeFittingContent(animated: true)
                },
                onContentSizeChanged: { [weak self] size in
                    self?.hudPanel?.resizeKeepingTopPinned(to: size, animated: true)
                }
            )
        )
        hud.onWindowDidCloseOrHide = { [weak self] in
            self?.isHUDVisible = false
            self?.orchestrator.isHUDVisible = false
        }
        hud.onActiveDisplayChanged = { [weak self] displayID in
            guard let self else { return }
            self.applyActiveDisplayToPanels(displayID)
            if self.orchestrator.activeDisplayID != displayID {
                Task<Void, Never> { @MainActor [weak self] in
                    await self?.orchestrator.setActiveDisplay(displayID)
                }
            }
        }
        hudPanel = hud

        // 3. Contextual In-Place Safety Confirmation Popover (adaptive caret; Tab/Esc routed via HumanControlService)
        safetyConfirmPanel = SafetyConfirmPanel(rootView: EmptyView())

        // 4. Borderless Floating Camera Preview Panel (multi-display aware)
        cameraPreviewPanel = CameraPreviewPanel()

        // 5. Wire Orchestrator Callbacks & Automatic Focus Return Before Desktop Actuation
        orchestrator.onPrepareForDesktopActuation = { [weak self] in
            guard let self else { return }
            if self.orchestrator.keepFocusMode != .always {
                self.hudPanel?.restorePreviousAppFocus()
            }
        }
        orchestrator.onToggleCapsuleHotkey = { [weak self] in
            self?.toggleHUDVisibility()
        }
        orchestrator.onToggleInputModeHotkey = { [weak self] in
            guard let self else { return }
            if !self.isHUDVisible {
                let shouldFocus = (self.orchestrator.hudMode == .expandedBar && self.orchestrator.keepFocusMode != .never)
                self.showHUD(focusTextInput: shouldFocus)
            }
        }
        orchestrator.onOpenSettingsRequested = { [weak self] in
            self?.openSettingsWindow()
        }
        orchestrator.onOpenOnboardingRequested = { [weak self] in
            self?.openOnboardingWindow()
        }

        // 6. Reactive observation loops for active display, safety popover, interactive floating cards, and camera preview
        observeActiveDisplay()
        observePendingConfirmation()
        observeInteractiveOverlays()
        observeCameraPreview()

        // 7. Start TCC refresh + global HITL event monitors (`⌃Space`, `⌘D`, `Tab`, `Esc×2`, mouse yield)
        orchestrator.refreshPermissions()
        orchestrator.startMonitoringControls()

        // 8. Sync initial HUD display into orchestrator + launch Onboarding or top-center HUD
        let resolvedHUDDisplay = hud.currentDisplayID()
        applyActiveDisplayToPanels(resolvedHUDDisplay)
        Task<Void, Never> { @MainActor [weak self] in
            await self?.orchestrator.setActiveDisplay(resolvedHUDDisplay)
        }

        if orchestrator.shouldShowOnboarding {
            openOnboardingWindow()
        } else {
            let shouldFocus = (orchestrator.hudMode == .expandedBar && orchestrator.keepFocusMode != .never)
            showHUD(focusTextInput: shouldFocus)
        }
    }

    // MARK: - Window Lifecycle Actions

    public func handleDockIconReopen() {
        if onboardingWindowController.isVisible {
            openOnboardingWindow()
        } else if orchestrator.shouldShowOnboarding && !isHUDVisible {
            openOnboardingWindow()
        } else {
            let shouldFocus = (orchestrator.hudMode == .expandedBar && orchestrator.keepFocusMode != .never)
            showHUD(focusTextInput: shouldFocus)
        }
    }

    public func showHUD(focusTextInput: Bool = true) {
        guard let hudPanel else { return }
        hudPanel.presentAndFocus(focusTextInput: focusTextInput)
        isHUDVisible = true
        orchestrator.isHUDVisible = true
    }

    public func hideHUD() {
        hudPanel?.minimize()
        isHUDVisible = false
        orchestrator.isHUDVisible = false
    }

    public func toggleHUDVisibility() {
        if isHUDVisible {
            hideHUD()
        } else {
            let shouldFocus = (orchestrator.hudMode == .expandedBar && orchestrator.keepFocusMode != .never)
            showHUD(focusTextInput: shouldFocus)
        }
    }

    public func snapHUD(_ anchor: FloatingHUDPanel.DockAnchor) {
        hudPanel?.snapToAnchor(anchor, animated: true)
    }

    public func openOnboardingWindow() {
        // Keep HUD neatly tucked away while Onboarding is centered so there is zero overlap
        hideHUD()
        onboardingWindowController.onClose = { [weak self] in
            guard let self else { return }
            self.orchestrator.dismissOnboardingForSession()
            if !self.isHUDVisible {
                let shouldFocus = (self.orchestrator.hudMode == .expandedBar && self.orchestrator.keepFocusMode != .never)
                self.showHUD(focusTextInput: shouldFocus)
            }
        }
        onboardingWindowController.show(
            rootView: OnboardingView(
                orchestrator: orchestrator,
                onStartOpenSkyDive: { [weak self] in
                    guard let self else { return }
                    self.orchestrator.completeOnboarding()
                    self.onboardingWindowController.close()
                    let shouldFocus = (self.orchestrator.hudMode == .expandedBar && self.orchestrator.keepFocusMode != .never)
                    self.showHUD(focusTextInput: shouldFocus)
                },
                onTryVisualDemo: { [weak self] in
                    guard let self else { return }
                    self.orchestrator.completeOnboarding()
                    self.onboardingWindowController.close()
                    self.runVisualDemo()
                }
            )
        )
    }

    public func openSettingsWindow() {
        settingsWindowController.show(
            rootView: SettingsView(
                orchestrator: orchestrator,
                onOpenOnboarding: { [weak self] in
                    self?.settingsWindowController.close()
                    self?.orchestrator.reopenOnboarding()
                    self?.openOnboardingWindow()
                },
                onRunVisualDemo: { [weak self] in
                    self?.settingsWindowController.close()
                    self?.runVisualDemo()
                }
            )
        )
    }

    public func runVisualDemo() {
        showHUD(focusTextInput: false)
        orchestrator.dismissWelcomeCard()
        orchestrator.triggerDemoPreview()
    }

    /// Gracefully shuts down panels and awaits WebSocket close (`1000`) & pipeline teardown with a 1.5s safety cap.
    public func shutdownGracefully() async {
        guard !isShuttingDown else { return }
        isShuttingDown = true

        safetyConfirmPanel?.dismiss()
        cameraPreviewPanel?.dismiss()
        interactiveCardCoordinator.dismissAll()
        hudPanel?.orderOut(nil)
        overlayPanel?.orderOut(nil)
        onboardingWindowController.close()
        settingsWindowController.close()

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let gate = GracefulShutdownGate(continuation)
            var timeoutTask: Task<Void, Never>?
            let disconnectTask = Task<Void, Never> { @MainActor [orchestrator] in
                await orchestrator.disconnectSession()
                timeoutTask?.cancel()
                gate.resumeIfNeeded()
            }
            timeoutTask = Task<Void, Never> { @MainActor in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                disconnectTask.cancel()
                gate.resumeIfNeeded()
            }
        }
    }

    public func shutdown() {
        Task<Void, Never> { @MainActor in
            await shutdownGracefully()
        }
    }

    // MARK: - Reactive Multi-Display & Panel Synchronization

    private func applyActiveDisplayToPanels(_ displayID: CGDirectDisplayID) {
        guard displayID != 0 else { return }
        overlayPanel?.updateDisplay(displayID)
        interactiveCardCoordinator.sync(
            textCards: orchestrator.overlayState.textCards,
            checklists: orchestrator.overlayState.checklists,
            displayID: displayID,
            onDismiss: { [weak self] id in
                self?.orchestrator.dismissOverlay(id: id)
            }
        )
        cameraPreviewPanel?.updateDisplay(displayID)
        if let pending = orchestrator.pendingConfirmation {
            syncSafetyConfirmPanel(with: pending, displayID: displayID)
        }
    }

    private func observeActiveDisplay() {
        var displayID: CGDirectDisplayID = 0
        withObservationTracking {
            displayID = orchestrator.activeDisplayID
        } onChange: { [weak self] in
            Task<Void, Never> { @MainActor [weak self] in
                self?.observeActiveDisplay()
            }
        }
        applyActiveDisplayToPanels(displayID)
    }

    private func observePendingConfirmation() {
        var confirmation: PendingConfirmation?
        var displayID: CGDirectDisplayID = 0
        var isVoiceArmed = false
        withObservationTracking {
            confirmation = orchestrator.pendingConfirmation
            displayID = orchestrator.activeDisplayID
            if confirmation != nil {
                isVoiceArmed = orchestrator.lifecycleState.isSessionActive
                    && !orchestrator.isMicMuted
                    && !orchestrator.isOutputOnlyAudio
            }
        } onChange: { [weak self] in
            Task<Void, Never> { @MainActor [weak self] in
                self?.observePendingConfirmation()
            }
        }
        syncSafetyConfirmPanel(with: confirmation, displayID: displayID, isVoiceArmed: isVoiceArmed)
    }

    private func syncSafetyConfirmPanel(
        with confirmation: PendingConfirmation?,
        displayID: CGDirectDisplayID,
        isVoiceArmed: Bool? = nil
    ) {
        guard let confirmPanel = safetyConfirmPanel else { return }
        guard let confirmation else {
            confirmPanel.dismiss()
            return
        }

        let voiceArmed = isVoiceArmed ?? (orchestrator.lifecycleState.isSessionActive
            && !orchestrator.isMicMuted
            && !orchestrator.isOutputOnlyAudio)

        confirmPanel.present(
            confirmation: confirmation,
            displayID: displayID,
            countdownProgress: nil,
            isVoiceArmed: voiceArmed,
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
    }

    private func observeInteractiveOverlays() {
        withObservationTracking {
            let cards = orchestrator.overlayState.textCards
            let checklists = orchestrator.overlayState.checklists
            let displayID = orchestrator.activeDisplayID
            interactiveCardCoordinator.sync(
                textCards: cards,
                checklists: checklists,
                displayID: displayID,
                onDismiss: { [weak self] id in
                    self?.orchestrator.dismissOverlay(id: id)
                }
            )
        } onChange: { [weak self] in
            Task<Void, Never> { @MainActor [weak self] in
                self?.observeInteractiveOverlays()
            }
        }
    }

    private func observeCameraPreview() {
        withObservationTracking {
            let isOpen = orchestrator.isCameraPreviewOpen
            let session = orchestrator.cameraPreviewSession
            let displayID = orchestrator.activeDisplayID
            if isOpen {
                cameraPreviewPanel?.present(session: session, displayID: displayID) { [weak self] in
                    guard let self else { return }
                    Task<Void, Never> { @MainActor in
                        await self.orchestrator.closeCameraPreview()
                    }
                }
            } else {
                cameraPreviewPanel?.dismiss()
            }
        } onChange: { [weak self] in
            Task<Void, Never> { @MainActor [weak self] in
                self?.observeCameraPreview()
            }
        }
    }
}

@MainActor
private final class GracefulShutdownGate {
    private var continuation: CheckedContinuation<Void, Never>?

    init(_ continuation: CheckedContinuation<Void, Never>) {
        self.continuation = continuation
    }

    func resumeIfNeeded() {
        continuation?.resume()
        continuation = nil
    }
}

// MARK: - Reactive Panel View Containers

private struct FloatingHUDContainer: View {
    @Bindable var runtime: AppRuntimeController
    let onRequestTextFocus: () -> Void
    let onYieldTextFocus: () -> Void
    let onMinimize: () -> Void
    let onOpenSettings: () -> Void
    let onOpenOnboarding: () -> Void
    let onLayoutChanged: () -> Void
    let onContentSizeChanged: (CGSize) -> Void

    var body: some View {
        FloatingHUDView(
            orchestrator: runtime.orchestrator,
            onRequestTextFocus: onRequestTextFocus,
            onYieldTextFocus: onYieldTextFocus,
            onMinimize: onMinimize,
            onOpenSettings: onOpenSettings,
            onOpenOnboarding: onOpenOnboarding,
            onLayoutChanged: onLayoutChanged,
            onContentSizeChanged: onContentSizeChanged
        )
    }
}

private struct SpatialOverlayContainer: View {
    let runtime: AppRuntimeController

    var body: some View {
        // Cards & checklists are hosted live in `InteractiveOverlayCardPanel`s for hover `×` dismissal & gentle dragging
        SpatialOverlayView(
            orchestrator: runtime.orchestrator,
            renderInteractiveCardsInline: false,
            onDismissOverlay: { id in
                runtime.orchestrator.dismissOverlay(id: id)
            }
        )
    }
}

// MARK: - Compact Live-Status Native Glass Menu Bar Popover (`~292pt`)

private struct MenuBarPopoverView: View {
    @Bindable var runtime: AppRuntimeController
    @Environment(\.dismiss) private var dismiss

    private var orchestrator: OpenSkyDiveOrchestrator {
        runtime.orchestrator
    }

    private var orbState: SkydiveOrbState {
        if orchestrator.isDemoPreviewRunning { return .working }
        switch orchestrator.lifecycleState {
        case .idle: return .idle
        case .connecting: return .connecting
        case .speaking: return .speaking
        case .listening:
            if orchestrator.isModelSpeaking { return .speaking }
            if orchestrator.isMicMuted || orchestrator.isOutputOnlyAudio { return .muted }
            return .listening
        case .thinking, .acting, .guiding:
            return orchestrator.isModelSpeaking ? .speaking : .working
        case .awaitingConfirmation: return .confirming
        case .yielded: return .yielded
        case .aborted: return .paused
        case .error: return .error
        }
    }

    private var isTaskActive: Bool {
        orchestrator.lifecycleState.isSessionActive || orchestrator.isDemoPreviewRunning
    }

    private var recentSnippets: [TranscriptSnippet] {
        Array(orchestrator.transcriptHistory.suffix(2))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            headerSection
            liveStatusChipsSection
            recentTranscriptSection

            Divider()
                .overlay(DesignTokens.Colors.hairline)

            quickPickersSection

            Divider()
                .overlay(DesignTokens.Colors.hairline)

            sessionControlsSection

            Divider()
                .overlay(DesignTokens.Colors.hairline)

            utilityActionsSection
        }
        .padding(13)
        .frame(width: 296)
    }

    // MARK: 1. Header (6-Puff Orb + Status + Live Elapsed Session Timer)

    private var headerSection: some View {
        HStack(spacing: 10) {
            SkydiveOrbView(
                state: orbState,
                size: 32,
                audioLevel: Double(orchestrator.inputAudioLevel),
                outputAudioLevel: orchestrator.outputAudioLevel,
                bargeInToken: orchestrator.bargeInEventCount
            )

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("OpenSkyDive")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(DesignTokens.Colors.textPrimary)

                    if let startedAt = orchestrator.sessionStartedAt, orchestrator.lifecycleState.isSessionActive {
                        TimelineView(.periodic(from: .now, by: 1.0)) { context in
                            Text(Self.formatElapsed(from: startedAt, to: context.date))
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(DesignTokens.Colors.accentPrimary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    Capsule().fill(DesignTokens.Colors.accentPrimary.opacity(0.12))
                                )
                        }
                    }
                }

                Text(orchestrator.dynamicTaskLabel)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)
        }
    }

    // MARK: 2. Live Status Chips (`Mic` + `AEC` + `Screen Vision`)

    private var liveStatusChipsSection: some View {
        let micListening = orchestrator.lifecycleState.isSessionActive
            && !orchestrator.isMicMuted
            && !orchestrator.isOutputOnlyAudio
        let micLabel: String = {
            if !orchestrator.lifecycleState.isSessionActive {
                return L10n.t("麦克风 · 关闭", "Mic · Off")
            }
            if orchestrator.isOutputOnlyAudio {
                return L10n.t("麦克风 · 不可用", "Mic · Unavailable")
            }
            return orchestrator.isMicMuted
                ? L10n.t("麦克风 · 静音", "Mic · Muted")
                : L10n.t("麦克风 · 聆听", "Mic · Live")
        }()

        let visionLabel: String = {
            if !orchestrator.permissions.screenRecording {
                return L10n.t("视觉 · 缺权限", "Vision · Locked")
            }
            if orchestrator.isScreenStreaming {
                return orchestrator.proactiveVideo
                    ? L10n.t("视觉 · 主动", "Vision · Auto")
                    : L10n.t("视觉 · 实时", "Vision · Live")
            }
            return L10n.t("视觉 · 关闭", "Vision · Off")
        }()

        return HStack(spacing: 5) {
            // 1-Click Mic toggle chip
            Button {
                Task { await orchestrator.toggleVoiceConnection() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: micListening ? "mic.fill" : "mic.slash")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(
                            micListening ? DesignTokens.Colors.stateSee : DesignTokens.Colors.textSecondary
                        )
                    Text(micLabel)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .padding(.horizontal, 7.5)
                .frame(height: 26)
                .background(
                    Capsule()
                        .fill(
                            micListening
                                ? DesignTokens.Colors.stateSee.opacity(0.14)
                                : DesignTokens.Colors.textPrimary.opacity(0.06)
                        )
                )
                .overlay(
                    Capsule()
                        .strokeBorder(
                            micListening ? DesignTokens.Colors.stateSee.opacity(0.32) : DesignTokens.Colors.hairline,
                            lineWidth: 0.75
                        )
                )
            }
            .buttonStyle(.plain)
            .help(L10n.t("点击开启或静音麦克风 (⌘D)", "Click to connect or mute microphone (⌘D)"))

            // Live AEC Badge
            let aecActiveNow = orchestrator.lifecycleState.isSessionActive && orchestrator.isAECActive
            let aecWarn = orchestrator.lifecycleState.isSessionActive && !orchestrator.isAECActive && !orchestrator.isOutputOnlyAudio
            HStack(spacing: 3) {
                Circle()
                    .fill(
                        aecActiveNow
                            ? DesignTokens.Colors.stateReady
                            : (aecWarn ? DesignTokens.Colors.stateWarn : DesignTokens.Colors.stateIdle.opacity(0.55))
                    )
                    .frame(width: 5.5, height: 5.5)
                Text("AEC")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(
                        aecActiveNow
                            ? DesignTokens.Colors.stateReady
                            : (aecWarn ? DesignTokens.Colors.stateWarn : DesignTokens.Colors.textSecondary)
                    )
            }
            .padding(.horizontal, 6.5)
            .frame(height: 26)
            .background(
                Capsule().fill(
                    aecActiveNow
                        ? DesignTokens.Colors.stateReady.opacity(0.12)
                        : (aecWarn ? DesignTokens.Colors.stateWarn.opacity(0.14) : DesignTokens.Colors.textPrimary.opacity(0.05))
                )
            )
            .help(
                aecActiveNow
                    ? L10n.t("硬件回声消除（VPIO AEC）已启用", "Hardware Voice Processing AEC active")
                    : (aecWarn
                        ? L10n.t("当前输入设备未启用回声消除，已开启保护门控", "AEC inactive on current device; echo gating enabled")
                        : L10n.t("回声消除待机中", "Acoustic Echo Cancellation standby"))
            )

            // 1-Click Screen Vision toggle chip
            Button {
                handleScreenVisionToggle()
            } label: {
                HStack(spacing: 4) {
                    VisionLiveIndicatorDot(isActive: orchestrator.isScreenStreaming, size: 5.5)
                    Text(visionLabel)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .padding(.horizontal, 7.5)
                .frame(height: 26)
                .background(
                    Capsule()
                        .fill(
                            orchestrator.isScreenStreaming
                                ? DesignTokens.Colors.stateVisionLive.opacity(0.14)
                                : DesignTokens.Colors.textPrimary.opacity(0.06)
                        )
                )
                .overlay(
                    Capsule()
                        .strokeBorder(
                            orchestrator.isScreenStreaming
                                ? DesignTokens.Colors.stateVisionLive.opacity(0.32)
                                : DesignTokens.Colors.hairline,
                            lineWidth: 0.75
                        )
                )
            }
            .buttonStyle(.plain)
            .help(
                !orchestrator.permissions.screenRecording
                    ? L10n.t("打开系统设置授权屏幕录制", "Open Screen Recording settings")
                    : (orchestrator.isScreenStreaming
                        ? L10n.t("点击切换主动视觉播报模式", "Click to toggle proactive screen vision")
                        : L10n.t("点击启动实时屏幕视觉会话", "Click to start live screen vision session"))
            )
        }
    }

    // MARK: 3. Latest 2 Transcript Snippets / Active Task Summary

    @ViewBuilder
    private var recentTranscriptSection: some View {
        if !recentSnippets.isEmpty || orchestrator.activeTelemetry != nil {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(recentSnippets) { snippet in
                    HStack(alignment: .top, spacing: 6) {
                        Text(snippet.role == .user ? L10n.t("你", "You") : "AI")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(
                                snippet.role == .user
                                    ? DesignTokens.Colors.textSecondary
                                    : DesignTokens.Colors.accentPrimary
                            )
                            .frame(width: 20, alignment: .leading)
                            .padding(.top, 1.5)

                        Text(snippet.text)
                            .font(.system(size: 11.5, weight: snippet.role == .assistant ? .medium : .regular))
                            .italic(snippet.isInterim)
                            .foregroundStyle(
                                snippet.role == .user
                                    ? DesignTokens.Colors.textSecondary
                                    : DesignTokens.Colors.textPrimary
                            )
                            .lineLimit(2)
                    }
                }

                if recentSnippets.isEmpty, let telemetry = orchestrator.activeTelemetry {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(DesignTokens.Colors.stateAct)
                            .frame(width: 6, height: 6)
                        Text(telemetry.intent.isEmpty ? telemetry.summary : telemetry.intent)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(DesignTokens.Colors.textPrimary)
                            .lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(DesignTokens.Colors.textPrimary.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(DesignTokens.Colors.hairline, lineWidth: 0.75)
            )
        }
    }

    // MARK: 4. Quick Pickers (Response Style, Action Speed, Model Speed, HUD Position)

    private var quickPickersSection: some View {
        VStack(spacing: 7) {
            popoverPickerRow(label: L10n.t("回复方式", "Response")) {
                Picker("", selection: Binding(
                    get: { orchestrator.responseStyle },
                    set: { newStyle in
                        Task { await orchestrator.setResponseStyle(newStyle) }
                    }
                )) {
                    ForEach(ResponseStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.small)
                .frame(maxWidth: 158, alignment: .trailing)
            }

            popoverPickerRow(label: L10n.t("操作速度", "Action speed")) {
                Picker("", selection: Binding(
                    get: { orchestrator.actionSpeed },
                    set: { orchestrator.setActionSpeed($0) }
                )) {
                    ForEach(ActionSpeed.allCases) { speed in
                        Text(speed.displayName).tag(speed)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
                .frame(width: 158)
            }

            popoverPickerRow(label: L10n.t("模型速度", "Model speed")) {
                Picker("", selection: Binding(
                    get: { orchestrator.modelSpeed },
                    set: { newSpeed in
                        Task { await orchestrator.setModelSpeed(newSpeed) }
                    }
                )) {
                    ForEach(ModelSpeed.allCases) { speed in
                        Text(speed.displayName).tag(speed)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
                .frame(width: 158)
            }

            popoverPickerRow(label: L10n.t("悬浮位置", "HUD position")) {
                HStack(spacing: 4) {
                    positionButton(title: L10n.t("左", "Left"), anchor: .topLeft)
                    positionButton(title: L10n.t("中", "Center"), anchor: .topCenter)
                    positionButton(title: L10n.t("右", "Right"), anchor: .topRight)
                }
            }
        }
    }

    private func popoverPickerRow<Control: View>(
        label: String,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            Spacer(minLength: 4)
            control()
        }
    }

    private func positionButton(title: String, anchor: FloatingHUDPanel.DockAnchor) -> some View {
        Button {
            runtime.snapHUD(anchor)
        } label: {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .frame(minWidth: 48, minHeight: 22)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(DesignTokens.Colors.textPrimary.opacity(0.07))
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: 5. Explicit Session Controls (`Stop Task` vs `Disconnect Session`)

    private var sessionControlsSection: some View {
        VStack(spacing: 6) {
            if orchestrator.lifecycleState == .yielded {
                Button {
                    Task { await orchestrator.resumeFromYield() }
                    dismiss()
                } label: {
                    HStack {
                        Image(systemName: "play.fill")
                            .font(.system(size: 11, weight: .semibold))
                        Text(L10n.t("恢复 OpenSkyDive 控制", "Resume Control"))
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(SkydivePrimaryButtonStyle(compact: true))
            }

            if isTaskActive {
                HStack(spacing: 6) {
                    Button {
                        Task { await orchestrator.stopCurrentTask() }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 9.5, weight: .bold))
                            Text(L10n.t("停止任务", "Stop Task"))
                                .font(.system(size: 11.5, weight: .semibold))
                            Text("Esc×2")
                                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                .opacity(0.70)
                        }
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(DesignTokens.Colors.textPrimary.opacity(0.09))
                        )
                    }
                    .buttonStyle(.plain)

                    if orchestrator.lifecycleState.isSessionActive {
                        Button {
                            Task { await orchestrator.disconnectSession() }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "power")
                                    .font(.system(size: 10, weight: .bold))
                                Text(L10n.t("断开会话", "Disconnect"))
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                            .foregroundStyle(DesignTokens.Colors.stateAbort)
                            .frame(maxWidth: .infinity)
                            .frame(height: 28)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(DesignTokens.Colors.stateAbort.opacity(0.12))
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                Button {
                    Task { await orchestrator.toggleVoiceConnection() }
                    dismiss()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "mic.fill")
                            .font(.system(size: 11, weight: .semibold))
                        Text(L10n.t("启动实时语音会话", "Start Live Voice Session"))
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(SkydivePrimaryButtonStyle(compact: true))
            }
        }
    }

    // MARK: 6. Utility Rows

    private var utilityActionsSection: some View {
        VStack(spacing: 2) {
            PopoverActionRow(
                icon: runtime.isHUDVisible ? "eye.slash" : "macwindow",
                title: runtime.isHUDVisible
                    ? L10n.t("隐藏悬浮栏", "Hide HUD")
                    : L10n.t("打开悬浮栏", "Open HUD"),
                shortcut: orchestrator.activeGlobalHotkeyLabel
            ) {
                runtime.toggleHUDVisibility()
                dismiss()
            }

            PopoverActionRow(
                icon: "eraser",
                title: L10n.t("清除屏幕标注", "Clear Drawings"),
                isDisabled: !orchestrator.overlayState.hasAnyOverlays
            ) {
                orchestrator.clearAllOverlays()
                dismiss()
            }

            PopoverActionRow(
                icon: orchestrator.isDemoPreviewRunning ? "stop.circle" : "sparkles",
                title: orchestrator.isDemoPreviewRunning
                    ? L10n.t("停止交互演示", "Stop Visual Demo")
                    : L10n.t("播放交互演示", "Try Visual Demo")
            ) {
                if orchestrator.isDemoPreviewRunning {
                    orchestrator.stopDemoPreview()
                } else {
                    runtime.runVisualDemo()
                }
                dismiss()
            }

            PopoverActionRow(
                icon: "checkmark.shield",
                title: L10n.t("权限与引导…", "Setup & Permissions…")
            ) {
                runtime.openOnboardingWindow()
                dismiss()
            }

            PopoverActionRow(
                icon: "gearshape",
                title: L10n.t("设置…", "Settings…"),
                shortcut: "⌘,"
            ) {
                runtime.openSettingsWindow()
                dismiss()
            }

            Divider()
                .overlay(DesignTokens.Colors.hairline)
                .padding(.vertical, 3)

            PopoverActionRow(
                icon: "power",
                title: L10n.t("退出 OpenSkyDive", "Quit OpenSkyDive"),
                shortcut: "⌘Q",
                isDestructive: true
            ) {
                NSApp.terminate(nil)
            }
        }
    }

    private func handleScreenVisionToggle() {
        orchestrator.refreshPermissions()
        if !orchestrator.permissions.screenRecording {
            orchestrator.openSystemSettings(for: .screenRecording)
            dismiss()
            return
        }
        if !orchestrator.lifecycleState.isSessionActive {
            Task { await orchestrator.startSession() }
            return
        }
        if orchestrator.isScreenStreaming {
            Task { await orchestrator.setProactiveVideo(!orchestrator.proactiveVideo) }
        } else {
            orchestrator.openSystemSettings(for: .screenRecording)
        }
    }

    private static func formatElapsed(from start: Date, to now: Date) -> String {
        let total = max(0, Int(now.timeIntervalSince(start)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }
}

private struct PopoverActionRow: View {
    let icon: String
    let title: String
    var shortcut: String? = nil
    var isDisabled: Bool = false
    var isDestructive: Bool = false
    let action: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(
                        isDisabled
                            ? DesignTokens.Colors.textSecondary.opacity(0.45)
                            : (isDestructive ? DesignTokens.Colors.stateAbort : DesignTokens.Colors.textSecondary)
                    )
                    .frame(width: 16)

                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(
                        isDisabled
                            ? DesignTokens.Colors.textSecondary.opacity(0.5)
                            : (isDestructive ? DesignTokens.Colors.stateAbort : DesignTokens.Colors.textPrimary)
                    )

                Spacer(minLength: 6)

                if let shortcut, !shortcut.isEmpty {
                    Text(shortcut)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(DesignTokens.Colors.textSecondary.opacity(0.75))
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 27)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isHovered && !isDisabled ? DesignTokens.Colors.textPrimary.opacity(0.08) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .onHover { isHovered = $0 }
    }
}
