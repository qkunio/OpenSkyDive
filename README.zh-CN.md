<p align="center">
  <a href="https://qkunio.github.io/OpenSkyDive/">
    <img src="docs/assets/icon.svg" alt="OpenSkyDive 七瓣云朵光球图标" width="108" height="108">
  </a>
</p>

<h1 align="center">OpenSkyDive</h1>

<p align="center">
  <a href="README.md">English</a> · <strong>简体中文</strong>
</p>

<p align="center">
  看屏、开口，实时操控你的 Mac。基于 <strong>Gemini 4 Live</strong> 与 <strong>Gemini 4 Computer Use</strong> 打造的开源原生 macOS 语音与实时视觉桌面助手。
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
| <kbd>⌃</kbd> + <kbd>Space</kbd> | 呼出 / 隐藏悬浮栏 | 在任意应用里一键呼出或最小化顶部悬浮 HUD |
| <kbd>⌘</kbd> + <kbd>D</kbd> | 语音 / 输入切换 | 在「说话或输入指令…」悬浮栏与紧凑 7 瓣「云朵光球」语音形态间无缝切换 |
| <kbd>Tab</kbd> | 确认敏感操作 | 光标悬停在发送、删除或提交按钮上方时，按 `Tab` 立即确认原地深色气泡（如 `按 Tab 立即发送邮件`） |
| <kbd>Esc</kbd> × 2 | 立即停止任务 | 1 秒内连按两次 `Esc` 立刻中止当前执行，不退出应用 |
| **移动真实鼠标** | 即刻人工接管 | 只要你移动物理鼠标，代理立刻暂停并交还控制权 |

## 核心特性对照

| 能力模块 | OpenSkyDive 实现 |
|---|---|
| **自动跟随系统语言** | 当 macOS 系统语言为 `zh*` 时自动展示简体中文界面与权限文案，其余语言自动切换为英文（支持环境变量 `OPENSKYDIVE_LANG=zh|en` 手动指定） |
| **双形态顶部悬浮 HUD** | 可水平拖拽的「说话或输入指令…」磨砂玻璃栏 + 标志性 7 瓣发光云朵光球与 `[聆听中 ●■]` 紧凑语音药丸 |
| **流式悬浮卡片与实时改色** | 在目标界面旁实时输出圆角悬浮卡片（带末尾圆点 `●`），支持口述或输入实时改色放大（`绿底`、`红字`、`放大`），悬停卡片左上角 `×` 即可单独关闭 |
| **屏幕引导、清单与手绘草图** | 手绘风格指向箭头、圆圈/方框高亮、带绿色手绘 `✓` 勾选动画的步骤清单、实时自由草图与 AR 标签 |
| **原地上下文安全确认** | 执行发送、删除或支付等高风险操作前，原生光标悬停在目标按钮上并弹出深色气泡 `[✓] 按 Tab 立即发送邮件`（支持按 `Tab`、点击或语音说「好的 / 发吧」确认） |
| **实时悬浮镜头预览** | 无边框圆角悬浮摄像头窗口（`open_camera_preview`），对着镜头举起手写笔记或食谱即可流式传给 Gemini 4 Live 识别 |
| **4 步首次启动引导** | 原生 macOS 引导窗口一步步完成 **1. Gemini 密钥**、**2. 屏幕录制**、**3. 辅助功能**（内置可拖拽应用图标助手）与 **4. 麦克风（可选）** |
| **完整偏好设置面板** | `操作速度`（`稳健` / `均衡` / `极速`）、`模型速度`（`标准` / `极速` / `原生 CU`）、`回复方式`（`卡片 + 语音` / `仅画面卡片`）以及实时生效的 `自定义指令` |
| **完整 macOS 入口体验** | 专属程序坞 Dock 图标（`LSUIElement = false`，右键支持快捷菜单）、菜单栏单色云朵光球图标与全局快捷键 |

## 系统架构

```mermaid
flowchart LR
  A["macOS 实时采集<br/>16kHz 语音 · 连续画面帧<br/>SCContentFilter 进程排除"] --> B["Gemini 4 Live<br/>models/gemini-4-live<br/>BidiGenerateContent"]
  B --> C["工具与安全路由<br/>0..999 网格 · Tab 确认<br/>多模态 toolResponse"]
  C --> D["macOS 原生输出<br/>CGEvent 0x4F534456<br/>悬浮卡片与空间标注"]
  D -. "操作后实况帧<br/>+ 物理鼠标接管" .-> A
```

## 工具与原语

所有屏幕坐标统一采用 **`0..999`** 归一化网格（左上角 `(0, 0)` 到右下角 `(999, 999)`），自动映射至 `CGDisplayBounds` 逻辑屏幕点位。

| 工具分组 | 暴露给 Gemini 4 Live 的全部原语 |
|---|---|
| **Skydive 视觉标注、镜头与协同** | `overlay_text_card`, `overlay_arrow`, `overlay_circle_highlight`, `overlay_checklist`, `overlay_check_item`, `overlay_sketch`, `overlay_badge_label`, `overlay_clear`, `open_camera_preview`, `close_camera_preview`, `request_confirmation`, `yield_to_user` |
| **Gemini 4 `ENVIRONMENT_DESKTOP`** | `click`, `double_click`, `triple_click`, `middle_click`, `right_click`, `mouse_down`, `mouse_up`, `move`, `type`, `drag_and_drop`, `wait`, `press_key`, `key_down`, `key_up`, `hotkey`, `scroll` |

## 快速开始

环境要求：**macOS 15+**、**Swift 6+** 以及 **`GEMINI_API_KEY`**。

```bash
git clone https://github.com/qkunio/OpenSkyDive.git && cd OpenSkyDive && ./scripts/build-app.sh --run
```

首次启动时，**4 步引导窗口**将引导你粘贴 Gemini API 密钥（若终端已设置 `GEMINI_API_KEY` 会自动检测）、开启 **屏幕录制** 与 **辅助功能** 权限，并可按需开启或跳过 **麦克风** 权限。

访问在线交互式网页体验完整功能：[https://qkunio.github.io/OpenSkyDive/](https://qkunio.github.io/OpenSkyDive/)（页面同样自动跟随浏览器/系统语言，并支持右上角 `中 / EN` 一键切换）。

## 开源协议

MIT
