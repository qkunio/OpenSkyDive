import Accelerate
import AudioToolbox
import AVFoundation
import CoreAudio
import Foundation
import os
import Synchronization

public enum AudioDuplexError: Error, Sendable, LocalizedError {
    case invalidInputFormat(String)
    case invalidOutputFormat(String)
    case converterCreationFailed(String)
    case playbackStartFailed(String)
    case inputDeviceSelectionFailed(String)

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
        case .inputDeviceSelectionFailed(let desc):
            return L10n.t("无法切换到所选麦克风设备：\(desc)", "Could not bind preferred input device: \(desc)")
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

/// Pure, deterministic capture-health watchdog that detects dead macOS `AUVoiceProcessor` (VPIO)
/// aggregate streams (e.g. Bluetooth HFP `AUHalStreamFormats are invalid` producing 0 tap callbacks or
/// continuous exact digital zeros `-120 dB`) and triggers automatic fallback to clean non-VPIO AUHAL.
public enum CaptureHealthAction: Sendable, Equatable {
    case none
    case fallbackToNonVPIO
    case warnNoMicSignal
    case recoveredSignal
}

public struct CaptureHealthWatchdog: Sendable, Equatable {
    /// Any live physical microphone has thermal/ADC noise floor well above -120 dB (`1e-6`).
    public let digitalSilencePeakThreshold: Float
    /// Maximum startup duration with zero buffers or pure digital zeros before VPIO auto-recovers.
    public let vpioStartupTimeoutSeconds: TimeInterval
    /// Continuous exact-digital-zero duration mid-stream before VPIO auto-recovers.
    public let vpioMidStreamSilenceSeconds: TimeInterval
    /// Continuous zero-signal duration in non-VPIO mode before warning the user to check/switch mic.
    public let noSignalWarningSeconds: TimeInterval

    public private(set) var isMonitoring: Bool = false
    public private(set) var isAECActive: Bool = false
    public private(set) var hasReceivedLiveSignal: Bool = false
    public private(set) var hasTriggeredFallback: Bool = false
    public private(set) var hasWarnedNoSignal: Bool = false
    private var silenceStartUptime: TimeInterval = 0

    public init(
        digitalSilencePeakThreshold: Float = 1e-6,
        vpioStartupTimeoutSeconds: TimeInterval = 2.5,
        vpioMidStreamSilenceSeconds: TimeInterval = 6.0,
        noSignalWarningSeconds: TimeInterval = 4.0
    ) {
        self.digitalSilencePeakThreshold = digitalSilencePeakThreshold
        self.vpioStartupTimeoutSeconds = max(0.5, vpioStartupTimeoutSeconds)
        self.vpioMidStreamSilenceSeconds = max(1.0, vpioMidStreamSilenceSeconds)
        self.noSignalWarningSeconds = max(1.0, noSignalWarningSeconds)
    }

    public mutating func beginMonitoring(at uptime: TimeInterval, isAECActive: Bool) {
        self.isMonitoring = true
        self.isAECActive = isAECActive
        self.hasReceivedLiveSignal = false
        self.hasTriggeredFallback = false
        self.hasWarnedNoSignal = false
        self.silenceStartUptime = uptime
    }

    public mutating func stopMonitoring() {
        self.isMonitoring = false
        self.hasReceivedLiveSignal = false
        self.hasTriggeredFallback = false
        self.hasWarnedNoSignal = false
        self.silenceStartUptime = 0
    }

    public mutating func resetForUnmute(at uptime: TimeInterval) {
        guard isMonitoring else { return }
        silenceStartUptime = uptime
    }

    public mutating func recordBuffer(peak: Float, isMuted: Bool, uptime: TimeInterval) -> CaptureHealthAction {
        guard isMonitoring else { return .none }
        if isMuted {
            silenceStartUptime = uptime
            return .none
        }

        if peak.isFinite && peak > digitalSilencePeakThreshold {
            let wasWarned = hasWarnedNoSignal
            hasReceivedLiveSignal = true
            hasWarnedNoSignal = false
            silenceStartUptime = uptime
            return wasWarned ? .recoveredSignal : .none
        }

        return evaluateElapsedSilence(at: uptime)
    }

    public mutating func poll(isMuted: Bool, uptime: TimeInterval) -> CaptureHealthAction {
        guard isMonitoring else { return .none }
        if isMuted {
            silenceStartUptime = uptime
            return .none
        }
        return evaluateElapsedSilence(at: uptime)
    }

    private mutating func evaluateElapsedSilence(at uptime: TimeInterval) -> CaptureHealthAction {
        let elapsed = max(0, uptime - silenceStartUptime)
        if isAECActive {
            let threshold = hasReceivedLiveSignal ? vpioMidStreamSilenceSeconds : vpioStartupTimeoutSeconds
            if !hasTriggeredFallback && elapsed >= threshold {
                hasTriggeredFallback = true
                return .fallbackToNonVPIO
            }
            return .none
        } else {
            if !hasWarnedNoSignal && !hasReceivedLiveSignal && elapsed >= noSignalWarningSeconds {
                hasWarnedNoSignal = true
                return .warnNoMicSignal
            }
            return .none
        }
    }
}

/// Pure, deterministic result of multi-channel hardware PCM downmixing.
public struct MonoDownmixResult: Sendable, Equatable {
    public let rms: Float
    public let peak: Float
    public let activeChannelCount: Int

    public init(rms: Float, peak: Float, activeChannelCount: Int) {
        self.rms = rms
        self.peak = peak
        self.activeChannelCount = activeChannelCount
    }
}

/// Pure, deterministic multi-channel downmixer & 16kHz Int16 PCM resampler (unit-tested).
/// Properly handles MacBook Air 3-channel mic arrays, 4-channel USB interfaces, and 5ch/9ch VPIO aggregates:
/// - Sanitizes non-finite (`NaN`/`Inf`) samples before DSP.
/// - Never dilutes a single active channel by averaging it with silent channels (avoids -9.5 dB / -19 dB drop).
/// - Never sums anti-phase beamforming / reference channels destructively (verifies positive correlation).
public enum AudioPCMProcessor {
    private static let activeChannelPeakThreshold: Float = 1e-6

