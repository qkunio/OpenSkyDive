import CoreGraphics
import Foundation
import Synchronization
import Testing
@testable import OpenSkyDiveCore

// MARK: - Deterministic Mock Native Services

private final class MockScreenCaptureService: ScreenCaptureProviding, @unchecked Sendable {
    let bounds: CGRect
    init(bounds: CGRect = CGRect(x: 0, y: 0, width: 1440, height: 900)) {
        self.bounds = bounds
    }

    func startStreaming(
        fps: Int,
        maxDimension: Int,
        jpegQuality: Double,
        onFrame: @escaping @Sendable (CapturedFrame) -> Void
    ) async throws {}

    func stopStreaming() async {}

    func captureSingleFrame(maxDimension: Int, jpegQuality: Double) async throws -> CapturedFrame {
        CapturedFrame(
            jpegData: Data([0xFF, 0xD8, 0xFF, 0xD9]),
            displayBounds: bounds,
            pixelSize: CGSize(width: 1280, height: 800)
        )
    }

    func activeDisplayBounds() async -> CGRect { bounds }
}

private final class MockAudioDuplexService: AudioDuplexProviding, @unchecked Sendable {
    private struct State {
        var isMuted: Bool = false
        var enqueuedOutputBytes: Int = 0
        var flushCount: Int = 0
    }
    private let lock = Mutex<State>(State())

    var isMuted: Bool { lock.withLock { $0.isMuted } }
    var enqueuedOutputBytes: Int { lock.withLock { $0.enqueuedOutputBytes } }
    var flushCount: Int { lock.withLock { $0.flushCount } }

    func start(
        onInputPCM16k: @escaping @Sendable (Data) -> Void,
        onInputLevel: @escaping @Sendable (Float) -> Void,
        onOutputLevel: @escaping @Sendable (Float) -> Void
    ) async throws {}

    func stop() async {}

    func setInputMuted(_ muted: Bool) async {
        lock.withLock { $0.isMuted = muted }
    }

    func enqueueOutputPCM24k(_ pcmData: Data) async {
        lock.withLock { $0.enqueuedOutputBytes += pcmData.count }
    }

    func flushPlayback() async {
        lock.withLock { $0.flushCount += 1 }
    }
}

private final class MockComputerUseExecutor: ComputerUseExecuting, @unchecked Sendable {
    private struct State {
        var executed: [(ComputerUseAction, ActionSpeed)] = []
    }
    private let lock = Mutex<State>(State())

    var executedActions: [(ComputerUseAction, ActionSpeed)] {
        lock.withLock { $0.executed }
    }

    func execute(
        _ action: ComputerUseAction,
        in displayBounds: CGRect,
        speed: ActionSpeed,
        onOverlayEffect: @escaping @Sendable (OverlayEffectKind) -> Void
    ) async throws {
        lock.withLock { $0.executed.append((action, speed)) }
    }
}

private final class MockHumanControlMonitor: HumanControlMonitoring, @unchecked Sendable {
    private struct State {
        var isAgentActing: Bool = false
        var isAwaitingConfirmation: Bool = false
    }
    private let lock = Mutex<State>(State())

    var isAgentActing: Bool { lock.withLock { $0.isAgentActing } }
    var isAwaitingConfirmation: Bool { lock.withLock { $0.isAwaitingConfirmation } }

    func start(onEvent: @escaping @Sendable (HumanControlEvent) -> Void) async throws {}
    func stop() async {}
    func setAgentActing(_ acting: Bool) async {
        lock.withLock { $0.isAgentActing = acting }
    }
    func setAwaitingConfirmation(_ awaiting: Bool) async {
        lock.withLock { $0.isAwaitingConfirmation = awaiting }
    }
}

private final class MockPermissionChecker: PermissionChecking, @unchecked Sendable {
    let status: PermissionStatus
    init(status: PermissionStatus = PermissionStatus(screenRecording: true, accessibility: true, microphone: true, camera: true, apiKeyConfigured: true)) {
        self.status = status
    }

    func currentPermissions(apiKeyConfigured: Bool) -> PermissionStatus {
        var copy = status
        copy.apiKeyConfigured = apiKeyConfigured
        return copy
    }

