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
            dotColor = runtime.orchestrator.isDemoPreviewRunning
                ? NSColor(red: 0.16, green: 0.54, blue: 1.0, alpha: 1)
                : nil
        case .connecting, .listening, .speaking, .thinking:
            dotColor = NSColor(red: 0.055, green: 0.647, blue: 0.914, alpha: 1)
        case .acting, .guiding:
            dotColor = NSColor(red: 0.145, green: 0.388, blue: 0.922, alpha: 1)
        case .awaitingConfirmation, .yielded:
            dotColor = NSColor(red: 0.961, green: 0.620, blue: 0.043, alpha: 1)
        case .aborted, .error:
            dotColor = NSColor(red: 0.937, green: 0.267, blue: 0.267, alpha: 1)
        }
        return MenuBarIconFactory.makeTemplateImage(activeDotColor: dotColor)
    }
}

// MARK: - AppKit Lifecycle Delegate (First-Class Dock App + Native Dock Right-Click Menu)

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

    public func applicationWillTerminate(_ notification: Notification) {
        AppRuntimeController.shared.shutdown()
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

// MARK: - Central Runtime & Multi-Panel Coordinator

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

    private init() {
        self.orchestrator = OpenSkyDiveOrchestrator(services: NativeServiceBundle.makeLive())
    }

    public func bootstrap() {
        guard !isBootstrapped else { return }
        isBootstrapped = true

        // 1. Full-screen click-through Spatial Overlay Canvas (NO neon edge border; arrows/highlights/sketches/badges)
        let overlay = SpatialOverlayPanel(
            displayID: CGMainDisplayID(),
            rootView: SpatialOverlayContainer(runtime: self)
        )
        overlay.orderFrontRegardless()
        overlayPanel = overlay

        // 2. Dual-Mode Floating HUD Panel (`Talk or type` bar <-> `Cloud-Orb + Status Pill`)
        let hud = FloatingHUDPanel(
            rootView: FloatingHUDContainer(
                runtime: self,
                onRequestTextFocus: { [weak self] in
                    self?.hudPanel?.activateForTextInput()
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
        hudPanel = hud

        // 3. Contextual In-Place Safety Confirmation Popover (`Tab to <action> now`)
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

        // 4. Borderless Floating Camera Preview Panel
        cameraPreviewPanel = CameraPreviewPanel()

        // 5. Wire Orchestrator Global Hotkey & Window Callbacks
        orchestrator.onToggleCapsuleHotkey = { [weak self] in
            self?.toggleHUDVisibility()
        }
        orchestrator.onToggleInputModeHotkey = { [weak self] in
            guard let self else { return }
            let wantsTextFocus = (self.orchestrator.hudMode == .expandedBar)
            if !self.isHUDVisible {
                self.showHUD(focusTextInput: wantsTextFocus)
            } else if wantsTextFocus {
                self.hudPanel?.activateForTextInput()
            }
            self.hudPanel?.updateSizeFittingContent(animated: true)
        }
        orchestrator.onOpenSettingsRequested = { [weak self] in
            self?.openSettingsWindow()
        }
        orchestrator.onOpenOnboardingRequested = { [weak self] in
            self?.openOnboardingWindow()
        }

        // 6. Reactive observation loops for safety popover, interactive floating cards, and camera preview
        observePendingConfirmation()
        observeInteractiveOverlays()
        observeCameraPreview()

        // 7. Start TCC refresh + global HITL event monitors (`⌃Space`, `⌘D`, `Tab`, `Esc×2`, mouse yield)
        orchestrator.refreshPermissions()
        orchestrator.startMonitoringControls()

        // 8. Launch flow: Onboarding Window on first launch / incomplete required setup; otherwise top-center HUD!
        if orchestrator.shouldShowOnboarding {
            openOnboardingWindow()
        } else {
            showHUD(focusTextInput: orchestrator.hudMode == .expandedBar)
        }
    }

    // MARK: - Window Lifecycle Actions

    public func handleDockIconReopen() {
        if onboardingWindowController.isVisible {
            openOnboardingWindow()
        } else if orchestrator.shouldShowOnboarding && !isHUDVisible {
            openOnboardingWindow()
        } else {
            showHUD(focusTextInput: orchestrator.hudMode == .expandedBar)
        }
    }

    public func showHUD(focusTextInput: Bool = true) {
        guard let hudPanel else { return }
        hudPanel.presentAndFocus(focusTextInput: focusTextInput)
        isHUDVisible = true
        orchestrator.isHUDVisible = true
    }

    public func hideHUD() {
        hudPanel?.orderOut(nil)
        isHUDVisible = false
        orchestrator.isHUDVisible = false
    }

    public func toggleHUDVisibility() {
        if isHUDVisible {
            hideHUD()
        } else {
            showHUD(focusTextInput: orchestrator.hudMode == .expandedBar)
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
                self.showHUD(focusTextInput: self.orchestrator.hudMode == .expandedBar)
            }
        }
        onboardingWindowController.show(
            rootView: OnboardingView(
                orchestrator: orchestrator,
                onStartOpenSkyDive: { [weak self] in
                    guard let self else { return }
                    self.orchestrator.completeOnboarding()
                    self.onboardingWindowController.close()
                    self.showHUD(focusTextInput: self.orchestrator.hudMode == .expandedBar)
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

    public func shutdown() {
        safetyConfirmPanel?.dismiss()
        cameraPreviewPanel?.dismiss()
        interactiveCardCoordinator.dismissAll()
        hudPanel?.orderOut(nil)
        overlayPanel?.orderOut(nil)
        onboardingWindowController.close()
        settingsWindowController.close()
        Task<Void, Never> { @MainActor [orchestrator] in
            await orchestrator.stopSession()
        }
    }

    // MARK: - Reactive Panel Synchronization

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

    private func observeInteractiveOverlays() {
        withObservationTracking {
            let cards = orchestrator.overlayState.textCards
            let checklists = orchestrator.overlayState.checklists
            interactiveCardCoordinator.sync(
                textCards: cards,
                checklists: checklists,
                displayID: CGMainDisplayID(),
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
            if isOpen {
                cameraPreviewPanel?.present(session: session) { [weak self] in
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

// MARK: - Reactive Panel View Containers

private struct FloatingHUDContainer: View {
    @Bindable var runtime: AppRuntimeController
    let onRequestTextFocus: () -> Void
    let onMinimize: () -> Void
    let onOpenSettings: () -> Void
    let onOpenOnboarding: () -> Void
    let onLayoutChanged: () -> Void
    let onContentSizeChanged: (CGSize) -> Void

    var body: some View {
        FloatingHUDView(
            orchestrator: runtime.orchestrator,
            onRequestTextFocus: onRequestTextFocus,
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
        // Cards & checklists are hosted live in `InteractiveOverlayCardPanel`s for hover `×` dismissal without blocking desktop clicks!
        SpatialOverlayView(
            orchestrator: runtime.orchestrator,
            renderInteractiveCardsInline: false,
            onDismissOverlay: { id in
                runtime.orchestrator.dismissOverlay(id: id)
            }
        )
    }
}

// MARK: - Monochrome Cloud-Orb Menu Bar Quick Menu

private struct MenuBarMenuContent: View {
    @Bindable var runtime: AppRuntimeController

    var body: some View {
        Text("OpenSkyDive · \(runtime.orchestrator.dynamicTaskLabel)")

        Divider()

        Button(
            runtime.isHUDVisible
                ? L10n.t("隐藏悬浮栏  ⌃Space", "Hide Bar  ⌃Space")
                : L10n.t("显示悬浮栏  ⌃Space", "Open OpenSkyDive  ⌃Space")
        ) {
            runtime.toggleHUDVisibility()
        }

        Button(
            runtime.orchestrator.hudMode == .expandedBar
                ? L10n.t("切换语音 / 输入（云球）  ⌘D", "Switch to Voice Orb  ⌘D")
                : L10n.t("切换语音 / 输入（输入框）  ⌘D", "Switch to Talk or type  ⌘D")
        ) {
            Task { await runtime.orchestrator.toggleInputMode() }
        }

        if runtime.orchestrator.lifecycleState == .yielded {
            Button(L10n.t("继续控制", "Resume Control")) {
                Task { await runtime.orchestrator.resumeFromYield() }
            }
        } else if runtime.orchestrator.lifecycleState.isSessionActive || runtime.orchestrator.isDemoPreviewRunning {
            Button(L10n.t("立即停止任务  Esc×2", "Stop Current Task  Esc×2")) {
                Task { await runtime.orchestrator.stopCurrentTask() }
            }
        }

        Divider()

        Menu(L10n.t("操作速度", "Action Speed")) {
            ForEach(ActionSpeed.allCases) { speed in
                Button {
                    runtime.orchestrator.setActionSpeed(speed)
                } label: {
                    Label(speed.displayName, systemImage: runtime.orchestrator.actionSpeed == speed ? "checkmark" : "")
                }
            }
        }

        Menu(L10n.t("模型速度", "Model Speed")) {
            ForEach(ModelSpeed.allCases) { speed in
                Button {
                    Task { await runtime.orchestrator.setModelSpeed(speed) }
                } label: {
                    Label(speed.displayName, systemImage: runtime.orchestrator.modelSpeed == speed ? "checkmark" : "")
                }
            }
        }

        Menu(L10n.t("悬浮位置", "Position")) {
            Button(L10n.t("左上角", "Top Left")) { runtime.snapHUD(.topLeft) }
            Button(L10n.t("顶部居中", "Top Center")) { runtime.snapHUD(.topCenter) }
            Button(L10n.t("右上角", "Top Right")) { runtime.snapHUD(.topRight) }
        }

        Divider()

        if runtime.orchestrator.overlayState.hasAnyOverlays {
            Button(L10n.t("清除屏幕标注", "Clear Screen Drawings")) {
                runtime.orchestrator.clearAllOverlays()
            }
        }

        Button(
            runtime.orchestrator.isDemoPreviewRunning
                ? L10n.t("停止交互演示", "Stop Visual Demo")
                : L10n.t("播放交互演示", "Try Visual Demo")
        ) {
            runtime.runVisualDemo()
        }

        Button(L10n.t("权限与引导…", "Setup & Permissions…")) {
            runtime.openOnboardingWindow()
        }

        Button(L10n.t("设置…", "Settings…")) {
            runtime.openSettingsWindow()
        }
        .keyboardShortcut(",", modifiers: [.command])

        Divider()

        Button(L10n.t("退出 OpenSkyDive", "Quit OpenSkyDive")) {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q", modifiers: [.command])
    }
}
