import Carbon.HIToolbox
import CoreGraphics
import Foundation
import Synchronization

/// Native macOS CGEvent executor implementing all 16 official Gemini 4 Desktop Computer Use
/// actuation primitives with `0–999` logical coordinate denormalization, synthetic event tagging,
/// Retina-safe movement paced by `ActionSpeed`, chunked Unicode typing, and synchronized overlay effects.
public final class ComputerUseExecutor: ComputerUseExecuting, @unchecked Sendable {
    private struct KeyState {
        var heldModifierFlags: CGEventFlags = []
    }

    private let eventSource: CGEventSource?
    private let keyStateLock = Mutex<KeyState>(KeyState())

    public init() {
        self.eventSource = CGEventSource(stateID: .hidSystemState)
    }

    public func execute(
        _ action: ComputerUseAction,
        in displayBounds: CGRect,
        speed: ActionSpeed,
        onOverlayEffect: @escaping @Sendable (OverlayEffectKind) -> Void
    ) async throws {
        let bounds = (displayBounds.width > 0 && displayBounds.height > 0)
            ? displayBounds
            : CGDisplayBounds(CGMainDisplayID())

        switch action {
        case .click(let point, _):
            let dest = point.toDisplayPoint(in: bounds)
            await glideMouse(to: dest, normalized: point, speed: speed, onOverlayEffect: onOverlayEffect)
            onOverlayEffect(.clickRipple(at: point, count: 1, isRightClick: false))
            await performMouseClicks(at: dest, button: .left, count: 1)

        case .doubleClick(let point, _):
            let dest = point.toDisplayPoint(in: bounds)
            await glideMouse(to: dest, normalized: point, speed: speed, onOverlayEffect: onOverlayEffect)
            onOverlayEffect(.clickRipple(at: point, count: 2, isRightClick: false))
            await performMouseClicks(at: dest, button: .left, count: 2)

        case .tripleClick(let point, _):
            let dest = point.toDisplayPoint(in: bounds)
            await glideMouse(to: dest, normalized: point, speed: speed, onOverlayEffect: onOverlayEffect)
            onOverlayEffect(.clickRipple(at: point, count: 3, isRightClick: false))
            await performMouseClicks(at: dest, button: .left, count: 3)

        case .middleClick(let point, _):
            let dest = point.toDisplayPoint(in: bounds)
            await glideMouse(to: dest, normalized: point, speed: speed, onOverlayEffect: onOverlayEffect)
            onOverlayEffect(.clickRipple(at: point, count: 1, isRightClick: false))
            await performMouseClicks(at: dest, button: .center, count: 1)

        case .rightClick(let point, _):
            let dest = point.toDisplayPoint(in: bounds)
            await glideMouse(to: dest, normalized: point, speed: speed, onOverlayEffect: onOverlayEffect)
            onOverlayEffect(.clickRipple(at: point, count: 1, isRightClick: true))
            await performMouseClicks(at: dest, button: .right, count: 1)

        case .mouseDown(let point, _):
            let dest = point.toDisplayPoint(in: bounds)
            await glideMouse(to: dest, normalized: point, speed: speed, onOverlayEffect: onOverlayEffect)
            postMouseEvent(type: .leftMouseDown, at: dest, button: .left, clickState: 1)

        case .mouseUp(let point, _):
            let dest = point.toDisplayPoint(in: bounds)
            await glideMouse(to: dest, normalized: point, speed: speed, onOverlayEffect: onOverlayEffect)
            postMouseEvent(type: .leftMouseUp, at: dest, button: .left, clickState: 1)

        case .move(let point, _):
            let dest = point.toDisplayPoint(in: bounds)
            await glideMouse(to: dest, normalized: point, speed: speed, onOverlayEffect: onOverlayEffect)

        case .type(let text, let pressEnter, _):
            let preview = text.count > 32 ? String(text.prefix(32)) + "…" : text
            onOverlayEffect(.keycapHUD(keys: pressEnter ? ["⏎"] : [], typedPreview: preview))
            await typeUnicodeText(text, speed: speed)
            if pressEnter {
                await pressSingleVirtualKey(CGKeyCode(kVK_Return), flags: currentHeldFlags())
            }

        case .dragAndDrop(let start, let end, _):
            let startPt = start.toDisplayPoint(in: bounds)
            let endPt = end.toDisplayPoint(in: bounds)
            await glideMouse(to: startPt, normalized: start, speed: speed, onOverlayEffect: onOverlayEffect)
            onOverlayEffect(.dragVector(from: start, to: end))
            await performDrag(from: startPt, to: endPt, speed: speed)
            onOverlayEffect(.cursorMove(to: end, duration: 0.05))

        case .wait(let seconds, _):
            let clamped = max(1, min(seconds, 30))
            try await Task.sleep(for: .seconds(clamped))

        case .pressKey(let key, _):
            onOverlayEffect(.keycapHUD(keys: [Self.displayGlyph(for: key)], typedPreview: nil))
            await executePressKey(key, speed: speed)

        case .keyDown(let key, _):
            onOverlayEffect(.keycapHUD(keys: [Self.displayGlyph(for: key)], typedPreview: nil))
            executeKeyTransition(key, keyDown: true)

        case .keyUp(let key, _):
            executeKeyTransition(key, keyDown: false)

        case .hotkey(let keys, _):
            onOverlayEffect(.keycapHUD(keys: keys.map(Self.displayGlyph), typedPreview: nil))
            await executeHotkey(keys)

        case .scroll(let point, let direction, let magnitudeInPixels, _):
            let dest = point.toDisplayPoint(in: bounds)
            await glideMouse(to: dest, normalized: point, speed: speed, onOverlayEffect: onOverlayEffect)
            onOverlayEffect(.scrollPulse(at: point, direction: direction))
            await performScroll(direction: direction, magnitudeInPixels: magnitudeInPixels, bounds: bounds, speed: speed)

        case .takeScreenshot,
             .overlayTextCard, .overlayArrow, .overlayCircleHighlight,
             .overlayChecklist, .overlayCheckItem, .overlaySketch,
             .overlayBadgeLabel, .overlayClear,
             .openCameraPreview, .closeCameraPreview,
             .annotateScreen, .clearAnnotations,
             .requestConfirmation, .yieldToUser:
            // Non-actuation primitives handled by Orchestrator / Overlay / Camera
            break
        }
    }

