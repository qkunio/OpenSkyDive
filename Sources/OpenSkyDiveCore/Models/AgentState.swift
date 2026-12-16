import CoreGraphics
import Foundation

public enum AgentLifecycleState: String, Sendable, Equatable, CaseIterable {
    case idle
    case connecting
    case listening
    case speaking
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
        case .connecting, .listening, .speaking, .thinking, .acting, .guiding, .awaitingConfirmation, .yielded, .aborted:
            return true
        }
    }

    public var defaultTaskLabel: String {
        switch self {
        case .idle: return L10n.t("待命", "Ready")
        case .connecting: return L10n.t("连接中…", "Connecting...")
        case .listening: return L10n.t("聆听中", "Listening")
        case .speaking: return L10n.t("播报中", "Speaking")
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

/// Unified natural-language mode (`.act` is the Skydive default with Desktop CU + Native macOS Tools + Spatial Overlays).
/// `.guide` and `.voice` remain available programmatically for overlay-only or chat-only contexts.
public enum AgentMode: String, Sendable, Equatable, CaseIterable, Identifiable {
    case act
    case guide
    case voice

    public var id: String { rawValue }
}

/// Top-center floating HUD presentation mode, independently foldable without changing mic mute state.
public enum HUDPresentationMode: String, Sendable, Equatable, CaseIterable, Identifiable {
    /// Horizontal frosted glass command bar (`Control computer` / `Talk or type`).
    case expandedBar
    /// Signature glowing Cloud-Orb perched directly atop the frosted status pill.
    case compactOrb

    public var id: String { rawValue }
}

/// Controls whether OpenSkyDive keeps key focus or yields back to the user's active app when acting.
public enum KeepFocusMode: String, Sendable, Equatable, CaseIterable, Identifiable {
    case automatic
    case always
    case never

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .automatic: return L10n.t("自动", "Automatic")
        case .always: return L10n.t("始终保持", "Always")
        case .never: return L10n.t("从不保持", "Never")
        }
    }

    public var subtitle: String {
        switch self {
        case .automatic:
            return L10n.t("输入指令时聚焦，提交后自动交还焦点给目标应用", "Focuses while typing and yields back when acting on apps")
        case .always:
            return L10n.t("保持悬浮栏焦点，方便持续输入后续指令", "Keep typing focus in OpenSkyDive across turns")
        case .never:
            return L10n.t("悬浮栏尽量不抢占焦点，完全交由语音操控", "Avoid activating OpenSkyDive unless explicitly clicked")
        }
    }
}

/// Controls whether OpenSkyDive shows its dedicated virtual dart pointer or drives the native cursor visibly.
public enum PointerStyle: String, Sendable, Equatable, CaseIterable, Identifiable {
    case skydiveVirtual
    case systemCursor

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .skydiveVirtual: return L10n.t("Skydive 虚拟指针", "Skydive Pointer")
        case .systemCursor: return L10n.t("系统光标", "System Cursor")
        }
    }

    public var subtitle: String {
        switch self {
        case .skydiveVirtual:
            return L10n.t("在屏幕上渲染专用虚拟指示指针与点击环", "Renders Skydive's visual pointer indicator alongside actions")
        case .systemCursor:
            return L10n.t("直接以原生 macOS 系统光标平滑移动和点击", "Moves and clicks directly with the native macOS cursor")
        }
    }
}

/// Controls whether microphone streaming is continuously open (full-duplex) or push-to-talk.
public enum VoiceInputMode: String, Sendable, Equatable, CaseIterable, Identifiable {
    case alwaysOnDuplex
    case pushToTalk

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .alwaysOnDuplex: return L10n.t("全双工实时聆听", "Always-On Duplex")
        case .pushToTalk: return L10n.t("按住说话", "Push-to-Talk")
        }
    }

    public var subtitle: String {
        switch self {
        case .alwaysOnDuplex:
            return L10n.t("持续开启麦克风，支持随时插话打断与中途转向", "Continuous open mic with instant verbal barge-in")
        case .pushToTalk:
            return L10n.t("仅在按住快捷键或按钮时传输语音，零误触发", "Streams microphone only while holding Push-to-Talk")
        }
    }
}

/// Actionable recovery destination attached to non-fatal status banners.
public enum NoticeRecoveryAction: String, Sendable, Equatable, CaseIterable, Identifiable {
    case openMicSettings
    case openAudioSettings
    case openAccessibilitySettings
    case openScreenRecordingSettings
    case openSettingsAPIKey
    case retrySession

    public var id: String { rawValue }

    public var buttonTitle: String {
        switch self {
        case .openMicSettings: return L10n.t("开启麦克风权限", "Mic Settings")
        case .openAudioSettings: return L10n.t("切换麦克风", "Switch Mic")
        case .openAccessibilitySettings: return L10n.t("开启辅助功能", "Fix Accessibility")
        case .openScreenRecordingSettings: return L10n.t("开启屏幕录制", "Screen Settings")
        case .openSettingsAPIKey: return L10n.t("配置 API 密钥", "Set API Key")
        case .retrySession: return L10n.t("重新连接", "Retry")
        }
    }
}

