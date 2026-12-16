import AVFoundation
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
        var isModelSpeaking: Bool = false
        var enqueuedOutputBytes: Int = 0
        var flushCount: Int = 0
        var startStatus: AudioDuplexStartStatus
        var onLocalBargeIn: (@Sendable () -> Void)?
        var onPlaybackStateChanged: (@Sendable (Bool) -> Void)?
    }
    private let lock: Mutex<State>

    init(
        startStatus: AudioDuplexStartStatus = AudioDuplexStartStatus(
            isCaptureActive: true,
            isPlaybackActive: true,
            isAECActive: true,
            isOutputOnly: false,
            warningMessage: nil
        )
    ) {
        self.lock = Mutex(State(startStatus: startStatus))
    }

    var isMuted: Bool { lock.withLock { $0.isMuted } }
    var isModelSpeaking: Bool { lock.withLock { $0.isModelSpeaking } }
    var enqueuedOutputBytes: Int { lock.withLock { $0.enqueuedOutputBytes } }
    var flushCount: Int { lock.withLock { $0.flushCount } }

    func start(
        onInputPCM16k: @escaping @Sendable (Data) -> Void,
        onInputLevel: @escaping @Sendable (Float) -> Void,
        onOutputLevel: @escaping @Sendable (Float) -> Void
    ) async throws {}

    func startDuplex(
        preferredInputUID: String?,
        onInputPCM16k: @escaping @Sendable (Data) -> Void,
        onInputLevel: @escaping @Sendable (Float) -> Void,
        onOutputLevel: @escaping @Sendable (Float) -> Void,
        onPlaybackStateChanged: @escaping @Sendable (Bool) -> Void,
        onLocalBargeIn: @escaping @Sendable () -> Void,
        onRuntimeStatusChanged: @escaping @Sendable (AudioDuplexStartStatus) -> Void
    ) async throws -> AudioDuplexStartStatus {
        lock.withLock { state in
            state.onLocalBargeIn = onLocalBargeIn
            state.onPlaybackStateChanged = onPlaybackStateChanged
            return state.startStatus
        }
    }

    func simulateLocalBargeIn() {
        let cb = lock.withLock { $0.onLocalBargeIn }
        cb?()
    }

    func simulatePlaybackState(_ playing: Bool) {
        let cb = lock.withLock { $0.onPlaybackStateChanged }
        cb?(playing)
    }

    func stop() async {}

    func setInputMuted(_ muted: Bool) async {
        lock.withLock { $0.isMuted = muted }
    }

    func setModelSpeaking(_ speaking: Bool) async {
        lock.withLock { $0.isModelSpeaking = speaking }
    }

    func isAECActive() async -> Bool {
        lock.withLock { $0.startStatus.isAECActive }
    }

    func isOutputOnly() async -> Bool {
        lock.withLock { $0.startStatus.isOutputOnly }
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
        var releaseAllHeldKeysCount: Int = 0
        var injectedError: Error?
    }
    private let lock = Mutex<State>(State())

    var executedActions: [(ComputerUseAction, ActionSpeed)] {
        lock.withLock { $0.executed }
    }

    var releaseAllHeldKeysCount: Int {
        lock.withLock { $0.releaseAllHeldKeysCount }
    }

    func setInjectedError(_ error: Error?) {
        lock.withLock { $0.injectedError = error }
    }

    func execute(
        _ action: ComputerUseAction,
        in displayBounds: CGRect,
        speed: ActionSpeed,
        onOverlayEffect: @escaping @Sendable (OverlayEffectKind) -> Void
    ) async throws {
        if let err = lock.withLock({ $0.injectedError }) {
            throw err
        }
        lock.withLock { $0.executed.append((action, speed)) }
    }

    func releaseAllHeldKeys() async {
        lock.withLock { $0.releaseAllHeldKeysCount += 1 }
    }
}

private final class MockDesktopContextService: DesktopContextProviding, @unchecked Sendable {
    private struct State {
        var context: DesktopWindowContext = DesktopWindowContext(
            appName: "Safari",
            bundleIdentifier: "com.apple.Safari",
            windowTitle: "OpenSkyDive Docs",
            selectedText: "full-duplex audio",
            displayID: 1
        )
        var clipboard: String = "initial clipboard"
        var openedApps: [String] = []
    }
    private let lock = Mutex<State>(State())

    var openedApps: [String] { lock.withLock { $0.openedApps } }
    var clipboardValue: String { lock.withLock { $0.clipboard } }

    func currentActiveWindowContext() async -> DesktopWindowContext? {
        lock.withLock { $0.context }
    }

    func openApplication(nameOrBundleID: String) async throws -> String {
        lock.withLock { $0.openedApps.append(nameOrBundleID) }
        return nameOrBundleID
    }

    func readClipboard() async -> String {
        lock.withLock { $0.clipboard }
    }

    func writeClipboard(_ text: String) async {
        lock.withLock { $0.clipboard = text }
    }

    func runAppleScript(_ script: String) async throws -> String {
        "applescript_ok"
    }

    func runShortcut(name: String, input: String?) async throws -> String {
        "shortcut_ok:\(name)"
    }
}

private final class MockHumanControlMonitor: HumanControlMonitoring, @unchecked Sendable {
    private struct State {
        var isAgentActing: Bool = false
        var isAwaitingConfirmation: Bool = false
        var isShortcutRecordingActive: Bool = false
        var voiceShortcutsUpdated: [(UInt32, UInt32)] = []
    }
    private let lock = Mutex<State>(State())

    var isAgentActing: Bool { lock.withLock { $0.isAgentActing } }
    var isAwaitingConfirmation: Bool { lock.withLock { $0.isAwaitingConfirmation } }
    var isShortcutRecordingActive: Bool { lock.withLock { $0.isShortcutRecordingActive } }
    var voiceShortcutsUpdated: [(UInt32, UInt32)] { lock.withLock { $0.voiceShortcutsUpdated } }

