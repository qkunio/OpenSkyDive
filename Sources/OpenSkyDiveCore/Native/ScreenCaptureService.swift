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

/// Pure, deterministic perceptual pixel-diff gate preventing redundant 1fps static-desktop uploads
/// that otherwise exhaust Gemini Live's 128K context window within ~2 minutes.
public struct PerceptualFrameDiffGate: Sendable, Equatable {
    public let diffThreshold: Double
    public let minEmitIntervalSeconds: TimeInterval
    private var lastEmittedThumbnail: [UInt8]?
    private var lastEmitUptime: TimeInterval = -1000

    public init(
        diffThreshold: Double = 0.018,
        minEmitIntervalSeconds: TimeInterval = 0.65
    ) {
        self.diffThreshold = max(0.001, diffThreshold)
        self.minEmitIntervalSeconds = max(0, minEmitIntervalSeconds)
    }

    /// Computes normalized mean absolute luma difference (`0.0...1.0`) between two equal-length grayscale thumbnails.
    public static func normalizedDiff(lhs: [UInt8], rhs: [UInt8]) -> Double {
        guard !lhs.isEmpty, lhs.count == rhs.count else { return 1.0 }
        var totalDelta: Int = 0
        for i in 0..<lhs.count {
            totalDelta += abs(Int(lhs[i]) - Int(rhs[i]))
        }
        return Double(totalDelta) / (Double(lhs.count) * 255.0)
    }

    /// Evaluates whether a newly captured thumbnail should be transmitted to Gemini Live.
    /// Returns `(shouldEmit, diffScore)`.
    public mutating func evaluate(
        thumbnail: [UInt8],
        uptime: TimeInterval,
        force: Bool = false
    ) -> (shouldEmit: Bool, diffScore: Double) {
        let diff: Double
        if let prev = lastEmittedThumbnail, prev.count == thumbnail.count {
            diff = Self.normalizedDiff(lhs: prev, rhs: thumbnail)
        } else {
            diff = 1.0
        }

        if force || lastEmittedThumbnail == nil {
            lastEmittedThumbnail = thumbnail
            lastEmitUptime = uptime
            return (true, diff)
        }

        guard (uptime - lastEmitUptime) >= minEmitIntervalSeconds else {
            return (false, diff)
        }

        if diff >= diffThreshold {
            lastEmittedThumbnail = thumbnail
            lastEmitUptime = uptime
            return (true, diff)
        }

        return (false, diff)
    }

    public mutating func reset() {
        lastEmittedThumbnail = nil
        lastEmitUptime = -1000
    }
}

/// Live multi-display ScreenCaptureKit streaming and fast frame-reuse service.
/// - Tracks the active display dynamically (cursor display via `CGGetDisplaysWithPoint` or explicit `setTargetDisplay`).
/// - Excludes OpenSkyDive's own PID via `SCContentFilter` so overlays/HUD never feedback-loop into Gemini 4 Live.
/// - Computes fast 32×18 luma thumbnails directly from `CVPixelBuffer` to compute perceptual diff scores.
/// - Caches every `.complete` streamed frame so post-action captures reuse `SCStream` instead of slow `SCScreenshotManager` IPC.
/// - Propagates `SCStreamDelegate` disconnects via `setOnStreamStopped` for automatic recovery.
public final class ScreenCaptureService: NSObject, ScreenCaptureProviding, @unchecked Sendable {
    private struct StreamState: @unchecked Sendable {
        var stream: SCStream?
        var displayID: CGDirectDisplayID = ScreenCaptureService.resolveCurrentCursorDisplayID()
        var displayBounds: CGRect = CGDisplayBounds(ScreenCaptureService.resolveCurrentCursorDisplayID())
        var activeFPS: Int = 1
        var activeMaxDimension: Int = 1280
        var jpegQuality: Double = 0.76
        var onFrame: (@Sendable (CapturedFrame) -> Void)?
        var onStreamStopped: (@Sendable (Error?) -> Void)?
        var latestFrame: CapturedFrame?
        var diffGate = PerceptualFrameDiffGate()
        var freshFrameWaiters: [(after: Date, continuation: CheckedContinuation<CapturedFrame?, Never>)] = []
    }

