import AVFoundation
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import OpenSkyDiveCore

private actor LiveEventInbox {
    private var buffer: [GeminiLiveEvent] = []
    private var waiters: [CheckedContinuation<GeminiLiveEvent?, Never>] = []
    private var finished = false

    func push(_ event: GeminiLiveEvent) {
        if !waiters.isEmpty {
            let waiter = waiters.removeFirst()
            waiter.resume(returning: event)
        } else {
            buffer.append(event)
        }
    }

    func finish() {
        finished = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending {
            waiter.resume(returning: nil)
        }
    }

    func pop() async -> GeminiLiveEvent? {
        if !buffer.isEmpty {
            return buffer.removeFirst()
        }
        if finished {
            return nil
        }
        return await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }
}

@Suite("Gemini 4 Live Real E2E Integration")
struct GeminiLiveIntegrationTests {

    /// Generates a crisp 1280x800 synthetic desktop JPEG with known normalized 0..999 ground-truth targets:
    /// - Blue "SAVE DOCUMENT" button centered at (750, 750)
    /// - Red "DELETE ALL" button centered at (250, 750)
    /// - Green "PLAY" button centered at (500, 500)
    private static func renderSyntheticDesktopJPEG(savedBanner: Bool = false) throws -> Data {
        let width = 1280
        let height = 800
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw NSError(domain: "OpenSkyDiveTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to create CGContext"])
        }

        // Flip to top-left origin so (x/1000 * W, y/1000 * H) matches Gemini 4 coordinates directly
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)

        // Clean light desktop background
        ctx.setFillColor(red: 0.95, green: 0.97, blue: 0.99, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        // Top menu bar
        ctx.setFillColor(red: 0.12, green: 0.16, blue: 0.24, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: 36))

        // Main app window frame
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        ctx.fill(CGRect(x: 80, y: 70, width: 1120, height: 670))
        ctx.setStrokeColor(red: 0.80, green: 0.86, blue: 0.92, alpha: 1)
        ctx.setLineWidth(3)
        ctx.stroke(CGRect(x: 80, y: 70, width: 1120, height: 670))

        func drawButton(
            nx: Double,
            ny: Double,
            w: CGFloat,
            h: CGFloat,
            rgb: (CGFloat, CGFloat, CGFloat),
            label: String
        ) {
            let cx = CGFloat(nx / 1000.0) * CGFloat(width)
            let cy = CGFloat(ny / 1000.0) * CGFloat(height)
            let rect = CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h)
            let path = CGPath(roundedRect: rect, cornerWidth: 16, cornerHeight: 16, transform: nil)
            ctx.addPath(path)
            ctx.setFillColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1.0)
            ctx.fillPath()

            ctx.saveGState()
            ctx.translateBy(x: cx, y: cy)
            ctx.scaleBy(x: 1, y: -1)
            let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 26, nil)
            let attrs: [CFString: Any] = [
                kCTFontAttributeName: font,
                kCTForegroundColorAttributeName: CGColor(red: 1, green: 1, blue: 1, alpha: 1)
            ]
            let attrStr = CFAttributedStringCreate(nil, label as CFString, attrs as CFDictionary)!
            let line = CTLineCreateWithAttributedString(attrStr)
            let bounds = CTLineGetBoundsWithOptions(line, [])
            ctx.textPosition = CGPoint(x: -bounds.width / 2, y: -bounds.height / 3)
            CTLineDraw(line, ctx)
            ctx.restoreGState()
        }

        // Ground-truth targets matching Gemini 4 normalized coordinates:
        drawButton(nx: 500, ny: 500, w: 220, h: 86, rgb: (0.06, 0.65, 0.42), label: "PLAY")
        drawButton(nx: 250, ny: 750, w: 250, h: 82, rgb: (0.85, 0.16, 0.16), label: "DELETE ALL")
        drawButton(
            nx: 750,
            ny: 750,
            w: 270,
            h: 82,
            rgb: savedBanner ? (0.08, 0.56, 0.36) : (0.04, 0.40, 0.98),
            label: savedBanner ? "SAVED!" : "SAVE DOCUMENT"
        )

        guard let cgImage = ctx.makeImage() else {
            throw NSError(domain: "OpenSkyDiveTests", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to make CGImage"])
        }
        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(mutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw NSError(domain: "OpenSkyDiveTests", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to create JPEG destination"])
        }
        let props: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.85]
        CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw NSError(domain: "OpenSkyDiveTests", code: 4, userInfo: [NSLocalizedDescriptionKey: "Failed to finalize JPEG"])
        }
        return mutableData as Data
    }

    @Test("End-to-end live Gemini 4 Live session: setupComplete -> accurate click(750,750) -> multimodal JPEG toolResponse + 24kHz audio -> Skydive overlay_text_card / overlay_arrow guide")
    func liveGemini4EndToEnd() async throws {
        guard let apiKey = ProcessInfo.processInfo.environment["GEMINI_API_KEY"],
              !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            // Skip cleanly when running offline / CI without a live key
            return
        }

        let initialJPEG = try Self.renderSyntheticDesktopJPEG(savedBanner: false)
        let postActionJPEG = try Self.renderSyntheticDesktopJPEG(savedBanner: true)

        let client = GeminiLiveClient()
        let config = GeminiLiveSessionConfig(
            mode: .act,
            reasoningTier: .fastest,
            voice: .kore,
            responseStyle: .cardsAndVoice,
            customInstructions: "Be crisp and accurate.",
            proactiveVideo: false
        )

        let stream = try await client.connect(apiKey: apiKey, config: config)
        defer {
            Task { await client.disconnect(code: .normalClosure, reason: "Test finished") }
        }

        let inbox = LiveEventInbox()
        let pumpTask = Task {
            for await event in stream {
                await inbox.push(event)
            }
            await inbox.finish()
        }
        defer {
            pumpTask.cancel()
        }

        func nextEvent(timeoutSeconds: Double) async throws -> GeminiLiveEvent? {
            try await withThrowingTaskGroup(of: GeminiLiveEvent?.self) { group in
                group.addTask {
                    await inbox.pop()
                }
                group.addTask {
                    try await Task.sleep(for: .seconds(timeoutSeconds))
                    throw CancellationError()
                }
                let result = try await group.next() ?? nil
                group.cancelAll()
                return result
            }
        }

        // 1. Wait for setupComplete (verifies all 34 unified Desktop CU + Native macOS + Skydive tool declarations are accepted live!)
        var gotSetupComplete = false
        for _ in 0..<10 {
            guard let ev = try await nextEvent(timeoutSeconds: 12) else { break }
            if case .setupComplete = ev {
                gotSetupComplete = true
                break
            }
            if case .disconnected(let code, let reason) = ev {
                Issue.record("Disconnected before setupComplete: code=\(String(describing: code)) reason=\(reason ?? "")")
                break
            }
        }
        #expect(gotSetupComplete, "Expected setupComplete from models/gemini-4-live with 34 unified declarations")

        // 2. Send synthetic desktop JPEG (two frames so live video buffer settles cleanly) + click command -> expect accurate click(750, 750)
        try await client.sendVideoJPEG(initialJPEG)
        try await Task.sleep(for: .milliseconds(250))
        try await client.sendVideoJPEG(initialJPEG)
        try await Task.sleep(for: .milliseconds(300))
        try await client.sendText("Click the blue SAVE DOCUMENT button right now.")

        var receivedClickCall: GeminiFunctionCall?
        var receivedClickPoint: NormalizedPoint?
        let clickDeadline = Date().addingTimeInterval(20)
        while Date() < clickDeadline {
            guard let ev = try await nextEvent(timeoutSeconds: 12) else { break }
            switch ev {
            case .toolCalls(let calls):
                for call in calls where call.name == "click" {
                    let parsed = try ComputerUseAction.parse(name: call.name, args: call.args ?? [:])
                    if case .click(let pt, _) = parsed {
                        receivedClickCall = call
                        receivedClickPoint = pt
                    }
                }
            case .disconnected(let code, let reason):
                Issue.record("Unexpected disconnect awaiting click: code=\(String(describing: code)) reason=\(reason ?? "")")
            default:
                break
            }
            if receivedClickCall != nil { break }
        }

        let clickCall = try #require(receivedClickCall, "Expected click toolCall from Gemini 4 Live")
        let clickPoint = try #require(receivedClickPoint)
        // Ground-truth blue SAVE DOCUMENT button center is (750, 750); box spans x:[644..855], y:[698..801]
        #expect(abs(clickPoint.x - 750) <= 115, "click.x \(clickPoint.x) outside SAVE DOCUMENT target (750 ± 115)")
        #expect(abs(clickPoint.y - 750) <= 65, "click.y \(clickPoint.y) outside SAVE DOCUMENT target (750 ± 65)")

        // 3. Send multimodal toolResponse with post-action JPEG + scheduling: WHEN_IDLE -> expect 24kHz PCM audio + transcript
        let toolResp = GeminiFunctionResponse(
            id: clickCall.id ?? "call_click",
            name: clickCall.name,
            response: ["status": .string("ok"), "executed": .bool(true)],
            parts: [
                GeminiFunctionResponsePart(
                    inlineData: BidiBlob(mimeType: "image/jpeg", rawData: postActionJPEG)
                )
            ],
            scheduling: .whenIdle
        )
        try await client.sendToolResponse(responses: [toolResp])

        var totalAudioBytes = 0
        var transcript = ""
        var gotPostAudioTurnComplete = false
        let audioDeadline = Date().addingTimeInterval(15)
        while Date() < audioDeadline {
            guard let ev = try await nextEvent(timeoutSeconds: 10) else { break }
            switch ev {
            case .audioPCM24k(let pcm):
                totalAudioBytes += pcm.count
            case .outputTranscript(let delta):
                transcript += delta
            case .turnComplete(let status):
                if (totalAudioBytes > 0 || !transcript.isEmpty) && (status == nil || status == .idle) {
                    gotPostAudioTurnComplete = true
                }
            case .disconnected(let code, let reason):
                Issue.record("Disconnected after toolResponse: code=\(String(describing: code)) reason=\(reason ?? "")")
                gotPostAudioTurnComplete = true
            default:
                break
            }
            if gotPostAudioTurnComplete { break }
        }
        #expect(totalAudioBytes > 0, "Expected spoken 24kHz PCM audio after multimodal toolResponse")
        #expect(!transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Expected outputTranscript from Gemini 4 Live")

        // 4. Request Skydive visual guidance directly in unified mode (NO mode switch required!) -> expect overlay_text_card and/or overlay_arrow targeting green PLAY button (500, 500)
        try await client.sendVideoJPEG(initialJPEG)
        try await Task.sleep(for: .milliseconds(300))
        try await client.sendText("Don't click anything. Show me where the green PLAY button is by calling overlay_text_card and overlay_arrow pointing at it.")

        var receivedOverlayActions: [ComputerUseAction] = []
        let guideDeadline = Date().addingTimeInterval(20)
        while Date() < guideDeadline {
            guard let ev = try await nextEvent(timeoutSeconds: 12) else { break }
            switch ev {
            case .toolCalls(let calls):
                var responses: [GeminiFunctionResponse] = []
                for call in calls {
                    let parsed = try ComputerUseAction.parse(name: call.name, args: call.args ?? [:])
                    if parsed.isOverlayTool {
                        receivedOverlayActions.append(parsed)
                    }
                    responses.append(
                        GeminiFunctionResponse(
                            id: call.id ?? UUID().uuidString,
                            name: call.name,
                            response: ["status": .string("ok")],
                            scheduling: .whenIdle
                        )
                    )
                }
                if !responses.isEmpty {
                    try? await client.sendToolResponse(responses: responses)
                }
            case .disconnected(let code, let reason):
                Issue.record("Disconnected during Skydive overlay check: code=\(String(describing: code)) reason=\(reason ?? "")")
                break
            default:
                break
            }
            let hasCardOrArrow = receivedOverlayActions.contains { action in
                if case .overlayTextCard = action { return true }
                if case .overlayArrow = action { return true }
                return false
            }
            if hasCardOrArrow { break }
        }

        #expect(!receivedOverlayActions.isEmpty, "Expected Skydive overlay tool call (overlay_text_card / overlay_arrow) from Gemini 4 Live")

        let hasCardOrArrow = receivedOverlayActions.contains { action in
            switch action {
            case .overlayTextCard, .overlayArrow:
                return true
            default:
                return false
            }
        }
        #expect(hasCardOrArrow, "Expected overlay_text_card or overlay_arrow invocation; got \(receivedOverlayActions.map(\.canonicalName))")

        // If an overlay_arrow or overlay_circle_highlight pointed at PLAY (500, 500), verify coordinates are near PLAY
        for action in receivedOverlayActions {
            switch action {
            case .overlayArrow(_, _, let to, _, _, _):
                #expect(abs(to.x - 500) <= 180, "overlay_arrow to.x \(to.x) far from PLAY (500)")
                #expect(abs(to.y - 500) <= 140, "overlay_arrow to.y \(to.y) far from PLAY (500)")
            case .overlayCircleHighlight(_, let pt, _, _, _, _, _, _):
                #expect(abs(pt.x - 500) <= 150, "overlay_circle_highlight.x \(pt.x) far from PLAY (500)")
                #expect(abs(pt.y - 500) <= 120, "overlay_circle_highlight.y \(pt.y) far from PLAY (500)")
            default:
                break
            }
        }

        await client.disconnect(code: .normalClosure, reason: "E2E verified")
    }

    @Test("End-to-end live Gemini 4 Live PCM16k voice round-trip: 3-channel 48kHz speech -> AudioPCMProcessor -> AVAudioConverter 16kHz -> PCMChunkAccumulator -> GeminiLiveClient -> inputTranscript + spoken 24kHz audio")
    func liveGemini4VoicePCM16kRoundTrip() async throws {
        guard let apiKey = ProcessInfo.processInfo.environment["GEMINI_API_KEY"],
              !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }

        // 1. Synthesize real Chinese speech via macOS `say` and resample to 48kHz Float32
        let tempDir = FileManager.default.temporaryDirectory
        let aiffURL = tempDir.appendingPathComponent("osd_voice_test_\(UUID().uuidString).aiff")
        let wav48URL = tempDir.appendingPathComponent("osd_voice_test_\(UUID().uuidString)_48k.wav")
        defer {
            try? FileManager.default.removeItem(at: aiffURL)
            try? FileManager.default.removeItem(at: wav48URL)
        }

        let sayProc = Process()
        sayProc.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        sayProc.arguments = ["-v", "Tingting", "-o", aiffURL.path, "哈咯，你能听到我说话吗？请回答我。"]
        try sayProc.run()
        sayProc.waitUntilExit()
        if sayProc.terminationStatus != 0 {
            // Fallback to default system voice if Tingting is not installed
            let fallbackSay = Process()
            fallbackSay.executableURL = URL(fileURLWithPath: "/usr/bin/say")
            fallbackSay.arguments = ["-o", aiffURL.path, "Hello, can you hear me speaking? Please reply briefly."]
            try fallbackSay.run()
            fallbackSay.waitUntilExit()
            #expect(fallbackSay.terminationStatus == 0)
        }

        let convProc = Process()
        convProc.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
        convProc.arguments = ["-f", "WAVE", "-d", "LEF32@48000", "-c", "1", aiffURL.path, wav48URL.path]
        try convProc.run()
        convProc.waitUntilExit()
        #expect(convProc.terminationStatus == 0)

        let audioFile = try AVAudioFile(forReading: wav48URL)
        let total48kFrames = AVAudioFrameCount(audioFile.length)
        let speech48Mono = try #require(
            AVAudioPCMBuffer(pcmFormat: audioFile.processingFormat, frameCapacity: total48kFrames)
        )
        try audioFile.read(into: speech48Mono)
        let srcMonoPtr = try #require(speech48Mono.floatChannelData?[0])

        // 2. Pack into realistic 3-channel 48kHz non-interleaved MacBook Air mic buffers (ch0=speech, ch1=0, ch2=0),
        //    and run the EXACT AudioDuplexService DSP pipeline: AudioPCMProcessor -> AVAudioConverter(16k) -> PCMChunkAccumulator!
        let layout3Ch = try #require(AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | 3))
        let fmt3Ch48 = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, interleaved: false, channelLayout: layout3Ch)
        let fmtMono48 = try #require(
            AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false)
        )
        let target16k = try #require(
            AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)
        )
        let converter = try #require(AVAudioConverter(from: fmtMono48, to: target16k))
        converter.primeMethod = .none

        var accumulator = PCMChunkAccumulator(chunkBytes: OpenSkyDiveConstants.inputAudioChunkBytes)
        var uplinkChunks: [Data] = []

        // 300ms leading silence (6 × 50ms chunks)
        for _ in 0..<6 {
            uplinkChunks.append(Data(count: OpenSkyDiveConstants.inputAudioChunkBytes))
        }

        let tapFrames = 1920 // 40ms @ 48kHz
        var offset = 0
        while offset < Int(speech48Mono.frameLength) {
            let count = min(tapFrames, Int(speech48Mono.frameLength) - offset)
            let hwBuf = try #require(AVAudioPCMBuffer(pcmFormat: fmt3Ch48, frameCapacity: AVAudioFrameCount(count)))
            hwBuf.frameLength = AVAudioFrameCount(count)
            memcpy(hwBuf.floatChannelData![0], srcMonoPtr.advanced(by: offset), count * MemoryLayout<Float>.size)
            memset(hwBuf.floatChannelData![1], 0, count * MemoryLayout<Float>.size)
            memset(hwBuf.floatChannelData![2], 0, count * MemoryLayout<Float>.size)

            let monoBuf = try #require(AVAudioPCMBuffer(pcmFormat: fmtMono48, frameCapacity: AVAudioFrameCount(count)))
            let downmix = try #require(AudioPCMProcessor.downmixToMono(from: hwBuf, into: monoBuf))
            #expect(downmix.rms.isFinite)

            let converted = AudioPCMProcessor.convertMonoFloatToPCM16k(
                monoBuffer: monoBuf,
                converter: converter,
                targetFormat: target16k
            )
            #expect(converted.error == nil)
            uplinkChunks.append(contentsOf: accumulator.append(converted.data))
            offset += count
        }
        if let rem = accumulator.flushRemainder() {
            uplinkChunks.append(rem)
        }
        // 1500ms trailing silence (30 × 50ms chunks) so Gemini server VAD detects end-of-speech cleanly
        for _ in 0..<30 {
            uplinkChunks.append(Data(count: OpenSkyDiveConstants.inputAudioChunkBytes))
        }
        #expect(uplinkChunks.count > 40)

        // 3. Connect using the exact app default `GeminiLiveSessionConfig(mode: .act)` (all 34 unified tools)
        let client = GeminiLiveClient()
        let config = GeminiLiveSessionConfig(
            mode: .act,
            reasoningTier: .fastest,
            voice: .kore,
            responseStyle: .cardsAndVoice,
            customInstructions: "Respond briefly in the user's spoken language.",
            proactiveVideo: false
        )
        let stream = try await client.connect(apiKey: apiKey, config: config)
        defer {
            Task { await client.disconnect(code: .normalClosure, reason: "Voice E2E finished") }
        }

        let inbox = LiveEventInbox()
        let pumpTask = Task {
            for await event in stream {
                await inbox.push(event)
            }
            await inbox.finish()
        }
        defer { pumpTask.cancel() }

        let setupReady = await client.waitForSetupComplete(timeoutSeconds: 12.0)
        #expect(setupReady, "Expected setupComplete from models/gemini-4-live before voice streaming")

        // 4. Stream the 50ms PCM16k chunks at real-time pace through `GeminiLiveClient.enqueueAudioPCM16k`
        for chunk in uplinkChunks {
            await client.enqueueAudioPCM16k(chunk)
            try await Task.sleep(for: .milliseconds(45))
        }

        // 5. Collect ASR `inputTranscript` + spoken 24kHz `audioPCM24k` + `outputTranscript`
        var inputTranscript = ""
        var outputTranscript = ""
        var totalOutputAudioBytes = 0
        var gotTurnComplete = false
        let deadline = Date().addingTimeInterval(15)

        while Date() < deadline {
            let remaining = max(0.5, deadline.timeIntervalSinceNow)
            let maybeEvent: GeminiLiveEvent? = await withTaskGroup(of: GeminiLiveEvent?.self) { group in
                group.addTask { await inbox.pop() }
                group.addTask {
                    try? await Task.sleep(for: .seconds(min(remaining, 10.0)))
                    return nil
                }
                let first = await group.next() ?? nil
                group.cancelAll()
                return first
            }
            guard let ev = maybeEvent else { break }
            switch ev {
            case .inputTranscript(let text, _):
                inputTranscript += text
            case .outputTranscript(let delta):
                outputTranscript += delta
            case .audioPCM24k(let pcm):
                totalOutputAudioBytes += pcm.count
            case .turnComplete(let status):
                if (totalOutputAudioBytes > 0 || !outputTranscript.isEmpty) && (status == nil || status == .idle) {
                    gotTurnComplete = true
                }
            case .disconnected(let code, let reason):
                Issue.record("Unexpected disconnect during live voice E2E: code=\(String(describing: code)) reason=\(reason ?? "")")
                gotTurnComplete = true
            case .error(let msg):
                Issue.record("Live voice E2E server error: \(msg)")
            default:
                break
            }
            if gotTurnComplete { break }
        }

        #expect(!inputTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Expected non-empty ASR inputTranscript from models/gemini-4-live")
        #expect(totalOutputAudioBytes > 0, "Expected spoken 24kHz PCM audio reply from models/gemini-4-live")
        #expect(!outputTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Expected non-empty outputTranscript from models/gemini-4-live")

        await client.disconnect(code: .normalClosure, reason: "Voice E2E verified")
    }
}
