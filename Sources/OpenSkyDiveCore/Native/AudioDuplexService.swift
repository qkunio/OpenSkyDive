import Accelerate
import AVFoundation
import Foundation
import Synchronization

public enum AudioDuplexError: Error, Sendable, LocalizedError {
    case invalidInputFormat(String)
    case converterCreationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidInputFormat(let desc):
            return L10n.t("麦克风输入格式无效：\(desc)", "Audio input hardware reported an invalid format: \(desc)")
        case .converterCreationFailed(let desc):
            return L10n.t("无法创建 16kHz PCM 音频转换器：\(desc)", "Could not configure 16kHz PCM audio converter: \(desc)")
        }
    }
}

/// Full-duplex low-latency macOS AVAudioEngine service:
/// - Input: hardware mic (dynamically resampled from any rate, e.g. AirPods 24kHz or Built-In 48kHz) -> 16kHz Int16 mono PCM
/// - Output: 24kHz Int16 mono PCM streamed via AVAudioPlayerNode with instant flush on barge-in interruption
/// - Acoustic Echo Cancellation via Apple VoiceProcessingIO (wired on the same graph before enabling VPIO)
public final class AudioDuplexService: AudioDuplexProviding, @unchecked Sendable {
    private struct State: @unchecked Sendable {
        var isRunning = false
        var isMuted = false
        var playbackGeneration: UInt64 = 0
        var activeScheduledBuffers = 0
        var onInputPCM16k: (@Sendable (Data) -> Void)?
        var onInputLevel: (@Sendable (Float) -> Void)?
        var onOutputLevel: (@Sendable (Float) -> Void)?
        var configObserver: NSObjectProtocol?
        var restartWorkItem: DispatchWorkItem?
    }

    private final class ConverterBox: @unchecked Sendable {
        let converter: AVAudioConverter
        init(_ converter: AVAudioConverter) {
            self.converter = converter
        }
    }

    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private let audioQueue = DispatchQueue(label: "dev.openskydive.audiograph", qos: .userInitiated)
    private let playbackFormat: AVAudioFormat
    private let captureTargetFormat: AVAudioFormat
    private let stateLock = Mutex<State>(State())
    private let enableVoiceProcessing: Bool

