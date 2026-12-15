import CoreGraphics
import Foundation

/// Strictly `Sendable` dynamic JSON representation for Gemini Live wire arguments and responses.
public enum JSONValue: Sendable, Equatable, Codable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case array([JSONValue])
    case object([String: JSONValue])
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let b = try? container.decode(Bool.self) {
            self = .bool(b)
        } else if let i = try? container.decode(Int.self) {
            self = .int(i)
        } else if let d = try? container.decode(Double.self) {
            self = .double(d)
        } else if let s = try? container.decode(String.self) {
            self = .string(s)
        } else if let a = try? container.decode([JSONValue].self) {
            self = .array(a)
        } else if let o = try? container.decode([String: JSONValue].self) {
            self = .object(o)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let s): try container.encode(s)
        case .int(let i): try container.encode(i)
        case .double(let d): try container.encode(d)
        case .bool(let b): try container.encode(b)
        case .array(let a): try container.encode(a)
        case .object(let o): try container.encode(o)
        case .null: try container.encodeNil()
        }
    }

    public var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    public var intValue: Int? {
        switch self {
        case .int(let i): return i
        case .double(let d): return Int(d.rounded())
        case .string(let s): return Int(s)
        default: return nil
        }
    }

    public var boolValue: Bool? {
        if case .bool(let b) = self { return b }
        return nil
    }

    public var arrayValue: [JSONValue]? {
        if case .array(let a) = self { return a }
        return nil
    }

    public var objectValue: [String: JSONValue]? {
        if case .object(let o) = self { return o }
        return nil
    }
}

/// Normalized coordinate on Gemini 4 Computer Use's 0–999 (1000×1000) top-left grid.
public struct NormalizedPoint: Sendable, Equatable, Codable {
    public let x: Int
    public let y: Int

    public init(x: Int, y: Int) {
        self.x = min(max(x, 0), 999)
        self.y = min(max(y, 0), 999)
    }

    /// Converts Gemini 4 normalized coordinates (0–999) to Quartz global logical display points.
    /// Note: `CGDisplayBounds` is already in logical points (top-left origin, Y down); do NOT multiply by backingScaleFactor.
    public func toDisplayPoint(in bounds: CGRect) -> CGPoint {
        let px = bounds.origin.x + (Double(x) / 1000.0) * bounds.size.width
        let py = bounds.origin.y + (Double(y) / 1000.0) * bounds.size.height
        return CGPoint(x: px, y: py)
    }

    /// Converts Quartz logical display coordinates into Gemini 4 normalized 0–999 integers.
    public static func fromDisplayPoint(_ point: CGPoint, in bounds: CGRect) -> NormalizedPoint {
        guard bounds.size.width > 0, bounds.size.height > 0 else {
            return NormalizedPoint(x: 0, y: 0)
        }
        let nx = Int((((point.x - bounds.origin.x) / bounds.size.width) * 1000.0).rounded())
        let ny = Int((((point.y - bounds.origin.y) / bounds.size.height) * 1000.0).rounded())
        return NormalizedPoint(x: nx, y: ny)
    }

    /// Converts Quartz logical display coordinates (top-left origin) to AppKit/Cocoa screen coordinates (bottom-left origin).
    public static func quartzToCocoa(_ quartzPoint: CGPoint, primaryDisplayHeight: CGFloat) -> CGPoint {
        CGPoint(x: quartzPoint.x, y: primaryDisplayHeight - quartzPoint.y)
    }
}

public enum ScrollDirection: String, Sendable, Equatable, Codable, CaseIterable {
    case up
    case down
    case left
    case right
}

public enum AnnotationShape: String, Sendable, Equatable, Codable, CaseIterable {
    case circle
    case arrow
    case box
    case spotlight
}

public struct SafetyDecision: Sendable, Equatable, Codable {
    public let decision: String
    public let explanation: String

    public init(decision: String, explanation: String) {
        self.decision = decision
        self.explanation = explanation
    }

    public var requiresConfirmation: Bool {
        decision.lowercased() == "require_confirmation"
    }

