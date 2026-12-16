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

/// Canonical Gemini 4 Desktop Computer Use primitives (17 official) + Skydive Spatial Overlays, Camera & HITL primitives.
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

    // Skydive Spatial Overlay primitives
    case overlayTextCard(
        id: String,
        text: String?,
        point: NormalizedPoint?,
        width: Int?,
        bgColor: String?,
        textColor: String?,
        fontSize: Int?,
        streaming: Bool?,
        intent: String
    )
    case overlayArrow(
        id: String,
        from: NormalizedPoint,
        to: NormalizedPoint,
        color: String?,
        curved: Bool,
        intent: String
    )
    case overlayCircleHighlight(
        id: String,
        point: NormalizedPoint,
        radius: Int?,
        width: Int?,
        height: Int?,
        color: String?,
        style: OverlayHighlightStyle,
        intent: String
    )
    case overlayChecklist(
        id: String,
        title: String,
        items: [String],
        point: NormalizedPoint,
        intent: String
    )
    case overlayCheckItem(
        id: String,
        index: Int,
        checked: Bool,
        intent: String
    )
    case overlaySketch(
        id: String,
        paths: [[NormalizedPoint]],
        label: String?,
        point: NormalizedPoint,
        color: String?,
        intent: String
    )
    case overlayBadgeLabel(
        id: String,
        text: String,
        point: NormalizedPoint,
        color: String?,
        intent: String
    )
    case overlayClear(
        id: String?,
        intent: String
    )

    // Optional Floating Webcam Preview primitives
    case openCameraPreview(intent: String)
    case closeCameraPreview(intent: String)

    // Legacy spatial annotation compatibility primitives
    case annotateScreen(
        shape: AnnotationShape,
        point: NormalizedPoint,
        endPoint: NormalizedPoint?,
        radius: Int?,
        label: String?,
        intent: String
    )
    case clearAnnotations(intent: String)

    // Native macOS Fast-Path Automation & Semantic Context primitives (6 tools)
    case openApplication(name: String, intent: String)
    case getActiveWindowContext(intent: String)
    case clipboardGet(intent: String)
    case clipboardSet(text: String, intent: String)
    case runAppleScript(script: String, intent: String)
    case runShortcut(name: String, input: String?, intent: String)

    // HITL Safety & Yield primitives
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
        case .overlayTextCard: return "overlay_text_card"
        case .overlayArrow: return "overlay_arrow"
        case .overlayCircleHighlight: return "overlay_circle_highlight"
        case .overlayChecklist: return "overlay_checklist"
        case .overlayCheckItem: return "overlay_check_item"
        case .overlaySketch: return "overlay_sketch"
        case .overlayBadgeLabel: return "overlay_badge_label"
        case .overlayClear: return "overlay_clear"
        case .openCameraPreview: return "open_camera_preview"
        case .closeCameraPreview: return "close_camera_preview"
        case .annotateScreen: return "annotate_screen"
        case .clearAnnotations: return "clear_annotations"
        case .openApplication: return "open_application"
        case .getActiveWindowContext: return "get_active_window_context"
        case .clipboardGet: return "clipboard_get"
        case .clipboardSet: return "clipboard_set"
        case .runAppleScript: return "run_applescript"
        case .runShortcut: return "run_shortcut"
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
             .overlayTextCard(_, _, _, _, _, _, _, _, let intent),
             .overlayArrow(_, _, _, _, _, let intent),
             .overlayCircleHighlight(_, _, _, _, _, _, _, let intent),
             .overlayChecklist(_, _, _, _, let intent),
             .overlayCheckItem(_, _, _, let intent),
             .overlaySketch(_, _, _, _, _, let intent),
             .overlayBadgeLabel(_, _, _, _, let intent),
             .overlayClear(_, let intent),
             .openCameraPreview(let intent),
             .closeCameraPreview(let intent),
             .annotateScreen(_, _, _, _, _, let intent),
             .clearAnnotations(let intent),
             .openApplication(_, let intent),
             .getActiveWindowContext(let intent),
             .clipboardGet(let intent),
             .clipboardSet(_, let intent),
             .runAppleScript(_, let intent),
             .runShortcut(_, _, let intent):
            return intent
        case .requestConfirmation(let summary, _, _):
            return summary
        case .yieldToUser(let reason):
            return reason
        }
    }

    /// Plain-language short task label suitable for the Skydive HUD pill (NEVER raw function/coordinate syntax).
    public var humanTaskLabel: String {
        let cleaned = intent.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleaned.isEmpty,
           cleaned != canonicalName,
           !cleaned.contains("("),
           !cleaned.contains("_") {
            let hasCJK = cleaned.unicodeScalars.contains { $0.value >= 0x4E00 && $0.value <= 0x9FFF }
            if hasCJK {
                return cleaned.count <= 14 ? cleaned : String(cleaned.prefix(13)) + "…"
            }
            let words = cleaned.split(whereSeparator: \.isWhitespace)
            if words.count <= 6 {
                return cleaned
            }
            return words.prefix(5).joined(separator: " ") + "…"
        }

        switch self {
        case .click: return L10n.t("点击目标", "Clicking target")
        case .doubleClick: return L10n.t("双击项目", "Double-clicking item")
        case .tripleClick: return L10n.t("选中整行", "Selecting line")
        case .middleClick: return L10n.t("中键点击", "Middle-clicking item")
        case .rightClick: return L10n.t("打开右键菜单", "Opening menu")
        case .mouseDown: return L10n.t("按住鼠标", "Holding pointer")
        case .mouseUp: return L10n.t("释放鼠标", "Releasing pointer")
        case .move: return L10n.t("移动光标", "Moving pointer")
        case .type: return L10n.t("输入文本", "Typing text")
        case .dragAndDrop: return L10n.t("拖拽项目", "Dragging item")
        case .wait: return L10n.t("短暂等待", "Waiting briefly")
        case .pressKey: return L10n.t("按下按键", "Pressing key")
        case .keyDown: return L10n.t("按住按键", "Holding key")
        case .keyUp: return L10n.t("松开按键", "Releasing key")
        case .hotkey: return L10n.t("执行快捷键", "Running shortcut")
        case .takeScreenshot: return L10n.t("刷新画面", "Refreshing screen")
        case .scroll: return L10n.t("滚动视图", "Scrolling view")
        case .overlayTextCard: return L10n.t("显示悬浮卡片", "Showing card")
        case .overlayArrow: return L10n.t("绘制指向箭头", "Pointing on screen")
        case .overlayCircleHighlight: return L10n.t("高亮目标控件", "Highlighting control")
        case .overlayChecklist(_, let title, _, _, _):
            return title.isEmpty ? L10n.t("显示步骤清单", "Showing checklist") : title
        case .overlayCheckItem: return L10n.t("勾选完成步骤", "Checking off step")
        case .overlaySketch(_, _, let label, _, _, _):
            return (label?.isEmpty == false) ? label! : L10n.t("绘制屏幕草图", "Sketching on screen")
        case .overlayBadgeLabel: return L10n.t("更新悬浮标签", "Updating label")
        case .overlayClear, .clearAnnotations: return L10n.t("清除屏幕标注", "Clearing drawings")
        case .openCameraPreview: return L10n.t("打开实时镜头", "Opening camera")
        case .closeCameraPreview: return L10n.t("关闭实时镜头", "Closing camera")
        case .annotateScreen: return L10n.t("标注屏幕元素", "Highlighting screen")
        case .openApplication(let name, _): return L10n.t("打开 \(name)", "Opening \(name)")
        case .getActiveWindowContext: return L10n.t("读取当前窗口", "Reading window context")
        case .clipboardGet: return L10n.t("读取剪贴板", "Reading clipboard")
        case .clipboardSet: return L10n.t("写入剪贴板", "Updating clipboard")
        case .runAppleScript: return L10n.t("执行系统脚本", "Running AppleScript")
        case .runShortcut(let name, _, _): return L10n.t("运行快捷指令 \(name)", "Running \(name)")
        case .requestConfirmation(let summary, _, _): return summary
        case .yieldToUser: return L10n.t("已暂停 · 你正在控制", "Paused — you have control")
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
        case .overlayTextCard(_, _, let p, _, _, _, _, _, _):
            return p
        case .overlayArrow(_, _, let to, _, _, _):
            return to
        case .overlayCircleHighlight(_, let p, _, _, _, _, _, _):
            return p
        case .overlayChecklist(_, _, _, let p, _):
            return p
        case .overlaySketch(_, _, _, let p, _, _):
            return p
        case .overlayBadgeLabel(_, _, let p, _, _):
            return p
        case .annotateScreen(_, let p, _, _, _, _):
            return p
        case .requestConfirmation(_, _, let p):
            return p
        case .type, .wait, .pressKey, .keyDown, .keyUp, .hotkey, .takeScreenshot,
             .overlayCheckItem, .overlayClear, .openCameraPreview, .closeCameraPreview,
             .clearAnnotations, .openApplication, .getActiveWindowContext,
             .clipboardGet, .clipboardSet, .runAppleScript, .runShortcut,
             .yieldToUser:
            return nil
        }
    }

    public var isDesktopActuation: Bool {
        switch self {
        case .click, .doubleClick, .tripleClick, .middleClick, .rightClick,
             .mouseDown, .mouseUp, .move, .type, .dragAndDrop, .wait,
             .pressKey, .keyDown, .keyUp, .hotkey, .scroll,
             .openApplication, .clipboardSet, .runAppleScript, .runShortcut:
            return true
        case .takeScreenshot,
             .overlayTextCard, .overlayArrow, .overlayCircleHighlight,
             .overlayChecklist, .overlayCheckItem, .overlaySketch,
             .overlayBadgeLabel, .overlayClear,
             .openCameraPreview, .closeCameraPreview,
             .annotateScreen, .clearAnnotations,
             .getActiveWindowContext, .clipboardGet,
             .requestConfirmation, .yieldToUser:
            return false
        }
    }

    public var isOverlayTool: Bool {
        switch self {
        case .overlayTextCard, .overlayArrow, .overlayCircleHighlight,
             .overlayChecklist, .overlayCheckItem, .overlaySketch,
             .overlayBadgeLabel, .overlayClear,
             .annotateScreen, .clearAnnotations:
            return true
        default:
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
        case .overlayTextCard(let id, _, _, _, _, _, _, _, _): return "card(\(id))"
        case .overlayArrow(let id, _, let to, _, _, _): return "arrow(\(id)→\(to.x),\(to.y))"
        case .overlayCircleHighlight(let id, let p, _, _, _, _, let style, _): return "\(style.rawValue)(\(id) @ \(p.x),\(p.y))"
        case .overlayChecklist(let id, let title, _, _, _): return "checklist(\(id): \(title))"
        case .overlayCheckItem(let id, let index, let checked, _): return "check_item(\(id)[\(index)]=\(checked))"
        case .overlaySketch(let id, let paths, _, _, _, _): return "sketch(\(id), \(paths.count) paths)"
        case .overlayBadgeLabel(let id, let text, _, _, _): return "badge(\(id): \"\(text)\")"
        case .overlayClear(let id, _): return "overlay_clear(\(id ?? "all"))"
        case .openCameraPreview: return "open_camera_preview()"
        case .closeCameraPreview: return "close_camera_preview()"
        case .annotateScreen(let shape, let p, _, _, let label, _):
            if let label, !label.isEmpty {
                return "\(shape.rawValue)(\(p.x),\(p.y) \"\(label)\")"
            }
            return "\(shape.rawValue)(\(p.x),\(p.y))"
        case .clearAnnotations: return "clear_annotations()"
        case .openApplication(let name, _): return "open_application(\"\(name)\")"
        case .getActiveWindowContext: return "get_active_window_context()"
        case .clipboardGet: return "clipboard_get()"
        case .clipboardSet(let text, _):
            let clipped = text.count > 18 ? String(text.prefix(18)) + "…" : text
            return "clipboard_set(\"\(clipped)\")"
        case .runAppleScript: return "run_applescript(...)"
        case .runShortcut(let name, _, _): return "run_shortcut(\"\(name)\")"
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

        func optionalPoint(xKey: String = "x", yKey: String = "y") -> NormalizedPoint? {
            if let x = args[xKey]?.intValue, let y = args[yKey]?.intValue {
                return NormalizedPoint(x: x, y: y)
            }
            return nil
        }

        func requireString(_ tool: String, key: String) throws -> String {
            guard let val = args[key]?.stringValue, !val.isEmpty else {
                throw ComputerUseParseError.missingArgument(tool: tool, argument: key)
            }
            return val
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

        // MARK: - Skydive Spatial Overlays
        case "overlay_text_card":
            let id = args["id"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let cardID = id, !cardID.isEmpty else {
                throw ComputerUseParseError.missingArgument(tool: name, argument: "id")
            }
            let text = args["text"]?.stringValue
            let point = optionalPoint()
            let width = args["width"]?.intValue
            let bgColor = args["bg_color"]?.stringValue
            let textColor = args["text_color"]?.stringValue
            let fontSize = args["font_size"]?.intValue
            let streaming = args["streaming"]?.boolValue
            // Require either text or at least one styling/position update field
            if text == nil && point == nil && width == nil && bgColor == nil && textColor == nil && fontSize == nil && streaming == nil {
                throw ComputerUseParseError.missingArgument(tool: name, argument: "text")
            }
            return .overlayTextCard(
                id: cardID,
                text: text,
                point: point,
                width: width,
                bgColor: bgColor,
                textColor: textColor,
                fontSize: fontSize,
                streaming: streaming,
                intent: intent
            )

        case "overlay_arrow":
            let id = try requireString(name, key: "id")
            let from = try requirePoint(name, xKey: "from_x", yKey: "from_y")
            let to = try requirePoint(name, xKey: "to_x", yKey: "to_y")
            let color = args["color"]?.stringValue
            let curved = args["curved"]?.boolValue ?? true
            return .overlayArrow(id: id, from: from, to: to, color: color, curved: curved, intent: intent)

        case "overlay_circle_highlight":
            let id = try requireString(name, key: "id")
            let point = try requirePoint(name)
            let radius = args["radius"]?.intValue
            let width = args["width"]?.intValue
            let height = args["height"]?.intValue
            let color = args["color"]?.stringValue
            let rawStyle = args["style"]?.stringValue?.lowercased() ?? "circle"
            let style = OverlayHighlightStyle(rawValue: rawStyle) ?? .circle
            return .overlayCircleHighlight(
                id: id,
                point: point,
                radius: radius,
                width: width,
                height: height,
                color: color,
                style: style,
                intent: intent
            )

        case "overlay_checklist":
            let id = try requireString(name, key: "id")
            let title = try requireString(name, key: "title")
            guard let rawItems = args["items"]?.arrayValue else {
                throw ComputerUseParseError.missingArgument(tool: name, argument: "items")
            }
            let items = rawItems.compactMap(\.stringValue).filter { !$0.isEmpty }
            guard !items.isEmpty else {
                throw ComputerUseParseError.invalidArgument(tool: name, argument: "items")
            }
            let point = try requirePoint(name)
            return .overlayChecklist(id: id, title: title, items: items, point: point, intent: intent)

        case "overlay_check_item":
            let id = try requireString(name, key: "id")
            guard let index = args["index"]?.intValue, index >= 0 else {
                throw ComputerUseParseError.invalidArgument(tool: name, argument: "index")
            }
            let checked = args["checked"]?.boolValue ?? true
            return .overlayCheckItem(id: id, index: index, checked: checked, intent: intent)

        case "overlay_sketch":
            let id = try requireString(name, key: "id")
            guard let rawPaths = args["paths"]?.arrayValue else {
                throw ComputerUseParseError.missingArgument(tool: name, argument: "paths")
            }
            var parsedPaths: [[NormalizedPoint]] = []
            for rawPath in rawPaths {
                guard let rawPoints = rawPath.arrayValue else { continue }
                var stroke: [NormalizedPoint] = []
                for ptVal in rawPoints {
                    if let pair = ptVal.arrayValue, pair.count >= 2,
                       let px = pair[0].intValue, let py = pair[1].intValue {
                        stroke.append(NormalizedPoint(x: px, y: py))
                    } else if let obj = ptVal.objectValue,
                              let px = obj["x"]?.intValue, let py = obj["y"]?.intValue {
                        stroke.append(NormalizedPoint(x: px, y: py))
                    }
                }
                if stroke.count >= 2 {
                    parsedPaths.append(stroke)
                }
            }
            guard !parsedPaths.isEmpty else {
                throw ComputerUseParseError.invalidArgument(tool: name, argument: "paths")
            }
            let fallbackOrigin = parsedPaths.first?.first ?? NormalizedPoint(x: 500, y: 500)
            let point = optionalPoint() ?? fallbackOrigin
            let label = args["label"]?.stringValue
            let color = args["color"]?.stringValue
            return .overlaySketch(id: id, paths: parsedPaths, label: label, point: point, color: color, intent: intent)

        case "overlay_badge_label":
            let id = try requireString(name, key: "id")
            let text = try requireString(name, key: "text")
            let point = try requirePoint(name)
            let color = args["color"]?.stringValue
            return .overlayBadgeLabel(id: id, text: text, point: point, color: color, intent: intent)

        case "overlay_clear":
            let id = args["id"]?.stringValue
            return .overlayClear(id: id, intent: intent)

        // MARK: - Floating Webcam Preview
        case "open_camera_preview":
            return .openCameraPreview(intent: intent)

        case "close_camera_preview":
            return .closeCameraPreview(intent: intent)

        // MARK: - Legacy Compatibility & HITL
        case "annotate_screen":
            let point = try requirePoint(name)
            let rawShape = args["shape"]?.stringValue?.lowercased() ?? "circle"
            let shape = AnnotationShape(rawValue: rawShape) ?? .circle
            let endPoint = optionalPoint(xKey: "end_x", yKey: "end_y")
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
        case "open_application":
            let appName: String
            if let primary = args["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !primary.isEmpty {
                appName = primary
            } else if let alias = args["app_name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !alias.isEmpty {
                appName = alias
            } else {
                throw ComputerUseParseError.missingArgument(tool: name, argument: "name")
            }
            return .openApplication(name: appName, intent: intent)
        case "get_active_window_context":
            return .getActiveWindowContext(intent: intent)
        case "clipboard_get":
            return .clipboardGet(intent: intent)
        case "clipboard_set":
            guard let text = args["text"]?.stringValue else {
                throw ComputerUseParseError.missingArgument(tool: name, argument: "text")
            }
            return .clipboardSet(text: text, intent: intent)
        case "run_applescript":
            let script = try requireString(name, key: "script")
            return .runAppleScript(script: script, intent: intent)
        case "run_shortcut":
            let shortcutName = try requireString(name, key: "name")
            let input = args["input"]?.stringValue
            return .runShortcut(name: shortcutName, input: input, intent: intent)
        case "request_confirmation":
            let summary = args["action_summary"]?.stringValue ?? intent
            let reason = args["reason"]?.stringValue ?? "User confirmation requested."
            let point = optionalPoint()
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

        // Non-actuating / overlay / camera tools never need safety confirmation (except explicit requestConfirmation).
        switch action {
        case .requestConfirmation(_, let reason, _):
            return SafetyAssessment(
                requiresConfirmation: true,
                category: inferCategory(from: reason),
                reason: reason,
                isBuiltInDecision: false
            )
        case .overlayTextCard, .overlayArrow, .overlayCircleHighlight,
             .overlayChecklist, .overlayCheckItem, .overlaySketch,
             .overlayBadgeLabel, .overlayClear,
             .openCameraPreview, .closeCameraPreview,
             .annotateScreen, .clearAnnotations,
             .takeScreenshot, .getActiveWindowContext, .clipboardGet,
             .yieldToUser, .move, .scroll, .wait:
            return .allowed
        default:
            break
        }

        // Check destructive macOS hotkeys (Command+Backspace, Command+Shift+Delete)
        if case .hotkey(let keys, let intent) = action {
            let normalized = Set(keys.map { $0.lowercased() })
            let hasCmd = normalized.contains("command") || normalized.contains("cmd") || normalized.contains("meta")
            let hasDelete = normalized.contains("backspace") || normalized.contains("delete") || normalized.contains("forwarddelete")
            if hasCmd && hasDelete {
                return SafetyAssessment(
                    requiresConfirmation: true,
                    category: .destructiveAction,
                    reason: L10n.t(
                        "高风险删除快捷键（\(keys.joined(separator: "+"))）：\(intent)",
                        "Destructive shortcut (\(keys.joined(separator: "+"))): \(intent)"
                    ),
                    isBuiltInDecision: false
                )
            }
            if hasCmd && normalized.contains("return") {
                let lowerIntent = intent.lowercased()
                if lowerIntent.contains("send") || lowerIntent.contains("post") || lowerIntent.contains("submit")
                    || lowerIntent.contains("发送") || lowerIntent.contains("提交") || lowerIntent.contains("发布") {
                    return SafetyAssessment(
                        requiresConfirmation: true,
                        category: .communicationTool,
                        reason: L10n.t("发送/提交快捷键需要确认：\(intent)", "Send/submit shortcut: \(intent)"),
                        isBuiltInDecision: false
                    )
                }
            }
        }

        // Check dangerous typed shell commands & AppleScript actions
        if case .type(let text, _, _) = action {
            let lowerText = text.lowercased()
            let dangerousShell = ["rm -rf", "sudo rm", "mkfs", "dd if=", "chmod -r 777", "drop table", "drop database"]
            if dangerousShell.contains(where: { lowerText.contains($0) }) {
                return SafetyAssessment(
                    requiresConfirmation: true,
                    category: .destructiveAction,
                    reason: L10n.t("检测到高风险破坏性命令，需要你的确认。", "Potentially destructive command detected in typed text."),
                    isBuiltInDecision: false
                )
            }
        }
        if case .runAppleScript(let script, let intent) = action {
            let lowerScript = script.lowercased()
            let dangerousAppleScript = [
                "do shell script", "delete ", "empty trash", "send ", "rm -rf", "sudo ", "keychain"
            ]
            if dangerousAppleScript.contains(where: { lowerScript.contains($0) }) {
                return SafetyAssessment(
                    requiresConfirmation: true,
                    category: inferCategory(from: "\(lowerScript) \(intent.lowercased())"),
                    reason: L10n.t("该 AppleScript 涉及系统命令或敏感操作，需要你的确认。", "AppleScript performs a sensitive or system-level operation."),
                    isBuiltInDecision: false
                )
            }
        }

        // Inspect action intent for high-stakes Gemini 4 CU safety categories (English + Simplified Chinese)
        let intentLower = action.intent.lowercased()
        let checks: [(SafetyPolicyCategory, [String], String)] = [
            (
                .financialTransactions,
                ["purchase", "pay now", "checkout", "place order", "wire transfer", "send money", "confirm payment", "buy now",
                 "立即支付", "确认付款", "确认支付", "下单", "提交订单", "转账", "付款", "结账"],
                L10n.t("涉及支付或金融交易，需要你的确认。", "Financial transaction requires approval.")
            ),
            (
                .destructiveAction,
                ["delete all", "permanently delete", "empty trash", "erase disk", "wipe", "destroy", "delete file", "delete account", "remove permanently",
                 "永久删除", "全部删除", "清空废纸篓", "清空垃圾桶", "删除文件", "删除账号", "抹掉", "彻底删除"],
                L10n.t("涉及不可逆删除操作，需要你的确认。", "Destructive deletion requires approval.")
            ),
            (
                .communicationTool,
                ["send email", "send message", "click send", "hit send", "post tweet", "publish post", "submit comment", "reply all",
                 "发送邮件", "发邮件", "发送消息", "发消息", "点击发送", "立即发送", "发布动态", "全部回复"],
                L10n.t("发送外部消息前需要你的确认。", "External communication requires approval.")
            ),
            (
                .legalTermsAndAgreements,
                ["accept terms", "agree to terms", "accept eula", "sign contract", "legal agreement",
                 "同意条款", "接受协议", "签署合同", "服务条款"],
                L10n.t("涉及法律协议确认，需要你的授权。", "Legal agreement requires approval.")
            ),
            (
                .securityAndIdentity,
                ["enter password", "type password", "log in", "sign in", "2fa", "two-factor", "captcha",
                 "输入密码", "登录账号", "双重验证", "验证码"],
                L10n.t("涉及账号密码或安全验证，需要你亲自确认。", "Authentication or security prompt requires user approval.")
            )
        ]

        for (category, phrases, explanation) in checks {
            if phrases.contains(where: { intentLower.contains($0) }) {
                return SafetyAssessment(
                    requiresConfirmation: true,
                    category: category,
                    reason: L10n.t("\(explanation)（\(action.intent)）", "\(explanation) (\(action.intent))"),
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
                        reason: L10n.t("高风险操作需要确认：\(action.intent)", "High-stakes action requires confirmation: \(action.intent)"),
                        isBuiltInDecision: false
                    )
                }
            }
            let chineseButtonPhrases = ["删除", "发送", "提交", "支付"]
            if chineseButtonPhrases.contains(where: { intentLower.contains($0) }) {
                let cat = inferCategory(from: intentLower)
                return SafetyAssessment(
                    requiresConfirmation: true,
                    category: cat,
                    reason: L10n.t("高风险操作需要确认：\(action.intent)", "High-stakes action requires confirmation: \(action.intent)"),
                    isBuiltInDecision: false
                )
            }
        }

        return .allowed
    }

    private static func inferCategory(from text: String) -> SafetyPolicyCategory {
        let lower = text.lowercased()
        if lower.contains("pay") || lower.contains("purchase") || lower.contains("money") || lower.contains("checkout")
            || lower.contains("支付") || lower.contains("付款") || lower.contains("下单") || lower.contains("转账") {
            return .financialTransactions
        }
        if lower.contains("send") || lower.contains("email") || lower.contains("message") || lower.contains("post")
            || lower.contains("发送") || lower.contains("邮件") || lower.contains("消息") || lower.contains("发布") {
            return .communicationTool
        }
        if lower.contains("delete") || lower.contains("trash") || lower.contains("erase") || lower.contains("remove")
            || lower.contains("rm -rf") || lower.contains("sudo rm") || lower.contains("mkfs") || lower.contains("dd if=")
            || lower.contains("删除") || lower.contains("废纸篓") || lower.contains("抹掉") {
            return .destructiveAction
        }
        if lower.contains("terms") || lower.contains("agree") || lower.contains("eula") || lower.contains("contract")
            || lower.contains("条款") || lower.contains("协议") || lower.contains("合同") {
            return .legalTermsAndAgreements
        }
        if lower.contains("cookie") || lower.contains("consent") || lower.contains("privacy") || lower.contains("隐私") {
            return .userConsentManagement
        }
        if lower.contains("password") || lower.contains("login") || lower.contains("captcha") || lower.contains("account")
            || lower.contains("密码") || lower.contains("登录") || lower.contains("验证") {
            return .securityAndIdentity
        }
        if lower.contains("file") || lower.contains("save") || lower.contains("modify") || lower.contains("文件") {
            return .dataModification
        }
        return .general
    }
}

/// Natural-language matcher for hands-free voice approval/rejection while a confirmation popover is active.
public enum VoiceConfirmationDecision: Sendable, Equatable {
    case approve
    case reject
}

public enum VoiceConfirmationMatcher {
    private static let negativePhrases: [String] = [
        "don't", "dont", "do not", "cancel", "stop", "abort", "never mind", "nevermind",
        "no", "nope", "nah", "reject", "decline", "wait",
        "算了", "取消", "不要", "别发", "别点", "别删", "停止", "停下", "停", "不用", "不行", "不好", "不可以", "不对", "不发", "别"
    ]

    /// Unambiguous English word-boundary affirmative phrases (NEVER matched on interim ASR).
    private static let englishAffirmativePhrases: [String] = [
        "go ahead", "send it", "do it", "yes", "yeah", "yep", "yup", "confirm",
        "approve", "approved", "proceed", "okay", "ok", "sure", "please send", "hit send"
    ]

    /// Multi-character unambiguous Chinese affirmative phrases (never bare single-char "好"/"行" inside words like "好像不对"!).
    private static let chineseAffirmativePhrases: [String] = [
        "好的", "发吧", "确认发送", "立即发送", "确认执行", "确认删除", "可以发", "可以执行",
        "确认", "继续执行", "同意", "没问题", "好的发吧", "好吧"
    ]

    /// Single-character / short Chinese confirmations valid ONLY when the ENTIRE finalized utterance matches exactly.
    private static let chineseExactUtteranceAffirmatives: Set<String> = [
        "好", "好的", "好呀", "好啊", "行", "行吧", "可以", "对", "是的", "发", "发送", "执行", "继续"
    ]

    /// Evaluates a voice transcript for safety confirmation.
    /// - Safety rule: NEVER returns `.approve` when `isInterim == true` (partial speech like "好像…" from "好像不对，别发"
    ///   must NEVER trigger destructive actions!). Rejection phrases ARE honored immediately even on interim transcripts.
    public static func match(_ transcript: String, isInterim: Bool = false) -> VoiceConfirmationDecision? {
        let cleaned = transcript
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "…", with: "")
            .trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines))
        guard !cleaned.isEmpty else { return nil }

        // Check negative phrases first (both interim and finalized) so "no, don't send it" / "好像不对" is always rejected safely.
        for phrase in negativePhrases {
            if matchesPhrase(phrase, in: cleaned) {
                return .reject
            }
        }
        // Bare standalone "不" rejects cleanly without breaking unrelated words
        if cleaned == "不" {
            return .reject
        }

        // CRITICAL SAFETY: Never approve an irreversible action on an incomplete interim ASR hypothesis!
        guard !isInterim else { return nil }

        if chineseExactUtteranceAffirmatives.contains(cleaned) {
            return .approve
        }
        for phrase in chineseAffirmativePhrases {
            if cleaned.contains(phrase) {
                return .approve
            }
        }
        for phrase in englishAffirmativePhrases {
            if matchesPhrase(phrase, in: cleaned) {
                return .approve
            }
        }
        return nil
    }

    private static func matchesPhrase(_ phrase: String, in text: String) -> Bool {
        if phrase.unicodeScalars.contains(where: { $0.value > 0x7F }) {
            return text.contains(phrase)
        }
        let escaped = NSRegularExpression.escapedPattern(for: phrase)
        let pattern = "(?:^|\\b)\(escaped)(?:$|\\b)"
        return text.range(of: pattern, options: .regularExpression) != nil
    }
}
