/* 산타의 비밀 방 (secret_room) - 터치 방탈출
 * puzzle 1 basic      : 3자리 🔔 트리 종 개수 · 🔥 벽난로(손전등) · ⛄ 창밖 눈사람 개수
 * puzzle 2 clock      : 4자리 🕰️ 시계(짧은 바늘) · 🔔 · 🔥 · ⛄
 * puzzle 3 clock_plus : 4자리 🕰️ · 🔔 · 🔥 · 💌 편지(책·액자에서 찢어진 조각 2개를 찾아 합치기) — 가장 긴 단서 사슬
 * 점수(탈출): max(300, min(1200, 600 + 600×남은시간/제한시간 − 힌트×hint_cost − 틀린 시도×30))  → 탈출하면 언제나 300점 이상
 * 점수(시간 초과): 찾은 단서 1개당 40점 (최대 160점)
 * guide=1 이면 다음에 누를 물건(또는 가방 칸·방 탭·닫기 버튼)의 테두리가 반짝인다(lv1·보조 모드).
 * ctx.bigTouch(lv1·보조 모드)면 모든 누르는 곳 64px 이상. */
XmasGame.define(function (ctx) {
  'use strict';
  var S = ctx.settings || {};
  var LV = levelNum();
  var TIME_LIMIT = clampInt(S.time_limit, 60, 1200, 240);
  // puzzle 이 없던 예전 설정(code_len 3/4)도 읽는다
  var PUZZLE = clampInt(S.puzzle, 1, 3, S.code_len !== undefined ? (+S.code_len >= 4 ? 3 : 1) : (LV <= 2 ? 1 : LV <= 4 ? 2 : 3));
  var HINT_COST = clampInt(S.hint_cost, 0, 200, 50);
  var GUIDE = clampInt(S.guide, 0, 1, LV === 1 ? 1 : 0) === 1;
  var KID = !!ctx.bigTouch;            // lv1·보조 모드 (하네스 등에서 없으면 false)
  var WRONG_COST = 30, ESCAPE_DELAY = 1.4;
  var debug = /[?&]debug=1/.test(location.search);

  var CLUE = { clock: { icon: '🕰️', name: '시계' }, bell: { icon: '🔔', name: '종 개수' }, fire: { icon: '🔥', name: '벽난로' },
    snow: { icon: '⛄', name: '눈사람' }, letter: { icon: '💌', name: '편지' } };
  var ORDER = PUZZLE === 1 ? ['bell', 'fire', 'snow'] : PUZZLE === 2 ? ['clock', 'bell', 'fire', 'snow'] : ['clock', 'bell', 'fire', 'letter'];
  var VAL = { clock: ri(1, 9), bell: PUZZLE === 1 ? ri(2, 6) : ri(1, 9), fire: ri(0, 9), snow: ri(1, 5), letter: ri(0, 9) };
  var code = ORDER.map(function (k) { return VAL[k]; });
  var CODE_LEN = code.length;
  var ICONS = ORDER.map(function (k) { return CLUE[k].icon; }).join(' ');
  function has_(k) { return ORDER.indexOf(k) >= 0; }
  var LETTER = has_('letter');
  // 동시에 드는 물건: 편지가 있으면 최대 4개(열쇠·건전지·편지 두 조각), 없으면 2개 → lv1 은 3칸(편지 퍼즐이면 4칸, 두 줄)을 크게
  var SLOTS = KID ? (LETTER ? 4 : 3) : 5;

  var ITEMS = {
    key:        { icon: '🔑', name: '작은 열쇠', desc: '작은 금색 열쇠예요. 어딘가 잠긴 곳에 맞을 것 같아요.' },
    flashlight: { icon: '🔦', name: '손전등', desc: '손전등이에요. 그런데 건전지가 없어서 켜지지 않아요.' },
    battery:    { icon: '🔋', name: '건전지', desc: '새 건전지예요. 어디에 넣으면 좋을까요?' },
    torch:      { icon: '🔦', name: '켜진 손전등', desc: '불이 환하게 켜졌어요! 어두운 곳을 비춰 볼까요?', lit: true },
    letterA:    { icon: '📜', name: '찢어진 편지 (왼쪽)', desc: '편지의 왼쪽 반쪽이에요. 나머지 반쪽은 어디 있을까요?' },
    letterB:    { icon: '📜', name: '찢어진 편지 (오른쪽)', desc: '편지의 오른쪽 반쪽이에요. 나머지 반쪽은 어디 있을까요?' },
    letter:     { icon: '💌', name: '산타의 편지', desc: '' }
  };

  var root, msgEl, sceneWrap, scenes = [], tabs = [], invEl, hintBtn, modal = null, modalClose = null;
  var nodes = {}, sceneOf = {}, guided = [];
  var st = {
    scene: 0, inv: [], sel: null,
    rugMoved: false, keySpot: false, stockingChecked: false, batterySpot: false,
    drawerOpen: false, flashSpot: false, bookChecked: false, letterASpot: false, frameMoved: false, letterBSpot: false,
    fireLit: false, clockSeen: false, treeSeen: false, snowSeen: false, letterRead: false,
    escaped: false
  };
  var hints = 0, wrong = 0, lastHintId = null, ended = false, finishing = false, finishedAt = 0;
  var stopLoop = null, jobs = [], drag = null;
  var dial = [];

  function clampInt(v, lo, hi, d) { v = parseInt(v, 10); if (isNaN(v)) v = d; return Math.max(lo, Math.min(hi, v)); }
  function levelNum() {
    var n = parseInt(ctx.levelNum, 10);
    if (!(n >= 1 && n <= 6)) { var m = /^lv([1-6])$/.exec(String(ctx.difficulty || '')); n = m ? +m[1] : 1; }
    return n;
  }
  function ri(a, b) { return a + Math.floor(Math.random() * (b - a + 1)); }
  function el(tag, cls, text) { var e = document.createElement(tag); if (cls) e.className = cls; if (text !== undefined) e.textContent = text; return e; }
  function pos(e, l, t, w, h) { e.style.left = l + '%'; e.style.top = t + '%'; if (w !== undefined) e.style.width = w + '%'; if (h !== undefined) e.style.height = h + '%'; return e; }
  function after(sec, fn) { jobs.push({ t: sec, fn: fn }); }
  function say(t, kind) { msgEl.textContent = t; msgEl.className = 'sr-msg' + (kind ? ' sr-' + kind : ''); }
  function busy() { return ended || finishing || ctx.isPaused(); }
  function seen(k) { return k === 'clock' ? st.clockSeen : k === 'bell' ? st.treeSeen : k === 'fire' ? st.fireLit : k === 'snow' ? st.snowSeen : st.letterRead; }
  function clues() { return ORDER.filter(seen).length; }

  /* ---------------- 그림 요소 ---------------- */
  function makeClock(hour, big) {
    var c = el('div', 'sr-clock' + (big ? ' sr-big' : ''));
    for (var i = 1; i <= 12; i++) {
      var n = el('span', 'sr-num', String(i)), a = i * Math.PI / 6;
      n.style.left = (50 + Math.sin(a) * 38) + '%'; n.style.top = (50 - Math.cos(a) * 38) + '%';
      c.appendChild(n);
    }
    var hh = el('div', 'sr-hand sr-hour'); hh.style.transform = 'translateX(-50%) rotate(' + (hour * 30) + 'deg)';
    var mh = el('div', 'sr-hand sr-min'); mh.style.transform = 'translateX(-50%) rotate(0deg)';
    c.appendChild(mh); c.appendChild(hh); c.appendChild(el('div', 'sr-pin'));
    return c;
  }
  // 트리 장식 자리 (트리 상자 안 %)
  var TREE_SLOTS = [[50, 22], [40, 34], [60, 34], [34, 48], [50, 46], [66, 48], [26, 62], [42, 60], [58, 62], [74, 62],
    [20, 76], [36, 74], [52, 77], [68, 74], [82, 77]];
  var treeLayout = (function () {
    var idx = TREE_SLOTS.map(function (_, i) { return i; });
    for (var i = idx.length - 1; i > 0; i--) { var j = Math.floor(Math.random() * (i + 1)); var t = idx[i]; idx[i] = idx[j]; idx[j] = t; }
    var bells = idx.slice(0, VAL.bell), balls = idx.slice(VAL.bell, Math.min(idx.length, VAL.bell + 4));
    return { bells: bells, balls: balls };
  })();
  function makeTree(big) {
    var t = el('div', 'sr-tree-art' + (big ? ' sr-big' : ''));
    t.appendChild(el('div', 'sr-tree-top', '⭐'));
    t.appendChild(el('div', 'sr-tree-cone'));
    t.appendChild(el('div', 'sr-tree-trunk'));
    treeLayout.bells.forEach(function (k) { t.appendChild(pos(el('span', 'sr-orn sr-bell', '🔔'), TREE_SLOTS[k][0], TREE_SLOTS[k][1])); });
    treeLayout.balls.forEach(function (k, i) { t.appendChild(pos(el('span', 'sr-orn sr-ball sr-c' + (i % 3)), TREE_SLOTS[k][0], TREE_SLOTS[k][1])); });
    return t;
  }

  // 창밖 풍경: 눈사람 ⛄ VAL.snow 개 (puzzle 1·2 의 단서)
  var snowXs = (function () { var a = []; for (var i = 0; i < 5; i++) a.push(8 + i * 18 + ri(-3, 3)); return a; })();
  function makeSnowView(big) {
    var v = el('div', 'sr-snowview' + (big ? ' sr-big' : ''));
    for (var i = 0; i < 10; i++) v.appendChild(pos(el('span', 'sr-snow'), (i * 37 + 7) % 94, (i * 23 + 5) % 50));
    for (i = 0; i < VAL.snow; i++) v.appendChild(pos(el('span', 'sr-snowman', '⛄'), snowXs[i], big ? 58 : 50));
    return v;
  }

  function obj(scene, id, cls, l, t, w, h, label) {
    var b = el('button', 'sr-obj ' + cls);
    b.type = 'button';
    b.setAttribute('data-obj', id);
    b.setAttribute('aria-label', label);
    pos(b, l, t, w, h);
    b.addEventListener('click', function (e) { e.preventDefault(); onObject(id); });
    scenes[scene].appendChild(b);
    nodes[id] = b; sceneOf[id] = scene;
    return b;
  }
  function spot(scene, id, item, l, t) {
    var b = obj(scene, id, 'sr-spot', l, t, undefined, undefined, ITEMS[item].name + ' 줍기');
    b.textContent = ITEMS[item].icon;
    b.hidden = true;
    return b;
  }

  function buildScenes() {
    var s0 = el('div', 'sr-scene sr-living'), s1 = el('div', 'sr-scene sr-study');
    scenes = [s0, s1];
    sceneWrap.appendChild(s0); sceneWrap.appendChild(s1);
    s0.appendChild(el('div', 'sr-floor')); s1.appendChild(el('div', 'sr-floor'));

    // ----- 거실 -----
    if (has_('clock')) obj(0, 'clock', 'sr-clock-obj', 5, 4, undefined, undefined, '벽시계').appendChild(makeClock(VAL.clock, false));
    var win = obj(0, 'window', 'sr-window', has_('clock') ? 38 : 8, 6, has_('clock') ? 24 : 40, 22, '창문');
    if (has_('snow')) win.appendChild(makeSnowView(false));
    else for (var i = 0; i < 8; i++) win.appendChild(pos(el('span', 'sr-snow'), ri(5, 90), ri(5, 85)));
    var fire = obj(0, 'fireplace', 'sr-fireplace', 2, 40, 50, 42, '벽난로');
    fire.appendChild(el('div', 'sr-mantel'));
    var hole = el('div', 'sr-hole'); fire.appendChild(hole);
    nodes.fireDigit = el('div', 'sr-fire-digit', '🔥 ' + VAL.fire); nodes.fireDigit.hidden = true; hole.appendChild(nodes.fireDigit);
    obj(0, 'stocking', 'sr-stocking', 30, 31, undefined, undefined, '벽난로 위 양말').textContent = '🧦';
    var tree = obj(0, 'tree', 'sr-tree', 57, 14, 41, 66, '크리스마스 트리');
    tree.appendChild(makeTree(false));
    obj(0, 'rug', 'sr-rug', 20, 82, 58, 14, '양탄자');
    spot(0, 'keySpot', 'key', 44, 83);
    spot(0, 'batterySpot', 'battery', 30, 50);

    // ----- 서재 -----
    var frame = obj(1, 'frame', 'sr-frame', 6, 7, 36, 22, '벽에 걸린 액자');
    frame.appendChild(el('div', 'sr-painting'));
    spot(1, 'letterBSpot', 'letterB', 18, 12);
    obj(1, 'book', 'sr-book', 8, 39, undefined, undefined, '책상 위 책').textContent = '📕';
    var desk = el('div', 'sr-desk'); pos(desk, 2, 52, 56, 34); s1.appendChild(desk);
    desk.appendChild(el('div', 'sr-desk-top')); desk.appendChild(el('div', 'sr-leg sr-leg-l')); desk.appendChild(el('div', 'sr-leg sr-leg-r'));
    var drawer = obj(1, 'drawer', 'sr-drawer', 10, 62, 40, 13, '책상 서랍');
    drawer.appendChild(el('span', 'sr-knob'));
    spot(1, 'flashSpot', 'flashlight', 22, 76);
    spot(1, 'letterASpot', 'letterA', 26, 39);
    obj(1, 'candle', 'sr-candle', 38, 40, undefined, undefined, '촛불').textContent = '🕯️';
    var sign = el('div', 'sr-sign', ICONS);
    pos(sign, 60, 3, 38); s1.appendChild(sign);
    var door = obj(1, 'door', 'sr-door', 64, 14, 30, 74, '잠긴 문');
    door.appendChild(el('span', 'sr-lock', '🔒'));
    door.appendChild(el('span', 'sr-doorknob'));
  }

  function showScene(n) {
    st.scene = n;
    scenes.forEach(function (s, i) { s.hidden = i !== n; });
    tabs.forEach(function (t, i) { t.classList.toggle('sr-on', i === n); t.setAttribute('aria-pressed', i === n ? 'true' : 'false'); });
    updateGuide();
  }

  /* ---------------- 가방 ---------------- */
  function addItem(id) {
    if (st.inv.indexOf(id) < 0) st.inv.push(id);
    renderInv();
    ctx.vibrate(20);
  }
  function removeItem(id) { var i = st.inv.indexOf(id); if (i >= 0) st.inv.splice(i, 1); if (st.sel === id) st.sel = null; }
  function renderInv() {
    invEl.textContent = '';
    for (var i = 0; i < Math.max(SLOTS, st.inv.length); i++) {
      var id = st.inv[i];
      var s = el('div', 'sr-slot' + (id && st.sel === id ? ' sr-sel' : '') + (id && ITEMS[id].lit ? ' sr-lit' : ''));
      s.setAttribute('role', 'button');
      if (id) {
        s.textContent = ITEMS[id].icon;
        s.setAttribute('data-slot', id);
        s.setAttribute('aria-label', ITEMS[id].name);
        s.addEventListener('pointerdown', slotDown);
      } else s.setAttribute('aria-label', '빈 칸');
      invEl.appendChild(s);
    }
    updateGuide();
  }

  function slotDown(e) {
    e.preventDefault();
    if (busy() || modal || drag) return;
    var s = e.currentTarget;
    drag = { id: s.getAttribute('data-slot'), pid: e.pointerId, x: e.clientX, y: e.clientY, el: s, ghost: null, moved: false };
    try { s.setPointerCapture(e.pointerId); } catch (er) { /* 무시 */ }
    s.addEventListener('pointermove', slotMove);
    s.addEventListener('pointerup', slotUp);
    s.addEventListener('pointercancel', slotUp);
  }
  function slotMove(e) {
    if (!drag || e.pointerId !== drag.pid) return;
    e.preventDefault();
    if (!drag.moved && Math.abs(e.clientX - drag.x) + Math.abs(e.clientY - drag.y) > 12) {
      drag.moved = true;
      drag.ghost = el('div', 'sr-ghost', ITEMS[drag.id].icon);
      root.appendChild(drag.ghost);
    }
    if (drag.ghost) {
      var r = root.getBoundingClientRect();
      drag.ghost.style.left = (e.clientX - r.left) + 'px';
      drag.ghost.style.top = (e.clientY - r.top) + 'px';
      var tgt = targetAt(e.clientX, e.clientY);
      markTarget(tgt);
    }
  }
  function targetAt(x, y) {
    var t = document.elementFromPoint(x, y);
    while (t && t !== root) {
      if (t.getAttribute) {
        if (t.getAttribute('data-obj') && !t.hidden) return { kind: 'obj', id: t.getAttribute('data-obj'), el: t };
        if (t.getAttribute('data-slot')) return { kind: 'item', id: t.getAttribute('data-slot'), el: t };
      }
      t = t.parentNode;
    }
    return null;
  }
  var markedEl = null;
  function markTarget(t) {
    if (markedEl) markedEl.classList.remove('sr-target');
    markedEl = t && !(t.kind === 'item' && t.id === drag.id) ? t.el : null;
    if (markedEl) markedEl.classList.add('sr-target');
  }
  function endDrag() {
    if (!drag) return;
    var s = drag.el;
    s.removeEventListener('pointermove', slotMove);
    s.removeEventListener('pointerup', slotUp);
    s.removeEventListener('pointercancel', slotUp);
    if (drag.ghost) drag.ghost.remove();
    if (markedEl) { markedEl.classList.remove('sr-target'); markedEl = null; }
    drag = null;
  }
  function slotUp(e) {
    if (!drag || e.pointerId !== drag.pid) return;
    e.preventDefault();
    var d = drag;
    var tgt = (d.moved && e.type === 'pointerup') ? targetAt(e.clientX, e.clientY) : null;
    endDrag();
    if (busy() || e.type !== 'pointerup') return;
    if (!d.moved) { tapItem(d.id); return; }
    if (!tgt) { say('여기에는 쓸 수 없어요. 물건 위에 놓아 봐요.'); return; }
    st.sel = null;
    if (tgt.kind === 'item') { if (tgt.id !== d.id) combine(d.id, tgt.id); else renderInv(); }
    else useOn(d.id, tgt.id);
  }

  function tapItem(id) {
    if (st.sel && st.sel !== id) { var a = st.sel; st.sel = null; combine(a, id); return; }
    if (st.sel === id) {               // 다시 누르면 자세히 보기
      st.sel = null; renderInv();
      if (id === 'letter') { readLetter(); return; }
      say(ITEMS[id].icon + ' ' + ITEMS[id].desc);
      return;
    }
    st.sel = id; renderInv();
    say(ITEMS[id].icon + ' ' + ITEMS[id].name + '을(를) 골랐어요. 함께 쓸 물건이나 방 안 물건을 눌러요. (한 번 더 누르면 자세히 봐요)', 'info');
  }

  function combine(a, b) {
    var pair = [a, b].sort().join('+');
    if (pair === 'battery+flashlight') {
      removeItem('battery'); removeItem('flashlight'); addItem('torch');
      say('딸깍! 손전등에 건전지를 넣었더니 불이 켜졌어요! 🔦✨', 'good');
    } else if (pair === 'letterA+letterB') {
      removeItem('letterA'); removeItem('letterB'); addItem('letter');
      say('찢어진 편지 두 조각을 맞췄어요! 💌 편지를 두 번 눌러 읽어 봐요.', 'good');
    } else { renderInv(); say('두 물건은 함께 쓸 수 없나 봐요.'); }
  }

  function useOn(item, o) {
    st.sel = null; renderInv();
    if (item === 'key' && o === 'drawer') {
      if (!st.drawerOpen) {
        st.drawerOpen = true; st.flashSpot = true; removeItem('key'); renderInv(); refresh();
        say('찰칵! 열쇠로 서랍을 열었어요. 안에 손전등이 있어요!', 'good');
      }
      return;
    }
    if (o === 'fireplace' && item === 'torch') {
      if (!st.fireLit) { st.fireLit = true; refresh(); say('손전등으로 비추니 벽난로 안쪽 벽에 🔥 ' + VAL.fire + ' 이(가) 보여요!', 'good'); }
      else say('벽난로 안에 🔥 ' + VAL.fire + ' 이(가) 적혀 있어요.');
      return;
    }
    if (o === 'fireplace' && item === 'flashlight') { say('손전등이 켜지지 않아요. 건전지가 필요해요!'); return; }
    if (o === 'drawer' && st.drawerOpen) { say('서랍은 이미 열려 있어요.'); return; }
    if (o === 'door' && item === 'key') { say('열쇠가 문 자물쇠에 맞지 않아요. 문은 숫자 자물쇠예요!'); return; }
    if (/Spot$/.test(o)) { onObject(o); return; }
    say(ITEMS[item].icon + ' 을(를) 여기에 써도 아무 일도 일어나지 않았어요.');
  }

  /* ---------------- 방 안 물건 ---------------- */
  function onObject(id) {
    if (busy() || modal) return;
    if (st.sel && !/Spot$/.test(id)) { useOn(st.sel, id); return; }
    switch (id) {
      case 'clock': st.clockSeen = true; openZoom(makeClock(VAL.clock, true), '시계가 멈춰 있어요. 짧은 바늘이 가리키는 숫자가 🕰️ 자리의 숫자예요!'); break;
      case 'tree': st.treeSeen = true; openZoom(makeTree(true), '트리에 달린 🔔 종의 개수가 🔔 자리의 숫자예요. 하나씩 세어 봐요!'); break;
      case 'window':
        if (has_('snow')) { st.snowSeen = true; openZoom(makeSnowView(true), '창밖에 ⛄ 눈사람이 있어요. 눈사람의 개수가 ⛄ 자리의 숫자예요. 하나씩 세어 봐요!'); }
        else say('창밖에 하얀 눈이 펑펑 내려요. ❄️');
        break;
      case 'fireplace':
        if (st.fireLit) say('벽난로 안쪽에 🔥 ' + VAL.fire + ' 이(가) 적혀 있어요.');
        else say('벽난로 안이 너무 어두워서 잘 안 보여요. 빛을 비추면 뭔가 보일 것 같아요.');
        break;
      case 'stocking':
        if (!st.stockingChecked) { st.stockingChecked = true; st.batterySpot = true; refresh(); say('양말 속에서 건전지가 툭 떨어졌어요! 눌러서 주워요.', 'good'); }
        else say('양말 안은 이제 비어 있어요.');
        break;
      case 'rug':
        if (!st.rugMoved) { st.rugMoved = true; st.keySpot = true; refresh(); say('양탄자를 들춰 보니 작은 열쇠가 있어요! 눌러서 주워요.', 'good'); }
        else say('양탄자 밑에는 이제 아무것도 없어요.');
        break;
      case 'drawer':
        say(st.drawerOpen ? '서랍이 열려 있어요.' : '서랍이 잠겨 있어요. 열쇠 구멍이 있네요. 🔑');
        break;
      case 'book':
        if (LETTER && !st.bookChecked) { st.bookChecked = true; st.letterASpot = true; refresh(); say('책 사이에서 찢어진 편지 조각이 나왔어요! 눌러서 주워요.', 'good'); }
        else say('"겨울 별자리 이야기" 책이에요. 재미있어 보여요.');
        break;
      case 'frame':
        if (LETTER && !st.frameMoved) { st.frameMoved = true; st.letterBSpot = true; refresh(); say('액자가 기울어지면서 뒤에 숨어 있던 편지 조각이 보여요!', 'good'); }
        else say('눈 덮인 산 그림이에요.');
        break;
      case 'candle': say('촛불이 따뜻하게 빛나요. 너무 작아서 멀리까지 비추지는 못해요.'); break;
      case 'door': openLock(); break;
      case 'keySpot': st.keySpot = false; addItem('key'); refresh(); say('🔑 작은 열쇠를 가방에 넣었어요.', 'good'); break;
      case 'batterySpot': st.batterySpot = false; addItem('battery'); refresh(); say('🔋 건전지를 가방에 넣었어요.', 'good'); break;
      case 'flashSpot': st.flashSpot = false; addItem('flashlight'); refresh(); say('🔦 손전등을 가방에 넣었어요. 그런데 켜지지 않아요…', 'good'); break;
      case 'letterASpot': st.letterASpot = false; addItem('letterA'); refresh(); say('📜 편지 조각을 가방에 넣었어요.', 'good'); break;
      case 'letterBSpot': st.letterBSpot = false; addItem('letterB'); refresh(); say('📜 편지 조각을 가방에 넣었어요.', 'good'); break;
    }
  }

  function refresh() {
    nodes.rug.classList.toggle('sr-moved', st.rugMoved);
    nodes.keySpot.hidden = !st.keySpot;
    nodes.batterySpot.hidden = !st.batterySpot;
    nodes.flashSpot.hidden = !st.flashSpot;
    nodes.letterASpot.hidden = !st.letterASpot;
    nodes.letterBSpot.hidden = !st.letterBSpot;
    nodes.drawer.classList.toggle('sr-open', st.drawerOpen);
    nodes.frame.classList.toggle('sr-tilt', st.frameMoved);
    nodes.fireplace.classList.toggle('sr-lit', st.fireLit);
    nodes.fireDigit.hidden = !st.fireLit;
    updateGuide();
  }

  /* ---------------- 창 (확대 보기 · 편지 · 자물쇠) ---------------- */
  function openModal(cls) {
    closeModal();
    modal = el('div', 'sr-modal');
    var box = el('div', 'sr-box ' + (cls || ''));
    modal.appendChild(box);
    root.appendChild(modal);
    return box;
  }
  function closeModal() { if (modal) { modal.remove(); modal = null; modalClose = null; updateGuide(); } }
  function modalBtn(box, text, cls, fn) {
    var b = el('button', 'sr-btn ' + (cls || ''), text); b.type = 'button';
    b.addEventListener('click', function (e) { e.preventDefault(); if (ended || finishing || ctx.isPaused()) return; fn(); });
    box.appendChild(b);
    return b;
  }
  function openZoom(content, text) {
    var box = openModal('sr-zoom');
    box.appendChild(content);
    box.appendChild(el('p', 'sr-zoom-text', text));
    modalClose = modalBtn(box, '닫기', 'sr-close', closeModal);
    say(text);
    updateGuide();
  }
  function readLetter() {
    st.letterRead = true;
    var box = openModal('sr-letter');
    box.appendChild(el('p', 'sr-letter-text', '비밀 방에 온 친구에게.\n자물쇠의 💌 자리 숫자는 ' + VAL.letter + ' 이란다.\n메리 크리스마스! 🎅'));
    modalClose = modalBtn(box, '닫기', 'sr-close', closeModal);
    updateGuide();
    say('💌 편지에 숫자 ' + VAL.letter + ' 이(가) 적혀 있어요!', 'good');
  }
  function openLock() {
    var box = openModal('sr-lockbox');
    box.appendChild(el('div', 'sr-lock-title', '🔒 숫자 자물쇠'));
    box.appendChild(el('div', 'sr-lock-sub', '단서 그림 순서대로 숫자를 맞춰요'));
    var row = el('div', 'sr-wheels');
    if (dial.length !== CODE_LEN) { dial = []; for (var i = 0; i < CODE_LEN; i++) dial.push(0); }
    dial.forEach(function (v, i) {
      var w = el('div', 'sr-wheel');
      w.appendChild(el('div', 'sr-wheel-icon', CLUE[ORDER[i]].icon));
      if (GUIDE) w.appendChild(el('div', 'sr-wheel-name', CLUE[ORDER[i]].name));
      var up = el('button', 'sr-wbtn', '▲'); up.type = 'button'; up.setAttribute('aria-label', (i + 1) + '번째 숫자 올리기'); up.setAttribute('data-up', i);
      var num = el('div', 'sr-wnum', String(v)); num.setAttribute('data-num', i);
      var dn = el('button', 'sr-wbtn', '▼'); dn.type = 'button'; dn.setAttribute('aria-label', (i + 1) + '번째 숫자 내리기'); dn.setAttribute('data-down', i);
      up.addEventListener('click', function (e) { e.preventDefault(); if (busy()) return; dial[i] = (dial[i] + 1) % 10; num.textContent = dial[i]; });
      dn.addEventListener('click', function (e) { e.preventDefault(); if (busy()) return; dial[i] = (dial[i] + 9) % 10; num.textContent = dial[i]; });
      w.appendChild(up); w.appendChild(num); w.appendChild(dn);
      row.appendChild(w);
    });
    box.appendChild(row);
    var acts = el('div', 'sr-acts');
    box.appendChild(acts);
    modalBtn(acts, '닫기', 'sr-close', closeModal);
    modalBtn(acts, '열기', 'sr-open-btn', tryCode);
    updateGuide();
    say('자물쇠 위의 그림 순서(' + ICONS + ')대로 숫자를 맞춰요.');
  }
  function tryCode() {
    var ok = dial.every(function (v, i) { return v === code[i]; });
    if (!ok) {
      wrong++;
      var b = modal && modal.querySelector('.sr-box');
      if (b) { b.classList.remove('sr-shake'); void b.offsetWidth; b.classList.add('sr-shake'); }
      ctx.vibrate(80);
      say('딸깍… 열리지 않아요. 단서를 다시 확인해 봐요. (틀리면 점수가 조금 줄어요)', 'bad');
      return;
    }
    st.escaped = true; finishing = true; finishedAt = ctx.elapsed();
    closeModal();
    nodes.door.classList.add('sr-opened');
    nodes.door.querySelector('.sr-lock').textContent = '🔓';
    say('철컥! 문이 열렸어요! 산타의 비밀 방 탈출 성공! 🎉', 'good');
    ctx.vibrate(120);
    ctx.hud({ score: calcScore() });
    after(ESCAPE_DELAY, finish);
  }

  /* ---------------- 반짝이 안내 (guide) ---------------- */
  // 다음에 누를 곳: {el, scene} (scene 이 없으면 가방 칸·창 버튼처럼 항상 보이는 곳)
  function guideTarget() {
    if (!GUIDE || ended || finishing || !root) return null;
    if (modal) return modalClose ? { el: modalClose } : null;     // 자물쇠 창에서는 숫자를 직접 맞춰요
    var has = function (x) { return st.inv.indexOf(x) >= 0; };
    var o = function (id) { return { el: nodes[id], scene: sceneOf[id] }; };
    var slot = function (id) { return { el: invEl.querySelector('[data-slot="' + id + '"]') }; };
    if (!st.drawerOpen) {
      if (!has('key')) return st.keySpot ? o('keySpot') : o('rug');
      return st.sel === 'key' ? o('drawer') : slot('key');
    }
    if (!st.fireLit) {
      if (!has('flashlight') && !has('torch')) return o('flashSpot');
      if (!has('battery') && !has('torch')) return st.batterySpot ? o('batterySpot') : o('stocking');
      if (!has('torch')) return st.sel === 'battery' ? slot('flashlight') : slot('battery');
      return st.sel === 'torch' ? o('fireplace') : slot('torch');
    }
    if (LETTER && !st.letterRead) {
      if (!has('letter')) {
        if (!has('letterA')) return st.letterASpot ? o('letterASpot') : o('book');
        if (!has('letterB')) return st.letterBSpot ? o('letterBSpot') : o('frame');
        return st.sel === 'letterA' ? slot('letterB') : slot('letterA');
      }
      return slot('letter');            // 한 번 눌러 고르고, 한 번 더 누르면 읽어요
    }
    for (var i = 0; i < ORDER.length; i++) {
      var k = ORDER[i];
      if (k === 'clock' && !st.clockSeen) return o('clock');
      if (k === 'bell' && !st.treeSeen) return o('tree');
      if (k === 'snow' && !st.snowSeen) return o('window');
    }
    return o('door');
  }
  function updateGuide() {
    if (!GUIDE || !invEl) return;
    var t = guideTarget(), want = [];
    if (t && t.el) {
      want.push(t.el);
      if (t.scene !== undefined && t.scene !== st.scene && tabs[t.scene]) want.push(tabs[t.scene]);   // 다른 방이면 방 탭도 반짝
    }
    if (want.length === guided.length && want.every(function (e, i) { return e === guided[i]; })) return;
    guided.forEach(function (e) { e.classList.remove('sr-guide'); });
    want.forEach(function (e) { e.classList.add('sr-guide'); });
    guided = want;
  }

  /* ---------------- 힌트 ---------------- */
  function nextHint() {
    var has = function (x) { return st.inv.indexOf(x) >= 0; };
    if (!st.drawerOpen && !has('key')) return ['rug', '거실 바닥의 양탄자 밑을 살펴봐요.'];
    if (!st.drawerOpen) return ['drawer', '열쇠를 서재의 책상 서랍 위로 끌어다 놓아 봐요. (열쇠를 누르고 서랍을 눌러도 돼요)'];
    if (!st.fireLit) {
      if (!has('flashlight') && !has('torch')) return ['flash', '열린 서랍 속 손전등을 눌러서 챙겨요.'];
      if (!has('battery') && !has('torch')) return ['stock', '거실 벽난로 위에 걸린 양말 속을 살펴봐요.'];
      if (!has('torch')) return ['combine', '가방 속 건전지를 손전등 위로 끌어다 놓아 봐요.'];
      return ['fire', '켜진 손전등을 어두운 벽난로 위로 끌어다 놓아 봐요.'];
    }
    if (LETTER && !st.letterRead) {
      if (!has('letter')) {
        if (!has('letterA') && !st.bookChecked) return ['book', '서재 책상 위의 책을 살펴봐요.'];
        if (!has('letterB') && !st.frameMoved) return ['frame', '서재 벽에 걸린 액자를 눌러 봐요.'];
        if (st.letterASpot || st.letterBSpot) return ['pick', '바닥에 떨어진 편지 조각을 눌러서 주워요.'];
        return ['letter', '편지 조각 두 개를 끌어서 합쳐 봐요.'];
      }
      return ['read', '가방의 💌 편지를 두 번 눌러 읽어 봐요.'];
    }
    for (var i = 0; i < ORDER.length; i++) {
      var k = ORDER[i];
      if (k === 'clock' && !st.clockSeen) return ['clock', '거실 벽시계를 눌러 봐요. 짧은 바늘이 가리키는 숫자가 🕰️ 자리 숫자예요.'];
      if (k === 'bell' && !st.treeSeen) return ['tree', '트리를 눌러서 🔔 종이 몇 개인지 세어 봐요.'];
      if (k === 'snow' && !st.snowSeen) return ['snow', '거실 창문을 눌러서 ⛄ 눈사람이 몇 개인지 세어 봐요.'];
    }
    var what = { clock: '시계 바늘 숫자', bell: '종의 개수', fire: '벽난로 숫자', snow: '눈사람 개수', letter: '편지 숫자' };
    return ['door', '서재의 문 자물쇠에 ' + ICONS + ' 순서로 숫자를 맞춰요. ' + ORDER.map(function (k) { return what[k]; }).join(', ') + '예요!'];
  }
  function onHint() {
    if (busy() || modal) return;
    var h = nextHint();
    if (h[0] !== lastHintId) { hints++; lastHintId = h[0]; ctx.hud({ text: '힌트 ' + hints + '번' }); }
    say('💡 ' + h[1], 'info');
  }

  /* ---------------- 점수 · 진행 ---------------- */
  function calcScore() {
    if (st.escaped) {
      var left = Math.max(0, TIME_LIMIT - finishedAt);
      return Math.max(300, Math.min(1200, Math.round(600 + 600 * left / TIME_LIMIT - hints * HINT_COST - wrong * WRONG_COST)));
    }
    return Math.min(160, clues() * 40);
  }
  function tick(dt) {
    if (ended) return;
    for (var i = 0; i < jobs.length; i++) {
      jobs[i].t -= dt;
      if (jobs[i].t <= 0) { var f = jobs[i].fn; jobs.splice(i, 1); i--; f(); if (ended) return; }
    }
    updateGuide();
    if (finishing) return;
    var left = TIME_LIMIT - ctx.elapsed();
    ctx.hud({ time: left });
    if (left <= 0) { finishing = true; closeModal(); endDrag(); say('시간이 다 됐어요! 다음에는 꼭 탈출해요.', 'bad'); after(0.8, finish); }
  }
  function finish() { if (ended) return; ended = true; ctx.complete(); }

  return {
    load: function () {
      root = el('div', 'g-secret-room' + (ctx.lowFx ? ' sr-lowfx' : '') + (KID ? ' sr-kid' : '') + (GUIDE ? ' sr-guided' : ''));
      msgEl = el('div', 'sr-msg', '산타의 비밀 방에 갇혔어요! 물건을 눌러서 살펴봐요.');
      msgEl.setAttribute('aria-live', 'polite');
      sceneWrap = el('div', 'sr-scenes');
      var tabRow = el('div', 'sr-tabs');
      ['🛋️ 거실', '📚 서재'].forEach(function (t, i) {
        var b = el('button', 'sr-tab', t); b.type = 'button'; b.setAttribute('data-scene', i);
        b.addEventListener('click', function (e) { e.preventDefault(); if (busy() || modal) return; showScene(i); });
        tabs.push(b); tabRow.appendChild(b);
      });
      var bar = el('div', 'sr-bar');
      invEl = el('div', 'sr-inv');
      hintBtn = el('button', 'sr-hint', '💡'); hintBtn.type = 'button'; hintBtn.setAttribute('aria-label', '힌트');
      hintBtn.addEventListener('click', function (e) { e.preventDefault(); onHint(); });
      bar.appendChild(invEl); bar.appendChild(hintBtn);
      root.appendChild(msgEl); root.appendChild(sceneWrap); root.appendChild(tabRow); root.appendChild(bar);
      // 게임 영역의 기본 터치 동작(스크롤·확대·길게 누르기) 막기
      root.addEventListener('pointerdown', function (e) { e.preventDefault(); });
      ctx.root.appendChild(root);
      buildScenes();
      refresh(); renderInv(); showScene(0);
      ctx.hud({ score: 0, time: TIME_LIMIT, text: '' });
      if (debug) window.__secret_roomDebug = { code: code.slice(), order: ORDER.slice(), puzzle: PUZZLE, guideOn: GUIDE, state: function () { return JSON.parse(JSON.stringify(st)); }, hints: function () { return hints; },
        guide: function () { var t = guideTarget(); return t && t.el ? { obj: t.el.getAttribute('data-obj'), slot: t.el.getAttribute('data-slot'), scene: t.scene, close: t.el === modalClose } : null; } };
    },
    start: function () { stopLoop = ctx.loop(tick); },
    pause: function () { endDrag(); },        // 남은 시간·탈출 연출은 ctx.loop/ctx.elapsed 기준이라 자동으로 멈춘다
    resume: function () { },
    end: function () { ended = true; if (stopLoop) { stopLoop(); stopLoop = null; } jobs = []; endDrag(); },
    submit: function () {
      return { score: calcScore(), escaped: st.escaped ? 1 : 0, hints: Math.min(100, hints), wrong: Math.min(1000, wrong), clues: clues() };
    },
    destroy: function () {
      ended = true;
      if (stopLoop) { stopLoop(); stopLoop = null; }
      jobs = []; endDrag(); closeModal();
      if (root) root.remove();
      root = null; nodes = {}; scenes = []; tabs = []; guided = []; sceneOf = {}; modalClose = null;
      if (window.__secret_roomDebug) window.__secret_roomDebug = undefined;
    }
  };
});