    public var isBlocked: Bool {
        decision.lowercased() == "blocked"
    }
}

public enum ComputerUseParseError: Error, Sendable, Equatable, LocalizedError {
    case unknownTool(String)
    case missingArgument(tool: String, argument: String)
    case invalidArgument(tool: String, argument: String)

    public var errorDescription: String? {
        switch self {
        case .unknownTool(let name): return "Unknown computer-use tool: \(name)"
        case .missingArgument(let tool, let arg): return "Missing argument '\(arg)' for tool '\(tool)'"
        case .invalidArgument(let tool, let arg): return "Invalid argument '\(arg)' for tool '\(tool)'"
        }
    }
}

/// Canonical Gemini 4 Desktop Computer Use primitives (17 official) + 4 OpenSkyDive Guide/HITL primitives.
public enum ComputerUseAction: Sendable, Equatable {
    // 17 Official Gemini 4 ENVIRONMENT_DESKTOP primitives
    case click(point: NormalizedPoint, intent: String)
    case doubleClick(point: NormalizedPoint, intent: String)
    case tripleClick(point: NormalizedPoint, intent: String)
    case middleClick(point: NormalizedPoint, intent: String)
    case rightClick(point: NormalizedPoint, intent: String)
    case mouseDown(point: NormalizedPoint, intent: String)
    case mouseUp(point: NormalizedPoint, intent: String)
    case move(point: NormalizedPoint, intent: String)
    case type(text: String, pressEnter: Bool, intent: String)
    case dragAndDrop(start: NormalizedPoint, end: NormalizedPoint, intent: String)
    case wait(seconds: Int, intent: String)
    case pressKey(key: String, intent: String)
    case keyDown(key: String, intent: String)
    case keyUp(key: String, intent: String)
    case hotkey(keys: [String], intent: String)
    case takeScreenshot(intent: String)
    case scroll(point: NormalizedPoint, direction: ScrollDirection, magnitudeInPixels: Int, intent: String)

    // 4 OpenSkyDive Spatial Guide & HITL primitives
    case annotateScreen(
        shape: AnnotationShape,
        point: NormalizedPoint,
        endPoint: NormalizedPoint?,
        radius: Int?,
        label: String?,
        intent: String
    )
    case clearAnnotations(intent: String)
    case requestConfirmation(actionSummary: String, reason: String, point: NormalizedPoint?)
    case yieldToUser(reason: String)

    public var canonicalName: String {
        switch self {
        case .click: return "click"
        case .doubleClick: return "double_click"
        case .tripleClick: return "triple_click"
        case .middleClick: return "middle_click"
        case .rightClick: return "right_click"
        case .mouseDown: return "mouse_down"
        case .mouseUp: return "mouse_up"
        case .move: return "move"
        case .type: return "type"
        case .dragAndDrop: return "drag_and_drop"
        case .wait: return "wait"
        case .pressKey: return "press_key"
        case .keyDown: return "key_down"
        case .keyUp: return "key_up"
        case .hotkey: return "hotkey"
        case .takeScreenshot: return "take_screenshot"
        case .scroll: return "scroll"
        case .annotateScreen: return "annotate_screen"
        case .clearAnnotations: return "clear_annotations"
        case .requestConfirmation: return "request_confirmation"
        case .yieldToUser: return "yield_to_user"
        }
    }

    public var intent: String {
        switch self {
        case .click(_, let intent),
             .doubleClick(_, let intent),
             .tripleClick(_, let intent),
             .middleClick(_, let intent),
             .rightClick(_, let intent),
             .mouseDown(_, let intent),
             .mouseUp(_, let intent),
             .move(_, let intent),
             .type(_, _, let intent),
             .dragAndDrop(_, _, let intent),
             .wait(_, let intent),
             .pressKey(_, let intent),
             .keyDown(_, let intent),
             .keyUp(_, let intent),
             .hotkey(_, let intent),
             .takeScreenshot(let intent),
             .scroll(_, _, _, let intent),
             .annotateScreen(_, _, _, _, _, let intent),
             .clearAnnotations(let intent):
            return intent
        case .requestConfirmation(let summary, _, _):
            return summary
        case .yieldToUser(let reason):
            return reason
        }
    }

