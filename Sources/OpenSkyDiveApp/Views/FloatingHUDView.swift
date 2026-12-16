import AppKit
import OpenSkyDiveCore
import SwiftUI

/// Authentic 3-State OpenAI Skydive Floating HUD + Full-Duplex Gemini Live Presence:
/// - **State A (Idle Disconnected Bar):** Slim `352×44pt` neutral frosted Liquid Glass capsule
///   (`Control computer` / `操控这台 Mac`) + single Mic button on the right (hover reveals `×` minimize & subtle `•••`).
/// - **State B (Active Expanded Bar — `Talk or type`):** Smoothly transitions to iridescent sky-blue/periwinkle
///   Liquid Glass (`368×44pt`), live typing alongside voice, right controls ONLY: 4-bar `SkydiveWaveformView`
///   (or `mic.slash` + neutral-cool tint when muted while connected), solid circular Stop (`■`), and subtle fold toggle.
/// - **State C (Compact Cloud-Orb HUD):** `46pt` 6-puff luminous `SkydiveOrbView` perched `-5pt` atop frosted
///   Liquid Glass status capsule (`VisionLiveIndicatorDot` + crisp status/task label + context-aware Stop/Start/Unmute).
///
/// Also hosts the frosted-glass Live Caption chip (`latestTranscript`), collapsible Transcript/Telemetry drawer,
/// always-visible actionable Notice/Error recovery pill, and dismissible first-run Welcome Card.
public struct FloatingHUDView: View {
    @Bindable public var orchestrator: OpenSkyDiveOrchestrator

    public let onRequestTextFocus: () -> Void
    public let onYieldTextFocus: () -> Void
    public let onMinimize: () -> Void
    public let onOpenSettings: () -> Void
    public let onOpenOnboarding: () -> Void
    public let onLayoutChanged: () -> Void
    public let onContentSizeChanged: (CGSize) -> Void

    @State private var draftCommand: String = ""
    @State private var isSubmittingCommand: Bool = false
    @State private var isTogglingVoice: Bool = false
    @State private var isBarHovered: Bool = false
    @State private var isCompactHovered: Bool = false
    @State private var isMicHovered: Bool = false
    @State private var isDrawerIconHovered: Bool = false
    @State private var isFoldHovered: Bool = false
    @State private var isDrawerExpanded: Bool = false
    @State private var drawerTab: DrawerTab = .transcript
    @State private var visibleCaption: TranscriptSnippet?
    @State private var captionDismissTask: Task<Void, Never>?
    @State private var dismissedErrorMessage: String?

    @FocusState private var isTextFieldFocused: Bool
    @Environment(\.colorScheme) private var colorScheme

    private enum DrawerTab: String, CaseIterable {
        case transcript
        case telemetry
    }

    public init(
        orchestrator: OpenSkyDiveOrchestrator,
        onRequestTextFocus: @escaping () -> Void = {},
        onYieldTextFocus: @escaping () -> Void = {},
        onMinimize: @escaping () -> Void = {},
        onOpenSettings: @escaping () -> Void = {},
        onOpenOnboarding: @escaping () -> Void = {},
        onLayoutChanged: @escaping () -> Void = {},
        onContentSizeChanged: @escaping (CGSize) -> Void = { _ in }
    ) {
        self.orchestrator = orchestrator
        self.onRequestTextFocus = onRequestTextFocus
        self.onYieldTextFocus = onYieldTextFocus
        self.onMinimize = onMinimize
        self.onOpenSettings = onOpenSettings
        self.onOpenOnboarding = onOpenOnboarding
        self.onLayoutChanged = onLayoutChanged
        self.onContentSizeChanged = onContentSizeChanged
    }

    // MARK: - 10-State Full-Duplex Visual Presence Mapping

    private var isTaskActive: Bool {
        orchestrator.lifecycleState.isSessionActive || orchestrator.isDemoPreviewRunning
    }

    private var isMutedWhileConnected: Bool {
        !orchestrator.isDemoPreviewRunning
            && orchestrator.lifecycleState.isSessionActive
            && (orchestrator.isMicMuted || orchestrator.isOutputOnlyAudio)
    }

    private var isMicActivelyListening: Bool {
        let pttBlocked = (orchestrator.voiceInputMode == .pushToTalk && !orchestrator.isPushToTalkPressed)
        return orchestrator.lifecycleState.isSessionActive
            && !orchestrator.isMicMuted
            && !orchestrator.isOutputOnlyAudio
            && !pttBlocked
            && orchestrator.lifecycleState != .yielded
    }

    private var isVoiceBarActiveTint: Bool {
        isTaskActive && !isMutedWhileConnected
    }

    private var isSpeakingActive: Bool {
        orchestrator.lifecycleState == .speaking || orchestrator.isModelSpeaking
    }

    private var orbState: SkydiveOrbState {
        if orchestrator.isDemoPreviewRunning {
            return .working
        }
        switch orchestrator.lifecycleState {
        case .idle:
            return .idle
        case .connecting:
            return .connecting
        case .speaking:
            return .speaking
        case .listening:
            if orchestrator.isModelSpeaking {
                return .speaking
            }
            if orchestrator.isMicMuted || orchestrator.isOutputOnlyAudio {
                return .muted
            }
            return .listening
        case .thinking, .acting, .guiding:
            if orchestrator.isModelSpeaking {
                return .speaking
            }
            return .working
        case .awaitingConfirmation:
            return .confirming
        case .yielded:
            return .yielded
        case .aborted:
            return .paused
        case .error:
            return .error
        }
    }

