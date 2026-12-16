import Foundation
import Testing
@testable import OpenSkyDiveCore

@Suite("Gemini 4 Live Wire Protocol")
struct GeminiLiveProtocolTests {

    private func encodeToDictionary<T: Encodable>(_ value: T) throws -> [String: Any] {
        let data = try JSONEncoder().encode(value)
        let obj = try JSONSerialization.jsonObject(with: data)
        return try #require(obj as? [String: Any])
    }

    @Test("BidiGenerateContentSetup encodes exact Gemini 4 Live schema for Fastest (MINIMAL) unified Act mode with 34 tools, tuned VAD, & proactiveVideo default false")
    func setupMessageFastestUnifiedAct() throws {
        let config = GeminiLiveSessionConfig(
            mode: .act,
            reasoningTier: .fastest,
            voice: .kore,
            responseStyle: .cardsAndVoice,
            customInstructions: "Use Apple Mail for email. Always ask before sending."
        )
        #expect(config.proactiveVideo == false)
        #expect(config.vadPrefixPaddingMs == 250)
        #expect(config.vadSilenceDurationMs == 750)
        let message = config.makeSetupMessage()
        let root = try encodeToDictionary(message)

        // Exactly one top-level key: "setup"
        #expect(Array(root.keys) == ["setup"])
        let setup = try #require(root["setup"] as? [String: Any])
        #expect(setup["model"] as? String == "models/gemini-4-live")

        let genConfig = try #require(setup["generationConfig"] as? [String: Any])
        #expect(genConfig["responseModalities"] as? [String] == ["AUDIO"])
        #expect(genConfig["mediaResolution"] as? String == "MEDIA_RESOLUTION_HIGH")

        let thinking = try #require(genConfig["thinkingConfig"] as? [String: Any])
        #expect(thinking["thinkingLevel"] as? String == "MINIMAL")

        let speech = try #require(genConfig["speechConfig"] as? [String: Any])
        let voiceCfg = try #require(speech["voiceConfig"] as? [String: Any])
        let prebuilt = try #require(voiceCfg["prebuiltVoiceConfig"] as? [String: Any])
        #expect(prebuilt["voiceName"] as? String == "Kore")

        // Custom instructions & native macOS tools injected into systemInstruction
        let sysInst = try #require(setup["systemInstruction"] as? [String: Any])
        let sysParts = try #require(sysInst["parts"] as? [[String: Any]])
        let promptText = try #require(sysParts.first?["text"] as? String)
        #expect(promptText.contains("Use Apple Mail for email. Always ask before sending."))
        #expect(promptText.contains("overlay_text_card"))
        #expect(promptText.contains("open_application"))
        #expect(promptText.contains("request_confirmation"))

        // Explicit bilingual SystemPrompts checks (zero global state mutation)
        let zhPrompt = SystemPrompts.instruction(for: .act, tier: .fastest, responseStyle: .cardsAndVoice, customInstructions: "优先使用苹果邮件", language: .zh)
        #expect(zhPrompt.contains("简体中文"))
        #expect(zhPrompt.contains("优先使用苹果邮件"))
        #expect(zhPrompt.contains("open_application"))
        #expect(zhPrompt.contains("省略 `bg_color` 和 `text_color`"))
        #expect(zhPrompt.contains("复用同一个 `id`"))
        let enPrompt = SystemPrompts.instruction(for: .act, tier: .fastest, responseStyle: .cardsOnly, customInstructions: "Use Apple Mail", language: .en)
        #expect(enPrompt.contains("Visual Cards Only"))
        #expect(enPrompt.contains("Use Apple Mail"))
        #expect(enPrompt.contains("OMIT `bg_color` and `text_color` by default"))
        #expect(enPrompt.contains("Reuse the same `id`"))

        // Tuned VAD parameters
        let rtInputCfg = try #require(setup["realtimeInputConfig"] as? [String: Any])
        let autoVAD = try #require(rtInputCfg["automaticActivityDetection"] as? [String: Any])
        #expect(autoVAD["prefixPaddingMs"] as? Int == 250)
        #expect(autoVAD["silenceDurationMs"] as? Int == 750)

        // Proactivity (proactiveVideo defaults false!), compression, session resumption & transcriptions
        let proactivity = try #require(setup["proactivity"] as? [String: Any])
        #expect(proactivity["proactiveAudio"] as? Bool == true)
        #expect(proactivity["proactiveVideo"] as? Bool == false)
        #expect(setup["contextWindowCompression"] != nil)
        #expect(setup["sessionResumption"] != nil)
        #expect(setup["inputAudioTranscription"] != nil)
        #expect(setup["outputAudioTranscription"] != nil)

        // Unified Tools: 16 desktop CU + 6 native macOS + 8 Skydive overlays + 2 camera + 2 HITL = 34 declarations
        let tools = try #require(setup["tools"] as? [[String: Any]])
        #expect(tools.count == 1)
        let decls = try #require(tools[0]["functionDeclarations"] as? [[String: Any]])
        #expect(decls.count == 34)
        let declNames = Set(decls.compactMap { $0["name"] as? String })
        #expect(!declNames.contains("take_screenshot"))
        #expect(declNames.contains("open_application"))
        #expect(declNames.contains("get_active_window_context"))
        #expect(declNames.contains("clipboard_get"))
        #expect(declNames.contains("clipboard_set"))
        #expect(declNames.contains("run_applescript"))
        #expect(declNames.contains("run_shortcut"))
        #expect(declNames.contains("overlay_text_card"))
        #expect(declNames.contains("overlay_arrow"))
        #expect(declNames.contains("overlay_circle_highlight"))
        #expect(declNames.contains("overlay_checklist"))
        #expect(declNames.contains("overlay_check_item"))
        #expect(declNames.contains("overlay_sketch"))
        #expect(declNames.contains("overlay_badge_label"))
        #expect(declNames.contains("overlay_clear"))
        #expect(declNames.contains("open_camera_preview"))
        #expect(declNames.contains("close_camera_preview"))
        #expect(declNames.contains("request_confirmation"))
        #expect(declNames.contains("yield_to_user"))
    }

