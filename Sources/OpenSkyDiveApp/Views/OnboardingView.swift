import AppKit
import OpenSkyDiveCore
import SwiftUI

/// Polished 4-Step First-Launch Native macOS Onboarding View (`540×720pt`, resizable min `500×620pt`).
/// Features `32pt` top clearance for transparent titlebar traffic lights, the 6-puff Cloud-Orb hero mark,
/// inline Gemini API connection test, macOS Screen Recording relaunch helper, draggable Accessibility icon,
/// optional Microphone + shortcut/safety preview, and a readiness-aware "Start OpenSkyDive" CTA.
public struct OnboardingView: View {
    @Bindable public var orchestrator: OpenSkyDiveOrchestrator
    public let onStartOpenSkyDive: () -> Void
    public let onTryVisualDemo: () -> Void

    @State private var apiKeyDraft: String = ""
    @State private var revealKey: Bool = false
    @State private var showKeyInput: Bool = false
    @State private var skippedMicrophone: Bool = false
    @State private var savedFlash: Bool = false

    @State private var isTestingConnection: Bool = false
    @State private var connectionTestStatus: String?
    @State private var connectionTestSucceeded: Bool?

    public init(
        orchestrator: OpenSkyDiveOrchestrator,
        onStartOpenSkyDive: @escaping () -> Void,
        onTryVisualDemo: @escaping () -> Void
    ) {
        self.orchestrator = orchestrator
        self.onStartOpenSkyDive = onStartOpenSkyDive
        self.onTryVisualDemo = onTryVisualDemo
    }

