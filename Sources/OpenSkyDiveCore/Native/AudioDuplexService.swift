import Accelerate
import AudioToolbox
import AVFoundation
import CoreAudio
import Foundation
import Synchronization

public enum AudioDuplexError: Error, Sendable, LocalizedError {
    case invalidInputFormat(String)
    case invalidOutputFormat(String)
    case converterCreationFailed(String)
    case playbackStartFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidInputFormat(let desc):
            return L10n.t("麦克风输入格式无效：\(desc)", "Audio input hardware reported an invalid format: \(desc)")
        case .invalidOutputFormat(let desc):
            return L10n.t("音频输出格式无效：\(desc)", "Audio output hardware reported an invalid format: \(desc)")
        case .converterCreationFailed(let desc):
            return L10n.t("无法创建 16kHz PCM 音频转换器：\(desc)", "Could not configure 16kHz PCM audio converter: \(desc)")
        case .playbackStartFailed(let desc):
            return L10n.t("无法启动音频播放引擎：\(desc)", "Could not start audio playback engine: \(desc)")
        }
    }
}

// MARK: - Pure, Deterministic Full-Duplex DSP Helpers (Unit-Tested)

/// Accumulates arbitrary resampled 16kHz Int16 mono PCM slices into fixed-duration FIFO chunks
/// (default 50ms = 800 samples = 1,600 bytes) to avoid 21ms WebSocket micro-frame spam.
public struct PCMChunkAccumulator: Sendable, Equatable {
    public let chunkBytes: Int
    private var buffer = Data()

    public init(chunkBytes: Int = OpenSkyDiveConstants.inputAudioChunkBytes) {
        // Ensure even byte alignment for 16-bit Int16 PCM samples
        self.chunkBytes = max(2, chunkBytes & ~1)
    }

    public var bufferedByteCount: Int { buffer.count }

    public mutating func append(_ pcmData: Data) -> [Data] {
        guard !pcmData.isEmpty else { return [] }
        buffer.append(pcmData)

        var emitted: [Data] = []
        while buffer.count >= chunkBytes {
            let chunk = Data(buffer.prefix(chunkBytes))
            buffer.removeFirst(chunkBytes)
            emitted.append(chunk)
        }
        return emitted
    }

    public mutating func flushRemainder() -> Data? {
        guard buffer.count >= 2 else {
            buffer.removeAll(keepingCapacity: true)
            return nil
        }
        let evenCount = buffer.count & ~1
        let remainder = Data(buffer.prefix(evenCount))
        buffer.removeAll(keepingCapacity: true)
        return remainder
    }

    public mutating func reset() {
        buffer.removeAll(keepingCapacity: true)
    }
}

/// Small pre-roll jitter buffer (default 50ms = 1,200 samples = 2,400 bytes @ 24kHz Int16 mono)
/// so bursty/fragmented WebSocket PCM chunks start playing smoothly without boundary clicks.
public struct PlaybackJitterBuffer: Sendable, Equatable {
    public let preRollBytes: Int
    private var staged = Data()
    public private(set) var isPrimed: Bool = false

    public init(preRollBytes: Int = OpenSkyDiveConstants.playbackPreRollSamples * MemoryLayout<Int16>.size) {
        self.preRollBytes = max(2, preRollBytes & ~1)
    }

    public mutating func enqueue(_ pcmData: Data) -> Data? {
        guard !pcmData.isEmpty else { return nil }
        if isPrimed {
            return pcmData
        }
        staged.append(pcmData)
        guard staged.count >= preRollBytes else {
            return nil
        }
        isPrimed = true
        let out = staged
        staged.removeAll(keepingCapacity: true)
        return out
    }

    public mutating func drainRemaining() -> Data? {
        guard !staged.isEmpty else { return nil }
        isPrimed = true
        let out = staged
        staged.removeAll(keepingCapacity: true)
        return out
    }

    public mutating func reset() {
        staged.removeAll(keepingCapacity: true)
        isPrimed = false
    }
}

/// Lightweight local barge-in detector used ONLY when hardware AEC (`VoiceProcessingIO`) is active.
/// Detects sustained user speech onset while the model is speaking so local speaker playback flushes in <50ms.
public struct LocalBargeInDetector: Sendable, Equatable {
    public let sustainedThreshold: Float
    public let burstThreshold: Float
    public let requiredConsecutiveFrames: Int
    public let cooldownSeconds: TimeInterval

    private var consecutiveAbove: Int = 0
    private var lastTriggerUptime: TimeInterval = -100

    public init(
        sustainedThreshold: Float = 0.13,
        burstThreshold: Float = 0.28,
        requiredConsecutiveFrames: Int = 2,
        cooldownSeconds: TimeInterval = 0.65
    ) {
        self.sustainedThreshold = sustainedThreshold
        self.burstThreshold = burstThreshold
        self.requiredConsecutiveFrames = max(1, requiredConsecutiveFrames)
        self.cooldownSeconds = cooldownSeconds
    }

    public mutating func process(
        normalizedMicLevel: Float,
        isAECActive: Bool,
        isModelSpeaking: Bool,
        isMuted: Bool,
        uptime: TimeInterval
    ) -> Bool {
        guard isAECActive, isModelSpeaking, !isMuted else {
            consecutiveAbove = 0
            return false
        }
        guard (uptime - lastTriggerUptime) >= cooldownSeconds else {
            return false
        }

        if normalizedMicLevel >= burstThreshold {
            consecutiveAbove = 0
            lastTriggerUptime = uptime
            return true
        }
        if normalizedMicLevel >= sustainedThreshold {
            consecutiveAbove += 1
            if consecutiveAbove >= requiredConsecutiveFrames {
                consecutiveAbove = 0
                lastTriggerUptime = uptime
                return true
            }
        } else {
            consecutiveAbove = 0
        }
        return false
    }

