import AVFoundation
import CoreGraphics
import Foundation
import Observation

@Observable
@MainActor
public final class OpenSkyDiveOrchestrator {
    private enum PrefKey {
        static let actionSpeed = "osd.actionSpeed"
        static let modelSpeed = "osd.modelSpeed"
        static let responseStyle = "osd.responseStyle"
        static let customInstructions = "osd.customInstructions"
        static let confirmSensitiveActions = "osd.confirmSensitiveActions"
        static let pauseOnPhysicalMouseMove = "osd.pauseOnPhysicalMouseMove"
        static let startInCompactVoiceMode = "osd.startInCompactVoiceMode"
        static let hasCompletedOnboarding = "osd.hasCompletedOnboarding"
        static let hasDismissedWelcomeCard = "osd.hasDismissedWelcomeCard"
        static let voice = "osd.voice"
    }

    // MARK: - Published UI State

    public private(set) var lifecycleState: AgentLifecycleState = .idle
    public var hudMode: HUDPresentationMode = .expandedBar
    public private(set) var dynamicTaskLabel: String = AgentLifecycleState.idle.defaultTaskLabel
    public var isHUDVisible: Bool = true

    /// Unified natural-language mode (`.act` is the Skydive default exposing Desktop CU + Spatial Overlays + Camera + HITL).
    public var mode: AgentMode = .act
    public var actionSpeed: ActionSpeed = .balanced
    public var modelSpeed: ModelSpeed = .fastest
    public var responseStyle: ResponseStyle = .cardsAndVoice
    public var customInstructions: String = ""
    public var confirmSensitiveActions: Bool = true
    public var pauseOnPhysicalMouseMove: Bool = true
    public var startInCompactVoiceMode: Bool = false
    public var hasCompletedOnboarding: Bool = false
    public var hasDismissedWelcomeCard: Bool = false

    public var voice: GeminiVoice = .kore
    public var proactiveVideoEnabled: Bool = true
    public var isMicMuted: Bool = false
    public var isScreenStreaming: Bool = false
    public private(set) var isCameraPreviewOpen: Bool = false

    public private(set) var inputAudioLevel: Float = 0
    public private(set) var outputAudioLevel: Float = 0
    public private(set) var latestFrameTimestamp: Date?

    public private(set) var permissions: PermissionStatus
    public private(set) var isUsingEnvironmentAPIKey: Bool

    public private(set) var activeTelemetry: TelemetryEvent?
    public private(set) var telemetryHistory: [TelemetryEvent] = []
    public private(set) var latestTranscript: TranscriptSnippet?
    public private(set) var overlayState: SpatialOverlayState = SpatialOverlayState()
    public private(set) var pendingConfirmation: PendingConfirmation?
    public private(set) var lastErrorMessage: String?
    public private(set) var isDemoPreviewRunning: Bool = false

    // Window & shortcut coordination callbacks for OpenSkyDiveApp
    public var onToggleCapsuleHotkey: (@MainActor () -> Void)?
    public var onToggleInputModeHotkey: (@MainActor () -> Void)?
    public var onOpenSettingsRequested: (@MainActor () -> Void)?
    public var onOpenOnboardingRequested: (@MainActor () -> Void)?

    // Backward-compatible computed bridges
    public var speedPreset: ActionSpeed {
        get { actionSpeed }
        set { setActionSpeed(newValue) }
    }

    public var reasoningTier: ModelSpeed {
        get { modelSpeed }
        set { modelSpeed = newValue }
    }

    /// Underlying `AVCaptureSession` for rendering `CameraPreviewPanel` via `AVCaptureVideoPreviewLayer`.
    public var cameraPreviewSession: AVCaptureSession? {
        services.cameraCapture?.previewSessionHandle()?.session
    }

    /// True on first launch or if required setup (API key, Screen Recording, Accessibility) is missing and not dismissed.
    public var shouldShowOnboarding: Bool {
        !hasDismissedOnboardingThisLaunch && (!hasCompletedOnboarding || !permissions.isReadyToStart)
    }

    /// True right after onboarding completes until the user sends a command or dismisses the welcome example card.
    public var shouldShowWelcomeCard: Bool {
        hasCompletedOnboarding && !hasDismissedWelcomeCard && !lifecycleState.isSessionActive && !isDemoPreviewRunning
    }

    // MARK: - Private Dependencies & Runtime State

    private let services: ServiceBundle
    private let keyStore: APIKeyStore
    private let liveClient: GeminiLiveClient
    private let userDefaults: UserDefaults

    private var hasDismissedOnboardingThisLaunch: Bool = false
    private var eventLoopTask: Task<Void, Never>?
    private var activeToolTask: Task<Void, Never>?
    private var idleWatchdogTask: Task<Void, Never>?
    private var demoTask: Task<Void, Never>?
    private var activeDemoRunID: UUID?
    private var yieldedToastTask: Task<Void, Never>?
    private var effectCleanupTasks: [UUID: Task<Void, Never>] = [:]
    private var resizeMarqueeTasks: [UUID: Task<Void, Never>] = [:]
    private var sketchDrawingTasks: [UUID: Task<Void, Never>] = [:]
    private var isHumanControlStarted: Bool = false
    private var isReconnecting: Bool = false
    private var savedResumptionHandle: String?
    private var latestCapturedJPEG: Data?
    private var cancelledCallIDs: Set<String> = []
    private var pendingConfirmationContinuation: CheckedContinuation<Bool, Never>?
    private var outputTranscriptBuffer: String = ""
    private var didModelEmitTextCardThisTurn: Bool = false

    private static let liveReplyCardKey = "osd_live_reply"

    public init(
        services: ServiceBundle,
        keyStore: APIKeyStore = APIKeyStore(),
        liveClient: GeminiLiveClient = GeminiLiveClient(),
        userDefaults: UserDefaults = .standard
    ) {
        self.services = services
        self.keyStore = keyStore
        self.liveClient = liveClient
        self.userDefaults = userDefaults

        let hasKey = keyStore.loadAPIKey() != nil
        self.isUsingEnvironmentAPIKey = keyStore.isUsingEnvironmentKey
        self.permissions = services.permissions.currentPermissions(apiKeyConfigured: hasKey)

        // Hydrate persisted Skydive preferences
        if let rawAction = userDefaults.string(forKey: PrefKey.actionSpeed),
           let parsed = ActionSpeed(rawValue: rawAction) {
            self.actionSpeed = parsed
        }
        if let rawModel = userDefaults.string(forKey: PrefKey.modelSpeed),
           let parsed = ModelSpeed(rawValue: rawModel) {
            self.modelSpeed = parsed
        }
        if let rawStyle = userDefaults.string(forKey: PrefKey.responseStyle),
           let parsed = ResponseStyle(rawValue: rawStyle) {
            self.responseStyle = parsed
        }
        if let savedInstructions = userDefaults.string(forKey: PrefKey.customInstructions) {
            self.customInstructions = savedInstructions
        }
        if userDefaults.object(forKey: PrefKey.confirmSensitiveActions) != nil {
            self.confirmSensitiveActions = userDefaults.bool(forKey: PrefKey.confirmSensitiveActions)
        }
        if userDefaults.object(forKey: PrefKey.pauseOnPhysicalMouseMove) != nil {
            self.pauseOnPhysicalMouseMove = userDefaults.bool(forKey: PrefKey.pauseOnPhysicalMouseMove)
        }
        if userDefaults.object(forKey: PrefKey.startInCompactVoiceMode) != nil {
            self.startInCompactVoiceMode = userDefaults.bool(forKey: PrefKey.startInCompactVoiceMode)
        }
        if userDefaults.object(forKey: PrefKey.hasCompletedOnboarding) != nil {
            self.hasCompletedOnboarding = userDefaults.bool(forKey: PrefKey.hasCompletedOnboarding)
        }
        if userDefaults.object(forKey: PrefKey.hasDismissedWelcomeCard) != nil {
            self.hasDismissedWelcomeCard = userDefaults.bool(forKey: PrefKey.hasDismissedWelcomeCard)
        }
        if let rawVoice = userDefaults.string(forKey: PrefKey.voice),
           let parsed = GeminiVoice(rawValue: rawVoice) {
            self.voice = parsed
        }

        self.hudMode = self.startInCompactVoiceMode ? .compactOrb : .expandedBar
    }

    // MARK: - Controls, Onboarding & Permissions

    public func startMonitoringControls() {
        guard !isHumanControlStarted else { return }
        isHumanControlStarted = true
        Task<Void, Never> { [weak self] in
            guard let self else { return }
            let bounds = await self.services.screenCapture.activeDisplayBounds()
            self.overlayState.displayBounds = bounds
            do {
                try await self.services.humanControl.start { [weak self] event in
                    Task<Void, Never> { @MainActor [weak self] in
                        guard let self else { return }
                        await self.handleHumanControlEvent(event)
                    }
                }
            } catch {
                self.lastErrorMessage = error.localizedDescription
            }
        }
    }

    public func refreshPermissions() {
        let hasKey = keyStore.loadAPIKey() != nil
        isUsingEnvironmentAPIKey = keyStore.isUsingEnvironmentKey
        permissions = services.permissions.currentPermissions(apiKeyConfigured: hasKey)
    }

