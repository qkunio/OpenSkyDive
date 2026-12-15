import CoreGraphics
import Foundation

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
    public var activeEffects: [OverlayEffect]
    public var isAbortFlashing: Bool
    public var yieldedToastPoint: CGPoint?

    public init(
        displayBounds: CGRect = CGRect(x: 0, y: 0, width: 1440, height: 900),
        ghostCursorNormalized: NormalizedPoint? = nil,
        ghostCursorVisible: Bool = false,
        annotations: [SpatialAnnotation] = [],
        activeEffects: [OverlayEffect] = [],
        isAbortFlashing: Bool = false,
        yieldedToastPoint: CGPoint? = nil
    ) {
        self.displayBounds = displayBounds
        self.ghostCursorNormalized = ghostCursorNormalized
        self.ghostCursorVisible = ghostCursorVisible
        self.annotations = annotations
        self.activeEffects = activeEffects
        self.isAbortFlashing = isAbortFlashing
        self.yieldedToastPoint = yieldedToastPoint
    }
}
