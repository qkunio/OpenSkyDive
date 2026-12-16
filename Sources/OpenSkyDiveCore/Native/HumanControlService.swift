import AppKit
import Carbon.HIToolbox
import CoreGraphics
import Foundation
import Synchronization

/// Pure, deterministic state machine for human-in-the-loop abort, confirmation Tab/Esc interception,
/// and physical mouse takeover detection.
public struct HumanTakeoverDetector: Sendable, Equatable {
    public let syntheticMagic: Int64
    public let doubleEscapeWindow: TimeInterval
    public let mouseTakeoverDistancePts: Double
    public let mouseMovementWindow: TimeInterval

    public private(set) var isAgentActing: Bool = false
    public private(set) var isAwaitingConfirmation: Bool = false
    private var lastEscapeTimestamp: TimeInterval?
    private var accumulatedMouseDistance: Double = 0
    private var lastMousePoint: CGPoint?
    private var mouseWindowStart: TimeInterval?

    public init(
        syntheticMagic: Int64 = OpenSkyDiveConstants.syntheticEventMagic,
        doubleEscapeWindow: TimeInterval = 0.40,
        mouseTakeoverDistancePts: Double = 18.0,
        mouseMovementWindow: TimeInterval = 0.30
    ) {
        self.syntheticMagic = syntheticMagic
        self.doubleEscapeWindow = doubleEscapeWindow
        self.mouseTakeoverDistancePts = mouseTakeoverDistancePts
        self.mouseMovementWindow = mouseMovementWindow
    }

    public mutating func setAgentActing(_ acting: Bool) {
        isAgentActing = acting
        accumulatedMouseDistance = 0
        lastMousePoint = nil
        mouseWindowStart = nil
    }

    public mutating func setAwaitingConfirmation(_ awaiting: Bool) {
        isAwaitingConfirmation = awaiting
    }

    /// Evaluates a keyDown event without modifier flags (backward-compatible helper).
    public mutating func processKeyDown(
        keyCode: Int64,
        eventSourceUserData: Int64,
        timestamp: TimeInterval
    ) -> HumanControlEvent? {
        processKeyDown(
            keyCode: keyCode,
            hasModifierKeys: false,
            eventSourceUserData: eventSourceUserData,
            timestamp: timestamp
        )
    }

    /// Evaluates a keyDown event:
    /// - While `isAwaitingConfirmation == true`, unmodified `Tab` emits `.approveConfirmationTab` and `Escape` emits `.cancelConfirmationEscape`.
    /// - Otherwise, two non-synthetic `Escape` presses within `doubleEscapeWindow` emit `.doubleEscapeAbort`.
    public mutating func processKeyDown(
        keyCode: Int64,
        hasModifierKeys: Bool,
        eventSourceUserData: Int64,
        timestamp: TimeInterval
    ) -> HumanControlEvent? {
        guard eventSourceUserData != syntheticMagic else { return nil }

        if isAwaitingConfirmation && !hasModifierKeys {
            if keyCode == Int64(kVK_Tab) {
                isAwaitingConfirmation = false
                return .approveConfirmationTab
            }
            if keyCode == Int64(kVK_Escape) {
                isAwaitingConfirmation = false
                lastEscapeTimestamp = timestamp
                return .cancelConfirmationEscape
            }
        }

        guard keyCode == Int64(kVK_Escape) else { return nil }

        if let prev = lastEscapeTimestamp {
            let delta = timestamp - prev
            if delta >= 0 && delta <= doubleEscapeWindow {
                lastEscapeTimestamp = nil
                isAgentActing = false
                return .doubleEscapeAbort
            }
        }
        lastEscapeTimestamp = timestamp
        return nil
    }

    /// Evaluates a mouse event; ignores synthetic events stamped with `syntheticMagic`.
    /// When `isAgentActing == true`, emits `.physicalMouseTakeover` immediately on a real click
    /// or once physical pointer motion exceeds `mouseTakeoverDistancePts` within `mouseMovementWindow`.
    public mutating func processMouseEvent(
        isClick: Bool,
        location: CGPoint,
        eventSourceUserData: Int64,
        timestamp: TimeInterval
    ) -> HumanControlEvent? {
        guard eventSourceUserData != syntheticMagic else { return nil }
        guard isAgentActing else { return nil }

        if isClick {
            setAgentActing(false)
            return .physicalMouseTakeover(location: location)
        }

        guard let start = mouseWindowStart,
              let prev = lastMousePoint,
              (timestamp - start) <= mouseMovementWindow else {
            mouseWindowStart = timestamp
            lastMousePoint = location
            accumulatedMouseDistance = 0
            return nil
        }

        let delta = hypot(location.x - prev.x, location.y - prev.y)
        accumulatedMouseDistance += delta
        lastMousePoint = location

        if accumulatedMouseDistance >= mouseTakeoverDistancePts {
            setAgentActing(false)
            return .physicalMouseTakeover(location: location)
        }
        return nil
    }
}

