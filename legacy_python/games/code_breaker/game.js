/* 마법의 암호 해독 (code_breaker)
 * 객관식(버튼) / 숫자(화면 숫자판) / 글자(실제 입력칸) 문제를 차례로 푼다.
 * level 1~6 = 단계(lv1 초1~2 … lv6 고2~3)별 문제 종류 (아래 '문제 만들기' 참고), questions.json 도 "1"~"6".
 * word_choice=1 이면 글자 문제(수수께끼·글자 순서)도 보기 4개 중에서 골라요 → 휴대폰 글자판이 뜨지 않음(lv1·lv2).
 * 점수: 정답 1문제당 100점 + 빠르기 보너스 최대 50점 (문제당 최대 150점).
 *       보너스 = 50 × (16 − 걸린 초) / 12 (4초 이하 50, 16초 이상 0. 숫자판 +2초, 글자 입력 +6초 여유) */
XmasGame.define(function (ctx) {
  'use strict';
  var S = ctx.settings || {};
  var COUNT = clampInt(S.question_count, 3, 20, 6);
  var TIME_LIMIT = clampInt(S.time_limit, 60, 600, 180);
  var LV_NUM = levelNum();
  var LEVEL = clampInt(S.level, 1, 6, LV_NUM);
  var WORD_CHOICE = clampInt(S.word_choice, 0, 1, LEVEL <= 2 ? 1 : 0) === 1;
  var BIG = !!ctx.bigTouch;          // lv1·보조 모드: 모든 누르는 곳 64px 이상 (하네스 등에서 없으면 false)
  var LOCK_SEC = 0.5, FB_OK_SEC = 0.9, FB_BAD_SEC = 1.6;
  var BASE_PTS = 100, BONUS_MAX = 50, BONUS_FULL = 4, BONUS_ZERO = 16;   // 4초 안에 맞히면 +50, 16초부터 +0
  var EXTRA_TIME = { choice: 0, number: 2, text: 6 };   // 입력이 오래 걸리는 문제는 보너스 시간을 더 준다

  var root, elProg, elTitle, elText, elVisual, elAnswer, elFb, elFbIcon, elFbText;
  var questions = [], qi = -1, cur = null, qStart = 0, locked = true, ended = false, started = false;
  var score = 0, correct = 0, answered = 0;
  var stopLoop = null, jobs = [];
  var onWinResize = function () { if (root && cur) fitCard(); };
  var padValue = '', padDisplay = null;
  var input = null, composing = false, pendingJudge = false, judgeFallback = 0;
  var debug = /[?&]debug=1/.test(location.search);

  function clampInt(v, lo, hi, d) { v = parseInt(v, 10); if (isNaN(v)) v = d; return Math.max(lo, Math.min(hi, v)); }
  function levelNum() {                       // ctx.levelNum(1~6). 없으면 'lvN' 에서 읽고, 그래도 없으면 1
    var n = parseInt(ctx.levelNum, 10);
    if (!(n >= 1 && n <= 6)) { var m = /^lv([1-6])$/.exec(String(ctx.difficulty || '')); n = m ? +m[1] : 1; }
    return n;
  }
  function ri(a, b) { return a + Math.floor(Math.random() * (b - a + 1)); }
  function shuffle(a) { for (var i = a.length - 1; i > 0; i--) { var j = Math.floor(Math.random() * (i + 1)); var t = a[i]; a[i] = a[j]; a[j] = t; } return a; }
  function el(tag, cls, text) { var e = document.createElement(tag); if (cls) e.className = cls; if (text !== undefined) e.textContent = text; return e; }
  function norm(s) { return String(s || '').normalize('NFC').trim().replace(/\s+/g, '').toLowerCase(); }

  /* 일시정지에 맞춰 멈추는 지연 실행 (ctx.loop 기반) */
  function after(sec, fn) { jobs.push({ t: sec, fn: fn }); }
  function tick(dt) {
    if (ended) return;
    for (var i = 0; i < jobs.length; i++) {
      jobs[i].t -= dt;
      if (jobs[i].t <= 0) { var f = jobs[i].fn; jobs.splice(i, 1); i--; f(); if (ended) return; }
    }
    var left = TIME_LIMIT - ctx.elapsed();
    ctx.hud({ time: left });
    if (left <= 0) finish();
  }

  /* ---------------- 문제 만들기 (단계 1~6) ----------------
   * 1 초1~2: 합이 10 이하인 덧셈, +1·+2 규칙, 글자 문제는 보기 4개
   * 2 초3~4: 20 이하 덧셈·뺄셈, 글자 문제는 보기 4개
   * 3 초5~6: 곱셈구구, 글자 문제는 글자판 입력
   * 4 중1~2: 혼합 계산(계산 순서), ×2 규칙
   * 5 중3·고1: 제곱수, 피보나치형 수열
   * 6 고2~3: 세 항 계산, 복합 규칙(×2+1, 번갈아) */
  var SYM = ['🎄', '⭐', '🔔', '🎁', '⛄', '🧦', '🍪', '🦌'];
  function distinct(n, lo, hi) { var p = []; for (var i = lo; i <= hi; i++) p.push(i); return shuffle(p).slice(0, n); }
  function legend(s, d) { return s.map(function (x, i) { return x + '=' + d[i]; }).join('  '); }
  function choicesAround(ans, step) {
    var set = [ans], c = [ans + step, ans - step, ans + 1, ans - 1, ans + 2 * step, ans + 2, ans + 3];
    for (var i = 0; i < c.length && set.length < 4; i++) if (c[i] >= 0 && set.indexOf(c[i]) < 0) set.push(c[i]);
    var ch = shuffle(set.map(String));
    return { choices: ch, answer: ch.indexOf(String(ans)) };
  }
  function numQ(title, q, lines, ans, calc) { return { type: 'number', title: title, q: q, lines: lines, answer: String(ans), calc: calc || null }; }

  /* 계산 암호 (단계별 계산 종류) */
  function genCalc(L) {
    var a, b, c, d;
    if (L === 1) { a = ri(1, 8); b = ri(1, 10 - a); return numQ('덧셈 암호', '금고 숫자는 두 수를 더한 수예요!', [a + ' + ' + b + '  =  ?'], a + b, a + '+' + b); }
    if (L === 2) {
      if (Math.random() < 0.5) { a = ri(6, 13); b = ri(2, 20 - a); return numQ('덧셈 암호', '금고 숫자를 계산해요!', [a + ' + ' + b + '  =  ?'], a + b, a + '+' + b); }
      a = ri(11, 20); b = ri(2, a - 1); return numQ('뺄셈 암호', '금고 숫자를 계산해요!', [a + ' − ' + b + '  =  ?'], a - b, a + '-' + b);
    }
    if (L === 3) { a = ri(2, 9); b = ri(2, 9); return numQ('곱셈 암호', '구구단으로 금고 숫자를 구해요!', [a + ' × ' + b + '  =  ?'], a * b, a + '*' + b); }
    if (L === 4) {
      a = ri(2, 9); b = ri(2, 9); c = ri(2, 9);
      var k = ri(0, 2);
      if (k === 0) return numQ('계산 순서 암호', '곱셈을 먼저 해요!', [a + ' + ' + b + ' × ' + c + '  =  ?'], a + b * c);
      if (k === 1) return numQ('계산 순서 암호', '괄호 안을 먼저 해요!', ['(' + a + ' + ' + b + ') × ' + c + '  =  ?'], (a + b) * c);
      d = a * b; c = ri(1, d - 1);
      return numQ('계산 순서 암호', '곱셈을 먼저 해요!', [a + ' × ' + b + ' − ' + c + '  =  ?'], d - c);
    }
    if (L === 5) {
      a = ri(3, 12); b = ri(1, 20);
      if (Math.random() < 0.5) return numQ('제곱 암호', '제곱은 같은 수를 두 번 곱해요. (5² = 5 × 5)', [a + '² + ' + b + '  =  ?'], a * a + b);
      b = ri(1, a - 1);
      return numQ('제곱 암호', '제곱은 같은 수를 두 번 곱해요. (5² = 5 × 5)', [a + '² − ' + b + '²  =  ?'], a * a - b * b);
    }
    a = ri(3, 9); b = ri(3, 9); c = ri(2, 9); d = ri(2, 9);
    var m = ri(0, 2);
    if (m === 0 && a * b > c * d) return numQ('세 항 암호', '계산 순서를 지켜서 금고 숫자를 구해요!', [a + ' × ' + b + ' − ' + c + ' × ' + d + '  =  ?'], a * b - c * d);
    if (m === 1) return numQ('세 항 암호', '계산 순서를 지켜서 금고 숫자를 구해요!', ['(' + a + ' + ' + b + ') × ' + c + ' − ' + d + '  =  ?'], (a + b) * c - d);
    return numQ('세 항 암호', '계산 순서를 지켜서 금고 숫자를 구해요!', [(a * c) + ' ÷ ' + c + ' + ' + b + ' × ' + d + '  =  ?'], a + b * d);
  }

  /* 그림 암호: 그림 = 숫자 표를 보고 계산 */
  function genSymbol(L) {
    var s = shuffle(SYM.slice()), d, a, b, c;
    if (L === 1) {
      d = [ri(1, 5), ri(1, 5)]; while (d[1] === d[0]) d[1] = ri(1, 5);
      a = ri(0, 1); b = ri(0, 1);
      return numQ('그림 암호', '그림을 숫자로 바꿔서 더해요!', [legend(s.slice(0, 2), d), s[a] + ' + ' + s[b] + '  =  ?'], d[a] + d[b], d[a] + '+' + d[b]);
    }
    if (L === 2) {
      d = distinct(2, 2, 9); c = ri(1, 9); while (d.indexOf(c) >= 0 || c > d[0] + d[1]) c = ri(1, 9); d.push(c);   // 답은 0~16
      return numQ('그림 암호', '그림을 숫자로 바꿔서 계산해요!', [legend(s.slice(0, 3), d), s[0] + ' + ' + s[1] + ' − ' + s[2] + '  =  ?'], d[0] + d[1] - d[2]);
    }
    if (L === 3) {
      d = distinct(2, 2, 9);
      return numQ('그림 곱셈 암호', '그림을 숫자로 바꿔서 곱해요!', [legend(s.slice(0, 2), d), s[0] + ' × ' + s[1] + '  =  ?'], d[0] * d[1]);
    }
    if (L === 4) {
      d = distinct(3, 2, 9);
      return numQ('그림 계산 암호', '계산 순서를 지켜요! (곱셈 먼저)', [legend(s.slice(0, 3), d), s[0] + ' + ' + s[1] + ' × ' + s[2] + '  =  ?'], d[0] + d[1] * d[2]);
    }
    d = distinct(3, 2, 9);
    if (L === 5) {
      return numQ('그림 방정식', '식을 보고 ' + s[2] + ' 가 나타내는 숫자를 찾아요!',
        [s[0] + ' + ' + s[0] + ' = ' + (2 * d[0]), s[0] + ' + ' + s[1] + ' = ' + (d[0] + d[1]), s[1] + ' + ' + s[2] + ' = ' + (d[1] + d[2]), s[2] + '  =  ?'], d[2]);
    }
    return numQ('그림 방정식', '식을 보고 ' + s[2] + ' 가 나타내는 숫자를 찾아요!',
      [s[0] + ' × ' + s[0] + ' = ' + (d[0] * d[0]), s[0] + ' × ' + s[1] + ' = ' + (d[0] * d[1]), s[1] + ' + ' + s[2] + ' × ' + s[2] + ' = ' + (d[1] + d[2] * d[2]), s[2] + '  =  ?'], d[2]);
  }

  function shiftDigits(arr, k) { return arr.map(function (x) { return ((x + k) % 10 + 10) % 10; }); }
  function genCaesar(L) {
    var plain, k, cipher;
    if (L <= 3) {
      k = ri(1, 3); plain = [ri(0, 9), ri(0, 9), ri(0, 9)]; cipher = shiftDigits(plain, k);
      return numQ('숫자 밀기 암호', '숫자마다 ' + k + '씩 더해서 암호를 만들어요. (9 다음은 0이에요)', ['원래 숫자: ' + plain.join(' '), '암호: ? ? ?'], cipher.join(''));
    }
    if (L === 4) {
      k = ri(2, 5); plain = [ri(0, 9), ri(0, 9), ri(0, 9)]; cipher = shiftDigits(plain, k);
      return numQ('거꾸로 암호', '원래 숫자마다 ' + k + '씩 더해서 만든 암호예요. (9 다음은 0) 원래 숫자를 찾아요!', ['암호: ' + cipher.join(' '), '원래 숫자: ? ? ?'], plain.join(''));
    }
    k = ri(2, 8);
    var ex = [ri(0, 9), ri(0, 9)];
    plain = [ri(0, 9), ri(0, 9), ri(0, 9), ri(0, 9)]; cipher = shiftDigits(plain, k);
    return numQ('비밀 규칙 암호', '모든 숫자를 똑같은 수만큼 밀었어요. (9 다음은 0) 예시를 보고 원래 숫자를 구해요!',
      ['예시: ' + ex.join(' ') + ' → ' + shiftDigits(ex, k).join(' '), '암호: ' + cipher.join(' '), '원래 숫자: ? ? ? ?'], plain.join(''));
  }

  function genPattern(L) {
    var t = [], i, a, b, ans, rule = '';
    if (L === 1) {                       // +1 · +2 규칙, 보기에서 고르기
      b = ri(1, 2); a = ri(1, 6);
      for (i = 0; i < 4; i++) t.push(a + b * i);
      ans = a + b * 4; rule = '+' + b;
      var cc = choicesAround(ans, b);
      return { type: 'choice', title: '숫자 규칙', q: '규칙을 찾아 ? 에 들어갈 숫자를 골라요!', lines: [t.join(', ') + ', ?'], choices: cc.choices, answer: cc.answer, rule: rule };
    }
    if (L === 2) {
      b = ri(2, 5);
      if (Math.random() < 0.5) { a = ri(1, 5); for (i = 0; i < 4; i++) t.push(a + b * i); ans = a + b * 4; }
      else { a = ri(4 * b + 1, 4 * b + 6); for (i = 0; i < 4; i++) t.push(a - b * i); ans = a - b * 4; }
    } else if (L === 3) {                // 곱셈구구(배수)
      b = ri(3, 9); a = ri(1, 3);
      for (i = 0; i < 4; i++) t.push(b * (a + i)); ans = b * (a + 4);
    } else if (L === 4) {                // ×2 배로 늘어나는 규칙
      a = ri(1, 5);
      for (i = 0; i < 4; i++) t.push(a * Math.pow(2, i)); ans = a * 16;
    } else if (L === 5) {
      if (Math.random() < 0.5) {         // 제곱수
        a = ri(1, 4); for (i = 0; i < 5; i++) t.push((a + i) * (a + i)); ans = (a + 5) * (a + 5);
      } else {                           // 앞의 두 수를 더하는 수열
        a = ri(1, 4); b = ri(a, a + 3); t = [a, b];
        for (i = 0; i < 4; i++) t.push(t[t.length - 1] + t[t.length - 2]);
        ans = t[t.length - 1] + t[t.length - 2];
      }
    } else {
      var kind = ri(0, 2), v;
      if (kind === 0) {                  // ×2 + 1
        v = ri(1, 4); for (i = 0; i < 5; i++) { t.push(v); v = v * 2 + 1; } ans = v;
      } else if (kind === 1) {           // +p, ×2 번갈아
        v = ri(1, 5); var p = ri(2, 4);
        for (i = 0; i < 6; i++) { t.push(v); v = i % 2 === 0 ? v + p : v * 2; } ans = v;
      } else {                           // 차이가 점점 커지는 수열
        v = ri(1, 9); var dd = ri(1, 4), c = ri(2, 3);
        for (i = 0; i < 5; i++) { t.push(v); v += dd; dd += c; } ans = v;
      }
    }
    return { type: 'number', title: '숫자 규칙', q: '규칙을 찾아 ? 에 들어갈 숫자를 숫자판으로 눌러요!', lines: [t.join(', ') + ', ?'], answer: String(ans) };
  }

  /* 글자 순서 암호: 섞인 글자를 바른 순서로 (보기 모드면 4지선다, 아니면 입력) */
  var WORDS = {
    1: ['눈사람', '선물', '썰매', '장갑', '트리', '양말', '쿠키', '산타'],
    2: ['루돌프', '종소리', '눈송이', '목도리', '눈썰매', '촛불', '고드름'],
    3: ['크리스마스', '눈싸움', '벽난로', '겨울방학', '선물상자'],
    4: ['산타클로스', '크리스마스', '루돌프사슴', '겨울방학', '썰매타기'],
    5: ['산타클로스', '크리스마스트리', '루돌프사슴', '눈사람가족', '겨울방학숙제'],
    6: ['화이트크리스마스', '크리스마스트리', '산타클로스', '루돌프사슴코', '크리스마스캐럴']
  };
  function genWord(L) {
    var list = WORDS[L] || WORDS[1], w = list[ri(0, list.length - 1)], ch = Array.from(w), mixed = w, guard = 0;
    while (mixed === w && guard++ < 20) mixed = shuffle(ch.slice()).join('');
    var q = { type: 'text', title: '글자 순서 암호', q: '글자 순서가 뒤죽박죽이 됐어요! 바른 낱말은 무엇일까요?', lines: [Array.from(mixed).join(' · ')], answer: [norm(w)], hint: ch.length + '글자' };
    if (WORD_CHOICE) {
      var others = shuffle(list.filter(function (x) { return x !== w; })).slice(0, 3);
      return toChoice(q, [w].concat(others));
    }
    return q;
  }
  // 보기 배열(0번 = 정답)을 섞어서 객관식 문제로 만든다
  function toChoice(q, opts) {
    var order = shuffle(opts.map(function (_, k) { return k; }));
    q.type = 'choice';
    q.choices = order.map(function (k) { return opts[k]; });
    q.answer = order.indexOf(0);
    delete q.hint;
    return q;
  }
  // 은행의 글자 문제에 보기가 없으면 같은 수준의 다른 글자 정답으로 보기를 만든다
  function textOptions(b, pool) {
    if (Array.isArray(b.choices) && b.choices.length >= 4) return b.choices.slice(0, 4);
    var first = Array.isArray(b.answer) ? b.answer[0] : b.answer, others = [];
    pool.forEach(function (x) { if (x.type === 'text') { var a = Array.isArray(x.answer) ? x.answer[0] : x.answer; if (a !== first && others.indexOf(a) < 0) others.push(a); } });
    return [first].concat(shuffle(others).slice(0, 3));
  }

  function buildQuestions(bank) {
    var list = [], pool = shuffle((bank && bank[String(LEVEL)]) || []).slice();
    var nGen = Math.ceil(COUNT / 2), nBank = Math.min(COUNT - nGen, pool.length);
    nGen = COUNT - nBank;
    // 글자 문제가 1개 이상 들어가도록 앞쪽으로 당긴다
    for (var i = 0; i < pool.length; i++) if (pool[i].type === 'text') { pool.unshift(pool.splice(i, 1)[0]); break; }
    for (i = 0; i < nBank; i++) {
      var b = pool[i], q = { type: b.type, title: b.type === 'text' ? '수수께끼' : '암호 문제', q: b.q, lines: b.lines || [], hint: b.hint, calc: b.calc || null };
      if (b.type === 'choice') {
        var order = shuffle(b.choices.map(function (_, k) { return k; }));
        q.choices = order.map(function (k) { return b.choices[k]; });
        q.answer = order.indexOf(b.answer);
      } else if (b.type === 'text') {
        if (WORD_CHOICE) toChoice(q, textOptions(b, pool));
        else q.answer = (Array.isArray(b.answer) ? b.answer : [b.answer]).map(norm);
      } else q.answer = String(b.answer);
      list.push(q);
    }
    var gens = shuffle(LEVEL <= 2 ? [genCalc, genSymbol, genPattern, genWord] : [genCalc, genSymbol, genPattern, genWord, genCaesar]);
    for (i = 0; i < nGen; i++) list.push(gens[i % gens.length](LEVEL));
    return shuffle(list);
  }

  /* ---------------- 화면 ---------------- */
  function buildDom() {
    root = el('div', 'g-code-breaker' + (BIG ? ' cb-big' : ''));
    var card = el('div', 'cb-card');
    elProg = el('div', 'cb-prog');
    elTitle = el('div', 'cb-title');
    elText = el('div', 'cb-text');
    elVisual = el('div', 'cb-visual');
    card.appendChild(elProg); card.appendChild(elTitle); card.appendChild(elText); card.appendChild(elVisual);
    elAnswer = el('div', 'cb-answer');
    elFb = el('div', 'cb-fb'); elFb.hidden = true;
    elFbIcon = el('div', 'cb-fb-icon'); elFbText = el('div', 'cb-fb-text');
    elFb.appendChild(elFbIcon); elFb.appendChild(elFbText);
    root.appendChild(card); root.appendChild(elAnswer); root.appendChild(elFb);
    // 게임 영역의 기본 동작(확대·스크롤·길게 누르기)을 막되, 실제 글자 입력칸은 그대로 둔다
    root.addEventListener('pointerdown', function (e) { if (e.target && e.target.tagName !== 'INPUT') e.preventDefault(); });
    ctx.root.appendChild(root);
    window.addEventListener('resize', onWinResize);
  }

  function makeBtn(cls, text, fn) {
    var b = el('button', cls, text); b.type = 'button';
    b.addEventListener('click', function (e) { e.preventDefault(); if (ended || locked || ctx.isPaused()) return; fn(b); });
    return b;
  }

  function showQuestion() {
    qi++;
    if (qi >= questions.length) { finish(); return; }
    cur = questions[qi];
    locked = true;
    input = null; padDisplay = null; padValue = ''; composing = false; pendingJudge = false;
    elFb.hidden = true;
    elProg.textContent = '암호 ' + (qi + 1) + ' / ' + questions.length;
    elTitle.textContent = '🔐 ' + cur.title;
    elText.textContent = cur.q;
    elVisual.textContent = '';
    (cur.lines || []).forEach(function (ln) { elVisual.appendChild(el('div', 'cb-line', ln)); });
    elVisual.hidden = !(cur.lines && cur.lines.length);
    elAnswer.textContent = '';
    elAnswer.className = 'cb-answer cb-' + cur.type;
    if (cur.type === 'choice') buildChoices();
    else if (cur.type === 'number') buildPad();
    else if (WORD_CHOICE && cur.choices) buildChoices();
    else buildText();
    root.classList.add('cb-locked');
    fitCard();
    ctx.hud({ text: '문제 ' + (qi + 1) + '/' + questions.length });
    after(LOCK_SEC, function () { locked = false; root.classList.remove('cb-locked'); qStart = ctx.elapsed(); });
  }

  // 작은 화면에서 문제 카드가 넘치면 단계적으로 글자·버튼을 줄인다
  function fitCard() {
    root.classList.remove('cb-compact', 'cb-tight');
    var card = elText.parentNode;
    if (card.scrollHeight > card.clientHeight + 1) root.classList.add('cb-compact');
    if (card.scrollHeight > card.clientHeight + 1) root.classList.add('cb-tight');
  }

  function buildChoices() {
    cur.choices.forEach(function (c, i) {
      var b = makeBtn('cb-choice', c, function () { judge(i === cur.answer, cur.choices[cur.answer]); });
      b.setAttribute('data-i', i);
      elAnswer.appendChild(b);
    });
  }

  function buildPad() {
    padDisplay = el('div', 'cb-pad-display', '');
    padDisplay.setAttribute('aria-live', 'polite');
    elAnswer.appendChild(padDisplay);
    var grid = el('div', 'cb-pad');
    ['1', '2', '3', '⌫', '4', '5', '6', '0', '7', '8', '9', '확인'].forEach(function (k) {
      var b = makeBtn('cb-key' + (k === '확인' ? ' cb-ok' : k === '⌫' ? ' cb-del' : ''), k, function () {
        if (k === '⌫') padValue = padValue.slice(0, -1);
        else if (k === '확인') { if (padValue) judge(padValue === cur.answer, cur.answer); return; }
        else if (padValue.length < 6) padValue += k;
        padDisplay.textContent = padValue;
      });
      b.setAttribute('data-k', k);
      if (k === '⌫') b.setAttribute('aria-label', '지우기');
      grid.appendChild(b);
    });
    elAnswer.appendChild(grid);
  }

  function buildText() {
    var row = el('div', 'cb-text-row');
    input = el('input', 'cb-input');
    input.type = 'text';
    input.setAttribute('autocomplete', 'off');
    input.setAttribute('autocorrect', 'off');
    input.setAttribute('autocapitalize', 'off');
    input.setAttribute('spellcheck', 'false');
    input.spellcheck = false;
    input.maxLength = 30;
    input.placeholder = cur.hint ? '정답 (' + cur.hint + ')' : '정답을 써요';
    input.addEventListener('compositionstart', function () { composing = true; });
    input.addEventListener('compositionend', function () {
      composing = false;
      if (pendingJudge) { pendingJudge = false; clearTimeout(judgeFallback); judgeText(); }
    });
    input.addEventListener('keydown', function (e) {
      if (e.key === 'Enter') { e.preventDefault(); requestTextJudge(); }
    });
    var ok = makeBtn('cb-text-ok', '확인', requestTextJudge);
    row.appendChild(input); row.appendChild(ok);
    elAnswer.appendChild(row);
    elAnswer.appendChild(el('div', 'cb-text-tip', '입력칸을 눌러 글자를 쓰고 확인을 눌러요'));
  }

  function requestTextJudge() {
    if (ended || locked || ctx.isPaused() || !input) return;
    if (composing) {
      // 한글 조합이 끝난 뒤(compositionend)에 판정한다
      pendingJudge = true;
      input.blur();
      clearTimeout(judgeFallback);
      judgeFallback = setTimeout(function () { if (pendingJudge && !ended) { pendingJudge = false; composing = false; judgeText(); } }, 400);
      return;
    }
    judgeText();
  }
  function judgeText() {
    if (ended || locked || !input || cur.type !== 'text') return;
    var v = norm(input.value);
    if (!v) { input.focus(); return; }
    input.blur();
    judge(cur.answer.indexOf(v) >= 0, cur.answer[0]);
  }

  function judge(ok, shown) {
    if (locked || ended) return;
    locked = true;
    answered++;
    var gained = 0;
    if (ok) {
      var t = ctx.elapsed() - qStart - (EXTRA_TIME[cur.type] || 0);
      var bonus = Math.round(BONUS_MAX * Math.max(0, Math.min(1, (BONUS_ZERO - t) / (BONUS_ZERO - BONUS_FULL))));
      gained = BASE_PTS + bonus;
      score += gained; correct++;
      ctx.vibrate(20);
    } else ctx.vibrate(60);
    ctx.hud({ score: score });
    elFb.hidden = false;
    elFb.className = 'cb-fb ' + (ok ? 'cb-good' : 'cb-bad');
    elFbIcon.textContent = ok ? '🔓' : '🔒';
    elFbText.textContent = ok ? '정답! +' + gained : '아쉬워요! 정답: ' + shown;
    after(ok ? FB_OK_SEC : FB_BAD_SEC, showQuestion);
  }

  function finish() {
    if (ended) return;
    ended = true;
    locked = true;
    ctx.complete();
  }

  function exposeDebug() {
    if (!debug) return;
    window.__code_breakerDebug = {
      current: function () { return cur && { index: qi, type: cur.type, answer: cur.answer, locked: locked, calc: cur.calc || null }; },
      level: function () { return LEVEL; },
      calcs: function () { return questions.map(function (q) { return q.calc || null; }); },
      wordChoice: function () { return WORD_CHOICE; },
      types: function () { return questions.map(function (q) { return q.type; }); },
      count: function () { return questions.length; }
    };
  }

  return {
    load: function () {
      buildDom();
      elText.textContent = '암호 문제를 준비하고 있어요…';
      ctx.hud({ score: 0, time: TIME_LIMIT, text: '' });
      return fetch(ctx.asset('questions.json')).then(function (r) { return r.json(); })
        .catch(function () { return null; })
        .then(function (bank) { questions = buildQuestions(bank); exposeDebug(); });
    },
    start: function () {
      started = true;
      stopLoop = ctx.loop(tick);
      showQuestion();
    },
    pause: function () {
      clearTimeout(judgeFallback);
      if (pendingJudge) pendingJudge = false;
      if (input) input.blur();
    },
    resume: function () { },
    end: function () {
      ended = true;
      if (stopLoop) { stopLoop(); stopLoop = null; }
      clearTimeout(judgeFallback);
      jobs = [];
    },
    submit: function () {
      return { score: Math.max(0, Math.round(score)), correct: correct, answered: answered };
    },
    destroy: function () {
      ended = true;
      if (stopLoop) { stopLoop(); stopLoop = null; }
      clearTimeout(judgeFallback);
      jobs = [];
      window.removeEventListener('resize', onWinResize);
      if (root) root.remove();
      root = null; input = null;
      if (window.__code_breakerDebug) try { delete window.__code_breakerDebug; } catch (e) { window.__code_breakerDebug = undefined; }
    }
  };
});