/// Describes an available macOS CoreAudio input device for Settings selection.
public struct AudioDeviceInfo: Sendable, Equatable, Identifiable {
    public let id: String
    public let uid: String
    public let name: String
    public let isDefault: Bool
    public let isBluetooth: Bool

    public init(uid: String, name: String, isDefault: Bool = false, isBluetooth: Bool = false) {
        self.id = uid
        self.uid = uid
        self.name = name
        self.isDefault = isDefault
        self.isBluetooth = isBluetooth
    }
}

/// Compact semantic snapshot of the user's active macOS application and focused window.
public struct DesktopWindowContext: Sendable, Equatable {
    public let appName: String
    public let bundleIdentifier: String?
    public let windowTitle: String?
    public let selectedText: String?
    public let displayID: CGDirectDisplayID
    public let timestamp: Date

    public init(
        appName: String,
        bundleIdentifier: String? = nil,
        windowTitle: String? = nil,
        selectedText: String? = nil,
        displayID: CGDirectDisplayID = CGMainDisplayID(),
        timestamp: Date = Date()
    ) {
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.windowTitle = windowTitle
        self.selectedText = selectedText
        self.displayID = displayID
        self.timestamp = timestamp
    }

    /// Compact single-line context summary injected silently without interrupting generation.
    public var compactPromptSummary: String {
        var parts: [String] = ["app=\"\(appName)\""]
        if let bundle = bundleIdentifier, !bundle.isEmpty {
            parts.append("bundle=\"\(bundle)\"")
        }
        if let title = windowTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            let clippedTitle = title.count > 90 ? String(title.prefix(89)) + "…" : title
            parts.append("window=\"\(clippedTitle)\"")
        }
        if let sel = selectedText?.trimmingCharacters(in: .whitespacesAndNewlines), !sel.isEmpty {
            let clippedSel = sel.count > 160 ? String(sel.prefix(159)) + "…" : sel
            parts.append("selected_text=\"\(clippedSel)\"")
        }
        return "[ACTIVE_MACOS_CONTEXT] " + parts.joined(separator: " ")
    }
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

/// Gemini 4 Live reasoning speed tier (matches real OpenAI Skydive's `Default` / `Fastest` split).
/// Note: Built-in `computerUse` (`ENVIRONMENT_DESKTOP`) is unsupported on `gemini-4-live`, so `.nativeCU` is removed.
public enum ModelSpeed: String, Sendable, Equatable, CaseIterable, Identifiable {
    /// Balanced reasoning & multi-step planning (`thinkingLevel: LOW`).
    case `default`
    /// Ultra-low latency full-duplex responsiveness (`thinkingLevel: MINIMAL`).
    case fastest

    public var id: String { rawValue }

    // Backward-compatible static aliases for callers/migrations
    public static let fast: ModelSpeed = .fastest
    public static let deep: ModelSpeed = .default

    public var displayName: String {
        switch self {
        case .default: return L10n.t("标准", "Default")
        case .fastest: return L10n.t("极速", "Fastest")
        }
    }

    public var subtitle: String {
        switch self {
        case .default: return L10n.t("兼顾后台推理深度与屏幕识别精度", "Balanced reasoning & vision fidelity")
        case .fastest: return L10n.t("超低延迟，实时高频操控桌面", "Lowest latency for rapid desktop control")
        }
    }

    public var thinkingLevelWireValue: String {
        switch self {
        case .fastest: return "MINIMAL"
        case .default: return "LOW"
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
        case .fastest: return 1280
        case .default: return 1440
        }
    }

    public var streamJPEGQuality: Double {
        switch self {
        case .fastest: return 0.76
        case .default: return 0.82
        }
    }
}

public typealias ReasoningTier = ModelSpeed

/// Controls whether Gemini 4 Live replies are shown as floating visual cards + spoken audio, or silent visual cards only.
public enum ResponseStyle: String, Sendable, Equatable, CaseIterable, Identifiable {
    /// Instant streaming Skydive text cards + Gemini 4 Live spoken voice replies (default).
    case cardsAndVoice
    /// Silent visual mode (faithful to OpenAI Skydive): mutes speaker playback while streaming replies into floating glass cards.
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
        case .cardsAndVoice: return L10n.t("屏幕悬浮卡片与 Gemini Live 全双工语音同步回复", "Floating screen cards plus full-duplex Gemini Live voice")
        case .cardsOnly: return L10n.t("静音模式，仅以悬浮卡片流式呈现回复（零回声）", "Silent floating streaming cards without audio playback")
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
    public let isInterim: Bool
    public let timestamp: Date

    public init(
        id: UUID = UUID(),
        role: TranscriptRole,
        text: String,
        isInterim: Bool = false,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.isInterim = isInterim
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