    func requestScreenCaptureAccess() -> Bool { status.screenRecording }
    func requestAccessibilityAccess(prompt: Bool) -> Bool { status.accessibility }
    func requestMicrophoneAccess() async -> Bool { status.microphone }
    func requestCameraAccess() async -> Bool { status.camera }
    func openSystemSettings(for kind: PermissionKind) {}
}

private final class MockCameraCaptureService: CameraCaptureProviding, @unchecked Sendable {
    private let runningLock = Mutex<Bool>(false)
    var isRunning: Bool { runningLock.withLock { $0 } }

    func previewSessionHandle() -> CameraPreviewSessionHandle? { nil }

    func start(onFrameJPEG: @escaping @Sendable (Data) -> Void) async throws {
        runningLock.withLock { $0 = true }
    }

    func stop() async {
        runningLock.withLock { $0 = false }
    }

    func captureSingleFrameJPEG() async throws -> Data {
        Data([0xFF, 0xD8, 0xFF, 0xD9])
    }
}

// MARK: - Orchestrator & Skydive UX State Machine Tests

@Suite("Skydive Settings, Overlays, HITL Confirmation & Yield Behavior", .serialized)
@MainActor
struct OrchestratorAndSkydiveTests {

    private func makeTestSuiteDefaults() -> UserDefaults {
        let suiteName = "dev.openskydive.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }

    private func makeHarness(
        permissions: PermissionStatus = PermissionStatus(screenRecording: true, accessibility: true, microphone: true, camera: true, apiKeyConfigured: false)
    ) -> (
        orchestrator: OpenSkyDiveOrchestrator,
        audio: MockAudioDuplexService,
        executor: MockComputerUseExecutor,
        humanControl: MockHumanControlMonitor,
        camera: MockCameraCaptureService,
        defaults: UserDefaults
    ) {
        let audio = MockAudioDuplexService()
        let executor = MockComputerUseExecutor()
        let humanControl = MockHumanControlMonitor()
        let camera = MockCameraCaptureService()
        let defaults = makeTestSuiteDefaults()
        let bundle = ServiceBundle(
            screenCapture: MockScreenCaptureService(),
            audioDuplex: audio,
            computerUse: executor,
            humanControl: humanControl,
            permissions: MockPermissionChecker(status: permissions),
            cameraCapture: camera
        )
        let orchestrator = OpenSkyDiveOrchestrator(
            services: bundle,
            keyStore: APIKeyStore(useKeychain: false, environment: [:]),
            userDefaults: defaults
        )
        return (orchestrator, audio, executor, humanControl, camera, defaults)
    }

    @Test("Bilingual UI strings switch cleanly between Simplified Chinese (.zh) and English (.en)")
    func bilingualUIStringsSwitchCleanly() {
        defer { L10n.setOverride(nil) }

        let confirmZH = PendingConfirmation(
            callID: "c1", toolName: "click", actionSummary: "发送邮件",
            reason: "External communication", category: .communicationTool,
            normalizedPoint: NormalizedPoint(x: 720, y: 680), displayPoint: CGPoint(x: 920, y: 540)
        )
        let confirmEN = PendingConfirmation(
            callID: "c2", toolName: "click", actionSummary: "send email",
            reason: "External communication", category: .communicationTool,
            normalizedPoint: NormalizedPoint(x: 720, y: 680), displayPoint: CGPoint(x: 920, y: 540)
        )

        L10n.setOverride(.zh)
        #expect(ActionSpeed.deliberate.displayName == "稳健")
        #expect(ActionSpeed.balanced.displayName == "均衡")
        #expect(ActionSpeed.fast.displayName == "极速")
        #expect(ModelSpeed.default.displayName == "标准")
        #expect(ModelSpeed.fastest.displayName == "极速")
        #expect(ModelSpeed.nativeCU.displayName == "原生 CU")
        #expect(ResponseStyle.cardsAndVoice.displayName == "卡片 + 语音")
        #expect(ResponseStyle.cardsOnly.displayName == "仅画面卡片")
        #expect(confirmZH.tabPromptLabel == "按 Tab 立即发送邮件")
        #expect(AgentLifecycleState.yielded.defaultTaskLabel == "已暂停 · 你正在控制")

        L10n.setOverride(.en)
        #expect(ActionSpeed.deliberate.displayName == "Deliberate")
        #expect(ActionSpeed.balanced.displayName == "Balanced")
        #expect(ActionSpeed.fast.displayName == "Fast")
        #expect(ModelSpeed.default.displayName == "Default")
        #expect(ModelSpeed.fastest.displayName == "Fastest")
        #expect(ModelSpeed.nativeCU.displayName == "Native CU")
        #expect(ResponseStyle.cardsAndVoice.displayName == "Visual Cards + Voice")
        #expect(ResponseStyle.cardsOnly.displayName == "Visual Cards Only")
        #expect(confirmEN.tabPromptLabel == "Tab to send email now")
        #expect(AgentLifecycleState.yielded.defaultTaskLabel == "Paused — you have control")
    }

    @Test("ActionSpeed, ModelSpeed, ResponseStyle, and customInstructions persist cleanly and apply exact pacing/wire values")
    func settingsAndPersistence() async {
        // ActionSpeed monotonic pacing progression
        #expect(ActionSpeed.deliberate.cursorGlideDuration > ActionSpeed.balanced.cursorGlideDuration)
        #expect(ActionSpeed.balanced.cursorGlideDuration > ActionSpeed.fast.cursorGlideDuration)
        #expect(ActionSpeed.deliberate.typingChunkDelayMs > ActionSpeed.balanced.typingChunkDelayMs)
        #expect(ActionSpeed.balanced.typingChunkDelayMs > ActionSpeed.fast.typingChunkDelayMs)
        #expect(ActionSpeed.deliberate.postActionSettleNanoseconds > ActionSpeed.balanced.postActionSettleNanoseconds)
        #expect(ActionSpeed.balanced.postActionSettleNanoseconds > ActionSpeed.fast.postActionSettleNanoseconds)

        // ModelSpeed properties
        #expect(ModelSpeed.fastest.thinkingLevelWireValue == "MINIMAL")
        #expect(ModelSpeed.default.thinkingLevelWireValue == "LOW")
        #expect(ModelSpeed.nativeCU.thinkingLevelWireValue == "LOW")
        #expect(ModelSpeed.fastest.supportsToolResponseScheduling == true)
        #expect(ModelSpeed.default.supportsToolResponseScheduling == false)
        #expect(ModelSpeed.nativeCU.supportsToolResponseScheduling == false)

        // ResponseStyle properties
        #expect(ResponseStyle.cardsAndVoice.speaksAloud == true)
        #expect(ResponseStyle.cardsOnly.speaksAloud == false)

        let (orch, _, _, _, _, defaults) = makeHarness()
        orch.setActionSpeed(.fast)
        await orch.setModelSpeed(.default)
        await orch.setResponseStyle(.cardsOnly)
        await orch.setCustomInstructions("  Use Apple Mail for email.  ")
        orch.setStartInCompactVoiceMode(true)

        #expect(orch.actionSpeed == .fast)
        #expect(orch.modelSpeed == .default)
        #expect(orch.responseStyle == .cardsOnly)
        #expect(orch.customInstructions == "Use Apple Mail for email.")
        #expect(orch.startInCompactVoiceMode == true)

        // Re-hydrate a second orchestrator from the same UserDefaults and confirm persistence
        let restored = OpenSkyDiveOrchestrator(
            services: ServiceBundle(
                screenCapture: MockScreenCaptureService(),
                audioDuplex: MockAudioDuplexService(),
                computerUse: MockComputerUseExecutor(),
                humanControl: MockHumanControlMonitor(),
                permissions: MockPermissionChecker(),
                cameraCapture: MockCameraCaptureService()
            ),
            keyStore: APIKeyStore(useKeychain: false, environment: [:]),
            userDefaults: defaults
        )
        #expect(restored.actionSpeed == .fast)
        #expect(restored.modelSpeed == .default)
        #expect(restored.responseStyle == .cardsOnly)
        #expect(restored.customInstructions == "Use Apple Mail for email.")
        #expect(restored.hudMode == .compactOrb)
    }

    @Test("ResponseStyle.cardsOnly mutes speaker PCM and streams outputTranscript into a floating Skydive card with trailing dot")
    func responseStyleCardsOnlyStreamsFloatingCard() async {
        let (orch, audio, _, _, _, _) = makeHarness()

        // cardsAndVoice plays 24kHz PCM
        await orch.setResponseStyle(.cardsAndVoice)
        await orch.handleLiveEvent(.audioPCM24k(Data([0x01, 0x02, 0x03, 0x04])))
        #expect(audio.enqueuedOutputBytes == 4)

        // Switch to cardsOnly -> flushes speaker and mutes incoming PCM while streaming outputTranscript into a card
        await orch.setResponseStyle(.cardsOnly)
        #expect(audio.flushCount >= 1)
        await orch.handleLiveEvent(.audioPCM24k(Data([0x05, 0x06, 0x07, 0x08])))
        #expect(audio.enqueuedOutputBytes == 4, "cardsOnly must NOT enqueue speaker PCM")

        await orch.handleLiveEvent(.outputTranscript("Here is your "))
        await orch.handleLiveEvent(.outputTranscript("summary."))

        #expect(orch.overlayState.textCards.count == 1)
        let card = orch.overlayState.textCards[0]
        #expect(card.text == "Here is your summary.")
        #expect(card.isStreaming == true)

        // turnComplete finalizes streaming dot
        await orch.handleLiveEvent(.turnComplete(interactionStatus: .idle))
        #expect(orch.overlayState.textCards[0].isStreaming == false)
    }

    @Test("All Skydive overlay & camera tool calls update overlayState, support live recolor/resize, and individual dismissOverlay(id:)")
    func richOverlaysAndIndividualDismissal() async throws {
        let (orch, _, _, _, camera, _) = makeHarness()

        // 1. Create text card + arrow + highlight + checklist + sketch + badge + open camera
        await orch.handleLiveEvent(.toolCalls([
            GeminiFunctionCall(id: "t1", name: "overlay_text_card", args: [
                "id": .string("ps_card"),
                "text": .string("1. Quick Selection (W) is highlighted."),
                "x": .int(340), "y": .int(310),
                "width": .int(290),
                "bg_color": .string("#FFFFFF"),
                "streaming": .bool(true),
                "intent": .string("Show Photoshop guide")
            ]),
            GeminiFunctionCall(id: "t2", name: "overlay_arrow", args: [
                "id": .string("ps_arrow"),
                "from_x": .int(335), "from_y": .int(345),
                "to_x": .int(228), "to_y": .int(404),
                "color": .string("white"),
                "intent": .string("Point to Quick Selection")
            ]),
            GeminiFunctionCall(id: "t3", name: "overlay_circle_highlight", args: [
                "id": .string("ps_ring"),
                "x": .int(210), "y": .int(410),
                "radius": .int(36),
                "style": .string("circle"),
                "intent": .string("Highlight tool")
            ]),
            GeminiFunctionCall(id: "t4", name: "overlay_checklist", args: [
                "id": .string("clock"),
                "title": .string("Swiss Railway Clock"),
                "items": .array([.string("Draw face"), .string("Add ticks"), .string("Add second hand")]),
                "x": .int(460), "y": .int(375),
                "intent": .string("Build Swiss clock")
            ]),
            GeminiFunctionCall(id: "t5", name: "overlay_check_item", args: [
                "id": .string("clock"),
                "index": .int(0),
                "checked": .bool(true),
                "intent": .string("Check off face")
            ]),
            GeminiFunctionCall(id: "t6", name: "overlay_sketch", args: [
                "id": .string("clock_draw"),
                "paths": .array([.array([.array([.int(300), .int(400)]), .array([.int(360), .int(460)])])]),
                "label": .string("Clock"),
                "x": .int(320), "y": .int(430),
                "intent": .string("Sketch clock")
            ]),
            GeminiFunctionCall(id: "t7", name: "overlay_badge_label", args: [
                "id": .string("score"),
                "text": .string("Score: 2048"),
                "x": .int(820), "y": .int(100),
                "intent": .string("Show score")
            ]),
            GeminiFunctionCall(id: "t8", name: "open_camera_preview", args: [
                "intent": .string("Open camera")
            ])
        ]))

        // Let the orchestrator's activeToolTask finish executing all 8 tool calls
        for _ in 0..<40 {
            if orch.isCameraPreviewOpen && !orch.overlayState.badgeLabels.isEmpty { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }

        #expect(orch.overlayState.textCards.count == 1)
        #expect(orch.overlayState.arrows.count == 1)
        #expect(orch.overlayState.highlights.count == 1)
        #expect(orch.overlayState.checklists.count == 1)
        #expect(orch.overlayState.checklists[0].items[0].isChecked == true)
        #expect(orch.overlayState.checklists[0].items[1].isChecked == false)
        #expect(orch.overlayState.sketches.count == 1)
        #expect(orch.overlayState.badgeLabels.count == 1)
        #expect(orch.isCameraPreviewOpen == true)
        #expect(camera.isRunning == true)

        // 2. Live voice/text recolor + resize on the SAME card id -> green + didResize marquee
        await orch.handleLiveEvent(.toolCalls([
            GeminiFunctionCall(id: "t9", name: "overlay_text_card", args: [
                "id": .string("ps_card"),
                "bg_color": .string("green"),
                "font_size": .int(22),
                "width": .int(360),
                "streaming": .bool(false),
                "intent": .string("Style card green")
            ]),
            GeminiFunctionCall(id: "t10", name: "close_camera_preview", args: [
                "intent": .string("Close camera")
            ])
        ]))

        for _ in 0..<40 {
            if !orch.isCameraPreviewOpen && orch.overlayState.textCards.first?.backgroundColorHex == "#34C759" { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }

        let updatedCard = try #require(orch.overlayState.textCards.first)
        #expect(updatedCard.backgroundColorHex == "#34C759")
        #expect(updatedCard.textColorHex == "#111318")
        #expect(updatedCard.fontSize == 22)
        #expect(updatedCard.normalizedWidth == 360)
        #expect(updatedCard.isStreaming == false)
        #expect(updatedCard.didResize == true)
        #expect(orch.isCameraPreviewOpen == false)
        #expect(camera.isRunning == false)

        // 3. Individual hover-X dismissal removes ONLY that single overlay UUID
        let cardUUID = updatedCard.id
        let countBefore = orch.overlayState.totalOverlayCount
        orch.dismissOverlay(id: cardUUID)
        #expect(orch.overlayState.textCards.isEmpty)
        #expect(orch.overlayState.totalOverlayCount == countBefore - 1)
        #expect(orch.overlayState.arrows.count == 1)
        #expect(orch.overlayState.checklists.count == 1)

        // 4. Semantic key clear removes only matching key, then "all" clears everything
        orch.dismissOverlay(key: "ps_arrow")
        #expect(orch.overlayState.arrows.isEmpty)
        #expect(orch.overlayState.hasAnyOverlays == true)

        orch.dismissOverlay(key: "all")
        #expect(orch.overlayState.hasAnyOverlays == false)
    }

    @Test("yieldFromHumanTakeover cancels running demoTask, clears stale telemetry, and stays yielded with plain-English label")
    func yieldFromHumanTakeoverCancelsDemoTask() async throws {
        let (orch, _, _, _, _, _) = makeHarness()

        orch.triggerDemoPreview()
        // Wait for Phase 1 to populate overlays
        for _ in 0..<30 {
            if !orch.overlayState.textCards.isEmpty { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        #expect(orch.isDemoPreviewRunning == true)
        #expect(orch.lifecycleState == .guiding)

        // Physical mouse takeover interrupts Demo Preview!
        let takeoverPt = CGPoint(x: 640, y: 420)
        await orch.handleHumanControlEvent(.physicalMouseTakeover(location: takeoverPt))

        #expect(orch.isDemoPreviewRunning == false)
        #expect(orch.lifecycleState == .yielded)
        #expect(orch.dynamicTaskLabel == AgentLifecycleState.yielded.defaultTaskLabel)
        #expect(orch.activeTelemetry == nil)
        #expect(orch.overlayState.yieldedToastPoint == takeoverPt)

        // Wait past Phase 1->2 transition (1.1s) to prove demoTask was truly cancelled and did NOT overwrite `.yielded` or wipe yieldedToast!
        try await Task.sleep(nanoseconds: 1_150_000_000)
        #expect(orch.lifecycleState == .yielded)
        #expect(orch.dynamicTaskLabel == AgentLifecycleState.yielded.defaultTaskLabel)
        #expect(orch.isDemoPreviewRunning == false)
        #expect(orch.overlayState.yieldedToastPoint == takeoverPt)
    }

    @Test("Tab key and hands-free voice ('yes' / 'go ahead') approve pending confirmation; Esc / 'cancel' reject it")
    func tabAndVoiceConfirmationApproval() async throws {
        let (orch, _, executor, humanControl, _, _) = makeHarness()

        // Case 1: Approve high-stakes click via Tab key
        await orch.handleLiveEvent(.toolCalls([
            GeminiFunctionCall(id: "send_1", name: "click", args: [
                "x": .int(720), "y": .int(680),
                "intent": .string("Send email")
            ])
        ]))

        for _ in 0..<40 {
            if orch.pendingConfirmation != nil { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        let confirm1 = try #require(orch.pendingConfirmation)
        #expect(orch.lifecycleState == .awaitingConfirmation)
        #expect(confirm1.tabPromptLabel.contains("Tab"))
        #expect(orch.dynamicTaskLabel == confirm1.tabPromptLabel)
        #expect(humanControl.isAwaitingConfirmation == true)

        // Press Tab -> approves and executes the click!
        await orch.handleHumanControlEvent(.approveConfirmationTab)

        for _ in 0..<40 {
            if orch.pendingConfirmation == nil && executor.executedActions.contains(where: { $0.0.canonicalName == "click" }) {
                break
            }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        #expect(orch.pendingConfirmation == nil)
        #expect(humanControl.isAwaitingConfirmation == false)
        #expect(executor.executedActions.contains(where: { $0.0.canonicalName == "click" }))

        // Case 2: Approve second high-stakes click via hands-free voice ("go ahead")
        let clicksBefore = executor.executedActions.filter { $0.0.canonicalName == "click" }.count
        await orch.handleLiveEvent(.toolCalls([
            GeminiFunctionCall(id: "send_2", name: "click", args: [
                "x": .int(720), "y": .int(680),
                "intent": .string("Delete file")
            ])
        ]))

        for _ in 0..<40 {
            if orch.pendingConfirmation != nil { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        #expect(orch.pendingConfirmation?.tabPromptLabel.contains("Tab") == true)

        await orch.handleLiveEvent(.inputTranscript("go ahead", isInterim: false))

        for _ in 0..<40 {
            let clicksNow = executor.executedActions.filter { $0.0.canonicalName == "click" }.count
            if orch.pendingConfirmation == nil && clicksNow == clicksBefore + 1 { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        #expect(orch.pendingConfirmation == nil)
        #expect(executor.executedActions.filter { $0.0.canonicalName == "click" }.count == clicksBefore + 1)

        // Case 3: Reject third high-stakes click via voice ("cancel") -> must NOT execute click!
        let clicksBeforeReject = executor.executedActions.filter { $0.0.canonicalName == "click" }.count
        await orch.handleLiveEvent(.toolCalls([
            GeminiFunctionCall(id: "send_3", name: "click", args: [
                "x": .int(720), "y": .int(680),
                "intent": .string("Confirm payment")
            ])
        ]))

        for _ in 0..<40 {
            if orch.pendingConfirmation != nil { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        #expect(orch.pendingConfirmation != nil)

        await orch.handleLiveEvent(.inputTranscript("no, cancel that", isInterim: false))

        for _ in 0..<40 {
            if orch.pendingConfirmation == nil && orch.lifecycleState != .awaitingConfirmation { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        #expect(orch.pendingConfirmation == nil)
        #expect(executor.executedActions.filter { $0.0.canonicalName == "click" }.count == clicksBeforeReject)
    }

    @Test("⌘D toggleInputMode switches expandedBar <-> compactOrb and updates mic mute state")
    func hudPresentationModeToggle() async {
        let (orch, audio, _, _, _, _) = makeHarness()
        #expect(orch.hudMode == .expandedBar)

        await orch.handleHumanControlEvent(.toggleInputModeHotkey)
        #expect(orch.hudMode == .compactOrb)
        #expect(orch.isMicMuted == false)
        #expect(audio.isMuted == false)

        await orch.handleHumanControlEvent(.toggleInputModeHotkey)
        #expect(orch.hudMode == .expandedBar)
        #expect(orch.isMicMuted == true)
        #expect(audio.isMuted == true)
    }
}
