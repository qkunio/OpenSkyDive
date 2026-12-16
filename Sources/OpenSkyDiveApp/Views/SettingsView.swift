import AppKit
import Carbon.HIToolbox
import OpenSkyDiveCore
import SwiftUI

/// Resizable native macOS Settings View aligned with OpenAI Skydive (`Settings → Integrations → Skydive`).
/// Single-column grouped glass/card containers (`16pt` continuous), `1px` hairline dividers, and right-aligned
/// compact `10pt` pill controls & dropdowns, auto-localized via `L10n` (Simplified Chinese / English).
public struct SettingsView: View {
    @Bindable public var orchestrator: OpenSkyDiveOrchestrator
    public let onOpenOnboarding: () -> Void
    public let onRunVisualDemo: () -> Void

    @AppStorage("osd.voiceShortcutLabel") private var customVoiceShortcutLabel: String = ""
    @AppStorage("osd.voiceShortcutKeyCode") private var customVoiceShortcutKeyCode: Int = -1
    @AppStorage("osd.voiceShortcutModifiers") private var customVoiceShortcutModifiers: Int = -1

    @State private var recorder = ShortcutRecorderCoordinator()
    @State private var shortcutHintMessage: String?
    @State private var shortcutHintTarget: ShortcutRecorderTarget?

    @State private var showInstructionsSheet: Bool = false
    @State private var instructionsDraft: String = ""
    @State private var instructionsSavedFlash: Bool = false

    @State private var isRefreshingDevices: Bool = false

    @State private var apiKeyDraft: String = ""
    @State private var revealAPIKey: Bool = false
    @State private var connectionTestStatus: String?
    @State private var connectionTestSucceeded: Bool?
    @State private var isTestingConnection: Bool = false

    @State private var showResetMemoryAlert: Bool = false
    @State private var memoryResetFlash: Bool = false

