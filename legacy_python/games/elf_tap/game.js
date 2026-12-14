/* 장난꾸러기 요정 잡기 (elf_tap)
 * 잠깐 나타나는 요정을 눌러 잡는다. 잠자는 산타(🎅💤)는 누르면 감점(decoy_ratio 0 이면 산타 없음).
 * 모든 단계에서 hole_cols × hole_rows(2×3 ~ 4×5) 고정된 큰 눈 구멍 칸에서만 나타난다(칸 안 어디를 눌러도 그 칸의 요정을 잡음).
 * max_at_once: 한 번에 보이는 요정·산타 수(1 또는 2, 동시).
 * 점수: 요정 하나 = 10 + 반응 보너스 round(10 × (1 − 반응시간/보이는시간)) (최대 20점),
 *       산타를 누르면 −20점 (0점 미만 없음). */
XmasGame.define(function (ctx) {
  'use strict';
  var S = ctx.settings || {};
  var BIG = !!ctx.bigTouch; // lv1·보조 모드 (하네스처럼 값이 없으면 false)
  var TIME = +S.time_limit || 30, SPAWN = Math.max(0.4, +S.spawn_sec || 1), SHOW = Math.max(0.6, +S.show_sec || 1.5);
  var DECOY = Math.min(0.5, Math.max(0, S.decoy_ratio === undefined ? 0.2 : +S.decoy_ratio || 0));
  var HC = Math.max(2, Math.min(4, S.hole_cols | 0 || 3)), HR = Math.max(2, Math.min(5, S.hole_rows | 0 || 3)), GRID = true;
  var MAXN = Math.max(1, Math.min(2, S.max_at_once | 0 || 1)); // 동시에 보이는 수
  var BASE_PTS = 10, BONUS_PTS = 10, DECOY_PTS = 20, MIN_HIT_R = 32;
  var DEBUG = /(?:^|[?&])debug=1(?:&|$)/.test(location.search);

  var wrap, cv, g, bg, W = 0, H = 0, dpr = 1, size = 40;
  var targets = [], fx = [], bag = [], spawnAcc = 0, holes = [], lastHole = -1;
  var score = 0, caught = 0, missed = 0, wrong = 0, rtSum = 0, shake = 0, maxElves = 0;
  var stopLoop = null, ended = false, destroyed = false, listeners = [], lastT = -1, hudKey = '';

  function on(el, ev, fn, opt) { el.addEventListener(ev, fn, opt); listeners.push([el, ev, fn, opt]); }

  function resize() {
    if (destroyed || !wrap) return;
    var w = wrap.clientWidth, h = wrap.clientHeight;
    if (!w || !h) return;
    var oW = W, oH = H;
    W = w; H = h; dpr = Math.min(2, window.devicePixelRatio || 1);
    cv.width = Math.round(W * dpr); cv.height = Math.round(H * dpr);
    cv.style.width = W + 'px'; cv.style.height = H + 'px';
    size = Math.max(30, Math.min(46, W * 0.11)); // 그림 반지름(CSS px)
    if (GRID) layoutHoles();
    if (GRID) targets.forEach(function (t) { var h0 = holes[t.hole]; t.x = h0.x; t.y = h0.y; t.r = h0.er; });
    else if (oW && oH) targets.forEach(function (t) { t.x = t.x / oW * W; t.y = t.y / oH * H; });
    bg = document.createElement('canvas'); bg.width = cv.width; bg.height = cv.height;
    var b = bg.getContext('2d'); b.setTransform(dpr, 0, 0, dpr, 0, 0);
    var grd = b.createLinearGradient(0, 0, 0, H);
    grd.addColorStop(0, '#2a1a4a'); grd.addColorStop(0.6, '#24406e'); grd.addColorStop(1, '#3d6aa0');
    b.fillStyle = grd; b.fillRect(0, 0, W, H);
    b.fillStyle = 'rgba(255,255,255,.8)';
    for (var i = 0; i < 40; i++) { b.beginPath(); b.arc(Math.random() * W, Math.random() * H, Math.random() * 1.3 + 0.3, 0, 7); b.fill(); }
    // 눈 덮인 언덕 몇 개
    b.fillStyle = 'rgba(235,245,255,.9)';
    b.beginPath(); b.moveTo(0, H); b.lineTo(0, H * 0.9); b.quadraticCurveTo(W * 0.35, H * 0.82, W * 0.6, H * 0.9); b.quadraticCurveTo(W * 0.85, H * 0.96, W, H * 0.88); b.lineTo(W, H); b.fill();
    b.font = Math.round(Math.min(W, H) * 0.12) + 'px sans-serif'; b.textAlign = 'center'; b.textBaseline = 'bottom'; b.fillStyle = '#000';
    b.globalAlpha = 0.5; b.fillText('🎄', W * 0.12, H * 0.92); b.fillText('🎄', W * 0.88, H * 0.9); b.globalAlpha = 1;
    if (GRID) holes.forEach(function (h1) { drawMound(b, h1); });
  }

  /* 고정 구멍 배치: 화면을 HC × HR 칸으로 나누고 칸마다 큰 눈 더미 구멍 하나 */
  function layoutHoles() {
    holes = [];
    var top = 8, bottom = Math.max(10, H * 0.04), cw = W / HC, ch = (H - top - bottom) / HR;
    for (var r = 0; r < HR; r++) for (var c = 0; c < HC; c++) {
      var rx = Math.min(cw * 0.42, ch * 0.5, 90), ry = Math.max(16, rx * 0.36);
      var x = (c + 0.5) * cw, y = top + (r + 0.66) * ch; // 구멍(입구) 중심
      holes.push({ x: x, y: y - rx * 0.55, hx: x, hy: y, rx: rx, ry: ry, er: Math.min(rx * 0.8, ch * 0.34, 62),
        cx: c * cw, cy: top + r * ch, cw: cw, ch: ch });
    }
  }
  function drawMound(b, h1) {
    // 눈 더미
    b.fillStyle = '#eef6ff';
    b.beginPath(); b.ellipse(h1.hx, h1.hy + h1.ry * 0.5, h1.rx * 1.12, h1.ry * 1.7, 0, Math.PI, 0); b.fill();
    b.fillStyle = 'rgba(160,190,230,.55)';
    b.beginPath(); b.ellipse(h1.hx, h1.hy + h1.ry * 0.5, h1.rx * 1.12, h1.ry * 0.5, 0, 0, Math.PI); b.fill();
    // 구멍(어두운 입구)
    b.fillStyle = '#1a2540';
    b.beginPath(); b.ellipse(h1.hx, h1.hy, h1.rx * 0.8, h1.ry * 0.75, 0, 0, 7); b.fill();
    b.strokeStyle = '#ffffff'; b.lineWidth = 3;
    b.beginPath(); b.ellipse(h1.hx, h1.hy, h1.rx * 0.8, h1.ry * 0.75, 0, 0, 7); b.stroke();
  }

  function nextType() {
    if (!bag.length) {
      var nd = Math.round(10 * DECOY);
      for (var i = 0; i < 10; i++) bag.push(i < nd ? 'santa' : 'elf');
      for (var k = bag.length - 1; k > 0; k--) { var j = Math.floor(Math.random() * (k + 1)); var t = bag[k]; bag[k] = bag[j]; bag[j] = t; }
    }
    return bag.pop();
  }

  function spawn(el) {
    if (GRID) {
      var freeH = [];
      for (var hi = 0; hi < holes.length; hi++) {
        var used = false;
        for (var ti = 0; ti < targets.length; ti++) if (targets[ti].hole === hi) used = true;
        if (!used && (hi !== lastHole || holes.length < 3)) freeH.push(hi);
      }
      if (!freeH.length) return;
      var hp = freeH[Math.floor(Math.random() * freeH.length)], hh = holes[hp], tp = nextType();
      lastHole = hp;
      targets.push({ type: tp, x: hh.x, y: hh.y, r: hh.er, hole: hp, born: el, life: tp === 'santa' ? SHOW * 1.4 : SHOW });
      var ne = 0; for (var q = 0; q < targets.length; q++) if (targets[q].type === 'elf') ne++;
      maxElves = Math.max(maxElves, ne);
      return;
    }
    var type = nextType(), r = size, m = r + 6, x = 0, y = 0;
    for (var tries = 0; tries < 12; tries++) {
      x = m + Math.random() * (W - 2 * m); y = m + 10 + Math.random() * (H - 2 * m - 10);
      var ok = true;
      for (var i = 0; i < targets.length; i++) { var t = targets[i]; if (Math.hypot(t.x - x, t.y - y) < r * 2.4) { ok = false; break; } }
      if (ok) break;
    }
    targets.push({ type: type, x: x, y: y, r: r, born: el, life: type === 'santa' ? SHOW * 1.4 : SHOW });
  }

  function addFx(x, y, text, color) {
    fx.push({ x: x, y: y, t: 0, text: text, color: color });
    if (ctx.lowFx) return;
    for (var i = 0; i < 8; i++) { var a = Math.random() * 6.28, s = 60 + Math.random() * 120; fx.push({ x: x, y: y, t: 0, vx: Math.cos(a) * s, vy: Math.sin(a) * s, color: color, p: true }); }
  }

  function onDown(e) {
    e.preventDefault();
    if (ended || ctx.isPaused()) return;
    var rect = cv.getBoundingClientRect();
    // CSS 픽셀 좌표 (화면 크기·배율과 무관)
    var x = (e.clientX - rect.left) * (W / (rect.width || W)), y = (e.clientY - rect.top) * (H / (rect.height || H));
    var el = ctx.elapsed(), best = -1, bd = 1e9;
    for (var i = 0; i < targets.length; i++) {
      var t = targets[i], d = Math.hypot(t.x - x, t.y - y), hitR = Math.max(MIN_HIT_R, t.r * 1.15);
      if (GRID) { var hb = holes[t.hole]; if (x >= hb.cx && x < hb.cx + hb.cw && y >= hb.cy && y < hb.cy + hb.ch) d = Math.min(d, hitR); } // 칸 안 어디든 잡힘
      if (d <= hitR && d < bd) { bd = d; best = i; }
    }
    if (best < 0) return;
    var hit = targets.splice(best, 1)[0];
    if (hit.type === 'elf') {
      var rt = Math.max(0, el - hit.born);
      var pts = BASE_PTS + Math.round(BONUS_PTS * Math.max(0, 1 - rt / SHOW));
      score += pts; caught++; rtSum += rt;
      addFx(hit.x, hit.y, '+' + pts, '#ffe66b');
      ctx.vibrate(15);
    } else {
      score = Math.max(0, score - DECOY_PTS); wrong++; shake = 0.3;
      addFx(hit.x, hit.y, '-' + DECOY_PTS, '#ff6b6b');
      ctx.vibrate(80);
    }
    updateHud();
  }

  function updateHud() {
    var k = score + '|' + caught;
    if (k !== hudKey) { hudKey = k; ctx.hud({ score: score, text: '🧝 ' + caught }); }
  }

  function drawTarget(t, el) {
    var age = el - t.born, p = Math.min(1, age / 0.15), scale = p < 1 ? 0.3 + 0.7 * p + Math.sin(p * 3.14) * 0.15 : 1;
    var remain = Math.max(0, 1 - age / t.life);
    if (age > t.life - 0.15) scale *= Math.max(0, (t.life - age) / 0.15);
    var r = t.r * scale;
    g.save(); g.translate(t.x, t.y);
    if (GRID) { var hh = holes[t.hole]; g.translate(0, (1 - Math.min(1, scale)) * (hh.hy - hh.y)); }
    g.fillStyle = t.type === 'elf' ? 'rgba(120,255,160,.25)' : 'rgba(255,120,120,.25)';
    g.beginPath(); g.arc(0, 0, r * 1.05, 0, 7); g.fill();
    // 남은 시간 고리
    g.strokeStyle = t.type === 'elf' ? '#7dffb0' : '#ff9f9f'; g.lineWidth = 4;
    g.beginPath(); g.arc(0, 0, r * 1.05, -Math.PI / 2, -Math.PI / 2 + remain * 6.283); g.stroke();
    g.fillStyle = '#000'; g.textAlign = 'center'; g.textBaseline = 'middle';
    g.font = Math.round(r * 1.3) + 'px sans-serif';
    g.fillText(t.type === 'elf' ? '🧝' : '🎅', 0, r * 0.08);
    if (t.type === 'santa') { g.font = Math.round(r * 0.6) + 'px sans-serif'; g.fillText('💤', r * 0.7, -r * 0.75); }
    g.restore();
  }

  function draw(el) {
    g.setTransform(1, 0, 0, 1, 0, 0);
    g.drawImage(bg, 0, 0);
    var sx = shake > 0 ? (Math.random() - 0.5) * 10 * shake / 0.3 : 0;
    g.setTransform(dpr, 0, 0, dpr, sx * dpr, 0);
    for (var i = 0; i < targets.length; i++) drawTarget(targets[i], el);
    if (GRID) targets.forEach(function (t) { // 구멍 앞쪽 눈 턱을 다시 그려 요정이 구멍에서 나오는 것처럼
      var h2 = holes[t.hole]; g.fillStyle = '#eef6ff';
      g.beginPath(); g.ellipse(h2.hx, h2.hy + h2.ry * 0.25, h2.rx * 0.95, h2.ry * 0.7, 0, 0, Math.PI); g.fill();
    });
    g.textAlign = 'center'; g.textBaseline = 'middle';
    for (var j = 0; j < fx.length; j++) {
      var f = fx[j];
      if (f.p) { g.globalAlpha = Math.max(0, 1 - f.t / 0.45); g.fillStyle = f.color; g.fillRect(f.x - 2, f.y - 2, 4, 4); }
      else { g.globalAlpha = Math.max(0, 1 - f.t / 0.7); g.font = 'bold 24px sans-serif'; g.lineWidth = 4; g.strokeStyle = 'rgba(0,0,0,.6)'; g.strokeText(f.text, f.x, f.y - f.t * 50); g.fillStyle = f.color; g.fillText(f.text, f.x, f.y - f.t * 50); }
    }
    g.globalAlpha = 1;
    if (el < 2.5) {
      g.globalAlpha = Math.min(1, 2.5 - el);
      g.font = 'bold 18px sans-serif'; g.fillStyle = '#fff';
      g.fillText('🧝 요정을 톡 눌러요', W / 2, H * 0.45);
      if (DECOY > 0) g.fillText('🎅💤 산타는 누르지 마요', W / 2, H * 0.45 + 28);
      g.globalAlpha = 1;
    }
    if (shake > 0) { g.setTransform(1, 0, 0, 1, 0, 0); g.fillStyle = 'rgba(255,60,60,' + (shake * 0.6).toFixed(2) + ')'; g.fillRect(0, 0, cv.width, cv.height); }
  }

  function update(dt) {
    if (ended || destroyed) return;
    if (wrap.clientWidth !== W || wrap.clientHeight !== H) resize();
    if (!W) return;
    var el = ctx.elapsed(), left = TIME - el;
    spawnAcc += dt;
    if (spawnAcc >= SPAWN && left > 0.4) {
      // 동시에 보이는 수(max_at_once)가 꽉 차 있으면 자리가 날 때까지 기다렸다가 0.25초 뒤에 나온다
      if (targets.length >= MAXN) spawnAcc = Math.min(spawnAcc, SPAWN - 0.25);
      else { spawnAcc -= SPAWN; spawn(el); }
    }
    for (var i = targets.length - 1; i >= 0; i--) {
      var t = targets[i];
      if (el - t.born >= t.life) { targets.splice(i, 1); if (t.type === 'elf') missed++; }
    }
    for (var j = fx.length - 1; j >= 0; j--) {
      var f = fx[j]; f.t += dt;
      if (f.p) { f.x += f.vx * dt; f.y += f.vy * dt; if (f.t > 0.45) fx.splice(j, 1); }
      else if (f.t > 0.7) fx.splice(j, 1);
    }
    if (shake > 0) shake = Math.max(0, shake - dt);
    draw(el);
    var lt = Math.ceil(Math.max(0, left));
    if (lt !== lastT) { lastT = lt; ctx.hud({ time: left }); }
    if (left <= 0) { ended = true; ctx.complete(); }
  }

  // 자동 테스트(debug=1)용 읽기 전용 정보
  function debugInfo() {
    var rc = cv ? cv.getBoundingClientRect() : { left: 0, top: 0 };
    return { left: rc.left, top: rc.top, W: W, H: H, grid: GRID, cols: HC, rows: HR, maxAtOnce: MAXN, maxElves: maxElves, big: BIG,
      decoy: DECOY, el: ctx.elapsed(), ended: ended, minHitR: MIN_HIT_R, score: score, caught: caught, missed: missed, wrong: wrong,
      avgRt: caught ? rtSum / caught : 0,
      holes: holes.map(function (h) { return { x: h.x, y: h.y, hx: h.hx, hy: h.hy, rx: h.rx, cx: h.cx, cy: h.cy, cw: h.cw, ch: h.ch }; }),
      targets: targets.map(function (t) { return { type: t.type, x: t.x, y: t.y, r: t.r, hole: t.hole, born: t.born, life: t.life }; }) };
  }

  return {
    load: function () {
      wrap = document.createElement('div'); wrap.className = 'g-elf-tap';
      cv = document.createElement('canvas'); cv.className = 'et-canvas';
      wrap.appendChild(cv);
      ctx.root.appendChild(wrap);
      g = cv.getContext('2d');
      on(cv, 'pointerdown', onDown);
      on(wrap, 'contextmenu', function (e) { e.preventDefault(); });
      resize();
      ctx.onResize(resize);
      ctx.hud({ score: 0, time: TIME, text: '🧝 0' });
      if (W) draw(0);
      if (DEBUG) window.__elfTapDebug = debugInfo;
    },
    start: function () { stopLoop = ctx.loop(update); },
    pause: function () { },
    resume: function () { },
    end: function () { ended = true; if (stopLoop) { stopLoop(); stopLoop = null; } },
    submit: function () {
      return {
        score: Math.max(0, Math.round(score)), caught: caught, missed: missed, wrong: wrong,
        avg_reaction_ms: caught ? Math.min(4000, Math.round(rtSum / caught * 1000)) : 0
      };
    },
    destroy: function () {
      destroyed = true;
      if (DEBUG && window.__elfTapDebug === debugInfo) { try { delete window.__elfTapDebug; } catch (e) { window.__elfTapDebug = undefined; } }
      if (stopLoop) { stopLoop(); stopLoop = null; }
      listeners.forEach(function (l) { l[0].removeEventListener(l[1], l[2], l[3]); });
      listeners = [];
      if (wrap) wrap.remove();
      wrap = cv = g = bg = null; targets = []; fx = []; holes = [];
    }
  };
});