    public var targetPoint: NormalizedPoint? {
        switch self {
        case .click(let p, _),
             .doubleClick(let p, _),
             .tripleClick(let p, _),
             .middleClick(let p, _),
             .rightClick(let p, _),
             .mouseDown(let p, _),
             .mouseUp(let p, _),
             .move(let p, _),
             .scroll(let p, _, _, _):
            return p
        case .dragAndDrop(_, let end, _):
            return end
        case .annotateScreen(_, let p, _, _, _, _):
            return p
        case .requestConfirmation(_, _, let p):
            return p
        case .type, .wait, .pressKey, .keyDown, .keyUp, .hotkey, .takeScreenshot, .clearAnnotations, .yieldToUser:
            return nil
        }
    }

    public var isDesktopActuation: Bool {
        switch self {
        case .click, .doubleClick, .tripleClick, .middleClick, .rightClick,
             .mouseDown, .mouseUp, .move, .type, .dragAndDrop, .wait,
             .pressKey, .keyDown, .keyUp, .hotkey, .scroll:
            return true
        case .takeScreenshot, .annotateScreen, .clearAnnotations, .requestConfirmation, .yieldToUser:
            return false
        }
    }

    public var compactSummary: String {
        switch self {
        case .click(let p, _): return "click(\(p.x), \(p.y))"
        case .doubleClick(let p, _): return "double_click(\(p.x), \(p.y))"
        case .tripleClick(let p, _): return "triple_click(\(p.x), \(p.y))"
        case .middleClick(let p, _): return "middle_click(\(p.x), \(p.y))"
        case .rightClick(let p, _): return "right_click(\(p.x), \(p.y))"
        case .mouseDown(let p, _): return "mouse_down(\(p.x), \(p.y))"
        case .mouseUp(let p, _): return "mouse_up(\(p.x), \(p.y))"
        case .move(let p, _): return "move(\(p.x), \(p.y))"
        case .type(let text, let enter, _):
            let clipped = text.count > 18 ? String(text.prefix(18)) + "…" : text
            return enter ? "type(\"\(clipped)\" ⏎)" : "type(\"\(clipped)\")"
        case .dragAndDrop(let s, let e, _):
            return "drag(\(s.x),\(s.y)→\(e.x),\(e.y))"
        case .wait(let sec, _): return "wait(\(sec)s)"
        case .pressKey(let k, _): return "key(\(k))"
        case .keyDown(let k, _): return "key_down(\(k))"
        case .keyUp(let k, _): return "key_up(\(k))"
        case .hotkey(let keys, _): return "hotkey(\(keys.joined(separator: "+")))"
        case .takeScreenshot: return "take_screenshot()"
        case .scroll(let p, let d, _, _): return "scroll(\(d.rawValue) @ \(p.x),\(p.y))"
        case .annotateScreen(let shape, let p, _, _, let label, _):
            if let label, !label.isEmpty {
                return "\(shape.rawValue)(\(p.x),\(p.y) \"\(label)\")"
            }
            return "\(shape.rawValue)(\(p.x),\(p.y))"
        case .clearAnnotations: return "clear_annotations()"
        case .requestConfirmation(let summary, _, _): return "confirm(\(summary))"
        case .yieldToUser(let reason): return "yield(\(reason))"
        }
    }

    public static func extractSafetyDecision(from args: [String: JSONValue]) -> SafetyDecision? {
        guard let obj = args["safety_decision"]?.objectValue,
              let decision = obj["decision"]?.stringValue else {
            return nil
        }
        let explanation = obj["explanation"]?.stringValue ?? "Action requires user confirmation."
        return SafetyDecision(decision: decision, explanation: explanation)
    }

