import OpenSkyDiveCore
import SwiftUI

/// Zero-prose 4-tile hardware status gate (`[Screen]` `[Control]` `[Mic]` `[Key]`).
/// Each tile shows live emerald/amber state; clicking opens the exact macOS System Settings pane
/// or focuses the inline `GEMINI_API_KEY` field.
public struct SetupGatePopoverView: View {
    @Bindable public var orchestrator: OpenSkyDiveOrchestrator

    @State private var showKeyInput: Bool = false
    @State private var keyDraft: String = ""
    @State private var revealKey: Bool = false
    @State private var savedFlash: Bool = false
    @FocusState private var isKeyFieldFocused: Bool

    public init(orchestrator: OpenSkyDiveOrchestrator) {
        self.orchestrator = orchestrator
    }

    private var readyCount: Int {
        [
            orchestrator.permissions.screenRecording,
            orchestrator.permissions.accessibility,
            orchestrator.permissions.microphone,
            orchestrator.permissions.apiKeyConfigured
        ].filter { $0 }.count
    }

    public var body: some View {
        VStack(spacing: 14) {
            // Minimal brand + 4-dot readiness strip
            HStack(spacing: 10) {
                OpenSkyDiveLogoMark(size: 26)
                Text("OpenSkyDive")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                Spacer()
                readinessDots
            }

            // 4 Interactive Hardware Tiles
            HStack(spacing: 8) {
                hardwareTile(
                    icon: "macwindow.on.rectangle",
                    title: "Screen",
                    ready: orchestrator.permissions.screenRecording,
                    badge: nil
                ) {
                    orchestrator.requestPermission(.screenRecording)
                    if !orchestrator.permissions.screenRecording {
                        orchestrator.openSystemSettings(for: .screenRecording)
                    }
                }

                hardwareTile(
                    icon: "cursorarrow.click.2",
                    title: "Control",
                    ready: orchestrator.permissions.accessibility,
                    badge: nil
                ) {
                    orchestrator.requestPermission(.accessibility)
                    if !orchestrator.permissions.accessibility {
                        orchestrator.openSystemSettings(for: .accessibility)
                    }
                }

                hardwareTile(
                    icon: "mic.fill",
                    title: "Mic",
                    ready: orchestrator.permissions.microphone,
                    badge: nil
                ) {
                    orchestrator.requestPermission(.microphone)
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 500_000_000)
                        orchestrator.refreshPermissions()
                        if !orchestrator.permissions.microphone {
                            orchestrator.openSystemSettings(for: .microphone)
                        }
                    }
                }

                hardwareTile(
                    icon: "key.horizontal.fill",
                    title: "Key",
                    ready: orchestrator.permissions.apiKeyConfigured,
                    badge: orchestrator.isUsingEnvironmentAPIKey ? "ENV" : nil
                ) {
                    withAnimation(DesignTokens.Motion.springSnappy) {
                        showKeyInput.toggle()
                    }
                    if showKeyInput {
                        isKeyFieldFocused = true
                    }
                }
            }

            // Inline API Key Input (auto-open when missing or toggled via Key tile)
            if showKeyInput || !orchestrator.permissions.apiKeyConfigured {
                inlineKeyField
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(14)
        .frame(width: 392)
        .onAppear {
            orchestrator.refreshPermissions()
            if !orchestrator.permissions.apiKeyConfigured {
                showKeyInput = true
            }
        }
        .task {
            // Live 1.0s TCC polling while popover is open so toggling System Settings pops green instantly.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                orchestrator.refreshPermissions()
            }
        }
    }

    private var readinessDots: some View {
        HStack(spacing: 4) {
            let flags = [
                orchestrator.permissions.screenRecording,
                orchestrator.permissions.accessibility,
                orchestrator.permissions.microphone,
                orchestrator.permissions.apiKeyConfigured
            ]
            ForEach(0..<flags.count, id: \.self) { idx in
                Circle()
                    .fill(flags[idx] ? DesignTokens.Colors.stateReady : DesignTokens.Colors.stateWarn.opacity(0.45))
                    .frame(width: 6.5, height: 6.5)
            }
        }
        .accessibilityLabel("\(readyCount) of 4 ready")
    }

    private func hardwareTile(
        icon: String,
        title: String,
        ready: Bool,
        badge: String?,
        action: @escaping () -> Void
    ) -> some View {
        let tint = ready ? DesignTokens.Colors.stateReady : DesignTokens.Colors.stateWarn
        return Button(action: action) {
            ZStack(alignment: .topTrailing) {
                VStack(spacing: 7) {
                    Image(systemName: icon)
                        .font(.system(size: 21, weight: .medium))
                        .foregroundStyle(ready ? DesignTokens.Colors.textPrimary : tint)
                        .frame(height: 26)

                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(DesignTokens.Colors.textPrimary)

                    if let badge {
                        Text(badge)
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(DesignTokens.Colors.stateReady)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(DesignTokens.Colors.stateReady.opacity(0.14)))
                    } else {
                        Circle()
                            .fill(tint)
                            .frame(width: 5, height: 5)
                            .opacity(ready ? 0 : 0.85)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 86)
                .background(
                    RoundedRectangle(cornerRadius: DesignTokens.Geometry.tileCornerRadius, style: .continuous)
                        .fill(tint.opacity(ready ? 0.08 : 0.10))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.Geometry.tileCornerRadius, style: .continuous)
                        .strokeBorder(tint.opacity(ready ? 0.36 : 0.50), lineWidth: 1)
                )

                Image(systemName: ready ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(tint)
                    .padding(6)
            }
        }
        .buttonStyle(.plain)
        .scaleEffect(ready ? 1.0 : 0.99)
        .animation(DesignTokens.Motion.springBouncy, value: ready)
    }

    private var inlineKeyField: some View {
        HStack(spacing: 6) {
            Image(systemName: "key.fill")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(DesignTokens.Colors.textSecondary)

            Group {
                if revealKey {
                    TextField("GEMINI_API_KEY", text: $keyDraft)
                } else {
                    SecureField("GEMINI_API_KEY", text: $keyDraft)
                }
            }
            .textFieldStyle(.plain)
            .font(.system(size: 12.5, weight: .medium, design: .monospaced))
            .focused($isKeyFieldFocused)
            .onSubmit { saveKey() }

            Button {
                revealKey.toggle()
            } label: {
                Image(systemName: revealKey ? "eye.slash" : "eye")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            .buttonStyle(.plain)

            if orchestrator.permissions.apiKeyConfigured && !orchestrator.isUsingEnvironmentAPIKey {
                Button {
                    orchestrator.clearStoredAPIKey()
                    keyDraft = ""
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(DesignTokens.Colors.stateAbort)
                }
                .buttonStyle(.plain)
                .help("Clear Keychain key")
            }

            Button {
                saveKey()
            } label: {
                Image(systemName: savedFlash ? "checkmark" : "return")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(
                        Circle()
                            .fill(savedFlash ? DesignTokens.Colors.stateReady : DesignTokens.Colors.accentPrimary)
                    )
            }
            .buttonStyle(.plain)
            .disabled(keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(DesignTokens.Colors.textPrimary.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(DesignTokens.Colors.hairline, lineWidth: 0.75)
        )
    }

    private func saveKey() {
        let trimmed = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        orchestrator.saveAPIKey(trimmed)
        keyDraft = ""
        savedFlash = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            savedFlash = false
            if orchestrator.permissions.apiKeyConfigured {
                withAnimation(DesignTokens.Motion.springSnappy) {
                    showKeyInput = false
                }
            }
        }
    }
}
