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
    /// - Blue "SAVE" button centered at (750, 750)
    /// - Red "DELETE" button centered at (250, 750)
    /// - Green "PLAY" circle/button centered at (500, 500)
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

        // Helper to draw a labeled button centered at normalized (nx, ny)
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

            // High-contrast crisp geometric indicator + text label via CoreText
            ctx.saveGState()
            ctx.translateBy(x: cx, y: cy)
            ctx.scaleBy(x: 1, y: -1) // Unflip text vertically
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
        // 1. Green PLAY button at (500, 500)
        drawButton(nx: 500, ny: 500, w: 220, h: 86, rgb: (0.06, 0.65, 0.42), label: "PLAY")
        // 2. Red Delete All button at (250, 750)
        drawButton(nx: 250, ny: 750, w: 250, h: 82, rgb: (0.85, 0.16, 0.16), label: "DELETE ALL")
        // 3. Blue Save Document button at (750, 750)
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

    @Test("End-to-end live Gemini 4 Live session: setupComplete -> accurate click(750,750) -> multimodal toolResponse + 24kHz audio -> contextUpdate Guide annotate_screen")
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
            reasoningTier: .fast,
            voice: .kore,
            proactiveVideo: true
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

        // 1. Wait for setupComplete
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
        #expect(gotSetupComplete, "Expected setupComplete from models/gemini-4-live")

        // 2. Send synthetic desktop JPEG + click command -> expect accurate click(750, 750)
        try await client.sendVideoJPEG(initialJPEG)
        try await Task.sleep(for: .milliseconds(350))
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
                // Ignore any trailing turnComplete from the prior non-blocking toolCall turn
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

        // 4. Mid-session contextUpdate switching Act -> Guide mode -> expect annotate_screen on PLAY (500, 500)
        try await client.sendContextUpdate(
            systemInstruction: SystemPrompts.instruction(for: .guide, tier: .fast),
            tools: GeminiToolCatalog.tools(for: .guide, tier: .fast)
        )
        try await Task.sleep(for: .milliseconds(350))
        try await client.sendVideoJPEG(initialJPEG)
        try await Task.sleep(for: .milliseconds(250))
        try await client.sendText("We are in Guide mode now. Use annotate_screen to draw a circle around the green PLAY button.")

        var annotatePoint: NormalizedPoint?
        var annotateShape: AnnotationShape?
        let guideDeadline = Date().addingTimeInterval(20)
        while Date() < guideDeadline {
            guard let ev = try await nextEvent(timeoutSeconds: 12) else { break }
            switch ev {
            case .toolCalls(let calls):
                for call in calls where call.name == "annotate_screen" {
                    let parsed = try ComputerUseAction.parse(name: call.name, args: call.args ?? [:])
                    if case .annotateScreen(let shape, let pt, _, _, _, _) = parsed {
                        annotateShape = shape
                        annotatePoint = pt
                    }
                }
            case .disconnected(let code, let reason):
                Issue.record("Disconnected during Guide mode check: code=\(String(describing: code)) reason=\(reason ?? "")")
            default:
                break
            }
            if annotatePoint != nil { break }
        }

        let guidePt = try #require(annotatePoint, "Expected annotate_screen toolCall after Guide contextUpdate")
        #expect(annotateShape != nil)
        // PLAY button center is (500, 500), box spans x:[414..586], y:[446..554]
        #expect(abs(guidePt.x - 500) <= 105, "annotate_screen.x \(guidePt.x) outside PLAY target (500 ± 105)")
        #expect(abs(guidePt.y - 500) <= 75, "annotate_screen.y \(guidePt.y) outside PLAY target (500 ± 75)")

        await client.disconnect(code: .normalClosure, reason: "E2E verified")
    }
}
