import CoreGraphics
import Foundation

public enum AgentLifecycleState: String, Sendable, Equatable, CaseIterable {
    case idle
    case connecting
    case listening
    case thinking
    case acting
    case guiding
    case awaitingConfirmation
    case yielded
    case aborted
    case error

    public var isSessionActive: Bool {
        switch self {
        case .idle, .error:
            return false
        case .connecting, .listening, .thinking, .acting, .guiding, .awaitingConfirmation, .yielded, .aborted:
            return true
        }
    }

    public var defaultTaskLabel: String {
        switch self {
        case .idle: return L10n.t("待命", "Ready")
        case .connecting: return L10n.t("连接中…", "Connecting...")
        case .listening: return L10n.t("聆听中", "Listening")
        case .thinking: return L10n.t("处理中", "Working")
        case .acting: return L10n.t("处理中", "Working")
        case .guiding: return L10n.t("屏幕引导", "Showing guide")
        case .awaitingConfirmation: return L10n.t("等待确认", "Confirm action")
        case .yielded: return L10n.t("已暂停 · 你正在控制", "Paused — you have control")
        case .aborted: return L10n.t("已停止", "Stopped")
        case .error: return L10n.t("需要注意", "Needs attention")
        }
    }
}

/// Unified natural-language mode (`.act` is the Skydive default with BOTH Desktop CU + Spatial Overlays).
/// `.guide` and `.voice` remain available programmatically for overlay-only or chat-only contexts.
public enum AgentMode: String, Sendable, Equatable, CaseIterable, Identifiable {
    case act
    case guide
    case voice

    public var id: String { rawValue }
}

/// Top-center floating HUD presentation mode, seamlessly toggled via `⌘D` or Orb/Mic click.
public enum HUDPresentationMode: String, Sendable, Equatable, CaseIterable, Identifiable {
    /// Horizontal frosted glass command bar (default on launch & typing).
    case expandedBar
    /// Signature 7-lobe glowing Cloud-Orb perched directly atop the frosted status pill.
    case compactOrb

    public var id: String { rawValue }
}

/// Physical cursor movement, drag, scroll, and typing cadence (independent of model speed).
public enum ActionSpeed: String, Sendable, Equatable, CaseIterable, Identifiable {
    case deliberate
    case balanced
    case fast

    public var id: String { rawValue }

    // Backward-compatible static aliases
    public static let normal: ActionSpeed = .deliberate
    public static let instant: ActionSpeed = .fast

    public var displayName: String {
        switch self {
        case .deliberate: return L10n.t("稳健", "Deliberate")
        case .balanced: return L10n.t("均衡", "Balanced")
        case .fast: return L10n.t("极速", "Fast")
        }
    }

    public var label: String { displayName }

    public var subtitle: String {
        switch self {
        case .deliberate: return L10n.t("放慢光标与输入节奏，便于看清每一步操作", "Slower glide so you can watch every click")
        case .balanced: return L10n.t("自然顺滑的日常操控节奏", "Natural, crisp everyday pace")
        case .fast: return L10n.t("最快点击与输入速度，适合高效自动化", "Maximum click and typing speed")
        }
    }

    public var cursorGlideDuration: TimeInterval {
        switch self {
        case .deliberate: return 0.28
        case .balanced: return 0.12
        case .fast: return 0.02
        }
    }

    public var glideSteps: Int {
        switch self {
        case .deliberate: return 16
        case .balanced: return 9
        case .fast: return 3
        }
    }

    public var dragSteps: Int {
        switch self {
        case .deliberate: return 22
        case .balanced: return 12
        case .fast: return 6
        }
    }

    public var dragStepDelayMs: Int {
        switch self {
        case .deliberate: return 12
        case .balanced: return 6
        case .fast: return 3
        }
    }

    public var scrollChunks: Int32 {
        switch self {
        case .deliberate: return 10
        case .balanced: return 7
        case .fast: return 3
        }
    }

    public var scrollStepDelayMs: Int {
        switch self {
        case .deliberate: return 16
        case .balanced: return 10
        case .fast: return 0
        }
    }

    public var typingChunkDelayMs: Int {
        switch self {
        case .deliberate: return 18
        case .balanced: return 8
        case .fast: return 2
        }
    }

    public var postActionSettleNanoseconds: UInt64 {
        switch self {
        case .deliberate: return 210_000_000
        case .balanced: return 110_000_000
        case .fast: return 55_000_000
        }
    }
}

public typealias SpeedPreset = ActionSpeed

