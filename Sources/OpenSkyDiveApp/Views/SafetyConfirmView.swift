import OpenSkyDiveCore
import SwiftUI

/// Exact OpenAI Skydive contextual in-place Safety Confirmation Popover:
/// Dark charcoal rounded popover (`#1A1B1E`, `cornerRadius: 12`) with adaptive directional caret
/// (`PopoverCaretShape(edge:)` pointing DOWN when above target, UP when flipped below target) and
/// Wave-1's `ReviewCountdownBadge(progress:isVoiceArmed:)` supporting Tab, click, or verbal approval.
public struct SafetyConfirmView: View {
    public let confirmation: PendingConfirmation
    public let caretEdge: VerticalEdge
    public let caretHorizontalOffset: CGFloat
    public let countdownProgress: Double?
    public let isVoiceArmed: Bool
    public let onApprove: () -> Void
    public let onReject: () -> Void

    @State private var isApproveHovered: Bool = false
    @State private var isCancelHovered: Bool = false

    public init(
        confirmation: PendingConfirmation,
        caretEdge: VerticalEdge = .bottom,
        caretHorizontalOffset: CGFloat = 0,
        countdownProgress: Double? = nil,
        isVoiceArmed: Bool = false,
        onApprove: @escaping () -> Void,
        onReject: @escaping () -> Void
    ) {
        self.confirmation = confirmation
        self.caretEdge = caretEdge
        self.caretHorizontalOffset = caretHorizontalOffset
        self.countdownProgress = countdownProgress
        self.isVoiceArmed = isVoiceArmed
        self.onApprove = onApprove
        self.onReject = onReject
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Upward-pointing caret when popover flipped BELOW a target near the top of the screen
            if caretEdge == .top {
                PopoverCaretShape(edge: .top)
                    .fill(DesignTokens.Colors.safetyPopoverBg)
                    .frame(width: 14, height: 7)
                    .offset(x: caretHorizontalOffset, y: 0.5)
            }

            HStack(spacing: 10) {
                // Clickable primary approve area: `[ReviewCountdownBadge] Tab to <action> now`
                Button(action: onApprove) {
                    HStack(spacing: 7) {
                        ReviewCountdownBadge(
                            progress: countdownProgress,
                            isVoiceArmed: isVoiceArmed,
                            badgeSize: 20,
                            checkmarkColor: DesignTokens.Colors.safetyPopoverBg
                        )

                        VStack(alignment: .leading, spacing: 1) {
                            Text(confirmation.tabPromptLabel)
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(Color.white)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)

                            if isVoiceArmed {
                                HStack(spacing: 3.5) {
                                    Image(systemName: "mic.fill")
                                        .font(.system(size: 8.5, weight: .semibold))
                                        .foregroundStyle(DesignTokens.Colors.orbCyanCore)
                                    Text(L10n.t("或直接说「确认 / 好的」", "or say \"yes\" / \"go ahead\""))
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(Color.white.opacity(0.60))
                                        .lineLimit(1)
                                        .fixedSize(horizontal: true, vertical: false)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    .padding(.leading, 3)
                    .padding(.trailing, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.white.opacity(isApproveHovered ? 0.12 : 0.0))
                    )
                }
                .buttonStyle(.plain)
                .onHover { isApproveHovered = $0 }
                .help(L10n.t("按 Tab、点击或语音说「确认」立即执行", "Press Tab, click, or say \"yes\" to approve"))

                // Subtle divider + Cancel button (`Esc`)
                Rectangle()
                    .fill(Color.white.opacity(0.14))
                    .frame(width: 1, height: 20)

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

            // Downward-pointing caret when popover sits ABOVE the target button
            if caretEdge == .bottom {
                PopoverCaretShape(edge: .bottom)
                    .fill(DesignTokens.Colors.safetyPopoverBg)
                    .frame(width: 14, height: 7)
                    .offset(x: caretHorizontalOffset, y: -0.5)
            }
        }
        // Unified shadow around popover + caret inside generous >=24pt transparent padding so shadow NEVER clips!
        .compositingGroup()
        .shadow(color: Color.black.opacity(0.42), radius: 16, x: 0, y: 8)
        .padding(.horizontal, DesignTokens.Geometry.panelShadowPaddingH)
        .padding(.vertical, DesignTokens.Geometry.panelShadowPaddingV)
        .fixedSize()
    }
}
