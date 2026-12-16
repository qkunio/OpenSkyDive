import Carbon.HIToolbox
import CoreGraphics
import Foundation
import Testing
@testable import OpenSkyDiveCore

@Suite("Safety Classifier, Voice Confirmation & Physical Mouse Takeover Detector")
struct SafetyAndTakeoverTests {

    // MARK: - Safety Heuristic Classifier

    @Test("Flags destructive intents, payments, communications, legal terms, and auth prompts")
    func flagsHighStakesActions() {
        let riskyActions: [(ComputerUseAction, SafetyPolicyCategory)] = [
            (.click(point: NormalizedPoint(x: 250, y: 750), intent: "Click Delete All button"), .destructiveAction),
            (.click(point: NormalizedPoint(x: 700, y: 720), intent: "Click Send button"), .communicationTool),
            (.click(point: NormalizedPoint(x: 600, y: 800), intent: "Pay $49.00 now"), .financialTransactions),
            (.click(point: NormalizedPoint(x: 500, y: 500), intent: "Accept terms of service"), .legalTermsAndAgreements),
            (.type(text: "secret123", pressEnter: true, intent: "Enter password"), .securityAndIdentity),
            (.type(text: "sudo rm -rf /tmp/test", pressEnter: true, intent: "Run cleanup"), .destructiveAction),
            (.hotkey(keys: ["Command", "Backspace"], intent: "Move file to trash"), .destructiveAction),
            (.hotkey(keys: ["Command", "Return"], intent: "Send email reply"), .communicationTool),
            (.runAppleScript(script: "do shell script \"rm -rf /tmp/foo\"", intent: "Delete folder"), .destructiveAction),
            (.requestConfirmation(actionSummary: "Wire funds", reason: "Payment transfer", point: NormalizedPoint(x: 500, y: 500)), .financialTransactions)
        ]

        for (action, expectedCategory) in riskyActions {
            let result = SafetyClassifier.evaluate(action: action)
            #expect(result.requiresConfirmation == true, "Expected confirmation for: \(action.compactSummary) / \(action.intent)")
            #expect(result.isBlocked == false)
            #expect(result.category == expectedCategory, "Unexpected category \(result.category) for \(action.intent)")
        }
    }

    @Test("Allows benign clicks, navigation, hotkeys, typing, Skydive overlays, and camera previews without friction")
    func allowsBenignActionsAndOverlays() {
        let benignActions: [ComputerUseAction] = [
            .click(point: NormalizedPoint(x: 500, y: 250), intent: "Click Search bar"),
            .click(point: NormalizedPoint(x: 750, y: 750), intent: "Click Save Document button"),
            .click(point: NormalizedPoint(x: 120, y: 300), intent: "Open System Settings"),
            .doubleClick(point: NormalizedPoint(x: 200, y: 200), intent: "Open Notes folder"),
            .type(text: "Quarterly roadmap notes", pressEnter: false, intent: "Draft note body"),
            .hotkey(keys: ["Command", "c"], intent: "Copy selected text"),
            .hotkey(keys: ["Command", "Space"], intent: "Open Spotlight"),
            .hotkey(keys: ["Command", "Return"], intent: "Insert page break"),
            .scroll(point: NormalizedPoint(x: 500, y: 500), direction: .down, magnitudeInPixels: 300, intent: "Scroll email list"),
            .move(point: NormalizedPoint(x: 250, y: 750), intent: "Hover Delete button"),
            .annotateScreen(shape: .circle, point: NormalizedPoint(x: 250, y: 750), endPoint: nil, radius: 48, label: "Delete", intent: "Highlight Delete button"),
            .overlayTextCard(id: "c1", text: "Click Send to finish", point: NormalizedPoint(x: 400, y: 300), width: 260, bgColor: "green", textColor: nil, fontSize: 16, streaming: false, intent: "Explain Delete button"),
            .overlayArrow(id: "a1", from: NormalizedPoint(x: 400, y: 300), to: NormalizedPoint(x: 250, y: 750), color: "white", curved: true, intent: "Point at Delete"),
            .overlayCircleHighlight(id: "h1", point: NormalizedPoint(x: 250, y: 750), radius: 40, width: nil, height: nil, color: "blue", style: .circle, intent: "Circle Delete"),
            .overlayChecklist(id: "l1", title: "Delete old drafts", items: ["Select", "Delete"], point: NormalizedPoint(x: 500, y: 300), intent: "Show checklist"),
            .overlayCheckItem(id: "l1", index: 0, checked: true, intent: "Check step"),
            .overlaySketch(id: "s1", paths: [[NormalizedPoint(x: 100, y: 100), NormalizedPoint(x: 200, y: 200)]], label: "Diagram", point: NormalizedPoint(x: 100, y: 100), color: "white", intent: "Draw sketch"),
            .overlayBadgeLabel(id: "b1", text: "Step 1", point: NormalizedPoint(x: 100, y: 100), color: "dark", intent: "Add badge"),
            .overlayClear(id: "all", intent: "Clear overlays"),
            .openCameraPreview(intent: "Open camera"),
            .closeCameraPreview(intent: "Close camera")
        ]

        for action in benignActions {
            let result = SafetyClassifier.evaluate(action: action)
            #expect(result.requiresConfirmation == false, "False positive confirmation on: \(action.compactSummary) / \(action.intent)")
            #expect(result.isBlocked == false)
        }
    }