    private var statusDisplayText: String {
        if orchestrator.isDemoPreviewRunning {
            let label = orchestrator.dynamicTaskLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            return label.isEmpty ? L10n.t("交互演示", "Visual Demo") : label
        }

        if isSpeakingActive {
            return L10n.t("播报中", "Speaking")
        }

        if orchestrator.lifecycleState == .listening && isMutedWhileConnected {
            return orchestrator.isOutputOnlyAudio
                ? L10n.t("仅播报语音", "Audio output only")
                : L10n.t("麦克风已静音", "Mic muted")
        }

        let label = orchestrator.dynamicTaskLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        if !label.isEmpty {
            return label
        }
        return orchestrator.lifecycleState.defaultTaskLabel
    }

    private var hasDrawerContent: Bool {
        !orchestrator.transcriptHistory.isEmpty || !orchestrator.telemetryHistory.isEmpty
    }

    /// Suppress the HUD live caption strip whenever any floating `overlay_text_card` is on screen
    /// or the full Transcript/Activity drawer is expanded, eliminating duplicate stacked text boxes.
    private var shouldShowLiveCaption: Bool {
        visibleCaption != nil
            && !isDrawerExpanded
            && orchestrator.overlayState.textCards.isEmpty
    }

    private var activeNoticeBanner: (message: String, action: NoticeRecoveryAction?, isError: Bool)? {
        if let notice = orchestrator.nonFatalNotice?.trimmingCharacters(in: .whitespacesAndNewlines),
           !notice.isEmpty {
            return (notice, orchestrator.nonFatalNoticeAction, orchestrator.lifecycleState == .error)
        }
        if let err = orchestrator.lastErrorMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
           !err.isEmpty,
           dismissedErrorMessage != err {
            let inferredAction: NoticeRecoveryAction? = (orchestrator.lifecycleState == .error) ? .retrySession : nil
            return (err, inferredAction, true)
        }
        return nil
    }

    // MARK: - Root Body

    public var body: some View {
        // Top-anchored transparent canvas overlay guarantees content ALWAYS sits at exact `y == topPadding`
        // and grows strictly downward without NSHostingView ever centering/clipping the top capsule.
        Color.clear
            .overlay(alignment: .top) {
                hudContentStack
                    .padding(.top, FloatingHUDPanel.LayoutMetrics.topPadding)
                    .padding(.bottom, FloatingHUDPanel.LayoutMetrics.bottomPadding)
                    .padding(.horizontal, FloatingHUDPanel.LayoutMetrics.horizontalPadding)
                    .fixedSize()
                    .onGeometryChange(for: CGSize.self) { proxy in
                        proxy.size
                    } action: { _, newSize in
                        onContentSizeChanged(newSize)
                    }
            }
            .ignoresSafeArea()
            .onChange(of: orchestrator.hudMode) { _, newMode in
                if newMode == .compactOrb {
                    isTextFieldFocused = false
                }
            }
            .onChange(of: orchestrator.latestTranscript) { _, newSnippet in
                handleTranscriptUpdate(newSnippet)
            }
            .onChange(of: orchestrator.isModelSpeaking) { oldVal, newVal in
                if oldVal && !newVal, let caption = visibleCaption, caption.role == .assistant {
                    scheduleCaptionAutoFade(delaySeconds: 3.5)
                }
            }
            .onChange(of: orchestrator.bargeInEventCount) { _, _ in
                // Instant visual barge-in feedback: clear interrupted assistant caption immediately
                if visibleCaption?.role == .assistant {
                    captionDismissTask?.cancel()
                    withAnimation(.easeOut(duration: 0.14)) {
                        visibleCaption = nil
                    }
                }
            }
            .onChange(of: orchestrator.lastErrorMessage) { _, newErr in
                if newErr != dismissedErrorMessage {
                    dismissedErrorMessage = nil
                }
            }
            .onChange(of: orchestrator.lifecycleState.isSessionActive) { _, active in
                if !active {
                    captionDismissTask?.cancel()
                    withAnimation(.easeOut(duration: 0.18)) {
                        visibleCaption = nil
                    }
                }
            }
            .onDisappear {
                captionDismissTask?.cancel()
                captionDismissTask = nil
            }
    }