    func start(onEvent: @escaping @Sendable (HumanControlEvent) -> Void) async throws {}
    func stop() async {}
    func setAgentActing(_ acting: Bool) async {
        lock.withLock { $0.isAgentActing = acting }
    }
    func setAwaitingConfirmation(_ awaiting: Bool) async {
        lock.withLock { $0.isAwaitingConfirmation = awaiting }
    }
    func setShortcutRecordingActive(_ recording: Bool) async {
        lock.withLock { $0.isShortcutRecordingActive = recording }
    }
    func updateVoiceToggleShortcut(keyCode: UInt32, carbonModifiers: UInt32) async {
        lock.withLock { $0.voiceShortcutsUpdated.append((keyCode, carbonModifiers)) }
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
        permissions: PermissionStatus = PermissionStatus(screenRecording: true, accessibility: true, microphone: true, camera: true, apiKeyConfigured: false),
        audioStartStatus: AudioDuplexStartStatus = AudioDuplexStartStatus(
            isCaptureActive: true,
            isPlaybackActive: true,
            isAECActive: true,
            isOutputOnly: false,
            warningMessage: nil
        )
    ) -> (
        orchestrator: OpenSkyDiveOrchestrator,
        audio: MockAudioDuplexService,
        executor: MockComputerUseExecutor,
        humanControl: MockHumanControlMonitor,
        camera: MockCameraCaptureService,
        desktopContext: MockDesktopContextService,
        defaults: UserDefaults
    ) {
        let audio = MockAudioDuplexService(startStatus: audioStartStatus)
        let executor = MockComputerUseExecutor()
        let humanControl = MockHumanControlMonitor()
        let camera = MockCameraCaptureService()
        let desktopContext = MockDesktopContextService()
        let defaults = makeTestSuiteDefaults()
        let bundle = ServiceBundle(
            screenCapture: MockScreenCaptureService(),
            audioDuplex: audio,
            computerUse: executor,
            humanControl: humanControl,
            permissions: MockPermissionChecker(status: permissions),
            cameraCapture: camera,
            desktopContext: desktopContext
        )
        let orchestrator = OpenSkyDiveOrchestrator(
            services: bundle,
            keyStore: APIKeyStore(useKeychain: false, environment: [:]),
            userDefaults: defaults
        )
        return (orchestrator, audio, executor, humanControl, camera, desktopContext, defaults)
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
        #expect(ResponseStyle.cardsAndVoice.displayName == "卡片 + 语音")
        #expect(ResponseStyle.cardsOnly.displayName == "仅画面卡片")
        #expect(confirmZH.tabPromptLabel == "按 Tab 立即发送邮件")
        #expect(AgentLifecycleState.speaking.defaultTaskLabel == "播报中")
        #expect(AgentLifecycleState.yielded.defaultTaskLabel == "已暂停 · 你正在控制")

        L10n.setOverride(.en)
        #expect(ActionSpeed.deliberate.displayName == "Deliberate")
        #expect(ActionSpeed.balanced.displayName == "Balanced")
        #expect(ActionSpeed.fast.displayName == "Fast")
        #expect(ModelSpeed.default.displayName == "Default")
        #expect(ModelSpeed.fastest.displayName == "Fastest")
        #expect(ResponseStyle.cardsAndVoice.displayName == "Visual Cards + Voice")
        #expect(ResponseStyle.cardsOnly.displayName == "Visual Cards Only")
        #expect(confirmEN.tabPromptLabel == "Tab to send email now")
        #expect(AgentLifecycleState.speaking.defaultTaskLabel == "Speaking")
        #expect(AgentLifecycleState.yielded.defaultTaskLabel == "Paused — you have control")
    }