    public static func downmixToMono(
        from buffer: AVAudioPCMBuffer,
        into monoBuffer: AVAudioPCMBuffer
    ) -> MonoDownmixResult? {
        let frameCount = Int(buffer.frameLength)
        guard frameCount > 0,
              Int(monoBuffer.frameCapacity) >= frameCount,
              let dst = monoBuffer.floatChannelData?[0] else {
            return nil
        }
        monoBuffer.frameLength = buffer.frameLength

        let channels = max(1, Int(buffer.format.channelCount))
        let common = buffer.format.commonFormat

        if common == .pcmFormatFloat32, let channelData = buffer.floatChannelData {
            if channels == 1 {
                copySanitizedFloat(from: channelData[0], to: dst, count: frameCount)
                return measureMono(dst, count: frameCount, activeChannelCount: peakOf(dst, count: frameCount) > activeChannelPeakThreshold ? 1 : 0)
            }

            if !buffer.format.isInterleaved {
                // Non-interleaved multi-channel Float32 (standard macOS CoreAudio / MacBook Air 3ch / VPIO 5ch/9ch)
                var scratchChannels: [[Float]] = []
                scratchChannels.reserveCapacity(channels)
                var channelRMS = [Float](repeating: 0, count: channels)
                var channelPeak = [Float](repeating: 0, count: channels)
                var activeIndices: [Int] = []

                for ch in 0..<channels {
                    var clean = [Float](repeating: 0, count: frameCount)
                    clean.withUnsafeMutableBufferPointer { buf in
                        copySanitizedFloat(from: channelData[ch], to: buf.baseAddress!, count: frameCount)
                        var rms: Float = 0
                        var peak: Float = 0
                        vDSP_rmsqv(buf.baseAddress!, 1, &rms, vDSP_Length(frameCount))
                        vDSP_maxmgv(buf.baseAddress!, 1, &peak, vDSP_Length(frameCount))
                        channelRMS[ch] = rms
                        channelPeak[ch] = peak
                    }
                    if channelPeak[ch] > activeChannelPeakThreshold {
                        activeIndices.append(ch)
                    }
                    scratchChannels.append(clean)
                }

                return mixActiveChannels(
                    scratchChannels: scratchChannels,
                    channelRMS: channelRMS,
                    activeIndices: activeIndices,
                    into: dst,
                    frameCount: frameCount
                )
            } else {
                // Interleaved multi-channel Float32
                let src = channelData[0]
                var scratchChannels = Array(repeating: [Float](repeating: 0, count: frameCount), count: channels)
                for i in 0..<frameCount {
                    let base = i * channels
                    for ch in 0..<channels {
                        let sample = src[base + ch]
                        scratchChannels[ch][i] = sample.isFinite ? sample : 0
                    }
                }
                var channelRMS = [Float](repeating: 0, count: channels)
                var activeIndices: [Int] = []
                for ch in 0..<channels {
                    var rms: Float = 0
                    var peak: Float = 0
                    scratchChannels[ch].withUnsafeBufferPointer { buf in
                        vDSP_rmsqv(buf.baseAddress!, 1, &rms, vDSP_Length(frameCount))
                        vDSP_maxmgv(buf.baseAddress!, 1, &peak, vDSP_Length(frameCount))
                    }
                    channelRMS[ch] = rms
                    if peak > activeChannelPeakThreshold {
                        activeIndices.append(ch)
                    }
                }
                return mixActiveChannels(
                    scratchChannels: scratchChannels,
                    channelRMS: channelRMS,
                    activeIndices: activeIndices,
                    into: dst,
                    frameCount: frameCount
                )
            }
        } else if common == .pcmFormatInt16, let int16Channels = buffer.int16ChannelData {
            var scale: Float = 1.0 / 32768.0
            if channels == 1 || !buffer.format.isInterleaved {
                var scratchChannels = Array(repeating: [Float](repeating: 0, count: frameCount), count: channels)
                var channelRMS = [Float](repeating: 0, count: channels)
                var activeIndices: [Int] = []
                for ch in 0..<channels {
                    scratchChannels[ch].withUnsafeMutableBufferPointer { buf in
                        vDSP_vflt16(int16Channels[ch], 1, buf.baseAddress!, 1, vDSP_Length(frameCount))
                        vDSP_vsmul(buf.baseAddress!, 1, &scale, buf.baseAddress!, 1, vDSP_Length(frameCount))
                        var rms: Float = 0
                        var peak: Float = 0
                        vDSP_rmsqv(buf.baseAddress!, 1, &rms, vDSP_Length(frameCount))
                        vDSP_maxmgv(buf.baseAddress!, 1, &peak, vDSP_Length(frameCount))
                        channelRMS[ch] = rms
                        if peak > activeChannelPeakThreshold {
                            activeIndices.append(ch)
                        }
                    }
                }
                return mixActiveChannels(
                    scratchChannels: scratchChannels,
                    channelRMS: channelRMS,
                    activeIndices: activeIndices,
                    into: dst,
                    frameCount: frameCount
                )
            } else {
                let src = int16Channels[0]
                var scratchChannels = Array(repeating: [Float](repeating: 0, count: frameCount), count: channels)
                for i in 0..<frameCount {
                    let base = i * channels
                    for ch in 0..<channels {
                        scratchChannels[ch][i] = Float(src[base + ch]) * scale
                    }
                }
                var channelRMS = [Float](repeating: 0, count: channels)
                var activeIndices: [Int] = []
                for ch in 0..<channels {
                    var rms: Float = 0
                    var peak: Float = 0
                    scratchChannels[ch].withUnsafeBufferPointer { buf in
                        vDSP_rmsqv(buf.baseAddress!, 1, &rms, vDSP_Length(frameCount))
                        vDSP_maxmgv(buf.baseAddress!, 1, &peak, vDSP_Length(frameCount))
                    }
                    channelRMS[ch] = rms
                    if peak > activeChannelPeakThreshold {
                        activeIndices.append(ch)
                    }
                }
                return mixActiveChannels(
                    scratchChannels: scratchChannels,
                    channelRMS: channelRMS,
                    activeIndices: activeIndices,
                    into: dst,
                    frameCount: frameCount
                )
            }
        }

        return nil
    }

