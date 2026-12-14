/* 산타의 선물 받기 (catch_gifts)
 * 화면을 좌우로 끌어 산타를 움직이고, 떨어지는 선물을 받는다. 검은 석탄(돌)은 피한다.
 * 단계(lv1~lv6)별 값은 manifest default_settings: fall_speed / spawn_sec / obstacle_ratio(석탄 비율) / lives / time_limit / sled_scale.
 * 점수: 선물 10점, 6번째 선물마다 황금 선물 30점, 장애물에 맞으면 -15점(0 미만 없음) + 하트 1개 감소.
 * sled_scale: 썰매(선물 받는 자루) 너비 배율. 그림과 받는 판정이 함께 넓어진다(1.0 = 기본). */
XmasGame.define(function (ctx) {
  'use strict';
  var S = ctx.settings || {};
  var TIME = +S.time_limit || 40, SPAWN = Math.max(0.5, +S.spawn_sec || 0.8);
  var FALL = +S.fall_speed || 0.35, OBS = Math.min(0.6, Math.max(0, +S.obstacle_ratio || 0)), LIVES = Math.max(1, S.lives | 0 || 3);
  var SLED = Math.max(0.8, Math.min(2, +S.sled_scale || 1));
  var BIG = !!ctx.bigTouch; // lv1·보조 모드 (하네스처럼 값이 없으면 false)
  var DEBUG = /(?:^|[?&])debug=1(?:&|$)/.test(location.search);
  var GIFT_PTS = 10, GOLD_PTS = 30, GOLD_EVERY = 6, HIT_PTS = 15;

  var wrap, cv, g, bg, W = 0, H = 0, dpr = 1;
  var stopLoop = null, ended = false, destroyed = false, started = false;
  var score = 0, caught = 0, hits = 0, lives = LIVES, giftCount = 0, spawnAcc = 0, spawnCount = 0;
  var items = [], fx = [], flakes = [];
  var santaX = 0, targetX = 0, santaSize = 64, itemSize = 44, flash = 0, lastHudT = -1;
  var hudScore = -1, hudLives = -1;
  var pid = null; // 주 포인터 하나만 추적
  var listeners = [];

  function on(el, ev, fn, opt) { el.addEventListener(ev, fn, opt); listeners.push([el, ev, fn, opt]); }

  function resize() {
    if (destroyed || !wrap) return;
    var w = wrap.clientWidth, h = wrap.clientHeight;
    if (!w || !h) return;
    var oldW = W;
    W = w; H = h; dpr = Math.min(2, window.devicePixelRatio || 1);
    cv.width = Math.round(W * dpr); cv.height = Math.round(H * dpr);
    cv.style.width = W + 'px'; cv.style.height = H + 'px';
    santaSize = Math.max(52, Math.min(84, W * 0.17));
    itemSize = Math.max(36, Math.min(58, W * 0.12));
    if (!oldW) { santaX = targetX = W / 2; } else { santaX = santaX / oldW * W; targetX = targetX / oldW * W; }
    // 배경을 미리 그려 둔다 (매 프레임 그라디언트 생성 방지)
    bg = document.createElement('canvas'); bg.width = cv.width; bg.height = cv.height;
    var b = bg.getContext('2d'); b.setTransform(dpr, 0, 0, dpr, 0, 0);
    var grd = b.createLinearGradient(0, 0, 0, H);
    grd.addColorStop(0, '#0b1a3a'); grd.addColorStop(0.7, '#1c3b6e'); grd.addColorStop(1, '#2d5590');
    b.fillStyle = grd; b.fillRect(0, 0, W, H);
    b.fillStyle = 'rgba(255,255,255,.85)';
    for (var i = 0; i < 30; i++) { b.beginPath(); b.arc(Math.random() * W, Math.random() * H * 0.6, Math.random() * 1.4 + 0.3, 0, 7); b.fill(); }
    // 눈 언덕
    b.fillStyle = '#eef5ff';
    b.beginPath(); b.moveTo(0, H); b.lineTo(0, H - 26);
    b.quadraticCurveTo(W * 0.3, H - 46, W * 0.55, H - 28); b.quadraticCurveTo(W * 0.8, H - 14, W, H - 34); b.lineTo(W, H); b.fill();
    flakes = [];
    var n = ctx.lowFx ? 12 : 36;
    for (var k = 0; k < n; k++) flakes.push({ x: Math.random() * W, y: Math.random() * H, r: Math.random() * 2 + 1, v: 15 + Math.random() * 30 });
  }

  function localX(e) { var r = cv.getBoundingClientRect(); return e.clientX - r.left; }
  function pDown(e) {
    e.preventDefault();
    if (ended || ctx.isPaused()) return;
    if (pid !== null) return; // 다른 손가락은 무시
    pid = e.pointerId;
    try { cv.setPointerCapture(pid); } catch (er) { /* 무시 */ }
    targetX = localX(e);
  }
  function pMove(e) { if (e.pointerId !== pid) return; e.preventDefault(); if (!ctx.isPaused()) targetX = localX(e); }
  function pUp(e) { if (e.pointerId !== pid) return; pid = null; }

  function spawn() {
    spawnCount++;
    var obstacle = Math.random() < OBS;
    var type;
    if (obstacle) type = 'coal'; // 장애물은 석탄(검은 돌) 한 가지 — 설명 카드 "검은 돌은 피해요" 와 같게
    else { giftCount++; type = (giftCount % GOLD_EVERY === 0) ? 'gold' : 'gift'; }
    var r = itemSize / 2;
    var speedUp = 1 + 0.3 * Math.min(1, ctx.elapsed() / TIME); // 시간이 갈수록 조금씩 빨라짐
    items.push({ type: type, x: r + Math.random() * (W - 2 * r), y: -r, r: r, vy: FALL * H * speedUp * (0.9 + Math.random() * 0.2), rot: 0 });
  }

  function addFx(x, y, text, color) {
    fx.push({ x: x, y: y, t: 0, text: text, color: color });
    if (ctx.lowFx) return;
    for (var i = 0; i < 6; i++) fx.push({ x: x, y: y, t: 0, vx: (Math.random() - 0.5) * 160, vy: -Math.random() * 160, color: color, p: true });
  }

  function update(dt) {
    if (ended || destroyed) return;
    if (wrap.clientWidth !== W || wrap.clientHeight !== H) resize();
    if (!W) return;
    var el = ctx.elapsed(), left = TIME - el;
    // 산타 이동 (손가락 위치를 부드럽게 따라감)
    var half = Math.max(santaSize * 0.5, sledHalf());
    var tx = Math.max(half, Math.min(W - half, targetX));
    santaX += (tx - santaX) * Math.min(1, dt * 16);
    // 생성
    spawnAcc += dt;
    if (spawnAcc >= SPAWN) { spawnAcc -= SPAWN; spawn(); }
    // 이동·충돌
    var sTop = H - santaSize * 1.25, sBot = H - santaSize * 0.35, catchHalf = sledHalf();
    for (var i = items.length - 1; i >= 0; i--) {
      var it = items[i];
      it.y += it.vy * dt; it.rot += dt * 2;
      var good = it.type === 'gift' || it.type === 'gold';
      // 선물은 넉넉하게 받고, 장애물은 몸 가운데에 맞을 때만 (아이들을 위한 너그러운 판정)
      if (it.y + it.r * 0.6 >= sTop && it.y - it.r * 0.6 <= sBot && Math.abs(it.x - santaX) < (good ? catchHalf : santaSize * 0.4)) {
        items.splice(i, 1);
        if (good) {
          var p = it.type === 'gold' ? GOLD_PTS : GIFT_PTS;
          score += p; caught++;
          addFx(it.x, sTop, '+' + p, it.type === 'gold' ? '#ffd54a' : '#7dffb0');
          ctx.vibrate(10);
        } else {
          hits++; lives--; score = Math.max(0, score - HIT_PTS); flash = 0.35;
          addFx(it.x, sTop, '-' + HIT_PTS, '#ff6b6b');
          ctx.vibrate(60);
        }
        continue;
      }
      if (it.y - it.r > H) items.splice(i, 1);
    }
    for (var j = fx.length - 1; j >= 0; j--) {
      var f = fx[j]; f.t += dt;
      if (f.p) { f.x += f.vx * dt; f.y += f.vy * dt; f.vy += 400 * dt; if (f.t > 0.5) fx.splice(j, 1); }
      else { f.y -= 50 * dt; if (f.t > 0.8) fx.splice(j, 1); }
    }
    for (var k = 0; k < flakes.length; k++) { var s = flakes[k]; s.y += s.v * dt; if (s.y > H) { s.y = -4; s.x = Math.random() * W; } }
    if (flash > 0) flash -= dt;
    draw(el);
    var lt = Math.ceil(Math.max(0, left));
    if (lt !== lastHudT) { lastHudT = lt; ctx.hud({ time: left }); }
    if (score !== hudScore || lives !== hudLives) { hudScore = score; hudLives = lives; ctx.hud({ score: score, text: hearts() }); }
    if (left <= 0 || lives <= 0) { ended = true; ctx.complete(); }
  }

  function sledHalf() { return santaSize * 0.62 * SLED; } // 그림(자루 너비)과 받는 판정이 같은 값

  function hearts() { var s = ''; for (var i = 0; i < lives; i++) s += '❤️'; return s || '💔'; }

  function drawItem(it) {
    g.save(); g.translate(it.x, it.y);
    var r = it.r;
    if (it.type === 'coal') {
      g.rotate(it.rot);
      g.fillStyle = '#1b1b1f'; g.strokeStyle = '#55555e'; g.lineWidth = 2;
      g.beginPath(); g.moveTo(-r * 0.8, -r * 0.2); g.lineTo(-r * 0.3, -r * 0.75); g.lineTo(r * 0.5, -r * 0.6);
      g.lineTo(r * 0.8, r * 0.1); g.lineTo(r * 0.3, r * 0.75); g.lineTo(-r * 0.6, r * 0.6); g.closePath(); g.fill(); g.stroke();
      g.fillStyle = '#ff5a3c'; g.beginPath(); g.arc(-r * 0.1, -r * 0.05, r * 0.12, 0, 7); g.fill();
    } else {
      if (it.type === 'gold') { g.shadowColor = '#ffe36b'; g.shadowBlur = ctx.lowFx ? 0 : 16; }
      var body = it.type === 'gold' ? '#f4c430' : '#e23b4b', ribbon = it.type === 'gold' ? '#fff3b0' : '#2ecc71';
      g.fillStyle = body; g.fillRect(-r * 0.75, -r * 0.55, r * 1.5, r * 1.3);
      g.shadowBlur = 0;
      g.fillStyle = ribbon; g.fillRect(-r * 0.14, -r * 0.55, r * 0.28, r * 1.3); g.fillRect(-r * 0.75, -r * 0.05, r * 1.5, r * 0.24);
      g.beginPath(); g.ellipse(-r * 0.28, -r * 0.68, r * 0.28, r * 0.17, -0.4, 0, 7); g.ellipse(r * 0.28, -r * 0.68, r * 0.28, r * 0.17, 0.4, 0, 7); g.fill();
      if (it.type === 'gold') { g.fillStyle = '#fff'; g.font = Math.round(r * 0.7) + 'px sans-serif'; g.textAlign = 'center'; g.textBaseline = 'middle'; g.fillText('★', 0, r * 0.35); }
    }
    g.restore();
  }

  function drawSanta() {
    var s = santaSize, x = santaX, y = H - s * 0.75;
    // 선물 자루(받는 바구니)
    var hw = sledHalf();
    // 썰매 (자루 아래, 너비 = 받는 판정)
    g.fillStyle = '#c0392b';
    g.beginPath(); g.moveTo(x - hw, y - s * 0.3); g.lineTo(x + hw, y - s * 0.3); g.lineTo(x + hw * 0.92, y + s * 0.1); g.lineTo(x - hw * 0.92, y + s * 0.1); g.closePath(); g.fill();
    g.strokeStyle = '#f4c430'; g.lineWidth = 3; g.lineCap = 'round';
    g.beginPath(); g.moveTo(x - hw * 0.95, y + s * 0.2); g.lineTo(x + hw * 0.95, y + s * 0.2); g.quadraticCurveTo(x + hw * 1.12, y + s * 0.2, x + hw * 1.05, y + s * 0.02); g.stroke();
    // 선물 자루(받는 바구니)
    g.fillStyle = '#8b5a2b';
    g.beginPath(); g.ellipse(x, y - s * 0.38, hw, s * 0.16, 0, 0, 7); g.fill();
    g.fillStyle = '#a86d35'; g.fillRect(x - hw, y - s * 0.38, hw * 2, s * 0.12);
    g.fillStyle = '#000'; g.font = Math.round(s * 0.85) + 'px sans-serif'; g.textAlign = 'center'; g.textBaseline = 'middle';
    g.fillText('🎅', x, y + s * 0.05);
  }

  function draw(el) {
    g.setTransform(1, 0, 0, 1, 0, 0);
    g.drawImage(bg, 0, 0);
    g.setTransform(dpr, 0, 0, dpr, 0, 0);
    g.fillStyle = 'rgba(255,255,255,.8)';
    for (var k = 0; k < flakes.length; k++) { var s = flakes[k]; g.fillRect(s.x, s.y, s.r, s.r); }
    for (var i = 0; i < items.length; i++) drawItem(items[i]);
    drawSanta();
    g.textAlign = 'center'; g.textBaseline = 'middle';
    for (var j = 0; j < fx.length; j++) {
      var f = fx[j];
      if (f.p) { g.fillStyle = f.color; g.globalAlpha = Math.max(0, 1 - f.t / 0.5); g.fillRect(f.x - 2, f.y - 2, 4, 4); }
      else { g.globalAlpha = Math.max(0, 1 - f.t / 0.8); g.font = 'bold 22px sans-serif'; g.lineWidth = 4; g.strokeStyle = 'rgba(0,0,0,.6)'; g.strokeText(f.text, f.x, f.y); g.fillStyle = f.color; g.fillText(f.text, f.x, f.y); }
    }
    g.globalAlpha = 1;
    if (el < 3) {
      g.globalAlpha = Math.min(1, 3 - el);
      g.font = 'bold ' + (BIG ? 20 : 18) + 'px sans-serif'; g.fillStyle = '#fff';
      g.fillText('👆 좌우로 밀어서 받아요', W / 2, H * 0.4);
      g.fillText('⚫ 검은 돌은 피해요', W / 2, H * 0.4 + 28);
      g.globalAlpha = 1;
    }
    if (flash > 0) { g.fillStyle = 'rgba(255,40,40,' + (flash * 0.8).toFixed(2) + ')'; g.fillRect(0, 0, W, H); }
  }

  // 자동 테스트(debug=1)용 읽기 전용 정보
  function debugInfo() {
    if (!cv) return null;
    var r = cv.getBoundingClientRect();
    return { left: r.left, top: r.top, W: W, H: H, santaX: santaX, sledHalf: sledHalf(), santaSize: santaSize, lives: lives, score: score, ended: ended,
      catchTop: H - santaSize * 1.25,
      items: items.map(function (it) { return { type: it.type, x: it.x, y: it.y, r: it.r, vy: it.vy }; }) };
  }

  return {
    load: function () {
      wrap = document.createElement('div');
      wrap.className = 'g-catch-gifts';
      cv = document.createElement('canvas');
      cv.className = 'cg-canvas';
      wrap.appendChild(cv);
      ctx.root.appendChild(wrap);
      g = cv.getContext('2d');
      resize();
      ctx.onResize(resize);
      on(cv, 'pointerdown', pDown);
      on(cv, 'pointermove', pMove);
      on(cv, 'pointerup', pUp);
      on(cv, 'pointercancel', pUp);
      on(cv, 'lostpointercapture', pUp);
      on(cv, 'contextmenu', function (e) { e.preventDefault(); });
      ctx.hud({ score: 0, time: TIME, text: hearts() });
      if (W) draw(0);
      if (DEBUG) window.__catchGiftsDebug = debugInfo;
    },
    start: function () {
      started = true;
      stopLoop = ctx.loop(update);
    },
    pause: function () { pid = null; },
    resume: function () { },
    end: function () { ended = true; if (stopLoop) { stopLoop(); stopLoop = null; } },
    submit: function () {
      return { score: Math.max(0, Math.round(score)), caught: Math.round(caught), hits: Math.round(hits) };
    },
    destroy: function () {
      destroyed = true;
      if (DEBUG && window.__catchGiftsDebug === debugInfo) { try { delete window.__catchGiftsDebug; } catch (e) { window.__catchGiftsDebug = undefined; } }
      if (stopLoop) { stopLoop(); stopLoop = null; }
      listeners.forEach(function (l) { l[0].removeEventListener(l[1], l[2], l[3]); });
      listeners = [];
      if (wrap) wrap.remove();
      wrap = cv = g = bg = null; items = []; fx = []; flakes = [];
    }
  };
});