    // MARK: - Mouse Actuation

    private func tagAndPost(_ event: CGEvent) {
        event.setIntegerValueField(.eventSourceUserData, value: OpenSkyDiveConstants.syntheticEventMagic)
        event.post(tap: .cghidEventTap)
    }

    private func postMouseEvent(
        type: CGEventType,
        at point: CGPoint,
        button: CGMouseButton,
        clickState: Int64? = nil
    ) {
        guard let event = CGEvent(
            mouseEventSource: eventSource,
            mouseType: type,
            mouseCursorPosition: point,
            mouseButton: button
        ) else { return }
        if let clickState {
            event.setIntegerValueField(.mouseEventClickState, value: clickState)
        }
        let flags = currentHeldFlags()
        if !flags.isEmpty {
            event.flags = flags
        }
        tagAndPost(event)
    }

    private func glideMouse(
        to target: CGPoint,
        normalized: NormalizedPoint,
        speed: ActionSpeed,
        onOverlayEffect: @escaping @Sendable (OverlayEffectKind) -> Void
    ) async {
        let duration = speed.cursorGlideDuration
        onOverlayEffect(.cursorMove(to: normalized, duration: duration))

        guard duration > 0.005 else {
            postMouseEvent(type: .mouseMoved, at: target, button: .left)
            return
        }

        let start = CGEvent(source: nil)?.location ?? target
        let distance = hypot(target.x - start.x, target.y - start.y)
        guard distance > 2.0 else {
            postMouseEvent(type: .mouseMoved, at: target, button: .left)
            return
        }

        let steps = max(1, speed.glideSteps)
        let stepNs = UInt64((duration / Double(steps)) * 1_000_000_000)

        for i in 1...steps {
            if Task.isCancelled { return }
            let t = Double(i) / Double(steps)
            // Ease-out cubic for natural macOS cursor glide
            let eased = 1.0 - pow(1.0 - t, 3.0)
            let p = CGPoint(
                x: start.x + (target.x - start.x) * eased,
                y: start.y + (target.y - start.y) * eased
            )
            postMouseEvent(type: .mouseMoved, at: p, button: .left)
            if i < steps && stepNs > 0 {
                try? await Task.sleep(nanoseconds: stepNs)
            }
        }
    }

