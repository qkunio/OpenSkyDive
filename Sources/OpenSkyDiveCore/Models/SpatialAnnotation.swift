import CoreGraphics
import Foundation

// MARK: - Overlay Color Helpers

public struct OverlayRGBA: Sendable, Equatable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = min(max(red, 0), 1)
        self.green = min(max(green, 0), 1)
        self.blue = min(max(blue, 0), 1)
        self.alpha = min(max(alpha, 0), 1)
    }

    /// Relative WCAG luminance in `0...1` to choose crisp ink contrast automatically.
    public var relativeLuminance: Double {
        0.2126 * red + 0.7152 * green + 0.0722 * blue
    }

    public var isLight: Bool {
        relativeLuminance > 0.52
    }
}

public enum OverlayColorResolver {
    private static let namedHexMap: [String: String] = [
        "white": "#FFFFFF",
        "light": "#F8FAFC",
        "snow": "#FFFFFF",
        "black": "#111318",
        "dark": "#181A1F",
        "charcoal": "#1A1B1E",
        "gray": "#6B7280",
        "grey": "#6B7280",
        "green": "#34C759",
        "emerald": "#22C55E",
        "mint": "#34D399",
        "red": "#FF3B30",
        "crimson": "#EF4444",
        "blue": "#2FA4FF",
        "sky": "#38BDF8",
        "cyan": "#22D3EE",
        "cobalt": "#2563EB",
        "indigo": "#6366F1",
        "purple": "#A855F7",
        "violet": "#8B5CF6",
        "pink": "#EC4899",
        "magenta": "#EC4899",
        "orange": "#FF9500",
        "amber": "#F59E0B",
        "yellow": "#FACC15"
    ]

    /// Normalizes a hex string or voice color name (e.g. `"green"`, `"red"`, `"#34C759"`) to `#RRGGBB`.
    public static func normalizeHex(_ raw: String?, default defaultHex: String) -> String {
        guard let raw else { return defaultHex }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return defaultHex }

        if let mapped = namedHexMap[trimmed] {
            return mapped
        }

        // Check partial voice descriptors like "bright green" or "dark blue"
        for (name, hex) in namedHexMap where trimmed.contains(name) {
            return hex
        }

        let hexDigits = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        if hexDigits.count == 6, UInt32(hexDigits, radix: 16) != nil {
            return "#\(hexDigits.uppercased())"
        }
        if hexDigits.count == 3, UInt32(hexDigits, radix: 16) != nil {
            let expanded = hexDigits.map { "\($0)\($0)" }.joined()
            return "#\(expanded.uppercased())"
        }
        return defaultHex
    }

    /// Parses `#RRGGBB` (or named color) into normalized RGBA components for SwiftUI/CoreGraphics.
    public static func rgba(from raw: String, alpha: Double = 1.0) -> OverlayRGBA {
        let hex = normalizeHex(raw, default: "#FFFFFF")
        let digits = String(hex.dropFirst())
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else {
            return OverlayRGBA(red: 1, green: 1, blue: 1, alpha: alpha)
        }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        return OverlayRGBA(red: r, green: g, blue: b, alpha: alpha)
    }

    public static func recommendedTextHex(forBackgroundHex bgHex: String) -> String {
        rgba(from: bgHex).isLight ? "#111318" : "#FFFFFF"
    }
}

// MARK: - Rich Skydive Spatial Overlays

/// Floating rounded Skydive text card with live streaming dot (`●`), custom color/size, and resize marquee.
public struct OverlayTextCard: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let key: String
    public var text: String
    public var normalizedOrigin: NormalizedPoint
    public var normalizedWidth: Int?
    public var backgroundColorHex: String
    public var textColorHex: String
    public var fontSize: Int
    public var isStreaming: Bool
    public var didResize: Bool
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        key: String,
        text: String,
        normalizedOrigin: NormalizedPoint,
        normalizedWidth: Int? = nil,
        backgroundColorHex: String = "#FFFFFF",
        textColorHex: String = "#111318",
        fontSize: Int = 16,
        isStreaming: Bool = false,
        didResize: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.key = key
        self.text = text
        self.normalizedOrigin = normalizedOrigin
        self.normalizedWidth = normalizedWidth.map { max(120, min($0, 820)) }
        self.backgroundColorHex = OverlayColorResolver.normalizeHex(backgroundColorHex, default: "#FFFFFF")
        self.textColorHex = OverlayColorResolver.normalizeHex(textColorHex, default: "#111318")
        self.fontSize = max(12, min(fontSize, 48))
        self.isStreaming = isStreaming
        self.didResize = didResize
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// Clean Skydive vector pointer arrow or curved leader line anchored between two normalized screen points.
public struct OverlayArrow: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let key: String
    public var from: NormalizedPoint
    public var to: NormalizedPoint
    public var colorHex: String
    public var curved: Bool
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        key: String,
        from: NormalizedPoint,
        to: NormalizedPoint,
        colorHex: String = "#FFFFFF",
        curved: Bool = true,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.key = key
        self.from = from
        self.to = to
        self.colorHex = OverlayColorResolver.normalizeHex(colorHex, default: "#FFFFFF")
        self.curved = curved
        self.createdAt = createdAt
    }
}

