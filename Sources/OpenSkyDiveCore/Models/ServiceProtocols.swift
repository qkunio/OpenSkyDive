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
    /// Fixed 50ms 16kHz Int16 mono PCM uplink chunk size (800 samples = 1,600 bytes).
    public static let inputAudioChunkSamples: Int = 800
    public static let inputAudioChunkBytes: Int = 1_600
    /// Playback pre-roll jitter buffer duration (50ms = 1,200 samples @ 24kHz) before starting speaker playout.
    public static let playbackPreRollSamples: Int = 1_200
    /// Clean idle disconnect guard before Gemini Live's 120s server inactivity WS 1008 timeout.
    public static let idleDisconnectSeconds: TimeInterval = 95
    /// Default auto-pause duration when user is silent / inactive while streaming.
    public static let defaultIdleAutoPauseMinutes: Int = 5
}

public struct CapturedFrame: Sendable {
    public let jpegData: Data
    public let displayID: CGDirectDisplayID
    public let displayBounds: CGRect
    public let pixelSize: CGSize
    public let timestamp: Date
    /// Normalized perceptual pixel delta `0.0...1.0` compared to the previous transmitted frame (`1.0` for initial/forced frame).
    public let perceptualDiffScore: Double

    public init(
        jpegData: Data,
        displayID: CGDirectDisplayID = CGMainDisplayID(),
        displayBounds: CGRect,
        pixelSize: CGSize,
        timestamp: Date = Date(),
        perceptualDiffScore: Double = 1.0
    ) {
        self.jpegData = jpegData
        self.displayID = displayID
        self.displayBounds = displayBounds
        self.pixelSize = pixelSize
        self.timestamp = timestamp
        self.perceptualDiffScore = perceptualDiffScore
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

    // Multi-display, adaptive diffing & stream-health extensions
    func activeDisplayID() async -> CGDirectDisplayID
    func setTargetDisplay(_ displayID: CGDirectDisplayID) async
    func setOnStreamStopped(_ handler: (@Sendable (Error?) -> Void)?) async
    func latestStreamedFrame(maxAge: TimeInterval) async -> CapturedFrame?
    func waitForFreshFrame(after timestamp: Date, timeout: TimeInterval) async -> CapturedFrame?
}

public extension ScreenCaptureProviding {
    func activeDisplayID() async -> CGDirectDisplayID { CGMainDisplayID() }
    func setTargetDisplay(_ displayID: CGDirectDisplayID) async {}
    func setOnStreamStopped(_ handler: (@Sendable (Error?) -> Void)?) async {}
    func latestStreamedFrame(maxAge: TimeInterval) async -> CapturedFrame? { nil }
    func waitForFreshFrame(after timestamp: Date, timeout: TimeInterval) async -> CapturedFrame? { nil }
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

/// Runtime status snapshot reported when `AudioDuplexProviding` starts or recovers from a route change.
public struct AudioDuplexStartStatus: Sendable, Equatable {
    public let isCaptureActive: Bool
    public let isPlaybackActive: Bool
    public let isAECActive: Bool
    public let isOutputOnly: Bool
    public let activeInputDeviceName: String?
    public let warningMessage: String?
    public let recoveryAction: NoticeRecoveryAction?

    public init(
        isCaptureActive: Bool = true,
        isPlaybackActive: Bool = true,
        isAECActive: Bool = true,
        isOutputOnly: Bool = false,
        activeInputDeviceName: String? = nil,
        warningMessage: String? = nil,
        recoveryAction: NoticeRecoveryAction? = nil
    ) {
        self.isCaptureActive = isCaptureActive
        self.isPlaybackActive = isPlaybackActive
        self.isAECActive = isAECActive
        self.isOutputOnly = isOutputOnly
        self.activeInputDeviceName = activeInputDeviceName
        self.warningMessage = warningMessage
        self.recoveryAction = recoveryAction
    }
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

    // Full-duplex AEC, playout state, local barge-in & device selection extensions
    func startDuplex(
        preferredInputUID: String?,
        onInputPCM16k: @escaping @Sendable (Data) -> Void,
        onInputLevel: @escaping @Sendable (Float) -> Void,
        onOutputLevel: @escaping @Sendable (Float) -> Void,
        onPlaybackStateChanged: @escaping @Sendable (Bool) -> Void,
        onLocalBargeIn: @escaping @Sendable () -> Void,
        onRuntimeStatusChanged: @escaping @Sendable (AudioDuplexStartStatus) -> Void
    ) async throws -> AudioDuplexStartStatus