    private func performMouseClicks(at point: CGPoint, button: CGMouseButton, count: Int) async {
        let (downType, upType): (CGEventType, CGEventType) = switch button {
        case .left: (.leftMouseDown, .leftMouseUp)
        case .right: (.rightMouseDown, .rightMouseUp)
        default: (.otherMouseDown, .otherMouseUp)
        }

        try? await Task.sleep(for: .milliseconds(12))
        for clickState in 1...max(1, count) {
            if Task.isCancelled { return }
            postMouseEvent(type: downType, at: point, button: button, clickState: Int64(clickState))
            try? await Task.sleep(for: .milliseconds(22))
            postMouseEvent(type: upType, at: point, button: button, clickState: Int64(clickState))
            if clickState < count {
                try? await Task.sleep(for: .milliseconds(36))
            }
        }
    }

    private func performDrag(from start: CGPoint, to end: CGPoint, speed: ActionSpeed) async {
        try? await Task.sleep(for: .milliseconds(20))
        postMouseEvent(type: .leftMouseDown, at: start, button: .left, clickState: 1)
        try? await Task.sleep(for: .milliseconds(25))

        let steps = max(1, speed.dragSteps)
        let stepDelayMs = speed.dragStepDelayMs

        for i in 1...steps {
            if Task.isCancelled { break }
            let t = Double(i) / Double(steps)
            let p = CGPoint(
                x: start.x + (end.x - start.x) * t,
                y: start.y + (end.y - start.y) * t
            )
            postMouseEvent(type: .leftMouseDragged, at: p, button: .left)
            if stepDelayMs > 0 {
                try? await Task.sleep(for: .milliseconds(stepDelayMs))
            }
        }

        postMouseEvent(type: .leftMouseUp, at: end, button: .left, clickState: 1)
    }

    private func performScroll(
        direction: ScrollDirection,
        magnitudeInPixels: Int,
        bounds: CGRect,
        speed: ActionSpeed
    ) async {
        // Gemini 4 scroll magnitude_in_pixels is normalized 0..999 relative to screen axis
        let axisSize = (direction == .up || direction == .down) ? bounds.height : bounds.width
        let scaledPoints = max(24.0, (Double(magnitudeInPixels) / 1000.0) * axisSize)
        let totalPixels = Int32(min(scaledPoints.rounded(), 2400.0))

        // macOS CGEvent scrollWheelEvent2Source:
        // wheel1 > 0 scrolls viewport UP (content moves down); wheel1 < 0 scrolls viewport DOWN
        // wheel2 > 0 scrolls viewport LEFT; wheel2 < 0 scrolls viewport RIGHT
        let (dxTotal, dyTotal): (Int32, Int32) = switch direction {
        case .up: (0, totalPixels)
        case .down: (0, -totalPixels)
        case .left: (totalPixels, 0)
        case .right: (-totalPixels, 0)
        }

        let chunks = max(1, speed.scrollChunks)
        let stepX = dxTotal / chunks
        let stepY = dyTotal / chunks
        let remX = dxTotal - stepX * chunks
        let remY = dyTotal - stepY * chunks

        for i in 0..<chunks {
            if Task.isCancelled { return }
            let curX = stepX + (i == chunks - 1 ? remX : 0)
            let curY = stepY + (i == chunks - 1 ? remY : 0)
            if let event = CGEvent(
                scrollWheelEvent2Source: eventSource,
                units: .pixel,
                wheelCount: 2,
                wheel1: curY,
                wheel2: curX,
                wheel3: 0
            ) {
                tagAndPost(event)
            }
            if speed.scrollStepDelayMs > 0 {
                try? await Task.sleep(for: .milliseconds(speed.scrollStepDelayMs))
            }
        }
    }

    // MARK: - Keyboard Actuation

    private func currentHeldFlags() -> CGEventFlags {
        keyStateLock.withLock { $0.heldModifierFlags }
    }

