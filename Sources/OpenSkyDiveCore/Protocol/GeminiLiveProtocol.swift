import Foundation

// MARK: - Function & Tool Declarations

public struct GeminiSchema: Sendable, Equatable, Codable {
    public let type: String
    public let description: String?
    public let enumValues: [String]?
    public let items: BoxedSchema?
    public let properties: [String: GeminiSchema]?
    public let required: [String]?

    enum CodingKeys: String, CodingKey {
        case type
        case description
        case enumValues = "enum"
        case items
        case properties
        case required
    }

    public init(
        type: String,
        description: String? = nil,
        enumValues: [String]? = nil,
        items: GeminiSchema? = nil,
        properties: [String: GeminiSchema]? = nil,
        required: [String]? = nil
    ) {
        self.type = type
        self.description = description
        self.enumValues = enumValues
        self.items = items.map(BoxedSchema.init)
        self.properties = properties
        self.required = required
    }
}

public final class BoxedSchema: @unchecked Sendable, Equatable, Codable {
    public let value: GeminiSchema

    public init(_ value: GeminiSchema) {
        self.value = value
    }

    public init(from decoder: Decoder) throws {
        self.value = try GeminiSchema(from: decoder)
    }

    public func encode(to encoder: Encoder) throws {
        try value.encode(to: encoder)
    }

    public static func == (lhs: BoxedSchema, rhs: BoxedSchema) -> Bool {
        lhs.value == rhs.value
    }
}

public enum FunctionBehavior: String, Sendable, Equatable, Codable {
    case blocking = "BLOCKING"
    case nonBlocking = "NON_BLOCKING"
}

public struct GeminiFunctionDeclaration: Sendable, Equatable, Codable {
    public let name: String
    public let description: String
    public let behavior: FunctionBehavior?
    public let parameters: GeminiSchema

    public init(
        name: String,
        description: String,
        behavior: FunctionBehavior? = .nonBlocking,
        parameters: GeminiSchema
    ) {
        self.name = name
        self.description = description
        self.behavior = behavior
        self.parameters = parameters
    }
}

public struct GeminiBuiltInComputerUse: Sendable, Equatable, Codable {
    public let environment: String
    public let excludedPredefinedFunctions: [String]?
    public let enablePromptInjectionDetection: Bool?
    public let disabledSafetyPolicies: [String]?

    public init(
        environment: String = "ENVIRONMENT_DESKTOP",
        excludedPredefinedFunctions: [String]? = nil,
        enablePromptInjectionDetection: Bool? = nil,
        disabledSafetyPolicies: [String]? = nil
    ) {
        self.environment = environment
        self.excludedPredefinedFunctions = excludedPredefinedFunctions
        self.enablePromptInjectionDetection = enablePromptInjectionDetection
        self.disabledSafetyPolicies = disabledSafetyPolicies
    }
}

public struct GeminiTool: Sendable, Equatable, Codable {
    public let functionDeclarations: [GeminiFunctionDeclaration]?
    public let computerUse: GeminiBuiltInComputerUse?

    public init(
        functionDeclarations: [GeminiFunctionDeclaration]? = nil,
        computerUse: GeminiBuiltInComputerUse? = nil
    ) {
        self.functionDeclarations = functionDeclarations
        self.computerUse = computerUse
    }
}

/// Canonical Gemini 4 Desktop Computer Use (16 live) + Skydive Spatial Overlays (8) + Camera (2) + HITL (2) Tool Catalog.
public enum GeminiToolCatalog {
    private static let xSchema = GeminiSchema(
        type: "INTEGER",
        description: "Normalized horizontal coordinate from 0 (left edge) to 999 (right edge)."
    )
    private static let ySchema = GeminiSchema(
        type: "INTEGER",
        description: "Normalized vertical coordinate from 0 (top edge) to 999 (bottom edge)."
    )
    private static let intentSchema = GeminiSchema(
        type: "STRING",
        description: "Short plain-English 2–5 word task label shown in the HUD (no raw coordinates or code)."
    )
    private static let overlayIDSchema = GeminiSchema(
        type: "STRING",
        description: "Stable identifier for this overlay (reuse the same id to update, recolor, resize, or check items)."
    )
    private static let colorSchema = GeminiSchema(
        type: "STRING",
        description: "Optional CSS color name or hex (e.g. 'white', 'green', 'red', 'dark', '#34C759')."
    )
    private static let cardIDSchema = GeminiSchema(
        type: "STRING",
        description: "Stable identifier for this card. Reuse the SAME id when updating progress or giving a new reply in the same region instead of spawning stacked cards."
    )
    private static let cardBgColorSchema = GeminiSchema(
        type: "STRING",
        description: "Optional. OMIT bg_color by default so cards automatically match macOS system Light/Dark frosted glass consistently. ONLY pass bg_color when the user explicitly requests a specific color (e.g. 'green', 'red', 'blue', 'dark'/'黑色')."
    )
    private static let cardTextColorSchema = GeminiSchema(
        type: "STRING",
        description: "Optional. OMIT text_color by default so ink contrast adapts automatically to macOS Light/Dark frosted glass or bg_color. ONLY pass text_color when the user explicitly requests a specific text color."
    )

    private static var xyIntentParameters: GeminiSchema {
        GeminiSchema(
            type: "OBJECT",
            properties: ["x": xSchema, "y": ySchema, "intent": intentSchema],
            required: ["x", "y", "intent"]
        )
    }

