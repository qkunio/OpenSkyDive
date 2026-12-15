(function () {
  'use strict';

  var reducedMotion = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;

  /* ========================================================================
     1. Scrolled Frosted Header & Persistent Theme Toggle
     ======================================================================== */
  var header = document.getElementById('site-header');
  var themeToggle = document.getElementById('theme-toggle');

  function updateHeaderScroll() {
    if (!header) return;
    header.classList.toggle('is-scrolled', window.scrollY > 18);
  }
  window.addEventListener('scroll', updateHeaderScroll, { passive: true });
  updateHeaderScroll();

  if (themeToggle) {
    themeToggle.addEventListener('click', function () {
      var current = document.documentElement.getAttribute('data-theme') || 'light';
      var next = current === 'dark' ? 'light' : 'dark';
      document.documentElement.setAttribute('data-theme', next);
      try { localStorage.setItem('osd-theme', next); } catch (e) {}
    });
  }

  /* ========================================================================
     2. Interactive Hero macOS Desktop Simulator
     ======================================================================== */
  var stage = document.getElementById('desktop-stage');
  var screenEl = document.getElementById('desktop-screen');
  var capsuleEl = document.getElementById('os-capsule');
  var capOrb = document.getElementById('cap-orb');
  var capActionBtn = document.getElementById('cap-action-btn');
  var capModeBtns = document.querySelectorAll('.cap-mode');
  var capFrameDot = document.getElementById('cap-frame-dot');
  var ribbonFramePulse = document.getElementById('ribbon-frame-pulse');
  var wireCallEl = document.getElementById('sim-wire-call');
  var hintTextEl = document.getElementById('ribbon-hint-text');

  var scenarioSwitch = document.getElementById('scenario-switch');
  var scenarioThumb = document.getElementById('scenario-thumb');
  var scenarioTabs = document.querySelectorAll('.scenario-tab');

  var simSubjectRow = document.getElementById('sim-subject-row');
  var simSubjectEl = document.getElementById('sim-subject');
  var simCaret = document.getElementById('sim-caret');
  var simSearch = document.getElementById('sim-search');
  var simSearchText = document.getElementById('sim-search-text');
  var simSendBtn = document.getElementById('sim-send-btn');
  var simTrueToneRow = document.getElementById('sim-truetone-row');
  var simTrueToneToggle = document.getElementById('sim-truetone-toggle');

  var simSvg = document.getElementById('sim-svg');
  var ovSpotlight = document.getElementById('ov-spotlight');
  var ovSpotlightBg = document.getElementById('sim-spotlight-bg');
  var ovSpotlightCutout = document.getElementById('sim-spotlight-cutout');
  var ovSpotlightRim = document.getElementById('ov-spotlight-rim');
  var ovHandCircle = document.getElementById('ov-hand-circle');
  var ovGuideArrow = document.getElementById('ov-guide-arrow');
  var ovGuideArrowhead = document.getElementById('ov-guide-arrowhead');
  var ovTrail = document.getElementById('ov-trail');
  var ovRipples = document.getElementById('ov-ripples');
  var ovConfirmReticle = document.getElementById('ov-confirm-reticle');

  var simCursor = document.getElementById('sim-cursor');
  var simKeycap = document.getElementById('sim-keycap');
  var simCallout = document.getElementById('sim-callout');
  var simYieldToast = document.getElementById('sim-yield-toast');
  var simAbortToast = document.getElementById('sim-abort-toast');
  var simConfirmBar = document.getElementById('sim-confirm-bar');
  var confirmAllowBtn = document.getElementById('confirm-allow-btn');
  var confirmDenyBtn = document.getElementById('confirm-deny-btn');

  var currentScenario = 'act';
  var currentState = 'acting';
  var actTimers = [];
  var takeoverGraceUntil = 0;
  var lastPointer = null;
  var pointerAccum = 0;
  var trailPoints = [];

  function clearSimTimers() {
    while (actTimers.length) {
      clearTimeout(actTimers.pop());
    }
  }

  function scheduleSim(fn, ms) {
    var id = setTimeout(fn, ms);
    actTimers.push(id);
    return id;
  }

  function positionThumb(activeTab) {
    if (!scenarioThumb || !activeTab) return;
    scenarioThumb.style.width = activeTab.offsetWidth + 'px';
    scenarioThumb.style.transform = 'translateX(' + (activeTab.offsetLeft - 4) + 'px)';
  }

  function setActiveScenarioTab(name) {
    scenarioTabs.forEach(function (tab) {
      var active = tab.getAttribute('data-scenario') === name;
      tab.classList.toggle('is-active', active);
      tab.setAttribute('aria-selected', active ? 'true' : 'false');
      if (active) positionThumb(tab);
    });
  }

  function setCapsuleMode(mode) {
    capModeBtns.forEach(function (btn) {
      btn.classList.toggle('is-active', btn.getAttribute('data-cap-mode') === mode);
    });
  }

  function setSimState(state) {
    currentState = state;
    if (screenEl) screenEl.setAttribute('data-state', state);
    if (capsuleEl) capsuleEl.setAttribute('data-state', state);
  }

  function syncSimSvgViewBox() {
    if (!simSvg || !screenEl) return { sw: 1000, sh: 500 };
    var sr = screenEl.getBoundingClientRect();
    var sw = Math.max(1, Math.round(sr.width));
    var sh = Math.max(1, Math.round(sr.height));
    simSvg.setAttribute('viewBox', '0 0 ' + sw + ' ' + sh);
    if (ovSpotlight) {
      ovSpotlight.setAttribute('width', String(sw));
      ovSpotlight.setAttribute('height', String(sh));
    }
    if (ovSpotlightBg) {
      ovSpotlightBg.setAttribute('width', String(sw));
      ovSpotlightBg.setAttribute('height', String(sh));
    }
    return { sw: sw, sh: sh };
  }

  function getElCenterInScreen(el) {
    var dims = syncSimSvgViewBox();
    if (!el || !screenEl) return { px: 320, py: 220, nx: 320, ny: 440, sx: 320, sy: 220, rect: null, sw: dims.sw, sh: dims.sh };
    var sr = screenEl.getBoundingClientRect();
    var er = el.getBoundingClientRect();
    var px = er.left - sr.left + er.width * 0.5;
    var py = er.top - sr.top + er.height * 0.5;
    var sw = sr.width || dims.sw;
    var sh = sr.height || dims.sh;
    return {
      px: px,
      py: py,
      nx: Math.max(0, Math.min(999, Math.round((px / sw) * 1000))),
      ny: Math.max(0, Math.min(999, Math.round((py / sh) * 1000))),
      sx: px,
      sy: py,
      rect: {
        x: er.left - sr.left,
        y: er.top - sr.top,
        w: er.width,
        h: er.height
      },
      sw: sw,
      sh: sh
    };
  }

  function moveGhostCursor(px, py) {
    if (!simCursor || !screenEl) return;
    syncSimSvgViewBox();
    simCursor.classList.add('is-visible');
    simCursor.style.transform = 'translate(' + Math.round(px) + 'px, ' + Math.round(py) + 'px)';

    trailPoints.push(px.toFixed(1) + ',' + py.toFixed(1));
    if (trailPoints.length > 5) trailPoints.shift();
    if (ovTrail) ovTrail.setAttribute('points', trailPoints.join(' '));
  }

  function spawnSimRipple(px, py, color) {
    if (!ovRipples || !screenEl) return;
    syncSimSvgViewBox();
    var circle = document.createElementNS('http://www.w3.org/2000/svg', 'circle');
    circle.setAttribute('cx', px.toFixed(1));
    circle.setAttribute('cy', py.toFixed(1));
    circle.setAttribute('r', '7');
    circle.setAttribute('fill', 'none');
    circle.setAttribute('stroke', color || '#5B73FF');
    circle.setAttribute('stroke-width', '2.6');
    circle.setAttribute('opacity', '0.92');
    ovRipples.appendChild(circle);

    var start = performance.now();
    var dur = reducedMotion ? 10 : 420;
    function step(now) {
      var t = Math.min(1, (now - start) / dur);
      var ease = 1 - Math.pow(1 - t, 3);
      circle.setAttribute('r', (7 + ease * 32).toFixed(1));
      circle.setAttribute('opacity', (0.92 * (1 - t)).toFixed(2));
      if (t < 1) {
        requestAnimationFrame(step);
      } else if (circle.parentNode) {
        circle.parentNode.removeChild(circle);
      }
    }
    requestAnimationFrame(step);
  }

  function showSimKeycap(html, px, py, duration) {
    if (!simKeycap || !screenEl) return;
    var sr = screenEl.getBoundingClientRect();
    var sw = sr.width || 900;
    var sh = sr.height || 460;
    var clampedX = sw < 480 ? sw * 0.5 : Math.max(120, Math.min(sw - 120, px));
    var clampedY = Math.max(106, Math.min(sh - 48, py + 34));
    simKeycap.innerHTML = html;
    simKeycap.style.left = Math.round(clampedX) + 'px';
    simKeycap.style.top = Math.round(clampedY) + 'px';
    simKeycap.classList.add('is-visible');
    scheduleSim(function () {
      simKeycap.classList.remove('is-visible');
    }, duration || 1100);
  }

  function resetAllOverlays() {
    clearSimTimers();
    trailPoints = [];
    if (ovTrail) ovTrail.setAttribute('points', '');
    if (simCursor) simCursor.classList.remove('is-visible');
    if (simKeycap) simKeycap.classList.remove('is-visible');
    if (simCallout) simCallout.classList.remove('is-visible');
    if (simYieldToast) simYieldToast.classList.remove('is-visible');
    if (simAbortToast) simAbortToast.classList.remove('is-visible');
    if (simConfirmBar) simConfirmBar.classList.remove('is-visible');
    if (ovSpotlight) ovSpotlight.classList.remove('is-visible');
    if (ovSpotlightRim) ovSpotlightRim.classList.remove('is-visible');
    if (ovHandCircle) ovHandCircle.classList.remove('is-drawn');
    if (ovGuideArrow) ovGuideArrow.classList.remove('is-drawn');
    if (ovGuideArrowhead) ovGuideArrowhead.classList.remove('is-drawn');
    if (ovConfirmReticle) ovConfirmReticle.classList.remove('is-visible');
    if (simSubjectRow) simSubjectRow.classList.remove('is-focused');
    if (simCaret) simCaret.classList.remove('is-visible');
    if (simSearch) simSearch.classList.remove('is-focused');
  }

  /* Scenario 1: ACT */
  function runActScenario() {
    resetAllOverlays();
    currentScenario = 'act';
    setActiveScenarioTab('act');
    setCapsuleMode('act');
    setSimState('acting');
    if (simSendBtn) {
      simSendBtn.classList.remove('is-sent');
      simSendBtn.textContent = 'Send';
    }
    if (hintTextEl) hintTextEl.textContent = 'Move mouse inside to yield';
    takeoverGraceUntil = Date.now() + 450;
    pointerAccum = 0;
    lastPointer = null;

    function cycle() {
      if (currentScenario !== 'act' || currentState !== 'acting') return;
      var subj = getElCenterInScreen(simSubjectRow);
      var search = getElCenterInScreen(simSearch);

      // Step 1: Click Subject
      moveGhostCursor(subj.px, subj.py);
      if (wireCallEl) wireCallEl.textContent = 'click(x: ' + subj.nx + ', y: ' + subj.ny + ', intent: "Focus subject")';
      scheduleSim(function () {
        spawnSimRipple(subj.px, subj.py, '#5B73FF');
        if (simSubjectRow) simSubjectRow.classList.add('is-focused');
        if (simCaret) simCaret.classList.add('is-visible');
        if (simSearch) simSearch.classList.remove('is-focused');
        if (simSearchText) simSearchText.textContent = 'Search';
      }, 320);

      // Step 2: Type Subject
      scheduleSim(function () {
        if (currentState !== 'acting') return;
        var targetText = 'Q4 Launch Plan';
        if (wireCallEl) wireCallEl.textContent = 'type(text: "' + targetText + '", press_enter: true, intent: "Set subject")';
        showSimKeycap('<span>⌨</span><span>"' + targetText + '"</span><kbd>↩</kbd>', subj.px, subj.py, 1500);
        if (simSubjectEl) simSubjectEl.textContent = '';
        var idx = 0;
        function typeChar() {
          if (currentState !== 'acting') return;
          idx++;
          if (simSubjectEl) simSubjectEl.textContent = targetText.slice(0, idx);
          if (idx < targetText.length) {
            scheduleSim(typeChar, reducedMotion ? 10 : 52);
          }
        }
        typeChar();
      }, 950);

      // Step 3: Hotkey Cmd+K and click Display Search
      scheduleSim(function () {
        if (currentState !== 'acting') return;
        if (simSubjectRow) simSubjectRow.classList.remove('is-focused');
        if (simCaret) simCaret.classList.remove('is-visible');
        var searchFresh = getElCenterInScreen(simSearch);
        if (wireCallEl) wireCallEl.textContent = 'hotkey(keys: ["Command", "k"], intent: "Focus Display search")';
        showSimKeycap('<kbd>⌘</kbd><kbd>K</kbd>', searchFresh.px, searchFresh.py, 1200);
        moveGhostCursor(searchFresh.px, searchFresh.py);
        scheduleSim(function () {
          spawnSimRipple(searchFresh.px, searchFresh.py, '#5B73FF');
          if (simSearch) simSearch.classList.add('is-focused');
          if (simSearchText) simSearchText.textContent = 'True Tone';
        }, 320);
      }, 2750);

      // Step 4: Brief settle and loop
      scheduleSim(function () {
        if (currentScenario === 'act' && currentState === 'acting') {
          cycle();
        }
      }, 4800);
    }

    cycle();
  }

  /* Scenario 2: GUIDE / ANNOTATE */
  function positionGuideElements() {
    var row = getElCenterInScreen(simTrueToneRow);
    var tog = getElCenterInScreen(simTrueToneToggle);
    if (!row.rect || !tog.rect) return tog;

    var padX = 12;
    var padY = 8;
    var rx = Math.max(8, row.rect.x - padX);
    var ry = Math.max(8, row.rect.y - padY);
    var rw = row.rect.w + padX * 2;
    var rh = row.rect.h + padY * 2;

    if (ovSpotlightCutout) {
      ovSpotlightCutout.setAttribute('x', rx.toFixed(1));
      ovSpotlightCutout.setAttribute('y', ry.toFixed(1));
      ovSpotlightCutout.setAttribute('width', rw.toFixed(1));
      ovSpotlightCutout.setAttribute('height', rh.toFixed(1));
    }
    if (ovSpotlightRim) {
      ovSpotlightRim.setAttribute('x', rx.toFixed(1));
      ovSpotlightRim.setAttribute('y', ry.toFixed(1));
      ovSpotlightRim.setAttribute('width', rw.toFixed(1));
      ovSpotlightRim.setAttribute('height', rh.toFixed(1));
    }

    // Hand-drawn slightly organic ellipse around the toggle switch (1:1 CSS pixels)
    var cx = tog.sx;
    var cy = tog.sy;
    var radX = Math.max(26, tog.rect.w * 0.72);
    var radY = Math.max(18, tog.rect.h * 0.86);
    var circlePath =
      'M ' + (cx + radX * 0.25).toFixed(1) + ' ' + (cy - radY).toFixed(1) +
      ' C ' + (cx + radX * 1.15).toFixed(1) + ' ' + (cy - radY * 1.05).toFixed(1) + ', ' +
      (cx + radX * 1.18).toFixed(1) + ' ' + (cy + radY * 1.02).toFixed(1) + ', ' +
      (cx + radX * 0.05).toFixed(1) + ' ' + (cy + radY * 1.04).toFixed(1) +
      ' C ' + (cx - radX * 1.12).toFixed(1) + ' ' + (cy + radY * 0.98).toFixed(1) + ', ' +
      (cx - radX * 1.10).toFixed(1) + ' ' + (cy - radY * 0.96).toFixed(1) + ', ' +
      (cx + radX * 0.45).toFixed(1) + ' ' + (cy - radY * 0.96).toFixed(1);
    if (ovHandCircle) ovHandCircle.setAttribute('d', circlePath);

    // Curved directional arrow pointing toward toggle
    var arrowDx = Math.min(150, row.sw * 0.24);
    var ax1 = Math.max(72, cx - arrowDx);
    var ay1 = Math.max(96, cy - 68);
    var ax2 = cx - radX - 8;
    var ay2 = cy - 10;
    var cpx = (ax1 + ax2) * 0.52 + 14;
    var cpy = ay1 - 12;
    if (ovGuideArrow) {
      ovGuideArrow.setAttribute('d', 'M ' + ax1.toFixed(1) + ' ' + ay1.toFixed(1) + ' Q ' + cpx.toFixed(1) + ' ' + cpy.toFixed(1) + ' ' + ax2.toFixed(1) + ' ' + ay2.toFixed(1));
    }
    if (ovGuideArrowhead) {
      ovGuideArrowhead.setAttribute('d', 'M ' + (ax2 - 12).toFixed(1) + ' ' + (ay2 - 4).toFixed(1) + ' L ' + (ax2 + 2).toFixed(1) + ' ' + (ay2 + 1).toFixed(1) + ' L ' + (ax2 - 4).toFixed(1) + ' ' + (ay2 - 13).toFixed(1));
    }

    if (simCallout) {
      var callX = Math.max(76, Math.min(row.sw - 76, ax1));
      var callY = Math.max(96, ay1 - 18);
      simCallout.style.left = Math.round(callX) + 'px';
      simCallout.style.top = Math.round(callY) + 'px';
    }
    return tog;
  }

  function runGuideScenario() {
    resetAllOverlays();
    currentScenario = 'guide';
    setActiveScenarioTab('guide');
    setCapsuleMode('guide');
    setSimState('annotating');
    if (hintTextEl) hintTextEl.textContent = 'Click True Tone switch directly';

    var tog = positionGuideElements();
    if (wireCallEl) {
      wireCallEl.textContent = 'annotate_screen(shape: "circle", x: ' + tog.nx + ', y: ' + tog.ny + ', label: "Toggle here", intent: "Guide True Tone")';
    }

    scheduleSim(function () {
      if (ovSpotlight) ovSpotlight.classList.add('is-visible');
      if (ovSpotlightRim) ovSpotlightRim.classList.add('is-visible');
    }, 60);
    scheduleSim(function () {
      if (ovHandCircle) ovHandCircle.classList.add('is-drawn');
    }, 180);
    scheduleSim(function () {
      if (ovGuideArrow) ovGuideArrow.classList.add('is-drawn');
      if (ovGuideArrowhead) ovGuideArrowhead.classList.add('is-drawn');
      if (simCallout) simCallout.classList.add('is-visible');
    }, 320);
  }

  /* Scenario 3: TAKEOVER (triggered manually via tab OR live via real mouse movement) */
  function triggerTakeover(px, py) {
    resetAllOverlays();
    currentScenario = 'takeover';
    setActiveScenarioTab('takeover');
    setCapsuleMode('act');
    setSimState('yielded');
    if (wireCallEl) wireCallEl.textContent = 'yield_to_user(reason: "Physical mouse movement detected")';
    if (hintTextEl) hintTextEl.textContent = 'Control yielded · Click Resume';

    if (simYieldToast && screenEl) {
      var sr = screenEl.getBoundingClientRect();
      var tx = Math.max(64, Math.min((sr.width || 900) - 110, px + 16));
      var ty = Math.max(96, Math.min((sr.height || 460) - 52, py - 38));
      simYieldToast.style.transform = 'translate(' + Math.round(tx) + 'px, ' + Math.round(ty) + 'px)';
      simYieldToast.classList.add('is-visible');
    }
  }

  function runTakeoverScenario() {
    resetAllOverlays();
    currentScenario = 'takeover';
    setActiveScenarioTab('takeover');
    setCapsuleMode('act');
    setSimState('acting');

    var subj = getElCenterInScreen(simSubjectRow);
    moveGhostCursor(subj.px - 40, subj.py - 20);
    if (wireCallEl) wireCallEl.textContent = 'move(x: ' + subj.nx + ', y: ' + subj.ny + ', intent: "Navigating desktop")';

    scheduleSim(function () {
      triggerTakeover(subj.px + 60, subj.py + 12);
    }, reducedMotion ? 20 : 420);
  }

  /* Scenario 4: SAFETY CONFIRM */
  function positionConfirmElements() {
    var send = getElCenterInScreen(simSendBtn);
    if (ovConfirmReticle) {
      ovConfirmReticle.setAttribute('transform', 'translate(' + send.sx.toFixed(1) + ' ' + send.sy.toFixed(1) + ')');
    }
    if (simConfirmBar) {
      var barX = Math.max(150, Math.min(send.sw - 150, send.px));
      var barY = Math.min(send.sh - 34, send.py + 56);
      simConfirmBar.style.left = Math.round(barX) + 'px';
      simConfirmBar.style.top = Math.round(barY) + 'px';
    }
    return send;
  }

  function runConfirmScenario() {
    resetAllOverlays();
    currentScenario = 'confirm';
    setActiveScenarioTab('confirm');
    setCapsuleMode('act');
    setSimState('acting');
    if (simSendBtn) {
      simSendBtn.classList.remove('is-sent');
      simSendBtn.textContent = 'Send';
    }
    if (hintTextEl) hintTextEl.textContent = 'Press Enter to allow or Esc to deny';

    var send = positionConfirmElements();
    moveGhostCursor(send.px - 90, send.py - 60);
    scheduleSim(function () {
      moveGhostCursor(send.px, send.py);
    }, 80);

    scheduleSim(function () {
      setSimState('confirming');
      if (ovConfirmReticle) ovConfirmReticle.classList.add('is-visible');
      if (simConfirmBar) simConfirmBar.classList.add('is-visible');
      if (wireCallEl) {
        wireCallEl.textContent = 'request_confirmation(action_summary: "Click Send", reason: "COMMUNICATION_TOOL", x: ' + send.nx + ', y: ' + send.ny + ')';
      }
    }, reducedMotion ? 20 : 380);
  }

  function approveConfirm() {
    if (currentState !== 'confirming') return;
    var send = getElCenterInScreen(simSendBtn);
    if (simConfirmBar) simConfirmBar.classList.remove('is-visible');
    if (ovConfirmReticle) ovConfirmReticle.classList.remove('is-visible');
    setSimState('acting');
    spawnSimRipple(send.px, send.py, '#10B981');
    if (simSendBtn) {
      simSendBtn.classList.add('is-sent');
      simSendBtn.textContent = 'Sent ✓';
    }
    if (wireCallEl) {
      wireCallEl.textContent = 'click(x: ' + send.nx + ', y: ' + send.ny + ', safety_acknowledgement: true)';
    }
    scheduleSim(function () {
      setSimState('seeing');
      if (simCursor) simCursor.classList.remove('is-visible');
    }, 900);
  }

  function denyConfirm() {
    if (currentState !== 'confirming') return;
    if (simConfirmBar) simConfirmBar.classList.remove('is-visible');
    if (ovConfirmReticle) ovConfirmReticle.classList.remove('is-visible');
    if (simCursor) simCursor.classList.remove('is-visible');
    setSimState('seeing');
    if (wireCallEl) {
      wireCallEl.textContent = 'toolResponse(name: "request_confirmation", response: { approved: false })';
    }
  }

  function runVoiceOnlyMode() {
    resetAllOverlays();
    setCapsuleMode('voice');
    setSimState('listening');
    if (wireCallEl) wireCallEl.textContent = 'contextUpdate(tools: { tools: [] }) // Voice and vision Q&A';
    if (hintTextEl) hintTextEl.textContent = 'Voice only · Zero pointer tools';
  }

  function triggerAbortFlash() {
    resetAllOverlays();
    setSimState('aborted');
    if (simAbortToast) simAbortToast.classList.add('is-visible');
    if (wireCallEl) wireCallEl.textContent = 'emergencyStop(trigger: "Esc x2") // Cancelled pending tools';
    if (hintTextEl) hintTextEl.textContent = 'Stopped · Click Resume';
    scheduleSim(function () {
      setSimState('idle');
    }, 320);
    scheduleSim(function () {
      if (simAbortToast) simAbortToast.classList.remove('is-visible');
    }, 1100);
  }

  /* Bind Scenario Switcher & Stage Interactions */
  scenarioTabs.forEach(function (tab) {
    tab.addEventListener('click', function () {
      var name = tab.getAttribute('data-scenario');
      if (name === 'act') runActScenario();
      else if (name === 'guide') runGuideScenario();
      else if (name === 'takeover') runTakeoverScenario();
      else if (name === 'confirm') runConfirmScenario();
    });
  });

  capModeBtns.forEach(function (btn) {
    btn.addEventListener('click', function (e) {
      e.stopPropagation();
      var mode = btn.getAttribute('data-cap-mode');
      if (mode === 'act') runActScenario();
      else if (mode === 'guide') runGuideScenario();
      else if (mode === 'voice') runVoiceOnlyMode();
    });
  });

  if (capOrb) {
    capOrb.addEventListener('click', function (e) {
      e.stopPropagation();
      if (currentState === 'yielded' || currentState === 'idle') {
        runActScenario();
      } else {
        triggerAbortFlash();
      }
    });
  }

  if (capActionBtn) {
    capActionBtn.addEventListener('click', function (e) {
      e.stopPropagation();
      if (currentState === 'yielded' || currentState === 'idle') {
        runActScenario();
      } else {
        triggerAbortFlash();
      }
    });
  }

  if (confirmAllowBtn) confirmAllowBtn.addEventListener('click', approveConfirm);
  if (confirmDenyBtn) confirmDenyBtn.addEventListener('click', denyConfirm);

  // Interactive macOS switches inside simulated Display window
  document.querySelectorAll('.mac-switch').forEach(function (sw) {
    sw.addEventListener('click', function (e) {
      e.stopPropagation();
      var on = !sw.classList.contains('is-on');
      sw.classList.toggle('is-on', on);
      sw.setAttribute('aria-checked', on ? 'true' : 'false');
      if (sw === simTrueToneToggle && currentScenario === 'guide') {
        if (wireCallEl) {
          wireCallEl.textContent = on
            ? 'clear_annotations(intent: "User toggled True Tone on")'
            : 'annotate_screen(shape: "circle", label: "Toggle here")';
        }
      }
    });
  });

  // REAL PHYSICAL MOUSE TAKEOVER inside desktop stage during Act
  if (screenEl) {
    screenEl.addEventListener('pointermove', function (e) {
      if (currentScenario !== 'act' || currentState !== 'acting') return;
      if (Date.now() < takeoverGraceUntil) return;
      // Ignore movement over the docked capsule itself
      if (capsuleEl && capsuleEl.contains(e.target)) return;

      var sr = screenEl.getBoundingClientRect();
      var rx = e.clientX - sr.left;
      var ry = e.clientY - sr.top;

      if (lastPointer) {
        var dx = rx - lastPointer.x;
        var dy = ry - lastPointer.y;
        pointerAccum += Math.hypot(dx, dy);
        if (pointerAccum > 22) {
          triggerTakeover(rx, ry);
          return;
        }
      }
      lastPointer = { x: rx, y: ry };
    });

    screenEl.addEventListener('pointerleave', function () {
      lastPointer = null;
      pointerAccum = 0;
    });
  }

  // Keyboard support on focused stage: Enter/Esc for Confirm, Esc x2 for Abort
  var lastEscTime = 0;
  if (stage) {
    stage.addEventListener('keydown', function (e) {
      if (currentState === 'confirming') {
        if (e.key === 'Enter') {
          e.preventDefault();
          approveConfirm();
          return;
        }
        if (e.key === 'Escape') {
          e.preventDefault();
          denyConfirm();
          return;
        }
      }
      if (e.key === 'Escape') {
        var now = Date.now();
        if (now - lastEscTime < 450) {
          e.preventDefault();
          triggerAbortFlash();
          lastEscTime = 0;
        } else {
          lastEscTime = now;
        }
      }
    });
  }

  /* Live 16kHz Audio Waveform Canvas & 1fps Video Frame Pulse */
  var eqCanvas = document.getElementById('eq-canvas');
  var eqCtx = eqCanvas ? eqCanvas.getContext('2d') : null;
  var eqPhase = 0;

  function drawEqFrame() {
    if (!eqCtx || !eqCanvas) return;
    var w = eqCanvas.width;
    var h = eqCanvas.height;
    eqCtx.clearRect(0, 0, w, h);

    var barCount = 16;
    var gap = 3;
    var barW = (w - gap * (barCount - 1)) / barCount;
    var active = currentState !== 'idle' && currentState !== 'yielded';
    var color = currentState === 'acting' ? '#5B73FF' : (currentState === 'confirming' ? '#F59E0B' : '#38BDF8');

    eqCtx.fillStyle = active ? color : 'rgba(148, 163, 184, 0.35)';
    for (var i = 0; i < barCount; i++) {
      var env = Math.sin((i / (barCount - 1)) * Math.PI);
      var amp = active
        ? (0.24 + 0.72 * Math.abs(Math.sin(eqPhase + i * 0.58)) * env)
        : 0.14;
      var bh = Math.max(3, Math.round(amp * (h - 2)));
      var x = i * (barW + gap);
      var y = Math.round((h - bh) * 0.5);
      eqCtx.beginPath();
      eqCtx.roundRect(x, y, barW, bh, 2);
      eqCtx.fill();
    }

    if (!reducedMotion) {
      eqPhase += 0.11;
      requestAnimationFrame(drawEqFrame);
    }
  }
  drawEqFrame();

  setInterval(function () {
    var streaming = currentState !== 'idle' && currentState !== 'yielded' && currentState !== 'aborted';
    if (!streaming) return;
    if (capFrameDot) {
      capFrameDot.classList.add('is-pulsing');
      setTimeout(function () { capFrameDot.classList.remove('is-pulsing'); }, 180);
    }
    if (ribbonFramePulse) {
      ribbonFramePulse.classList.add('is-pulsing');
      setTimeout(function () { ribbonFramePulse.classList.remove('is-pulsing'); }, 180);
    }
  }, 1000);

  /* ========================================================================
     3. Section 2: Interactive Signal-Flow Architecture & Packet Inspector
     ======================================================================== */
  var protoNodes = document.querySelectorAll('.proto-node');
  var protoPipes = document.querySelectorAll('.proto-pipe');
  var inspectorTitle = document.getElementById('inspector-title');
  var inspectorChannel = document.getElementById('inspector-channel');
  var inspectorCode = document.getElementById('inspector-code');

  var protocolSpecs = {
    capture: {
      title: 'macOS Capture',
      channel: 'ScreenCaptureKit + AVAudioEngine (sharingType = .none)',
      hotPipes: [0],
      code: [
        '<span class="tok-c">// Mic stream: 16kHz mono Int16 PCM via VoiceProcessingIO AEC</span>',
        '{ <span class="tok-k">"realtimeInput"</span>: { <span class="tok-k">"audio"</span>: { <span class="tok-k">"mimeType"</span>: <span class="tok-s">"audio/pcm;rate=16000"</span>, <span class="tok-k">"data"</span>: <span class="tok-s">"&lt;pcm16_b64&gt;"</span> } } }',
        '',
        '<span class="tok-c">// Screen stream: 1fps JPEG excluding OpenSkyDive panels</span>',
        '{ <span class="tok-k">"realtimeInput"</span>: { <span class="tok-k">"video"</span>: { <span class="tok-k">"mimeType"</span>: <span class="tok-s">"image/jpeg"</span>, <span class="tok-k">"data"</span>: <span class="tok-s">"&lt;frame_1fps_b64&gt;"</span> } } }'
      ].join('\n')
    },
    live: {
      title: 'Gemini 4 Live',
      channel: 'wss://generativelanguage.googleapis.com/ws/...v1beta...BidiGenerateContent',
      hotPipes: [0, 1],
      code: [
        '{',
        '  <span class="tok-k">"setup"</span>: {',
        '    <span class="tok-k">"model"</span>: <span class="tok-s">"models/gemini-4-live"</span>,',
        '    <span class="tok-k">"generationConfig"</span>: {',
        '      <span class="tok-k">"responseModalities"</span>: [<span class="tok-s">"AUDIO"</span>], <span class="tok-k">"thinkingConfig"</span>: { <span class="tok-k">"thinkingLevel"</span>: <span class="tok-s">"MINIMAL"</span> },',
        '      <span class="tok-k">"mediaResolution"</span>: <span class="tok-s">"MEDIA_RESOLUTION_HIGH"</span>',
        '    },',
        '    <span class="tok-k">"proactivity"</span>: { <span class="tok-k">"proactiveAudio"</span>: <span class="tok-n">true</span>, <span class="tok-k">"proactiveVideo"</span>: <span class="tok-n">true</span> },',
        '    <span class="tok-k">"contextWindowCompression"</span>: { <span class="tok-k">"slidingWindow"</span>: {} }, <span class="tok-k">"sessionResumption"</span>: {}',
        '  }',
        '}',
        '<span class="tok-c">// Zero-reconnect mode switch (Act -> Guide -> Voice)</span>',
        '{ <span class="tok-k">"contextUpdate"</span>: { <span class="tok-k">"tools"</span>: { <span class="tok-k">"tools"</span>: [{ <span class="tok-k">"functionDeclarations"</span>: [<span class="tok-s">"annotate_screen"</span>, <span class="tok-s">"clear_annotations"</span>] }] } } }'
      ].join('\n')
    },
    router: {
      title: 'CU & Safety Router',
      channel: 'ENVIRONMENT_DESKTOP (0..999 grid) + 7 Safety Policy Categories',
      hotPipes: [1, 2],
      code: [
        '<span class="tok-c">// Server -> Client toolCall (top-left origin 0..999)</span>',
        '{ <span class="tok-k">"toolCall"</span>: { <span class="tok-k">"functionCalls"</span>: [{',
        '  <span class="tok-k">"id"</span>: <span class="tok-s">"fc_01"</span>, <span class="tok-k">"name"</span>: <span class="tok-s">"click"</span>,',
        '  <span class="tok-k">"args"</span>: { <span class="tok-k">"x"</span>: <span class="tok-n">750</span>, <span class="tok-k">"y"</span>: <span class="tok-n">750</span>, <span class="tok-k">"intent"</span>: <span class="tok-s">"Click Save Document"</span> }',
        '}] } }',
        '<span class="tok-c">// Client -> Server multimodal toolResponse with post-action JPEG</span>',
        '{ <span class="tok-k">"toolResponse"</span>: { <span class="tok-k">"functionResponses"</span>: [{',
        '  <span class="tok-k">"id"</span>: <span class="tok-s">"fc_01"</span>, <span class="tok-k">"name"</span>: <span class="tok-s">"click"</span>, <span class="tok-k">"response"</span>: { <span class="tok-k">"status"</span>: <span class="tok-s">"ok"</span> },',
        '  <span class="tok-k">"parts"</span>: [{ <span class="tok-k">"inlineData"</span>: { <span class="tok-k">"mimeType"</span>: <span class="tok-s">"image/jpeg"</span>, <span class="tok-k">"data"</span>: <span class="tok-s">"&lt;after_b64&gt;"</span> } }],',
        '  <span class="tok-k">"scheduling"</span>: <span class="tok-s">"WHEN_IDLE"</span>',
        '}] } }'
      ].join('\n')
    },
    native: {
      title: 'Native macOS Execution',
      channel: 'CGEvent (.cghidEventTap) + Click-through NSPanel (.screenSaver)',
      hotPipes: [2],
      code: [
        '<span class="tok-c">// Map 0..999 directly onto CGDisplayBounds logical points (Retina-safe)</span>',
        '<span class="tok-k">let</span> pt = CGPoint(x: bounds.origin.x + Double(x) / <span class="tok-n">1000.0</span> * bounds.width,',
        '                 y: bounds.origin.y + Double(y) / <span class="tok-n">1000.0</span> * bounds.height)',
        '<span class="tok-c">// Tag synthetic events so real physical mouse movement triggers instant yield</span>',
        'event.setIntegerValueField(.eventSourceUserData, value: <span class="tok-n">0x4F53_4456_0001_0001</span>)',
        'overlayPanel.ignoresMouseEvents = <span class="tok-n">true</span>; overlayPanel.sharingType = .none'
      ].join('\n')
    }
  };

  function selectProtocolNode(key) {
    var spec = protocolSpecs[key];
    if (!spec) return;
    protoNodes.forEach(function (node) {
      var active = node.getAttribute('data-node') === key;
      node.classList.toggle('is-active', active);
      node.setAttribute('aria-selected', active ? 'true' : 'false');
    });
    protoPipes.forEach(function (pipe) {
      var idx = Number(pipe.getAttribute('data-pipe'));
      pipe.classList.toggle('is-hot', spec.hotPipes.indexOf(idx) !== -1);
    });
    if (inspectorTitle) inspectorTitle.textContent = spec.title;
    if (inspectorChannel) inspectorChannel.textContent = spec.channel;
    if (inspectorCode) inspectorCode.innerHTML = spec.code;
  }

  protoNodes.forEach(function (node) {
    node.addEventListener('click', function () {
      selectProtocolNode(node.getAttribute('data-node'));
    });
    node.addEventListener('mouseenter', function () {
      selectProtocolNode(node.getAttribute('data-node'));
    });
  });

  selectProtocolNode('capture');

  /* ========================================================================
     4. Section 3: Visual Gemini 4 Primitive Playground (0..999 Grid)
     ======================================================================== */
  var primTiles = document.querySelectorAll('.prim-tile');
  var pgCanvas = document.getElementById('pg-canvas');
  var pgSvg = document.getElementById('pg-svg');
  var pgHud = document.getElementById('pg-hud');
  var pgCursor = document.getElementById('pg-cursor');
  var pgCrossX = document.getElementById('pg-cross-x');
  var pgCrossY = document.getElementById('pg-cross-y');
  var pgCoordReadout = document.getElementById('pg-coord-readout');
  var pgJsonEl = document.getElementById('pg-json');
  var pgShapePicker = document.getElementById('pg-shape-picker');
  var shapeOpts = document.querySelectorAll('.shape-opt');

  var activePrim = 'click';
  var activeShape = 'circle';
  var pgX = 620;
  var pgY = 410;

  function buildPrimPayload(name, x, y) {
    var ex = Math.min(940, x + 220);
    var ey = Math.min(900, y + 150);
    switch (name) {
      case 'click':
        return { name: 'click', args: { x: x, y: y, intent: 'Click target control' } };
      case 'double_click':
        return { name: 'double_click', args: { x: x, y: y, intent: 'Open item' } };
      case 'right_click':
        return { name: 'right_click', args: { x: x, y: y, intent: 'Open context menu' } };
      case 'move':
        return { name: 'move', args: { x: x, y: y, intent: 'Hover element' } };
      case 'type':
        return { name: 'type', args: { text: 'OpenSkyDive', press_enter: true, intent: 'Type query' } };
      case 'hotkey':
        return { name: 'hotkey', args: { keys: ['Command', 'c'], intent: 'Copy selection' } };
      case 'press_key':
        return { name: 'press_key', args: { key: 'Return', intent: 'Confirm action' } };
      case 'scroll':
        return { name: 'scroll', args: { x: x, y: y, direction: 'down', magnitude_in_pixels: 300, intent: 'Scroll list' } };
      case 'drag_and_drop':
        return { name: 'drag_and_drop', args: { start_x: x, start_y: y, end_x: ex, end_y: ey, intent: 'Move item' } };
      case 'wait':
        return { name: 'wait', args: { seconds: 2, intent: 'Wait for window paint' } };
      case 'annotate_screen':
        if (activeShape === 'arrow') {
          return { name: 'annotate_screen', args: { shape: 'arrow', x: Math.max(80, x - 200), y: Math.max(80, y - 140), end_x: x, end_y: y, label: 'Click here', intent: 'Guide target' } };
        }
        return { name: 'annotate_screen', args: { shape: activeShape, x: x, y: y, radius: 95, label: 'Target', intent: 'Highlight control' } };
      case 'clear_annotations':
        return { name: 'clear_annotations', args: { intent: 'Reset spatial overlay' } };
      case 'request_confirmation':
        return { name: 'request_confirmation', args: { action_summary: 'Delete item', reason: 'SENSITIVE_DATA_MODIFICATION', x: x, y: y } };
      case 'yield_to_user':
        return { name: 'yield_to_user', args: { reason: 'Enter password or 2FA code' } };
      default:
        return { name: 'click', args: { x: x, y: y, intent: 'Click target' } };
    }
  }

  function svgEl(tag, attrs) {
    var el = document.createElementNS('http://www.w3.org/2000/svg', tag);
    Object.keys(attrs).forEach(function (k) { el.setAttribute(k, String(attrs[k])); });
    return el;
  }

  function animateSvgRipple(cx, cy, color, delay, dashed) {
    setTimeout(function () {
      if (!pgSvg) return;
      var c = svgEl('circle', {
        cx: cx.toFixed(1), cy: cy.toFixed(1), r: 7, fill: 'none', stroke: color, 'stroke-width': 2.6,
        opacity: 0.95
      });
      if (dashed) c.setAttribute('stroke-dasharray', '6 4');
      pgSvg.appendChild(c);
      var start = performance.now();
      var dur = reducedMotion ? 10 : 480;
      function frame(now) {
        var t = Math.min(1, (now - start) / dur);
        var ease = 1 - Math.pow(1 - t, 3);
        c.setAttribute('r', (7 + ease * 36).toFixed(1));
        c.setAttribute('opacity', (0.95 * (1 - t)).toFixed(2));
        if (t < 1) requestAnimationFrame(frame);
      }
      requestAnimationFrame(frame);
    }, delay || 0);
  }

  function renderPrimitiveDemo(name, x, y) {
    if (!pgCanvas || !pgSvg || !pgHud || !pgCursor) return;
    var rect = pgCanvas.getBoundingClientRect();
    var cw = Math.max(1, Math.round(rect.width || 480));
    var ch = Math.max(1, Math.round(rect.height || 316));
    pgSvg.setAttribute('viewBox', '0 0 ' + cw + ' ' + ch);

    var px = (x / 1000) * cw;
    var py = (y / 1000) * ch;

    pgSvg.innerHTML = '';
    pgHud.innerHTML = '';

    var isGuide = name === 'annotate_screen' || name === 'clear_annotations';
    pgCursor.style.opacity = isGuide ? '0' : '1';
    pgCursor.style.transform = 'translate(' + Math.round(px) + 'px, ' + Math.round(py) + 'px)';

    if (pgShapePicker) pgShapePicker.hidden = name !== 'annotate_screen';
    if (pgCoordReadout) pgCoordReadout.textContent = 'x: ' + x + ', y: ' + y;

    var payload = buildPrimPayload(name, x, y);
    if (pgJsonEl) pgJsonEl.textContent = JSON.stringify(payload, null, 2);

    if (name === 'click') {
      animateSvgRipple(px, py, '#5B73FF', 0, false);
      pgSvg.appendChild(svgEl('circle', { cx: px.toFixed(1), cy: py.toFixed(1), r: 4.5, fill: '#5B73FF' }));
    } else if (name === 'double_click') {
      animateSvgRipple(px, py, '#5B73FF', 0, false);
      animateSvgRipple(px, py, '#38BDF8', 130, false);
      pgSvg.appendChild(svgEl('circle', { cx: px.toFixed(1), cy: py.toFixed(1), r: 4.5, fill: '#5B73FF' }));
    } else if (name === 'right_click') {
      animateSvgRipple(px, py, '#5B73FF', 0, true);
      pgHud.innerHTML = '<div class="pg-pill" style="left:' + Math.min(82, Math.max(18, x / 10)) + '%;top:' + Math.min(86, Math.max(24, y / 10)) + '%;">Copy · Inspect</div>';
    } else if (name === 'move') {
      var sx = Math.max(36, px - cw * 0.22);
      var sy = Math.max(36, py - ch * 0.18);
      pgSvg.appendChild(svgEl('path', {
        d: 'M ' + sx.toFixed(1) + ' ' + sy.toFixed(1) + ' Q ' + ((sx + px) / 2).toFixed(1) + ' ' + (sy - 20).toFixed(1) + ' ' + px.toFixed(1) + ' ' + py.toFixed(1),
        fill: 'none', stroke: '#5B73FF', 'stroke-width': 2.5, 'stroke-dasharray': '7 6', 'stroke-linecap': 'round'
      }));
      pgSvg.appendChild(svgEl('circle', { cx: sx.toFixed(1), cy: sy.toFixed(1), r: 5, fill: '#38BDF8' }));
    } else if (name === 'type') {
      pgSvg.appendChild(svgEl('rect', { x: Math.max(12, px - 64).toFixed(1), y: Math.max(12, py - 18).toFixed(1), width: 128, height: 36, rx: 8, fill: 'rgba(91,115,255,0.16)', stroke: '#5B73FF', 'stroke-width': 2 }));
      pgHud.innerHTML = '<div class="pg-pill" style="left:' + Math.min(80, Math.max(20, x / 10)) + '%;top:' + Math.min(84, Math.max(24, y / 10)) + '%;"><span>⌨ "OpenSkyDive"</span><kbd>↩</kbd></div>';
    } else if (name === 'hotkey') {
      pgHud.innerHTML = '<div class="pg-pill" style="left:' + Math.min(82, Math.max(18, x / 10)) + '%;top:' + Math.min(84, Math.max(24, y / 10)) + '%;"><kbd>⌘</kbd><kbd>C</kbd></div>';
    } else if (name === 'press_key') {
      pgHud.innerHTML = '<div class="pg-pill" style="left:' + Math.min(82, Math.max(18, x / 10)) + '%;top:' + Math.min(84, Math.max(24, y / 10)) + '%;"><kbd>Return ↩</kbd></div>';
    } else if (name === 'scroll') {
      for (var i = 0; i < 3; i++) {
        var cy = py - 24 + i * 20;
        pgSvg.appendChild(svgEl('path', {
          d: 'M ' + (px - 16).toFixed(1) + ' ' + cy.toFixed(1) + ' L ' + px.toFixed(1) + ' ' + (cy + 12).toFixed(1) + ' L ' + (px + 16).toFixed(1) + ' ' + cy.toFixed(1),
          fill: 'none', stroke: '#38BDF8', 'stroke-width': 3, 'stroke-linecap': 'round', 'stroke-linejoin': 'round',
          opacity: (0.45 + i * 0.25).toFixed(2)
        }));
      }
    } else if (name === 'drag_and_drop') {
      var ex = (Math.min(920, x + 220) / 1000) * cw;
      var ey = (Math.min(880, y + 150) / 1000) * ch;
      pgSvg.appendChild(svgEl('circle', { cx: px.toFixed(1), cy: py.toFixed(1), r: 6, fill: '#38BDF8' }));
      pgSvg.appendChild(svgEl('path', {
        d: 'M ' + px.toFixed(1) + ' ' + py.toFixed(1) + ' Q ' + ((px + ex) / 2 + 16).toFixed(1) + ' ' + (py - 14).toFixed(1) + ' ' + ex.toFixed(1) + ' ' + ey.toFixed(1),
        fill: 'none', stroke: '#5B73FF', 'stroke-width': 2.6, 'stroke-dasharray': '7 5', 'stroke-linecap': 'round'
      }));
      pgSvg.appendChild(svgEl('circle', { cx: ex.toFixed(1), cy: ey.toFixed(1), r: 9, fill: 'none', stroke: '#5B73FF', 'stroke-width': 2.5 }));
      pgCursor.style.transform = 'translate(' + Math.round(ex) + 'px, ' + Math.round(ey) + 'px)';
    } else if (name === 'wait') {
      pgSvg.appendChild(svgEl('circle', { cx: px.toFixed(1), cy: py.toFixed(1), r: 24, fill: 'none', stroke: 'rgba(148,163,184,0.35)', 'stroke-width': 3 }));
      pgSvg.appendChild(svgEl('circle', { cx: px.toFixed(1), cy: py.toFixed(1), r: 24, fill: 'none', stroke: '#38BDF8', 'stroke-width': 3, 'stroke-dasharray': '96 60', 'stroke-linecap': 'round' }));
      pgHud.innerHTML = '<div class="pg-pill pg-pill--cyan" style="left:' + Math.min(82, Math.max(18, x / 10)) + '%;top:' + Math.min(86, Math.max(24, y / 10)) + '%;">2s</div>';
    } else if (name === 'annotate_screen') {
      if (activeShape === 'circle') {
        pgSvg.appendChild(svgEl('circle', { cx: px.toFixed(1), cy: py.toFixed(1), r: 34, fill: 'rgba(34,211,238,0.08)', stroke: '#22D3EE', 'stroke-width': 3, 'stroke-dasharray': '196 18', 'stroke-linecap': 'round' }));
      } else if (activeShape === 'box') {
        pgSvg.appendChild(svgEl('rect', { x: (px - 56).toFixed(1), y: (py - 30).toFixed(1), width: 112, height: 60, rx: 10, fill: 'rgba(34,211,238,0.10)', stroke: '#22D3EE', 'stroke-width': 2.8 }));
      } else if (activeShape === 'arrow') {
        var ax = Math.max(28, px - 104);
        var ay = Math.max(28, py - 68);
        pgSvg.appendChild(svgEl('path', { d: 'M ' + ax.toFixed(1) + ' ' + ay.toFixed(1) + ' Q ' + (px - 28).toFixed(1) + ' ' + (ay - 10).toFixed(1) + ' ' + (px - 6).toFixed(1) + ' ' + (py - 6).toFixed(1), fill: 'none', stroke: '#22D3EE', 'stroke-width': 3, 'stroke-linecap': 'round' }));
        pgSvg.appendChild(svgEl('path', { d: 'M ' + (px - 20).toFixed(1) + ' ' + (py - 9).toFixed(1) + ' L ' + (px - 4).toFixed(1) + ' ' + (py - 4).toFixed(1) + ' L ' + (px - 10).toFixed(1) + ' ' + (py - 20).toFixed(1), fill: 'none', stroke: '#22D3EE', 'stroke-width': 3, 'stroke-linecap': 'round', 'stroke-linejoin': 'round' }));
      } else if (activeShape === 'spotlight') {
        var defs = svgEl('defs', {});
        var mask = svgEl('mask', { id: 'pg-spot' });
        mask.appendChild(svgEl('rect', { width: cw, height: ch, fill: 'white' }));
        mask.appendChild(svgEl('rect', { x: (px - 58).toFixed(1), y: (py - 32).toFixed(1), width: 116, height: 64, rx: 12, fill: 'black' }));
        defs.appendChild(mask);
        pgSvg.appendChild(defs);
        pgSvg.appendChild(svgEl('rect', { width: cw, height: ch, fill: 'rgba(6,13,23,0.68)', mask: 'url(#pg-spot)' }));
        pgSvg.appendChild(svgEl('rect', { x: (px - 58).toFixed(1), y: (py - 32).toFixed(1), width: 116, height: 64, rx: 12, fill: 'none', stroke: '#22D3EE', 'stroke-width': 2.4 }));
      }
      pgHud.innerHTML = '<div class="pg-pill pg-pill--cyan" style="left:' + Math.min(82, Math.max(18, x / 10)) + '%;top:' + Math.max(20, (y / 10) - 12) + '%;">Target</div>';
    } else if (name === 'clear_annotations') {
      pgHud.innerHTML = '<div class="pg-pill pg-pill--cyan" style="left:50%;top:55%;">Overlay cleared</div>';
    } else if (name === 'request_confirmation') {
      pgSvg.appendChild(svgEl('circle', { cx: px.toFixed(1), cy: py.toFixed(1), r: 30, fill: 'rgba(245,158,11,0.12)', stroke: '#F59E0B', 'stroke-width': 2.6 }));
      pgSvg.appendChild(svgEl('circle', { cx: px.toFixed(1), cy: py.toFixed(1), r: 18, fill: 'none', stroke: '#F59E0B', 'stroke-width': 2 }));
      pgHud.innerHTML = '<div class="pg-pill pg-pill--amber" style="left:' + Math.min(78, Math.max(22, x / 10)) + '%;top:' + Math.min(88, Math.max(28, y / 10 + 22)) + '%;">Delete item · <kbd>✕ Esc</kbd> <kbd>✓ ⏎</kbd></div>';
    } else if (name === 'yield_to_user') {
      pgCursor.style.opacity = '0.28';
      pgHud.innerHTML = '<div class="pg-pill pg-pill--amber" style="left:' + Math.min(78, Math.max(22, x / 10)) + '%;top:' + Math.min(82, Math.max(24, y / 10)) + '%;">✋ Yielded to human</div>';
    }
  }

  primTiles.forEach(function (tile) {
    tile.addEventListener('click', function () {
      activePrim = tile.getAttribute('data-prim');
      primTiles.forEach(function (t) { t.classList.toggle('is-active', t === tile); });
      renderPrimitiveDemo(activePrim, pgX, pgY);
    });
  });

  shapeOpts.forEach(function (opt) {
    opt.addEventListener('click', function () {
      activeShape = opt.getAttribute('data-shape');
      shapeOpts.forEach(function (o) { o.classList.toggle('is-active', o === opt); });
      renderPrimitiveDemo('annotate_screen', pgX, pgY);
    });
  });

  if (pgCanvas) {
    pgCanvas.addEventListener('pointermove', function (e) {
      var rect = pgCanvas.getBoundingClientRect();
      var rx = Math.max(0, Math.min(rect.width, e.clientX - rect.left));
      var ry = Math.max(0, Math.min(rect.height, e.clientY - rect.top));
      var nx = Math.min(999, Math.max(0, Math.round((rx / rect.width) * 1000)));
      var ny = Math.min(999, Math.max(0, Math.round((ry / rect.height) * 1000)));
      if (pgCrossX) pgCrossX.style.left = Math.round(rx) + 'px';
      if (pgCrossY) pgCrossY.style.top = Math.round(ry) + 'px';
      if (pgCoordReadout) pgCoordReadout.textContent = 'x: ' + nx + ', y: ' + ny;
    });

    pgCanvas.addEventListener('click', function (e) {
      var rect = pgCanvas.getBoundingClientRect();
      pgX = Math.min(999, Math.max(0, Math.round(((e.clientX - rect.left) / rect.width) * 1000)));
      pgY = Math.min(999, Math.max(0, Math.round(((e.clientY - rect.top) / rect.height) * 1000)));
      renderPrimitiveDemo(activePrim, pgX, pgY);
    });

    pgCanvas.addEventListener('keydown', function (e) {
      if (e.key === 'Enter' || e.key === ' ') {
        e.preventDefault();
        renderPrimitiveDemo(activePrim, pgX, pgY);
      }
    });
  }

  /* ========================================================================
     5. Section 4: Install Mode Switch, 1-Click Copy & Gate Tiles
     ======================================================================== */
  var installTabs = document.querySelectorAll('.install-tab');
  var installCmdEl = document.getElementById('install-cmd');
  var copyBtn = document.getElementById('copy-cmd-btn');
  var copyLabel = document.getElementById('copy-cmd-label');

  var installCommands = {
    run: 'git clone https://github.com/qkunio/OpenSkyDive.git && cd OpenSkyDive && GEMINI_API_KEY="your_key" ./scripts/build-app.sh --run',
    build: 'git clone https://github.com/qkunio/OpenSkyDive.git && cd OpenSkyDive && ./scripts/build-app.sh'
  };

  installTabs.forEach(function (tab) {
    tab.addEventListener('click', function () {
      var mode = tab.getAttribute('data-cmd');
      installTabs.forEach(function (t) {
        var active = t === tab;
        t.classList.toggle('is-active', active);
        t.setAttribute('aria-selected', active ? 'true' : 'false');
      });
      if (installCmdEl && installCommands[mode]) {
        installCmdEl.textContent = installCommands[mode];
      }
    });
  });

  if (copyBtn && installCmdEl) {
    copyBtn.addEventListener('click', function () {
      var text = installCmdEl.textContent || '';
      function markCopied() {
        copyBtn.classList.add('is-copied');
        if (copyLabel) copyLabel.textContent = 'Copied';
        setTimeout(function () {
          copyBtn.classList.remove('is-copied');
          if (copyLabel) copyLabel.textContent = 'Copy';
        }, 1600);
      }
      if (navigator.clipboard && navigator.clipboard.writeText) {
        navigator.clipboard.writeText(text).then(markCopied, markCopied);
      } else {
        markCopied();
      }
    });
  }

  document.querySelectorAll('.gate-tile').forEach(function (tile) {
    tile.addEventListener('click', function () {
      var ready = !tile.classList.contains('is-ready');
      tile.classList.toggle('is-ready', ready);
      tile.setAttribute('aria-pressed', ready ? 'true' : 'false');
    });
  });

  /* ========================================================================
     6. Initial Boot & Responsive Recalculation
     ======================================================================== */
  window.addEventListener('resize', function () {
    var activeTab = document.querySelector('.scenario-tab.is-active');
    if (activeTab) positionThumb(activeTab);
    if (currentScenario === 'act' && currentState === 'acting') {
      var subj = getElCenterInScreen(simSubjectRow);
      moveGhostCursor(subj.px, subj.py);
    }
    if (currentScenario === 'guide') positionGuideElements();
    if (currentScenario === 'confirm') positionConfirmElements();
    renderPrimitiveDemo(activePrim, pgX, pgY);
  });

  requestAnimationFrame(function () {
    var initialTab = document.querySelector('.scenario-tab.is-active');
    if (initialTab) positionThumb(initialTab);
    runActScenario();
    renderPrimitiveDemo(activePrim, pgX, pgY);
  });
})();
