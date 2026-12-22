/* 공통 게임 프레임워크.
 * 게임 모듈은 로그인·코인·세션·중복 제출 방지·백그라운드 처리·결과 화면을 직접 만들지 않는다.
 * 모듈은 XmasGame.define(function(ctx){ return {load,start,pause,resume,end,submit,destroy}; }) 만 호출한다.
 * 이 파일에는 특정 게임 이름·개수·보상 값이 없다. */
(function () {
  'use strict';
  var XC = window.XC;
  var factory = null;
  window.XmasGame = {
    define: function (f) { factory = f; },
    version: 1,
    /* v4.1 현장 보드게임 차례 알림 등 바깥 화면이 게임을 멈출 때(게임 모듈은 쓰지 않음) */
    pauseFromOutside: function (reason) { try { pause(reason); } catch (e) { /* 아직 시작 전 */ } }
  };

  var $ = function (id) { return document.getElementById(id); };
  var gameId = document.body.getAttribute('data-game-id');
  var preview = XC.qs('preview') === '1';
  var info = null, session = null, mod = null, ctx = null;
  var state = 'intro'; // intro | loading | playing | paused | ending | result
  var loops = [], resizeCbs = [], rafId = 0, lastTs = 0;
  var clock = { base: 0, acc: 0, running: false };

  function now() { return performance.now() / 1000; }
  function elapsed() { return clock.acc + (clock.running ? now() - clock.base : 0); }
  function clockRun(on) {
    if (on && !clock.running) { clock.base = now(); clock.running = true; }
    if (!on && clock.running) { clock.acc += now() - clock.base; clock.running = false; }
  }

  function frame(ts) {
    rafId = 0;
    if (state !== 'playing') return;
    var dt = lastTs ? Math.min(0.05, (ts - lastTs) / 1000) : 0;
    lastTs = ts;
    for (var i = 0; i < loops.length; i++) {
      try { loops[i](dt); } catch (e) { console.error(e); }
    }
    if (loops.length) rafId = requestAnimationFrame(frame);
  }
  function kickLoop() { if (!rafId && state === 'playing' && loops.length) { lastTs = 0; rafId = requestAnimationFrame(frame); } }

  function show(id) {
    ['screen-intro', 'screen-stage', 'screen-result', 'screen-message'].forEach(function (s) { $(s).hidden = (s !== id); });
    document.body.classList.toggle('in-game', id === 'screen-stage');
  }

  function message(title, body, actions) {
    $('msg-title').textContent = title;
    $('msg-body').textContent = body || '';
    var a = $('msg-actions'); a.textContent = '';
    (actions || [{ label: '미션 지도로', href: '/map' }]).forEach(function (x) {
      var b = XC.el(x.href ? 'a' : 'button', 'btn ' + (x.cls || 'btn-primary'), x.label);
      if (x.href) b.href = x.href; else b.onclick = x.onClick;
      a.appendChild(b);
    });
    show('screen-message');
  }

  /* ---------------- 소개 화면: 그림 설명 카드 + 손가락 시범 + 소리로 듣기 ---------------- */
  var GESTURES = { 'tap': 1, 'drag-x': 1, 'swipe': 1, 'swipe-up': 1, 'swipe-down': 1, 'swipe-left': 1, 'swipe-right': 1, 'drag': 1, 'type': 1 };
  /* 카드 그림 영역 안에 반복되는 손가락(👆) 애니메이션 — 영상 없이 CSS 로만 */
  function gestureEl(g) {
    var wrap = XC.el('div', 'gest gest-' + g);
    if (g === 'type') wrap.appendChild(XC.el('span', 'gest-kbd', '⌨️'));
    if (g === 'tap') wrap.appendChild(XC.el('span', 'gest-ring'));
    if (g === 'drag') wrap.appendChild(XC.el('span', 'gest-item', '●'));
    if (g.indexOf('swipe') === 0 || g === 'drag-x') wrap.appendChild(XC.el('span', 'gest-trail'));
    wrap.appendChild(XC.el('span', 'gest-finger', '👆'));
    wrap.setAttribute('aria-hidden', 'true');
    return wrap;
  }
  function renderCards(cards) {
    var box = $('howto-cards'); box.textContent = '';
    box.className = 'howto-cards n' + cards.length;
    cards.forEach(function (c, i) {
      var card = XC.el('div', 'hc' + (c.bad ? ' bad' : ''));
      var pic = XC.el('div', 'hc-pic');
      pic.appendChild(XC.el('span', 'hc-icon', c.icon));
      if (c.gesture && GESTURES[c.gesture]) pic.appendChild(gestureEl(c.gesture));
      if (c.bad) pic.appendChild(XC.el('span', 'hc-no', '✕'));
      card.appendChild(XC.el('span', 'hc-num', String(i + 1)));
      card.appendChild(pic);
      card.appendChild(XC.el('div', 'hc-text', c.text));
      if (window.XH) XH.addCardSub(card, c, 'hc-sub');   // v3.4 도움말 언어(ru·zh) 작은 번역 줄, 없으면 한국어만
      box.appendChild(card);
    });
  }
  /* 브라우저 음성(ko-KR). 지원하지 않으면 버튼을 숨기고, 자동 재생하지 않는다. */
  function setupSpeech(cards, name) {
    var btn = $('btn-listen');
    var ok = typeof window.speechSynthesis !== 'undefined' && typeof window.SpeechSynthesisUtterance !== 'undefined';
    btn.hidden = !ok;
    if (!ok) return;
    if (window.XH && XH.setupSpeech) { XH.setupSpeech(btn, cards, name); return; }   // v3.4: 고른 도움말 언어로 읽기
    function checkVoices() {
      try {
        var v = window.speechSynthesis.getVoices();
        if (v && v.length && !v.some(function (x) { return /^ko/i.test(x.lang || ''); })) btn.hidden = true;   // 한국어 음성이 없는 기기
      } catch (e) { btn.hidden = true; }
    }
    checkVoices();
    try { window.speechSynthesis.addEventListener('voiceschanged', checkVoices); } catch (e) { }
    btn.onclick = function () {
      try {
        window.speechSynthesis.cancel();
        var text = name + '. ' + cards.map(function (c, i) { return (i + 1) + '번. ' + (c.bad ? '조심! ' : '') + c.text; }).join('. ');
        var u = new SpeechSynthesisUtterance(text);
        u.lang = 'ko-KR'; u.rate = 0.95;
        var ko = (window.speechSynthesis.getVoices() || []).filter(function (x) { return /^ko/i.test(x.lang || ''); })[0];
        if (ko) u.voice = ko;
        window.speechSynthesis.speak(u);
      } catch (e) { XC.toast('이 휴대폰에서는 소리로 들을 수 없어요'); }
    };
  }
  function setupVideo(url) {
    var box = $('intro-video-box');
    if (!url) { box.hidden = true; return; }
    var v = document.createElement('video');
    v.muted = true; v.loop = true; v.autoplay = true; v.setAttribute('playsinline', ''); v.setAttribute('muted', '');
    v.preload = 'metadata'; v.src = url;   // 이 게임 소개 화면을 열 때만 불러온다
    v.onerror = function () { box.hidden = true; };
    box.appendChild(v); box.hidden = false;
  }

  function loadInfo() {
    var url = '/api/play/' + encodeURIComponent(gameId) + '/info' + (preview ? '?preview=1&difficulty=' + encodeURIComponent(XC.qs('difficulty') || '') : '');
    return XC.api('GET', url).then(function (d) {
      if (d.login_required) { location.href = '/login?next=' + encodeURIComponent(location.pathname + location.search); return; }
      if (!d.ok) { message(d.title || '미션을 열 수 없어요', d.error || '잠시 후 다시 시도해 주세요.'); return; }
      info = d;
      document.title = d.game.name + ' - 크리스마스 미션';
      $('intro-name').textContent = d.game.name;
      $('intro-desc').textContent = d.game.description || '';
      $('intro-howto').textContent = d.game.howto || '';
      $('intro-more').hidden = !(d.game.description || d.game.howto);
      $('intro-icon').textContent = d.game.icon_emoji || '🎄';
      if (d.game.icon_url) {
        var img = new Image(); img.alt = ''; img.src = d.game.icon_url; img.className = 'intro-icon-img';
        img.onerror = function () { img.remove(); };
        $('intro-icon').textContent = ''; $('intro-icon').appendChild(img);
      }
      $('intro-diff').textContent = d.difficulty_label || '';
      setupShift(d);
      $('intro-reward').textContent = d.reward_text || '';
      $('intro-coins').textContent = d.reward_coins || '';
      $('intro-coins').hidden = !d.reward_coins;
      $('intro-preview').hidden = !preview;
      var cards = d.game.howto_cards || [];
      renderCards(cards);
      if (window.XH) XH.onChange(function () { renderCards(cards); });   // v3.4 도움말 언어 바꾸면 카드 번역 줄 다시 그림
      setupSpeech(cards, d.game.name);
      setupVideo(d.game.howto_video);
      var btn = $('btn-start');
      btn.disabled = !d.playable;
      $('intro-block').textContent = d.playable ? '' : (d.block_reason || '');
      $('intro-block').hidden = d.playable;
      show('screen-intro');
      if (!preview) XC.loadPromo($('screen-intro'));
    }).catch(function () { message('연결할 수 없어요', (XC.cloud ? '인터넷에' : '학원 Wi-Fi에') + ' 연결되어 있는지 확인한 뒤 새로고침해 주세요.', [{ label: '다시 시도', onClick: function () { location.reload(); } }]); });
  }

  /* 한 단계 쉽게 / 어렵게 (lv1 에서 쉽게 = 보조 모드, lv6 에서 어렵게 = 도전 모드) */
  var shift = 0;
  function setupShift(d) {
    var box = $('level-shift'), opts = d.shift_options || {};
    box.hidden = !d.allow_shift;
    function draw() {
      var o = opts[String(shift)] || opts['0'] || {};
      $('intro-diff').textContent = o.label || d.difficulty_label || '';
      $('ls-now').textContent = o.label || '';
      [['ls-easy', -1, '⬇ 한 단계 쉽게'], ['ls-hard', 1, '⬆ 한 단계 어렵게']].forEach(function (x) {
        var b = $(x[0]), on = shift === x[1], oo = opts[String(x[1])] || {};
        b.classList.toggle('on', on);
        b.textContent = x[2] + (on ? ' ✓' : '');
        if (on && oo.coin_pct !== undefined && oo.coin_pct !== 100) b.appendChild(XC.el('small', '', '코인 ' + oo.coin_pct + '%'));
      });
    }
    Array.prototype.forEach.call(box.querySelectorAll('.ls-btn'), function (b) {
      b.onclick = function () { var st = +b.getAttribute('data-step'); shift = shift === st ? 0 : st; draw(); };
    });
    draw();
  }
  function chosenOption() { var o = (info && info.shift_options) || {}; return o[String(shift)] || o['0'] || {}; }

  /* 게임 시작 직후 2.5초(lv1·보조 모드는 4초): 첫 번째 동작 카드의 손가락 시범을 게임 위에 반투명으로. 터치는 게임으로 그대로 전달(pointer-events:none). */
  function startDemo() {
    var c = ((info && info.game.howto_cards) || []).filter(function (x) { return x.gesture && GESTURES[x.gesture]; })[0];
    if (!c) return;
    var ov = XC.el('div', 'start-demo');
    ov.setAttribute('aria-hidden', 'true');
    var pic = XC.el('div', 'hc-pic big');
    pic.appendChild(XC.el('span', 'hc-icon', c.icon));
    pic.appendChild(gestureEl(c.gesture));
    ov.appendChild(pic);
    ov.appendChild(XC.el('div', 'start-demo-text', c.text));
    if (window.XH) XH.addCardSub(ov, c, 'start-demo-sub');   // v3.4 도움말 언어 번역 줄
    $('stage').appendChild(ov);
    var ms = Math.round(((session && session.demo_sec) || chosenOption().demo_sec || 2.5) * 1000);
    setTimeout(function () { ov.classList.add('out'); }, ms - 400);
    setTimeout(function () { if (ov.parentNode) ov.parentNode.removeChild(ov); }, ms);
  }

  /* ---------------- 게임 시작 ---------------- */
  function loadScript(src) {
    return new Promise(function (res, rej) {
      var s = document.createElement('script'); s.src = src; s.async = true;
      s.onload = res; s.onerror = function () { rej(new Error('script')); };
      document.head.appendChild(s);
    });
  }
  function loadStyle(href) {
    if (!href) return;
    var l = document.createElement('link'); l.rel = 'stylesheet'; l.href = href; document.head.appendChild(l);
  }

  function startGame() {
    if (state !== 'intro') return;
    state = 'loading';
    $('btn-start').disabled = true;
    $('btn-start').textContent = '준비 중...';
    XC.api('POST', '/api/session/start', { game_id: gameId, preview: preview, difficulty: XC.qs('difficulty') || null, mode: XC.qs('mode') || null, shift: shift }).then(function (d) {
      if (!d.ok) {
        state = 'intro'; $('btn-start').disabled = false; $('btn-start').textContent = '시작하기';
        if (d.login_required) { location.href = '/login?next=' + encodeURIComponent(location.pathname); return; }
        XC.toast(d.error || '시작할 수 없어요'); return;
      }
      session = d;
      session.demo_sec = chosenOption().demo_sec || ((d.difficulty === 'lv1' || d.mode === 'assist') ? 4 : 2.5);
      var g = info.game;
      loadStyle(g.style_url);
      var p = factory ? Promise.resolve() : loadScript(g.entry_url);
      return p.then(function () {
        if (!factory) throw new Error('게임 모듈이 등록되지 않았습니다');
        buildCtx();
        mod = factory(ctx) || {};
        show('screen-stage');
        checkOrientation();
        return Promise.resolve(mod.load ? mod.load() : null);
      }).then(function () {
        state = 'playing';
        clockRun(true);
        mod.start && mod.start();
        kickLoop();
        startDemo();
        if (session.mode === 'assist') setTimeout(function () { if (state === 'playing') startDemo(); }, 12000);   // 보조 모드: 시범 한 번 더
      });
    }).catch(function (e) {
      console.error(e);
      message('게임을 불러오지 못했어요', '네트워크 연결을 확인하고 다시 시도해 주세요.', [{ label: '다시 시도', onClick: function () { location.reload(); } }, { label: '미션 지도로', href: '/map', cls: 'btn-ghost' }]);
    });
  }

  function buildCtx() {
    var stage = $('stage');
    stage.textContent = '';
    var lvNum = parseInt(String(session.difficulty || 'lv1').replace('lv', ''), 10) || 1;
    var root = XC.el('div', 'game-root diff-' + (session.difficulty || 'lv1') + ' mode-' + (session.mode || 'normal') +
      ((lvNum === 1 || session.mode === 'assist') ? ' big-touch' : ''));
    stage.appendChild(root);
    var hudScore = $('hud-score'), hudTime = $('hud-time'), hudText = $('hud-text');
    ctx = {
      root: root,
      settings: session.settings || {},
      difficulty: session.difficulty,
      level: session.difficulty, levelNum: lvNum, mode: session.mode || 'normal',
      bigTouch: lvNum === 1 || session.mode === 'assist',   // lv1·보조 모드: 모든 터치 대상 64px 이상
      gameId: gameId,
      preview: !!session.preview,
      lowFx: (function () { try { return localStorage.getItem('xmas_lowfx') === '1' || (navigator.hardwareConcurrency || 4) <= 2; } catch (e) { return false; } })(),
      get width() { return root.clientWidth; },
      get height() { return root.clientHeight; },
      asset: function (p) { return info.game.asset_base + p.replace(/^\/+/, '') + '?v=' + encodeURIComponent(info.game.version); },
      elapsed: elapsed,
      loop: function (fn) {
        loops.push(fn); kickLoop();
        return function () { var i = loops.indexOf(fn); if (i >= 0) loops.splice(i, 1); };
      },
      onResize: function (fn) { resizeCbs.push(fn); },
      hud: function (o) {
        o = o || {};
        if (o.score !== undefined) { hudScore.textContent = '점수 ' + o.score; hudScore.hidden = false; }
        if (o.time !== undefined) { hudTime.textContent = '⏱ ' + Math.max(0, Math.ceil(o.time)); hudTime.hidden = false; }
        if (o.text !== undefined) { hudText.textContent = o.text; hudText.hidden = !o.text; }
      },
      vibrate: function (ms) { try { navigator.vibrate && navigator.vibrate(ms || 30); } catch (e) { /* 미지원 */ } },
      /* 스와이프 감지 도우미: cb('left'|'right'|'up'|'down') */
      onSwipe: function (el, cb, minDist) {
        var sx = 0, sy = 0, id = null; minDist = minDist || 24;
        function down(e) { if (id !== null) return; id = e.pointerId; sx = e.clientX; sy = e.clientY; }
        function up(e) {
          if (e.pointerId !== id) return; id = null;
          var dx = e.clientX - sx, dy = e.clientY - sy;
          if (Math.max(Math.abs(dx), Math.abs(dy)) < minDist) return;
          cb(Math.abs(dx) > Math.abs(dy) ? (dx > 0 ? 'right' : 'left') : (dy > 0 ? 'down' : 'up'));
        }
        function cancel(e) { if (e.pointerId === id) id = null; }
        el.addEventListener('pointerdown', down); el.addEventListener('pointerup', up); el.addEventListener('pointercancel', cancel);
        return function () { el.removeEventListener('pointerdown', down); el.removeEventListener('pointerup', up); el.removeEventListener('pointercancel', cancel); };
      },
      /* 게임이 자연스럽게 끝났을 때 호출 → 프레임워크가 end() → submit() → 서버 제출 → 결과 화면 */
      complete: function () { finish(); },
      isPaused: function () { return state === 'paused'; }
    };
  }

  /* ---------------- 일시정지 / 재개 / 백그라운드 ---------------- */
  function pause(reason) {
    if (state !== 'playing') return;
    state = 'paused';
    clockRun(false);
    if (rafId) { cancelAnimationFrame(rafId); rafId = 0; }
    try { mod.pause && mod.pause(); } catch (e) { console.error(e); }
    XC.api('POST', '/api/session/pause', { session_id: session.session_id }, { keepalive: true }).catch(function () {});
    $('pause-reason').textContent = reason || '게임이 잠시 멈췄어요';
    $('pause-overlay').hidden = false;
  }
  function resume() {
    if (state !== 'paused') return;
    if (needsRotate()) { checkOrientation(); return; }
    XC.api('POST', '/api/session/resume', { session_id: session.session_id }).then(function (d) {
      if (d && d.ok === false && d.expired) {
        state = 'ending';
        message('게임 시간이 끝났어요', d.error || '너무 오래 멈춰 있어서 이번 게임은 종료되었어요. 다시 도전해 주세요!', [{ label: '다시 도전', onClick: function () { location.reload(); } }, { label: '미션 지도로', href: '/map', cls: 'btn-ghost' }]);
        return;
      }
      $('pause-overlay').hidden = true;
      state = 'playing';
      clockRun(true);
      try { mod.resume && mod.resume(); } catch (e) { console.error(e); }
      kickLoop();
    }).catch(function () { XC.toast('서버에 연결할 수 없어요. Wi-Fi를 확인해 주세요.'); });
  }

  document.addEventListener('visibilitychange', function () {
    if (document.hidden) pause('다른 화면으로 이동해서 게임이 멈췄어요');
  });
  window.addEventListener('pagehide', function () { if (state === 'playing') pause(); });

  function needsRotate() {
    if (!info || info.game.orientation !== 'landscape') return false;
    return window.innerHeight > window.innerWidth;
  }
  function checkOrientation() {
    var need = needsRotate() && (state === 'playing' || state === 'paused' || state === 'loading');
    $('rotate-overlay').hidden = !need;
    if (need && state === 'playing') pause('화면을 가로로 돌려 주세요');
  }
  function onResize() {
    checkOrientation();
    resizeCbs.forEach(function (f) { try { f(); } catch (e) { console.error(e); } });
  }
  window.addEventListener('resize', onResize);
  window.addEventListener('orientationchange', function () { setTimeout(onResize, 250); });

  /* ---------------- 종료 및 결과 제출 ---------------- */
  function finish() {
    if (state === 'ending' || state === 'result') return;
    state = 'ending';
    clockRun(false);
    if (rafId) { cancelAnimationFrame(rafId); rafId = 0; }
    loops = [];
    try { mod.end && mod.end(); } catch (e) { console.error(e); }
    var payload = {};
    try { payload = (mod.submit && mod.submit()) || {}; } catch (e) { console.error(e); }
    var item = {
      session_id: session.session_id,
      submit_key: session.submit_key,
      result: payload,
      client_elapsed: Math.round(elapsed() * 10) / 10
    };
    XC.queueResult(item); // 전송 실패 대비 저장 (재전송해도 서버가 한 번만 처리)
    $('ending-overlay').hidden = false;
    sendResult(item, 0);
  }

  function sendResult(item, attempt) {
    XC.api('POST', '/api/session/submit', item).then(function (d) {
      if (d._status >= 500) throw new Error('server');
      XC.dequeueResult(item.session_id);
      $('ending-overlay').hidden = true;
      cleanup();
      if (!d.ok) {
        message('결과를 저장하지 못했어요', d.error || '', [{ label: '다시 도전', onClick: function () { location.reload(); } }, { label: '미션 지도로', href: '/map', cls: 'btn-ghost' }]);
        return;
      }
      showResult(d);
    }).catch(function () {
      var wait = Math.min(15, 2 + attempt * 2);
      $('ending-text').textContent = '연결이 끊겼어요. ' + wait + '초 후 다시 보내요… (결과는 안전하게 보관 중)';
      setTimeout(function () { sendResult(item, attempt + 1); }, wait * 1000);
    });
  }

  function cleanup() {
    try { mod && mod.destroy && mod.destroy(); } catch (e) { console.error(e); }
    loops = []; resizeCbs = [];
    $('stage').textContent = '';
  }

  function showResult(d) {
    state = 'result';
    var r = d.result || {};
    $('res-title').textContent = r.stars > 0 ? '미션 성공!' : '아쉬워요! 다시 도전해 볼까요?';
    $('res-score').textContent = r.score_text || ('점수 ' + (r.score || 0));
    var stars = $('res-stars'); stars.textContent = '';
    for (var i = 0; i < 3; i++) {
      var s = XC.el('span', 'star' + (i < r.stars ? ' on' : ''), '★');
      s.style.animationDelay = (0.15 + i * 0.2) + 's';
      stars.appendChild(s);
    }
    stars.setAttribute('aria-label', '별 ' + r.stars + '개');
    $('res-coins').textContent = (r.coins > 0 ? '+' + r.coins : '0');
    $('res-coin-note').textContent = r.coin_note || '';
    $('res-balance').textContent = d.me ? XC.coinText(d.me) : '-';
    $('res-done').textContent = d.progress ? d.progress.completed + ' / ' + d.progress.total : '-';
    $('res-left').textContent = d.progress ? d.progress.remaining : '-';
    $('res-next').textContent = d.next_hint || '';
    $('res-next-box').hidden = !d.next_hint;
    // v3.4 학년대 순위 상승 (서버가 게임 전·후 순위를 비교해 rank_up 을 보낼 때만)
    var ru = $('res-rankup');
    if (!ru) { ru = XC.el('div', 'notice'); ru.id = 'res-rankup'; $('res-next-box').parentNode.insertBefore(ru, $('res-next-box')); }
    ru.hidden = !d.rank_up;
    ru.textContent = d.rank_up ? '🏆 ' + d.rank_up.group + ' 순위가 ' + d.rank_up.up + '계단 올랐어요! (' + d.rank_up.before + '위 → ' + d.rank_up.after + '위)' : '';
    $('res-preview').hidden = !d.preview;
    if (d.all_complete) $('res-allclear').hidden = false;
    show('screen-result');
    if (!preview) XC.loadPromo($('screen-result'));
    // v4.8.0 결과 화면 추가 보상(협찬 아이템 등)은 이벤트로 알린다 — 프레임워크는 내용을 모른다(items.js 가 듣는다)
    try { document.dispatchEvent(new CustomEvent('xmas:result', { detail: d })); } catch (e) { /* 오래된 브라우저 */ }
  }

  function abandon() {
    if (!session) { location.href = '/map'; return; }
    if (state === 'playing') pause('나가기');
    if (!confirm('게임을 그만두고 나갈까요? 이번 기록은 저장되지 않아요.')) return;
    state = 'ending';
    XC.api('POST', '/api/session/abandon', { session_id: session.session_id }, { keepalive: true }).catch(function () {}).then(function () { location.href = preview ? '/admin' : '/map'; });
  }

  /* ---------------- 버튼 연결 ---------------- */
  $('btn-start').addEventListener('click', startGame);
  $('btn-resume').addEventListener('click', resume);
  $('btn-quit').addEventListener('click', abandon);
  $('btn-quit2').addEventListener('click', abandon);
  $('btn-retry').addEventListener('click', function () { location.reload(); });
  $('rotate-overlay').addEventListener('click', function () { checkOrientation(); });
  // 게임 영역에서 길게 누르기 메뉴·더블탭 확대·당겨서 새로고침 방지 (게임 영역 한정)
  $('stage').addEventListener('contextmenu', function (e) { e.preventDefault(); });
  $('stage').addEventListener('touchmove', function (e) { if (state === 'playing') e.preventDefault(); }, { passive: false });

  loadInfo();
})();
