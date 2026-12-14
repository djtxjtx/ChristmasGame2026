/* 크리스마스 보석 팡 (jewel_pop) - 3개 맞추기 퍼즐
 * 점수: 한 번 터질 때 (터진 장식 수 × 10 × 연쇄 단계(최대 4)), 이동 1번당 최대 120점.
 * 제한 시간(time_limit)이 끝나면 종료한다(v3.2: 이동 횟수 제한 없음). 마지막 이동의 연쇄는 끝까지 터진 뒤 종료.
 * hint=1 이면 5초 동안 손을 대지 않을 때 바꿀 수 있는 두 장식이 깜빡깜빡 알려 준다(HINT_SEC, lv1·lv2·보조 모드). */
XmasGame.define(function (ctx) {
  'use strict';
  var S = ctx.settings || {};
  var N = clampInt(S.grid_size, 6, 8, 7);
  var K = clampInt(S.kinds, 4, 6, 5);
  var TIME_LIMIT = clampInt(S.time_limit, 20, 300, 60);
  var HINT = clampInt(S.hint, 0, 1, levelNum() <= 2 ? 1 : 0) === 1;
  var SWAP_T = 0.16, CLEAR_T = 0.22, FALL_V0 = 5, FALL_A = 60, SHUFFLE_T = 0.5;
  var PTS = 10, MAX_LV = 4, MOVE_CAP = 120;
  var HINT_SEC = 5, BLINK_HZ = 2.5;
  var BIG = !!ctx.bigTouch;          // lv1·보조 모드: 판을 화면 너비 가득 (하네스 등에서 없으면 false)
  var debug = /[?&]debug=1/.test(location.search);

  var root, info, movesEl, comboEl, wrap, canvas, g, dpr = 1, cs = 40, boardPx = 0;
  var sprites = [], bgCanvas = null;
  var grid = [];            // grid[r*N+c] = {t, x, y, vy, s, clearing}
  var phase = 'idle', phaseT = 0, swapA = -1, swapB = -1, level = 0, moveGained = 0;
  var score = 0, moves = 0, bestCombo = 0, pieces = 0;
  var selected = -1, timeUp = false, ended = false, started = false;
  var floaters = [], sparks = [], hintT = 0, hintStart = 0, hintMove = null, msg = '', msgT = 0, needsDraw = true;
  var stopLoop = null, ptr = null, initialMatch = false, initialMoves = 0;
  var winHandlers = [], ro = null;

  function clampInt(v, lo, hi, d) { v = parseInt(v, 10); if (isNaN(v)) v = d; return Math.max(lo, Math.min(hi, v)); }
  function levelNum() {
    var n = parseInt(ctx.levelNum, 10);
    if (!(n >= 1 && n <= 6)) { var m = /^lv([1-6])$/.exec(String(ctx.difficulty || '')); n = m ? +m[1] : 1; }
    return n;
  }
  function rnd(n) { return Math.floor(Math.random() * n); }
  function el(tag, cls, text) { var e = document.createElement(tag); if (cls) e.className = cls; if (text !== undefined) e.textContent = text; return e; }
  function idx(r, c) { return r * N + c; }

  /* ---------------- 판 로직 ---------------- */
  function typeAt(types, r, c) { return (r < 0 || c < 0 || r >= N || c >= N) ? -1 : types[idx(r, c)]; }
  function runAt(types, r, c) {
    var t = types[idx(r, c)]; if (t < 0) return false;
    var a = 1, i;
    for (i = c - 1; typeAt(types, r, i) === t; i--) a++;
    for (i = c + 1; typeAt(types, r, i) === t; i++) a++;
    if (a >= 3) return true;
    a = 1;
    for (i = r - 1; typeAt(types, i, c) === t; i--) a++;
    for (i = r + 1; typeAt(types, i, c) === t; i++) a++;
    return a >= 3;
  }
  function types() { return grid.map(function (p) { return p ? p.t : -1; }); }
  function swapWouldMatch(T, a, b) {
    if (T[a] === T[b]) return false;
    var tmp = T[a]; T[a] = T[b]; T[b] = tmp;
    var ok = runAt(T, (a / N) | 0, a % N) || runAt(T, (b / N) | 0, b % N);
    tmp = T[a]; T[a] = T[b]; T[b] = tmp;
    return ok;
  }
  function allMoves(T) {
    var list = [];
    for (var r = 0; r < N; r++) for (var c = 0; c < N; c++) {
      var a = idx(r, c);
      if (c + 1 < N && swapWouldMatch(T, a, a + 1)) list.push([a, a + 1]);
      if (r + 1 < N && swapWouldMatch(T, a, a + N)) list.push([a, a + N]);
    }
    return list;
  }
  function hasAnyMatch(T) { for (var i = 0; i < N * N; i++) if (runAt(T, (i / N) | 0, i % N)) return true; return false; }
  function randomTypes() {
    var T = [];
    for (var r = 0; r < N; r++) for (var c = 0; c < N; c++) {
      var t, guard = 0;
      do { t = rnd(K); guard++; } while (guard < 50 &&
        ((c >= 2 && T[idx(r, c - 1)] === t && T[idx(r, c - 2)] === t) || (r >= 2 && T[idx(r - 1, c)] === t && T[idx(r - 2, c)] === t)));
      T[idx(r, c)] = t;
    }
    return T;
  }
  function goodTypes() {
    // 시작 판: 이미 맞춰진 줄이 없고, 바꿀 수 있는 곳이 적어도 1개 (장식 4종류도 마찬가지)
    for (var tries = 0; tries < 2000; tries++) {
      var T = randomTypes();
      if (!hasAnyMatch(T) && allMoves(T).length > 0) return T;
    }
    return patternTypes();
  }
  // 무작위로 실패할 때의 안전한 판: 줄무늬 배치(맞춤 없음) + 한 칸만 바꾸면 맞는 자리 하나
  function patternTypes() {
    var T = [];
    for (var r = 0; r < N; r++) for (var c = 0; c < N; c++) T[idx(r, c)] = ((c + 2 * r) % K + K) % K;
    if (hasAnyMatch(T) || allMoves(T).length === 0) {
      for (r = 0; r < N; r++) for (c = 0; c < N; c++) T[idx(r, c)] = (Math.floor(c / 2) + r) % 2 === 0 ? (c + r) % K : (c + r + 1) % K;
    }
    return T;
  }
  function shuffledTypes(T) {
    for (var tries = 0; tries < 200; tries++) {
      var U = T.slice();
      for (var i = U.length - 1; i > 0; i--) { var j = rnd(i + 1); var x = U[i]; U[i] = U[j]; U[j] = x; }
      if (!hasAnyMatch(U) && allMoves(U).length > 0) return U;
    }
    return goodTypes();   // 섞기로 안 되면 새 판
  }
  function newBoard() {
    var T = goodTypes();
    grid = T.map(function (t, i) { return { t: t, x: i % N, y: ((i / N) | 0), vy: 0, s: 1, clearing: false }; });
  }
  function findMatches() {
    var T = types(), set = {}, n = 0;
    for (var i = 0; i < N * N; i++) if (T[i] >= 0 && runAt(T, (i / N) | 0, i % N)) { set[i] = true; n++; }
    return n ? set : null;
  }

  /* ---------------- 진행 ---------------- */
  function trySwap(a, b) {
    if (phase !== 'idle' || timeUp || ended || ctx.isPaused()) return;
    if (a < 0 || b < 0 || a >= N * N || b >= N * N) return;
    var ra = (a / N) | 0, rb = (b / N) | 0;
    if (Math.abs(ra - rb) + Math.abs(a % N - b % N) !== 1) return;
    selected = -1;
    var t = grid[a]; grid[a] = grid[b]; grid[b] = t;
    swapA = a; swapB = b; phase = 'swap'; phaseT = 0;
    ctx.vibrate(10);
  }

  function startClear(set) {
    var n = 0, sx = 0, sy = 0;
    for (var k in set) { var p = grid[k]; p.clearing = true; n++; sx += k % N; sy += (k / N) | 0; }
    var raw = n * PTS * Math.min(level, MAX_LV);
    var add = Math.max(0, Math.min(raw, MOVE_CAP - moveGained));
    moveGained += add; score += add; pieces += n;
    if (level > bestCombo) bestCombo = level;
    ctx.hud({ score: score });
    if (!ctx.lowFx || level > 1) floaters.push({ x: sx / n + 0.5, y: sy / n + 0.5, t: 0, text: '+' + add + (level > 1 ? '  ' + level + '콤보!' : '') });
    if (!ctx.lowFx) for (k in set) for (var j = 0; j < 3; j++) sparks.push({ x: k % N + 0.5, y: ((k / N) | 0) + 0.5, vx: (Math.random() - 0.5) * 6, vy: (Math.random() - 0.8) * 6, t: 0, c: grid[k].t });
    if (level > 1) { comboEl.textContent = level + ' 콤보!'; comboEl.classList.remove('jp-bump'); void comboEl.offsetWidth; comboEl.classList.add('jp-bump'); }
    phase = 'clear'; phaseT = 0;
    if (level > 1) ctx.vibrate(15);
  }

  function collapse() {
    for (var c = 0; c < N; c++) {
      var write = N - 1;
      for (var r = N - 1; r >= 0; r--) {
        var p = grid[idx(r, c)];
        if (p && !p.clearing) { grid[idx(r, c)] = null; grid[idx(write, c)] = p; p.x = c; write--; }
        else grid[idx(r, c)] = null;
      }
      var missing = write + 1;
      for (r = write; r >= 0; r--) {
        grid[idx(r, c)] = { t: rnd(K), x: c, y: r - missing, vy: 0, s: 1, clearing: false };
      }
    }
    for (var i = 0; i < N * N; i++) grid[i].vy = grid[i].y < ((i / N) | 0) ? FALL_V0 : 0;
    phase = 'fall'; phaseT = 0;
  }

  function settle() {
    phase = 'idle';
    comboEl.textContent = '';
    updateInfo();
    if (timeUp) { finish(); return; }
    if (allMoves(types()).length === 0) {
      var U = shuffledTypes(types());
      grid.forEach(function (p, i) { p.t = U[i]; p.s = 0.2; });
      phase = 'shuffle'; phaseT = 0; msg = '움직일 곳이 없어서 섞었어요!'; msgT = 1.4;
    }
  }

  function step(dt) {
    if (ended) return;
    var left = TIME_LIMIT - ctx.elapsed();
    if (left <= 0 && !timeUp) { timeUp = true; selected = -1; if (phase === 'idle') { finish(); return; } }
    ctx.hud({ time: Math.max(0, left) });
    phaseT += dt;
    var i, p;
    if (phase === 'swap' || phase === 'back') {
      var k = Math.min(1, phaseT / SWAP_T), e = k * k * (3 - 2 * k);
      var A = grid[swapA], B = grid[swapB];
      var ar = (swapA / N) | 0, ac = swapA % N, br = (swapB / N) | 0, bc = swapB % N;
      // A 는 이제 swapA 자리로 가는 중 (원래 swapB 자리에서 출발)
      A.x = bc + (ac - bc) * e; A.y = br + (ar - br) * e;
      B.x = ac + (bc - ac) * e; B.y = ar + (br - ar) * e;
      if (k >= 1) {
        if (phase === 'swap') {
          var m = findMatches();
          if (m) { moves++; level = 1; moveGained = 0; updateInfo(); startClear(m); }
          else {
            var t = grid[swapA]; grid[swapA] = grid[swapB]; grid[swapB] = t;
            phase = 'back'; phaseT = 0; ctx.vibrate(40);
          }
        } else { phase = 'idle'; }
      }
    } else if (phase === 'clear') {
      var s = Math.max(0, 1 - phaseT / CLEAR_T);
      for (i = 0; i < N * N; i++) if (grid[i] && grid[i].clearing) grid[i].s = s;
      if (phaseT >= CLEAR_T) collapse();
    } else if (phase === 'fall') {
      var moving = false;
      for (i = 0; i < N * N; i++) {
        p = grid[i]; var row = (i / N) | 0;
        if (p.y < row) {
          p.vy += FALL_A * dt; p.y += p.vy * dt;
          if (p.y >= row) { p.y = row; p.vy = 0; } else moving = true;
        }
      }
      if (!moving) {
        var m2 = findMatches();
        if (m2) { level++; startClear(m2); } else settle();
      }
    } else if (phase === 'shuffle') {
      for (i = 0; i < N * N; i++) grid[i].s = Math.min(1, 0.2 + phaseT / SHUFFLE_T * 0.8);
      if (phaseT >= SHUFFLE_T) { for (i = 0; i < N * N; i++) grid[i].s = 1; phase = 'idle'; }
    } else if (phase === 'idle') {
      hintT += dt;
      if (HINT && hintT >= HINT_SEC && !hintMove && !timeUp && !ptr) {
        var hm = allMoves(types());
        hintMove = hm.length ? hm[rnd(hm.length)] : null;
        hintStart = hintT;
      }
    }
    if (phase !== 'idle') { hintT = 0; hintMove = null; }
    for (i = floaters.length - 1; i >= 0; i--) { floaters[i].t += dt; if (floaters[i].t > 0.8) floaters.splice(i, 1); }
    for (i = sparks.length - 1; i >= 0; i--) {
      var sp = sparks[i]; sp.t += dt; sp.vy += 12 * dt; sp.x += sp.vx * dt; sp.y += sp.vy * dt;
      if (sp.t > 0.5) sparks.splice(i, 1);
    }
    if (msgT > 0) { msgT -= dt; if (msgT <= 0) needsDraw = true; }
    if (needsDraw || phase !== 'idle' || floaters.length || sparks.length || msgT > 0 || hintMove) { needsDraw = false; draw(); }
  }

  function finish() {
    if (ended) return;
    ended = true;
    ctx.complete();
  }

  function updateInfo() {
    movesEl.textContent = '🔄 ' + moves + '번';
  }

  /* ---------------- 그림 ---------------- */
  function star(c, cx, cy, ro, ri, n) {
    c.beginPath();
    for (var i = 0; i < n * 2; i++) {
      var r = i % 2 ? ri : ro, a = -Math.PI / 2 + i * Math.PI / n;
      c.lineTo(cx + Math.cos(a) * r, cy + Math.sin(a) * r);
    }
    c.closePath();
  }
  function drawPiece(c, t) {
    // 0~1 단위 좌표계에서 그린다
    c.lineJoin = 'round'; c.lineCap = 'round';
    var gr;
    if (t === 0) {          // 빨간 장식 공
      gr = c.createRadialGradient(0.4, 0.45, 0.05, 0.5, 0.56, 0.38);
      gr.addColorStop(0, '#ff8a8a'); gr.addColorStop(0.5, '#e02a2a'); gr.addColorStop(1, '#8e0d12');
      c.fillStyle = gr; c.beginPath(); c.arc(0.5, 0.57, 0.35, 0, Math.PI * 2); c.fill();
      c.fillStyle = '#f2c94c'; c.fillRect(0.41, 0.13, 0.18, 0.11);
      c.strokeStyle = '#f2c94c'; c.lineWidth = 0.04; c.beginPath(); c.arc(0.5, 0.1, 0.05, 0, Math.PI * 2); c.stroke();
      c.strokeStyle = 'rgba(255,255,255,.75)'; c.lineWidth = 0.05; c.beginPath(); c.arc(0.5, 0.57, 0.24, 3.6, 4.4); c.stroke();
    } else if (t === 1) {   // 금색 종
      gr = c.createLinearGradient(0.2, 0, 0.8, 0);
      gr.addColorStop(0, '#b8860b'); gr.addColorStop(0.45, '#ffe27a'); gr.addColorStop(1, '#c08a10');
      c.fillStyle = gr; c.beginPath();
      c.moveTo(0.5, 0.15); c.bezierCurveTo(0.28, 0.15, 0.28, 0.4, 0.26, 0.6); c.quadraticCurveTo(0.22, 0.72, 0.12, 0.76);
      c.lineTo(0.88, 0.76); c.quadraticCurveTo(0.78, 0.72, 0.74, 0.6); c.bezierCurveTo(0.72, 0.4, 0.72, 0.15, 0.5, 0.15); c.fill();
      c.fillStyle = '#8a5a00'; c.beginPath(); c.arc(0.5, 0.82, 0.07, 0, Math.PI * 2); c.fill();
      c.fillStyle = '#2e9d4f'; c.beginPath(); c.ellipse(0.4, 0.13, 0.1, 0.05, -0.4, 0, Math.PI * 2); c.ellipse(0.6, 0.13, 0.1, 0.05, 0.4, 0, Math.PI * 2); c.fill();
    } else if (t === 2) {   // 노란 별
      gr = c.createRadialGradient(0.5, 0.5, 0.05, 0.5, 0.52, 0.45);
      gr.addColorStop(0, '#fffbe0'); gr.addColorStop(0.6, '#ffd21f'); gr.addColorStop(1, '#e08a00');
      c.fillStyle = gr; star(c, 0.5, 0.53, 0.44, 0.19, 5); c.fill();
      c.strokeStyle = '#a65f00'; c.lineWidth = 0.03; c.stroke();
    } else if (t === 3) {   // 초록 트리
      c.fillStyle = '#7a4a1e'; c.fillRect(0.44, 0.76, 0.12, 0.14);
      c.fillStyle = '#1f9d48';
      [[0.1, 0.52, 0.26], [0.18, 0.66, 0.24], [0.26, 0.8, 0.22]].forEach(function (a, i) {
        var top = [0.08, 0.24, 0.4][i];
        c.beginPath(); c.moveTo(0.5, top); c.lineTo(0.5 + a[2] + 0.04 * i, a[1] + 0.02); c.lineTo(0.5 - a[2] - 0.04 * i, a[1] + 0.02); c.closePath(); c.fill();
      });
      c.fillStyle = '#ff4d4d'; c.beginPath(); c.arc(0.42, 0.5, 0.035, 0, 7); c.arc(0.6, 0.66, 0.035, 0, 7); c.fill();
      c.fillStyle = '#ffe14d'; c.beginPath(); c.arc(0.55, 0.38, 0.035, 0, 7); c.arc(0.36, 0.72, 0.035, 0, 7); c.fill();
    } else if (t === 4) {   // 파란 선물 상자
      c.fillStyle = '#2f6fe0'; c.fillRect(0.16, 0.32, 0.68, 0.56);
      c.fillStyle = '#4b8bff'; c.fillRect(0.12, 0.26, 0.76, 0.14);
      c.fillStyle = '#ffd23f'; c.fillRect(0.45, 0.26, 0.1, 0.62);
      c.strokeStyle = '#ffd23f'; c.lineWidth = 0.06;
      c.beginPath(); c.ellipse(0.38, 0.19, 0.11, 0.06, 0.5, 0, Math.PI * 2); c.stroke();
      c.beginPath(); c.ellipse(0.62, 0.19, 0.11, 0.06, -0.5, 0, Math.PI * 2); c.stroke();
    } else {                // 보라 눈송이
      gr = c.createRadialGradient(0.5, 0.5, 0.05, 0.5, 0.5, 0.42);
      gr.addColorStop(0, '#c7a4ff'); gr.addColorStop(1, '#6a2fc9');
      c.fillStyle = gr; c.beginPath(); c.arc(0.5, 0.5, 0.4, 0, Math.PI * 2); c.fill();
      c.strokeStyle = '#fff'; c.lineWidth = 0.045;
      for (var i = 0; i < 6; i++) {
        var a = i * Math.PI / 3, x = Math.cos(a), y = Math.sin(a);
        c.beginPath(); c.moveTo(0.5, 0.5); c.lineTo(0.5 + x * 0.3, 0.5 + y * 0.3); c.stroke();
        var bx = 0.5 + x * 0.19, by = 0.5 + y * 0.19;
        c.beginPath(); c.moveTo(bx, by); c.lineTo(bx + Math.cos(a + 0.8) * 0.08, by + Math.sin(a + 0.8) * 0.08);
        c.moveTo(bx, by); c.lineTo(bx + Math.cos(a - 0.8) * 0.08, by + Math.sin(a - 0.8) * 0.08); c.stroke();
      }
    }
  }
  function buildSprites() {
    var px = Math.max(8, Math.round(cs * dpr));
    sprites = [];
    for (var t = 0; t < K; t++) {
      var cv = document.createElement('canvas'); cv.width = cv.height = px;
      var c = cv.getContext('2d');
      c.scale(px, px);
      c.translate(0.06, 0.06); c.scale(0.88, 0.88);
      drawPiece(c, t);
      sprites.push(cv);
    }
    bgCanvas = document.createElement('canvas');
    bgCanvas.width = bgCanvas.height = Math.round(boardPx * dpr);
    var b = bgCanvas.getContext('2d');
    b.scale(dpr, dpr);
    b.fillStyle = 'rgba(10,30,60,.85)'; roundRect(b, 0, 0, boardPx, boardPx, 12); b.fill();
    for (var r = 0; r < N; r++) for (var cc = 0; cc < N; cc++) {
      b.fillStyle = (r + cc) % 2 ? 'rgba(255,255,255,.07)' : 'rgba(255,255,255,.13)';
      roundRect(b, cc * cs + 2, r * cs + 2, cs - 4, cs - 4, 7); b.fill();
    }
  }
  function roundRect(c, x, y, w, h, r) {
    c.beginPath(); c.moveTo(x + r, y); c.arcTo(x + w, y, x + w, y + h, r); c.arcTo(x + w, y + h, x, y + h, r);
    c.arcTo(x, y + h, x, y, r); c.arcTo(x, y, x + w, y, r); c.closePath();
  }

  function layout() {
    if (!wrap) return;
    var pad = 0;                    // 판을 화면 너비 가득: 320px 에서 6칸 53px · 7칸 45px · 8칸 40px
    var w = wrap.clientWidth - pad, h = wrap.clientHeight - pad;
    var next = Math.floor(Math.min(w / N, h / N, BIG ? 80 : 64));
    next = Math.max(36, next);
    var nd = Math.min(window.devicePixelRatio || 1, 2);
    if (next === cs && nd === dpr && sprites.length) return;
    cs = next; dpr = nd; boardPx = cs * N;
    canvas.style.width = canvas.style.height = boardPx + 'px';
    canvas.width = canvas.height = Math.round(boardPx * dpr);
    buildSprites();
    draw();
  }

  function draw() {
    if (!g) return;
    g.setTransform(1, 0, 0, 1, 0, 0);
    g.clearRect(0, 0, canvas.width, canvas.height);
    g.drawImage(bgCanvas, 0, 0);
    g.setTransform(dpr, 0, 0, dpr, 0, 0);
    if (selected >= 0) {
      g.fillStyle = 'rgba(255,240,150,.45)';
      roundRect(g, (selected % N) * cs + 1, ((selected / N) | 0) * cs + 1, cs - 2, cs - 2, 8); g.fill();
    }
    g.save();
    roundRect(g, 0, 0, boardPx, boardPx, 12); g.clip();
    for (var i = 0; i < N * N; i++) {
      var p = grid[i]; if (!p || p.s <= 0.01) continue;
      var size = cs * p.s, x = p.x * cs + (cs - size) / 2, y = p.y * cs + (cs - size) / 2;
      if (i === selected && phase === 'idle') { var pulse = 1.06; size *= pulse; x -= cs * 0.03; y -= cs * 0.03; }
      g.drawImage(sprites[p.t], x, y, size, size);
    }
    if (!ctx.lowFx) {
      for (i = 0; i < sparks.length; i++) {
        var sp = sparks[i];
        g.globalAlpha = Math.max(0, 1 - sp.t / 0.5);
        g.fillStyle = ['#ff6b6b', '#ffd36b', '#fff27a', '#6be38f', '#7fb2ff', '#d0b0ff'][sp.c] || '#fff';
        g.fillRect(sp.x * cs - 3, sp.y * cs - 3, 6, 6);
      }
      g.globalAlpha = 1;
    }
    g.restore();
    g.textAlign = 'center'; g.textBaseline = 'middle';
    for (i = 0; i < floaters.length; i++) {
      var f = floaters[i];
      g.globalAlpha = Math.max(0, 1 - f.t / 0.8);
      g.font = 'bold ' + Math.round(cs * 0.45) + 'px sans-serif';
      g.lineWidth = 4; g.strokeStyle = 'rgba(0,0,0,.6)';
      g.strokeText(f.text, Math.min(boardPx - 50, Math.max(50, f.x * cs)), f.y * cs - f.t * cs);
      g.fillStyle = '#fff6b0'; g.fillText(f.text, Math.min(boardPx - 50, Math.max(50, f.x * cs)), f.y * cs - f.t * cs);
    }
    g.globalAlpha = 1;
    if (msgT > 0 && msg) {
      g.fillStyle = 'rgba(0,0,0,.6)'; g.fillRect(0, boardPx / 2 - 24, boardPx, 48);
      g.fillStyle = '#fff'; g.font = 'bold 18px sans-serif'; g.fillText(msg, boardPx / 2, boardPx / 2);
    }
    if (hintMove && phase === 'idle' && !timeUp && blinkOn()) {   // 5초 동안 멈춰 있으면 바꿀 두 장식이 깜빡깜빡
      var mv = hintMove;
      var ar = (mv[0] / N) | 0, ac = mv[0] % N, br = (mv[1] / N) | 0, bc = mv[1] % N;
      var x0 = Math.min(ac, bc) * cs, y0 = Math.min(ar, br) * cs, w0 = (Math.abs(ac - bc) + 1) * cs, h0 = (Math.abs(ar - br) + 1) * cs;
      g.fillStyle = 'rgba(255,236,120,.38)';
      [mv[0], mv[1]].forEach(function (k) { roundRect(g, (k % N) * cs + 2, ((k / N) | 0) * cs + 2, cs - 4, cs - 4, 9); g.fill(); });
      g.lineWidth = Math.max(4, cs * 0.09); g.strokeStyle = '#fff36b';
      roundRect(g, x0 + 2, y0 + 2, w0 - 4, h0 - 4, 10); g.stroke();
      [mv[0], mv[1]].forEach(function (k) {   // 장식을 조금 크게 다시 그려 "톡톡" 튀는 느낌
        var p = grid[k]; if (!p) return;
        var sz = cs * 1.1;
        g.drawImage(sprites[p.t], (k % N) * cs - cs * 0.05, ((k / N) | 0) * cs - cs * 0.05, sz, sz);
      });
      // 두 장식 사이에 ↔ / ↕ 화살표
      g.fillStyle = '#ffffff'; g.strokeStyle = 'rgba(0,0,0,.7)'; g.lineWidth = 3;
      g.font = 'bold ' + Math.round(cs * 0.5) + 'px sans-serif'; g.textAlign = 'center'; g.textBaseline = 'middle';
      var mx = x0 + w0 / 2, my = y0 + h0 / 2, arrow = ar === br ? '↔' : '↕';
      g.strokeText(arrow, mx, my); g.fillText(arrow, mx, my);
    }
  }

  function blinkOn() { return hintMove ? Math.floor((hintT - hintStart) * BLINK_HZ * 2) % 2 === 0 : false; }

  /* ---------------- 터치 입력 ---------------- */
  function cellFromEvent(e) {
    var r = canvas.getBoundingClientRect();
    var c = Math.floor((e.clientX - r.left) / cs), row = Math.floor((e.clientY - r.top) / cs);
    if (c < 0 || row < 0 || c >= N || row >= N) return -1;
    return idx(row, c);
  }
  function onDown(e) {
    e.preventDefault();
    if (ptr && !e.isPrimary) return;                     // 두 번째 손가락은 무시
    ptr = null;                                          // 새 첫 손가락이면 남아 있던 기록은 버린다
    if (ended || ctx.isPaused()) return;
    hintT = 0; if (hintMove) { hintMove = null; needsDraw = true; }
    var cell = cellFromEvent(e);
    if (cell < 0) return;
    ptr = { id: e.pointerId, x: e.clientX, y: e.clientY, cell: cell, done: false };
    try { canvas.setPointerCapture(e.pointerId); } catch (er) { /* 무시 */ }
  }
  function onMove(e) {
    if (!ptr || e.pointerId !== ptr.id) return;
    e.preventDefault();
    if (ptr.done) return;
    var dx = e.clientX - ptr.x, dy = e.clientY - ptr.y;
    if (Math.max(Math.abs(dx), Math.abs(dy)) < cs * 0.35) return;
    ptr.done = true;
    var r = (ptr.cell / N) | 0, c = ptr.cell % N, tr = r, tc = c;
    if (Math.abs(dx) > Math.abs(dy)) tc += dx > 0 ? 1 : -1; else tr += dy > 0 ? 1 : -1;
    if (tr < 0 || tc < 0 || tr >= N || tc >= N) return;
    trySwap(ptr.cell, idx(tr, tc));
  }
  function onUp(e) {
    if (!ptr || e.pointerId !== ptr.id) return;
    e.preventDefault();
    var p = ptr; ptr = null;
    if (p.done || e.type !== 'pointerup' || phase !== 'idle' || timeUp || ended || ctx.isPaused()) return;
    var cell = p.cell;
    if (selected >= 0 && selected !== cell) {
      var sr = (selected / N) | 0, sc = selected % N, r = (cell / N) | 0, c = cell % N;
      if (Math.abs(sr - r) + Math.abs(sc - c) === 1) { trySwap(selected, cell); return; }
    }
    selected = selected === cell ? -1 : cell;
    needsDraw = true;
  }
  function onLost(e) { if (ptr && e.pointerId === ptr.id) ptr = null; }

  function exposeDebug() {
    if (!debug) return;
    window.__jewel_popDebug = {
      phase: function () { return phase; },
      geom: function () { var r = canvas.getBoundingClientRect(); return { left: r.left, top: r.top, cs: cs, n: N }; },
      moves: function () {
        // 각 가능한 이동과, 그 이동으로 바로 터지는 장식 수
        var T = types();
        return allMoves(T).map(function (m) {
          var U = T.slice(), x = U[m[0]]; U[m[0]] = U[m[1]]; U[m[1]] = x;
          var n = 0; for (var i = 0; i < N * N; i++) if (runAt(U, (i / N) | 0, i % N)) n++;
          return { a: m[0], b: m[1], n: n };
        });
      },
      state: function () { return { score: score, moves: moves, bestCombo: bestCombo, timeUp: timeUp }; },
      hint: function () { return { enabled: HINT, cells: hintMove ? hintMove.slice() : null, on: blinkOn(), idle: hintT, after: HINT_SEC }; },
      initial: function () { return { matches: !!initialMatch, movesAvail: initialMoves }; }
    };
  }

  return {
    load: function () {
      root = el('div', 'g-jewel-pop' + (BIG ? ' jp-big' : ''));
      info = el('div', 'jp-info');
      movesEl = el('div', 'jp-moves', '');
      comboEl = el('div', 'jp-combo', '');
      info.appendChild(movesEl); info.appendChild(comboEl);
      wrap = el('div', 'jp-wrap');
      canvas = el('canvas', 'jp-canvas');
      canvas.setAttribute('aria-label', '보석 판');
      wrap.appendChild(canvas);
      root.appendChild(info); root.appendChild(wrap);
      root.addEventListener('pointerdown', function (e) { e.preventDefault(); });
      ctx.root.appendChild(root);
      g = canvas.getContext('2d');
      canvas.addEventListener('pointerdown', onDown);
      canvas.addEventListener('pointermove', onMove);
      canvas.addEventListener('pointerup', onUp);
      canvas.addEventListener('pointercancel', onUp);
      canvas.addEventListener('lostpointercapture', onLost);
      var onRes = function () { layout(); };
      window.addEventListener('resize', onRes);
      winHandlers.push(['resize', onRes]);
      // 게임 CSS 가 늦게 적용되거나 화면 크기가 바뀌어도 판 크기를 다시 맞춘다
      if (typeof ResizeObserver !== 'undefined') { ro = new ResizeObserver(function () { layout(); }); ro.observe(wrap); }
      newBoard();
      initialMatch = hasAnyMatch(types()); initialMoves = allMoves(types()).length;
      layout();
      updateInfo();
      ctx.hud({ score: 0, time: TIME_LIMIT });
      exposeDebug();
    },
    start: function () {
      started = true;
      stopLoop = ctx.loop(step);
    },
    pause: function () { ptr = null; },          // 시간·애니메이션은 ctx.loop 가 멈추면서 함께 멈춘다
    resume: function () { ptr = null; },
    end: function () { ended = true; if (stopLoop) { stopLoop(); stopLoop = null; } },
    submit: function () {
      return { score: Math.max(0, Math.round(score)), moves: Math.min(1000, moves), best_combo: Math.min(60, bestCombo), pieces: Math.min(30000, pieces) };
    },
    destroy: function () {
      ended = true;
      if (stopLoop) { stopLoop(); stopLoop = null; }
      winHandlers.forEach(function (h) { window.removeEventListener(h[0], h[1]); });
      winHandlers = [];
      if (ro) { ro.disconnect(); ro = null; }
      if (canvas) {
        canvas.removeEventListener('pointerdown', onDown);
        canvas.removeEventListener('pointermove', onMove);
        canvas.removeEventListener('pointerup', onUp);
        canvas.removeEventListener('pointercancel', onUp);
        canvas.removeEventListener('lostpointercapture', onLost);
      }
      if (root) root.remove();
      root = wrap = canvas = g = null; sprites = []; bgCanvas = null; grid = [];
      if (window.__jewel_popDebug) window.__jewel_popDebug = undefined;
    }
  };
});
