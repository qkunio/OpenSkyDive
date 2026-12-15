import AppKit
import Carbon.HIToolbox
import CoreGraphics
import Foundation
import Synchronization

/// Pure, deterministic state machine for human-in-the-loop abort & takeover detection.
/// Separated from OS hooks so unit tests can exhaustively verify synthetic-event filtering,
/// >18pt / 300ms physical mouse movement takeover, real click takeover, and <400ms double-Escape abort.
public struct HumanTakeoverDetector: Sendable, Equatable {
    public let syntheticMagic: Int64
    public let doubleEscapeWindow: TimeInterval
    public let mouseTakeoverDistancePts: Double
    public let mouseMovementWindow: TimeInterval

    public private(set) var isAgentActing: Bool = false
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

    /// Evaluates a keyDown event; emits `.doubleEscapeAbort` on two non-synthetic Escape presses
    /// within `doubleEscapeWindow` seconds.
    public mutating func processKeyDown(
        keyCode: Int64,
        eventSourceUserData: Int64,
        timestamp: TimeInterval
    ) -> HumanControlEvent? {
        guard eventSourceUserData != syntheticMagic else { return nil }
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
/// 1) Global `Control + Space` hotkey via Carbon `RegisterEventHotKey` (falls back to `Option + Space` on conflict; works without Accessibility!)
/// 2) Unified `.listenOnly` `CGEventTap` for double-`Escape` instant abort + physical mouse takeover
/// 3) Local `NSEvent` keyDown fallback so double-`Escape` still works when our own capsule has focus
public final class HumanControlService: HumanControlMonitoring, @unchecked Sendable {
    private struct DetectorState {
        var detector = HumanTakeoverDetector()
        var onEvent: (@Sendable (HumanControlEvent) -> Void)?
    }

    private final class HotKeyBox {
        let onTrigger: @Sendable () -> Void
        init(_ onTrigger: @escaping @Sendable () -> Void) {
            self.onTrigger = onTrigger
        }
    }

    private let detectorLock = Mutex<DetectorState>(DetectorState())

    // Main-actor owned OS handles (Carbon HotKey, CGEventTap on main run loop, NSEvent local monitor)
    @MainActor private var hotKeyRef: EventHotKeyRef?
    @MainActor private var eventHandlerRef: EventHandlerRef?
    @MainActor private var retainedHotKeyBox: Unmanaged<HotKeyBox>?
    @MainActor private var eventTap: CFMachPort?
    @MainActor private var tapRunLoopSource: CFRunLoopSource?
    @MainActor private var retainedTapSelf: Unmanaged<HumanControlService>?
    @MainActor private var localKeyMonitor: Any?

    public init() {}

    public func start(onEvent: @escaping @Sendable (HumanControlEvent) -> Void) async throws {
        detectorLock.withLock { state in
            state.onEvent = onEvent
        }
        await MainActor.run {
            self.stopMainActorResources()
            self.registerGlobalHotKey(onEvent: onEvent)
            let tapInstalled = self.installCGEventTap()
            if !tapInstalled {
                // Keep local double-Escape working even before Accessibility is granted
                self.installLocalEscapeFallback()
            }
        }
    }

    public func stop() async {
        detectorLock.withLock { state in
            state.onEvent = nil
            state.detector.setAgentActing(false)
        }
        await MainActor.run {
            self.stopMainActorResources()
        }
    }

    public func setAgentActing(_ acting: Bool) async {
        detectorLock.withLock { state in
            state.detector.setAgentActing(acting)
        }
        // If Accessibility was granted after initial start(), lazily upgrade from local fallback to global CGEventTap
        if acting && AXIsProcessTrusted() {
            await MainActor.run {
                if self.eventTap == nil {
                    if self.installCGEventTap(), let localMonitor = self.localKeyMonitor {
                        NSEvent.removeMonitor(localMonitor)
                        self.localKeyMonitor = nil
                    }
                }
            }
        }
    }

    // MARK: - Carbon Global HotKey (Control+Space, fallback Option+Space)

    @MainActor
    private func registerGlobalHotKey(onEvent: @escaping @Sendable (HumanControlEvent) -> Void) {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let box = HotKeyBox {
            onEvent(.toggleCapsuleHotkey)
        }
        let unmanaged = Unmanaged.passRetained(box)
        self.retainedHotKeyBox = unmanaged

        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData -> OSStatus in
                guard let userData else { return OSStatus(eventNotHandledErr) }
                let box = Unmanaged<HotKeyBox>.fromOpaque(userData).takeUnretainedValue()
                box.onTrigger()
                return noErr
            },
            1,
            &eventType,
            unmanaged.toOpaque(),
            &eventHandlerRef
        )
        guard installStatus == noErr else {
            unregisterGlobalHotKey()
            return
        }

        let hotKeyID = EventHotKeyID(signature: Self.fourCharCode("OSDV"), id: 1)
        let primaryStatus = RegisterEventHotKey(
            UInt32(kVK_Space),
            UInt32(controlKey),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        if primaryStatus != noErr {
            // Fallback to Option+Space if Control+Space is already claimed by another app/IME
            let fallbackStatus = RegisterEventHotKey(
                UInt32(kVK_Space),
                UInt32(optionKey),
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &hotKeyRef
            )
            if fallbackStatus != noErr {
                unregisterGlobalHotKey()
            }
        }
    }

    @MainActor
    private func unregisterGlobalHotKey() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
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

    // MARK: - Unified Listen-Only CGEventTap

    @MainActor
    @discardableResult
    private func installCGEventTap() -> Bool {
        let mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.mouseMoved.rawValue) |
            (1 << CGEventType.leftMouseDown.rawValue) |
            (1 << CGEventType.rightMouseDown.rawValue) |
            (1 << CGEventType.otherMouseDown.rawValue) |
            (1 << CGEventType.leftMouseDragged.rawValue)

        let unmanaged = Unmanaged.passRetained(self)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo -> Unmanaged<CGEvent>? in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let service = Unmanaged<HumanControlService>.fromOpaque(userInfo).takeUnretainedValue()
                service.handleCGEvent(type: type, event: event)
                return Unmanaged.passUnretained(event)
            },
            userInfo: unmanaged.toOpaque()
        ) else {
            unmanaged.release()
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.retainedTapSelf = unmanaged
        self.eventTap = tap
        self.tapRunLoopSource = source
        return true
    }

    @MainActor
    private func installLocalEscapeFallback() {
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if Int64(event.keyCode) == Int64(kVK_Escape) {
                let now = ProcessInfo.processInfo.systemUptime
                let userData = event.cgEvent?.getIntegerValueField(.eventSourceUserData) ?? 0
                let emitted: (HumanControlEvent, (@Sendable (HumanControlEvent) -> Void))? = self.detectorLock.withLock { state in
                    guard let onEvent = state.onEvent,
                          let result = state.detector.processKeyDown(
                            keyCode: Int64(event.keyCode),
                            eventSourceUserData: userData,
                            timestamp: now
                          ) else {
                        return nil
                    }
                    return (result, onEvent)
                }
                if let (controlEvent, callback) = emitted {
                    callback(controlEvent)
                }
            }
            return event
        }
    }

    @MainActor
    private func stopMainActorResources() {
        unregisterGlobalHotKey()

        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            if let source = tapRunLoopSource {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            }
            CFMachPortInvalidate(tap)
            self.eventTap = nil
            self.tapRunLoopSource = nil
        }
        if let retainedTapSelf {
            retainedTapSelf.release()
            self.retainedTapSelf = nil
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
    }

    private func handleCGEvent(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            Task { @MainActor [weak self] in
                if let tap = self?.eventTap {
                    CGEvent.tapEnable(tap: tap, enable: true)
                }
            }
            return
        }

        let userData = event.getIntegerValueField(.eventSourceUserData)
        let now = ProcessInfo.processInfo.systemUptime

        let emitted: (HumanControlEvent, (@Sendable (HumanControlEvent) -> Void))? = detectorLock.withLock { state in
            guard let onEvent = state.onEvent else { return nil }
            let detected: HumanControlEvent?
            switch type {
            case .keyDown:
                let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
                detected = state.detector.processKeyDown(
                    keyCode: keyCode,
                    eventSourceUserData: userData,
                    timestamp: now
                )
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
            return (detected, onEvent)
        }

        if let (controlEvent, callback) = emitted {
            callback(controlEvent)
        }
    }

    private static func fourCharCode(_ string: String) -> OSType {
        var result: OSType = 0
        for byte in string.utf8.prefix(4) {
            result = (result << 8) + OSType(byte)
        }
        return result
    }
}