    public static func convertMonoFloatToPCM16k(
        monoBuffer: AVAudioPCMBuffer,
        converter: AVAudioConverter,
        targetFormat: AVAudioFormat
    ) -> (data: Data, error: NSError?) {
        let frameCount = Int(monoBuffer.frameLength)
        guard frameCount > 0, monoBuffer.format.sampleRate > 0 else {
            return (Data(), nil)
        }
        let ratio = targetFormat.sampleRate / monoBuffer.format.sampleRate
        let outCapacity = AVAudioFrameCount((Double(frameCount) * ratio).rounded(.up)) + 64
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCapacity) else {
            return (Data(), nil)
        }

        var consumed = false
        var convertError: NSError?
        let status = converter.convert(to: outBuffer, error: &convertError) { _, outStatus in
            if consumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            outStatus.pointee = .haveData
            return monoBuffer
        }

        if status == .error || convertError != nil {
            converter.reset()
            return (Data(), convertError)
        }
        guard outBuffer.frameLength > 0, let int16Ptr = outBuffer.int16ChannelData?[0] else {
            return (Data(), nil)
        }
        let rawPCM = Data(bytes: int16Ptr, count: Int(outBuffer.frameLength) * MemoryLayout<Int16>.size)
        return (rawPCM, nil)
    }

    private static func copySanitizedFloat(from src: UnsafePointer<Float>, to dst: UnsafeMutablePointer<Float>, count: Int) {
        for i in 0..<count {
            let v = src[i]
            dst[i] = v.isFinite ? v : 0
        }
    }

    private static func peakOf(_ ptr: UnsafePointer<Float>, count: Int) -> Float {
        var peak: Float = 0
        vDSP_maxmgv(ptr, 1, &peak, vDSP_Length(count))
        return peak
    }

    private static func measureMono(_ ptr: UnsafePointer<Float>, count: Int, activeChannelCount: Int) -> MonoDownmixResult {
        var rms: Float = 0
        var peak: Float = 0
        vDSP_rmsqv(ptr, 1, &rms, vDSP_Length(count))
        vDSP_maxmgv(ptr, 1, &peak, vDSP_Length(count))
        return MonoDownmixResult(
            rms: rms.isFinite ? rms : 0,
            peak: peak.isFinite ? peak : 0,
            activeChannelCount: activeChannelCount
        )
    }

    private static func mixActiveChannels(
        scratchChannels: [[Float]],
        channelRMS: [Float],
        activeIndices: [Int],
        into dst: UnsafeMutablePointer<Float>,
        frameCount: Int
    ) -> MonoDownmixResult {
        guard !activeIndices.isEmpty else {
            vDSP_vclr(dst, 1, vDSP_Length(frameCount))
            return MonoDownmixResult(rms: 0, peak: 0, activeChannelCount: 0)
        }

        if activeIndices.count == 1 {
            let only = activeIndices[0]
            scratchChannels[only].withUnsafeBufferPointer { buf in
                _ = memcpy(dst, buf.baseAddress!, frameCount * MemoryLayout<Float>.size)
            }
            return measureMono(dst, count: frameCount, activeChannelCount: 1)
        }

        let sorted = activeIndices.sorted { channelRMS[$0] > channelRMS[$1] }
        let best = sorted[0]
        let second = sorted[1]

        // If a single channel dominates by >= 6 dB (2x RMS), use it directly at unity gain.
        if channelRMS[best] >= channelRMS[second] * 2.0 {
            scratchChannels[best].withUnsafeBufferPointer { buf in
                _ = memcpy(dst, buf.baseAddress!, frameCount * MemoryLayout<Float>.size)
            }
            return measureMono(dst, count: frameCount, activeChannelCount: activeIndices.count)
        }

        // Otherwise average ONLY positively-correlated active channels so anti-phase beamforming signals never cancel!
        var coherent: [Int] = [best]
        scratchChannels[best].withUnsafeBufferPointer { bestBuf in
            for ch in sorted.dropFirst() {
                var dot: Float = 0
                scratchChannels[ch].withUnsafeBufferPointer { chBuf in
                    vDSP_dotpr(bestBuf.baseAddress!, 1, chBuf.baseAddress!, 1, &dot, vDSP_Length(frameCount))
                }
                if dot >= 0 {
                    coherent.append(ch)
                }
            }
        }

        scratchChannels[coherent[0]].withUnsafeBufferPointer { firstBuf in
            _ = memcpy(dst, firstBuf.baseAddress!, frameCount * MemoryLayout<Float>.size)
        }
        if coherent.count > 1 {
            for ch in coherent.dropFirst() {
                scratchChannels[ch].withUnsafeBufferPointer { chBuf in
                    vDSP_vadd(dst, 1, chBuf.baseAddress!, 1, dst, 1, vDSP_Length(frameCount))
                }
            }
            var invCount = 1.0 / Float(coherent.count)
            vDSP_vsmul(dst, 1, &invCount, dst, 1, vDSP_Length(frameCount))
        }
        return measureMono(dst, count: frameCount, activeChannelCount: activeIndices.count)
    }
}