    public init(
        orchestrator: OpenSkyDiveOrchestrator,
        onOpenOnboarding: @escaping () -> Void = {},
        onRunVisualDemo: @escaping () -> Void = {}
    ) {
        self.orchestrator = orchestrator
        self.onOpenOnboarding = onOpenOnboarding
        self.onRunVisualDemo = onRunVisualDemo
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerBanner
                skydiveCoreSection
                fullDuplexAudioVisionSection
                safetyAndBehaviorSection
                geminiAPIDiagnosticsSection
                memoryAndPermissionsSection
            }
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 22)
            .padding(.top, 16)
            .padding(.bottom, 26)
        }
        .frame(minWidth: 500, idealWidth: 540, maxWidth: .infinity, minHeight: 560, idealHeight: 680, maxHeight: .infinity)
        .background(DesignTokens.Colors.bgPage)
        .onAppear {
            instructionsDraft = orchestrator.customInstructions
            orchestrator.refreshPermissions()
            Task {
                await orchestrator.refreshAudioInputDevices()
                if customVoiceShortcutKeyCode >= 0 && customVoiceShortcutModifiers >= 0 {
                    await orchestrator.updateVoiceToggleShortcut(
                        keyCode: UInt32(customVoiceShortcutKeyCode),
                        carbonModifiers: UInt32(customVoiceShortcutModifiers)
                    )
                }
            }
        }
        .onDisappear {
            recorder.stop()
        }
        .sheet(isPresented: $showInstructionsSheet) {
            CustomInstructionsEditorSheet(
                draft: $instructionsDraft,
                currentSaved: orchestrator.customInstructions,
                onSave: { newText in
                    Task {
                        await orchestrator.setCustomInstructions(newText)
                        instructionsDraft = orchestrator.customInstructions
                        showInstructionsSheet = false
                        instructionsSavedFlash = true
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        instructionsSavedFlash = false
                    }
                },
                onCancel: {
                    instructionsDraft = orchestrator.customInstructions
                    showInstructionsSheet = false
                }
            )
        }
        .alert(
            L10n.t("重置 OpenSkyDive 记忆？", "Reset OpenSkyDive's memory?"),
            isPresented: $showResetMemoryAlert
        ) {
            Button(L10n.t("取消", "Cancel"), role: .cancel) {}
            Button(L10n.t("重置记忆", "Reset Memory"), role: .destructive) {
                Task {
                    await orchestrator.resetMemory()
                    memoryResetFlash = true
                    try? await Task.sleep(nanoseconds: 1_800_000_000)
                    memoryResetFlash = false
                }
            }
        } message: {
            Text(
                L10n.t(
                    "将永久清除：对话记录（\(orchestrator.transcriptHistory.count) 条）、操作遥测日志（\(orchestrator.telemetryHistory.count) 条）、当前屏幕标注以及会话续连句柄。\n\n将完整保留：Gemini API 密钥、自定义指令、快捷键以及所有偏好设置。",
                    "This permanently clears conversation transcripts (\(orchestrator.transcriptHistory.count)), action telemetry logs (\(orchestrator.telemetryHistory.count)), active screen overlays, and your session resumption handle.\n\nPreserved: Gemini API key, Custom instructions, shortcuts, and all preferences."
                )
            )
        }
    }

    // MARK: - Compact Brand & Live Session Header

    private var headerBanner: some View {
        HStack(spacing: 12) {
            SkydiveOrbView(
                state: headerOrbState,
                size: 34,
                audioLevel: Double(orchestrator.inputAudioLevel),
                outputAudioLevel: orchestrator.outputAudioLevel,
                bargeInToken: orchestrator.bargeInEventCount
            )

            VStack(alignment: .leading, spacing: 2) {
                Text("OpenSkyDive")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                Text(L10n.t("Gemini 4 Live 原生 macOS 桌面协作者", "Gemini 4 Live native macOS desktop companion"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }

            Spacer(minLength: 8)

            sessionStatusBadge
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 2)
    }

    private var headerOrbState: SkydiveOrbState {
        switch orchestrator.lifecycleState {
        case .idle: return .idle
        case .connecting: return .connecting
        case .listening: return orchestrator.isMicMuted ? .muted : .listening
        case .speaking: return .speaking
        case .thinking, .acting, .guiding: return .working
        case .awaitingConfirmation: return .confirming
        case .yielded: return .yielded
        case .aborted: return .paused
        case .error: return .error
        }
    }

    @ViewBuilder
    private var sessionStatusBadge: some View {
        if orchestrator.lifecycleState.isSessionActive, let startedAt = orchestrator.sessionStartedAt {
            TimelineView(.periodic(from: startedAt, by: 1.0)) { context in
                let elapsed = max(0, Int(context.date.timeIntervalSince(startedAt)))
                let mins = elapsed / 60
                let secs = elapsed % 60
                HStack(spacing: 6) {
                    VisionLiveIndicatorDot(isActive: orchestrator.isScreenStreaming, size: 5.5)
                    Text(String(format: "%02d:%02d", mins, secs))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                    Text("·")
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                    Text(orchestrator.lifecycleState.defaultTaskLabel)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule(style: .continuous)
                        .fill(DesignTokens.Colors.bgSurface)
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1)
                )
            }
        } else {
            HStack(spacing: 5) {
                Circle()
                    .fill(orchestrator.permissions.isReadyToStart ? DesignTokens.Colors.stateReady : DesignTokens.Colors.stateWarn)
                    .frame(width: 6, height: 6)
                Text(
                    orchestrator.permissions.isReadyToStart
                        ? L10n.t("就绪", "Ready")
                        : L10n.t("需要设置", "Setup needed")
                )
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(orchestrator.permissions.isReadyToStart ? DesignTokens.Colors.stateReady : DesignTokens.Colors.stateWarn)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background(
                Capsule(style: .continuous)
                    .fill((orchestrator.permissions.isReadyToStart ? DesignTokens.Colors.stateReady : DesignTokens.Colors.stateWarn).opacity(0.12))
            )
        }
    }

    // MARK: - 1. Skydive Core Controls Section

    private var skydiveCoreSection: some View {
        settingsSection(title: L10n.t("Skydive 核心控制", "Skydive")) {
            // 1.1 Open OpenSkyDive (Interactive Global Shortcut Recorder)
            VStack(alignment: .leading, spacing: 6) {
                settingsRow(
                    title: L10n.t("打开 OpenSkyDive", "Open OpenSkyDive"),
                    subtitle: globalHotkeySubtitle
                ) {
                    HStack(spacing: 6) {
                        ShortcutRecorderPill(
                            label: orchestrator.activeGlobalHotkeyLabel,
                            isRecording: recorder.activeTarget == .globalToggle
                        ) {
                            toggleShortcutRecording(for: .globalToggle)
                        }

                        if orchestrator.activeGlobalHotkeyLabel != "⌃ Space" {
                            resetIconButton(help: L10n.t("恢复默认快捷键（⌃ Space）", "Reset to default (⌃ Space)")) {
                                recorder.stop()
                                shortcutHintMessage = nil
                                shortcutHintTarget = nil
                                Task {
                                    await orchestrator.updateGlobalToggleShortcut(
                                        keyCode: UInt32(kVK_Space),
                                        carbonModifiers: UInt32(controlKey)
                                    )
                                }
                            }
                        }
                    }
                }

                if let hint = shortcutHintMessage, shortcutHintTarget == .globalToggle, !hint.isEmpty {
                    Text(hint)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(DesignTokens.Colors.stateWarn)
                }
            }

            rowDivider

            // 1.2 Toggle Voice Shortcut (Interactive Recorder + ⌘D)
            VStack(alignment: .leading, spacing: 6) {
                settingsRow(
                    title: L10n.t("语音开关快捷键", "Toggle voice"),
                    subtitle: L10n.t(
                        "随时切换语音聆听与静音（悬浮栏聚焦时亦支持 ⌘ D）。",
                        "Switch voice listening on or off (⌘ D also works while focused)."
                    )
                ) {
                    HStack(spacing: 6) {
                        ShortcutRecorderPill(
                            label: displayedVoiceShortcutLabel,
                            isRecording: recorder.activeTarget == .voiceToggle
                        ) {
                            toggleShortcutRecording(for: .voiceToggle)
                        }

                        if !customVoiceShortcutLabel.isEmpty {
                            resetIconButton(help: L10n.t("恢复默认语音快捷键", "Reset voice shortcut to default")) {
                                recorder.stop()
                                shortcutHintMessage = nil
                                shortcutHintTarget = nil
                                customVoiceShortcutLabel = ""
                                customVoiceShortcutKeyCode = -1
                                customVoiceShortcutModifiers = -1
                                Task {
                                    await orchestrator.updateVoiceToggleShortcut(
                                        keyCode: UInt32(kVK_ANSI_D),
                                        carbonModifiers: UInt32(controlKey | shiftKey)
                                    )
                                }
                            }
                        }
                    }
                }

                if let hint = shortcutHintMessage, shortcutHintTarget == .voiceToggle, !hint.isEmpty {
                    Text(hint)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(DesignTokens.Colors.stateWarn)
                }
            }

            rowDivider

            // 1.3 Custom Instructions (Sheet Editor)
            settingsRow(
                title: L10n.t("自定义指令", "Custom instructions"),
                subtitle: customInstructionsPreview
            ) {
                HStack(spacing: 7) {
                    if instructionsSavedFlash {
                        Label(L10n.t("已保存", "Saved"), systemImage: "checkmark.circle.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(DesignTokens.Colors.stateReady)
                    } else if !orchestrator.customInstructions.isEmpty {
                        Text(L10n.t("已启用", "Active"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(DesignTokens.Colors.accentPrimary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(DesignTokens.Colors.accentPrimary.opacity(0.12)))
                    }

                    Button {
                        instructionsDraft = orchestrator.customInstructions
                        showInstructionsSheet = true
                    } label: {
                        Text(L10n.t("编辑…", "Edit…"))
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(DesignTokens.Colors.textPrimary)
                            .padding(.horizontal, 12)
                            .frame(height: 28)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(DesignTokens.Colors.bgSubtle)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            rowDivider

            // 1.4 Model Speed (Strictly 2 Options: Default / Fastest)
            settingsRow(
                title: L10n.t("模型速度", "Model speed"),
                subtitle: L10n.t(
                    "将在下次停止 OpenSkyDive 后生效。\(orchestrator.modelSpeed.subtitle)",
                    "Applies next time you stop OpenSkyDive. \(orchestrator.modelSpeed.subtitle)"
                )
            ) {
                compactPillMenu(selectionLabel: orchestrator.modelSpeed.displayName) {
                    ForEach(ModelSpeed.allCases) { speed in
                        Button {
                            Task { await orchestrator.setModelSpeed(speed) }
                        } label: {
                            menuChoiceLabel(speed.displayName, selected: orchestrator.modelSpeed == speed)
                        }
                    }
                }
            }

            rowDivider

            // 1.5 Action / Mouse Speed (Deliberate / Balanced / Fast)
            settingsRow(
                title: L10n.t("操作速度", "Action speed"),
                subtitle: orchestrator.actionSpeed.subtitle
            ) {
                compactPillMenu(selectionLabel: orchestrator.actionSpeed.displayName) {
                    ForEach(ActionSpeed.allCases) { speed in
                        Button {
                            orchestrator.setActionSpeed(speed)
                        } label: {
                            menuChoiceLabel(speed.displayName, selected: orchestrator.actionSpeed == speed)
                        }
                    }
                }
            }

            rowDivider

            // 1.6 Keep Focus in OpenSkyDive (Automatic / Always / Never)
            settingsRow(
                title: L10n.t("保持焦点在 OpenSkyDive", "Keep focus in OpenSkyDive"),
                subtitle: L10n.t(
                    "在 OpenSkyDive 操控你的应用时继续向它输入指令",
                    "Type to OpenSkyDive while it controls your apps"
                )
            ) {
                compactPillMenu(selectionLabel: orchestrator.keepFocusMode.displayName) {
                    ForEach(KeepFocusMode.allCases) { mode in
                        Button {
                            orchestrator.setKeepFocusMode(mode)
                        } label: {
                            menuChoiceLabel(mode.displayName, selected: orchestrator.keepFocusMode == mode)
                        }
                    }
                }
            }

            rowDivider

            // 1.7 Pointer Style (Skydive Pointer vs System Cursor)
            settingsRow(
                title: L10n.t("指针样式", "Pointer style"),
                subtitle: orchestrator.pointerStyle.subtitle
            ) {
                compactPillMenu(selectionLabel: pointerStyleShortLabel(orchestrator.pointerStyle)) {
                    ForEach(OpenSkyDiveCore.PointerStyle.allCases) { style in
                        Button {
                            orchestrator.setPointerStyle(style)
                        } label: {
                            menuChoiceLabel(pointerStyleFullLabel(style), selected: orchestrator.pointerStyle == style)
                        }
                    }
                }
            }
        }
    }

    private var globalHotkeySubtitle: String {
        if orchestrator.activeGlobalHotkeyLabel == "⌥ Space" || orchestrator.activeGlobalHotkeyLabel == "⌃⌥ Space" {
            return L10n.t(
                "已自动避让中文输入法（⌃ Space）；点击快捷键按钮可自定义。",
                "Auto-avoided macOS CJK IME conflict on ⌃ Space. Click shortcut to customize."
            )
        }
        return L10n.t(
            "在任意应用中随时呼出或隐藏悬浮栏（若与中文输入法冲突可改键）。",
            "Show or hide OpenSkyDive from any app (click to rebind if CJK IME claims ⌃ Space)."
        )
    }

    private var displayedVoiceShortcutLabel: String {
        customVoiceShortcutLabel.isEmpty ? "⌘ D" : customVoiceShortcutLabel
    }

    private var customInstructionsPreview: String {
        let trimmed = orchestrator.customInstructions.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return L10n.t(
                "设定长期偏好，每次会话自动生效（例如默认应用或确认习惯）。",
                "Standing preferences applied to every session (default apps, confirmations)."
            )
        }
        let oneLine = trimmed.replacingOccurrences(of: "\n", with: " ")
        return oneLine.count > 68 ? String(oneLine.prefix(67)) + "…" : oneLine
    }

    private func pointerStyleShortLabel(_ style: OpenSkyDiveCore.PointerStyle) -> String {
        switch style {
        case .skydiveVirtual:
            return L10n.t("Skydive 指针（停驻光标）", "Skydive Pointer (Parked)")
        case .systemCursor:
            return L10n.t("系统光标", "System Cursor")
        }
    }

    private func pointerStyleFullLabel(_ style: OpenSkyDiveCore.PointerStyle) -> String {
        switch style {
        case .skydiveVirtual:
            return L10n.t("Skydive 指针（保持我的光标停驻）", "Skydive Pointer (Keep Mine Parked)")
        case .systemCursor:
            return L10n.t("系统光标", "System Cursor")
        }
    }

    // MARK: - 2. Full-Duplex Audio & Vision Section

    private var fullDuplexAudioVisionSection: some View {
        settingsSection(title: L10n.t("全双工语音与视觉", "Full-Duplex Audio & Vision")) {
            // 2.1 Response Style
            settingsRow(
                title: L10n.t("回复方式", "Response style"),
                subtitle: orchestrator.responseStyle.subtitle
            ) {
                compactPillMenu(selectionLabel: responseStyleShortLabel(orchestrator.responseStyle)) {
                    ForEach(ResponseStyle.allCases) { style in
                        Button {
                            Task { await orchestrator.setResponseStyle(style) }
                        } label: {
                            menuChoiceLabel(responseStyleFullLabel(style), selected: orchestrator.responseStyle == style)
                        }
                    }
                }
            }

            rowDivider

            // 2.2 Voice Input Mode + Live AEC Status Badge
            VStack(alignment: .leading, spacing: 7) {
                settingsRow(
                    title: L10n.t("语音输入模式", "Voice input mode"),
                    subtitle: orchestrator.voiceInputMode.subtitle
                ) {
                    compactPillMenu(selectionLabel: voiceInputModeLabel(orchestrator.voiceInputMode)) {
                        ForEach(VoiceInputMode.allCases) { mode in
                            Button {
                                Task { await orchestrator.setVoiceInputMode(mode) }
                            } label: {
                                menuChoiceLabel(voiceInputModeLabel(mode), selected: orchestrator.voiceInputMode == mode)
                            }
                        }
                    }
                }

                HStack(spacing: 6) {
                    aecStatusBadge
                    if orchestrator.isOutputOnlyAudio {
                        statusChip(
                            icon: "speaker.wave.2.fill",
                            text: L10n.t("仅播报输出（无麦克风）", "Output-Only Audio"),
                            color: DesignTokens.Colors.textSecondary
                        )
                    }
                }
            }

            rowDivider

            // 2.3 Audio Input Device + Refresh Button
            settingsRow(
                title: L10n.t("音频输入设备", "Audio input device"),
                subtitle: selectedAudioInputSubtitle
            ) {
                HStack(spacing: 6) {
                    compactPillMenu(selectionLabel: selectedAudioInputShortName) {
                        Button {
                            Task { await orchestrator.setPreferredAudioInputUID(nil) }
                        } label: {
                            menuChoiceLabel(
                                L10n.t("跟随系统默认", "System Default"),
                                selected: orchestrator.preferredAudioInputUID == nil
                            )
                        }

                        if !orchestrator.availableAudioInputDevices.isEmpty {
                            Divider()
                            ForEach(orchestrator.availableAudioInputDevices) { device in
                                Button {
                                    Task { await orchestrator.setPreferredAudioInputUID(device.uid) }
                                } label: {
                                    let suffix = device.isDefault ? L10n.t("（默认）", " (Default)") : ""
                                    let btPrefix = device.isBluetooth ? "🎧 " : ""
                                    menuChoiceLabel(
                                        "\(btPrefix)\(device.name)\(suffix)",
                                        selected: orchestrator.preferredAudioInputUID == device.uid
                                    )
                                }
                            }
                        }
                    }

                    Button {
                        isRefreshingDevices = true
                        Task {
                            await orchestrator.refreshAudioInputDevices()
                            try? await Task.sleep(nanoseconds: 250_000_000)
                            isRefreshingDevices = false
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .rotationEffect(.degrees(isRefreshingDevices ? 360 : 0))
                            .animation(isRefreshingDevices ? .linear(duration: 0.45) : .default, value: isRefreshingDevices)
                            .frame(width: 28, height: 28)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(DesignTokens.Colors.bgSubtle)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .help(L10n.t("刷新音频输入设备列表", "Refresh audio input devices"))
                }
            }

            rowDivider

            // 2.4 Gemini Voice Picker
            settingsRow(
                title: L10n.t("Gemini 语音音色", "Gemini voice"),
                subtitle: orchestrator.responseStyle.speaksAloud
                    ? L10n.t("用于 Gemini 4 Live 全双工实时语音播报。", "Voice timbre for Gemini 4 Live spoken replies.")
                    : L10n.t("当前为静音卡片模式，切回语音回复后立即使用所选音色。", "Saved for when spoken voice replies are enabled.")
            ) {
                compactPillMenu(selectionLabel: orchestrator.voice.rawValue) {
                    ForEach(GeminiVoice.allCases) { voice in
                        Button {
                            Task { await orchestrator.setVoice(voice) }
                        } label: {
                            menuChoiceLabel(voice.rawValue, selected: orchestrator.voice == voice)
                        }
                    }
                }
                .opacity(orchestrator.responseStyle.speaksAloud ? 1.0 : 0.62)
            }

            rowDivider

            // 2.5 Proactive Screen Commentary (`proactiveVideo`, opt-in default OFF)
            toggleSettingRow(
                title: L10n.t("主动屏幕解说", "Proactive screen commentary"),
                subtitle: L10n.t(
                    "默认关闭。开启后模型会主动评论屏幕变化，将显著增加实时多模态 Token 消耗。",
                    "Off by default. Lets Gemini proactively comment on screen changes — increases live API token usage."
                ),
                isOn: Binding(
                    get: { orchestrator.proactiveVideo },
                    set: { newValue in
                        Task { await orchestrator.setProactiveVideo(newValue) }
                    }
                )
            )

            rowDivider

            // 2.6 Idle Auto-Pause (`Off` / `3 min` / `5 min` / `10 min`)
            settingsRow(
                title: L10n.t("空闲自动暂停", "Idle auto-pause"),
                subtitle: L10n.t(
                    "离开电脑后自动休眠音视频流，避免静默消耗 Gemini API 额度。",
                    "Pauses audio & vision streaming while AFK so you never burn API quota silently."
                )
            ) {
                compactPillMenu(selectionLabel: idleAutoPauseLabel(orchestrator.idleAutoPauseMinutes)) {
                    ForEach(idleAutoPauseOptions, id: \.self) { mins in
                        Button {
                            orchestrator.setIdleAutoPauseMinutes(mins)
                        } label: {
                            menuChoiceLabel(
                                idleAutoPauseLabel(mins),
                                selected: orchestrator.idleAutoPauseMinutes == mins
                            )
                        }
                    }
                }
            }
        }
    }

    private var aecStatusBadge: some View {
        if orchestrator.isAECActive {
            return statusChip(
                icon: "waveform.badge.checkmark",
                text: L10n.t("硬件回声消除已激活", "Hardware AEC Active"),
                color: DesignTokens.Colors.stateReady
            )
        } else {
            return statusChip(
                icon: "exclamationmark.triangle.fill",
                text: L10n.t("回声降级保护", "Echo Fallback"),
                color: DesignTokens.Colors.stateWarn
            )
        }
    }

    private func responseStyleShortLabel(_ style: ResponseStyle) -> String {
        switch style {
        case .cardsAndVoice:
            return L10n.t("卡片 + 全双工语音", "Cards + Full-Duplex Voice")
        case .cardsOnly:
            return L10n.t("仅视觉卡片（静音）", "Visual Cards Only (Silent)")
        }
    }

    private func responseStyleFullLabel(_ style: ResponseStyle) -> String {
        switch style {
        case .cardsAndVoice:
            return L10n.t("视觉卡片 + 全双工语音", "Visual Cards + Full-Duplex Voice")
        case .cardsOnly:
            return L10n.t("仅视觉卡片（Skydive 静音）", "Visual Cards Only (Skydive Silent)")
        }
    }

    private func voiceInputModeLabel(_ mode: VoiceInputMode) -> String {
        switch mode {
        case .alwaysOnDuplex:
            return L10n.t("始终开启全双工", "Always-On Full Duplex")
        case .pushToTalk:
            return L10n.t("按住说话", "Push-to-Talk")
        }
    }

    private var selectedAudioInputShortName: String {
        guard let uid = orchestrator.preferredAudioInputUID else {
            return L10n.t("系统默认", "System Default")
        }
        if let match = orchestrator.availableAudioInputDevices.first(where: { $0.uid == uid }) {
            return match.name.count > 22 ? String(match.name.prefix(21)) + "…" : match.name
        }
        return L10n.t("自定义设备", "Custom Device")
    }

    private var selectedAudioInputSubtitle: String {
        if let uid = orchestrator.preferredAudioInputUID,
           let match = orchestrator.availableAudioInputDevices.first(where: { $0.uid == uid }) {
            if match.isBluetooth {
                return L10n.t(
                    "已选择蓝牙设备「\(match.name)」（建议使用有线或本机麦克风以获得最佳硬件 AEC）。",
                    "Using Bluetooth \"\(match.name)\" (built-in or wired mic recommended for strongest AEC)."
                )
            }
            return L10n.t("当前输入设备：\(match.name)", "Active input device: \(match.name)")
        }
        if let def = orchestrator.availableAudioInputDevices.first(where: { $0.isDefault }) {
            return L10n.t("跟随 macOS 系统默认（当前：\(def.name)）。", "Follows macOS system default (\(def.name)).")
        }
        return L10n.t("跟随 macOS 系统默认麦克风输入。", "Follows your macOS system default microphone.")
    }

    private var idleAutoPauseOptions: [Int] {
        let base = [0, 3, 5, 10]
        if base.contains(orchestrator.idleAutoPauseMinutes) {
            return base
        }
        return (base + [orchestrator.idleAutoPauseMinutes]).sorted()
    }

    private func idleAutoPauseLabel(_ minutes: Int) -> String {
        if minutes <= 0 {
            return L10n.t("关闭", "Off")
        }
        return L10n.t("\(minutes) 分钟", "\(minutes) min")
    }

    // MARK: - 3. Safety & Behavior Section

    private var safetyAndBehaviorSection: some View {
        settingsSection(title: L10n.t("安全与接管", "Safety & Takeover")) {
            toggleSettingRow(
                title: L10n.t("敏感操作前弹窗确认", "Confirm sensitive actions"),
                subtitle: L10n.t(
                    "发送邮件、删除文件或付款前，在目标按钮旁弹出「按 Tab 立即…」确认提示。",
                    "Show in-place \"Tab to … now\" review before sending, deleting, or purchasing."
                ),
                isOn: Binding(
                    get: { orchestrator.confirmSensitiveActions },
                    set: { orchestrator.setConfirmSensitiveActions($0) }
                )
            )

            rowDivider

            toggleSettingRow(
                title: L10n.t("移动鼠标立即交还控制权", "Pause on physical mouse move"),
                subtitle: L10n.t(
                    "检测到物理鼠标或触控板移动时立即暂停操控，由你随时接管（紧急停止：双击 Esc）。",
                    "Moving your mouse or trackpad yields control immediately (Emergency stop: Esc ×2)."
                ),
                isOn: Binding(
                    get: { orchestrator.pauseOnPhysicalMouseMove },
                    set: { orchestrator.setPauseOnPhysicalMouseMove($0) }
                )
            )

            rowDivider

            toggleSettingRow(
                title: L10n.t("默认以紧凑 6 瓣云球启动", "Start in Compact Cloud-Orb mode"),
                subtitle: L10n.t(
                    "启动时显示 6 瓣云球与状态胶囊，而不是展开的「操控这台 Mac」输入栏。",
                    "Launch folded into the 6-puff Cloud-Orb + Status Pill instead of the command bar."
                ),
                isOn: Binding(
                    get: { orchestrator.startInCompactVoiceMode },
                    set: { orchestrator.setStartInCompactVoiceMode($0) }
                )
            )

            rowDivider

            HStack(alignment: .center, spacing: 8) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                Text(
                    L10n.t(
                        "隐私：屏幕画面与麦克风音频仅实时流式传输至 Gemini，不会保存在本地。",
                        "Privacy: Screen frames and audio stream live to Gemini and are never saved to disk."
                    )
                )
                .font(.system(size: 11.5))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - 4. Gemini API & Diagnostics Section

    private var geminiAPIDiagnosticsSection: some View {
        settingsSection(title: L10n.t("Gemini API 与连接诊断", "Gemini API & Diagnostics")) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.t("Gemini API 密钥", "Gemini API Key"))
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(DesignTokens.Colors.textPrimary)
                        Text(L10n.t("直连 Gemini 4 Live 双向多模态实时接口。", "Direct live bidirectional connection to Gemini 4 Live."))
                            .font(.system(size: 11.5))
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                    }

                    Spacer(minLength: 8)

                    if orchestrator.permissions.apiKeyConfigured {
                        statusChip(
                            icon: orchestrator.isUsingEnvironmentAPIKey ? "terminal.fill" : "lock.fill",
                            text: orchestrator.isUsingEnvironmentAPIKey
                                ? L10n.t("环境变量 (GEMINI_API_KEY)", "ENV (GEMINI_API_KEY)")
                                : L10n.t("已保存", "Saved"),
                            color: DesignTokens.Colors.stateReady
                        )
                    } else {
                        statusChip(
                            icon: "key.slash",
                            text: L10n.t("未配置", "Missing"),
                            color: DesignTokens.Colors.stateWarn
                        )
                    }
                }

                HStack(spacing: 7) {
                    HStack(spacing: 6) {
                        Group {
                            if revealAPIKey {
                                TextField(L10n.t("输入或更新 GEMINI_API_KEY…", "Enter or update GEMINI_API_KEY…"), text: $apiKeyDraft)
                            } else {
                                SecureField(L10n.t("输入或更新 GEMINI_API_KEY…", "Enter or update GEMINI_API_KEY…"), text: $apiKeyDraft)
                            }
                        }
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, design: .monospaced))
                        .onSubmit { saveAPIKeyDraft() }

                        Button {
                            revealAPIKey.toggle()
                        } label: {
                            Image(systemName: revealAPIKey ? "eye.slash" : "eye")
                                .font(.system(size: 11.5))
                                .foregroundStyle(DesignTokens.Colors.textSecondary)
                        }
                        .buttonStyle(.plain)
                        .help(revealAPIKey ? L10n.t("隐藏密钥", "Hide key") : L10n.t("显示密钥", "Reveal key"))
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(DesignTokens.Colors.bgSubtle)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1)
                    )

                    let hasDraft = !apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

                    Button(L10n.t("保存", "Save")) {
                        saveAPIKeyDraft()
                    }
                    .buttonStyle(SkydivePrimaryButtonStyle(compact: true))
                    .opacity(hasDraft ? 1.0 : 0.42)
                    .disabled(!hasDraft)

                    if orchestrator.permissions.apiKeyConfigured && !orchestrator.isUsingEnvironmentAPIKey {
                        compactSecondaryPillButton(title: L10n.t("清除", "Clear")) {
                            orchestrator.clearStoredAPIKey()
                            connectionTestStatus = nil
                            connectionTestSucceeded = nil
                        }
                    }

                    Button {
                        runConnectionTest()
                    } label: {
                        HStack(spacing: 5) {
                            if isTestingConnection {
                                ProgressView()
                                    .controlSize(.mini)
                                    .scaleEffect(0.75)
                            } else {
                                Image(systemName: "bolt.horizontal.circle")
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                            Text(isTestingConnection ? L10n.t("测试中…", "Testing…") : L10n.t("测试连接", "Test Connection"))
                                .font(.system(size: 12, weight: .medium))
                        }
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(DesignTokens.Colors.bgSubtle)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .fixedSize(horizontal: true, vertical: false)
                    .opacity((isTestingConnection || (!hasDraft && !orchestrator.permissions.apiKeyConfigured)) ? 0.45 : 1.0)
                    .disabled(isTestingConnection || (!hasDraft && !orchestrator.permissions.apiKeyConfigured))
                }

                if let status = connectionTestStatus {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: connectionTestSucceeded == true ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(connectionTestSucceeded == true ? DesignTokens.Colors.stateReady : DesignTokens.Colors.stateAbort)
                            .padding(.top, 1)
                        Text(status)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(connectionTestSucceeded == true ? DesignTokens.Colors.stateReady : DesignTokens.Colors.stateAbort)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill((connectionTestSucceeded == true ? DesignTokens.Colors.stateReady : DesignTokens.Colors.stateAbort).opacity(0.09))
                    )
                }
            }
        }
    }

    // MARK: - 5. Memory & Permissions Section

    private var memoryAndPermissionsSection: some View {
        settingsSection(title: L10n.t("记忆与系统权限", "Memory & Permissions")) {
            // 5.1 Memory Reset Row
            settingsRow(
                title: L10n.t("记忆", "Memory"),
                subtitle: L10n.t(
                    "当前会话包含 \(orchestrator.transcriptHistory.count) 条对话与 \(orchestrator.telemetryHistory.count) 条操作记录。",
                    "Currently holding \(orchestrator.transcriptHistory.count) transcripts and \(orchestrator.telemetryHistory.count) action logs."
                )
            ) {
                HStack(spacing: 8) {
                    if memoryResetFlash {
                        Label(L10n.t("已重置", "Cleared"), systemImage: "checkmark.circle.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(DesignTokens.Colors.stateReady)
                    }

                    Button {
                        showResetMemoryAlert = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "trash")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text(L10n.t("重置 OpenSkyDive 记忆", "Reset OpenSkyDive's memory"))
                                .font(.system(size: 12, weight: .medium))
                        }
                        .foregroundStyle(DesignTokens.Colors.stateAbort)
                        .padding(.horizontal, 11)
                        .frame(height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(DesignTokens.Colors.stateAbort.opacity(0.10))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(DesignTokens.Colors.stateAbort.opacity(0.28), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .fixedSize(horizontal: true, vertical: false)
                }
            }

            rowDivider

            // 5.2 Quick Permissions Status Rows
            permissionRow(
                L10n.t("屏幕录制", "Screen Recording"),
                granted: orchestrator.permissions.screenRecording,
                kind: .screenRecording,
                showRelaunchHelper: true
            )

            rowDivider

            permissionRow(
                L10n.t("辅助功能 / 设备控制", "Accessibility / Device Control"),
                granted: orchestrator.permissions.accessibility,
                kind: .accessibility,
                showRelaunchHelper: false
            )

            rowDivider

            permissionRow(
                L10n.t("麦克风（可选）", "Microphone (Optional)"),
                granted: orchestrator.permissions.microphone,
                kind: .microphone,
                showRelaunchHelper: false
            )

            rowDivider

            permissionRow(
                L10n.t("摄像头（可选）", "Camera (Optional)"),
                granted: orchestrator.permissions.camera,
                kind: .camera,
                showRelaunchHelper: false
            )

            rowDivider

            // 5.3 Reopen Setup Guide & Try Visual Demo
            HStack(spacing: 10) {
                Button {
                    onRunVisualDemo()
                } label: {
                    Label(
                        orchestrator.isDemoPreviewRunning
                            ? L10n.t("停止交互演示", "Stop Visual Demo")
                            : L10n.t("播放交互演示", "Try Visual Demo"),
                        systemImage: orchestrator.isDemoPreviewRunning ? "stop.fill" : "sparkles"
                    )
                }
                .buttonStyle(SkydivePrimaryButtonStyle())

                Button {
                    onOpenOnboarding()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "wand.and.stars")
                            .font(.system(size: 12, weight: .semibold))
                        Text(L10n.t("重新打开引导向导", "Reopen Setup Guide"))
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .padding(.horizontal, 13)
                    .frame(height: 34)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(DesignTokens.Colors.bgSubtle)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)

                Spacer()
            }
            .padding(.top, 2)
        }
    }

    // MARK: - Native Skydive List Chrome Helpers

    private func settingsSection<Content: View>(
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .padding(.horizontal, 6)

            VStack(alignment: .leading, spacing: 11) {
                content()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(DesignTokens.Colors.bgSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1)
            )
        }
    }

    private func settingsRow<Control: View>(
        title: String,
        subtitle: String,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 2.5) {
                Text(title)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 10)
            control()
        }
    }

    private func toggleSettingRow(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        settingsRow(title: title, subtitle: subtitle) {
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(SkydiveSwitchToggleStyle())
        }
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(DesignTokens.Colors.hairline)
            .frame(height: 1)
    }

    private func compactPillMenu<MenuContent: View>(
        selectionLabel: String,
        @ViewBuilder content: () -> MenuContent
    ) -> some View {
        Menu {
            content()
        } label: {
            HStack(spacing: 6) {
                Text(selectionLabel)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(DesignTokens.Colors.bgSubtle)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1)
            )
        }
        .menuStyle(.borderlessButton)
        .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder
    private func menuChoiceLabel(_ text: String, selected: Bool) -> some View {
        if selected {
            Label(text, systemImage: "checkmark")
        } else {
            Text(text)
        }
    }

    private func compactSecondaryPillButton(title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(DesignTokens.Colors.bgSubtle)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
    }

    private func resetIconButton(help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "arrow.counterclockwise")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .frame(width: 26, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(DesignTokens.Colors.bgSubtle)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func statusChip(icon: String, text: String, color: Color) -> some View {
        HStack(spacing: 4.5) {
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .semibold))
            Text(text)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8.5)
        .padding(.vertical, 3)
        .background(
            Capsule(style: .continuous)
                .fill(color.opacity(0.12))
        )
    }

    private func permissionRow(
        _ title: String,
        granted: Bool,
        kind: PermissionKind,
        showRelaunchHelper: Bool
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: granted ? "checkmark.circle.fill" : "circle.dashed")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(granted ? DesignTokens.Colors.stateReady : DesignTokens.Colors.stateWarn)

            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(DesignTokens.Colors.textPrimary)

            Spacer(minLength: 8)

            if granted {
                Text(L10n.t("已授权", "Allowed"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(DesignTokens.Colors.stateReady)
            } else {
                HStack(spacing: 6) {
                    if showRelaunchHelper {
                        compactSecondaryPillButton(title: L10n.t("重启生效", "Quit & Reopen")) {
                            orchestrator.relaunchApp()
                        }
                    }

                    compactSecondaryPillButton(title: L10n.t("打开系统设置", "Open Settings")) {
                        orchestrator.requestPermission(kind)
                        orchestrator.openSystemSettings(for: kind)
                    }
                }
            }
        }
    }

    // MARK: - Actions & Diagnostics

    private func toggleShortcutRecording(for target: ShortcutRecorderTarget) {
        if recorder.activeTarget == target {
            recorder.stop()
            shortcutHintMessage = nil
            shortcutHintTarget = nil
            return
        }

        shortcutHintTarget = target
        shortcutHintMessage = L10n.t(
            "请按下包含 ⌃ / ⌥ / ⌘ 的组合键（按 Esc 取消）。",
            "Press a shortcut with ⌃, ⌥, or ⌘ (Esc to cancel)."
        )

        recorder.start(
            target: target,
            onCapture: { keyCode, carbonModifiers in
                shortcutHintMessage = nil
                shortcutHintTarget = nil
                switch target {
                case .globalToggle:
                    Task {
                        await orchestrator.updateGlobalToggleShortcut(
                            keyCode: keyCode,
                            carbonModifiers: carbonModifiers
                        )
                    }
                case .voiceToggle:
                    let formatted = HumanControlService.formatCarbonShortcut(
                        keyCode: keyCode,
                        carbonModifiers: carbonModifiers
                    )
                    customVoiceShortcutLabel = formatted
                    customVoiceShortcutKeyCode = Int(keyCode)
                    customVoiceShortcutModifiers = Int(carbonModifiers)
                    Task {
                        await orchestrator.updateVoiceToggleShortcut(
                            keyCode: keyCode,
                            carbonModifiers: carbonModifiers
                        )
                    }
                }
            },
            onRejected: { reason in
                shortcutHintTarget = target
                shortcutHintMessage = reason
            },
            onCancelled: {
                shortcutHintMessage = nil
                shortcutHintTarget = nil
            }
        )
    }

    private func saveAPIKeyDraft() {
        let trimmed = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        orchestrator.saveAPIKey(trimmed)
        apiKeyDraft = ""
        connectionTestStatus = nil
        connectionTestSucceeded = nil
    }

    private func runConnectionTest() {
        isTestingConnection = true
        connectionTestStatus = nil
        connectionTestSucceeded = nil
        let candidateDraft = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)

        Task {
            let clock = ContinuousClock()
            let start = clock.now
            let result: Result<String, Error>
            if !candidateDraft.isEmpty {
                result = await orchestrator.testAPIKeyConnection(candidateDraft)
            } else {
                result = await orchestrator.testAPIConnection()
            }
            let elapsed = start.duration(to: clock.now)
            let latencyMs = max(1, Int(elapsed.components.seconds * 1_000 + elapsed.components.attoseconds / 1_000_000_000_000_000))

            isTestingConnection = false
            switch result {
            case .success(let message):
                connectionTestSucceeded = true
                connectionTestStatus = L10n.t(
                    "\(message) · 握手耗时 \(latencyMs) ms · 模式：\(orchestrator.modelSpeed.displayName)",
                    "\(message) · \(latencyMs) ms handshake · \(orchestrator.modelSpeed.displayName) mode"
                )
            case .failure(let error):
                connectionTestSucceeded = false
                connectionTestStatus = error.localizedDescription
            }
        }
    }
}