/// Native macOS human-in-the-loop monitor:
/// 1) Customizable Carbon global HUD hotkey (default `⌃Space`, fallback `⌥Space` when claimed by IME, publishing the exact registered label)
///    + global Voice toggle hotkey (`⌃⇧D`, customizable) so switching Voice works from any app!
/// 2) Unified `CGEventTap` running on a **dedicated high-priority background `CFRunLoop` thread** (NEVER `CFRunLoopGetMain()`!)
///    so OpenSkyDive's SwiftUI layout can never stall system-wide mouse or keyboard input.
/// 3) Local `NSEvent` keyDown monitor for `⌘D` when HUD is focused + non-AX confirmation/Esc×2 fallback.
public final class HumanControlService: HumanControlMonitoring, @unchecked Sendable {
    private struct DetectorState {
        var detector = HumanTakeoverDetector()
        var onEvent: (@Sendable (HumanControlEvent) -> Void)?
        var hasGlobalTap: Bool = false
        var activeToggleLabel: String = "⌃ Space"
        var toggleKeyCode: UInt32 = UInt32(kVK_Space)
        var toggleModifiers: UInt32 = UInt32(controlKey)
        var voiceKeyCode: UInt32 = UInt32(kVK_ANSI_D)
        var voiceModifiers: UInt32 = UInt32(controlKey | shiftKey)
        var isShortcutRecordingActive: Bool = false
    }

    private struct TapThreadState: @unchecked Sendable {
        var thread: Thread?
        var runLoop: CFRunLoop?
        var eventTap: CFMachPort?
        var runLoopSource: CFRunLoopSource?
        var retainedSelf: Unmanaged<HumanControlService>?
    }

    private final class HotKeyBox {
        let onTrigger: @Sendable (UInt32) -> Void
        init(_ onTrigger: @escaping @Sendable (UInt32) -> Void) {
            self.onTrigger = onTrigger
        }
    }

    private static let toggleHotKeyID: UInt32 = 1
    private static let voiceHotKeyID: UInt32 = 2

    private let detectorLock = Mutex<DetectorState>(DetectorState())
    private let tapLock = Mutex<TapThreadState>(TapThreadState())

    // Main-actor owned OS handles (Carbon HotKeys & local NSEvent monitor)
    @MainActor private var toggleHotKeyRef: EventHotKeyRef?
    @MainActor private var voiceHotKeyRef: EventHotKeyRef?
    @MainActor private var eventHandlerRef: EventHandlerRef?
    @MainActor private var retainedHotKeyBox: Unmanaged<HotKeyBox>?
    @MainActor private var localKeyMonitor: Any?

    public init() {}

    public func start(onEvent: @escaping @Sendable (HumanControlEvent) -> Void) async throws {
        let (tKey, tMod, vKey, vMod) = detectorLock.withLock { state -> (UInt32, UInt32, UInt32, UInt32) in
            state.onEvent = onEvent
            return (state.toggleKeyCode, state.toggleModifiers, state.voiceKeyCode, state.voiceModifiers)
        }

        stopBackgroundEventTap()
        let tapInstalled = startBackgroundEventTap()
        detectorLock.withLock { $0.hasGlobalTap = tapInstalled }

        await MainActor.run {
            self.stopMainActorResources()
            self.installHotKeyHandler(onEvent: onEvent)
            let label = self.registerToggleHotKey(keyCode: tKey, carbonModifiers: tMod)
            self.detectorLock.withLock { $0.activeToggleLabel = label }
            self.registerVoiceHotKey(keyCode: vKey, carbonModifiers: vMod)
            self.installLocalKeyMonitor()
        }
    }

    public func stop() async {
        detectorLock.withLock { state in
            state.onEvent = nil
            state.hasGlobalTap = false
            state.detector.setAgentActing(false)
            state.detector.setAwaitingConfirmation(false)
        }
        stopBackgroundEventTap()
        await MainActor.run {
            self.stopMainActorResources()
        }
    }

