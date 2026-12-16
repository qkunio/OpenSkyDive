import AppKit
import OpenSkyDiveCore
import SwiftUI

/// Standard active macOS Settings Window (`520×640pt`), auto-localized via `L10n` (Simplified Chinese / English).
/// Uses `SkydiveSwitchToggleStyle` so every active toggle stays unmistakably vibrant macOS blue!
public struct SettingsView: View {
    @Bindable public var orchestrator: OpenSkyDiveOrchestrator
    public let onOpenOnboarding: () -> Void
    public let onRunVisualDemo: () -> Void

    @State private var instructionsDraft: String = ""
    @State private var instructionsSavedFlash: Bool = false
    @State private var apiKeyDraft: String = ""
    @State private var connectionTestStatus: String?
    @State private var connectionTestSucceeded: Bool?
    @State private var isTestingConnection: Bool = false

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
            VStack(spacing: 16) {
                speedAndEngineSection
                responseAndVoiceSection
                customInstructionsSection
                shortcutsSection
                safetyAndBehaviorSection
                permissionsAndKeySection
            }
            .padding(20)
        }
        .frame(width: 520, height: 640)
        .background(DesignTokens.Colors.bgPage)
        .onAppear {
            instructionsDraft = orchestrator.customInstructions
            orchestrator.refreshPermissions()
        }
    }

    // MARK: - 1. Action Speed & Model Speed

    private var speedAndEngineSection: some View {
        settingsCard(title: L10n.t("速度与引擎", "Speed & Intelligence")) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(L10n.t("操作速度", "Action speed"))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(DesignTokens.Colors.textPrimary)
                            .fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 8)
                        Text(orchestrator.actionSpeed.subtitle)
                            .font(.system(size: 11.5))
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .lineLimit(1)
                    }

                    Picker(
                        L10n.t("操作速度", "Action speed"),
                        selection: Binding(
                            get: { orchestrator.actionSpeed },
                            set: { orchestrator.setActionSpeed($0) }
                        )
                    ) {
                        ForEach(ActionSpeed.allCases) { speed in
                            Text(speed.displayName).tag(speed)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(L10n.t("模型速度", "Model speed"))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(DesignTokens.Colors.textPrimary)
                            .fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 8)
                        Text(orchestrator.modelSpeed.subtitle)
                            .font(.system(size: 11.5))
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .lineLimit(1)
                    }

                    Picker(
                        L10n.t("模型速度", "Model speed"),
                        selection: Binding(
                            get: { orchestrator.modelSpeed },
                            set: { newVal in
                                Task { await orchestrator.setModelSpeed(newVal) }
                            }
                        )
                    ) {
                        ForEach(ModelSpeed.allCases) { speed in
                            Text(speed.displayName).tag(speed)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
            }
        }
    }

    // MARK: - 2. Response Style & Voice

    private var responseAndVoiceSection: some View {
        settingsCard(title: L10n.t("回复方式", "Response Style")) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Picker(
                        L10n.t("回复方式", "Response style"),
                        selection: Binding(
                            get: { orchestrator.responseStyle },
                            set: { newStyle in
                                Task { await orchestrator.setResponseStyle(newStyle) }
                            }
                        )
                    ) {
                        ForEach(ResponseStyle.allCases) { style in
                            Text(style.displayName).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    Text(orchestrator.responseStyle.subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }

                if orchestrator.responseStyle.speaksAloud {
                    Divider()

                    VStack(alignment: .leading, spacing: 7) {
                        Text(L10n.t("语音音色", "Gemini Live Voice"))
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(DesignTokens.Colors.textSecondary)

                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                            ForEach(GeminiVoice.allCases) { voice in
                                let selected = orchestrator.voice == voice
                                Button {
                                    Task { await orchestrator.setVoice(voice) }
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: selected ? "checkmark.circle.fill" : "waveform")
                                            .font(.system(size: 11, weight: .semibold))
                                        Text(voice.rawValue)
                                            .font(.system(size: 12.5, weight: .medium))
                                    }
                                    .foregroundStyle(selected ? .white : DesignTokens.Colors.textPrimary)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 30)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(selected ? DesignTokens.Colors.accentPrimary : DesignTokens.Colors.bgSubtle)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - 3. Custom Instructions

    private var customInstructionsSection: some View {
        settingsCard(title: L10n.t("自定义指令", "Custom Instructions")) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $instructionsDraft)
                        .font(.system(size: 13))
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .frame(height: 76)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(DesignTokens.Colors.bgSubtle)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1)
                        )

                    if instructionsDraft.isEmpty {
                        Text(
                            L10n.t(
                                "例如：优先使用苹果邮件，发送消息前先征求确认。",
                                "Use Apple Mail for email. Always ask before sending messages."
                            )
                        )
                        .font(.system(size: 13))
                        .foregroundStyle(DesignTokens.Colors.textSecondary.opacity(0.70))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 10)
                        .allowsHitTesting(false)
                    }
                }

                HStack {
                    Text(L10n.t("实时注入到每一次 Gemini 4 Live 会话中。", "Applied live to every Gemini 4 Live session."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                    Spacer()
                    if instructionsSavedFlash {
                        Label(L10n.t("已保存", "Saved"), systemImage: "checkmark.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(DesignTokens.Colors.stateReady)
                    }
                    Button(L10n.t("保存", "Save")) {
                        Task {
                            await orchestrator.setCustomInstructions(instructionsDraft)
                            instructionsSavedFlash = true
                            try? await Task.sleep(nanoseconds: 1_200_000_000)
                            instructionsSavedFlash = false
                        }
                    }
                    .buttonStyle(SkydivePrimaryButtonStyle(compact: true))
                    .opacity(instructionsDraft == orchestrator.customInstructions ? 0.45 : 1.0)
                    .disabled(instructionsDraft == orchestrator.customInstructions)
                }
            }
        }
    }

    // MARK: - 4. Shortcuts

    private var shortcutsSection: some View {
        settingsCard(title: L10n.t("快捷键", "Shortcuts")) {
            VStack(spacing: 9) {
                shortcutRow(L10n.t("呼出 / 隐藏 OpenSkyDive", "Open / Hide OpenSkyDive"), keys: "⌃ Space")
                Divider()
                shortcutRow(L10n.t("切换语音 / 输入", "Switch Voice / Typing"), keys: "⌘ D")
                Divider()
                shortcutRow(L10n.t("确认敏感操作", "Approve Sensitive Action"), keys: "Tab")
                Divider()
                shortcutRow(L10n.t("立即停止任务", "Stop Current Task"), keys: "Esc ×2", accent: DesignTokens.Colors.stateAbort)
            }
        }
    }

    private func shortcutRow(_ title: String, keys: String, accent: Color? = nil) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            Spacer()
            KeycapChip(keys, accent: accent, compact: true)
        }
    }

    // MARK: - 5. Safety & Takeover (Always-Vibrant Blue Switches + Privacy Note)

    private var safetyAndBehaviorSection: some View {
        settingsCard(title: L10n.t("安全与接管", "Safety & Behavior")) {
            VStack(alignment: .leading, spacing: 12) {
                toggleSettingRow(
                    title: L10n.t("敏感操作前弹窗确认", "Confirm sensitive actions"),
                    subtitle: L10n.t(
                        "发送邮件、删除文件或付款前，在目标按钮上方弹出「按 Tab 立即…」确认提示。",
                        "Show \"Tab to … now\" popover before sending, deleting, or purchasing."
                    ),
                    isOn: Binding(
                        get: { orchestrator.confirmSensitiveActions },
                        set: { orchestrator.setConfirmSensitiveActions($0) }
                    )
                )

                Divider()

                toggleSettingRow(
                    title: L10n.t("移动鼠标立即交还控制权", "Pause on physical mouse move"),
                    subtitle: L10n.t(
                        "检测到物理鼠标或触控板移动时，立即暂停接管并交由你操作。",
                        "Moving your mouse or trackpad immediately yields control back to you."
                    ),
                    isOn: Binding(
                        get: { orchestrator.pauseOnPhysicalMouseMove },
                        set: { orchestrator.setPauseOnPhysicalMouseMove($0) }
                    )
                )

                Divider()

                toggleSettingRow(
                    title: L10n.t("默认以紧凑云球语音启动", "Start in Compact Voice Orb mode"),
                    subtitle: L10n.t(
                        "启动时显示 7 瓣云球与状态胶囊，而不是展开的「说话或输入指令…」栏。",
                        "Launch with the 7-lobe Cloud-Orb + Status Pill instead of Talk or type."
                    ),
                    isOn: Binding(
                        get: { orchestrator.startInCompactVoiceMode },
                        set: { orchestrator.setStartInCompactVoiceMode($0) }
                    )
                )

                Divider()

                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "lock.shield")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .padding(.top, 1)
                    Text(
                        L10n.t(
                            "隐私说明：屏幕画面与麦克风音频仅实时流式传输至 Gemini，不会保存在本地。",
                            "Privacy: Screen frames and microphone audio stream live to Gemini and are never saved to disk."
                        )
                    )
                    .font(.system(size: 11.5))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func toggleSettingRow(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(SkydiveSwitchToggleStyle())
        }
    }

    // MARK: - 6. Permissions & API Key

    private var permissionsAndKeySection: some View {
        settingsCard(title: L10n.t("权限与 API 密钥", "Permissions & API Key")) {
            VStack(alignment: .leading, spacing: 10) {
                permissionRow(L10n.t("屏幕录制", "Screen Recording"), granted: orchestrator.permissions.screenRecording, kind: .screenRecording)
                Divider()
                permissionRow(L10n.t("辅助功能（控制 Mac）", "Accessibility (Control Your Mac)"), granted: orchestrator.permissions.accessibility, kind: .accessibility)
                Divider()
                permissionRow(L10n.t("麦克风（可选）", "Microphone (Optional)"), granted: orchestrator.permissions.microphone, kind: .microphone)
                Divider()
                permissionRow(L10n.t("摄像头（可选）", "Camera (Optional)"), granted: orchestrator.permissions.camera, kind: .camera)

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(L10n.t("Gemini API 密钥", "Gemini API Key"))
                            .font(.system(size: 13, weight: .semibold))
                        Spacer()
                        if orchestrator.permissions.apiKeyConfigured {
                            Text(
                                orchestrator.isUsingEnvironmentAPIKey
                                    ? L10n.t("环境变量 (GEMINI_API_KEY)", "ENV (GEMINI_API_KEY)")
                                    : L10n.t("已保存", "Saved")
                            )
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(DesignTokens.Colors.stateReady)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(DesignTokens.Colors.stateReady.opacity(0.14)))
                        } else {
                            Text(L10n.t("未配置", "Missing"))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(DesignTokens.Colors.stateWarn)
                        }
                    }

                    HStack(spacing: 8) {
                        SecureField(L10n.t("更新 GEMINI_API_KEY…", "Update GEMINI_API_KEY…"), text: $apiKeyDraft)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))

                        Button(L10n.t("保存", "Save")) {
                            let trimmed = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !trimmed.isEmpty else { return }
                            orchestrator.saveAPIKey(trimmed)
                            apiKeyDraft = ""
                        }
                        .buttonStyle(SkydivePrimaryButtonStyle(compact: true))
                        .opacity(apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1.0)
                        .disabled(apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        if orchestrator.permissions.apiKeyConfigured && !orchestrator.isUsingEnvironmentAPIKey {
                            Button(L10n.t("清除", "Clear")) {
                                orchestrator.clearStoredAPIKey()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        Button(isTestingConnection ? L10n.t("测试中…", "Testing…") : L10n.t("测试连接", "Test")) {
                            runConnectionTest()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .fixedSize(horizontal: true, vertical: false)
                        .disabled(isTestingConnection || !orchestrator.permissions.apiKeyConfigured)
                    }

                    if let status = connectionTestStatus {
                        Text(status)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(connectionTestSucceeded == true ? DesignTokens.Colors.stateReady : DesignTokens.Colors.stateAbort)
                    }
                }

                Divider()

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

                    Button(L10n.t("重新打开引导…", "Setup Guide…")) {
                        onOpenOnboarding()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)

                    Spacer()
                }
            }
        }
    }

    private func permissionRow(_ title: String, granted: Bool, kind: PermissionKind) -> some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "circle.dashed")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(granted ? DesignTokens.Colors.stateReady : DesignTokens.Colors.stateWarn)

            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(DesignTokens.Colors.textPrimary)

            Spacer()

            if granted {
                Text(L10n.t("已授权", "Allowed"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(DesignTokens.Colors.stateReady)
            } else {
                Button(L10n.t("打开系统设置", "Open Settings")) {
                    orchestrator.requestPermission(kind)
                    orchestrator.openSystemSettings(for: kind)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    private func settingsCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.system(size: 13.5, weight: .bold))
                .foregroundStyle(DesignTokens.Colors.textPrimary)

            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(DesignTokens.Colors.bgSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1)
        )
    }

    private func runConnectionTest() {
        isTestingConnection = true
        connectionTestStatus = nil
        Task {
            let result = await orchestrator.testAPIConnection()
            isTestingConnection = false
            switch result {
            case .success(let message):
                connectionTestSucceeded = true
                connectionTestStatus = message
            case .failure(let error):
                connectionTestSucceeded = false
                connectionTestStatus = error.localizedDescription
            }
        }
    }
}