    public mutating func reset() {
        consecutiveAbove = 0
    }
}

/// Full-duplex low-latency macOS `AVAudioEngine` service:
/// - **Decoupled Output-Only Fallback**: Speaker playback (24kHz PCM) ALWAYS initializes even when
///   Microphone permission is denied/skipped or mic capture fails—never leaving Gemini silent.
/// - **Proper macOS VoiceProcessingIO (AEC)**: Enables VPIO on the I/O unit cleanly, aligns post-VPIO
///   formats, downmixes arbitrary multi-channel mics (2ch/4ch/9ch) explicitly to mono Float32 before
///   resampling to 16kHz Int16 PCM, and converts 24kHz server PCM cleanly to the hardware mixer rate.
/// - **Conservative No-AEC Echo Gating**: If VPIO cannot be enabled (split Bluetooth/virtual routes),
///   exposes `isAECActive == false`, surfaces a clear non-fatal warning, and gates low-level speaker
///   bleed while `isModelSpeaking` to prevent infinite self-interruption loops.
/// - **FIFO 50ms Chunk Framing & Playout-Accurate Metering**: Accumulates 1,600-byte (50ms) 16kHz chunks,
///   uses a 50ms playback pre-roll jitter buffer, meters playout RMS from `mainMixerNode` (throttled ~18Hz),
///   and triggers sub-50ms local barge-in flush when AEC is active.
public final class AudioDuplexService: AudioDuplexProviding, @unchecked Sendable {
    private struct State: @unchecked Sendable {
        var isRunning = false
        var isCaptureActive = false
        var hasInputTapInstalled = false
        var isPlaybackActive = false
        var isAECActive = false
        var isOutputOnly = false
        var isMuted = false
        var isModelSpeaking = false
        var preferredInputUID: String?
        var activeInputDeviceName: String?

        var playbackGeneration: UInt64 = 0
        var activeScheduledBuffers = 0
        var lastInputLevelEmitUptime: TimeInterval = 0
        var lastOutputLevelEmitUptime: TimeInterval = 0

        var accumulator = PCMChunkAccumulator()
        var jitterBuffer = PlaybackJitterBuffer()
        var bargeInDetector = LocalBargeInDetector()

        var onInputPCM16k: (@Sendable (Data) -> Void)?
        var onInputLevel: (@Sendable (Float) -> Void)?
        var onOutputLevel: (@Sendable (Float) -> Void)?
        var onPlaybackStateChanged: (@Sendable (Bool) -> Void)?
        var onLocalBargeIn: (@Sendable () -> Void)?
        var onRuntimeStatusChanged: (@Sendable (AudioDuplexStartStatus) -> Void)?

        var configObserver: NSObjectProtocol?
        var restartWorkItem: DispatchWorkItem?
        var preRollDrainWorkItem: DispatchWorkItem?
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
    private let source24kFloatFormat: AVAudioFormat
    private let captureTargetFormat: AVAudioFormat
    private let stateLock = Mutex<State>(State())
    private let enableVoiceProcessing: Bool

    // audioQueue-confined playback conversion state
    private var playbackNodeFormat: AVAudioFormat
    private var outputConverter: AVAudioConverter?

    private static let levelThrottleInterval: TimeInterval = 1.0 / 18.0
    private static let noAECEchoGateThreshold: Float = 0.16

    public init(enableVoiceProcessing: Bool = true) {
        self.enableVoiceProcessing = enableVoiceProcessing
        self.source24kFloatFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: OpenSkyDiveConstants.outputAudioSampleRate,
            channels: 1,
            interleaved: false
        )!
        self.playbackNodeFormat = self.source24kFloatFormat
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
            state.preRollDrainWorkItem?.cancel()
            state.preRollDrainWorkItem = nil
            return obs
        }
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - AudioDuplexProviding

    public func start(
        onInputPCM16k: @escaping @Sendable (Data) -> Void,
        onInputLevel: @escaping @Sendable (Float) -> Void,
        onOutputLevel: @escaping @Sendable (Float) -> Void
    ) async throws {
        _ = try await startDuplex(
            preferredInputUID: stateLock.withLock { $0.preferredInputUID },
            onInputPCM16k: onInputPCM16k,
            onInputLevel: onInputLevel,
            onOutputLevel: onOutputLevel,
            onPlaybackStateChanged: { _ in },
            onLocalBargeIn: {},
            onRuntimeStatusChanged: { _ in }
        )
    }