    /// Official Gemini 4 `ENVIRONMENT_DESKTOP` primitives.
    /// In Live video streaming mode, `includeTakeScreenshot` defaults to `false` to prevent wasted round-trips.
    public static func desktopComputerUseDeclarations(
        includeTakeScreenshot: Bool = false,
        behavior: FunctionBehavior = .nonBlocking
    ) -> [GeminiFunctionDeclaration] {
        var declarations: [GeminiFunctionDeclaration] = [
            GeminiFunctionDeclaration(
                name: "click",
                description: "Left clicks at normalized coordinate (x, y) in 0..999.",
                behavior: behavior,
                parameters: xyIntentParameters
            ),
            GeminiFunctionDeclaration(
                name: "double_click",
                description: "Double left clicks at normalized coordinate (x, y) in 0..999.",
                behavior: behavior,
                parameters: xyIntentParameters
            ),
            GeminiFunctionDeclaration(
                name: "triple_click",
                description: "Triple left clicks at normalized coordinate (x, y) in 0..999 (e.g. select line/paragraph).",
                behavior: behavior,
                parameters: xyIntentParameters
            ),
            GeminiFunctionDeclaration(
                name: "middle_click",
                description: "Middle clicks at normalized coordinate (x, y) in 0..999.",
                behavior: behavior,
                parameters: xyIntentParameters
            ),
            GeminiFunctionDeclaration(
                name: "right_click",
                description: "Right clicks (context menu) at normalized coordinate (x, y) in 0..999.",
                behavior: behavior,
                parameters: xyIntentParameters
            ),
            GeminiFunctionDeclaration(
                name: "mouse_down",
                description: "Presses and holds the left mouse button at normalized coordinate (x, y).",
                behavior: behavior,
                parameters: xyIntentParameters
            ),
            GeminiFunctionDeclaration(
                name: "mouse_up",
                description: "Releases the left mouse button at normalized coordinate (x, y).",
                behavior: behavior,
                parameters: xyIntentParameters
            ),
            GeminiFunctionDeclaration(
                name: "move",
                description: "Moves / hovers the cursor to normalized coordinate (x, y) without clicking.",
                behavior: behavior,
                parameters: xyIntentParameters
            ),
            GeminiFunctionDeclaration(
                name: "type",
                description: "Types Unicode text into the currently focused field.",
                behavior: behavior,
                parameters: GeminiSchema(
                    type: "OBJECT",
                    properties: [
                        "text": GeminiSchema(type: "STRING", description: "Exact text to type."),
                        "press_enter": GeminiSchema(type: "BOOLEAN", description: "Optional. Press Return after typing (default false)."),
                        "intent": intentSchema
                    ],
                    required: ["text", "intent"]
                )
            ),
            GeminiFunctionDeclaration(
                name: "drag_and_drop",
                description: "Drags from normalized start coordinate to end coordinate (0..999).",
                behavior: behavior,
                parameters: GeminiSchema(
                    type: "OBJECT",
                    properties: [
                        "start_x": xSchema,
                        "start_y": ySchema,
                        "end_x": xSchema,
                        "end_y": ySchema,
                        "intent": intentSchema
                    ],
                    required: ["start_x", "start_y", "end_x", "end_y", "intent"]
                )
            ),
            GeminiFunctionDeclaration(
                name: "wait",
                description: "Pauses execution for a specified number of seconds.",
                behavior: behavior,
                parameters: GeminiSchema(
                    type: "OBJECT",
                    properties: [
                        "seconds": GeminiSchema(type: "INTEGER", description: "Seconds to wait (default 1)."),
                        "intent": intentSchema
                    ],
                    required: ["intent"]
                )
            ),
            GeminiFunctionDeclaration(
                name: "press_key",
                description: "Presses and releases a single key (e.g. Return, Escape, Tab, Space, Backspace, Up, Down, Left, Right).",
                behavior: behavior,
                parameters: GeminiSchema(
                    type: "OBJECT",
                    properties: [
                        "key": GeminiSchema(type: "STRING", description: "Key name to press."),
                        "intent": intentSchema
                    ],
                    required: ["key", "intent"]
                )
            ),
            GeminiFunctionDeclaration(
                name: "key_down",
                description: "Presses and holds a single key.",
                behavior: behavior,
                parameters: GeminiSchema(
                    type: "OBJECT",
                    properties: [
                        "key": GeminiSchema(type: "STRING", description: "Key name to hold down."),
                        "intent": intentSchema
                    ],
                    required: ["key", "intent"]
                )
            ),
            GeminiFunctionDeclaration(
                name: "key_up",
                description: "Releases a held key.",
                behavior: behavior,
                parameters: GeminiSchema(
                    type: "OBJECT",
                    properties: [
                        "key": GeminiSchema(type: "STRING", description: "Key name to release."),
                        "intent": intentSchema
                    ],
                    required: ["key", "intent"]
                )
            ),
            GeminiFunctionDeclaration(
                name: "hotkey",
                description: "Presses a macOS key combination simultaneously (e.g. ['Command', 'c'], ['Command', 'Space']).",
                behavior: behavior,
                parameters: GeminiSchema(
                    type: "OBJECT",
                    properties: [
                        "keys": GeminiSchema(
                            type: "ARRAY",
                            description: "Ordered list of modifiers and primary key.",
                            items: GeminiSchema(type: "STRING")
                        ),
                        "intent": intentSchema
                    ],
                    required: ["keys", "intent"]
                )
            ),
            GeminiFunctionDeclaration(
                name: "scroll",
                description: "Scrolls up, down, left, or right at normalized coordinate (x, y).",
                behavior: behavior,
                parameters: GeminiSchema(
                    type: "OBJECT",
                    properties: [
                        "x": xSchema,
                        "y": ySchema,
                        "direction": GeminiSchema(
                            type: "STRING",
                            description: "Scroll direction.",
                            enumValues: ["up", "down", "left", "right"]
                        ),
                        "magnitude_in_pixels": GeminiSchema(
                            type: "INTEGER",
                            description: "Optional scroll distance (0..999, default 300)."
                        ),
                        "intent": intentSchema
                    ],
                    required: ["x", "y", "direction", "intent"]
                )
            )
        ]

        if includeTakeScreenshot {
            declarations.append(
                GeminiFunctionDeclaration(
                    name: "take_screenshot",
                    description: "Returns a fresh screenshot of the current screen.",
                    behavior: behavior,
                    parameters: GeminiSchema(
                        type: "OBJECT",
                        properties: ["intent": intentSchema],
                        required: ["intent"]
                    )
                )
            )
        }
        return declarations
    }