/// Gemini 4 Live reasoning & computer-use engine mode.
public enum ModelSpeed: String, Sendable, Equatable, CaseIterable, Identifiable {
    /// Balanced latency and reasoning (`thinkingLevel: LOW`).
    case `default`
    /// Instant Skydive responsiveness (`thinkingLevel: MINIMAL`, default).
    case fastest
    /// Gemini 4 built-in `computerUse: ENVIRONMENT_DESKTOP` (`thinkingLevel: LOW`).
    case nativeCU

    public var id: String { rawValue }

    // Backward-compatible static aliases for ReasoningTier callers
    public static let fast: ModelSpeed = .fastest
    public static let deep: ModelSpeed = .default

    public var displayName: String {
        switch self {
        case .default: return L10n.t("标准", "Default")
        case .fastest: return L10n.t("极速", "Fastest")
        case .nativeCU: return L10n.t("原生 CU", "Native CU")
        }
    }

    public var subtitle: String {
        switch self {
        case .default: return L10n.t("兼顾推理深度与屏幕识别精度", "Balanced reasoning & vision fidelity")
        case .fastest: return L10n.t("超低延迟，实时高频操控桌面", "Lowest latency for rapid desktop control")
        case .nativeCU: return L10n.t("启用 Gemini 4 原生桌面控制能力", "Built-in Gemini 4 Desktop Computer Use")
        }
    }

    public var thinkingLevelWireValue: String {
        switch self {
        case .fastest: return "MINIMAL"
        case .default: return "LOW"
        case .nativeCU: return "LOW"
        }
    }

    public var usesInteractionStatusLifecycle: Bool {
        self != .fastest
    }

    public var supportsToolResponseScheduling: Bool {
        self == .fastest
    }

    public var streamMaxDimension: Int {
        switch self {
        case .fastest: return 1152
        case .default, .nativeCU: return 1280
        }
    }

    public var streamJPEGQuality: Double {
        switch self {
        case .fastest: return 0.72
        case .default, .nativeCU: return 0.80
        }
    }
}

public typealias ReasoningTier = ModelSpeed

/// Controls whether Gemini 4 Live replies are shown as floating visual cards + spoken audio, or silent visual cards only.
public enum ResponseStyle: String, Sendable, Equatable, CaseIterable, Identifiable {
    /// Instant streaming Skydive text cards + Gemini 4 Live spoken voice replies (default).
    case cardsAndVoice
    /// Silent visual mode: mutes speaker playback while streaming replies into floating Skydive cards with trailing `●`.
    case cardsOnly

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .cardsAndVoice: return L10n.t("卡片 + 语音", "Visual Cards + Voice")
        case .cardsOnly: return L10n.t("仅画面卡片", "Visual Cards Only")
        }
    }

    public var subtitle: String {
        switch self {
        case .cardsAndVoice: return L10n.t("屏幕悬浮卡片与 Gemini Live 语音同步回复", "Floating screen cards plus spoken Gemini Live voice")
        case .cardsOnly: return L10n.t("静音模式，仅以悬浮卡片流式呈现回复", "Silent floating streaming cards without audio playback")
        }
    }

    public var speaksAloud: Bool {
        self == .cardsAndVoice
    }
}

public enum GeminiVoice: String, Sendable, Equatable, CaseIterable, Identifiable {
    case kore = "Kore"
    case puck = "Puck"
    case zephyr = "Zephyr"
    case fenrir = "Fenrir"
    case aoede = "Aoede"
    case charon = "Charon"

    public var id: String { rawValue }
}

public enum PermissionKind: String, Sendable, Equatable, CaseIterable, Identifiable {
    case screenRecording
    case accessibility
    case microphone
    case camera

    public var id: String { rawValue }
}

public struct PermissionStatus: Sendable, Equatable {
    public var screenRecording: Bool
    public var accessibility: Bool
    public var microphone: Bool
    public var camera: Bool
    public var apiKeyConfigured: Bool

    public init(
        screenRecording: Bool = false,
        accessibility: Bool = false,
        microphone: Bool = false,
        camera: Bool = false,
        apiKeyConfigured: Bool = false
    ) {
        self.screenRecording = screenRecording
        self.accessibility = accessibility
        self.microphone = microphone
        self.camera = camera
        self.apiKeyConfigured = apiKeyConfigured
    }

    /// Required macOS permissions for seeing & controlling the desktop (Microphone & Camera are optional).
    public var requiredPermissionsGranted: Bool {
        screenRecording && accessibility
    }

    /// Ready to start typing/guiding/controlling macOS even if Microphone was skipped.
    public var isReadyToStart: Bool {
        requiredPermissionsGranted && apiKeyConfigured
    }

    public var allCorePermissionsGranted: Bool {
        screenRecording && accessibility && microphone
    }