/// Full-duplex low-latency macOS `AVAudioEngine` service:
/// - **Decoupled Output-Only Fallback**: Speaker playback (24kHz PCM) ALWAYS initializes even when
///   Microphone permission is denied/skipped or mic capture fails—never leaving Gemini silent.
/// - **Proper macOS VoiceProcessingIO (AEC)**: Enables VPIO ONCE on `inputNode` (sharing the unified
///   `AUVoiceProcessor` across input & output without double Bluetooth HFP renegotiation), recreates a
///   fresh `AVAudioEngine` on teardown/fallback/route switches, applies `preferredInputUID` post-VPIO,
///   and downmixes multi-channel mics (3ch MacBook Air / 4ch USB / 5ch-9ch VPIO) cleanly via `AudioPCMProcessor`.
/// - **Automatic Dead-Mic / Silent-VPIO Watchdog**: Detects macOS `AUVoiceProcessor` stream-format
///   corruption (0 callbacks or continuous `-120 dB` digital zeros for 2.5s) and automatically rebuilds
///   a fresh non-VPIO AUHAL duplex graph so speech is NEVER silently dropped.
/// - **FIFO 50ms Chunk Framing & Playout-Accurate Metering**: Accumulates 1,600-byte (50ms) 16kHz chunks,
///   uses a 50ms playback pre-roll jitter buffer, deduplicates UI meter callbacks, and triggers sub-50ms
///   local barge-in flush when AEC is active.
public final class AudioDuplexService: AudioDuplexProviding, @unchecked Sendable {
    private static let logger = Logger(subsystem: "dev.openskydive.core", category: "AudioDuplex")

    private struct State: @unchecked Sendable {
        var isRunning = false
        var isCaptureActive = false
        var hasInputTapInstalled = false
        var isPlaybackActive = false
        var isAECActive = false
        var isOutputOnly = false
        var isMuted = false
        var isModelSpeaking = false
        var vpioDisabledForCurrentRoute = false
        var preferredInputUID: String?
        var activeInputDeviceName: String?

        var captureSessionToken: UInt64 = 0
        var playbackGeneration: UInt64 = 0
        var activeScheduledBuffers = 0
        var lastInputLevelEmitUptime: TimeInterval = 0
        var lastOutputLevelEmitUptime: TimeInterval = 0
        var lastEmittedInputLevel: Float = -1
        var lastEmittedOutputLevel: Float = -1

        var accumulator = PCMChunkAccumulator()
        var jitterBuffer = PlaybackJitterBuffer()
        var bargeInDetector = LocalBargeInDetector()
        var captureWatchdog = CaptureHealthWatchdog()

        var onInputPCM16k: (@Sendable (Data) -> Void)?
        var onInputLevel: (@Sendable (Float) -> Void)?
        var onOutputLevel: (@Sendable (Float) -> Void)?
        var onPlaybackStateChanged: (@Sendable (Bool) -> Void)?
        var onLocalBargeIn: (@Sendable () -> Void)?
        var onRuntimeStatusChanged: (@Sendable (AudioDuplexStartStatus) -> Void)?

        var configObserver: NSObjectProtocol?
        var restartWorkItem: DispatchWorkItem?
        var preRollDrainWorkItem: DispatchWorkItem?
        var watchdogTimer: DispatchSourceTimer?
    }

    private final class CaptureConverterBox: @unchecked Sendable {
        private struct Inner: @unchecked Sendable {
            var inputSampleRate: Double
            var monoFormat: AVAudioFormat
            var converter: AVAudioConverter
        }

        private let targetFormat: AVAudioFormat
        private let lock: Mutex<Inner>

        init(initialMonoFormat: AVAudioFormat, initialConverter: AVAudioConverter, targetFormat: AVAudioFormat) {
            self.targetFormat = targetFormat
            self.lock = Mutex(
                Inner(
                    inputSampleRate: initialMonoFormat.sampleRate,
                    monoFormat: initialMonoFormat,
                    converter: initialConverter
                )
            )
        }

        func resolve(forSampleRate rate: Double) -> (monoFormat: AVAudioFormat, converter: AVAudioConverter)? {
            guard rate > 0 else { return nil }
            return lock.withLock { inner in
                if abs(inner.inputSampleRate - rate) <= 1.0 {
                    return (inner.monoFormat, inner.converter)
                }
                guard let newMono = AVAudioFormat(
                    commonFormat: .pcmFormatFloat32,
                    sampleRate: rate,
                    channels: 1,
                    interleaved: false
                ), let newConv = AVAudioConverter(from: newMono, to: targetFormat) else {
                    return nil
                }
                newConv.primeMethod = .none
                inner.inputSampleRate = rate
                inner.monoFormat = newMono
                inner.converter = newConv
                return (newMono, newConv)
            }
        }
    }

    // audioQueue-confined engine & playback conversion state (recreated cleanly on teardown/fallback)
    private var engine = AVAudioEngine()
    private var playerNode = AVAudioPlayerNode()
    private let audioQueue = DispatchQueue(label: "dev.openskydive.audiograph", qos: .userInitiated)
    private let source24kFloatFormat: AVAudioFormat
    private let captureTargetFormat: AVAudioFormat
    private let stateLock = Mutex<State>(State())
    private let enableVoiceProcessing: Bool

    private var playbackNodeFormat: AVAudioFormat
    private var outputConverter: AVAudioConverter?