    /// Rich Skydive Spatial Overlay primitives (8 tools covering cards, arrows, highlights, checklists, sketches, badges, clear).
    public static func skydiveOverlayDeclarations(
        behavior: FunctionBehavior = .nonBlocking
    ) -> [GeminiFunctionDeclaration] {
        [
            GeminiFunctionDeclaration(
                name: "overlay_text_card",
                description: "Creates or updates a floating rounded Skydive text card on screen. Reuse the SAME id when updating progress or giving a new reply in the same region instead of spawning stacked cards. OMIT bg_color and text_color by default so cards automatically match macOS system Light/Dark frosted glass consistently; ONLY pass bg_color/text_color when the user explicitly requests a specific color (e.g. 'green', 'red', 'blue', 'dark'/'黑色').",
                behavior: behavior,
                parameters: GeminiSchema(
                    type: "OBJECT",
                    properties: [
                        "id": cardIDSchema,
                        "text": GeminiSchema(type: "STRING", description: "Card text content."),
                        "x": xSchema,
                        "y": ySchema,
                        "width": GeminiSchema(type: "INTEGER", description: "Optional card width in 0..999 screen units (e.g. 260)."),
                        "bg_color": cardBgColorSchema,
                        "text_color": cardTextColorSchema,
                        "font_size": GeminiSchema(type: "INTEGER", description: "Optional font size in points (12..48, default 16)."),
                        "streaming": GeminiSchema(type: "BOOLEAN", description: "Optional. Show trailing streaming dot while generating."),
                        "intent": intentSchema
                    ],
                    required: ["id", "text", "x", "y", "intent"]
                )
            ),
            GeminiFunctionDeclaration(
                name: "overlay_arrow",
                description: "Draws a clean vector pointer arrow or curved leader line from (from_x, from_y) to (to_x, to_y).",
                behavior: behavior,
                parameters: GeminiSchema(
                    type: "OBJECT",
                    properties: [
                        "id": overlayIDSchema,
                        "from_x": xSchema,
                        "from_y": ySchema,
                        "to_x": xSchema,
                        "to_y": ySchema,
                        "color": colorSchema,
                        "curved": GeminiSchema(type: "BOOLEAN", description: "Optional. Draw a subtle hand-drawn curved arrow (default true)."),
                        "intent": intentSchema
                    ],
                    required: ["id", "from_x", "from_y", "to_x", "to_y", "intent"]
                )
            ),
            GeminiFunctionDeclaration(
                name: "overlay_circle_highlight",
                description: "Draws a highlight circle, rounded box, or spotlight around a UI control at (x, y).",
                behavior: behavior,
                parameters: GeminiSchema(
                    type: "OBJECT",
                    properties: [
                        "id": overlayIDSchema,
                        "x": xSchema,
                        "y": ySchema,
                        "radius": GeminiSchema(type: "INTEGER", description: "Optional radius in 0..999 units (default 48)."),
                        "width": GeminiSchema(type: "INTEGER", description: "Optional width in 0..999 units for box highlights."),
                        "height": GeminiSchema(type: "INTEGER", description: "Optional height in 0..999 units for box highlights."),
                        "color": colorSchema,
                        "style": GeminiSchema(
                            type: "STRING",
                            description: "Highlight shape style.",
                            enumValues: ["circle", "box", "spotlight"]
                        ),
                        "intent": intentSchema
                    ],
                    required: ["id", "x", "y", "intent"]
                )
            ),
            GeminiFunctionDeclaration(
                name: "overlay_checklist",
                description: "Displays a floating multi-step Skydive checklist on screen whose items can be checked off with animated green checkmarks.",
                behavior: behavior,
                parameters: GeminiSchema(
                    type: "OBJECT",
                    properties: [
                        "id": overlayIDSchema,
                        "title": GeminiSchema(type: "STRING", description: "Short checklist title."),
                        "items": GeminiSchema(
                            type: "ARRAY",
                            description: "Ordered list of concise step descriptions.",
                            items: GeminiSchema(type: "STRING")
                        ),
                        "x": xSchema,
                        "y": ySchema,
                        "intent": intentSchema
                    ],
                    required: ["id", "title", "items", "x", "y", "intent"]
                )
            ),
            GeminiFunctionDeclaration(
                name: "overlay_check_item",
                description: "Checks (or unchecks) an item by zero-based index in an existing overlay_checklist, animating a green checkmark.",
                behavior: behavior,
                parameters: GeminiSchema(
                    type: "OBJECT",
                    properties: [
                        "id": overlayIDSchema,
                        "index": GeminiSchema(type: "INTEGER", description: "Zero-based item index to mark checked."),
                        "checked": GeminiSchema(type: "BOOLEAN", description: "Optional. Checked state (default true)."),
                        "intent": intentSchema
                    ],
                    required: ["id", "index", "intent"]
                )
            ),
            GeminiFunctionDeclaration(
                name: "overlay_sketch",
                description: "Draws freehand vector sketch strokes directly on the desktop canvas (e.g. diagrams, icons, visual ideas).",
                behavior: behavior,
                parameters: GeminiSchema(
                    type: "OBJECT",
                    properties: [
                        "id": overlayIDSchema,
                        "paths": GeminiSchema(
                            type: "ARRAY",
                            description: "List of strokes; each stroke is a list of [x, y] normalized 0..999 integer pairs.",
                            items: GeminiSchema(
                                type: "ARRAY",
                                items: GeminiSchema(
                                    type: "ARRAY",
                                    items: GeminiSchema(type: "INTEGER")
                                )
                            )
                        ),
                        "label": GeminiSchema(type: "STRING", description: "Optional short caption below the sketch."),
                        "x": xSchema,
                        "y": ySchema,
                        "color": colorSchema,
                        "intent": intentSchema
                    ],
                    required: ["id", "paths", "x", "y", "intent"]
                )
            ),
            GeminiFunctionDeclaration(
                name: "overlay_badge_label",
                description: "Places a frameless AR-style floating label badge at (x, y) (e.g. live scoreboard or marker).",
                behavior: behavior,
                parameters: GeminiSchema(
                    type: "OBJECT",
                    properties: [
                        "id": overlayIDSchema,
                        "text": GeminiSchema(type: "STRING", description: "Short badge text."),
                        "x": xSchema,
                        "y": ySchema,
                        "color": colorSchema,
                        "intent": intentSchema
                    ],
                    required: ["id", "text", "x", "y", "intent"]
                )
            ),
            GeminiFunctionDeclaration(
                name: "overlay_clear",
                description: "Removes a specific overlay by id, or removes all overlays when id is omitted or 'all'.",
                behavior: behavior,
                parameters: GeminiSchema(
                    type: "OBJECT",
                    properties: [
                        "id": GeminiSchema(type: "STRING", description: "Optional overlay id to remove, or 'all' to clear everything."),
                        "intent": intentSchema
                    ],
                    required: ["intent"]
                )
            )
        ]
    }

