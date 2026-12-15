import CoreGraphics
import Foundation
import Observation

@Observable
@MainActor
public final class OpenSkyDiveOrchestrator {
    // MARK: - Published UI State

    public private(set) var lifecycleState: AgentLifecycleState = .idle
    public var mode: AgentMode = .act
    public var reasoningTier: ReasoningTier = .fast
    public var speedPreset: SpeedPreset = .fast
    public var voice: GeminiVoice = .kore
    public var proactiveVideoEnabled: Bool = true
    public var isMicMuted: Bool = false
    public var isScreenStreaming: Bool = false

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

    public var onToggleCapsuleHotkey: (@MainActor () -> Void)?

    // MARK: - Private Dependencies & Runtime State

    private let services: ServiceBundle
    private let keyStore: APIKeyStore
    private let liveClient: GeminiLiveClient

    private var eventLoopTask: Task<Void, Never>?
    private var activeToolTask: Task<Void, Never>?
    private var idleWatchdogTask: Task<Void, Never>?
    private var demoTask: Task<Void, Never>?
    private var isHumanControlStarted: Bool = false
    private var isReconnecting: Bool = false
    private var savedResumptionHandle: String?
    private var latestCapturedJPEG: Data?
    private var cancelledCallIDs: Set<String> = []
    private var pendingConfirmationContinuation: CheckedContinuation<Bool, Never>?
    private var outputTranscriptBuffer: String = ""

    public init(
        services: ServiceBundle,
        keyStore: APIKeyStore = APIKeyStore(),
        liveClient: GeminiLiveClient = GeminiLiveClient()
    ) {
        self.services = services
        self.keyStore = keyStore
        self.liveClient = liveClient
        let hasKey = keyStore.loadAPIKey() != nil
        self.isUsingEnvironmentAPIKey = keyStore.isUsingEnvironmentKey
        self.permissions = services.permissions.currentPermissions(apiKeyConfigured: hasKey)
    }