public enum OverlayHighlightStyle: String, Sendable, Equatable, Codable, CaseIterable {
    case circle
    case box
    case spotlight
}

/// Circle, rounded box, or spotlight highlight anchored on screen.
public struct OverlayHighlight: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let key: String
    public var center: NormalizedPoint
    public var normalizedRadius: Int
    public var normalizedWidth: Int?
    public var normalizedHeight: Int?
    public var colorHex: String
    public var style: OverlayHighlightStyle
    public var label: String?
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        key: String,
        center: NormalizedPoint,
        normalizedRadius: Int = 48,
        normalizedWidth: Int? = nil,
        normalizedHeight: Int? = nil,
        colorHex: String = "#2FA4FF",
        style: OverlayHighlightStyle = .circle,
        label: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.key = key
        self.center = center
        self.normalizedRadius = max(12, min(normalizedRadius, 320))
        self.normalizedWidth = normalizedWidth.map { max(16, min($0, 960)) }
        self.normalizedHeight = normalizedHeight.map { max(16, min($0, 960)) }
        self.colorHex = OverlayColorResolver.normalizeHex(colorHex, default: "#2FA4FF")
        self.style = style
        self.label = label
        self.createdAt = createdAt
    }
}

/// Single step item inside a floating Skydive checklist.
public struct OverlayChecklistItem: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let index: Int
    public var text: String
    public var isChecked: Bool
    public var checkedAt: Date?

    public init(
        id: UUID = UUID(),
        index: Int,
        text: String,
        isChecked: Bool = false,
        checkedAt: Date? = nil
    ) {
        self.id = id
        self.index = index
        self.text = text
        self.isChecked = isChecked
        self.checkedAt = checkedAt
    }
}

/// Floating Skydive checklist that animates green hand-drawn checkmarks (`✓`) as steps complete.
public struct OverlayChecklist: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let key: String
    public var title: String
    public var items: [OverlayChecklistItem]
    public var normalizedOrigin: NormalizedPoint
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        key: String,
        title: String,
        items: [OverlayChecklistItem],
        normalizedOrigin: NormalizedPoint,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.key = key
        self.title = title
        self.items = items
        self.normalizedOrigin = normalizedOrigin
        self.createdAt = createdAt
    }
}

/// Freehand vector sketch strokes drawn directly on the desktop canvas with animated drawing-tip dot.
public struct OverlaySketch: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let key: String
    public var paths: [[NormalizedPoint]]
    public var label: String?
    public var normalizedOrigin: NormalizedPoint
    public var colorHex: String
    public var isDrawing: Bool
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        key: String,
        paths: [[NormalizedPoint]],
        label: String? = nil,
        normalizedOrigin: NormalizedPoint,
        colorHex: String = "#FFFFFF",
        isDrawing: Bool = true,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.key = key
        self.paths = paths
        self.label = label
        self.normalizedOrigin = normalizedOrigin
        self.colorHex = OverlayColorResolver.normalizeHex(colorHex, default: "#FFFFFF")
        self.isDrawing = isDrawing
        self.createdAt = createdAt
    }
}

/// Frameless AR-style floating badge label anchored at normalized screen coordinates (e.g. scoreboards).
public struct OverlayBadgeLabel: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let key: String
    public var text: String
    public var normalizedOrigin: NormalizedPoint
    public var colorHex: String
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        key: String,
        text: String,
        normalizedOrigin: NormalizedPoint,
        colorHex: String = "#1A1B1E",
        createdAt: Date = Date()
    ) {
        self.id = id
        self.key = key
        self.text = text
        self.normalizedOrigin = normalizedOrigin
        self.colorHex = OverlayColorResolver.normalizeHex(colorHex, default: "#1A1B1E")
        self.createdAt = createdAt
    }
}

// MARK: - Legacy SpatialAnnotation & Transient Effects

public struct SpatialAnnotation: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let shape: AnnotationShape
    public let normalizedPoint: NormalizedPoint
    public let normalizedEndPoint: NormalizedPoint?
    public let normalizedRadius: Int
    public let label: String?
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        shape: AnnotationShape,
        normalizedPoint: NormalizedPoint,
        normalizedEndPoint: NormalizedPoint? = nil,
        normalizedRadius: Int = 48,
        label: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.shape = shape
        self.normalizedPoint = normalizedPoint
        self.normalizedEndPoint = normalizedEndPoint
        self.normalizedRadius = max(12, min(normalizedRadius, 300))
        self.label = label
        self.createdAt = createdAt
    }
}

