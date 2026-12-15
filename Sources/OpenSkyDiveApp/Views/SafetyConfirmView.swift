import OpenSkyDiveCore
import SwiftUI

/// Interactive safety-confirmation bar rendered in `SafetyConfirmPanel` right beside the pulsing amber target reticle.
/// Displays a self-explanatory category icon badge, ultra-short action summary, and `[✕ Esc]` / `[✓ ⏎]` buttons.
public struct SafetyConfirmView: View {
    public let confirmation: PendingConfirmation
    public let onApprove: () -> Void
    public let onReject: () -> Void

    public init(
        confirmation: PendingConfirmation,
        onApprove: @escaping () -> Void,
        onReject: @escaping () -> Void
    ) {
        self.confirmation = confirmation
        self.onApprove = onApprove
        self.onReject = onReject
    }

    private var categoryIcon: String {
        switch confirmation.category {
        case .financialTransactions: return "creditcard.trianglebadge.exclamationmark"
        case .sensitiveDataModification, .dataModification: return "doc.badge.gearshape.fill"
        case .communicationTool: return "paperplane.fill"
        case .accountCreation: return "person.badge.plus"
        case .userConsentManagement: return "hand.raised.square.fill"
        case .legalTermsAndAgreements: return "signature"
        case .securityAndIdentity: return "lock.shield.fill"
        case .destructiveAction: return "trash.fill"
        case .general: return "exclamationmark.shield.fill"
        }
    }

    private var shortSummary: String {
        let raw = confirmation.actionSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return confirmation.toolName }
        return raw.count > 28 ? String(raw.prefix(27)) + "…" : raw
    }

    public var body: some View {
        HStack(spacing: 10) {
            // Category icon badge
            ZStack {
                Circle()
                    .fill(DesignTokens.Colors.stateWarn.opacity(0.20))
                    .frame(width: 30, height: 30)
                Image(systemName: categoryIcon)
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(DesignTokens.Colors.stateWarn)
            }

            // Ultra-short action summary
            VStack(alignment: .leading, spacing: 1) {
                Text(shortSummary)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .lineLimit(1)
                Text(confirmation.toolName)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            // Reject [✕ Esc]
            Button(action: onReject) {
                HStack(spacing: 4) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                    Text("Esc")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                }
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(
                    Capsule()
                        .fill(DesignTokens.Colors.textPrimary.opacity(0.08))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(DesignTokens.Colors.hairline, lineWidth: 0.75)
                )
            }
            .buttonStyle(.plain)
            .help("Cancel (Esc)")

            // Approve [✓ ⏎]
            Button(action: onApprove) {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                    Text("⏎")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 11)
                .frame(height: 30)
                .background(
                    Capsule()
                        .fill(DesignTokens.Colors.stateWarn)
                )
            }
            .buttonStyle(.plain)
            .help("Allow action (Return)")
        }
        .padding(.horizontal, 10)
        .frame(height: 48)
        .background(
            ZStack {
                VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow, state: .active)
                DesignTokens.Colors.bgGlassTint
            }
        )
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .strokeBorder(DesignTokens.Colors.stateWarn.opacity(0.75), lineWidth: 1.4)
        )
        .shadow(color: DesignTokens.Colors.capsuleShadow, radius: 18, x: 0, y: 8)
        .padding(8)
        .fixedSize()
    }
}