    public func setAgentActing(_ acting: Bool) async {
        detectorLock.withLock { state in
            state.detector.setAgentActing(acting)
        }
        if acting && AXIsProcessTrusted() {
            ensureBackgroundTapInstalledIfTrusted()
        }
    }

    public func setAwaitingConfirmation(_ awaiting: Bool) async {
        detectorLock.withLock { state in
            state.detector.setAwaitingConfirmation(awaiting)
        }
        if awaiting && AXIsProcessTrusted() {
            ensureBackgroundTapInstalledIfTrusted()
        }
    }

    public func setShortcutRecordingActive(_ recording: Bool) async {
        let snapshot = detectorLock.withLock { state -> (UInt32, UInt32, UInt32, UInt32) in
            state.isShortcutRecordingActive = recording
            return (state.toggleKeyCode, state.toggleModifiers, state.voiceKeyCode, state.voiceModifiers)
        }
        let updatedLabel = await MainActor.run { () -> String? in
            if recording {
                if let ref = self.toggleHotKeyRef {
                    UnregisterEventHotKey(ref)
                    self.toggleHotKeyRef = nil
                }
                if let ref = self.voiceHotKeyRef {
                    UnregisterEventHotKey(ref)
                    self.voiceHotKeyRef = nil
                }
                return nil
            } else if self.eventHandlerRef != nil {
                let label = self.registerToggleHotKey(keyCode: snapshot.0, carbonModifiers: snapshot.1)
                self.registerVoiceHotKey(keyCode: snapshot.2, carbonModifiers: snapshot.3)
                return label
            }
            return nil
        }
        if let updatedLabel {
            detectorLock.withLock { $0.activeToggleLabel = updatedLabel }
        }
    }

    public func updateGlobalToggleShortcut(keyCode: UInt32, carbonModifiers: UInt32) async -> String {
        let isRecording = detectorLock.withLock { state -> Bool in
            state.toggleKeyCode = keyCode
            state.toggleModifiers = carbonModifiers
            return state.isShortcutRecordingActive
        }
        let label: String
        if isRecording {
            label = Self.formatCarbonShortcut(keyCode: keyCode, carbonModifiers: carbonModifiers)
        } else {
            label = await MainActor.run {
                self.registerToggleHotKey(keyCode: keyCode, carbonModifiers: carbonModifiers)
            }
        }
        detectorLock.withLock { $0.activeToggleLabel = label }
        return label
    }

    public func updateVoiceToggleShortcut(keyCode: UInt32, carbonModifiers: UInt32) async {
        let isRecording = detectorLock.withLock { state -> Bool in
            state.voiceKeyCode = keyCode
            state.voiceModifiers = carbonModifiers
            return state.isShortcutRecordingActive
        }
        guard !isRecording else { return }
        await MainActor.run {
            self.registerVoiceHotKey(keyCode: keyCode, carbonModifiers: carbonModifiers)
        }
    }

    public func activeGlobalHotkeyLabel() async -> String {
        detectorLock.withLock { $0.activeToggleLabel }
    }

    // MARK: - Carbon Global HotKeys (Customizable Toggle + Global Voice Toggle)

