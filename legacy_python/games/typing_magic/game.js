/* 크리스마스 타자 마법
 * 입력 방식 input_mode: 0 = 키보드, 1 = 글자 블록 누르기(시스템 키보드 없음)
 * allow_blocks=1 (키보드 단계): 크게 보이는 [🧩 글자 블록으로 하기] 버튼 → 언제든 글자 블록으로 바꿀 수 있다(되돌리기 없음).
 * picture=1: 낱말 그림(이모지, words.json 의 pictures)을 낱말 위에 크게 보여 준다.
 * word_level 1~6: words.json 의 lv1~lv6 목록(그림 낱말 / 낱말 / 짧은 말 / 문장 / 조금 긴 문장 / 긴 문장·속담)
 *
 * 점수(두 방식 공통, 0~1000):
 *   낱말 점수 = 정확도 × (100 + 50 × 속도계수)            (최대 150)
 *   최종 점수 = 1000 × (낱말 점수 합) / (150 × 낱말 개수)
 *   속도계수 = (기준 시간 − 걸린 시간) / (기준 시간 − 빠른 시간), 0~1
 *     빠른 시간 = 0.35 × 글자 수 + 0.5,  기준 시간 = par_sec_per_char × 글자 수 + 2  (글자 수는 띄어쓰기 제외)
 *   [키보드] 정확도 = 1 − 레벤슈타인 거리 / 긴 쪽 글자 수 (공백 제외, NFC 정규화). 조합(IME) 중에는 판정하지 않는다.
 *   [글자 블록] 정확도 = max(0.4, 1 − 0.2 × 실수). 낱말을 끝까지 만들면 다음 낱말로. 3번 틀리면 다음 글자가 반짝인다.
 *   → 키보드 단계에서 글자 블록으로 바꿔도 같은 기준(같은 별 기준)으로 점수를 매긴다. 바꾸는 순간의 낱말은 시간이 이어진다.
 * ctx.bigTouch(lv1·보조 모드): 모든 버튼 64px 이상.
 */