    public var body: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: 12) {
                    heroHeader

                    VStack(spacing: 9) {
                        apiKeyStepRow
                        screenRecordingStepRow
                        accessibilityStepRow
                        microphoneAndControlsStepRow
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 28)
                .padding(.bottom, 14)
            }

            Rectangle()
                .fill(DesignTokens.Colors.hairline)
                .frame(height: 1)

            footerBar
                .padding(.horizontal, 22)
                .padding(.vertical, 13)
                .background(DesignTokens.Colors.bgSurface.opacity(0.72))
        }
        .frame(minWidth: 500, idealWidth: 540, maxWidth: .infinity, minHeight: 620, idealHeight: 720, maxHeight: .infinity)
        .background(DesignTokens.Colors.bgPage)
        .onAppear {
            orchestrator.refreshPermissions()
            if !orchestrator.permissions.apiKeyConfigured {
                showKeyInput = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // Instant TCC refresh the moment the user switches back from System Settings.
            orchestrator.refreshPermissions()
        }
        .task {
            // Gentle 2.0s TCC polling ONLY while any core permission is still missing; stops automatically once granted.
            while !Task.isCancelled && !orchestrator.permissions.allCorePermissionsGranted {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !Task.isCancelled else { break }
                orchestrator.refreshPermissions()
            }
        }
    }

    // MARK: - Hero Header (Authentic 6-Puff Cloud-Orb Hero Mark)

    private var heroHeader: some View {
        VStack(spacing: 7) {
            SkydiveOrbView(state: .idle, size: 60, isAnimationEnabled: false)
                .allowsHitTesting(false)

            Text(L10n.t("你好，OpenSkyDive", "Meet OpenSkyDive"))
                .font(.system(size: 21, weight: .bold))
                .foregroundStyle(DesignTokens.Colors.textPrimary)

            Text(L10n.t("看屏、开口，实时操控你的 Mac", "Control your Mac by voice or text."))
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 2)
    }

    // MARK: - Step 1: Gemini API Key + Inline 1-Click Connection Test

    private var apiKeyStepRow: some View {
        let ready = orchestrator.permissions.apiKeyConfigured
        let hasDraft = !apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return stepCard(
            stepNumber: 1,
            title: L10n.t("Gemini API 密钥", "Gemini API Key"),
            subtitle: L10n.t("由本机直连 Gemini 4 Live 实时多模态服务。", "Connects directly to Gemini 4 Live from your Mac."),
            isReady: ready
        ) {
            VStack(alignment: .leading, spacing: 7) {
                if ready && !showKeyInput {
                    HStack(spacing: 8) {
                        if orchestrator.isUsingEnvironmentAPIKey {
                            Label(
                                L10n.t("环境变量已就绪 (GEMINI_API_KEY)", "Detected from GEMINI_API_KEY"),
                                systemImage: "checkmark.seal.fill"
                            )
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(DesignTokens.Colors.stateReady)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3.5)
                            .background(Capsule().fill(DesignTokens.Colors.stateReady.opacity(0.14)))
                        } else {
                            Label(
                                L10n.t("已安全保存在钥匙串", "Saved securely in Keychain"),
                                systemImage: "lock.fill"
                            )
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(DesignTokens.Colors.stateReady)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3.5)
                            .background(Capsule().fill(DesignTokens.Colors.stateReady.opacity(0.14)))
                        }

                        Spacer(minLength: 6)

                        testConnectionPillButton(enabled: true)

                        Button(L10n.t("更换", "Change")) {
                            withAnimation(DesignTokens.Motion.springSnappy) {
                                showKeyInput = true
                            }
                        }
                        .buttonStyle(.link)
                        .font(.system(size: 12, weight: .medium))
                    }
                } else {
                    HStack(spacing: 7) {
                        HStack(spacing: 5) {
                            Group {
                                if revealKey {
                                    TextField(L10n.t("粘贴 GEMINI_API_KEY…", "Paste GEMINI_API_KEY…"), text: $apiKeyDraft)
                                } else {
                                    SecureField(L10n.t("粘贴 GEMINI_API_KEY…", "Paste GEMINI_API_KEY…"), text: $apiKeyDraft)
                                }
                            }
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, design: .monospaced))
                            .onSubmit { saveKey() }

                            Button {
                                revealKey.toggle()
                            } label: {
                                Image(systemName: revealKey ? "eye.slash" : "eye")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                            }
                            .buttonStyle(.plain)
                            .help(revealKey ? L10n.t("隐藏密钥", "Hide key") : L10n.t("显示密钥", "Reveal key"))
                        }
                        .padding(.horizontal, 9)
                        .frame(height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(DesignTokens.Colors.bgSubtle)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1)
                        )

                        Button(savedFlash ? L10n.t("已保存", "Saved") : L10n.t("保存", "Save")) {
                            saveKey()
                        }
                        .buttonStyle(SkydivePrimaryButtonStyle(compact: true))
                        .opacity(hasDraft ? 1.0 : 0.45)
                        .disabled(!hasDraft)

                        testConnectionPillButton(enabled: hasDraft || ready)
                    }

                    HStack(spacing: 8) {
                        Link(destination: URL(string: "https://aistudio.google.com/apikey")!) {
                            HStack(spacing: 4) {
                                Text(L10n.t("前往 Google AI Studio 获取密钥", "Get a Gemini API key in Google AI Studio"))
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 9.5, weight: .semibold))
                            }
                            .font(.system(size: 11.5, weight: .medium))
                        }

                        Spacer()

                        if ready {
                            Button(L10n.t("完成", "Done")) {
                                withAnimation(DesignTokens.Motion.springSnappy) {
                                    showKeyInput = false
                                }
                            }
                            .buttonStyle(.link)
                            .font(.system(size: 11.5, weight: .medium))
                        }
                    }
                }

                if let status = connectionTestStatus {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: connectionTestSucceeded == true ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(connectionTestSucceeded == true ? DesignTokens.Colors.stateReady : DesignTokens.Colors.stateAbort)
                            .padding(.top, 1)
                        Text(status)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(connectionTestSucceeded == true ? DesignTokens.Colors.stateReady : DesignTokens.Colors.stateAbort)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5.5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill((connectionTestSucceeded == true ? DesignTokens.Colors.stateReady : DesignTokens.Colors.stateAbort).opacity(0.09))
                    )
                }
            }
        }
    }

    private func testConnectionPillButton(enabled: Bool) -> some View {
        Button {
            runConnectionTest()
        } label: {
            HStack(spacing: 4.5) {
                if isTestingConnection {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.72)
                } else {
                    Image(
                        systemName: connectionTestSucceeded == true
                            ? "checkmark.circle.fill"
                            : "bolt.horizontal.circle"
                    )
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(
                        connectionTestSucceeded == true
                            ? DesignTokens.Colors.stateReady
                            : DesignTokens.Colors.textPrimary
                    )
                }
                Text(isTestingConnection ? L10n.t("测试中…", "Testing…") : L10n.t("测试连接", "Test Connection"))
                    .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(DesignTokens.Colors.textPrimary)
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(DesignTokens.Colors.bgSubtle)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .opacity((!enabled || isTestingConnection) ? 0.45 : 1.0)
        .disabled(!enabled || isTestingConnection)
    }

    // MARK: - Step 2: Screen Recording + Explicit Quit & Reopen Helper

    private var screenRecordingStepRow: some View {
        let ready = orchestrator.permissions.screenRecording
        return stepCard(
            stepNumber: 2,
            title: L10n.t("屏幕录制", "Screen Recording"),
            subtitle: L10n.t("允许实时查看屏幕内容以定位界面元素。", "Lets OpenSkyDive see your screen and locate controls in apps."),
            isReady: ready
        ) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    if ready {
                        statusPill(L10n.t("已开启", "Granted"), color: DesignTokens.Colors.stateReady)
                    } else {
                        Button(L10n.t("打开系统设置", "Open System Settings")) {
                            orchestrator.requestPermission(.screenRecording)
                            orchestrator.openSystemSettings(for: .screenRecording)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button {
                            orchestrator.relaunchApp()
                        } label: {
                            HStack(spacing: 4.5) {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 10.5, weight: .semibold))
                                Text(L10n.t("退出并重新打开应用", "Quit & Reopen App"))
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                            .foregroundStyle(DesignTokens.Colors.textPrimary)
                            .padding(.horizontal, 9)
                            .frame(height: 24)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(DesignTokens.Colors.bgSubtle)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                        .help(L10n.t("开启屏幕录制开关后，重启应用使 macOS 权限立即生效", "Relaunch OpenSkyDive after toggling Screen Recording on in System Settings"))
                    }
                    Spacer()
                }

                if !ready {
                    Text(
                        L10n.t(
                            "在系统设置中开启开关后，若此处未自动变绿，请点击「退出并重新打开应用」。",
                            "After enabling the switch in System Settings, click \"Quit & Reopen App\" if macOS requires a restart."
                        )
                    )
                    .font(.system(size: 11))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: - Step 3: Accessibility / Device Control + Draggable App Icon Helper

    private var accessibilityStepRow: some View {
        let ready = orchestrator.permissions.accessibility
        return stepCard(
            stepNumber: 3,
            title: L10n.t("辅助功能 / 设备控制与数据访问", "Accessibility / Device Control and Data Access"),
            subtitle: L10n.t("允许执行点击、输入与滚动操作。", "Lets OpenSkyDive click, scroll, and type on your behalf."),
            isReady: ready
        ) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    if ready {
                        statusPill(L10n.t("已开启", "Granted"), color: DesignTokens.Colors.stateReady)
                    } else {
                        Button(L10n.t("打开系统设置", "Open System Settings")) {
                            orchestrator.requestPermission(.accessibility)
                            orchestrator.openSystemSettings(for: .accessibility)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    Spacer()
                }

                if !ready {
                    HStack(spacing: 9) {
                        SkydiveAppIconBadge(size: 28)
                            .onDrag {
                                NSItemProvider(object: Bundle.main.bundleURL as NSURL)
                            }
                            .help(
                                L10n.t(
                                    "拖入系统设置 → 辅助功能 / 设备控制列表",
                                    "Drag OpenSkyDive straight into System Settings → Accessibility / Device Control"
                                )
                            )

                        Text(
                            L10n.t(
                                "若列表中未显示，可直接将此图标拖入系统设置列表。",
                                "Not listed? Drag this icon straight into the System Settings list."
                            )
                        )
                        .font(.system(size: 11.5))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(DesignTokens.Colors.bgSubtle)
                    )
                }
            }
        }
    }

    // MARK: - Step 4: Microphone (Optional) + Hotkey & Takeover Preview

    private var microphoneAndControlsStepRow: some View {
        let ready = orchestrator.permissions.microphone
        return stepCard(
            stepNumber: 4,
            title: L10n.t("麦克风（可选）与快捷操控", "Microphone (Optional) & Quick Controls"),
            subtitle: L10n.t(
                "仅打字、扬声器播报与视觉卡片均完整可用；随时可跳过或再开启。",
                "Typing, speaker replies, and visual cards all work without a mic — skip anytime."
            ),
            isReady: ready || skippedMicrophone,
            isOptionalSkipped: skippedMicrophone && !ready
        ) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    if ready {
                        statusPill(L10n.t("已开启", "Granted"), color: DesignTokens.Colors.stateReady)
                    } else if skippedMicrophone {
                        statusPill(L10n.t("暂不开启（打字 + 视觉卡片就绪）", "Skipped (typing + cards ready)"), color: DesignTokens.Colors.textSecondary)
                        Button(L10n.t("开启语音", "Enable Voice")) {
                            skippedMicrophone = false
                            orchestrator.requestPermission(.microphone)
                        }
                        .buttonStyle(.link)
                        .font(.system(size: 12, weight: .medium))
                    } else {
                        Button(L10n.t("允许麦克风", "Allow Microphone")) {
                            orchestrator.requestPermission(.microphone)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button(L10n.t("暂不开启", "Skip for now")) {
                            withAnimation(DesignTokens.Motion.springSnappy) {
                                skippedMicrophone = true
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .padding(.horizontal, 6)
                    }
                    Spacer()
                }

                // Compact Shortcut & Safety Takeover Preview Strip
                HStack(spacing: 8) {
                    HStack(spacing: 4) {
                        KeycapChip(orchestrator.activeGlobalHotkeyLabel, compact: true)
                        Text(L10n.t("呼出", "Open"))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    Circle()
                        .fill(DesignTokens.Colors.hairline)
                        .frame(width: 3, height: 3)

                    HStack(spacing: 4) {
                        KeycapChip("Esc ×2", accent: DesignTokens.Colors.stateAbort, compact: true)
                        Text(L10n.t("急停", "Stop"))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    Circle()
                        .fill(DesignTokens.Colors.hairline)
                        .frame(width: 3, height: 3)

                    HStack(spacing: 4) {
                        Image(systemName: "computermouse")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                        Text(L10n.t("移动鼠标即接管", "Move mouse to take over"))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.9)
                    }

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(DesignTokens.Colors.bgSubtle)
                )
            }
        }
    }

    // MARK: - Smart Readiness-Aware Footer CTA

    private var missingRequiredSteps: [String] {
        var missing: [String] = []
        if !orchestrator.permissions.apiKeyConfigured {
            missing.append(L10n.t("API 密钥", "API Key"))
        }
        if !orchestrator.permissions.screenRecording {
            missing.append(L10n.t("屏幕录制", "Screen Recording"))
        }
        if !orchestrator.permissions.accessibility {
            missing.append(L10n.t("辅助功能", "Accessibility"))
        }
        return missing
    }

    private var footerBar: some View {
        let isReady = orchestrator.permissions.isReadyToStart
        let missing = missingRequiredSteps

        return HStack(spacing: 10) {
            if isReady {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(DesignTokens.Colors.stateReady)
                    Text(L10n.t("必需步骤已就绪", "All required steps ready"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(DesignTokens.Colors.stateReady)
                        .lineLimit(1)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    Capsule(style: .continuous)
                        .fill(DesignTokens.Colors.stateReady.opacity(0.12))
                )
            } else {
                HStack(spacing: 5.5) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(DesignTokens.Colors.stateWarn)
                    Text(
                        L10n.t(
                            "还差 \(missing.count) 项：\(missing.joined(separator: "、"))",
                            "\(missing.count) left: \(missing.joined(separator: ", "))"
                        )
                    )
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(DesignTokens.Colors.stateWarn)
                    .lineLimit(1)
                    .truncationMode(.tail)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    Capsule(style: .continuous)
                        .fill(DesignTokens.Colors.stateWarn.opacity(0.12))
                )
            }

            Spacer(minLength: 6)

            Button(L10n.t("播放演示", "Try Demo")) {
                onTryVisualDemo()
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .fixedSize(horizontal: true, vertical: false)

            if isReady {
                Button {
                    onStartOpenSkyDive()
                } label: {
                    Text(L10n.t("开始使用 OpenSkyDive", "Start OpenSkyDive"))
                        .fixedSize(horizontal: true, vertical: false)
                }
                .buttonStyle(SkydivePrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
            } else {
                Button {
                    onStartOpenSkyDive()
                } label: {
                    Text(L10n.t("仍要继续（受限）", "Continue Anyway (Limited)"))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                        .padding(.horizontal, 13)
                        .frame(height: 34)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(DesignTokens.Colors.bgSubtle)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1)
                        )
                        .fixedSize(horizontal: true, vertical: false)
                }
                .buttonStyle(.plain)
                .help(
                    L10n.t(
                        "先进入演示或受限模式；之后可随时在设置中补齐权限与密钥。",
                        "Enter in limited/demo mode now; you can finish permissions & API key in Settings anytime."
                    )
                )
            }
        }
    }

    // MARK: - Shared Step Card Chrome

    private func stepCard<Content: View>(
        stepNumber: Int,
        title: String,
        subtitle: String,
        isReady: Bool,
        isOptionalSkipped: Bool = false,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    Circle()
                        .fill(
                            isReady
                                ? (isOptionalSkipped ? DesignTokens.Colors.textSecondary.opacity(0.16) : DesignTokens.Colors.stateReady.opacity(0.16))
                                : DesignTokens.Colors.accentPrimary.opacity(0.12)
                        )
                        .frame(width: 22, height: 22)

                    if isReady && !isOptionalSkipped {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(DesignTokens.Colors.stateReady)
                    } else {
                        Text("\(stepNumber)")
                            .font(.system(size: 11.5, weight: .bold, design: .rounded))
                            .foregroundStyle(isOptionalSkipped ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.accentPrimary)
                    }
                }
                .padding(.top, 1)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                    Text(subtitle)
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)
            }

            content()
                .padding(.leading, 32)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(DesignTokens.Colors.bgSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(
                    isReady && !isOptionalSkipped
                        ? DesignTokens.Colors.stateReady.opacity(0.32)
                        : DesignTokens.Colors.hairline,
                    lineWidth: 1
                )
        )
    }

    private func statusPill(_ title: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 3.5)
        .background(Capsule().fill(color.opacity(0.12)))
    }

    // MARK: - Actions

    private func saveKey() {
        let trimmed = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        orchestrator.saveAPIKey(trimmed)
        apiKeyDraft = ""
        savedFlash = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 850_000_000)
            savedFlash = false
            if orchestrator.permissions.apiKeyConfigured {
                withAnimation(DesignTokens.Motion.springSnappy) {
                    showKeyInput = false
                }
            }
        }
    }

    private func runConnectionTest() {
        isTestingConnection = true
        connectionTestStatus = nil
        connectionTestSucceeded = nil
        let trimmedDraft = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)

        Task {
            let clock = ContinuousClock()
            let start = clock.now
            let result: Result<String, Error>
            if !trimmedDraft.isEmpty {
                result = await orchestrator.testAPIKeyConnection(trimmedDraft)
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
                    "\(message)（握手 \(latencyMs) ms）",
                    "\(message) (\(latencyMs) ms)"
                )
            case .failure(let error):
                connectionTestSucceeded = false
                connectionTestStatus = error.localizedDescription
            }
        }
    }
}