    @Test("ActionSpeed, ModelSpeed, ResponseStyle, Wave-2 preferences, and legacy nativeCU migration persist cleanly")
    func settingsAndPersistence() async {
        // ActionSpeed monotonic pacing progression
        #expect(ActionSpeed.deliberate.cursorGlideDuration > ActionSpeed.balanced.cursorGlideDuration)
        #expect(ActionSpeed.balanced.cursorGlideDuration > ActionSpeed.fast.cursorGlideDuration)
        #expect(ActionSpeed.deliberate.typingChunkDelayMs > ActionSpeed.balanced.typingChunkDelayMs)
        #expect(ActionSpeed.balanced.typingChunkDelayMs > ActionSpeed.fast.typingChunkDelayMs)
        #expect(ActionSpeed.deliberate.postActionSettleNanoseconds > ActionSpeed.balanced.postActionSettleNanoseconds)
        #expect(ActionSpeed.balanced.postActionSettleNanoseconds > ActionSpeed.fast.postActionSettleNanoseconds)

        // ModelSpeed properties (no unsupported nativeCU!)
        #expect(ModelSpeed.allCases == [.default, .fastest])
        #expect(ModelSpeed.fastest.thinkingLevelWireValue == "MINIMAL")
        #expect(ModelSpeed.default.thinkingLevelWireValue == "LOW")
        #expect(ModelSpeed.fastest.supportsToolResponseScheduling == true)
        #expect(ModelSpeed.default.supportsToolResponseScheduling == false)

        // ResponseStyle properties
        #expect(ResponseStyle.cardsAndVoice.speaksAloud == true)
        #expect(ResponseStyle.cardsOnly.speaksAloud == false)

        let (orch, _, _, _, _, _, defaults) = makeHarness()
        orch.setActionSpeed(.fast)
        await orch.setModelSpeed(.default)
        await orch.setResponseStyle(.cardsOnly)
        await orch.setCustomInstructions("  Use Apple Mail for email.  ")
        orch.setStartInCompactVoiceMode(true)
        orch.setKeepFocusMode(.never)
        orch.setPointerStyle(.systemCursor)
        await orch.setVoiceInputMode(.pushToTalk)
        await orch.setProactiveVideo(true)
        orch.setIdleAutoPauseMinutes(10)

        #expect(orch.actionSpeed == .fast)
        #expect(orch.modelSpeed == .default)
        #expect(orch.responseStyle == .cardsOnly)
        #expect(orch.customInstructions == "Use Apple Mail for email.")
        #expect(orch.startInCompactVoiceMode == true)
        #expect(orch.keepFocusMode == .never)
        #expect(orch.pointerStyle == .systemCursor)
        #expect(orch.voiceInputMode == .pushToTalk)
        #expect(orch.proactiveVideo == true)
        #expect(orch.idleAutoPauseMinutes == 10)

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
        #expect(restored.keepFocusMode == .never)
        #expect(restored.pointerStyle == .systemCursor)
        #expect(restored.voiceInputMode == .pushToTalk)
        #expect(restored.proactiveVideo == true)
        #expect(restored.idleAutoPauseMinutes == 10)

        // Legacy "nativeCU" persisted raw value must migrate cleanly to `.default`
        defaults.set("nativeCU", forKey: "osd.modelSpeed")
        let migrated = OpenSkyDiveOrchestrator(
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
        #expect(migrated.modelSpeed == .default)
    }

    @Test("ResponseStyle.cardsOnly mutes speaker PCM and streams outputTranscript into a floating Skydive card with trailing dot")
    func responseStyleCardsOnlyStreamsFloatingCard() async {
        let (orch, audio, _, _, _, _, _) = makeHarness()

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
        let (orch, _, _, _, camera, _, _) = makeHarness()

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
        let (orch, _, _, _, _, _, _) = makeHarness()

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

    @Test("Tab key and finalized hands-free voice approve pending confirmation; interim transcripts NEVER approve; Esc / 'cancel' reject")
    func tabAndVoiceConfirmationApproval() async throws {
        let (orch, _, executor, humanControl, _, _, _) = makeHarness()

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

        // Case 2: Interim transcripts ("yes", "好像") MUST NOT approve; finalized "go ahead" approves!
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

        await orch.handleLiveEvent(.inputTranscript("yes", isInterim: true))
        await orch.handleLiveEvent(.inputTranscript("好像", isInterim: true))
        try await Task.sleep(nanoseconds: 40_000_000)
        #expect(orch.pendingConfirmation != nil, "Interim transcript must NEVER approve pending confirmation")
        #expect(executor.executedActions.filter { $0.0.canonicalName == "click" }.count == clicksBefore)

        await orch.handleLiveEvent(.inputTranscript("go ahead", isInterim: false))

        for _ in 0..<40 {
            let clicksNow = executor.executedActions.filter { $0.0.canonicalName == "click" }.count
            if orch.pendingConfirmation == nil && clicksNow == clicksBefore + 1 { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        #expect(orch.pendingConfirmation == nil)
        #expect(executor.executedActions.filter { $0.0.canonicalName == "click" }.count == clicksBefore + 1)

        // Case 3: Interim "好像不对" rejects immediately without executing click!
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

        await orch.handleLiveEvent(.inputTranscript("好像不对", isInterim: true))

        for _ in 0..<40 {
            if orch.pendingConfirmation == nil && orch.lifecycleState != .awaitingConfirmation { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        #expect(orch.pendingConfirmation == nil)
        #expect(executor.executedActions.filter { $0.0.canonicalName == "click" }.count == clicksBeforeReject)
    }

    @Test("Decoupled HUD fold vs voice toggle: toggleHUDFold keeps mic state; toggleVoiceConnection keeps HUD mode; resetMemory & disconnectSession clean up")
    func decoupledHUDFoldAndVoiceToggle() async {
        let (orch, audio, _, _, _, _, _) = makeHarness()
        #expect(orch.hudMode == .expandedBar)
        #expect(orch.isMicMuted == false)

        // Activate session via setupComplete so toggleVoiceConnection toggles mic cleanly
        await orch.handleLiveEvent(.setupComplete)
        #expect(orch.lifecycleState == .listening)

        // Folding HUD does NOT mute mic
        orch.toggleHUDFold()
        #expect(orch.hudMode == .compactOrb)
        #expect(orch.isMicMuted == false)

        // Toggling voice connection mutes mic WITHOUT unfolding or collapsing HUD
        await orch.toggleVoiceConnection()
        #expect(orch.isMicMuted == true)
        #expect(audio.isMuted == true)
        #expect(orch.hudMode == .compactOrb)

        // Unfolding HUD back to expandedBar does NOT change mic mute state
        orch.setHUDPresentationMode(.expandedBar)
        #expect(orch.hudMode == .expandedBar)
        #expect(orch.isMicMuted == true)

        // Unmuting via global voice hotkey preserves expandedBar
        await orch.handleHumanControlEvent(.toggleInputModeHotkey)
        #expect(orch.isMicMuted == false)
        #expect(audio.isMuted == false)
        #expect(orch.hudMode == .expandedBar)

        // Add transcript + overlay, then verify resetMemory clears them cleanly
        await orch.handleLiveEvent(.inputTranscript("hello", isInterim: false))
        #expect(!orch.transcriptHistory.isEmpty)
        await orch.resetMemory()
        #expect(orch.transcriptHistory.isEmpty)
        #expect(orch.telemetryHistory.isEmpty)
        #expect(!orch.overlayState.hasAnyOverlays)

        // disconnectSession returns cleanly to .idle
        await orch.disconnectSession()
        #expect(orch.lifecycleState == .idle)
        #expect(orch.sessionStartedAt == nil)
    }

    // MARK: - Full-Duplex Audio DSP, Jitter Buffer, Local Barge-In & Output-Only Fallback

    @Test("PCMChunkAccumulator coalesces arbitrary tap slices into fixed 50ms FIFO chunks; PlaybackJitterBuffer primes 50ms pre-roll; LocalBargeInDetector requires AEC + speaking")
    func audioDSPChunkingJitterAndLocalBargeIn() {
        // 1. PCMChunkAccumulator FIFO 1600-byte chunks (50ms @ 16kHz Int16 mono)
        var acc = PCMChunkAccumulator(chunkBytes: 1600)
        let sliceA = Data(repeating: 0x11, count: 1000)
        let sliceB = Data(repeating: 0x22, count: 1000)
        let sliceC = Data(repeating: 0x33, count: 1400)

        let out1 = acc.append(sliceA)
        #expect(out1.isEmpty)
        #expect(acc.bufferedByteCount == 1000)

        let out2 = acc.append(sliceB)
        #expect(out2.count == 1)
        #expect(out2[0].count == 1600)
        #expect(out2[0].prefix(1000) == sliceA)
        #expect(out2[0].suffix(600) == Data(repeating: 0x22, count: 600))
        #expect(acc.bufferedByteCount == 400)

        let out3 = acc.append(sliceC)
        #expect(out3.count == 1)
        #expect(out3[0].count == 1600)
        #expect(out3[0].prefix(400) == Data(repeating: 0x22, count: 400))
        #expect(out3[0].suffix(1200) == Data(repeating: 0x33, count: 1200))
        #expect(acc.bufferedByteCount == 200)

        let rem = acc.flushRemainder()
        #expect(rem?.count == 200)
        #expect(acc.bufferedByteCount == 0)

        // 2. PlaybackJitterBuffer stages 2400 bytes (50ms @ 24kHz Int16 mono) before playing
        var jitter = PlaybackJitterBuffer(preRollBytes: 2400)
        #expect(jitter.isPrimed == false)
        #expect(jitter.enqueue(Data(repeating: 0x01, count: 1200)) == nil)
        let primed = jitter.enqueue(Data(repeating: 0x02, count: 1400))
        #expect(primed?.count == 2600)
        #expect(jitter.isPrimed == true)
        // Subsequent chunks pass through immediately with zero extra latency
        let passthrough = jitter.enqueue(Data(repeating: 0x03, count: 600))
        #expect(passthrough?.count == 600)
        jitter.reset()
        #expect(jitter.isPrimed == false)

        // 3. LocalBargeInDetector fires ONLY when isAECActive && isModelSpeaking && !isMuted
        var barge = LocalBargeInDetector(sustainedThreshold: 0.13, burstThreshold: 0.28, requiredConsecutiveFrames: 2, cooldownSeconds: 0.65)
        // Without AEC: NEVER triggers (prevents speaker echo self-interruption!)
        #expect(barge.process(normalizedMicLevel: 0.50, isAECActive: false, isModelSpeaking: true, isMuted: false, uptime: 1.0) == false)
        // When muted or model not speaking: NEVER triggers
        #expect(barge.process(normalizedMicLevel: 0.50, isAECActive: true, isModelSpeaking: false, isMuted: false, uptime: 1.1) == false)
        #expect(barge.process(normalizedMicLevel: 0.50, isAECActive: true, isModelSpeaking: true, isMuted: true, uptime: 1.2) == false)
        // Sustained 2 frames with AEC + speaking triggers cleanly
        #expect(barge.process(normalizedMicLevel: 0.16, isAECActive: true, isModelSpeaking: true, isMuted: false, uptime: 2.0) == false)
        #expect(barge.process(normalizedMicLevel: 0.18, isAECActive: true, isModelSpeaking: true, isMuted: false, uptime: 2.05) == true)
        // Cooldown prevents double trigger immediately after
        #expect(barge.process(normalizedMicLevel: 0.45, isAECActive: true, isModelSpeaking: true, isMuted: false, uptime: 2.20) == false)
        // After cooldown expires, burst triggers in a single frame
        #expect(barge.process(normalizedMicLevel: 0.35, isAECActive: true, isModelSpeaking: true, isMuted: false, uptime: 3.00) == true)
    }

    @Test("AudioPCMProcessor downmixes 3-channel 48kHz MacBook Air mic without silent-channel dilution, anti-phase cancellation, or NaN poisoning, and converts cleanly to 16kHz Int16 PCM")
    func multiChannelDownmixAnd48kTo16kConversion() throws {
        let frameCount: AVAudioFrameCount = 1920 // 40ms @ 48kHz
        let layout3Ch = try #require(AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | 3))
        let fmt3Ch = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, interleaved: false, channelLayout: layout3Ch)
        let monoFmt = try #require(
            AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false)
        )
        let target16k = try #require(
            AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)
        )

        // 1. 3-channel MacBook Air layout where ONLY channel 0 carries voice and ch1/ch2 are silent:
        //    MUST preserve full unity amplitude (peak ~0.50, NOT diluted to 0.167!)
        let singleActiveBuf = try #require(AVAudioPCMBuffer(pcmFormat: fmt3Ch, frameCapacity: frameCount))
        singleActiveBuf.frameLength = frameCount
        let ch0 = try #require(singleActiveBuf.floatChannelData?[0])
        let ch1 = try #require(singleActiveBuf.floatChannelData?[1])
        let ch2 = try #require(singleActiveBuf.floatChannelData?[2])
        for i in 0..<Int(frameCount) {
            ch0[i] = 0.5 * sin(2.0 * Float.pi * 440.0 * Float(i) / 48_000.0)
            ch1[i] = 0
            ch2[i] = 0
        }

        let monoOut = try #require(AVAudioPCMBuffer(pcmFormat: monoFmt, frameCapacity: frameCount))
        let res1 = try #require(AudioPCMProcessor.downmixToMono(from: singleActiveBuf, into: monoOut))
        #expect(res1.activeChannelCount == 1)
        #expect(res1.peak > 0.48 && res1.peak <= 0.51)
        #expect(res1.rms > 0.33 && res1.rms < 0.37)

        // Stream 10 consecutive 40ms 48kHz buffers through AVAudioConverter -> PCMChunkAccumulator (50ms = 1600B)
        let converter = try #require(AVAudioConverter(from: monoFmt, to: target16k))
        converter.primeMethod = .none
        var acc = PCMChunkAccumulator(chunkBytes: OpenSkyDiveConstants.inputAudioChunkBytes)
        var emittedChunks: [Data] = []
        for _ in 0..<10 {
            let conv = AudioPCMProcessor.convertMonoFloatToPCM16k(
                monoBuffer: monoOut,
                converter: converter,
                targetFormat: target16k
            )
            #expect(conv.error == nil)
            #expect(!conv.data.isEmpty)
            emittedChunks.append(contentsOf: acc.append(conv.data))
        }
        // 10 * 40ms = 400ms => ~7-8 fixed 50ms chunks (1,600 bytes each), all carrying non-zero Int16 audio!
        #expect(emittedChunks.count >= 7)
        for chunk in emittedChunks {
            #expect(chunk.count == 1600)
            let maxSample: Int16 = chunk.withUnsafeBytes { raw in
                raw.bindMemory(to: Int16.self).reduce(Int16(0)) { accMax, s in
                    let mag: Int16 = (s == Int16.min) ? Int16.max : abs(s)
                    return max(accMax, mag)
                }
            }
            #expect(maxSample > 8_000, "Converted 16kHz Int16 PCM chunk lost amplitude: maxSample=\(maxSample)")
        }

        // 2. Anti-phase channels (ch0 = +sin, ch1 = -sin, ch2 = 0): MUST NOT cancel out to silence!
        let antiPhaseBuf = try #require(AVAudioPCMBuffer(pcmFormat: fmt3Ch, frameCapacity: frameCount))
        antiPhaseBuf.frameLength = frameCount
        let ap0 = try #require(antiPhaseBuf.floatChannelData?[0])
        let ap1 = try #require(antiPhaseBuf.floatChannelData?[1])
        let ap2 = try #require(antiPhaseBuf.floatChannelData?[2])
        for i in 0..<Int(frameCount) {
            let s = 0.5 * sin(2.0 * Float.pi * 440.0 * Float(i) / 48_000.0)
            ap0[i] = s
            ap1[i] = -s
            ap2[i] = 0
        }
        let resAnti = try #require(AudioPCMProcessor.downmixToMono(from: antiPhaseBuf, into: monoOut))
        #expect(resAnti.activeChannelCount == 2)
        #expect(resAnti.peak > 0.45, "Anti-phase beamforming channels canceled out (peak=\(resAnti.peak))")

        // 3. NaN / Inf sanitization: corrupted samples MUST NEVER poison RMS or output buffer
        let dirtyBuf = try #require(AVAudioPCMBuffer(pcmFormat: fmt3Ch, frameCapacity: frameCount))
        dirtyBuf.frameLength = frameCount
        let d0 = try #require(dirtyBuf.floatChannelData?[0])
        let d1 = try #require(dirtyBuf.floatChannelData?[1])
        let d2 = try #require(dirtyBuf.floatChannelData?[2])
        for i in 0..<Int(frameCount) {
            d0[i] = (i % 50 == 0) ? Float.nan : ((i % 75 == 0) ? Float.infinity : 0.25)
            d1[i] = 0
            d2[i] = 0
        }
        let resDirty = try #require(AudioPCMProcessor.downmixToMono(from: dirtyBuf, into: monoOut))
        #expect(resDirty.rms.isFinite && resDirty.rms > 0.20)
        #expect(resDirty.peak.isFinite && resDirty.peak <= 0.26)
    }

    @Test("CaptureHealthWatchdog detects dead VPIO digital-zero streams in 2.5s, ignores mute, tolerates room noise floor, and recovers cleanly")
    func captureHealthWatchdogLifecycle() {
        var wd = CaptureHealthWatchdog(
            digitalSilencePeakThreshold: 1e-6,
            vpioStartupTimeoutSeconds: 2.5,
            vpioMidStreamSilenceSeconds: 6.0,
            noSignalWarningSeconds: 4.0
        )

        // 1. VPIO delivering 100% digital zeros (-120 dB, e.g. broken Bluetooth HFP AUVPAggregate) triggers fallback at 2.5s
        wd.beginMonitoring(at: 10.0, isAECActive: true)
        #expect(wd.recordBuffer(peak: 0, isMuted: false, uptime: 11.0) == .none)
        #expect(wd.recordBuffer(peak: 0, isMuted: false, uptime: 12.4) == .none)
        #expect(wd.recordBuffer(peak: 0, isMuted: false, uptime: 12.6) == .fallbackToNonVPIO)
        // Never double-triggers
        #expect(wd.recordBuffer(peak: 0, isMuted: false, uptime: 15.0) == .none)

        // 2. VPIO with ZERO tap callbacks at all triggers fallback via poll() at 2.5s
        wd.beginMonitoring(at: 20.0, isAECActive: true)
        #expect(wd.poll(isMuted: false, uptime: 21.5) == .none)
        #expect(wd.poll(isMuted: false, uptime: 22.6) == .fallbackToNonVPIO)

        // 3. Muted session NEVER triggers false fallback, and unmuting resets the deadline
        wd.beginMonitoring(at: 30.0, isAECActive: true)
        #expect(wd.poll(isMuted: true, uptime: 40.0) == .none)
        wd.resetForUnmute(at: 40.0)
        #expect(wd.poll(isMuted: false, uptime: 41.5) == .none)
        #expect(wd.poll(isMuted: false, uptime: 42.6) == .fallbackToNonVPIO)

        // 4. Healthy physical mic noise floor (-66 dB -> peak ~0.0005) stays healthy indefinitely
        wd.beginMonitoring(at: 50.0, isAECActive: true)
        #expect(wd.recordBuffer(peak: 0.0005, isMuted: false, uptime: 50.1) == .none)
        #expect(wd.hasReceivedLiveSignal == true)
        #expect(wd.recordBuffer(peak: 0.0004, isMuted: false, uptime: 60.0) == .none)

        // 5. Non-VPIO continuous digital silence warns user at 4.0s and clears when signal recovers
        wd.beginMonitoring(at: 70.0, isAECActive: false)
        #expect(wd.recordBuffer(peak: 0, isMuted: false, uptime: 73.5) == .none)
        #expect(wd.recordBuffer(peak: 0, isMuted: false, uptime: 74.1) == .warnNoMicSignal)
        #expect(wd.recordBuffer(peak: 0, isMuted: false, uptime: 76.0) == .none)
        #expect(wd.recordBuffer(peak: 0.08, isMuted: false, uptime: 76.5) == .recoveredSignal)
        #expect(wd.hasWarnedNoSignal == false)
    }

    @Test("Output-only audio fallback keeps 24kHz speaker playback working and surfaces actionable non-fatal Mic notice")
    func outputOnlyAudioFallbackKeepsSpeakerAlive() async {
        let outputOnlyStatus = AudioDuplexStartStatus(
            isCaptureActive: false,
            isPlaybackActive: true,
            isAECActive: false,
            isOutputOnly: true,
            warningMessage: "Microphone permission denied — speaker playback remains active."
        )
        let (orch, audio, _, _, _, _, _) = makeHarness(audioStartStatus: outputOnlyStatus)

        await orch.handleLiveEvent(.setupComplete)

        #expect(orch.lifecycleState == .listening)
        #expect(orch.isOutputOnlyAudio == true)
        #expect(orch.isAECActive == false)
        #expect(orch.nonFatalNotice?.contains("Microphone") == true)
        #expect(orch.nonFatalNoticeAction == .openMicSettings)

        // Speaker PCM STILL plays normally in output-only mode!
        await orch.handleLiveEvent(.audioPCM24k(Data(repeating: 0x42, count: 960)))
        #expect(audio.enqueuedOutputBytes == 960)

        // Playback state callback transitions lifecycle cleanly to .speaking and back
        audio.simulatePlaybackState(true)
        try? await Task.sleep(nanoseconds: 30_000_000)
        #expect(orch.isModelSpeaking == true)
        #expect(orch.lifecycleState == .speaking)

        audio.simulatePlaybackState(false)
        try? await Task.sleep(nanoseconds: 30_000_000)
        #expect(orch.isModelSpeaking == false)
        #expect(orch.lifecycleState == .listening)

        // Disconnecting session MUST clear stale `isOutputOnlyAudio` so subsequent Visual Demo shows Stop cleanly!
        await orch.disconnectSession()
        #expect(orch.lifecycleState == .idle)
        #expect(orch.isOutputOnlyAudio == false)
    }

    @Test("Custom Voice Toggle shortcut persists across launches and shortcut recording toggles HumanControlService bypass")
    func voiceShortcutPersistenceAndRecordingBypass() async throws {
        let (orch, _, _, humanControl, _, _, defaults) = makeHarness()

        // Default voice shortcut matches HumanControlService default (`⌃⇧ D`)
        #expect(orch.activeVoiceHotkeyLabel == "⌃⇧ D")
        #expect(orch.isShortcutRecordingActive == false)

        // Entering shortcut recording pauses HumanControlService interception (`⌘D` bypass)
        await orch.setShortcutRecordingActive(true)
        #expect(orch.isShortcutRecordingActive == true)
        #expect(humanControl.isShortcutRecordingActive == true)

        // Save custom Voice Toggle shortcut (`⌥ V` -> kVK_ANSI_V = 9, optionKey = 2048)
        await orch.updateVoiceToggleShortcut(keyCode: 9, carbonModifiers: 2048)
        await orch.setShortcutRecordingActive(false)
        #expect(orch.isShortcutRecordingActive == false)
        #expect(humanControl.isShortcutRecordingActive == false)
        #expect(orch.activeVoiceHotkeyLabel == "⌥ V")

        // A freshly launched orchestrator reading the same UserDefaults hydrates & registers the custom shortcut on startup!
        let restoredHumanControl = MockHumanControlMonitor()
        let restored = OpenSkyDiveOrchestrator(
            services: ServiceBundle(
                screenCapture: MockScreenCaptureService(),
                audioDuplex: MockAudioDuplexService(),
                computerUse: MockComputerUseExecutor(),
                humanControl: restoredHumanControl,
                permissions: MockPermissionChecker(),
                cameraCapture: MockCameraCaptureService()
            ),
            keyStore: APIKeyStore(useKeychain: false, environment: [:]),
            userDefaults: defaults
        )
        #expect(restored.activeVoiceHotkeyLabel == "⌥ V")
        restored.startMonitoringControls()
        for _ in 0..<40 {
            if !restoredHumanControl.voiceShortcutsUpdated.isEmpty { break }
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        #expect(restoredHumanControl.voiceShortcutsUpdated.last?.0 == 9)
        #expect(restoredHumanControl.voiceShortcutsUpdated.last?.1 == 2048)

        // Reset restores default `⌃⇧ D`
        await restored.resetVoiceToggleShortcut()
        #expect(restored.activeVoiceHotkeyLabel == "⌃⇧ D")
    }

    // MARK: - Double-Confirmation Deduplication & Per-callID Cancellation Safety

    @Test("Approving request_confirmation grants a 10s token so the immediate follow-up sensitive click does NOT double-prompt")
    func doubleConfirmationDeduplicationInOrchestrator() async throws {
        let (orch, _, executor, _, _, _, _) = makeHarness()

        // 1. Model calls request_confirmation before clicking Send
        await orch.handleLiveEvent(.toolCalls([
            GeminiFunctionCall(id: "req_1", name: "request_confirmation", args: [
                "action_summary": .string("Send email"),
                "reason": .string("External email"),
                "x": .int(720), "y": .int(680)
            ])
        ]))

        for _ in 0..<40 {
            if orch.pendingConfirmation?.callID == "req_1" { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        #expect(orch.pendingConfirmation?.callID == "req_1")

        // User approves once via Tab
        await orch.handleHumanControlEvent(.approveConfirmationTab)
        for _ in 0..<40 {
            if orch.pendingConfirmation == nil { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        #expect(orch.pendingConfirmation == nil)

        // 2. Model immediately follows up with the actual click on Send -> MUST execute without a second confirmation!
        await orch.handleLiveEvent(.toolCalls([
            GeminiFunctionCall(id: "click_send_1", name: "click", args: [
                "x": .int(724), "y": .int(682),
                "intent": .string("Send email")
            ])
        ]))

        for _ in 0..<40 {
            if executor.executedActions.contains(where: { $0.0.canonicalName == "click" }) { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        #expect(orch.pendingConfirmation == nil, "Follow-up click after approved request_confirmation must NOT prompt a second time")
        #expect(executor.executedActions.contains(where: { $0.0.canonicalName == "click" }))
    }

    @Test("Per-callID concurrent NON_BLOCKING toolCallCancellation cancels only matching IDs without leaking confirmation continuations")
    func perCallIDCancellationWithoutLeakingContinuations() async throws {
        let (orch, _, _, humanControl, _, _, _) = makeHarness()

        // Launch a blocking confirmation call AND an overlay card concurrently under distinct call IDs
        await orch.handleLiveEvent(.toolCalls([
            GeminiFunctionCall(id: "confirm_A", name: "request_confirmation", args: [
                "action_summary": .string("Delete all drafts"),
                "reason": .string("Destructive"),
                "x": .int(250), "y": .int(750)
            ]),
            GeminiFunctionCall(id: "card_B", name: "overlay_text_card", args: [
                "id": .string("concurrent_card"),
                "text": .string("Card B survives cancellation of A"),
                "x": .int(400), "y": .int(300),
                "intent": .string("Show note")
            ])
        ]))

        for _ in 0..<40 {
            if orch.pendingConfirmation?.callID == "confirm_A" && !orch.overlayState.textCards.isEmpty { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        #expect(orch.pendingConfirmation?.callID == "confirm_A")
        #expect(orch.overlayState.textCards.count == 1)
        #expect(humanControl.isAwaitingConfirmation == true)

        // Cancel ONLY confirm_A via toolCallCancellation -> continuation resolves cleanly without leaking or hanging!
        await orch.handleLiveEvent(.toolCallCancellation(["confirm_A"]))

        for _ in 0..<40 {
            if orch.pendingConfirmation == nil && humanControl.isAwaitingConfirmation == false { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        #expect(orch.pendingConfirmation == nil)
        #expect(humanControl.isAwaitingConfirmation == false)
        #expect(orch.overlayState.textCards.count == 1, "Unrelated concurrent tool card_B must remain intact")
    }

    // MARK: - Perceptual Pixel-Diff Frame Gating & Native macOS Fast-Path Tools

    @Test("PerceptualFrameDiffGate deduplicates static screens, emits meaningful diffs, honors force burst, and scaledCaptureDimensions preserves ultrawide readability")
    func perceptualFrameDiffGatingAndUltrawideScaling() {
        var gate = PerceptualFrameDiffGate(diffThreshold: 0.018, minEmitIntervalSeconds: 0.65)
        let frameA = Array(repeating: UInt8(100), count: 576)
        let frameSame = Array(repeating: UInt8(100), count: 576)
        var frameTinyNoise = frameA
        frameTinyNoise[0] = 104 // ~0.002% diff -> ignored
        var frameBigChange = frameA
        for i in 0..<120 { frameBigChange[i] = 240 } // >11% diff -> emitted

        // First frame always emits
        let r1 = gate.evaluate(thumbnail: frameA, uptime: 1.0)
        #expect(r1.shouldEmit == true)

        // Identical frame after interval is dropped
        let r2 = gate.evaluate(thumbnail: frameSame, uptime: 2.0)
        #expect(r2.shouldEmit == false)
        #expect(r2.diffScore == 0.0)

        // Tiny sub-threshold noise is dropped
        let r3 = gate.evaluate(thumbnail: frameTinyNoise, uptime: 3.0)
        #expect(r3.shouldEmit == false)
        #expect(r3.diffScore < 0.018)

        // Meaningful change within min interval is rate-limited
        let r4 = gate.evaluate(thumbnail: frameBigChange, uptime: 1.2)
        #expect(r4.shouldEmit == false)

        // Meaningful change past min interval is emitted
        let r5 = gate.evaluate(thumbnail: frameBigChange, uptime: 3.5)
        #expect(r5.shouldEmit == true)
        #expect(r5.diffScore >= 0.018)

        // Force burst ALWAYS emits even on identical frame inside interval
        let r6 = gate.evaluate(thumbnail: frameBigChange, uptime: 3.6, force: true)
        #expect(r6.shouldEmit == true)

        // Ultrawide scaling (3440x1440, aspect ~2.39) allows up to 1.35x width for legible UI text
        let ultrawide = ScreenCaptureService.scaledCaptureDimensions(srcWidth: 3440, srcHeight: 1440, maxDimension: 1280)
        #expect(ultrawide.width > 1280)
        #expect(ultrawide.width <= 1728)
        #expect(ultrawide.height >= 700)
    }

    @Test("Native macOS fast-path tools dispatch via DesktopContextProviding and Accessibility failure surfaces actionable notice")
    func nativeMacToolsAndAccessibilityNotice() async throws {
        let (orch, _, executor, _, _, desktopContext, _) = makeHarness()

        await orch.handleLiveEvent(.toolCalls([
            GeminiFunctionCall(id: "mac_1", name: "get_active_window_context", args: ["intent": .string("Read active app")]),
            GeminiFunctionCall(id: "mac_2", name: "clipboard_set", args: ["text": .string("Updated clipboard"), "intent": .string("Write clipboard")]),
            GeminiFunctionCall(id: "mac_3", name: "open_application", args: ["name": .string("Notes"), "intent": .string("Open Notes")])
        ]))

        for _ in 0..<40 {
            if desktopContext.openedApps.contains("Notes") && desktopContext.clipboardValue == "Updated clipboard" && orch.latestWindowContext?.appName == "Safari" {
                break
            }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        #expect(orch.latestWindowContext?.appName == "Safari")
        #expect(desktopContext.clipboardValue == "Updated clipboard")
        #expect(desktopContext.openedApps == ["Notes"])

        // When Accessibility is untrusted, ComputerUseExecutionError.accessibilityPermissionRequired surfaces actionable notice
        executor.setInjectedError(ComputerUseExecutionError.accessibilityPermissionRequired)
        await orch.handleLiveEvent(.toolCalls([
            GeminiFunctionCall(id: "act_untrusted", name: "click", args: [
                "x": .int(500), "y": .int(500), "intent": .string("Click Search")
            ])
        ]))

        for _ in 0..<40 {
            if orch.nonFatalNoticeAction == .openAccessibilitySettings { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        #expect(orch.nonFatalNoticeAction == .openAccessibilitySettings)
    }

    // MARK: - Unified Adaptive Card Glass & Anti-Overlap Card Placement

    @Test("Unrequested dark bg_color normalizes to system-adaptive neutral glass; explicit user dark request and vivid colors are honored")
    func overlayCardAdaptiveGlassAndExplicitColorSteering() async throws {
        let (orch, _, _, _, _, _, _) = makeHarness()

        // 1. User issues an ordinary non-color command; Gemini improvises dark charcoal `#1A1B1E` + white ink.
        //    MUST normalize to system-adaptive neutral glass (`#FFFFFF`, `#111318`, usesSystemAdaptiveGlass == true).
        await orch.handleLiveEvent(.inputTranscript("帮我在 GitHub 搜索 OpenSkyDive", isInterim: false))
        await orch.handleLiveEvent(.toolCalls([
            GeminiFunctionCall(id: "c_dark_unreq_1", name: "overlay_text_card", args: [
                "id": .string("reply_1"),
                "text": .string("已为您在 GitHub 搜索框中输入并搜索 OpenSkyDive。"),
                "x": .int(500), "y": .int(210),
                "bg_color": .string("#1A1B1E"),
                "text_color": .string("#FFFFFF"),
                "intent": .string("显示搜索结果")
            ])
        ]))

        for _ in 0..<40 {
            if orch.overlayState.textCards.first?.key == "reply_1" { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        let card1 = try #require(orch.overlayState.textCards.first)
        #expect(card1.backgroundColorHex == "#FFFFFF")
        #expect(card1.textColorHex == "#111318")
        #expect(card1.usesSystemAdaptiveGlass == true)

        // Updating with another unrequested dark gray (`#202124`) stays system-adaptive neutral glass.
        await orch.handleLiveEvent(.toolCalls([
            GeminiFunctionCall(id: "c_dark_unreq_2", name: "overlay_text_card", args: [
                "id": .string("reply_1"),
                "text": .string("搜索完成。"),
                "bg_color": .string("#202124"),
                "intent": .string("更新搜索结果")
            ])
        ]))

        for _ in 0..<40 {
            if orch.overlayState.textCards.first?.text == "搜索完成。" { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        let card2 = try #require(orch.overlayState.textCards.first)
        #expect(card2.backgroundColorHex == "#FFFFFF")
        #expect(card2.textColorHex == "#111318")
        #expect(card2.usesSystemAdaptiveGlass == true)

        // 2. Explicit Chinese user request ("把卡片改成黑色") -> MUST honor dark card color & white ink!
        await orch.handleLiveEvent(.inputTranscript("把卡片改成黑色", isInterim: false))
        await orch.handleLiveEvent(.outputTranscript("好的，已将卡片改为黑色。"))
        await orch.handleLiveEvent(.toolCalls([
            GeminiFunctionCall(id: "c_dark_zh", name: "overlay_text_card", args: [
                "id": .string("reply_1"),
                "bg_color": .string("#1A1B1E"),
                "intent": .string("卡片改为黑色")
            ])
        ]))

        for _ in 0..<40 {
            if orch.overlayState.textCards.first?.backgroundColorHex == "#1A1B1E" { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        let darkCardZH = try #require(orch.overlayState.textCards.first)
        #expect(darkCardZH.backgroundColorHex == "#1A1B1E")
        #expect(darkCardZH.textColorHex == "#FFFFFF")
        #expect(darkCardZH.usesSystemAdaptiveGlass == false)

        // 3. Explicit English user request ("make it dark") on a fresh card -> MUST honor dark color!
        await orch.handleLiveEvent(.inputTranscript("make it dark", isInterim: false))
        await orch.handleLiveEvent(.toolCalls([
            GeminiFunctionCall(id: "c_dark_en", name: "overlay_text_card", args: [
                "id": .string("reply_en_dark"),
                "text": .string("Dark card as requested."),
                "x": .int(500), "y": .int(210),
                "bg_color": .string("#202124"),
                "intent": .string("Make card dark")
            ])
        ]))

        for _ in 0..<40 {
            if orch.overlayState.textCards.first?.key == "reply_en_dark" { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        let darkCardEN = try #require(orch.overlayState.textCards.first)
        #expect(darkCardEN.backgroundColorHex == "#202124")
        #expect(darkCardEN.textColorHex == "#FFFFFF")
        #expect(darkCardEN.usesSystemAdaptiveGlass == false)

        // 4. Subsequent unrelated user turn does NOT carry over dark intent; vivid colors STILL apply immediately.
        await orch.handleLiveEvent(.inputTranscript("Open Notes", isInterim: false))
        await orch.handleLiveEvent(.toolCalls([
            GeminiFunctionCall(id: "c_green_name", name: "overlay_text_card", args: [
                "id": .string("reply_en_dark"),
                "bg_color": .string("green"),
                "intent": .string("Style card green")
            ])
        ]))

        for _ in 0..<40 {
            if orch.overlayState.textCards.first?.backgroundColorHex == "#34C759" { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        let greenCard = try #require(orch.overlayState.textCards.first)
        #expect(greenCard.backgroundColorHex == "#34C759")
        #expect(greenCard.textColorHex == "#111318")
        #expect(greenCard.usesSystemAdaptiveGlass == false)

        await orch.handleLiveEvent(.toolCalls([
            GeminiFunctionCall(id: "c_green_hex", name: "overlay_text_card", args: [
                "id": .string("reply_en_dark"),
                "bg_color": .string("#16A34A"),
                "intent": .string("Style emerald green")
            ])
        ]))

        for _ in 0..<40 {
            if orch.overlayState.textCards.first?.backgroundColorHex == "#16A34A" { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        let emeraldCard = try #require(orch.overlayState.textCards.first)
        #expect(emeraldCard.backgroundColorHex == "#16A34A")
        #expect(emeraldCard.usesSystemAdaptiveGlass == false)
    }

    @Test("Overlapping overlay_text_card calls with different IDs replace cleanly while distinct side-by-side cards coexist")
    func overlayTextCardAntiOverlapReplacementAndSideBySide() async throws {
        let (orch, _, _, _, _, _, _) = makeHarness()

        // 1. Two cards with DIFFERENT IDs near the same region (top-center) MUST replace cleanly (`count == 1`)!
        await orch.handleLiveEvent(.toolCalls([
            GeminiFunctionCall(id: "ov_1", name: "overlay_text_card", args: [
                "id": .string("status_old"),
                "text": .string("正在打开 GitHub…"),
                "x": .int(500), "y": .int(200),
                "intent": .string("显示进度")
            ])
        ]))
        for _ in 0..<40 {
            if orch.overlayState.textCards.first?.key == "status_old" { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        #expect(orch.overlayState.textCards.count == 1)

        await orch.handleLiveEvent(.toolCalls([
            GeminiFunctionCall(id: "ov_2", name: "overlay_text_card", args: [
                "id": .string("status_new"),
                "text": .string("已为您搜索 OpenSkyDive。"),
                "x": .int(460), "y": .int(230),
                "bg_color": .string("#1A1B1E"),
                "intent": .string("显示结果")
            ])
        ]))
        for _ in 0..<40 {
            if orch.overlayState.textCards.contains(where: { $0.key == "status_new" }) { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        #expect(orch.overlayState.textCards.count == 1)
        #expect(orch.overlayState.textCards[0].key == "status_new")
        #expect(orch.overlayState.textCards[0].usesSystemAdaptiveGlass == true)

        // Even two different top-center reply zone cards with wider horizontal delta (`x=340` vs `x=640`, `y < 320`) replace cleanly.
        await orch.handleLiveEvent(.toolCalls([
            GeminiFunctionCall(id: "ov_3", name: "overlay_text_card", args: [
                "id": .string("status_top_rightish"),
                "text": .string("已更新结果。"),
                "x": .int(640), "y": .int(180),
                "intent": .string("更新回复")
            ])
        ]))
        for _ in 0..<40 {
            if orch.overlayState.textCards.contains(where: { $0.key == "status_top_rightish" }) { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        #expect(orch.overlayState.textCards.count == 1)
        #expect(orch.overlayState.textCards[0].key == "status_top_rightish")

        // 2. Clear and place two intentionally distinct side-by-side cards (`x: 200` and `x: 780`) -> BOTH stay visible!
        orch.clearAllOverlays()
        await orch.handleLiveEvent(.toolCalls([
            GeminiFunctionCall(id: "side_1", name: "overlay_text_card", args: [
                "id": .string("left_mail_card"),
                "text": .string("Left side card"),
                "x": .int(200), "y": .int(320),
                "intent": .string("Show left card")
            ]),
            GeminiFunctionCall(id: "side_2", name: "overlay_text_card", args: [
                "id": .string("right_notes_card"),
                "text": .string("Right side card"),
                "x": .int(780), "y": .int(320),
                "intent": .string("Show right card")
            ])
        ]))
        for _ in 0..<40 {
            if orch.overlayState.textCards.count == 2 { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        #expect(orch.overlayState.textCards.count == 2)
        let keys = Set(orch.overlayState.textCards.map(\.key))
        #expect(keys == ["left_mail_card", "right_notes_card"])
    }
}