    /// Floating webcam preview primitives for reading physical handwritten notes or objects.
    public static func cameraDeclarations(
        behavior: FunctionBehavior = .nonBlocking
    ) -> [GeminiFunctionDeclaration] {
        [
            GeminiFunctionDeclaration(
                name: "open_camera_preview",
                description: "Opens a borderless floating webcam preview window and streams webcam frames so you can read physical notes or objects held up to the Mac camera.",
                behavior: behavior,
                parameters: GeminiSchema(
                    type: "OBJECT",
                    properties: ["intent": intentSchema],
                    required: ["intent"]
                )
            ),
            GeminiFunctionDeclaration(
                name: "close_camera_preview",
                description: "Closes the floating webcam preview window and stops webcam frame streaming.",
                behavior: behavior,
                parameters: GeminiSchema(
                    type: "OBJECT",
                    properties: ["intent": intentSchema],
                    required: ["intent"]
                )
            )
        ]
    }

    /// Legacy spatial annotation declarations preserved for backward compatibility.
    public static func guideAnnotationDeclarations(
        behavior: FunctionBehavior = .nonBlocking
    ) -> [GeminiFunctionDeclaration] {
        [
            GeminiFunctionDeclaration(
                name: "annotate_screen",
                description: "Draws a click-through visual annotation (circle, arrow, box, or spotlight) on the user's screen to guide them without clicking.",
                behavior: behavior,
                parameters: GeminiSchema(
                    type: "OBJECT",
                    properties: [
                        "shape": GeminiSchema(
                            type: "STRING",
                            description: "Overlay shape.",
                            enumValues: ["circle", "arrow", "box", "spotlight"]
                        ),
                        "x": xSchema,
                        "y": ySchema,
                        "end_x": GeminiSchema(type: "INTEGER", description: "Optional arrow tip or box corner X (0..999)."),
                        "end_y": GeminiSchema(type: "INTEGER", description: "Optional arrow tip or box corner Y (0..999)."),
                        "radius": GeminiSchema(type: "INTEGER", description: "Optional radius in 0..999 units (default 48)."),
                        "label": GeminiSchema(type: "STRING", description: "Optional short 1-3 word callout label."),
                        "intent": intentSchema
                    ],
                    required: ["shape", "x", "y", "intent"]
                )
            ),
            GeminiFunctionDeclaration(
                name: "clear_annotations",
                description: "Removes all current visual annotations from the screen overlay.",
                behavior: behavior,
                parameters: GeminiSchema(
                    type: "OBJECT",
                    properties: ["intent": intentSchema],
                    required: ["intent"]
                )
            )
        ]
    }

    public static func hitlSafetyDeclarations(
        behavior: FunctionBehavior = .nonBlocking
    ) -> [GeminiFunctionDeclaration] {
        [
            GeminiFunctionDeclaration(
                name: "request_confirmation",
                description: "Pauses before a high-stakes or irreversible action (sending messages, deleting files, payments, legal terms), hovers (x, y), and shows an inline 'Tab to <action> now' confirmation popover.",
                behavior: behavior,
                parameters: GeminiSchema(
                    type: "OBJECT",
                    properties: [
                        "action_summary": GeminiSchema(type: "STRING", description: "Short verb phrase for the pending action (e.g. 'send email', 'delete file')."),
                        "reason": GeminiSchema(type: "STRING", description: "Why user confirmation is required."),
                        "x": xSchema,
                        "y": ySchema
                    ],
                    required: ["action_summary", "reason"]
                )
            ),
            GeminiFunctionDeclaration(
                name: "yield_to_user",
                description: "Yields control back to the user for sensitive steps like passwords, 2FA codes, CAPTCHAs, or ambiguous choices.",
                behavior: behavior,
                parameters: GeminiSchema(
                    type: "OBJECT",
                    properties: [
                        "reason": GeminiSchema(type: "STRING", description: "Short reason for handing control to the user.")
                    ],
                    required: ["reason"]
                )
            )
        ]
    }

