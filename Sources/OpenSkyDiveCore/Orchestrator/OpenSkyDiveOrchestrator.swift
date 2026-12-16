import AppKit
import AVFoundation
import Carbon.HIToolbox
import CoreGraphics
import Foundation
import Observation
import Synchronization

/// Short-lived deduplication token preventing double confirmation popovers when Gemini follows
/// `request_confirmation(action_summary, x, y)` (Turn 1) with the corresponding `click(x, y)` (Turn 2).
public struct ApprovedActionToken: Sendable, Equatable {
    public let category: SafetyPolicyCategory
    public let actionSummary: String
    public let normalizedPoint: NormalizedPoint?
    public let approvedAt: Date
    public let validDuration: TimeInterval

    public init(
        category: SafetyPolicyCategory,
        actionSummary: String,
        normalizedPoint: NormalizedPoint?,
        approvedAt: Date = Date(),
        validDuration: TimeInterval = 10.0
    ) {
        self.category = category
        self.actionSummary = actionSummary
        self.normalizedPoint = normalizedPoint
        self.approvedAt = approvedAt
        self.validDuration = validDuration
    }

    public func matches(
        action: ComputerUseAction,
        category candidateCategory: SafetyPolicyCategory,
        at now: Date = Date()
    ) -> Bool {
        guard now.timeIntervalSince(approvedAt) <= validDuration else { return false }
        if case .requestConfirmation = action { return false }

        // Match by target proximity (within 65 normalized units) when both have screen coordinates
        if let approvedPt = normalizedPoint, let actionPt = action.targetPoint {
            let dist = hypot(Double(approvedPt.x - actionPt.x), Double(approvedPt.y - actionPt.y))
            if dist <= 65.0 {
                return true
            }
        }

        // Otherwise match by same safety category or overlapping summary/intent phrase
        if candidateCategory == category && category != .general {
            return true
        }
        let cleanSummary = actionSummary.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cleanIntent = action.intent.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !cleanSummary.isEmpty && (cleanIntent.contains(cleanSummary) || cleanSummary.contains(cleanIntent)) {
            return true
        }
        return false
    }
}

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
        static let keepFocusMode = "osd.keepFocusMode"
        static let pointerStyle = "osd.pointerStyle"
        static let voiceInputMode = "osd.voiceInputMode"
        static let proactiveVideo = "osd.proactiveVideo"
        static let idleAutoPauseMinutes = "osd.idleAutoPauseMinutes"
        static let preferredAudioInputUID = "osd.preferredAudioInputUID"
        static let toggleShortcutKeyCode = "osd.toggleShortcutKeyCode"
        static let toggleShortcutModifiers = "osd.toggleShortcutModifiers"
        static let voiceShortcutKeyCode = "osd.voiceShortcutKeyCode"
        static let voiceShortcutModifiers = "osd.voiceShortcutModifiers"
        static let voiceShortcutLabel = "osd.voiceShortcutLabel"
    }

    private struct MediaGateState: Sendable {
        var canSendAudio: Bool = false
        var canSendVideo: Bool = false
        var lastUserActivityAt: Date = Date()
    }

    private final class MediaGateBox: Sendable {
        private let lock = Mutex<MediaGateState>(MediaGateState())

        func withLock<T: Sendable>(_ body: (inout MediaGateState) -> T) -> T {
            lock.withLock { state in body(&state) }
        }
    }

    // MARK: - Published UI State (Core + Wave-2 UI Surface)

    public private(set) var lifecycleState: AgentLifecycleState = .idle
    public var hudMode: HUDPresentationMode = .expandedBar
    public private(set) var dynamicTaskLabel: String = AgentLifecycleState.idle.defaultTaskLabel
    public var isHUDVisible: Bool = true

    /// Unified natural-language mode (`.act` exposes Desktop CU + Native macOS Tools + Overlays + Camera + HITL).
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
    public var keepFocusMode: KeepFocusMode = .automatic
    public var pointerStyle: PointerStyle = .skydiveVirtual
    public var voiceInputMode: VoiceInputMode = .alwaysOnDuplex
    public var proactiveVideo: Bool = false
    public var idleAutoPauseMinutes: Int = OpenSkyDiveConstants.defaultIdleAutoPauseMinutes
    public var preferredAudioInputUID: String? = nil
    public private(set) var availableAudioInputDevices: [AudioDeviceInfo] = []
    public private(set) var isPushToTalkPressed: Bool = false

    public var isMicMuted: Bool = false
    public var isScreenStreaming: Bool = false
    public private(set) var isCameraPreviewOpen: Bool = false
    public private(set) var isModelSpeaking: Bool = false
    public private(set) var bargeInEventCount: Int = 0
    public private(set) var isAECActive: Bool = true
    public private(set) var isOutputOnlyAudio: Bool = false
    public private(set) var activeDisplayID: CGDirectDisplayID = ScreenCaptureService.resolveCurrentCursorDisplayID()
    public private(set) var activeGlobalHotkeyLabel: String = "⌃ Space"
    public private(set) var activeVoiceHotkeyLabel: String = "⌃⇧ D"
    public private(set) var isShortcutRecordingActive: Bool = false
    public private(set) var sessionStartedAt: Date?

    public private(set) var inputAudioLevel: Float = 0
    public private(set) var outputAudioLevel: Float = 0
    public private(set) var latestFrameTimestamp: Date?
    public private(set) var latestUsage: BidiUsageMetadata?
    public private(set) var latestWindowContext: DesktopWindowContext?

    public private(set) var permissions: PermissionStatus
    public private(set) var isUsingEnvironmentAPIKey: Bool

    public private(set) var activeTelemetry: TelemetryEvent?
    public private(set) var telemetryHistory: [TelemetryEvent] = []
    public private(set) var latestTranscript: TranscriptSnippet?
    public private(set) var transcriptHistory: [TranscriptSnippet] = []
    public private(set) var overlayState: SpatialOverlayState = SpatialOverlayState()
    public private(set) var pendingConfirmation: PendingConfirmation?
    public private(set) var lastErrorMessage: String?
    public private(set) var nonFatalNotice: String?
    public private(set) var nonFatalNoticeAction: NoticeRecoveryAction?
    public private(set) var isDemoPreviewRunning: Bool = false

    // Window & shortcut coordination callbacks for OpenSkyDiveApp
    public var onToggleCapsuleHotkey: (@MainActor () -> Void)?
    public var onToggleInputModeHotkey: (@MainActor () -> Void)?
    public var onOpenSettingsRequested: (@MainActor () -> Void)?
    public var onOpenOnboardingRequested: (@MainActor () -> Void)?
    /// Invoked right before executing a desktop actuation action so AppKit can restore focus to the target app.
    public var onPrepareForDesktopActuation: (@MainActor () -> Void)?

    // Backward-compatible & Wave-2 convenience computed bridges
    public var hudPresentationMode: HUDPresentationMode {
        get { hudMode }
        set { setHUDPresentationMode(newValue) }
    }

    public var proactiveVideoEnabled: Bool {
        get { proactiveVideo }
        set { proactiveVideo = newValue }
    }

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
    private let mediaGateLock = MediaGateBox()

    private var hasDismissedOnboardingThisLaunch: Bool = false
    private var eventLoopTask: Task<Void, Never>?
    private var audioSenderTask: Task<Void, Never>?
    private var audioUplinkContinuation: AsyncStream<Data>.Continuation?
    private var videoSenderTask: Task<Void, Never>?
    private var videoUplinkContinuation: AsyncStream<CapturedFrame>.Continuation?
    private var idleHygieneTask: Task<Void, Never>?
    private var demoTask: Task<Void, Never>?
    private var activeDemoRunID: UUID?
    private var yieldedToastTask: Task<Void, Never>?
    private var effectCleanupTasks: [UUID: Task<Void, Never>] = [:]
    private var resizeMarqueeTasks: [UUID: Task<Void, Never>] = [:]
    private var sketchDrawingTasks: [UUID: Task<Void, Never>] = [:]
    private var workspaceAppObserver: NSObjectProtocol?

    // Per-callID non-blocking tool execution + serialized desktop actuation chain
    private var inFlightToolTasks: [String: Task<Void, Never>] = [:]
    private var activeDesktopActuationCount: Int = 0
    private var isAutonomousActuationRun: Bool = false
    private var lastDesktopActuationChain: Task<Void, Never>?

    private var isHumanControlStarted: Bool = false
    private var isStartingSession: Bool = false
    private var isReconnecting: Bool = false
    private var isUserInitiatedDisconnect: Bool = false
    private var reconnectAttemptCount: Int = 0
    private var savedResumptionHandle: String?
    private var latestCapturedJPEG: Data?
    private var cancelledCallIDs: Set<String> = []
    private var pendingConfirmationEntry: (callID: String, continuation: CheckedContinuation<Bool, Never>)?
    private var lastApprovedActionToken: ApprovedActionToken?
    private var lastInjectedContextSummary: String?
    private var lastContextInjectionAt: Date = .distantPast
    private var lastSpeechBurstAt: Date = .distantPast
    private var outputTranscriptBuffer: String = ""
    private var didModelEmitTextCardThisTurn: Bool = false

    private static let liveReplyCardKey = "osd_live_reply"
    private static let maxTranscriptHistoryCount = 40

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
        if let rawModel = userDefaults.string(forKey: PrefKey.modelSpeed) {
            if let parsed = ModelSpeed(rawValue: rawModel) {
                self.modelSpeed = parsed
            } else if rawModel == "nativeCU" {
                // Migrate legacy removed `.nativeCU` preference safely to `.default`
                self.modelSpeed = .default
                userDefaults.set(ModelSpeed.default.rawValue, forKey: PrefKey.modelSpeed)
            }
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
        if let rawFocus = userDefaults.string(forKey: PrefKey.keepFocusMode),
           let parsed = KeepFocusMode(rawValue: rawFocus) {
            self.keepFocusMode = parsed
        }
        if let rawPointer = userDefaults.string(forKey: PrefKey.pointerStyle),
           let parsed = PointerStyle(rawValue: rawPointer) {
            self.pointerStyle = parsed
        }
        if let rawVoiceMode = userDefaults.string(forKey: PrefKey.voiceInputMode),
           let parsed = VoiceInputMode(rawValue: rawVoiceMode) {
            self.voiceInputMode = parsed
        }
        if userDefaults.object(forKey: PrefKey.proactiveVideo) != nil {
            self.proactiveVideo = userDefaults.bool(forKey: PrefKey.proactiveVideo)
        }
        if userDefaults.object(forKey: PrefKey.idleAutoPauseMinutes) != nil {
            self.idleAutoPauseMinutes = max(0, userDefaults.integer(forKey: PrefKey.idleAutoPauseMinutes))
        }
        if let savedUID = userDefaults.string(forKey: PrefKey.preferredAudioInputUID), !savedUID.isEmpty {
            self.preferredAudioInputUID = savedUID
        }
        if userDefaults.object(forKey: PrefKey.voiceShortcutKeyCode) != nil,
           userDefaults.object(forKey: PrefKey.voiceShortcutModifiers) != nil {
            let kc = userDefaults.integer(forKey: PrefKey.voiceShortcutKeyCode)
            let mods = userDefaults.integer(forKey: PrefKey.voiceShortcutModifiers)
            if kc >= 0 && mods >= 0 {
                self.activeVoiceHotkeyLabel = HumanControlService.formatCarbonShortcut(
                    keyCode: UInt32(kc),
                    carbonModifiers: UInt32(mods)
                )
            }
        }

        self.hudMode = self.startInCompactVoiceMode ? .compactOrb : .expandedBar
    }

    // MARK: - Controls, Onboarding, Devices & Permissions

    public func startMonitoringControls() {
        guard !isHumanControlStarted else { return }
        isHumanControlStarted = true
        installActiveAppObserver()

        Task<Void, Never> { [weak self] in
            guard let self else { return }
            self.activeDisplayID = await self.services.screenCapture.activeDisplayID()
            self.overlayState.displayBounds = await self.services.screenCapture.activeDisplayBounds()
            self.availableAudioInputDevices = await self.services.audioDuplex.availableInputDevices()

            do {
                try await self.services.humanControl.start { [weak self] event in
                    Task<Void, Never> { @MainActor [weak self] in
                        guard let self else { return }
                        await self.handleHumanControlEvent(event)
                    }
                }
                if self.userDefaults.object(forKey: PrefKey.toggleShortcutKeyCode) != nil,
                   self.userDefaults.object(forKey: PrefKey.toggleShortcutModifiers) != nil {
                    let kc = self.userDefaults.integer(forKey: PrefKey.toggleShortcutKeyCode)
                    let mods = self.userDefaults.integer(forKey: PrefKey.toggleShortcutModifiers)
                    if kc >= 0 && mods >= 0 {
                        self.activeGlobalHotkeyLabel = await self.services.humanControl.updateGlobalToggleShortcut(
                            keyCode: UInt32(kc),
                            carbonModifiers: UInt32(mods)
                        )
                    } else {
                        self.activeGlobalHotkeyLabel = await self.services.humanControl.activeGlobalHotkeyLabel()
                    }
                } else {
                    self.activeGlobalHotkeyLabel = await self.services.humanControl.activeGlobalHotkeyLabel()
                }
                if self.userDefaults.object(forKey: PrefKey.voiceShortcutKeyCode) != nil,
                   self.userDefaults.object(forKey: PrefKey.voiceShortcutModifiers) != nil {
                    let kc = self.userDefaults.integer(forKey: PrefKey.voiceShortcutKeyCode)
                    let mods = self.userDefaults.integer(forKey: PrefKey.voiceShortcutModifiers)
                    if kc >= 0 && mods >= 0 {
                        await self.services.humanControl.updateVoiceToggleShortcut(
                            keyCode: UInt32(kc),
                            carbonModifiers: UInt32(mods)
                        )
                        self.activeVoiceHotkeyLabel = HumanControlService.formatCarbonShortcut(
                            keyCode: UInt32(kc),
                            carbonModifiers: UInt32(mods)
                        )
                    }
                }
            } catch {
                self.surfaceNonFatalNotice(error.localizedDescription, action: .openAccessibilitySettings)
            }
        }
    }

    public func refreshPermissions() {
        let hasKey = keyStore.loadAPIKey() != nil
        isUsingEnvironmentAPIKey = keyStore.isUsingEnvironmentKey
        permissions = services.permissions.currentPermissions(apiKeyConfigured: hasKey)
    }

    public func refreshAudioInputDevices() async {
        availableAudioInputDevices = await services.audioDuplex.availableInputDevices()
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

    public func relaunchApp() {
        services.permissions.relaunchApp()
    }

    public func saveAPIKey(_ key: String) {
        _ = keyStore.saveAPIKey(key)
        refreshPermissions()
        if permissions.apiKeyConfigured {
            lastErrorMessage = nil
            if nonFatalNoticeAction == .openSettingsAPIKey {
                dismissNonFatalNotice()
            }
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

    public func dismissNonFatalNotice() {
        nonFatalNotice = nil
        nonFatalNoticeAction = nil
    }

    public func setActiveDisplay(_ displayID: CGDirectDisplayID) async {
        guard displayID != 0 else { return }
        activeDisplayID = displayID
        await services.screenCapture.setTargetDisplay(displayID)
        overlayState.displayBounds = await services.screenCapture.activeDisplayBounds()
    }

    // MARK: - Decoupled HUD Fold vs Voice Controls & Settings

    public func setHUDMode(_ newMode: HUDPresentationMode) {
        hudMode = newMode
    }

    public func setHUDPresentationMode(_ newMode: HUDPresentationMode) {
        hudMode = newMode
    }

    /// Folds/unfolds `expandedBar ↔ compactOrb` WITHOUT muting or disconnecting voice.
    public func toggleHUDFold() {
        hudMode = (hudMode == .expandedBar) ? .compactOrb : .expandedBar
    }

    /// Toggles voice connection / mic mute WITHOUT forcing `hudMode` to collapse or mute on expand!
    public func toggleVoiceConnection() async {
        recordUserActivity()
        if !lifecycleState.isSessionActive {
            refreshPermissions()
            guard permissions.apiKeyConfigured else {
                surfaceNonFatalNotice(
                    L10n.t("请先配置 Gemini API 密钥后再开启语音。", "Add your Gemini API key before starting voice."),
                    action: .openSettingsAPIKey
                )
                return
            }
            isMicMuted = false
            syncMediaGates()
            await startSession()
            return
        }

        isMicMuted.toggle()
        syncMediaGates()
        await services.audioDuplex.setInputMuted(isMicMuted)
        if isMicMuted {
            try? await liveClient.sendAudioStreamEnd()
        } else {
            await burstFreshScreenFrameAndContext()
        }
    }

    /// Toggles mic mute independently of HUD presentation mode.
    public func toggleMicMute() async {
        await toggleVoiceConnection()
    }

    /// Invoked by `⌘D` / global voice shortcut — toggles voice connection without conflating HUD fold.
    public func toggleInputMode() async {
        await toggleVoiceConnection()
    }

    /// Controls Push-to-Talk state when `voiceInputMode == .pushToTalk`.
    public func setPushToTalkPressed(_ pressed: Bool) async {
        guard isPushToTalkPressed != pressed else { return }
        isPushToTalkPressed = pressed
        recordUserActivity()

        guard voiceInputMode == .pushToTalk else { return }
        if pressed {
            isMicMuted = false
            syncMediaGates()
            if !lifecycleState.isSessionActive && permissions.apiKeyConfigured {
                await startSession()
            } else {
                await services.audioDuplex.setInputMuted(false)
                await burstFreshScreenFrameAndContext()
            }
        } else {
            isMicMuted = true
            syncMediaGates()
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
            isModelSpeaking = false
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

    public func setKeepFocusMode(_ newMode: KeepFocusMode) {
        keepFocusMode = newMode
        userDefaults.set(newMode.rawValue, forKey: PrefKey.keepFocusMode)
    }

    public func setPointerStyle(_ style: PointerStyle) {
        pointerStyle = style
        userDefaults.set(style.rawValue, forKey: PrefKey.pointerStyle)
    }

    public func setVoiceInputMode(_ newMode: VoiceInputMode) async {
        guard voiceInputMode != newMode else { return }
        voiceInputMode = newMode
        userDefaults.set(newMode.rawValue, forKey: PrefKey.voiceInputMode)
        if newMode == .pushToTalk {
            isPushToTalkPressed = false
            isMicMuted = true
            syncMediaGates()
            await services.audioDuplex.setInputMuted(true)
            if lifecycleState.isSessionActive {
                try? await liveClient.sendAudioStreamEnd()
            }
        } else {
            isMicMuted = false
            syncMediaGates()
            await services.audioDuplex.setInputMuted(false)
        }
    }

    public func setProactiveVideo(_ enabled: Bool) async {
        guard proactiveVideo != enabled else { return }
        proactiveVideo = enabled
        userDefaults.set(enabled, forKey: PrefKey.proactiveVideo)
        if lifecycleState.isSessionActive {
            await reconnectSession(preserveHandle: true)
        }
    }

    public func setIdleAutoPauseMinutes(_ minutes: Int) {
        idleAutoPauseMinutes = max(0, min(minutes, 60))
        userDefaults.set(idleAutoPauseMinutes, forKey: PrefKey.idleAutoPauseMinutes)
    }

    public func setPreferredAudioInputUID(_ uid: String?) async {
        let normalized = (uid?.isEmpty == false) ? uid : nil
        guard preferredAudioInputUID != normalized else { return }
        preferredAudioInputUID = normalized
        if let normalized {
            userDefaults.set(normalized, forKey: PrefKey.preferredAudioInputUID)
        } else {
            userDefaults.removeObject(forKey: PrefKey.preferredAudioInputUID)
        }
        do {
            try await services.audioDuplex.setPreferredInputDevice(uid: normalized)
        } catch {
            surfaceNonFatalNotice(error.localizedDescription, action: .openMicSettings)
        }
    }

    public func updateGlobalToggleShortcut(keyCode: UInt32, carbonModifiers: UInt32) async {
        userDefaults.set(Int(keyCode), forKey: PrefKey.toggleShortcutKeyCode)
        userDefaults.set(Int(carbonModifiers), forKey: PrefKey.toggleShortcutModifiers)
        activeGlobalHotkeyLabel = await services.humanControl.updateGlobalToggleShortcut(
            keyCode: keyCode,
            carbonModifiers: carbonModifiers
        )
    }

    public func updateVoiceToggleShortcut(keyCode: UInt32, carbonModifiers: UInt32) async {
        userDefaults.set(Int(keyCode), forKey: PrefKey.voiceShortcutKeyCode)
        userDefaults.set(Int(carbonModifiers), forKey: PrefKey.voiceShortcutModifiers)
        let formatted = HumanControlService.formatCarbonShortcut(
            keyCode: keyCode,
            carbonModifiers: carbonModifiers
        )
        userDefaults.set(formatted, forKey: PrefKey.voiceShortcutLabel)
        activeVoiceHotkeyLabel = formatted
        await services.humanControl.updateVoiceToggleShortcut(
            keyCode: keyCode,
            carbonModifiers: carbonModifiers
        )
    }

    public func resetVoiceToggleShortcut() async {
        let defaultKeyCode = UInt32(kVK_ANSI_D)
        let defaultModifiers = UInt32(controlKey | shiftKey)
        userDefaults.removeObject(forKey: PrefKey.voiceShortcutKeyCode)
        userDefaults.removeObject(forKey: PrefKey.voiceShortcutModifiers)
        userDefaults.removeObject(forKey: PrefKey.voiceShortcutLabel)
        activeVoiceHotkeyLabel = HumanControlService.formatCarbonShortcut(
            keyCode: defaultKeyCode,
            carbonModifiers: defaultModifiers
        )
        await services.humanControl.updateVoiceToggleShortcut(
            keyCode: defaultKeyCode,
            carbonModifiers: defaultModifiers
        )
    }

    public func setShortcutRecordingActive(_ active: Bool) async {
        isShortcutRecordingActive = active
        await services.humanControl.setShortcutRecordingActive(active)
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

        guard lifecycleState.isSessionActive, await liveClient.isSetupComplete else { return }

        await pushLiveContextUpdateIfConnected()
        if lifecycleState == .listening || lifecycleState == .guiding {
            lifecycleState = (newMode == .guide) ? .guiding : .listening
            updateDefaultTaskLabelForLifecycle()
        }
    }

    /// Clears transcripts, telemetry, active overlays, and saved session resumption state.
    public func resetMemory() async {
        let wasActive = lifecycleState.isSessionActive
        transcriptHistory.removeAll()
        latestTranscript = nil
        telemetryHistory.removeAll()
        activeTelemetry = nil
        outputTranscriptBuffer = ""
        lastInjectedContextSummary = nil
        lastApprovedActionToken = nil
        savedResumptionHandle = nil
        await liveClient.clearResumptionHandle()
        clearAllOverlays()
        dismissNonFatalNotice()
        if wasActive {
            await reconnectSession(preserveHandle: false)
        }
    }

    /// Lightweight live connection check using an explicit candidate API key (usable from Onboarding & Settings).
    public func testAPIKeyConnection(_ apiKey: String) async -> Result<String, Error> {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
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
            let stream = try await probeClient.connect(apiKey: trimmed, config: config)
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

    public func testAPIConnection() async -> Result<String, Error> {
        guard let apiKey = keyStore.loadAPIKey(), !apiKey.isEmpty else {
            return .failure(GeminiLiveClientError.missingAPIKey)
        }
        return await testAPIKeyConnection(apiKey)
    }

    // MARK: - Session Lifecycle

    public func toggleSession() async {
        if lifecycleState.isSessionActive {
            await disconnectSession()
        } else {
            await startSession()
        }
    }

    public func startSession() async {
        // Re-entrancy guard prevents double-connect races when clicking orb/mic rapidly
        guard !isStartingSession else { return }
        if lifecycleState == .connecting { return }

        stopDemoPreview()
        refreshPermissions()

        guard let apiKey = keyStore.loadAPIKey(), !apiKey.isEmpty else {
            let msg = L10n.t("请先配置 Gemini API 密钥", "Missing GEMINI_API_KEY")
            lastErrorMessage = msg
            surfaceNonFatalNotice(msg, action: .openSettingsAPIKey)
            lifecycleState = .error
            dynamicTaskLabel = L10n.t("请先配置密钥", "Add Gemini API key")
            return
        }

        isStartingSession = true
        defer { isStartingSession = false }

        isUserInitiatedDisconnect = false
        cancelIdleHygieneTask()
        lastErrorMessage = nil
        dismissNonFatalNotice()
        lifecycleState = .connecting
        dynamicTaskLabel = L10n.t("连接中…", "Connecting...")
        cancelledCallIDs.removeAll()
        outputTranscriptBuffer = ""
        didModelEmitTextCardThisTurn = false
        isModelSpeaking = false
        isAutonomousActuationRun = false
        activeDesktopActuationCount = 0
        recordUserActivity()

        // Dynamically bind to the active cursor/window display (multi-display support!)
        let cursorDisplay = ScreenCaptureService.resolveCurrentCursorDisplayID()
        activeDisplayID = cursorDisplay
        await services.screenCapture.setTargetDisplay(cursorDisplay)
        overlayState.displayBounds = await services.screenCapture.activeDisplayBounds()

        if voiceInputMode == .pushToTalk && !isPushToTalkPressed {
            isMicMuted = true
        }

        let config = GeminiLiveSessionConfig(
            mode: mode,
            reasoningTier: modelSpeed,
            voice: voice,
            responseStyle: responseStyle,
            customInstructions: customInstructions,
            proactiveVideo: proactiveVideo,
            vadStartSensitivity: "START_SENSITIVITY_HIGH",
            vadEndSensitivity: "END_SENSITIVITY_HIGH",
            vadPrefixPaddingMs: 250,
            vadSilenceDurationMs: 750,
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
            surfaceNonFatalNotice(error.localizedDescription, action: .retrySession)
        }
    }

    /// Stops the currently running task / demo / speech immediately WITHOUT closing the HUD or session.
    public func stopCurrentTask() async {
        if isDemoPreviewRunning {
            stopDemoPreview()
            return
        }

        cancelAllInFlightToolTasks()
        await resolvePendingConfirmation(approved: false)
        await endAutonomousActuationRun()
        await services.audioDuplex.flushPlayback()
        isModelSpeaking = false
        cancelAllOverlayEffectTasks()
        overlayState.activeEffects.removeAll()
        overlayState.ghostCursorVisible = false
        activeTelemetry = nil
        outputTranscriptBuffer = ""
        finalizeLiveReplyCardStreaming()

        if await liveClient.isSetupComplete {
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
        syncMediaGates()
    }

    /// Cleanly disconnects the live Gemini session, closes media pipelines, and returns to `.idle`
    /// (distinct from `stopCurrentTask()`, which keeps the session ready).
    public func disconnectSession() async {
        isUserInitiatedDisconnect = true
        isReconnecting = false
        reconnectAttemptCount = 0
        stopDemoPreview()
        cancelIdleHygieneTask()
        cancelAllOverlayEffectTasks()
        cancelAllInFlightToolTasks()
        await resolvePendingConfirmation(approved: false)
        await endAutonomousActuationRun()

        eventLoopTask?.cancel()
        eventLoopTask = nil

        stopMediaUplinkPipelines()
        await closeCameraPreview()
        await services.screenCapture.stopStreaming()
        await services.audioDuplex.stop()
        await liveClient.disconnect(code: .normalClosure, reason: "User disconnected session")

        isScreenStreaming = false
        isModelSpeaking = false
        isOutputOnlyAudio = false
        sessionStartedAt = nil
        inputAudioLevel = 0
        outputAudioLevel = 0
        activeTelemetry = nil
        overlayState.ghostCursorVisible = false
        overlayState.clearAllOverlays()
        overlayState.activeEffects.removeAll()
        overlayState.yieldedToastPoint = nil
        lifecycleState = .idle
        dynamicTaskLabel = L10n.t("待命", "Ready")
        syncMediaGates()
    }

    /// Backward-compatible alias for `disconnectSession()`.
    public func stopSession() async {
        await disconnectSession()
    }

    /// Sends a typed command. Returns `true` if delivered, or `false` if connection/setup failed
    /// so UI layers can preserve the user's draft text instead of losing it!
    @discardableResult
    public func sendTextCommand(_ text: String) async -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        recordUserActivity()
        dismissWelcomeCard()
        if isDemoPreviewRunning {
            stopDemoPreview()
        }

        appendTranscript(TranscriptSnippet(role: .user, text: trimmed, isInterim: false))

        // If a confirmation popover is waiting, allow typing "yes" / "cancel" too!
        if pendingConfirmation != nil, let decision = VoiceConfirmationMatcher.match(trimmed, isInterim: false) {
            switch decision {
            case .approve:
                await approveConfirmation()
            case .reject:
                await rejectConfirmation()
            }
            return true
        }

        if !lifecycleState.isSessionActive {
            await startSession()
        }

        // Wait reliably for real `setupComplete` before transmitting any media or text (Live API contract!).
        let setupReady = await liveClient.waitForSetupComplete(timeoutSeconds: 10.0)
        guard setupReady else {
            let msg = L10n.t("连接尚未就绪，请重试发送。", "Session setup did not complete in time — please retry.")
            surfaceNonFatalNotice(msg, action: .retrySession)
            return false
        }

        if lifecycleState == .yielded {
            await resumeFromYield()
        }

        lifecycleState = .thinking
        dynamicTaskLabel = Self.humanizePromptForHUD(trimmed)
        didModelEmitTextCardThisTurn = false
        outputTranscriptBuffer = ""
        syncMediaGates()

        do {
            await injectActiveWindowContextIfChanged(force: true)
            if let jpeg = await captureCurrentFrameJPEG(preferStream: true) {
                await liveClient.enqueueVideoJPEG(jpeg)
            }
            try await liveClient.sendText(trimmed)
            return true
        } catch {
            lastErrorMessage = error.localizedDescription
            surfaceNonFatalNotice(error.localizedDescription, action: .retrySession)
            lifecycleState = (mode == .guide) ? .guiding : .listening
            updateDefaultTaskLabelForLifecycle()
            return false
        }
    }

    // MARK: - Overlay Dismissal & Floating Camera Preview

    public func dismissOverlay(id: UUID) {
        resizeMarqueeTasks.removeValue(forKey: id)?.cancel()
        sketchDrawingTasks.removeValue(forKey: id)?.cancel()
        overlayState.removeOverlay(id: id)
    }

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
            let msg = L10n.t("当前设备未检测到可用摄像头", "No camera service available.")
            lastErrorMessage = msg
            surfaceNonFatalNotice(msg, action: nil)
            return
        }
        do {
            try await camera.start { [weak self] jpeg in
                guard let self else { return }
                Task<Void, Never> { [weak self] in
                    guard let self else { return }
                    await self.liveClient.enqueueVideoJPEG(jpeg)
                }
            }
            isCameraPreviewOpen = true
            syncMediaGates()
            dynamicTaskLabel = L10n.t("实时镜头", "Camera preview")
            refreshPermissions()
        } catch {
            isCameraPreviewOpen = false
            lastErrorMessage = error.localizedDescription
            surfaceNonFatalNotice(error.localizedDescription, action: nil)
        }
    }

    public func closeCameraPreview() async {
        guard isCameraPreviewOpen || services.cameraCapture != nil else { return }
        isCameraPreviewOpen = false
        syncMediaGates()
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
        recordUserActivity()
        overlayState.yieldedToastPoint = nil

        if !(await liveClient.isSetupComplete) {
            await startSession()
            return
        }

        lifecycleState = (mode == .guide) ? .guiding : .listening
        dynamicTaskLabel = L10n.t("聆听中", "Listening")
        syncMediaGates()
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
        await disconnectSession()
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
            self.appendTranscript(TranscriptSnippet(role: .assistant, text: guideCopy, isInterim: false))
            try? await Task.sleep(nanoseconds: 900_000_000)
            if Task.isCancelled { return }
            if let idx = self.overlayState.textCards.firstIndex(where: { $0.key == guideKey }) {
                self.overlayState.textCards[idx].isStreaming = false
            }
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if Task.isCancelled { return }

            self.dynamicTaskLabel = L10n.t("改绿并放大卡片", "Style card green & bigger")
            self.appendTranscript(
                TranscriptSnippet(
                    role: .user,
                    text: L10n.t("把卡片背景改成绿色，再把字放大一点", "Change the background to green and make it bigger"),
                    isInterim: false
                )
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
            reconnectAttemptCount = 0
            if sessionStartedAt == nil {
                sessionStartedAt = Date()
            }
            lifecycleState = (mode == .guide) ? .guiding : .listening
            dynamicTaskLabel = L10n.t("聆听中", "Listening")
            syncMediaGates()
            await startMediaPipelines()
            startIdleHygieneTask()
            await injectActiveWindowContextIfChanged(force: true)

        case .audioPCM24k(let pcmData):
            if lifecycleState != .aborted && responseStyle.speaksAloud {
                await services.audioDuplex.enqueueOutputPCM24k(pcmData)
            }

        case .modelText(let text):
            handleAssistantTranscriptDelta(text)

        case .inputTranscript(let text, let isInterim):
            if !text.isEmpty {
                recordUserActivity()
                let snippet = TranscriptSnippet(role: .user, text: isInterim ? text + "…" : text, isInterim: isInterim)
                appendTranscript(snippet)

                // On speech onset, burst a fresh screen frame + active window context (throttled >= 2s)
                if isInterim && lifecycleState.isSessionActive {
                    let now = Date()
                    if now.timeIntervalSince(lastSpeechBurstAt) >= 2.0 {
                        lastSpeechBurstAt = now
                        Task<Void, Never> { [weak self] in
                            await self?.burstFreshScreenFrameAndContext()
                        }
                    }
                }

                // CRITICAL SAFETY: VoiceConfirmationMatcher NEVER approves on `isInterim == true`!
                if pendingConfirmation != nil, let decision = VoiceConfirmationMatcher.match(text, isInterim: isInterim) {
                    switch decision {
                    case .approve:
                        await approveConfirmation()
                    case .reject:
                        await rejectConfirmation()
                    }
                }
            }

        case .outputTranscript(let delta):
            handleAssistantTranscriptDelta(delta)

        case .interrupted:
            bargeInEventCount += 1
            await services.audioDuplex.flushPlayback()
            isModelSpeaking = false
            outputTranscriptBuffer = ""
            didModelEmitTextCardThisTurn = false
            finalizeLiveReplyCardStreaming()
            cancelAllInFlightToolTasks()
            await endAutonomousActuationRun()
            await resolvePendingConfirmation(approved: false)
            overlayState.ghostCursorVisible = false
            if lifecycleState != .yielded && lifecycleState != .idle {
                lifecycleState = (mode == .guide) ? .guiding : .listening
                dynamicTaskLabel = L10n.t("聆听中", "Listening")
            }
            syncMediaGates()

        case .toolCallCancellation(let ids):
            for id in ids {
                cancelledCallIDs.insert(id)
                inFlightToolTasks.removeValue(forKey: id)?.cancel()
            }
            if let pending = pendingConfirmation, ids.contains(pending.callID) {
                await resolvePendingConfirmation(approved: false, matchingCallID: pending.callID)
            }
            if inFlightToolTasks.isEmpty {
                await endAutonomousActuationRun()
                overlayState.ghostCursorVisible = false
            }

        case .toolCalls(let calls):
            recordUserActivity()
            // Concurrent NON_BLOCKING execution: NEVER cancel existing unrelated inFlightToolTasks!
            for call in calls {
                let callID = call.id ?? UUID().uuidString
                if cancelledCallIDs.remove(callID) != nil { continue }
                let task = Task<Void, Never> { [weak self] in
                    guard let self else { return }
                    await self.executeSingleToolCall(call, callID: callID)
                    self.inFlightToolTasks.removeValue(forKey: callID)
                    self.finalizeStateAfterToolCompletionIfIdle()
                }
                inFlightToolTasks[callID] = task
            }

        case .generationComplete:
            finalizeLiveReplyCardStreaming()

        case .turnComplete(let interactionStatus):
            let isStillWorking = (interactionStatus == .inProgress)
            if !isStillWorking {
                outputTranscriptBuffer = ""
                didModelEmitTextCardThisTurn = false
                finalizeLiveReplyCardStreaming()
            } else if !outputTranscriptBuffer.isEmpty && !outputTranscriptBuffer.hasSuffix(" ") {
                outputTranscriptBuffer += " "
            }

            let hasPendingTools = !inFlightToolTasks.isEmpty
            if modelSpeed.usesInteractionStatusLifecycle {
                if isStillWorking {
                    if lifecycleState == .listening || lifecycleState == .guiding {
                        lifecycleState = .thinking
                        dynamicTaskLabel = L10n.t("处理中", "Working")
                    }
                } else if interactionStatus == .idle || interactionStatus == nil {
                    if !hasPendingTools {
                        await endAutonomousActuationRun()
                        if isModelSpeaking {
                            lifecycleState = .speaking
                            dynamicTaskLabel = AgentLifecycleState.speaking.defaultTaskLabel
                        } else if lifecycleState == .thinking || lifecycleState == .acting {
                            lifecycleState = (mode == .guide) ? .guiding : .listening
                            dynamicTaskLabel = L10n.t("聆听中", "Listening")
                        }
                    }
                }
            } else {
                if !hasPendingTools {
                    await endAutonomousActuationRun()
                    if isModelSpeaking {
                        lifecycleState = .speaking
                        dynamicTaskLabel = AgentLifecycleState.speaking.defaultTaskLabel
                    } else if lifecycleState == .thinking || lifecycleState == .acting {
                        lifecycleState = (mode == .guide) ? .guiding : .listening
                        dynamicTaskLabel = L10n.t("聆听中", "Listening")
                    }
                }
            }
            syncMediaGates()

        case .sessionResumption(let handle, let resumable):
            if resumable, !handle.isEmpty {
                savedResumptionHandle = handle
            }

        case .goAway:
            if !isReconnecting && lifecycleState.isSessionActive {
                await reconnectSession(preserveHandle: true)
            }

        case .usage(let meta):
            latestUsage = meta

        case .disconnected(let code, let reason):
            guard !isReconnecting else { return }
            stopMediaUplinkPipelines()
            cancelIdleHygieneTask()
            await endAutonomousActuationRun()
            await services.humanControl.setAwaitingConfirmation(false)
            await services.screenCapture.stopStreaming()
            await services.audioDuplex.stop()
            await closeCameraPreview()
            let wasMutedOrOutputOnly = isMicMuted || isOutputOnlyAudio
            isScreenStreaming = false
            isModelSpeaking = false
            isOutputOnlyAudio = false
            inputAudioLevel = 0
            outputAudioLevel = 0
            overlayState.ghostCursorVisible = false
            syncMediaGates()

            if isUserInitiatedDisconnect || lifecycleState == .yielded {
                return
            }

            // WS 1008 inactivity timeout when muted/idle -> return gracefully to `.idle` (NOT `.error`)!
            if code == 1008 && wasMutedOrOutputOnly {
                sessionStartedAt = nil
                lifecycleState = .idle
                dynamicTaskLabel = L10n.t("待命", "Ready")
                surfaceNonFatalNotice(
                    L10n.t("空闲超时已自动断开，随时输入或开口即可秒连。", "Session paused due to inactivity — speak or type to reconnect."),
                    action: nil
                )
                return
            }

            // Transparent auto-reconnect on transient network/server drops (1006, 1008, 1011, or nil)
            let isRecoverableDrop = (code == nil || code == 1006 || code == 1008 || code == 1011)
            if isRecoverableDrop && reconnectAttemptCount < 3 {
                reconnectAttemptCount += 1
                let attempt = reconnectAttemptCount
                let preserveHandle = (attempt == 1) && (savedResumptionHandle != nil)
                let delayMs = attempt == 1 ? 600 : (attempt == 2 ? 1500 : 3000)
                lifecycleState = .connecting
                dynamicTaskLabel = L10n.t("正在重连…", "Reconnecting...")
                surfaceNonFatalNotice(
                    L10n.t("连接波动，正在自动恢复会话（\(attempt)/3）…", "Connection interrupted — reconnecting (\(attempt)/3)…"),
                    action: nil
                )
                Task<Void, Never> { [weak self] in
                    try? await Task.sleep(for: .milliseconds(delayMs))
                    guard let self, !self.isUserInitiatedDisconnect else { return }
                    await self.reconnectSession(preserveHandle: preserveHandle)
                }
                return
            }

            sessionStartedAt = nil
            if let code, code != 1000 {
                let errMsg = L10n.t(
                    "连接已断开（\(code)）：\(reason ?? "连接已关闭")",
                    "Disconnected (\(code)): \(reason ?? "connection closed")"
                )
                lastErrorMessage = errMsg
                surfaceNonFatalNotice(errMsg, action: .retrySession)
                lifecycleState = .error
                dynamicTaskLabel = L10n.t("连接已断开", "Disconnected")
            } else if lifecycleState != .idle {
                lifecycleState = .idle
                dynamicTaskLabel = L10n.t("待命", "Ready")
            }

        case .error(let msg):
            lastErrorMessage = msg
            surfaceNonFatalNotice(msg, action: .retrySession)
        }
    }

    private func handleAssistantTranscriptDelta(_ delta: String) {
        outputTranscriptBuffer += delta
        let trimmed = outputTranscriptBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        appendTranscript(TranscriptSnippet(role: .assistant, text: trimmed, isInterim: true))
        if responseStyle == .cardsOnly && !didModelEmitTextCardThisTurn {
            applyOverlayTextCard(
                id: Self.liveReplyCardKey,
                text: trimmed,
                point: NormalizedPoint(x: 500, y: 210),
                width: 340,
                bgColor: nil,
                textColor: nil,
                fontSize: 16,
                streaming: true
            )
        }
    }

    // MARK: - Full-Duplex Media Pipelines (Off-MainActor FIFO Uplink)

    private func startMediaPipelines() async {
        stopMediaUplinkPipelines()
        syncMediaGates()

        // 1. Bounded FIFO audio uplink stream (bufferingNewest(24) = drop-oldest backpressure, ZERO MainActor hops!)
        let (audioStream, audioCont) = AsyncStream<Data>.makeStream(bufferingPolicy: .bufferingNewest(24))
        audioUplinkContinuation = audioCont
        let clientRef = liveClient
        audioSenderTask = Task.detached(priority: .userInitiated) {
            for await pcm in audioStream {
                if Task.isCancelled { break }
                await clientRef.enqueueAudioPCM16k(pcm)
            }
        }

        // 2. Bounded FIFO video uplink stream (bufferingNewest(2) = drop stale frames on slow links)
        let (videoStream, videoCont) = AsyncStream<CapturedFrame>.makeStream(bufferingPolicy: .bufferingNewest(2))
        videoUplinkContinuation = videoCont
        videoSenderTask = Task.detached(priority: .userInitiated) {
            for await frame in videoStream {
                if Task.isCancelled { break }
                await clientRef.enqueueVideoJPEG(frame.jpegData)
            }
        }

        // 3. Start multi-display adaptive ScreenCaptureKit stream (with perceptual pixel-diff dedup!)
        await services.screenCapture.setOnStreamStopped { [weak self] error in
            Task<Void, Never> { @MainActor [weak self] in
                guard let self else { return }
                self.isScreenStreaming = false
                if let error, self.lifecycleState.isSessionActive {
                    self.surfaceNonFatalNotice(
                        L10n.t("屏幕捕获已中断：\(error.localizedDescription)", "Screen capture stopped: \(error.localizedDescription)"),
                        action: .openScreenRecordingSettings
                    )
                }
            }
        }

        do {
            let gateLock = mediaGateLock
            try await services.screenCapture.startStreaming(
                fps: 1,
                maxDimension: modelSpeed.streamMaxDimension,
                jpegQuality: modelSpeed.streamJPEGQuality
            ) { [weak self] frame in
                // Off-MainActor gate check & FIFO video enqueue!
                let canSend = gateLock.withLock { $0.canSendVideo }
                if canSend {
                    videoCont.yield(frame)
                }
                Task<Void, Never> { @MainActor [weak self] in
                    guard let self else { return }
                    self.latestCapturedJPEG = frame.jpegData
                    self.latestFrameTimestamp = frame.timestamp
                    self.activeDisplayID = frame.displayID
                    self.overlayState.displayBounds = frame.displayBounds
                    self.isScreenStreaming = true
                }
            }
            isScreenStreaming = true
        } catch {
            isScreenStreaming = false
            let msg: String
            if error is ScreenCaptureError {
                msg = error.localizedDescription
            } else {
                msg = L10n.t(
                    "屏幕录制不可用：\(error.localizedDescription)",
                    "Screen capture unavailable: \(error.localizedDescription)"
                )
            }
            lastErrorMessage = msg
            surfaceNonFatalNotice(msg, action: .openScreenRecordingSettings)
        }

        // 4. Start full-duplex AVAudioEngine (decoupled output-only fallback guarantees voice replies even without mic!)
        do {
            let gateLock = mediaGateLock
            let status = try await services.audioDuplex.startDuplex(
                preferredInputUID: preferredAudioInputUID,
                onInputPCM16k: { pcm in
                    let canSend = gateLock.withLock { $0.canSendAudio }
                    guard canSend else { return }
                    audioCont.yield(pcm)
                },
                onInputLevel: { [weak self] level in
                    Task<Void, Never> { @MainActor [weak self] in
                        guard let self else { return }
                        if abs(self.inputAudioLevel - level) >= 0.005 || (level == 0 && self.inputAudioLevel != 0) {
                            self.inputAudioLevel = level
                        }
                        if level > 0.08 {
                            self.recordUserActivity()
                        }
                    }
                },
                onOutputLevel: { [weak self] level in
                    Task<Void, Never> { @MainActor [weak self] in
                        guard let self else { return }
                        if abs(self.outputAudioLevel - level) >= 0.005 || (level == 0 && self.outputAudioLevel != 0) {
                            self.outputAudioLevel = level
                        }
                    }
                },
                onPlaybackStateChanged: { [weak self] playing in
                    Task<Void, Never> { @MainActor [weak self] in
                        self?.handleModelPlaybackStateChanged(playing)
                    }
                },
                onLocalBargeIn: { [weak self] in
                    Task<Void, Never> { @MainActor [weak self] in
                        self?.handleLocalBargeIn()
                    }
                },
                onRuntimeStatusChanged: { [weak self] updatedStatus in
                    Task<Void, Never> { @MainActor [weak self] in
                        self?.applyAudioRuntimeStatus(updatedStatus)
                    }
                }
            )
            applyAudioRuntimeStatus(status)
            await services.audioDuplex.setInputMuted(isMicMuted)
            availableAudioInputDevices = await services.audioDuplex.availableInputDevices()
        } catch {
            isOutputOnlyAudio = false
            isAECActive = false
            let msg = L10n.t(
                "音频引擎启动失败：\(error.localizedDescription)",
                "Audio engine unavailable: \(error.localizedDescription)"
            )
            lastErrorMessage = msg
            surfaceNonFatalNotice(msg, action: .openMicSettings)
        }
    }

    private func stopMediaUplinkPipelines() {
        audioUplinkContinuation?.finish()
        audioUplinkContinuation = nil
        audioSenderTask?.cancel()
        audioSenderTask = nil

        videoUplinkContinuation?.finish()
        videoUplinkContinuation = nil
        videoSenderTask?.cancel()
        videoSenderTask = nil
    }

    private func applyAudioRuntimeStatus(_ status: AudioDuplexStartStatus) {
        isAECActive = status.isAECActive
        isOutputOnlyAudio = status.isOutputOnly
        if let warn = status.warningMessage, !warn.isEmpty {
            surfaceNonFatalNotice(warn, action: status.recoveryAction ?? (status.isOutputOnly ? .openMicSettings : nil))
        } else if (nonFatalNoticeAction == .openMicSettings || nonFatalNoticeAction == .openAudioSettings) && status.isCaptureActive {
            dismissNonFatalNotice()
        }
        Task<Void, Never> { [weak self] in
            await self?.refreshAudioInputDevices()
        }
    }

    private func handleModelPlaybackStateChanged(_ playing: Bool) {
        isModelSpeaking = playing
        if playing {
            if lifecycleState == .listening || lifecycleState == .thinking || lifecycleState == .guiding {
                lifecycleState = .speaking
                dynamicTaskLabel = AgentLifecycleState.speaking.defaultTaskLabel
            }
        } else {
            outputAudioLevel = 0
            if lifecycleState == .speaking {
                lifecycleState = (mode == .guide) ? .guiding : .listening
                dynamicTaskLabel = L10n.t("聆听中", "Listening")
            }
        }
    }

    private func handleLocalBargeIn() {
        bargeInEventCount += 1
        isModelSpeaking = false
        outputAudioLevel = 0
        finalizeLiveReplyCardStreaming()
        if lifecycleState == .speaking {
            lifecycleState = (mode == .guide) ? .guiding : .listening
            dynamicTaskLabel = L10n.t("聆听中", "Listening")
        }
        recordUserActivity()
    }

    private func syncMediaGates() {
        let pttBlocked = (voiceInputMode == .pushToTalk && !isPushToTalkPressed)
        let allowAudio = !isMicMuted && !pttBlocked && lifecycleState != .yielded && lifecycleState.isSessionActive
        let allowVideo = lifecycleState != .yielded && lifecycleState.isSessionActive && !isCameraPreviewOpen
        mediaGateLock.withLock { state in
            state.canSendAudio = allowAudio
            state.canSendVideo = allowVideo
        }
    }

    private func recordUserActivity() {
        mediaGateLock.withLock { $0.lastUserActivityAt = Date() }
    }

    private func reconnectSession(preserveHandle: Bool) async {
        isReconnecting = true
        if !preserveHandle {
            savedResumptionHandle = nil
            await liveClient.clearResumptionHandle()
        }
        cancelIdleHygieneTask()
        stopMediaUplinkPipelines()
        await endAutonomousActuationRun()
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
        guard lifecycleState.isSessionActive, await liveClient.isSetupComplete else { return }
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
            surfaceNonFatalNotice(error.localizedDescription, action: nil)
        }
    }

    // MARK: - Active App & Semantic Context Injection

    private func installActiveAppObserver() {
        guard workspaceAppObserver == nil else { return }
        workspaceAppObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task<Void, Never> { @MainActor [weak self] in
                await self?.injectActiveWindowContextIfChanged(force: false)
            }
        }
    }

    private func injectActiveWindowContextIfChanged(force: Bool) async {
        guard let provider = services.desktopContext else { return }
        guard let ctx = await provider.currentActiveWindowContext() else { return }
        // Ignore our own OpenSkyDive app activations so we never overwrite the user's real target context
        if ctx.bundleIdentifier == Bundle.main.bundleIdentifier { return }

        latestWindowContext = ctx
        if ctx.displayID != 0 && ctx.displayID != activeDisplayID {
            await setActiveDisplay(ctx.displayID)
        }

        guard lifecycleState.isSessionActive, await liveClient.isSetupComplete else { return }
        let summary = ctx.compactPromptSummary
        let now = Date()
        if !force {
            guard summary != lastInjectedContextSummary,
                  now.timeIntervalSince(lastContextInjectionAt) >= 2.0,
                  !isModelSpeaking else {
                return
            }
        }
        lastInjectedContextSummary = summary
        lastContextInjectionAt = now
        try? await liveClient.sendClientContent(role: "user", text: summary, turnComplete: false)
    }

    private func burstFreshScreenFrameAndContext() async {
        await injectActiveWindowContextIfChanged(force: true)
        if let jpeg = await captureCurrentFrameJPEG(preferStream: true) {
            await liveClient.enqueueVideoJPEG(jpeg)
        }
    }

    // MARK: - Per-callID Non-Blocking Tool Execution & Dual Safety Gate

    private func cancelAllInFlightToolTasks() {
        for task in inFlightToolTasks.values {
            task.cancel()
        }
        inFlightToolTasks.removeAll()
        lastDesktopActuationChain = nil
    }

    private func finalizeStateAfterToolCompletionIfIdle() {
        guard inFlightToolTasks.isEmpty else { return }
        if lifecycleState == .acting {
            if isModelSpeaking {
                lifecycleState = .speaking
                dynamicTaskLabel = AgentLifecycleState.speaking.defaultTaskLabel
            } else {
                lifecycleState = modelSpeed.usesInteractionStatusLifecycle ? .thinking : .listening
                dynamicTaskLabel = (lifecycleState == .thinking) ? L10n.t("处理中", "Working") : L10n.t("聆听中", "Listening")
            }
        }
    }

    private func beginAutonomousActuationStep() async {
        activeDesktopActuationCount += 1
        if !isAutonomousActuationRun {
            isAutonomousActuationRun = true
            await services.humanControl.setAgentActing(true)
        }
    }

    private func endAutonomousActuationRun() async {
        activeDesktopActuationCount = 0
        if isAutonomousActuationRun {
            isAutonomousActuationRun = false
            await services.humanControl.setAgentActing(false)
        }
        await services.computerUse.releaseAllHeldKeys()
    }

    /// Executes a single `GeminiFunctionCall` independently under its own `callID` and sends its
    /// `toolResponse` immediately on completion (serializing only physical desktop actuation steps).
    private func executeSingleToolCall(_ call: GeminiFunctionCall, callID: String) async {
        let defaultScheduling: FunctionResponseScheduling? = modelSpeed.supportsToolResponseScheduling ? .whenIdle : nil
        let actuationScheduling: FunctionResponseScheduling? = modelSpeed.supportsToolResponseScheduling ? .interrupt : nil

        if Task.isCancelled || cancelledCallIDs.remove(callID) != nil {
            return
        }

        if lifecycleState == .yielded || lifecycleState == .aborted {
            await sendSingleToolResponse(
                GeminiFunctionResponse(
                    id: callID,
                    name: call.name,
                    response: ["status": .string("yielded_to_user")],
                    scheduling: defaultScheduling
                )
            )
            return
        }

        let rawArgs = call.args ?? [:]
        let builtInSafety = ComputerUseAction.extractSafetyDecision(from: rawArgs)

        let action: ComputerUseAction
        do {
            action = try ComputerUseAction.parse(name: call.name, args: rawArgs)
        } catch {
            pushTelemetry(tool: call.name, summary: "\(call.name)(invalid)", intent: error.localizedDescription, status: .error)
            await sendSingleToolResponse(
                GeminiFunctionResponse(
                    id: callID,
                    name: call.name,
                    response: ["error": .string(error.localizedDescription)],
                    scheduling: defaultScheduling
                )
            )
            return
        }

        // Enforce Guide/Voice safety wall on client side if explicitly in non-act mode
        if mode != .act && action.isDesktopActuation {
            pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: "Blocked outside desktop control", status: .cancelled)
            await sendSingleToolResponse(
                GeminiFunctionResponse(
                    id: callID,
                    name: call.name,
                    response: ["error": .string("Desktop actuation is disabled in \(mode.rawValue) mode. Use Skydive overlay tools instead.")],
                    scheduling: defaultScheduling
                )
            )
            return
        }

        // Dual Safety Gate
        let assessment = SafetyClassifier.evaluate(action: action, builtInDecision: builtInSafety)
        if assessment.isBlocked {
            pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: assessment.reason, status: .cancelled)
            await sendSingleToolResponse(
                GeminiFunctionResponse(
                    id: callID,
                    name: call.name,
                    response: ["error": .string("Blocked by safety policy: \(assessment.reason)")],
                    scheduling: defaultScheduling
                )
            )
            return
        }

        var shouldConfirm: Bool
        if case .requestConfirmation = action {
            shouldConfirm = true
        } else if assessment.isBuiltInDecision {
            shouldConfirm = assessment.requiresConfirmation
        } else {
            shouldConfirm = confirmSensitiveActions && assessment.requiresConfirmation
        }

        // Double-confirmation deduplication: consume short-lived token granted by a recent `request_confirmation`!
        var safetyAcknowledged = false
        if shouldConfirm,
           let token = lastApprovedActionToken,
           token.matches(action: action, category: assessment.category) {
            lastApprovedActionToken = nil
            shouldConfirm = false
            safetyAcknowledged = true
        }

        if shouldConfirm {
            let targetNorm = action.targetPoint
            let targetDisplay = targetNorm?.toDisplayPoint(in: overlayState.displayBounds)
            let summary: String
            if case .requestConfirmation(let actionSummary, _, _) = action {
                summary = actionSummary
            } else {
                summary = action.humanTaskLabel
            }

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

            let approved = await waitForConfirmation(callID: callID)
            await services.humanControl.setAwaitingConfirmation(false)
            if pendingConfirmation?.callID == callID {
                pendingConfirmation = nil
            }

            if !approved || Task.isCancelled {
                pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: L10n.t("用户已取消", "Declined by user"), status: .cancelled)
                if lifecycleState == .awaitingConfirmation {
                    lifecycleState = (mode == .guide) ? .guiding : .listening
                    dynamicTaskLabel = L10n.t("聆听中", "Listening")
                }
                await sendSingleToolResponse(
                    GeminiFunctionResponse(
                        id: callID,
                        name: call.name,
                        response: [
                            "status": .string("rejected_by_user"),
                            "confirmed": .bool(false)
                        ],
                        scheduling: actuationScheduling
                    )
                )
                return
            }

            safetyAcknowledged = true
            if case .requestConfirmation = action {
                // Save short-lived approval token (10s) so the follow-up click doesn't double-prompt!
                lastApprovedActionToken = ApprovedActionToken(
                    category: assessment.category,
                    actionSummary: summary,
                    normalizedPoint: targetNorm
                )
                pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: L10n.t("用户已确认", "Confirmed by user"), status: .executed)
                lifecycleState = .listening
                dynamicTaskLabel = L10n.t("聆听中", "Listening")
                await sendSingleToolResponse(
                    GeminiFunctionResponse(
                        id: callID,
                        name: call.name,
                        response: [
                            "status": .string("confirmed_by_user"),
                            "confirmed": .bool(true)
                        ],
                        scheduling: actuationScheduling
                    )
                )
                return
            }
        }

        // Execute Skydive Overlay, Camera, Screenshot, Native macOS Fast-Path, and HITL primitives directly
        if let directResponse = await executeNonCGEventAction(
            action,
            callID: callID,
            callName: call.name,
            overlayScheduling: defaultScheduling,
            fastScheduling: actuationScheduling
        ) {
            await sendSingleToolResponse(directResponse)
            return
        }

        // Serialize physical CGEvent actuation calls so concurrent tool calls never wrestle over the pointer
        let previousActuation = lastDesktopActuationChain
        let actuationWork = Task<Void, Never> { [weak self] in
            if let previousActuation {
                await previousActuation.value
            }
            guard let self, !Task.isCancelled else { return }
            await self.performDesktopActuation(
                action,
                callID: callID,
                callName: call.name,
                safetyAcknowledged: safetyAcknowledged,
                scheduling: actuationScheduling
            )
        }
        lastDesktopActuationChain = actuationWork
        await actuationWork.value
    }

    private func performDesktopActuation(
        _ action: ComputerUseAction,
        callID: String,
        callName: String,
        safetyAcknowledged: Bool,
        scheduling: FunctionResponseScheduling?
    ) async {
        // Restore target app focus before posting CGEvents (unless user explicitly locked KeepFocus = .always)
        if keepFocusMode != .always {
            onPrepareForDesktopActuation?()
        }

        lifecycleState = .acting
        dynamicTaskLabel = action.humanTaskLabel
        overlayState.ghostCursorVisible = true
        if let p = action.targetPoint {
            overlayState.ghostCursorNormalized = p
        }
        pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: action.humanTaskLabel, status: .pending)

        let bounds = overlayState.displayBounds
        // Keep `setAgentActing(true)` continuously enabled across multi-step runs until turn completion/yield/stop!
        await beginAutonomousActuationStep()

        let actionFinishedAt: Date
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
        } catch let execErr as ComputerUseExecutionError where execErr == .accessibilityPermissionRequired {
            actionPayload = [
                "status": .string("error"),
                "error": .string(execErr.localizedDescription)
            ]
            updateLatestTelemetryStatus(.error)
            surfaceNonFatalNotice(execErr.localizedDescription, action: .openAccessibilitySettings)
        } catch {
            actionPayload = [
                "status": .string("error"),
                "error": .string(error.localizedDescription)
            ]
            updateLatestTelemetryStatus(.error)
        }

        actionFinishedAt = Date()
        activeDesktopActuationCount = max(0, activeDesktopActuationCount - 1)

        // Wait briefly for macOS UI paint, then prefer a fresh SCStream frame (avoiding 300ms SCScreenshotManager IPC!)
        try? await Task.sleep(nanoseconds: actionSpeed.postActionSettleNanoseconds)
        let frameParts = await makePostActionImageParts(after: actionFinishedAt)

        await sendSingleToolResponse(
            GeminiFunctionResponse(
                id: callID,
                name: callName,
                response: actionPayload,
                parts: frameParts,
                scheduling: scheduling
            )
        )
    }

    private func sendSingleToolResponse(_ response: GeminiFunctionResponse) async {
        guard await liveClient.isSetupComplete else { return }
        try? await liveClient.sendToolResponse(responses: [response])
    }

    private func executeNonCGEventAction(
        _ action: ComputerUseAction,
        callID: String,
        callName: String,
        overlayScheduling: FunctionResponseScheduling?,
        fastScheduling: FunctionResponseScheduling?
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
                scheduling: overlayScheduling
            )

        case .overlayArrow(let id, let from, let to, let color, let curved, _):
            dynamicTaskLabel = action.humanTaskLabel
            applyOverlayArrow(id: id, from: from, to: to, color: color, curved: curved)
            pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: action.humanTaskLabel, status: .executed)
            return GeminiFunctionResponse(
                id: callID,
                name: callName,
                response: ["status": .string("ok"), "id": .string(id), "drawn": .bool(true)],
                scheduling: overlayScheduling
            )

        case .overlayCircleHighlight(let id, let point, let radius, let width, let height, let color, let style, _):
            dynamicTaskLabel = action.humanTaskLabel
            applyOverlayHighlight(id: id, point: point, radius: radius, width: width, height: height, color: color, style: style, label: nil)
            pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: action.humanTaskLabel, status: .executed)
            return GeminiFunctionResponse(
                id: callID,
                name: callName,
                response: ["status": .string("ok"), "id": .string(id), "drawn": .bool(true)],
                scheduling: overlayScheduling
            )

        case .overlayChecklist(let id, let title, let items, let point, _):
            dynamicTaskLabel = action.humanTaskLabel
            applyOverlayChecklist(id: id, title: title, items: items, point: point)
            pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: action.humanTaskLabel, status: .executed)
            return GeminiFunctionResponse(
                id: callID,
                name: callName,
                response: ["status": .string("ok"), "id": .string(id), "count": .int(items.count)],
                scheduling: overlayScheduling
            )

        case .overlayCheckItem(let id, let index, let checked, _):
            dynamicTaskLabel = action.humanTaskLabel
            let updated = applyOverlayCheckItem(id: id, index: index, checked: checked)
            pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: action.humanTaskLabel, status: updated ? .executed : .error)
            return GeminiFunctionResponse(
                id: callID,
                name: callName,
                response: ["status": .string(updated ? "ok" : "not_found"), "id": .string(id), "index": .int(index), "checked": .bool(checked)],
                scheduling: overlayScheduling
            )

        case .overlaySketch(let id, let paths, let label, let point, let color, _):
            dynamicTaskLabel = action.humanTaskLabel
            applyOverlaySketch(id: id, paths: paths, label: label, point: point, color: color)
            pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: action.humanTaskLabel, status: .executed)
            return GeminiFunctionResponse(
                id: callID,
                name: callName,
                response: ["status": .string("ok"), "id": .string(id), "strokes": .int(paths.count)],
                scheduling: overlayScheduling
            )

        case .overlayBadgeLabel(let id, let text, let point, let color, _):
            dynamicTaskLabel = action.humanTaskLabel
            applyOverlayBadgeLabel(id: id, text: text, point: point, color: color)
            pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: action.humanTaskLabel, status: .executed)
            return GeminiFunctionResponse(
                id: callID,
                name: callName,
                response: ["status": .string("ok"), "id": .string(id)],
                scheduling: overlayScheduling
            )

        case .overlayClear(let id, _):
            dynamicTaskLabel = action.humanTaskLabel
            overlayState.removeOverlay(key: id)
            pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: action.humanTaskLabel, status: .executed)
            return GeminiFunctionResponse(
                id: callID,
                name: callName,
                response: ["status": .string("ok"), "cleared": .string(id ?? "all")],
                scheduling: overlayScheduling
            )

        // MARK: Native macOS Fast-Path Tools
        case .openApplication(let appName, _):
            dynamicTaskLabel = action.humanTaskLabel
            pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: action.humanTaskLabel, status: .pending)
            guard let ctxService = services.desktopContext else {
                updateLatestTelemetryStatus(.error)
                return GeminiFunctionResponse(
                    id: callID, name: callName,
                    response: ["status": .string("error"), "error": .string("Desktop context service unavailable.")],
                    scheduling: fastScheduling
                )
            }
            do {
                let launched = try await ctxService.openApplication(nameOrBundleID: appName)
                updateLatestTelemetryStatus(.executed)
                let afterOpen = Date()
                try? await Task.sleep(for: .milliseconds(220))
                let parts = await makePostActionImageParts(after: afterOpen)
                return GeminiFunctionResponse(
                    id: callID, name: callName,
                    response: ["status": .string("ok"), "application": .string(launched)],
                    parts: parts,
                    scheduling: fastScheduling
                )
            } catch {
                updateLatestTelemetryStatus(.error)
                return GeminiFunctionResponse(
                    id: callID, name: callName,
                    response: ["status": .string("error"), "error": .string(error.localizedDescription)],
                    scheduling: fastScheduling
                )
            }

        case .getActiveWindowContext:
            dynamicTaskLabel = action.humanTaskLabel
            let ctx = await services.desktopContext?.currentActiveWindowContext()
            latestWindowContext = ctx
            pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: action.humanTaskLabel, status: .executed)
            var payload: [String: JSONValue] = ["status": .string(ctx != nil ? "ok" : "unavailable")]
            if let ctx {
                payload["app_name"] = .string(ctx.appName)
                if let b = ctx.bundleIdentifier { payload["bundle_id"] = .string(b) }
                if let t = ctx.windowTitle { payload["window_title"] = .string(t) }
                if let s = ctx.selectedText { payload["selected_text"] = .string(s) }
            }
            return GeminiFunctionResponse(
                id: callID, name: callName,
                response: payload,
                scheduling: fastScheduling
            )

        case .clipboardGet:
            dynamicTaskLabel = action.humanTaskLabel
            let text = await services.desktopContext?.readClipboard() ?? ""
            pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: action.humanTaskLabel, status: .executed)
            return GeminiFunctionResponse(
                id: callID, name: callName,
                response: ["status": .string("ok"), "text": .string(text)],
                scheduling: fastScheduling
            )

        case .clipboardSet(let text, _):
            dynamicTaskLabel = action.humanTaskLabel
            do {
                try await services.desktopContext?.writeClipboard(text)
                pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: action.humanTaskLabel, status: .executed)
                return GeminiFunctionResponse(
                    id: callID, name: callName,
                    response: ["status": .string("ok"), "length": .int(text.count)],
                    scheduling: fastScheduling
                )
            } catch {
                pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: error.localizedDescription, status: .error)
                return GeminiFunctionResponse(
                    id: callID, name: callName,
                    response: ["status": .string("error"), "error": .string(error.localizedDescription)],
                    scheduling: fastScheduling
                )
            }

        case .runAppleScript(let script, _):
            dynamicTaskLabel = action.humanTaskLabel
            pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: action.humanTaskLabel, status: .pending)
            guard let ctxService = services.desktopContext else {
                updateLatestTelemetryStatus(.error)
                return GeminiFunctionResponse(
                    id: callID, name: callName,
                    response: ["status": .string("error"), "error": .string("Desktop context service unavailable.")],
                    scheduling: fastScheduling
                )
            }
            do {
                let output = try await ctxService.runAppleScript(script)
                updateLatestTelemetryStatus(.executed)
                return GeminiFunctionResponse(
                    id: callID, name: callName,
                    response: ["status": .string("ok"), "output": .string(output)],
                    scheduling: fastScheduling
                )
            } catch {
                updateLatestTelemetryStatus(.error)
                return GeminiFunctionResponse(
                    id: callID, name: callName,
                    response: ["status": .string("error"), "error": .string(error.localizedDescription)],
                    scheduling: fastScheduling
                )
            }

        case .runShortcut(let name, let input, _):
            dynamicTaskLabel = action.humanTaskLabel
            pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: action.humanTaskLabel, status: .pending)
            guard let ctxService = services.desktopContext else {
                updateLatestTelemetryStatus(.error)
                return GeminiFunctionResponse(
                    id: callID, name: callName,
                    response: ["status": .string("error"), "error": .string("Desktop context service unavailable.")],
                    scheduling: fastScheduling
                )
            }
            do {
                let output = try await ctxService.runShortcut(name: name, input: input)
                updateLatestTelemetryStatus(.executed)
                return GeminiFunctionResponse(
                    id: callID, name: callName,
                    response: ["status": .string("ok"), "output": .string(output)],
                    scheduling: fastScheduling
                )
            } catch {
                updateLatestTelemetryStatus(.error)
                return GeminiFunctionResponse(
                    id: callID, name: callName,
                    response: ["status": .string("error"), "error": .string(error.localizedDescription)],
                    scheduling: fastScheduling
                )
            }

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
                scheduling: fastScheduling
            )

        case .closeCameraPreview:
            await closeCameraPreview()
            pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: action.humanTaskLabel, status: .executed)
            return GeminiFunctionResponse(
                id: callID,
                name: callName,
                response: ["status": .string("ok"), "camera_open": .bool(false)],
                scheduling: overlayScheduling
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
                scheduling: overlayScheduling
            )

        case .clearAnnotations:
            clearAllOverlays()
            pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: action.humanTaskLabel, status: .executed)
            return GeminiFunctionResponse(
                id: callID,
                name: callName,
                response: ["status": .string("ok"), "cleared": .bool(true)],
                scheduling: overlayScheduling
            )

        case .yieldToUser(let reason):
            pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: reason, status: .executed)
            lifecycleState = .yielded
            dynamicTaskLabel = L10n.t("已暂停 · 你正在控制", "Paused — you have control")
            overlayState.ghostCursorVisible = false
            await endAutonomousActuationRun()
            syncMediaGates()
            return GeminiFunctionResponse(
                id: callID,
                name: callName,
                response: ["status": .string("yielded_to_user"), "reason": .string(reason)],
                scheduling: overlayScheduling
            )

        case .takeScreenshot:
            pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: action.humanTaskLabel, status: .executed)
            let frameParts = await makePostActionImageParts(after: nil)
            return GeminiFunctionResponse(
                id: callID,
                name: callName,
                response: ["status": .string("ok")],
                parts: frameParts,
                scheduling: fastScheduling
            )

        case .requestConfirmation:
            return GeminiFunctionResponse(
                id: callID,
                name: callName,
                response: ["status": .string("confirmed_by_user"), "confirmed": .bool(true)],
                scheduling: fastScheduling
            )

        default:
            return nil
        }
    }

    // MARK: - Overlay Upsert Helpers

    private func recentUserUtteranceText() -> String {
        guard let lastUserIndex = transcriptHistory.lastIndex(where: { $0.role == .user }) else {
            return ""
        }
        var startIndex = lastUserIndex
        while startIndex > 0 && transcriptHistory[startIndex - 1].role == .user {
            startIndex -= 1
        }
        return transcriptHistory[startIndex...lastUserIndex]
            .map(\.text)
            .joined(separator: " ")
    }

    private func removeOverlappingTextCards(near origin: NormalizedPoint, excludingKey: String?) {
        let removedIDs = overlayState.textCards.compactMap { existing -> UUID? in
            if let excludingKey, existing.key == excludingKey { return nil }
            return OverlayCardLayoutResolver.normalizedCardsOverlap(existing.normalizedOrigin, origin)
                ? existing.id
                : nil
        }
        guard !removedIDs.isEmpty else { return }
        let removedSet = Set(removedIDs)
        for id in removedIDs {
            resizeMarqueeTasks.removeValue(forKey: id)?.cancel()
        }
        overlayState.textCards.removeAll { removedSet.contains($0.id) }
    }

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
        let userRequestedDark = OverlayColorResolver.userExplicitlyRequestedDarkColor(
            in: recentUserUtteranceText()
        )

        if let idx = overlayState.textCards.firstIndex(where: { $0.key == id }) {
            var existing = overlayState.textCards[idx]
            let prevWidth = existing.normalizedWidth
            let prevFont = existing.fontSize
            let prevOrigin = existing.normalizedOrigin

            if let text { existing.text = text }
            if let point { existing.normalizedOrigin = point }
            if let width { existing.normalizedWidth = max(120, min(width, 820)) }

            let resolvedColors = OverlayColorResolver.resolveCardColors(
                rawBackground: bgColor,
                rawText: textColor,
                existingBackground: existing.backgroundColorHex,
                existingText: existing.textColorHex,
                existingUsesSystemAdaptiveGlass: existing.usesSystemAdaptiveGlass,
                userExplicitlyRequestedDark: userRequestedDark
            )
            existing.backgroundColorHex = resolvedColors.backgroundColorHex
            existing.textColorHex = resolvedColors.textColorHex
            existing.usesSystemAdaptiveGlass = resolvedColors.usesSystemAdaptiveGlass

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

            if point != nil && existing.normalizedOrigin != prevOrigin {
                removeOverlappingTextCards(near: existing.normalizedOrigin, excludingKey: id)
            }

            if sizeChanged {
                scheduleResizeMarqueeClear(for: existing.id)
            }
        } else {
            let origin = point ?? NormalizedPoint(x: 500, y: 220)
            removeOverlappingTextCards(near: origin, excludingKey: nil)

            let resolvedColors = OverlayColorResolver.resolveCardColors(
                rawBackground: bgColor,
                rawText: textColor,
                existingBackground: nil,
                existingText: nil,
                existingUsesSystemAdaptiveGlass: nil,
                userExplicitlyRequestedDark: userRequestedDark
            )
            let card = OverlayTextCard(
                key: id,
                text: text ?? "",
                normalizedOrigin: origin,
                normalizedWidth: width,
                backgroundColorHex: resolvedColors.backgroundColorHex,
                textColorHex: resolvedColors.textColorHex,
                usesSystemAdaptiveGlass: resolvedColors.usesSystemAdaptiveGlass,
                fontSize: fontSize ?? 16,
                isStreaming: streaming ?? false
            )
            overlayState.textCards.append(card)
            if overlayState.textCards.count > 10 {
                let evicted = overlayState.textCards.removeFirst()
                resizeMarqueeTasks.removeValue(forKey: evicted.id)?.cancel()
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
        if let last = transcriptHistory.last, last.role == .assistant, last.isInterim {
            let finalized = TranscriptSnippet(id: last.id, role: .assistant, text: last.text, isInterim: false, timestamp: last.timestamp)
            transcriptHistory[transcriptHistory.count - 1] = finalized
            latestTranscript = finalized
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
            await toggleVoiceConnection()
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
                    || isAutonomousActuationRun
                    || lifecycleState == .acting
                    || lifecycleState == .thinking
                    || lifecycleState == .awaitingConfirmation else {
                return
            }
            await yieldFromHumanTakeover(at: location)
        }
    }

    internal func yieldFromHumanTakeover(at location: CGPoint) async {
        activeDemoRunID = nil
        demoTask?.cancel()
        demoTask = nil
        isDemoPreviewRunning = false

        cancelAllInFlightToolTasks()
        await resolvePendingConfirmation(approved: false)
        await endAutonomousActuationRun()
        await services.audioDuplex.flushPlayback()
        isModelSpeaking = false

        cancelAllOverlayEffectTasks()
        overlayState.activeEffects.removeAll()
        overlayState.ghostCursorVisible = false
        overlayState.yieldedToastPoint = location
        pushOverlayEffect(.yieldedToast(at: location))

        activeTelemetry = nil
        lifecycleState = .yielded
        dynamicTaskLabel = L10n.t("已暂停 · 你正在控制", "Paused — you have control")
        syncMediaGates()

        if await liveClient.isSetupComplete {
            try? await liveClient.sendClientContent(
                role: "user",
                text: "[USER_TAKEOVER] User physically moved the mouse and took control. Pause all actions silently until resumed.",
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

    // MARK: - Leak-Proof Confirmation Continuation

    private func waitForConfirmation(callID: String) async -> Bool {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                // Safely resolve any stale prior confirmation so a CheckedContinuation can NEVER leak!
                if let previous = self.pendingConfirmationEntry {
                    self.pendingConfirmationEntry = nil
                    previous.continuation.resume(returning: false)
                }
                if Task.isCancelled {
                    continuation.resume(returning: false)
                    return
                }
                self.pendingConfirmationEntry = (callID: callID, continuation: continuation)
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                await self?.resolvePendingConfirmation(approved: false, matchingCallID: callID)
            }
        }
    }

    private func resolvePendingConfirmation(approved: Bool, matchingCallID: String? = nil) async {
        if let matchingCallID {
            let entryMatches = (pendingConfirmationEntry?.callID == matchingCallID)
            let uiMatches = (pendingConfirmation?.callID == matchingCallID)
            guard entryMatches || uiMatches else { return }
        }
        // Resume continuation synchronously BEFORE any await so concurrent tool calls can never race or leak!
        let entry = pendingConfirmationEntry
        if matchingCallID == nil || entry?.callID == matchingCallID {
            pendingConfirmationEntry = nil
            entry?.continuation.resume(returning: approved)
        }
        if matchingCallID == nil || pendingConfirmation?.callID == matchingCallID {
            pendingConfirmation = nil
        }
        if isDemoPreviewRunning && lifecycleState == .awaitingConfirmation {
            dynamicTaskLabel = approved ? L10n.t("已确认", "Approved") : L10n.t("已取消", "Cancelled")
        }
        await services.humanControl.setAwaitingConfirmation(false)
    }

    // MARK: - Fast Frame Reuse & Idle Hygiene

    private func captureCurrentFrameJPEG(preferStream: Bool) async -> Data? {
        if preferStream, let streamed = await services.screenCapture.latestStreamedFrame(maxAge: 0.35) {
            latestCapturedJPEG = streamed.jpegData
            latestFrameTimestamp = streamed.timestamp
            activeDisplayID = streamed.displayID
            overlayState.displayBounds = streamed.displayBounds
            return streamed.jpegData
        }
        if let frame = try? await services.screenCapture.captureSingleFrame(
            maxDimension: modelSpeed.streamMaxDimension,
            jpegQuality: modelSpeed.streamJPEGQuality
        ) {
            latestCapturedJPEG = frame.jpegData
            latestFrameTimestamp = frame.timestamp
            activeDisplayID = frame.displayID
            overlayState.displayBounds = frame.displayBounds
            return frame.jpegData
        }
        return latestCapturedJPEG
    }

    private func makePostActionImageParts(after actionTimestamp: Date?) async -> [GeminiFunctionResponsePart]? {
        let jpeg: Data?
        if let after = actionTimestamp,
           let freshStreamFrame = await services.screenCapture.waitForFreshFrame(after: after, timeout: 0.35) {
            latestCapturedJPEG = freshStreamFrame.jpegData
            latestFrameTimestamp = freshStreamFrame.timestamp
            activeDisplayID = freshStreamFrame.displayID
            overlayState.displayBounds = freshStreamFrame.displayBounds
            jpeg = freshStreamFrame.jpegData
        } else {
            jpeg = await captureCurrentFrameJPEG(preferStream: true)
        }

        guard let jpeg else { return nil }
        return [
            GeminiFunctionResponsePart(
                inlineData: BidiBlob(mimeType: OpenSkyDiveConstants.videoMimeType, rawData: jpeg)
            )
        ]
    }

    /// Periodic idle hygiene watchdog:
    /// 1) Prevents WS `1008` crashes when yielded or muted/inactive near 100s by disconnecting cleanly to `.idle` (keeping resumption handle!).
    /// 2) Enforces configurable `idleAutoPauseMinutes` (default 5 min) so open-mic listening never burns quota while AFK.
    private func startIdleHygieneTask() {
        cancelIdleHygieneTask()
        idleHygieneTask = Task<Void, Never> { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                guard !Task.isCancelled, let self, self.lifecycleState.isSessionActive else { return }
                let idleSeconds = Date().timeIntervalSince(self.mediaGateLock.withLock { $0.lastUserActivityAt })

                // Cleanly sleep yielded or muted-and-static sessions before Gemini's 120s server WS 1008 timeout
                if (self.lifecycleState == .yielded || self.isMicMuted || self.isOutputOnlyAudio)
                    && idleSeconds >= OpenSkyDiveConstants.idleDisconnectSeconds
                    && self.inFlightToolTasks.isEmpty
                    && !self.isModelSpeaking {
                    await self.disconnectSession()
                    self.surfaceNonFatalNotice(
                        L10n.t("空闲已自动休眠，随时开口或输入即可无缝恢复。", "Paused cleanly while idle — speak or type to resume."),
                        action: nil
                    )
                    return
                }

                // Auto-pause active open-mic sessions after configurable inactivity minutes to prevent silent token burn
                if self.idleAutoPauseMinutes > 0
                    && idleSeconds >= TimeInterval(self.idleAutoPauseMinutes * 60)
                    && self.inFlightToolTasks.isEmpty
                    && !self.isModelSpeaking {
                    await self.disconnectSession()
                    self.surfaceNonFatalNotice(
                        L10n.t(
                            "连续 \(self.idleAutoPauseMinutes) 分钟无交互，已自动暂停以节省额度。",
                            "Auto-paused after \(self.idleAutoPauseMinutes) min of inactivity to save API usage."
                        ),
                        action: nil
                    )
                    return
                }
            }
        }
    }

    private func cancelIdleHygieneTask() {
        idleHygieneTask?.cancel()
        idleHygieneTask = nil
    }

    // MARK: - Transcripts, Notices & Visual Effects Helpers

    private func appendTranscript(_ snippet: TranscriptSnippet) {
        latestTranscript = snippet
        if let last = transcriptHistory.last, last.role == snippet.role, last.isInterim {
            transcriptHistory[transcriptHistory.count - 1] = snippet
        } else {
            transcriptHistory.append(snippet)
            if transcriptHistory.count > Self.maxTranscriptHistoryCount {
                transcriptHistory.removeFirst()
            }
        }
    }

    private func surfaceNonFatalNotice(_ message: String, action: NoticeRecoveryAction?) {
        nonFatalNotice = message
        nonFatalNoticeAction = action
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