// MARK: - Interactive Shortcut Recorder Pill & Key-Capture Coordinator

private enum ShortcutRecorderTarget: Equatable {
    case globalToggle
    case voiceToggle
}

private struct ShortcutRecorderPill: View {
    let label: String
    let isRecording: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isRecording {
                    Circle()
                        .fill(DesignTokens.Colors.accentPrimary)
                        .frame(width: 6, height: 6)
                    Text(L10n.t("按下组合键…", "Press shortcut…"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(DesignTokens.Colors.accentPrimary)
                } else {
                    Text(label)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                }
            }
            .padding(.horizontal, 11)
            .frame(minWidth: 88, minHeight: 28, maxHeight: 28)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isRecording ? DesignTokens.Colors.accentPrimary.opacity(0.11) : DesignTokens.Colors.bgSubtle)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isRecording ? DesignTokens.Colors.accentPrimary : DesignTokens.Colors.hairline,
                        lineWidth: isRecording ? 1.4 : 1
                    )
            )
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .help(
            isRecording
                ? L10n.t("按下新快捷键或按 Esc 取消", "Press a new shortcut or Esc to cancel")
                : L10n.t("点击录制新快捷键", "Click to record a new shortcut")
        )
    }
}

@Observable
@MainActor
private final class ShortcutRecorderCoordinator {
    var activeTarget: ShortcutRecorderTarget?
    private var localMonitor: Any?