    private static let levelThrottleInterval: TimeInterval = 1.0 / 18.0
    private static let levelDeltaThreshold: Float = 0.005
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
        let (observer, timer) = stateLock.withLock { state -> (NSObjectProtocol?, DispatchSourceTimer?) in
            let obs = state.configObserver
            state.configObserver = nil
            state.restartWorkItem?.cancel()
            state.restartWorkItem = nil
            state.preRollDrainWorkItem?.cancel()
            state.preRollDrainWorkItem = nil
            let t = state.watchdogTimer
            state.watchdogTimer = nil
            return (obs, t)
        }
        timer?.cancel()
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
                    self.tearDownGraphLocked(recreateEngine: true)
                    self.stateLock.withLock { state in
                        state.preferredInputUID = preferredInputUID
                        state.vpioDisabledForCurrentRoute = false
                        state.onInputPCM16k = onInputPCM16k
                        state.onInputLevel = onInputLevel
                        state.onOutputLevel = onOutputLevel
                        state.onPlaybackStateChanged = onPlaybackStateChanged
                        state.onLocalBargeIn = onLocalBargeIn
                        state.onRuntimeStatusChanged = onRuntimeStatusChanged
                        state.accumulator.reset()
                        state.jitterBuffer.reset()
                        state.bargeInDetector.reset()
                        state.captureWatchdog.stopMonitoring()
                        state.playbackGeneration &+= 1
                        state.activeScheduledBuffers = 0
                        state.lastEmittedInputLevel = -1
                        state.lastEmittedOutputLevel = -1
                        state.isModelSpeaking = false
                    }
                    let status = try self.configureAndStartBestGraphLocked()
                    self.installConfigurationChangeObserverLocked()
                    self.stateLock.withLock { $0.isRunning = true }
                    onRuntimeStatusChanged(status)
                    cont.resume(returning: status)
                } catch {
                    self.tearDownGraphLocked(recreateEngine: true)
                    self.stateLock.withLock { state in
                        state.isRunning = false
                        state.isCaptureActive = false
                        state.isPlaybackActive = false
                        state.isAECActive = false
                        state.isOutputOnly = false
                        state.captureWatchdog.stopMonitoring()
                    }
                    cont.resume(throwing: error)
                }
            }
        }
    }

    public func stop() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            audioQueue.async {
                self.tearDownGraphLocked(recreateEngine: true)
                let (onIn, onOut, onPlay) = self.stateLock.withLock { state -> ((@Sendable (Float) -> Void)?, (@Sendable (Float) -> Void)?, (@Sendable (Bool) -> Void)?) in
                    let callbacks = (state.onInputLevel, state.onOutputLevel, state.onPlaybackStateChanged)
                    state.isRunning = false
                    state.isCaptureActive = false
                    state.isPlaybackActive = false
                    state.isAECActive = false
                    state.isOutputOnly = false
                    state.isModelSpeaking = false
                    state.vpioDisabledForCurrentRoute = false
                    state.playbackGeneration &+= 1
                    state.activeScheduledBuffers = 0
                    state.lastEmittedInputLevel = -1
                    state.lastEmittedOutputLevel = -1
                    state.accumulator.reset()
                    state.jitterBuffer.reset()
                    state.bargeInDetector.reset()
                    state.captureWatchdog.stopMonitoring()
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
        let now = ProcessInfo.processInfo.systemUptime
        let onInputLevel = stateLock.withLock { state -> (@Sendable (Float) -> Void)? in
            state.isMuted = muted
            if muted {
                state.accumulator.reset()
                state.bargeInDetector.reset()
                state.lastEmittedInputLevel = 0
            } else {
                state.captureWatchdog.resetForUnmute(at: now)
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
            state.vpioDisabledForCurrentRoute = false
            return state.isRunning
        }
        guard shouldRestart else { return }

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            audioQueue.async {
                do {
                    self.tearDownGraphLocked(recreateEngine: true)
                    let status = try self.configureAndStartBestGraphLocked()
                    self.installConfigurationChangeObserverLocked()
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
            state.lastEmittedOutputLevel = 0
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
            if status == .error || convErr != nil || converted.frameLength == 0 {
                converter.reset()
                return
            }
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
                    state.lastEmittedOutputLevel = 0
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

        let (preferredUID, skipVPIO) = stateLock.withLock { ($0.preferredInputUID, $0.vpioDisabledForCurrentRoute) }
        let deviceName = Self.resolveInputDeviceName(preferredUID: preferredUID)

        // 1. Preferred path: Full-duplex with Apple VoiceProcessingIO hardware AEC
        if enableVoiceProcessing && !skipVPIO {
            do {
                try configureAndStartDuplexLocked(useVoiceProcessing: true, preferredInputUID: preferredUID)
                let now = ProcessInfo.processInfo.systemUptime
                let token = stateLock.withLock { state -> UInt64 in
                    state.isCaptureActive = true
                    state.isPlaybackActive = true
                    state.isAECActive = true
                    state.isOutputOnly = false
                    state.activeInputDeviceName = deviceName
                    state.captureWatchdog.beginMonitoring(at: now, isAECActive: true)
                    return state.captureSessionToken
                }
                startCaptureWatchdogTimerLocked(sessionToken: token)
                Self.logger.info("Started full-duplex VPIO audio graph (device=\(deviceName ?? "default", privacy: .public))")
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
                Self.logger.warning("VPIO duplex start failed (\(error.localizedDescription, privacy: .public)); recreating clean non-VPIO graph")
                tearDownGraphLocked(recreateEngine: true)
            }
        }

        // 2. Fallback path: Clean non-VPIO AUHAL full-duplex + conservative echo-gating while speaking
        do {
            try configureAndStartDuplexLocked(useVoiceProcessing: false, preferredInputUID: preferredUID)
            let now = ProcessInfo.processInfo.systemUptime
            let token = stateLock.withLock { state -> UInt64 in
                state.isCaptureActive = true
                state.isPlaybackActive = true
                state.isAECActive = false
                state.isOutputOnly = false
                state.activeInputDeviceName = deviceName
                state.captureWatchdog.beginMonitoring(at: now, isAECActive: false)
                return state.captureSessionToken
            }
            startCaptureWatchdogTimerLocked(sessionToken: token)
            Self.logger.info("Started non-VPIO AUHAL duplex audio graph (device=\(deviceName ?? "default", privacy: .public))")
            let warning = enableVoiceProcessing
                ? L10n.t(
                    "当前音频设备不支持系统回声消除，已启用标准麦克风与防回声保护（建议佩戴耳机）。",
                    "Hardware echo cancellation unavailable on this route — standard mic with echo gating active."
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
            Self.logger.error("Non-VPIO duplex start failed (\(captureErr.localizedDescription, privacy: .public)); degrading to output-only")
            tearDownGraphLocked(recreateEngine: true)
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
                recoveryAction: .openAudioSettings
            )
        }
    }

    private func configureAndStartOutputOnlyLocked() throws {
        let outputNode = engine.outputNode
        let mainMixer = engine.mainMixerNode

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
            state.captureSessionToken &+= 1
            state.isCaptureActive = false
            state.isPlaybackActive = true
            state.isAECActive = false
            state.isOutputOnly = true
            state.activeInputDeviceName = nil
            state.captureWatchdog.stopMonitoring()
        }
    }

    private func configureAndStartDuplexLocked(
        useVoiceProcessing: Bool,
        preferredInputUID: String?
    ) throws {
        let inputNode = engine.inputNode
        let outputNode = engine.outputNode
        let mainMixer = engine.mainMixerNode

        // Resolve optional explicit CoreAudio input device selection
        let preferredDeviceID: AudioDeviceID?
        if let uid = preferredInputUID, !uid.isEmpty {
            preferredDeviceID = Self.coreAudioDeviceID(forUID: uid)
        } else {
            preferredDeviceID = nil
        }
        let defaultInputID = Self.defaultCoreAudioInputDeviceID()
        let wantsNonDefaultInput = (preferredDeviceID != nil && preferredDeviceID != defaultInputID)

        // IMPORTANT: On macOS AVAudioEngine, enabling VPIO on `inputNode` ALONE enables the unified
        // `AUVoiceProcessor` across BOTH input and output nodes. Calling `outputNode.setVoiceProcessingEnabled(true)`
        // redundantly triggers a second Bluetooth HFP renegotiation (`SetBluetoothAudioFormatAndWait`) that times out
        // and corrupts `AUVPAggregate` stream formats into 100% digital silence!
        if useVoiceProcessing {
            // When user explicitly selected a non-default microphone (e.g. MacBook Air mic while AirPods are active),
            // bypass VPIO aggregate so AUHAL binds deterministically to the user's chosen input device.
            if wantsNonDefaultInput {
                throw AudioDuplexError.inputDeviceSelectionFailed("Explicit non-default input device prefers direct AUHAL binding")
            }
            try inputNode.setVoiceProcessingEnabled(true)
            inputNode.voiceProcessingOtherAudioDuckingConfiguration =
                AVAudioVoiceProcessingOtherAudioDuckingConfiguration(
                    enableAdvancedDucking: false,
                    duckingLevel: .min
                )
        } else if inputNode.isVoiceProcessingEnabled {
            try? inputNode.setVoiceProcessingEnabled(false)
        }

        // Apply explicit CoreAudio input device AFTER configuring VPIO so AudioUnit replacement never wipes it out!
        if let deviceID = preferredDeviceID, let audioUnit = inputNode.audioUnit {
            var devID = deviceID
            let status = AudioUnitSetProperty(
                audioUnit,
                kAudioOutputUnitProperty_CurrentDevice,
                kAudioUnitScope_Global,
                0,
                &devID,
                UInt32(MemoryLayout<AudioDeviceID>.size)
            )
            if status != noErr {
                Self.logger.warning("AudioUnitSetProperty(CurrentDevice=\(deviceID)) failed with OSStatus=\(status)")
                if wantsNonDefaultInput {
                    throw AudioDuplexError.inputDeviceSelectionFailed("OSStatus \(status)")
                }
            }
        }

        // Query post-VPIO formats so mixer/player/converter match the active AudioUnit exactly.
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

        // Explicit mono Float32 intermediate format handles ANY hardware channel count (1ch, 2ch, 3ch MacBook Air, 5ch/9ch VPIO) cleanly!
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

        let converterBox = CaptureConverterBox(
            initialMonoFormat: monoFloatFormat,
            initialConverter: converter,
            targetFormat: captureTargetFormat
        )
        let targetFormat = captureTargetFormat
        // Target ~40ms hardware tap frames (coalesced into exact 50ms = 1,600-byte 16kHz FIFO chunks)
        let tapBufferFrames = AVAudioFrameCount(max(512, min(4096, Int((hwInputFormat.sampleRate * 0.04).rounded()))))

        let sessionToken = stateLock.withLock { state -> UInt64 in
            state.captureSessionToken &+= 1
            return state.captureSessionToken
        }

        Self.logger.info(
            "Installing mic tap: vpio=\(useVoiceProcessing) ch=\(hwInputFormat.channelCount) rate=\(hwInputFormat.sampleRate) interleaved=\(hwInputFormat.isInterleaved) frames=\(tapBufferFrames)"
        )

        inputNode.removeTap(onBus: 0)
        // Passing `format: nil` uses the node's exact native output bus format without risking channel-layout mismatch exceptions.
        inputNode.installTap(onBus: 0, bufferSize: tapBufferFrames, format: nil) { [weak self] buffer, _ in
            guard let self else { return }
            self.processCapturedAudioBuffer(
                buffer,
                sessionToken: sessionToken,
                converterBox: converterBox,
                targetFormat: targetFormat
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

    /// Meters REAL playout RMS from `mainMixerNode` (throttled ~18 Hz & delta-deduplicated) so orb & waveform
    /// animations stay locked to what the user is actually hearing out of the speakers—not download bursts.
    private func installOutputPlayoutMeterTapLocked(on mainMixer: AVAudioMixerNode) {
        mainMixer.removeTap(onBus: 0)
        let tapFormat = mainMixer.outputFormat(forBus: 0)
        guard tapFormat.sampleRate > 0, tapFormat.channelCount > 0 else { return }
        let frames = AVAudioFrameCount(max(512, Int((tapFormat.sampleRate * 0.05).rounded())))
        mainMixer.installTap(onBus: 0, bufferSize: frames, format: tapFormat) { [weak self] buffer, _ in
            guard let self else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let (isPlaying, shouldSample, onOutLevel) = self.stateLock.withLock { state -> (Bool, Bool, (@Sendable (Float) -> Void)?) in
                guard state.activeScheduledBuffers > 0 else { return (false, false, nil) }
                guard (now - state.lastOutputLevelEmitUptime) >= Self.levelThrottleInterval else {
                    return (true, false, nil)
                }
                state.lastOutputLevelEmitUptime = now
                return (true, true, state.onOutputLevel)
            }
            guard isPlaying, shouldSample, let onOutLevel,
                  buffer.frameLength > 0,
                  let ch0 = buffer.floatChannelData?[0] else { return }

            var rms: Float = 0
            vDSP_rmsqv(ch0, 1, &rms, vDSP_Length(buffer.frameLength))
            let reported = rms.isFinite ? min(1.0, rms * 4.2) : 0
            let shouldEmit = self.stateLock.withLock { state -> Bool in
                if abs(reported - state.lastEmittedOutputLevel) >= Self.levelDeltaThreshold || (reported == 0 && state.lastEmittedOutputLevel != 0) {
                    state.lastEmittedOutputLevel = reported
                    return true
                }
                return false
            }
            if shouldEmit {
                onOutLevel(reported)
            }
        }
    }

    private func processCapturedAudioBuffer(
        _ buffer: AVAudioPCMBuffer,
        sessionToken: UInt64,
        converterBox: CaptureConverterBox,
        targetFormat: AVAudioFormat
    ) {
        let frameCount = Int(buffer.frameLength)
        guard frameCount > 0 else { return }

        let now = ProcessInfo.processInfo.systemUptime
        let snapshot = stateLock.withLock { state in
            (
                validToken: state.captureSessionToken == sessionToken,
                muted: state.isMuted,
                isAEC: state.isAECActive,
                isSpeaking: state.isModelSpeaking,
                onPCM: state.onInputPCM16k,
                onLevel: state.onInputLevel,
                onBargeIn: state.onLocalBargeIn
            )
        }
        guard snapshot.validToken else { return }
        if snapshot.muted { return }

        // 1. Resolve matching mono Float32 format & converter dynamically for the buffer's exact sample rate
        guard let (monoFormat, converter) = converterBox.resolve(forSampleRate: buffer.format.sampleRate),
              let monoBuffer = AVAudioPCMBuffer(pcmFormat: monoFormat, frameCapacity: buffer.frameLength),
              let dst = monoBuffer.floatChannelData?[0],
              let downmix = AudioPCMProcessor.downmixToMono(from: buffer, into: monoBuffer) else {
            return
        }

        // 2. Feed peak to CaptureHealthWatchdog so dead VPIO aggregate streams auto-recover in 2.5s!
        let (healthAction, cancelStartupTimer) = stateLock.withLock { state -> (CaptureHealthAction, Bool) in
            guard state.captureSessionToken == sessionToken else { return (.none, false) }
            let action = state.captureWatchdog.recordBuffer(
                peak: downmix.peak,
                isMuted: state.isMuted,
                uptime: now
            )
            let canStopTimer = state.captureWatchdog.hasReceivedLiveSignal && state.watchdogTimer != nil
            return (action, canStopTimer)
        }
        if cancelStartupTimer {
            audioQueue.async { [weak self] in
                self?.stopCaptureWatchdogTimerLocked()
            }
        }
        if healthAction != .none {
            handleCaptureHealthAction(healthAction, sessionToken: sessionToken)
            if healthAction == .fallbackToNonVPIO {
                return
            }
        }

        let normalizedLevel = min(1.0, downmix.rms * 4.5)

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

        // 5. Throttled (~18Hz) & delta-deduplicated UI input level metering
        let reported = (!snapshot.isAEC && snapshot.isSpeaking && normalizedLevel < Self.noAECEchoGateThreshold) ? 0 : normalizedLevel
        let shouldEmitLevel = stateLock.withLock { state -> Bool in
            guard (now - state.lastInputLevelEmitUptime) >= Self.levelThrottleInterval else { return false }
            let changed = abs(reported - state.lastEmittedInputLevel) >= Self.levelDeltaThreshold
                || (reported == 0 && state.lastEmittedInputLevel != 0)
            guard changed else { return false }
            state.lastInputLevelEmitUptime = now
            state.lastEmittedInputLevel = reported
            return true
        }
        if shouldEmitLevel {
            snapshot.onLevel?(reported)
        }

        // 6. Resample mono Float32 -> 16kHz Int16 mono PCM
        let converted = AudioPCMProcessor.convertMonoFloatToPCM16k(
            monoBuffer: monoBuffer,
            converter: converter,
            targetFormat: targetFormat
        )
        if let err = converted.error {
            Self.logger.error("AVAudioConverter 16kHz error: \(err.localizedDescription, privacy: .public)")
            return
        }
        guard !converted.data.isEmpty else { return }

        // 7. Coalesce into fixed 50ms (1,600-byte) FIFO chunks
        let readyChunks = stateLock.withLock { state -> [Data] in
            guard !state.isMuted, state.captureSessionToken == sessionToken else { return [] }
            return state.accumulator.append(converted.data)
        }
        for chunk in readyChunks {
            snapshot.onPCM?(chunk)
        }
    }

    // MARK: - Capture Health Watchdog & Automatic Dead-VPIO Fallback

    private func startCaptureWatchdogTimerLocked(sessionToken: UInt64) {
        stopCaptureWatchdogTimerLocked()
        let timer = DispatchSource.makeTimerSource(queue: audioQueue)
        timer.schedule(deadline: .now() + 1.0, repeating: 1.0, leeway: .milliseconds(150))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let (stillValid, action, shouldStopTimer) = self.stateLock.withLock { state -> (Bool, CaptureHealthAction, Bool) in
                guard state.isRunning, state.isCaptureActive, state.captureSessionToken == sessionToken else {
                    return (false, .none, true)
                }
                if state.captureWatchdog.hasReceivedLiveSignal {
                    return (true, .none, true)
                }
                let act = state.captureWatchdog.poll(isMuted: state.isMuted, uptime: now)
                return (true, act, act == .fallbackToNonVPIO)
            }
            if !stillValid || shouldStopTimer {
                self.stopCaptureWatchdogTimerLocked()
            }
            if stillValid && action != .none {
                self.handleCaptureHealthActionLocked(action, sessionToken: sessionToken)
            }
        }
        stateLock.withLock { $0.watchdogTimer = timer }
        timer.resume()
    }

    private func stopCaptureWatchdogTimerLocked() {
        let timer = stateLock.withLock { state -> DispatchSourceTimer? in
            let t = state.watchdogTimer
            state.watchdogTimer = nil
            return t
        }
        timer?.cancel()
    }

    private func handleCaptureHealthAction(_ action: CaptureHealthAction, sessionToken: UInt64) {
        audioQueue.async { [weak self] in
            self?.handleCaptureHealthActionLocked(action, sessionToken: sessionToken)
        }
    }

    private func handleCaptureHealthActionLocked(_ action: CaptureHealthAction, sessionToken: UInt64) {
        let (isValid, deviceName, isAEC, onStatus) = stateLock.withLock { state in
            (
                state.isRunning && state.isCaptureActive && state.captureSessionToken == sessionToken,
                state.activeInputDeviceName,
                state.isAECActive,
                state.onRuntimeStatusChanged
            )
        }
        guard isValid else { return }

        switch action {
        case .none:
            break

        case .fallbackToNonVPIO:
            Self.logger.warning(
                "Dead VPIO capture detected (0 callbacks or continuous -120dB digital silence on device=\(deviceName ?? "default", privacy: .public)); auto-recovering with fresh non-VPIO AUHAL engine"
            )
            stateLock.withLock { $0.vpioDisabledForCurrentRoute = true }
            tearDownGraphLocked(recreateEngine: true)
            do {
                let status = try configureAndStartBestGraphLocked()
                installConfigurationChangeObserverLocked()
                onStatus?(status)
            } catch {
                Self.logger.error("Dead-VPIO fallback failed: \(error.localizedDescription, privacy: .public)")
                onStatus?(
                    AudioDuplexStartStatus(
                        isCaptureActive: false,
                        isPlaybackActive: false,
                        isAECActive: false,
                        isOutputOnly: false,
                        activeInputDeviceName: nil,
                        warningMessage: L10n.t(
                            "麦克风自动恢复失败：\(error.localizedDescription)",
                            "Microphone recovery failed: \(error.localizedDescription)"
                        ),
                        recoveryAction: .openAudioSettings
                    )
                )
            }

        case .warnNoMicSignal:
            let devLabel = deviceName ?? L10n.t("默认麦克风", "default microphone")
            Self.logger.warning("No audio signal detected from input device '\(devLabel, privacy: .public)'")
            onStatus?(
                AudioDuplexStartStatus(
                    isCaptureActive: true,
                    isPlaybackActive: true,
                    isAECActive: isAEC,
                    isOutputOnly: false,
                    activeInputDeviceName: deviceName,
                    warningMessage: L10n.t(
                        "未检测到「\(devLabel)」的麦克风输入信号，请检查耳机/麦克风或在设置中切换输入设备。",
                        "No audio signal detected from \"\(devLabel)\" — check your mic or switch input in Settings."
                    ),
                    recoveryAction: .openAudioSettings
                )
            )

        case .recoveredSignal:
            Self.logger.info("Live audio signal recovered on device '\(deviceName ?? "default", privacy: .public)'")
            let fallbackWarn: String? = (!isAEC && enableVoiceProcessing)
                ? L10n.t(
                    "当前音频设备不支持系统回声消除，已启用标准麦克风与防回声保护（建议佩戴耳机）。",
                    "Hardware echo cancellation unavailable on this route — standard mic with echo gating active."
                )
                : nil
            onStatus?(
                AudioDuplexStartStatus(
                    isCaptureActive: true,
                    isPlaybackActive: true,
                    isAECActive: isAEC,
                    isOutputOnly: false,
                    activeInputDeviceName: deviceName,
                    warningMessage: fallbackWarn,
                    recoveryAction: nil
                )
            )
        }
    }

    private func tearDownGraphLocked(recreateEngine: Bool) {
        removeConfigurationChangeObserverLocked()
        stopCaptureWatchdogTimerLocked()
        cancelPreRollDrainLocked()

        playerNode.stop()
        playerNode.reset()

        // Never touch `engine.inputNode` unless capture/tap/VPIO was actually activated;
        // accessing `engine.inputNode` lazily initializes the macOS HAL input unit even in output-only mode.
        let (shouldTouchInput, wasAEC) = stateLock.withLock { state -> (Bool, Bool) in
            state.captureSessionToken &+= 1
            let active = state.isCaptureActive || state.hasInputTapInstalled || state.isAECActive
            let aec = state.isAECActive
            state.hasInputTapInstalled = false
            state.isCaptureActive = false
            state.isPlaybackActive = false
            state.isAECActive = false
            state.isOutputOnly = false
            return (active, aec)
        }
        if shouldTouchInput {
            engine.inputNode.removeTap(onBus: 0)
            if wasAEC {
                try? engine.inputNode.setVoiceProcessingEnabled(false)
            }
        }
        engine.mainMixerNode.removeTap(onBus: 0)
        if engine.isRunning {
            engine.stop()
        }
        engine.reset()
        outputConverter = nil

        if recreateEngine {
            // Allocate fresh AVAudioEngine + AVAudioPlayerNode so CoreAudio releases any AUVoiceProcessor
            // aggregate device immediately and fallback/restart never inherits poisoned VPIO state!
            engine = AVAudioEngine()
            playerNode = AVAudioPlayerNode()
        }
    }

    // MARK: - Route Change Recovery

    private func installConfigurationChangeObserverLocked() {
        removeConfigurationChangeObserverLocked()
        let currentEngine = engine
        let observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: currentEngine,
            queue: nil
        ) { [weak self] _ in
            self?.scheduleGraphRestartAfterRouteChange()
        }
        stateLock.withLock { $0.configObserver = observer }
    }

    private func removeConfigurationChangeObserverLocked() {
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
            let (stillRunning, onStatus) = self.stateLock.withLock { state -> (Bool, (@Sendable (AudioDuplexStartStatus) -> Void)?) in
                if state.isRunning {
                    // Fresh route may support VPIO cleanly (e.g. AirPods removed -> MacBook Air built-in mic/speakers)
                    state.vpioDisabledForCurrentRoute = false
                }
                return (state.isRunning, state.onRuntimeStatusChanged)
            }
            guard stillRunning else { return }
            Self.logger.info("AVAudioEngineConfigurationChange received — rebuilding audio graph on fresh engine")
            self.tearDownGraphLocked(recreateEngine: true)
            do {
                let status = try self.configureAndStartBestGraphLocked()
                self.installConfigurationChangeObserverLocked()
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
        audioQueue.asyncAfter(deadline: .now() + 0.30, execute: work)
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
