<p align="center">
  <a href="https://qkunio.github.io/OpenSkyDive/">
    <img src="docs/assets/icon.svg" alt="OpenSkyDive 6-puff pearlescent Cloud-Orb icon" width="108" height="108">
  </a>
</p>

<h1 align="center">OpenSkyDive</h1>

<p align="center">
  <strong>English</strong> · <a href="README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  Use your Mac at the speed of thought. Open-source native macOS desktop companion with true full-duplex voice, adaptive multi-display live vision, and Liquid Glass spatial overlays powered by <strong>Gemini 4 Live</strong>.
</p>

<p align="center">
  <a href="https://qkunio.github.io/OpenSkyDive/"><strong>Interactive Showcase</strong></a>
  ·
  <a href="#quick-start"><strong>Quick Start</strong></a>
  ·
  <a href="#skydive-feature-parity"><strong>Features</strong></a>
  ·
  <a href="#architecture"><strong>Architecture</strong></a>
  ·
  <a href="#primitives"><strong>Primitives</strong></a>
</p>

---

## Controls at a Glance

| Shortcut / Input | Action | Experience |
|---|---|---|
| <kbd>⌃</kbd> + <kbd>Space</kbd> | Open or hide HUD | Summons or minimizes the top-center Liquid Glass HUD from any app (customizable; auto-falls back to <kbd>⌥</kbd> + <kbd>Space</kbd> if claimed by IME) |
| <kbd>⌃</kbd> + <kbd>⇧</kbd> + <kbd>D</kbd> / <kbd>⌘</kbd> + <kbd>D</kbd> | Toggle voice / HUD mode | Global customizable voice shortcut (<kbd>⌃⇧D</kbd>) from any app; <kbd>⌘D</kbd> in HUD switches seamlessly between `Talk or type` and the Compact 6-puff `Cloud-Orb` |
| <kbd>Tab</kbd> / <kbd>Esc</kbd> | Approve or cancel action | Confirms or dismisses the in-place safety popover (`Tab to send email now`) over hovered buttons; also accepts click or finalized spoken *"yes / go ahead"* |
| <kbd>Esc</kbd> × 2 | Stop task | Immediately halts the active run within 0.4s without quitting OpenSkyDive |
| **Move mouse** | Instant human yield | Dedicated background-thread `CGEventTap` pauses agent pointer control immediately so you stay in charge |

## Skydive Feature Parity

| Capability | OpenSkyDive Implementation |
|---|---|
| **3-State Liquid Glass HUD** | Authentic OpenAI Skydive macOS top-center HUD transitioning across **Idle (`Control computer`)** ↔ **Active (`Talk or type`)** ↔ **Compact 6-puff pearlescent `Cloud-Orb`** with frosted status pill, live 4-bar waveform, caption chip, and collapsible Transcript/Activity drawer |
| **True Full-Duplex Gemini 4 Live Audio** | Hardware AEC via `VoiceProcessingIO`, 50ms bounded FIFO PCM streaming (`16kHz` up / `24kHz` down), 50ms playback jitter buffer, `<50ms` local barge-in flush, `CaptureHealthWatchdog` auto-recovery from dead VPIO/Bluetooth HFP streams, automatic output-only fallback when mic is skipped/unavailable, plus Always-On Duplex or Push-to-Talk & input device picker |
| **Dual Output Modes** | Instant toggle between **`Visual Cards + Full-Duplex Voice`** and Skydive-faithful silent **`Visual Cards Only`** (zero echo) |
| **System-Adaptive Frosted Glass Cards & Overlays** | Streaming floating cards with trailing dot (`●`), automatic macOS Light/Dark frosted glass styling (honoring explicit color/size steering like `green`, `red`, `dark`, `bigger`), HUD exclusion-zone clamping and automatic anti-overlap layout, plus curved vector arrows, highlights, animated green-checkmark (`✓`) checklists, freehand sketches, AR badges, and borderless floating camera preview (`open_camera_preview`) |
| **Skydive Pointer & `Keep focus` Auto-Return** | Dedicated Skydive virtual pointer indicator (or native macOS cursor) paired with non-activating **`Keep focus`** (`Automatic` / `Always` / `Never`) so target apps automatically reclaim focus before desktop actions execute |
| **Adaptive Multi-Display Vision & Native macOS Fast-Path** | Multi-display `ScreenCaptureKit` streaming with `SCContentFilter` self-PID exclusion, perceptual pixel-diff gating (avoiding redundant static frames), `SCStream` frame reuse, and **6 native macOS fast-path tools** (`open_application`, `get_active_window_context`, clipboard, AppleScript, Shortcuts) |
| **Finalized-Only HITL Safety** | Hovers over sensitive controls (`Send`, `Delete`, `Submit`, payments) with an in-place `[✓] Tab to ... now` confirmation popover; verbal approval strictly requires finalized transcripts (`isInterim == false`) to prevent accidental triggers |
| **Decoupled Speeds & Full Settings** | Independent **Action speed** (`Deliberate` / `Balanced` / `Fast` cursor & typing cadence) and 2-tier **Model speed** (`Default` `LOW` / `Fastest` `MINIMAL`), custom shortcuts, Gemini voice timbre, proactive screen commentary, idle auto-pause, live `Custom instructions`, and `Reset memory` |
| **Bilingual Auto-Localization & 4-Step Setup** | Automatically follows macOS language (Simplified Chinese for `zh*`, English otherwise; override via `OPENSKYDIVE_LANG=zh\|en`); 4-step Setup Window with 1-click Gemini connection test, Screen Recording relaunch helper, draggable Accessibility icon helper, optional Mic step, and zero idle CPU polling |

