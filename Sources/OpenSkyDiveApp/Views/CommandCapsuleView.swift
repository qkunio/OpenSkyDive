import AppKit
import OpenSkyDiveCore
import SwiftUI

/// Floating Command Capsule — frameless optical glass pill docked at screen edge.
/// Zero prose instructions: communicates purely through live orb telemetry, icon-only mode tabs,
/// sensor indicators, keycap affordances, and direct interaction.
public struct CommandCapsuleView: View {
    @Bindable public var orchestrator: OpenSkyDiveOrchestrator
    @Binding public var edgeGlowEnabled: Bool
    @Binding public var showDockIcon: Bool

    public let onTextExpansionChanged: (Bool) -> Void
    public let onLayoutChanged: () -> Void

    @State private var isTextExpanded: Bool = false
    @State private var draftCommand: String = ""
    @State private var isSetupPopoverPresented: Bool = false
    @State private var isSettingsPopoverPresented: Bool = false
    @State private var isOrbHovered: Bool = false
    @State private var screenPulseScale: CGFloat = 1.0
    @FocusState private var isInputFocused: Bool
    @Namespace private var modeSegmentNamespace

    public init(
        orchestrator: OpenSkyDiveOrchestrator,
        edgeGlowEnabled: Binding<Bool>,
        showDockIcon: Binding<Bool>,
        onTextExpansionChanged: @escaping (Bool) -> Void,
        onLayoutChanged: @escaping () -> Void
    ) {
        self.orchestrator = orchestrator
        self._edgeGlowEnabled = edgeGlowEnabled
        self._showDockIcon = showDockIcon
        self.onTextExpansionChanged = onTextExpansionChanged
        self.onLayoutChanged = onLayoutChanged
    }

    private var orbVisualState: OrbVisualState {
        switch orchestrator.lifecycleState {
        case .idle, .error:
            return .idle
        case .connecting, .thinking:
            return .thinking
        case .listening:
            if let lastFrame = orchestrator.latestFrameTimestamp,
               Date().timeIntervalSince(lastFrame) < 0.35,
               orchestrator.inputAudioLevel < 0.08 {
                return .seeing
            }
            return .listening
        case .acting:
            return .acting
        case .guiding:
            return .annotating
        case .awaitingConfirmation:
            return .confirming
        case .yielded:
            return .yielded
        case .aborted:
            return .aborted
        }
    }

    private var liveAudioLevel: Double {
        Double(max(orchestrator.inputAudioLevel, orchestrator.outputAudioLevel))
    }

    private var activeRibbonContent: (icon: String, tint: Color, text: String, isCode: Bool, isError: Bool)? {
        if orchestrator.lifecycleState == .error, let err = orchestrator.lastErrorMessage, !err.isEmpty {
            return ("exclamationmark.triangle.fill", DesignTokens.Colors.stateAbort, String(err.prefix(64)), false, true)
        }
        guard orchestrator.lifecycleState.isSessionActive || orchestrator.isDemoPreviewRunning else {
            return nil
        }
        if let telemetry = orchestrator.activeTelemetry {
            let tint: Color
            switch telemetry.status {
            case .awaitingConfirm: tint = DesignTokens.Colors.stateWarn
            case .cancelled, .error: tint = DesignTokens.Colors.stateAbort
            case .executed, .pending:
                tint = telemetry.toolName.hasPrefix("annotate") ? DesignTokens.Colors.stateAnnotate : DesignTokens.Colors.stateAct
            }
            return ("dot.radiowaves.left.and.right", tint, telemetry.summary, true, false)
        }
        if let snippet = orchestrator.latestTranscript, !snippet.text.isEmpty {
            let icon = snippet.role == .user ? "mic.fill" : "waveform"
            let tint = snippet.role == .user ? DesignTokens.Colors.stateSee : DesignTokens.Colors.accentPrimary
            let trimmed = snippet.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let clipped = trimmed.count > 56 ? String(trimmed.prefix(55)) + "…" : trimmed
            return (icon, tint, clipped, false, false)
        }
        return nil
    }

    public var body: some View {
        VStack(spacing: 6) {
            capsuleShell
            if let ribbon = activeRibbonContent {
                liveTelemetryStrip(
                    icon: ribbon.icon,
                    tint: ribbon.tint,
                    text: ribbon.text,
                    isCode: ribbon.isCode,
                    isError: ribbon.isError
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .fixedSize()
        .onChange(of: isTextExpanded) { _, expanded in
            onTextExpansionChanged(expanded || isSetupPopoverPresented)
            onLayoutChanged()
            if expanded {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 40_000_000)
                    isInputFocused = true
                }
            } else {
                isInputFocused = false
            }
        }
        .onChange(of: isSetupPopoverPresented) { _, presented in
            onTextExpansionChanged(isTextExpanded || presented)
        }
        .onChange(of: orchestrator.lifecycleState) { _, _ in
            onLayoutChanged()
        }
        .onChange(of: orchestrator.activeTelemetry?.id) { _, _ in
            onLayoutChanged()
        }
        .onChange(of: orchestrator.latestTranscript?.id) { _, _ in
            onLayoutChanged()
        }
        .onChange(of: orchestrator.latestFrameTimestamp) { _, _ in
            withAnimation(.easeOut(duration: 0.14)) {
                screenPulseScale = 1.45
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 160_000_000)
                withAnimation(.easeOut(duration: 0.20)) {
                    screenPulseScale = 1.0
                }
            }
        }
    }

