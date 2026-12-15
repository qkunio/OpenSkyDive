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

    @Test("BidiGenerateContentSetup encodes exact Gemini 4 Live schema for Fast (MINIMAL) Act mode")
    func setupMessageFastAct() throws {
        let config = GeminiLiveSessionConfig(
            mode: .act,
            reasoningTier: .fast,
            voice: .kore,
            proactiveVideo: true
        )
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

        // Proactivity, compression, session resumption & transcriptions must be present
        let proactivity = try #require(setup["proactivity"] as? [String: Any])
        #expect(proactivity["proactiveAudio"] as? Bool == true)
        #expect(proactivity["proactiveVideo"] as? Bool == true)
        #expect(setup["contextWindowCompression"] != nil)
        #expect(setup["sessionResumption"] != nil)
        #expect(setup["inputAudioTranscription"] != nil)
        #expect(setup["outputAudioTranscription"] != nil)

        // Tools: 16 desktop CU + 2 guide + 2 HITL = 20 functionDeclarations, no take_screenshot
        let tools = try #require(setup["tools"] as? [[String: Any]])
        #expect(tools.count == 1)
        let decls = try #require(tools[0]["functionDeclarations"] as? [[String: Any]])
        #expect(decls.count == 20)
        #expect(!decls.contains(where: { ($0["name"] as? String) == "take_screenshot" }))
    }

    @Test("BidiGenerateContentSetup encodes Native CU tier with ENVIRONMENT_DESKTOP and LOW thinking")
    func setupMessageNativeCU() throws {
        let config = GeminiLiveSessionConfig(mode: .act, reasoningTier: .nativeCU, voice: .puck)
        let root = try encodeToDictionary(config.makeSetupMessage())
        let setup = try #require(root["setup"] as? [String: Any])
        let genConfig = try #require(setup["generationConfig"] as? [String: Any])
        let thinking = try #require(genConfig["thinkingConfig"] as? [String: Any])
        #expect(thinking["thinkingLevel"] as? String == "LOW")

        let tools = try #require(setup["tools"] as? [[String: Any]])
        let cu = try #require(tools[0]["computerUse"] as? [String: Any])
        #expect(cu["environment"] as? String == "ENVIRONMENT_DESKTOP")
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

    @Test("toolResponse includes scheduling in MINIMAL (fast), omits scheduling in LOW (deep/nativeCU), and encodes multimodal JPEG parts")
    func toolResponseSchedulingAndMultimodalParts() throws {
        #expect(ReasoningTier.fast.supportsToolResponseScheduling == true)
        #expect(ReasoningTier.deep.supportsToolResponseScheduling == false)
        #expect(ReasoningTier.nativeCU.supportsToolResponseScheduling == false)

        let postActionJPEG = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0xFF, 0xD9])
        let part = GeminiFunctionResponsePart(
            inlineData: BidiBlob(mimeType: "image/jpeg", rawData: postActionJPEG)
        )

        // MINIMAL / Fast mode: scheduling present
        let fastResp = GeminiFunctionResponse(
            id: "call_1",
            name: "click",
            response: ["status": .string("ok"), "executed": .bool(true)],
            parts: [part],
            scheduling: ReasoningTier.fast.supportsToolResponseScheduling ? .whenIdle : nil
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

        // LOW / Deep mode: scheduling MUST be omitted
        let deepResp = GeminiFunctionResponse(
            id: "call_2",
            name: "click",
            response: ["status": .string("ok"), "executed": .bool(true)],
            parts: [part],
            scheduling: ReasoningTier.deep.supportsToolResponseScheduling ? .whenIdle : nil
        )
        let deepRoot = try encodeToDictionary(
            BidiClientMessage(toolResponse: BidiGenerateContentToolResponse(functionResponses: [deepResp]))
        )
        let deepTR = try #require(deepRoot["toolResponse"] as? [String: Any])
        let deepList = try #require(deepTR["functionResponses"] as? [[String: Any]])
        #expect(deepList[0]["scheduling"] == nil)
        #expect(deepList[0]["parts"] != nil)
    }

    @Test("contextUpdate encodes Act -> Guide (2 annotation tools) -> Voice (empty tools array) cleanly")
    func contextUpdateModeSwaps() throws {
        // Guide mode: strictly annotate_screen + clear_annotations (impossible to actuate desktop)
        let guideTools = GeminiToolCatalog.tools(for: .guide, tier: .fast)
        let guideMsg = BidiClientMessage(
            contextUpdate: BidiGenerateContentContextUpdate(
                systemInstruction: BidiContent(parts: [BidiPart(text: SystemPrompts.instruction(for: .guide, tier: .fast))]),
                tools: BidiContextUpdateTools(tools: guideTools)
            )
        )
        let guideRoot = try encodeToDictionary(guideMsg)
        #expect(Array(guideRoot.keys) == ["contextUpdate"])
        let guideCU = try #require(guideRoot["contextUpdate"] as? [String: Any])
        let guideToolsObj = try #require(guideCU["tools"] as? [String: Any])
        let guideToolList = try #require(guideToolsObj["tools"] as? [[String: Any]])
        let guideDecls = try #require(guideToolList[0]["functionDeclarations"] as? [[String: Any]])
        #expect(Set(guideDecls.compactMap { $0["name"] as? String }) == ["annotate_screen", "clear_annotations"])

        // Voice mode: tools.tools MUST be explicit empty array [] to clear active tools mid-session
        let voiceTools = GeminiToolCatalog.tools(for: .voice, tier: .fast)
        #expect(voiceTools.isEmpty)
        let voiceMsg = BidiClientMessage(
            contextUpdate: BidiGenerateContentContextUpdate(
                systemInstruction: BidiContent(parts: [BidiPart(text: SystemPrompts.instruction(for: .voice, tier: .fast))]),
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
}
