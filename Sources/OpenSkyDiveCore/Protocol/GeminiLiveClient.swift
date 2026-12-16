import Foundation
import os

public enum GeminiLiveEvent: Sendable {
    case connected
    case setupComplete
    case audioPCM24k(Data)
    case modelText(String)
    case inputTranscript(String, isInterim: Bool)
    case outputTranscript(String)
    case toolCalls([GeminiFunctionCall])
    case toolCallCancellation([String])
    case interrupted
    case generationComplete
    case turnComplete(interactionStatus: GeminiInteractionStatus?)
    case sessionResumption(handle: String, resumable: Bool)
    case goAway(timeLeft: String)
    case usage(BidiUsageMetadata)
    case disconnected(code: Int?, reason: String?)
    case error(String)
}

public enum GeminiLiveClientError: Error, Sendable, Equatable, LocalizedError {
    case invalidEndpoint
    case missingAPIKey
    case notConnected
    case setupIncomplete
    case frameDropped
    case encodingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint: return L10n.t("无效的 Gemini Live WebSocket 地址。", "Invalid Gemini Live WebSocket endpoint URL.")
        case .missingAPIKey: return L10n.t("请先配置 GEMINI_API_KEY。", "GEMINI_API_KEY is not configured.")
        case .notConnected: return L10n.t("Gemini Live 实时会话尚未连接。", "Gemini Live WebSocket session is not connected.")
        case .setupIncomplete: return L10n.t("Gemini Live 会话仍在初始化中。", "Gemini Live session setup is not complete yet.")
        case .frameDropped: return L10n.t("由于网络拥塞，较旧的实时媒体帧已自动丢弃。", "Older realtime media frame dropped due to backpressure.")
        case .encodingFailed(let msg): return L10n.t("Gemini Live 消息编码失败：\(msg)", "Failed to encode Gemini Live wire payload: \(msg)")
        }
    }
}

/// Priority lane for strictly ordered outbound WebSocket frames.
public enum OutboundFrameLane: Sendable, Equatable {
    case control
    case audio
    case video
}

/// Pure, deterministic bounded FIFO send buffer with drop-oldest backpressure on stale realtime media
/// while guaranteeing strict in-order delivery and never dropping control/tool frames.
public struct BoundedFIFOSendBuffer<Element: Sendable>: Sendable {
    public struct Entry: Sendable {
        public let lane: OutboundFrameLane
        public let payload: Element
        public init(lane: OutboundFrameLane, payload: Element) {
            self.lane = lane
            self.payload = payload
        }
    }

    public let maxAudioFrames: Int
    public let maxVideoFrames: Int

    private var entries: [Entry] = []
    public private(set) var droppedAudioCount: Int = 0
    public private(set) var droppedVideoCount: Int = 0

    public init(maxAudioFrames: Int = 24, maxVideoFrames: Int = 2) {
        self.maxAudioFrames = max(1, maxAudioFrames)
        self.maxVideoFrames = max(1, maxVideoFrames)
    }

    public var isEmpty: Bool { entries.isEmpty }
    public var count: Int { entries.count }

    @discardableResult
    public mutating func enqueue(_ payload: Element, lane: OutboundFrameLane) -> [Entry] {
        var dropped: [Entry] = []
        switch lane {
        case .audio:
            var audioCount = entries.reduce(0) { $0 + ($1.lane == .audio ? 1 : 0) }
            while audioCount >= maxAudioFrames,
                  let oldestIdx = entries.firstIndex(where: { $0.lane == .audio }) {
                dropped.append(entries.remove(at: oldestIdx))
                droppedAudioCount += 1
                audioCount -= 1
            }
        case .video:
            var videoCount = entries.reduce(0) { $0 + ($1.lane == .video ? 1 : 0) }
            while videoCount >= maxVideoFrames,
                  let oldestIdx = entries.firstIndex(where: { $0.lane == .video }) {
                dropped.append(entries.remove(at: oldestIdx))
                droppedVideoCount += 1
                videoCount -= 1
            }
        case .control:
            break
        }
        entries.append(Entry(lane: lane, payload: payload))
        return dropped
    }

    public mutating func removeFirst(where predicate: (Entry) -> Bool) -> Entry? {
        guard let idx = entries.firstIndex(where: predicate) else { return nil }
        return entries.remove(at: idx)
    }