    // MARK: - Main Optical Glass Shell

    private var capsuleShell: some View {
        VStack(spacing: 0) {
            primaryControlRow
                .frame(height: DesignTokens.Geometry.capsuleHeight)
                .padding(.horizontal, 8)

            if isTextExpanded {
                Rectangle()
                    .fill(DesignTokens.Colors.hairline)
                    .frame(height: 0.5)
                    .padding(.horizontal, 14)

                textCommandRow
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .frame(minWidth: isTextExpanded ? DesignTokens.Geometry.capsuleExpandedWidth : nil)
        .background(
            ZStack {
                VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow, state: .active)
                DesignTokens.Colors.bgGlassTint
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Geometry.capsuleCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Geometry.capsuleCornerRadius, style: .continuous)
                .strokeBorder(borderHighlightColor, lineWidth: 1)
        )
        .shadow(color: DesignTokens.Colors.capsuleShadow, radius: 18, x: 0, y: 8)
        .animation(DesignTokens.Motion.springSnappy, value: isTextExpanded)
        .animation(DesignTokens.Motion.springSnappy, value: orchestrator.lifecycleState)
    }

    private var borderHighlightColor: Color {
        switch orchestrator.lifecycleState {
        case .acting:
            return DesignTokens.Colors.stateAct.opacity(0.45)
        case .guiding:
            return DesignTokens.Colors.stateAnnotate.opacity(0.45)
        case .awaitingConfirmation, .yielded:
            return DesignTokens.Colors.stateWarn.opacity(0.55)
        case .aborted, .error:
            return DesignTokens.Colors.stateAbort.opacity(0.55)
        default:
            return DesignTokens.Colors.specularRim
        }
    }

    // MARK: - Primary Compact Pill Controls

    private var primaryControlRow: some View {
        HStack(spacing: 6) {
            // 1. Live State Orb (Start / Pause / Resume)
            Button {
                handleOrbTap()
            } label: {
                ZStack(alignment: .topTrailing) {
                    LiveStateOrbView(
                        state: orbVisualState,
                        audioLevel: liveAudioLevel,
                        isHovered: isOrbHovered
                    )
                    if orchestrator.lifecycleState == .error {
                        Circle()
                            .fill(DesignTokens.Colors.stateAbort)
                            .frame(width: 7, height: 7)
                            .offset(x: 1, y: -1)
                    }
                }
            }
            .buttonStyle(.plain)
            .onHover { isOrbHovered = $0 }
            .help(orchestrator.lifecycleState.isSessionActive ? "Stop session (⌃Space)" : "Start session (⌃Space)")

            // 2. Icon-Only 3-Way Mode Switch (Act | Guide | Voice)
            modeSegmentedSwitch

            hairlineDivider

            // 3. Mic Mute Toggle with Live Audio Ring
            micToggleButton

            // 4. Screen Stream Indicator
            screenStreamButton

            // 5. Text Command Bar Toggle
            Button {
                withAnimation(DesignTokens.Motion.springSnappy) {
                    isTextExpanded.toggle()
                }
            } label: {
                Image(systemName: isTextExpanded ? "keyboard.chevron.compact.down" : "keyboard")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isTextExpanded ? DesignTokens.Colors.accentPrimary : DesignTokens.Colors.textSecondary)
                    .frame(width: 28, height: 28)
                    .background(
                        Circle()
                            .fill(isTextExpanded ? DesignTokens.Colors.accentPrimary.opacity(0.14) : .clear)
                    )
            }
            .buttonStyle(.plain)
            .keyboardShortcut("/", modifiers: [.command])
            .help("Type command (⌘/)")

            // 6. Dynamic Play / Resume / Stop (Esc×2) Action Chip
            primaryActionChip

            hairlineDivider

            // 7. Hardware Permission & Key Status Dot
            setupGateButton

            // 8. Settings Popover
            settingsButton
        }
    }