    private let captureQueue = DispatchQueue(label: "dev.openskydive.screencapture", qos: .userInitiated)
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let stateLock = Mutex<StreamState>(StreamState())

    public override init() {
        super.init()
    }

    // MARK: - Multi-Display Helpers

    /// Resolves the `CGDirectDisplayID` containing the current system pointer, falling back to `CGMainDisplayID()`.
    public static func resolveCurrentCursorDisplayID() -> CGDirectDisplayID {
        if let loc = CGEvent(source: nil)?.location {
            return displayID(containing: loc)
        }
        return CGMainDisplayID()
    }

    public static func displayID(containing point: CGPoint) -> CGDirectDisplayID {
        var displayID: CGDirectDisplayID = 0
        var count: UInt32 = 0
        let err = CGGetDisplaysWithPoint(point, 1, &displayID, &count)
        if err == .success, count > 0, displayID != 0 {
            return displayID
        }
        return CGMainDisplayID()
    }

    public func activeDisplayID() async -> CGDirectDisplayID {
        let current = stateLock.withLock { $0.displayID }
        if CGDisplayBounds(current).width > 0 {
            return current
        }
        let fallback = Self.resolveCurrentCursorDisplayID()
        stateLock.withLock { state in
            state.displayID = fallback
            state.displayBounds = CGDisplayBounds(fallback)
        }
        return fallback
    }

    public func activeDisplayBounds() async -> CGRect {
        let displayID = await activeDisplayID()
        let bounds = CGDisplayBounds(displayID)
        if bounds.width > 0 && bounds.height > 0 {
            return bounds
        }
        return CGDisplayBounds(CGMainDisplayID())
    }

    public func setTargetDisplay(_ displayID: CGDirectDisplayID) async {
        guard displayID != 0, CGDisplayBounds(displayID).width > 0 else { return }
        let (needsRestart, fps, maxDim, quality, onFrame) = stateLock.withLock { state -> (Bool, Int, Int, Double, (@Sendable (CapturedFrame) -> Void)?) in
            let changed = state.displayID != displayID
            state.displayID = displayID
            state.displayBounds = CGDisplayBounds(displayID)
            if changed {
                state.diffGate.reset()
                state.latestFrame = nil
            }
            return (changed && state.stream != nil, state.activeFPS, state.activeMaxDimension, state.jpegQuality, state.onFrame)
        }
        if needsRestart, let onFrame {
            try? await startStreaming(
                fps: fps,
                maxDimension: maxDim,
                jpegQuality: quality,
                onFrame: onFrame
            )
        }
    }

    public func setOnStreamStopped(_ handler: (@Sendable (Error?) -> Void)?) async {
        stateLock.withLock { $0.onStreamStopped = handler }
    }

    public func latestStreamedFrame(maxAge: TimeInterval) async -> CapturedFrame? {
        guard let latest = stateLock.withLock({ $0.latestFrame }) else { return nil }
        if Date().timeIntervalSince(latest.timestamp) <= maxAge {
            return latest
        }
        return nil
    }