    private static let modifierOnlyKeyCodes: Set<UInt16> = [
        UInt16(kVK_Command),
        UInt16(kVK_RightCommand),
        UInt16(kVK_Shift),
        UInt16(kVK_RightShift),
        UInt16(kVK_Option),
        UInt16(kVK_RightOption),
        UInt16(kVK_Control),
        UInt16(kVK_RightControl),
        UInt16(kVK_CapsLock),
        UInt16(kVK_Function)
    ]

    func start(
        target: ShortcutRecorderTarget,
        onCapture: @escaping @MainActor (UInt32, UInt32) -> Void,
        onRejected: @escaping @MainActor (String) -> Void,
        onCancelled: @escaping @MainActor () -> Void
    ) {
        stop()
        activeTarget = target

        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let keyCode = event.keyCode
            let rawFlags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).rawValue

            let shouldConsume = MainActor.assumeIsolated { () -> Bool in
                guard let self, self.activeTarget == target else { return false }
                let flags = NSEvent.ModifierFlags(rawValue: rawFlags)

                // Bare Escape cancels recording cleanly
                if keyCode == UInt16(kVK_Escape) && flags.intersection([.command, .control, .option, .shift]).isEmpty {
                    self.stop()
                    onCancelled()
                    return true
                }

                // Ignore standalone modifier key presses
                if Self.modifierOnlyKeyCodes.contains(keyCode) {
                    return true
                }

                // Require at least one primary modifier (Control, Option, or Command) for safe global hotkeys
                let hasPrimaryModifier = !flags.intersection([.command, .control, .option]).isEmpty
                guard hasPrimaryModifier else {
                    onRejected(
                        L10n.t(
                            "全局快捷键需至少包含 ⌃、⌥ 或 ⌘ 修饰键（按 Esc 取消）。",
                            "Global shortcuts require at least ⌃, ⌥, or ⌘ (Esc to cancel)."
                        )
                    )
                    return true
                }

                var carbonMods: UInt32 = 0
                if flags.contains(.control) { carbonMods |= UInt32(controlKey) }
                if flags.contains(.option) { carbonMods |= UInt32(optionKey) }
                if flags.contains(.shift) { carbonMods |= UInt32(shiftKey) }
                if flags.contains(.command) { carbonMods |= UInt32(cmdKey) }

                self.stop()
                onCapture(UInt32(keyCode), carbonMods)
                return true
            }
            return shouldConsume ? nil : event
        }
    }

    func stop() {
        activeTarget = nil
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
    }
}

