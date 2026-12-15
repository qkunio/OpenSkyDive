import CoreGraphics
import Foundation
import Testing
@testable import OpenSkyDiveCore

@Suite("Coordinates, Primitives & Keycodes")
struct CoordinateAndPrimitivesTests {

    // MARK: - Coordinate Normalization & Denormalization

    @Test("Denormalizes 0..999 onto primary Retina logical bounds without 2x scaling")
    func denormalizePrimaryRetinaBounds() {
        // Logical bounds for 2880x1800 Retina MacBook display are 1440x900
        let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)

        let origin = NormalizedPoint(x: 0, y: 0).toDisplayPoint(in: bounds)
        #expect(origin.x == 0)
        #expect(origin.y == 0)

        let center = NormalizedPoint(x: 500, y: 500).toDisplayPoint(in: bounds)
        #expect(abs(center.x - 720.0) < 0.001)
        #expect(abs(center.y - 450.0) < 0.001)

        let saveButton = NormalizedPoint(x: 750, y: 750).toDisplayPoint(in: bounds)
        #expect(abs(saveButton.x - 1080.0) < 0.001)
        #expect(abs(saveButton.y - 675.0) < 0.001)

        let bottomRight = NormalizedPoint(x: 999, y: 999).toDisplayPoint(in: bounds)
        #expect(abs(bottomRight.x - 1438.56) < 0.01)
        #expect(abs(bottomRight.y - 899.1) < 0.01)
    }

    @Test("Denormalizes and round-trips on offset secondary display bounds")
    func offsetSecondaryDisplayRoundTrip() {
        let secondaryBounds = CGRect(x: 1440, y: -180, width: 2560, height: 1440)
        let norm = NormalizedPoint(x: 250, y: 600)
        let logical = norm.toDisplayPoint(in: secondaryBounds)

        #expect(abs(logical.x - (1440 + 640)) < 0.001)
        #expect(abs(logical.y - (-180 + 864)) < 0.001)

        let back = NormalizedPoint.fromDisplayPoint(logical, in: secondaryBounds)
        #expect(back == norm)
    }

    @Test("Clamps out-of-range coordinates safely to 0..999")
    func clampsCoordinates() {
        let low = NormalizedPoint(x: -42, y: -1)
        #expect(low.x == 0 && low.y == 0)

        let high = NormalizedPoint(x: 1000, y: 9999)
        #expect(high.x == 999 && high.y == 999)

        let bounds = CGRect(x: 0, y: 0, width: 1280, height: 800)
        let clampedFromOutside = NormalizedPoint.fromDisplayPoint(CGPoint(x: 5000, y: -200), in: bounds)
        #expect(clampedFromOutside == NormalizedPoint(x: 999, y: 0))

        let zeroBounds = NormalizedPoint.fromDisplayPoint(CGPoint(x: 100, y: 100), in: .zero)
        #expect(zeroBounds == NormalizedPoint(x: 0, y: 0))
    }

    @Test("Converts Quartz top-left coordinates to Cocoa bottom-left coordinates")
    func quartzToCocoaConversion() {
        let primaryHeight: CGFloat = 900
        let topLeft = NormalizedPoint.quartzToCocoa(CGPoint(x: 120, y: 0), primaryDisplayHeight: primaryHeight)
        #expect(topLeft == CGPoint(x: 120, y: 900))

        let mid = NormalizedPoint.quartzToCocoa(CGPoint(x: 720, y: 300), primaryDisplayHeight: primaryHeight)
        #expect(mid == CGPoint(x: 720, y: 600))
    }

    // MARK: - Canonical Gemini 4 Desktop CU Primitives + Overlay/HITL Catalog

    @Test("Catalog defines all 16 live + 1 screenshot Gemini 4 Desktop CU primitives with NON_BLOCKING and required intent")
    func catalogDeclarationsCompleteAndValid() throws {
        let liveDecls = GeminiToolCatalog.desktopComputerUseDeclarations(includeTakeScreenshot: false)
        let fullDecls = GeminiToolCatalog.desktopComputerUseDeclarations(includeTakeScreenshot: true)
        let guideDecls = GeminiToolCatalog.guideAnnotationDeclarations()
        let hitlDecls = GeminiToolCatalog.hitlSafetyDeclarations()

        let expectedLiveNames: Set<String> = [
            "click", "double_click", "triple_click", "middle_click", "right_click",
            "mouse_down", "mouse_up", "move", "type", "drag_and_drop", "wait",
            "press_key", "key_down", "key_up", "hotkey", "scroll"
        ]

        #expect(liveDecls.count == 16)
        #expect(Set(liveDecls.map(\.name)) == expectedLiveNames)
        #expect(!liveDecls.contains(where: { $0.name == "take_screenshot" }))

        #expect(fullDecls.count == 17)
        #expect(fullDecls.contains(where: { $0.name == "take_screenshot" }))

        #expect(Set(guideDecls.map(\.name)) == ["annotate_screen", "clear_annotations"])
        #expect(Set(hitlDecls.map(\.name)) == ["request_confirmation", "yield_to_user"])

        // Every live desktop CU & guide declaration must be NON_BLOCKING and require `intent`
        for decl in fullDecls + guideDecls {
            #expect(decl.behavior == .nonBlocking, "Expected NON_BLOCKING on \(decl.name)")
            let required = decl.parameters.required ?? []
            #expect(required.contains("intent"), "Expected required intent on \(decl.name)")
            #expect(decl.parameters.properties?["intent"]?.type == "STRING")
        }

        // HITL tools must also be NON_BLOCKING
        for decl in hitlDecls {
            #expect(decl.behavior == .nonBlocking, "Expected NON_BLOCKING on \(decl.name)")
        }

        // JSON Codable round-trip of entire Act tool catalog
        let actTools = GeminiToolCatalog.tools(for: .act, tier: .fast)
        let encoded = try JSONEncoder().encode(actTools)
        let decoded = try JSONDecoder().decode([GeminiTool].self, from: encoded)
        #expect(decoded == actTools)

        let rawJSON = try #require(String(data: encoded, encoding: .utf8))
        #expect(rawJSON.contains("\"NON_BLOCKING\""))
        #expect(!rawJSON.contains("\"take_screenshot\""))
    }

    @Test("Parses all 17 official Gemini 4 Desktop CU + 4 OpenSkyDive overlay/HITL tool calls")
    func parseAllTwentyOnePrimitives() throws {
        let cases: [(String, [String: JSONValue], ComputerUseAction)] = [
            ("click", ["x": .int(750), "y": .int(750), "intent": .string("Click Save")],
             .click(point: NormalizedPoint(x: 750, y: 750), intent: "Click Save")),
            ("double_click", ["x": .int(100), "y": .int(200), "intent": .string("Open folder")],
             .doubleClick(point: NormalizedPoint(x: 100, y: 200), intent: "Open folder")),
            ("triple_click", ["x": .int(300), "y": .int(400), "intent": .string("Select line")],
             .tripleClick(point: NormalizedPoint(x: 300, y: 400), intent: "Select line")),
            ("middle_click", ["x": .int(50), "y": .int(60), "intent": .string("Open in tab")],
             .middleClick(point: NormalizedPoint(x: 50, y: 60), intent: "Open in tab")),
            ("right_click", ["x": .int(400), "y": .int(500), "intent": .string("Context menu")],
             .rightClick(point: NormalizedPoint(x: 400, y: 500), intent: "Context menu")),
            ("mouse_down", ["x": .int(20), "y": .int(30), "intent": .string("Hold button")],
             .mouseDown(point: NormalizedPoint(x: 20, y: 30), intent: "Hold button")),
            ("mouse_up", ["x": .int(20), "y": .int(30), "intent": .string("Release button")],
             .mouseUp(point: NormalizedPoint(x: 20, y: 30), intent: "Release button")),
            ("move", ["x": .int(600), "y": .int(150), "intent": .string("Hover menu")],
             .move(point: NormalizedPoint(x: 600, y: 150), intent: "Hover menu")),
            ("type", ["text": .string("Hello macOS"), "press_enter": .bool(true), "intent": .string("Search")],
             .type(text: "Hello macOS", pressEnter: true, intent: "Search")),
            ("drag_and_drop", ["start_x": .int(100), "start_y": .int(100), "end_x": .int(500), "end_y": .int(600), "intent": .string("Drag file")],
             .dragAndDrop(start: NormalizedPoint(x: 100, y: 100), end: NormalizedPoint(x: 500, y: 600), intent: "Drag file")),
            ("wait", ["seconds": .int(3), "intent": .string("Wait for load")],
             .wait(seconds: 3, intent: "Wait for load")),
            ("press_key", ["key": .string("Return"), "intent": .string("Confirm")],
             .pressKey(key: "Return", intent: "Confirm")),
            ("key_down", ["key": .string("Shift"), "intent": .string("Hold shift")],
             .keyDown(key: "Shift", intent: "Hold shift")),
            ("key_up", ["key": .string("Shift"), "intent": .string("Release shift")],
             .keyUp(key: "Shift", intent: "Release shift")),
            ("hotkey", ["keys": .array([.string("Command"), .string("c")]), "intent": .string("Copy")],
             .hotkey(keys: ["Command", "c"], intent: "Copy")),
            ("take_screenshot", ["intent": .string("Refresh view")],
             .takeScreenshot(intent: "Refresh view")),
            ("scroll", ["x": .int(500), "y": .int(500), "direction": .string("down"), "magnitude_in_pixels": .int(420), "intent": .string("Scroll list")],
             .scroll(point: NormalizedPoint(x: 500, y: 500), direction: .down, magnitudeInPixels: 420, intent: "Scroll list")),
            ("annotate_screen", [
                "shape": .string("arrow"),
                "x": .int(400), "y": .int(400),
                "end_x": .int(500), "end_y": .int(500),
                "radius": .int(52),
                "label": .string("Click here"),
                "intent": .string("Guide user")
            ], .annotateScreen(
                shape: .arrow,
                point: NormalizedPoint(x: 400, y: 400),
                endPoint: NormalizedPoint(x: 500, y: 500),
                radius: 52,
                label: "Click here",
                intent: "Guide user"
            )),
            ("clear_annotations", ["intent": .string("Clear screen")],
             .clearAnnotations(intent: "Clear screen")),
            ("request_confirmation", [
                "action_summary": .string("Send email"),
                "reason": .string("External communication"),
                "x": .int(720), "y": .int(810)
            ], .requestConfirmation(
                actionSummary: "Send email",
                reason: "External communication",
                point: NormalizedPoint(x: 720, y: 810)
            )),
            ("yield_to_user", ["reason": .string("Enter 2FA code")],
             .yieldToUser(reason: "Enter 2FA code"))
        ]

        for (name, args, expected) in cases {
            let parsed = try ComputerUseAction.parse(name: name, args: args)
            #expect(parsed == expected, "Mismatch parsing \(name)")
            #expect(parsed.canonicalName == name)
        }
    }

    @Test("Rejects malformed tool calls with typed ComputerUseParseError")
    func parseErrorHandling() {
        #expect(throws: ComputerUseParseError.unknownTool("click_at")) {
            try ComputerUseAction.parse(name: "click_at", args: ["x": .int(10), "y": .int(10)])
        }
        #expect(throws: ComputerUseParseError.missingArgument(tool: "click", argument: "y")) {
            try ComputerUseAction.parse(name: "click", args: ["x": .int(10)])
        }
        #expect(throws: ComputerUseParseError.invalidArgument(tool: "hotkey", argument: "keys")) {
            try ComputerUseAction.parse(name: "hotkey", args: ["keys": .array([])])
        }
        #expect(throws: ComputerUseParseError.invalidArgument(tool: "scroll", argument: "direction")) {
            try ComputerUseAction.parse(name: "scroll", args: ["x": .int(10), "y": .int(10), "direction": .string("diagonal")])
        }
    }

    @Test("Maps macOS modifiers, keycodes, and keycap glyphs cleanly")
    func keycodeAndGlyphMapping() {
        #expect(ComputerUseExecutor.modifierInfo(for: "Command")?.0 == .maskCommand)
        #expect(ComputerUseExecutor.modifierInfo(for: "ctrl")?.0 == .maskControl)
        #expect(ComputerUseExecutor.modifierInfo(for: "Option")?.0 == .maskAlternate)
        #expect(ComputerUseExecutor.modifierInfo(for: "Shift")?.0 == .maskShift)

        #expect(ComputerUseExecutor.keyCode(for: "Return") != nil)
        #expect(ComputerUseExecutor.keyCode(for: "Escape") != nil)
        #expect(ComputerUseExecutor.keyCode(for: "Space") != nil)
        #expect(ComputerUseExecutor.keyCode(for: "c") != nil)
        #expect(ComputerUseExecutor.keyCode(for: "f12") != nil)

        #expect(ComputerUseExecutor.displayGlyph(for: "Command") == "⌘")
        #expect(ComputerUseExecutor.displayGlyph(for: "Return") == "⏎")
        #expect(ComputerUseExecutor.displayGlyph(for: "Backspace") == "⌫")
        #expect(ComputerUseExecutor.displayGlyph(for: "k") == "K")
    }
}
