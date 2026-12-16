import AVFoundation
import CoreGraphics
import Foundation

public enum OpenSkyDiveConstants {
    /// Magic value stamped on `CGEventField.eventSourceUserData` for every synthetic OpenSkyDive event.
    public static let syntheticEventMagic: Int64 = 0x4F53_4456_0001_0001
    public static let liveWebSocketEndpoint = "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent"
    public static let defaultModel = "models/gemini-4-live"
    public static let inputAudioSampleRate: Double = 16_000
    public static let outputAudioSampleRate: Double = 24_000
    public static let inputAudioMimeType = "audio/pcm;rate=16000"
    public static let videoMimeType = "image/jpeg"
    public static let idleDisconnectSeconds: TimeInterval = 90
}

public struct CapturedFrame: Sendable {
    public let jpegData: Data
    public let displayBounds: CGRect
    public let pixelSize: CGSize
    public let timestamp: Date

    public init(
        jpegData: Data,
        displayBounds: CGRect,
        pixelSize: CGSize,
        timestamp: Date = Date()
    ) {
        self.jpegData = jpegData
        self.displayBounds = displayBounds
        self.pixelSize = pixelSize
        self.timestamp = timestamp
    }
}

public protocol ScreenCaptureProviding: Sendable {
    func startStreaming(
        fps: Int,
        maxDimension: Int,
        jpegQuality: Double,
        onFrame: @escaping @Sendable (CapturedFrame) -> Void
    ) async throws
    func stopStreaming() async
    func captureSingleFrame(maxDimension: Int, jpegQuality: Double) async throws -> CapturedFrame
    func activeDisplayBounds() async -> CGRect
}

/// Strictly Sendable wrapper around `AVCaptureSession` for rendering `AVCaptureVideoPreviewLayer` on MainActor.
public final class CameraPreviewSessionHandle: @unchecked Sendable {
    public let session: AVCaptureSession

    public init(_ session: AVCaptureSession) {
        self.session = session
    }
}

public protocol CameraCaptureProviding: Sendable {
    func previewSessionHandle() -> CameraPreviewSessionHandle?
    func start(onFrameJPEG: @escaping @Sendable (Data) -> Void) async throws
    func stop() async
    func captureSingleFrameJPEG() async throws -> Data
}

public protocol AudioDuplexProviding: Sendable {
    func start(
        onInputPCM16k: @escaping @Sendable (Data) -> Void,
        onInputLevel: @escaping @Sendable (Float) -> Void,
        onOutputLevel: @escaping @Sendable (Float) -> Void
    ) async throws
    func stop() async
    func setInputMuted(_ muted: Bool) async
    func enqueueOutputPCM24k(_ pcmData: Data) async
    func flushPlayback() async
}

public protocol ComputerUseExecuting: Sendable {
    func execute(
        _ action: ComputerUseAction,
        in displayBounds: CGRect,
        speed: ActionSpeed,
        onOverlayEffect: @escaping @Sendable (OverlayEffectKind) -> Void
    ) async throws
}

public enum HumanControlEvent: Sendable, Equatable {
    case toggleCapsuleHotkey
    case toggleInputModeHotkey
    case approveConfirmationTab
    case cancelConfirmationEscape
    case doubleEscapeAbort
    case physicalMouseTakeover(location: CGPoint)
}

public protocol HumanControlMonitoring: Sendable {
    func start(onEvent: @escaping @Sendable (HumanControlEvent) -> Void) async throws
    func stop() async
    func setAgentActing(_ acting: Bool) async
    func setAwaitingConfirmation(_ awaiting: Bool) async
}

public extension HumanControlMonitoring {
    func setAwaitingConfirmation(_ awaiting: Bool) async {}
}

public protocol PermissionChecking: Sendable {
    func currentPermissions(apiKeyConfigured: Bool) -> PermissionStatus
    func requestScreenCaptureAccess() -> Bool
    func requestAccessibilityAccess(prompt: Bool) -> Bool
    func requestMicrophoneAccess() async -> Bool
    func requestCameraAccess() async -> Bool
    func openSystemSettings(for kind: PermissionKind)
}

public extension PermissionChecking {
    func requestCameraAccess() async -> Bool { false }
}

/// Dependency-injection bundle connecting `OpenSkyDiveOrchestrator` to macOS native services (or mocks in tests).
public struct ServiceBundle: Sendable {
    public let screenCapture: any ScreenCaptureProviding
    public let audioDuplex: any AudioDuplexProviding
    public let computerUse: any ComputerUseExecuting
    public let humanControl: any HumanControlMonitoring
    public let permissions: any PermissionChecking
    public let cameraCapture: (any CameraCaptureProviding)?

    public init(
        screenCapture: any ScreenCaptureProviding,
        audioDuplex: any AudioDuplexProviding,
        computerUse: any ComputerUseExecuting,
        humanControl: any HumanControlMonitoring,
        permissions: any PermissionChecking,
        cameraCapture: (any CameraCaptureProviding)? = nil
    ) {
        self.screenCapture = screenCapture
        self.audioDuplex = audioDuplex
        self.computerUse = computerUse
        self.humanControl = humanControl
        self.permissions = permissions
        self.cameraCapture = cameraCapture
    }
}