    func availableInputDevices() async -> [AudioDeviceInfo]
    func setPreferredInputDevice(uid: String?) async throws
    func setModelSpeaking(_ speaking: Bool) async
    func isAECActive() async -> Bool
    func isOutputOnly() async -> Bool
}

public extension AudioDuplexProviding {
    func startDuplex(
        preferredInputUID: String?,
        onInputPCM16k: @escaping @Sendable (Data) -> Void,
        onInputLevel: @escaping @Sendable (Float) -> Void,
        onOutputLevel: @escaping @Sendable (Float) -> Void,
        onPlaybackStateChanged: @escaping @Sendable (Bool) -> Void,
        onLocalBargeIn: @escaping @Sendable () -> Void,
        onRuntimeStatusChanged: @escaping @Sendable (AudioDuplexStartStatus) -> Void
    ) async throws -> AudioDuplexStartStatus {
        try await start(
            onInputPCM16k: onInputPCM16k,
            onInputLevel: onInputLevel,
            onOutputLevel: onOutputLevel
        )
        let status = AudioDuplexStartStatus(
            isCaptureActive: true,
            isPlaybackActive: true,
            isAECActive: true,
            isOutputOnly: false
        )
        onRuntimeStatusChanged(status)
        return status
    }

    func availableInputDevices() async -> [AudioDeviceInfo] { [] }
    func setPreferredInputDevice(uid: String?) async throws {}
    func setModelSpeaking(_ speaking: Bool) async {}
    func isAECActive() async -> Bool { true }
    func isOutputOnly() async -> Bool { false }
}

public protocol ComputerUseExecuting: Sendable {
    func execute(
        _ action: ComputerUseAction,
        in displayBounds: CGRect,
        speed: ActionSpeed,
        onOverlayEffect: @escaping @Sendable (OverlayEffectKind) -> Void
    ) async throws
    func releaseAllHeldKeys() async
}

public extension ComputerUseExecuting {
    func releaseAllHeldKeys() async {}
}

/// Native macOS fast-path automation & semantic desktop context provider.
public protocol DesktopContextProviding: Sendable {
    func currentActiveWindowContext() async -> DesktopWindowContext?
    func openApplication(nameOrBundleID: String) async throws -> String
    func readClipboard() async -> String
    func writeClipboard(_ text: String) async throws
    func runAppleScript(_ script: String) async throws -> String
    func runShortcut(name: String, input: String?) async throws -> String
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
    func setShortcutRecordingActive(_ recording: Bool) async
    func updateGlobalToggleShortcut(keyCode: UInt32, carbonModifiers: UInt32) async -> String
    func updateVoiceToggleShortcut(keyCode: UInt32, carbonModifiers: UInt32) async
    func activeGlobalHotkeyLabel() async -> String
}

public extension HumanControlMonitoring {
    func setAwaitingConfirmation(_ awaiting: Bool) async {}
    func setShortcutRecordingActive(_ recording: Bool) async {}
    func updateGlobalToggleShortcut(keyCode: UInt32, carbonModifiers: UInt32) async -> String { "⌃ Space" }
    func updateVoiceToggleShortcut(keyCode: UInt32, carbonModifiers: UInt32) async {}
    func activeGlobalHotkeyLabel() async -> String { "⌃ Space" }
}

public protocol PermissionChecking: Sendable {
    func currentPermissions(apiKeyConfigured: Bool) -> PermissionStatus
    func requestScreenCaptureAccess() -> Bool
    func requestAccessibilityAccess(prompt: Bool) -> Bool
    func requestMicrophoneAccess() async -> Bool
    func requestCameraAccess() async -> Bool
    func openSystemSettings(for kind: PermissionKind)
    func relaunchApp()
}

public extension PermissionChecking {
    func requestCameraAccess() async -> Bool { false }
    func relaunchApp() {}
}

/// Dependency-injection bundle connecting `OpenSkyDiveOrchestrator` to macOS native services (or mocks in tests).
public struct ServiceBundle: Sendable {
    public let screenCapture: any ScreenCaptureProviding
    public let audioDuplex: any AudioDuplexProviding
    public let computerUse: any ComputerUseExecuting
    public let humanControl: any HumanControlMonitoring
    public let permissions: any PermissionChecking
    public let cameraCapture: (any CameraCaptureProviding)?
    public let desktopContext: (any DesktopContextProviding)?

    public init(
        screenCapture: any ScreenCaptureProviding,
        audioDuplex: any AudioDuplexProviding,
        computerUse: any ComputerUseExecuting,
        humanControl: any HumanControlMonitoring,
        permissions: any PermissionChecking,
        cameraCapture: (any CameraCaptureProviding)? = nil,
        desktopContext: (any DesktopContextProviding)? = nil
    ) {
        self.screenCapture = screenCapture
        self.audioDuplex = audioDuplex
        self.computerUse = computerUse
        self.humanControl = humanControl
        self.permissions = permissions
        self.cameraCapture = cameraCapture
        self.desktopContext = desktopContext
    }
}