    /// Native macOS fast-path automation & semantic context tools (6 NON_BLOCKING declarations).
    public static func nativeMacDeclarations(
        behavior: FunctionBehavior = .nonBlocking
    ) -> [GeminiFunctionDeclaration] {
        [
            GeminiFunctionDeclaration(
                name: "open_application",
                description: "Launches or focuses a macOS application directly by name or bundle identifier (e.g. 'Calculator', 'Safari', 'com.apple.mail') — much faster and more reliable than Spotlight.",
                behavior: behavior,
                parameters: GeminiSchema(
                    type: "OBJECT",
                    properties: [
                        "name": GeminiSchema(type: "STRING", description: "Application name or bundle identifier."),
                        "intent": intentSchema
                    ],
                    required: ["name", "intent"]
                )
            ),
            GeminiFunctionDeclaration(
                name: "get_active_window_context",
                description: "Returns the frontmost macOS application name, bundle ID, focused window title, and currently selected text (via Accessibility).",
                behavior: behavior,
                parameters: GeminiSchema(
                    type: "OBJECT",
                    properties: ["intent": intentSchema],
                    required: ["intent"]
                )
            ),
            GeminiFunctionDeclaration(
                name: "clipboard_get",
                description: "Reads plain text currently stored in the macOS system clipboard.",
                behavior: behavior,
                parameters: GeminiSchema(
                    type: "OBJECT",
                    properties: ["intent": intentSchema],
                    required: ["intent"]
                )
            ),
            GeminiFunctionDeclaration(
                name: "clipboard_set",
                description: "Writes plain text into the macOS system clipboard so it can be pasted via Command+V.",
                behavior: behavior,
                parameters: GeminiSchema(
                    type: "OBJECT",
                    properties: [
                        "text": GeminiSchema(type: "STRING", description: "Exact text to place on the clipboard."),
                        "intent": intentSchema
                    ],
                    required: ["text", "intent"]
                )
            ),
            GeminiFunctionDeclaration(
                name: "run_applescript",
                description: "Executes a concise AppleScript via osascript for deterministic macOS app automation (e.g. reading Safari URL, creating a Note, toggling system settings). Never run destructive shell commands without confirmation.",
                behavior: behavior,
                parameters: GeminiSchema(
                    type: "OBJECT",
                    properties: [
                        "script": GeminiSchema(type: "STRING", description: "AppleScript source code to execute."),
                        "intent": intentSchema
                    ],
                    required: ["script", "intent"]
                )
            ),
            GeminiFunctionDeclaration(
                name: "run_shortcut",
                description: "Runs a named Apple Shortcut installed on this Mac via the Shortcuts CLI.",
                behavior: behavior,
                parameters: GeminiSchema(
                    type: "OBJECT",
                    properties: [
                        "name": GeminiSchema(type: "STRING", description: "Exact Shortcut name."),
                        "input": GeminiSchema(type: "STRING", description: "Optional text input passed to the Shortcut."),
                        "intent": intentSchema
                    ],
                    required: ["name", "intent"]
                )
            )
        ]
    }

    public static func tools(for mode: AgentMode, tier: ModelSpeed) -> [GeminiTool] {
        switch mode {
        case .voice:
            return []
        case .guide:
            return [GeminiTool(functionDeclarations: skydiveOverlayDeclarations() + cameraDeclarations())]
        case .act:
            let all = desktopComputerUseDeclarations(includeTakeScreenshot: false)
                + nativeMacDeclarations()
                + skydiveOverlayDeclarations()
                + cameraDeclarations()
                + hitlSafetyDeclarations()
            return [GeminiTool(functionDeclarations: all)]
        }
    }
}

// MARK: - Outbound Client Wire Messages (`BidiGenerateContentClientMessage`)

public struct GeminiLiveSessionConfig: Sendable, Equatable {
    public var model: String
    public var mode: AgentMode
    public var reasoningTier: ModelSpeed
    public var voice: GeminiVoice
    public var responseStyle: ResponseStyle
    public var customInstructions: String
    public var proactiveVideo: Bool
    public var mediaResolution: String
    public var vadStartSensitivity: String
    public var vadEndSensitivity: String
    public var vadPrefixPaddingMs: Int
    public var vadSilenceDurationMs: Int
    public var sessionResumptionHandle: String?
    public var systemInstructionOverride: String?

    public init(
        model: String = OpenSkyDiveConstants.defaultModel,
        mode: AgentMode = .act,
        reasoningTier: ModelSpeed = .fastest,
        voice: GeminiVoice = .kore,
        responseStyle: ResponseStyle = .cardsAndVoice,
        customInstructions: String = "",
        proactiveVideo: Bool = false,
        mediaResolution: String = "MEDIA_RESOLUTION_HIGH",
        vadStartSensitivity: String = "START_SENSITIVITY_HIGH",
        vadEndSensitivity: String = "END_SENSITIVITY_HIGH",
        vadPrefixPaddingMs: Int = 250,
        vadSilenceDurationMs: Int = 750,
        sessionResumptionHandle: String? = nil,
        systemInstructionOverride: String? = nil
    ) {
        self.model = model
        self.mode = mode
        self.reasoningTier = reasoningTier
        self.voice = voice
        self.responseStyle = responseStyle
        self.customInstructions = customInstructions
        self.proactiveVideo = proactiveVideo
        self.mediaResolution = mediaResolution
        self.vadStartSensitivity = vadStartSensitivity
        self.vadEndSensitivity = vadEndSensitivity
        self.vadPrefixPaddingMs = vadPrefixPaddingMs
        self.vadSilenceDurationMs = vadSilenceDurationMs
        self.sessionResumptionHandle = sessionResumptionHandle
        self.systemInstructionOverride = systemInstructionOverride
    }

