import CoreGraphics
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import ScreenCaptureKit
import Synchronization
import UniformTypeIdentifiers
import VideoToolbox

public enum ScreenCaptureError: Error, Sendable, LocalizedError {
    case permissionDenied
    case noActiveDisplay
    case jpegEncodingFailed

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return L10n.t("请先在系统设置中开启屏幕录制权限。", "Screen Recording permission is required.")
        case .noActiveDisplay:
            return L10n.t("未检测到可用的 macOS 显示器。", "No active macOS display was found for screen capture.")
        case .jpegEncodingFailed:
            return L10n.t("屏幕画面 JPEG 编码失败。", "Failed to encode captured screen frame to JPEG.")
        }
    }
}

/// Live ScreenCaptureKit streaming and single-frame capture service.
/// Automatically excludes OpenSkyDive's own windows so overlays and command capsule
/// never feedback-loop into Gemini 4 Live.
public final class ScreenCaptureService: NSObject, ScreenCaptureProviding, @unchecked Sendable {
    private struct StreamState: @unchecked Sendable {
        var stream: SCStream?
        var displayID: CGDirectDisplayID = CGMainDisplayID()
        var displayBounds: CGRect = CGDisplayBounds(CGMainDisplayID())
        var jpegQuality: Double = 0.72
        var onFrame: (@Sendable (CapturedFrame) -> Void)?
        var latestFrame: CapturedFrame?
    }

    private let captureQueue = DispatchQueue(label: "dev.openskydive.screencapture", qos: .userInitiated)
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let stateLock = Mutex<StreamState>(StreamState())

    public override init() {
        super.init()
    }

    public func activeDisplayBounds() async -> CGRect {
        let displayID = stateLock.withLock { $0.displayID }
        let bounds = CGDisplayBounds(displayID)
        if bounds.width > 0 && bounds.height > 0 {
            return bounds
        }
        return CGDisplayBounds(CGMainDisplayID())
    }

    public func startStreaming(
        fps: Int,
        maxDimension: Int,
        jpegQuality: Double,
        onFrame: @escaping @Sendable (CapturedFrame) -> Void
    ) async throws {
        await stopStreaming()

        guard CGPreflightScreenCaptureAccess() else {
            throw ScreenCaptureError.permissionDenied
        }

        let targetDisplayID = CGMainDisplayID()
        let (filter, display) = try await makeContentFilter(displayID: targetDisplayID)
        let displayBounds = CGDisplayBounds(display.displayID)
        let streamConfig = makeStreamConfiguration(
            display: display,
            fps: max(1, fps),
            maxDimension: maxDimension
        )

        let stream = SCStream(filter: filter, configuration: streamConfig, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: captureQueue)

        stateLock.withLock { state in
            state.stream = stream
            state.displayID = display.displayID
            state.displayBounds = displayBounds
            state.jpegQuality = clampQuality(jpegQuality)
            state.onFrame = onFrame
            state.latestFrame = nil
        }

        do {
            try await stream.startCapture()
        } catch {
            stateLock.withLock { state in
                state.stream = nil
                state.onFrame = nil
            }
            throw error
        }
    }

    public func stopStreaming() async {
        let stream = stateLock.withLock { state -> SCStream? in
            let current = state.stream
            state.stream = nil
            state.onFrame = nil
            return current
        }
        if let stream {
            try? await stream.stopCapture()
        }
    }

