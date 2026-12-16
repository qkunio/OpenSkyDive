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

    // MARK: - Canonical Gemini 4 Desktop CU + Native macOS + Skydive Overlay/Camera/HITL Catalog

    @Test("Catalog defines 16 Desktop CU + 6 Native macOS + 8 Skydive Overlays + 2 Camera + 2 HITL = 34 NON_BLOCKING declarations")
    func catalogDeclarationsCompleteAndValid() throws {
        let liveDecls = GeminiToolCatalog.desktopComputerUseDeclarations(includeTakeScreenshot: false)
        let fullDecls = GeminiToolCatalog.desktopComputerUseDeclarations(includeTakeScreenshot: true)
        let nativeMacDecls = GeminiToolCatalog.nativeMacDeclarations()
        let overlayDecls = GeminiToolCatalog.skydiveOverlayDeclarations()
        let cameraDecls = GeminiToolCatalog.cameraDeclarations()
        let legacyGuideDecls = GeminiToolCatalog.guideAnnotationDeclarations()
        let hitlDecls = GeminiToolCatalog.hitlSafetyDeclarations()

        let expectedLiveNames: Set<String> = [
            "click", "double_click", "triple_click", "middle_click", "right_click",
            "mouse_down", "mouse_up", "move", "type", "drag_and_drop", "wait",
            "press_key", "key_down", "key_up", "hotkey", "scroll"
        ]
        let expectedNativeMacNames: Set<String> = [
            "open_application",
            "get_active_window_context",
            "clipboard_get",
            "clipboard_set",
            "run_applescript",
            "run_shortcut"
        ]
        let expectedOverlayNames: Set<String> = [
            "overlay_text_card",
            "overlay_arrow",
            "overlay_circle_highlight",
            "overlay_checklist",
            "overlay_check_item",
            "overlay_sketch",
            "overlay_badge_label",
            "overlay_clear"
        ]
        let expectedCameraNames: Set<String> = [
            "open_camera_preview",
            "close_camera_preview"
        ]
        let expectedHITLNames: Set<String> = [
            "request_confirmation",
            "yield_to_user"
        ]

        #expect(liveDecls.count == 16)
        #expect(Set(liveDecls.map(\.name)) == expectedLiveNames)
        #expect(!liveDecls.contains(where: { $0.name == "take_screenshot" }))

        #expect(fullDecls.count == 17)
        #expect(fullDecls.contains(where: { $0.name == "take_screenshot" }))

        #expect(nativeMacDecls.count == 6)
        #expect(Set(nativeMacDecls.map(\.name)) == expectedNativeMacNames)

        #expect(overlayDecls.count == 8)
        #expect(Set(overlayDecls.map(\.name)) == expectedOverlayNames)

        #expect(cameraDecls.count == 2)
        #expect(Set(cameraDecls.map(\.name)) == expectedCameraNames)

        #expect(Set(legacyGuideDecls.map(\.name)) == ["annotate_screen", "clear_annotations"])
        #expect(Set(hitlDecls.map(\.name)) == expectedHITLNames)

        // Every desktop CU, native macOS, overlay, camera, and legacy guide declaration must be NON_BLOCKING and require `intent`
        for decl in fullDecls + nativeMacDecls + overlayDecls + cameraDecls + legacyGuideDecls {
            #expect(decl.behavior == .nonBlocking, "Expected NON_BLOCKING on \(decl.name)")
            let required = decl.parameters.required ?? []
            #expect(required.contains("intent"), "Expected required intent on \(decl.name)")
            #expect(decl.parameters.properties?["intent"]?.type == "STRING")
        }

        // HITL tools must also be NON_BLOCKING
        for decl in hitlDecls {
            #expect(decl.behavior == .nonBlocking, "Expected NON_BLOCKING on \(decl.name)")
        }

        // Unified Act catalog contains 16 + 6 + 8 + 2 + 2 = 34 declarations and omits take_screenshot
        let actTools = GeminiToolCatalog.tools(for: .act, tier: .fastest)
        #expect(actTools.count == 1)
        let unifiedDecls = try #require(actTools.first?.functionDeclarations)
        #expect(unifiedDecls.count == 34)
        #expect(Set(unifiedDecls.map(\.name)) == expectedLiveNames
            .union(expectedNativeMacNames)
            .union(expectedOverlayNames)
            .union(expectedCameraNames)
            .union(expectedHITLNames))

        // JSON Codable round-trip of entire Act tool catalog
        let encoded = try JSONEncoder().encode(actTools)
        let decoded = try JSONDecoder().decode([GeminiTool].self, from: encoded)
        #expect(decoded == actTools)

        let rawJSON = try #require(String(data: encoded, encoding: .utf8))
        #expect(rawJSON.contains("\"NON_BLOCKING\""))
        #expect(rawJSON.contains("\"open_application\""))
        #expect(rawJSON.contains("\"run_shortcut\""))
        #expect(rawJSON.contains("\"overlay_text_card\""))
        #expect(rawJSON.contains("\"overlay_checklist\""))
        #expect(rawJSON.contains("\"open_camera_preview\""))
        #expect(!rawJSON.contains("\"take_screenshot\""))
    }

    @Test("Parses all 17 Desktop CU + 6 Native macOS + 8 Skydive Overlay + 2 Camera + 2 HITL + 2 Legacy primitives (37 total)")
    func parseAllThirtySevenPrimitives() throws {
        let cases: [(String, [String: JSONValue], ComputerUseAction)] = [
            // 17 Official Gemini 4 ENVIRONMENT_DESKTOP primitives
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

            // 8 Rich Skydive Spatial Overlay primitives
            ("overlay_text_card", [
                "id": .string("guide_1"),
                "text": .string("1. Quick Selection (W) is highlighted."),
                "x": .int(340), "y": .int(310),
                "width": .int(290),
                "bg_color": .string("#34C759"),
                "text_color": .string("#111318"),
                "font_size": .int(18),
                "streaming": .bool(true),
                "intent": .string("Show Photoshop guide")
            ], .overlayTextCard(
                id: "guide_1",
                text: "1. Quick Selection (W) is highlighted.",
                point: NormalizedPoint(x: 340, y: 310),
                width: 290,
                bgColor: "#34C759",
                textColor: "#111318",
                fontSize: 18,
                streaming: true,
                intent: "Show Photoshop guide"
            )),
            ("overlay_arrow", [
                "id": .string("arrow_1"),
                "from_x": .int(335), "from_y": .int(345),
                "to_x": .int(228), "to_y": .int(404),
                "color": .string("green"),
                "curved": .bool(false),
                "intent": .string("Point to toolbar")
            ], .overlayArrow(
                id: "arrow_1",
                from: NormalizedPoint(x: 335, y: 345),
                to: NormalizedPoint(x: 228, y: 404),
                color: "green",
                curved: false,
                intent: "Point to toolbar"
            )),
            ("overlay_circle_highlight", [
                "id": .string("hl_1"),
                "x": .int(210), "y": .int(410),
                "radius": .int(42),
                "width": .int(120),
                "height": .int(60),
                "color": .string("#2FA4FF"),
                "style": .string("spotlight"),
                "intent": .string("Highlight tool")
            ], .overlayCircleHighlight(
                id: "hl_1",
                point: NormalizedPoint(x: 210, y: 410),
                radius: 42,
                width: 120,
                height: 60,
                color: "#2FA4FF",
                style: .spotlight,
                intent: "Highlight tool"
            )),
            ("overlay_checklist", [
                "id": .string("clock_steps"),
                "title": .string("Swiss Railway Clock"),
                "items": .array([.string("Draw face"), .string("Add markers"), .string("Add red hand")]),
                "x": .int(460), "y": .int(375),
                "intent": .string("Show build checklist")
            ], .overlayChecklist(
                id: "clock_steps",
                title: "Swiss Railway Clock",
                items: ["Draw face", "Add markers", "Add red hand"],
                point: NormalizedPoint(x: 460, y: 375),
                intent: "Show build checklist"
            )),
            ("overlay_check_item", [
                "id": .string("clock_steps"),
                "index": .int(1),
                "checked": .bool(true),
                "intent": .string("Check off step two")
            ], .overlayCheckItem(
                id: "clock_steps",
                index: 1,
                checked: true,
                intent: "Check off step two"
            )),
            ("overlay_sketch", [
                "id": .string("clock_sketch"),
                "paths": .array([
                    .array([.array([.int(300), .int(400)]), .array([.int(350), .int(450)])]),
                    .array([.object(["x": .int(320), "y": .int(460)]), .object(["x": .int(370), "y": .int(460)])])
                ]),
                "label": .string("Clock Sketch"),
                "x": .int(320), "y": .int(460),
                "color": .string("white"),
                "intent": .string("Sketch clock layout")
            ], .overlaySketch(
                id: "clock_sketch",
                paths: [
                    [NormalizedPoint(x: 300, y: 400), NormalizedPoint(x: 350, y: 450)],
                    [NormalizedPoint(x: 320, y: 460), NormalizedPoint(x: 370, y: 460)]
                ],
                label: "Clock Sketch",
                point: NormalizedPoint(x: 320, y: 460),
                color: "white",
                intent: "Sketch clock layout"
            )),
            ("overlay_badge_label", [
                "id": .string("score_badge"),
                "text": .string("Score: 2048"),
                "x": .int(820), "y": .int(120),
                "color": .string("#1A1B1E"),
                "intent": .string("Update score badge")
            ], .overlayBadgeLabel(
                id: "score_badge",
                text: "Score: 2048",
                point: NormalizedPoint(x: 820, y: 120),
                color: "#1A1B1E",
                intent: "Update score badge"
            )),
            ("overlay_clear", [
                "id": .string("guide_1"),
                "intent": .string("Remove guide card")
            ], .overlayClear(id: "guide_1", intent: "Remove guide card")),

            // 2 Camera Preview primitives
            ("open_camera_preview", ["intent": .string("Read handwritten note")],
             .openCameraPreview(intent: "Read handwritten note")),
            ("close_camera_preview", ["intent": .string("Close camera")],
             .closeCameraPreview(intent: "Close camera")),

            // 2 Legacy spatial annotation compatibility primitives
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

            // 6 Native macOS Fast-Path primitives
            ("open_application", ["name": .string("Safari"), "intent": .string("Open Safari")],
             .openApplication(name: "Safari", intent: "Open Safari")),
            ("get_active_window_context", ["intent": .string("Inspect active window")],
             .getActiveWindowContext(intent: "Inspect active window")),
            ("clipboard_get", ["intent": .string("Read clipboard")],
             .clipboardGet(intent: "Read clipboard")),
            ("clipboard_set", ["text": .string("Hello clipboard"), "intent": .string("Copy summary")],
             .clipboardSet(text: "Hello clipboard", intent: "Copy summary")),
            ("run_applescript", ["script": .string("tell application \"Finder\" to get name of startup disk"), "intent": .string("Query Finder")],
             .runAppleScript(script: "tell application \"Finder\" to get name of startup disk", intent: "Query Finder")),
            ("run_shortcut", ["name": .string("Daily Briefing"), "input": .string("today"), "intent": .string("Run shortcut")],
             .runShortcut(name: "Daily Briefing", input: "today", intent: "Run shortcut")),

            // 2 HITL Safety & Yield primitives
            ("request_confirmation", [
                "action_summary": .string("send email"),
                "reason": .string("External communication"),
                "x": .int(720), "y": .int(810)
            ], .requestConfirmation(
                actionSummary: "send email",
                reason: "External communication",
                point: NormalizedPoint(x: 720, y: 810)
            )),
            ("yield_to_user", ["reason": .string("Enter 2FA code")],
             .yieldToUser(reason: "Enter 2FA code"))
        ]

        #expect(cases.count == 37)
        for (name, args, expected) in cases {
            let parsed = try ComputerUseAction.parse(name: name, args: args)
            #expect(parsed == expected, "Mismatch parsing \(name)")
            #expect(parsed.canonicalName == name)
        }
    }

    @Test("Supports partial style-only overlay_text_card update without re-sending text/coordinates")
    func partialOverlayTextCardUpdate() throws {
        let parsed = try ComputerUseAction.parse(
            name: "overlay_text_card",
            args: [
                "id": .string("guide_1"),
                "bg_color": .string("green"),
                "font_size": .int(24),
                "intent": .string("Recolor card green")
            ]
        )
        #expect(parsed == .overlayTextCard(
            id: "guide_1",
            text: nil,
            point: nil,
            width: nil,
            bgColor: "green",
            textColor: nil,
            fontSize: 24,
            streaming: nil,
            intent: "Recolor card green"
        ))
    }

    @Test("Rejects malformed desktop & overlay tool calls with typed ComputerUseParseError")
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
        #expect(throws: ComputerUseParseError.missingArgument(tool: "overlay_text_card", argument: "id")) {
            try ComputerUseAction.parse(name: "overlay_text_card", args: ["text": .string("Hi")])
        }
        #expect(throws: ComputerUseParseError.missingArgument(tool: "overlay_text_card", argument: "text")) {
            try ComputerUseAction.parse(name: "overlay_text_card", args: ["id": .string("c1")])
        }
        #expect(throws: ComputerUseParseError.invalidArgument(tool: "overlay_checklist", argument: "items")) {
            try ComputerUseAction.parse(name: "overlay_checklist", args: [
                "id": .string("list1"),
                "title": .string("Empty"),
                "items": .array([]),
                "x": .int(100), "y": .int(100)
            ])
        }
        #expect(throws: ComputerUseParseError.invalidArgument(tool: "overlay_check_item", argument: "index")) {
            try ComputerUseAction.parse(name: "overlay_check_item", args: ["id": .string("list1"), "index": .int(-1)])
        }
        #expect(throws: ComputerUseParseError.invalidArgument(tool: "overlay_sketch", argument: "paths")) {
            try ComputerUseAction.parse(name: "overlay_sketch", args: [
                "id": .string("s1"),
                "paths": .array([.array([.array([.int(10), .int(10)])])]),
                "x": .int(10), "y": .int(10)
            ])
        }
    }

    @Test("humanTaskLabel always returns clean human-readable label without raw function names or coordinates")
    func humanTaskLabelSanitization() {
        let goodClick = ComputerUseAction.click(point: NormalizedPoint(x: 750, y: 750), intent: "Open System Settings")
        #expect(goodClick.humanTaskLabel == "Open System Settings")

        // Raw code / underscore / parens in intent must fall back to friendly localized label
        let rawCodeClick = ComputerUseAction.click(point: NormalizedPoint(x: 750, y: 750), intent: "click(750, 750)")
        #expect(!rawCodeClick.humanTaskLabel.isEmpty)
        #expect(!rawCodeClick.humanTaskLabel.contains("("))
        #expect(!rawCodeClick.humanTaskLabel.contains("750"))

        let rawSnakeOverlay = ComputerUseAction.overlayTextCard(
            id: "c1", text: "Hi", point: NormalizedPoint(x: 500, y: 500),
            width: nil, bgColor: nil, textColor: nil, fontSize: nil, streaming: nil,
            intent: "overlay_text_card"
        )
        #expect(!rawSnakeOverlay.humanTaskLabel.isEmpty)
        #expect(!rawSnakeOverlay.humanTaskLabel.contains("_"))

        let longIntent = ComputerUseAction.click(
            point: NormalizedPoint(x: 500, y: 500),
            intent: "Open the latest quarterly analytics dashboard report window"
        )
        #expect(longIntent.humanTaskLabel.hasSuffix("…"))
        #expect(longIntent.humanTaskLabel.split(separator: " ").count == 5)
    }

    @Test("OverlayColorResolver normalizes named colors, partial voice descriptors, hex strings, and contrast ink")
    func overlayColorResolution() {
        #expect(OverlayColorResolver.normalizeHex("green", default: "#FFFFFF") == "#34C759")
        #expect(OverlayColorResolver.normalizeHex("bright red", default: "#FFFFFF") == "#FF3B30")
        #expect(OverlayColorResolver.normalizeHex("dark blue", default: "#FFFFFF") == "#2FA4FF")
        #expect(OverlayColorResolver.normalizeHex("light green", default: "#FFFFFF") == "#34C759")
        #expect(OverlayColorResolver.normalizeHex("#0f8", default: "#FFFFFF") == "#00FF88")
        #expect(OverlayColorResolver.normalizeHex("34c759", default: "#FFFFFF") == "#34C759")
        #expect(OverlayColorResolver.normalizeHex("not-a-color", default: "#123456") == "#123456")

        #expect(OverlayColorResolver.recommendedTextHex(forBackgroundHex: "#FFFFFF") == "#111318")
        #expect(OverlayColorResolver.recommendedTextHex(forBackgroundHex: "#34C759") == "#111318")
        #expect(OverlayColorResolver.recommendedTextHex(forBackgroundHex: "#1A1B1E") == "#FFFFFF")
        #expect(OverlayColorResolver.recommendedTextHex(forBackgroundHex: "#2563EB") == "#FFFFFF")

        // Neutral achromatic detection for unrequested dark/gray/white colors vs vivid colors
        for neutral in ["#FFFFFF", "#000000", "#111318", "#1A1B1E", "#1E1E1E", "#202124", "#222222", "#2C2C2E", "#333333", "#6B7280"] {
            #expect(OverlayColorResolver.isNeutralAchromaticHex(neutral) == true, "Expected neutral for \(neutral)")
        }
        for vivid in ["green", "#16A34A", "red", "blue", "yellow", "orange", "purple", "pink"] {
            #expect(OverlayColorResolver.isNeutralAchromaticHex(vivid) == false, "Expected chromatic for \(vivid)")
        }

        // User dark-color intent detection
        #expect(OverlayColorResolver.userExplicitlyRequestedDarkColor(in: "把卡片改成黑色") == true)
        #expect(OverlayColorResolver.userExplicitlyRequestedDarkColor(in: "换成深色背景") == true)
        #expect(OverlayColorResolver.userExplicitlyRequestedDarkColor(in: "用暗色卡片") == true)
        #expect(OverlayColorResolver.userExplicitlyRequestedDarkColor(in: "make it dark") == true)
        #expect(OverlayColorResolver.userExplicitlyRequestedDarkColor(in: "change card to black") == true)
        #expect(OverlayColorResolver.userExplicitlyRequestedDarkColor(in: "在 GitHub 搜索 OpenSkyDive") == false)
        #expect(OverlayColorResolver.userExplicitlyRequestedDarkColor(in: "Change card to green") == false)
    }

    @Test("OverlayCardLayoutResolver pushes overlapping panels cleanly below with 14pt gap and preserves side-by-side panels")
    func overlayCardFrameAntiOverlapPass() {
        let padH: CGFloat = 28
        let padV: CGFloat = 28
        let minOriginY: CGFloat = 0 - padV + 14
        let maxFrameTopY: CGFloat = 875 + padV - 14

        // Two stacked panels at top-center after HUD clamping
        let olderID = UUID()
        let newerID = UUID()
        let thirdID = UUID()
        let sideID = UUID()

        // Visible rects: older=[570..870, 661..741], newer=[570..870, 641..741], third=[570..870, 651..741]
        let olderFrame = CGRect(x: 542, y: 633, width: 356, height: 136)
        let newerFrame = CGRect(x: 542, y: 613, width: 356, height: 156)
        let thirdFrame = CGRect(x: 542, y: 623, width: 356, height: 146)
        let sideFrame = CGRect(x: 1000, y: 633, width: 356, height: 136)

        let resolved = OverlayCardLayoutResolver.resolveNonOverlappingFrames(
            items: [
                OverlayPanelLayoutItem(id: olderID, frame: olderFrame),
                OverlayPanelLayoutItem(id: newerID, frame: newerFrame),
                OverlayPanelLayoutItem(id: thirdID, frame: thirdFrame),
                OverlayPanelLayoutItem(id: sideID, frame: sideFrame)
            ],
            paddingH: padH,
            paddingV: padV,
            minOriginY: minOriginY,
            maxFrameTopY: maxFrameTopY,
            verticalGap: 14
        )

        let rOlder = resolved[olderID]!.insetBy(dx: padH, dy: padV)
        let rNewer = resolved[newerID]!.insetBy(dx: padH, dy: padV)
        let rThird = resolved[thirdID]!.insetBy(dx: padH, dy: padV)
        let rSide = resolved[sideID]!.insetBy(dx: padH, dy: padV)

        // Older & side-by-side panel keep their exact original frames
        #expect(resolved[olderID] == olderFrame)
        #expect(resolved[sideID] == sideFrame)

        // Newer panel sits cleanly 14pt below older panel, third sits 14pt below newer panel
        #expect(!rOlder.intersects(rNewer))
        #expect(!rNewer.intersects(rThird))
        #expect(!rOlder.intersects(rThird))
        #expect(!rOlder.intersects(rSide))
        #expect(abs((rOlder.minY - rNewer.maxY) - 14.0) < 0.01)
        #expect(abs((rNewer.minY - rThird.maxY) - 14.0) < 0.01)
    }

    @Test("L10n.resolve follows system language (zh* -> .zh, all others -> .en) with OPENSKYDIVE_LANG env override")
    func l10nLanguageResolution() {
        // Automatic system locale resolution (empty env)
        #expect(L10n.resolve(preferredLanguages: ["zh-Hans-CN", "en-US"], environment: [:]) == .zh)
        #expect(L10n.resolve(preferredLanguages: ["zh-TW"], environment: [:]) == .zh)
        #expect(L10n.resolve(preferredLanguages: ["zh-HK"], environment: [:]) == .zh)
        #expect(L10n.resolve(preferredLanguages: ["en-US", "zh-Hans-CN"], environment: [:]) == .en)
        #expect(L10n.resolve(preferredLanguages: ["ja-JP"], environment: [:]) == .en)
        #expect(L10n.resolve(preferredLanguages: ["fr-FR"], environment: [:]) == .en)
        #expect(L10n.resolve(preferredLanguages: [], environment: [:]) == .en)

        // Explicit OPENSKYDIVE_LANG environment override takes precedence over system preferredLanguages
        #expect(L10n.resolve(preferredLanguages: ["en-US"], environment: ["OPENSKYDIVE_LANG": "zh"]) == .zh)
        #expect(L10n.resolve(preferredLanguages: ["en-US"], environment: ["OPENSKYDIVE_LANG": "zh-Hans"]) == .zh)
        #expect(L10n.resolve(preferredLanguages: ["zh-Hans-CN"], environment: ["OPENSKYDIVE_LANG": "en"]) == .en)
        #expect(L10n.resolve(preferredLanguages: ["zh-Hans-CN"], environment: ["OPENSKYDIVE_LANG": "en-US"]) == .en)
    }

    @Test("PendingConfirmation formats clean Skydive Tab confirmation prompt labels")
    func confirmationTabPromptFormatting() {
        let makeConfirm: (String) -> PendingConfirmation = { summary in
            PendingConfirmation(
                callID: "c1",
                toolName: "click",
                actionSummary: summary,
                reason: "Needs approval",
                category: .communicationTool,
                normalizedPoint: NormalizedPoint(x: 720, y: 680),
                displayPoint: CGPoint(x: 1036, y: 612)
            )
        }
        #expect(makeConfirm("send email").tabPromptLabel.contains("Tab"))
        #expect(makeConfirm("发送邮件").tabPromptLabel.contains("Tab"))
        #expect(makeConfirm("   ").tabPromptLabel.contains("Tab"))
    }

    @Test("Maps macOS + X11 modifiers, keycodes, and keycap glyphs cleanly")
    func keycodeAndGlyphMapping() {
        #expect(ComputerUseExecutor.modifierInfo(for: "Command")?.0 == .maskCommand)
        #expect(ComputerUseExecutor.modifierInfo(for: "Super_L")?.0 == .maskCommand)
        #expect(ComputerUseExecutor.modifierInfo(for: "Meta_L")?.0 == .maskCommand)
        #expect(ComputerUseExecutor.modifierInfo(for: "ctrl")?.0 == .maskControl)
        #expect(ComputerUseExecutor.modifierInfo(for: "Control_L")?.0 == .maskControl)
        #expect(ComputerUseExecutor.modifierInfo(for: "Option")?.0 == .maskAlternate)
        #expect(ComputerUseExecutor.modifierInfo(for: "Alt_L")?.0 == .maskAlternate)
        #expect(ComputerUseExecutor.modifierInfo(for: "Shift")?.0 == .maskShift)
        #expect(ComputerUseExecutor.modifierInfo(for: "Shift_L")?.0 == .maskShift)

        #expect(ComputerUseExecutor.keyCode(for: "Return") != nil)
        #expect(ComputerUseExecutor.keyCode(for: "Escape") != nil)
        #expect(ComputerUseExecutor.keyCode(for: "Space") != nil)
        #expect(ComputerUseExecutor.keyCode(for: "c") != nil)
        #expect(ComputerUseExecutor.keyCode(for: "f12") != nil)

        #expect(ComputerUseExecutor.displayGlyph(for: "Command") == "⌘")
        #expect(ComputerUseExecutor.displayGlyph(for: "Super_L") == "⌘")
        #expect(ComputerUseExecutor.displayGlyph(for: "Control_L") == "⌃")
        #expect(ComputerUseExecutor.displayGlyph(for: "Return") == "⏎")
        #expect(ComputerUseExecutor.displayGlyph(for: "Backspace") == "⌫")
        #expect(ComputerUseExecutor.displayGlyph(for: "k") == "K")
    }
}
