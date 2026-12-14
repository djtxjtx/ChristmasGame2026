/* 크리스마스 다른 그림 찾기
 * - 두 그림은 시드 기반으로 매번 새로 그린다 (Canvas 2D).
 * - 다른 곳 좌표는 그림 기준 0..1 정규화 좌표로 저장 → 크기·DPR·회전이 바뀌어도 판정이 정확하다.
 * - 점수 = 700×(찾은 수/전체) + (모두 찾으면) 300×(남은 시간/제한 시간) − 틀린 터치×감점 − 힌트×감점 (0~1000)
 * - objects: 그림 속 꾸미기 물건 수(적을수록 쉬움), obj_scale: 물건 크기 배율(저학년 1.3배)
 * - 힌트 버튼은 hint_delay 초(기본 20초)가 지나야 나타나고, 누르면 못 찾은 곳 하나가 1초 동안 반짝인다.
 *   hint_on=0 이면 힌트 버튼 없음(보조 모드에서는 서버가 1로 켠다).
 * - ctx.bigTouch(lv1·보조 모드): 터치 판정 반지름 32px(지름 64px) 이상, 힌트 버튼 64px 이상. 그 밖에는 48px 이상.
 */
XmasGame.define(function (ctx) {
  'use strict';
  var S = ctx.settings || {};
  var T = Math.max(5, +S.time_limit || 90);
  var N = Math.max(1, Math.min(8, +S.diff_count || 5));
  var PENALTY = +S.wrong_penalty || 0;
  var HINT_ON = S.hint_on == null ? 1 : (+S.hint_on ? 1 : 0);
  var HINT_MAX = HINT_ON ? Math.max(0, +S.hint_count || 0) : 0;
  var HINT_COST = +S.hint_cost || 0;
  var HINT_DELAY = S.hint_delay != null ? Math.max(0, +S.hint_delay) : 20;
  var HINT_GLOW = 1.0;         // 힌트 반짝임 시간(초)
  var OBJ_MAX = Math.max(4, Math.round(+S.objects || 99));
  var OBJ_SCALE = Math.max(0.8, Math.min(1.6, +S.obj_scale || 1));
  var BIG = !!ctx.bigTouch;    // lv1·보조 모드 (하네스 등에서 없으면 false)
  var HIT_MIN = BIG ? 32 : 26; // 터치 판정 최소 반지름(px) — 큰 터치는 지름 64px, 그 밖에는 52px
  var ASPECT = 4 / 3;          // 그림 가로:세로
  var BAR_H = BIG ? 84 : 60;
  var WRONG_LOCK = 0.7;        // 틀린 터치 후 이 시간 동안 터치 무시 (연타 방지)

  var wrap, canvas, g, bar, foundEl, msgEl, hintBtn, ro = null;
  var dpr = 1, cw = 0, ch = 0;
  var pics = [null, null];     // {x,y,w,h, img}
  var objs = [], diffs = [], diffCopy = 1;
  var found = 0, wrong = 0, hintsUsed = 0, finishLeft = 0, allFound = false;
  var ended = false, stopLoop = null, lastHudSec = -1, lockUntil = 0;
  var marks = [];              // {nx,ny,pic,t0} 틀린 표시
  var hint = null;             // {idx, until}
  var dirty = true, completeAt = -1, msgUntil = 0, hintReady = false;
  var listeners = [];

  /* ---------- 난수 ---------- */
  function mulberry32(a) {
    return function () {
      a |= 0; a = a + 0x6D2B79F5 | 0;
      var t = Math.imul(a ^ a >>> 15, 1 | a);
      t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t;
      return ((t ^ t >>> 14) >>> 0) / 4294967296;
    };
  }
  var seed = (Date.now() ^ Math.floor(Math.random() * 1e9)) >>> 0;
  var rng = mulberry32(seed);
  function rr(a, b) { return a + rng() * (b - a); }
  function pick(arr) { return arr[Math.floor(rng() * arr.length)]; }
  function pickOther(arr, v) { var o = arr.filter(function (x) { return x !== v; }); return pick(o); }

  var ORN = ['#e53935', '#ffd54f', '#42a5f5', '#ab47bc', '#eceff1', '#ff8a65'];
  var GIFT = ['#e53935', '#1e88e5', '#43a047', '#8e24aa', '#fb8c00', '#f06292'];
  var HOUSE = ['#b5651d', '#c0392b', '#6d8fb3', '#8d6e63'];
  var HAT = ['#212121', '#c62828', '#1565c0', '#2e7d32'];

  /* ---------- 장면 생성 (정규화 좌표: x는 가로, y는 세로 기준 0..1, 크기 s는 가로 기준) ---------- */
  var YS = ASPECT; // 가로 기준 길이를 세로 기준으로 바꾸는 배율 (w/h)
  function add(o) { o.id = objs.length; objs.push(o); return o; }

  function generate() {
    objs = [];
    var houseLeft = rng() < 0.5;
    var hx = houseLeft ? rr(0.05, 0.09) : rr(0.61, 0.65);
    var tx = houseLeft ? rr(0.74, 0.78) : rr(0.22, 0.26);
    var scene = { houseLeft: houseLeft, hx: hx, tx: tx, houseColor: pick(HOUSE), roof: pick(['#5d4037', '#37474f', '#7b1f1f']),
      flakes: [] };
    for (var i = 0; i < 28; i++) scene.flakes.push([rng(), rng(), rr(0.003, 0.008)]);
    objs.scene = scene;

    add({ kind: 'moon', x: houseLeft ? hx + rr(0.05, 0.2) : hx + rr(0.05, 0.25), y: 0.1, r: 0.045, color: '#fff3b0', mode: 'remove', small: false });
    // 하늘의 별
    var tries = 0, stars = 0;
    while (stars < 6 && tries++ < 200) {
      var sx = rr(0.05, 0.95), sy = rr(0.04, 0.22), ok = true;
      for (var j = 0; j < objs.length; j++) {
        if (Math.hypot(objs[j].x - sx, (objs[j].y - sy) / YS) < 0.1) ok = false;
      }
      if (Math.abs(sx - tx) < 0.09) ok = false;
      if (!ok) continue;
      add({ kind: 'star', x: sx, y: sy, r: 0.022, color: '#fff59d', mode: 'remove', small: true }); stars++;
    }
    // 집
    add({ kind: 'window', x: hx + 0.068, y: 0.495, r: 0.045, lit: true, mode: 'lit', small: false });
    add({ kind: 'window', x: hx + 0.232, y: 0.495, r: 0.045, lit: true, mode: 'lit', small: false });
    add({ kind: 'wreath', x: hx + 0.15, y: 0.6, r: 0.032, mode: 'remove', small: false });
    add({ kind: 'chimney', x: hx + (rng() < 0.5 ? 0.07 : 0.23), y: 0.3, r: 0.035, color: '#8d4a3a', alt: '#455a64', mode: 'color', small: false });
    // 나무
    add({ kind: 'treestar', x: tx, y: 0.155, r: 0.04, color: '#ffd600', alt: '#e53935', mode: 'color', small: false });
    var ornSpots = [[0, 0.3], [-0.05, 0.42], [0.06, 0.45], [-0.09, 0.6], [0.03, 0.62], [0.1, 0.68]];
    ornSpots.forEach(function (p) {
      var c = pick(ORN);
      add({ kind: 'orn', x: tx + p[0] + rr(-0.012, 0.012), y: p[1] + rr(-0.015, 0.015), r: 0.022, color: c, alt: pickOther(ORN, c), mode: 'color', small: true });
    });
    // 선물
    [-0.1, 0.1].forEach(function (off, k) {
      var c = pick(GIFT);
      add({ kind: 'gift', x: tx + off + rr(-0.01, 0.01), y: 0.855 + k * 0.025, r: 0.045, s: rr(0.07, 0.085), color: c, alt: pickOther(GIFT, c),
        ribbon: pick(['#ffd54f', '#ffffff', '#c62828']), mode: 'color', small: false });
    });
    // 눈사람 (집과 나무 사이)
    var smx = 0.5 + rr(-0.03, 0.03), base = 0.9;
    var rb = 0.065, rm = 0.047, rh = 0.034;
    var yb = base - rb * YS, ym = yb - (rb + rm * 0.8) * YS, yh = ym - (rm + rh * 0.8) * YS;
    var hatC = pick(HAT);
    scene.snowman = { x: smx, yb: yb, ym: ym, yh: yh, rb: rb, rm: rm, rh: rh };
    add({ kind: 'hat', x: smx, y: yh - rh * 1.4 * YS, r: 0.04, color: hatC, alt: pickOther(HAT, hatC), mode: 'color', small: false });
    add({ kind: 'nose', x: smx + 0.012, y: yh + 0.004, r: 0.02, mode: 'remove', small: true });
    var scC = pick(['#e53935', '#1e88e5', '#43a047']);
    add({ kind: 'scarf', x: smx, y: ym - rm * 0.75 * YS, r: 0.04, color: scC, alt: pickOther(['#e53935', '#1e88e5', '#43a047', '#fdd835'], scC), mode: 'color', small: false });
    add({ kind: 'btn', x: smx, y: ym + rm * 0.25 * YS, r: 0.015, mode: 'remove', small: true });
    add({ kind: 'btn', x: smx, y: yb - rb * 0.2 * YS, r: 0.015, mode: 'remove', small: true });
    // 지팡이 사탕 (눈사람과 집 사이)
    var cx = houseLeft ? rr(0.39, 0.41) : rr(0.59, 0.61);
    add({ kind: 'cane', x: cx, y: 0.83, r: 0.04, mode: 'remove', small: false });

    // 물건 수 줄이기(저학년): 큰 물건을 먼저 남기고 나머지는 그리지 않는다
    if (objs.length > OBJ_MAX) {
      var big = objs.filter(function (o) { return !o.small; }), sm = objs.filter(function (o) { return o.small; });
      var shuf = function (arr) { for (var a = arr.length - 1; a > 0; a--) { var b = Math.floor(rng() * (a + 1)); var t = arr[a]; arr[a] = arr[b]; arr[b] = t; } return arr; };
      var order = +S.small_diffs ? shuf(objs.slice()) : shuf(big).concat(shuf(sm));
      var keep = order.slice(0, OBJ_MAX);
      var kept = objs.filter(function (o) { return keep.indexOf(o) >= 0; });
      kept.scene = scene;
      objs = kept;
      objs.forEach(function (o, k) { o.id = k; });
    }
    // 다른 곳 고르기: 서로 충분히 떨어진 것들
    var cands = objs.filter(function (o) { return +S.small_diffs ? true : !o.small; });
    var minD = 0.14, chosen = [];
    for (var attempt = 0; attempt < 60 && chosen.length < N; attempt++) {
      var pool = cands.slice();
      for (var a = pool.length - 1; a > 0; a--) { var b = Math.floor(rng() * (a + 1)); var t = pool[a]; pool[a] = pool[b]; pool[b] = t; }
      chosen = [];
      pool.forEach(function (o) {
        if (chosen.length >= N) return;
        for (var q = 0; q < chosen.length; q++) {
          if (Math.hypot(chosen[q].x - o.x, (chosen[q].y - o.y) / YS) < minD) return;
        }
        chosen.push(o);
      });
      if (chosen.length < N && attempt % 10 === 9) { minD -= 0.015; if (minD < 0.08) cands = objs; }
    }
    N = chosen.length;
    diffs = chosen.map(function (o) {
      o.isDiff = true;
      return { x: o.x, y: o.y, r: Math.max(o.r * OBJ_SCALE, 0.055), kind: o.kind, found: false, t0: 0 };
    });
    diffCopy = rng() < 0.5 ? 0 : 1;
  }

  /* ---------- 그리기 ---------- */
  function starPath(c, x, y, r, n) {
    c.beginPath();
    for (var i = 0; i < n * 2; i++) {
      var a = -Math.PI / 2 + i * Math.PI / n, rad = i % 2 ? r * 0.45 : r;
      c.lineTo(x + Math.cos(a) * rad, y + Math.sin(a) * rad);
    }
    c.closePath();
  }

  function drawScene(c, W, H, withDiff) {
    var sc = objs.scene;
    function X(v) { return v * W; } function Y(v) { return v * H; } function L(v) { return v * W; }
    // 하늘
    var sky = c.createLinearGradient(0, 0, 0, H * 0.65);
    sky.addColorStop(0, '#0b1d3f'); sky.addColorStop(1, '#2d4f86');
    c.fillStyle = sky; c.fillRect(0, 0, W, H);
    // 언덕/눈 바닥
    c.fillStyle = '#e8f1fb';
    c.beginPath(); c.moveTo(0, Y(0.7)); c.quadraticCurveTo(X(0.3), Y(0.62), X(0.55), Y(0.69)); c.quadraticCurveTo(X(0.8), Y(0.75), W, Y(0.68));
    c.lineTo(W, H); c.lineTo(0, H); c.closePath(); c.fill();
    c.fillStyle = '#cddff2';
    c.beginPath(); c.ellipse(X(0.5), Y(0.97), X(0.6), Y(0.06), 0, 0, Math.PI * 2); c.fill();
    // 눈송이 (두 그림 같음)
    c.fillStyle = 'rgba(255,255,255,.75)';
    sc.flakes.forEach(function (f) { c.beginPath(); c.arc(X(f[0]), Y(f[1] * 0.6), L(f[2]), 0, Math.PI * 2); c.fill(); });

    var hx = sc.hx;
    // 집 몸체·지붕
    c.fillStyle = sc.houseColor; c.fillRect(X(hx), Y(0.4), L(0.3), Y(0.33));
    objs.forEach(function (o) { if (o.kind === 'chimney') drawObj(o); });
    c.fillStyle = sc.roof;
    c.beginPath(); c.moveTo(X(hx - 0.03), Y(0.41)); c.lineTo(X(hx + 0.15), Y(0.24)); c.lineTo(X(hx + 0.33), Y(0.41)); c.closePath(); c.fill();
    c.fillStyle = '#ffffff';
    c.beginPath(); c.moveTo(X(hx - 0.03), Y(0.41)); c.lineTo(X(hx + 0.15), Y(0.24)); c.lineTo(X(hx + 0.33), Y(0.41));
    c.lineTo(X(hx + 0.31), Y(0.425)); c.lineTo(X(hx + 0.15), Y(0.27)); c.lineTo(X(hx - 0.01), Y(0.425)); c.closePath(); c.fill();
    // 문
    c.fillStyle = '#4e342e'; c.fillRect(X(hx + 0.115), Y(0.56), L(0.07), Y(0.17));
    c.fillStyle = '#ffd54f'; c.beginPath(); c.arc(X(hx + 0.172), Y(0.66), L(0.006), 0, 7); c.fill();
    // 나무
    var tx = sc.tx;
    c.fillStyle = '#5d4037'; c.fillRect(X(tx - 0.02), Y(0.72), L(0.04), Y(0.08));
    var layers = [[0.18, 0.4, 0.09], [0.3, 0.55, 0.125], [0.42, 0.73, 0.16]];
    layers.forEach(function (ly, i) {
      c.fillStyle = i % 2 ? '#1b7a3a' : '#228b45';
      c.beginPath(); c.moveTo(X(tx), Y(ly[0])); c.lineTo(X(tx + ly[2]), Y(ly[1])); c.lineTo(X(tx - ly[2]), Y(ly[1])); c.closePath(); c.fill();
    });
    // 눈사람 몸통
    var sm = sc.snowman;
    c.fillStyle = '#fafafa'; c.strokeStyle = '#b0bec5'; c.lineWidth = Math.max(1, L(0.003));
    [[sm.yb, sm.rb], [sm.ym, sm.rm], [sm.yh, sm.rh]].forEach(function (p) { c.beginPath(); c.arc(X(sm.x), Y(p[0]), L(p[1]), 0, 7); c.fill(); c.stroke(); });
    c.fillStyle = '#212121';
    c.beginPath(); c.arc(X(sm.x - 0.011), Y(sm.yh - 0.012), L(0.005), 0, 7); c.arc(X(sm.x + 0.011), Y(sm.yh - 0.012), L(0.005), 0, 7); c.fill();
    c.strokeStyle = '#5d4037'; c.lineWidth = Math.max(1.5, L(0.006));
    c.beginPath(); c.moveTo(X(sm.x - sm.rm * 0.9), Y(sm.ym)); c.lineTo(X(sm.x - sm.rm * 1.9), Y(sm.ym - 0.06));
    c.moveTo(X(sm.x + sm.rm * 0.9), Y(sm.ym)); c.lineTo(X(sm.x + sm.rm * 1.9), Y(sm.ym - 0.07)); c.stroke();

    function drawObj(o) {
      var d = withDiff && o.isDiff;
      if (d && o.mode === 'remove') return;
      var col = d && o.mode === 'color' ? o.alt : o.color;
      var x = X(o.x), y = Y(o.y);
      c.save();
      if (OBJ_SCALE !== 1) { c.translate(x, y); c.scale(OBJ_SCALE, OBJ_SCALE); c.translate(-x, -y); }
      drawObjInner(o, d, col, x, y);
      c.restore();
    }
    function drawObjInner(o, d, col, x, y) {
      switch (o.kind) {
        case 'moon':
          c.fillStyle = col; c.beginPath(); c.arc(x, y, L(0.04), 0, 7); c.fill();
          c.fillStyle = '#16305c'; c.beginPath(); c.arc(x + L(0.018), y - L(0.01), L(0.034), 0, 7); c.fill(); break;
        case 'star': c.fillStyle = col; starPath(c, x, y, L(0.016), 5); c.fill(); break;
        case 'window':
          var lit = d ? !o.lit : o.lit;
          c.fillStyle = '#ffffff'; c.fillRect(x - L(0.04), y - Y(0.05), L(0.08), Y(0.1));
          c.fillStyle = lit ? '#ffd54f' : '#263238'; c.fillRect(x - L(0.033), y - Y(0.042), L(0.066), Y(0.084));
          c.fillStyle = '#ffffff'; c.fillRect(x - L(0.003), y - Y(0.042), L(0.006), Y(0.084)); c.fillRect(x - L(0.033), y - L(0.003), L(0.066), L(0.006));
          break;
        case 'wreath':
          c.strokeStyle = '#2e7d32'; c.lineWidth = L(0.01); c.beginPath(); c.arc(x, y, L(0.02), 0, 7); c.stroke();
          c.fillStyle = '#e53935'; c.beginPath(); c.arc(x, y + L(0.02), L(0.008), 0, 7); c.fill(); break;
        case 'chimney':
          c.fillStyle = col; c.fillRect(x - L(0.025), y - Y(0.06), L(0.05), Y(0.12));
          c.fillStyle = '#ffffff'; c.fillRect(x - L(0.03), y - Y(0.07), L(0.06), Y(0.025)); break;
        case 'treestar': c.fillStyle = col; starPath(c, x, y, L(0.035), 5); c.fill(); break;
        case 'orn':
          c.fillStyle = col; c.beginPath(); c.arc(x, y, L(0.016), 0, 7); c.fill();
          c.fillStyle = 'rgba(255,255,255,.6)'; c.beginPath(); c.arc(x - L(0.005), y - L(0.005), L(0.005), 0, 7); c.fill(); break;
        case 'gift':
          var s = L(o.s);
          c.fillStyle = col; c.fillRect(x - s / 2, y - s / 2, s, s);
          c.fillStyle = o.ribbon; c.fillRect(x - s * 0.08, y - s / 2, s * 0.16, s); c.fillRect(x - s / 2, y - s * 0.08, s, s * 0.16);
          c.beginPath(); c.ellipse(x - s * 0.15, y - s * 0.58, s * 0.15, s * 0.09, 0, 0, 7); c.ellipse(x + s * 0.15, y - s * 0.58, s * 0.15, s * 0.09, 0, 0, 7); c.fill();
          break;
        case 'hat':
          c.fillStyle = col; c.fillRect(x - L(0.03), y + L(0.012), L(0.06), L(0.01)); c.fillRect(x - L(0.02), y - L(0.022), L(0.04), L(0.036));
          break;
        case 'nose':
          c.fillStyle = '#ff7043'; c.beginPath(); c.moveTo(x - L(0.008), y - L(0.006)); c.lineTo(x + L(0.025), y); c.lineTo(x - L(0.008), y + L(0.006)); c.closePath(); c.fill();
          break;
        case 'scarf':
          c.fillStyle = col; c.fillRect(x - L(0.04), y - L(0.009), L(0.08), L(0.018)); c.fillRect(x + L(0.012), y, L(0.016), L(0.045)); break;
        case 'btn': c.fillStyle = '#263238'; c.beginPath(); c.arc(x, y, L(0.008), 0, 7); c.fill(); break;
        case 'cane':
          c.lineCap = 'round'; c.lineWidth = L(0.014);
          c.strokeStyle = '#ffffff'; c.beginPath(); c.moveTo(x + L(0.012), y + Y(0.07)); c.lineTo(x + L(0.012), y - Y(0.02)); c.arc(x, y - Y(0.02), L(0.012), 0, Math.PI, true); c.stroke();
          c.strokeStyle = '#e53935'; c.lineWidth = L(0.007); c.setLineDash([L(0.01), L(0.01)]);
          c.beginPath(); c.moveTo(x + L(0.012), y + Y(0.07)); c.lineTo(x + L(0.012), y - Y(0.02)); c.arc(x, y - Y(0.02), L(0.012), 0, Math.PI, true); c.stroke();
          c.setLineDash([]); c.lineCap = 'butt'; break;
      }
    }
    objs.forEach(function (o) { if (o.kind !== 'chimney') drawObj(o); });
  }

  /* ---------- 배치 ---------- */
  function layout() {
    if (!wrap) return;
    var W = wrap.clientWidth, H = wrap.clientHeight - BAR_H;
    if (W < 10 || H < 10) return;
    dpr = Math.min(window.devicePixelRatio || 1, 2);
    cw = W; ch = H;
    canvas.width = Math.round(W * dpr); canvas.height = Math.round(H * dpr);
    canvas.style.width = W + 'px'; canvas.style.height = H + 'px';
    var pad = 8, gap = 8;
    var stackW = Math.min(W - 2 * pad, ((H - 2 * pad - gap) / 2) * ASPECT);
    var sideW = Math.min((W - 2 * pad - gap) / 2, (H - 2 * pad) * ASPECT);
    var side = sideW > stackW * 1.05, pw, ph;
    if (side) {
      pw = Math.floor(sideW); ph = Math.floor(pw / ASPECT);
      var x0 = Math.round((W - (pw * 2 + gap)) / 2), y0 = Math.round((H - ph) / 2);
      pics[0] = { x: x0, y: y0, w: pw, h: ph }; pics[1] = { x: x0 + pw + gap, y: y0, w: pw, h: ph };
    } else {
      pw = Math.floor(stackW); ph = Math.floor(pw / ASPECT);
      var x1 = Math.round((W - pw) / 2), y1 = Math.round((H - (ph * 2 + gap)) / 2);
      pics[0] = { x: x1, y: y1, w: pw, h: ph }; pics[1] = { x: x1, y: y1 + ph + gap, w: pw, h: ph };
    }
    for (var i = 0; i < 2; i++) {
      var off = pics[i].img || document.createElement('canvas');
      off.width = Math.round(pw * dpr); off.height = Math.round(ph * dpr);
      var oc = off.getContext('2d');
      oc.setTransform(dpr, 0, 0, dpr, 0, 0);
      drawScene(oc, pw, ph, i === diffCopy);
      pics[i].img = off;
    }
    dirty = true;
    render(ctx.elapsed());
  }

  function hitR(d, p) { return Math.max(HIT_MIN, d.r * p.w); }

  function render(now) {
    if (!g || !pics[0]) return;
    g.setTransform(dpr, 0, 0, dpr, 0, 0);
    g.fillStyle = '#0d2244'; g.fillRect(0, 0, cw, ch);
    for (var i = 0; i < 2; i++) {
      var p = pics[i];
      g.drawImage(p.img, p.x, p.y, p.w, p.h);
      g.strokeStyle = '#ffffff'; g.lineWidth = 2; g.strokeRect(p.x - 1, p.y - 1, p.w + 2, p.h + 2);
      g.save(); g.beginPath(); g.rect(p.x, p.y, p.w, p.h); g.clip();
      diffs.forEach(function (d) {
        if (!d.found) return;
        var k = Math.min(1, (now - d.t0) / 0.35), r = Math.max(20, d.r * p.w) * (0.6 + 0.4 * k);
        g.strokeStyle = '#00e676'; g.lineWidth = 3.5;
        g.beginPath(); g.arc(p.x + d.x * p.w, p.y + d.y * p.h, r, 0, 7); g.stroke();
      });
      if (hint && now < hint.until) {
        var hd = diffs[hint.idx], ph = 0.5 + 0.5 * Math.sin(now * 12);
        var hx0 = p.x + hd.x * p.w, hy0 = p.y + hd.y * p.h, hr = hitR(hd, p) * (1 + 0.15 * ph);
        g.fillStyle = 'rgba(255,230,0,' + (0.22 + 0.2 * ph) + ')';
        g.beginPath(); g.arc(hx0, hy0, hr, 0, 7); g.fill();
        g.strokeStyle = 'rgba(255,214,0,' + (0.6 + 0.4 * ph) + ')'; g.lineWidth = 5;
        g.beginPath(); g.arc(hx0, hy0, hr, 0, 7); g.stroke();
      }
      g.restore();
    }
    marks.forEach(function (m) {
      var p = pics[m.pic], a = 1 - (now - m.t0) / 0.6;
      if (a <= 0) return;
      var x = p.x + m.nx * p.w, y = p.y + m.ny * p.h, s = 12;
      g.strokeStyle = 'rgba(255,60,60,' + a + ')'; g.lineWidth = 4;
      g.beginPath(); g.moveTo(x - s, y - s); g.lineTo(x + s, y + s); g.moveTo(x + s, y - s); g.lineTo(x - s, y + s); g.stroke();
    });
    dirty = false;
  }

  /* ---------- 입력 ---------- */
  function on(el, ev, fn, opt) { el.addEventListener(ev, fn, opt); listeners.push([el, ev, fn, opt]); }

  function onDown(e) {
    e.preventDefault();
    if (ended || allFound || ctx.isPaused()) return;
    var now = ctx.elapsed();
    if (now < lockUntil) return;
    var rect = canvas.getBoundingClientRect();
    var x = e.clientX - rect.left, y = e.clientY - rect.top;
    var pi = -1;
    for (var i = 0; i < 2; i++) {
      var p = pics[i];
      if (x >= p.x && x <= p.x + p.w && y >= p.y && y <= p.y + p.h) pi = i;
    }
    if (pi < 0) return;
    var pp = pics[pi], nx = (x - pp.x) / pp.w, ny = (y - pp.y) / pp.h;
    var best = -1, bestD = 1e9;
    diffs.forEach(function (d, k) {
      if (d.found) return;
      var dist = Math.hypot((nx - d.x) * pp.w, (ny - d.y) * pp.h);
      if (dist <= hitR(d, pp) && dist < bestD) { best = k; bestD = dist; }
    });
    if (best >= 0) {
      var d = diffs[best];
      d.found = true; d.t0 = now; found++;
      if (hint && hint.idx === best) hint = null;
      ctx.vibrate(25);
      setMsg(found < N ? pick(['찾았어요! ✨', '잘했어요! 🎄', '정답! ⭐']) : '모두 찾았어요! 🎉', now);
      if (found >= N) { allFound = true; finishLeft = Math.max(0, T - now); completeAt = now + 0.9; }
      updateBar();
      ctx.hud({ score: currentScore() });
    } else {
      wrong++; lockUntil = now + WRONG_LOCK;
      marks.push({ nx: nx, ny: ny, pic: pi, t0: now });
      ctx.vibrate([40, 30, 40]);
      setMsg(PENALTY ? '앗, 거기는 같아요! −' + PENALTY : '앗, 거기는 같아요!', now);
      ctx.hud({ score: currentScore() });
    }
    dirty = true;
  }

  function onHint(e) {
    e.preventDefault();
    if (ended || allFound || ctx.isPaused() || hintsUsed >= HINT_MAX) return;
    var now = ctx.elapsed();
    if (now < HINT_DELAY) return;
    if (hint && now < hint.until) return;
    var left = []; diffs.forEach(function (d, k) { if (!d.found) left.push(k); });
    if (!left.length) return;
    hintsUsed++;
    hint = { idx: left[Math.floor(Math.random() * left.length)], until: now + HINT_GLOW };
    setMsg('💡 반짝이는 곳을 잘 봐요!', now);
    updateBar(); ctx.hud({ score: currentScore() }); dirty = true;
  }

  function setMsg(t, now) { msgEl.textContent = t; msgUntil = now + 1.6; }
  function updateBar() {
    foundEl.textContent = '찾음 ' + found + ' / ' + N;
    var hl = HINT_MAX - hintsUsed;
    hintBtn.textContent = '💡 힌트 ' + hl;
    hintBtn.disabled = hl <= 0 || allFound;
    hintBtn.hidden = HINT_MAX <= 0 || !hintReady;
  }

  function currentScore() {
    var s = 700 * found / N + (allFound ? 300 * finishLeft / T : 0) - wrong * PENALTY - hintsUsed * HINT_COST;
    return Math.max(0, Math.min(1000, Math.round(s)));
  }

  function tick() {
    var now = ctx.elapsed();
    var left = T - now;
    var sec = Math.ceil(Math.max(0, allFound ? finishLeft : left));
    if (sec !== lastHudSec) { lastHudSec = sec; ctx.hud({ time: allFound ? finishLeft : left }); }
    if (msgUntil && now > msgUntil) { msgUntil = 0; msgEl.textContent = ''; }
    if (!hintReady && now >= HINT_DELAY && !allFound) {
      hintReady = true; updateBar(); hintBtn.classList.add('sd-new');
      if (HINT_MAX > 0 && hintsUsed < HINT_MAX) setMsg('💡 힌트를 쓸 수 있어요', now);
    }
    var anim = (hint && now < hint.until + 0.05) || marks.length || diffs.some(function (d) { return d.found && now - d.t0 < 0.4; });
    if (marks.length && now - marks[0].t0 > 0.65) { marks = marks.filter(function (m) { return now - m.t0 <= 0.65; }); dirty = true; }
    if (hint && now >= hint.until) { hint = null; dirty = true; }
    if (dirty || anim) render(now);
    if (completeAt >= 0 && now >= completeAt) { completeAt = -1; ctx.complete(); return; }
    if (!allFound && left <= 0) { setMsg('시간이 끝났어요!', now); ctx.complete(); }
  }

  return {
    load: function () {
      generate();
      wrap = document.createElement('div'); wrap.className = 'g-spot-diff' + (BIG ? ' sd-big' : '');
      canvas = document.createElement('canvas'); canvas.className = 'sd-canvas';
      g = canvas.getContext('2d');
      bar = document.createElement('div'); bar.className = 'sd-bar';
      foundEl = document.createElement('div'); foundEl.className = 'sd-found';
      msgEl = document.createElement('div'); msgEl.className = 'sd-msg'; msgEl.setAttribute('aria-live', 'polite');
      hintBtn = document.createElement('button'); hintBtn.type = 'button'; hintBtn.className = 'sd-hint';
      bar.appendChild(foundEl); bar.appendChild(msgEl); bar.appendChild(hintBtn);
      wrap.appendChild(canvas); wrap.appendChild(bar);
      ctx.root.appendChild(wrap);
      on(canvas, 'pointerdown', onDown);
      on(hintBtn, 'pointerdown', onHint);
      on(wrap, 'contextmenu', function (e) { e.preventDefault(); });
      if (window.ResizeObserver) { ro = new ResizeObserver(function () { layout(); }); ro.observe(wrap); }
      else on(window, 'resize', layout);
      updateBar();
      msgEl.textContent = '다른 곳 ' + N + '개를 찾아요!';
      layout();
      ctx.hud({ score: 0, time: T, text: '' });
      if (/(\?|&)debug=1(&|$)/.test(location.search)) {
        window.__spotDiffDebug = {
          seed: seed, diffCopy: diffCopy,
          diffs: function () { return diffs.map(function (d) { return { x: d.x, y: d.y, r: d.r, kind: d.kind, found: d.found }; }); },
          clientPoint: function (i, pic) {
            var r = canvas.getBoundingClientRect(), p = pics[pic || 0], d = diffs[i];
            return { x: r.left + p.x + d.x * p.w, y: r.top + p.y + d.y * p.h };
          },
          pics: function () { return pics.map(function (p) { return { x: p.x, y: p.y, w: p.w, h: p.h }; }); },
          objectCount: function () { return objs.length; },
          objScale: OBJ_SCALE,
          hitRadius: function (i, pic) { return hitR(diffs[i], pics[pic || 0]); },
          hitMin: HIT_MIN, big: BIG, hintMax: HINT_MAX,
          score: function () { return currentScore(); },
          hint: function () { var n = ctx.elapsed(); return { ready: hintReady, glowing: !!(hint && n < hint.until), idx: hint ? hint.idx : -1, used: hintsUsed, cost: HINT_COST, delay: HINT_DELAY }; },
          canvasPixel: function (x, y) { var r = canvas.getBoundingClientRect(), d = g.getImageData(Math.round((x - r.left) * dpr), Math.round((y - r.top) * dpr), 1, 1).data; return [d[0], d[1], d[2]]; }
        };
      }
    },
    start: function () {
      stopLoop = ctx.loop(tick);
    },
    pause: function () { /* 시간은 ctx.elapsed 기준이라 자동으로 멈춘다 */ },
    resume: function () { dirty = true; },
    end: function () {
      ended = true;
      if (stopLoop) { stopLoop(); stopLoop = null; }
    },
    submit: function () {
      return { score: currentScore(), found: found, wrong: Math.min(1000, wrong), hints: hintsUsed };
    },
    destroy: function () {
      if (stopLoop) { stopLoop(); stopLoop = null; }
      listeners.forEach(function (l) { l[0].removeEventListener(l[1], l[2], l[3]); });
      listeners = [];
      if (ro) { ro.disconnect(); ro = null; }
      if (wrap) wrap.remove();
      wrap = canvas = g = bar = null;
      pics = [null, null];
      if (window.__spotDiffDebug) { try { delete window.__spotDiffDebug; } catch (e) { window.__spotDiffDebug = undefined; } }
    }
  };
});
