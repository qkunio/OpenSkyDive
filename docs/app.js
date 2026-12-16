(function () {
  'use strict';

  /* ========================================================================
     Bilingual Dictionary (Simplified Chinese zh-CN + English en)
     Follows system/browser language automatically, with 中 / EN override
     ======================================================================== */
  var I18N = {
    en: {
      pageTitle: 'OpenSkyDive: Control Your Mac by Voice or Text',
      'nav.how': 'How it works',
      'nav.studio': 'Studio',
      'nav.install': 'Install',
      'hero.h1': 'Use your Mac at the speed of thought.',
      'hero.sub': 'Talk or type from anywhere. OpenSkyDive pairs full-duplex Gemini 4 Live audio with adaptive multi-display vision, Liquid Glass guides, and native Mac control.',
      'hero.cta': 'Install for macOS',
      'tab.guide': 'Guide & Style',
      'tab.checklist': 'Checklist',
      'tab.confirm': 'Tab Confirm',
      'tab.voice': 'Voice & Yield',
      'menu.file': 'File',
      'menu.edit': 'Edit',
      'menu.layer': 'Layer',
      'menu.view': 'View',
      'hud.placeholder': 'Talk or type',
      'hud.resume': 'Resume',
      'hud.actionSpeed': 'Action speed',
      'hud.modelSpeed': 'Model speed',
      'speed.deliberate': 'Deliberate',
      'speed.balanced': 'Balanced',
      'speed.fast': 'Fast',
      'model.default': 'Default',
      'model.fastest': 'Fastest',
      'hud.switchToOrb': 'Switch to Voice Orb (⌘D)',
      'hud.switchToBar': 'Switch to Talk or type (⌘D)',
      'hud.clearDrawings': 'Clear screen drawings',
      'hud.minimizedHint': 'OpenSkyDive minimized · Click or press ⌃Space to open',
      'hud.listening': 'Listening',
      'hud.stopped': 'Stopped',
      'hud.pausedYield': 'Paused · you have control',
      'hud.cleared': 'Cleared screen drawings',
      'hud.dismissed': 'Dismissed guide card',
      'hud.updatedCard': 'Updated floating card',
      'style.white': 'White',
      'style.green': 'Green',
      'style.red': 'Red',
      'style.bigger': 'Bigger',
      'ps.layers': 'Layers',
      'ps.layerMask': 'Branch Mask',
      'ps.layerBg': 'Background',
      'guide.cardText': '1. Quick Selection (W) is highlighted. Drag across the branch to mask it.',
      'guide.statusDefault': 'Showing Quick Selection',
      'guide.statusGreen': 'Changed background to green',
      'guide.statusRed': 'Updated text and arrow to red',
      'guide.statusBigger': 'Resized guide card',
      'guide.restore': 'Show guide card again',
      'ai.title': 'swiss_railway_clock.ai · Vector Artboard',
      'common.replay': 'Replay',
      'common.reset': 'Reset',
      'common.close': 'Close',
      'chk.title': 'Swiss Railway Clock',
      'chk.step1': 'Draw outer dial & 12 hour markers',
      'chk.step2': 'Add bold hour & minute hands',
      'chk.step3': 'Place red lollipop second hand',
      'chk.statusStart': 'Build the Swiss clock',
      'chk.status1': 'Drawing outer dial & ticks',
      'chk.status2': 'Adding hour & minute hands',
      'chk.statusDone': 'All 3 clock steps complete',
      'chk.restore': 'Show checklist again',
      'mail.app': 'Mail',
      'mail.winTitle': 'New Message · Mail',
      'mail.to': 'To:',
      'mail.subject': 'Subject:',
      'mail.subjectVal': 'Q4 Launch Notes',
      'mail.body': 'Hi team, the final icons and release checklist are ready in the shared folder. Let me know if anything looks off before we publish at 4 PM.',
      'mail.tabPrompt': 'Tab to send email now',
      'mail.send': 'Send',
      'mail.sentBtn': 'Sent ✓',
      'mail.notePending': 'Press Tab, click the popover, or press Esc to cancel.',
      'mail.noteSent': 'Email sent to design-team@acme.dev.',
      'mail.noteCancelled': 'Cancelled safely. Draft kept open.',
      'mail.statusPending': 'Waiting for Tab to send',
      'mail.statusSent': 'Email sent',
      'mail.statusCancelled': 'Cancelled · draft kept',
      'inbox.title': 'Inbox · 2 Unread',
      'inbox.s1': 'Maya Lin',
      'inbox.m1': 'Design review moved to 3:30 PM',
      'inbox.s2': 'ANA Airlines',
      'inbox.m2': 'Check-in open for SFO → NRT',
      'inbox.s3': 'Build Bot',
      'inbox.t3': 'Yesterday',
      'inbox.m3': 'OpenSkyDive release signed',
      'voice.card1': 'Design review moved to 3:30 PM. Maya attached the final icons.',
      'voice.card2': 'Flight SFO to NRT check-in is open. Seat 14A is confirmed.',
      'voice.statusSummarizing': 'Summarizing unread mail',
      'voice.yieldHint': 'Move your mouse inside the desktop to pause and take over.',
      'voice.yieldedHint': 'Paused immediately when you moved the mouse. Click Resume in the top pill.',
      's2.h2': 'Continuous live video, not turn-by-turn screenshots',
      's2.sub': 'Traditional computer use pauses between static captures. OpenSkyDive streams adaptive pixel-diff video and full-duplex AEC audio to Gemini 4 Live for instant guides and actions.',
      's2.legacyTitle': 'Previous computer use',
      's2.legacyNote': 'Stepped screenshots · ~4.5s per turn',
      's2.stepShot': 'Screenshot',
      's2.wait': 'Wait',
      's2.think': 'Think',
      's2.oneClick': '1 Click',
      's2.act': 'Act',
      's2.liveNote': 'Full-duplex VPIO AEC · Pixel-diff vision · <50ms barge-in',
      's2.liveVideo': 'Live Video',
      's2.liveAudio': 'Live Audio',
      's2.bidiSub': 'FIFO Bidi stream',
      's2.outAction': 'Actions & Native Tools',
      's2.outCard': 'Adaptive Glass Cards',
      'proto.capture': 'Live Capture',
      'proto.setup': 'Gemini 4 Live Setup',
      'proto.router': 'Tool & Safety Router',
      'proto.output': 'Native macOS Output',
      'proto.hint': 'Click any stage to inspect the wire JSON',
      's3.h2': 'Every overlay and desktop action, testable live',
      's3.sub': 'Pick a tool below or click anywhere on the normalized 0..999 screen grid to see how OpenSkyDive renders guides and executes macOS actions.',
      's3.groupOverlays': 'Skydive Visual Overlays',
      's3.groupDesktop': 'Desktop Control & Native macOS',
      's3.atomicPrefix': 'Also includes native macOS & atomic primitives:',
      'studio.winTitle': 'Notes · Project Brief',
      'studio.publishBtn': 'Publish',
      'studio.runAgain': 'Run again',
      'studio.cardMsg': 'Click Publish when ready',
      'studio.chkTitle': 'Publish Checklist',
      'studio.chk1': 'Review heading',
      'studio.chk2': 'Attach preview icon',
      'studio.chk3': 'Confirm Publish',
      'studio.badgeText': 'Luke 2 · Ryan 0',
      'studio.camTitle': "Aunt Bea's Brownies",
      'studio.camLines': '1 cup cocoa · 2 eggs<br>Bake 25m at 350°F',
      'studio.camCaption': 'Floating Camera Preview · Reading note',
      'studio.tabPrompt': 'Tab to publish note now',
      'studio.ctxMenu': 'Copy · Rename · Share',
      'studio.typeSample': '"Q4 Launch Notes|"',
      'studio.waitSample': 'Waiting 1.0s · Watching live video',
      'studio.openAppSample': 'Opened Notes.app · 18ms fast-path',
      'studio.ctxSample': 'App: Notes · Window: Project Brief',
      's4.h2': 'Native shortcuts and guided setup',
      's4.sub': 'Built in Swift 6 for macOS 15+ with zero background daemons. Supports persistent developer-certificate signing so macOS TCC permissions survive rebuilds.',
      'sc.openTitle': 'Open or hide',
      'sc.openDesc': 'Summon or minimize the Liquid Glass HUD (falls back to ⌥Space if claimed by IME).',
      'sc.voiceTitle': 'Voice or type',
      'sc.voiceDesc': 'Toggle full-duplex voice globally (⌘D in HUD flips Cloud-Orb & Talk or type).',
      'sc.tabTitle': 'Approve action',
      'sc.tabDesc': 'Confirm hovered Send, Delete, or Submit actions (or finalized spoken confirmation).',
      'sc.stopTitle': 'Stop task',
      'sc.stopDesc': 'Halt the active run immediately without quitting.',
      'install.cloneRun': 'Clone & Run',
      'install.buildOnly': 'Build .app only',
      'install.signed': 'Persistent Sign',
      'install.copy': 'Copy',
      'install.copied': 'Copied ✓',
      'onb.chromeTitle': 'First-Launch Setup Preview',
      'onb.heading': 'Meet OpenSkyDive',
      'onb.sub': 'Four quick steps on first launch. Click any step to preview the checklist.',
      'onb.s1Title': 'Gemini Key',
      'onb.s1Desc': 'Paste your key with 1-click live test or auto-detect GEMINI_API_KEY.',
      'onb.s2Title': 'Screen',
      'onb.s2Desc': 'Lets OpenSkyDive see your active apps live.',
      'onb.s3Title': 'Accessibility',
      'onb.s3Desc': 'Allows pointer clicks, scrolling, and typing with a draggable Dock icon helper.',
      'onb.s4Title': 'Mic (Optional)',
      'onb.s4Desc': 'Full-duplex VPIO AEC voice, or skip to start in typing + output-only mode.',
      'onb.shortcutLabel': 'Shortcut:',
      'onb.startBtn': 'Start OpenSkyDive',
      'onb.launchedBtn': 'OpenSkyDive Launched ✓',
      'onb.allReady': 'All 4 steps ready',
      'onb.progressSuffix': ' of 4 steps checked',
      'onb.keyDone': 'Verified ✓',
      'onb.keyTodo': 'Add key',
      'onb.screenDone': 'Ready ✓',
      'onb.screenTodo': 'Open Settings',
      'onb.axDone': 'Ready ✓',
      'onb.axTodo': 'Grant access',
      'onb.micDone': 'Ready ✓',
      'onb.micTodo': 'Allow or Skip',
      'footer.meta': 'OpenSkyDive · MIT License · macOS 15+ · Powered by Gemini 4 Live'
    },
    zh: {
      pageTitle: 'OpenSkyDive：看屏、开口，实时操控你的 Mac',
      'nav.how': '工作原理',
      'nav.studio': '能力演练',
      'nav.install': '快速安装',
      'hero.h1': '看屏、开口，实时操控你的 Mac。',
      'hero.sub': '真全双工 Gemini 4 Live 语音与多屏自适应视觉，原生 Liquid Glass 悬浮标注与 macOS 桌面快路径操控。',
      'hero.cta': 'macOS 立即安装',
      'tab.guide': '标注与改色',
      'tab.checklist': '步骤清单',
      'tab.confirm': 'Tab 确认',
      'tab.voice': '语音与接管',
      'menu.file': '文件',
      'menu.edit': '编辑',
      'menu.layer': '图层',
      'menu.view': '视图',
      'hud.placeholder': '说话或输入指令…',
      'hud.resume': '继续',
      'hud.actionSpeed': '操作速度',
      'hud.modelSpeed': '模型速度',
      'speed.deliberate': '稳健',
      'speed.balanced': '均衡',
      'speed.fast': '极速',
      'model.default': '标准',
      'model.fastest': '极速',
      'hud.switchToOrb': '切换至语音云球 (⌘D)',
      'hud.switchToBar': '切换至输入栏 (⌘D)',
      'hud.clearDrawings': '清除屏幕标注',
      'hud.minimizedHint': 'OpenSkyDive 已最小化 · 点击或按 ⌃Space 呼出',
      'hud.listening': '聆听中',
      'hud.stopped': '已停止',
      'hud.pausedYield': '已暂停 · 你正在控制',
      'hud.cleared': '已清除屏幕标注',
      'hud.dismissed': '已关闭悬浮卡片',
      'hud.updatedCard': '已更新悬浮卡片',
      'style.white': '白底',
      'style.green': '绿底',
      'style.red': '红字',
      'style.bigger': '放大',
      'ps.layers': '图层',
      'ps.layerMask': '前景樱花蒙版',
      'ps.layerBg': '背景图层',
      'guide.cardText': '1. 左侧工具栏已高亮「快速选择 (W)」，点击即可选中前景樱花。',
      'guide.statusDefault': '正在引导快速选择工具',
      'guide.statusGreen': '已将指导卡与箭头改为绿底',
      'guide.statusRed': '已将指导文字与箭头改为红色',
      'guide.statusBigger': '已放大悬浮指导卡',
      'guide.restore': '重新显示指导卡',
      'ai.title': '瑞士铁路时钟.ai · 矢量画板',
      'common.replay': '重播',
      'common.reset': '重置',
      'common.close': '收起',
      'chk.title': '瑞士铁路时钟',
      'chk.step1': '绘制极简表盘与 12 刻度',
      'chk.step2': '添加粗体时针与分针',
      'chk.step3': '添加红点秒针并走时',
      'chk.statusStart': '正在绘制瑞士铁路时钟',
      'chk.status1': '绘制极简表盘与刻度',
      'chk.status2': '添加粗体时针与分针',
      'chk.statusDone': '3 项时钟步骤已全部完成',
      'chk.restore': '重新显示步骤清单',
      'mail.app': '邮件',
      'mail.winTitle': '新邮件 · 苹果邮件',
      'mail.to': '收件人：',
      'mail.subject': '主题：',
      'mail.subjectVal': 'Q4 发布说明确认',
      'mail.body': '大家好，最终版图标和发布检查清单已经放到共享目录。如果 16:00 发布前没有其他修改意见，我就直接发出。',
      'mail.tabPrompt': '按 Tab 立即发送邮件',
      'mail.send': '发送',
      'mail.sentBtn': '已发送 ✓',
      'mail.notePending': '按键盘 Tab、点击气泡确认发送，或按 Esc 取消。',
      'mail.noteSent': '邮件已发送至 design-team@acme.dev。',
      'mail.noteCancelled': '已安全取消，草稿保留在当前窗口。',
      'mail.statusPending': '等待按 Tab 确认发送',
      'mail.statusSent': '邮件已发送',
      'mail.statusCancelled': '已取消 · 草稿已保留',
      'inbox.title': '收件箱 · 2 封未读',
      'inbox.s1': '林美雅',
      'inbox.m1': '设计评审改至下午 3:30',
      'inbox.s2': '全日空航空',
      'inbox.m2': 'SFO → NRT 航班已开放值机',
      'inbox.s3': '构建机器人',
      'inbox.t3': '昨天',
      'inbox.m3': 'OpenSkyDive 正式版已完成签名',
      'voice.card1': '设计评审已改至下午 3:30，林美雅在附件里放了最终版图标。',
      'voice.card2': 'SFO 飞往 NRT 航班现已开放值机，14A 座位已确认。',
      'voice.statusSummarizing': '正在汇总未读邮件',
      'voice.yieldHint': '将真实鼠标移入桌面区域，立即暂停并接管控制权。',
      'voice.yieldedHint': '检测到你的鼠标移动，已立即交还控制权。点击顶部「继续」可恢复。',
      's2.h2': '一条全双工流，从画面直达动作',
      's2.sub': '传统逐帧截图代理每一步都要停下等待。OpenSkyDive 将多屏像素差分视频与全双工 AEC 语音实时传给 Gemini 4 Live，即时给出标注与操控。',
      's2.legacyTitle': '传统逐帧截图代理',
      's2.legacyNote': '停顿截图 · 每步约 4.5 秒',
      's2.stepShot': '静态截图',
      's2.wait': '等待',
      's2.think': '单步思考',
      's2.oneClick': '单次点击',
      's2.act': '执行',
      's2.liveNote': 'VPIO 硬件回声消除 · 像素差分视觉 · <50ms 抢话打断',
      's2.liveVideo': '实时视频',
      's2.liveAudio': '实时语音',
      's2.bidiSub': 'FIFO 全双工实时流',
      's2.outAction': '桌面动作与原生工具',
      's2.outCard': '自适应磨砂玻璃卡片',
      'proto.capture': '实时采集',
      'proto.setup': 'Gemini 4 Live 初始化',
      'proto.router': '工具与安全路由',
      'proto.output': 'macOS 原生输出',
      'proto.hint': '点击任意阶段展开查看真实线协议 JSON',
      's3.h2': '每一项屏幕标注与桌面原语，点一下就能试',
      's3.sub': '选择左侧任意工具，或直接点击右侧 0..999 归一化屏幕网格，实时查看 OpenSkyDive 的标注渲染与动作执行。',
      's3.groupOverlays': 'Skydive 视觉标注与镜头',
      's3.groupDesktop': '桌面操控与 macOS 原生工具',
      's3.atomicPrefix': '同时内置原生快路径与原子级原语：',
      'studio.winTitle': '备忘录 · 项目发布稿',
      'studio.publishBtn': '发布',
      'studio.runAgain': '再演练一次',
      'studio.cardMsg': '核对无误后点击「发布」',
      'studio.chkTitle': '发布前清单',
      'studio.chk1': '核对主标题文案',
      'studio.chk2': '确认云朵图标已更新',
      'studio.chk3': '按 Tab 确认发布',
      'studio.badgeText': '卢克 2 · 瑞安 0',
      'studio.camTitle': '手写布朗尼食谱',
      'studio.camLines': '可可粉 1 杯 · 鸡蛋 2 个<br>175°C 烘烤 25 分钟',
      'studio.camCaption': '实时悬浮镜头 · 正在识别手写纸条',
      'studio.tabPrompt': '按 Tab 立即发布备忘录',
      'studio.ctxMenu': '拷贝 · 重命名 · 共享',
      'studio.typeSample': '「Q4 发布说明确认|」',
      'studio.waitSample': '等待 1.0 秒 · 持续观察画面',
      'studio.openAppSample': '已直接唤起备忘录 · 18ms 快路径',
      'studio.ctxSample': '应用：备忘录 · 窗口：项目发布稿',
      's4.h2': '原生 macOS 快捷键，一条命令上手',
      's4.sub': '纯 Swift 6 打造，原生支持 macOS 15+，零后台守护进程。支持持久化开发者证书签名，重建后自动保留 TCC 权限。',
      'sc.openTitle': '呼出 / 隐藏',
      'sc.openDesc': '在任意应用里呼出或收起 Liquid Glass 悬浮栏（输入法占用时自动回退 ⌥Space）。',
      'sc.voiceTitle': '语音 / 输入',
      'sc.voiceDesc': '全局切换全双工语音（HUD 内按 ⌘D 切换六瓣云球与输入栏）。',
      'sc.tabTitle': '确认敏感操作',
      'sc.tabDesc': '悬停发送、删除或提交按钮时一键确认（语音仅终态转写生效）。',
      'sc.stopTitle': '立即停止任务',
      'sc.stopDesc': '连按两次 Esc 立刻中止当前操作，不退出应用。',
      'install.cloneRun': '克隆并运行',
      'install.buildOnly': '仅构建 .app',
      'install.signed': '持久化签名',
      'install.copy': '复制',
      'install.copied': '已复制 ✓',
      'onb.chromeTitle': '首次启动引导预览',
      'onb.heading': '你好，OpenSkyDive',
      'onb.sub': '首次打开仅需 4 步引导。点击任意步骤体验就绪检查状态。',
      'onb.s1Title': 'Gemini 密钥',
      'onb.s1Desc': '粘贴 API 密钥支持一键连线测试，或自动读取 GEMINI_API_KEY。',
      'onb.s2Title': '屏幕录制',
      'onb.s2Desc': '允许 OpenSkyDive 实时查看当前窗口以定位控件。',
      'onb.s3Title': '辅助功能',
      'onb.s3Desc': '允许执行点击、滚动与键入，内置可拖拽应用图标助手。',
      'onb.s4Title': '麦克风（可选）',
      'onb.s4Desc': 'VPIO 硬件回声消除全双工语音；跳过则以打字 + 仅播报模式启动。',
      'onb.shortcutLabel': '全局快捷键：',
      'onb.startBtn': '开始使用 OpenSkyDive',
      'onb.launchedBtn': 'OpenSkyDive 已启动 ✓',
      'onb.allReady': '4 项引导已全部就绪',
      'onb.progressSuffix': ' / 4 项已完成',
      'onb.keyDone': '已验证 ✓',
      'onb.keyTodo': '填入密钥',
      'onb.screenDone': '已开启 ✓',
      'onb.screenTodo': '前往设置',
      'onb.axDone': '已开启 ✓',
      'onb.axTodo': '授权控制',
      'onb.micDone': '已就绪 ✓',
      'onb.micTodo': '允许或跳过',
      'footer.meta': 'OpenSkyDive · MIT 开源协议 · macOS 15+ · 由 Gemini 4 Live 驱动'
    }
  };

  var currentLang = document.documentElement.getAttribute('data-lang') === 'zh' ? 'zh' : 'en';

  function t(key) {
    return (I18N[currentLang] && I18N[currentLang][key]) || I18N.en[key] || key;
  }

  /* ========================================================================
     Header Scroll Separation, Theme Toggle & 中 / EN Switcher
     ======================================================================== */
  var header = document.getElementById('site-header');
  var themeToggle = document.getElementById('theme-toggle');
  var langToggle = document.getElementById('lang-toggle');

  function syncHeaderScroll() {
    if (!header) return;
    if (window.scrollY > 12) {
      header.classList.add('is-scrolled');
    } else {
      header.classList.remove('is-scrolled');
    }
  }
  syncHeaderScroll();
  window.addEventListener('scroll', syncHeaderScroll, { passive: true });

  if (themeToggle) {
    themeToggle.addEventListener('click', function () {
      var html = document.documentElement;
      var next = html.getAttribute('data-theme') === 'dark' ? 'light' : 'dark';
      html.setAttribute('data-theme', next);
      try {
        localStorage.setItem('osd-theme', next);
      } catch (e) {}
    });
  }

  /* ========================================================================
     SECTION 1: REAL OPENSKYDIVE DUAL-MODE HUD & 4 AUTHENTIC SCENARIOS
     ======================================================================== */
  var macStage = document.getElementById('mac-stage');
  var stageDesktop = document.getElementById('stage-desktop');
  var stageAppName = document.getElementById('stage-app-name');
  var stageCursor = document.getElementById('stage-cursor');

  var hudAnchor = document.getElementById('hud-anchor');
  var hudBarWrap = document.getElementById('hud-bar-wrap');
  var hudOrbWrap = document.getElementById('hud-orb-wrap');
  var hudInputForm = document.getElementById('hud-input-form');
  var hudInput = document.getElementById('hud-input');
  var hudSubpillText = document.getElementById('hud-subpill-text');
  var hudSubpillResume = document.getElementById('hud-subpill-resume');
  var hudOrbStatusText = document.getElementById('hud-orb-status-text');
  var hudPillResumeBtn = document.getElementById('hud-pill-resume-btn');
  var hudBigOrbUse = document.querySelector('.hud-big-orb-use');
  var hudMenuPopover = document.getElementById('hud-menu-popover');
  var hudMoreBtn = document.getElementById('hud-more-btn');
  var hudRestoreBtn = document.getElementById('hud-restore-btn');

  var scenarioTabs = Array.prototype.slice.call(document.querySelectorAll('.scenario-tab'));
  var scenes = {
    guide: document.getElementById('scene-guide'),
    checklist: document.getElementById('scene-checklist'),
    confirm: document.getElementById('scene-confirm'),
    voice: document.getElementById('scene-voice')
  };

  var guideCard = document.getElementById('guide-card');
  var guideCardTyped = document.getElementById('guide-card-typed');
  var guideStreamDot = document.getElementById('guide-stream-dot');
  var guideResizeMarquee = document.getElementById('guide-resize-marquee');
  var guideArrowSvg = document.getElementById('guide-arrow-svg');
  var guideArrowShaft = document.getElementById('guide-arrow-shaft');
  var guideArrowHead = document.getElementById('guide-arrow-head');
  var guideRestoreBtn = document.getElementById('guide-restore-btn');
  var stylePills = Array.prototype.slice.call(document.querySelectorAll('.style-pill'));

  var checklistCard = document.getElementById('checklist-card');
  var checklistRestoreBtn = document.getElementById('checklist-restore-btn');
  var checklistItems = Array.prototype.slice.call(document.querySelectorAll('.checklist-item'));
  var clockSteps = [
    document.getElementById('clock-step-1'),
    document.getElementById('clock-step-2'),
    document.getElementById('clock-step-3')
  ];

  var tabPopover = document.getElementById('tab-popover');
  var tabPopoverApprove = document.getElementById('tab-popover-approve');
  var tabPopoverCancel = document.getElementById('tab-popover-cancel');
  var mailSendBtn = document.getElementById('mail-send-btn');
  var mailStatusNote = document.getElementById('mail-status-note');

  var voiceCard1 = document.getElementById('voice-card-1');
  var voiceCard2 = document.getElementById('voice-card-2');
  var voiceCard1Text = document.getElementById('voice-card-1-text');
  var voiceCard2Text = document.getElementById('voice-card-2-text');
  var voiceDot1 = document.getElementById('voice-dot-1');
  var voiceDot2 = document.getElementById('voice-dot-2');
  var yieldHint = document.getElementById('yield-hint');

  var state = {
    scenario: 'guide',
    hudMode: 'bar',
    hudState: 'working',
    minimized: false,
    actionSpeed: 'balanced',
    modelSpeed: 'fastest',
    confirmState: 'pending',
    guideStyle: 'white',
    voiceYieldArmed: false,
    timers: []
  };

  var SPEED_MULT = {
    deliberate: 1.55,
    balanced: 1.0,
    fast: 0.52
  };

  function clearStageTimers() {
    while (state.timers.length) {
      clearTimeout(state.timers.pop());
    }
  }

  function scheduleStage(fn, ms) {
    var scaled = Math.max(36, Math.round(ms * SPEED_MULT[state.actionSpeed]));
    var id = setTimeout(fn, scaled);
    state.timers.push(id);
    return id;
  }

  function setCursor(xPct, yPct, visible) {
    if (!stageCursor || !stageDesktop) return;
    if (!visible) {
      stageCursor.classList.remove('is-visible');
      return;
    }
    var rect = stageDesktop.getBoundingClientRect();
    var px = Math.round((xPct / 100) * rect.width);
    var py = Math.round((yPct / 100) * rect.height);
    stageCursor.style.transitionDuration = Math.round(480 * SPEED_MULT[state.actionSpeed]) + 'ms';
    stageCursor.style.transform = 'translate(' + px + 'px, ' + py + 'px)';
    stageCursor.classList.add('is-visible');
  }

  function setHudLabel(text, showResume) {
    if (hudSubpillText) hudSubpillText.textContent = text;
    if (hudOrbStatusText) hudOrbStatusText.textContent = text;
    if (hudSubpillResume) hudSubpillResume.hidden = !showResume;
    if (hudPillResumeBtn) hudPillResumeBtn.hidden = !showResume;
  }

  function setHudState(nextState) {
    state.hudState = nextState;
    if (macStage) macStage.setAttribute('data-hud-state', nextState);
    if (hudBigOrbUse) {
      var fill = nextState === 'paused' ? 'url(#orb-grad-paused)' : 'url(#orb-grad-live)';
      hudBigOrbUse.setAttribute('fill', fill);
    }
  }

  function syncMenuSwitchLabel() {
    var menuSwitch = document.getElementById('hud-menu-switch-mode');
    if (menuSwitch) {
      menuSwitch.textContent = state.hudMode === 'bar' ? t('hud.switchToOrb') : t('hud.switchToBar');
    }
  }

  function setHudMode(mode, focusInput) {
    state.hudMode = mode;
    if (macStage) macStage.setAttribute('data-hud-mode', mode);
    if (hudBarWrap) hudBarWrap.hidden = mode !== 'bar';
    if (hudOrbWrap) hudOrbWrap.hidden = mode !== 'orb';
    syncMenuSwitchLabel();
    if (hudMenuPopover) {
      hudMenuPopover.hidden = true;
      if (hudMoreBtn) hudMoreBtn.setAttribute('aria-expanded', 'false');
    }
    if (mode === 'bar' && focusInput && hudInput) {
      hudInput.focus();
    }
  }

  function setMinimized(flag) {
    state.minimized = flag;
    if (hudAnchor) hudAnchor.classList.toggle('is-minimized', flag);
    if (hudRestoreBtn) hudRestoreBtn.hidden = !flag;
    if (hudMenuPopover) hudMenuPopover.hidden = true;
  }

  function streamText(targetEl, dotEl, fullText, onDone) {
    if (!targetEl) return;
    if (dotEl) dotEl.classList.remove('is-done');
    var idx = 0;
    var stepSize = currentLang === 'zh' ? 3 : 5;
    targetEl.textContent = '';

    function step() {
      idx += stepSize;
      if (idx >= fullText.length) {
        targetEl.textContent = fullText;
        if (dotEl) {
          scheduleStage(function () {
            dotEl.classList.add('is-done');
          }, 500);
        }
        if (onDone) onDone();
        return;
      }
      targetEl.textContent = fullText.slice(0, idx);
      scheduleStage(step, 22);
    }
    step();
  }

  /* ---- Scenario 1: Guide & Style ---- */
  function applyGuideStyle(styleName, customText) {
    if (!guideCard) return;
    state.guideStyle = styleName;
    guideCard.hidden = false;
    if (guideArrowSvg) guideArrowSvg.hidden = false;
    if (guideRestoreBtn) guideRestoreBtn.hidden = true;

    guideCard.setAttribute('data-style', styleName);
    stylePills.forEach(function (btn) {
      btn.classList.toggle('is-active', btn.getAttribute('data-card-style') === styleName);
    });

    var arrowColor = '#FFFFFF';
    var label = t('guide.statusDefault');
    if (styleName === 'green') {
      arrowColor = '#34C759';
      label = t('guide.statusGreen');
    } else if (styleName === 'red') {
      arrowColor = '#EF4444';
      label = t('guide.statusRed');
    } else if (styleName === 'bigger') {
      arrowColor = '#FFFFFF';
      label = t('guide.statusBigger');
    }

    if (guideArrowShaft) guideArrowShaft.setAttribute('stroke', arrowColor);
    if (guideArrowHead) guideArrowHead.setAttribute('stroke', arrowColor);

    if (guideResizeMarquee) {
      guideResizeMarquee.classList.toggle('is-active', styleName === 'bigger');
      if (styleName === 'bigger') {
        scheduleStage(function () {
          guideResizeMarquee.classList.remove('is-active');
        }, 1600);
      }
    }

    if (customText) {
      streamText(guideCardTyped, guideStreamDot, customText);
    } else if (guideStreamDot) {
      guideStreamDot.classList.remove('is-done');
      scheduleStage(function () {
        guideStreamDot.classList.add('is-done');
      }, 650);
    }
    setHudState('working');
    setHudLabel(label, false);
  }

  function runGuideScenario() {
    if (stageAppName) stageAppName.textContent = 'Photoshop';
    setCursor(0, 0, false);
    if (state.hudMode !== 'bar') setHudMode('bar', false);
    guideCard.hidden = false;
    if (guideArrowSvg) guideArrowSvg.hidden = false;
    if (guideRestoreBtn) guideRestoreBtn.hidden = true;
    applyGuideStyle('white');
    streamText(guideCardTyped, guideStreamDot, t('guide.cardText'));
  }

  /* ---- Scenario 2: Checklist ---- */
  function setChecklistStepState(stepIdx, checked) {
    var item = checklistItems[stepIdx];
    var graphic = clockSteps[stepIdx];
    if (item) item.classList.toggle('is-checked', checked);
    if (graphic) graphic.classList.toggle('is-drawn', checked);
  }

  function runChecklistScenario() {
    if (stageAppName) stageAppName.textContent = 'Illustrator';
    if (checklistCard) checklistCard.hidden = false;
    if (checklistRestoreBtn) checklistRestoreBtn.hidden = true;
    setHudState('working');
    setHudLabel(t('chk.statusStart'), false);

    for (var i = 0; i < 3; i++) {
      setChecklistStepState(i, false);
    }

    setCursor(32, 46, true);
    scheduleStage(function () {
      setCursor(38, 36, true);
      setChecklistStepState(0, true);
      setHudLabel(t('chk.status1'), false);
    }, 520);

    scheduleStage(function () {
      setCursor(35, 58, true);
      setChecklistStepState(1, true);
      setHudLabel(t('chk.status2'), false);
    }, 1450);

    scheduleStage(function () {
      setCursor(36, 44, true);
      setChecklistStepState(2, true);
      setHudLabel(t('chk.statusDone'), false);
    }, 2380);
  }

  /* ---- Scenario 3: Tab Confirm ---- */
  function updateConfirmUI(nextStatus) {
    state.confirmState = nextStatus;
    if (nextStatus === 'pending') {
      if (tabPopover) tabPopover.classList.remove('is-hidden');
      if (mailSendBtn) {
        mailSendBtn.classList.remove('is-sent');
        mailSendBtn.textContent = t('mail.send');
      }
      if (mailStatusNote) {
        mailStatusNote.classList.remove('is-sent');
        mailStatusNote.textContent = t('mail.notePending');
      }
      setHudState('listening');
      setHudLabel(t('mail.statusPending'), false);
      scheduleStage(function () {
        setCursor(74, 72, true);
      }, 120);
    } else if (nextStatus === 'sent') {
      if (tabPopover) tabPopover.classList.add('is-hidden');
      if (mailSendBtn) {
        mailSendBtn.classList.add('is-sent');
        mailSendBtn.textContent = t('mail.sentBtn');
      }
      if (mailStatusNote) {
        mailStatusNote.classList.add('is-sent');
        mailStatusNote.textContent = t('mail.noteSent');
      }
      setHudState('working');
      setHudLabel(t('mail.statusSent'), false);
      setCursor(74, 72, false);
    } else if (nextStatus === 'cancelled') {
      if (tabPopover) tabPopover.classList.add('is-hidden');
      if (mailSendBtn) {
        mailSendBtn.classList.remove('is-sent');
        mailSendBtn.textContent = t('mail.send');
      }
      if (mailStatusNote) {
        mailStatusNote.classList.remove('is-sent');
        mailStatusNote.textContent = t('mail.noteCancelled');
      }
      setHudState('paused');
      setHudLabel(t('mail.statusCancelled'), true);
      setCursor(74, 72, false);
    }
  }

  function runConfirmScenario() {
    if (stageAppName) stageAppName.textContent = t('mail.app');
    updateConfirmUI('pending');
  }

  /* ---- Scenario 4: Voice & Yield ---- */
  function runVoiceScenario() {
    if (stageAppName) stageAppName.textContent = t('mail.app');
    setHudMode('orb', false);
    setHudState('listening');
    setHudLabel(t('hud.listening'), false);
    state.voiceYieldArmed = false;

    if (voiceCard1) voiceCard1.hidden = false;
    if (voiceCard2) voiceCard2.hidden = false;
    if (voiceCard1Text) voiceCard1Text.textContent = '';
    if (voiceCard2Text) voiceCard2Text.textContent = '';
    if (yieldHint) yieldHint.textContent = t('voice.yieldHint');

    setCursor(26, 48, true);
    scheduleStage(function () {
      state.voiceYieldArmed = true;
    }, 350);

    streamText(voiceCard1Text, voiceDot1, t('voice.card1'), function () {
      if (state.hudState === 'paused') return;
      setCursor(28, 63, true);
      setHudLabel(t('voice.statusSummarizing'), false);
      streamText(voiceCard2Text, voiceDot2, t('voice.card2'), function () {
        if (state.hudState !== 'paused') {
          setHudLabel(t('hud.listening'), false);
        }
      });
    });
  }

  function triggerHumanYield() {
    if (state.scenario !== 'voice' || state.hudState === 'paused' || !state.voiceYieldArmed) {
      return;
    }
    clearStageTimers();
    setHudState('paused');
    setHudLabel(t('hud.pausedYield'), true);
    setCursor(0, 0, false);
    if (yieldHint) yieldHint.textContent = t('voice.yieldedHint');
  }

  function selectScenario(name, userTriggered) {
    clearStageTimers();
    state.scenario = name;
    if (macStage) macStage.setAttribute('data-scenario', name);

    scenarioTabs.forEach(function (tab) {
      var active = tab.getAttribute('data-scenario') === name;
      tab.classList.toggle('is-active', active);
      tab.setAttribute('aria-selected', active ? 'true' : 'false');
    });

    Object.keys(scenes).forEach(function (key) {
      if (scenes[key]) scenes[key].hidden = key !== name;
    });

    if (state.minimized) setMinimized(false);

    if (name === 'guide') {
      runGuideScenario();
    } else if (name === 'checklist') {
      runChecklistScenario();
    } else if (name === 'confirm') {
      runConfirmScenario();
      if (userTriggered && macStage) {
        macStage.focus({ preventScroll: true });
      }
    } else if (name === 'voice') {
      runVoiceScenario();
    }
  }

  scenarioTabs.forEach(function (tab) {
    tab.addEventListener('click', function () {
      selectScenario(tab.getAttribute('data-scenario'), true);
    });
  });

  var orbToVoice = document.getElementById('hud-orb-to-voice');
  var orbToBar = document.getElementById('hud-orb-to-bar');
  var hudStatusLabelBtn = document.getElementById('hud-status-label-btn');
  var hudMicBtn = document.getElementById('hud-mic-btn');
  var hudMinimizeBtn = document.getElementById('hud-minimize-btn');
  var menubarOrbBtn = document.getElementById('menubar-orb-btn');

  if (orbToVoice) {
    orbToVoice.addEventListener('click', function () {
      setHudMode('orb', false);
      setHudState('listening');
      setHudLabel(t('hud.listening'), false);
    });
  }
  if (hudMicBtn) {
    hudMicBtn.addEventListener('click', function () {
      setHudMode('orb', false);
      setHudState('listening');
      setHudLabel(t('hud.listening'), false);
    });
  }
  if (orbToBar) {
    orbToBar.addEventListener('click', function () {
      setHudMode('bar', true);
    });
  }
  if (hudStatusLabelBtn) {
    hudStatusLabelBtn.addEventListener('click', function () {
      setHudMode('bar', true);
    });
  }
  if (hudMinimizeBtn) {
    hudMinimizeBtn.addEventListener('click', function () {
      setMinimized(true);
    });
  }
  if (menubarOrbBtn) {
    menubarOrbBtn.addEventListener('click', function () {
      setMinimized(!state.minimized);
    });
  }
  if (hudRestoreBtn) {
    hudRestoreBtn.addEventListener('click', function () {
      setMinimized(false);
    });
  }

  function handleStopTask() {
    clearStageTimers();
    if (state.scenario === 'confirm' && state.confirmState === 'pending') {
      updateConfirmUI('cancelled');
      return;
    }
    setCursor(0, 0, false);
    setHudState('paused');
    setHudLabel(t('hud.stopped'), true);
  }

  function handleResumeTask() {
    selectScenario(state.scenario, false);
  }

  var hudStopBtn = document.getElementById('hud-stop-btn');
  var hudPillStopBtn = document.getElementById('hud-pill-stop-btn');
  if (hudStopBtn) hudStopBtn.addEventListener('click', handleStopTask);
  if (hudPillStopBtn) hudPillStopBtn.addEventListener('click', handleStopTask);
  if (hudSubpillResume) hudSubpillResume.addEventListener('click', handleResumeTask);
  if (hudPillResumeBtn) hudPillResumeBtn.addEventListener('click', handleResumeTask);

  if (hudMoreBtn && hudMenuPopover) {
    hudMoreBtn.addEventListener('click', function (e) {
      e.stopPropagation();
      var open = hudMenuPopover.hidden;
      hudMenuPopover.hidden = !open;
      hudMoreBtn.setAttribute('aria-expanded', open ? 'true' : 'false');
    });

    document.addEventListener('click', function (e) {
      if (!hudMenuPopover.hidden && !hudMenuPopover.contains(e.target) && e.target !== hudMoreBtn) {
        hudMenuPopover.hidden = true;
        hudMoreBtn.setAttribute('aria-expanded', 'false');
      }
    });
  }

  document.querySelectorAll('[data-action-speed]').forEach(function (btn) {
    btn.addEventListener('click', function () {
      state.actionSpeed = btn.getAttribute('data-action-speed');
      document.querySelectorAll('[data-action-speed]').forEach(function (b) {
        b.classList.toggle('is-active', b === btn);
      });
    });
  });

  document.querySelectorAll('[data-model-speed]').forEach(function (btn) {
    btn.addEventListener('click', function () {
      state.modelSpeed = btn.getAttribute('data-model-speed');
      document.querySelectorAll('[data-model-speed]').forEach(function (b) {
        b.classList.toggle('is-active', b === btn);
      });
    });
  });

  var menuSwitchBtn = document.getElementById('hud-menu-switch-mode');
  if (menuSwitchBtn) {
    menuSwitchBtn.addEventListener('click', function () {
      setHudMode(state.hudMode === 'bar' ? 'orb' : 'bar', state.hudMode === 'orb');
    });
  }

  var menuClearBtn = document.getElementById('hud-menu-clear');
  if (menuClearBtn) {
    menuClearBtn.addEventListener('click', function () {
      if (guideCard) guideCard.hidden = true;
      if (guideArrowSvg) guideArrowSvg.hidden = true;
      if (guideRestoreBtn) guideRestoreBtn.hidden = false;
      if (checklistCard) checklistCard.hidden = true;
      if (checklistRestoreBtn) checklistRestoreBtn.hidden = false;
      if (hudMenuPopover) hudMenuPopover.hidden = true;
      setHudLabel(t('hud.cleared'), false);
    });
  }

  /* Live Bilingual "Talk or type" / "说话或输入指令…" Prompt Form */
  if (hudInputForm && hudInput) {
    hudInputForm.addEventListener('submit', function (e) {
      e.preventDefault();
      var raw = hudInput.value.trim();
      if (!raw) return;
      var q = raw.toLowerCase();
      hudInput.value = '';

      if (q.indexOf('green') !== -1 || q.indexOf('绿') !== -1) {
        if (state.scenario !== 'guide') selectScenario('guide', false);
        applyGuideStyle('green', t('guide.cardText'));
      } else if (q.indexOf('red') !== -1 || q.indexOf('红') !== -1) {
        if (state.scenario !== 'guide') selectScenario('guide', false);
        applyGuideStyle('red', t('guide.cardText'));
      } else if (q.indexOf('white') !== -1 || q.indexOf('reset') !== -1 || q.indexOf('白') !== -1 || q.indexOf('恢复') !== -1) {
        if (state.scenario !== 'guide') selectScenario('guide', false);
        applyGuideStyle('white', t('guide.cardText'));
      } else if (q.indexOf('big') !== -1 || q.indexOf('large') !== -1 || q.indexOf('放大') !== -1 || q.indexOf('变大') !== -1) {
        if (state.scenario !== 'guide') selectScenario('guide', false);
        applyGuideStyle('bigger');
      } else if (q.indexOf('clear') !== -1 || q.indexOf('rid') !== -1 || q.indexOf('hide') !== -1 || q.indexOf('清除') !== -1 || q.indexOf('关闭') !== -1) {
        if (guideCard) guideCard.hidden = true;
        if (guideArrowSvg) guideArrowSvg.hidden = true;
        if (guideRestoreBtn) guideRestoreBtn.hidden = false;
        setHudLabel(t('hud.cleared'), false);
      } else if (q.indexOf('clock') !== -1 || q.indexOf('check') !== -1 || q.indexOf('清单') !== -1 || q.indexOf('时钟') !== -1) {
        selectScenario('checklist', false);
      } else if (q.indexOf('voice') !== -1 || q.indexOf('orb') !== -1 || q.indexOf('listen') !== -1 || q.indexOf('语音') !== -1 || q.indexOf('聆听') !== -1) {
        selectScenario('voice', false);
      } else if (state.scenario === 'confirm' && (q.indexOf('yes') !== -1 || q.indexOf('go ahead') !== -1 || q.indexOf('send') !== -1 || q.indexOf('好') !== -1 || q.indexOf('发吧') !== -1 || q.indexOf('发送') !== -1 || q.indexOf('确认') !== -1)) {
        updateConfirmUI('sent');
      } else if (q.indexOf('mail') !== -1 || q.indexOf('email') !== -1 || q.indexOf('send') !== -1 || q.indexOf('邮件') !== -1 || q.indexOf('发送') !== -1) {
        selectScenario('confirm', true);
      } else {
        if (state.scenario !== 'guide') selectScenario('guide', false);
        applyGuideStyle('white', raw);
        setHudLabel(t('hud.updatedCard'), false);
      }
    });
  }

  stylePills.forEach(function (pill) {
    pill.addEventListener('click', function () {
      applyGuideStyle(pill.getAttribute('data-card-style'));
    });
  });

  var guideCardClose = document.getElementById('guide-card-close');
  if (guideCardClose) {
    guideCardClose.addEventListener('click', function () {
      if (guideCard) guideCard.hidden = true;
      if (guideArrowSvg) guideArrowSvg.hidden = true;
      if (guideRestoreBtn) guideRestoreBtn.hidden = false;
      setHudLabel(t('hud.dismissed'), false);
    });
  }
  if (guideRestoreBtn) {
    guideRestoreBtn.addEventListener('click', function () {
      applyGuideStyle('white');
    });
  }

  checklistItems.forEach(function (item) {
    var btn = item.querySelector('.checklist-row-btn');
    if (!btn) return;
    btn.addEventListener('click', function () {
      var idx = parseInt(item.getAttribute('data-step'), 10);
      var next = !item.classList.contains('is-checked');
      setChecklistStepState(idx, next);
    });
  });

  var checklistCardClose = document.getElementById('checklist-card-close');
  if (checklistCardClose) {
    checklistCardClose.addEventListener('click', function () {
      if (checklistCard) checklistCard.hidden = true;
      if (checklistRestoreBtn) checklistRestoreBtn.hidden = false;
    });
  }
  if (checklistRestoreBtn) {
    checklistRestoreBtn.addEventListener('click', function () {
      if (checklistCard) checklistCard.hidden = false;
      checklistRestoreBtn.hidden = true;
    });
  }
  var checklistReplayBtn = document.getElementById('checklist-replay-btn');
  if (checklistReplayBtn) {
    checklistReplayBtn.addEventListener('click', function () {
      clearStageTimers();
      runChecklistScenario();
    });
  }

  if (tabPopoverApprove) {
    tabPopoverApprove.addEventListener('click', function () {
      updateConfirmUI('sent');
    });
  }
  if (mailSendBtn) {
    mailSendBtn.addEventListener('click', function () {
      if (state.confirmState === 'pending') updateConfirmUI('sent');
    });
  }
  if (tabPopoverCancel) {
    tabPopoverCancel.addEventListener('click', function () {
      updateConfirmUI('cancelled');
    });
  }
  var confirmReplayBtn = document.getElementById('confirm-replay-btn');
  if (confirmReplayBtn) {
    confirmReplayBtn.addEventListener('click', function () {
      updateConfirmUI('pending');
    });
  }

  document.querySelectorAll('#voice-stacked-cards .skydive-card-close').forEach(function (btn) {
    btn.addEventListener('click', function () {
      var card = btn.closest('.skydive-card');
      if (card) card.hidden = true;
    });
  });

  if (stageDesktop) {
    stageDesktop.addEventListener('mousemove', function () {
      triggerHumanYield();
    }, { passive: true });
  }

  document.addEventListener('keydown', function (e) {
    var inStage = macStage && (document.activeElement === macStage || macStage.contains(document.activeElement));
    var onBody = document.activeElement === document.body;

    if ((e.metaKey || (e.ctrlKey && e.shiftKey)) && e.key.toLowerCase() === 'd' && (inStage || onBody)) {
      e.preventDefault();
      var nextMode = state.hudMode === 'bar' ? 'orb' : 'bar';
      setHudMode(nextMode, nextMode === 'bar');
      if (nextMode === 'orb') {
        setHudState('listening');
        setHudLabel(t('hud.listening'), false);
      }
      return;
    }

    if (e.ctrlKey && e.code === 'Space' && (inStage || onBody)) {
      e.preventDefault();
      setMinimized(!state.minimized);
      return;
    }

    if (e.key === 'Tab' && state.scenario === 'confirm' && state.confirmState === 'pending' && (inStage || onBody)) {
      e.preventDefault();
      updateConfirmUI('sent');
      return;
    }

    if (e.key === 'Escape' && (inStage || (state.scenario === 'confirm' && state.confirmState === 'pending'))) {
      if (state.scenario === 'confirm' && state.confirmState === 'pending') {
        e.preventDefault();
        updateConfirmUI('cancelled');
      } else if (inStage) {
        handleStopTask();
      }
    }
  });

  /* ========================================================================
     SECTION 2: EXPANDABLE GEMINI 4 LIVE WIRE PROTOCOL INSPECTOR
     ======================================================================== */
  function getProtocolStages() {
    if (currentLang === 'zh') {
      return {
        capture: {
          title: '实时采集',
          meta: '多屏像素差分 SCK + 16kHz VPIO 硬件回声消除与看门狗',
          code:
            '// 麦克风实时流：16kHz Int16 PCM · 50ms FIFO 分片 · CaptureHealthWatchdog 自动恢复死麦\n' +
            '{ "realtimeInput": { "audio": { "mimeType": "audio/pcm;rate=16000", "data": "<pcm16_b64>" } } }\n\n' +
            '// 多屏自适应视觉：SCContentFilter 排除自身进程 + 感知像素差分过滤静态重复帧\n' +
            '{ "realtimeInput": { "video": { "mimeType": "image/jpeg", "data": "<screen_frame_b64>" } } }'
        },
        setup: {
          title: 'Gemini 4 Live 初始化',
          meta: 'wss://generativelanguage.googleapis.com · models/gemini-4-live',
          code:
            '{\n' +
            '  "setup": {\n' +
            '    "model": "models/gemini-4-live",\n' +
            '    "generationConfig": {\n' +
            '      "responseModalities": ["AUDIO"],\n' +
            '      "thinkingConfig": { "thinkingLevel": "MINIMAL" } // 极速 MINIMAL · 标准 LOW\n' +
            '    },\n' +
            '    "tools": [{\n' +
            '      "functionDeclarations": [\n' +
            '        "click", "double_click", "type", "hotkey", "scroll", "drag_and_drop",\n' +
            '        "open_application", "get_active_window_context", "clipboard_get",\n' +
            '        "clipboard_set", "run_applescript", "run_shortcut",\n' +
            '        "overlay_text_card", "overlay_arrow", "overlay_checklist",\n' +
            '        "open_camera_preview", "request_confirmation", "yield_to_user"\n' +
            '      ]\n' +
            '    }]\n' +
            '  }\n' +
            '}'
        },
        router: {
          title: '工具与安全路由',
          meta: '0..999 网格 · 6 个原生工具 · 仅终态转写生效的 Tab 安全确认',
          code:
            '// 敏感操作悬停弹出确认气泡；语音确认仅对终态转写 (isInterim == false) 生效\n' +
            '{ "name": "request_confirmation", "args": {\n' +
            '  "action_summary": "发送邮件", "x": 740, "y": 720\n' +
            '} }\n\n' +
            '// 动作完成后直接复用 SCStream 最新帧回传，无需额外截图耗时\n' +
            '{ "toolResponse": { "functionResponses": [{ "id": "call_18", "name": "click",\n' +
            '  "response": { "status": "ok" },\n' +
            '  "parts": [{ "inlineData": { "mimeType": "image/jpeg", "data": "<after_b64>" } }]\n' +
            '}] } }'
        },
        output: {
          title: 'macOS 原生输出',
          meta: '24kHz 抖动缓冲语音 + Keep focus 焦点归还 + 自适应防重叠磨砂卡片',
          code:
            '// 24kHz PCM 50ms 抖动预缓冲播报（<50ms 抢话打断清槽，或切换「仅画面卡片」静音）\n' +
            '// CGEvent 按「操作速度（稳健 / 均衡 / 极速）」执行，自动归还焦点给目标应用\n' +
            'event.setIntegerValueField(.eventSourceUserData, value: 0x4F534456) // 后台线程检测真实鼠标接管\n\n' +
            '// 悬浮卡片默认自动适配系统浅/深色磨砂玻璃，避开顶部 HUD 且永不重叠堆叠\n' +
            'overlay_text_card(id: "mask_tip", text: "1. 左侧工具栏已高亮快速选择 (W)", x: 420, y: 310)'
        }
      };
    }

    return {
      capture: {
        title: 'Live Capture',
        meta: 'Multi-Display Pixel-Diff SCK + 16kHz VPIO AEC & Watchdog',
        code:
          '// 16kHz mono Int16 PCM · 50ms FIFO chunks · VoiceProcessingIO AEC + CaptureHealthWatchdog\n' +
          '{ "realtimeInput": { "audio": { "mimeType": "audio/pcm;rate=16000", "data": "<pcm16_b64>" } } }\n\n' +
          '// Multi-display ScreenCaptureKit · SCContentFilter PID exclusion + perceptual pixel-diff gate\n' +
          '{ "realtimeInput": { "video": { "mimeType": "image/jpeg", "data": "<screen_frame_b64>" } } }'
      },
      setup: {
        title: 'Gemini 4 Live Setup',
        meta: 'wss://generativelanguage.googleapis.com · models/gemini-4-live',
        code:
          '{\n' +
          '  "setup": {\n' +
          '    "model": "models/gemini-4-live",\n' +
          '    "generationConfig": {\n' +
          '      "responseModalities": ["AUDIO"],\n' +
          '      "thinkingConfig": { "thinkingLevel": "MINIMAL" } // Fastest: MINIMAL · Default: LOW\n' +
          '    },\n' +
          '    "tools": [{\n' +
          '      "functionDeclarations": [\n' +
          '        "click", "double_click", "type", "hotkey", "scroll", "drag_and_drop",\n' +
          '        "open_application", "get_active_window_context", "clipboard_get",\n' +
          '        "clipboard_set", "run_applescript", "run_shortcut",\n' +
          '        "overlay_text_card", "overlay_arrow", "overlay_checklist",\n' +
          '        "open_camera_preview", "request_confirmation", "yield_to_user"\n' +
          '      ]\n' +
          '    }]\n' +
          '  }\n' +
          '}'
      },
      router: {
        title: 'Tool & Safety Router',
        meta: '0..999 Grid · 6 Native macOS Tools · Finalized-Only Tab HITL',
        code:
          '// Sensitive actions hover & pause; spoken approval strictly requires finalized transcripts\n' +
          '{ "name": "request_confirmation", "args": {\n' +
          '  "action_summary": "send email now", "x": 740, "y": 720\n' +
          '} }\n\n' +
          '// Post-action verification reuses fresh SCStream frames inside multimodal toolResponse\n' +
          '{ "toolResponse": { "functionResponses": [{ "id": "call_18", "name": "click",\n' +
          '  "response": { "status": "ok" },\n' +
          '  "parts": [{ "inlineData": { "mimeType": "image/jpeg", "data": "<after_b64>" } }]\n' +
          '}] } }'
      },
      output: {
        title: 'Native macOS Output',
        meta: '24kHz Jitter-Buffered Voice + Keep Focus + Adaptive Glass Cards',
        code:
          '// 24kHz PCM 50ms jitter pre-roll (<50ms local barge-in flush, or silent Visual Cards Only)\n' +
          '// CGEvent paced by Action Speed (Deliberate / Balanced / Fast) with Keep focus auto-return\n' +
          'event.setIntegerValueField(.eventSourceUserData, value: 0x4F534456) // background CGEventTap yield\n\n' +
          '// System-adaptive frosted glass cards with HUD exclusion clamping & anti-overlap layout\n' +
          'overlay_text_card(id: "mask_tip", text: "1. Quick Selection (W)", x: 420, y: 310)'
      }
    };
  }

  var protocolTabs = Array.prototype.slice.call(document.querySelectorAll('.protocol-tab'));
  var protocolDrawer = document.getElementById('protocol-drawer');
  var protocolDrawerTitle = document.getElementById('protocol-drawer-title');
  var protocolDrawerMeta = document.getElementById('protocol-drawer-meta');
  var protocolCode = document.querySelector('#protocol-code code');
  var protocolCloseBtn = document.getElementById('protocol-close-btn');
  var activeProtocolStage = null;

  function renderProtocolStage(stageKey) {
    var stages = getProtocolStages();
    var info = stages[stageKey];
    if (!info || !protocolDrawer) return;
    if (protocolDrawerTitle) protocolDrawerTitle.textContent = info.title;
    if (protocolDrawerMeta) protocolDrawerMeta.textContent = info.meta;
    if (protocolCode) protocolCode.textContent = info.code;
  }

  function openProtocolStage(stageKey) {
    if (!protocolDrawer) return;
    if (activeProtocolStage === stageKey && !protocolDrawer.hidden) {
      closeProtocolDrawer();
      return;
    }
    activeProtocolStage = stageKey;
    renderProtocolStage(stageKey);
    protocolDrawer.hidden = false;

    protocolTabs.forEach(function (tab) {
      var active = tab.getAttribute('data-stage') === stageKey;
      tab.classList.toggle('is-active', active);
      tab.setAttribute('aria-selected', active ? 'true' : 'false');
    });
  }

  function closeProtocolDrawer() {
    activeProtocolStage = null;
    if (protocolDrawer) protocolDrawer.hidden = true;
    protocolTabs.forEach(function (tab) {
      tab.classList.remove('is-active');
      tab.setAttribute('aria-selected', 'false');
    });
  }

  protocolTabs.forEach(function (tab) {
    tab.addEventListener('click', function () {
      openProtocolStage(tab.getAttribute('data-stage'));
    });
  });
  if (protocolCloseBtn) {
    protocolCloseBtn.addEventListener('click', closeProtocolDrawer);
  }

  /* ========================================================================
     SECTION 3: INTERACTIVE OVERLAYS & GEMINI 4 PRIMITIVES STUDIO
     ======================================================================== */
  var studioCanvas = document.getElementById('studio-canvas');
  var studioSvg = document.getElementById('studio-svg-layer');
  var studioHtml = document.getElementById('studio-html-layer');
  var studioCursor = document.getElementById('studio-cursor');
  var studioCoordReadout = document.getElementById('studio-coord-readout');
  var studioSignature = document.getElementById('studio-signature');
  var studioReplayBtn = document.getElementById('studio-replay-btn');
  var toolTiles = Array.prototype.slice.call(document.querySelectorAll('.tool-tile'));

  var studioState = {
    tool: 'overlay_text_card',
    x: 620,
    y: 440
  };

  function clampCoord(val) {
    return Math.max(40, Math.min(960, Math.round(val)));
  }

  function moveStudioCursor(x, y, visible) {
    if (!studioCursor || !studioCanvas) return;
    if (!visible) {
      studioCursor.classList.remove('is-visible');
      return;
    }
    var rect = studioCanvas.getBoundingClientRect();
    var px = Math.round((x / 1000) * rect.width);
    var py = Math.round((y / 1000) * rect.height);
    studioCursor.style.transitionDuration = '280ms';
    studioCursor.style.transform = 'translate(' + px + 'px, ' + py + 'px)';
    studioCursor.classList.add('is-visible');
  }

  function renderStudioTool(tool, x, y) {
    studioState.tool = tool;
    studioState.x = clampCoord(x);
    studioState.y = clampCoord(y);

    var nx = studioState.x;
    var ny = studioState.y;
    var xPct = (nx / 10).toFixed(1) + '%';
    var yPct = (ny / 10).toFixed(1) + '%';
    var isZh = currentLang === 'zh';

    if (studioCoordReadout) {
      studioCoordReadout.textContent = 'x: ' + nx + ', y: ' + ny;
    }
    if (studioSvg) studioSvg.innerHTML = '';
    if (studioHtml) studioHtml.innerHTML = '';

    var sig = '';

    switch (tool) {
      case 'overlay_text_card':
        moveStudioCursor(nx, ny, false);
        studioHtml.innerHTML =
          '<div class="studio-overlay-card" style="left:' + xPct + ';top:' + yPct + '">' +
          t('studio.cardMsg') + ' <span class="stream-dot" aria-hidden="true"></span>' +
          '</div>';
        sig = 'overlay_text_card(id: "tip_1", text: "' + t('studio.cardMsg') + '", x: ' + nx + ', y: ' + ny + ')';
        break;

      case 'overlay_arrow': {
        moveStudioCursor(nx, ny, false);
        var fromX = nx > 500 ? nx - 230 : nx + 230;
        var fromY = ny > 500 ? ny - 180 : ny + 180;
        var ctrlX = (fromX + nx) / 2;
        var ctrlY = fromY;
        var ang = Math.atan2(ny - ctrlY, nx - ctrlX);
        var h1x = nx - 44 * Math.cos(ang - 0.45);
        var h1y = ny - 44 * Math.sin(ang - 0.45);
        var h2x = nx - 44 * Math.cos(ang + 0.45);
        var h2y = ny - 44 * Math.sin(ang + 0.45);
        studioSvg.innerHTML =
          '<path d="M ' + fromX + ' ' + fromY + ' Q ' + ctrlX + ' ' + ctrlY + ' ' + nx + ' ' + ny + '" fill="none" stroke="#FFFFFF" stroke-width="11" stroke-linecap="round"/>' +
          '<path d="M ' + h1x.toFixed(1) + ' ' + h1y.toFixed(1) + ' L ' + nx + ' ' + ny + ' L ' + h2x.toFixed(1) + ' ' + h2y.toFixed(1) + '" fill="none" stroke="#FFFFFF" stroke-width="11" stroke-linecap="round" stroke-linejoin="round"/>';
        sig = 'overlay_arrow(id: "ptr_1", from_x: ' + fromX + ', from_y: ' + fromY + ', to_x: ' + nx + ', to_y: ' + ny + ', color: "#FFFFFF", curved: true)';
        break;
      }

      case 'overlay_circle_highlight':
        moveStudioCursor(nx, ny, false);
        studioSvg.innerHTML =
          '<circle cx="' + nx + '" cy="' + ny + '" r="88" fill="rgba(56,189,248,0.16)" stroke="#0A7AFF" stroke-width="10"/>' +
          '<circle cx="' + nx + '" cy="' + ny + '" r="118" fill="none" stroke="#38BDF8" stroke-opacity="0.55" stroke-width="6" stroke-dasharray="28 18"/>';
        sig = 'overlay_circle_highlight(id: "hl_1", x: ' + nx + ', y: ' + ny + ', radius: 88, color: "#0A7AFF", style: "circle")';
        break;

      case 'overlay_checklist':
        moveStudioCursor(nx, ny, false);
        studioHtml.innerHTML =
          '<div class="studio-checklist" style="left:' + Math.min(72, Math.max(28, nx / 10)) + '%;top:' + Math.min(72, Math.max(28, ny / 10)) + '%">' +
          '<div>' + t('studio.chkTitle') + '</div>' +
          '<div class="studio-checklist-row"><span class="studio-check-mark">✓</span><span>' + t('studio.chk1') + '</span></div>' +
          '<div class="studio-checklist-row"><span class="studio-check-mark">✓</span><span>' + t('studio.chk2') + '</span></div>' +
          '<div class="studio-checklist-row"><span>○</span><span>' + t('studio.chk3') + '</span></div>' +
          '</div>';
        sig = 'overlay_checklist(id: "chk_1", title: "' + t('studio.chkTitle') + '", items: ["' + t('studio.chk1') + '", "' + t('studio.chk2') + '", "' + t('studio.chk3') + '"], x: ' + nx + ', y: ' + ny + ')';
        break;

      case 'overlay_sketch':
        moveStudioCursor(nx, ny, false);
        studioSvg.innerHTML =
          '<path d="M ' + (nx - 120) + ' ' + (ny + 35) + ' C ' + (nx - 60) + ' ' + (ny - 95) + ', ' + (nx + 45) + ' ' + (ny - 85) + ', ' + (nx + 115) + ' ' + (ny + 18) + ' C ' + (nx + 60) + ' ' + (ny + 95) + ', ' + (nx - 55) + ' ' + (ny + 90) + ', ' + (nx - 115) + ' ' + (ny + 35) + '" fill="none" stroke="#0B172A" stroke-width="9" stroke-linecap="round"/>' +
          '<circle cx="' + (nx - 115) + '" cy="' + (ny + 35) + '" r="14" fill="#FFFFFF" stroke="#0B172A" stroke-width="6"/>';
        sig = 'overlay_sketch(id: "sk_1", paths: [[[' + (nx - 120) + ',' + (ny + 35) + '], [' + nx + ',' + (ny - 65) + '], [' + (nx + 115) + ',' + (ny + 18) + ']]], x: ' + nx + ', y: ' + ny + ')';
        break;

      case 'overlay_badge_label':
        moveStudioCursor(nx, ny, false);
        studioHtml.innerHTML =
          '<div class="studio-badge-ar" style="left:' + xPct + ';top:' + yPct + '">' + t('studio.badgeText') + '</div>';
        sig = 'overlay_badge_label(id: "score_1", text: "' + t('studio.badgeText') + '", x: ' + nx + ', y: ' + ny + ')';
        break;

      case 'open_camera_preview':
        moveStudioCursor(nx, ny, false);
        studioHtml.innerHTML =
          '<div class="studio-webcam" style="left:50%;top:50%">' +
          '<div class="studio-webcam-view"><div class="studio-webcam-paper"><strong>' + t('studio.camTitle') + '</strong><br>' + t('studio.camLines') + '</div></div>' +
          '<div class="studio-webcam-caption">' + t('studio.camCaption') + '</div>' +
          '</div>';
        sig = 'open_camera_preview(intent: "' + (isZh ? '打开镜头读取手写食谱' : 'Read handwritten recipe held to camera') + '")';
        break;

      case 'request_confirmation':
        moveStudioCursor(nx, ny, true);
        studioHtml.innerHTML =
          '<div class="studio-confirm-pop" style="left:' + xPct + ';top:' + yPct + '">' +
          '<span class="tab-check-badge"><svg width="11" height="11" viewBox="0 0 12 12" fill="none"><path d="M2.5 6.2L4.9 8.6L9.6 3.5" stroke="#1A1B1E" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/></svg></span>' +
          '<span>' + t('studio.tabPrompt') + '</span>' +
          '</div>';
        sig = 'request_confirmation(action_summary: "' + (isZh ? '发布备忘录' : 'publish note now') + '", reason: "' + (isZh ? '公开操作需确认' : 'Public publish action') + '", x: ' + nx + ', y: ' + ny + ')';
        break;

      case 'open_application':
        moveStudioCursor(nx, ny, false);
        studioHtml.innerHTML =
          '<div class="studio-key-pill" style="left:50%;top:54%">' + t('studio.openAppSample') + '</div>';
        sig = 'open_application(name: "Notes", intent: "' + (isZh ? '直接唤起备忘录应用' : 'Focus Notes app directly') + '")';
        break;

      case 'get_active_window_context':
        moveStudioCursor(nx, ny, false);
        studioHtml.innerHTML =
          '<div class="studio-overlay-card" style="left:50%;top:52%">' + t('studio.ctxSample') + '</div>';
        sig = 'get_active_window_context(intent: "' + (isZh ? '读取当前窗口与应用上下文' : 'Inspect active app & window title') + '")';
        break;

      case 'click':
        moveStudioCursor(nx, ny, true);
        studioHtml.innerHTML = '<div class="studio-ripple" style="left:' + xPct + ';top:' + yPct + '"></div>';
        sig = 'click(x: ' + nx + ', y: ' + ny + ', intent: "' + (isZh ? '点击目标按钮' : 'Click target control') + '")';
        break;

      case 'double_click':
        moveStudioCursor(nx, ny, true);
        studioHtml.innerHTML =
          '<div class="studio-ripple" style="left:' + xPct + ';top:' + yPct + '"></div>' +
          '<div class="studio-ripple" style="left:' + xPct + ';top:' + yPct + ';animation-delay:120ms"></div>';
        sig = 'double_click(x: ' + nx + ', y: ' + ny + ', intent: "' + (isZh ? '双击选中文字' : 'Open selected word') + '")';
        break;

      case 'right_click':
        moveStudioCursor(nx, ny, true);
        studioHtml.innerHTML =
          '<div class="studio-overlay-card" style="left:' + Math.min(78, nx / 10 + 12) + '%;top:' + Math.min(82, ny / 10 + 14) + '%;transform:none;padding:8px 12px">' +
          t('studio.ctxMenu') + '</div>';
        sig = 'right_click(x: ' + nx + ', y: ' + ny + ', intent: "' + (isZh ? '打开右键菜单' : 'Open context menu') + '")';
        break;

      case 'move':
        moveStudioCursor(nx, ny, true);
        studioSvg.innerHTML =
          '<path d="M 180 240 Q 410 190 ' + nx + ' ' + ny + '" fill="none" stroke="#0A7AFF" stroke-width="6" stroke-dasharray="16 14" stroke-linecap="round"/>';
        sig = 'move(x: ' + nx + ', y: ' + ny + ', intent: "' + (isZh ? '悬停在按钮上方' : 'Hover over button') + '")';
        break;

      case 'type':
        moveStudioCursor(nx, ny, true);
        studioHtml.innerHTML =
          '<div class="studio-key-pill" style="left:' + xPct + ';top:' + yPct + '">' + t('studio.typeSample') + '</div>';
        sig = 'type(text: "' + (isZh ? 'Q4 发布说明确认' : 'Q4 Launch Notes') + '", press_enter: true, intent: "' + (isZh ? '输入标题内容' : 'Enter note title') + '")';
        break;

      case 'hotkey':
        moveStudioCursor(nx, ny, false);
        studioHtml.innerHTML =
          '<div class="studio-key-pill" style="left:50%;top:54%">⌘ + Space</div>';
        sig = 'hotkey(keys: ["Command", "Space"], intent: "' + (isZh ? '打开聚焦搜索' : 'Open Spotlight') + '")';
        break;

      case 'press_key':
        moveStudioCursor(nx, ny, false);
        studioHtml.innerHTML =
          '<div class="studio-key-pill" style="left:50%;top:54%">Return ⏎</div>';
        sig = 'press_key(key: "Return", intent: "' + (isZh ? '回车确认输入' : 'Confirm field entry') + '")';
        break;

      case 'scroll':
        moveStudioCursor(nx, ny, true);
        studioSvg.innerHTML =
          '<path d="M ' + nx + ' ' + Math.max(120, ny - 140) + ' L ' + nx + ' ' + Math.min(880, ny + 140) + '" stroke="#0A7AFF" stroke-width="8" stroke-linecap="round"/>' +
          '<path d="M ' + (nx - 32) + ' ' + Math.min(880, ny + 100) + ' L ' + nx + ' ' + Math.min(880, ny + 144) + ' L ' + (nx + 32) + ' ' + Math.min(880, ny + 100) + '" fill="none" stroke="#0A7AFF" stroke-width="8" stroke-linecap="round" stroke-linejoin="round"/>';
        sig = 'scroll(x: ' + nx + ', y: ' + ny + ', direction: "down", magnitude_in_pixels: 300, intent: "' + (isZh ? '向下滚动页面' : 'Scroll document') + '")';
        break;

      case 'drag_and_drop': {
        var sx = clampCoord(nx - 220);
        var sy = clampCoord(ny - 120);
        moveStudioCursor(nx, ny, true);
        studioSvg.innerHTML =
          '<circle cx="' + sx + '" cy="' + sy + '" r="18" fill="#0A7AFF"/>' +
          '<path d="M ' + sx + ' ' + sy + ' L ' + nx + ' ' + ny + '" stroke="#0A7AFF" stroke-width="8" stroke-dasharray="18 12" stroke-linecap="round"/>' +
          '<circle cx="' + nx + '" cy="' + ny + '" r="24" fill="rgba(10,122,255,0.2)" stroke="#0A7AFF" stroke-width="6"/>';
        sig = 'drag_and_drop(start_x: ' + sx + ', start_y: ' + sy + ', end_x: ' + nx + ', end_y: ' + ny + ', intent: "' + (isZh ? '拖拽卡片位置' : 'Move card') + '")';
        break;
      }

      case 'wait':
        moveStudioCursor(nx, ny, false);
        studioHtml.innerHTML =
          '<div class="studio-key-pill" style="left:50%;top:54%">' + t('studio.waitSample') + '</div>';
        sig = 'wait(seconds: 1.0, intent: "' + (isZh ? '等待导出弹窗出现' : 'Wait for export dialog') + '")';
        break;
    }

    if (studioSignature) studioSignature.textContent = sig;
  }

  toolTiles.forEach(function (tile) {
    tile.addEventListener('click', function () {
      toolTiles.forEach(function (tEl) { tEl.classList.remove('is-active'); });
      tile.classList.add('is-active');
      renderStudioTool(tile.getAttribute('data-tool'), studioState.x, studioState.y);
    });
  });

  if (studioCanvas) {
    studioCanvas.addEventListener('click', function (e) {
      var rect = studioCanvas.getBoundingClientRect();
      var nx = ((e.clientX - rect.left) / rect.width) * 1000;
      var ny = ((e.clientY - rect.top) / rect.height) * 1000;
      renderStudioTool(studioState.tool, nx, ny);
    });
  }

  if (studioReplayBtn) {
    studioReplayBtn.addEventListener('click', function () {
      renderStudioTool(studioState.tool, studioState.x, studioState.y);
    });
  }

  /* ========================================================================
     SECTION 4: INSTALL COMMAND COPY & INTERACTIVE 4-STEP SETUP PREVIEW
     ======================================================================== */
  var INSTALL_CMDS = {
    run: 'git clone https://github.com/qkunio/OpenSkyDive.git && cd OpenSkyDive && ./scripts/build-app.sh --run',
    build: 'git clone https://github.com/qkunio/OpenSkyDive.git && cd OpenSkyDive && ./scripts/build-app.sh',
    signed: './scripts/build-app.sh --sign "OpenSkyDive Dev" --run'
  };

  var installTabs = Array.prototype.slice.call(document.querySelectorAll('.install-tab'));
  var installCode = document.getElementById('install-code');
  var copyCmdBtn = document.getElementById('copy-cmd-btn');
  var copyCmdLabel = document.getElementById('copy-cmd-label');
  var currentCmdKey = 'run';

  installTabs.forEach(function (tab) {
    tab.addEventListener('click', function () {
      currentCmdKey = tab.getAttribute('data-cmd') || 'run';
      installTabs.forEach(function (tEl) {
        var active = tEl === tab;
        tEl.classList.toggle('is-active', active);
        tEl.setAttribute('aria-selected', active ? 'true' : 'false');
      });
      if (installCode) installCode.textContent = INSTALL_CMDS[currentCmdKey];
    });
  });

  if (copyCmdBtn) {
    copyCmdBtn.addEventListener('click', function () {
      var text = INSTALL_CMDS[currentCmdKey];
      var done = function () {
        copyCmdBtn.classList.add('is-copied');
        if (copyCmdLabel) copyCmdLabel.textContent = t('install.copied');
        setTimeout(function () {
          copyCmdBtn.classList.remove('is-copied');
          if (copyCmdLabel) copyCmdLabel.textContent = t('install.copy');
        }, 1800);
      };
      if (navigator.clipboard && navigator.clipboard.writeText) {
        navigator.clipboard.writeText(text).then(done, done);
      } else {
        var ta = document.createElement('textarea');
        ta.value = text;
        ta.style.position = 'fixed';
        ta.style.opacity = '0';
        document.body.appendChild(ta);
        ta.select();
        try { document.execCommand('copy'); } catch (e) {}
        document.body.removeChild(ta);
        done();
      }
    });
  }

  var setupRows = Array.prototype.slice.call(document.querySelectorAll('.setup-row'));
  var onboardingProgress = document.getElementById('onboarding-progress');
  var onboardingStartBtn = document.getElementById('onboarding-start-btn');

  function syncOnboardingProgress() {
    var doneCount = 0;
    var labelMap = {
      key: { done: t('onb.keyDone'), todo: t('onb.keyTodo') },
      screen: { done: t('onb.screenDone'), todo: t('onb.screenTodo') },
      accessibility: { done: t('onb.axDone'), todo: t('onb.axTodo') },
      mic: { done: t('onb.micDone'), todo: t('onb.micTodo') }
    };

    setupRows.forEach(function (row) {
      var step = row.getAttribute('data-setup-step');
      var isDone = row.classList.contains('is-done');
      if (isDone) doneCount++;
      var btn = row.querySelector('.setup-action-btn');
      if (btn && labelMap[step]) {
        btn.textContent = isDone ? labelMap[step].done : labelMap[step].todo;
      }
    });
    if (onboardingProgress) {
      onboardingProgress.textContent = doneCount === 4
        ? t('onb.allReady')
        : doneCount + t('onb.progressSuffix');
    }
  }

  setupRows.forEach(function (row) {
    var btn = row.querySelector('.setup-action-btn');
    if (!btn) return;
    btn.addEventListener('click', function () {
      row.classList.toggle('is-done');
      syncOnboardingProgress();
    });
  });

  if (onboardingStartBtn) {
    onboardingStartBtn.addEventListener('click', function () {
      setupRows.forEach(function (row) { row.classList.add('is-done'); });
      syncOnboardingProgress();
      onboardingStartBtn.textContent = t('onb.launchedBtn');
      setTimeout(function () {
        onboardingStartBtn.textContent = t('onb.startBtn');
        window.scrollTo({ top: 0, behavior: 'smooth' });
      }, 650);
    });
  }

  /* ========================================================================
     Apply Language Globally & Bind 中 / EN Switcher
     ======================================================================== */
  function applyLanguage(lang, persist) {
    currentLang = lang === 'zh' ? 'zh' : 'en';
    document.documentElement.lang = currentLang === 'zh' ? 'zh-CN' : 'en';
    document.documentElement.setAttribute('data-lang', currentLang);
    document.title = t('pageTitle');

    if (persist) {
      try {
        localStorage.setItem('osd-lang', currentLang);
      } catch (e) {}
    }

    document.querySelectorAll('[data-lang-opt]').forEach(function (el) {
      el.classList.toggle('is-active', el.getAttribute('data-lang-opt') === currentLang);
    });

    document.querySelectorAll('[data-i18n]').forEach(function (el) {
      var key = el.getAttribute('data-i18n');
      if (key) el.textContent = t(key);
    });

    document.querySelectorAll('[data-i18n-placeholder]').forEach(function (el) {
      var key = el.getAttribute('data-i18n-placeholder');
      if (key) el.setAttribute('placeholder', t(key));
    });

    syncMenuSwitchLabel();
    syncOnboardingProgress();
    if (activeProtocolStage) renderProtocolStage(activeProtocolStage);
    renderStudioTool(studioState.tool, studioState.x, studioState.y);
    selectScenario(state.scenario, false);
  }

  if (langToggle) {
    langToggle.addEventListener('click', function () {
      applyLanguage(currentLang === 'zh' ? 'en' : 'zh', true);
    });
  }

  /* Initialize page in auto-detected language (zh-CN when browser/system is zh*, else en) */
  applyLanguage(currentLang, false);
})();
