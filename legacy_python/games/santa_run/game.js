/* 산타의 눈길 달리기 (가로 스크롤 러너)
 * 단위: 세계 좌표는 미터(m). 화면 배율 scale(px/m)은 게임 영역 크기에서 계산한다.
 * 점수 = 달린 거리(m, 버림) + 선물 수 × gift_points
 * lv1 기본: 느린 속도, 목숨 5개, 둥실 점프, 장애물 미리 알림(점프 화살표·슬라이딩 버튼 깜빡임).
 * 보조 모드에서는 서버가 둥실 점프·미리 알림·2단 점프를 켠다(adjust: assist). 도전 모드는 속도 +15%, 간격 ÷1.15, 시간 −20%.
 * 큰 터치(ctx.bigTouch: lv1·보조): 슬라이딩 버튼 128×80px, 부딪힌 뒤 무적 2초.
 * 처음 속도는 최고 속도를 넘지 않는다(점수 검증 max_score_per_sec = max_speed + 11 과 맞추기 위함).
 */
XmasGame.define(function (ctx) {
  'use strict';
  var S = ctx.settings || {};
  var T = Math.max(5, +S.time_limit || 60);
  var LIVES = Math.max(1, Math.round(+S.lives || 1));
  var VMAX = Math.max(1, Math.min(14, +S.max_speed || 10));
  var V0 = Math.min(VMAX, +S.start_speed || 6), VG = Math.max(0, +S.speed_gain || 0);
  var GAP = Math.max(0.8, +S.obstacle_gap || 1.3), HIGH = Math.max(0, Math.min(0.9, +S.high_ratio || 0));
  var DJ = +S.double_jump ? 1 : 0, GP = Math.max(0, Math.round(+S.gift_points || 0));
  var WARN = S.warn != null ? (+S.warn ? 1 : 0) : 1;   // 장애물 미리 알림(점프 화살표·슬라이딩 버튼 깜빡임)
  var BIG = !!ctx.bigTouch;         // lv1·보조 모드 (하네스 등에서 없으면 false)
  var INVULN = BIG ? 2.0 : 1.5;     // 부딪힌 뒤 무적 시간(초) — lv1·보조 모드는 조금 더 길게
  var GIFT_MIN_GAP = 1.4;           // 선물 최소 간격(초) — 점수 상한 계산에 쓰임
  var VIEW_M = 11, SANTA_X = 2.4, SANTA_W = 0.8, STAND_H = 1.6, SLIDE_H = 0.72;
  // 둥실 점프: 느린 속도에서도 눈더미를 넘기 쉬운 '점프 타이밍 폭'을 넓힌다.
  //  큰 눈더미(부딪히는 폭 1.66m, 넘어야 할 높이 0.77m) 기준 타이밍 폭: 보통 점프는 공중 0.45초 − 1.66/속도,
  //  둥실 점프는 0.67초 − 1.66/속도 → 4.0m/s 에서 0.04초 → 0.25초, 5.2m/s 에서 0.13초 → 0.35초
  var FLOAT = +S.jump_float ? 1 : 0;
  var GRAV = FLOAT ? 18 : 30, JUMP_V = FLOAT ? 8.0 : 9.6, JUMP2_V = FLOAT ? 6.8 : 8.2;

  var wrap, canvas, g, slideBtn, bg = null, ro = null, listeners = [];
  var dpr = 1, W = 0, H = 0, scale = 30, groundY = 0;
  var ended = false, over = false, overAt = 0, stopLoop = null;
  var dist = 0, speed = V0, runT = 0, lives = LIVES, hits = 0, gifts = 0;
  var y = 0, vy = 0, onGround = true, jumpsLeft = 1 + DJ, invuln = 0;
  var slideId = null, slideHeld = false;
  var obstacles = [], giftsArr = [], parts = [], flakes = [];
  var hitLog = [];
  var nextObs = 17, giftTimer = 0, nextGiftIn = 2;
  var warnBranch = false, hudAcc = 1, lastHudLives = -1, legPhase = 0, tutorial = 3.5;

  function on(el, ev, fn, opt) { el.addEventListener(ev, fn, opt); listeners.push([el, ev, fn, opt]); }
  function rand(a, b) { return a + Math.random() * (b - a); }
  function score() { return Math.floor(dist) + gifts * GP; }

  /* ---------- 크기 ---------- */
  function layout() {
    if (!wrap) return;
    var w = wrap.clientWidth, h = wrap.clientHeight;
    if (w < 10 || h < 10) return;
    dpr = Math.min(window.devicePixelRatio || 1, 2);
    W = w; H = h;
    canvas.width = Math.round(W * dpr); canvas.height = Math.round(H * dpr);
    canvas.style.width = W + 'px'; canvas.style.height = H + 'px';
    scale = Math.min(W / VIEW_M, H / 8);
    // 달리기 띠: 화면 위쪽~가운데. 바닥선 아래는 눈밭 + 슬라이딩 버튼 자리
    groundY = Math.round(Math.min(H - 110, Math.max(scale * 4.2, H * 0.56)));
    // 배경(하늘·달·먼 별) 미리 그리기
    bg = bg || document.createElement('canvas');
    bg.width = canvas.width; bg.height = canvas.height;
    var b = bg.getContext('2d');
    b.setTransform(dpr, 0, 0, dpr, 0, 0);
    var sky = b.createLinearGradient(0, 0, 0, groundY);
    sky.addColorStop(0, '#0a1a3a'); sky.addColorStop(1, '#3a6aa8');
    b.fillStyle = sky; b.fillRect(0, 0, W, groundY + 2);
    b.fillStyle = '#fff6c2'; b.beginPath(); b.arc(W * 0.8, groundY * 0.2, scale * 0.7, 0, 7); b.fill();
    b.fillStyle = 'rgba(255,255,255,.8)';
    for (var i = 0; i < 30; i++) { b.fillRect((i * 97 % 101) / 101 * W, (i * 53 % 89) / 89 * groundY * 0.6, 2, 2); }
    var snow = b.createLinearGradient(0, groundY, 0, H);
    snow.addColorStop(0, '#f4f8ff'); snow.addColorStop(1, '#c9dcf2');
    b.fillStyle = snow; b.fillRect(0, groundY, W, H - groundY);
    b.fillStyle = 'rgba(60,90,140,.12)';
    for (var k = 0; k < 6; k++) { b.beginPath(); b.ellipse(W * (k / 5), groundY + (H - groundY) * 0.55, W * 0.18, 10, 0, 0, 7); b.fill(); }
    if (!flakes.length && !ctx.lowFx) for (var f = 0; f < 36; f++) flakes.push({ x: Math.random(), y: Math.random(), s: rand(1, 2.6), v: rand(0.04, 0.12) });
    draw();
  }

  function sx(wx) { return (wx - dist) * scale; }   // 세계 x → 화면 x
  function sy(h) { return groundY - h * scale; }    // 높이 → 화면 y

  /* ---------- 생성 ---------- */
  function spawnObstacle() {
    var x = dist + VIEW_M + 2;
    var high = Math.random() < HIGH;
    if (high) obstacles.push({ type: 'branch', x: x, w: 1.4, bottom: 1.05, top: 4.5, hit: false });
    else {
      var big = Math.random() < 0.35;
      obstacles.push({ type: 'drift', x: x, w: big ? 1.3 : 1.0, top: big ? 0.85 : 0.7, hit: false });
    }
    nextObs = dist + Math.max(GAP * speed, 5.5) + rand(0, 0.9) * speed;
  }
  function spawnGift() {
    var x = dist + VIEW_M + 2;
    for (var i = 0; i < obstacles.length; i++) if (Math.abs(obstacles[i].x - x) < 2.2) return false;
    if (nextObs - x < 2.2 && nextObs - x > -2.2) return false;
    giftsArr.push({ x: x, h: Math.random() < 0.5 ? 0.45 : rand(2.0, 2.5), got: false, ph: Math.random() * 6 });
    return true;
  }

  /* ---------- 입력 ---------- */
  function jump() {
    if (over || ended || ctx.isPaused()) return;
    if (onGround) { vy = JUMP_V; onGround = false; jumpsLeft = DJ; }
    else if (jumpsLeft > 0) { vy = JUMP2_V; jumpsLeft--; puff(SANTA_X, y, 4); }
  }
  function onWrapDown(e) {
    if (e.target === slideBtn) return;
    e.preventDefault();
    tutorial = Math.min(tutorial, 0.6);
    jump();
  }
  function onSlideDown(e) {
    e.preventDefault(); e.stopPropagation();
    if (slideId !== null) return;
    slideId = e.pointerId; slideHeld = true; slideBtn.classList.add('on');
    try { slideBtn.setPointerCapture(e.pointerId); } catch (er) { /* 무시 */ }
    if (!onGround && vy > -14) vy = -14; // 공중이면 빠르게 착지
  }
  function onSlideUp(e) {
    if (e.pointerId !== slideId) return;
    slideId = null; slideHeld = false; slideBtn.classList.remove('on');
  }

  function puff(wx, h, n) {
    if (ctx.lowFx) return;
    for (var i = 0; i < n; i++) parts.push({ x: wx, h: h + 0.1, vx: rand(-2, 1), vh: rand(0.5, 2.5), life: 0.5 });
  }

  /* ---------- 갱신 ---------- */
  function update(dt) {
    var now = ctx.elapsed();
    var left = T - now;
    if (!over) {
      runT += dt;
      speed = Math.min(VMAX, V0 + VG * runT);
      dist += speed * dt;
      legPhase += dt * speed * 1.6;
      // 점프 물리
      if (!onGround) {
        vy -= GRAV * dt; y += vy * dt;
        if (y <= 0) { y = 0; vy = 0; onGround = true; jumpsLeft = 1 + DJ; puff(SANTA_X + dist, 0, 3); }
      }
      if (dist >= nextObs) spawnObstacle();
      giftTimer += dt;
      if (giftTimer >= nextGiftIn) { if (spawnGift()) { giftTimer = 0; nextGiftIn = rand(GIFT_MIN_GAP, 2.8); } else giftTimer = nextGiftIn - 0.15; }
      if (invuln > 0) invuln -= dt;
      collide();
      if (left <= 0) { over = true; overAt = now; }
      if (WARN && slideBtn) {
        var br = false;
        for (var wi = 0; wi < obstacles.length; wi++) {
          var wo = obstacles[wi], ahead = wo.x - (dist + SANTA_X);
          if (wo.type === 'branch' && !wo.hit && ahead > -0.5 && ahead < speed * 1.3) br = true;
        }
        if (br !== warnBranch) { warnBranch = br; slideBtn.classList.toggle('warn', br); }
      }
    }
    obstacles = obstacles.filter(function (o) { return sx(o.x + o.w) > -20; });
    giftsArr = giftsArr.filter(function (gf) { return !gf.got && sx(gf.x) > -20; });
    for (var i = parts.length - 1; i >= 0; i--) {
      var p = parts[i]; p.life -= dt; p.x += p.vx * dt; p.h += p.vh * dt; p.vh -= 6 * dt;
      if (p.life <= 0) parts.splice(i, 1);
    }
    if (tutorial > 0) tutorial -= dt;
    hudAcc += dt;
    if (hudAcc >= 0.25 || lives !== lastHudLives) {
      hudAcc = 0; lastHudLives = lives;
      ctx.hud({ score: score(), time: Math.max(0, left), text: livesText() });
    }
    draw();
    if (over && now - overAt > 0.8) { ctx.hud({ score: score(), time: Math.max(0, left) }); ctx.complete(); }
  }

  // 목숨이 4개 이상이면 좁은 화면(320px)에서 잘리지 않게 '❤️×5' 처럼 줄여 쓴다
  function livesText() {
    var l = Math.max(0, lives);
    return LIVES <= 3 ? '❤️'.repeat(l) + '🖤'.repeat(Math.max(0, LIVES - l)) : (l > 0 ? '❤️×' + l : '🖤×0');
  }
  function sliding() { return slideHeld && onGround; }

  function collide() {
    var sh = sliding() ? SLIDE_H : STAND_H;
    var l = dist + SANTA_X - SANTA_W / 2 + 0.12, r = dist + SANTA_X + SANTA_W / 2 - 0.12;
    var b = y + 0.08, t = y + sh - 0.1;
    for (var i = 0; i < obstacles.length; i++) {
      var o = obstacles[i];
      if (o.hit || o.x + 0.1 > r || o.x + o.w - 0.1 < l) continue;
      var ob = o.type === 'branch' ? o.bottom : 0, ot = o.type === 'branch' ? o.top : o.top;
      if (t > ob && b < ot) {
        o.hit = true;
        if (invuln > 0) continue;
        hits++; lives--; invuln = INVULN; hitLog.push(o.type + (sliding() ? '/slide' : '') + (onGround ? '' : '/air')); ctx.vibrate(120); puff(dist + SANTA_X, y + 0.8, 8);
        if (lives <= 0) { over = true; overAt = ctx.elapsed(); }
      }
    }
    for (var k = 0; k < giftsArr.length; k++) {
      var gf = giftsArr[k];
      if (gf.got) continue;
      if (gf.x + 0.35 > l - 0.15 && gf.x - 0.35 < r + 0.15 && gf.h + 0.35 > b && gf.h - 0.35 < t + 0.1) {
        gf.got = true; gifts++; ctx.vibrate(20); puff(gf.x, gf.h, 5);
      }
    }
  }

  /* ---------- 그리기 ---------- */
  function draw() {
    if (!g || !bg) return;
    g.setTransform(1, 0, 0, 1, 0, 0);
    g.drawImage(bg, 0, 0);
    g.setTransform(dpr, 0, 0, dpr, 0, 0);
    var m = scale;
    if (!ctx.lowFx) {
      // 먼 언덕과 나무 (시차 스크롤)
      g.fillStyle = 'rgba(210,228,250,.55)';
      var off = (dist * 0.25 * m) % (W * 0.6);
      g.beginPath(); g.moveTo(0, groundY);
      for (var hx = -off; hx < W + W * 0.6; hx += W * 0.6) { g.quadraticCurveTo(hx + W * 0.3, groundY - m * 1.8, hx + W * 0.6, groundY); }
      g.lineTo(W, groundY); g.closePath(); g.fill();
      g.fillStyle = 'rgba(25,80,60,.55)';
      var toff = (dist * 0.5 * m) % (m * 3.2);
      for (var tx = -toff; tx < W + m * 3; tx += m * 3.2) {
        g.beginPath(); g.moveTo(tx, groundY - m * 2.2); g.lineTo(tx + m * 0.6, groundY); g.lineTo(tx - m * 0.6, groundY); g.closePath(); g.fill();
      }
      // 눈송이
      g.fillStyle = 'rgba(255,255,255,.8)';
      flakes.forEach(function (f) { g.fillRect(f.x * W, f.y * H, f.s, f.s); });
    }
    // 바닥선
    g.fillStyle = '#ffffff'; g.fillRect(0, groundY - 2, W, 4);
    // 장애물
    obstacles.forEach(function (o) {
      var x0 = sx(o.x), w = o.w * m;
      if (o.type === 'drift') {
        g.fillStyle = '#ffffff';
        g.beginPath(); g.moveTo(x0 - m * 0.1, groundY);
        g.quadraticCurveTo(x0 + w * 0.1, sy(o.top * 1.15), x0 + w * 0.5, sy(o.top));
        g.quadraticCurveTo(x0 + w * 0.9, sy(o.top * 1.15), x0 + w + m * 0.1, groundY); g.closePath(); g.fill();
        g.strokeStyle = '#8fb3db'; g.lineWidth = 2; g.stroke();
        g.fillStyle = 'rgba(120,160,210,.35)';
        g.beginPath(); g.ellipse(x0 + w * 0.6, groundY - m * 0.15, w * 0.3, m * 0.1, 0, 0, 7); g.fill();
        var ahd = o.x - (dist + SANTA_X);
        if (WARN && !over && ahd > 0 && ahd < speed * 1.4) {
          // 점프 알림 화살표
          var ax = x0 + w / 2, ay = sy(o.top) - m * 0.9 - 4 * Math.sin(runT * 12);
          g.fillStyle = '#ffd23f';
          g.beginPath(); g.moveTo(ax, ay - m * 0.45); g.lineTo(ax + m * 0.32, ay); g.lineTo(ax + m * 0.12, ay); g.lineTo(ax + m * 0.12, ay + m * 0.3);
          g.lineTo(ax - m * 0.12, ay + m * 0.3); g.lineTo(ax - m * 0.12, ay); g.lineTo(ax - m * 0.32, ay); g.closePath(); g.fill();
        }
      } else {
        // 위에서 내려온 낮은 나뭇가지
        var yb = sy(o.bottom);
        g.fillStyle = '#5d4037';
        g.fillRect(x0 + w - m * 0.25, 0, m * 0.3, yb);
        g.fillRect(x0 - m * 0.1, yb - m * 0.32, w + m * 0.2, m * 0.32);
        g.fillStyle = '#2e7d32';
        for (var q = 0; q < 4; q++) { g.beginPath(); g.arc(x0 + w * (q / 3), yb - m * 0.12, m * 0.24, 0, 7); g.fill(); }
        g.fillStyle = '#ffffff'; g.fillRect(x0 - m * 0.1, yb - m * 0.42, w + m * 0.2, m * 0.12);
        g.fillStyle = '#d6ecff';
        for (var ic = 0; ic < 4; ic++) { var ix = x0 + w * (0.12 + ic * 0.25); g.beginPath(); g.moveTo(ix - 3, yb); g.lineTo(ix + 3, yb); g.lineTo(ix, yb + m * 0.18); g.closePath(); g.fill(); }
      }
    });
    // 선물
    var tnow = runT;
    giftsArr.forEach(function (gf) {
      var x = sx(gf.x), yy = sy(gf.h + 0.08 * Math.sin(tnow * 5 + gf.ph)), s = m * 0.55;
      g.fillStyle = '#e53935'; g.fillRect(x - s / 2, yy - s / 2, s, s);
      g.fillStyle = '#ffd54f'; g.fillRect(x - s * 0.1, yy - s / 2, s * 0.2, s); g.fillRect(x - s / 2, yy - s * 0.1, s, s * 0.2);
      g.beginPath(); g.arc(x - s * 0.15, yy - s * 0.6, s * 0.14, 0, 7); g.arc(x + s * 0.15, yy - s * 0.6, s * 0.14, 0, 7); g.fill();
    });
    // 산타
    if (!(invuln > 0 && Math.floor(invuln * 10) % 2 === 0)) drawSanta(sx(dist + SANTA_X), sy(y), m);
    // 입자
    g.fillStyle = '#ffffff';
    parts.forEach(function (p) { g.globalAlpha = Math.max(0, p.life * 2); g.beginPath(); g.arc(sx(p.x), sy(p.h), m * 0.08, 0, 7); g.fill(); });
    g.globalAlpha = 1;
    if (tutorial > 0) {
      g.globalAlpha = Math.min(1, tutorial);
      g.fillStyle = 'rgba(0,0,0,.45)';
      var bw = Math.min(W - 24, 300);
      g.fillRect((W - bw) / 2, groundY * 0.18, bw, 64);
      g.fillStyle = '#fff'; g.textAlign = 'center'; g.textBaseline = 'middle';
      g.font = 'bold 17px sans-serif';
      g.fillText('화면을 톡! → 점프', W / 2, groundY * 0.18 + 20);
      g.fillText('슬라이딩 버튼 꾹! → 몸 낮추기', W / 2, groundY * 0.18 + 44);
      g.globalAlpha = 1;
    }
    if (over) {
      g.fillStyle = 'rgba(0,0,0,.4)'; g.fillRect(0, groundY * 0.35, W, 56);
      g.fillStyle = '#fff'; g.textAlign = 'center'; g.textBaseline = 'middle'; g.font = 'bold 24px sans-serif';
      g.fillText(lives <= 0 ? '쿵! 다음엔 더 멀리!' : '도착! 잘 달렸어요! 🎉', W / 2, groundY * 0.35 + 28);
    }
  }

  function drawSanta(cx, footY, m) {
    var sl = sliding();
    g.save();
    g.translate(cx, footY);
    if (sl) {
      // 몸을 낮춘 슬라이딩 자세
      g.fillStyle = '#c62828'; roundRect(-m * 0.55, -m * 0.6, m * 1.1, m * 0.5, m * 0.2); g.fill();
      g.fillStyle = '#212121'; g.fillRect(-m * 0.55, -m * 0.2, m * 0.95, m * 0.16);
      g.fillStyle = '#ffe0c2'; g.beginPath(); g.arc(m * 0.48, -m * 0.5, m * 0.2, 0, 7); g.fill();
      g.fillStyle = '#ffffff'; g.beginPath(); g.arc(m * 0.5, -m * 0.36, m * 0.18, 0, Math.PI); g.fill();
      g.fillStyle = '#c62828'; g.beginPath(); g.moveTo(m * 0.3, -m * 0.6); g.lineTo(m * 0.66, -m * 0.62); g.lineTo(m * 0.1, -m * 0.75); g.closePath(); g.fill();
      g.fillStyle = '#fff'; g.beginPath(); g.arc(m * 0.1, -m * 0.75, m * 0.08, 0, 7); g.fill();
      g.restore(); return;
    }
    var run = onGround ? Math.sin(legPhase) : 0.6;
    // 다리
    g.strokeStyle = '#212121'; g.lineWidth = m * 0.16; g.lineCap = 'round';
    g.beginPath(); g.moveTo(-m * 0.1, -m * 0.5); g.lineTo(-m * 0.1 + run * m * 0.25, -m * 0.06);
    g.moveTo(m * 0.12, -m * 0.5); g.lineTo(m * 0.12 - run * m * 0.25, -m * 0.06); g.stroke();
    // 몸
    g.fillStyle = '#c62828'; roundRect(-m * 0.38, -m * 1.15, m * 0.76, m * 0.72, m * 0.25); g.fill();
    g.fillStyle = '#212121'; g.fillRect(-m * 0.38, -m * 0.72, m * 0.76, m * 0.12);
    g.fillStyle = '#ffd54f'; g.fillRect(-m * 0.07, -m * 0.73, m * 0.14, m * 0.14);
    // 팔
    g.strokeStyle = '#c62828'; g.lineWidth = m * 0.14;
    g.beginPath(); g.moveTo(m * 0.05, -m * 1.0); g.lineTo(m * 0.05 - run * m * 0.3, -m * 0.72); g.stroke();
    // 얼굴·수염
    g.fillStyle = '#ffe0c2'; g.beginPath(); g.arc(m * 0.05, -m * 1.3, m * 0.22, 0, 7); g.fill();
    g.fillStyle = '#ffffff'; g.beginPath(); g.arc(m * 0.08, -m * 1.18, m * 0.2, 0, Math.PI); g.fill();
    g.fillStyle = '#212121'; g.beginPath(); g.arc(m * 0.14, -m * 1.35, m * 0.035, 0, 7); g.fill();
    // 모자
    g.fillStyle = '#c62828'; g.beginPath(); g.moveTo(-m * 0.2, -m * 1.45); g.lineTo(m * 0.27, -m * 1.45); g.lineTo(-m * 0.3, -m * 1.78); g.closePath(); g.fill();
    g.fillStyle = '#ffffff'; g.fillRect(-m * 0.22, -m * 1.5, m * 0.5, m * 0.1);
    g.beginPath(); g.arc(-m * 0.3, -m * 1.78, m * 0.08, 0, 7); g.fill();
    g.restore();
  }
  function roundRect(x, y0, w, h, r) {
    g.beginPath(); g.moveTo(x + r, y0); g.arcTo(x + w, y0, x + w, y0 + h, r); g.arcTo(x + w, y0 + h, x, y0 + h, r);
    g.arcTo(x, y0 + h, x, y0, r); g.arcTo(x, y0, x + w, y0, r); g.closePath();
  }

  function tick(dt) {
    if (!ctx.lowFx) flakes.forEach(function (f) { f.y += f.v * dt; f.x -= f.v * 0.5 * dt; if (f.y > 1) f.y = 0; if (f.x < 0) f.x = 1; });
    update(dt);
  }

  return {
    load: function () {
      wrap = document.createElement('div'); wrap.className = 'g-santa-run' + (BIG ? ' sr-big' : '');
      canvas = document.createElement('canvas'); canvas.className = 'sr-canvas';
      g = canvas.getContext('2d');
      slideBtn = document.createElement('button'); slideBtn.type = 'button'; slideBtn.className = 'sr-slide';
      slideBtn.textContent = '⬇ 슬라이딩';
      wrap.appendChild(canvas); wrap.appendChild(slideBtn);
      ctx.root.appendChild(wrap);
      on(wrap, 'pointerdown', onWrapDown);
      on(slideBtn, 'pointerdown', onSlideDown);
      on(slideBtn, 'pointerup', onSlideUp);
      on(slideBtn, 'pointercancel', onSlideUp);
      on(slideBtn, 'lostpointercapture', onSlideUp);
      on(wrap, 'contextmenu', function (e) { e.preventDefault(); });
      if (window.ResizeObserver) { ro = new ResizeObserver(function () { layout(); }); ro.observe(wrap); }
      else on(window, 'resize', layout);
      layout();
      ctx.hud({ score: 0, time: T, text: livesText() });
      if (/(\?|&)debug=1(&|$)/.test(location.search)) {
        window.__santaDebug = function () {
          return { hitLog: hitLog.slice(), lives0: LIVES, big: BIG, float: FLOAT, grav: GRAV, jumpV: JUMP_V, warn: WARN, v0: V0, vmax: VMAX, hits: hits, warnBranch: warnBranch, over: over, dist: dist, santaX: SANTA_X, y: y, onGround: onGround, slideHeld: slideHeld, sliding: sliding(), speed: speed, lives: lives,
            obstacles: obstacles.map(function (o) { return { type: o.type, x: o.x - dist, w: o.w }; }) };
        };
      }
    },
    start: function () { stopLoop = ctx.loop(tick); },
    pause: function () { slideId = null; slideHeld = false; if (slideBtn) slideBtn.classList.remove('on'); },
    resume: function () { },
    end: function () { ended = true; if (stopLoop) { stopLoop(); stopLoop = null; } },
    submit: function () {
      return { score: score(), distance: Math.floor(dist), gifts: gifts, hits: hits };
    },
    destroy: function () {
      if (stopLoop) { stopLoop(); stopLoop = null; }
      listeners.forEach(function (l) { l[0].removeEventListener(l[1], l[2], l[3]); });
      listeners = [];
      if (ro) { ro.disconnect(); ro = null; }
      if (wrap) wrap.remove();
      wrap = canvas = g = slideBtn = bg = null;
      obstacles = []; giftsArr = []; parts = []; flakes = [];
      if (window.__santaDebug) { try { delete window.__santaDebug; } catch (e) { window.__santaDebug = undefined; } }
    }
  };
});