    @Test("BidiGenerateContentSetup encodes Default (LOW) and Fastest (MINIMAL) ModelSpeed tiers cleanly without unsupported nativeCU")
    func setupMessageDefaultAndFastestTiers() throws {
        #expect(ModelSpeed.allCases == [.default, .fastest])

        // Default tier -> LOW thinking + 34 unified declarations + opt-in proactiveVideo
        let defaultConfig = GeminiLiveSessionConfig(
            mode: .act,
            reasoningTier: .default,
            voice: .zephyr,
            responseStyle: .cardsOnly,
            customInstructions: "Prefer Dark Mode.",
            proactiveVideo: true
        )
        let defaultRoot = try encodeToDictionary(defaultConfig.makeSetupMessage())
        let defaultSetup = try #require(defaultRoot["setup"] as? [String: Any])
        let defaultGen = try #require(defaultSetup["generationConfig"] as? [String: Any])
        let defaultThinking = try #require(defaultGen["thinkingConfig"] as? [String: Any])
        #expect(defaultThinking["thinkingLevel"] as? String == "LOW")
        let defaultProactivity = try #require(defaultSetup["proactivity"] as? [String: Any])
        #expect(defaultProactivity["proactiveVideo"] as? Bool == true)
        let defaultSys = try #require(defaultSetup["systemInstruction"] as? [String: Any])
        let defaultParts = try #require(defaultSys["parts"] as? [[String: Any]])
        let defaultPrompt = try #require(defaultParts.first?["text"] as? String)
        #expect(defaultPrompt.contains("Visual Cards Only") || defaultPrompt.contains("仅画面卡片"))
        #expect(defaultPrompt.contains("Prefer Dark Mode."))
        let tools = try #require(defaultSetup["tools"] as? [[String: Any]])
        #expect(tools[0]["computerUse"] == nil)
        let decls = try #require(tools[0]["functionDeclarations"] as? [[String: Any]])
        #expect(decls.count == 34)
    }

