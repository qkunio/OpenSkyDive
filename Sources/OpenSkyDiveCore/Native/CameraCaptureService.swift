import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import Synchronization
import VideoToolbox

public enum CameraCaptureError: Error, Sendable, LocalizedError {
    case permissionDenied
    case noCameraAvailable
    case configurationFailed(String)
    case noFrameAvailable

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return L10n.t("使用浮动实时镜头需要开启摄像头权限。", "Camera permission is required for the floating camera preview.")
        case .noCameraAvailable:
            return L10n.t("此 Mac 上未检测到可用摄像头。", "No webcam was found on this Mac.")
        case .configurationFailed(let detail):
            return L10n.t("无法配置摄像头画面：\(detail)", "Could not configure webcam capture: \(detail)")
        case .noFrameAvailable:
            return L10n.t("尚未捕获到摄像头画面。", "No camera frame has been captured yet.")
        }
    }
}

/// Optional live webcam preview & 1 FPS JPEG frame streamer for reading physical notes/objects via Gemini 4 Live.
public final class CameraCaptureService: NSObject, CameraCaptureProviding, @unchecked Sendable {
    private struct State {
        var isRunning: Bool = false
        var isConfigured: Bool = false
        var lastEmitUptime: TimeInterval = 0
        var latestJPEG: Data?
        var onFrameJPEG: (@Sendable (Data) -> Void)?
    }

    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "dev.openskydive.camera.session", qos: .userInitiated)
    private let outputQueue = DispatchQueue(label: "dev.openskydive.camera.frames", qos: .userInitiated)
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let stateLock = Mutex<State>(State())
    private let frameIntervalSeconds: TimeInterval = 1.0
    private let jpegQuality: Double = 0.78

    public override init() {
        super.init()
    }

    public func previewSessionHandle() -> CameraPreviewSessionHandle? {
        CameraPreviewSessionHandle(session)
    }

    public func start(onFrameJPEG: @escaping @Sendable (Data) -> Void) async throws {
        let authorized = await ensureCameraPermission()
        guard authorized else {
            throw CameraCaptureError.permissionDenied
        }

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            sessionQueue.async {
                do {
                    try self.configureSessionIfNeeded()
                    self.stateLock.withLock { state in
                        state.onFrameJPEG = onFrameJPEG
                        state.lastEmitUptime = 0
                        state.isRunning = true
                    }
                    if !self.session.isRunning {
                        self.session.startRunning()
                    }
                    cont.resume()
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    public func stop() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            sessionQueue.async {
                self.stateLock.withLock { state in
                    state.isRunning = false
                    state.onFrameJPEG = nil
                }
                if self.session.isRunning {
                    self.session.stopRunning()
                }
                cont.resume()
            }
        }
    }

    public func captureSingleFrameJPEG() async throws -> Data {
        if let existing = stateLock.withLock({ $0.latestJPEG }) {
            return existing
        }
        // Wait briefly for the first camera frame if session just started
        for _ in 0..<15 {
            try? await Task.sleep(for: .milliseconds(100))
            if let frame = stateLock.withLock({ $0.latestJPEG }) {
                return frame
            }
        }
        throw CameraCaptureError.noFrameAvailable
    }

    // MARK: - Private Helpers

    private func ensureCameraPermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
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

    private func configureSessionIfNeeded() throws {
        let alreadyConfigured = stateLock.withLock { $0.isConfigured }
        if alreadyConfigured { return }

        guard let device = AVCaptureDevice.default(for: .video) else {
            throw CameraCaptureError.noCameraAvailable
        }

        let input: AVCaptureDeviceInput
        do {
            input = try AVCaptureDeviceInput(device: device)
        } catch {
            throw CameraCaptureError.configurationFailed(error.localizedDescription)
        }

        session.beginConfiguration()
        defer { session.commitConfiguration() }

        if session.canSetSessionPreset(.medium) {
            session.sessionPreset = .medium
        }
        guard session.canAddInput(input) else {
            throw CameraCaptureError.configurationFailed("Unable to attach video input.")
        }
        session.addInput(input)

        let output = AVCaptureVideoDataOutput()
        output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
        ]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: outputQueue)

        guard session.canAddOutput(output) else {
            throw CameraCaptureError.configurationFailed("Unable to attach video frame output.")
        }
        session.addOutput(output)

        stateLock.withLock { $0.isConfigured = true }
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
}

extension CameraCaptureService: AVCaptureVideoDataOutputSampleBufferDelegate {
    public func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        let now = ProcessInfo.processInfo.systemUptime
        let shouldEmit: (@Sendable (Data) -> Void)? = stateLock.withLock { state in
            guard state.isRunning else { return nil }
            guard (now - state.lastEmitUptime) >= frameIntervalSeconds else { return nil }
            state.lastEmitUptime = now
            return state.onFrameJPEG
        }
        guard let onFrameJPEG = shouldEmit,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
              let cgImage = makeCGImage(from: pixelBuffer),
              let jpeg = ScreenCaptureService.encodeJPEG(cgImage, quality: jpegQuality) else {
            return
        }
        stateLock.withLock { $0.latestJPEG = jpeg }
        onFrameJPEG(jpeg)
    }
}