XmasGame.define(function (ctx) {
  'use strict';
  var S = ctx.settings || {};
  var K = Math.max(1, Math.min(15, Math.round(+S.word_count || 8)));
  var T = Math.max(10, +S.time_limit || 120);
  var LEVEL = Math.max(1, Math.min(6, Math.round(+S.word_level || 1)));
  var PAR = Math.max(0.5, +S.par_sec_per_char || 2);
  var START_BLOCKS = Math.round(+S.input_mode || 0) === 1;
  var ALLOW_BLOCKS = !START_BLOCKS && Math.round(+S.allow_blocks || 0) === 1;
  var PICTURE = Math.round(+S.picture || 0) === 1;
  var BIG = !!ctx.bigTouch;    // 하네스 등에서 없으면 false
  var NEXT_DELAY = 0.7;        // 블록 모드: 낱말 완성 후 다음 낱말까지(초)
  var HELP_AFTER = 3;          // 블록 모드: 이만큼 틀리면 다음 글자를 반짝여 알려 줌

  var BLOCKS = START_BLOCKS, switched = false;
  // 블록 모드 상태
  var blocksEl = null, slotsEl = null, bPos = 0, bMist = 0, nextAt = -1, bDone = false;

  var wrap, topL, topR, card, labelEl, picEl, wordEl, form, input, okBtn, fb, deco, startBox, startBtn, switchBtn, switchBtn2;
  var listeners = [], words = [], pictures = {}, idx = -1, shownAt = 0, started = false, ended = false, stopLoop = null;
  var composing = false, pendingSubmit = false, judging = false;
  var total = 0, correct = 0, answered = 0, accSum = 0, lastSec = -1, fbTimer = 0;

  function on(el, ev, fn, opt) { el.addEventListener(ev, fn, opt); listeners.push([el, ev, fn, opt]); }
  function mk(tag, cls, txt) { var e = document.createElement(tag); if (cls) e.className = cls; if (txt != null) e.textContent = txt; return e; }

  /* ---------- 문자열 비교 ---------- */
  function norm(s) { return String(s || '').normalize('NFC').replace(/\s+/g, ' ').trim(); }
  function compact(s) { return norm(s).replace(/\s/g, ''); }
  function lev(a, b) {
    a = Array.from(a); b = Array.from(b);
    var m = a.length, n = b.length, prev = [], cur = [], i, j;
    for (j = 0; j <= n; j++) prev[j] = j;
    for (i = 1; i <= m; i++) {
      cur = [i];
      for (j = 1; j <= n; j++) cur[j] = Math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1));
      prev = cur;
    }
    return prev[n];
  }
  function similarity(typed, target) {
    var a = compact(typed), b = compact(target);
    var L = Math.max(Array.from(a).length, Array.from(b).length);
    if (!L) return 1;
    return Math.max(0, 1 - lev(a, b) / L);
  }
  function speedFactor(target, t) {
    var n = Array.from(compact(target)).length;
    var fast = 0.35 * n + 0.5, par = Math.max(fast + 1, PAR * n + 2);
    return Math.max(0, Math.min(1, (par - t) / (par - fast)));
  }

  /* ---------- 진행 ---------- */
  function shuffle(arr) {
    for (var i = arr.length - 1; i > 0; i--) { var j = Math.floor(Math.random() * (i + 1)); var t = arr[i]; arr[i] = arr[j]; arr[j] = t; }
    return arr;
  }
  function showWordText(w) {
    wordEl.textContent = w;
    var n = Array.from(w).length;
    wordEl.classList.toggle('long', n > 7);
    wordEl.classList.toggle('xlong', n > 14);
    var p = PICTURE ? pictures[w] : '';
    picEl.textContent = p || '';
    picEl.hidden = !p;
    topL.textContent = '낱말 ' + (idx + 1) + ' / ' + K;
  }
  function showWord() {
    showWordText(words[idx]);
    input.value = '';
    shownAt = ctx.elapsed();
  }

  function begin() {
    if (started || ended || BLOCKS) return;
    started = true;
    startBox.hidden = true;
    input.disabled = false; okBtn.disabled = false;
    idx = 0; showWord();
    // 사용자 터치 안에서 포커스 → iOS 에서도 키보드가 열린다
    try { input.focus({ preventScroll: true }); } catch (e) { input.focus(); }
    keepVisible();
  }

  function addWord(acc, sf, exact) {
    var ws = acc * (100 + 50 * sf);
    total += ws; answered++; accSum += acc;
    if (exact) correct++;
    ctx.hud({ score: score() });
    return ws;
  }

  function submitWord() {
    pendingSubmit = false;
    if (BLOCKS || !started || ended || judging || idx < 0 || idx >= K || ctx.isPaused()) return;
    var typed = norm(input.value);
    if (!typed) { setFb('먼저 낱말을 써 주세요 ✍️', 'mid'); refocus(); return; }
    judging = true;
    var target = words[idx];
    var acc = similarity(typed, target);
    var sf = speedFactor(target, Math.max(0, ctx.elapsed() - shownAt));
    var exact = compact(typed) === compact(target);
    var ws = addWord(acc, sf, exact);
    if (exact) { setFb(sf > 0.5 ? '번개처럼 정확해요! ⚡ +' + Math.round(ws) : '정확해요! ✨ +' + Math.round(ws), 'good'); sparkle(sf > 0.5 ? 6 : 4); ctx.vibrate(20); }
    else if (acc >= 0.6) setFb('아깝다! 정확도 ' + Math.round(acc * 100) + '% (정답: ' + target + ')', 'mid');
    else setFb('정답은 「' + target + '」 였어요', 'bad');
    clearInput();
    idx++;
    judging = false;
    if (idx >= K) { finish(); return; }
    showWord();
  }

  function clearInput() {
    if (composing) {
      // 조합 중에 값을 지우면 일부 안드로이드 키보드가 이전 글자를 되살린다 → 잠깐 blur 후 다시 포커스
      composing = false;
      input.blur(); input.value = '';
      try { input.focus({ preventScroll: true }); } catch (e) { input.focus(); }
    } else input.value = '';
  }
  function refocus() { if (document.activeElement !== input) { try { input.focus({ preventScroll: true }); } catch (e) { input.focus(); } } }

  function score() { return Math.max(0, Math.min(1000, Math.round(1000 * total / (150 * K)))); }

  function finish() {
    if (ended) return;
    if (input) { input.disabled = true; okBtn.disabled = true; try { input.blur(); } catch (e) { /* 무시 */ } }
    if (blocksEl) Array.prototype.forEach.call(blocksEl.children, function (b) { b.disabled = true; });
    setFb(answered >= K ? '마법 완성! 🎄✨' : '시간이 끝났어요!', 'good');
    ctx.complete();
  }

  function setFb(t, cls) { fb.textContent = t; fb.className = 'tm-fb ' + (cls || ''); fbTimer = ctx.elapsed() + 2.5; }

  function sparkle(n) {
    if (ctx.lowFx || !deco || !wrap || wrap.classList.contains('kb')) return;
    var items = ['✨', '⭐', '❄️', '🎁'];
    for (var i = 0; i < n; i++) {
      var s = mk('span', 'tm-spark', items[i % items.length]);
      s.style.left = (15 + Math.random() * 70) + '%'; s.style.top = (30 + Math.random() * 40) + '%';
      deco.appendChild(s);
    }
    // 오래된 반짝이 정리 (타이머 없이 다음 정답 때 제거)
    while (deco.querySelectorAll('.tm-spark').length > 12) deco.querySelector('.tm-spark').remove();
  }

  /* ---------- 글자 블록 모드 ---------- */
  function syl(w) { return Array.from(compact(w)); }
  // 헷갈리는 글자: 받침이나 모음을 살짝 바꾼 글자(예: 산→상, 선)
  var VOW_SIM = { 0: [4, 2], 4: [0, 6], 8: [13, 12], 13: [8, 18], 18: [13, 20], 20: [18, 1], 1: [5, 0], 5: [1, 4], 2: [0], 6: [4], 12: [8], 17: [13] };
  var JONG_SIM = { 0: [4, 8], 4: [21, 0], 21: [4, 0], 8: [16, 0], 16: [8, 0], 1: [21, 0], 19: [0, 1], 7: [19, 0], 17: [16, 0] };
  function confusable(ch) {
    var c = ch.charCodeAt(0) - 0xAC00;
    if (c < 0 || c > 11171) return [];
    var cho = Math.floor(c / 588), jung = Math.floor((c % 588) / 28), jong = c % 28, out = [];
    (JONG_SIM[jong] || [0]).forEach(function (j) { out.push(String.fromCharCode(0xAC00 + cho * 588 + jung * 28 + j)); });
    (VOW_SIM[jung] || []).forEach(function (v) { out.push(String.fromCharCode(0xAC00 + cho * 588 + v * 28 + jong)); });
    return out;
  }
  function extrasFor(word, n) {
    var t = syl(word), cand = [];
    t.forEach(function (ch) { cand = cand.concat(confusable(ch)); });
    cand = shuffle(cand.filter(function (x, i) { return t.indexOf(x) < 0 && cand.indexOf(x) === i; }));
    var out = cand.slice(0, n);
    // 모자라면 다른 낱말의 글자로 채운다
    var others = shuffle([].concat.apply([], words.map(syl)));
    for (var i = 0; i < others.length && out.length < n; i++) if (t.indexOf(others[i]) < 0 && out.indexOf(others[i]) < 0) out.push(others[i]);
    return out;
  }
  function showBlocks(keepTime) {
    var w = words[idx], t = syl(w);
    showWordText(w);
    bPos = 0; bMist = 0; bDone = false;
    slotsEl.textContent = '';
    t.forEach(function () { slotsEl.appendChild(mk('span', 'tm-slot', '')); });
    slotsEl.classList.toggle('many', t.length > 6);
    blocksEl.textContent = '';
    var all = shuffle(t.concat(extrasFor(w, 2)));
    blocksEl.style.setProperty('--cols', all.length <= 4 ? 2 : all.length <= 9 ? 3 : 4);
    all.forEach(function (ch) {
      var b = mk('button', 'tm-block', ch); b.type = 'button';
      b.setAttribute('aria-label', '글자 ' + ch);
      blocksEl.appendChild(b);
    });
    if (!keepTime) shownAt = ctx.elapsed();
  }
  function onBlockDown(e) {
    var b = e.target.closest ? e.target.closest('.tm-block') : null;
    if (!b || !blocksEl.contains(b)) return;
    e.preventDefault();
    if (!BLOCKS || !started || ended || bDone || b.disabled || ctx.isPaused() || idx < 0 || idx >= K) return;
    var t = syl(words[idx]);
    if (b.textContent === t[bPos]) {
      b.disabled = true; b.classList.add('used'); b.classList.remove('help');
      slotsEl.children[bPos].textContent = b.textContent; slotsEl.children[bPos].classList.add('on');
      bPos++; ctx.vibrate(15);
      if (bPos >= t.length) wordDone();
      else if (bMist >= HELP_AFTER) helpNext();
    } else {
      bMist++;
      b.classList.remove('shake'); void b.offsetWidth; b.classList.add('shake');
      ctx.vibrate([40, 30, 40]);
      setFb(bMist >= HELP_AFTER ? '반짝이는 글자를 눌러 봐요 ✨' : '앗! 낱말을 다시 보고 차례대로 눌러요', 'mid');
      if (bMist >= HELP_AFTER) helpNext();
    }
  }
  function helpNext() {
    var t = syl(words[idx]);
    Array.prototype.some.call(blocksEl.children, function (b) {
      if (!b.disabled && b.textContent === t[bPos]) { b.classList.add('help'); return true; }
      return false;
    });
  }
  function wordDone() {
    bDone = true;
    var acc = Math.max(0.4, 1 - 0.2 * bMist);
    var sf = speedFactor(words[idx], Math.max(0, ctx.elapsed() - shownAt));
    var ws = addWord(acc, sf, bMist === 0);
    setFb(bMist === 0 ? '완벽해요! ✨ +' + Math.round(ws) : '잘했어요! 🎄 +' + Math.round(ws), 'good');
    sparkle(bMist === 0 ? 6 : 4);
    topR.textContent = '맞힌 낱말 ' + correct;
    idx++;
    if (idx >= K) { finish(); return; }
    nextAt = ctx.elapsed() + NEXT_DELAY;
  }
  function onBlockEnd(e) { if (e.target && e.target.classList) e.target.classList.remove('shake'); }

  /* 키보드 → 글자 블록 (allow_blocks). 지금 낱말은 처음부터 블록으로, 걸린 시간은 이어서 잰다. */
  function switchToBlocks() {
    if (BLOCKS || ended || ctx.isPaused()) return;
    BLOCKS = true; switched = true;
    pendingSubmit = false; composing = false;
    if (input) { input.value = ''; input.disabled = true; okBtn.disabled = true; try { input.blur(); } catch (e) { /* 무시 */ } }
    if (form) form.hidden = true;
    if (startBox) startBox.hidden = true;
    if (switchBtn) switchBtn.hidden = true;
    wrap.classList.remove('kb'); wrap.classList.add('blocks');
    labelEl.textContent = '🪄 이 낱말을 글자 블록으로 만들어요';
    buildBlocksUI();
    card.appendChild(slotsEl);
    wrap.insertBefore(blocksEl, deco);
    var keep = started && idx >= 0;
    started = true;
    if (idx < 0) idx = 0;
    showBlocks(keep);
    setFb('글자 블록을 차례대로 눌러요 👆', 'mid');
  }

  /* ---------- 입력 이벤트 ---------- */
  function onCompStart() { composing = true; }
  function onCompEnd() {
    composing = false;
    if (pendingSubmit) { setTimeout0(submitWord); return; }
    autoCheck();
  }
  function onInput(e) {
    if (e && e.isComposing) return;
    if (!composing) autoCheck();
  }
  function autoCheck() {
    // 조합이 끝났고 정확히 같으면 바로 다음 낱말로
    if (BLOCKS || !started || ended || idx < 0 || idx >= K) return;
    if (compact(input.value) === compact(words[idx]) && compact(input.value)) submitWord();
  }
  function onKeyDown(e) {
    if (e.key === 'Enter' || e.keyCode === 13) {
      e.preventDefault();
      if (e.isComposing || composing) { pendingSubmit = true; return; }
      submitWord();
    }
  }
  function onFormSubmit(e) {
    e.preventDefault();
    if (composing) { pendingSubmit = true; return; }
    submitWord();
  }
  function onOkDown(e) { e.preventDefault(); } // 포커스가 입력칸에 남아 키보드가 닫히지 않게
  function onOkClick(e) { e.preventDefault(); submitWord(); }
  var t0id = 0;
  function setTimeout0(fn) { clearTimeout(t0id); t0id = setTimeout(fn, 0); }

  function onWrapDown(e) {
    var tg = e.target;
    if (input && !BLOCKS && (tg === input || tg === okBtn || tg === startBtn)) return;
    if (tg === startBtn) return;
    e.preventDefault(); // 게임 영역의 길게 누르기·확대 방지 (입력칸은 제외)
  }

  /* ---------- 키보드가 입력칸을 가리지 않게 ---------- */
  function keepVisible() {
    if (!wrap || !input || BLOCKS) return;
    var vv = window.visualViewport;
    var vh = vv ? vv.height : window.innerHeight;
    var kb = document.activeElement === input && vh < window.innerHeight * 0.8;
    wrap.classList.toggle('kb', kb || wrap.clientHeight < 360);
    var r = input.getBoundingClientRect();
    var top = vv ? vv.offsetTop : 0;
    if (r.bottom > top + vh - 8 || r.top < top) {
      try { input.scrollIntoView({ block: 'center' }); } catch (e) { /* 무시 */ }
    }
  }

  function tick() {
    var now = ctx.elapsed();
    var left = T - now, sec = Math.ceil(Math.max(0, left));
    if (sec !== lastSec) { lastSec = sec; ctx.hud({ time: left }); if (!BLOCKS) topR.textContent = '맞힌 낱말 ' + correct; }
    if (BLOCKS && nextAt >= 0 && now >= nextAt && !ended) { nextAt = -1; showBlocks(false); }
    if (fbTimer && now > fbTimer) { fbTimer = 0; if (!ended) { fb.textContent = ''; fb.className = 'tm-fb'; } }
    if (left <= 0 && !ended) finish();
  }

  function makeSwitchBtn() {
    var b = mk('button', 'tm-switch', '🧩 글자 블록으로 하기'); b.type = 'button';
    on(b, 'click', function (e) { e.preventDefault(); switchToBlocks(); });
    return b;
  }

  function buildKeyboardUI() {
    form = mk('form', 'tm-form'); form.setAttribute('autocomplete', 'off'); form.setAttribute('action', '#');
    input = mk('input', 'tm-input');
    input.type = 'text';
    input.setAttribute('autocomplete', 'off'); input.setAttribute('autocapitalize', 'off'); input.setAttribute('autocorrect', 'off');
    input.setAttribute('spellcheck', 'false'); input.spellcheck = false;
    input.setAttribute('enterkeyhint', 'done'); input.setAttribute('inputmode', 'text'); input.setAttribute('lang', 'ko');
    input.setAttribute('aria-label', '낱말 입력칸'); input.placeholder = '여기에 써요';
    input.maxLength = 60; input.disabled = true;
    okBtn = mk('button', 'tm-ok', '확인'); okBtn.type = 'submit'; okBtn.disabled = true;
    form.appendChild(input); form.appendChild(okBtn);
    startBox = mk('div', 'tm-start');
    startBox.appendChild(mk('p', '', '낱말을 보고 휴대폰 키보드로 똑같이 써요.\n정확하고 빠를수록 마법이 강해져요!'));
    startBtn = mk('button', 'tm-go', '✨ 마법 시작!'); startBtn.type = 'button'; startBtn.disabled = true;
    startBox.appendChild(startBtn);
    startBox.querySelector('p').style.whiteSpace = 'pre-line';
    if (ALLOW_BLOCKS) {
      switchBtn2 = makeSwitchBtn(); switchBtn2.disabled = true;
      startBox.appendChild(switchBtn2);
      switchBtn = makeSwitchBtn();
    }

    on(input, 'compositionstart', onCompStart);
    on(input, 'compositionend', onCompEnd);
    on(input, 'input', onInput);
    on(input, 'keydown', onKeyDown);
    on(input, 'focus', function () { setTimeout0(keepVisible); });
    on(input, 'blur', function () { setTimeout0(keepVisible); });
    on(form, 'submit', onFormSubmit);
    on(okBtn, 'pointerdown', onOkDown);
    on(okBtn, 'mousedown', onOkDown);
    on(okBtn, 'click', onOkClick);
    on(startBtn, 'click', function (e) { e.preventDefault(); begin(); });
    if (window.visualViewport) {
      on(window.visualViewport, 'resize', keepVisible);
      on(window.visualViewport, 'scroll', keepVisible);
    }
    on(window, 'resize', keepVisible);
  }

  function buildBlocksUI() {
    if (blocksEl) return;
    // 입력칸(<input>)을 만들지 않으므로(또는 숨기므로) 시스템 키보드가 열리지 않는다
    slotsEl = mk('div', 'tm-slots');
    blocksEl = mk('div', 'tm-blocks');
    on(blocksEl, 'pointerdown', onBlockDown);
    on(blocksEl, 'animationend', onBlockEnd);
  }

  function pickWords(data) {
    data = data || {};
    pictures = data.pictures || {};
    var list = (data['lv' + LEVEL] || data.lv1 || []).map(norm).filter(Boolean);
    if (START_BLOCKS) {
      // 블록 모드: 블록이 너무 많아지지 않게 8글자 이하
      var f = list.filter(function (w) { return syl(w).length <= 8; });
      if (f.length >= Math.min(K, 4)) list = f;
    }
    if (PICTURE) {
      var p = list.filter(function (w) { return !!pictures[w]; });
      if (p.length >= Math.min(K, 4)) list = p;
    }
    if (!list.length) list = ['산타', '선물', '트리'];
    var pool = [];
    while (pool.length < K) pool = pool.concat(shuffle(list.slice()));
    words = pool.slice(0, K);
  }

  return {
    load: function () {
      wrap = mk('div', 'g-typing-magic' + (BLOCKS ? ' blocks' : '') + (BIG ? ' tm-big' : ''));
      var top = mk('div', 'tm-top'); topL = mk('span', '', '낱말 0 / ' + K); topR = mk('span', '', '맞힌 낱말 0');
      top.appendChild(topL); top.appendChild(topR);
      card = mk('div', 'tm-card');
      labelEl = mk('div', 'tm-label', BLOCKS ? '🪄 이 낱말을 글자 블록으로 만들어요' : '🪄 이 낱말을 똑같이 써요');
      card.appendChild(labelEl);
      picEl = mk('div', 'tm-pic', ''); picEl.hidden = true; picEl.setAttribute('aria-hidden', 'true');
      card.appendChild(picEl);
      wordEl = mk('div', 'tm-word', '🎄');
      card.appendChild(wordEl);
      fb = mk('div', 'tm-fb'); fb.setAttribute('aria-live', 'polite');
      deco = mk('div', 'tm-deco', '🎄');
      wrap.appendChild(top); wrap.appendChild(card);
      if (BLOCKS) {
        buildBlocksUI();
        card.appendChild(slotsEl);
        wrap.appendChild(fb); wrap.appendChild(blocksEl); wrap.appendChild(deco);
      } else {
        buildKeyboardUI();
        wrap.appendChild(form); wrap.appendChild(fb);
        if (switchBtn) wrap.appendChild(switchBtn);
        wrap.appendChild(deco); wrap.appendChild(startBox);
      }
      ctx.root.appendChild(wrap);
      on(wrap, 'pointerdown', onWrapDown);
      on(wrap, 'contextmenu', function (e) { if (!input || e.target !== input) e.preventDefault(); });
      ctx.hud({ score: 0, time: T, text: '' });

      if (/(\?|&)debug=1(&|$)/.test(location.search)) {
        window.__typingDebug = function () {
          return { mode: BLOCKS ? 'blocks' : 'keyboard', switched: switched, allowBlocks: ALLOW_BLOCKS, picture: PICTURE, big: BIG,
            idx: idx, K: K, word: words[idx] || null, pic: (PICTURE && pictures[words[idx]]) || '', pos: bPos, mistakes: bMist,
            score: score(), total: total, answered: answered, hasInput: !!input };
        };
      }
      return fetch(ctx.asset('words.json')).then(function (r) {
        if (!r.ok) throw new Error('words.json ' + r.status);
        return r.json();
      }).then(pickWords);
    },
    start: function () {
      stopLoop = ctx.loop(tick);
      if (BLOCKS) { started = true; idx = 0; showBlocks(false); }
      else { startBtn.disabled = false; if (switchBtn2) switchBtn2.disabled = false; }
    },
    pause: function () {
      pendingSubmit = false;
      if (input) { try { input.blur(); } catch (e) { /* 무시 */ } }
    },
    resume: function () {
      if (started && !ended && !BLOCKS) setFb('입력칸을 눌러 계속 써요 ✍️', 'mid');
    },
    end: function () {
      ended = true;
      if (stopLoop) { stopLoop(); stopLoop = null; }
      clearTimeout(t0id);
      if (input) { input.disabled = true; try { input.blur(); } catch (e) { /* 무시 */ } }
    },
    submit: function () {
      return {
        score: score(),
        correct: correct,
        answered: answered,
        accuracy: answered ? Math.round(100 * accSum / answered) : 0
      };
    },
    destroy: function () {
      if (stopLoop) { stopLoop(); stopLoop = null; }
      clearTimeout(t0id);
      listeners.forEach(function (l) { l[0].removeEventListener(l[1], l[2], l[3]); });
      listeners = [];
      if (wrap) wrap.remove();
      wrap = input = okBtn = form = deco = startBox = startBtn = switchBtn = switchBtn2 = blocksEl = slotsEl = picEl = labelEl = card = null;
      if (window.__typingDebug) { try { delete window.__typingDebug; } catch (e) { window.__typingDebug = undefined; } }
    }
  };
});