    private func typeUnicodeText(_ text: String, speed: ActionSpeed) async {
        let chunkDelayMs = speed.typingChunkDelayMs
        let maxChunkUnits = speed == .deliberate ? 4 : 16

        var utf16Buffer: [UniChar] = []

        func flushBuffer() async {
            guard !utf16Buffer.isEmpty else { return }
            // macOS CGEvent.keyboardSetUnicodeString reliably caps at 20 UTF-16 code units per event;
            // chunk safely at <= 16 code units (or smaller chunks in Deliberate mode for readability).
            var index = 0
            while index < utf16Buffer.count {
                if Task.isCancelled { return }
                let end = min(index + maxChunkUnits, utf16Buffer.count)
                var slice = Array(utf16Buffer[index..<end])
                if let down = CGEvent(keyboardEventSource: eventSource, virtualKey: 0, keyDown: true),
                   let up = CGEvent(keyboardEventSource: eventSource, virtualKey: 0, keyDown: false) {
                    down.keyboardSetUnicodeString(stringLength: slice.count, unicodeString: &slice)
                    up.keyboardSetUnicodeString(stringLength: slice.count, unicodeString: &slice)
                    tagAndPost(down)
                    tagAndPost(up)
                }
                index = end
                if chunkDelayMs > 0 {
                    try? await Task.sleep(for: .milliseconds(chunkDelayMs))
                }
            }
            utf16Buffer.removeAll(keepingCapacity: true)
        }

        for ch in text {
            if Task.isCancelled { return }
            if ch == "\n" || ch == "\r" {
                await flushBuffer()
                await pressSingleVirtualKey(CGKeyCode(kVK_Return), flags: [])
            } else if ch == "\t" {
                await flushBuffer()
                await pressSingleVirtualKey(CGKeyCode(kVK_Tab), flags: [])
            } else {
                utf16Buffer.append(contentsOf: ch.utf16)
            }
        }
        await flushBuffer()
    }

    private func executePressKey(_ key: String, speed: ActionSpeed) async {
        if let keyCode = Self.keyCode(for: key) {
            await pressSingleVirtualKey(keyCode, flags: currentHeldFlags())
        } else if key.count == 1 {
            await typeUnicodeText(key, speed: speed)
        }
    }

    private func executeKeyTransition(_ key: String, keyDown: Bool) {
        let lower = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let (modFlag, modCode) = Self.modifierInfo(for: lower) {
            let flags = keyStateLock.withLock { state -> CGEventFlags in
                if keyDown {
                    state.heldModifierFlags.insert(modFlag)
                } else {
                    state.heldModifierFlags.remove(modFlag)
                }
                return state.heldModifierFlags
            }
            if let event = CGEvent(keyboardEventSource: eventSource, virtualKey: modCode, keyDown: keyDown) {
                event.flags = flags
                tagAndPost(event)
            }
            return
        }

        guard let code = Self.keyCode(for: lower) else { return }
        if let event = CGEvent(keyboardEventSource: eventSource, virtualKey: code, keyDown: keyDown) {
            event.flags = currentHeldFlags()
            tagAndPost(event)
        }
    }

    private func executeHotkey(_ keys: [String]) async {
        var flags: CGEventFlags = currentHeldFlags()
        var modifierCodes: [(CGEventFlags, CGKeyCode)] = []
        var primaryCode: CGKeyCode?

        for raw in keys {
            let token = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if let mod = Self.modifierInfo(for: token) {
                flags.insert(mod.0)
                modifierCodes.append(mod)
            } else if let code = Self.keyCode(for: token) {
                primaryCode = code
            }
        }

        // Post modifier keyDowns -> primary keyDown/Up -> modifier keyUps
        // so Electron/Chrome/native apps observe both flags and key transitions.
        var activeFlags = currentHeldFlags()
        for (modFlag, modCode) in modifierCodes {
            activeFlags.insert(modFlag)
            if let modDown = CGEvent(keyboardEventSource: eventSource, virtualKey: modCode, keyDown: true) {
                modDown.flags = activeFlags
                tagAndPost(modDown)
            }
        }

        if let primaryCode {
            await pressSingleVirtualKey(primaryCode, flags: flags)
        }

        for (modFlag, modCode) in modifierCodes.reversed() {
            activeFlags.remove(modFlag)
            if let modUp = CGEvent(keyboardEventSource: eventSource, virtualKey: modCode, keyDown: false) {
                modUp.flags = activeFlags
                tagAndPost(modUp)
            }
        }
    }