// MARK: - Custom Instructions Modal Editor Sheet

private struct CustomInstructionsEditorSheet: View {
    @Binding var draft: String
    let currentSaved: String
    let onSave: (String) -> Void
    let onCancel: () -> Void

    private var suggestionChips: [String] {
        [
            L10n.t("优先使用苹果邮件处理邮件", "Prefer Apple Mail for email"),
            L10n.t("发送消息或删除前必须征求确认", "Always ask before sending or deleting"),
            L10n.t("用简洁中文视觉卡片总结步骤", "Keep visual cards concise")
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L10n.t("自定义指令", "Custom Instructions"))
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                    Text(
                        L10n.t(
                            "写下你的长期工作习惯与偏好，每次 Gemini 4 Live 会话都会自动遵循。",
                            "Share standing preferences and workflow rules applied live to every Gemini 4 Live session."
                        )
                    )
                    .font(.system(size: 12))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
                Spacer()
            }

            ZStack(alignment: .topLeading) {
                TextEditor(text: $draft)
                    .font(.system(size: 13))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .frame(minHeight: 148)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(DesignTokens.Colors.bgSubtle)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1)
                    )

                if draft.isEmpty {
                    Text(
                        L10n.t(
                            "例如：优先使用苹果邮件，发消息或付款前先向我确认；回复尽量简明扼要。",
                            "Example: Use Apple Mail for email. Always ask before sending messages or purchases. Keep replies concise."
                        )
                    )
                    .font(.system(size: 13))
                    .foregroundStyle(DesignTokens.Colors.textSecondary.opacity(0.68))
                    .padding(.horizontal, 13)
                    .padding(.vertical, 12)
                    .allowsHitTesting(false)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.t("快速追加示例", "Quick examples"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(suggestionChips, id: \.self) { chip in
                            Button {
                                let clean = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                                if clean.isEmpty {
                                    draft = chip
                                } else if !clean.contains(chip) {
                                    draft = clean + "\n" + chip
                                }
                            } label: {
                                Text("+ \(chip)")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                                    .lineLimit(1)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4.5)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(DesignTokens.Colors.bgSubtle)
                                    )
                                    .overlay(
                                        Capsule(style: .continuous)
                                            .strokeBorder(DesignTokens.Colors.hairline, lineWidth: 0.75)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            Divider()

            HStack(spacing: 10) {
                if !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button(L10n.t("清空", "Clear")) {
                        draft = ""
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(DesignTokens.Colors.stateAbort)
                }

                Spacer()

                Button(L10n.t("取消", "Cancel")) {
                    onCancel()
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .keyboardShortcut(.cancelAction)

                Button(L10n.t("保存指令", "Save Instructions")) {
                    onSave(draft)
                }
                .buttonStyle(SkydivePrimaryButtonStyle())
                .opacity(draft.trimmingCharacters(in: .whitespacesAndNewlines) == currentSaved ? 0.55 : 1.0)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 480)
        .background(DesignTokens.Colors.bgPage)
    }
}
