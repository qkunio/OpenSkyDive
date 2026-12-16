import AppKit
import OpenSkyDiveCore
import SwiftUI

/// Dual-Mode OpenAI Skydive Top-Center Floating HUD (Auto-localized via `L10n`: Simplified Chinese / English):
/// - **Mode A (`expandedBar`)**: Full-pill sky-blue liquid glass (Light) / charcoal frosted glass (Dark) bar,
///   mini 7-lobe Cloud-Orb, immediately editable text field, live 4-bar Mic waveform / mute button, solid circular Stop (`■`),
///   `•••` quick menu, hover `×` minimize, attached dynamic status sub-pill, and gentle first-run welcome card.
/// - **Mode B (`compactOrb`)**: Exact `v2_orb_listening.png` / `v2_acting_pill.png` look — 44×44pt glowing 7-lobe Cloud-Orb
///   perched atop a crisp frosted pill `[Listening | Working | <Task>] [● ■]`.
///
/// Uses macOS 15 native `.ultraThinMaterial` inside `RoundedRectangle` for razor-sharp edges
/// with ZERO 1px vertical backdrop edge lines, modest top padding (`8pt`), generous side/bottom shadow padding (`24pt`),
/// and `.onGeometryChange` size reporting so `FloatingHUDPanel` always pins the top edge cleanly below the menu bar & notch.
public struct FloatingHUDView: View {
    @Bindable public var orchestrator: OpenSkyDiveOrchestrator

    public let onRequestTextFocus: () -> Void
    public let onMinimize: () -> Void
    public let onOpenSettings: () -> Void
    public let onOpenOnboarding: () -> Void
    public let onLayoutChanged: () -> Void
    public let onContentSizeChanged: (CGSize) -> Void

    @State private var draftCommand: String = ""
    @State private var isBarHovered: Bool = false
    @State private var isCompactHovered: Bool = false
    @FocusState private var isTextFieldFocused: Bool
    @Environment(\.colorScheme) private var colorScheme

    public init(
        orchestrator: OpenSkyDiveOrchestrator,
        onRequestTextFocus: @escaping () -> Void = {},
        onMinimize: @escaping () -> Void = {},
        onOpenSettings: @escaping () -> Void = {},
        onOpenOnboarding: @escaping () -> Void = {},
        onLayoutChanged: @escaping () -> Void = {},
        onContentSizeChanged: @escaping (CGSize) -> Void = { _ in }
    ) {
        self.orchestrator = orchestrator
        self.onRequestTextFocus = onRequestTextFocus
        self.onMinimize = onMinimize
        self.onOpenSettings = onOpenSettings
        self.onOpenOnboarding = onOpenOnboarding
        self.onLayoutChanged = onLayoutChanged
        self.onContentSizeChanged = onContentSizeChanged
    }

    private var orbState: SkydiveOrbState {
        switch orchestrator.lifecycleState {
        case .idle:
            return orchestrator.isDemoPreviewRunning ? .working : .idle
        case .connecting:
            return .connecting
        case .listening, .speaking:
            return .listening
        case .thinking, .acting, .guiding:
            return .working
        case .awaitingConfirmation:
            return .confirming
        case .yielded:
            return .paused
        case .aborted:
            return .paused
        case .error:
            return .error
        }
    }

    private var isTaskActive: Bool {
        orchestrator.lifecycleState.isSessionActive || orchestrator.isDemoPreviewRunning
    }

    private var isMicActivelyListening: Bool {
        !orchestrator.isMicMuted && orchestrator.lifecycleState.isSessionActive
    }

    private var liveAudioLevel: Double {
        Double(max(orchestrator.inputAudioLevel, orchestrator.outputAudioLevel))
    }

    private var shouldShowStatusSubPill: Bool {
        if orchestrator.lifecycleState == .error {
            return true
        }
        return isTaskActive
    }