    public func waitForFreshFrame(after timestamp: Date, timeout: TimeInterval) async -> CapturedFrame? {
        // Immediate check if a newer frame already arrived
        if let latest = stateLock.withLock({ $0.latestFrame }), latest.timestamp > timestamp {
            return latest
        }
        let hasActiveStream = stateLock.withLock { $0.stream != nil }
        guard hasActiveStream else { return nil }

        let clampedTimeout = max(0.05, min(timeout, 2.0))
        return await withTaskGroup(of: CapturedFrame?.self) { group in
            group.addTask {
                await withCheckedContinuation { (cont: CheckedContinuation<CapturedFrame?, Never>) in
                    let alreadyFresh: CapturedFrame? = self.stateLock.withLock { state in
                        if let latest = state.latestFrame, latest.timestamp > timestamp {
                            return latest
                        }
                        state.freshFrameWaiters.append((after: timestamp, continuation: cont))
                        return nil
                    }
                    if let alreadyFresh {
                        cont.resume(returning: alreadyFresh)
                    }
                }
            }
            group.addTask {
                try? await Task.sleep(for: .milliseconds(Int((clampedTimeout * 1000).rounded())))
                // Drain any still-waiting continuations matching this timestamp on timeout
                let expired: [CheckedContinuation<CapturedFrame?, Never>] = self.stateLock.withLock { state in
                    var timedOut: [CheckedContinuation<CapturedFrame?, Never>] = []
                    state.freshFrameWaiters.removeAll { entry in
                        if entry.after == timestamp {
                            timedOut.append(entry.continuation)
                            return true
                        }
                        return false
                    }
                    return timedOut
                }
                for cont in expired {
                    cont.resume(returning: nil)
                }
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    // MARK: - Streaming & Capture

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

        let targetDisplayID = stateLock.withLock { state -> CGDirectDisplayID in
            if CGDisplayBounds(state.displayID).width > 0 {
                return state.displayID
            }
            return Self.resolveCurrentCursorDisplayID()
        }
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
            state.activeFPS = max(1, fps)
            state.activeMaxDimension = maxDimension
            state.jpegQuality = clampQuality(jpegQuality)
            state.onFrame = onFrame
            state.latestFrame = nil
            state.diffGate.reset()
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
        let (stream, waiters) = stateLock.withLock { state -> (SCStream?, [CheckedContinuation<CapturedFrame?, Never>]) in
            let current = state.stream
            state.stream = nil
            state.onFrame = nil
            let pending = state.freshFrameWaiters.map(\.continuation)
            state.freshFrameWaiters.removeAll()
            return (current, pending)
        }
        for cont in waiters {
            cont.resume(returning: nil)
        }
        if let stream {
            try? await stream.stopCapture()
        }
    }

    public func captureSingleFrame(maxDimension: Int, jpegQuality: Double) async throws -> CapturedFrame {
        guard CGPreflightScreenCaptureAccess() else {
            throw ScreenCaptureError.permissionDenied
        }

        // Fast path: reuse an ultra-fresh SCStream frame (<250ms old) to avoid 200-400ms WindowServer IPC stall!
        if let fresh = await latestStreamedFrame(maxAge: 0.25) {
            return fresh
        }

        let targetDisplayID = await activeDisplayID()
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
                displayID: display.displayID,
                displayBounds: displayBounds,
                pixelSize: CGSize(width: cgImage.width, height: cgImage.height),
                timestamp: Date(),
                perceptualDiffScore: 1.0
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

    /// Computes output capture dimensions preserving aspect ratio while preventing ultrawide displays
    /// (e.g. 3440×1440) from crushing text legibility below ~680px vertical height.
    public static func scaledCaptureDimensions(
        srcWidth: Double,
        srcHeight: Double,
        maxDimension: Int
    ) -> (width: Int, height: Int) {
        let safeW = max(2.0, srcWidth)
        let safeH = max(2.0, srcHeight)
        let aspect = safeW / safeH
        let baseLimit = Double(max(256, maxDimension))

        // On ultrawide displays (> 2.0:1), allow slightly wider cap (up to 1.35×) so vertical text stays legible.
        let effectiveMaxW = aspect > 2.0 ? min(safeW, baseLimit * 1.35) : baseLimit
        let scale = min(1.0, min(effectiveMaxW / safeW, baseLimit / safeH))

        let w = max(2, Int((safeW * scale).rounded()) & ~1)
        let h = max(2, Int((safeH * scale).rounded()) & ~1)
        return (w, h)
    }

    private func makeStreamConfiguration(
        display: SCDisplay,
        fps: Int,
        maxDimension: Int
    ) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        let dims = Self.scaledCaptureDimensions(
            srcWidth: Double(display.width),
            srcHeight: Double(display.height),
            maxDimension: maxDimension
        )
        config.width = dims.width
        config.height = dims.height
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

    /// Fast 32×18 luma thumbnail sampled directly from a 32BGRA `CVPixelBuffer` in <0.1ms.
    private func extractLumaThumbnail(from pixelBuffer: CVPixelBuffer) -> [UInt8] {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        guard width > 0, height > 0, let base = CVPixelBufferGetBaseAddress(pixelBuffer) else {
            return []
        }

        let cols = 32
        let rows = 18
        var thumb = [UInt8](repeating: 0, count: cols * rows)
        let ptr = base.assumingMemoryBound(to: UInt8.self)

        for r in 0..<rows {
            let y = min(height - 1, (r * height) / rows)
            let rowOffset = y * bytesPerRow
            for c in 0..<cols {
                let x = min(width - 1, (c * width) / cols)
                let px = rowOffset + x * 4
                let b = Int(ptr[px])
                let g = Int(ptr[px + 1])
                let red = Int(ptr[px + 2])
                // Fast integer Rec.601 luma approximation
                thumb[r * cols + c] = UInt8((red * 77 + g * 150 + b * 29) >> 8)
            }
        }
        return thumb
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

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            return
        }

        let thumb = extractLumaThumbnail(from: pixelBuffer)
        let nowUptime = ProcessInfo.processInfo.systemUptime

        // Check whether any post-action waiter needs this frame immediately or if pixel diff warrants emitting
        let (shouldEmitToStream, diffScore, hasWaiters, quality, displayID, displayBounds, onFrame) = stateLock.withLock { state in
            let waitersExist = !state.freshFrameWaiters.isEmpty
            let eval = state.diffGate.evaluate(thumbnail: thumb, uptime: nowUptime, force: waitersExist)
            return (
                eval.shouldEmit,
                eval.diffScore,
                waitersExist,
                state.jpegQuality,
                state.displayID,
                state.displayBounds,
                state.onFrame
            )
        }

        // Skip JPEG encoding completely when desktop is visually unchanged and no waiter requested a fresh frame!
        guard shouldEmitToStream || hasWaiters else { return }

        guard let cgImage = makeCGImage(from: pixelBuffer),
              let jpegData = Self.encodeJPEG(cgImage, quality: quality) else {
            return
        }

        let frame = CapturedFrame(
            jpegData: jpegData,
            displayID: displayID,
            displayBounds: displayBounds,
            pixelSize: CGSize(width: cgImage.width, height: cgImage.height),
            timestamp: Date(),
            perceptualDiffScore: diffScore
        )

        let satisfiedWaiters: [CheckedContinuation<CapturedFrame?, Never>] = stateLock.withLock { state in
            state.latestFrame = frame
            var ready: [CheckedContinuation<CapturedFrame?, Never>] = []
            state.freshFrameWaiters.removeAll { entry in
                if frame.timestamp > entry.after {
                    ready.append(entry.continuation)
                    return true
                }
                return false
            }
            return ready
        }

        for cont in satisfiedWaiters {
            cont.resume(returning: frame)
        }

        if shouldEmitToStream {
            onFrame?(frame)
        }
    }
}

extension ScreenCaptureService: SCStreamDelegate {
    public func stream(_ stream: SCStream, didStopWithError error: any Error) {
        let (onStopped, waiters) = stateLock.withLock { state -> ((@Sendable (Error?) -> Void)?, [CheckedContinuation<CapturedFrame?, Never>]) in
            guard state.stream === stream else { return (nil, []) }
            state.stream = nil
            let pending = state.freshFrameWaiters.map(\.continuation)
            state.freshFrameWaiters.removeAll()
            return (state.onStreamStopped, pending)
        }
        for cont in waiters {
            cont.resume(returning: nil)
        }
        onStopped?(error)
    }
}