## Architecture

```mermaid
flowchart LR
  A["macOS Live Capture<br/>16kHz VPIO AEC · Watchdog<br/>Multi-Display Pixel-Diff SCK"] --> B["Gemini 4 Live<br/>models/gemini-4-live<br/>Bounded FIFO Bidi Stream"]
  B --> C["Tool & Safety Router<br/>0..999 Grid · 6 Native Tools<br/>Finalized-Only Tab HITL"]
  C --> D["Native macOS Output<br/>24kHz Jitter-Buffered Voice<br/>Liquid Glass Cards & CGEvent"]
  D -. "SCStream Frame Reuse<br/><50ms Barge-In & Mouse Yield" .-> A
```

## Primitives

All screen coordinates use the normalized **`0..999`** grid (`(0, 0)` top-left to `(999, 999)` bottom-right), mapped directly onto the active display's `CGDisplayBounds` logical points.

| Group | Tools Exposed to Gemini 4 Live |
|---|---|
| **Skydive Overlays, Camera & HITL (12)** | `overlay_text_card`, `overlay_arrow`, `overlay_circle_highlight`, `overlay_checklist`, `overlay_check_item`, `overlay_sketch`, `overlay_badge_label`, `overlay_clear`, `open_camera_preview`, `close_camera_preview`, `request_confirmation`, `yield_to_user` |
| **Native macOS Fast-Path Tools (6)** | `open_application`, `get_active_window_context`, `clipboard_get`, `clipboard_set`, `run_applescript`, `run_shortcut` |
| **Desktop Computer Use (16)** | `click`, `double_click`, `triple_click`, `middle_click`, `right_click`, `mouse_down`, `mouse_up`, `move`, `type`, `drag_and_drop`, `wait`, `press_key`, `key_down`, `key_up`, `hotkey`, `scroll` |

## Quick Start

Requires **macOS 15+**, **Swift 6+**, and a **`GEMINI_API_KEY`**.

```bash
git clone https://github.com/qkunio/OpenSkyDive.git && cd OpenSkyDive && ./scripts/build-app.sh --run
```

On first launch, the **4-Step Setup Window** guides you through pasting your Gemini API key (with 1-click connection verification or automatic `GEMINI_API_KEY` detection), enabling **Screen Recording** and **Accessibility**, and optionally granting **Microphone** access (skipping Microphone starts cleanly in typing + output-only audio mode).

> **Persistent Signing (Preserve macOS TCC Permissions Across Rebuilds):** `scripts/build-app.sh` automatically signs `dist/OpenSkyDive.app` with a local `"OpenSkyDive Dev"` Code Signing certificate or valid `"Apple Development"` Keychain identity (override via `--sign "<identity>"` or `SIGN_IDENTITY=...`) before falling back to ad-hoc `-`. Using a persistent certificate keeps Screen Recording and Accessibility grants intact across rebuilds.

Explore the interactive web showcase at [https://qkunio.github.io/OpenSkyDive/](https://qkunio.github.io/OpenSkyDive/).

## License

MIT