    public func requestPermission(_ kind: PermissionKind) {
        switch kind {
        case .screenRecording:
            _ = services.permissions.requestScreenCaptureAccess()
            refreshPermissions()
        case .accessibility:
            _ = services.permissions.requestAccessibilityAccess(prompt: true)
            refreshPermissions()
        case .microphone:
            Task<Void, Never> { [weak self] in
                guard let self else { return }
                _ = await self.services.permissions.requestMicrophoneAccess()
                self.refreshPermissions()
            }
        case .camera:
            Task<Void, Never> { [weak self] in
                guard let self else { return }
                _ = await self.services.permissions.requestCameraAccess()
                self.refreshPermissions()
            }
        }
    }

    public func openSystemSettings(for kind: PermissionKind) {
        services.permissions.openSystemSettings(for: kind)
    }

    public func saveAPIKey(_ key: String) {
        _ = keyStore.saveAPIKey(key)
        refreshPermissions()
        if permissions.apiKeyConfigured {
            lastErrorMessage = nil
        }
    }

    public func clearStoredAPIKey() {
        _ = keyStore.deleteStoredAPIKey()
        refreshPermissions()
    }

    public func completeOnboarding() {
        hasCompletedOnboarding = true
        hasDismissedOnboardingThisLaunch = true
        userDefaults.set(true, forKey: PrefKey.hasCompletedOnboarding)
        refreshPermissions()
    }

    public func dismissOnboardingForSession() {
        hasDismissedOnboardingThisLaunch = true
    }

    public func reopenOnboarding() {
        hasDismissedOnboardingThisLaunch = false
        onOpenOnboardingRequested?()
    }

    public func dismissWelcomeCard() {
        hasDismissedWelcomeCard = true
        userDefaults.set(true, forKey: PrefKey.hasDismissedWelcomeCard)
    }

    // MARK: - HUD Mode & Exact Skydive Settings

    public func setHUDMode(_ newMode: HUDPresentationMode) {
        hudMode = newMode
    }

    /// Toggles smoothly between Expanded Typing Bar (`Talk or type`) and Compact Voice HUD (`Cloud-Orb + Pill`),
    /// matching Skydive's `⌘D` / Orb-click workflow without dropping live session context.
    public func toggleInputMode() async {
        switch hudMode {
        case .expandedBar:
            hudMode = .compactOrb
            isMicMuted = false
            await services.audioDuplex.setInputMuted(false)
            if !lifecycleState.isSessionActive && permissions.apiKeyConfigured {
                await startSession()
            }
        case .compactOrb:
            hudMode = .expandedBar
            isMicMuted = true
            await services.audioDuplex.setInputMuted(true)
            if lifecycleState.isSessionActive {
                try? await liveClient.sendAudioStreamEnd()
            }
        }
    }

    public func setActionSpeed(_ speed: ActionSpeed) {
        actionSpeed = speed
        userDefaults.set(speed.rawValue, forKey: PrefKey.actionSpeed)
    }

    public func setModelSpeed(_ speed: ModelSpeed) async {
        guard modelSpeed != speed else { return }
        modelSpeed = speed
        userDefaults.set(speed.rawValue, forKey: PrefKey.modelSpeed)
        if lifecycleState.isSessionActive {
            await reconnectSession(preserveHandle: false)
        }
    }

    public func setResponseStyle(_ style: ResponseStyle) async {
        guard responseStyle != style else { return }
        responseStyle = style
        userDefaults.set(style.rawValue, forKey: PrefKey.responseStyle)
        if !style.speaksAloud {
            await services.audioDuplex.flushPlayback()
            outputAudioLevel = 0
        }
        await pushLiveContextUpdateIfConnected()
    }

    public func setCustomInstructions(_ instructions: String) async {
        let trimmed = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        customInstructions = trimmed
        userDefaults.set(trimmed, forKey: PrefKey.customInstructions)
        await pushLiveContextUpdateIfConnected()
    }

    public func setConfirmSensitiveActions(_ enabled: Bool) {
        confirmSensitiveActions = enabled
        userDefaults.set(enabled, forKey: PrefKey.confirmSensitiveActions)
    }

    public func setPauseOnPhysicalMouseMove(_ enabled: Bool) {
        pauseOnPhysicalMouseMove = enabled
        userDefaults.set(enabled, forKey: PrefKey.pauseOnPhysicalMouseMove)
    }

    public func setStartInCompactVoiceMode(_ enabled: Bool) {
        startInCompactVoiceMode = enabled
        userDefaults.set(enabled, forKey: PrefKey.startInCompactVoiceMode)
    }

    public func setReasoningTier(_ tier: ReasoningTier) async {
        await setModelSpeed(tier)
    }

    public func setVoice(_ newVoice: GeminiVoice) async {
        guard voice != newVoice else { return }
        voice = newVoice
        userDefaults.set(newVoice.rawValue, forKey: PrefKey.voice)
        if lifecycleState.isSessionActive {
            await reconnectSession(preserveHandle: true)
        }
    }

    public func setMode(_ newMode: AgentMode) async {
        guard mode != newMode else { return }
        mode = newMode
        if newMode == .voice {
            overlayState.clearAllOverlays()
            overlayState.ghostCursorVisible = false
        }

        guard lifecycleState.isSessionActive, await liveClient.isConnected else { return }

        if modelSpeed == .nativeCU {
            await reconnectSession(preserveHandle: true)
            return
        }

        await pushLiveContextUpdateIfConnected()
        if lifecycleState == .listening || lifecycleState == .guiding {
            lifecycleState = (newMode == .guide) ? .guiding : .listening
            updateDefaultTaskLabelForLifecycle()
        }
    }

    public func toggleMicMute() async {
        isMicMuted.toggle()
        await services.audioDuplex.setInputMuted(isMicMuted)
        if isMicMuted && lifecycleState.isSessionActive {
            try? await liveClient.sendAudioStreamEnd()
        }
        if !isMicMuted && !lifecycleState.isSessionActive && permissions.apiKeyConfigured {
            await startSession()
        }
    }

    /// Lightweight live connection check for Settings / Onboarding verification.
    public func testAPIConnection() async -> Result<String, Error> {
        guard let apiKey = keyStore.loadAPIKey(), !apiKey.isEmpty else {
            return .failure(GeminiLiveClientError.missingAPIKey)
        }
        let probeClient = GeminiLiveClient()
        let config = GeminiLiveSessionConfig(
            mode: .voice,
            reasoningTier: .fastest,
            voice: voice,
            responseStyle: responseStyle,
            customInstructions: "",
            proactiveVideo: false
        )
        do {
            let stream = try await probeClient.connect(apiKey: apiKey, config: config)
            let result: Result<String, Error> = await withTaskGroup(of: Result<String, Error>.self) { group in
                group.addTask {
                    for await event in stream {
                        switch event {
                        case .setupComplete:
                            return .success(L10n.t("已连接至 Gemini 4 Live", "Connected to Gemini 4 Live"))
                        case .disconnected(let code, let reason):
                            let msg = L10n.t(
                                "连接已断开（\(code ?? 0)）：\(reason ?? "连接已关闭")",
                                "Disconnected (\(code ?? 0)): \(reason ?? "closed")"
                            )
                            return .failure(NSError(domain: "OpenSkyDive", code: code ?? -1, userInfo: [NSLocalizedDescriptionKey: msg]))
                        case .error(let msg):
                            return .failure(NSError(domain: "OpenSkyDive", code: -1, userInfo: [NSLocalizedDescriptionKey: msg]))
                        default:
                            continue
                        }
                    }
                    return .failure(GeminiLiveClientError.notConnected)
                }
                group.addTask {
                    try? await Task.sleep(for: .seconds(10))
                    return .failure(NSError(
                        domain: "OpenSkyDive",
                        code: -1001,
                        userInfo: [NSLocalizedDescriptionKey: L10n.t("连接超时（10 秒）。", "Connection timed out after 10s.")]
                    ))
                }
                let first = await group.next() ?? .failure(GeminiLiveClientError.notConnected)
                group.cancelAll()
                return first
            }
            await probeClient.disconnect(code: .normalClosure, reason: "Connection test complete")
            return result
        } catch {
            await probeClient.disconnect(code: .normalClosure, reason: "Connection test failed")
            return .failure(error)
        }
    }

    // MARK: - Session Lifecycle

    public func toggleSession() async {
        if lifecycleState.isSessionActive {
            await stopSession()
        } else {
            await startSession()
        }
    }

    public func startSession() async {
        stopDemoPreview()
        refreshPermissions()

        guard let apiKey = keyStore.loadAPIKey(), !apiKey.isEmpty else {
            lastErrorMessage = L10n.t("请先配置 Gemini API 密钥", "Missing GEMINI_API_KEY")
            lifecycleState = .error
            dynamicTaskLabel = L10n.t("请先配置密钥", "Add Gemini API key")
            return
        }

        cancelIdleWatchdog()
        lastErrorMessage = nil
        lifecycleState = .connecting
        dynamicTaskLabel = L10n.t("连接中…", "Connecting...")
        cancelledCallIDs.removeAll()
        outputTranscriptBuffer = ""
        didModelEmitTextCardThisTurn = false

        let bounds = await services.screenCapture.activeDisplayBounds()
        overlayState.displayBounds = bounds

        let config = GeminiLiveSessionConfig(
            mode: mode,
            reasoningTier: modelSpeed,
            voice: voice,
            responseStyle: responseStyle,
            customInstructions: customInstructions,
            proactiveVideo: proactiveVideoEnabled,
            sessionResumptionHandle: savedResumptionHandle
        )

        do {
            let stream = try await liveClient.connect(apiKey: apiKey, config: config)
            eventLoopTask?.cancel()
            eventLoopTask = Task<Void, Never> { [weak self] in
                guard let self else { return }
                for await event in stream {
                    if Task.isCancelled { break }
                    await self.handleLiveEvent(event)
                }
            }
        } catch {
            lifecycleState = .error
            dynamicTaskLabel = L10n.t("连接失败", "Connection failed")
            lastErrorMessage = error.localizedDescription
        }
    }