    public init(enableVoiceProcessing: Bool = true) {
        self.enableVoiceProcessing = enableVoiceProcessing
        // Float32 non-interleaved standard format guarantees compatibility across all macOS AudioUnits/mixers
        self.playbackFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: OpenSkyDiveConstants.outputAudioSampleRate,
            channels: 1,
            interleaved: false
        )!
        self.captureTargetFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: OpenSkyDiveConstants.inputAudioSampleRate,
            channels: 1,
            interleaved: true
        )!
    }

    deinit {
        let observer = stateLock.withLock { state -> NSObjectProtocol? in
            let obs = state.configObserver
            state.configObserver = nil
            state.restartWorkItem?.cancel()
            state.restartWorkItem = nil
            return obs
        }
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    public func start(
        onInputPCM16k: @escaping @Sendable (Data) -> Void,
        onInputLevel: @escaping @Sendable (Float) -> Void,
        onOutputLevel: @escaping @Sendable (Float) -> Void
    ) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            audioQueue.async {
                do {
                    self.tearDownGraphLocked()
                    self.stateLock.withLock { state in
                        state.onInputPCM16k = onInputPCM16k
                        state.onInputLevel = onInputLevel
                        state.onOutputLevel = onOutputLevel
                    }
                    try self.configureAndStartGraph()
                    self.installConfigurationChangeObserver()
                    self.stateLock.withLock { $0.isRunning = true }
                    cont.resume()
                } catch {
                    self.tearDownGraphLocked()
                    cont.resume(throwing: error)
                }
            }
        }
    }

    public func stop() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            audioQueue.async {
                self.removeConfigurationChangeObserver()
                self.tearDownGraphLocked()
                let (onIn, onOut) = self.stateLock.withLock { state -> ((@Sendable (Float) -> Void)?, (@Sendable (Float) -> Void)?) in
                    let callbacks = (state.onInputLevel, state.onOutputLevel)
                    state.isRunning = false
                    state.playbackGeneration &+= 1
                    state.activeScheduledBuffers = 0
                    state.onInputPCM16k = nil
                    state.onInputLevel = nil
                    state.onOutputLevel = nil
                    return callbacks
                }
                onIn?(0)
                onOut?(0)
                cont.resume()
            }
        }
    }

    public func setInputMuted(_ muted: Bool) async {
        let onInputLevel = stateLock.withLock { state -> (@Sendable (Float) -> Void)? in
            state.isMuted = muted
            return muted ? state.onInputLevel : nil
        }
        onInputLevel?(0)
    }

    public func enqueueOutputPCM24k(_ pcmData: Data) async {
        let sampleCount = pcmData.count / MemoryLayout<Int16>.size
        guard sampleCount > 0 else { return }

        audioQueue.async { [weak self] in
            guard let self else { return }
            guard let buffer = AVAudioPCMBuffer(
                pcmFormat: self.playbackFormat,
                frameCapacity: AVAudioFrameCount(sampleCount)
            ) else { return }
            buffer.frameLength = AVAudioFrameCount(sampleCount)

            guard let floatPtr = buffer.floatChannelData?[0] else { return }

            var rms: Float = 0
            pcmData.withUnsafeBytes { rawBuf in
                guard let int16Ptr = rawBuf.bindMemory(to: Int16.self).baseAddress else { return }
                vDSP_vflt16(int16Ptr, 1, floatPtr, 1, vDSP_Length(sampleCount))
                var scale: Float = 1.0 / 32768.0
                vDSP_vsmul(floatPtr, 1, &scale, floatPtr, 1, vDSP_Length(sampleCount))
                vDSP_rmsqv(floatPtr, 1, &rms, vDSP_Length(sampleCount))
            }

            let normalizedOutputLevel = min(1.0, rms * 3.8)
            let (isRunning, generation, onOutLevel) = self.stateLock.withLock { state -> (Bool, UInt64, (@Sendable (Float) -> Void)?) in
                guard state.isRunning else { return (false, state.playbackGeneration, nil) }
                state.activeScheduledBuffers += 1
                return (true, state.playbackGeneration, state.onOutputLevel)
            }
            guard isRunning else { return }
            onOutLevel?(normalizedOutputLevel)

            if !self.playerNode.isPlaying && self.engine.isRunning {
                self.playerNode.play()
            }

            self.playerNode.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                guard let self else { return }
                let shouldZeroLevel: (@Sendable (Float) -> Void)? = self.stateLock.withLock { state in
                    guard state.playbackGeneration == generation else { return nil }
                    state.activeScheduledBuffers = max(0, state.activeScheduledBuffers - 1)
                    return state.activeScheduledBuffers == 0 ? state.onOutputLevel : nil
                }
                shouldZeroLevel?(0)
            }
        }
    }

    public func flushPlayback() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            audioQueue.async {
                let onOut = self.stateLock.withLock { state -> (@Sendable (Float) -> Void)? in
                    state.playbackGeneration &+= 1
                    state.activeScheduledBuffers = 0
                    return state.onOutputLevel
                }
                self.playerNode.stop()
                self.playerNode.reset()
                if self.engine.isRunning {
                    self.playerNode.play()
                }
                onOut?(0)
                cont.resume()
            }
        }
    }

    // MARK: - Audio Graph Configuration (audioQueue only)

    private func configureAndStartGraph() throws {
        let inputNode = engine.inputNode
        let outputNode = engine.outputNode
        let mainMixer = engine.mainMixerNode

        // Attach & connect playback graph BEFORE enabling VoiceProcessingIO so AEC
        // receives our exact speaker reference signal.
        if !engine.attachedNodes.contains(playerNode) {
            engine.attach(playerNode)
        }
        engine.connect(playerNode, to: mainMixer, format: playbackFormat)
        engine.connect(mainMixer, to: outputNode, format: nil)

        if enableVoiceProcessing {
            do {
                try inputNode.setVoiceProcessingEnabled(true)
                inputNode.voiceProcessingOtherAudioDuckingConfiguration =
                    AVAudioVoiceProcessingOtherAudioDuckingConfiguration(
                        enableAdvancedDucking: false,
                        duckingLevel: .min
                    )
            } catch {
                // Graceful fallback if split Bluetooth/virtual aggregate devices reject VPIO
                try? inputNode.setVoiceProcessingEnabled(false)
            }
        }

        // CRITICAL: query input format AFTER VPIO toggle; sampleRate == 0 crashes installTap!
        let hwInputFormat = inputNode.outputFormat(forBus: 0)
        guard hwInputFormat.sampleRate > 0, hwInputFormat.channelCount > 0 else {
            throw AudioDuplexError.invalidInputFormat("\(hwInputFormat)")
        }

        guard let converter = AVAudioConverter(from: hwInputFormat, to: captureTargetFormat) else {
            throw AudioDuplexError.converterCreationFailed("\(hwInputFormat) -> \(captureTargetFormat)")
        }
        converter.primeMethod = .none

        let converterBox = ConverterBox(converter)
        let targetFormat = captureTargetFormat
        let sampleRateRatio = targetFormat.sampleRate / hwInputFormat.sampleRate

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: hwInputFormat) { [weak self] buffer, _ in
            guard let self else { return }
            let (isMuted, onPCM, onLevel) = self.stateLock.withLock {
                ($0.isMuted, $0.onInputPCM16k, $0.onInputLevel)
            }
            if isMuted { return }

            let outCapacity = AVAudioFrameCount((Double(buffer.frameLength) * sampleRateRatio).rounded(.up)) + 64
            guard let outBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCapacity) else {
                return
            }

            var consumed = false
            var convertError: NSError?
            let status = converterBox.converter.convert(to: outBuffer, error: &convertError) { _, outStatus in
                if consumed {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                consumed = true
                outStatus.pointee = .haveData
                return buffer
            }

            guard status != .error, convertError == nil, outBuffer.frameLength > 0,
                  let int16Ptr = outBuffer.int16ChannelData?[0] else {
                return
            }

            let sampleCount = Int(outBuffer.frameLength)
            if let onLevel {
                var sumSq: Float = 0
                for idx in 0..<sampleCount {
                    let s = Float(int16Ptr[idx]) / 32768.0
                    sumSq += s * s
                }
                let rms = sqrt(sumSq / Float(max(1, sampleCount)))
                onLevel(min(1.0, rms * 4.0))
            }

            let pcmBytes = Data(bytes: int16Ptr, count: sampleCount * MemoryLayout<Int16>.size)
            onPCM?(pcmBytes)
        }

        engine.prepare()
        try engine.start()
        playerNode.play()
    }

    private func tearDownGraphLocked() {
        playerNode.stop()
        engine.inputNode.removeTap(onBus: 0)
        if engine.isRunning {
            engine.stop()
        }
        engine.reset()
    }

    private func installConfigurationChangeObserver() {
        removeConfigurationChangeObserver()
        let observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: nil
        ) { [weak self] _ in
            self?.scheduleGraphRestartAfterRouteChange()
        }
        stateLock.withLock { $0.configObserver = observer }
    }

    private func removeConfigurationChangeObserver() {
        let observer = stateLock.withLock { state -> NSObjectProtocol? in
            let obs = state.configObserver
            state.configObserver = nil
            state.restartWorkItem?.cancel()
            state.restartWorkItem = nil
            return obs
        }
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// Rebuilds input tap and converter cleanly when macOS switches audio routes
    /// (e.g., AirPods switching between 48kHz A2DP and 24kHz/16kHz HFP).
    private func scheduleGraphRestartAfterRouteChange() {
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let stillRunning = self.stateLock.withLock { $0.isRunning }
            guard stillRunning else { return }
            self.tearDownGraphLocked()
            try? self.configureAndStartGraph()
        }
        stateLock.withLock { state in
            state.restartWorkItem?.cancel()
            state.restartWorkItem = work
        }
        audioQueue.asyncAfter(deadline: .now() + 0.25, execute: work)
    }
}