    @Test("realtimeInput encodes audio, video, text, and audioStreamEnd without deprecated mediaChunks")
    func realtimeInputWireFormat() throws {
        let fakeAudio = Data([0x01, 0x02, 0x03, 0x04])
        let audioMsg = BidiClientMessage(
            realtimeInput: BidiGenerateContentRealtimeInput(
                audio: BidiBlob(mimeType: OpenSkyDiveConstants.inputAudioMimeType, rawData: fakeAudio)
            )
        )
        let audioRoot = try encodeToDictionary(audioMsg)
        #expect(Array(audioRoot.keys) == ["realtimeInput"])
        let audioRT = try #require(audioRoot["realtimeInput"] as? [String: Any])
        #expect(audioRT["mediaChunks"] == nil)
        let audioBlob = try #require(audioRT["audio"] as? [String: Any])
        #expect(audioBlob["mimeType"] as? String == "audio/pcm;rate=16000")
        #expect(audioBlob["data"] as? String == fakeAudio.base64EncodedString())

        let fakeJPEG = Data([0xFF, 0xD8, 0xFF, 0xD9])
        let videoMsg = BidiClientMessage(
            realtimeInput: BidiGenerateContentRealtimeInput(
                video: BidiBlob(mimeType: OpenSkyDiveConstants.videoMimeType, rawData: fakeJPEG)
            )
        )
        let videoRoot = try encodeToDictionary(videoMsg)
        let videoRT = try #require(videoRoot["realtimeInput"] as? [String: Any])
        let videoBlob = try #require(videoRT["video"] as? [String: Any])
        #expect(videoBlob["mimeType"] as? String == "image/jpeg")
        #expect(videoBlob["data"] as? String == fakeJPEG.base64EncodedString())

        let endMsg = BidiClientMessage(realtimeInput: BidiGenerateContentRealtimeInput(audioStreamEnd: true))
        let endRoot = try encodeToDictionary(endMsg)
        let endRT = try #require(endRoot["realtimeInput"] as? [String: Any])
        #expect(endRT["audioStreamEnd"] as? Bool == true)
    }