    public func makeSetupMessage() -> BidiClientMessage {
        let prompt = systemInstructionOverride ?? SystemPrompts.instruction(
            for: mode,
            tier: reasoningTier,
            responseStyle: responseStyle,
            customInstructions: customInstructions
        )
        let tools = GeminiToolCatalog.tools(for: mode, tier: reasoningTier)
        let setup = BidiGenerateContentSetup(
            model: model,
            generationConfig: BidiGenerationConfig(
                responseModalities: ["AUDIO"],
                speechConfig: BidiSpeechConfig(
                    voiceConfig: BidiVoiceConfig(
                        prebuiltVoiceConfig: BidiPrebuiltVoiceConfig(voiceName: voice.rawValue)
                    )
                ),
                thinkingConfig: BidiThinkingConfig(
                    thinkingLevel: reasoningTier.thinkingLevelWireValue
                ),
                mediaResolution: mediaResolution
            ),
            systemInstruction: BidiContent(parts: [BidiPart(text: prompt)]),
            tools: tools.isEmpty ? nil : tools,
            realtimeInputConfig: BidiRealtimeInputConfig(
                automaticActivityDetection: BidiAutomaticActivityDetection(
                    disabled: false,
                    startOfSpeechSensitivity: vadStartSensitivity,
                    endOfSpeechSensitivity: vadEndSensitivity,
                    prefixPaddingMs: vadPrefixPaddingMs,
                    silenceDurationMs: vadSilenceDurationMs
                ),
                activityHandling: "START_OF_ACTIVITY_INTERRUPTS",
                turnCoverage: "TURN_INCLUDES_AUDIO_ACTIVITY_AND_ALL_VIDEO"
            ),
            sessionResumption: BidiSessionResumptionConfig(handle: sessionResumptionHandle),
            contextWindowCompression: BidiContextWindowCompressionConfig(slidingWindow: BidiSlidingWindow()),
            inputAudioTranscription: BidiAudioTranscriptionConfig(),
            outputAudioTranscription: BidiAudioTranscriptionConfig(),
            proactivity: BidiProactivityConfig(
                proactiveAudio: true,
                proactiveVideo: proactiveVideo
            )
        )
        return BidiClientMessage(setup: setup)
    }
}

public struct BidiClientMessage: Sendable, Equatable, Codable {
    public let setup: BidiGenerateContentSetup?
    public let realtimeInput: BidiGenerateContentRealtimeInput?
    public let clientContent: BidiGenerateContentClientContent?
    public let toolResponse: BidiGenerateContentToolResponse?
    public let contextUpdate: BidiGenerateContentContextUpdate?

    public init(
        setup: BidiGenerateContentSetup? = nil,
        realtimeInput: BidiGenerateContentRealtimeInput? = nil,
        clientContent: BidiGenerateContentClientContent? = nil,
        toolResponse: BidiGenerateContentToolResponse? = nil,
        contextUpdate: BidiGenerateContentContextUpdate? = nil
    ) {
        self.setup = setup
        self.realtimeInput = realtimeInput
        self.clientContent = clientContent
        self.toolResponse = toolResponse
        self.contextUpdate = contextUpdate
    }
}

public struct BidiGenerateContentSetup: Sendable, Equatable, Codable {
    public let model: String
    public let generationConfig: BidiGenerationConfig
    public let systemInstruction: BidiContent?
    public let tools: [GeminiTool]?
    public let realtimeInputConfig: BidiRealtimeInputConfig?
    public let sessionResumption: BidiSessionResumptionConfig?
    public let contextWindowCompression: BidiContextWindowCompressionConfig?
    public let inputAudioTranscription: BidiAudioTranscriptionConfig?
    public let outputAudioTranscription: BidiAudioTranscriptionConfig?
    public let proactivity: BidiProactivityConfig?

    public init(
        model: String,
        generationConfig: BidiGenerationConfig,
        systemInstruction: BidiContent? = nil,
        tools: [GeminiTool]? = nil,
        realtimeInputConfig: BidiRealtimeInputConfig? = nil,
        sessionResumption: BidiSessionResumptionConfig? = nil,
        contextWindowCompression: BidiContextWindowCompressionConfig? = nil,
        inputAudioTranscription: BidiAudioTranscriptionConfig? = nil,
        outputAudioTranscription: BidiAudioTranscriptionConfig? = nil,
        proactivity: BidiProactivityConfig? = nil
    ) {
        self.model = model
        self.generationConfig = generationConfig
        self.systemInstruction = systemInstruction
        self.tools = tools
        self.realtimeInputConfig = realtimeInputConfig
        self.sessionResumption = sessionResumption
        self.contextWindowCompression = contextWindowCompression
        self.inputAudioTranscription = inputAudioTranscription
        self.outputAudioTranscription = outputAudioTranscription
        self.proactivity = proactivity
    }
}

public struct BidiGenerationConfig: Sendable, Equatable, Codable {
    public let responseModalities: [String]
    public let speechConfig: BidiSpeechConfig?
    public let thinkingConfig: BidiThinkingConfig?
    public let mediaResolution: String?

