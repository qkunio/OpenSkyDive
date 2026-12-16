<p align="center">
  <a href="https://qkunio.github.io/OpenSkyDive/">
    <img src="docs/assets/icon.svg" alt="OpenSkyDive 7-lobe Cloud-Orb icon" width="108" height="108">
  </a>
</p>

<h1 align="center">OpenSkyDive</h1>

<p align="center">
  <strong>English</strong> · <a href="README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  Use your Mac at the speed of thought. Open-source native macOS voice and live-vision desktop companion powered by <strong>Gemini 4 Live</strong> and <strong>Gemini 4 Computer Use</strong>.
</p>

<p align="center">
  <a href="https://qkunio.github.io/OpenSkyDive/"><strong>Interactive Showcase</strong></a>
  ·
  <a href="#quick-start"><strong>Quick Start</strong></a>
  ·
  <a href="#skydive-feature-parity"><strong>Feature Parity</strong></a>
  ·
  <a href="#architecture"><strong>Architecture</strong></a>
  ·
  <a href="#primitives"><strong>Primitives</strong></a>
</p>

---

## Controls at a Glance

| Shortcut / Input | Action | Experience |
|---|---|---|
| <kbd>⌃</kbd> + <kbd>Space</kbd> | Open or hide HUD | Summons or minimizes the top-center floating HUD from any app |
| <kbd>⌘</kbd> + <kbd>D</kbd> | Voice or type | Switches seamlessly between the `Talk or type` bar and Compact `Cloud-Orb` Voice HUD |
| <kbd>Tab</kbd> | Approve sensitive action | Confirms the in-place dark popover (`Tab to send email now`) directly over the hovered button |
| <kbd>Esc</kbd> × 2 | Stop task | Immediately halts the active run without quitting OpenSkyDive |
| **Move mouse** | Instant human yield | Pauses agent pointer control immediately so you always stay in charge |

## Skydive Feature Parity

| Capability | OpenSkyDive Implementation |
|---|---|
| **Automatic System Language** | Follows macOS language automatically (Simplified Chinese for `zh*` locales, English for all others; override via `OPENSKYDIVE_LANG=zh|en`) |
| **Dual-Mode Floating HUD** | Draggable top-center `Talk or type` frosted glass bar + Compact 7-lobe glowing `Cloud-Orb` with frosted `[Listening ●■]` status pill |
| **Streaming Visual Cards** | Instant floating rounded text cards with trailing solid dot (`●`), live style/color/size steering (`green`, `red`, `bigger`), and hover upper-left `×` dismissal |
| **Spatial Guides & Checklists** | Hand-drawn vector pointer arrows, highlight circles/boxes, animated green-checkmark (`✓`) step checklists, freehand sketches, and AR badge labels |
| **Contextual Safety Popover** | Hovers clean native macOS pointer over sensitive buttons (`Send`, `Delete`, `Submit`) with in-place `[✓] Tab to ... now` popover (accepts `Tab`, click, or spoken *"yes / go ahead"*) |
| **Floating Camera Preview** | Borderless live webcam preview window (`open_camera_preview`) for reading handwritten notes and physical objects into Gemini 4 Live |
| **4-Step First-Launch Onboarding** | Native macOS Setup Window walking through **1. Gemini Key**, **2. Screen Recording**, **3. Accessibility** (with draggable Dock icon helper), and **4. Mic (Optional)** |
| **Full Settings Surface** | `Action speed` (`Deliberate` / `Balanced` / `Fast`), `Model speed` (`Default` / `Fastest` / `Native CU`), `Response style` (`Visual Cards + Voice` / `Visual Cards Only`), and live `Custom instructions` |
| **First-Class macOS Entrypoints** | Dedicated Dock App Icon (`LSUIElement = false`), monochrome Menu Bar Cloud-Orb status icon, and global shortcuts |

## Architecture

```mermaid
flowchart LR
  A["macOS Live Capture<br/>16kHz PCM · Live JPEG<br/>SCContentFilter PID Exclusion"] --> B["Gemini 4 Live<br/>models/gemini-4-live<br/>BidiGenerateContent"]
  B --> C["Tool & Safety Router<br/>0..999 Grid · Tab Confirm<br/>Multimodal toolResponse"]
  C --> D["Native macOS Output<br/>CGEvent 0x4F534456<br/>Skydive Cards & Overlays"]
  D -. "Post-action JPEG<br/>+ Human Mouse Yield" .-> A
```

## Primitives

All screen coordinates use the normalized **`0..999`** grid (`(0, 0)` top-left to `(999, 999)` bottom-right), mapped directly onto `CGDisplayBounds` logical points.

| Group | Tools Exposed to Gemini 4 Live |
|---|---|
| **Skydive Visual Overlays & HITL** | `overlay_text_card`, `overlay_arrow`, `overlay_circle_highlight`, `overlay_checklist`, `overlay_check_item`, `overlay_sketch`, `overlay_badge_label`, `overlay_clear`, `open_camera_preview`, `close_camera_preview`, `request_confirmation`, `yield_to_user` |
| **Gemini 4 `ENVIRONMENT_DESKTOP`** | `click`, `double_click`, `triple_click`, `middle_click`, `right_click`, `mouse_down`, `mouse_up`, `move`, `type`, `drag_and_drop`, `wait`, `press_key`, `key_down`, `key_up`, `hotkey`, `scroll` |

## Quick Start

Requires **macOS 15+**, **Swift 6+**, and a **`GEMINI_API_KEY`**.

```bash
git clone https://github.com/qkunio/OpenSkyDive.git && cd OpenSkyDive && ./scripts/build-app.sh --run
```

On first launch, the **4-Step Setup Window** guides you through pasting your Gemini API key (or automatically detects `GEMINI_API_KEY` from your shell environment), enabling **Screen Recording** and **Accessibility**, and optionally granting **Microphone** access.

Explore the full interactive web preview at [https://qkunio.github.io/OpenSkyDive/](https://qkunio.github.io/OpenSkyDive/).

## License

MIT