    /// Stops the currently running task / demo / speech immediately WITHOUT closing the HUD or session.
    public func stopCurrentTask() async {
        if isDemoPreviewRunning {
            stopDemoPreview()
            return
        }

        activeToolTask?.cancel()
        activeToolTask = nil
        await resolvePendingConfirmation(approved: false)
        await services.humanControl.setAgentActing(false)
        await services.audioDuplex.flushPlayback()
        cancelAllOverlayEffectTasks()
        overlayState.activeEffects.removeAll()
        overlayState.ghostCursorVisible = false
        activeTelemetry = nil
        outputTranscriptBuffer = ""
        finalizeLiveReplyCardStreaming()

        if await liveClient.isConnected {
            try? await liveClient.sendClientContent(
                role: "user",
                text: "[USER_STOPPED_TASK] Stop the current task immediately and await my next instruction.",
                turnComplete: false
            )
            lifecycleState = (mode == .guide) ? .guiding : .listening
            dynamicTaskLabel = L10n.t("已停止当前任务", "Listening")
        } else {
            lifecycleState = .idle
            dynamicTaskLabel = L10n.t("待命", "Ready")
        }
    }

    public func stopSession() async {
        isReconnecting = false
        stopDemoPreview()
        cancelIdleWatchdog()
        cancelAllOverlayEffectTasks()
        await resolvePendingConfirmation(approved: false)
        activeToolTask?.cancel()
        activeToolTask = nil
        eventLoopTask?.cancel()
        eventLoopTask = nil

        await closeCameraPreview()
        await services.humanControl.setAgentActing(false)
        await services.screenCapture.stopStreaming()
        await services.audioDuplex.stop()
        await liveClient.disconnect(code: .normalClosure, reason: "User stopped session")

        isScreenStreaming = false
        inputAudioLevel = 0
        outputAudioLevel = 0
        activeTelemetry = nil
        overlayState.ghostCursorVisible = false
        overlayState.clearAllOverlays()
        overlayState.activeEffects.removeAll()
        overlayState.yieldedToastPoint = nil
        lifecycleState = .idle
        dynamicTaskLabel = L10n.t("待命", "Ready")
    }