    private var subPillDisplayText: String {
        if orchestrator.lifecycleState == .error, let err = orchestrator.lastErrorMessage, !err.isEmpty {
            return String(err.prefix(58))
        }
        let label = orchestrator.dynamicTaskLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        if !label.isEmpty {
            return label
        }
        switch orchestrator.lifecycleState {
        case .connecting: return L10n.t("连接中…", "Connecting...")
        case .listening: return L10n.t("聆听中", "Listening")
        case .speaking: return L10n.t("播报中", "Speaking")
        case .thinking, .acting, .guiding: return L10n.t("处理中", "Working")
        case .yielded: return L10n.t("已暂停 · 你正在控制", "Paused — you have control")
        case .awaitingConfirmation: return L10n.t("等待确认", "Waiting for confirmation")
        case .aborted: return L10n.t("已停止", "Stopped")
        case .error: return L10n.t("连接异常", "Connection error")
        case .idle: return orchestrator.isDemoPreviewRunning ? L10n.t("交互演示", "Visual Demo") : L10n.t("待命", "Ready")
        }
    }

    public var body: some View {
        VStack(spacing: 10) {
            Group {
                switch orchestrator.hudMode {
                case .expandedBar:
                    expandedCommandBarSection
                case .compactOrb:
                    compactVoiceHUD
                }
            }
            .animation(DesignTokens.Motion.springSnappy, value: orchestrator.hudMode)

            // Gentle first-run Welcome Card right beneath the HUD (fades away on first command or hover ×)
            if orchestrator.hudMode == .expandedBar
                && orchestrator.shouldShowWelcomeCard
                && !isTaskActive
                && orchestrator.lifecycleState != .error {
                FirstRunWelcomeCard(
                    onSelectPrompt: { prompt in
                        orchestrator.dismissWelcomeCard()
                        submitCommandText(prompt)
                    },
                    onTryDemo: {
                        orchestrator.dismissWelcomeCard()
                        orchestrator.triggerDemoPreview()
                    },
                    onDismiss: {
                        orchestrator.dismissWelcomeCard()
                    }
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        // Asymmetric transparent shadow padding: modest 8pt top (shadows fall downward y:+8; keeps bar 12pt below menu bar)
        // and generous 24pt left/right/bottom so drop shadows and hover `×` badges NEVER clip.
        .padding(.top, FloatingHUDPanel.LayoutMetrics.topPadding)
        .padding(.bottom, FloatingHUDPanel.LayoutMetrics.bottomPadding)
        .padding(.horizontal, FloatingHUDPanel.LayoutMetrics.horizontalPadding)
        .fixedSize()
        .onGeometryChange(for: CGSize.self) { proxy in
            proxy.size
        } action: { _, newSize in
            onContentSizeChanged(newSize)
        }
        // Always top-aligned inside the NSPanel so content NEVER shifts upward or vertically centers on resize.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear {
            scheduleLayoutRefresh()
        }
        .onChange(of: orchestrator.hudMode) { _, newMode in
            scheduleLayoutRefresh()
            if newMode == .expandedBar {
                onRequestTextFocus()
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 50_000_000)
                    isTextFieldFocused = true
                }
            } else {
                isTextFieldFocused = false
            }
        }
        .onChange(of: orchestrator.lifecycleState) { _, _ in
            scheduleLayoutRefresh()
        }
        .onChange(of: orchestrator.dynamicTaskLabel) { _, _ in
            scheduleLayoutRefresh()
        }
        .onChange(of: orchestrator.lastErrorMessage) { _, _ in
            scheduleLayoutRefresh()
        }
        .onChange(of: orchestrator.shouldShowWelcomeCard) { _, _ in
            scheduleLayoutRefresh()
        }
        .onChange(of: orchestrator.hasDismissedWelcomeCard) { _, _ in
            scheduleLayoutRefresh()
        }
        .onChange(of: orchestrator.isDemoPreviewRunning) { _, _ in
            scheduleLayoutRefresh()
        }
    }

    private func scheduleLayoutRefresh() {
        onLayoutChanged()
        Task { @MainActor in
            onLayoutChanged()
        }
    }

    // MARK: - Mode A: Expanded Command Bar