    public static func parse(name: String, args: [String: JSONValue]) throws -> ComputerUseAction {
        let intent = args["intent"]?.stringValue ?? name

        func requirePoint(_ tool: String, xKey: String = "x", yKey: String = "y") throws -> NormalizedPoint {
            guard let x = args[xKey]?.intValue else {
                throw ComputerUseParseError.missingArgument(tool: tool, argument: xKey)
            }
            guard let y = args[yKey]?.intValue else {
                throw ComputerUseParseError.missingArgument(tool: tool, argument: yKey)
            }
            return NormalizedPoint(x: x, y: y)
        }

        switch name {
        case "click":
            return .click(point: try requirePoint(name), intent: intent)
        case "double_click":
            return .doubleClick(point: try requirePoint(name), intent: intent)
        case "triple_click":
            return .tripleClick(point: try requirePoint(name), intent: intent)
        case "middle_click":
            return .middleClick(point: try requirePoint(name), intent: intent)
        case "right_click":
            return .rightClick(point: try requirePoint(name), intent: intent)
        case "mouse_down":
            return .mouseDown(point: try requirePoint(name), intent: intent)
        case "mouse_up":
            return .mouseUp(point: try requirePoint(name), intent: intent)
        case "move":
            return .move(point: try requirePoint(name), intent: intent)
        case "type":
            guard let text = args["text"]?.stringValue else {
                throw ComputerUseParseError.missingArgument(tool: name, argument: "text")
            }
            let pressEnter = args["press_enter"]?.boolValue ?? false
            return .type(text: text, pressEnter: pressEnter, intent: intent)
        case "drag_and_drop":
            let start = try requirePoint(name, xKey: "start_x", yKey: "start_y")
            let end = try requirePoint(name, xKey: "end_x", yKey: "end_y")
            return .dragAndDrop(start: start, end: end, intent: intent)
        case "wait":
            let seconds = max(1, min(args["seconds"]?.intValue ?? 1, 30))
            return .wait(seconds: seconds, intent: intent)
        case "press_key":
            guard let key = args["key"]?.stringValue else {
                throw ComputerUseParseError.missingArgument(tool: name, argument: "key")
            }
            return .pressKey(key: key, intent: intent)
        case "key_down":
            guard let key = args["key"]?.stringValue else {
                throw ComputerUseParseError.missingArgument(tool: name, argument: "key")
            }
            return .keyDown(key: key, intent: intent)
        case "key_up":
            guard let key = args["key"]?.stringValue else {
                throw ComputerUseParseError.missingArgument(tool: name, argument: "key")
            }
            return .keyUp(key: key, intent: intent)
        case "hotkey":
            guard let rawKeys = args["keys"]?.arrayValue else {
                throw ComputerUseParseError.missingArgument(tool: name, argument: "keys")
            }
            let keys = rawKeys.compactMap(\.stringValue)
            guard !keys.isEmpty else {
                throw ComputerUseParseError.invalidArgument(tool: name, argument: "keys")
            }
            return .hotkey(keys: keys, intent: intent)
        case "take_screenshot":
            return .takeScreenshot(intent: intent)
        case "scroll":
            let point = try requirePoint(name)
            guard let rawDir = args["direction"]?.stringValue,
                  let direction = ScrollDirection(rawValue: rawDir.lowercased()) else {
                throw ComputerUseParseError.invalidArgument(tool: name, argument: "direction")
            }
            let magnitude = max(10, min(args["magnitude_in_pixels"]?.intValue ?? 300, 999))
            return .scroll(point: point, direction: direction, magnitudeInPixels: magnitude, intent: intent)
        case "annotate_screen":
            let point = try requirePoint(name)
            let rawShape = args["shape"]?.stringValue?.lowercased() ?? "circle"
            let shape = AnnotationShape(rawValue: rawShape) ?? .circle
            let endPoint: NormalizedPoint? = {
                if let ex = args["end_x"]?.intValue, let ey = args["end_y"]?.intValue {
                    return NormalizedPoint(x: ex, y: ey)
                }
                return nil
            }()
            let radius = args["radius"]?.intValue
            let label = args["label"]?.stringValue
            return .annotateScreen(
                shape: shape,
                point: point,
                endPoint: endPoint,
                radius: radius,
                label: label,
                intent: intent
            )
        case "clear_annotations":
            return .clearAnnotations(intent: intent)
        case "request_confirmation":
            let summary = args["action_summary"]?.stringValue ?? intent
            let reason = args["reason"]?.stringValue ?? "User confirmation requested."
            let point: NormalizedPoint? = {
                if let x = args["x"]?.intValue, let y = args["y"]?.intValue {
                    return NormalizedPoint(x: x, y: y)
                }
                return nil
            }()
            return .requestConfirmation(actionSummary: summary, reason: reason, point: point)
        case "yield_to_user":
            let reason = args["reason"]?.stringValue ?? "Handing control to user."
            return .yieldToUser(reason: reason)
        default:
            throw ComputerUseParseError.unknownTool(name)
        }
    }
}