    public func sendTextCommand(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        dismissWelcomeCard()
        if isDemoPreviewRunning {
            stopDemoPreview()
        }

        latestTranscript = TranscriptSnippet(role: .user, text: trimmed)

        // If a confirmation popover is waiting, allow typing "yes" / "cancel" too!
        if pendingConfirmation != nil, let decision = VoiceConfirmationMatcher.match(trimmed) {
            switch decision {
            case .approve:
                await approveConfirmation()
            case .reject:
                await rejectConfirmation()
            }
            return
        }

        if !lifecycleState.isSessionActive {
            await startSession()
            // Wait briefly for setupComplete before sending the prompt.
            for _ in 0..<40 {
                if lifecycleState != .connecting { break }
                try? await Task.sleep(nanoseconds: 75_000_000)
            }
        }

        if lifecycleState == .yielded {
            await resumeFromYield()
        }

        guard await liveClient.isConnected else { return }
        lifecycleState = .thinking
        dynamicTaskLabel = Self.humanizePromptForHUD(trimmed)
        didModelEmitTextCardThisTurn = false
        outputTranscriptBuffer = ""

        do {
            if let jpeg = await captureCurrentFrameJPEG() {
                try? await liveClient.sendVideoJPEG(jpeg)
            }
            try await liveClient.sendText(trimmed)
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    // MARK: - Overlay Dismissal & Floating Camera Preview

    /// Dismisses a single floating overlay item by its unique `UUID` (e.g. clicking hover upper-left `×`).
    public func dismissOverlay(id: UUID) {
        resizeMarqueeTasks.removeValue(forKey: id)?.cancel()
        sketchDrawingTasks.removeValue(forKey: id)?.cancel()
        overlayState.removeOverlay(id: id)
    }

    /// Dismisses overlay item(s) matching a semantic `key`, or clears everything when `key` is `"all"`.
    public func dismissOverlay(key: String) {
        overlayState.removeOverlay(key: key)
    }

    public func clearAllOverlays() {
        cancelOverlayTimers()
        overlayState.clearAllOverlays()
    }

    public func clearAnnotations() {
        clearAllOverlays()
    }

    public func openCameraPreview() async {
        guard let camera = services.cameraCapture else {
            lastErrorMessage = L10n.t("当前设备未检测到可用摄像头", "No camera service available.")
            return
        }
        do {
            try await camera.start { [weak self] jpeg in
                Task<Void, Never> { [weak self] in
                    guard let self else { return }
                    let active = await MainActor.run { self.isCameraPreviewOpen && self.lifecycleState.isSessionActive }
                    guard active else { return }
                    try? await self.liveClient.sendVideoJPEG(jpeg)
                }
            }
            isCameraPreviewOpen = true
            dynamicTaskLabel = L10n.t("实时镜头", "Camera preview")
            refreshPermissions()
        } catch {
            isCameraPreviewOpen = false
            lastErrorMessage = error.localizedDescription
        }
    }

    public func closeCameraPreview() async {
        guard isCameraPreviewOpen || services.cameraCapture != nil else { return }
        isCameraPreviewOpen = false
        await services.cameraCapture?.stop()
        if lifecycleState == .listening {
            dynamicTaskLabel = L10n.t("聆听中", "Listening")
        }
    }

    // MARK: - Human-in-the-Loop Controls

    public func approveConfirmation() async {
        await resolvePendingConfirmation(approved: true)
    }

    public func rejectConfirmation() async {
        await resolvePendingConfirmation(approved: false)
    }

    public func resumeFromYield() async {
        guard lifecycleState == .yielded else { return }
        cancelIdleWatchdog()
        overlayState.yieldedToastPoint = nil

        if !(await liveClient.isConnected) {
            await startSession()
            return
        }

        lifecycleState = (mode == .guide) ? .guiding : .listening
        dynamicTaskLabel = L10n.t("聆听中", "Listening")
        try? await liveClient.sendClientContent(
            role: "user",
            text: "[USER_RESUMED] User resumed OpenSkyDive control.",
            turnComplete: false
        )
    }

    public func emergencyStop() async {
        triggerAbortFlash()
        lifecycleState = .aborted
        dynamicTaskLabel = L10n.t("已停止", "Stopped")
        await stopSession()
    }

    // MARK: - Authentic Skydive Visual Demo Preview

    public func triggerDemoPreview() {
        if isDemoPreviewRunning {
            stopDemoPreview()
            return
        }
        guard !lifecycleState.isSessionActive else { return }

        dismissWelcomeCard()
        let runID = UUID()
        activeDemoRunID = runID
        isDemoPreviewRunning = true
        demoTask = Task<Void, Never> { [weak self] in
            guard let self else { return }
            defer {
                if !Task.isCancelled && self.activeDemoRunID == runID {
                    self.finishDemoCleanup()
                }
            }
            let bounds = await self.services.screenCapture.activeDisplayBounds()
            guard !Task.isCancelled, self.activeDemoRunID == runID else { return }
            self.overlayState.displayBounds = bounds

            // Phase 1: Floating frosted white guide card + pointer arrow (Photoshop Quick Selection demo)
            self.lifecycleState = .guiding
            self.dynamicTaskLabel = L10n.t("引导：快速选择", "Guide: Quick Selection")
            self.overlayState.clearAllOverlays()
            self.cancelAllOverlayEffectTasks()
            self.overlayState.activeEffects.removeAll()

            let guideKey = "demo_ps_guide"
            let arrowKey = "demo_ps_arrow"
            let highlightKey = "demo_ps_highlight"
            let targetPoint = NormalizedPoint(x: 210, y: 410)
            let cardOrigin = NormalizedPoint(x: 340, y: 310)
            let guideCopy = L10n.t(
                "1. 左侧工具栏已高亮「快速选择 (W)」，点击它即可选中前景樱花。",
                "1. Quick Selection (W) is highlighted on the left toolbar — drag across the subject to mask it."
            )

            self.overlayState.textCards = [
                OverlayTextCard(
                    key: guideKey,
                    text: guideCopy,
                    normalizedOrigin: cardOrigin,
                    normalizedWidth: 290,
                    backgroundColorHex: "#FFFFFF",
                    textColorHex: "#111318",
                    fontSize: 16,
                    isStreaming: true
                )
            ]
            self.overlayState.arrows = [
                OverlayArrow(
                    key: arrowKey,
                    from: NormalizedPoint(x: 335, y: 345),
                    to: NormalizedPoint(x: 228, y: 404),
                    colorHex: "#FFFFFF",
                    curved: true
                )
            ]
            self.overlayState.highlights = [
                OverlayHighlight(
                    key: highlightKey,
                    center: targetPoint,
                    normalizedRadius: 34,
                    colorHex: "#2FA4FF",
                    style: .circle
                )
            ]
            self.latestTranscript = TranscriptSnippet(role: .assistant, text: guideCopy)
            try? await Task.sleep(nanoseconds: 900_000_000)
            if Task.isCancelled { return }
            if let idx = self.overlayState.textCards.firstIndex(where: { $0.key == guideKey }) {
                self.overlayState.textCards[idx].isStreaming = false
            }
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if Task.isCancelled { return }

            // Phase 2: Live voice/text recolor to vibrant green (#34C759) + resize marquee ("make it bigger")
            self.dynamicTaskLabel = L10n.t("改绿并放大卡片", "Style card green & bigger")
            self.latestTranscript = TranscriptSnippet(
                role: .user,
                text: L10n.t("把卡片背景改成绿色，再把字放大一点", "Change the background to green and make it bigger")
            )
            self.applyOverlayTextCard(
                id: guideKey,
                text: guideCopy,
                point: cardOrigin,
                width: 345,
                bgColor: "#34C759",
                textColor: "#111318",
                fontSize: 19,
                streaming: false
            )
            self.applyOverlayArrow(
                id: arrowKey,
                from: NormalizedPoint(x: 335, y: 345),
                to: NormalizedPoint(x: 228, y: 404),
                color: "#34C759",
                curved: true
            )
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if Task.isCancelled { return }

            // Phase 3: Swiss Railway Clock vector sketch + multi-step checklist checking off 1 -> 2 -> 3
            self.lifecycleState = .acting
            self.dynamicTaskLabel = L10n.t("绘制瑞士铁路时钟", "Build the Swiss clock")
            self.overlayState.clearAllOverlays()
            self.cancelAllOverlayEffectTasks()
            self.overlayState.activeEffects.removeAll()

            let clockPaths: [[NormalizedPoint]] = [
                [
                    NormalizedPoint(x: 320, y: 380), NormalizedPoint(x: 365, y: 394),
                    NormalizedPoint(x: 395, y: 430), NormalizedPoint(x: 400, y: 475),
                    NormalizedPoint(x: 382, y: 518), NormalizedPoint(x: 344, y: 540),
                    NormalizedPoint(x: 296, y: 540), NormalizedPoint(x: 258, y: 518),
                    NormalizedPoint(x: 240, y: 475), NormalizedPoint(x: 245, y: 430),
                    NormalizedPoint(x: 275, y: 394), NormalizedPoint(x: 320, y: 380)
                ],
                [NormalizedPoint(x: 320, y: 460), NormalizedPoint(x: 320, y: 408)],
                [NormalizedPoint(x: 320, y: 460), NormalizedPoint(x: 368, y: 460)]
            ]
            let clockTitle = L10n.t("瑞士铁路时钟", "Swiss Railway Clock")
            self.applyOverlaySketch(
                id: "demo_clock_sketch",
                paths: clockPaths,
                label: clockTitle,
                point: NormalizedPoint(x: 320, y: 460),
                color: "#FFFFFF"
            )
            self.applyOverlayChecklist(
                id: "demo_clock_checklist",
                title: clockTitle,
                items: [
                    L10n.t("绘制极简表盘与刻度", "Draw circular clock face"),
                    L10n.t("添加红点秒针", "Add bold minute markers"),
                    L10n.t("启用实时走时动画", "Style red paddle second hand")
                ],
                point: NormalizedPoint(x: 455, y: 375)
            )
            try? await Task.sleep(nanoseconds: 750_000_000)
            if Task.isCancelled { return }

            for idx in 0..<3 {
                self.applyOverlayCheckItem(id: "demo_clock_checklist", index: idx, checked: true)
                try? await Task.sleep(nanoseconds: 650_000_000)
                if Task.isCancelled { return }
            }

            // Phase 4: Contextual dark confirmation popover
            self.overlayState.clearAllOverlays()
            let confirmNorm = NormalizedPoint(x: 720, y: 680)
            let confirmDisplay = confirmNorm.toDisplayPoint(in: bounds)
            let confirmation = PendingConfirmation(
                callID: "demo_confirm",
                toolName: "click",
                actionSummary: L10n.t("发送邮件", "send email"),
                reason: L10n.t("发送外部邮件前需要你的确认。", "External communication requires approval."),
                category: .communicationTool,
                normalizedPoint: confirmNorm,
                displayPoint: confirmDisplay,
                isBuiltInSafetyDecision: false
            )
            self.lifecycleState = .awaitingConfirmation
            self.pendingConfirmation = confirmation
            self.dynamicTaskLabel = confirmation.tabPromptLabel
            await self.services.humanControl.setAwaitingConfirmation(true)

            // Wait up to 2.6s or until user presses Tab / clicks / cancels
            for _ in 0..<26 {
                if Task.isCancelled || self.activeDemoRunID != runID || self.pendingConfirmation == nil { break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            if !Task.isCancelled && self.activeDemoRunID == runID {
                await self.services.humanControl.setAwaitingConfirmation(false)
            }
        }
    }

    public func stopDemoPreview() {
        activeDemoRunID = nil
        demoTask?.cancel()
        demoTask = nil
        if isDemoPreviewRunning {
            finishDemoCleanup()
        }
    }

    private func finishDemoCleanup() {
        activeDemoRunID = nil
        isDemoPreviewRunning = false
        pendingConfirmation = nil
        Task<Void, Never> { [services] in
            await services.humanControl.setAwaitingConfirmation(false)
        }
        cancelAllOverlayEffectTasks()
        cancelOverlayTimers()
        overlayState.ghostCursorVisible = false
        overlayState.clearAllOverlays()
        overlayState.activeEffects.removeAll()
        if !lifecycleState.isSessionActive || lifecycleState == .acting || lifecycleState == .guiding || lifecycleState == .awaitingConfirmation {
            lifecycleState = .idle
            dynamicTaskLabel = L10n.t("待命", "Ready")
        }
    }

    // MARK: - Live Event Handling (internal for testability)

    internal func handleLiveEvent(_ event: GeminiLiveEvent) async {
        switch event {
        case .connected:
            break

        case .setupComplete:
            lifecycleState = (mode == .guide) ? .guiding : .listening
            dynamicTaskLabel = L10n.t("聆听中", "Listening")
            await startMediaPipelines()

        case .audioPCM24k(let pcmData):
            // In `cardsOnly` silent mode, mute speaker playback cleanly while visual cards stream!
            if lifecycleState != .aborted && responseStyle.speaksAloud {
                await services.audioDuplex.enqueueOutputPCM24k(pcmData)
            }

        case .inputTranscript(let text, let isInterim):
            if !text.isEmpty {
                latestTranscript = TranscriptSnippet(role: .user, text: isInterim ? text + "…" : text)
                // Hands-free voice approval / cancellation while confirmation popover is active!
                if pendingConfirmation != nil, let decision = VoiceConfirmationMatcher.match(text) {
                    switch decision {
                    case .approve:
                        await approveConfirmation()
                    case .reject:
                        await rejectConfirmation()
                    }
                }
            }

        case .outputTranscript(let delta):
            outputTranscriptBuffer += delta
            let trimmed = outputTranscriptBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                latestTranscript = TranscriptSnippet(role: .assistant, text: trimmed)
                // In `cardsOnly` mode, stream model reply into a floating Skydive Text Card with trailing `●`
                // unless Gemini already emitted its own explicit `overlay_text_card` during this turn.
                if responseStyle == .cardsOnly && !didModelEmitTextCardThisTurn {
                    applyOverlayTextCard(
                        id: Self.liveReplyCardKey,
                        text: trimmed,
                        point: NormalizedPoint(x: 500, y: 210),
                        width: 340,
                        bgColor: "#FFFFFF",
                        textColor: "#111318",
                        fontSize: 16,
                        streaming: true
                    )
                }
            }

        case .interrupted:
            await services.audioDuplex.flushPlayback()
            outputTranscriptBuffer = ""
            didModelEmitTextCardThisTurn = false
            finalizeLiveReplyCardStreaming()
            activeToolTask?.cancel()
            activeToolTask = nil
            await services.humanControl.setAgentActing(false)
            await resolvePendingConfirmation(approved: false)
            overlayState.ghostCursorVisible = false
            if lifecycleState != .yielded && lifecycleState != .idle {
                lifecycleState = (mode == .guide) ? .guiding : .listening
                dynamicTaskLabel = L10n.t("聆听中", "Listening")
            }

        case .toolCallCancellation(let ids):
            for id in ids {
                cancelledCallIDs.insert(id)
            }
            if let pending = pendingConfirmation, ids.contains(pending.callID) {
                await resolvePendingConfirmation(approved: false)
            }
            activeToolTask?.cancel()
            activeToolTask = nil
            await services.humanControl.setAgentActing(false)
            overlayState.ghostCursorVisible = false

        case .toolCalls(let calls):
            activeToolTask?.cancel()
            activeToolTask = Task<Void, Never> { [weak self] in
                guard let self else { return }
                await self.executeToolCalls(calls)
            }

        case .generationComplete:
            finalizeLiveReplyCardStreaming()

        case .turnComplete(let interactionStatus):
            if interactionStatus != .inProgress {
                outputTranscriptBuffer = ""
                didModelEmitTextCardThisTurn = false
                finalizeLiveReplyCardStreaming()
            } else if !outputTranscriptBuffer.isEmpty && !outputTranscriptBuffer.hasSuffix(" ") {
                outputTranscriptBuffer += " "
            }
            if modelSpeed.usesInteractionStatusLifecycle {
                if interactionStatus == .inProgress {
                    if lifecycleState == .listening || lifecycleState == .guiding {
                        lifecycleState = .thinking
                        dynamicTaskLabel = L10n.t("处理中", "Working")
                    }
                } else if interactionStatus == .idle {
                    if lifecycleState == .thinking || lifecycleState == .acting {
                        lifecycleState = (mode == .guide) ? .guiding : .listening
                        dynamicTaskLabel = L10n.t("聆听中", "Listening")
                    }
                }
            } else {
                if lifecycleState == .thinking || lifecycleState == .acting {
                    lifecycleState = (mode == .guide) ? .guiding : .listening
                    dynamicTaskLabel = L10n.t("聆听中", "Listening")
                }
            }

        case .sessionResumption(let handle, let resumable):
            if resumable, !handle.isEmpty {
                savedResumptionHandle = handle
            }

        case .goAway:
            if !isReconnecting && lifecycleState.isSessionActive {
                await reconnectSession(preserveHandle: true)
            }

        case .usage:
            break

        case .disconnected(let code, let reason):
            guard !isReconnecting else { return }
            await services.humanControl.setAgentActing(false)
            await services.humanControl.setAwaitingConfirmation(false)
            await services.screenCapture.stopStreaming()
            await services.audioDuplex.stop()
            await closeCameraPreview()
            isScreenStreaming = false
            inputAudioLevel = 0
            outputAudioLevel = 0
            overlayState.ghostCursorVisible = false

            if lifecycleState == .yielded {
                return
            }

            if let code, code != 1000 {
                lastErrorMessage = L10n.t(
                    "连接已断开（\(code)）：\(reason ?? "连接已关闭")",
                    "Disconnected (\(code)): \(reason ?? "connection closed")"
                )
                lifecycleState = .error
                dynamicTaskLabel = L10n.t("连接已断开", "Disconnected")
            } else if lifecycleState != .idle {
                lifecycleState = .idle
                dynamicTaskLabel = L10n.t("待命", "Ready")
            }

        case .error(let msg):
            lastErrorMessage = msg
        }
    }

    private func startMediaPipelines() async {
        // Start ScreenCaptureKit live 1fps JPEG stream (tuned by ModelSpeed).
        do {
            try await services.screenCapture.startStreaming(
                fps: 1,
                maxDimension: modelSpeed.streamMaxDimension,
                jpegQuality: modelSpeed.streamJPEGQuality
            ) { [weak self] frame in
                Task<Void, Never> { @MainActor [weak self] in
                    guard let self else { return }
                    self.latestCapturedJPEG = frame.jpegData
                    self.latestFrameTimestamp = frame.timestamp
                    self.overlayState.displayBounds = frame.displayBounds
                    self.isScreenStreaming = true
                    // Pause desktop frames while webcam preview is actively streaming or session yielded
                    guard self.lifecycleState != .yielded,
                          self.lifecycleState != .idle,
                          !self.isCameraPreviewOpen else { return }
                    try? await self.liveClient.sendVideoJPEG(frame.jpegData)
                }
            }
        } catch {
            isScreenStreaming = false
            lastErrorMessage = L10n.t(
                "请先开启屏幕录制权限：\(error.localizedDescription)",
                "Screen capture unavailable: \(error.localizedDescription)"
            )
        }

        // Start AVAudioEngine 16kHz input + 24kHz output duplex stream.
        do {
            try await services.audioDuplex.start(
                onInputPCM16k: { [weak self] pcm in
                    Task<Void, Never> { [weak self] in
                        guard let self else { return }
                        let canSend = await MainActor.run {
                            // Keep microphone streaming during confirmation so voice "yes / go ahead" works!
                            !self.isMicMuted && self.lifecycleState != .yielded && self.lifecycleState.isSessionActive
                        }
                        guard canSend else { return }
                        try? await self.liveClient.sendAudioPCM16k(pcm)
                    }
                },
                onInputLevel: { [weak self] level in
                    Task<Void, Never> { @MainActor [weak self] in
                        self?.inputAudioLevel = level
                    }
                },
                onOutputLevel: { [weak self] level in
                    Task<Void, Never> { @MainActor [weak self] in
                        self?.outputAudioLevel = level
                    }
                }
            )
            await services.audioDuplex.setInputMuted(isMicMuted)
        } catch {
            lastErrorMessage = L10n.t(
                "麦克风暂不可用（已启用文字输入模式）：\(error.localizedDescription)",
                "Audio unavailable (typing mode active): \(error.localizedDescription)"
            )
        }
    }

    private func reconnectSession(preserveHandle: Bool) async {
        isReconnecting = true
        if !preserveHandle {
            savedResumptionHandle = nil
            await liveClient.clearResumptionHandle()
        }
        await services.humanControl.setAgentActing(false)
        await services.humanControl.setAwaitingConfirmation(false)
        await services.screenCapture.stopStreaming()
        await services.audioDuplex.stop()
        eventLoopTask?.cancel()
        eventLoopTask = nil
        await liveClient.disconnect(code: .normalClosure, reason: "Reconnecting")
        isReconnecting = false
        await startSession()
    }

    private func pushLiveContextUpdateIfConnected() async {
        guard lifecycleState.isSessionActive, await liveClient.isConnected else { return }
        guard modelSpeed != .nativeCU else {
            await reconnectSession(preserveHandle: true)
            return
        }
        let prompt = SystemPrompts.instruction(
            for: mode,
            tier: modelSpeed,
            responseStyle: responseStyle,
            customInstructions: customInstructions
        )
        let tools = GeminiToolCatalog.tools(for: mode, tier: modelSpeed)
        do {
            try await liveClient.sendContextUpdate(systemInstruction: prompt, tools: tools)
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    // MARK: - Tool Call Execution & Dual Safety Gate

    private func executeToolCalls(_ calls: [GeminiFunctionCall]) async {
        var responses: [GeminiFunctionResponse] = []
        let scheduling: FunctionResponseScheduling? = modelSpeed.supportsToolResponseScheduling ? .whenIdle : nil

        for call in calls {
            let callID = call.id ?? UUID().uuidString
            if Task.isCancelled || cancelledCallIDs.remove(callID) != nil {
                break
            }

            if lifecycleState == .yielded || lifecycleState == .aborted {
                responses.append(
                    GeminiFunctionResponse(
                        id: callID,
                        name: call.name,
                        response: ["status": .string("yielded_to_user")],
                        scheduling: scheduling
                    )
                )
                continue
            }

            let rawArgs = call.args ?? [:]
            let builtInSafety = ComputerUseAction.extractSafetyDecision(from: rawArgs)

            let action: ComputerUseAction
            do {
                action = try ComputerUseAction.parse(name: call.name, args: rawArgs)
            } catch {
                pushTelemetry(tool: call.name, summary: "\(call.name)(invalid)", intent: error.localizedDescription, status: .error)
                responses.append(
                    GeminiFunctionResponse(
                        id: callID,
                        name: call.name,
                        response: ["error": .string(error.localizedDescription)],
                        scheduling: scheduling
                    )
                )
                continue
            }

            // Enforce Guide/Voice safety wall on client side if explicitly in non-act mode
            if mode != .act && action.isDesktopActuation {
                pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: "Blocked outside desktop control", status: .cancelled)
                responses.append(
                    GeminiFunctionResponse(
                        id: callID,
                        name: call.name,
                        response: ["error": .string("Desktop actuation is disabled in \(mode.rawValue) mode. Use Skydive overlay tools instead.")],
                        scheduling: scheduling
                    )
                )
                continue
            }

            // Dual Safety Gate
            let assessment = SafetyClassifier.evaluate(action: action, builtInDecision: builtInSafety)
            if assessment.isBlocked {
                pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: assessment.reason, status: .cancelled)
                responses.append(
                    GeminiFunctionResponse(
                        id: callID,
                        name: call.name,
                        response: ["error": .string("Blocked by safety policy: \(assessment.reason)")],
                        scheduling: scheduling
                    )
                )
                continue
            }

            let shouldConfirm: Bool
            if case .requestConfirmation = action {
                shouldConfirm = true
            } else if assessment.isBuiltInDecision {
                shouldConfirm = assessment.requiresConfirmation
            } else {
                shouldConfirm = confirmSensitiveActions && assessment.requiresConfirmation
            }

            var safetyAcknowledged = false
            if shouldConfirm {
                let targetNorm = action.targetPoint
                let targetDisplay = targetNorm?.toDisplayPoint(in: overlayState.displayBounds)
                let summary: String
                if case .requestConfirmation(let actionSummary, _, _) = action {
                    summary = actionSummary
                } else {
                    summary = action.humanTaskLabel
                }

                // Hover cursor directly over the target button just like real Skydive before showing `Tab to <action> now`!
                if let targetNorm {
                    try? await services.computerUse.execute(
                        .move(point: targetNorm, intent: "Hover target button"),
                        in: overlayState.displayBounds,
                        speed: actionSpeed
                    ) { _ in }
                }

                let confirmation = PendingConfirmation(
                    callID: callID,
                    toolName: action.canonicalName,
                    actionSummary: summary,
                    reason: assessment.reason,
                    category: assessment.category,
                    normalizedPoint: targetNorm,
                    displayPoint: targetDisplay,
                    isBuiltInSafetyDecision: assessment.isBuiltInDecision
                )
                pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: assessment.reason, status: .awaitingConfirm)
                lifecycleState = .awaitingConfirmation
                pendingConfirmation = confirmation
                dynamicTaskLabel = confirmation.tabPromptLabel
                await services.humanControl.setAwaitingConfirmation(true)

                let approved = await waitForConfirmation()
                await services.humanControl.setAwaitingConfirmation(false)
                pendingConfirmation = nil

                if !approved || Task.isCancelled {
                    pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: L10n.t("用户已取消", "Declined by user"), status: .cancelled)
                    if lifecycleState == .awaitingConfirmation {
                        lifecycleState = (mode == .guide) ? .guiding : .listening
                        dynamicTaskLabel = L10n.t("聆听中", "Listening")
                    }
                    responses.append(
                        GeminiFunctionResponse(
                            id: callID,
                            name: call.name,
                            response: [
                                "status": .string("rejected_by_user"),
                                "confirmed": .bool(false)
                            ],
                            scheduling: modelSpeed.supportsToolResponseScheduling ? .interrupt : nil
                        )
                    )
                    continue
                }

                safetyAcknowledged = true
                if case .requestConfirmation = action {
                    pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: L10n.t("用户已确认", "Confirmed by user"), status: .executed)
                    lifecycleState = .listening
                    dynamicTaskLabel = L10n.t("聆听中", "Listening")
                    responses.append(
                        GeminiFunctionResponse(
                            id: callID,
                            name: call.name,
                            response: [
                                "status": .string("confirmed_by_user"),
                                "confirmed": .bool(true)
                            ],
                            scheduling: scheduling
                        )
                    )
                    continue
                }
            }

            // Execute Skydive Overlay, Camera, Screenshot, and HITL primitives directly
            if let directResponse = await executeNonActuationAction(action, callID: callID, callName: call.name, scheduling: scheduling) {
                responses.append(directResponse)
                continue
            }

            // Execute macOS CGEvent Desktop Computer Use primitive
            lifecycleState = .acting
            dynamicTaskLabel = action.humanTaskLabel
            overlayState.ghostCursorVisible = true
            if let p = action.targetPoint {
                overlayState.ghostCursorNormalized = p
            }
            pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: action.humanTaskLabel, status: .pending)

            let bounds = overlayState.displayBounds
            await services.humanControl.setAgentActing(true)
            var actionPayload: [String: JSONValue] = [
                "status": .string("ok"),
                "executed": .bool(true)
            ]
            if safetyAcknowledged {
                actionPayload["safety_acknowledgement"] = .bool(true)
            }

            do {
                try await services.computerUse.execute(
                    action,
                    in: bounds,
                    speed: actionSpeed
                ) { [weak self] effectKind in
                    Task<Void, Never> { @MainActor [weak self] in
                        self?.pushOverlayEffect(effectKind)
                    }
                }
                updateLatestTelemetryStatus(.executed)
            } catch {
                actionPayload = [
                    "status": .string("error"),
                    "error": .string(error.localizedDescription)
                ]
                updateLatestTelemetryStatus(.error)
            }
            await services.humanControl.setAgentActing(false)

            // Wait briefly for macOS UI paint before capturing fresh post-action screenshot.
            try? await Task.sleep(nanoseconds: actionSpeed.postActionSettleNanoseconds)
            let frameParts = await makePostActionImageParts()

            responses.append(
                GeminiFunctionResponse(
                    id: callID,
                    name: call.name,
                    response: actionPayload,
                    parts: frameParts,
                    scheduling: scheduling
                )
            )
        }