    private var hudContentStack: some View {
        VStack(spacing: 8) {
            Group {
                switch orchestrator.hudMode {
                case .expandedBar:
                    expandedCommandBarSection
                case .compactOrb:
                    compactVoiceHUD
                }
            }
            .animation(DesignTokens.Motion.skydiveMorphSpring, value: orchestrator.hudMode)
            .animation(DesignTokens.Motion.skydiveMorphSpring, value: isTaskActive)
            .animation(DesignTokens.Motion.skydiveCrossfade, value: isMutedWhileConnected)

            // Always-visible actionable Error / Non-Fatal Notice recovery pill (NEVER gated behind lifecycleState == .error!)
            if let banner = activeNoticeBanner {
                noticeBannerPill(
                    message: banner.message,
                    action: banner.action,
                    isError: banner.isError
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            // Sleek frosted-glass Live Caption chip (completely suppressed whenever any overlay_text_card
            // is visible on screen or the full Transcript/Activity drawer is expanded)
            if let caption = visibleCaption, shouldShowLiveCaption {
                liveCaptionChip(snippet: caption)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            // Collapsible Transcript & Telemetry Glass Drawer
            if isDrawerExpanded {
                collapsibleActivityDrawer
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            // Gentle first-run Welcome Card right beneath the idle bar
            if orchestrator.hudMode == .expandedBar
                && orchestrator.shouldShowWelcomeCard
                && !isTaskActive
                && activeNoticeBanner == nil {
                FirstRunWelcomeCard(
                    onSelectPrompt: { prompt in
                        orchestrator.dismissWelcomeCard()
                        submitCommandText(prompt, clearDraftOnAccept: false)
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
        .animation(DesignTokens.Motion.skydiveMorphSpring, value: isDrawerExpanded)
        .animation(DesignTokens.Motion.skydiveCrossfade, value: visibleCaption?.id)
        .animation(DesignTokens.Motion.skydiveCrossfade, value: orchestrator.overlayState.textCards.isEmpty)
        .animation(DesignTokens.Motion.skydiveCrossfade, value: activeNoticeBanner?.message)
    }

    // MARK: - State A (Idle Bar) & State B (Active `Talk or type` Bar)

    private var expandedCommandBarSection: some View {
        ZStack(alignment: .topLeading) {
            expandedBarCapsule
                .contextMenu { hudContextMenuItems }

            // Subtle hover top-left circular `×` minimize button (minimizes without quitting)
            Button(action: onMinimize) {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(colorScheme == .dark ? Color.white : Color(red: 0.10, green: 0.14, blue: 0.22))
                    .frame(width: 18, height: 18)
                    .background(
                        Circle()
                            .fill(colorScheme == .dark ? Color(red: 0.20, green: 0.22, blue: 0.27) : Color.white.opacity(0.94))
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
            .allowsHitTesting(isBarHovered)
            .help(L10n.t("最小化 OpenSkyDive（按 \(orchestrator.activeGlobalHotkeyLabel) 随时呼出）", "Minimize OpenSkyDive (\(orchestrator.activeGlobalHotkeyLabel) to reopen)"))
        }
        .onHover { isBarHovered = $0 }
    }

    @ViewBuilder
    private var expandedBarCapsule: some View {
        let barWidth = isTaskActive ? DesignTokens.Geometry.voiceBarWidth : DesignTokens.Geometry.idleBarWidth
        let barHeight = DesignTokens.Geometry.compactBarHeight
        let primaryInk = isVoiceBarActiveTint ? DesignTokens.Colors.hudSkyText : DesignTokens.Colors.idleBarText
        let placeholderInk = isVoiceBarActiveTint ? DesignTokens.Colors.hudSkyPlaceholder : DesignTokens.Colors.idleBarPlaceholder
        let placeholderText = isTaskActive
            ? L10n.t("说话或输入指令", "Talk or type")
            : L10n.t("操控这台 Mac", "Control computer")
        let showInlineVisionDot = isTaskActive && orchestrator.isScreenStreaming

        let content = HStack(spacing: 6) {
            // Subtle 6pt cyan live-vision dot tucked inside the left edge ONLY while screen streaming is active
            if showInlineVisionDot {
                VisionLiveIndicatorDot(isActive: orchestrator.isHUDVisible, size: 6)
                    .help(L10n.t("屏幕视觉实时传输中", "Screen vision live"))
                    .transition(.opacity.combined(with: .scale(scale: 0.7)))
            }

            // Clean text input field (single sleek OpenAI Skydive capsule — no dangling sub-pill!)
            ZStack(alignment: .leading) {
                if draftCommand.isEmpty {
                    Text(placeholderText)
                        .font(.system(size: 14.5, weight: .medium))
                        .tracking(-0.2)
                        .foregroundStyle(placeholderInk)
                        .contentTransition(.opacity)
                        .allowsHitTesting(false)
                }
                TextField("", text: $draftCommand)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14.5, weight: .medium))
                    .tracking(-0.2)
                    .foregroundStyle(primaryInk)
                    .focused($isTextFieldFocused)
                    .disabled(isSubmittingCommand)
                    .onSubmit {
                        submitDraftCommand()
                    }
                    .onExitCommand {
                        if !draftCommand.isEmpty {
                            draftCommand = ""
                        } else {
                            isTextFieldFocused = false
                            if orchestrator.keepFocusMode != .always {
                                onYieldTextFocus()
                            }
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

            if isSubmittingCommand {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.75)
                    .transition(.opacity)
            } else if isTaskActive && orchestrator.lifecycleState == .yielded {
                inlineResumeChip
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            } else if isTaskActive && orchestrator.lifecycleState == .awaitingConfirmation {
                inlineConfirmingChip
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }

            // State-exact right controls:
            // State A (Idle): hover-only subtle `•••` + single Mic button
            // State B (Active): 4-bar Waveform (or mic.slash when muted) + solid circular Stop (■) + discreet drawer & fold toggles
            if isTaskActive {
                HStack(spacing: 4) {
                    activeBarMicControl
                    solidCircularStopButton(diameter: 28, squareSize: 9, useVoiceBarStyle: isVoiceBarActiveTint)
                    activeBarDrawerButton(ink: primaryInk)
                    foldToCompactOrbButton(ink: primaryInk)
                }
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
            } else {
                HStack(spacing: 4) {
                    idleHoverOverflowButton(ink: primaryInk)
                        .opacity(isBarHovered ? 1.0 : 0.0)
                        .allowsHitTesting(isBarHovered)
                        .animation(.easeOut(duration: 0.14), value: isBarHovered)

                    idleMicButton(ink: primaryInk)
                }
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .padding(.leading, showInlineVisionDot ? 11 : 16)
        .padding(.trailing, 7)
        .frame(width: barWidth, height: barHeight)

        if isVoiceBarActiveTint {
            content.skydiveVoiceBarSurface(cornerRadius: barHeight / 2)
        } else {
            content.skydiveIdleBarSurface(cornerRadius: barHeight / 2, isFocused: isTextFieldFocused)
        }
    }

    private func idleMicButton(ink: Color) -> some View {
        Button {
            handleMicButtonTap()
        } label: {
            Image(systemName: "mic")
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(ink.opacity(isMicHovered ? 1.0 : 0.80))
                .frame(width: 30, height: 30)
                .background(
                    Circle()
                        .fill(ink.opacity(isMicHovered ? 0.12 : 0.0))
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isMicHovered = $0 }
        .help(L10n.t("开启实时语音聆听 (⌘D)", "Start live voice listening (⌘D)"))
    }

    private var activeBarMicControl: some View {
        let waveformTint: Color = colorScheme == .dark
            ? DesignTokens.Colors.voiceBarWaveform
            : Color(red: 0.05, green: 0.24, blue: 0.62).opacity(0.92)
        let mutedInk = DesignTokens.Colors.idleBarText.opacity(0.62)

        return Button {
            handleMicButtonTap()
        } label: {
            ZStack {
                if isMicActivelyListening {
                    SkydiveWaveformView(
                        inputAudioLevel: orchestrator.inputAudioLevel,
                        isActive: orchestrator.isHUDVisible,
                        tint: waveformTint,
                        barWidth: 2.5,
                        barSpacing: 2.8,
                        maxHeight: 15
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.72)))
                } else {
                    Image(systemName: orchestrator.isOutputOnlyAudio ? "mic.slash.fill" : "mic.slash")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(mutedInk)
                        .transition(.opacity.combined(with: .scale(scale: 0.72)))
                }
            }
            .frame(width: 30, height: 30)
            .background(
                Circle()
                    .fill(
                        isMicActivelyListening
                            ? Color.white.opacity(isMicHovered ? 0.24 : 0.14)
                            : DesignTokens.Colors.idleBarText.opacity(isMicHovered ? 0.12 : 0.06)
                    )
            )
            .contentShape(Circle())
            .animation(DesignTokens.Motion.skydiveCrossfade, value: isMicActivelyListening)
        }
        .buttonStyle(.plain)
        .onHover { isMicHovered = $0 }
        .help(
            isMicActivelyListening
                ? L10n.t("点击静音麦克风（保持会话连接，⌘D）", "Mute microphone without collapsing (⌘D)")
                : L10n.t("点击取消静音恢复语音 (⌘D)", "Unmute microphone (⌘D)")
        )
    }

    private func activeBarDrawerButton(ink: Color) -> some View {
        Button {
            withAnimation(DesignTokens.Motion.skydiveMorphSpring) {
                isDrawerExpanded.toggle()
            }
        } label: {
            Image(systemName: isDrawerExpanded ? "text.bubble.fill" : "text.bubble")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(ink.opacity((isDrawerExpanded || isDrawerIconHovered) ? 0.92 : 0.50))
                .frame(width: 24, height: 24)
                .background(
                    Circle()
                        .fill(ink.opacity(isDrawerExpanded ? 0.14 : (isDrawerIconHovered ? 0.10 : 0.0)))
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isDrawerIconHovered = $0 }
        .help(
            isDrawerExpanded
                ? L10n.t("收起对话与操作记录", "Hide transcript & activity")
                : L10n.t("展开对话与操作记录", "Show transcript & activity")
        )
    }

    private func foldToCompactOrbButton(ink: Color) -> some View {
        Button {
            withAnimation(DesignTokens.Motion.skydiveMorphSpring) {
                orchestrator.toggleHUDFold()
            }
        } label: {
            Image(systemName: "chevron.up")
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(ink.opacity(isFoldHovered ? 0.95 : 0.56))
                .frame(width: 24, height: 24)
                .background(
                    Circle()
                        .fill(ink.opacity(isFoldHovered ? 0.12 : 0.0))
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isFoldHovered = $0 }
        .help(L10n.t("折叠为紧凑云球悬浮窗（不静音）", "Fold to compact Cloud-Orb HUD"))
    }

    private func idleHoverOverflowButton(ink: Color) -> some View {
        Menu {
            hudContextMenuItems
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12.5, weight: .bold))
                .foregroundStyle(ink.opacity(0.72))
                .frame(width: 26, height: 26)
                .background(Circle().fill(ink.opacity(0.06)))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L10n.t("更多选项与设置", "More options & Settings"))
    }

    private var inlineConfirmingChip: some View {
        HStack(spacing: 3.5) {
            Image(systemName: "checkmark.shield.fill")
                .font(.system(size: 9.5, weight: .bold))
            Text(L10n.t("待确认", "Confirm"))
                .font(.system(size: 10.5, weight: .semibold))
                .fixedSize(horizontal: true, vertical: false)
        }
        .foregroundStyle(Color.white)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(DesignTokens.Colors.stateWarn.opacity(0.92)))
    }

    // MARK: - State C: Compact Cloud-Orb HUD (`6-Puff Orb + Frosted Liquid Glass Pill`)

    private var compactVoiceHUD: some View {
        VStack(spacing: -5) {
            // Top: 46pt 6-puff luminous SkydiveOrbView perched -5pt atop the status capsule
            ZStack(alignment: .topLeading) {
                Button {
                    unfoldToExpandedBar()
                } label: {
                    SkydiveOrbView(
                        state: orbState,
                        size: DesignTokens.Geometry.compactOrbSize,
                        audioLevel: Double(orchestrator.inputAudioLevel),
                        outputAudioLevel: orchestrator.outputAudioLevel,
                        bargeInToken: orchestrator.bargeInEventCount,
                        isAnimationEnabled: orchestrator.isHUDVisible
                    )
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(L10n.t("点击展开「说话或输入指令」悬浮栏（不静音）", "Click to unfold Talk or type bar (keeps mic live)"))

                // Subtle hover `×` minimize button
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
                .allowsHitTesting(isCompactHovered)
                .animation(.easeOut(duration: 0.14), value: isCompactHovered)
                .help(L10n.t("最小化 OpenSkyDive", "Minimize OpenSkyDive"))
            }
            .zIndex(2)

            // Bottom: ~32pt Frosted Liquid Glass status capsule
            HStack(spacing: 7) {
                VisionLiveIndicatorDot(isActive: orchestrator.isScreenStreaming && orchestrator.isHUDVisible, size: 6)
                    .help(
                        orchestrator.isScreenStreaming
                            ? L10n.t("屏幕视觉实时传输中", "Screen vision live")
                            : L10n.t("屏幕视觉未传输", "Screen vision off")
                    )

                Button {
                    unfoldToExpandedBar()
                } label: {
                    HStack(spacing: 5) {
                        presenceStateBadgeGlyph

                        Text(statusDisplayText)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(
                                orchestrator.lifecycleState == .error
                                    ? DesignTokens.Colors.stateAbort
                                    : DesignTokens.Colors.compactPillText
                            )
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .contentTransition(.opacity)
                            .animation(DesignTokens.Motion.skydiveCrossfade, value: statusDisplayText)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L10n.t("点击展开「说话或输入指令」悬浮栏", "Click to unfold Talk or type bar"))

                if orchestrator.lifecycleState == .yielded {
                    inlineResumeChip
                }

                if hasDrawerContent || isTaskActive {
                    drawerChevronButton
                }

                compactTrailingActionButton
            }
            .padding(.leading, 10)
            .padding(.trailing, 6)
            .frame(height: DesignTokens.Geometry.compactPillHeight)
            .skydiveCompactPillSurface(cornerRadius: DesignTokens.Geometry.compactPillHeight / 2)
            .contextMenu { hudContextMenuItems }
            .zIndex(1)
        }
        .onHover { isCompactHovered = $0 }
    }

    @ViewBuilder
    private var presenceStateBadgeGlyph: some View {
        if isSpeakingActive {
            HStack(spacing: 3.5) {
                Image(systemName: "speaker.wave.2.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(DesignTokens.Colors.stateSpeaking)
                // Tiny live cyan mic dot signifying active barge-in readiness while speaking!
                if !orchestrator.isMicMuted && !orchestrator.isOutputOnlyAudio {
                    Circle()
                        .fill(DesignTokens.Colors.orbCyanCore)
                        .frame(width: 4.5, height: 4.5)
                        .help(L10n.t("随时可插话打断", "Mic open for instant barge-in"))
                }
            }
        } else if isMutedWhileConnected && orchestrator.lifecycleState == .listening {
            Image(systemName: "mic.slash")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(DesignTokens.Colors.stateMuted)
        } else if orchestrator.lifecycleState == .yielded {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(DesignTokens.Colors.stateWarn)
        } else if orchestrator.lifecycleState == .error {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(DesignTokens.Colors.stateAbort)
        }
    }

    @ViewBuilder
    private var compactTrailingActionButton: some View {
        if !isTaskActive {
            // Start voice button when compact orb is idle
            Button {
                handleMicButtonTap()
            } label: {
                ZStack {
                    Circle()
                        .fill(DesignTokens.Colors.accentPrimary)
                        .frame(width: 22, height: 22)
                    Image(systemName: "mic.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color.white)
                }
            }
            .buttonStyle(.plain)
            .help(L10n.t("开启实时语音 (⌘D)", "Start voice session (⌘D)"))
        } else if !orchestrator.isDemoPreviewRunning && isMutedWhileConnected && (orchestrator.lifecycleState == .listening || orchestrator.lifecycleState == .guiding) {
            // Context-aware Unmute button when connected & muted at rest
            Button {
                handleMicButtonTap()
            } label: {
                ZStack {
                    Circle()
                        .fill(DesignTokens.Colors.accentPrimary.opacity(0.92))
                        .frame(width: 22, height: 22)
                    Image(systemName: "mic.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color.white)
                }
            }
            .buttonStyle(.plain)
            .help(L10n.t("取消静音恢复语音 (⌘D)", "Unmute microphone (⌘D)"))
        } else {
            solidCircularStopButton(diameter: 22, squareSize: 7.5, useVoiceBarStyle: false)
        }
    }

    private func solidCircularStopButton(diameter: CGFloat, squareSize: CGFloat, useVoiceBarStyle: Bool) -> some View {
        let circleFill: Color = useVoiceBarStyle
            ? Color.white.opacity(0.95)
            : DesignTokens.Colors.compactStopCircleFill
        let squareFill: Color = useVoiceBarStyle
            ? Color(red: 0.16, green: 0.25, blue: 0.42)
            : DesignTokens.Colors.compactStopSquareFill

        return Button {
            Task { await orchestrator.stopCurrentTask() }
        } label: {
            ZStack {
                Circle()
                    .fill(circleFill)
                    .frame(width: diameter, height: diameter)
                    .shadow(color: Color.black.opacity(useVoiceBarStyle ? 0.10 : 0.08), radius: 2, x: 0, y: 1)
                RoundedRectangle(cornerRadius: max(1.8, squareSize * 0.24), style: .continuous)
                    .fill(squareFill)
                    .frame(width: squareSize, height: squareSize)
            }
        }
        .buttonStyle(.plain)
        .help(L10n.t("停止当前任务 (Esc×2)", "Stop current task (Esc ×2)"))
    }

    private var inlineResumeChip: some View {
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

    private var drawerChevronButton: some View {
        Button {
            withAnimation(DesignTokens.Motion.skydiveMorphSpring) {
                isDrawerExpanded.toggle()
            }
        } label: {
            Image(systemName: isDrawerExpanded ? "chevron.up" : "chevron.down")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(DesignTokens.Colors.compactPillText.opacity(0.65))
                .frame(width: 20, height: 20)
                .background(
                    Circle()
                        .fill(DesignTokens.Colors.compactPillText.opacity(isDrawerExpanded ? 0.12 : 0.05))
                )
        }
        .buttonStyle(.plain)
        .help(
            isDrawerExpanded
                ? L10n.t("收起对话与操作记录", "Hide transcript & activity")
                : L10n.t("展开对话与操作记录", "Show transcript & activity")
        )
    }

    // MARK: - Live Captions Chip

    private func liveCaptionChip(snippet: TranscriptSnippet) -> some View {
        let isUser = snippet.role == .user
        let isStreamingAssistant = snippet.role == .assistant
            && (snippet.isInterim || isSpeakingActive)

        return Group {
            if isUser {
                Text(L10n.t("你：", "You: ") + snippet.text)
                    .font(.system(size: 12.5, weight: .regular))
                    .italic(snippet.isInterim)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            } else if isStreamingAssistant {
                let bodyText = Text(snippet.text)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                let dotText = Text("●")
                    .font(.system(size: 8.5, weight: .black))
                    .foregroundStyle(DesignTokens.Colors.accentPrimary)
                Text("\(bodyText) \(dotText)")
            } else {
                Text(snippet.text)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
            }
        }
        .lineSpacing(3)
        .lineLimit(4)
        .truncationMode(.tail)
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(width: DesignTokens.Geometry.voiceBarWidth, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .skydiveCompactPillSurface(cornerRadius: 16)
        .onTapGesture {
            withAnimation(DesignTokens.Motion.skydiveMorphSpring) {
                drawerTab = .transcript
                isDrawerExpanded = true
            }
        }
    }

    // MARK: - Collapsible Transcript & Telemetry Glass Drawer

    private var collapsibleActivityDrawer: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Drawer Header: Segmented Tab Switcher + Controls
            HStack(spacing: 8) {
                HStack(spacing: 2) {
                    drawerTabPill(
                        tab: .transcript,
                        title: L10n.t("对话", "Transcript"),
                        count: orchestrator.transcriptHistory.count
                    )
                    drawerTabPill(
                        tab: .telemetry,
                        title: L10n.t("操作", "Activity"),
                        count: orchestrator.telemetryHistory.count
                    )
                }
                .padding(2)
                .background(
                    Capsule().fill(DesignTokens.Colors.textPrimary.opacity(0.07))
                )

                Spacer(minLength: 4)

                if orchestrator.lifecycleState.isSessionActive && !orchestrator.isDemoPreviewRunning {
                    Button {
                        Task { await orchestrator.disconnectSession() }
                    } label: {
                        Text(L10n.t("断开", "Disconnect"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(DesignTokens.Colors.stateAbort)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(
                                Capsule().fill(DesignTokens.Colors.stateAbort.opacity(0.12))
                            )
                    }
                    .buttonStyle(.plain)
                    .help(L10n.t("断开当前实时会话", "Disconnect live session"))
                }

                if hasDrawerContent || orchestrator.overlayState.hasAnyOverlays {
                    Button {
                        Task { await orchestrator.resetMemory() }
                    } label: {
                        Text(L10n.t("清空", "Clear"))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3.5)
                            .background(
                                Capsule().fill(DesignTokens.Colors.textPrimary.opacity(0.06))
                            )
                    }
                    .buttonStyle(.plain)
                    .help(L10n.t("清空历史记录与屏幕标注", "Clear transcript, activity & overlays"))
                }

                Button {
                    withAnimation(DesignTokens.Motion.skydiveMorphSpring) {
                        isDrawerExpanded = false
                    }
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(DesignTokens.Colors.textPrimary.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .help(L10n.t("收起记录面板", "Collapse drawer"))
            }

            Divider()
                .overlay(DesignTokens.Colors.hairline)

            // Scrollable Content Area (maxHeight: 220pt)
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 7) {
                        switch drawerTab {
                        case .transcript:
                            if orchestrator.transcriptHistory.isEmpty {
                                Text(L10n.t("暂无对话字幕，直接开口或输入指令即可开始。", "No transcript yet — speak or type to start."))
                                    .font(.system(size: 12))
                                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                                    .frame(maxWidth: .infinity, alignment: .center)
                                    .padding(.vertical, 16)
                            } else {
                                ForEach(orchestrator.transcriptHistory) { item in
                                    transcriptRow(item)
                                        .id(item.id)
                                }
                            }
                        case .telemetry:
                            if orchestrator.telemetryHistory.isEmpty {
                                Text(L10n.t("暂无工具执行记录。", "No tool actions executed yet."))
                                    .font(.system(size: 12))
                                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                                    .frame(maxWidth: .infinity, alignment: .center)
                                    .padding(.vertical, 16)
                            } else {
                                ForEach(orchestrator.telemetryHistory) { event in
                                    telemetryRow(event)
                                        .id(event.id)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 168)
                .onChange(of: orchestrator.transcriptHistory.last?.id) { _, lastID in
                    if drawerTab == .transcript, let lastID {
                        withAnimation(.easeOut(duration: 0.18)) {
                            proxy.scrollTo(lastID, anchor: .bottom)
                        }
                    }
                }
                .onChange(of: orchestrator.telemetryHistory.last?.id) { _, lastID in
                    if drawerTab == .telemetry, let lastID {
                        withAnimation(.easeOut(duration: 0.18)) {
                            proxy.scrollTo(lastID, anchor: .bottom)
                        }
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 368)
        .frame(maxHeight: 220)
        .skydiveGlassSurface(
            in: RoundedRectangle(cornerRadius: 16, style: .continuous),
            tint: DesignTokens.Colors.compactPillTint,
            rimColor: DesignTokens.Colors.compactPillRim
        )
        .shadow(color: DesignTokens.Colors.hudContactShadow, radius: 2, x: 0, y: 1)
        .shadow(color: DesignTokens.Colors.hudShadow, radius: 14, x: 0, y: 8)
    }

    private func drawerTabPill(tab: DrawerTab, title: String, count: Int) -> some View {
        let selected = (drawerTab == tab)
        return Button {
            drawerTab = tab
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(selected ? DesignTokens.Colors.accentPrimary : DesignTokens.Colors.textSecondary)
                }
            }
            .foregroundStyle(selected ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textSecondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 3.5)
            .background(
                Capsule()
                    .fill(selected ? DesignTokens.Colors.bgSurface.opacity(colorScheme == .dark ? 0.85 : 0.92) : Color.clear)
            )
        }
        .buttonStyle(.plain)
    }

    private func transcriptRow(_ item: TranscriptSnippet) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Text(
                item.role == .user
                    ? L10n.t("你", "You")
                    : (item.role == .assistant ? "AI" : L10n.t("系统", "Sys"))
            )
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(
                item.role == .user
                    ? DesignTokens.Colors.textSecondary
                    : DesignTokens.Colors.accentPrimary
            )
            .frame(width: 24, alignment: .leading)
            .padding(.top, 1.5)

            Text(item.text)
                .font(.system(size: 12, weight: item.role == .assistant ? .medium : .regular))
                .italic(item.isInterim)
                .foregroundStyle(
                    item.role == .user
                        ? DesignTokens.Colors.textSecondary
                        : DesignTokens.Colors.textPrimary
                )
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 4)

            Text(Self.shortTimeFormatter.string(from: item.timestamp))
                .font(.system(size: 10, weight: .regular, design: .monospaced))
                .foregroundStyle(DesignTokens.Colors.textSecondary.opacity(0.72))
        }
    }

    private func telemetryRow(_ event: TelemetryEvent) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Circle()
                .fill(telemetryStatusColor(event.status))
                .frame(width: 6.5, height: 6.5)
                .padding(.top, 4.5)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(event.intent.isEmpty ? event.toolName : event.intent)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .lineLimit(1)
                if !event.summary.isEmpty && event.summary != event.intent {
                    Text(event.summary)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            Text(Self.shortTimeFormatter.string(from: event.timestamp))
                .font(.system(size: 10, weight: .regular, design: .monospaced))
                .foregroundStyle(DesignTokens.Colors.textSecondary.opacity(0.72))
        }
    }

    private func telemetryStatusColor(_ status: TelemetryEventStatus) -> Color {
        switch status {
        case .pending: return DesignTokens.Colors.stateAct
        case .executed: return DesignTokens.Colors.stateReady
        case .awaitingConfirm: return DesignTokens.Colors.stateWarn
        case .cancelled: return DesignTokens.Colors.stateMuted
        case .error: return DesignTokens.Colors.stateAbort
        }
    }

    // MARK: - Always-Visible Actionable Error / Notice Pill

    private func noticeBannerPill(
        message: String,
        action: NoticeRecoveryAction?,
        isError: Bool
    ) -> some View {
        let tintColor = isError ? DesignTokens.Colors.stateAbort : DesignTokens.Colors.stateWarn

        return HStack(spacing: 8) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "info.circle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tintColor)

            Text(message)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 4)

            if let action {
                Button {
                    performNoticeAction(action)
                } label: {
                    Text(action.buttonTitle)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(tintColor))
                }
                .buttonStyle(.plain)
            }

            Button {
                dismissedErrorMessage = orchestrator.lastErrorMessage
                orchestrator.dismissNonFatalNotice()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(DesignTokens.Colors.textPrimary.opacity(0.08)))
            }
            .buttonStyle(.plain)
            .help(L10n.t("关闭提示", "Dismiss notice"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(width: DesignTokens.Geometry.voiceBarWidth, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .skydiveGlassSurface(
            in: RoundedRectangle(cornerRadius: 14, style: .continuous),
            tint: tintColor.opacity(colorScheme == .dark ? 0.24 : 0.14),
            rimColor: tintColor.opacity(0.42)
        )
        .shadow(color: DesignTokens.Colors.hudShadow.opacity(0.75), radius: 10, x: 0, y: 4)
    }

    // MARK: - Context Menu Items (Shared Across All 3 States)

    @ViewBuilder
    private var hudContextMenuItems: some View {
        Button(L10n.t("设置…", "Settings…")) {
            onOpenSettings()
        }

        if hasDrawerContent || isTaskActive {
            Button(
                isDrawerExpanded
                    ? L10n.t("收起对话与操作记录", "Hide Transcript & Activity")
                    : L10n.t("显示对话与操作记录", "Show Transcript & Activity")
            ) {
                withAnimation(DesignTokens.Motion.skydiveMorphSpring) {
                    isDrawerExpanded.toggle()
                }
            }
        }

        if isTaskActive {
            Button(
                orchestrator.hudMode == .expandedBar
                    ? L10n.t("折叠为云球模式", "Fold to Compact Orb")
                    : L10n.t("展开为输入框模式", "Expand to Talk or type")
            ) {
                orchestrator.toggleHUDFold()
            }

            if orchestrator.isDemoPreviewRunning {
                Button(L10n.t("停止交互演示", "Stop Visual Demo")) {
                    orchestrator.stopDemoPreview()
                }
            } else {
                Button(
                    orchestrator.isMicMuted
                        ? L10n.t("取消静音麦克风", "Unmute Microphone")
                        : L10n.t("静音麦克风", "Mute Microphone")
                ) {
                    handleMicButtonTap()
                }

                Button(L10n.t("断开实时会话", "Disconnect Session")) {
                    Task { await orchestrator.disconnectSession() }
                }
            }
        }

        Divider()

        Menu(L10n.t("回复方式", "Response Style")) {
            ForEach(ResponseStyle.allCases) { style in
                Button {
                    Task { await orchestrator.setResponseStyle(style) }
                } label: {
                    HStack {
                        Text(style.displayName)
                        if orchestrator.responseStyle == style {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        }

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

        Button(L10n.t("权限与引导…", "Setup & Permissions…")) {
            onOpenOnboarding()
        }

        Divider()

        Button(L10n.t("退出 OpenSkyDive", "Quit OpenSkyDive")) {
            NSApp.terminate(nil)
        }
    }

    // MARK: - Actions & Guards

    /// Unfolds Compact Cloud-Orb back to State B WITHOUT muting mic and WITHOUT stealing app focus!
    private func unfoldToExpandedBar() {
        withAnimation(DesignTokens.Motion.skydiveMorphSpring) {
            orchestrator.setHUDPresentationMode(.expandedBar)
        }
    }

    private func handleMicButtonTap() {
        guard !isTogglingVoice else { return }
        if !orchestrator.lifecycleState.isSessionActive && orchestrator.lifecycleState == .connecting {
            return
        }
        orchestrator.refreshPermissions()
        if !orchestrator.permissions.apiKeyConfigured {
            onOpenOnboarding()
            return
        }
        isTogglingVoice = true
        Task { @MainActor in
            defer { isTogglingVoice = false }
            await orchestrator.toggleVoiceConnection()
        }
    }

    private func performNoticeAction(_ action: NoticeRecoveryAction) {
        switch action {
        case .openMicSettings:
            orchestrator.openSystemSettings(for: .microphone)
        case .openAudioSettings:
            onOpenSettings()
        case .openAccessibilitySettings:
            orchestrator.openSystemSettings(for: .accessibility)
        case .openScreenRecordingSettings:
            orchestrator.openSystemSettings(for: .screenRecording)
        case .openSettingsAPIKey:
            onOpenSettings()
        case .retrySession:
            guard !isTogglingVoice, orchestrator.lifecycleState != .connecting else { return }
            isTogglingVoice = true
            Task { @MainActor in
                defer { isTogglingVoice = false }
                await orchestrator.startSession()
            }
        }
    }

    private func submitDraftCommand() {
        let trimmed = draftCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isSubmittingCommand else { return }
        submitCommandText(trimmed, clearDraftOnAccept: true)
    }

    private func submitCommandText(_ text: String, clearDraftOnAccept: Bool) {
        guard !isSubmittingCommand else { return }
        orchestrator.refreshPermissions()
        if !orchestrator.permissions.apiKeyConfigured {
            onOpenOnboarding()
            return
        }

        // Restore target app focus immediately when KeepFocusMode != .always so actuation lands in the target app!
        if orchestrator.keepFocusMode != .always {
            isTextFieldFocused = false
            onYieldTextFocus()
        }

        isSubmittingCommand = true
        Task { @MainActor in
            defer { isSubmittingCommand = false }
            let accepted = await orchestrator.sendTextCommand(text)
            if accepted && clearDraftOnAccept {
                draftCommand = ""
            }
        }
    }

    private func handleTranscriptUpdate(_ snippet: TranscriptSnippet?) {
        captionDismissTask?.cancel()
        guard let snippet else {
            withAnimation(.easeOut(duration: 0.18)) {
                visibleCaption = nil
            }
            return
        }
        let cleaned = snippet.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }

        withAnimation(.easeOut(duration: 0.16)) {
            visibleCaption = snippet
        }

        let shouldHoldOpen = snippet.isInterim
            || (snippet.role == .assistant && (orchestrator.isModelSpeaking || orchestrator.lifecycleState == .speaking))
        if !shouldHoldOpen {
            let delay: TimeInterval = (snippet.role == .user) ? 2.6 : 3.5
            scheduleCaptionAutoFade(delaySeconds: delay)
        }
    }

    private func scheduleCaptionAutoFade(delaySeconds: TimeInterval) {
        captionDismissTask?.cancel()
        captionDismissTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delaySeconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.28)) {
                visibleCaption = nil
            }
        }
    }

    private static let shortTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()
}

// MARK: - Gentle First-Run Welcome Card (Liquid Glass Card Right Below Idle Bar)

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
                                    .font(.system(size: 12.5, weight: .medium))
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
                                    .fill(DesignTokens.Colors.textPrimary.opacity(0.05))
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(14)
            .frame(width: 356)
            .fixedSize(horizontal: false, vertical: true)
            .skydiveCompactPillSurface(cornerRadius: 16)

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
            .allowsHitTesting(isHovered)
            .animation(.easeOut(duration: 0.14), value: isHovered)
            .help(L10n.t("关闭引导提示", "Dismiss tips"))
        }
        .onHover { isHovered = $0 }
    }
}