public struct SafetyAssessment: Sendable, Equatable {
    public let requiresConfirmation: Bool
    public let isBlocked: Bool
    public let category: SafetyPolicyCategory
    public let reason: String
    public let isBuiltInDecision: Bool

    public init(
        requiresConfirmation: Bool,
        isBlocked: Bool = false,
        category: SafetyPolicyCategory,
        reason: String,
        isBuiltInDecision: Bool = false
    ) {
        self.requiresConfirmation = requiresConfirmation
        self.isBlocked = isBlocked
        self.category = category
        self.reason = reason
        self.isBuiltInDecision = isBuiltInDecision
    }

    public static let allowed = SafetyAssessment(
        requiresConfirmation: false,
        isBlocked: false,
        category: .general,
        reason: "",
        isBuiltInDecision: false
    )
}

/// Dual-layer safety classifier honoring both Gemini 4 built-in `safety_decision` and local macOS guardrails.
public enum SafetyClassifier {
    public static func evaluate(
        action: ComputerUseAction,
        builtInDecision: SafetyDecision? = nil
    ) -> SafetyAssessment {
        if let decision = builtInDecision {
            if decision.isBlocked {
                return SafetyAssessment(
                    requiresConfirmation: false,
                    isBlocked: true,
                    category: inferCategory(from: decision.explanation),
                    reason: decision.explanation,
                    isBuiltInDecision: true
                )
            }
            if decision.requiresConfirmation {
                return SafetyAssessment(
                    requiresConfirmation: true,
                    isBlocked: false,
                    category: inferCategory(from: decision.explanation),
                    reason: decision.explanation,
                    isBuiltInDecision: true
                )
            }
        }

        // Non-actuating / annotation tools never need safety confirmation (except explicit requestConfirmation).
        switch action {
        case .requestConfirmation(_, let reason, _):
            return SafetyAssessment(
                requiresConfirmation: true,
                category: inferCategory(from: reason),
                reason: reason,
                isBuiltInDecision: false
            )
        case .annotateScreen, .clearAnnotations, .takeScreenshot, .yieldToUser, .move, .scroll, .wait:
            return .allowed
        default:
            break
        }

        // Check destructive macOS hotkeys (Command+Backspace, Command+Shift+Delete, Command+Q)
        if case .hotkey(let keys, let intent) = action {
            let normalized = Set(keys.map { $0.lowercased() })
            let hasCmd = normalized.contains("command") || normalized.contains("cmd") || normalized.contains("meta")
            let hasDelete = normalized.contains("backspace") || normalized.contains("delete") || normalized.contains("forwarddelete")
            if hasCmd && hasDelete {
                return SafetyAssessment(
                    requiresConfirmation: true,
                    category: .destructiveAction,
                    reason: "Destructive shortcut (\(keys.joined(separator: "+"))): \(intent)",
                    isBuiltInDecision: false
                )
            }
            if hasCmd && normalized.contains("return") {
                let lowerIntent = intent.lowercased()
                if lowerIntent.contains("send") || lowerIntent.contains("post") || lowerIntent.contains("submit") {
                    return SafetyAssessment(
                        requiresConfirmation: true,
                        category: .communicationTool,
                        reason: "Send/submit shortcut: \(intent)",
                        isBuiltInDecision: false
                    )
                }
            }
        }

        // Check dangerous typed shell commands
        if case .type(let text, _, _) = action {
            let lowerText = text.lowercased()
            let dangerousShell = ["rm -rf", "sudo rm", "mkfs", "dd if=", "chmod -r 777", "drop table", "drop database"]
            if dangerousShell.contains(where: { lowerText.contains($0) }) {
                return SafetyAssessment(
                    requiresConfirmation: true,
                    category: .destructiveAction,
                    reason: "Potentially destructive command detected in typed text.",
                    isBuiltInDecision: false
                )
            }
        }

        // Inspect action intent for high-stakes Gemini 4 CU safety categories
        let intentLower = action.intent.lowercased()
        let checks: [(SafetyPolicyCategory, [String], String)] = [
            (.financialTransactions, ["purchase", "pay now", "checkout", "place order", "wire transfer", "send money", "confirm payment", "buy now"], "Financial transaction requires approval."),
            (.destructiveAction, ["delete all", "permanently delete", "empty trash", "erase disk", "wipe", "destroy", "delete file", "delete account", "remove permanently"], "Destructive deletion requires approval."),
            (.communicationTool, ["send email", "send message", "click send", "hit send", "post tweet", "publish post", "submit comment", "reply all"], "External communication requires approval."),
            (.legalTermsAndAgreements, ["accept terms", "agree to terms", "accept eula", "sign contract", "legal agreement"], "Legal agreement requires approval."),
            (.securityAndIdentity, ["enter password", "type password", "log in", "sign in", "2fa", "two-factor", "captcha"], "Authentication or security prompt requires user approval.")
        ]

        for (category, phrases, explanation) in checks {
            if phrases.contains(where: { intentLower.contains($0) }) {
                return SafetyAssessment(
                    requiresConfirmation: true,
                    category: category,
                    reason: "\(explanation) (\(action.intent))",
                    isBuiltInDecision: false
                )
            }
        }

        // Catch standalone "delete" / "send" / "submit" button clicks carefully without false-positives on "search"/"save"
        if case .click = action {
            let buttonConfirmPatterns = [
                "\\bdelete\\b",
                "\\bempty trash\\b",
                "\\bconfirm purchase\\b",
                "\\bsend\\b",
                "\\bsubmit\\b",
                "\\bpay\\b"
            ]
            for pattern in buttonConfirmPatterns {
                if intentLower.range(of: pattern, options: .regularExpression) != nil {
                    let cat = inferCategory(from: intentLower)
                    return SafetyAssessment(
                        requiresConfirmation: true,
                        category: cat,
                        reason: "High-stakes action requires confirmation: \(action.intent)",
                        isBuiltInDecision: false
                    )
                }
            }
        }

        return .allowed
    }

    private static func inferCategory(from text: String) -> SafetyPolicyCategory {
        let lower = text.lowercased()
        if lower.contains("pay") || lower.contains("purchase") || lower.contains("money") || lower.contains("checkout") {
            return .financialTransactions
        }
        if lower.contains("send") || lower.contains("email") || lower.contains("message") || lower.contains("post") {
            return .communicationTool
        }
        if lower.contains("delete") || lower.contains("trash") || lower.contains("erase") || lower.contains("remove") {
            return .destructiveAction
        }
        if lower.contains("terms") || lower.contains("agree") || lower.contains("eula") || lower.contains("contract") {
            return .legalTermsAndAgreements
        }
        if lower.contains("cookie") || lower.contains("consent") || lower.contains("privacy") {
            return .userConsentManagement
        }
        if lower.contains("password") || lower.contains("login") || lower.contains("captcha") || lower.contains("account") {
            return .securityAndIdentity
        }
        if lower.contains("file") || lower.contains("save") || lower.contains("modify") {
            return .dataModification
        }
        return .general
    }
}