    private var expandedCommandBarSection: some View {
        VStack(spacing: 6) {
            ZStack(alignment: .topLeading) {
                expandedBarPill

                // Subtle hover `×` minimize button (minimizes without quitting)
                Button(action: onMinimize) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(colorScheme == .dark ? Color.white : Color(red: 0.08, green: 0.14, blue: 0.24))
                        .frame(width: 18, height: 18)
                        .background(
                            Circle()
                                .fill(colorScheme == .dark ? Color(red: 0.20, green: 0.22, blue: 0.27) : Color.white.opacity(0.92))
                        )
                        .overlay(
                            Circle()
                                .strokeBorder(DesignTokens.Colors.pillBorder, lineWidth: 0.8)
                        )
                        .shadow(color: Color.black.opacity(0.18), radius: 4, x: 0, y: 1.5)
                }
                .buttonStyle(.plain)
                .offset(x: -5, y: -5)
                .opacity(isBarHovered ? 1.0 : 0.0)
                .scaleEffect(isBarHovered ? 1.0 : 0.82)
                .animation(.easeOut(duration: 0.14), value: isBarHovered)
                .help(L10n.t("最小化 OpenSkyDive（按 ⌃Space 随时呼出）", "Minimize OpenSkyDive (⌃Space to bring back)"))
            }
            .onHover { isBarHovered = $0 }

            // Dynamic Status Sub-Pill centered 6pt underneath whenever active / paused / error
            if shouldShowStatusSubPill {
                dynamicStatusSubPill
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private var expandedBarPill: some View {
        HStack(spacing: 10) {
            // Left: Mini animated 7-lobe Cloud-Orb (click toggles Compact Voice Orb mode)
            Button {
                orchestrator.setHUDMode(.compactOrb)
                if !orchestrator.lifecycleState.isSessionActive && orchestrator.permissions.apiKeyConfigured {
                    Task {
                        if orchestrator.isMicMuted {
                            await orchestrator.toggleMicMute()
                        }
                        await orchestrator.startSession()
                    }
                }
            } label: {
                SkydiveOrbView(state: orbState, size: 24, audioLevel: liveAudioLevel)
                    .frame(width: 30, height: 30)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(L10n.t("切换为紧凑云球语音模式", "Switch to compact Voice Orb mode"))

            // Center: Immediately visible, live editable input field
            ZStack(alignment: .leading) {
                if draftCommand.isEmpty {
                    Text(L10n.t("说话或输入指令…", "Talk or type"))
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundStyle(DesignTokens.Colors.hudSkyPlaceholder)
                        .allowsHitTesting(false)
                }
                TextField("", text: $draftCommand)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(DesignTokens.Colors.hudSkyText)
                    .focused($isTextFieldFocused)
                    .onSubmit {
                        submitDraftCommand()
                    }
                    .onExitCommand {
                        if !draftCommand.isEmpty {
                            draftCommand = ""
                        } else {
                            isTextFieldFocused = false
                        }
                    }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .simultaneousGesture(
                TapGesture().onEnded {
                    onRequestTextFocus()
                    isTextFieldFocused = true
                }
            )
            .onChange(of: isTextFieldFocused) { _, focused in
                if focused {
                    onRequestTextFocus()
                }
            }

            // Right Controls: Mic / 4-bar Live Waveform + Solid Circular Stop (■) + Overflow (•••)
            HStack(spacing: 6) {
                micWaveformButton

                if isTaskActive {
                    solidCircularStopButton(diameter: 32, squareSize: 10)
                        .transition(.scale(scale: 0.7).combined(with: .opacity))
                }

                overflowMenuButton
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 9)
        .frame(width: DesignTokens.Geometry.expandedBarWidth, height: DesignTokens.Geometry.expandedBarHeight)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 25, style: .continuous)
                    .fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 25, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [DesignTokens.Colors.hudSkyGlassTop, DesignTokens.Colors.hudSkyGlassBottom],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            }
        )
        .overlay(
            // Crisp specular inner rim + outer sky-blue glass ring (RoundedRectangle avoids Capsule tangent ticks!)
            ZStack {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .inset(by: 1.0)
                    .strokeBorder(DesignTokens.Colors.specularRim.opacity(colorScheme == .dark ? 0.22 : 0.72), lineWidth: 1.0)
                RoundedRectangle(cornerRadius: 25, style: .continuous)
                    .strokeBorder(DesignTokens.Colors.hudSkyBorder, lineWidth: 1.15)
            }
        )
        .shadow(color: DesignTokens.Colors.hudShadow, radius: 18, x: 0, y: 8)
    }

    private var micWaveformButton: some View {
        let iconTint: Color = {
            if orchestrator.isMicMuted {
                return DesignTokens.Colors.hudSkyText.opacity(0.46)
            }
            if isMicActivelyListening {
                return colorScheme == .dark ? Color(red: 0.36, green: 0.82, blue: 1.0) : Color(red: 0.04, green: 0.32, blue: 0.85)
            }
            return DesignTokens.Colors.hudSkyText.opacity(0.82)
        }()

        return Button {
            handleMicButtonTap()
        } label: {
            ZStack {
                if isMicActivelyListening {
                    LiveWaveformBarsView(
                        audioLevel: liveAudioLevel,
                        isActive: true,
                        tint: iconTint
                    )
                } else {
                    Image(systemName: orchestrator.isMicMuted ? "mic.slash" : "mic")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(iconTint)
                }
            }
            .frame(width: 32, height: 32)
            .background(
                Circle()
                    .fill(
                        isMicActivelyListening
                            ? iconTint.opacity(0.14)
                            : DesignTokens.Colors.hudSkyText.opacity(0.06)
                    )
            )
        }
        .buttonStyle(.plain)
        .help(
            isMicActivelyListening
                ? L10n.t("静音麦克风并保持输入 (⌘D)", "Mute voice & stay in typing mode (⌘D)")
                : L10n.t("开启实时语音聆听 (⌘D)", "Start voice listening (⌘D)")
        )
    }

    private func solidCircularStopButton(diameter: CGFloat, squareSize: CGFloat) -> some View {
        let circleFill: Color = colorScheme == .dark ? Color.white : Color(red: 0.08, green: 0.09, blue: 0.12)
        let squareFill: Color = colorScheme == .dark ? Color(red: 0.08, green: 0.09, blue: 0.12) : Color.white

        return Button {
            Task { await orchestrator.stopCurrentTask() }
        } label: {
            ZStack {
                Circle()
                    .fill(circleFill)
                    .frame(width: diameter, height: diameter)
                RoundedRectangle(cornerRadius: max(2, squareSize * 0.22), style: .continuous)
                    .fill(squareFill)
                    .frame(width: squareSize, height: squareSize)
            }
        }
        .buttonStyle(.plain)
        .help(L10n.t("停止当前任务 (Esc×2)", "Stop current task (Esc ×2)"))
    }

    private var overflowMenuButton: some View {
        Menu {
            Button(L10n.t("设置…", "Settings…")) {
                onOpenSettings()
            }

            Divider()

            Menu(L10n.t("操作速度", "Action Speed")) {
                ForEach(ActionSpeed.allCases) { speed in
                    Button {
                        orchestrator.setActionSpeed(speed)
                    } label: {
                        HStack {
                            Text(speed.displayName)
                            if orchestrator.actionSpeed == speed {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            }

            Menu(L10n.t("模型速度", "Model Speed")) {
                ForEach(ModelSpeed.allCases) { speed in
                    Button {
                        Task { await orchestrator.setModelSpeed(speed) }
                    } label: {
                        HStack {
                            Text(speed.displayName)
                            if orchestrator.modelSpeed == speed {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            }

            Divider()

            Button(L10n.t("清除屏幕标注", "Clear Drawings")) {
                orchestrator.clearAllOverlays()
            }
            .disabled(!orchestrator.overlayState.hasAnyOverlays)

            Button(
                orchestrator.isDemoPreviewRunning
                    ? L10n.t("停止交互演示", "Stop Visual Demo")
                    : L10n.t("播放交互演示", "Try Visual Demo")
            ) {
                orchestrator.triggerDemoPreview()
            }

            Button(L10n.t("权限与引导…", "Onboarding & Permissions…")) {
                onOpenOnboarding()
            }

            Divider()

            Button(L10n.t("退出 OpenSkyDive", "Quit OpenSkyDive")) {
                NSApp.terminate(nil)
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13.5, weight: .bold))
                .foregroundStyle(DesignTokens.Colors.hudSkyText.opacity(0.78))
                .frame(width: 28, height: 28)
                .background(
                    Circle()
                        .fill(DesignTokens.Colors.hudSkyText.opacity(0.06))
                )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L10n.t("更多选项与设置", "More options & Settings"))
    }

    private var dynamicStatusSubPill: some View {
        let isError = orchestrator.lifecycleState == .error
        let isPaused = orchestrator.lifecycleState == .yielded

        return HStack(spacing: 8) {
            if isError {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(DesignTokens.Colors.stateAbort)
            } else if isPaused {
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(DesignTokens.Colors.stateWarn)
            } else {
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 6.5, height: 6.5)
            }

            Text(subPillDisplayText)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(isError ? DesignTokens.Colors.stateAbort : DesignTokens.Colors.textPrimary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

            if isPaused {
                Button {
                    Task { await orchestrator.resumeFromYield() }
                } label: {
                    Text(L10n.t("继续", "Resume"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(DesignTokens.Colors.accentPrimary))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 28)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(DesignTokens.Colors.pillGlassTint)
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    isError ? DesignTokens.Colors.stateAbort.opacity(0.45) : DesignTokens.Colors.pillBorder,
                    lineWidth: 0.9
                )
        )
        .shadow(color: DesignTokens.Colors.hudShadow.opacity(0.65), radius: 10, x: 0, y: 4)
    }

    // MARK: - Mode B: Compact Voice-First HUD (`Cloud-Orb + Status Pill`)

    private var compactVoiceHUD: some View {
        VStack(spacing: -5) {
            // Top: Iconic 44×44pt glowing 7-lobe Cloud-Orb perched right atop the frosted status pill
            ZStack(alignment: .topLeading) {
                Button {
                    expandBackToTypingBar()
                } label: {
                    SkydiveOrbView(
                        state: orbState,
                        size: DesignTokens.Geometry.compactOrbSize,
                        audioLevel: liveAudioLevel
                    )
                }
                .buttonStyle(.plain)
                .help(L10n.t("点击展开输入框或更多选项", "Click to type or open options"))

                // Subtle hover `×` minimize
                Button(action: onMinimize) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                        .frame(width: 17, height: 17)
                        .background(Circle().fill(DesignTokens.Colors.bgSurface.opacity(0.94)))
                        .overlay(Circle().strokeBorder(DesignTokens.Colors.pillBorder, lineWidth: 0.75))
                        .shadow(color: Color.black.opacity(0.18), radius: 3, x: 0, y: 1)
                }
                .buttonStyle(.plain)
                .offset(x: -14, y: 2)
                .opacity(isCompactHovered ? 1.0 : 0.0)
                .animation(.easeOut(duration: 0.14), value: isCompactHovered)
                .help(L10n.t("最小化 OpenSkyDive", "Minimize OpenSkyDive"))
            }
            .zIndex(2)

            // Bottom: Crisp frosted status pill `[Listening | Working | <Task>] [● ■]`
            HStack(spacing: 8) {
                Button {
                    expandBackToTypingBar()
                } label: {
                    Text(subPillDisplayText)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(
                            orchestrator.lifecycleState == .error
                                ? DesignTokens.Colors.stateAbort
                                : DesignTokens.Colors.textPrimary
                        )
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .buttonStyle(.plain)
                .help(L10n.t("点击展开「说话或输入指令…」悬浮栏", "Click to expand Talk or type bar"))

                if orchestrator.lifecycleState == .yielded {
                    Button {
                        Task { await orchestrator.resumeFromYield() }
                    } label: {
                        Text(L10n.t("继续", "Resume"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(DesignTokens.Colors.accentPrimary))
                    }
                    .buttonStyle(.plain)
                }

                solidCircularStopButton(diameter: 20, squareSize: 7)
            }
            .padding(.leading, 13)
            .padding(.trailing, 7)
            .frame(height: 30)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .fill(.ultraThinMaterial)
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .fill(DesignTokens.Colors.pillGlassTint)
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(DesignTokens.Colors.pillBorder, lineWidth: 1)
            )
            .shadow(color: DesignTokens.Colors.hudShadow, radius: 14, x: 0, y: 6)
            .zIndex(1)
        }
        .onHover { isCompactHovered = $0 }
    }

    // MARK: - Helpers & Actions

    private var statusDotColor: Color {
        switch orchestrator.lifecycleState {
        case .listening: return DesignTokens.Colors.stateSee
        case .thinking, .acting, .guiding: return DesignTokens.Colors.stateAct
        case .awaitingConfirmation: return DesignTokens.Colors.stateWarn
        case .connecting: return DesignTokens.Colors.stateIdle
        default: return DesignTokens.Colors.stateSee
        }
    }

    private func expandBackToTypingBar() {
        orchestrator.setHUDMode(.expandedBar)
        onRequestTextFocus()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 50_000_000)
            isTextFieldFocused = true
        }
    }

    private func handleMicButtonTap() {
        orchestrator.refreshPermissions()
        if !orchestrator.permissions.apiKeyConfigured {
            onOpenOnboarding()
            return
        }
        Task {
            await orchestrator.toggleInputMode()
        }
    }

    private func submitDraftCommand() {
        let trimmed = draftCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        draftCommand = ""
        submitCommandText(trimmed)
    }

    private func submitCommandText(_ text: String) {
        orchestrator.refreshPermissions()
        if !orchestrator.permissions.apiKeyConfigured {
            onOpenOnboarding()
            return
        }
        Task {
            await orchestrator.sendTextCommand(text)
        }
    }
}

// MARK: - Gentle First-Run Welcome Card (Dismissible Floating Card Right Below HUD)

private struct FirstRunWelcomeCard: View {
    let onSelectPrompt: (String) -> Void
    let onTryDemo: () -> Void
    let onDismiss: () -> Void

    @State private var isHovered: Bool = false

    private var examplePrompts: [(icon: String, text: String)] {
        [
            (
                "plus.forwardslash.minus",
                L10n.t("打开计算器算一下 42 × 18", "Open Calculator and compute 42 × 18")
            ),
            (
                "moon.stars",
                L10n.t("教我在系统设置里打开深色模式", "Show me where Dark Mode is in Settings")
            )
        ]
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(L10n.t("试试直接说或输入", "Try asking or typing"))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer()
                    Button(action: onTryDemo) {
                        HStack(spacing: 4) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(L10n.t("播放交互演示", "Visual Demo"))
                                .font(.system(size: 11.5, weight: .semibold))
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .foregroundStyle(DesignTokens.Colors.accentPrimary)
                    }
                    .buttonStyle(.plain)
                }

                VStack(spacing: 6) {
                    ForEach(examplePrompts, id: \.text) { item in
                        Button {
                            onSelectPrompt(item.text)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: item.icon)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(DesignTokens.Colors.accentPrimary)
                                    .frame(width: 18)
                                Text(L10n.isChinese ? "「\(item.text)」" : "\"\(item.text)\"")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                                    .lineLimit(1)
                                Spacer(minLength: 8)
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(DesignTokens.Colors.textPrimary.opacity(0.045))
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(14)
            .frame(width: 412)
            .fixedSize(horizontal: false, vertical: true)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(.ultraThinMaterial)
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(DesignTokens.Colors.pillGlassTint)
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(DesignTokens.Colors.pillBorder, lineWidth: 1)
            )
            .shadow(color: DesignTokens.Colors.hudShadow.opacity(0.8), radius: 16, x: 0, y: 8)

            // Hover upper-left circular `×` close button
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(Color(red: 0.12, green: 0.13, blue: 0.16).opacity(0.88)))
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.9))
                    .shadow(color: Color.black.opacity(0.22), radius: 4, x: 0, y: 1.5)
            }
            .buttonStyle(.plain)
            .offset(x: -7, y: -7)
            .zIndex(2)
            .opacity(isHovered ? 1.0 : 0.0)
            .animation(.easeOut(duration: 0.14), value: isHovered)
            .help(L10n.t("关闭引导提示", "Dismiss tips"))
        }
        .onHover { isHovered = $0 }
    }
}