    public mutating func popNext() -> Entry? {
        guard !entries.isEmpty else { return nil }
        // Prioritize urgent control/tool messages ahead of queued media while maintaining strict FIFO within each lane
        if let controlIdx = entries.firstIndex(where: { $0.lane == .control }) {
            return entries.remove(at: controlIdx)
        }
        return entries.removeFirst()
    }

    public mutating func removeAll() {
        entries.removeAll()
    }
}

private final class WebSocketDelegateBridge: NSObject, URLSessionWebSocketDelegate, @unchecked Sendable {
    private let onOpen: @Sendable () -> Void
    private let onClose: @Sendable (URLSessionWebSocketTask.CloseCode, String?) -> Void

    init(
        onOpen: @escaping @Sendable () -> Void,
        onClose: @escaping @Sendable (URLSessionWebSocketTask.CloseCode, String?) -> Void
    ) {
        self.onOpen = onOpen
        self.onClose = onClose
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didOpenWithProtocol protocol: String?
    ) {
        onOpen()
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
        reason: Data?
    ) {
        let reasonText = reason.flatMap { String(data: $0, encoding: .utf8) }
        onClose(closeCode, reasonText)
    }
}

/// Raw `v1beta` `BidiGenerateContent` WebSocket client for `models/gemini-4-live`.
/// - Tracks actual socket open (`URLSessionWebSocketDelegate`) and `isSetupComplete` separately.
/// - Serializes ALL outbound WebSocket sends through a single bounded FIFO drain loop (eliminating actor-reentrant
///   out-of-order PCM scrambling and applying drop-oldest backpressure on stale realtime media).
/// - Explicitly logs and emits `.error` events on JSON decode errors or server error frames (never silently swallows `try?`).
public actor GeminiLiveClient {
    private static let logger = Logger(subsystem: "dev.openskydive.core", category: "GeminiLiveClient")

    private struct QueuedMessage: Sendable {
        let id: UUID?
        let text: String
        let completion: CheckedContinuation<Void, Error>?
    }

    private let endpoint: String
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    private var urlSession: URLSession?
    private var delegateBridge: WebSocketDelegateBridge?
    private var webSocketTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var sendDrainTask: Task<Void, Never>?
    private var eventContinuation: AsyncStream<GeminiLiveEvent>.Continuation?

    private var sendBuffer = BoundedFIFOSendBuffer<QueuedMessage>()
    private var sendSignalWaiter: CheckedContinuation<Void, Never>?
    private var setupCompleteWaiters: [UUID: CheckedContinuation<Bool, Never>] = [:]
    private var didEmitDisconnect: Bool = false

    public private(set) var isConnected: Bool = false
    public private(set) var isSocketOpen: Bool = false
    public private(set) var isSetupComplete: Bool = false
    public private(set) var lastResumptionHandle: String?

    public init(endpoint: String = OpenSkyDiveConstants.liveWebSocketEndpoint) {
        self.endpoint = endpoint
    }

    /// Opens the WebSocket, sends the initial `BidiGenerateContentSetup`, and returns an `AsyncStream` of server events.
    public func connect(
        apiKey: String,
        config: GeminiLiveSessionConfig
    ) async throws -> AsyncStream<GeminiLiveEvent> {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw GeminiLiveClientError.missingAPIKey
        }

        await disconnect(code: .normalClosure, reason: "Replacing session")

        guard var components = URLComponents(string: endpoint) else {
            throw GeminiLiveClientError.invalidEndpoint
        }
        var items = components.queryItems ?? []
        items.append(URLQueryItem(name: "key", value: trimmedKey))
        components.queryItems = items
        guard let url = components.url else {
            throw GeminiLiveClientError.invalidEndpoint
        }

        let sessionConfig = URLSessionConfiguration.default
        sessionConfig.waitsForConnectivity = false
        sessionConfig.timeoutIntervalForRequest = 30
        sessionConfig.timeoutIntervalForResource = 3600

        let bridge = WebSocketDelegateBridge(
            onOpen: { [weak self] in
                Task { [weak self] in
                    await self?.handleSocketDidOpen()
                }
            },
            onClose: { [weak self] code, reason in
                Task { [weak self] in
                    await self?.handleSocketDidClose(code: code, reason: reason)
                }
            }
        )

        let session = URLSession(configuration: sessionConfig, delegate: bridge, delegateQueue: nil)
        let wsTask = session.webSocketTask(with: url)
        wsTask.maximumMessageSize = 16 * 1024 * 1024

        let (stream, continuation) = AsyncStream<GeminiLiveEvent>.makeStream()
        self.delegateBridge = bridge
        self.urlSession = session
        self.webSocketTask = wsTask
        self.eventContinuation = continuation
        self.isConnected = true
        self.isSocketOpen = false
        self.isSetupComplete = false
        self.didEmitDisconnect = false
        self.failAllPendingSends(with: GeminiLiveClientError.notConnected)

        wsTask.resume()

        // Start dedicated FIFO send loop and receive loop before queueing setup so setupComplete is never missed.
        self.sendDrainTask = Task<Void, Never> { [weak self] in
            guard let self else { return }
            await self.runSendDrainLoop(task: wsTask)
        }
        self.receiveTask = Task<Void, Never> { [weak self] in
            guard let self else { return }
            await self.runReceiveLoop(task: wsTask)
        }

        try await sendMessage(config.makeSetupMessage(), lane: .control, requireSetupComplete: false)
        return stream
    }

    /// Suspends until `setupComplete` arrives, disconnect occurs, the task is cancelled, or `timeoutSeconds` elapses.
    public func waitForSetupComplete(timeoutSeconds: Double = 10.0) async -> Bool {
        if isSetupComplete { return true }
        if !isConnected || Task.isCancelled { return false }

        let clampedMs = max(100, Int((timeoutSeconds * 1000).rounded()))
        return await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                await self.registerSetupWaiter()
            }
            group.addTask {
                try? await Task.sleep(for: .milliseconds(clampedMs))
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
    }

    public func disconnect(
        code: URLSessionWebSocketTask.CloseCode = .normalClosure,
        reason: String = "Client closed"
    ) async {
        isConnected = false
        isSocketOpen = false
        isSetupComplete = false
        didEmitDisconnect = true

        resolveAllSetupWaiters(false)
        failAllPendingSends(with: GeminiLiveClientError.notConnected)
        wakeSendDrainLoop()

        sendDrainTask?.cancel()
        sendDrainTask = nil
        receiveTask?.cancel()
        receiveTask = nil

        if let task = webSocketTask {
            task.cancel(with: code, reason: reason.data(using: .utf8))
        }
        webSocketTask = nil

        urlSession?.invalidateAndCancel()
        urlSession = nil
        delegateBridge = nil

        eventContinuation?.finish()
        eventContinuation = nil
    }

    public func clearResumptionHandle() {
        lastResumptionHandle = nil
    }

    // MARK: - Outbound Messages (Strictly Serialized FIFO)

    /// Enqueues a 16kHz PCM audio chunk onto the bounded FIFO audio lane (non-blocking; drop-oldest on stall).
    public func enqueueAudioPCM16k(_ pcmData: Data) {
        guard !pcmData.isEmpty, isConnected, isSetupComplete else { return }
        let msg = BidiClientMessage(
            realtimeInput: BidiGenerateContentRealtimeInput(
                audio: BidiBlob(mimeType: OpenSkyDiveConstants.inputAudioMimeType, rawData: pcmData)
            )
        )
        guard let text = try? encodeMessageText(msg) else { return }
        enqueueIntoSendBuffer(QueuedMessage(id: nil, text: text, completion: nil), lane: .audio)
    }

    /// Enqueues a JPEG video frame onto the bounded FIFO video lane (non-blocking; drop-oldest on stall).
    public func enqueueVideoJPEG(_ jpegData: Data) {
        guard !jpegData.isEmpty, isConnected, isSetupComplete else { return }
        let msg = BidiClientMessage(
            realtimeInput: BidiGenerateContentRealtimeInput(
                video: BidiBlob(mimeType: OpenSkyDiveConstants.videoMimeType, rawData: jpegData)
            )
        )
        guard let text = try? encodeMessageText(msg) else { return }
        enqueueIntoSendBuffer(QueuedMessage(id: nil, text: text, completion: nil), lane: .video)
    }

    public func sendAudioPCM16k(_ pcmData: Data) async throws {
        guard !pcmData.isEmpty else { return }
        let msg = BidiClientMessage(
            realtimeInput: BidiGenerateContentRealtimeInput(
                audio: BidiBlob(mimeType: OpenSkyDiveConstants.inputAudioMimeType, rawData: pcmData)
            )
        )
        try await sendMessage(msg, lane: .audio, requireSetupComplete: true)
    }

    public func sendAudioStreamEnd() async throws {
        let msg = BidiClientMessage(
            realtimeInput: BidiGenerateContentRealtimeInput(audioStreamEnd: true)
        )
        try await sendMessage(msg, lane: .control, requireSetupComplete: true)
    }

    public func sendVideoJPEG(_ jpegData: Data) async throws {
        guard !jpegData.isEmpty else { return }
        let msg = BidiClientMessage(
            realtimeInput: BidiGenerateContentRealtimeInput(
                video: BidiBlob(mimeType: OpenSkyDiveConstants.videoMimeType, rawData: jpegData)
            )
        )
        try await sendMessage(msg, lane: .video, requireSetupComplete: true)
    }

    public func sendText(_ text: String) async throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let msg = BidiClientMessage(
            realtimeInput: BidiGenerateContentRealtimeInput(text: trimmed)
        )
        try await sendMessage(msg, lane: .control, requireSetupComplete: true)
    }

    public func sendClientContent(role: String = "user", text: String, turnComplete: Bool) async throws {
        let msg = BidiClientMessage(
            clientContent: BidiGenerateContentClientContent(
                turns: [BidiContent(role: role, parts: [BidiPart(text: text)])],
                turnComplete: turnComplete
            )
        )
        try await sendMessage(msg, lane: .control, requireSetupComplete: true)
    }

    public func sendToolResponse(responses: [GeminiFunctionResponse]) async throws {
        guard !responses.isEmpty else { return }
        let msg = BidiClientMessage(
            toolResponse: BidiGenerateContentToolResponse(functionResponses: responses)
        )
        try await sendMessage(msg, lane: .control, requireSetupComplete: true)
    }

    public func sendContextUpdate(systemInstruction: String?, tools: [GeminiTool]?) async throws {
        let instructionContent = systemInstruction.map {
            BidiContent(parts: [BidiPart(text: $0)])
        }
        let toolsPayload = tools.map { BidiContextUpdateTools(tools: $0) }
        let msg = BidiClientMessage(
            contextUpdate: BidiGenerateContentContextUpdate(
                systemInstruction: instructionContent,
                tools: toolsPayload
            )
        )
        try await sendMessage(msg, lane: .control, requireSetupComplete: true)
    }

    public func sendMessage(
        _ message: BidiClientMessage,
        lane: OutboundFrameLane = .control,
        requireSetupComplete: Bool = false
    ) async throws {
        guard webSocketTask != nil, isConnected else {
            throw GeminiLiveClientError.notConnected
        }
        if requireSetupComplete && !isSetupComplete {
            throw GeminiLiveClientError.setupIncomplete
        }
        let text = try encodeMessageText(message)
        try Task.checkCancellation()
        let messageID = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    cont.resume(throwing: CancellationError())
                    return
                }
                guard webSocketTask != nil, isConnected else {
                    cont.resume(throwing: GeminiLiveClientError.notConnected)
                    return
                }
                enqueueIntoSendBuffer(QueuedMessage(id: messageID, text: text, completion: cont), lane: lane)
            }
        } onCancel: {
            Task {
                await self.cancelPendingSend(id: messageID)
            }
        }
    }

    // MARK: - Internal Send Drain & Socket Lifecycle

    private func encodeMessageText(_ message: BidiClientMessage) throws -> String {
        let data: Data
        do {
            data = try encoder.encode(message)
        } catch {
            throw GeminiLiveClientError.encodingFailed(error.localizedDescription)
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw GeminiLiveClientError.encodingFailed("Non-UTF8 JSON output")
        }
        return text
    }

    private func runSendDrainLoop(task: URLSessionWebSocketTask) async {
        while !Task.isCancelled {
            guard let next = sendBuffer.popNext() else {
                await waitForSendSignal()
                continue
            }
            guard isConnected, webSocketTask === task else {
                next.payload.completion?.resume(throwing: GeminiLiveClientError.notConnected)
                break
            }
            do {
                try await task.send(.string(next.payload.text))
                next.payload.completion?.resume()
            } catch {
                next.payload.completion?.resume(throwing: error)
                if !Task.isCancelled && webSocketTask === task {
                    Self.logger.error("WebSocket send error: \(error.localizedDescription, privacy: .public)")
                    eventContinuation?.yield(.error(error.localizedDescription))
                }
            }
        }
    }

    private func enqueueIntoSendBuffer(_ queued: QueuedMessage, lane: OutboundFrameLane) {
        let dropped = sendBuffer.enqueue(queued, lane: lane)
        for evicted in dropped {
            evicted.payload.completion?.resume(throwing: GeminiLiveClientError.frameDropped)
        }
        wakeSendDrainLoop()
    }

    private func cancelPendingSend(id: UUID) {
        if let removed = sendBuffer.removeFirst(where: { $0.payload.id == id }) {
            removed.payload.completion?.resume(throwing: CancellationError())
        }
    }

    private func waitForSendSignal() async {
        await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                if !sendBuffer.isEmpty || Task.isCancelled || !isConnected {
                    cont.resume()
                } else {
                    sendSignalWaiter = cont
                }
            }
        } onCancel: {
            Task {
                await self.wakeSendDrainLoop()
            }
        }
    }

    private func wakeSendDrainLoop() {
        if let waiter = sendSignalWaiter {
            sendSignalWaiter = nil
            waiter.resume()
        }
    }

    private func failAllPendingSends(with error: Error) {
        while let next = sendBuffer.popNext() {
            next.payload.completion?.resume(throwing: error)
        }
    }

    private func registerSetupWaiter() async -> Bool {
        if isSetupComplete { return true }
        if !isConnected || Task.isCancelled { return false }

        let waiterID = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
                if isSetupComplete {
                    cont.resume(returning: true)
                } else if !isConnected || Task.isCancelled {
                    cont.resume(returning: false)
                } else {
                    setupCompleteWaiters[waiterID] = cont
                }
            }
        } onCancel: {
            Task {
                await self.cancelSetupWaiter(id: waiterID)
            }
        }
    }

    private func cancelSetupWaiter(id: UUID) {
        if let waiter = setupCompleteWaiters.removeValue(forKey: id) {
            waiter.resume(returning: false)
        }
    }

    private func resolveAllSetupWaiters(_ value: Bool) {
        let pending = Array(setupCompleteWaiters.values)
        setupCompleteWaiters.removeAll()
        for waiter in pending {
            waiter.resume(returning: value)
        }
    }

    // MARK: - Internal Deterministic Test Hooks (`@testable import`)

    internal func configureForTesting(
        isConnected: Bool,
        isSetupComplete: Bool,
        maxAudioFrames: Int = 24,
        maxVideoFrames: Int = 2
    ) {
        failAllPendingSends(with: GeminiLiveClientError.notConnected)
        resolveAllSetupWaiters(false)
        self.isConnected = isConnected
        self.isSetupComplete = isSetupComplete
        self.sendBuffer = BoundedFIFOSendBuffer<QueuedMessage>(
            maxAudioFrames: maxAudioFrames,
            maxVideoFrames: maxVideoFrames
        )
    }

    internal func simulateSetupCompleteForTesting() {
        isSetupComplete = true
        resolveAllSetupWaiters(true)
    }

    internal func pendingSetupWaiterCountForTesting() -> Int {
        setupCompleteWaiters.count
    }

    internal func enqueueTrackedMessageForTesting(text: String, lane: OutboundFrameLane) async throws {
        guard isConnected else { throw GeminiLiveClientError.notConnected }
        try Task.checkCancellation()
        let messageID = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    cont.resume(throwing: CancellationError())
                    return
                }
                guard isConnected else {
                    cont.resume(throwing: GeminiLiveClientError.notConnected)
                    return
                }
                enqueueIntoSendBuffer(QueuedMessage(id: messageID, text: text, completion: cont), lane: lane)
            }
        } onCancel: {
            Task {
                await self.cancelPendingSend(id: messageID)
            }
        }
    }

    internal func drainAllQueuedForTesting() -> [(OutboundFrameLane, String)] {
        var popped: [(OutboundFrameLane, String)] = []
        while let next = sendBuffer.popNext() {
            popped.append((next.lane, next.payload.text))
            next.payload.completion?.resume()
        }
        return popped
    }

    private func handleSocketDidOpen() {
        guard isConnected else { return }
        isSocketOpen = true
        eventContinuation?.yield(.connected)
    }

    private func handleSocketDidClose(code: URLSessionWebSocketTask.CloseCode, reason: String?) {
        let codeVal = code != .invalid ? code.rawValue : nil
        emitDisconnectIfNeeded(code: codeVal, reason: reason)
    }

    private func emitDisconnectIfNeeded(code: Int?, reason: String?) {
        guard !didEmitDisconnect else { return }
        didEmitDisconnect = true
        isConnected = false
        isSocketOpen = false
        isSetupComplete = false
        resolveAllSetupWaiters(false)
        failAllPendingSends(with: GeminiLiveClientError.notConnected)
        wakeSendDrainLoop()
        eventContinuation?.yield(.disconnected(code: code, reason: reason))
        eventContinuation?.finish()
    }

    // MARK: - Receive Loop

    private func runReceiveLoop(task: URLSessionWebSocketTask) async {
        while !Task.isCancelled {
            do {
                let wsMessage = try await task.receive()
                let payloadData: Data
                switch wsMessage {
                case .string(let text):
                    guard let d = text.data(using: .utf8) else { continue }
                    payloadData = d
                case .data(let data):
                    payloadData = data
                @unknown default:
                    continue
                }
                handleRawServerPayload(payloadData)
            } catch {
                if Task.isCancelled { break }
                let closeCode = task.closeCode != .invalid ? task.closeCode.rawValue : nil
                let reason = task.closeReason.flatMap { String(data: $0, encoding: .utf8) }
                let detail = reason?.isEmpty == false ? reason! : error.localizedDescription
                Self.logger.warning("Gemini Live WS disconnected (code=\(closeCode ?? -1)): \(detail, privacy: .public)")
                emitDisconnectIfNeeded(code: closeCode, reason: detail)
                break
            }
        }
    }

    private func handleRawServerPayload(_ data: Data) {
        let message: BidiServerMessage
        do {
            message = try decoder.decode(BidiServerMessage.self, from: data)
        } catch {
            let preview = String(data: data.prefix(240), encoding: .utf8) ?? "<binary \(data.count)B>"
            Self.logger.error("Failed to decode BidiServerMessage: \(error.localizedDescription, privacy: .public) | payload=\(preview, privacy: .public)")
            eventContinuation?.yield(.error(L10n.t(
                "Gemini 响应解码失败：\(error.localizedDescription)",
                "Failed to decode Gemini Live server message: \(error.localizedDescription)"
            )))
            return
        }

        if let serverError = message.error {
            let errText = serverError.message ?? serverError.status ?? "Server error (\(serverError.code ?? -1))"
            Self.logger.error("Gemini Live server error: \(errText, privacy: .public)")
            eventContinuation?.yield(.error(errText))
        }

        if message.setupComplete != nil {
            isSetupComplete = true
            resolveAllSetupWaiters(true)
            eventContinuation?.yield(.setupComplete)
        }

        if let update = message.sessionResumptionUpdate {
            let resumable = update.resumable ?? false
            if resumable, let handle = update.newHandle, !handle.isEmpty {
                lastResumptionHandle = handle
                eventContinuation?.yield(.sessionResumption(handle: handle, resumable: true))
            } else {
                eventContinuation?.yield(.sessionResumption(handle: update.newHandle ?? "", resumable: false))
            }
        }

        if let goAway = message.goAway {
            eventContinuation?.yield(.goAway(timeLeft: goAway.timeLeft ?? "unknown"))
        }

        if let usage = message.usageMetadata {
            eventContinuation?.yield(.usage(usage))
        }

        if let toolCall = message.toolCall, !toolCall.functionCalls.isEmpty {
            eventContinuation?.yield(.toolCalls(toolCall.functionCalls))
        }

        if let cancellation = message.toolCallCancellation, !cancellation.ids.isEmpty {
            eventContinuation?.yield(.toolCallCancellation(cancellation.ids))
        }

        if let sc = message.serverContent {
            // Always process ALL parts and fields in a single server event.
            if sc.interrupted == true {
                eventContinuation?.yield(.interrupted)
            }

            if let parts = sc.modelTurn?.parts {
                for part in parts {
                    if let inline = part.inlineData,
                       inline.mimeType.lowercased().hasPrefix("audio/pcm"),
                       let pcm = Data(base64Encoded: inline.data),
                       !pcm.isEmpty {
                        eventContinuation?.yield(.audioPCM24k(pcm))
                    } else if let text = part.text, !text.isEmpty, part.thought != true {
                        eventContinuation?.yield(.modelText(text))
                    }
                }
            }

            if let interim = sc.interimInputTranscription?.text, !interim.isEmpty {
                eventContinuation?.yield(.inputTranscript(interim, isInterim: true))
            }
            if let input = sc.inputTranscription?.text, !input.isEmpty {
                eventContinuation?.yield(.inputTranscript(input, isInterim: false))
            }
            if let output = sc.outputTranscription?.text, !output.isEmpty {
                eventContinuation?.yield(.outputTranscript(output))
            }

            if sc.generationComplete == true {
                eventContinuation?.yield(.generationComplete)
            }
            if sc.turnComplete == true || sc.interactionStatus != nil {
                eventContinuation?.yield(.turnComplete(interactionStatus: sc.interactionStatus))
            }
        }
    }
}
