/* 크리스마스 기억 카드 (memory_cards)
 * 카드를 두 장씩 뒤집어 같은 그림의 짝을 맞춘다.
 * 점수 = 맞춘 짝 × 100 − 틀린 횟수 × 10 + (모두 맞추면 남은 시간(초, 내림) × time_bonus), 0점 미만 없음.
 * time_bonus 기본 3 (설정으로 난이도별 조정). lv1~lv2·보조 모드는 틀린 카드를 조금 더 오래 보여 준다.
 * pair_hint = 1 (보조 모드에서 자동으로 켜짐): 두 번 연속 틀린 뒤 첫 카드를 뒤집으면 짝 카드가 잠깐 반짝인다. */
XmasGame.define(function (ctx) {
  'use strict';
  var S = ctx.settings || {};
  var LV = ctx.levelNum || 1, BIG = !!ctx.bigTouch; // 하네스처럼 값이 없으면 lv1·보통 크기
  var PAIRS = Math.max(3, Math.min(10, S.pairs | 0 || 6));
  var TIME = +S.time_limit || 60, PEEK = Math.max(0, +S.peek_sec || 0);
  var TIME_PTS = S.time_bonus === undefined ? 3 : Math.max(0, Math.min(5, +S.time_bonus || 0));
  var PAIR_PTS = 100, MISS_PTS = 10, MISMATCH_SHOW = (BIG || LV <= 2) ? 1.1 : 0.75;
  var PAIR_HINT = +S.pair_hint === 1, HINT_SHOW = 1.2;
  var DEBUG = /(?:^|[?&])debug=1(?:&|$)/.test(location.search);
  var SYMBOLS = ['🎄', '🎅', '⛄', '🦌', '🎁', '🔔', '⭐', '🍪', '🧦', '❄️', '🕯️', '🍬'];
  var COLORS = ['#e8f7ec', '#ffe9e9', '#eaf3ff', '#f6ecdf', '#fff0f6', '#fff7d6', '#fffbe0', '#f8eadb', '#f3e9ff', '#e6fbff', '#fff1e3', '#ffe8f3'];

  var wrap, grid, msg, cards = [], stopLoop = null, ended = false, destroyed = false;
  var phase = 'peek'; // peek | play | done
  var first = null, second = null, hideAt = 0, doneAt = 0;
  var matched = 0, misses = 0, bonus = 0, lastT = -1, missStreak = 0, maxStreak = 0, hintCard = null, hintUntil = 0, hints = 0;
  var listeners = [], lastW = 0, lastH = 0, peekShown = -1;

  function on(el, ev, fn, opt) { el.addEventListener(ev, fn, opt); listeners.push([el, ev, fn, opt]); }

  function shuffle(a) { for (var i = a.length - 1; i > 0; i--) { var j = Math.floor(Math.random() * (i + 1)); var t = a[i]; a[i] = a[j]; a[j] = t; } return a; }

  function score() { return Math.max(0, matched * PAIR_PTS - misses * MISS_PTS + bonus); }

  /* 화면 크기에 맞춰 열 수·카드 크기를 고른다 (카드가 가장 커지는 열 수 선택) */
  function layout() {
    if (destroyed || !wrap) return;
    var W = wrap.clientWidth, H = wrap.clientHeight;
    if (!W || !H) return;
    lastW = W; lastH = H;
    var n = cards.length, gap = W < 360 ? 6 : 8, pad = 8;
    var availW = W - pad * 2, availH = H - pad * 2 - 30; // 아래쪽 안내 문구 자리
    var best = null;
    for (var c = 2; c <= 6; c++) {
      var r = Math.ceil(n / c);
      var cw = (availW - gap * (c - 1)) / c, ch = (availH - gap * (r - 1)) / r;
      var w = Math.min(cw, ch), h = Math.min(ch, w * 1.3); // 세로:가로 1.0~1.3
      var sc = Math.min(w, h) - (c * r - n) * 0.5; // 빈칸이 적은 배치를 조금 더 선호
      if (!best || sc > best.sc) best = { c: c, r: r, w: w, h: h, sc: sc };
    }
    var cw2 = Math.floor(best.w), ch2 = Math.floor(best.h);
    var totalW = best.c * cw2 + (best.c - 1) * gap, totalH = best.r * ch2 + (best.r - 1) * gap;
    grid.style.width = totalW + 'px'; grid.style.height = totalH + 'px';
    grid.style.left = Math.round((W - totalW) / 2) + 'px';
    grid.style.top = Math.round(pad + (availH - totalH) / 2) + 'px';
    var fs = Math.round(Math.min(cw2, ch2) * 0.58);
    // 마지막 줄은 가운데 정렬
    for (var i = 0; i < n; i++) {
      var row = Math.floor(i / best.c), col = i % best.c;
      var inRow = row === best.r - 1 ? n - row * best.c : best.c;
      var offset = (best.c - inRow) * (cw2 + gap) / 2;
      var el = cards[i].el;
      el.style.width = cw2 + 'px'; el.style.height = ch2 + 'px';
      el.style.left = Math.round(offset + col * (cw2 + gap)) + 'px';
      el.style.top = (row * (ch2 + gap)) + 'px';
      el.style.fontSize = fs + 'px';
    }
  }

  function setOpen(c, open) { c.open = open; c.el.classList.toggle('open', open); }

  function hidePending() {
    if (first && second) { setOpen(first, false); setOpen(second, false); first.el.classList.remove('bad'); second.el.classList.remove('bad'); }
    first = second = null; hideAt = 0;
  }

  function tapCard(c) {
    if (phase !== 'play' || c.done) return;
    if (second) hidePending(); // 틀린 카드가 보이는 중이면 바로 닫고 진행
    if (c.open) return;
    setOpen(c, true);
    if (!first) { first = c; maybeHint(c); return; }
    clearHint();
    second = c;
    if (first.sym === second.sym) {
      first.done = second.done = true;
      first.el.classList.add('done'); second.el.classList.add('done');
      first = second = null;
      matched++; missStreak = 0;
      ctx.vibrate(20);
      if (matched === PAIRS) {
        bonus = Math.floor(Math.max(0, TIME - ctx.elapsed())) * TIME_PTS;
        phase = 'done'; doneAt = ctx.elapsed() + 0.7;
        msg.textContent = '🎉 모두 찾았어요! 시간 보너스 +' + bonus;
      }
    } else {
      misses++; missStreak++; maxStreak = Math.max(maxStreak, missStreak);
      first.el.classList.add('bad'); second.el.classList.add('bad');
      hideAt = ctx.elapsed() + MISMATCH_SHOW;
      ctx.vibrate(40);
    }
    ctx.hud({ score: score(), text: '짝 ' + matched + '/' + PAIRS });
  }

  /* 도움(보조 모드): 연속으로 두 번 틀린 뒤에는 첫 카드의 짝을 잠깐 반짝여 준다 */
  function maybeHint(c) {
    if (!PAIR_HINT || missStreak < 2) return;
    for (var i = 0; i < cards.length; i++) {
      var o = cards[i];
      if (o !== c && !o.done && o.sym === c.sym) { clearHint(); hintCard = o; o.el.classList.add('hint'); hintUntil = ctx.elapsed() + HINT_SHOW; hints++; return; }
    }
  }
  function clearHint() { if (hintCard && hintCard.el) hintCard.el.classList.remove('hint'); hintCard = null; hintUntil = 0; }

  function onDown(e) {
    var t = e.target.closest ? e.target.closest('.mc-card') : null;
    if (!t) return;
    e.preventDefault();
    if (!e.isPrimary || ended || ctx.isPaused()) return; // 두 번째 손가락은 무시
    tapCard(cards[+t.getAttribute('data-i')]);
  }

  function update() {
    if (ended || destroyed) return;
    if (wrap.clientWidth !== lastW || wrap.clientHeight !== lastH) layout();
    var el = ctx.elapsed(), left = TIME - el;
    if (phase === 'peek' && el < PEEK) {
      var pc = Math.ceil(PEEK - el);
      if (pc !== peekShown) { peekShown = pc; msg.textContent = '👀 카드를 잘 기억해요! ' + pc; }
    }
    if (phase === 'peek' && el >= PEEK) {
      phase = 'play';
      cards.forEach(function (c) { setOpen(c, false); });
      msg.textContent = '같은 그림 두 장을 찾아요!';
    }
    if (hideAt && el >= hideAt) hidePending();
    if (hintUntil && el >= hintUntil) clearHint();
    var lt = Math.ceil(Math.max(0, left));
    if (lt !== lastT) { lastT = lt; ctx.hud({ time: phase === 'done' ? TIME - (doneAt - 0.7) : left }); }
    if ((phase === 'done' && el >= doneAt) || (phase !== 'done' && left <= 0)) { ended = true; ctx.complete(); }
  }

  // 자동 테스트(debug=1)용 읽기 전용 정보: 카드 상태(열린 카드만 그림 공개)
  function debugInfo() {
    return { phase: phase, pairs: PAIRS, matched: matched, misses: misses, ended: ended, peek: PEEK, pairHint: PAIR_HINT, hints: hints, maxStreak: maxStreak, big: BIG,
      cards: cards.map(function (c, i) { return { i: i, open: c.open, done: c.done, sym: (c.open || c.done) ? c.sym : null }; }) };
  }

  return {
    load: function () {
      wrap = document.createElement('div');
      wrap.className = 'g-memory-cards' + (ctx.lowFx ? ' lowfx' : '') + (BIG ? ' mc-big' : '');
      grid = document.createElement('div'); grid.className = 'mc-grid';
      msg = document.createElement('div'); msg.className = 'mc-msg'; msg.textContent = '👀 카드를 잘 기억해요!';
      wrap.appendChild(grid); wrap.appendChild(msg);
      var picks = shuffle(SYMBOLS.map(function (s, i) { return i; })).slice(0, PAIRS);
      var deck = shuffle(picks.concat(picks));
      deck.forEach(function (si, i) {
        var b = document.createElement('button');
        b.type = 'button'; b.className = 'mc-card open'; b.setAttribute('data-i', i); b.setAttribute('aria-label', '카드');
        var inner = document.createElement('span'); inner.className = 'mc-inner';
        var back = document.createElement('span'); back.className = 'mc-face mc-back';
        var front = document.createElement('span'); front.className = 'mc-face mc-front'; front.textContent = SYMBOLS[si];
        front.style.background = COLORS[si];
        inner.appendChild(back); inner.appendChild(front); b.appendChild(inner);
        grid.appendChild(b);
        cards.push({ el: b, sym: si, open: true, done: false });
      });
      ctx.root.appendChild(wrap);
      on(grid, 'pointerdown', onDown);
      on(wrap, 'contextmenu', function (e) { e.preventDefault(); });
      layout();
      ctx.onResize(layout);
      if (PEEK <= 0) { phase = 'play'; cards.forEach(function (c) { setOpen(c, false); }); msg.textContent = '같은 그림 두 장을 찾아요!'; }
      ctx.hud({ score: 0, time: TIME, text: '짝 0/' + PAIRS });
      if (DEBUG) window.__memoryCardsDebug = debugInfo;
    },
    start: function () { stopLoop = ctx.loop(update); },
    pause: function () { },
    resume: function () { },
    end: function () { ended = true; if (stopLoop) { stopLoop(); stopLoop = null; } },
    submit: function () { return { score: Math.round(score()), matched: matched, misses: misses }; },
    destroy: function () {
      destroyed = true;
      if (DEBUG && window.__memoryCardsDebug === debugInfo) { try { delete window.__memoryCardsDebug; } catch (e) { window.__memoryCardsDebug = undefined; } }
      if (stopLoop) { stopLoop(); stopLoop = null; }
      listeners.forEach(function (l) { l[0].removeEventListener(l[1], l[2], l[3]); });
      listeners = [];
      if (wrap) wrap.remove();
      wrap = grid = msg = null; cards = []; first = second = hintCard = null;
    }
  };
});