    private var modeSegmentedSwitch: some View {
        HStack(spacing: 2) {
            ForEach(AgentMode.allCases) { mode in
                let isSelected = orchestrator.mode == mode
                let tint = modeTint(mode)
                Button {
                    if mode == .act && !orchestrator.permissions.accessibility {
                        isSetupPopoverPresented = true
                    }
                    Task { await orchestrator.setMode(mode) }
                } label: {
                    ZStack(alignment: .topTrailing) {
                        ZStack {
                            if isSelected {
                                Capsule()
                                    .fill(tint.opacity(0.18))
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(tint.opacity(0.38), lineWidth: 0.75)
                                    )
                                    .matchedGeometryEffect(id: "ActiveModeThumb", in: modeSegmentNamespace)
                            }
                            Image(systemName: modeIcon(mode))
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(isSelected ? tint : DesignTokens.Colors.textSecondary)
                        }
                        .frame(width: 30, height: 26)

                        if mode == .act && !orchestrator.permissions.accessibility {
                            Circle()
                                .fill(DesignTokens.Colors.stateWarn)
                                .frame(width: 5, height: 5)
                                .offset(x: -2, y: 2)
                        }
                    }
                }
                .buttonStyle(.plain)
                .help(modeTitle(mode))
            }
        }
        .padding(2)
        .background(
            Capsule()
                .fill(DesignTokens.Colors.textPrimary.opacity(0.06))
        )
        .overlay(
            Capsule()
                .strokeBorder(DesignTokens.Colors.hairline, lineWidth: 0.6)
        )
    }

    private var micToggleButton: some View {
        let rms = CGFloat(min(max(orchestrator.inputAudioLevel, 0), 1))
        let muted = orchestrator.isMicMuted
        return Button {
            Task { await orchestrator.toggleMicMute() }
        } label: {
            ZStack {
                if !muted && orchestrator.lifecycleState.isSessionActive && rms > 0.04 {
                    Circle()
                        .stroke(DesignTokens.Colors.stateSee.opacity(0.45 + 0.45 * rms), lineWidth: 1.5)
                        .frame(width: 24 + rms * 4, height: 24 + rms * 4)
                }
                Image(systemName: muted ? "mic.slash.fill" : "mic.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(
                        muted
                            ? DesignTokens.Colors.stateAbort.opacity(0.85)
                            : (orchestrator.lifecycleState.isSessionActive ? DesignTokens.Colors.stateSee : DesignTokens.Colors.textSecondary)
                    )
            }
            .frame(width: 28, height: 28)
            .background(
                Circle()
                    .fill(muted ? DesignTokens.Colors.stateAbort.opacity(0.10) : .clear)
            )
        }
        .buttonStyle(.plain)
        .help(muted ? "Unmute mic" : "Mute mic")
    }

    private var screenStreamButton: some View {
        let streaming = orchestrator.isScreenStreaming
        let enabled = orchestrator.proactiveVideoEnabled
        return Button {
            orchestrator.proactiveVideoEnabled.toggle()
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: enabled ? "eye.fill" : "eye.slash.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(
                        streaming
                            ? DesignTokens.Colors.stateSee
                            : (enabled ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.textSecondary.opacity(0.45))
                    )
                    .frame(width: 28, height: 28)

                if streaming {
                    Circle()
                        .fill(DesignTokens.Colors.stateSee)
                        .frame(width: 5.5, height: 5.5)
                        .scaleEffect(screenPulseScale)
                        .offset(x: -3, y: 4)
                }
            }
        }
        .buttonStyle(.plain)
        .help(enabled ? "Screen stream active" : "Screen stream paused")
    }

    @ViewBuilder
    private var primaryActionChip: some View {
        if orchestrator.lifecycleState == .yielded {
            Button {
                Task { await orchestrator.resumeFromYield() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 9.5, weight: .bold))
                    Text("Resume")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .frame(height: 26)
                .background(Capsule().fill(DesignTokens.Colors.stateWarn))
            }
            .buttonStyle(.plain)
            .help("Resume control")
        } else if orchestrator.lifecycleState.isSessionActive {
            Button {
                Task { await orchestrator.emergencyStop() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(DesignTokens.Colors.stateAbort)
                    Text("Esc×2")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                }
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(
                    Capsule()
                        .fill(DesignTokens.Colors.stateAbort.opacity(0.11))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(DesignTokens.Colors.stateAbort.opacity(0.32), lineWidth: 0.75)
                )
            }
            .buttonStyle(.plain)
            .help("Stop now (Esc×2)")
        } else {
            Button {
                handleOrbTap()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 9.5, weight: .bold))
                    Text("Start")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .frame(height: 26)
                .background(Capsule().fill(DesignTokens.Colors.accentPrimary))
            }
            .buttonStyle(.plain)
            .help("Start Gemini 4 Live")
        }
    }

    private var setupGateButton: some View {
        let ready = orchestrator.permissions.isFullyReady
        let dotColor = ready ? DesignTokens.Colors.stateReady : DesignTokens.Colors.stateWarn
        return Button {
            orchestrator.refreshPermissions()
            isSetupPopoverPresented.toggle()
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(ready ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.stateWarn)
                    .frame(width: 28, height: 28)
                Circle()
                    .fill(dotColor)
                    .frame(width: 6, height: 6)
                    .offset(x: -3, y: 4)
            }
        }
        .buttonStyle(.plain)
        .help("Permissions & Gemini Key")
        .popover(isPresented: $isSetupPopoverPresented, arrowEdge: .bottom) {
            SetupGatePopoverView(orchestrator: orchestrator)
        }
    }

    private var settingsButton: some View {
        Button {
            isSettingsPopoverPresented.toggle()
        } label: {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(isSettingsPopoverPresented ? DesignTokens.Colors.accentPrimary : DesignTokens.Colors.textSecondary)
                .frame(width: 28, height: 28)
        }
        .buttonStyle(.plain)
        .help("Settings")
        .popover(isPresented: $isSettingsPopoverPresented, arrowEdge: .bottom) {
            SettingsPopoverView(
                orchestrator: orchestrator,
                edgeGlowEnabled: $edgeGlowEnabled,
                showDockIcon: $showDockIcon,
                onOpenSetupGate: {
                    isSettingsPopoverPresented = false
                    isSetupPopoverPresented = true
                }
            )
        }
    }

    // MARK: - Expandable Text Command Bar

    private var textCommandRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkle")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(DesignTokens.Colors.accentPrimary)

            TextField("Ask or command...", text: $draftCommand)
                .textFieldStyle(.plain)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .focused($isInputFocused)
                .onSubmit {
                    submitDraftCommand()
                }
                .onExitCommand {
                    withAnimation(DesignTokens.Motion.springSnappy) {
                        isTextExpanded = false
                    }
                }

            Button {
                submitDraftCommand()
            } label: {
                Image(systemName: "return")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(
                        Circle()
                            .fill(draftCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                  ? DesignTokens.Colors.textSecondary.opacity(0.32)
                                  : DesignTokens.Colors.accentPrimary)
                    )
            }
            .buttonStyle(.plain)
            .disabled(draftCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .help("Send (⏎)")
        }
        .padding(.horizontal, 10)
        .frame(height: 34)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(DesignTokens.Colors.textPrimary.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(DesignTokens.Colors.hairline, lineWidth: 0.75)
        )
    }

    // MARK: - Transient Compact Telemetry / Transcript Strip

    private func liveTelemetryStrip(icon: String, tint: Color, text: String, isCode: Bool, isError: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(tint)

            Text(text)
                .font(isCode
                      ? .system(size: 11.5, weight: .medium, design: .monospaced)
                      : .system(size: 12, weight: .medium))
                .foregroundStyle(isError ? DesignTokens.Colors.stateAbort : DesignTokens.Colors.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 11)
        .frame(height: 26)
        .background(
            ZStack {
                VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow, state: .active)
                DesignTokens.Colors.bgGlassTint
            }
        )
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .strokeBorder(tint.opacity(0.32), lineWidth: 0.75)
        )
        .shadow(color: DesignTokens.Colors.capsuleShadow.opacity(0.65), radius: 8, x: 0, y: 4)
    }

    // MARK: - Helpers

    private var hairlineDivider: some View {
        Rectangle()
            .fill(DesignTokens.Colors.hairline)
            .frame(width: 1, height: 18)
    }

    private func handleOrbTap() {
        orchestrator.refreshPermissions()
        if orchestrator.lifecycleState == .yielded {
            Task { await orchestrator.resumeFromYield() }
            return
        }
        if !orchestrator.lifecycleState.isSessionActive && !orchestrator.permissions.apiKeyConfigured {
            isSetupPopoverPresented = true
            return
        }
        Task { await orchestrator.toggleSession() }
    }

    private func submitDraftCommand() {
        let trimmed = draftCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        draftCommand = ""
        if !orchestrator.permissions.apiKeyConfigured {
            isSetupPopoverPresented = true
            return
        }
        Task { await orchestrator.sendTextCommand(trimmed) }
    }

    private func modeIcon(_ mode: AgentMode) -> String {
        switch mode {
        case .act: return "cursorarrow.motionlines"
        case .guide: return "scope"
        case .voice: return "waveform"
        }
    }

    private func modeTitle(_ mode: AgentMode) -> String {
        switch mode {
        case .act: return "Act"
        case .guide: return "Guide"
        case .voice: return "Voice"
        }
    }

    private func modeTint(_ mode: AgentMode) -> Color {
        switch mode {
        case .act: return DesignTokens.Colors.stateAct
        case .guide: return DesignTokens.Colors.stateAnnotate
        case .voice: return DesignTokens.Colors.accentPrimary
        }
    }
}