    public func captureSingleFrame(maxDimension: Int, jpegQuality: Double) async throws -> CapturedFrame {
        guard CGPreflightScreenCaptureAccess() else {
            throw ScreenCaptureError.permissionDenied
        }

        let targetDisplayID = stateLock.withLock { $0.displayID }
        let (filter, display) = try await makeContentFilter(displayID: targetDisplayID)
        let displayBounds = CGDisplayBounds(display.displayID)
        let config = makeStreamConfiguration(
            display: display,
            fps: 1,
            maxDimension: maxDimension
        )

        do {
            let cgImage = try await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: config
            )
            guard let jpeg = Self.encodeJPEG(cgImage, quality: clampQuality(jpegQuality)) else {
                throw ScreenCaptureError.jpegEncodingFailed
            }
            let frame = CapturedFrame(
                jpegData: jpeg,
                displayBounds: displayBounds,
                pixelSize: CGSize(width: cgImage.width, height: cgImage.height),
                timestamp: Date()
            )
            stateLock.withLock { $0.latestFrame = frame }
            return frame
        } catch {
            // Fall back to latest streamed frame if a transient SCScreenshotManager error occurs
            if let fallback = stateLock.withLock({ $0.latestFrame }),
               Date().timeIntervalSince(fallback.timestamp) < 3.0 {
                return fallback
            }
            throw error
        }
    }

    // MARK: - Private Helpers

    private func makeContentFilter(displayID: CGDirectDisplayID) async throws -> (SCContentFilter, SCDisplay) {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) ?? content.displays.first else {
            throw ScreenCaptureError.noActiveDisplay
        }

        let myPID = ProcessInfo.processInfo.processIdentifier
        let myApps = content.applications.filter { $0.processID == myPID }
        let filter = SCContentFilter(
            display: display,
            excludingApplications: myApps,
            exceptingWindows: []
        )
        filter.includeMenuBar = true
        return (filter, display)
    }

    private func makeStreamConfiguration(
        display: SCDisplay,
        fps: Int,
        maxDimension: Int
    ) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        let srcW = Double(display.width)
        let srcH = Double(display.height)
        let limit = Double(max(256, maxDimension))
        let scale = min(1.0, limit / max(1.0, max(srcW, srcH)))
        // Even dimensions keep hardware scalers and JPEG chroma subsampling clean
        config.width = max(2, Int((srcW * scale).rounded()) & ~1)
        config.height = max(2, Int((srcH * scale).rounded()) & ~1)
        config.minimumFrameInterval = CMTime(value: 1, timescale: Int32(max(1, fps)))
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = true
        config.scalesToFit = true
        config.preservesAspectRatio = true
        config.capturesAudio = false
        config.queueDepth = 3
        return config
    }

    private func clampQuality(_ quality: Double) -> Double {
        min(max(quality, 0.2), 1.0)
    }

    private func makeCGImage(from pixelBuffer: CVPixelBuffer) -> CGImage? {
        var cgImage: CGImage?
        let status = VTCreateCGImageFromCVPixelBuffer(pixelBuffer, options: nil, imageOut: &cgImage)
        if status == noErr, let cgImage {
            return cgImage
        }
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        return ciContext.createCGImage(ciImage, from: ciImage.extent)
    }

    public static func encodeJPEG(_ cgImage: CGImage, quality: Double) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality
        ]
        CGImageDestinationAddImage(destination, cgImage, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            return nil
        }
        return data as Data
    }
}

extension ScreenCaptureService: SCStreamOutput {
    public func stream(
        _ stream: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard type == .screen, sampleBuffer.isValid else { return }

        // Gate strictly on `.complete` frames to ignore `.idle` / `.blank` / `.suspended` buffers
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let statusRaw = attachments.first?[.status] as? Int,
              let status = SCFrameStatus(rawValue: statusRaw),
              status == .complete else {
            return
        }

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
              let cgImage = makeCGImage(from: pixelBuffer) else {
            return
        }

        let (quality, displayBounds, onFrame) = stateLock.withLock { state in
            (state.jpegQuality, state.displayBounds, state.onFrame)
        }
        guard let onFrame, let jpegData = Self.encodeJPEG(cgImage, quality: quality) else { return }

        let frame = CapturedFrame(
            jpegData: jpegData,
            displayBounds: displayBounds,
            pixelSize: CGSize(width: cgImage.width, height: cgImage.height),
            timestamp: Date()
        )
        stateLock.withLock { $0.latestFrame = frame }
        onFrame(frame)
    }
}

extension ScreenCaptureService: SCStreamDelegate {
    public func stream(_ stream: SCStream, didStopWithError error: any Error) {
        stateLock.withLock { state in
            if state.stream === stream {
                state.stream = nil
            }
        }
    }
}
