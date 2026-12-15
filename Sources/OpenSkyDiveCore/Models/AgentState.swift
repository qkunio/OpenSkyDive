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
}

public enum AgentMode: String, Sendable, Equatable, CaseIterable, Identifiable {
    case act
    case guide
    case voice

    public var id: String { rawValue }
}

public enum ReasoningTier: String, Sendable, Equatable, CaseIterable, Identifiable {
    case fast
    case deep
    case nativeCU

    public var id: String { rawValue }

    public var thinkingLevelWireValue: String {
        switch self {
        case .fast: return "MINIMAL"
        case .deep: return "LOW"
        case .nativeCU: return "LOW"
        }
    }

    public var usesInteractionStatusLifecycle: Bool {
        self != .fast
    }

    public var supportsToolResponseScheduling: Bool {
        self == .fast
    }
}

public enum SpeedPreset: String, Sendable, Equatable, CaseIterable, Identifiable {
    case normal
    case fast
    case instant

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .normal: return "1×"
        case .fast: return "2×"
        case .instant: return "∞"
        }
    }

    public var cursorGlideDuration: TimeInterval {
        switch self {
        case .normal: return 0.22
        case .fast: return 0.10
        case .instant: return 0.0
        }
    }

    public var postActionSettleNanoseconds: UInt64 {
        switch self {
        case .normal: return 160_000_000
        case .fast: return 100_000_000
        case .instant: return 60_000_000
        }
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

    public var id: String { rawValue }
}

public struct PermissionStatus: Sendable, Equatable {
    public var screenRecording: Bool
    public var accessibility: Bool
    public var microphone: Bool
    public var apiKeyConfigured: Bool

    public init(
        screenRecording: Bool = false,
        accessibility: Bool = false,
        microphone: Bool = false,
        apiKeyConfigured: Bool = false
    ) {
        self.screenRecording = screenRecording
        self.accessibility = accessibility
        self.microphone = microphone
        self.apiKeyConfigured = apiKeyConfigured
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
}