    private func pressSingleVirtualKey(_ keyCode: CGKeyCode, flags: CGEventFlags) async {
        if let down = CGEvent(keyboardEventSource: eventSource, virtualKey: keyCode, keyDown: true) {
            down.flags = flags
            tagAndPost(down)
        }
        try? await Task.sleep(for: .milliseconds(18))
        if let up = CGEvent(keyboardEventSource: eventSource, virtualKey: keyCode, keyDown: false) {
            up.flags = flags
            tagAndPost(up)
        }
    }

    // MARK: - Keycode & Glyph Tables

    public static func modifierInfo(for token: String) -> (CGEventFlags, CGKeyCode)? {
        switch token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "command", "cmd", "meta", "super", "win", "⌘":
            return (.maskCommand, CGKeyCode(kVK_Command))
        case "control", "ctrl", "ctl", "⌃":
            return (.maskControl, CGKeyCode(kVK_Control))
        case "option", "opt", "alt", "⌥":
            return (.maskAlternate, CGKeyCode(kVK_Option))
        case "shift", "⇧":
            return (.maskShift, CGKeyCode(kVK_Shift))
        case "fn", "function":
            return (.maskSecondaryFn, CGKeyCode(kVK_Function))
        default:
            return nil
        }
    }

    public static func keyCode(for token: String) -> CGKeyCode? {
        let normalized = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let mod = modifierInfo(for: normalized) {
            return mod.1
        }
        return keyCodeTable[normalized]
    }

    public static func displayGlyph(for token: String) -> String {
        switch token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "command", "cmd", "meta", "super", "⌘": return "⌘"
        case "control", "ctrl", "ctl", "⌃": return "⌃"
        case "option", "opt", "alt", "⌥": return "⌥"
        case "shift", "⇧": return "⇧"
        case "return", "enter", "kp_enter": return "⏎"
        case "escape", "esc": return "Esc"
        case "tab": return "⇥"
        case "space", " ": return "Space"
        case "backspace", "delete": return "⌫"
        case "forwarddelete": return "⌦"
        case "left", "arrowleft": return "←"
        case "right", "arrowright": return "→"
        case "up", "arrowup": return "↑"
        case "down", "arrowdown": return "↓"
        default: return token.uppercased()
        }
    }

    public static let keyCodeTable: [String: CGKeyCode] = [
        // Special keys
        "return": CGKeyCode(kVK_Return),
        "enter": CGKeyCode(kVK_Return),
        "kp_enter": CGKeyCode(kVK_ANSI_KeypadEnter),
        "tab": CGKeyCode(kVK_Tab),
        "space": CGKeyCode(kVK_Space),
        " ": CGKeyCode(kVK_Space),
        "backspace": CGKeyCode(kVK_Delete),
        "delete": CGKeyCode(kVK_Delete),
        "forwarddelete": CGKeyCode(kVK_ForwardDelete),
        "forward_delete": CGKeyCode(kVK_ForwardDelete),
        "escape": CGKeyCode(kVK_Escape),
        "esc": CGKeyCode(kVK_Escape),
        "capslock": CGKeyCode(kVK_CapsLock),
        "caps_lock": CGKeyCode(kVK_CapsLock),
        // Navigation
        "left": CGKeyCode(kVK_LeftArrow),
        "arrowleft": CGKeyCode(kVK_LeftArrow),
        "arrow_left": CGKeyCode(kVK_LeftArrow),
        "right": CGKeyCode(kVK_RightArrow),
        "arrowright": CGKeyCode(kVK_RightArrow),
        "arrow_right": CGKeyCode(kVK_RightArrow),
        "up": CGKeyCode(kVK_UpArrow),
        "arrowup": CGKeyCode(kVK_UpArrow),
        "arrow_up": CGKeyCode(kVK_UpArrow),
        "down": CGKeyCode(kVK_DownArrow),
        "arrowdown": CGKeyCode(kVK_DownArrow),
        "arrow_down": CGKeyCode(kVK_DownArrow),
        "home": CGKeyCode(kVK_Home),
        "end": CGKeyCode(kVK_End),
        "pageup": CGKeyCode(kVK_PageUp),
        "page_up": CGKeyCode(kVK_PageUp),
        "pagedown": CGKeyCode(kVK_PageDown),
        "page_down": CGKeyCode(kVK_PageDown),
        // Function keys
        "f1": CGKeyCode(kVK_F1), "f2": CGKeyCode(kVK_F2), "f3": CGKeyCode(kVK_F3),
        "f4": CGKeyCode(kVK_F4), "f5": CGKeyCode(kVK_F5), "f6": CGKeyCode(kVK_F6),
        "f7": CGKeyCode(kVK_F7), "f8": CGKeyCode(kVK_F8), "f9": CGKeyCode(kVK_F9),
        "f10": CGKeyCode(kVK_F10), "f11": CGKeyCode(kVK_F11), "f12": CGKeyCode(kVK_F12),
        "f13": CGKeyCode(kVK_F13), "f14": CGKeyCode(kVK_F14), "f15": CGKeyCode(kVK_F15),
        "f16": CGKeyCode(kVK_F16), "f17": CGKeyCode(kVK_F17), "f18": CGKeyCode(kVK_F18),
        "f19": CGKeyCode(kVK_F19), "f20": CGKeyCode(kVK_F20),
        // Letters
        "a": CGKeyCode(kVK_ANSI_A), "b": CGKeyCode(kVK_ANSI_B), "c": CGKeyCode(kVK_ANSI_C),
        "d": CGKeyCode(kVK_ANSI_D), "e": CGKeyCode(kVK_ANSI_E), "f": CGKeyCode(kVK_ANSI_F),
        "g": CGKeyCode(kVK_ANSI_G), "h": CGKeyCode(kVK_ANSI_H), "i": CGKeyCode(kVK_ANSI_I),
        "j": CGKeyCode(kVK_ANSI_J), "k": CGKeyCode(kVK_ANSI_K), "l": CGKeyCode(kVK_ANSI_L),
        "m": CGKeyCode(kVK_ANSI_M), "n": CGKeyCode(kVK_ANSI_N), "o": CGKeyCode(kVK_ANSI_O),
        "p": CGKeyCode(kVK_ANSI_P), "q": CGKeyCode(kVK_ANSI_Q), "r": CGKeyCode(kVK_ANSI_R),
        "s": CGKeyCode(kVK_ANSI_S), "t": CGKeyCode(kVK_ANSI_T), "u": CGKeyCode(kVK_ANSI_U),
        "v": CGKeyCode(kVK_ANSI_V), "w": CGKeyCode(kVK_ANSI_W), "x": CGKeyCode(kVK_ANSI_X),
        "y": CGKeyCode(kVK_ANSI_Y), "z": CGKeyCode(kVK_ANSI_Z),
        // Digits
        "0": CGKeyCode(kVK_ANSI_0), "1": CGKeyCode(kVK_ANSI_1), "2": CGKeyCode(kVK_ANSI_2),
        "3": CGKeyCode(kVK_ANSI_3), "4": CGKeyCode(kVK_ANSI_4), "5": CGKeyCode(kVK_ANSI_5),
        "6": CGKeyCode(kVK_ANSI_6), "7": CGKeyCode(kVK_ANSI_7), "8": CGKeyCode(kVK_ANSI_8),
        "9": CGKeyCode(kVK_ANSI_9),
        // Punctuation
        "-": CGKeyCode(kVK_ANSI_Minus), "minus": CGKeyCode(kVK_ANSI_Minus),
        "=": CGKeyCode(kVK_ANSI_Equal), "equal": CGKeyCode(kVK_ANSI_Equal),
        "plus": CGKeyCode(kVK_ANSI_Equal),
        "[": CGKeyCode(kVK_ANSI_LeftBracket), "]": CGKeyCode(kVK_ANSI_RightBracket),
        "\\": CGKeyCode(kVK_ANSI_Backslash), ";": CGKeyCode(kVK_ANSI_Semicolon),
        "'": CGKeyCode(kVK_ANSI_Quote), ",": CGKeyCode(kVK_ANSI_Comma),
        ".": CGKeyCode(kVK_ANSI_Period), "/": CGKeyCode(kVK_ANSI_Slash),
        "`": CGKeyCode(kVK_ANSI_Grave)
    ]
}