    @Test("Honors built-in Gemini 4 safety_decision require_confirmation and blocked")
    func builtInSafetyDecisionPrecedence() {
        let benignClick = ComputerUseAction.click(point: NormalizedPoint(x: 750, y: 750), intent: "Click Save Document")

        let confirmDecision = SafetyDecision(decision: "require_confirmation", explanation: "Modifies user files.")
        let confirmEval = SafetyClassifier.evaluate(action: benignClick, builtInDecision: confirmDecision)
        #expect(confirmEval.requiresConfirmation == true)
        #expect(confirmEval.isBlocked == false)
        #expect(confirmEval.isBuiltInDecision == true)

        let blockDecision = SafetyDecision(decision: "blocked", explanation: "Prompt injection detected.")
        let blockEval = SafetyClassifier.evaluate(action: benignClick, builtInDecision: blockDecision)
        #expect(blockEval.isBlocked == true)
        #expect(blockEval.requiresConfirmation == false)
        #expect(blockEval.isBuiltInDecision == true)
    }

    // MARK: - Voice Confirmation Matcher (Finalized-Only Approval Safety)

    @Test("Finalized-only voice confirmation rejects interim approvals and prevents bare '好'/'行' substring false positives")
    func voiceConfirmationMatching() {
        // 1. Interim transcripts MUST NEVER approve (even for unambiguous phrases like "yes" or "好的")!
        let interimCandidates = ["yes", "Yes!", "go ahead", "ok", "好", "好的", "行", "确认", "好像"]
        for phrase in interimCandidates {
            #expect(VoiceConfirmationMatcher.match(phrase, isInterim: true) == nil, "Interim transcript '\(phrase)' must NEVER approve")
        }

        // 2. Rejections STILL fire immediately on interim transcripts for fail-safe cancellation!
        let interimRejects = ["no", "cancel", "stop", "不要", "取消", "算了", "好像不对", "别发"]
        for phrase in interimRejects {
            #expect(VoiceConfirmationMatcher.match(phrase, isInterim: true) == .reject, "Expected fail-safe interim .reject for '\(phrase)'")
        }

        // 3. Finalized affirmative phrases approve cleanly
        let approves = ["yes", "Yes!", "go ahead", "Go ahead and send it", "confirm", "ok", "okay", "do it", "好", "行", "好的", "发吧", "确认", "可以"]
        for phrase in approves {
            #expect(VoiceConfirmationMatcher.match(phrase, isInterim: false) == .approve, "Expected .approve for finalized '\(phrase)'")
        }

        // 4. Finalized negative phrases ALWAYS win over affirmative words
        let rejects = ["no", "cancel", "stop", "don't", "do not send it", "no, go ahead", "wait", "算了", "取消", "不要", "好像不对", "不行", "不好"]
        for phrase in rejects {
            #expect(VoiceConfirmationMatcher.match(phrase, isInterim: false) == .reject, "Expected .reject for '\(phrase)'")
        }

        // 5. Ambiguous/neutral phrases containing '好' or '行' as substrings MUST NOT false-positive approve!
        let neutral = ["", "   ", "what is the weather?", "change the color to blue", "yesterday", "好像", "好像是这样", "执行一下看看", "不好说吗", "你好"]
        for phrase in neutral {
            #expect(VoiceConfirmationMatcher.match(phrase, isInterim: false) != .approve, "Must NEVER approve neutral/ambiguous phrase '\(phrase)'")
        }
    }

    @Test("ApprovedActionToken deduplicates follow-up high-stakes action within 10s window and expires cleanly")
    func approvedActionTokenDeduplication() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        let token = ApprovedActionToken(
            category: .communicationTool,
            actionSummary: "Send email",
            normalizedPoint: NormalizedPoint(x: 720, y: 680),
            approvedAt: t0
        )

