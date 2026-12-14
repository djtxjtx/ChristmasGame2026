/* 루돌프의 종소리 기억하기 — 종이 차례로 반짝이고 소리를 내면 같은 차례로 누르는 기억 게임.
 * 공통 인터페이스: load/start/pause/resume/end/submit/destroy. 로그인·코인·결과 화면은 프레임워크가 처리한다.
 * 색을 구별하기 어려운 학생을 위해 종마다 그림·소리·반짝임(크기·빛 테두리)을 함께 쓴다. 소리를 꺼도 불빛만으로 할 수 있다. */
XmasGame.define(function (ctx) {
  'use strict';
  var S = ctx.settings;
  var BELLS = [
    { icon: '🔔', name: '빨강 종', color: '#d32f2f', tone: 523.25 },
    { icon: '🎄', name: '초록 트리', color: '#2e7d32', tone: 587.33 },
    { icon: '⭐', name: '노랑 별', color: '#f9a825', tone: 659.25 },
    { icon: '🎁', name: '파랑 선물', color: '#1565c0', tone: 783.99 },
    { icon: '⛄', name: '하양 눈사람', color: '#eceff1', tone: 880.0 },
    { icon: '🦌', name: '갈색 루돌프', color: '#6d4c41', tone: 1046.5 }
  ];
  var nBells = Math.max(3, Math.min(6, S.bells | 0));
  var startLen = Math.max(1, S.start_len | 0), goal = Math.max(startLen, S.goal_len | 0);
  var flashMs = Math.max(200, S.flash_ms | 0), timeLimit = S.time_limit;
  var big = !!ctx.bigTouch, minPx = big ? 96 : 72;
  var root, grid, banner, muteBtn, btns = [], seq = [], len = startLen, lives = S.lives, score = 0, rounds = 0, mistakes = 0;
  var phase = 'idle';           // show | input | wait | done
  var inputIdx = 0, expected = [], events = [], phaseStart = 0, nextAt = 0, nextFn = null;
  var stopLoop = null, ended = false, success = 0, ignoredTaps = 0, showCount = 0;
  var actx = null, muted = false, listeners = [];
  try { muted = localStorage.getItem('xmas_bell_mute') === '1'; } catch (e) { }

  function on(el, ev, fn, opt) { el.addEventListener(ev, fn, opt); listeners.push([el, ev, fn, opt]); }
  function el(tag, cls, txt) { var e = document.createElement(tag); if (cls) e.className = cls; if (txt !== undefined) e.textContent = txt; return e; }
  function rnd(n) { return Math.floor(Math.random() * n); }
  function addStep() {   // 같은 종이 3번 연속 나오지 않게
    var b;
    do { b = rnd(nBells); } while (seq.length >= 2 && seq[seq.length - 1] === b && seq[seq.length - 2] === b);
    seq.push(b);
  }
  function isSilentRound() { return S.silent_last > 0 && len > goal - S.silent_last; }
  function isReverseRound() { return S.reverse_last > 0 && len > goal - S.reverse_last; }

  /* ---------- 소리 ---------- */
  function tone(i, ms) {
    if (muted) return;
    try {
      if (!actx) actx = new (window.AudioContext || window.webkitAudioContext)();
      if (actx.state === 'suspended') actx.resume();
      var o = actx.createOscillator(), g = actx.createGain();
      o.type = 'triangle'; o.frequency.value = BELLS[i].tone;
      g.gain.setValueAtTime(0.0001, actx.currentTime);
      g.gain.exponentialRampToValueAtTime(0.25, actx.currentTime + 0.02);
      g.gain.exponentialRampToValueAtTime(0.0001, actx.currentTime + ms / 1000);
      o.connect(g); g.connect(actx.destination); o.start(); o.stop(actx.currentTime + ms / 1000 + 0.05);
    } catch (e) { }
  }
  function buzz() {
    if (muted) return;
    try {
      if (!actx) return;
      var o = actx.createOscillator(), g = actx.createGain();
      o.type = 'sawtooth'; o.frequency.value = 140; g.gain.value = 0.12;
      o.connect(g); g.connect(actx.destination); o.start(); o.stop(actx.currentTime + 0.25);
    } catch (e) { }
  }

  /* ---------- 화면 ---------- */
  function light(i, onOff) { if (btns[i]) btns[i].classList.toggle('lit', !!onOff); }
  function setBanner(text, cls) { banner.textContent = text; banner.className = 'bm-banner ' + (cls || ''); }
  function hud() { ctx.hud({ score: score, text: '❤️×' + lives + ' · ' + len + '/' + goal }); }
  function layout() {
    if (!grid) return;
    var w = ctx.width - 24, h = ctx.height - 170;
    var gap = 12;
    // 2~3열: 3열에 최소 크기(72px, lv1·보조 96px)가 들어가지 않으면 2열
    var cols = nBells === 4 ? 2 : (3 * minPx + 2 * gap <= w ? 3 : 2);
    var rows = Math.ceil(nBells / cols);
    var size = Math.floor(Math.min((w - gap * (cols - 1)) / cols, (h - gap * (rows - 1)) / rows, 150));
    if (size < minPx) size = minPx;   // 최소 72px(lv1·보조 모드 96px)
    grid.style.gridTemplateColumns = 'repeat(' + cols + ', ' + size + 'px)';
    btns.forEach(function (b) { b.style.width = size + 'px'; b.style.height = size + 'px'; b.style.fontSize = Math.round(size * 0.5) + 'px'; });
  }

  /* ---------- 라운드 진행 ---------- */
  function later(sec, fn) { nextAt = ctx.elapsed() + sec; nextFn = fn; }
  function showRound() {
    phase = 'show'; inputIdx = 0; showCount++;
    btns.forEach(function (b) { b.classList.remove('lit', 'press', 'wrong', 'hintlit'); });
    var silent = isSilentRound();
    setBanner(silent ? '잘 보세요 👀 (소리 없이 불빛만)' : '잘 보세요 👀', 'watch');
    root.classList.add('showing');
    events = [];
    var t = 0.6, on = flashMs * 0.62 / 1000, step = flashMs / 1000;
    seq.slice(0, len).forEach(function (b) {
      events.push({ t: t, fn: function () { light(b, true); if (!silent) tone(b, flashMs * 0.6); } });
      events.push({ t: t + on, fn: function () { light(b, false); } });
      t += step;
    });
    events.push({ t: t + 0.2, fn: startInput });
    phaseStart = ctx.elapsed();
  }
  function startInput() {
    phase = 'input'; inputIdx = 0;
    root.classList.remove('showing');
    var rev = isReverseRound();
    expected = seq.slice(0, len);
    if (rev) expected = expected.slice().reverse();
    setBanner(rev ? '거꾸로 눌러요 🔄👆' : '이제 눌러요 👆', 'go');
  }
  function press(i) {
    if (ended) return;
    if (phase !== 'input') { ignoredTaps++; return; }   // 보여주는 동안·기다리는 동안은 반응하지 않음
    var b = btns[i];
    b.classList.remove('press'); void b.offsetWidth; b.classList.add('press');
    light(i, true); setTimeout(function () { light(i, false); }, 180);
    if (i === expected[inputIdx]) {
      tone(i, 220);
      inputIdx++;
      if (inputIdx >= expected.length) roundOk();
    } else {
      wrong(i);
    }
  }
  function roundOk() {
    rounds++;
    score += len * 10;
    phase = 'wait';
    hud();
    if (len >= goal) {
      success = 1;
      var left = Math.max(0, Math.floor(timeLimit - ctx.elapsed()));
      score += lives * 30 + left;                     // 성공 보너스: 남은 목숨 × 30 + 남은 시간(초)
      hud();
      setBanner('미션 성공! 🎉', 'win');
      later(1.0, function () { finish(); });
      return;
    }
    setBanner('잘했어요! ✨ 하나 더 길어져요', 'ok');
    len++;
    if (seq.length < len) addStep();
    later(1.0, showRound);
  }
  function wrong(i) {
    mistakes++;
    lives--;
    phase = 'wait';
    buzz(); ctx.vibrate(120);
    btns[i].classList.add('wrong');
    hud();
    if (lives <= 0) {
      setBanner('목숨이 다 떨어졌어요', 'bad');
      later(1.2, function () { finish(); });
      return;
    }
    var correct = expected[inputIdx];
    if (S.hint_on_wrong) {   // lv1·보조 모드: 정답 종을 한 번 더 반짝여 알려 줌
      setBanner('이 종이었어요! 👉 ' + BELLS[correct].icon, 'bad');
      later(0.5, function () {
        btns[correct].classList.add('hintlit'); tone(correct, 400);
        later(1.1, function () { btns[correct].classList.remove('hintlit'); showRound(); });
      });
    } else {
      setBanner('아쉬워요! 같은 차례를 다시 보여 줄게요', 'bad');
      later(1.3, showRound);   // 같은 라운드 다시 보여 주기
    }
  }
  function finish() {
    if (ended) return;
    phase = 'done';
    ctx.complete();
  }

  function frame() {
    if (ended) return;
    var now = ctx.elapsed();
    var left = timeLimit - now;
    ctx.hud({ time: left });
    if (left <= 0 && phase !== 'done') { setBanner('시간이 끝났어요', 'bad'); phase = 'done'; ctx.complete(); return; }
    if (phase === 'show') {
      var t = now - phaseStart;
      while (events.length && events[0].t <= t) events.shift().fn();
    }
    if (nextFn && now >= nextAt) { var f = nextFn; nextFn = null; f(); }
  }

  if (location.search.indexOf('debug=1') >= 0) {
    window.__bellDebug = {
      get phase() { return phase; }, get expected() { return expected.slice(); }, get sequence() { return seq.slice(0, len); },
      get len() { return len; }, get goal() { return goal; }, get lives() { return lives; }, get score() { return score; },
      get ignoredTaps() { return ignoredTaps; }, get showCount() { return showCount; }, get muted() { return muted; },
      get reverse() { return isReverseRound(); }, get silent() { return isSilentRound(); }, get bells() { return nBells; }
    };
  }

  return {
    load: function () {
      root = el('div', 'g-bell-memory' + (big ? ' bm-big' : ''));
      banner = el('div', 'bm-banner', '');
      banner.setAttribute('aria-live', 'polite');
      muteBtn = el('button', 'bm-mute', muted ? '🔇' : '🔊');
      muteBtn.type = 'button';
      muteBtn.setAttribute('aria-label', '소리 켜기/끄기');
      on(muteBtn, 'pointerdown', function (e) {
        e.preventDefault(); e.stopPropagation();
        muted = !muted; muteBtn.textContent = muted ? '🔇' : '🔊';
        try { localStorage.setItem('xmas_bell_mute', muted ? '1' : '0'); } catch (x) { }
      });
      grid = el('div', 'bm-grid');
      for (var i = 0; i < nBells; i++) {
        (function (i) {
          var b = el('button', 'bm-bell');
          b.type = 'button';
          b.style.setProperty('--c', BELLS[i].color);
          b.setAttribute('aria-label', BELLS[i].name);
          b.setAttribute('data-bell', String(i));
          b.appendChild(el('span', 'bm-icon', BELLS[i].icon));
          on(b, 'pointerdown', function (e) { e.preventDefault(); press(i); });
          btns.push(b); grid.appendChild(b);
        })(i);
      }
      root.appendChild(muteBtn); root.appendChild(banner); root.appendChild(grid);
      ctx.root.appendChild(root);
      for (var k = 0; k < len; k++) addStep();
      layout();
      ctx.onResize(layout);
      setBanner('잘 보세요 👀', 'watch');
      hud();
    },
    start: function () {
      stopLoop = ctx.loop(frame);
      // 게임 시작 직후 손가락 시범(lv1·보조 4초, 그 외 2.5초)이 끝난 뒤 첫 라운드를 보여 준다(시범에 가려지지 않게)
      setBanner('준비해요…', 'watch');
      phase = 'wait';
      later((big ? 4.0 : 2.5) + 0.3, showRound);
    },
    pause: function () { btns.forEach(function (b) { b.classList.remove('lit'); }); },
    resume: function () {
      // 진행 중이던 라운드를 처음부터 다시 보여 준다(누르던 순서는 처음부터)
      if (!ended && (phase === 'show' || phase === 'input')) showRound();
    },
    end: function () { ended = true; if (stopLoop) stopLoop(); },
    submit: function () {
      return { score: score, rounds: rounds, max_len: success ? goal : Math.max(0, len - 1), lives_left: Math.max(0, lives), success: success, mistakes: mistakes };
    },
    destroy: function () {
      listeners.forEach(function (x) { x[0].removeEventListener(x[1], x[2], x[3]); });
      listeners = [];
      if (actx) { try { actx.close(); } catch (e) { } actx = null; }
      if (root) root.remove();
      root = null; btns = [];
      try { delete window.__bellDebug; } catch (e) { window.__bellDebug = undefined; }
    }
  };
});