    public init(
        responseModalities: [String] = ["AUDIO"],
        speechConfig: BidiSpeechConfig? = nil,
        thinkingConfig: BidiThinkingConfig? = nil,
        mediaResolution: String? = nil
    ) {
        self.responseModalities = responseModalities
        self.speechConfig = speechConfig
        self.thinkingConfig = thinkingConfig
        self.mediaResolution = mediaResolution
    }
}

public struct BidiSpeechConfig: Sendable, Equatable, Codable {
    public let voiceConfig: BidiVoiceConfig
    public let languageCode: String?

    public init(voiceConfig: BidiVoiceConfig, languageCode: String? = nil) {
        self.voiceConfig = voiceConfig
        self.languageCode = languageCode
    }
}

public struct BidiVoiceConfig: Sendable, Equatable, Codable {
    public let prebuiltVoiceConfig: BidiPrebuiltVoiceConfig

    public init(prebuiltVoiceConfig: BidiPrebuiltVoiceConfig) {
        self.prebuiltVoiceConfig = prebuiltVoiceConfig
    }
}

public struct BidiPrebuiltVoiceConfig: Sendable, Equatable, Codable {
    public let voiceName: String

    public init(voiceName: String) {
        self.voiceName = voiceName
    }
}

public struct BidiThinkingConfig: Sendable, Equatable, Codable {
    public let thinkingLevel: String
    public let includeThoughts: Bool?

    public init(thinkingLevel: String, includeThoughts: Bool? = nil) {
        self.thinkingLevel = thinkingLevel
        self.includeThoughts = includeThoughts
    }
}

public struct BidiRealtimeInputConfig: Sendable, Equatable, Codable {
    public let automaticActivityDetection: BidiAutomaticActivityDetection?
    public let activityHandling: String?
    public let turnCoverage: String?

    public init(
        automaticActivityDetection: BidiAutomaticActivityDetection? = nil,
        activityHandling: String? = nil,
        turnCoverage: String? = nil
    ) {
        self.automaticActivityDetection = automaticActivityDetection
        self.activityHandling = activityHandling
        self.turnCoverage = turnCoverage
    }
}

public struct BidiAutomaticActivityDetection: Sendable, Equatable, Codable {
    public let disabled: Bool?
    public let startOfSpeechSensitivity: String?
    public let endOfSpeechSensitivity: String?
    public let prefixPaddingMs: Int?
    public let silenceDurationMs: Int?

    public init(
        disabled: Bool? = nil,
        startOfSpeechSensitivity: String? = nil,
        endOfSpeechSensitivity: String? = nil,
        prefixPaddingMs: Int? = nil,
        silenceDurationMs: Int? = nil
    ) {
        self.disabled = disabled
        self.startOfSpeechSensitivity = startOfSpeechSensitivity
        self.endOfSpeechSensitivity = endOfSpeechSensitivity
        self.prefixPaddingMs = prefixPaddingMs
        self.silenceDurationMs = silenceDurationMs
    }
}

public struct BidiSessionResumptionConfig: Sendable, Equatable, Codable {
    public let handle: String?

    public init(handle: String? = nil) {
        self.handle = handle
    }
}

public struct BidiContextWindowCompressionConfig: Sendable, Equatable, Codable {
    public let slidingWindow: BidiSlidingWindow?
    public let triggerTokens: String?

    public init(slidingWindow: BidiSlidingWindow? = BidiSlidingWindow(), triggerTokens: String? = nil) {
        self.slidingWindow = slidingWindow
        self.triggerTokens = triggerTokens
    }
}

public struct BidiSlidingWindow: Sendable, Equatable, Codable {
    public let targetTokens: String?

    public init(targetTokens: String? = nil) {
        self.targetTokens = targetTokens
    }
}

public struct BidiAudioTranscriptionConfig: Sendable, Equatable, Codable {
    public let customVocabulary: [String]?

    public init(customVocabulary: [String]? = nil) {
        self.customVocabulary = customVocabulary
    }
}

public struct BidiProactivityConfig: Sendable, Equatable, Codable {
    public let proactiveAudio: Bool?
    public let proactiveVideo: Bool?

    public init(proactiveAudio: Bool? = true, proactiveVideo: Bool? = nil) {
        self.proactiveAudio = proactiveAudio
        self.proactiveVideo = proactiveVideo
    }
}

public struct BidiBlob: Sendable, Equatable, Codable {
    public let mimeType: String
    public let data: String

    public init(mimeType: String, data: String) {
        self.mimeType = mimeType
        self.data = data
    }

    public init(mimeType: String, rawData: Data) {
        self.mimeType = mimeType
        self.data = rawData.base64EncodedString()
    }
}

public struct BidiPart: Sendable, Equatable, Codable {
    public let text: String?
    public let inlineData: BidiBlob?
    public let thought: Bool?

    public init(text: String? = nil, inlineData: BidiBlob? = nil, thought: Bool? = nil) {
        self.text = text
        self.inlineData = inlineData
        self.thought = thought
    }
}

public struct BidiContent: Sendable, Equatable, Codable {
    public let role: String?
    public let parts: [BidiPart]

    public init(role: String? = nil, parts: [BidiPart]) {
        self.role = role
        self.parts = parts
    }
}

public struct BidiGenerateContentRealtimeInput: Sendable, Equatable, Codable {
    public let audio: BidiBlob?
    public let video: BidiBlob?
    public let text: String?
    public let audioStreamEnd: Bool?

    public init(
        audio: BidiBlob? = nil,
        video: BidiBlob? = nil,
        text: String? = nil,
        audioStreamEnd: Bool? = nil
    ) {
        self.audio = audio
        self.video = video
        self.text = text
        self.audioStreamEnd = audioStreamEnd
    }
}