    public var isFullyReady: Bool {
        allCorePermissionsGranted && apiKeyConfigured
    }
}

public enum TelemetryEventStatus: String, Sendable, Equatable {
    case pending
    case executed
    case awaitingConfirm
    case cancelled
    case error
}

public struct TelemetryEvent: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let timestamp: Date
    public let toolName: String
    public let summary: String
    public let intent: String
    public var status: TelemetryEventStatus

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        toolName: String,
        summary: String,
        intent: String,
        status: TelemetryEventStatus
    ) {
        self.id = id
        self.timestamp = timestamp
        self.toolName = toolName
        self.summary = summary
        self.intent = intent
        self.status = status
    }
}

public enum TranscriptRole: String, Sendable, Equatable {
    case user
    case assistant
    case system
}

public struct TranscriptSnippet: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let role: TranscriptRole
    public let text: String
    public let timestamp: Date

    public init(
        id: UUID = UUID(),
        role: TranscriptRole,
        text: String,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.timestamp = timestamp
    }
}

public enum SafetyPolicyCategory: String, Sendable, Equatable, CaseIterable {
    case financialTransactions = "FINANCIAL_TRANSACTIONS"
    case sensitiveDataModification = "SENSITIVE_DATA_MODIFICATION"
    case communicationTool = "COMMUNICATION_TOOL"
    case accountCreation = "ACCOUNT_CREATION"
    case dataModification = "DATA_MODIFICATION"
    case userConsentManagement = "USER_CONSENT_MANAGEMENT"
    case legalTermsAndAgreements = "LEGAL_TERMS_AND_AGREEMENTS"
    case securityAndIdentity = "SECURITY_AND_IDENTITY"
    case destructiveAction = "DESTRUCTIVE_ACTION"
    case general = "GENERAL"
}

public struct PendingConfirmation: Sendable, Equatable, Identifiable {
    public let id: String
    public let callID: String
    public let toolName: String
    public let actionSummary: String
    public let reason: String
    public let category: SafetyPolicyCategory
    public let normalizedPoint: NormalizedPoint?
    public let displayPoint: CGPoint?
    public let isBuiltInSafetyDecision: Bool

    public init(
        id: String = UUID().uuidString,
        callID: String,
        toolName: String,
        actionSummary: String,
        reason: String,
        category: SafetyPolicyCategory,
        normalizedPoint: NormalizedPoint?,
        displayPoint: CGPoint?,
        isBuiltInSafetyDecision: Bool = false
    ) {
        self.id = id
        self.callID = callID
        self.toolName = toolName
        self.actionSummary = actionSummary
        self.reason = reason
        self.category = category
        self.normalizedPoint = normalizedPoint
        self.displayPoint = displayPoint
        self.isBuiltInSafetyDecision = isBuiltInSafetyDecision
    }

    /// Formats the signature Skydive contextual popover prompt following system language:
    /// - Chinese: `"按 Tab 立即发送邮件"` / `"按 Tab 确认操作"`
    /// - English: `"Tab to send email now"` / `"Tab to continue now"`
    public var tabPromptLabel: String {
        var trimmed = actionSummary
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".!。！"))

        if L10n.isChinese {
            guard !trimmed.isEmpty else { return "按 Tab 确认操作" }
            if trimmed.hasPrefix("按 Tab") { return trimmed }
            if trimmed.lowercased().hasPrefix("tab to ") {
                trimmed = String(trimmed.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if trimmed.lowercased().hasSuffix(" now") {
                trimmed = String(trimmed.dropLast(4)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if trimmed.hasPrefix("立即") {
                trimmed = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard !trimmed.isEmpty else { return "按 Tab 确认操作" }
            let startsWithASCII = trimmed.unicodeScalars.first.map { $0.isASCII } ?? false
            return startsWithASCII ? "按 Tab 立即 \(trimmed)" : "按 Tab 立即\(trimmed)"
        } else {
            guard !trimmed.isEmpty else { return "Tab to continue now" }
            if trimmed.lowercased().hasPrefix("tab to ") { return trimmed }
            if trimmed.hasPrefix("按 Tab 立即") {
                trimmed = String(trimmed.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard !trimmed.isEmpty else { return "Tab to continue now" }
            let phrase: String
            if let first = trimmed.first, first.isUppercase,
               trimmed.dropFirst().first?.isLowercase == true {
                phrase = first.lowercased() + trimmed.dropFirst()
            } else {
                phrase = trimmed
            }
            if phrase.lowercased().hasSuffix(" now") {
                return "Tab to \(phrase)"
            }
            return "Tab to \(phrase) now"
        }
    }
}
