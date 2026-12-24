/* v4.2.0~v4.2.2 산타 마켓 키오스크.
 * 흐름: 시작 → 아이디 입력(v4.9.0, 아이디 = 가입한 이름. 또는 이름 목록: 학년대 → 이름) → 학생 비밀번호 → 메뉴·장바구니 → 확인 → 결제(바로 완료)
 *      → 큰 주문 번호 + 딩동·한국어 음성 안내 → 안내가 끝나고 5초 뒤(최대 12초) 처음 화면.
 * 다른 학생의 코인은 보이지 않는다(이름 목록에는 이름만). 30초 동안 누르지 않으면 "계속할까요? 10" 후 처음으로.
 * 오른쪽 위 구석을 3초 누르면 직원 PIN → 새로고침·종료·음성 설정. 모든 글은 textContent. */
(function () {
  'use strict';
  var $ = MK.$, el = MK.el, btn = MK.btn, H = window.XHangul, V = window.XVoice, VT = window.XVoiceText;
  var VOICE_KEY = 'mk-kiosk-voice';
  var S = {
    cfg: null, lang: 'ko', ui: {}, langs: [], screen: '', band: null, students: [], cho: '', kb: [],
    visit: 0,   // [처음으로]를 누를 때마다 +1 — 앞 학생이 누른 요청의 늦은 답을 버린다
    who: null, auth: '', coins: 0, menu: null, cat: 'all', cart: {}, rid: '', paying: false,
    idleT: 0, cdT: 0, doneT: 0, doneMax: 0, lastSentence: '', lastSpoken: '', voiceWarn: false
  };
  window.__kiosk = S;   // 자동 테스트용(화면 상태 읽기)

  // ---------------------------------------------------------------- 문구(v3.4 번역 데이터)
  var KO = {
    kiosk_start: '주문 시작하기', kiosk_closed: '지금은 {마켓} 운영 시간이 아니에요', kiosk_pick_band: '학년을 골라 주세요',
    kiosk_pick_name: '내 이름을 눌러 주세요', kiosk_search: '이름 검색', kiosk_all: '전체', kiosk_pin: '내 비밀번호를 눌러 주세요',
    kiosk_forgot: '비밀번호를 잊었으면 직원 선생님께 말해 주세요', kiosk_ok: '확인', kiosk_back: '뒤로', kiosk_home: '처음으로',
    kiosk_cart: '장바구니', kiosk_cart_empty: '간식을 눌러 담아요', kiosk_total: '합계', kiosk_left_after: '결제 후 남는 코인',
    kiosk_pay: '결제하기', kiosk_confirm_q: '결제할까요?', kiosk_confirm_pay: '결제', kiosk_soldout: '품절',
    kiosk_no_coins: '코인이 부족해요', kiosk_limit: '이 간식은 {n}개까지 살 수 있어요', kiosk_done_title: '주문 완료!',
    kiosk_done_say: '간식 받는 곳에서 주문 번호를 말해 주세요', kiosk_replay: '🔊 다시 듣기', kiosk_continue_q: '계속할까요?',
    kiosk_continue: '계속하기', kiosk_coins: '코인', kiosk_problem_back: '장바구니로 돌아가기', kiosk_allergy: '알레르기',
    kiosk_wrong_pin: '비밀번호가 맞지 않아요', kiosk_locked: '비밀번호를 여러 번 틀렸어요. {n}초 뒤에 다시 해 주세요',
    kiosk_changed: '주문 내용이 바뀌었어요', kiosk_id: '내 아이디를 입력해 주세요', kiosk_id_hint: '아이디는 가입할 때 쓴 이름이에요',
    kiosk_id_next: '다음', kiosk_id_list: '이름 목록에서 찾기', kiosk_id_none: '없는 아이디예요. 다시 확인해 주세요'
  };
  function T(key, vars) {
    var it = S.ui[key], t = (it && it.text) || KO[key] || key;
    t = t.split('{마켓}').join(S.cfg ? S.cfg.name : '');
    Object.keys(vars || {}).forEach(function (k) { t = t.split('{' + k + '}').join(String(vars[k])); });
    return t;
  }
  function loadLang(lang) {
    return MK.api('GET', '/api/help?lang=' + encodeURIComponent(lang)).then(function (d) {
      if (d.ok) { S.ui = d.ui || {}; S.lang = d.lang || 'ko'; S.langs = d.langs || []; }
      document.documentElement.lang = S.lang;
    }).catch(function () { /* 번역을 못 받으면 한국어 */ });
  }
  function itemName(it) {
    if (S.lang === 'ru' && it.name_ru) return it.name_ru;
    if (S.lang === 'zh' && it.name_zh) return it.name_zh;
    return it.name;
  }

  // ---------------------------------------------------------------- 화면 전환
  var SCREENS = ['pair', 'start', 'id', 'band', 'names', 'pin', 'menu', 'done', 'ended'];
  function show(name) {
    S.screen = name;
    document.body.setAttribute('data-screen', name);
    SCREENS.forEach(function (s) { $('s-' + s).hidden = s !== name; });
    ['o-confirm', 'o-problem', 'o-idle'].forEach(function (o) { $(o).hidden = true; });
    var top = $('top');
    top.hidden = !(name === 'menu' || name === 'pin');
    paintTop();
    armIdle();
    window.scrollTo(0, 0);
  }
  function paintTop() {
    $('who').textContent = S.who ? (S.who.label || S.who.name) + (S.auth ? ' · 🪙 ' + S.coins + ' ' + T('kiosk_coins') : '') : '';
    $('devname').textContent = S.cfg ? (S.cfg.device_name || '') : '';
  }
  function fillHome() {
    Array.prototype.forEach.call(document.querySelectorAll('[data-home]'), function (b) { b.textContent = T('kiosk_home'); });
  }

  // ---------------------------------------------------------------- 쉬는 시간(30초) → 계속할까요?
  function timing(k, d) { var t = (S.cfg && S.cfg.timing) || {}; var v = +t[k]; return v > 0 ? v : d; }
  function armIdle() {
    clearTimeout(S.idleT); clearInterval(S.cdT);
    $('o-idle').hidden = true;
    if (['id', 'band', 'names', 'pin', 'menu'].indexOf(S.screen) < 0) return;
    S.idleT = setTimeout(askContinue, timing('idle_sec', 30) * 1000);
  }
  function askContinue() {
    var n = timing('countdown_sec', 10);
    $('idle-q').textContent = T('kiosk_continue_q');
    $('idle-n').textContent = String(n);
    $('idle-go').textContent = T('kiosk_continue');
    $('o-idle').hidden = false;
    S.cdT = setInterval(function () {
      n -= 1;
      $('idle-n').textContent = String(Math.max(0, n));
      if (n <= 0) { clearInterval(S.cdT); goHome(); }
    }, 1000);
  }
  document.addEventListener('pointerdown', function () { if ($('o-idle').hidden && $('o-staff').hidden) armIdle(); }, true);

  document.addEventListener('input', function () { if ($('o-idle').hidden && $('o-staff').hidden) armIdle(); }, true);   // 아이패드 키보드로 쓰는 동안

  // ---------------------------------------------------------------- 처음 화면
  function goHome() {
    clearTimeout(S.doneT); clearTimeout(S.doneMax);
    dropAuth(S.auth);
    S.visit += 1;
    S.auth = ''; S.who = null; S.coins = 0; S.cart = {}; S.rid = ''; S.band = null; S.cho = ''; S.kb = []; S.menu = null; S.paying = false;
    $('id-in').value = ''; $('id-in').blur();
    if (S.koUi) { S.ui = S.koUi; S.lang = 'ko'; document.documentElement.lang = 'ko'; }
    paintStart();   // 서버 답을 기다리지 않고 바로 돌아간다(와이파이가 느려도 버튼이 먹는다)
    refreshConfig().then(function (okc) { if (okc && S.screen === 'start') paintStart(); });
  }
  function dropAuth(auth) { if (auth) MK.api('POST', '/api/kiosk/reset', { auth: auth }).catch(function () {}); }
  Array.prototype.forEach.call(document.querySelectorAll('[data-home]'), function (b) { b.addEventListener('click', goHome); });
  function paintStart() {
    fillHome();
    $('title').textContent = S.cfg.name;
    document.title = S.cfg.name;
    var open = S.cfg.open !== false;
    var sb = $('start-btn');
    sb.textContent = T('kiosk_start');
    sb.disabled = !open;
    var cm = $('closed-msg');
    cm.hidden = open;
    cm.textContent = open ? '' : (S.cfg.closed_reason || T('kiosk_closed'));
    var box = $('langs');
    box.textContent = '';
    (S.langs.length ? S.langs : [{ code: 'ko', name: '한국어' }]).forEach(function (l) {
      var b = btn(l.code === S.lang ? 'on' : '', l.name, function () {
        loadLang(l.code).then(function () { if (S.screen === 'start') paintStart(); });
      });
      b.setAttribute('data-lang', l.code);
      box.appendChild(b);
    });
    show('start');
  }
  $('start-btn').addEventListener('click', function () {
    V.unlock();   // 아이패드: 첫 터치 때 소리·음성 준비
    paintId();
  });

  // ---------------------------------------------------------------- 아이디 입력(v4.9.0)
  function paintId() {
    $('id-title').textContent = T('kiosk_id');
    $('id-hint').textContent = T('kiosk_id_hint');
    $('id-in').placeholder = T('kiosk_id_hint');
    $('id-in').setAttribute('aria-label', T('kiosk_id'));
    $('id-next').textContent = T('kiosk_id_next');
    $('id-list').textContent = T('kiosk_id_list');
    $('id-msg').textContent = '';
    fillHome();
    show('id');
    try { $('id-in').focus({ preventScroll: true }); } catch (e) { /* 무시 */ }   // 누른 순간에 불러야 아이패드 키보드가 올라온다
  }
  $('id-in').addEventListener('input', function () { $('id-msg').textContent = ''; });
  $('id-list').addEventListener('click', function () { $('id-in').blur(); paintBands(); });
  $('id-form').addEventListener('submit', function (e) {
    e.preventDefault();
    var v = $('id-in').value.trim();
    if (!v || $('id-next').disabled) return;
    $('id-next').disabled = true;
    var visit = S.visit;
    MK.api('POST', '/api/kiosk/find', { login_id: v }).then(function (d) {
      $('id-next').disabled = false;
      if (S.screen !== 'id' || visit !== S.visit) return;   // 기다리는 사이 처음 화면으로 돌아갔으면 무시
      if (d.ok) { $('id-in').blur(); pickStudent(d.student, 'id'); return; }
      if (d.no_student) { $('id-msg').textContent = T('kiosk_id_none'); return; }
      handleCommon(d);
    }).catch(function () { $('id-next').disabled = false; netFail(); });
  });

  // ---------------------------------------------------------------- 학년대
  function paintBands() {
    $('band-title').textContent = T('kiosk_pick_band');
    var box = $('bands');
    box.textContent = '';
    (S.cfg.bands || []).forEach(function (label, i) {
      var b = btn('', label, function () { pickBand(i); });
      b.setAttribute('data-band', String(i));
      box.appendChild(b);
    });
    show('band');
  }
  function pickBand(i) {
    S.band = i; S.cho = ''; S.kb = [];
    var visit = S.visit;
    MK.api('GET', '/api/kiosk/students?band=' + i).then(function (d) {
      if (visit !== S.visit) return;
      if (!handleCommon(d)) return;
      S.students = d.students || [];
      paintNames();
    }).catch(netFail);
  }

  // ---------------------------------------------------------------- 이름(초성 + 화면 키보드)
  var DOUBLE = { 'ㄲ': 'ㄱ', 'ㄸ': 'ㄷ', 'ㅃ': 'ㅂ', 'ㅆ': 'ㅅ', 'ㅉ': 'ㅈ' };
  var KB_KEYS = 'ㅂㅈㄷㄱㅅㅛㅕㅑㅐㅔㅁㄴㅇㄹㅎㅗㅓㅏㅣㅋㅌㅊㅍㅠㅜㅡ'.split('').concat(['ㄲ', 'ㄸ', 'ㅃ', 'ㅆ', 'ㅉ', 'ㅒ', 'ㅖ']);
  function firstCho(s) { var c = s.cho || H.choseong(s.name).charAt(0); return DOUBLE[c] || c; }
  function paintNames() {
    $('names-title').textContent = T('kiosk_pick_name');
    $('names-back').textContent = T('kiosk_back');
    $('kb-toggle').textContent = '⌨️ ' + T('kiosk_search');
    fillHome();
    var have = {};
    S.students.forEach(function (s) { have[firstCho(s)] = true; });
    var cho = $('cho');
    cho.textContent = '';
    var all = btn(S.cho ? '' : 'on', T('kiosk_all'), function () { S.cho = ''; S.kb = []; paintNames(); });
    all.setAttribute('data-cho', '');
    cho.appendChild(all);
    H.CONSONANTS.forEach(function (c) {
      var b = btn(S.cho === c ? 'on' : '', c, function () { S.cho = c; S.kb = []; paintNames(); });
      b.setAttribute('data-cho', c);
      b.disabled = !have[c];
      cho.appendChild(b);
    });
    paintKb();
    paintNameList();
    if (S.screen !== 'names') show('names');
  }
  function paintKb() {
    var kb = $('kb');
    if (kb.childNodes.length) { $('kb-text').textContent = H.compose(S.kb); return; }
    KB_KEYS.forEach(function (k) {
      var b = btn('', k, function () { S.kb.push(k); S.cho = ''; refreshSearch(); });
      b.setAttribute('data-jamo', k);
      kb.appendChild(b);
    });
    var del = btn('wide', '⌫', function () { S.kb.pop(); refreshSearch(); });
    del.setAttribute('data-jamo', 'DEL');
    kb.appendChild(del);
    var clr = btn('wide', '✕', function () { S.kb = []; refreshSearch(); });
    clr.setAttribute('data-jamo', 'CLR');
    kb.appendChild(clr);
    $('kb-text').textContent = H.compose(S.kb);
  }
  function refreshSearch() {
    $('kb-text').textContent = H.compose(S.kb);
    Array.prototype.forEach.call($('cho').children, function (b) { b.classList.toggle('on', b.getAttribute('data-cho') === S.cho && !S.kb.length); });
    paintNameList();
  }
  $('kb-toggle').addEventListener('click', function () { $('kb').hidden = !$('kb').hidden; });
  $('names-back').addEventListener('click', paintBands);
  function paintNameList() {
    var q = H.compose(S.kb);
    var list = S.students.filter(function (s) {
      if (S.cho && firstCho(s) !== S.cho) return false;
      return !q || H.matches(s.name, q);
    });
    var box = $('names');
    box.textContent = '';
    if (!list.length) { box.appendChild(el('p', 'k-empty', '—')); return; }
    list.forEach(function (s) {
      var b = btn('', s.label, function () { pickStudent(s); });
      b.setAttribute('data-sid', String(s.id));
      box.appendChild(b);
    });
  }

  // ---------------------------------------------------------------- 학생 비밀번호
  var pinPad = null;
  function pickStudent(s, from) {
    S.who = { id: s.id, name: s.name, label: s.label };
    S.from = from || 'names';
    $('pin-name').textContent = s.label;
    $('pin-title').textContent = T('kiosk_pin');
    $('pin-forgot').textContent = T('kiosk_forgot');
    $('pin-back').textContent = T('kiosk_back');
    fillHome();
    var box = $('pin-pad');
    box.textContent = '';
    pinPad = MK.numpad(box, { min: 4, max: 8, mask: true, okText: T('kiosk_ok'), onDone: sendPin });
    show('pin');
  }
  $('pin-back').addEventListener('click', function () { S.who = null; if (S.from === 'id') paintId(); else paintNames(); });
  function sendPin(pin, say) {
    var visit = S.visit;
    MK.api('POST', '/api/kiosk/verify', { student_id: S.who.id, pin: pin }).then(function (d) {
      if (visit !== S.visit) { dropAuth(d.auth); return; }   // 이미 [처음으로] — 늦게 온 확인 토큰은 버린다
      if (d.ok) {
        S.auth = d.auth; S.coins = d.coins; S.cart = {}; S.cat = 'all';
        loadMenu().then(function () { if (visit === S.visit && S.menu) { show('menu'); paintMenu(); } });
        return;
      }
      if (!handleCommon(d, true)) return;
      if (d.locked) say(T('kiosk_locked', { n: d.wait_sec || 60 }));
      else if (d.wrong_pin) say(T('kiosk_wrong_pin'));
      else say(d.error || T('kiosk_wrong_pin'));
    }).catch(netFail);
  }

  // ---------------------------------------------------------------- 메뉴 · 장바구니
  function loadMenu() {
    var visit = S.visit;
    return MK.api('POST', '/api/kiosk/menu', { auth: S.auth }).then(function (d) {
      if (visit !== S.visit) return;
      if (!handleCommon(d)) return;
      S.menu = d;
      if (typeof d.coins === 'number') S.coins = d.coins;
      paintTop();
    });
  }
  function itemById(id) { return (S.menu.items || []).filter(function (x) { return x.id === +id; })[0]; }
  function cartTotal() {
    var t = 0;
    Object.keys(S.cart).forEach(function (id) { var it = itemById(id); if (it) t += it.price * S.cart[id]; });
    return t;
  }
  function canAdd(it) {
    var q = S.cart[it.id] || 0;
    if (it.sold_out) return T('kiosk_soldout');
    if (it.stock !== null && it.stock !== undefined && q + 1 > it.stock) return T('kiosk_soldout');
    if (typeof it.limit_left === 'number' && q + 1 > it.limit_left) return T('kiosk_limit', { n: it.per_limit });
    if (cartTotal() + it.price > S.coins) return T('kiosk_no_coins');
    return '';
  }
  function add(it) {
    var why = canAdd(it);
    if (why) { MK.toast(why); return; }
    S.cart[it.id] = (S.cart[it.id] || 0) + 1;
    S.rid = '';
    paintMenu();
  }
  function sub(it) {
    if (!S.cart[it.id]) return;
    S.cart[it.id] -= 1;
    if (!S.cart[it.id]) delete S.cart[it.id];
    S.rid = '';
    paintMenu();
  }
  function paintMenu() {
    if (!S.menu) return;
    var tabs = $('tabs');
    tabs.textContent = '';
    var cats = [{ id: 'all', label: T('kiosk_all') }].concat((S.menu.categories || []).filter(function (c) { return c.name; })
      .map(function (c) { return { id: c.id, label: itemName(c) }; }));
    cats.forEach(function (c) {
      var b = btn(String(S.cat) === String(c.id) ? 'on' : '', c.label, function () { S.cat = c.id; paintMenu(); });
      b.setAttribute('data-cat', String(c.id));
      tabs.appendChild(b);
    });
    var cards = $('cards');
    cards.textContent = '';
    (S.menu.items || []).filter(function (it) { return S.cat === 'all' || String(it.category_id) === String(S.cat); }).forEach(function (it) {
      var card = btn('k-card' + (it.sold_out ? ' soldout' : ''), null, function () { add(it); });
      card.setAttribute('data-item', String(it.id));
      if (it.image) {
        var img = el('img', 'img'); img.src = it.image; img.alt = ''; img.loading = 'lazy'; card.appendChild(img);
      } else card.appendChild(el('div', 'img', '🍪'));
      card.appendChild(el('div', 'nm', itemName(it)));
      card.appendChild(el('div', 'pr', '🪙 ' + it.price));
      if (it.allergy) card.appendChild(el('div', 'al', T('kiosk_allergy') + ': ' + it.allergy));
      if (it.sold_out) card.appendChild(el('span', 'so', T('kiosk_soldout')));
      if (S.cart[it.id]) card.appendChild(el('span', 'cnt', S.cart[it.id]));
      cards.appendChild(card);
    });
    $('cart-title').textContent = '🛒 ' + T('kiosk_cart');
    var list = $('cart-list');
    list.textContent = '';
    var ids = Object.keys(S.cart);
    if (!ids.length) list.appendChild(el('p', 'k-empty-cart', T('kiosk_cart_empty')));
    ids.forEach(function (id) {
      var it = itemById(id);
      if (!it) { delete S.cart[id]; return; }
      var row = el('div', 'k-line');
      row.setAttribute('data-line', id);
      row.appendChild(el('div', 'nm', itemName(it)));
      var m = btn('', '−', function () { sub(it); }); m.setAttribute('data-act', 'minus'); m.setAttribute('aria-label', '−');
      var p = btn('', '+', function () { add(it); }); p.setAttribute('data-act', 'plus'); p.setAttribute('aria-label', '+');
      p.disabled = !!canAdd(it);
      row.appendChild(m); row.appendChild(el('span', 'q', S.cart[id])); row.appendChild(p);
      row.appendChild(el('span', 'pr', '🪙 ' + it.price * S.cart[id]));
      list.appendChild(row);
    });
    var total = cartTotal();
    $('sum-label').textContent = T('kiosk_total');
    $('sum').textContent = '🪙 ' + total;
    $('left-label').textContent = T('kiosk_left_after');
    $('left').textContent = '🪙 ' + (S.coins - total);
    var pay = $('pay-btn');
    pay.textContent = T('kiosk_pay');
    pay.disabled = !total || total > S.coins;
    fillHome();
    paintTop();
  }
  function cartLines() {
    return Object.keys(S.cart).map(function (id) {
      var it = itemById(id);
      return { id: +id, qty: S.cart[id], name: it ? it.name : '', read_name: it ? it.read_name : '' };
    }).filter(function (x) { return x.name; });
  }
  $('pay-btn').addEventListener('click', function () {
    var lines = cartLines();
    if (!lines.length) return;
    var words = (S.cfg.voice && S.cfg.voice.words) || {};
    $('confirm-text').textContent = VT.itemsPhrase(lines, false, words, false) + ' · 🪙 ' + cartTotal() + '  ' + T('kiosk_confirm_q');
    $('confirm-pay').textContent = T('kiosk_confirm_pay');
    $('confirm-back').textContent = T('kiosk_back');
    if (!S.rid) S.rid = MK.uid();   // 같은 주문을 다시 눌러도 한 번만 결제(요청 번호)
    $('o-confirm').hidden = false;
  });
  $('confirm-back').addEventListener('click', function () { $('o-confirm').hidden = true; });
  $('confirm-pay').addEventListener('click', function () {
    if (S.paying) return;
    S.paying = true;
    $('confirm-pay').disabled = true;
    var lines = cartLines();
    MK.api('POST', '/api/kiosk/order', { auth: S.auth, request_id: S.rid, items: lines.map(function (x) { return { id: x.id, qty: x.qty }; }) })
      .then(function (d) {
        S.paying = false; $('confirm-pay').disabled = false;
        $('o-confirm').hidden = true;
        if (d.ok) { done(d, lines); return; }
        if (!handleCommon(d)) return;
        if (d.need_auth || d.closed) { MK.toast(d.error || ''); goHome(); return; }
        problem(d);
      }).catch(function () {
        S.paying = false; $('confirm-pay').disabled = false;
        netFail();
      });
  });
  function problem(d) {
    $('problem-text').textContent = T('kiosk_changed') + ' — ' + (d.problem === 'coins' ? T('kiosk_no_coins') : (d.error || ''));
    $('problem-back').textContent = T('kiosk_problem_back');
    $('o-problem').hidden = false;
    S.rid = '';
    loadMenu().then(function () {
      // 품절·재고·1인 제한에 맞게 장바구니를 줄인다
      Object.keys(S.cart).forEach(function (id) {
        var it = itemById(id);
        if (!it || it.sold_out) { delete S.cart[id]; return; }
        var cap = S.cart[id];
        if (it.stock !== null && it.stock !== undefined) cap = Math.min(cap, it.stock);
        if (typeof it.limit_left === 'number') cap = Math.min(cap, it.limit_left);
        if (cap <= 0) delete S.cart[id]; else S.cart[id] = cap;
      });
      paintMenu();
    });
  }
  $('problem-back').addEventListener('click', function () { $('o-problem').hidden = true; });

  // ---------------------------------------------------------------- 완료 + 음성 안내
  function done(d, lines) {
    var v = S.cfg.voice || {};
    var spoken = VT.kioskSentence(v.kiosk_template, d.name || (S.who && S.who.name) || '', lines, v.omit_one !== false, v.words || {}, true);
    S.lastSentence = d.screen_text || d.announce || spoken;
    S.lastSpoken = spoken;
    S.coins = d.coins;
    S.auth = '';   // 확인 토큰은 주문 1번에만 — 서버도 이미 폐기
    $('done-title').textContent = '✅ ' + T('kiosk_done_title');
    $('order-no').textContent = d.order_no;
    $('sentence').textContent = S.lastSentence;
    $('done-say').textContent = T('kiosk_done_say') + ' · 🪙 ' + d.coins;
    $('replay').textContent = T('kiosk_replay');
    show('done');
    clearTimeout(S.doneT); clearTimeout(S.doneMax);
    S.doneMax = setTimeout(goHome, timing('done_max_sec', 12) * 1000);
    V.announce(spoken).then(function () {
      if (S.screen !== 'done') return;
      clearTimeout(S.doneT);
      S.doneT = setTimeout(goHome, timing('done_after_voice_sec', 5) * 1000);
    });
  }
  $('replay').addEventListener('click', function () {
    V.unlock();
    if (S.lastSpoken) V.announce(S.lastSpoken);
  });

  // ---------------------------------------------------------------- 공통 오류
  function handleCommon(d, quiet) {
    if (d.ok) return true;
    if (d.kiosk_pair) { showPair(); return false; }
    if (d.mode_off) { location.reload(); return false; }
    if (d._status === 401 && d.need_auth) { MK.toast(d.error || ''); goHome(); return false; }
    if (!quiet && !d.problem && !d.need_auth && !d.closed) MK.toast(d.error || '⚠️');
    return true;
  }
  function netFail() { MK.toast('📶 Wi-Fi?'); }

  // ---------------------------------------------------------------- 연결(페어링)
  function showPair() {
    var box = $('pair-pad');
    box.textContent = '';
    var pad = MK.numpad(box, { min: 6, max: 6, okText: '연결', onDone: function (code, say) { pair(code, say); } });
    show('pair');
    var m = /[?&]code=(\d{6})/.exec(location.search);
    if (m) { pad.set(m[1]); pair(m[1], pad.say); }
  }
  function pair(code, say) {
    MK.api('POST', '/api/kiosk/pair', { code: code }).then(function (d) {
      if (d.ok) {
        if (location.search) history.replaceState(null, '', location.pathname);
        start();
        return;
      }
      say(d.error || '연결하지 못했어요.');
    }).catch(function () { say('📶 Wi-Fi?'); });
  }

  // ---------------------------------------------------------------- 직원 메뉴(구석 3초 누르기)
  var holdT = 0;
  var corner = $('corner');
  corner.addEventListener('pointerdown', function (e) {
    e.preventDefault();
    clearTimeout(holdT);
    holdT = setTimeout(staffPin, 3000);
  });
  ['pointerup', 'pointercancel', 'pointerleave'].forEach(function (ev) { corner.addEventListener(ev, function () { clearTimeout(holdT); }); });
  corner.addEventListener('contextmenu', function (e) { e.preventDefault(); });
  function staffPin() {
    if (S.screen === 'pair' || !S.cfg) return;
    var box = $('staff-box');
    box.textContent = '';
    box.appendChild(el('h2', '', '🔒 직원 메뉴'));
    box.appendChild(el('p', '', '직원 PIN 4자리를 눌러 주세요.'));
    MK.numpad(box, { min: 4, max: 4, mask: true, okText: '확인', onDone: function (pin, say) {
      MK.api('POST', '/api/kiosk/staff', { pin: pin }).then(function (d) {
        if (d.ok) staffPanel();
        else if (d.kiosk_pair) { $('o-staff').hidden = true; showPair(); }
        else say(d.error || '맞지 않아요.');
      }).catch(function () { say('📶 Wi-Fi?'); });
    } });
    box.appendChild(btn('k-ghost', '닫기', closeStaff));
    $('o-staff').hidden = false;
    clearTimeout(S.idleT);
  }
  function closeStaff() { $('o-staff').hidden = true; armIdle(); }

  function voicePrefs() {
    var p = { enabled: true, sound: true, voiceURI: '', rate: 'normal', volume: 1 };
    try { var raw = localStorage.getItem(VOICE_KEY); if (raw) { var o = JSON.parse(raw); Object.keys(p).forEach(function (k) { if (o[k] !== undefined) p[k] = o[k]; }); } } catch (e) { /* 저장소 없음 */ }
    return p;
  }
  function saveVoicePrefs(p) {
    try { localStorage.setItem(VOICE_KEY, JSON.stringify(p)); } catch (e) { /* 저장소 없음 */ }
    applyVoice(p);
  }
  function applyVoice(p) {
    V.setConfig({ enabled: !!p.enabled, sound: p.sound !== false, voiceURI: p.voiceURI || '', rate: V.rateOf(p.rate), volume: +p.volume || 1, lang: 'ko-KR' });
  }
  var NO_KO = '이 기기에 한국어 음성이 없어요. 운영 설명서를 확인하세요';
  function staffPanel() {
    var box = $('staff-box'), p = voicePrefs();
    box.textContent = '';
    box.appendChild(el('h2', '', '🔧 직원 메뉴 · ' + (S.cfg.device_name || '')));
    var row = el('div', 'k-row');
    var rb = btn('k-big', '🔄 새로고침', function () { location.reload(); }); rb.id = 'staff-reload';
    var eb = btn('k-ghost', '⏹ 키오스크 종료', function () { $('o-staff').hidden = true; endKiosk(); }); eb.id = 'staff-exit';
    row.appendChild(rb); row.appendChild(eb);
    box.appendChild(row);
    box.appendChild(el('h3', '', '🔊 음성 안내'));
    var warn = el('p', 'k-warn', NO_KO); warn.id = 'voice-warn';
    warn.hidden = !(S.voiceWarn || V.status === 'none' || (window.speechSynthesis && !V.voices().length) || !window.speechSynthesis);
    box.appendChild(warn);
    function check(label, key, id) {
      var l = el('label'), c = el('input'); c.type = 'checkbox'; c.checked = !!p[key]; c.id = id;
      c.addEventListener('change', function () { p[key] = c.checked; saveVoicePrefs(p); });
      l.appendChild(c); l.appendChild(el('span', '', label));
      box.appendChild(l);
    }
    check('음성으로 읽어 주기', 'enabled', 'voice-on');
    check('딩동 소리', 'sound', 'voice-ding');
    var vl = el('label'); vl.appendChild(el('span', '', '목소리'));
    var sel = el('select'); sel.id = 'voice-select';
    function fillVoices() {
      sel.textContent = '';
      var vs = V.voices();
      var o0 = el('option', '', '기본(자동)'); o0.value = ''; sel.appendChild(o0);
      vs.forEach(function (v) { var o = el('option', '', v.name + ' (' + v.lang + ')'); o.value = v.voiceURI; sel.appendChild(o); });
      sel.value = p.voiceURI || '';
      warn.hidden = vs.length > 0 && V.status !== 'none';
    }
    fillVoices();
    V.waitVoices(1500).then(fillVoices);
    sel.addEventListener('change', function () { p.voiceURI = sel.value; saveVoicePrefs(p); });
    vl.appendChild(sel); box.appendChild(vl);
    var rl = el('label'); rl.appendChild(el('span', '', '빠르기'));
    var seg = el('div', 'k-seg'); seg.id = 'voice-rate';
    [['slow', '느리게'], ['normal', '보통'], ['fast', '빠르게']].forEach(function (r) {
      var b = btn(p.rate === r[0] ? 'on' : '', r[1], function () {
        p.rate = r[0]; saveVoicePrefs(p);
        Array.prototype.forEach.call(seg.children, function (x) { x.classList.toggle('on', x === b); });
      });
      b.setAttribute('data-rate', r[0]);
      seg.appendChild(b);
    });
    rl.appendChild(seg); box.appendChild(rl);
    var ol = el('label'); ol.appendChild(el('span', '', '소리 크기'));
    var rg = el('input'); rg.type = 'range'; rg.min = '0.2'; rg.max = '1'; rg.step = '0.1'; rg.value = String(p.volume); rg.id = 'voice-volume';
    rg.addEventListener('change', function () { p.volume = +rg.value; saveVoicePrefs(p); });
    ol.appendChild(rg); box.appendChild(ol);
    var v = S.cfg.voice || {};
    var testText = VT.kioskSentence(v.kiosk_template, v.test_name || '', [{ name: v.test_item || '', qty: 1 }], true, v.words || {}, true);
    var tb = btn('k-big', '🔊 시험 듣기', function () { V.test(testText); }); tb.id = 'voice-test';
    box.appendChild(tb);
    box.appendChild(el('p', 'k-sub-dark', '시험 문장: ' + testText));
    box.appendChild(btn('k-ghost', '닫기', closeStaff));
  }
  V.onStatus(function (s) {
    S.voiceWarn = s === 'none';
    var w = $('voice-warn');
    if (w) w.hidden = s !== 'none';
  });
  function endKiosk() {
    goHomeQuiet();
    show('ended');
  }
  function goHomeQuiet() {
    dropAuth(S.auth);
    S.visit += 1;
    S.auth = ''; S.who = null; S.cart = {}; S.rid = '';
  }
  $('restart').addEventListener('click', function () { location.reload(); });

  // ---------------------------------------------------------------- 시작
  function refreshConfig() {
    return MK.api('GET', '/api/kiosk/config').then(function (d) {
      if (!d.ok) {
        if (d.kiosk_pair) { showPair(); return false; }
        if (d.mode_off) { location.reload(); return false; }
        MK.toast(d.error || '⚠️');
        return false;
      }
      S.cfg = d;
      return true;
    }).catch(function () { netFail(); return false; });
  }
  function start() {
    applyVoice(voicePrefs());
    refreshConfig().then(function (okc) {
      if (!okc) return;
      return loadLang('ko').then(function () { S.koUi = S.ui; paintStart(); });
    });
  }
  // 처음 화면에 머무는 동안 운영 시작·마감을 따라간다
  setInterval(function () {
    if (S.screen === 'start') refreshConfig().then(function (okc) { if (okc && S.screen === 'start') paintStart(); });
  }, 15000);
  start();
})();