public struct BidiGenerateContentClientContent: Sendable, Equatable, Codable {
    public let turns: [BidiContent]
    public let turnComplete: Bool

    public init(turns: [BidiContent], turnComplete: Bool) {
        self.turns = turns
        self.turnComplete = turnComplete
    }
}

public enum FunctionResponseScheduling: String, Sendable, Equatable, Codable {
    case silent = "SILENT"
    case whenIdle = "WHEN_IDLE"
    case interrupt = "INTERRUPT"
}

public struct GeminiFunctionResponsePart: Sendable, Equatable, Codable {
    public let inlineData: BidiBlob?

    public init(inlineData: BidiBlob? = nil) {
        self.inlineData = inlineData
    }
}

public struct GeminiFunctionResponse: Sendable, Equatable, Codable {
    public let id: String
    public let name: String
    public let response: [String: JSONValue]
    public let parts: [GeminiFunctionResponsePart]?
    public let scheduling: FunctionResponseScheduling?

    public init(
        id: String,
        name: String,
        response: [String: JSONValue],
        parts: [GeminiFunctionResponsePart]? = nil,
        scheduling: FunctionResponseScheduling? = nil
    ) {
        self.id = id
        self.name = name
        self.response = response
        self.parts = parts
        self.scheduling = scheduling
    }
}

public struct BidiGenerateContentToolResponse: Sendable, Equatable, Codable {
    public let functionResponses: [GeminiFunctionResponse]

    public init(functionResponses: [GeminiFunctionResponse]) {
        self.functionResponses = functionResponses
    }
}

public struct BidiContextUpdateTools: Sendable, Equatable, Codable {
    public let tools: [GeminiTool]

    public init(tools: [GeminiTool]) {
        self.tools = tools
    }
}

public struct BidiGenerateContentContextUpdate: Sendable, Equatable, Codable {
    public let systemInstruction: BidiContent?
    public let tools: BidiContextUpdateTools?

    public init(systemInstruction: BidiContent? = nil, tools: BidiContextUpdateTools? = nil) {
        self.systemInstruction = systemInstruction
        self.tools = tools
    }
}

// MARK: - Inbound Server Wire Messages (`BidiGenerateContentServerMessage`)

public enum GeminiInteractionStatus: Sendable, Equatable, Codable {
    case unspecified
    case inProgress
    case idle
    case unknown(String)

    public var rawValue: String {
        switch self {
        case .unspecified: return "INTERACTION_STATUS_UNSPECIFIED"
        case .inProgress: return "IN_PROGRESS"
        case .idle: return "IDLE"
        case .unknown(let raw): return raw
        }
    }

    public init(rawValue: String) {
        switch rawValue {
        case "INTERACTION_STATUS_UNSPECIFIED":
            self = .unspecified
        case "IN_PROGRESS":
            self = .inProgress
        case "IDLE":
            self = .idle
        default:
            self = .unknown(rawValue)
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        self = Self(rawValue: raw)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

public struct BidiVoiceActivity: Sendable, Equatable, Codable {
    public let voiceActivityType: String?
}

public struct BidiServerError: Sendable, Equatable, Codable {
    public let code: Int?
    public let message: String?
    public let status: String?
}

public struct BidiTranscription: Sendable, Equatable, Codable {
    public let text: String?
    public let languageCode: String?

    public init(text: String? = nil, languageCode: String? = nil) {
        self.text = text
        self.languageCode = languageCode
    }
}

public struct BidiServerContent: Sendable, Equatable, Codable {
    public let modelTurn: BidiContent?
    public let generationComplete: Bool?
    public let turnComplete: Bool?
    public let interrupted: Bool?
    public let waitingForInput: Bool?
    public let interactionStatus: GeminiInteractionStatus?
    public let inputTranscription: BidiTranscription?
    public let interimInputTranscription: BidiTranscription?
    public let outputTranscription: BidiTranscription?
}

public struct GeminiFunctionCall: Sendable, Equatable, Codable {
    public let id: String?
    public let name: String
    public let args: [String: JSONValue]?

    public init(id: String? = nil, name: String, args: [String: JSONValue]? = nil) {
        self.id = id
        self.name = name
        self.args = args
    }
}

public struct BidiToolCall: Sendable, Equatable, Codable {
    public let functionCalls: [GeminiFunctionCall]
}

public struct BidiToolCallCancellation: Sendable, Equatable, Codable {
    public let ids: [String]
}

public struct BidiGoAway: Sendable, Equatable, Codable {
    public let timeLeft: String?
}

public struct BidiSessionResumptionUpdate: Sendable, Equatable, Codable {
    public let newHandle: String?
    public let resumable: Bool?
}

public struct BidiUsageMetadata: Sendable, Equatable, Codable {
    public let promptTokenCount: Int?
    public let cachedContentTokenCount: Int?
    public let responseTokenCount: Int?
    public let thoughtsTokenCount: Int?
    public let totalTokenCount: Int?
}

public struct BidiEmptyObject: Sendable, Equatable, Codable {
    public init() {}
}

public struct BidiServerMessage: Sendable, Equatable, Codable {
    public let setupComplete: BidiEmptyObject?
    public let serverContent: BidiServerContent?
    public let toolCall: BidiToolCall?
    public let toolCallCancellation: BidiToolCallCancellation?
    public let goAway: BidiGoAway?
    public let sessionResumptionUpdate: BidiSessionResumptionUpdate?
    public let usageMetadata: BidiUsageMetadata?
    public let voiceActivity: BidiVoiceActivity?
    public let error: BidiServerError?
}