        let nearbyClick = ComputerUseAction.click(point: NormalizedPoint(x: 735, y: 690), intent: "Send email")
        #expect(token.matches(action: nearbyClick, category: .communicationTool, at: t0.addingTimeInterval(3.0)) == true)

        // Expired after > 10s
        #expect(token.matches(action: nearbyClick, category: .communicationTool, at: t0.addingTimeInterval(11.0)) == false)

        // Different category & far-away click without matching summary must NOT match
        let unrelatedDelete = ComputerUseAction.click(point: NormalizedPoint(x: 120, y: 120), intent: "Delete archive")
        #expect(token.matches(action: unrelatedDelete, category: .destructiveAction, at: t0.addingTimeInterval(2.0)) == false)

        // Explicit second request_confirmation must NEVER be bypassed by an earlier token
        let secondPrompt = ComputerUseAction.requestConfirmation(actionSummary: "Send email", reason: "Second send", point: NormalizedPoint(x: 720, y: 680))
        #expect(token.matches(action: secondPrompt, category: .communicationTool, at: t0.addingTimeInterval(1.0)) == false)
    }

    @Test("ComputerUseExecutor throws typed accessibilityPermissionRequired instead of silently faking ok when untrusted")
    func executorChecksAccessibilityTrustBeforeActuation() async throws {
        let untrustedExecutor = ComputerUseExecutor(trustCheck: { false })
        let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)

        await #expect(throws: ComputerUseExecutionError.accessibilityPermissionRequired) {
            try await untrustedExecutor.execute(
                .click(point: NormalizedPoint(x: 500, y: 500), intent: "Click button"),
                in: bounds,
                speed: .fast,
                onOverlayEffect: { _ in }
            )
        }

        // Pure wait does not post HID CGEvents and succeeds even without Accessibility
        try await untrustedExecutor.execute(
            .wait(seconds: 0, intent: "Brief pause"),
            in: bounds,
            speed: .fast,
            onOverlayEffect: { _ in }
        )
    }

    // MARK: - Physical Mouse Takeover, Confirmation Tab/Esc & Double-Escape Abort Detector

    @Test("Ignores synthetic OpenSkyDive CGEvents stamped with syntheticEventMagic")
    func ignoresSyntheticEvents() {
        var detector = HumanTakeoverDetector()
        detector.setAgentActing(true)
        detector.setAwaitingConfirmation(true)

        let magic = OpenSkyDiveConstants.syntheticEventMagic

        // Large synthetic cursor glide and click must NEVER trigger takeover
        #expect(detector.processMouseEvent(isClick: false, location: CGPoint(x: 100, y: 100), eventSourceUserData: magic, timestamp: 1.00) == nil)
        #expect(detector.processMouseEvent(isClick: false, location: CGPoint(x: 600, y: 400), eventSourceUserData: magic, timestamp: 1.05) == nil)
        #expect(detector.processMouseEvent(isClick: true, location: CGPoint(x: 600, y: 400), eventSourceUserData: magic, timestamp: 1.06) == nil)
        #expect(detector.isAgentActing == true)

        // Synthetic Tab or Escape presses must NEVER trigger confirmation or abort
        #expect(detector.processKeyDown(keyCode: Int64(kVK_Tab), hasModifierKeys: false, eventSourceUserData: magic, timestamp: 1.50) == nil)
        #expect(detector.isAwaitingConfirmation == true)
        #expect(detector.processKeyDown(keyCode: Int64(kVK_Escape), eventSourceUserData: magic, timestamp: 2.00) == nil)
        #expect(detector.processKeyDown(keyCode: Int64(kVK_Escape), eventSourceUserData: magic, timestamp: 2.10) == nil)
        #expect(detector.isAgentActing == true)
    }

    @Test("Intercepts unmodified Tab/Esc ONLY while awaiting confirmation (never swallows Cmd+Tab)")
    func confirmationTabAndEscapeInterception() {
        var detector = HumanTakeoverDetector()

        // When NOT awaiting confirmation, Tab is ignored
        #expect(detector.processKeyDown(keyCode: Int64(kVK_Tab), hasModifierKeys: false, eventSourceUserData: 0, timestamp: 1.0) == nil)

        // When awaiting confirmation: Cmd+Tab (app switcher) must NOT trigger approval
        detector.setAwaitingConfirmation(true)
        #expect(detector.processKeyDown(keyCode: Int64(kVK_Tab), hasModifierKeys: true, eventSourceUserData: 0, timestamp: 1.5) == nil)
        #expect(detector.isAwaitingConfirmation == true)

        // Unmodified Tab approves immediately and clears confirmation flag
        let approve = detector.processKeyDown(keyCode: Int64(kVK_Tab), hasModifierKeys: false, eventSourceUserData: 0, timestamp: 2.0)
        #expect(approve == .approveConfirmationTab)
        #expect(detector.isAwaitingConfirmation == false)

        // Subsequent Tab is ignored again
        #expect(detector.processKeyDown(keyCode: Int64(kVK_Tab), hasModifierKeys: false, eventSourceUserData: 0, timestamp: 2.1) == nil)

        // Unmodified Escape cancels confirmation immediately
        detector.setAwaitingConfirmation(true)
        let cancel = detector.processKeyDown(keyCode: Int64(kVK_Escape), hasModifierKeys: false, eventSourceUserData: 0, timestamp: 3.0)
        #expect(cancel == .cancelConfirmationEscape)
        #expect(detector.isAwaitingConfirmation == false)
    }

    @Test("Real click yields immediately while acting, ignored while idle")
    func realClickTakeover() {
        var detector = HumanTakeoverDetector()

        // While not acting: real click does not emit takeover
        #expect(detector.processMouseEvent(isClick: true, location: CGPoint(x: 320, y: 240), eventSourceUserData: 0, timestamp: 1.0) == nil)

        // While acting: real click yields immediately
        detector.setAgentActing(true)
        let event = detector.processMouseEvent(isClick: true, location: CGPoint(x: 320, y: 240), eventSourceUserData: 0, timestamp: 2.0)
        #expect(event == .physicalMouseTakeover(location: CGPoint(x: 320, y: 240)))
        #expect(detector.isAgentActing == false)
    }

    @Test("Physical mouse movement >18pt within 300ms yields, small jitter or slow drift ignored")
    func physicalMouseMotionThresholds() {
        var detector = HumanTakeoverDetector()
        detector.setAgentActing(true)

        // Small desk jitter (total 12pt < 18pt) within 300ms -> no yield
        #expect(detector.processMouseEvent(isClick: false, location: CGPoint(x: 500, y: 500), eventSourceUserData: 0, timestamp: 10.00) == nil)
        #expect(detector.processMouseEvent(isClick: false, location: CGPoint(x: 506, y: 500), eventSourceUserData: 0, timestamp: 10.05) == nil)
        #expect(detector.processMouseEvent(isClick: false, location: CGPoint(x: 512, y: 500), eventSourceUserData: 0, timestamp: 10.10) == nil)
        #expect(detector.isAgentActing == true)

        // Window expires (>300ms later) -> accumulator resets cleanly
        #expect(detector.processMouseEvent(isClick: false, location: CGPoint(x: 522, y: 500), eventSourceUserData: 0, timestamp: 10.50) == nil)
        #expect(detector.isAgentActing == true)

        // Intentional physical move >= 18pt within 300ms (10pt + 10pt = 20pt in 80ms) -> yields!
        #expect(detector.processMouseEvent(isClick: false, location: CGPoint(x: 532, y: 500), eventSourceUserData: 0, timestamp: 10.54) == nil)
        let yieldEvent = detector.processMouseEvent(isClick: false, location: CGPoint(x: 542, y: 500), eventSourceUserData: 0, timestamp: 10.58)
        #expect(yieldEvent == .physicalMouseTakeover(location: CGPoint(x: 542, y: 500)))
        #expect(detector.isAgentActing == false)
    }

    @Test("Double-Escape within 400ms aborts immediately; slower presses or other keys do not")
    func doubleEscapeAbortWindow() {
        var detector = HumanTakeoverDetector()
        detector.setAgentActing(true)

        // Non-Escape keys never abort
        #expect(detector.processKeyDown(keyCode: Int64(kVK_Space), eventSourceUserData: 0, timestamp: 1.00) == nil)
        #expect(detector.processKeyDown(keyCode: Int64(kVK_Space), eventSourceUserData: 0, timestamp: 1.10) == nil)

        // Two Escapes separated by > 0.40s -> no abort
        #expect(detector.processKeyDown(keyCode: Int64(kVK_Escape), eventSourceUserData: 0, timestamp: 5.00) == nil)
        #expect(detector.processKeyDown(keyCode: Int64(kVK_Escape), eventSourceUserData: 0, timestamp: 5.55) == nil)
        #expect(detector.isAgentActing == true)

        // Second Escape within 0.25s of 5.55 -> instant abort!
        let abort = detector.processKeyDown(keyCode: Int64(kVK_Escape), eventSourceUserData: 0, timestamp: 5.80)
        #expect(abort == .doubleEscapeAbort)
        #expect(detector.isAgentActing == false)

        // Third Escape immediately after does not double-fire
        #expect(detector.processKeyDown(keyCode: Int64(kVK_Escape), eventSourceUserData: 0, timestamp: 5.90) == nil)
    }
}