        if !responses.isEmpty, await liveClient.isConnected {
            try? await liveClient.sendToolResponse(responses: responses)
        }

        if lifecycleState == .acting {
            lifecycleState = modelSpeed.usesInteractionStatusLifecycle ? .thinking : .listening
            dynamicTaskLabel = (lifecycleState == .thinking) ? L10n.t("处理中", "Working") : L10n.t("聆听中", "Listening")
        }
    }

    private func executeNonActuationAction(
        _ action: ComputerUseAction,
        callID: String,
        callName: String,
        scheduling: FunctionResponseScheduling?
    ) async -> GeminiFunctionResponse? {
        switch action {
        case .overlayTextCard(let id, let text, let point, let width, let bgColor, let textColor, let fontSize, let streaming, _):
            didModelEmitTextCardThisTurn = true
            dynamicTaskLabel = action.humanTaskLabel
            applyOverlayTextCard(
                id: id,
                text: text,
                point: point,
                width: width,
                bgColor: bgColor,
                textColor: textColor,
                fontSize: fontSize,
                streaming: streaming
            )
            pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: action.humanTaskLabel, status: .executed)
            return GeminiFunctionResponse(
                id: callID,
                name: callName,
                response: ["status": .string("ok"), "id": .string(id), "shown": .bool(true)],
                scheduling: scheduling
            )

        case .overlayArrow(let id, let from, let to, let color, let curved, _):
            dynamicTaskLabel = action.humanTaskLabel
            applyOverlayArrow(id: id, from: from, to: to, color: color, curved: curved)
            pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: action.humanTaskLabel, status: .executed)
            return GeminiFunctionResponse(
                id: callID,
                name: callName,
                response: ["status": .string("ok"), "id": .string(id), "drawn": .bool(true)],
                scheduling: scheduling
            )

        case .overlayCircleHighlight(let id, let point, let radius, let width, let height, let color, let style, _):
            dynamicTaskLabel = action.humanTaskLabel
            applyOverlayHighlight(id: id, point: point, radius: radius, width: width, height: height, color: color, style: style, label: nil)
            pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: action.humanTaskLabel, status: .executed)
            return GeminiFunctionResponse(
                id: callID,
                name: callName,
                response: ["status": .string("ok"), "id": .string(id), "drawn": .bool(true)],
                scheduling: scheduling
            )

        case .overlayChecklist(let id, let title, let items, let point, _):
            dynamicTaskLabel = action.humanTaskLabel
            applyOverlayChecklist(id: id, title: title, items: items, point: point)
            pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: action.humanTaskLabel, status: .executed)
            return GeminiFunctionResponse(
                id: callID,
                name: callName,
                response: ["status": .string("ok"), "id": .string(id), "count": .int(items.count)],
                scheduling: scheduling
            )

        case .overlayCheckItem(let id, let index, let checked, _):
            dynamicTaskLabel = action.humanTaskLabel
            let updated = applyOverlayCheckItem(id: id, index: index, checked: checked)
            pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: action.humanTaskLabel, status: updated ? .executed : .error)
            return GeminiFunctionResponse(
                id: callID,
                name: callName,
                response: ["status": .string(updated ? "ok" : "not_found"), "id": .string(id), "index": .int(index), "checked": .bool(checked)],
                scheduling: scheduling
            )

        case .overlaySketch(let id, let paths, let label, let point, let color, _):
            dynamicTaskLabel = action.humanTaskLabel
            applyOverlaySketch(id: id, paths: paths, label: label, point: point, color: color)
            pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: action.humanTaskLabel, status: .executed)
            return GeminiFunctionResponse(
                id: callID,
                name: callName,
                response: ["status": .string("ok"), "id": .string(id), "strokes": .int(paths.count)],
                scheduling: scheduling
            )

        case .overlayBadgeLabel(let id, let text, let point, let color, _):
            dynamicTaskLabel = action.humanTaskLabel
            applyOverlayBadgeLabel(id: id, text: text, point: point, color: color)
            pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: action.humanTaskLabel, status: .executed)
            return GeminiFunctionResponse(
                id: callID,
                name: callName,
                response: ["status": .string("ok"), "id": .string(id)],
                scheduling: scheduling
            )

        case .overlayClear(let id, _):
            dynamicTaskLabel = action.humanTaskLabel
            overlayState.removeOverlay(key: id)
            pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: action.humanTaskLabel, status: .executed)
            return GeminiFunctionResponse(
                id: callID,
                name: callName,
                response: ["status": .string("ok"), "cleared": .string(id ?? "all")],
                scheduling: scheduling
            )

        case .openCameraPreview:
            dynamicTaskLabel = L10n.t("打开实时镜头", "Opening camera")
            await openCameraPreview()
            pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: action.humanTaskLabel, status: isCameraPreviewOpen ? .executed : .error)
            var frameParts: [GeminiFunctionResponsePart]?
            if isCameraPreviewOpen, let camJPEG = try? await services.cameraCapture?.captureSingleFrameJPEG() {
                frameParts = [
                    GeminiFunctionResponsePart(
                        inlineData: BidiBlob(mimeType: OpenSkyDiveConstants.videoMimeType, rawData: camJPEG)
                    )
                ]
            }
            return GeminiFunctionResponse(
                id: callID,
                name: callName,
                response: [
                    "status": .string(isCameraPreviewOpen ? "ok" : "unavailable"),
                    "camera_open": .bool(isCameraPreviewOpen),
                    "message": .string(isCameraPreviewOpen ? "Floating camera preview is open and streaming frames." : (lastErrorMessage ?? "Camera unavailable."))
                ],
                parts: frameParts,
                scheduling: scheduling
            )

        case .closeCameraPreview:
            await closeCameraPreview()
            pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: action.humanTaskLabel, status: .executed)
            return GeminiFunctionResponse(
                id: callID,
                name: callName,
                response: ["status": .string("ok"), "camera_open": .bool(false)],
                scheduling: scheduling
            )

        case .annotateScreen(let shape, let point, let endPoint, let radius, let label, _):
            dynamicTaskLabel = action.humanTaskLabel
            let annotation = SpatialAnnotation(
                shape: shape,
                normalizedPoint: point,
                normalizedEndPoint: endPoint,
                normalizedRadius: radius ?? 48,
                label: label
            )
            overlayState.annotations.append(annotation)
            if overlayState.annotations.count > 8 {
                overlayState.annotations.removeFirst()
            }
            // Mirror into Skydive overlay collections so unified renderer displays legacy calls cleanly too
            let legacyKey = "legacy_\(annotation.id.uuidString)"
            switch shape {
            case .arrow:
                applyOverlayArrow(id: legacyKey, from: point, to: endPoint ?? point, color: "#FFFFFF", curved: true)
            case .circle:
                applyOverlayHighlight(id: legacyKey, point: point, radius: radius, width: nil, height: nil, color: "#2FA4FF", style: .circle, label: label)
            case .box:
                applyOverlayHighlight(id: legacyKey, point: point, radius: radius, width: nil, height: nil, color: "#2FA4FF", style: .box, label: label)
            case .spotlight:
                applyOverlayHighlight(id: legacyKey, point: point, radius: radius, width: nil, height: nil, color: "#2FA4FF", style: .spotlight, label: label)
            }
            pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: action.humanTaskLabel, status: .executed)
            return GeminiFunctionResponse(
                id: callID,
                name: callName,
                response: ["status": .string("ok"), "drawn": .bool(true)],
                scheduling: scheduling
            )

        case .clearAnnotations:
            clearAllOverlays()
            pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: action.humanTaskLabel, status: .executed)
            return GeminiFunctionResponse(
                id: callID,
                name: callName,
                response: ["status": .string("ok"), "cleared": .bool(true)],
                scheduling: scheduling
            )

        case .yieldToUser(let reason):
            pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: reason, status: .executed)
            lifecycleState = .yielded
            dynamicTaskLabel = L10n.t("已暂停 · 你正在控制", "Paused — you have control")
            overlayState.ghostCursorVisible = false
            scheduleIdleWatchdog()
            return GeminiFunctionResponse(
                id: callID,
                name: callName,
                response: ["status": .string("yielded_to_user"), "reason": .string(reason)],
                scheduling: scheduling
            )

        case .takeScreenshot:
            pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: action.humanTaskLabel, status: .executed)
            let frameParts = await makePostActionImageParts()
            return GeminiFunctionResponse(
                id: callID,
                name: callName,
                response: ["status": .string("ok")],
                parts: frameParts,
                scheduling: scheduling
            )

        case .requestConfirmation:
            return GeminiFunctionResponse(
                id: callID,
                name: callName,
                response: ["status": .string("confirmed_by_user"), "confirmed": .bool(true)],
                scheduling: scheduling
            )

        default:
            return nil
        }
    }

    // MARK: - Overlay Upsert Helpers

    private func applyOverlayTextCard(
        id: String,
        text: String?,
        point: NormalizedPoint?,
        width: Int?,
        bgColor: String?,
        textColor: String?,
        fontSize: Int?,
        streaming: Bool?
    ) {
        if let idx = overlayState.textCards.firstIndex(where: { $0.key == id }) {
            var existing = overlayState.textCards[idx]
            let prevWidth = existing.normalizedWidth
            let prevFont = existing.fontSize

            if let text { existing.text = text }
            if let point { existing.normalizedOrigin = point }
            if let width { existing.normalizedWidth = max(120, min(width, 820)) }
            if let bgColor {
                let normalizedBG = OverlayColorResolver.normalizeHex(bgColor, default: existing.backgroundColorHex)
                existing.backgroundColorHex = normalizedBG
                if textColor == nil {
                    existing.textColorHex = OverlayColorResolver.recommendedTextHex(forBackgroundHex: normalizedBG)
                }
            }
            if let textColor {
                existing.textColorHex = OverlayColorResolver.normalizeHex(textColor, default: existing.textColorHex)
            }
            if let fontSize {
                existing.fontSize = max(12, min(fontSize, 48))
            }
            if let streaming {
                existing.isStreaming = streaming
            }
            existing.updatedAt = Date()

            let sizeChanged = (existing.normalizedWidth != prevWidth) || (existing.fontSize != prevFont)
            if sizeChanged {
                existing.didResize = true
            }
            overlayState.textCards[idx] = existing

            if sizeChanged {
                scheduleResizeMarqueeClear(for: existing.id)
            }
        } else {
            let bgHex = OverlayColorResolver.normalizeHex(bgColor, default: "#FFFFFF")
            let txtHex = textColor != nil
                ? OverlayColorResolver.normalizeHex(textColor, default: "#111318")
                : OverlayColorResolver.recommendedTextHex(forBackgroundHex: bgHex)
            let card = OverlayTextCard(
                key: id,
                text: text ?? "",
                normalizedOrigin: point ?? NormalizedPoint(x: 500, y: 220),
                normalizedWidth: width,
                backgroundColorHex: bgHex,
                textColorHex: txtHex,
                fontSize: fontSize ?? 16,
                isStreaming: streaming ?? false
            )
            overlayState.textCards.append(card)
            if overlayState.textCards.count > 10 {
                overlayState.textCards.removeFirst()
            }
        }
    }

    private func scheduleResizeMarqueeClear(for cardID: UUID) {
        resizeMarqueeTasks[cardID]?.cancel()
        resizeMarqueeTasks[cardID] = Task<Void, Never> { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 950_000_000)
            guard !Task.isCancelled, let self else { return }
            if let idx = self.overlayState.textCards.firstIndex(where: { $0.id == cardID }) {
                self.overlayState.textCards[idx].didResize = false
            }
            self.resizeMarqueeTasks.removeValue(forKey: cardID)
        }
    }

    private func finalizeLiveReplyCardStreaming() {
        if let idx = overlayState.textCards.firstIndex(where: { $0.key == Self.liveReplyCardKey }) {
            overlayState.textCards[idx].isStreaming = false
        }
    }

    private func applyOverlayArrow(id: String, from: NormalizedPoint, to: NormalizedPoint, color: String?, curved: Bool) {
        if let idx = overlayState.arrows.firstIndex(where: { $0.key == id }) {
            overlayState.arrows[idx].from = from
            overlayState.arrows[idx].to = to
            if let color {
                overlayState.arrows[idx].colorHex = OverlayColorResolver.normalizeHex(color, default: overlayState.arrows[idx].colorHex)
            }
            overlayState.arrows[idx].curved = curved
        } else {
            overlayState.arrows.append(
                OverlayArrow(
                    key: id,
                    from: from,
                    to: to,
                    colorHex: OverlayColorResolver.normalizeHex(color, default: "#FFFFFF"),
                    curved: curved
                )
            )
            if overlayState.arrows.count > 10 {
                overlayState.arrows.removeFirst()
            }
        }
    }

    private func applyOverlayHighlight(
        id: String,
        point: NormalizedPoint,
        radius: Int?,
        width: Int?,
        height: Int?,
        color: String?,
        style: OverlayHighlightStyle,
        label: String?
    ) {
        if let idx = overlayState.highlights.firstIndex(where: { $0.key == id }) {
            overlayState.highlights[idx].center = point
            if let radius { overlayState.highlights[idx].normalizedRadius = max(12, min(radius, 320)) }
            if let width { overlayState.highlights[idx].normalizedWidth = max(16, min(width, 960)) }
            if let height { overlayState.highlights[idx].normalizedHeight = max(16, min(height, 960)) }
            if let color {
                overlayState.highlights[idx].colorHex = OverlayColorResolver.normalizeHex(color, default: overlayState.highlights[idx].colorHex)
            }
            overlayState.highlights[idx].style = style
            if let label { overlayState.highlights[idx].label = label }
        } else {
            overlayState.highlights.append(
                OverlayHighlight(
                    key: id,
                    center: point,
                    normalizedRadius: radius ?? 48,
                    normalizedWidth: width,
                    normalizedHeight: height,
                    colorHex: OverlayColorResolver.normalizeHex(color, default: "#2FA4FF"),
                    style: style,
                    label: label
                )
            )
            if overlayState.highlights.count > 10 {
                overlayState.highlights.removeFirst()
            }
        }
    }

    private func applyOverlayChecklist(id: String, title: String, items: [String], point: NormalizedPoint) {
        let mapped = items.enumerated().map { idx, text in
            OverlayChecklistItem(index: idx, text: text, isChecked: false)
        }
        if let idx = overlayState.checklists.firstIndex(where: { $0.key == id }) {
            overlayState.checklists[idx].title = title
            overlayState.checklists[idx].items = mapped
            overlayState.checklists[idx].normalizedOrigin = point
        } else {
            overlayState.checklists.append(
                OverlayChecklist(key: id, title: title, items: mapped, normalizedOrigin: point)
            )
            if overlayState.checklists.count > 4 {
                overlayState.checklists.removeFirst()
            }
        }
    }

    @discardableResult
    private func applyOverlayCheckItem(id: String, index: Int, checked: Bool) -> Bool {
        let targetIdx = overlayState.checklists.firstIndex(where: { $0.key == id })
            ?? (overlayState.checklists.count == 1 ? 0 : nil)
        guard let targetIdx,
              index >= 0,
              index < overlayState.checklists[targetIdx].items.count else {
            return false
        }
        overlayState.checklists[targetIdx].items[index].isChecked = checked
        overlayState.checklists[targetIdx].items[index].checkedAt = checked ? Date() : nil
        return true
    }

    private func applyOverlaySketch(
        id: String,
        paths: [[NormalizedPoint]],
        label: String?,
        point: NormalizedPoint,
        color: String?
    ) {
        let sketchID: UUID
        if let idx = overlayState.sketches.firstIndex(where: { $0.key == id }) {
            overlayState.sketches[idx].paths = paths
            if let label { overlayState.sketches[idx].label = label }
            overlayState.sketches[idx].normalizedOrigin = point
            if let color {
                overlayState.sketches[idx].colorHex = OverlayColorResolver.normalizeHex(color, default: overlayState.sketches[idx].colorHex)
            }
            overlayState.sketches[idx].isDrawing = true
            sketchID = overlayState.sketches[idx].id
        } else {
            let sketch = OverlaySketch(
                key: id,
                paths: paths,
                label: label,
                normalizedOrigin: point,
                colorHex: OverlayColorResolver.normalizeHex(color, default: "#FFFFFF"),
                isDrawing: true
            )
            sketchID = sketch.id
            overlayState.sketches.append(sketch)
            if overlayState.sketches.count > 6 {
                overlayState.sketches.removeFirst()
            }
        }

        sketchDrawingTasks[sketchID]?.cancel()
        sketchDrawingTasks[sketchID] = Task<Void, Never> { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled, let self else { return }
            if let idx = self.overlayState.sketches.firstIndex(where: { $0.id == sketchID }) {
                self.overlayState.sketches[idx].isDrawing = false
            }
            self.sketchDrawingTasks.removeValue(forKey: sketchID)
        }
    }

    private func applyOverlayBadgeLabel(id: String, text: String, point: NormalizedPoint, color: String?) {
        if let idx = overlayState.badgeLabels.firstIndex(where: { $0.key == id }) {
            overlayState.badgeLabels[idx].text = text
            overlayState.badgeLabels[idx].normalizedOrigin = point
            if let color {
                overlayState.badgeLabels[idx].colorHex = OverlayColorResolver.normalizeHex(color, default: overlayState.badgeLabels[idx].colorHex)
            }
        } else {
            overlayState.badgeLabels.append(
                OverlayBadgeLabel(
                    key: id,
                    text: text,
                    normalizedOrigin: point,
                    colorHex: OverlayColorResolver.normalizeHex(color, default: "#1A1B1E")
                )
            )
            if overlayState.badgeLabels.count > 12 {
                overlayState.badgeLabels.removeFirst()
            }
        }
    }

    // MARK: - Human Control Events (internal for testability)

    internal func handleHumanControlEvent(_ event: HumanControlEvent) async {
        switch event {
        case .toggleCapsuleHotkey:
            onToggleCapsuleHotkey?()

        case .toggleInputModeHotkey:
            await toggleInputMode()
            onToggleInputModeHotkey?()

        case .approveConfirmationTab:
            guard pendingConfirmation != nil else { return }
            await approveConfirmation()

        case .cancelConfirmationEscape:
            guard pendingConfirmation != nil else { return }
            await rejectConfirmation()

        case .doubleEscapeAbort:
            if isDemoPreviewRunning {
                stopDemoPreview()
                triggerAbortFlash()
                return
            }
            if lifecycleState.isSessionActive {
                await emergencyStop()
            } else {
                triggerAbortFlash()
            }

        case .physicalMouseTakeover(let location):
            guard pauseOnPhysicalMouseMove else { return }
            guard isDemoPreviewRunning
                    || lifecycleState == .acting
                    || lifecycleState == .thinking
                    || lifecycleState == .awaitingConfirmation else {
                return
            }
            await yieldFromHumanTakeover(at: location)
        }
    }

    internal func yieldFromHumanTakeover(at location: CGPoint) async {
        // Cancel BOTH active tool tasks AND any running demo task so Demo Preview never overwrites `.yielded`!
        activeDemoRunID = nil
        demoTask?.cancel()
        demoTask = nil
        isDemoPreviewRunning = false

        activeToolTask?.cancel()
        activeToolTask = nil
        await resolvePendingConfirmation(approved: false)
        await services.humanControl.setAgentActing(false)
        await services.audioDuplex.flushPlayback()

        cancelAllOverlayEffectTasks()
        overlayState.activeEffects.removeAll()
        overlayState.ghostCursorVisible = false
        overlayState.yieldedToastPoint = location
        pushOverlayEffect(.yieldedToast(at: location))

        activeTelemetry = nil
        lifecycleState = .yielded
        dynamicTaskLabel = L10n.t("已暂停 · 你正在控制", "Paused — you have control")
        scheduleIdleWatchdog()

        if await liveClient.isConnected {
            try? await liveClient.sendClientContent(
                role: "user",
                text: "[USER_TAKEOVER] User physically moved the mouse and took control. Pause all actions until resumed.",
                turnComplete: false
            )
        }

        yieldedToastTask?.cancel()
        yieldedToastTask = Task<Void, Never> { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            guard !Task.isCancelled else { return }
            self?.overlayState.yieldedToastPoint = nil
        }
    }

    // MARK: - Helpers

    private func waitForConfirmation() async -> Bool {
        await withCheckedContinuation { continuation in
            self.pendingConfirmationContinuation = continuation
        }
    }

    private func resolvePendingConfirmation(approved: Bool) async {
        await services.humanControl.setAwaitingConfirmation(false)
        if let continuation = pendingConfirmationContinuation {
            pendingConfirmationContinuation = nil
            continuation.resume(returning: approved)
        }
        pendingConfirmation = nil
        if isDemoPreviewRunning && lifecycleState == .awaitingConfirmation {
            dynamicTaskLabel = approved ? L10n.t("已确认", "Approved") : L10n.t("已取消", "Cancelled")
        }
    }

    private func captureCurrentFrameJPEG() async -> Data? {
        if let frame = try? await services.screenCapture.captureSingleFrame(
            maxDimension: modelSpeed.streamMaxDimension,
            jpegQuality: modelSpeed.streamJPEGQuality
        ) {
            latestCapturedJPEG = frame.jpegData
            latestFrameTimestamp = frame.timestamp
            overlayState.displayBounds = frame.displayBounds
            return frame.jpegData
        }
        return latestCapturedJPEG
    }

    private func makePostActionImageParts() async -> [GeminiFunctionResponsePart]? {
        guard let jpeg = await captureCurrentFrameJPEG() else { return nil }
        return [
            GeminiFunctionResponsePart(
                inlineData: BidiBlob(mimeType: OpenSkyDiveConstants.videoMimeType, rawData: jpeg)
            )
        ]
    }

    private func scheduleIdleWatchdog() {
        cancelIdleWatchdog()
        let timeoutNanos = UInt64(OpenSkyDiveConstants.idleDisconnectSeconds * 1_000_000_000)
        idleWatchdogTask = Task<Void, Never> { [weak self] in
            try? await Task.sleep(nanoseconds: timeoutNanos)
            guard !Task.isCancelled else { return }
            await self?.handleIdleTimeoutGuard()
        }
    }

    private func cancelIdleWatchdog() {
        idleWatchdogTask?.cancel()
        idleWatchdogTask = nil
    }

    private func handleIdleTimeoutGuard() async {
        guard lifecycleState == .yielded else { return }
        await services.screenCapture.stopStreaming()
        await services.audioDuplex.stop()
        isScreenStreaming = false
        await liveClient.disconnect(code: .normalClosure, reason: "Paused idle guard")
    }

    private func pushOverlayEffect(_ kind: OverlayEffectKind) {
        if case .cursorMove(let pt, _) = kind {
            overlayState.ghostCursorNormalized = pt
            overlayState.ghostCursorVisible = true
        }
        let effect = OverlayEffect(kind: kind)
        overlayState.activeEffects.append(effect)
        let effectID = effect.id
        effectCleanupTasks[effectID] = Task<Void, Never> { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled, let self else { return }
            self.overlayState.activeEffects.removeAll { $0.id == effectID }
            self.effectCleanupTasks.removeValue(forKey: effectID)
        }
    }

    private func cancelAllOverlayEffectTasks() {
        for task in effectCleanupTasks.values {
            task.cancel()
        }
        effectCleanupTasks.removeAll()
        yieldedToastTask?.cancel()
        yieldedToastTask = nil
    }

    private func cancelOverlayTimers() {
        for task in resizeMarqueeTasks.values {
            task.cancel()
        }
        resizeMarqueeTasks.removeAll()
        for task in sketchDrawingTasks.values {
            task.cancel()
        }
        sketchDrawingTasks.removeAll()
    }

    private func triggerAbortFlash() {
        overlayState.isAbortFlashing = true
        pushOverlayEffect(.abortFlash)
        Task<Void, Never> { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 550_000_000)
            self?.overlayState.isAbortFlashing = false
        }
    }

    private func pushTelemetry(
        tool: String,
        summary: String,
        intent: String,
        status: TelemetryEventStatus
    ) {
        let event = TelemetryEvent(toolName: tool, summary: summary, intent: intent, status: status)
        activeTelemetry = event
        telemetryHistory.append(event)
        if telemetryHistory.count > 25 {
            telemetryHistory.removeFirst()
        }
    }

    private func updateLatestTelemetryStatus(_ status: TelemetryEventStatus) {
        guard var current = activeTelemetry else { return }
        current.status = status
        activeTelemetry = current
        if let idx = telemetryHistory.lastIndex(where: { $0.id == current.id }) {
            telemetryHistory[idx].status = status
        }
    }

    private func updateDefaultTaskLabelForLifecycle() {
        switch lifecycleState {
        case .awaitingConfirmation:
            dynamicTaskLabel = pendingConfirmation?.tabPromptLabel ?? AgentLifecycleState.awaitingConfirmation.defaultTaskLabel
        default:
            dynamicTaskLabel = lifecycleState.defaultTaskLabel
        }
    }

    private static func humanizePromptForHUD(_ prompt: String) -> String {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return L10n.t("处理中", "Working") }
        let hasCJK = trimmed.unicodeScalars.contains { $0.value >= 0x4E00 && $0.value <= 0x9FFF }
        if hasCJK {
            return trimmed.count <= 14 ? trimmed : String(trimmed.prefix(13)) + "…"
        }
        let words = trimmed.split(whereSeparator: \.isWhitespace)
        if words.count <= 5 {
            return String(trimmed.prefix(36))
        }
        return words.prefix(4).joined(separator: " ") + "…"
    }
}
