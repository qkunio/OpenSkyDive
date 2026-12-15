import AppKit
import OpenSkyDiveCore
import SwiftUI

/// Visual icon-driven Settings popover — zero paragraphs.
/// Reasoning tier (`⚡ Fast` | `◎ Deep` | `◈ Native CU`), Speed (`1× | 2× | ∞`),
/// Voice chips with instant chime preview, Edge Glow & Dock toggles, Hotkey chips, and Demo Preview.
public struct SettingsPopoverView: View {
    @Bindable public var orchestrator: OpenSkyDiveOrchestrator
    @Binding public var edgeGlowEnabled: Bool
    @Binding public var showDockIcon: Bool
    public let onOpenSetupGate: () -> Void

    public init(
        orchestrator: OpenSkyDiveOrchestrator,
        edgeGlowEnabled: Binding<Bool>,
        showDockIcon: Binding<Bool>,
        onOpenSetupGate: @escaping () -> Void
    ) {
        self.orchestrator = orchestrator
        self._edgeGlowEnabled = edgeGlowEnabled
        self._showDockIcon = showDockIcon
        self.onOpenSetupGate = onOpenSetupGate
    }

    public var body: some View {
        VStack(spacing: 12) {
            // 1. Reasoning Tier
            settingSection(icon: "cpu", title: "Engine") {
                HStack(spacing: 3) {
                    ForEach(ReasoningTier.allCases) { tier in
                        let selected = orchestrator.reasoningTier == tier
                        Button {
                            Task { await orchestrator.setReasoningTier(tier) }
                        } label: {
                            HStack(spacing: 4) {
                                Text(tierGlyph(tier))
                                    .font(.system(size: 11, weight: .bold))
                                Text(tierLabel(tier))
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                            .foregroundStyle(selected ? .white : DesignTokens.Colors.textPrimary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 28)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(selected ? DesignTokens.Colors.accentPrimary : .clear)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(DesignTokens.Colors.textPrimary.opacity(0.06))
                )
            }

            // 2. Cursor Speed (`1× | 2× | ∞`)
            settingSection(icon: "gauge.with.dots.needle.67percent", title: "Speed") {
                HStack(spacing: 3) {
                    ForEach(SpeedPreset.allCases) { preset in
                        let selected = orchestrator.speedPreset == preset
                        Button {
                            orchestrator.speedPreset = preset
                        } label: {
                            Text(preset.label)
                                .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(selected ? .white : DesignTokens.Colors.textPrimary)
                                .frame(maxWidth: .infinity)
                                .frame(height: 28)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(selected ? DesignTokens.Colors.stateAct : .clear)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(DesignTokens.Colors.textPrimary.opacity(0.06))
                )
            }

            // 3. Gemini 4 Live Voices (instant chime preview)
            settingSection(icon: "waveform.circle", title: "Voice") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 3), spacing: 5) {
                    ForEach(GeminiVoice.allCases) { voice in
                        let selected = orchestrator.voice == voice
                        Button {
                            SoundChimePlayer.playPreview(for: voice.rawValue)
                            Task { await orchestrator.setVoice(voice) }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: selected ? "speaker.wave.2.fill" : "speaker.wave.1")
                                    .font(.system(size: 9.5, weight: .semibold))
                                Text(voice.rawValue)
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                            .foregroundStyle(selected ? DesignTokens.Colors.stateSee : DesignTokens.Colors.textPrimary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 26)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(selected
                                          ? DesignTokens.Colors.stateSee.opacity(0.16)
                                          : DesignTokens.Colors.textPrimary.opacity(0.05))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(
                                        selected ? DesignTokens.Colors.stateSee.opacity(0.55) : DesignTokens.Colors.hairline,
                                        lineWidth: 0.75
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider().opacity(0.5)

            // 4. Visual & Dock Toggles + Keycap Legend
            VStack(spacing: 8) {
                HStack {
                    Label("Edge glow", systemImage: "viewfinder")
                        .font(.system(size: 12.5, weight: .medium))
                    Spacer()
                    Toggle("", isOn: $edgeGlowEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                }

                HStack {
                    Label("Dock icon", systemImage: "dock.rectangle")
                        .font(.system(size: 12.5, weight: .medium))
                    Spacer()
                    Toggle("", isOn: $showDockIcon)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                }

                HStack(spacing: 8) {
                    Label("Controls", systemImage: "command")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                    Spacer()
                    HStack(spacing: 4) {
                        KeycapChip("⌃ Space", compact: true)
                        KeycapChip("Esc×2", accent: DesignTokens.Colors.stateAbort, compact: true)
                    }
                }
            }

            Divider().opacity(0.5)

            // 5. Dry-Run Demo Preview + Key Gate Shortcut
            HStack(spacing: 8) {
                Button {
                    orchestrator.triggerDemoPreview()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: orchestrator.isDemoPreviewRunning ? "stop.fill" : "play.tv")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(orchestrator.isDemoPreviewRunning ? "Stop Demo" : "Demo Preview")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(orchestrator.isDemoPreviewRunning ? DesignTokens.Colors.stateAnnotate : DesignTokens.Colors.accentPrimary)
                    )
                }
                .buttonStyle(.plain)
                .disabled(orchestrator.lifecycleState.isSessionActive && !orchestrator.isDemoPreviewRunning)

                Button {
                    onOpenSetupGate()
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(orchestrator.permissions.apiKeyConfigured
                                  ? DesignTokens.Colors.stateReady
                                  : DesignTokens.Colors.stateWarn)
                            .frame(width: 6.5, height: 6.5)
                        Text(orchestrator.isUsingEnvironmentAPIKey ? "ENV" : (orchestrator.permissions.apiKeyConfigured ? "Key" : "Setup"))
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    }
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(DesignTokens.Colors.textPrimary.opacity(0.06))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(DesignTokens.Colors.hairline, lineWidth: 0.75)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .frame(width: 288)
    }

    private func settingSection<Content: View>(
        icon: String,
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            content()
        }
    }

    private func tierGlyph(_ tier: ReasoningTier) -> String {
        switch tier {
        case .fast: return "⚡"
        case .deep: return "◎"
        case .nativeCU: return "◈"
        }
    }

    private func tierLabel(_ tier: ReasoningTier) -> String {
        switch tier {
        case .fast: return "Fast"
        case .deep: return "Deep"
        case .nativeCU: return "Native"
        }
    }
}
