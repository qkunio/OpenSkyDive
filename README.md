<p align="center">
  <a href="https://qkunio.github.io/OpenSkyDive/">
    <img src="docs/assets/icon.svg" alt="OpenSkyDive" width="108" height="108">
  </a>
</p>

<h1 align="center">OpenSkyDive</h1>

<p align="center">
  Native macOS voice and live-vision desktop control powered by <strong>Gemini 4 Live</strong> and <strong>Gemini 4 Computer Use</strong> primitives.
</p>

<p align="center">
  <a href="https://qkunio.github.io/OpenSkyDive/"><strong>Interactive Showcase</strong></a>
  ·
  <a href="#quick-start"><strong>Quick Start</strong></a>
  ·
  <a href="#architecture"><strong>Architecture</strong></a>
  ·
  <a href="#primitives"><strong>Gemini 4 Primitives</strong></a>
</p>

---

## Controls at a Glance

| Input | Action | Visual Feedback |
|---|---|---|
| <kbd>⌃</kbd> + <kbd>Space</kbd> | Summon or hide floating capsule | Translucent top-center pill (`level = .screenSaver + 1`) |
| **Move mouse** | Instant human takeover | Ghost cursor dissolves, `✋ Yielded` toast pops, aura fades |
| <kbd>Esc</kbd> × 2 | Hard stop kill switch | Crimson edge flash + queued actions cancelled |
| <kbd>⏎</kbd> / <kbd>Esc</kbd> | Approve or deny risky action | Pulsing amber reticle + inline `[✓ ⏎]` / `[✕ Esc]` bar |

## Modes

| Mode | Capsule Icon | Tools Enabled (`contextUpdate`) | Behavior |
|---|---|---|---|
| **Act** | Pointer | 16 Desktop CU + 4 Overlay/HITL | Drives macOS via `CGEvent` with ghost cursor, click ripples, and keycap HUD |
| **Guide** | Target | `annotate_screen`, `clear_annotations` | Never clicks; draws glowing circles, curved arrows, spotlight dim-mask, and 1-3 word callouts |
| **Voice** | Waveform | `[]` (no pointer tools) | Full-duplex voice + live screen vision Q&A |

## Architecture

```mermaid
flowchart LR
  A["macOS Capture<br/>16kHz PCM · 1fps JPEG<br/>sharingType = .none"] --> B["Gemini 4 Live<br/>BidiGenerateContent<br/>contextUpdate"]
  B --> C["CU & Safety Router<br/>0..999 Grid · 7 Policies<br/>Multimodal toolResponse"]
  C --> D["Native macOS<br/>CGEvent 0x4F534456<br/>Click-through NSPanel"]
  D -. "Post-action JPEG<br/>+ Mouse Yield" .-> A
```

## Primitives

Normalized coordinate space: **`0..999`** (`(0, 0)` top-left to `(999, 999)` bottom-right), denormalized onto `CGDisplayBounds` logical points. Every call carries `intent`.

| Group | Canonical Gemini 4 Functions |
|---|---|
| **Desktop CU (`ENVIRONMENT_DESKTOP`)** | `click`, `double_click`, `triple_click`, `middle_click`, `right_click`, `mouse_down`, `mouse_up`, `move`, `type`, `drag_and_drop`, `wait`, `press_key`, `key_down`, `key_up`, `hotkey`, `scroll` |
| **Spatial Guide & HITL** | `annotate_screen` (`circle` / `arrow` / `box` / `spotlight`), `clear_annotations`, `request_confirmation`, `yield_to_user` |

## Quick Start

Requires **macOS 15+**, **Swift 6+**, and a **`GEMINI_API_KEY`**.

```bash
git clone https://github.com/qkunio/OpenSkyDive.git
cd OpenSkyDive
GEMINI_API_KEY="your_key" ./scripts/build-app.sh --run
```

On first launch, click any amber tile in the 4-tile hardware gate (**Screen**, **Control**, **Mic**, **Gemini Key**) to open the corresponding macOS System Settings pane or paste your key.

## License

MIT
