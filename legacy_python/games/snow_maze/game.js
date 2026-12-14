/* 눈꽃 미로 탈출 (snow_maze)
 * 매번 새로 만들어지는 미로에서 열쇠(keys 개)를 모두 찾고 선물을 모아 출구로 탈출한다.
 * 이동: 스와이프(갈림길까지 길을 따라 쭉 이동) + 화면 아래 방향 버튼(한 칸, 꾹 누르면 반복).
 * 점수 = 선물 × 50 + 찾은 열쇠 × 50 + (탈출 시 300 + 남은 시간(초, 내림) × 3).
 * hint_on = 1 (lv1 기본, 보조 모드에서 자동으로 켜짐)이고 hint_sec > 0 이면 그 시간 동안 열쇠·선물·탈출 진전이 없을 때 다음 목표까지 길을 반짝이는 점으로 잠깐 보여 준다. */
XmasGame.define(function (ctx) {
  'use strict';
  var S = ctx.settings || {};
  var C = Math.max(5, Math.min(13, S.maze_cols | 0 || 7)), R = Math.max(5, Math.min(17, S.maze_rows | 0 || 9));
  var NG = Math.max(0, Math.min(6, S.gifts | 0)), TIME = +S.time_limit || 90;
  var NK = Math.max(1, Math.min(3, S.keys | 0 || 1)), HINT_SHOW = 3;
  // 길 안내: hint_on 스위치(예전 설정처럼 hint_on 이 없으면 hint_sec > 0 만으로 켬)
  var HINT = S.hint_on === undefined ? Math.max(0, +S.hint_sec || 0) : (+S.hint_on ? Math.max(3, +S.hint_sec || 12) : 0);
  var BIG = !!ctx.bigTouch; // lv1·보조 모드: 방향 버튼 64px 이상 (하네스처럼 값이 없으면 보통 크기)
  var DEBUG = /(?:^|[?&])debug=1(?:&|$)/.test(location.search);
  var GIFT_PTS = 50, KEY_PTS = 50, ESCAPE_PTS = 300, TIME_PTS = 3, SPEED = 8; // SPEED: 초당 칸 수(최대)
  // 방향: dx, dy, 내 쪽 비트, 반대쪽 비트
  var DIRS = { up: [0, -1, 1, 4], right: [1, 0, 2, 8], down: [0, 1, 4, 1], left: [-1, 0, 8, 2] };
  var DLIST = ['up', 'right', 'down', 'left'];

  var wrap, cv, g, pad, layer, W = 0, H = 0, dpr = 1, cell = 20, ox = 0, oy = 0, padH = 76;
  var open = [], items = {}, keyCells = [], exitCell = C * R - 1;
  var px = 0, py = 0, fromX = 0, fromY = 0, moveT = 1, moving = false, slideDir = null, pendingSwipe = null, queue = [], lastDir = 'down';
  var held = null; // {dir, pid, next}
  var gifts = 0, keysFound = 0, hasKey = false, escaped = false, timeLeft = 0, endAt = 0;
  var lastProgress = 0, hintPath = null, hintUntil = 0;
  var stopLoop = null, ended = false, destroyed = false, listeners = [], hudKey = '', lastT = -1, msgUntil = 0, msgText = '';
  var flakes = [], offSwipe = null;

  function on(el, ev, fn, opt) { el.addEventListener(ev, fn, opt); listeners.push([el, ev, fn, opt]); }
  function idx(x, y) { return y * C + x; }

  /* ---------- 미로 만들기 (반복형 깊이 우선 탐색) ---------- */
  function generate() {
    var o = new Array(C * R), vis = new Array(C * R), st = [0], i;
    for (i = 0; i < C * R; i++) { o[i] = 0; vis[i] = false; }
    vis[0] = true;
    while (st.length) {
      var c = st[st.length - 1], x = c % C, y = (c / C) | 0, nb = [];
      for (i = 0; i < 4; i++) {
        var d = DIRS[DLIST[i]], nx = x + d[0], ny = y + d[1];
        if (nx >= 0 && ny >= 0 && nx < C && ny < R && !vis[idx(nx, ny)]) nb.push([idx(nx, ny), d]);
      }
      if (!nb.length) { st.pop(); continue; }
      var pick = nb[Math.floor(Math.random() * nb.length)];
      o[c] |= pick[1][2]; o[pick[0]] |= pick[1][3]; vis[pick[0]] = true; st.push(pick[0]);
    }
    return o;
  }
  function bfs(o, s) {
    var dist = new Array(C * R), q = [s], h = 0, i;
    for (i = 0; i < C * R; i++) dist[i] = -1;
    dist[s] = 0;
    while (h < q.length) {
      var c = q[h++];
      for (i = 0; i < 4; i++) {
        var d = DIRS[DLIST[i]];
        if (o[c] & d[2]) { var n = c + d[0] + d[1] * C; if (dist[n] < 0) { dist[n] = dist[c] + 1; q.push(n); } }
      }
    }
    return dist;
  }
  function build() {
    // 열쇠는 "시작→열쇠→출구" 거리가 충분히 긴 곳 중에서 고른다
    var best = null;
    for (var tries = 0; tries < 20; tries++) {
      var o = generate(), a = bfs(o, 0), b = bfs(o, exitCell), mx = 0, k;
      for (k = 1; k < C * R - 1; k++) mx = Math.max(mx, a[k] + b[k]);
      if (!best || mx > best.mx) best = { o: o, a: a, b: b, mx: mx };
      if (mx >= C * R * 0.6) break;
    }
    open = best.o;
    var cands = [];
    for (var j = 1; j < C * R - 1; j++) if (best.a[j] + best.b[j] >= best.mx * 0.85) cands.push(j);
    // 그중에서도 출발점·출구 양쪽에서 미로 거리로 멀리 떨어진 칸(경로 한가운데·깊은 곁가지)을 고른다
    var bestMin = 0;
    cands.forEach(function (j2) { bestMin = Math.max(bestMin, Math.min(best.a[j2], best.b[j2])); });
    var mids = cands.filter(function (j2) { return Math.min(best.a[j2], best.b[j2]) >= bestMin - 1; });
    keyCells = [mids[Math.floor(Math.random() * mids.length)]];
    // 열쇠가 여러 개면: 출발점·출구·이미 놓은 열쇠와의 미로 거리가 가장 먼 칸에 차례로 놓는다(서로 멀리 떨어지게)
    var dists = [best.a, best.b, bfs(open, keyCells[0])];
    while (keyCells.length < NK) {
      var scored = [];
      for (var q = 1; q < C * R - 1; q++) {
        if (keyCells.indexOf(q) >= 0) continue;
        var md = 1e9;
        for (var di = 0; di < dists.length; di++) md = Math.min(md, dists[di][q]);
        scored.push([md, q]);
      }
      if (!scored.length) break;
      scored.sort(function (u, v) { return v[0] - u[0]; });
      var top = scored.slice(0, Math.min(3, scored.length)).filter(function (u) { return u[0] >= scored[0][0] - 1; });
      var kc = top[Math.floor(Math.random() * top.length)][1];
      keyCells.push(kc); dists.push(bfs(open, kc));
    }
    NK = keyCells.length;
    items = {};
    keyCells.forEach(function (kc2) { items[kc2] = 'key'; });
    var free = [];
    for (var f = 1; f < C * R - 1; f++) if (!items[f] && best.a[f] >= 3) free.push(f);
    for (var n = 0; n < NG && free.length; n++) {
      var p = free.splice(Math.floor(Math.random() * free.length), 1)[0];
      items[p] = 'gift';
    }
  }

  /* ---------- 화면 배치 ---------- */
  function resize() {
    if (destroyed || !wrap) return;
    var w = wrap.clientWidth, h = wrap.clientHeight;
    if (!w || !h) return;
    W = w; H = h;
    padH = BIG ? Math.max(84, Math.min(100, Math.round(H * 0.14))) : Math.max(68, Math.min(92, Math.round(H * 0.13)));
    pad.style.height = padH + 'px';
    var areaH = H - padH;
    dpr = Math.min(2, window.devicePixelRatio || 1);
    cv.width = Math.round(W * dpr); cv.height = Math.round(areaH * dpr);
    cv.style.width = W + 'px'; cv.style.height = areaH + 'px';
    cell = Math.floor(Math.min((W - 12) / C, (areaH - 12) / R));
    ox = Math.round((W - cell * C) / 2); oy = Math.round((areaH - cell * R) / 2);
    drawLayer(areaH);
    flakes = [];
    var nf = ctx.lowFx ? 0 : 24;
    for (var i = 0; i < nf; i++) flakes.push({ x: Math.random() * W, y: Math.random() * areaH, v: 10 + Math.random() * 20, r: 1 + Math.random() * 1.5 });
  }

  // 벽은 미리 그려 두고 매 프레임 복사만 한다
  function drawLayer(areaH) {
    layer = document.createElement('canvas'); layer.width = cv.width; layer.height = cv.height;
    var b = layer.getContext('2d'); b.setTransform(dpr, 0, 0, dpr, 0, 0);
    var grd = b.createLinearGradient(0, 0, 0, areaH);
    grd.addColorStop(0, '#16325c'); grd.addColorStop(1, '#2b5a8c');
    b.fillStyle = grd; b.fillRect(0, 0, W, areaH);
    b.fillStyle = '#dceeff'; b.fillRect(ox, oy, cell * C, cell * R);
    b.strokeStyle = '#2f6fb3'; b.lineCap = 'round';
    b.lineWidth = Math.max(2, Math.round(cell * 0.14));
    b.beginPath();
    for (var y = 0; y < R; y++) for (var x = 0; x < C; x++) {
      var o = open[idx(x, y)], X = ox + x * cell, Y = oy + y * cell;
      if (!(o & 1)) { b.moveTo(X, Y); b.lineTo(X + cell, Y); }
      if (!(o & 8)) { b.moveTo(X, Y); b.lineTo(X, Y + cell); }
      if (x === C - 1 && !(o & 2)) { b.moveTo(X + cell, Y); b.lineTo(X + cell, Y + cell); }
      if (y === R - 1 && !(o & 4)) { b.moveTo(X, Y + cell); b.lineTo(X + cell, Y + cell); }
    }
    b.stroke();
    // 출발점 표시
    b.fillStyle = 'rgba(80,200,120,.35)'; b.fillRect(ox + 2, oy + 2, cell - 4, cell - 4);
  }

  /* ---------- 이동 ---------- */
  function canMove(x, y, dir) { return !!(open[idx(x, y)] & DIRS[dir][2]); }
  function openCount(c) { var n = 0; for (var i = 0; i < 4; i++) if (open[c] & DIRS[DLIST[i]][2]) n++; return n; }

  function tryStep(dir) {
    if (escaped || ended) return false;
    if (moving) { if (queue.length < 3) queue.push(dir); return false; }
    if (!canMove(px, py, dir)) { if (!slideDir) bump(); return false; }
    var d = DIRS[dir];
    fromX = px; fromY = py; px += d[0]; py += d[1]; moveT = 0; moving = true; lastDir = dir;
    return true;
  }
  function bump() { ctx.vibrate(15); }

  function arrive() {
    var c = idx(px, py), it = items[c];
    var stop = false;
    if (it === 'gift') { delete items[c]; gifts++; ctx.vibrate(25); showMsg('🎁 선물 +' + GIFT_PTS); stop = true; }
    else if (it === 'key') {
      delete items[c]; keysFound++; hasKey = keysFound >= NK; ctx.vibrate(40); stop = true;
      showMsg(hasKey ? '🔑 열쇠를 모두 찾았어요! 출구로 가요' : '🔑 열쇠 ' + keysFound + '/' + NK + ' — 하나 더 찾아요');
    }
    if (it) { lastProgress = ctx.elapsed(); hintUntil = 0; }
    if (c === exitCell) {
      stop = true;
      if (hasKey) {
        escaped = true; slideDir = null; pendingSwipe = null; queue = [];
        timeLeft = Math.floor(Math.max(0, TIME - ctx.elapsed()));
        showMsg('🎉 탈출 성공!', 5); endAt = ctx.elapsed() + 0.9; ctx.vibrate(80);
      } else showMsg(NK > 1 ? '🔒 열쇠 ' + NK + '개를 모두 찾아야 해요!' : '🔒 열쇠를 먼저 찾아야 해요!');
    }
    updateHud();
    if (escaped) return;
    if (pendingSwipe) { var sd = pendingSwipe; pendingSwipe = null; slideDir = sd; if (!tryStep(sd)) slideDir = null; return; }
    // 스와이프 이동: 갈림길·막다른 길·물건이 나올 때까지 길을 따라간다
    if (slideDir) {
      if (stop || openCount(c) !== 2) { slideDir = null; }
      else {
        var back = DIRS[lastDir], next = null;
        for (var i = 0; i < 4; i++) {
          var dn = DLIST[i], dd = DIRS[dn];
          if ((open[c] & dd[2]) && !(dd[0] === -back[0] && dd[1] === -back[1])) next = dn;
        }
        slideDir = next;
        if (next) { tryStep(next); return; }
      }
    }
    if (queue.length) tryStep(queue.shift());
  }

  function showMsg(t, sec) { msgText = t; msgUntil = ctx.elapsed() + (sec || 1.6); }

  function score() {
    return gifts * GIFT_PTS + keysFound * KEY_PTS + (escaped ? ESCAPE_PTS + timeLeft * TIME_PTS : 0);
  }
  function updateHud() {
    var t = (NG ? '🎁 ' + gifts + '/' + NG + '  ' : '') + '🔑 ' + keysFound + '/' + NK;
    if (t !== hudKey) { hudKey = t; ctx.hud({ score: score(), text: t }); }
  }

  /* ---------- 입력 ---------- */
  function onSwipe(dir) {
    if (ended || ctx.isPaused() || escaped) return;
    held = null;
    queue = [];
    if (moving) { slideDir = null; pendingSwipe = dir; return; } // 지금 칸에 도착한 뒤 새 방향으로
    slideDir = dir;
    if (!tryStep(dir)) slideDir = null;
  }
  function btnDown(e) {
    e.preventDefault();
    var b = e.currentTarget, dir = b.getAttribute('data-dir');
    if (ended || ctx.isPaused() || escaped) return;
    if (held && held.pid !== e.pointerId) return; // 버튼은 한 손가락만
    try { b.setPointerCapture(e.pointerId); } catch (er) { /* 무시 */ }
    b.classList.add('on');
    slideDir = null; pendingSwipe = null;
    held = { dir: dir, pid: e.pointerId, next: ctx.elapsed() + 0.3, el: b };
    tryStep(dir);
  }
  function btnUp(e) {
    if (held && held.pid === e.pointerId) { held.el.classList.remove('on'); held = null; }
    e.currentTarget.classList.remove('on');
  }

  /* ---------- 길 안내(힌트) ---------- */
  // 지금 칸에서 다음 목표(가장 가까운 남은 열쇠, 다 찾았으면 출구)까지 최단 경로
  function pathToNext() {
    var s0 = idx(px, py), prev = new Array(C * R), q = [s0], h = 0, goal = -1, i;
    for (i = 0; i < C * R; i++) prev[i] = -2;
    prev[s0] = -1;
    while (h < q.length) {
      var c = q[h++];
      if (hasKey ? c === exitCell : items[c] === 'key') { goal = c; break; }
      for (i = 0; i < 4; i++) {
        var d = DIRS[DLIST[i]];
        if (open[c] & d[2]) { var n = c + d[0] + d[1] * C; if (prev[n] === -2) { prev[n] = c; q.push(n); } }
      }
    }
    if (goal < 0) return null;
    var path = [];
    for (var p = goal; p !== -1; p = prev[p]) path.push(p);
    return path.reverse();
  }

  /* ---------- 그리기 ---------- */
  function drawEmoji(t, x, y, size) { g.fillStyle = '#000'; g.font = Math.round(size) + 'px sans-serif'; g.fillText(t, x, y); }

  function draw(el) {
    g.setTransform(1, 0, 0, 1, 0, 0);
    g.drawImage(layer, 0, 0);
    g.setTransform(dpr, 0, 0, dpr, 0, 0);
    g.textAlign = 'center'; g.textBaseline = 'middle';
    var bob = Math.sin(el * 4) * cell * 0.04;
    if (hintPath && el < hintUntil) {
      var pulse = 0.55 + 0.45 * Math.sin(el * 8);
      g.fillStyle = 'rgba(255,200,40,' + pulse.toFixed(2) + ')';
      for (var hp = 1; hp < hintPath.length; hp++) {
        var hc = hintPath[hp];
        g.beginPath(); g.arc(ox + (hc % C + 0.5) * cell, oy + (((hc / C) | 0) + 0.5) * cell, Math.max(3, cell * 0.12), 0, 7); g.fill();
      }
    }
    for (var k in items) {
      var c = +k, x = ox + (c % C + 0.5) * cell, y = oy + (((c / C) | 0) + 0.5) * cell;
      if (items[k] === 'key') {
        if (!ctx.lowFx) { g.fillStyle = 'rgba(255,215,64,.35)'; g.beginPath(); g.arc(x, y, cell * 0.45, 0, 7); g.fill(); }
        drawEmoji('🔑', x, y + bob, cell * 0.7);
      } else drawEmoji('🎁', x, y + bob, cell * 0.68);
    }
    var ex = ox + (C - 0.5) * cell, ey = oy + (R - 0.5) * cell;
    g.fillStyle = hasKey ? 'rgba(80,220,120,.55)' : 'rgba(230,80,80,.35)'; g.fillRect(ex - cell / 2 + 2, ey - cell / 2 + 2, cell - 4, cell - 4);
    drawEmoji(hasKey ? '🚪' : '🔒', ex, ey, cell * 0.68);
    // 플레이어 (부드럽게 이동)
    var t = Math.min(1, moveT), cx = fromX + (px - fromX) * t, cy = fromY + (py - fromY) * t;
    drawEmoji('⛄', ox + (cx + 0.5) * cell, oy + (cy + 0.5) * cell, cell * 0.8);
    g.fillStyle = 'rgba(255,255,255,.8)';
    for (var i = 0; i < flakes.length; i++) { var f = flakes[i]; g.fillRect(f.x, f.y, f.r, f.r); }
    if (el < msgUntil && msgText) {
      g.font = 'bold 18px sans-serif';
      var tw = g.measureText(msgText).width + 24;
      g.fillStyle = 'rgba(0,0,0,.6)'; g.fillRect((W - tw) / 2, 8, tw, 34);
      g.fillStyle = '#fff'; g.fillText(msgText, W / 2, 26);
    } else if (el < 4) {
      g.font = 'bold 16px sans-serif'; g.fillStyle = 'rgba(0,0,0,.55)';
      var hint = '👆 미로를 쓱 밀거나 아래 버튼을 눌러요';
      var hw = g.measureText(hint).width + 20; g.fillRect((W - hw) / 2, 8, hw, 30);
      g.fillStyle = '#fff'; g.fillText(hint, W / 2, 24);
    }
  }

  function update(dt) {
    if (ended || destroyed) return;
    if (wrap.clientWidth !== W || wrap.clientHeight !== H) resize();
    var el = ctx.elapsed(), left = TIME - el;
    if (moving) {
      moveT += dt * SPEED;
      if (moveT >= 1) { moveT = 1; moving = false; arrive(); }
    }
    if (HINT > 0 && !escaped && el - lastProgress >= HINT) {
      lastProgress = el; hintPath = pathToNext(); hintUntil = el + HINT_SHOW;
      if (hintPath) showMsg('✨ 반짝이는 길을 따라가 봐요', HINT_SHOW);
    }
    if (held && !moving && el >= held.next && !escaped) { held.next = el + 1 / SPEED + 0.02; tryStep(held.dir); }
    var h = cv.height / dpr;
    for (var i = 0; i < flakes.length; i++) { var f = flakes[i]; f.y += f.v * dt; if (f.y > h) { f.y = -3; f.x = Math.random() * W; } }
    if (W) draw(el);
    var lt = Math.ceil(Math.max(0, escaped ? timeLeft : left));
    if (lt !== lastT) { lastT = lt; ctx.hud({ time: escaped ? timeLeft : left }); }
    if ((escaped && el >= endAt) || (!escaped && left <= 0)) { ended = true; ctx.complete(); }
  }

  // 자동 테스트(debug=1)용 읽기 전용 정보
  function debugInfo() {
    var r = cv ? cv.getBoundingClientRect() : { left: 0, top: 0 };
    var it = {}; for (var k in items) it[k] = items[k];
    return { C: C, R: R, open: open.slice(), px: px, py: py, moving: moving, items: it, exitCell: exitCell,
      keysNeeded: NK, keysFound: keysFound, gifts: gifts, escaped: escaped, ended: ended,
      cell: cell, ox: ox, oy: oy, left: r.left, top: r.top, hintOn: HINT > 0, big: BIG, hintShown: !!(hintPath && ctx.elapsed() < hintUntil) };
  }

  return {
    load: function () {
      build();
      wrap = document.createElement('div'); wrap.className = 'g-snow-maze' + (BIG ? ' sm-big' : '');
      cv = document.createElement('canvas'); cv.className = 'sm-canvas';
      pad = document.createElement('div'); pad.className = 'sm-pad';
      var labels = { left: '◀', up: '▲', down: '▼', right: '▶' }, names = { left: '왼쪽', up: '위', down: '아래', right: '오른쪽' };
      ['left', 'up', 'down', 'right'].forEach(function (d) {
        var b = document.createElement('button');
        b.type = 'button'; b.className = 'sm-btn'; b.setAttribute('data-dir', d); b.setAttribute('aria-label', names[d]);
        b.textContent = labels[d];
        on(b, 'pointerdown', btnDown); on(b, 'pointerup', btnUp); on(b, 'pointercancel', btnUp); on(b, 'lostpointercapture', btnUp);
        pad.appendChild(b);
      });
      wrap.appendChild(cv); wrap.appendChild(pad);
      ctx.root.appendChild(wrap);
      g = cv.getContext('2d');
      on(cv, 'pointerdown', function (e) { e.preventDefault(); });
      on(wrap, 'contextmenu', function (e) { e.preventDefault(); });
      offSwipe = ctx.onSwipe(cv, onSwipe, 20);
      resize();
      ctx.onResize(resize);
      ctx.hud({ score: 0, time: TIME });
      updateHud();
      if (W) draw(0);
      if (DEBUG) window.__snowMazeDebug = debugInfo;
    },
    start: function () { stopLoop = ctx.loop(update); },
    pause: function () { if (held) { held.el.classList.remove('on'); held = null; } },
    resume: function () { },
    end: function () { ended = true; if (stopLoop) { stopLoop(); stopLoop = null; } },
    submit: function () {
      return { score: Math.round(score()), gifts: gifts, keys: keysFound, has_key: hasKey ? 1 : 0, escaped: escaped ? 1 : 0, time_left: escaped ? Math.round(timeLeft) : 0 };
    },
    destroy: function () {
      destroyed = true;
      if (DEBUG && window.__snowMazeDebug === debugInfo) { try { delete window.__snowMazeDebug; } catch (e) { window.__snowMazeDebug = undefined; } }
      if (stopLoop) { stopLoop(); stopLoop = null; }
      if (typeof offSwipe === 'function') { offSwipe(); offSwipe = null; }
      listeners.forEach(function (l) { l[0].removeEventListener(l[1], l[2], l[3]); });
      listeners = [];
      if (wrap) wrap.remove();
      wrap = cv = g = pad = layer = null; held = null; flakes = [];
    }
  };
});