    public func startDuplex(
        preferredInputUID: String?,
        onInputPCM16k: @escaping @Sendable (Data) -> Void,
        onInputLevel: @escaping @Sendable (Float) -> Void,
        onOutputLevel: @escaping @Sendable (Float) -> Void,
        onPlaybackStateChanged: @escaping @Sendable (Bool) -> Void,
        onLocalBargeIn: @escaping @Sendable () -> Void,
        onRuntimeStatusChanged: @escaping @Sendable (AudioDuplexStartStatus) -> Void
    ) async throws -> AudioDuplexStartStatus {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<AudioDuplexStartStatus, Error>) in
            audioQueue.async {
                do {
                    self.tearDownGraphLocked()
                    self.stateLock.withLock { state in
                        state.preferredInputUID = preferredInputUID
                        state.onInputPCM16k = onInputPCM16k
                        state.onInputLevel = onInputLevel
                        state.onOutputLevel = onOutputLevel
                        state.onPlaybackStateChanged = onPlaybackStateChanged
                        state.onLocalBargeIn = onLocalBargeIn
                        state.onRuntimeStatusChanged = onRuntimeStatusChanged
                        state.accumulator.reset()
                        state.jitterBuffer.reset()
                        state.bargeInDetector.reset()
                        state.playbackGeneration &+= 1
                        state.activeScheduledBuffers = 0
                        state.isModelSpeaking = false
                    }
                    let status = try self.configureAndStartBestGraphLocked()
                    self.installConfigurationChangeObserver()
                    self.stateLock.withLock { $0.isRunning = true }
                    onRuntimeStatusChanged(status)
                    cont.resume(returning: status)
                } catch {
                    self.tearDownGraphLocked()
                    self.stateLock.withLock { state in
                        state.isRunning = false
                        state.isCaptureActive = false
                        state.isPlaybackActive = false
                        state.isAECActive = false
                        state.isOutputOnly = false
                    }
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
                let (onIn, onOut, onPlay) = self.stateLock.withLock { state -> ((@Sendable (Float) -> Void)?, (@Sendable (Float) -> Void)?, (@Sendable (Bool) -> Void)?) in
                    let callbacks = (state.onInputLevel, state.onOutputLevel, state.onPlaybackStateChanged)
                    state.isRunning = false
                    state.isCaptureActive = false
                    state.isPlaybackActive = false
                    state.isAECActive = false
                    state.isOutputOnly = false
                    state.isModelSpeaking = false
                    state.playbackGeneration &+= 1
                    state.activeScheduledBuffers = 0
                    state.accumulator.reset()
                    state.jitterBuffer.reset()
                    state.bargeInDetector.reset()
                    state.preRollDrainWorkItem?.cancel()
                    state.preRollDrainWorkItem = nil
                    state.onInputPCM16k = nil
                    state.onInputLevel = nil
                    state.onOutputLevel = nil
                    state.onPlaybackStateChanged = nil
                    state.onLocalBargeIn = nil
                    state.onRuntimeStatusChanged = nil
                    return callbacks
                }
                onIn?(0)
                onOut?(0)
                onPlay?(false)
                cont.resume()
            }
        }
    }

    public func setInputMuted(_ muted: Bool) async {
        let onInputLevel = stateLock.withLock { state -> (@Sendable (Float) -> Void)? in
            state.isMuted = muted
            if muted {
                state.accumulator.reset()
                state.bargeInDetector.reset()
            }
            return muted ? state.onInputLevel : nil
        }
        audioQueue.async { [weak self] in
            guard let self else { return }
            let captureActive = self.stateLock.withLock { $0.isCaptureActive && $0.isAECActive }
            if captureActive {
                self.engine.inputNode.isVoiceProcessingInputMuted = muted
            }
        }
        onInputLevel?(0)
    }

    public func setModelSpeaking(_ speaking: Bool) async {
        stateLock.withLock { state in
            state.isModelSpeaking = speaking
            if !speaking {
                state.bargeInDetector.reset()
            }
        }
    }

    public func isAECActive() async -> Bool {
        stateLock.withLock { $0.isAECActive }
    }

    public func isOutputOnly() async -> Bool {
        stateLock.withLock { $0.isOutputOnly }
    }

    public func enqueueOutputPCM24k(_ pcmData: Data) async {
        guard pcmData.count >= MemoryLayout<Int16>.size else { return }

        audioQueue.async { [weak self] in
            guard let self else { return }
            let (isRunning, readyPCM) = self.stateLock.withLock { state -> (Bool, Data?) in
                guard state.isRunning, state.isPlaybackActive else { return (false, nil) }
                let out = state.jitterBuffer.enqueue(pcmData)
                return (true, out)
            }
            guard isRunning else { return }

            if let readyPCM {
                self.cancelPreRollDrainLocked()
                self.scheduleConvertedPCM24kLocked(readyPCM)
            } else {
                // If a very short final chunk arrives below pre-roll threshold, drain after 55ms so nothing gets stuck.
                self.schedulePreRollDrainLocked()
            }
        }
    }

    public func flushPlayback() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            audioQueue.async {
                self.flushPlaybackLocked()
                cont.resume()
            }
        }
    }

    // MARK: - CoreAudio Input Device Enumeration & Selection

    public func availableInputDevices() async -> [AudioDeviceInfo] {
        Self.enumerateCoreAudioInputDevices()
    }

    public func setPreferredInputDevice(uid: String?) async throws {
        let shouldRestart = stateLock.withLock { state -> Bool in
            guard state.preferredInputUID != uid else { return false }
            state.preferredInputUID = uid
            return state.isRunning
        }
        guard shouldRestart else { return }

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            audioQueue.async {
                do {
                    self.tearDownGraphLocked()
                    let status = try self.configureAndStartBestGraphLocked()
                    let cb = self.stateLock.withLock { $0.onRuntimeStatusChanged }
                    cb?(status)
                    cont.resume()
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    // MARK: - Playback Scheduling & Immediate Barge-In Flush (audioQueue only)

    private func flushPlaybackLocked() {
        cancelPreRollDrainLocked()
        let (onOut, onPlay) = stateLock.withLock { state -> ((@Sendable (Float) -> Void)?, (@Sendable (Bool) -> Void)?) in
            state.playbackGeneration &+= 1
            state.activeScheduledBuffers = 0
            state.isModelSpeaking = false
            state.jitterBuffer.reset()
            state.bargeInDetector.reset()
            return (state.onOutputLevel, state.onPlaybackStateChanged)
        }
        playerNode.stop()
        playerNode.reset()
        if engine.isRunning && stateLock.withLock({ $0.isPlaybackActive }) {
            playerNode.play()
        }
        onOut?(0)
        onPlay?(false)
    }

    private func schedulePreRollDrainLocked() {
        let existing = stateLock.withLock { $0.preRollDrainWorkItem }
        guard existing == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let remaining = self.stateLock.withLock { state -> Data? in
                state.preRollDrainWorkItem = nil
                guard state.isRunning, state.isPlaybackActive else { return nil }
                return state.jitterBuffer.drainRemaining()
            }
            if let remaining {
                self.scheduleConvertedPCM24kLocked(remaining)
            }
        }
        stateLock.withLock { $0.preRollDrainWorkItem = work }
        audioQueue.asyncAfter(deadline: .now() + 0.055, execute: work)
    }

    private func cancelPreRollDrainLocked() {
        let work = stateLock.withLock { state -> DispatchWorkItem? in
            let w = state.preRollDrainWorkItem
            state.preRollDrainWorkItem = nil
            return w
        }
        work?.cancel()
    }

    private func scheduleConvertedPCM24kLocked(_ pcmData: Data) {
        let sampleCount = pcmData.count / MemoryLayout<Int16>.size
        guard sampleCount > 0 else { return }

        guard let srcBuffer = AVAudioPCMBuffer(
            pcmFormat: source24kFloatFormat,
            frameCapacity: AVAudioFrameCount(sampleCount)
        ), let floatPtr = srcBuffer.floatChannelData?[0] else { return }

        srcBuffer.frameLength = AVAudioFrameCount(sampleCount)
        pcmData.withUnsafeBytes { rawBuf in
            guard let int16Ptr = rawBuf.bindMemory(to: Int16.self).baseAddress else { return }
            vDSP_vflt16(int16Ptr, 1, floatPtr, 1, vDSP_Length(sampleCount))
            var scale: Float = 1.0 / 32768.0
            vDSP_vsmul(floatPtr, 1, &scale, floatPtr, 1, vDSP_Length(sampleCount))
        }

        let bufferToSchedule: AVAudioPCMBuffer
        if let converter = outputConverter,
           abs(playbackNodeFormat.sampleRate - source24kFloatFormat.sampleRate) > 1.0 {
            let ratio = playbackNodeFormat.sampleRate / source24kFloatFormat.sampleRate
            let outCap = AVAudioFrameCount((Double(sampleCount) * ratio).rounded(.up)) + 64
            guard let converted = AVAudioPCMBuffer(pcmFormat: playbackNodeFormat, frameCapacity: outCap) else {
                return
            }
            var consumed = false
            var convErr: NSError?
            let status = converter.convert(to: converted, error: &convErr) { _, outStatus in
                if consumed {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                consumed = true
                outStatus.pointee = .haveData
                return srcBuffer
            }
            guard status != .error, convErr == nil, converted.frameLength > 0 else { return }
            bufferToSchedule = converted
        } else {
            bufferToSchedule = srcBuffer
        }

        let (isRunning, generation, becameSpeaking, onPlayChanged) = stateLock.withLock { state -> (Bool, UInt64, Bool, (@Sendable (Bool) -> Void)?) in
            guard state.isRunning, state.isPlaybackActive else {
                return (false, state.playbackGeneration, false, nil)
            }
            let wasEmpty = state.activeScheduledBuffers == 0
            state.activeScheduledBuffers += 1
            state.isModelSpeaking = true
            return (true, state.playbackGeneration, wasEmpty, state.onPlaybackStateChanged)
        }
        guard isRunning else { return }

        if becameSpeaking {
            onPlayChanged?(true)
        }

        if !playerNode.isPlaying && engine.isRunning {
            playerNode.play()
        }

        playerNode.scheduleBuffer(bufferToSchedule, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            guard let self else { return }
            let (shouldStopSpeaking, onOut, onPlay) = self.stateLock.withLock { state -> (Bool, (@Sendable (Float) -> Void)?, (@Sendable (Bool) -> Void)?) in
                guard state.playbackGeneration == generation else { return (false, nil, nil) }
                state.activeScheduledBuffers = max(0, state.activeScheduledBuffers - 1)
                if state.activeScheduledBuffers == 0 {
                    state.isModelSpeaking = false
                    state.jitterBuffer.reset()
                    return (true, state.onOutputLevel, state.onPlaybackStateChanged)
                }
                return (false, nil, nil)
            }
            if shouldStopSpeaking {
                onOut?(0)
                onPlay?(false)
            }
        }
    }

    // MARK: - Resilient Audio Graph Builder (Full-Duplex VPIO -> Non-VPIO -> Output-Only)

    private func configureAndStartBestGraphLocked() throws -> AudioDuplexStartStatus {
        let micAuth = AVCaptureDevice.authorizationStatus(for: .audio)
        guard micAuth == .authorized else {
            // Mic permission not granted/skipped: NEVER tear down speaker playback—start clean output-only engine!
            try configureAndStartOutputOnlyLocked()
            let warning = L10n.t(
                "未开启麦克风权限，当前处于仅播放与打字模式（可正常听见语音回复）。",
                "Microphone not authorized — running in output-only & typing mode (spoken replies active)."
            )
            return AudioDuplexStartStatus(
                isCaptureActive: false,
                isPlaybackActive: true,
                isAECActive: false,
                isOutputOnly: true,
                activeInputDeviceName: nil,
                warningMessage: warning,
                recoveryAction: .openMicSettings
            )
        }

        let preferredUID = stateLock.withLock { $0.preferredInputUID }
        let deviceName = Self.resolveInputDeviceName(preferredUID: preferredUID)

        // 1. Preferred path: Full-duplex with Apple VoiceProcessingIO hardware AEC
        if enableVoiceProcessing {
            do {
                try configureAndStartDuplexLocked(useVoiceProcessing: true, preferredInputUID: preferredUID)
                stateLock.withLock { state in
                    state.isCaptureActive = true
                    state.isPlaybackActive = true
                    state.isAECActive = true
                    state.isOutputOnly = false
                    state.activeInputDeviceName = deviceName
                }
                return AudioDuplexStartStatus(
                    isCaptureActive: true,
                    isPlaybackActive: true,
                    isAECActive: true,
                    isOutputOnly: false,
                    activeInputDeviceName: deviceName,
                    warningMessage: nil,
                    recoveryAction: nil
                )
            } catch {
                tearDownGraphLocked()
            }
        }

        // 2. Fallback path: Full-duplex without VPIO + conservative echo-gating while speaking (explicitly warned!)
        do {
            try configureAndStartDuplexLocked(useVoiceProcessing: false, preferredInputUID: preferredUID)
            stateLock.withLock { state in
                state.isCaptureActive = true
                state.isPlaybackActive = true
                state.isAECActive = false
                state.isOutputOnly = false
                state.activeInputDeviceName = deviceName
            }
            let warning = enableVoiceProcessing
                ? L10n.t(
                    "当前音频设备不支持系统回声消除，已启用保守防回声门限（建议佩戴耳机）。",
                    "Hardware echo cancellation unavailable on this audio route — echo gating active (headphones recommended)."
                )
                : nil
            return AudioDuplexStartStatus(
                isCaptureActive: true,
                isPlaybackActive: true,
                isAECActive: false,
                isOutputOnly: false,
                activeInputDeviceName: deviceName,
                warningMessage: warning,
                recoveryAction: nil
            )
        } catch let captureErr {
            tearDownGraphLocked()
            // 3. Final safety net: Output-only playback so Gemini voice replies STILL work!
            try configureAndStartOutputOnlyLocked()
            let warning = L10n.t(
                "麦克风初始化失败，已降级为仅播放与打字模式：\(captureErr.localizedDescription)",
                "Microphone unavailable — running in output-only & typing mode: \(captureErr.localizedDescription)"
            )
            return AudioDuplexStartStatus(
                isCaptureActive: false,
                isPlaybackActive: true,
                isAECActive: false,
                isOutputOnly: true,
                activeInputDeviceName: nil,
                warningMessage: warning,
                recoveryAction: .openMicSettings
            )
        }
    }

    private func configureAndStartOutputOnlyLocked() throws {
        let outputNode = engine.outputNode
        let mainMixer = engine.mainMixerNode

        try? outputNode.setVoiceProcessingEnabled(false)

        if !engine.attachedNodes.contains(playerNode) {
            engine.attach(playerNode)
        }

        let hwOutRate = outputNode.outputFormat(forBus: 0).sampleRate
        let resolvedRate = hwOutRate > 0 ? hwOutRate : OpenSkyDiveConstants.outputAudioSampleRate
        try connectPlaybackChainLocked(sampleRate: resolvedRate, mainMixer: mainMixer, outputNode: outputNode)
        installOutputPlayoutMeterTapLocked(on: mainMixer)

        engine.prepare()
        do {
            try engine.start()
        } catch {
            throw AudioDuplexError.playbackStartFailed(error.localizedDescription)
        }
        playerNode.play()

        stateLock.withLock { state in
            state.isCaptureActive = false
            state.isPlaybackActive = true
            state.isAECActive = false
            state.isOutputOnly = true
            state.activeInputDeviceName = nil
        }
    }

    private func configureAndStartDuplexLocked(
        useVoiceProcessing: Bool,
        preferredInputUID: String?
    ) throws {
        let inputNode = engine.inputNode
        let outputNode = engine.outputNode
        let mainMixer = engine.mainMixerNode

        // Apply user-preferred CoreAudio input device BEFORE enabling VPIO / starting graph
        if let uid = preferredInputUID, !uid.isEmpty,
           let deviceID = Self.coreAudioDeviceID(forUID: uid),
           let audioUnit = inputNode.audioUnit {
            var devID = deviceID
            _ = AudioUnitSetProperty(
                audioUnit,
                kAudioOutputUnitProperty_CurrentDevice,
                kAudioUnitScope_Global,
                0,
                &devID,
                UInt32(MemoryLayout<AudioDeviceID>.size)
            )
        }

        // Toggle VPIO cleanly BEFORE connecting mixer/output and BEFORE querying bus formats!
        if useVoiceProcessing {
            try inputNode.setVoiceProcessingEnabled(true)
            // Enabling VPIO on outputNode as well guarantees AEC receives the exact render reference on macOS.
            try? outputNode.setVoiceProcessingEnabled(true)
            inputNode.voiceProcessingOtherAudioDuckingConfiguration =
                AVAudioVoiceProcessingOtherAudioDuckingConfiguration(
                    enableAdvancedDucking: false,
                    duckingLevel: .min
                )
        } else {
            try? inputNode.setVoiceProcessingEnabled(false)
            try? outputNode.setVoiceProcessingEnabled(false)
        }

        // Query post-VPIO formats so mixer/player/tap formats match the active AudioUnit exactly.
        let hwInputFormat = inputNode.outputFormat(forBus: 0)
        guard hwInputFormat.sampleRate > 0, hwInputFormat.channelCount > 0 else {
            throw AudioDuplexError.invalidInputFormat("\(hwInputFormat)")
        }

        let hwOutFormat = outputNode.inputFormat(forBus: 0)
        let playbackRate = hwOutFormat.sampleRate > 0
            ? hwOutFormat.sampleRate
            : (hwInputFormat.sampleRate > 0 ? hwInputFormat.sampleRate : 48_000)

        if !engine.attachedNodes.contains(playerNode) {
            engine.attach(playerNode)
        }
        try connectPlaybackChainLocked(sampleRate: playbackRate, mainMixer: mainMixer, outputNode: outputNode)
        installOutputPlayoutMeterTapLocked(on: mainMixer)

        // Explicit mono Float32 intermediate format handles ANY hardware channel count (1ch, 2ch, 4ch, 9ch VPIO) cleanly!
        guard let monoFloatFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: hwInputFormat.sampleRate,
            channels: 1,
            interleaved: false
        ) else {
            throw AudioDuplexError.invalidInputFormat("Cannot construct mono Float32 format @ \(hwInputFormat.sampleRate)Hz")
        }

        guard let converter = AVAudioConverter(from: monoFloatFormat, to: captureTargetFormat) else {
            throw AudioDuplexError.converterCreationFailed("\(monoFloatFormat) -> \(captureTargetFormat)")
        }
        converter.primeMethod = .none

        let converterBox = ConverterBox(converter)
        let targetFormat = captureTargetFormat
        let sampleRateRatio = targetFormat.sampleRate / monoFloatFormat.sampleRate
        // Target ~40ms hardware tap frames (coalesced into exact 50ms = 1,600-byte 16kHz FIFO chunks)
        let tapBufferFrames = AVAudioFrameCount(max(512, min(4096, Int((hwInputFormat.sampleRate * 0.04).rounded()))))

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: tapBufferFrames, format: hwInputFormat) { [weak self] buffer, _ in
            guard let self else { return }
            self.processCapturedAudioBuffer(
                buffer,
                monoFormat: monoFloatFormat,
                converterBox: converterBox,
                targetFormat: targetFormat,
                sampleRateRatio: sampleRateRatio
            )
        }
        stateLock.withLock { $0.hasInputTapInstalled = true }

        engine.prepare()
        try engine.start()

        let initiallyMuted = stateLock.withLock { $0.isMuted }
        if useVoiceProcessing {
            inputNode.isVoiceProcessingInputMuted = initiallyMuted
        }
        playerNode.play()
    }

    private func connectPlaybackChainLocked(
        sampleRate: Double,
        mainMixer: AVAudioMixerNode,
        outputNode: AVAudioOutputNode
    ) throws {
        guard let nodeFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: 1,
            interleaved: false
        ) else {
            throw AudioDuplexError.invalidOutputFormat("rate=\(sampleRate)")
        }
        self.playbackNodeFormat = nodeFormat
        if abs(sampleRate - source24kFloatFormat.sampleRate) > 1.0 {
            guard let outConv = AVAudioConverter(from: source24kFloatFormat, to: nodeFormat) else {
                throw AudioDuplexError.converterCreationFailed("\(source24kFloatFormat) -> \(nodeFormat)")
            }
            outConv.primeMethod = .none
            self.outputConverter = outConv
        } else {
            self.outputConverter = nil
        }

        engine.disconnectNodeOutput(playerNode)
        engine.connect(playerNode, to: mainMixer, format: nodeFormat)
        engine.connect(mainMixer, to: outputNode, format: nil)
    }

    /// Meters REAL playout RMS from `mainMixerNode` (throttled ~18 Hz) so orb & waveform animations
    /// stay locked to what the user is actually hearing out of the speakers—not download bursts.
    private func installOutputPlayoutMeterTapLocked(on mainMixer: AVAudioMixerNode) {
        mainMixer.removeTap(onBus: 0)
        let tapFormat = mainMixer.outputFormat(forBus: 0)
        guard tapFormat.sampleRate > 0, tapFormat.channelCount > 0 else { return }
        let frames = AVAudioFrameCount(max(512, Int((tapFormat.sampleRate * 0.05).rounded())))
        mainMixer.installTap(onBus: 0, bufferSize: frames, format: tapFormat) { [weak self] buffer, _ in
            guard let self else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let (isPlaying, shouldEmit, onOutLevel) = self.stateLock.withLock { state -> (Bool, Bool, (@Sendable (Float) -> Void)?) in
                guard state.activeScheduledBuffers > 0 else { return (false, false, nil) }
                guard (now - state.lastOutputLevelEmitUptime) >= Self.levelThrottleInterval else {
                    return (true, false, nil)
                }
                state.lastOutputLevelEmitUptime = now
                return (true, true, state.onOutputLevel)
            }
            guard isPlaying, shouldEmit, let onOutLevel,
                  buffer.frameLength > 0,
                  let ch0 = buffer.floatChannelData?[0] else { return }

            var rms: Float = 0
            vDSP_rmsqv(ch0, 1, &rms, vDSP_Length(buffer.frameLength))
            onOutLevel(min(1.0, rms * 4.2))
        }
    }

    private func processCapturedAudioBuffer(
        _ buffer: AVAudioPCMBuffer,
        monoFormat: AVAudioFormat,
        converterBox: ConverterBox,
        targetFormat: AVAudioFormat,
        sampleRateRatio: Double
    ) {
        let frameCount = Int(buffer.frameLength)
        guard frameCount > 0 else { return }

        let now = ProcessInfo.processInfo.systemUptime
        let snapshot = stateLock.withLock { state in
            (
                muted: state.isMuted,
                isAEC: state.isAECActive,
                isSpeaking: state.isModelSpeaking,
                onPCM: state.onInputPCM16k,
                onLevel: state.onInputLevel,
                onBargeIn: state.onLocalBargeIn
            )
        }
        if snapshot.muted { return }

        // 1. Explicitly downmix any channel layout (1ch, 2ch, 4ch, 9ch VPIO) to mono Float32
        guard let monoBuffer = AVAudioPCMBuffer(pcmFormat: monoFormat, frameCapacity: buffer.frameLength),
              let dst = monoBuffer.floatChannelData?[0] else { return }
        monoBuffer.frameLength = buffer.frameLength

        let channels = Int(buffer.format.channelCount)
        if buffer.format.commonFormat == .pcmFormatFloat32, let channelData = buffer.floatChannelData {
            if channels == 1 || buffer.format.isInterleaved == false {
                if channels == 1 {
                    memcpy(dst, channelData[0], frameCount * MemoryLayout<Float>.size)
                } else {
                    // Average active channels safely via vDSP
                    memcpy(dst, channelData[0], frameCount * MemoryLayout<Float>.size)
                    for ch in 1..<channels {
                        vDSP_vadd(dst, 1, channelData[ch], 1, dst, 1, vDSP_Length(frameCount))
                    }
                    var invCh = 1.0 / Float(channels)
                    vDSP_vsmul(dst, 1, &invCh, dst, 1, vDSP_Length(frameCount))
                }
            } else {
                // Interleaved Float32 fallback
                let src = channelData[0]
                let invCh = 1.0 / Float(max(1, channels))
                for i in 0..<frameCount {
                    var sum: Float = 0
                    let base = i * channels
                    for ch in 0..<channels {
                        sum += src[base + ch]
                    }
                    dst[i] = sum * invCh
                }
            }
        } else if buffer.format.commonFormat == .pcmFormatInt16, let int16Channels = buffer.int16ChannelData {
            var scale: Float = 1.0 / 32768.0
            vDSP_vflt16(int16Channels[0], 1, dst, 1, vDSP_Length(frameCount))
            vDSP_vsmul(dst, 1, &scale, dst, 1, vDSP_Length(frameCount))
        } else {
            return
        }

        // 2. Compute input RMS via vDSP
        var rms: Float = 0
        vDSP_rmsqv(dst, 1, &rms, vDSP_Length(frameCount))
        let normalizedLevel = min(1.0, rms * 4.5)

        // 3. Conservative echo gating when VPIO/AEC is unavailable & Gemini is speaking
        if !snapshot.isAEC && snapshot.isSpeaking && normalizedLevel < Self.noAECEchoGateThreshold {
            // Suppress low-level speaker bleed so Gemini doesn't self-interrupt on its own voice!
            vDSP_vclr(dst, 1, vDSP_Length(frameCount))
        }

        // 4. Local fast barge-in (<50ms) when AEC is active and user speaks over Gemini
        let triggeredBargeIn = stateLock.withLock { state -> Bool in
            state.bargeInDetector.process(
                normalizedMicLevel: normalizedLevel,
                isAECActive: state.isAECActive,
                isModelSpeaking: state.isModelSpeaking,
                isMuted: state.isMuted,
                uptime: now
            )
        }
        if triggeredBargeIn {
            audioQueue.async { [weak self] in
                self?.flushPlaybackLocked()
            }
            snapshot.onBargeIn?()
        }

        // 5. Throttled (~18Hz) UI input level metering
        let shouldEmitLevel = stateLock.withLock { state -> Bool in
            guard (now - state.lastInputLevelEmitUptime) >= Self.levelThrottleInterval else { return false }
            state.lastInputLevelEmitUptime = now
            return true
        }
        if shouldEmitLevel {
            let reported = (!snapshot.isAEC && snapshot.isSpeaking && normalizedLevel < Self.noAECEchoGateThreshold) ? 0 : normalizedLevel
            snapshot.onLevel?(reported)
        }

        // 6. Resample mono Float32 -> 16kHz Int16 mono PCM
        let outCapacity = AVAudioFrameCount((Double(frameCount) * sampleRateRatio).rounded(.up)) + 64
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
            return monoBuffer
        }

        guard status != .error, convertError == nil, outBuffer.frameLength > 0,
              let int16Ptr = outBuffer.int16ChannelData?[0] else {
            return
        }

        let rawPCM = Data(bytes: int16Ptr, count: Int(outBuffer.frameLength) * MemoryLayout<Int16>.size)

        // 7. Coalesce into fixed 50ms (1,600-byte) FIFO chunks
        let readyChunks = stateLock.withLock { state -> [Data] in
            guard !state.isMuted else { return [] }
            return state.accumulator.append(rawPCM)
        }
        for chunk in readyChunks {
            snapshot.onPCM?(chunk)
        }
    }

    private func tearDownGraphLocked() {
        cancelPreRollDrainLocked()
        playerNode.stop()
        playerNode.reset()
        // Never touch `engine.inputNode` unless capture/tap was actually activated;
        // accessing `engine.inputNode` lazily initializes the macOS HAL input unit even in output-only mode.
        let shouldTouchInput = stateLock.withLock { state -> Bool in
            let active = state.isCaptureActive || state.hasInputTapInstalled
            state.hasInputTapInstalled = false
            return active
        }
        if shouldTouchInput {
            engine.inputNode.removeTap(onBus: 0)
        }
        engine.mainMixerNode.removeTap(onBus: 0)
        if engine.isRunning {
            engine.stop()
        }
        engine.reset()
        outputConverter = nil
    }

    // MARK: - Route Change Recovery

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

    /// Rebuilds the audio graph cleanly when macOS switches audio routes (AirPods HFP/A2DP, dock speakers, USB mic)
    /// and propagates updated status or errors to the orchestrator—never silently dying.
    private func scheduleGraphRestartAfterRouteChange() {
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let (stillRunning, onStatus) = self.stateLock.withLock { ($0.isRunning, $0.onRuntimeStatusChanged) }
            guard stillRunning else { return }
            self.tearDownGraphLocked()
            do {
                let status = try self.configureAndStartBestGraphLocked()
                onStatus?(status)
            } catch {
                self.stateLock.withLock { state in
                    state.isRunning = false
                    state.isCaptureActive = false
                    state.isPlaybackActive = false
                    state.isAECActive = false
                }
                let failedStatus = AudioDuplexStartStatus(
                    isCaptureActive: false,
                    isPlaybackActive: false,
                    isAECActive: false,
                    isOutputOnly: false,
                    activeInputDeviceName: nil,
                    warningMessage: L10n.t(
                        "音频设备切换后重建失败：\(error.localizedDescription)",
                        "Audio graph failed to recover after route change: \(error.localizedDescription)"
                    ),
                    recoveryAction: .retrySession
                )
                onStatus?(failedStatus)
            }
        }
        stateLock.withLock { state in
            state.restartWorkItem?.cancel()
            state.restartWorkItem = work
        }
        audioQueue.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    // MARK: - CoreAudio Device Helpers

    public static func enumerateCoreAudioInputDevices() -> [AudioDeviceInfo] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &dataSize) == noErr,
              dataSize > 0 else {
            return []
        }
        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = Array(repeating: AudioDeviceID(0), count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &dataSize, &deviceIDs) == noErr else {
            return []
        }

        let defaultInputID = defaultCoreAudioInputDeviceID()
        var results: [AudioDeviceInfo] = []

        for devID in deviceIDs {
            guard inputChannelCount(for: devID) > 0 else { continue }
            guard let uid = stringProperty(kAudioDevicePropertyDeviceUID, deviceID: devID),
                  let name = stringProperty(kAudioDevicePropertyDeviceNameCFString, deviceID: devID) else {
                continue
            }
            let transport = uint32Property(kAudioDevicePropertyTransportType, deviceID: devID)
            let isBT = (transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE)
            results.append(
                AudioDeviceInfo(
                    uid: uid,
                    name: name,
                    isDefault: devID == defaultInputID,
                    isBluetooth: isBT
                )
            )
        }
        return results
    }

    private static func defaultCoreAudioInputDeviceID() -> AudioDeviceID {
        var devID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        _ = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &devID)
        return devID
    }

    private static func resolveInputDeviceName(preferredUID: String?) -> String? {
        let devices = enumerateCoreAudioInputDevices()
        if let uid = preferredUID, let match = devices.first(where: { $0.uid == uid }) {
            return match.name
        }
        return devices.first(where: { $0.isDefault })?.name ?? devices.first?.name
    }

    private static func coreAudioDeviceID(forUID uid: String) -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &dataSize) == noErr,
              dataSize > 0 else {
            return nil
        }
        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = Array(repeating: AudioDeviceID(0), count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &dataSize, &deviceIDs) == noErr else {
            return nil
        }
        return deviceIDs.first { stringProperty(kAudioDevicePropertyDeviceUID, deviceID: $0) == uid }
    }

    private static func inputChannelCount(for deviceID: AudioDeviceID) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &dataSize) == noErr,
              dataSize > 0 else {
            return 0
        }
        let rawPtr = UnsafeMutableRawPointer.allocate(byteCount: Int(dataSize), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { rawPtr.deallocate() }
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, rawPtr) == noErr else {
            return 0
        }
        let bufferList = UnsafeMutableAudioBufferListPointer(rawPtr.assumingMemoryBound(to: AudioBufferList.self))
        return bufferList.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func stringProperty(_ selector: AudioObjectPropertySelector, deviceID: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &value) == noErr,
              let cfStr = value?.takeRetainedValue() else {
            return nil
        }
        return cfStr as String
    }

    private static func uint32Property(_ selector: AudioObjectPropertySelector, deviceID: AudioDeviceID) -> UInt32 {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        _ = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &value)
        return value
    }
}
