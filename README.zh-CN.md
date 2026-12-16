<p align="center">
  <a href="https://qkunio.github.io/OpenSkyDive/">
    <img src="docs/assets/icon.svg" alt="OpenSkyDive 六瓣珠光云朵光球图标" width="108" height="108">
  </a>
</p>

<h1 align="center">OpenSkyDive</h1>

<p align="center">
  <a href="README.md">English</a> · <strong>简体中文</strong>
</p>

<p align="center">
  看屏、开口，实时操控你的 Mac。基于 <strong>Gemini 4 Live</strong> 打造的开源原生 macOS 桌面协作者，具备真全双工语音、多屏自适应实时视觉与 Liquid Glass 空间标注能力。
</p>

<p align="center">
  <a href="https://qkunio.github.io/OpenSkyDive/"><strong>在线交互展示</strong></a>
  ·
  <a href="#快速开始"><strong>快速开始</strong></a>
  ·
  <a href="#核心特性对照"><strong>核心特性</strong></a>
  ·
  <a href="#系统架构"><strong>系统架构</strong></a>
  ·
  <a href="#工具与原语"><strong>工具原语</strong></a>
</p>

---

## 快捷键一览

| 快捷键 / 交互 | 功能 | 体验说明 |
|---|---|---|
| <kbd>⌃</kbd> + <kbd>Space</kbd> | 呼出 / 隐藏悬浮栏 | 在任意应用里一键呼出或最小化顶部 Liquid Glass 悬浮 HUD（支持自定义；若被输入法占用自动回退至 <kbd>⌥</kbd> + <kbd>Space</kbd>） |
| <kbd>⌃</kbd> + <kbd>⇧</kbd> + <kbd>D</kbd> / <kbd>⌘</kbd> + <kbd>D</kbd> | 语音开关 / 形态切换 | 全局语音快捷键（<kbd>⌃⇧D</kbd>，支持自定义）在任意应用可用；在 HUD 内按 <kbd>⌘D</kbd> 可在「说话或输入」栏与紧凑六瓣「云朵光球」间无缝切换 |
| <kbd>Tab</kbd> / <kbd>Esc</kbd> | 确认 / 取消敏感操作 | 光标悬停在发送、删除或提交按钮上方时，确认或取消原地安全气泡（`按 Tab 立即发送邮件`）；亦支持点击或终态语音说「好的 / 发吧」 |
| <kbd>Esc</kbd> × 2 | 立即停止任务 | 0.4 秒内连按两次 `Esc` 立刻中止当前执行，不退出应用 |
| **移动真实鼠标** | 即刻人工接管 | 独立后台线程 `CGEventTap` 立刻暂停代理指针并交还控制权，始终由你掌控 |

## 核心特性对照

| 能力模块 | OpenSkyDive 实现 |
|---|---|
| **三态 Liquid Glass 顶部悬浮 HUD** | 原汁原味复刻 OpenAI Skydive macOS 顶部三态悬浮栏：**待命（`操控这台 Mac` / `Control computer`）** ↔ **对话与输入（`说话或输入` / `Talk or type`）** ↔ **紧凑六瓣珠光云朵光球**，配磨砂状态药丸、4 柱实时波形、字幕条与可折叠记录/遥测抽屉 |
| **真全双工 Gemini 4 Live 实时语音** | 基于 `VoiceProcessingIO` 硬件回声消除（AEC）、50ms 有界 FIFO 队列流式传输（16kHz 上行 / 24kHz 下行）、50ms 播放抖动预缓冲、`<50ms` 本地抢话打断清槽、`CaptureHealthWatchdog` 自动恢复 VPIO/蓝牙 HFP 静默死流、无麦克风时自动降级为仅播报输出，并支持全双工实时聆听 / 按住说话与音频输入设备热切换 |
| **双输出模式** | 一键切换 **`卡片 + 全双工语音`** 与忠实复刻 Skydive 静音体验的 **`仅画面卡片`**（零回声） |
| **系统自适应磨砂卡片与空间标注** | 实时流式输出圆角悬浮卡片（带末尾圆点 `●`），默认自动适配 macOS 浅色/深色磨砂玻璃（同时保留口述改色放大如 `绿底`、`红字`、`黑色`、`放大`），内置 HUD 顶部避让区与卡片自动防重叠布局；支持手绘曲线箭头、高亮圆环/方框、绿色手绘 `✓` 勾选步骤清单、自由草图、AR 标签与无边框实时悬浮镜头（`open_camera_preview`） |
| **Skydive 专用指针与 `Keep focus` 自动归还焦点** | 可选 Skydive 专用虚拟指示指针或原生系统光标；配合非激活式 **`保持焦点`（`自动` / `始终保持` / `从不保持`）**，执行桌面操作前自动将焦点归还给目标应用 |
| **多屏自适应视觉与 6 个 macOS 原生快路径工具** | 多显示器 `ScreenCaptureKit` 实时采集，`SCContentFilter` 排除自身进程避免画面回环，感知像素差分门控过滤静态重复帧并直接复用 `SCStream` 画面；内置 **6 个原生 macOS 快路径工具**（`open_application`、`get_active_window_context`、剪贴板读写、AppleScript、快捷指令） |
| **仅终态转写生效的 HITL 安全确认** | 执行发送、删除、提交或支付等高风险操作前悬停并弹出原地 `[✓] 按 Tab 立即…` 确认气泡；语音确认严格要求终态转写（`isInterim == false`），杜绝中间流式碎片误触 |
| **双维度独立速度与完整偏好设置** | 独立调节 **操作速度**（`稳健` / `均衡` / `极速` 控制光标与键入节奏）与 **2 档模型速度**（`标准` `LOW` / `极速` `MINIMAL`），支持自定义全局快捷键、Gemini 音色、主动屏幕解说、空闲自动暂停、实时生效的 `自定义指令` 与 `重置记忆` |
| **中英自动跟随与 4 步首次启动引导** | 当 macOS 系统语言为 `zh*` 时自动展示简体中文界面，其余语言自动切换为英文（可通过 `OPENSKYDIVE_LANG=zh\|en` 覆盖）；4 步原生引导窗口支持一键连通性测试、屏幕录制快捷重启、可拖拽辅助功能图标助手与可选麦克风步骤，授权就绪后零后台轮询 CPU 占用 |

