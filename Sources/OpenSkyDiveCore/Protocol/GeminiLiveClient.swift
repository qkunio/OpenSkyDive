import Foundation

public enum GeminiLiveEvent: Sendable {
    case connected
    case setupComplete
    case audioPCM24k(Data)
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

public enum GeminiLiveClientError: Error, Sendable, LocalizedError {
    case invalidEndpoint
    case missingAPIKey
    case notConnected
    case encodingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint: return L10n.t("无效的 Gemini Live WebSocket 地址。", "Invalid Gemini Live WebSocket endpoint URL.")
        case .missingAPIKey: return L10n.t("请先配置 GEMINI_API_KEY。", "GEMINI_API_KEY is not configured.")
        case .notConnected: return L10n.t("Gemini Live 实时会话尚未连接。", "Gemini Live WebSocket session is not connected.")
        case .encodingFailed(let msg): return L10n.t("Gemini Live 消息编码失败：\(msg)", "Failed to encode Gemini Live wire payload: \(msg)")
        }
    }
}

/// Raw `v1beta` `BidiGenerateContent` WebSocket client for `models/gemini-4-live`.
public actor GeminiLiveClient {
    private let endpoint: String
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    private var urlSession: URLSession?
    private var webSocketTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var eventContinuation: AsyncStream<GeminiLiveEvent>.Continuation?

    public private(set) var isConnected: Bool = false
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

        let session = URLSession(configuration: sessionConfig)
        let wsTask = session.webSocketTask(with: url)
        // Default 1MB limit can be exceeded by large multimodal server events; raise to 16MB.
        wsTask.maximumMessageSize = 16 * 1024 * 1024

        let (stream, continuation) = AsyncStream<GeminiLiveEvent>.makeStream()
        self.urlSession = session
        self.webSocketTask = wsTask
        self.eventContinuation = continuation
        self.isConnected = true

        wsTask.resume()
        continuation.yield(.connected)

        // Start receive loop before sending setup so setupComplete is never missed.
        self.receiveTask = Task<Void, Never> { [weak self] in
            guard let self else { return }
            await self.runReceiveLoop(task: wsTask)
        }

        try await sendMessage(config.makeSetupMessage())
        return stream
    }

    public func disconnect(
        code: URLSessionWebSocketTask.CloseCode = .normalClosure,
        reason: String = "Client closed"
    ) async {
        isConnected = false
        receiveTask?.cancel()
        receiveTask = nil

        if let task = webSocketTask {
            task.cancel(with: code, reason: reason.data(using: .utf8))
        }
        webSocketTask = nil

        urlSession?.invalidateAndCancel()
        urlSession = nil

        eventContinuation?.finish()
        eventContinuation = nil
    }

    public func clearResumptionHandle() {
        lastResumptionHandle = nil
    }

    // MARK: - Outbound Messages

    public func sendAudioPCM16k(_ pcmData: Data) async throws {
        guard !pcmData.isEmpty else { return }
        let msg = BidiClientMessage(
            realtimeInput: BidiGenerateContentRealtimeInput(
                audio: BidiBlob(mimeType: OpenSkyDiveConstants.inputAudioMimeType, rawData: pcmData)
            )
        )
        try await sendMessage(msg)
    }

    public func sendAudioStreamEnd() async throws {
        let msg = BidiClientMessage(
            realtimeInput: BidiGenerateContentRealtimeInput(audioStreamEnd: true)
        )
        try await sendMessage(msg)
    }

    public func sendVideoJPEG(_ jpegData: Data) async throws {
        guard !jpegData.isEmpty else { return }
        let msg = BidiClientMessage(
            realtimeInput: BidiGenerateContentRealtimeInput(
                video: BidiBlob(mimeType: OpenSkyDiveConstants.videoMimeType, rawData: jpegData)
            )
        )
        try await sendMessage(msg)
    }

    public func sendText(_ text: String) async throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let msg = BidiClientMessage(
            realtimeInput: BidiGenerateContentRealtimeInput(text: trimmed)
        )
        try await sendMessage(msg)
    }

    public func sendClientContent(role: String = "user", text: String, turnComplete: Bool) async throws {
        let msg = BidiClientMessage(
            clientContent: BidiGenerateContentClientContent(
                turns: [BidiContent(role: role, parts: [BidiPart(text: text)])],
                turnComplete: turnComplete
            )
        )
        try await sendMessage(msg)
    }

    public func sendToolResponse(responses: [GeminiFunctionResponse]) async throws {
        guard !responses.isEmpty else { return }
        let msg = BidiClientMessage(
            toolResponse: BidiGenerateContentToolResponse(functionResponses: responses)
        )
        try await sendMessage(msg)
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
        try await sendMessage(msg)
    }

    public func sendMessage(_ message: BidiClientMessage) async throws {
        guard let wsTask = webSocketTask, isConnected else {
            throw GeminiLiveClientError.notConnected
        }
        let data: Data
        do {
            data = try encoder.encode(message)
        } catch {
            throw GeminiLiveClientError.encodingFailed(error.localizedDescription)
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw GeminiLiveClientError.encodingFailed("Non-UTF8 JSON output")
        }
        try await wsTask.send(.string(text))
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
                isConnected = false
                eventContinuation?.yield(.disconnected(code: closeCode, reason: detail))
                eventContinuation?.finish()
                break
            }
        }
    }

    private func handleRawServerPayload(_ data: Data) {
        guard let message = try? decoder.decode(BidiServerMessage.self, from: data) else {
            return
        }

        if message.setupComplete != nil {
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
