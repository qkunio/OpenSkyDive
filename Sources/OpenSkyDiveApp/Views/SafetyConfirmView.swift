import OpenSkyDiveCore
import SwiftUI

/// Exact OpenAI Skydive contextual in-place Safety Confirmation Popover:
/// Dark charcoal rounded popover (`#1A1B1E`, `cornerRadius: 12`) with crisp drop shadow inside generous
/// transparent panel padding and a downward-pointing triangle caret aimed directly at the hovered target button:
/// `[✓ white circle badge] Tab to <action> now` + subtle clickable Approve / Cancel buttons.
public struct SafetyConfirmView: View {
    public let confirmation: PendingConfirmation
    public let onApprove: () -> Void
    public let onReject: () -> Void

    @State private var isApproveHovered: Bool = false
    @State private var isCancelHovered: Bool = false

    public init(
        confirmation: PendingConfirmation,
        onApprove: @escaping () -> Void,
        onReject: @escaping () -> Void
    ) {
        self.confirmation = confirmation
        self.onApprove = onApprove
        self.onReject = onReject
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                // Clickable primary approve area: `[✓ white circle badge] Tab to <action> now`
                Button(action: onApprove) {
                    HStack(spacing: 8) {
                        ZStack {
                            Circle()
                                .fill(Color.white)
                                .frame(width: 20, height: 20)
                            Image(systemName: "checkmark")
                                .font(.system(size: 10.5, weight: .black))
                                .foregroundStyle(DesignTokens.Colors.safetyPopoverBg)
                        }

                        Text(confirmation.tabPromptLabel)
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(Color.white)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.vertical, 5)
                    .padding(.leading, 4)
                    .padding(.trailing, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.white.opacity(isApproveHovered ? 0.12 : 0.0))
                    )
                }
                .buttonStyle(.plain)
                .onHover { isApproveHovered = $0 }
                .help(L10n.t("按 Tab、点击或语音说「好的」立即确认", "Press Tab, click, or say \"yes\" to approve"))

                // Subtle divider + Cancel button (`Esc`)
                Rectangle()
                    .fill(Color.white.opacity(0.14))
                    .frame(width: 1, height: 18)

                Button(action: onReject) {
                    HStack(spacing: 4) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                        Text("Esc")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                    }
                    .foregroundStyle(Color.white.opacity(isCancelHovered ? 1.0 : 0.68))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.white.opacity(isCancelHovered ? 0.14 : 0.06))
                    )
                }
                .buttonStyle(.plain)
                .onHover { isCancelHovered = $0 }
                .help(L10n.t("按 Esc 或语音说「取消」放弃此操作", "Press Esc or say \"cancel\" to reject"))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: DesignTokens.Geometry.safetyPopoverCornerRadius, style: .continuous)
                    .fill(DesignTokens.Colors.safetyPopoverBg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.Geometry.safetyPopoverCornerRadius, style: .continuous)
                    .strokeBorder(DesignTokens.Colors.safetyPopoverBorder, lineWidth: 1)
            )

            // Downward-pointing triangle caret aimed cleanly at the hovered target button
            DownwardCaretShape()
                .fill(DesignTokens.Colors.safetyPopoverBg)
                .frame(width: 14, height: 7)
                .offset(y: -0.5)
        }
        // Unified shadow around popover + caret inside generous >=24pt transparent padding so shadow NEVER clips!
        .compositingGroup()
        .shadow(color: Color.black.opacity(0.42), radius: 16, x: 0, y: 8)
        .padding(.horizontal, DesignTokens.Geometry.panelShadowPaddingH)
        .padding(.vertical, DesignTokens.Geometry.panelShadowPaddingV)
        .fixedSize()
    }
}