    @Test("toolResponse includes scheduling in Fastest (MINIMAL), omits scheduling in Default (LOW), and encodes multimodal JPEG parts")
    func toolResponseSchedulingAndMultimodalParts() throws {
        #expect(ModelSpeed.fastest.supportsToolResponseScheduling == true)
        #expect(ModelSpeed.default.supportsToolResponseScheduling == false)
        #expect(ModelSpeed.fastest.usesInteractionStatusLifecycle == false)
        #expect(ModelSpeed.default.usesInteractionStatusLifecycle == true)

        let postActionJPEG = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0xFF, 0xD9])
        let part = GeminiFunctionResponsePart(
            inlineData: BidiBlob(mimeType: "image/jpeg", rawData: postActionJPEG)
        )

        // MINIMAL / Fastest mode: scheduling present
        let fastResp = GeminiFunctionResponse(
            id: "call_1",
            name: "click",
            response: ["status": .string("ok"), "executed": .bool(true)],
            parts: [part],
            scheduling: ModelSpeed.fastest.supportsToolResponseScheduling ? .whenIdle : nil
        )
        let fastRoot = try encodeToDictionary(
            BidiClientMessage(toolResponse: BidiGenerateContentToolResponse(functionResponses: [fastResp]))
        )
        let fastTR = try #require(fastRoot["toolResponse"] as? [String: Any])
        let fastList = try #require(fastTR["functionResponses"] as? [[String: Any]])
        #expect(fastList[0]["scheduling"] as? String == "WHEN_IDLE")
        let fastParts = try #require(fastList[0]["parts"] as? [[String: Any]])
        let fastInline = try #require(fastParts[0]["inlineData"] as? [String: Any])
        #expect(fastInline["mimeType"] as? String == "image/jpeg")
        #expect(fastInline["data"] as? String == postActionJPEG.base64EncodedString())

        // LOW / Default mode: scheduling MUST be omitted
        let defaultResp = GeminiFunctionResponse(
            id: "call_2",
            name: "click",
            response: ["status": .string("ok"), "executed": .bool(true)],
            parts: [part],
            scheduling: ModelSpeed.default.supportsToolResponseScheduling ? .whenIdle : nil
        )
        let defaultRoot = try encodeToDictionary(
            BidiClientMessage(toolResponse: BidiGenerateContentToolResponse(functionResponses: [defaultResp]))
        )
        let defaultTR = try #require(defaultRoot["toolResponse"] as? [String: Any])
        let defaultList = try #require(defaultTR["functionResponses"] as? [[String: Any]])
        #expect(defaultList[0]["scheduling"] == nil)
        #expect(defaultList[0]["parts"] != nil)
    }

    @Test("contextUpdate encodes Act -> Guide (8 Skydive overlays + 2 camera) -> Voice (empty tools array) cleanly")
    func contextUpdateModeSwaps() throws {
        // Guide mode: 8 Skydive overlay tools + 2 camera tools = 10 declarations (zero desktop actuation!)
        let guideTools = GeminiToolCatalog.tools(for: .guide, tier: .fastest)
        let guideMsg = BidiClientMessage(
            contextUpdate: BidiGenerateContentContextUpdate(
                systemInstruction: BidiContent(parts: [BidiPart(text: SystemPrompts.instruction(for: .guide, tier: .fastest))]),
                tools: BidiContextUpdateTools(tools: guideTools)
            )
        )
        let guideRoot = try encodeToDictionary(guideMsg)
        #expect(Array(guideRoot.keys) == ["contextUpdate"])
        let guideCU = try #require(guideRoot["contextUpdate"] as? [String: Any])
        let guideToolsObj = try #require(guideCU["tools"] as? [String: Any])
        let guideToolList = try #require(guideToolsObj["tools"] as? [[String: Any]])
        let guideDecls = try #require(guideToolList[0]["functionDeclarations"] as? [[String: Any]])
        let guideNames = Set(guideDecls.compactMap { $0["name"] as? String })
        #expect(guideDecls.count == 10)
        #expect(guideNames == [
            "overlay_text_card", "overlay_arrow", "overlay_circle_highlight",
            "overlay_checklist", "overlay_check_item", "overlay_sketch",
            "overlay_badge_label", "overlay_clear",
            "open_camera_preview", "close_camera_preview"
        ])
        #expect(!guideNames.contains("click"))

        // Voice mode: tools.tools MUST be explicit empty array [] to clear active tools mid-session
        let voiceTools = GeminiToolCatalog.tools(for: .voice, tier: .fastest)
        #expect(voiceTools.isEmpty)
        let voiceMsg = BidiClientMessage(
            contextUpdate: BidiGenerateContentContextUpdate(
                systemInstruction: BidiContent(parts: [BidiPart(text: SystemPrompts.instruction(for: .voice, tier: .fastest))]),
                tools: BidiContextUpdateTools(tools: voiceTools)
            )
        )
        let voiceRoot = try encodeToDictionary(voiceMsg)
        let voiceCU = try #require(voiceRoot["contextUpdate"] as? [String: Any])
        let voiceToolsObj = try #require(voiceCU["tools"] as? [String: Any])
        let voiceToolList = try #require(voiceToolsObj["tools"] as? [Any])
        #expect(voiceToolList.isEmpty)
    }

    @Test("Decodes BidiServerMessage variants including setupComplete, toolCall with safety_decision, serverContent, cancellation, goAway")
    func serverMessageDecoding() throws {
        let decoder = JSONDecoder()

        let setupJSON = #"{"setupComplete":{}}"#
        let setupMsg = try decoder.decode(BidiServerMessage.self, from: Data(setupJSON.utf8))
        #expect(setupMsg.setupComplete != nil)

        let toolCallJSON = #"""
        {
          "toolCall": {
            "functionCalls": [{
              "id": "fc_99",
              "name": "click",
              "args": {
                "x": 750,
                "y": 750,
                "intent": "Click Save Document",
                "safety_decision": {
                  "decision": "require_confirmation",
                  "explanation": "Final action modifies files."
                }
              }
            }]
          }
        }
        """#
        let tcMsg = try decoder.decode(BidiServerMessage.self, from: Data(toolCallJSON.utf8))
        let call = try #require(tcMsg.toolCall?.functionCalls.first)
        #expect(call.id == "fc_99")
        #expect(call.name == "click")
        let safety = ComputerUseAction.extractSafetyDecision(from: call.args ?? [:])
        #expect(safety?.requiresConfirmation == true)
        #expect(safety?.explanation == "Final action modifies files.")

        let serverContentJSON = #"""
        {
          "serverContent": {
            "interrupted": false,
            "turnComplete": true,
            "interactionStatus": "IDLE",
            "outputTranscription": { "text": "Done." },
            "modelTurn": {
              "parts": [
                { "inlineData": { "mimeType": "audio/pcm;rate=24000", "data": "AAAA" } }
              ]
            }
          }
        }
        """#
        let scMsg = try decoder.decode(BidiServerMessage.self, from: Data(serverContentJSON.utf8))
        #expect(scMsg.serverContent?.turnComplete == true)
        #expect(scMsg.serverContent?.interactionStatus == .idle)
        #expect(scMsg.serverContent?.outputTranscription?.text == "Done.")
        #expect(scMsg.serverContent?.modelTurn?.parts.first?.inlineData?.mimeType == "audio/pcm;rate=24000")

        let cancelJSON = #"{"toolCallCancellation":{"ids":["fc_99"]},"goAway":{"timeLeft":"45s"},"sessionResumptionUpdate":{"newHandle":"h_abc","resumable":true}}"#
        let miscMsg = try decoder.decode(BidiServerMessage.self, from: Data(cancelJSON.utf8))
        #expect(miscMsg.toolCallCancellation?.ids == ["fc_99"])
        #expect(miscMsg.goAway?.timeLeft == "45s")
        #expect(miscMsg.sessionResumptionUpdate?.newHandle == "h_abc")
        #expect(miscMsg.sessionResumptionUpdate?.resumable == true)
    }

    @Test("Resiliently decodes unknown GeminiInteractionStatus values and server error envelopes without dropping the frame")
    func resilientInteractionStatusAndErrorDecoding() throws {
        let decoder = JSONDecoder()

        let futureStatusJSON = #"""
        {
          "serverContent": {
            "turnComplete": false,
            "interactionStatus": "PAUSED_BY_SERVER_V2",
            "modelTurn": {
              "parts": [
                { "text": "thinking internally", "thought": true },
                { "text": "Opening Finder now.", "thought": false }
              ]
            }
          }
        }
        """#
        let msg = try decoder.decode(BidiServerMessage.self, from: Data(futureStatusJSON.utf8))
        #expect(msg.serverContent?.interactionStatus == .unknown("PAUSED_BY_SERVER_V2"))
        let parts = try #require(msg.serverContent?.modelTurn?.parts)
        #expect(parts.count == 2)
        #expect(parts[0].thought == true)
        #expect(parts[1].thought == false)
        #expect(parts[1].text == "Opening Finder now.")

        let errorJSON = #"{"error":{"code":429,"message":"Resource exhausted","status":"RESOURCE_EXHAUSTED"}}"#
        let errMsg = try decoder.decode(BidiServerMessage.self, from: Data(errorJSON.utf8))
        #expect(errMsg.error?.code == 429)
        #expect(errMsg.error?.message == "Resource exhausted")
        #expect(errMsg.error?.status == "RESOURCE_EXHAUSTED")
    }

    @Test("BoundedFIFOSendBuffer preserves strict FIFO audio order, drops oldest stale media under backpressure, and prioritizes control frames")
    func boundedFIFOSendBufferOrderingAndBackpressure() {
        var buffer = BoundedFIFOSendBuffer<String>(maxAudioFrames: 3, maxVideoFrames: 1)

        let d1 = buffer.enqueue("a1", lane: .audio)
        let d2 = buffer.enqueue("a2", lane: .audio)
        let d3 = buffer.enqueue("a3", lane: .audio)
        let d4 = buffer.enqueue("a4", lane: .audio) // Drops a1 (oldest)
        let d5 = buffer.enqueue("v1", lane: .video)
        let d6 = buffer.enqueue("v2", lane: .video) // Drops v1 (oldest)
        let d7 = buffer.enqueue("ctrl_1", lane: .control)
        let d8 = buffer.enqueue("ctrl_2", lane: .control)

        #expect(d1.isEmpty && d2.isEmpty && d3.isEmpty && d5.isEmpty && d7.isEmpty && d8.isEmpty)
        #expect(d4.map(\.payload) == ["a1"])
        #expect(d6.map(\.payload) == ["v1"])
        #expect(buffer.droppedAudioCount == 1)
        #expect(buffer.droppedVideoCount == 1)

        var popped: [String] = []
        while let next = buffer.popNext() {
            popped.append(next.payload)
        }
        // Control frames first (FIFO), followed by surviving audio (a2, a3, a4) and latest video (v2) in exact FIFO order
        #expect(popped == ["ctrl_1", "ctrl_2", "a2", "a3", "a4", "v2"])
    }

    @Test("GeminiLiveClient drop-oldest backpressure resumes evicted CheckedContinuations cleanly without leaks")
    func backpressureResumesDroppedContinuationsCleanly() async throws {
        let client = GeminiLiveClient()
        await client.configureForTesting(
            isConnected: true,
            isSetupComplete: true,
            maxAudioFrames: 2,
            maxVideoFrames: 1
        )

        // Enqueue 3 tracked audio frames (maxAudioFrames = 2 -> a1 MUST be evicted with .frameDropped)
        let a1Task = Task { try await client.enqueueTrackedMessageForTesting(text: "a1", lane: .audio) }
        try await Task.sleep(nanoseconds: 15_000_000)
        let a2Task = Task { try await client.enqueueTrackedMessageForTesting(text: "a2", lane: .audio) }
        try await Task.sleep(nanoseconds: 15_000_000)
        let a3Task = Task { try await client.enqueueTrackedMessageForTesting(text: "a3", lane: .audio) }

        // Enqueue 2 tracked video frames (maxVideoFrames = 1 -> v1 MUST be evicted with .frameDropped)
        let v1Task = Task { try await client.enqueueTrackedMessageForTesting(text: "v1", lane: .video) }
        try await Task.sleep(nanoseconds: 15_000_000)
        let v2Task = Task { try await client.enqueueTrackedMessageForTesting(text: "v2", lane: .video) }
        try await Task.sleep(nanoseconds: 15_000_000)

        // Evicted waiters resume immediately with GeminiLiveClientError.frameDropped (zero leaked continuations!)
        await #expect(throws: GeminiLiveClientError.frameDropped) {
            try await a1Task.value
        }
        await #expect(throws: GeminiLiveClientError.frameDropped) {
            try await v1Task.value
        }

        // Caller cancellation on a queued waiter ALSO resumes promptly with CancellationError
        let cancelledTask = Task { try await client.enqueueTrackedMessageForTesting(text: "ctrl_cancel", lane: .control) }
        try await Task.sleep(nanoseconds: 15_000_000)
        cancelledTask.cancel()
        await #expect(throws: CancellationError.self) {
            try await cancelledTask.value
        }

        // Drain surviving frames in exact FIFO order and confirm their continuations succeed cleanly
        let drained = await client.drainAllQueuedForTesting()
        #expect(drained.map(\.1) == ["a2", "a3", "v2"])
        try await a2Task.value
        try await a3Task.value
        try await v2Task.value
    }

    @Test("GeminiLiveClient waitForSetupComplete resumes promptly on task cancellation without disturbing other waiters")
    func waitForSetupCompleteCancellationSafety() async throws {
        let client = GeminiLiveClient()
        await client.configureForTesting(isConnected: true, isSetupComplete: false)

        let cancelledWaiter = Task {
            await client.waitForSetupComplete(timeoutSeconds: 30.0)
        }
        let survivingWaiter = Task {
            await client.waitForSetupComplete(timeoutSeconds: 30.0)
        }

        // Wait until both waiters are registered on the actor
        for _ in 0..<40 {
            if await client.pendingSetupWaiterCountForTesting() == 2 { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        #expect(await client.pendingSetupWaiterCountForTesting() == 2)

        // Cancel ONLY the first waiter -> must return false promptly (NOT hang 30s!)
        let clock = ContinuousClock()
        let cancelStart = clock.now
        cancelledWaiter.cancel()
        let cancelledResult = await cancelledWaiter.value
        let elapsed = cancelStart.duration(to: clock.now)

        #expect(cancelledResult == false)
        #expect(elapsed < .seconds(2))
        #expect(await client.pendingSetupWaiterCountForTesting() == 1)

        // Completing setup still wakes the unrelated surviving waiter cleanly with `true`
        await client.simulateSetupCompleteForTesting()
        let survivingResult = await survivingWaiter.value
        #expect(survivingResult == true)
        #expect(await client.pendingSetupWaiterCountForTesting() == 0)
    }
}