    // MARK: - Controls & Permissions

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
            lastErrorMessage = "Missing GEMINI_API_KEY"
            lifecycleState = .error
            return
        }

        cancelIdleWatchdog()
        lastErrorMessage = nil
        lifecycleState = .connecting
        cancelledCallIDs.removeAll()
        outputTranscriptBuffer = ""

        let bounds = await services.screenCapture.activeDisplayBounds()
        overlayState.displayBounds = bounds

        let config = GeminiLiveSessionConfig(
            mode: mode,
            reasoningTier: reasoningTier,
            voice: voice,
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
            lastErrorMessage = error.localizedDescription
        }
    }

    public func stopSession() async {
        isReconnecting = false
        cancelIdleWatchdog()
        resolvePendingConfirmation(approved: false)
        activeToolTask?.cancel()
        activeToolTask = nil
        eventLoopTask?.cancel()
        eventLoopTask = nil

        await services.humanControl.setAgentActing(false)
        await services.screenCapture.stopStreaming()
        await services.audioDuplex.stop()
        await liveClient.disconnect(code: .normalClosure, reason: "User stopped session")

        isScreenStreaming = false
        inputAudioLevel = 0
        outputAudioLevel = 0
        overlayState.ghostCursorVisible = false
        overlayState.annotations.removeAll()
        overlayState.yieldedToastPoint = nil
        lifecycleState = .idle
    }

    // MARK: - Live Configuration & Mode Switching

    public func setMode(_ newMode: AgentMode) async {
        guard mode != newMode else { return }
        mode = newMode
        if newMode == .voice {
            overlayState.annotations.removeAll()
            overlayState.ghostCursorVisible = false
        }

        guard lifecycleState.isSessionActive, await liveClient.isConnected else { return }

        if reasoningTier == .nativeCU {
            // Native built-in computerUse is setup-scoped; reconnect cleanly with saved handle.
            await reconnectSession(preserveHandle: true)
            return
        }

        let prompt = SystemPrompts.instruction(for: newMode, tier: reasoningTier)
        let tools = GeminiToolCatalog.tools(for: newMode, tier: reasoningTier)
        do {
            try await liveClient.sendContextUpdate(systemInstruction: prompt, tools: tools)
            if lifecycleState == .listening || lifecycleState == .guiding {
                lifecycleState = (newMode == .guide) ? .guiding : .listening
            }
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    public func setReasoningTier(_ tier: ReasoningTier) async {
        guard reasoningTier != tier else { return }
        reasoningTier = tier
        if lifecycleState.isSessionActive {
            await reconnectSession(preserveHandle: false)
        }
    }

    public func setVoice(_ newVoice: GeminiVoice) async {
        guard voice != newVoice else { return }
        voice = newVoice
        if lifecycleState.isSessionActive {
            await reconnectSession(preserveHandle: true)
        }
    }

    public func toggleMicMute() async {
        isMicMuted.toggle()
        await services.audioDuplex.setInputMuted(isMicMuted)
        if isMicMuted && lifecycleState.isSessionActive {
            try? await liveClient.sendAudioStreamEnd()
        }
    }

    public func sendTextCommand(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        latestTranscript = TranscriptSnippet(role: .user, text: trimmed)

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
        do {
            // Push freshest screen frame immediately ahead of text command for instant spatial accuracy.
            if let jpeg = await captureCurrentFrameJPEG() {
                try? await liveClient.sendVideoJPEG(jpeg)
            }
            try await liveClient.sendText(trimmed)
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    // MARK: - Human-in-the-Loop Controls

    public func approveConfirmation() async {
        resolvePendingConfirmation(approved: true)
    }

    public func rejectConfirmation() async {
        resolvePendingConfirmation(approved: false)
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
        try? await liveClient.sendClientContent(
            role: "user",
            text: "[USER_RESUMED] User resumed OpenSkyDive control.",
            turnComplete: false
        )
    }

    public func emergencyStop() async {
        triggerAbortFlash()
        lifecycleState = .aborted
        await stopSession()
    }

    public func clearAnnotations() {
        overlayState.annotations.removeAll()
    }

    // MARK: - Local Self-Explanatory Visual Demo Preview

    public func triggerDemoPreview() {
        if isDemoPreviewRunning {
            stopDemoPreview()
            return
        }
        guard !lifecycleState.isSessionActive else { return }

        isDemoPreviewRunning = true
        demoTask = Task<Void, Never> { [weak self] in
            guard let self else { return }
            let bounds = await self.services.screenCapture.activeDisplayBounds()
            self.overlayState.displayBounds = bounds
            defer {
                Task<Void, Never> { @MainActor [weak self] in
                    self?.finishDemoCleanup()
                }
            }

            // Phase 1: Act mode — ghost cursor glide + click ripple + keycap HUD
            self.mode = .act
            self.lifecycleState = .acting
            self.overlayState.ghostCursorVisible = true
            let clickTarget = NormalizedPoint(x: 680, y: 420)
            self.overlayState.ghostCursorNormalized = clickTarget
            self.pushTelemetry(tool: "click", summary: "click(680, 420)", intent: "Click search field", status: .executed)
            self.latestTranscript = TranscriptSnippet(role: .assistant, text: "Opening search bar…")
            self.pushOverlayEffect(.cursorMove(to: clickTarget, duration: 0.25))
            self.pushOverlayEffect(.clickRipple(at: clickTarget, count: 1, isRightClick: false))
            try? await Task.sleep(nanoseconds: 1_300_000_000)
            if Task.isCancelled { return }

            self.pushTelemetry(tool: "hotkey", summary: "hotkey(Command+K)", intent: "Open command palette", status: .executed)
            self.pushOverlayEffect(.keycapHUD(keys: ["Command", "K"], typedPreview: nil))
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if Task.isCancelled { return }

            // Phase 2: Guide / Annotate mode — spotlight + circle + curved arrow + callout
            self.mode = .guide
            self.lifecycleState = .guiding
            self.overlayState.ghostCursorVisible = false
            let guidePoint = NormalizedPoint(x: 340, y: 520)
            let arrowStart = NormalizedPoint(x: 440, y: 450)
            self.overlayState.annotations = [
                SpatialAnnotation(shape: .spotlight, normalizedPoint: guidePoint, normalizedRadius: 68, label: nil),
                SpatialAnnotation(shape: .circle, normalizedPoint: guidePoint, normalizedRadius: 56, label: "Toggle here"),
                SpatialAnnotation(shape: .arrow, normalizedPoint: arrowStart, normalizedEndPoint: guidePoint, label: nil)
            ]
            self.pushTelemetry(tool: "annotate_screen", summary: "circle(340,520 \"Toggle here\")", intent: "Guide user to toggle", status: .executed)
            self.latestTranscript = TranscriptSnippet(role: .assistant, text: "Toggle this switch here.")
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            if Task.isCancelled { return }

            // Phase 3: Safety Confirmation reticle preview
            self.mode = .act
            self.overlayState.annotations.removeAll()
            let confirmNorm = NormalizedPoint(x: 750, y: 720)
            let confirmDisplay = confirmNorm.toDisplayPoint(in: bounds)
            self.lifecycleState = .awaitingConfirmation
            self.pendingConfirmation = PendingConfirmation(
                callID: "demo_confirm",
                toolName: "click",
                actionSummary: "Send email",
                reason: "External communication requires approval.",
                category: .communicationTool,
                normalizedPoint: confirmNorm,
                displayPoint: confirmDisplay,
                isBuiltInSafetyDecision: false
            )
            self.pushTelemetry(tool: "request_confirmation", summary: "confirm(Send email)", intent: "Await user approval", status: .awaitingConfirm)
            try? await Task.sleep(nanoseconds: 1_800_000_000)
        }
    }

    private func stopDemoPreview() {
        demoTask?.cancel()
        demoTask = nil
        if isDemoPreviewRunning {
            finishDemoCleanup()
        }
    }

    private func finishDemoCleanup() {
        isDemoPreviewRunning = false
        pendingConfirmation = nil
        overlayState.ghostCursorVisible = false
        overlayState.annotations.removeAll()
        overlayState.activeEffects.removeAll()
        if !lifecycleState.isSessionActive || lifecycleState == .acting || lifecycleState == .guiding || lifecycleState == .awaitingConfirmation {
            lifecycleState = .idle
        }
    }

    // MARK: - Live Event Handling

    private func handleLiveEvent(_ event: GeminiLiveEvent) async {
        switch event {
        case .connected:
            break

        case .setupComplete:
            lifecycleState = (mode == .guide) ? .guiding : .listening
            await startMediaPipelines()

        case .audioPCM24k(let pcmData):
            if lifecycleState != .aborted {
                await services.audioDuplex.enqueueOutputPCM24k(pcmData)
            }

        case .inputTranscript(let text, let isInterim):
            if !text.isEmpty {
                latestTranscript = TranscriptSnippet(role: .user, text: isInterim ? text + "…" : text)
            }

        case .outputTranscript(let delta):
            outputTranscriptBuffer += delta
            let trimmed = outputTranscriptBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                latestTranscript = TranscriptSnippet(role: .assistant, text: trimmed)
            }

        case .interrupted:
            await services.audioDuplex.flushPlayback()
            outputTranscriptBuffer = ""
            activeToolTask?.cancel()
            activeToolTask = nil
            await services.humanControl.setAgentActing(false)
            resolvePendingConfirmation(approved: false)
            overlayState.ghostCursorVisible = false
            if lifecycleState != .yielded && lifecycleState != .idle {
                lifecycleState = (mode == .guide) ? .guiding : .listening
            }

        case .toolCallCancellation(let ids):
            for id in ids {
                cancelledCallIDs.insert(id)
            }
            if let pending = pendingConfirmation, ids.contains(pending.callID) {
                resolvePendingConfirmation(approved: false)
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
            break

        case .turnComplete(let interactionStatus):
            if interactionStatus != .inProgress {
                outputTranscriptBuffer = ""
            } else if !outputTranscriptBuffer.isEmpty && !outputTranscriptBuffer.hasSuffix(" ") {
                outputTranscriptBuffer += " "
            }
            if reasoningTier.usesInteractionStatusLifecycle {
                if interactionStatus == .inProgress {
                    if lifecycleState == .listening || lifecycleState == .guiding {
                        lifecycleState = .thinking
                    }
                } else if interactionStatus == .idle {
                    if lifecycleState == .thinking || lifecycleState == .acting {
                        lifecycleState = (mode == .guide) ? .guiding : .listening
                    }
                }
            } else {
                if lifecycleState == .thinking || lifecycleState == .acting {
                    lifecycleState = (mode == .guide) ? .guiding : .listening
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
            await services.screenCapture.stopStreaming()
            await services.audioDuplex.stop()
            isScreenStreaming = false
            inputAudioLevel = 0
            outputAudioLevel = 0
            overlayState.ghostCursorVisible = false

            if lifecycleState == .yielded {
                // Expected clean idle disconnect while yielded; keep yielded state so [Resume] reconnects.
                return
            }

            if let code, code != 1000 {
                lastErrorMessage = "Disconnected (\(code)): \(reason ?? "connection closed")"
                lifecycleState = .error
            } else if lifecycleState != .idle {
                lifecycleState = .idle
            }

        case .error(let msg):
            lastErrorMessage = msg
        }
    }

    private func startMediaPipelines() async {
        // Start ScreenCaptureKit live 1fps JPEG stream (max 1fps per Gemini Live spec).
        do {
            try await services.screenCapture.startStreaming(
                fps: 1,
                maxDimension: 1280,
                jpegQuality: 0.78
            ) { [weak self] frame in
                Task<Void, Never> { @MainActor [weak self] in
                    guard let self else { return }
                    self.latestCapturedJPEG = frame.jpegData
                    self.latestFrameTimestamp = frame.timestamp
                    self.overlayState.displayBounds = frame.displayBounds
                    self.isScreenStreaming = true
                    guard self.lifecycleState != .yielded, self.lifecycleState != .idle else { return }
                    try? await self.liveClient.sendVideoJPEG(frame.jpegData)
                }
            }
        } catch {
            isScreenStreaming = false
            lastErrorMessage = "Screen capture unavailable: \(error.localizedDescription)"
        }

        // Start AVAudioEngine 16kHz input + 24kHz output duplex stream.
        do {
            try await services.audioDuplex.start(
                onInputPCM16k: { [weak self] pcm in
                    Task<Void, Never> { [weak self] in
                        guard let self else { return }
                        let canSend = await MainActor.run {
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
            lastErrorMessage = "Audio unavailable (text mode active): \(error.localizedDescription)"
        }
    }

    private func reconnectSession(preserveHandle: Bool) async {
        isReconnecting = true
        if !preserveHandle {
            savedResumptionHandle = nil
            await liveClient.clearResumptionHandle()
        }
        await services.humanControl.setAgentActing(false)
        await services.screenCapture.stopStreaming()
        await services.audioDuplex.stop()
        eventLoopTask?.cancel()
        eventLoopTask = nil
        await liveClient.disconnect(code: .normalClosure, reason: "Reconnecting")
        isReconnecting = false
        await startSession()
    }

    // MARK: - Tool Call Execution & Dual Safety Gate

    private func executeToolCalls(_ calls: [GeminiFunctionCall]) async {
        var responses: [GeminiFunctionResponse] = []
        let scheduling: FunctionResponseScheduling? = reasoningTier.supportsToolResponseScheduling ? .whenIdle : nil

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

            // Enforce Guide/Voice safety wall on client side
            if mode != .act && action.isDesktopActuation {
                pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: "Blocked outside Act mode", status: .cancelled)
                responses.append(
                    GeminiFunctionResponse(
                        id: callID,
                        name: call.name,
                        response: ["error": .string("Desktop actuation is disabled in \(mode.rawValue) mode. Use annotate_screen instead.")],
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

            var safetyAcknowledged = false
            if assessment.requiresConfirmation {
                let targetNorm = action.targetPoint
                let targetDisplay = targetNorm?.toDisplayPoint(in: overlayState.displayBounds)
                let summary: String
                if case .requestConfirmation(let actionSummary, _, _) = action {
                    summary = actionSummary
                } else {
                    summary = action.intent
                }

                pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: assessment.reason, status: .awaitingConfirm)
                lifecycleState = .awaitingConfirmation
                pendingConfirmation = PendingConfirmation(
                    callID: callID,
                    toolName: action.canonicalName,
                    actionSummary: summary,
                    reason: assessment.reason,
                    category: assessment.category,
                    normalizedPoint: targetNorm,
                    displayPoint: targetDisplay,
                    isBuiltInSafetyDecision: assessment.isBuiltInDecision
                )

                let approved = await waitForConfirmation()
                pendingConfirmation = nil

                if !approved || Task.isCancelled {
                    pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: "Declined by user", status: .cancelled)
                    if lifecycleState == .awaitingConfirmation {
                        lifecycleState = (mode == .guide) ? .guiding : .listening
                    }
                    responses.append(
                        GeminiFunctionResponse(
                            id: callID,
                            name: call.name,
                            response: [
                                "status": .string("rejected_by_user"),
                                "confirmed": .bool(false)
                            ],
                            scheduling: reasoningTier.supportsToolResponseScheduling ? .interrupt : nil
                        )
                    )
                    continue
                }

                safetyAcknowledged = true
                if case .requestConfirmation = action {
                    pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: "Confirmed by user", status: .executed)
                    lifecycleState = .listening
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

            // Execute non-actuating tools directly
            switch action {
            case .annotateScreen(let shape, let point, let endPoint, let radius, let label, let intent):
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
                pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: intent, status: .executed)
                responses.append(
                    GeminiFunctionResponse(
                        id: callID,
                        name: call.name,
                        response: ["status": .string("ok"), "drawn": .bool(true)],
                        scheduling: scheduling
                    )
                )
                continue

            case .clearAnnotations(let intent):
                overlayState.annotations.removeAll()
                pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: intent, status: .executed)
                responses.append(
                    GeminiFunctionResponse(
                        id: callID,
                        name: call.name,
                        response: ["status": .string("ok"), "cleared": .bool(true)],
                        scheduling: scheduling
                    )
                )
                continue

            case .yieldToUser(let reason):
                pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: reason, status: .executed)
                lifecycleState = .yielded
                overlayState.ghostCursorVisible = false
                scheduleIdleWatchdog()
                responses.append(
                    GeminiFunctionResponse(
                        id: callID,
                        name: call.name,
                        response: ["status": .string("yielded_to_user"), "reason": .string(reason)],
                        scheduling: scheduling
                    )
                )
                continue

            case .takeScreenshot(let intent):
                pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: intent, status: .executed)
                let frameParts = await makePostActionImageParts()
                responses.append(
                    GeminiFunctionResponse(
                        id: callID,
                        name: call.name,
                        response: ["status": .string("ok")],
                        parts: frameParts,
                        scheduling: scheduling
                    )
                )
                continue

            case .requestConfirmation:
                continue

            default:
                break
            }

            // Execute macOS CGEvent Desktop Computer Use primitive
            lifecycleState = .acting
            overlayState.ghostCursorVisible = true
            if let p = action.targetPoint {
                overlayState.ghostCursorNormalized = p
            }
            pushTelemetry(tool: action.canonicalName, summary: action.compactSummary, intent: action.intent, status: .pending)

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
                    speed: speedPreset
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
            try? await Task.sleep(nanoseconds: speedPreset.postActionSettleNanoseconds)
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
            lifecycleState = reasoningTier.usesInteractionStatusLifecycle ? .thinking : .listening
        }
    }

    // MARK: - Human Control Events

    private func handleHumanControlEvent(_ event: HumanControlEvent) async {
        switch event {
        case .toggleCapsuleHotkey:
            onToggleCapsuleHotkey?()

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
            guard lifecycleState == .acting || lifecycleState == .thinking || lifecycleState == .awaitingConfirmation else {
                return
            }
            await yieldFromHumanTakeover(at: location)
        }
    }

    private func yieldFromHumanTakeover(at location: CGPoint) async {
        activeToolTask?.cancel()
        activeToolTask = nil
        resolvePendingConfirmation(approved: false)
        await services.humanControl.setAgentActing(false)
        await services.audioDuplex.flushPlayback()

        overlayState.ghostCursorVisible = false
        overlayState.yieldedToastPoint = location
        pushOverlayEffect(.yieldedToast(at: location))
        lifecycleState = .yielded
        scheduleIdleWatchdog()

        if await liveClient.isConnected {
            try? await liveClient.sendClientContent(
                role: "user",
                text: "[USER_TAKEOVER] User physically moved the mouse and took control. Pause all actions until resumed.",
                turnComplete: false
            )
        }

        Task<Void, Never> { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            self?.overlayState.yieldedToastPoint = nil
        }
    }

    // MARK: - Helpers

    private func waitForConfirmation() async -> Bool {
        await withCheckedContinuation { continuation in
            self.pendingConfirmationContinuation = continuation
        }
    }

    private func resolvePendingConfirmation(approved: Bool) {
        if let continuation = pendingConfirmationContinuation {
            pendingConfirmationContinuation = nil
            continuation.resume(returning: approved)
        }
        pendingConfirmation = nil
    }

    private func captureCurrentFrameJPEG() async -> Data? {
        if let frame = try? await services.screenCapture.captureSingleFrame(maxDimension: 1280, jpegQuality: 0.78) {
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
        // Cleanly close WS before Gemini's 120s 1008 inactivity timeout; keep resumption handle for instant resume.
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
        Task<Void, Never> { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            self?.overlayState.activeEffects.removeAll { $0.id == effectID }
        }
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
}
