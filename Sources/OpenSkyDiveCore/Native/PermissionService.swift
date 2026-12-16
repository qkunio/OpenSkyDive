import AppKit
import ApplicationServices
import AVFoundation
import CoreGraphics
import Foundation

/// Native macOS TCC permission inspection, system prompt triggering, and System Settings deep links.
public final class PermissionService: PermissionChecking, Sendable {
    public init() {}

    public func currentPermissions(apiKeyConfigured: Bool) -> PermissionStatus {
        PermissionStatus(
            screenRecording: CGPreflightScreenCaptureAccess(),
            accessibility: AXIsProcessTrusted(),
            microphone: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
            camera: AVCaptureDevice.authorizationStatus(for: .video) == .authorized,
            apiKeyConfigured: apiKeyConfigured
        )
    }

    public func requestScreenCaptureAccess() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    public func requestAccessibilityAccess(prompt: Bool) -> Bool {
        if !prompt {
            return AXIsProcessTrusted()
        }
        // Uses literal CFDictionary key to avoid Swift 6 non-Sendable C global `kAXTrustedCheckOptionPrompt` error
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    public func requestMicrophoneAccess() async -> Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        switch status {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }

    public func requestCameraAccess() async -> Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        switch status {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .video)
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }

    public func openSystemSettings(for kind: PermissionKind) {
        let urlString: String = switch kind {
        case .screenRecording:
            "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        case .accessibility:
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        case .microphone:
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        case .camera:
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera"
        }
        guard let url = URL(string: urlString) else { return }
        Task { @MainActor in
            NSWorkspace.shared.open(url)
        }
    }
}