public enum OverlayEffectKind: Sendable, Equatable {
    case cursorMove(to: NormalizedPoint, duration: TimeInterval)
    case clickRipple(at: NormalizedPoint, count: Int, isRightClick: Bool)
    case dragVector(from: NormalizedPoint, to: NormalizedPoint)
    case scrollPulse(at: NormalizedPoint, direction: ScrollDirection)
    case keycapHUD(keys: [String], typedPreview: String?)
    case yieldedToast(at: CGPoint)
    case abortFlash
}

public struct OverlayEffect: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let kind: OverlayEffectKind
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        kind: OverlayEffectKind,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.createdAt = createdAt
    }
}

public struct SpatialOverlayState: Sendable, Equatable {
    public var displayBounds: CGRect
    public var ghostCursorNormalized: NormalizedPoint?
    public var ghostCursorVisible: Bool
    public var annotations: [SpatialAnnotation]
    public var textCards: [OverlayTextCard]
    public var arrows: [OverlayArrow]
    public var highlights: [OverlayHighlight]
    public var checklists: [OverlayChecklist]
    public var sketches: [OverlaySketch]
    public var badgeLabels: [OverlayBadgeLabel]
    public var activeEffects: [OverlayEffect]
    public var isAbortFlashing: Bool
    public var yieldedToastPoint: CGPoint?

    public init(
        displayBounds: CGRect = CGRect(x: 0, y: 0, width: 1440, height: 900),
        ghostCursorNormalized: NormalizedPoint? = nil,
        ghostCursorVisible: Bool = false,
        annotations: [SpatialAnnotation] = [],
        textCards: [OverlayTextCard] = [],
        arrows: [OverlayArrow] = [],
        highlights: [OverlayHighlight] = [],
        checklists: [OverlayChecklist] = [],
        sketches: [OverlaySketch] = [],
        badgeLabels: [OverlayBadgeLabel] = [],
        activeEffects: [OverlayEffect] = [],
        isAbortFlashing: Bool = false,
        yieldedToastPoint: CGPoint? = nil
    ) {
        self.displayBounds = displayBounds
        self.ghostCursorNormalized = ghostCursorNormalized
        self.ghostCursorVisible = ghostCursorVisible
        self.annotations = annotations
        self.textCards = textCards
        self.arrows = arrows
        self.highlights = highlights
        self.checklists = checklists
        self.sketches = sketches
        self.badgeLabels = badgeLabels
        self.activeEffects = activeEffects
        self.isAbortFlashing = isAbortFlashing
        self.yieldedToastPoint = yieldedToastPoint
    }

    public var totalOverlayCount: Int {
        annotations.count
            + textCards.count
            + arrows.count
            + highlights.count
            + checklists.count
            + sketches.count
            + badgeLabels.count
    }

    public var hasAnyOverlays: Bool {
        totalOverlayCount > 0
    }

    /// Removes a single overlay item by its unique `UUID` (triggered by hover upper-left `×`).
    @discardableResult
    public mutating func removeOverlay(id: UUID) -> Bool {
        let before = totalOverlayCount
        annotations.removeAll { $0.id == id }
        textCards.removeAll { $0.id == id }
        arrows.removeAll { $0.id == id }
        highlights.removeAll { $0.id == id }
        checklists.removeAll { $0.id == id }
        sketches.removeAll { $0.id == id }
        badgeLabels.removeAll { $0.id == id }
        return totalOverlayCount != before
    }

    /// Removes overlay item(s) matching a semantic `key`, or clears everything when `key` is `"all"` or nil/empty.
    @discardableResult
    public mutating func removeOverlay(key: String?) -> Bool {
        let trimmed = key?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty || trimmed.lowercased() == "all" {
            let hadAny = hasAnyOverlays
            clearAllOverlays()
            return hadAny
        }
        let before = totalOverlayCount
        textCards.removeAll { $0.key == trimmed }
        arrows.removeAll { $0.key == trimmed }
        highlights.removeAll { $0.key == trimmed }
        checklists.removeAll { $0.key == trimmed }
        sketches.removeAll { $0.key == trimmed }
        badgeLabels.removeAll { $0.key == trimmed }
        return totalOverlayCount != before
    }

    public mutating func clearAllOverlays() {
        annotations.removeAll()
        textCards.removeAll()
        arrows.removeAll()
        highlights.removeAll()
        checklists.removeAll()
        sketches.removeAll()
        badgeLabels.removeAll()
    }
}