## 系统架构

```mermaid
flowchart LR
  A["macOS 实时采集<br/>16kHz VPIO 回声消除 · 看门狗<br/>多屏像素差分 ScreenCaptureKit"] --> B["Gemini 4 Live<br/>models/gemini-4-live<br/>有界 FIFO 全双工实时流"]
  B --> C["工具与安全路由<br/>0..999 网格 · 6 个原生工具<br/>仅终态生效 Tab 安全确认"]
  C --> D["macOS 原生输出<br/>24kHz 抖动缓冲语音播报<br/>Liquid Glass 卡片与 CGEvent"]
  D -. "SCStream 帧复用<br/><50ms 随时打断与鼠标接管" .-> A
```

## 工具与原语

所有屏幕坐标统一采用 **`0..999`** 归一化网格（左上角 `(0, 0)` 到右下角 `(999, 999)`），自动映射至当前活跃显示器的 `CGDisplayBounds` 逻辑屏幕点位。

| 工具分组 | 暴露给 Gemini 4 Live 的全部原语 |
|---|---|
| **Skydive 视觉标注、镜头与安全协同（12）** | `overlay_text_card`, `overlay_arrow`, `overlay_circle_highlight`, `overlay_checklist`, `overlay_check_item`, `overlay_sketch`, `overlay_badge_label`, `overlay_clear`, `open_camera_preview`, `close_camera_preview`, `request_confirmation`, `yield_to_user` |
| **macOS 原生快路径工具（6）** | `open_application`, `get_active_window_context`, `clipboard_get`, `clipboard_set`, `run_applescript`, `run_shortcut` |
| **桌面操控原语（16）** | `click`, `double_click`, `triple_click`, `middle_click`, `right_click`, `mouse_down`, `mouse_up`, `move`, `type`, `drag_and_drop`, `wait`, `press_key`, `key_down`, `key_up`, `hotkey`, `scroll` |

## 快速开始

环境要求：**macOS 15+**、**Swift 6+** 以及 **`GEMINI_API_KEY`**。

```bash
git clone https://github.com/qkunio/OpenSkyDive.git && cd OpenSkyDive && ./scripts/build-app.sh --run
```

首次启动时，**4 步引导窗口**将引导你粘贴 Gemini API 密钥（支持一键连线测试或自动检测终端 `GEMINI_API_KEY`）、开启 **屏幕录制** 与 **辅助功能** 权限，并可按需开启或跳过 **麦克风** 权限（跳过后自动以打字 + 仅播报语音模式运行）。

> **持久化开发者证书签名（重建应用不丢失 TCC 权限）：**`scripts/build-app.sh` 会自动检测钥匙串中的本地自签名代码签名证书 `"OpenSkyDive Dev"` 或有效的 `"Apple Development"` 证书（亦可通过 `--sign "<身份名>"` 或 `SIGN_IDENTITY=...` 指定），未找到时再回退为 ad-hoc `-` 签名。使用持久化证书签名后，重新构建 `dist/OpenSkyDive.app` 无需反复重新授予屏幕录制与辅助功能权限。

访问在线交互式网页体验完整功能：[https://qkunio.github.io/OpenSkyDive/](https://qkunio.github.io/OpenSkyDive/)（页面自动跟随浏览器/系统语言，并支持右上角 `中 / EN` 一键切换）。

## 开源协议

MIT