    @MainActor
    private func installHotKeyHandler(onEvent: @escaping @Sendable (HumanControlEvent) -> Void) {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let box = HotKeyBox { hotKeyID in
            switch hotKeyID {
            case Self.toggleHotKeyID:
                onEvent(.toggleCapsuleHotkey)
            case Self.voiceHotKeyID:
                onEvent(.toggleInputModeHotkey)
            default:
                break
            }
        }
        let unmanaged = Unmanaged.passRetained(box)
        self.retainedHotKeyBox = unmanaged

        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, eventRef, userData -> OSStatus in
                guard let userData, let eventRef else { return OSStatus(eventNotHandledErr) }
                var hkID = EventHotKeyID()
                let err = GetEventParameter(
                    eventRef,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hkID
                )
                guard err == noErr else { return err }
                let box = Unmanaged<HotKeyBox>.fromOpaque(userData).takeUnretainedValue()
                box.onTrigger(hkID.id)
                return noErr
            },
            1,
            &eventType,
            unmanaged.toOpaque(),
            &eventHandlerRef
        )
        if installStatus != noErr {
            unregisterAllHotKeys()
        }
    }

    @MainActor
    @discardableResult
    private func registerToggleHotKey(keyCode: UInt32, carbonModifiers: UInt32) -> String {
        if let existing = toggleHotKeyRef {
            UnregisterEventHotKey(existing)
            toggleHotKeyRef = nil
        }

        let hkID = EventHotKeyID(signature: Self.fourCharCode("OSDV"), id: Self.toggleHotKeyID)
        let primaryStatus = RegisterEventHotKey(
            keyCode,
            carbonModifiers,
            hkID,
            GetApplicationEventTarget(),
            0,
            &toggleHotKeyRef
        )
        if primaryStatus == noErr {
            return Self.formatCarbonShortcut(keyCode: keyCode, carbonModifiers: carbonModifiers)
        }

        // If default Control+Space is claimed by macOS Chinese/English IME switch, fall back to Option+Space
        // and explicitly return "⌥ Space" so every UI badge shows the TRUE active shortcut!
        let fallbackKey = UInt32(kVK_Space)
        let fallbackMod = UInt32(optionKey)
        let fallbackStatus = RegisterEventHotKey(
            fallbackKey,
            fallbackMod,
            hkID,
            GetApplicationEventTarget(),
            0,
            &toggleHotKeyRef
        )
        if fallbackStatus == noErr {
            return Self.formatCarbonShortcut(keyCode: fallbackKey, carbonModifiers: fallbackMod)
        }

        // Last resort fallback: Control+Option+Space
        let thirdMod = UInt32(controlKey | optionKey)
        if RegisterEventHotKey(fallbackKey, thirdMod, hkID, GetApplicationEventTarget(), 0, &toggleHotKeyRef) == noErr {
            return Self.formatCarbonShortcut(keyCode: fallbackKey, carbonModifiers: thirdMod)
        }

        return Self.formatCarbonShortcut(keyCode: keyCode, carbonModifiers: carbonModifiers)
    }

    @MainActor
    private func registerVoiceHotKey(keyCode: UInt32, carbonModifiers: UInt32) {
        if let existing = voiceHotKeyRef {
            UnregisterEventHotKey(existing)
            voiceHotKeyRef = nil
        }
        let hkID = EventHotKeyID(signature: Self.fourCharCode("OSDV"), id: Self.voiceHotKeyID)
        _ = RegisterEventHotKey(
            keyCode,
            carbonModifiers,
            hkID,
            GetApplicationEventTarget(),
            0,
            &voiceHotKeyRef
        )
    }

    @MainActor
    private func unregisterAllHotKeys() {
        if let ref = toggleHotKeyRef {
            UnregisterEventHotKey(ref)
            toggleHotKeyRef = nil
        }
        if let ref = voiceHotKeyRef {
            UnregisterEventHotKey(ref)
            voiceHotKeyRef = nil
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
        if let retainedHotKeyBox {
            retainedHotKeyBox.release()
            self.retainedHotKeyBox = nil
        }
    }

    // MARK: - Dedicated Background-Thread CGEventTap (Zero Main-Thread Input Freeze Risk!)

    private func ensureBackgroundTapInstalledIfTrusted() {
        let alreadyInstalled = tapLock.withLock { $0.eventTap != nil }
        guard !alreadyInstalled else { return }
        let installed = startBackgroundEventTap()
        detectorLock.withLock { $0.hasGlobalTap = installed }
    }

    @discardableResult
    private func startBackgroundEventTap() -> Bool {
        let readySem = DispatchSemaphore(value: 0)
        let successLock = Mutex<Bool>(false)

        let thread = Thread { [weak self] in
            guard let self else {
                readySem.signal()
                return
            }

            let mask: CGEventMask =
                (1 << CGEventType.keyDown.rawValue) |
                (1 << CGEventType.mouseMoved.rawValue) |
                (1 << CGEventType.leftMouseDown.rawValue) |
                (1 << CGEventType.rightMouseDown.rawValue) |
                (1 << CGEventType.otherMouseDown.rawValue) |
                (1 << CGEventType.leftMouseDragged.rawValue)

            let unmanaged = Unmanaged.passRetained(self)
            let callback: CGEventTapCallBack = { _, type, event, userInfo -> Unmanaged<CGEvent>? in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let service = Unmanaged<HumanControlService>.fromOpaque(userInfo).takeUnretainedValue()
                let shouldConsume = service.handleCGEvent(type: type, event: event)
                return shouldConsume ? nil : Unmanaged.passUnretained(event)
            }

            let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: mask,
                callback: callback,
                userInfo: unmanaged.toOpaque()
            ) ?? CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .listenOnly,
                eventsOfInterest: mask,
                callback: callback,
                userInfo: unmanaged.toOpaque()
            )

            guard let tap else {
                unmanaged.release()
                readySem.signal()
                return
            }

            let rl = CFRunLoopGetCurrent()
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            CFRunLoopAddSource(rl, source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)

            self.tapLock.withLock { state in
                state.runLoop = rl
                state.eventTap = tap
                state.runLoopSource = source
                state.retainedSelf = unmanaged
            }
            successLock.withLock { $0 = true }
            readySem.signal()

            CFRunLoopRun()

            // Cleanup on the tap thread itself right before exit
            let cleanup = self.tapLock.withLock { state -> (CFMachPort?, CFRunLoopSource?, Unmanaged<HumanControlService>?) in
                let res = (state.eventTap, state.runLoopSource, state.retainedSelf)
                state.eventTap = nil
                state.runLoopSource = nil
                state.runLoop = nil
                state.retainedSelf = nil
                state.thread = nil
                return res
            }
            if let t = cleanup.0 {
                CGEvent.tapEnable(tap: t, enable: false)
                if let s = cleanup.1 {
                    CFRunLoopRemoveSource(rl, s, .commonModes)
                }
                CFMachPortInvalidate(t)
            }
            cleanup.2?.release()
        }

        thread.name = "dev.openskydive.eventtap"
        thread.qualityOfService = .userInteractive
        tapLock.withLock { $0.thread = thread }
        thread.start()
        _ = readySem.wait(timeout: .now() + 1.5)
        return successLock.withLock { $0 }
    }

    private func stopBackgroundEventTap() {
        let rl = tapLock.withLock { state -> CFRunLoop? in
            if let tap = state.eventTap {
                CGEvent.tapEnable(tap: tap, enable: false)
            }
            return state.runLoop
        }
        if let rl {
            CFRunLoopStop(rl)
        }
    }

    // MARK: - Local NSEvent Monitor (`⌘D` when HUD is active + non-AX fallback)

    @MainActor
    private func installLocalKeyMonitor() {
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }

            // Bypass ALL local shortcut interception while Settings is actively recording a new shortcut!
            let (isRecording, isCmdDBoundToGlobalToggle) = self.detectorLock.withLock { state in
                (
                    state.isShortcutRecordingActive,
                    state.toggleKeyCode == UInt32(kVK_ANSI_D) && state.toggleModifiers == UInt32(cmdKey)
                )
            }
            if isRecording {
                return event
            }

            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

            // ⌘D toggles Voice connection whenever OpenSkyDive is active (unless rebound to global toggle)
            if !isCmdDBoundToGlobalToggle && flags == .command && event.keyCode == UInt16(kVK_ANSI_D) {
                let callback = self.detectorLock.withLock { $0.onEvent }
                callback?(.toggleInputModeHotkey)
                return nil
            }

            let keyCode = Int64(event.keyCode)
            let hasModifiers = !flags.isDisjoint(with: [.command, .control, .option])
            let now = ProcessInfo.processInfo.systemUptime
            let userData = event.cgEvent?.getIntegerValueField(.eventSourceUserData) ?? 0

            // Only handle Tab / Escape locally when global CGEventTap is NOT installed (prevents double firing!)
            let result: (HumanControlEvent, (@Sendable (HumanControlEvent) -> Void), Bool)? = self.detectorLock.withLock { state in
                guard !state.hasGlobalTap, let onEvent = state.onEvent else { return nil }
                if state.detector.isAwaitingConfirmation && !hasModifiers && (keyCode == Int64(kVK_Tab) || keyCode == Int64(kVK_Escape)) {
                    if let ev = state.detector.processKeyDown(
                        keyCode: keyCode,
                        hasModifierKeys: false,
                        eventSourceUserData: userData,
                        timestamp: now
                    ) {
                        return (ev, onEvent, true)
                    }
                } else if keyCode == Int64(kVK_Escape) {
                    if let ev = state.detector.processKeyDown(
                        keyCode: keyCode,
                        hasModifierKeys: hasModifiers,
                        eventSourceUserData: userData,
                        timestamp: now
                    ) {
                        return (ev, onEvent, false)
                    }
                }
                return nil
            }

            if let (controlEvent, callback, shouldConsume) = result {
                callback(controlEvent)
                if shouldConsume {
                    return nil
                }
            }
            return event
        }
    }

    @MainActor
    private func stopMainActorResources() {
        unregisterAllHotKeys()
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
    }

    /// Runs directly on the dedicated background `CFRunLoop` thread—zero MainActor blocking!
    private func handleCGEvent(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            let tap = tapLock.withLock { $0.eventTap }
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return false
        }

        let userData = event.getIntegerValueField(.eventSourceUserData)
        let now = ProcessInfo.processInfo.systemUptime

        let outcome: (HumanControlEvent, (@Sendable (HumanControlEvent) -> Void), Bool)? = detectorLock.withLock { state in
            guard let onEvent = state.onEvent else { return nil }
            let detected: HumanControlEvent?
            var consume = false

            switch type {
            case .keyDown:
                if state.isShortcutRecordingActive {
                    detected = nil
                    break
                }
                let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
                let flags = event.flags
                let hasModifiers = flags.contains(.maskCommand) || flags.contains(.maskControl) || flags.contains(.maskAlternate)
                detected = state.detector.processKeyDown(
                    keyCode: keyCode,
                    hasModifierKeys: hasModifiers,
                    eventSourceUserData: userData,
                    timestamp: now
                )
                if detected == .approveConfirmationTab || detected == .cancelConfirmationEscape {
                    consume = true
                }
            case .leftMouseDown, .rightMouseDown, .otherMouseDown:
                detected = state.detector.processMouseEvent(
                    isClick: true,
                    location: event.location,
                    eventSourceUserData: userData,
                    timestamp: now
                )
            case .mouseMoved, .leftMouseDragged:
                detected = state.detector.processMouseEvent(
                    isClick: false,
                    location: event.location,
                    eventSourceUserData: userData,
                    timestamp: now
                )
            default:
                detected = nil
            }

            guard let detected else { return nil }
            return (detected, onEvent, consume)
        }

        if let (controlEvent, callback, shouldConsume) = outcome {
            callback(controlEvent)
            return shouldConsume
        }
        return false
    }

    // MARK: - Formatting Helpers

    public static func formatCarbonShortcut(keyCode: UInt32, carbonModifiers: UInt32) -> String {
        var mods = ""
        if (carbonModifiers & UInt32(controlKey)) != 0 { mods += "⌃" }
        if (carbonModifiers & UInt32(optionKey)) != 0 { mods += "⌥" }
        if (carbonModifiers & UInt32(shiftKey)) != 0 { mods += "⇧" }
        if (carbonModifiers & UInt32(cmdKey)) != 0 { mods += "⌘" }

        let keyName: String = switch Int(keyCode) {
        case kVK_Space: "Space"
        case kVK_Return: "⏎"
        case kVK_Tab: "⇥"
        case kVK_Escape: "Esc"
        case kVK_ANSI_A: "A"
        case kVK_ANSI_B: "B"
        case kVK_ANSI_C: "C"
        case kVK_ANSI_D: "D"
        case kVK_ANSI_E: "E"
        case kVK_ANSI_F: "F"
        case kVK_ANSI_G: "G"
        case kVK_ANSI_H: "H"
        case kVK_ANSI_I: "I"
        case kVK_ANSI_J: "J"
        case kVK_ANSI_K: "K"
        case kVK_ANSI_L: "L"
        case kVK_ANSI_M: "M"
        case kVK_ANSI_N: "N"
        case kVK_ANSI_O: "O"
        case kVK_ANSI_P: "P"
        case kVK_ANSI_Q: "Q"
        case kVK_ANSI_R: "R"
        case kVK_ANSI_S: "S"
        case kVK_ANSI_T: "T"
        case kVK_ANSI_U: "U"
        case kVK_ANSI_V: "V"
        case kVK_ANSI_W: "W"
        case kVK_ANSI_X: "X"
        case kVK_ANSI_Y: "Y"
        case kVK_ANSI_Z: "Z"
        default: "Key(\(keyCode))"
        }
        return mods.isEmpty ? keyName : "\(mods) \(keyName)"
    }

    private static func fourCharCode(_ string: String) -> OSType {
        var result: OSType = 0
        for byte in string.utf8.prefix(4) {
            result = (result << 8) + OSType(byte)
        }
        return result
    }
}
