/* v4.2.1~v4.2.2 산타 마켓 관리 화면(/santa-market).
 * 직원 PIN 로그인(2시간) → ① 이름 조회(부분·초성·입력 중 글자) → ② 가격 입력 → ③ 결제(확인 → 완료 3초 → ①).
 * 코인 부족이면 차감 없이 부족 화면 + 추천 게임. 최근 10건 환불(비밀번호 없이 확인만), 품절/다시 판매.
 * 음성 안내는 이 기기에서 켤 때만(기본 꺼짐). 모든 글은 textContent. */
(function () {
  'use strict';
  var $ = MK.$, el = MK.el, btn = MK.btn, V = window.XVoice, VT = window.XVoiceText;
  var PREF_KEY = 'mk-santa-voice';
  var S = { cfg: null, band: '', q: '', stu: null, auth: '', amount: '', picked: {}, memoTouched: false, rid: '', menu: null,
            busy: false, searchT: 0, seq: 0, refundId: null, doneT: 0 };
  window.__santa = S;

  function view(name) {
    ['login', 'off', 'main'].forEach(function (v) { $('v-' + v).hidden = v !== name; });
    $('sm-logout').hidden = name !== 'main';
    if (name !== 'main') $('sm-admin').hidden = true;
  }
  function step(n) {
    $('st-1').hidden = n !== 1; $('st-2').hidden = n !== 2; $('st-pin').hidden = n !== 'pin';
    Array.prototype.forEach.call($('steps').children, function (s) { s.classList.toggle('on', String(s.getAttribute('data-step')) === String(n === 'pin' ? 1 : n)); });
    document.body.setAttribute('data-step', String(n));
  }
  function common(d) {
    if (d.ok || d.insufficient) return true;
    if (d.staff_login) { showLogin('다시 로그인해 주세요.'); return false; }
    if (d.mode_off) { location.reload(); return false; }
    return true;
  }

  // ---------------------------------------------------------------- 로그인
  var loginPad = null;
  function showLogin(msg) {
    view('login');
    var box = $('login-pad');
    box.textContent = '';
    loginPad = MK.numpad(box, { min: 4, max: 4, mask: true, okText: '들어가기', onDone: function (pin, say) {
      V.unlock();
      MK.api('POST', '/api/market/staff/login', { pin: pin }).then(function (d) {
        if (d.ok) { boot(); return; }
        if (d.mode_off) { location.reload(); return; }
        say(d.error || '맞지 않아요.');
      }).catch(function () { say('📶 서버에 연결할 수 없어요.'); });
    } });
    if (msg) loginPad.say(msg);
  }
  $('sm-logout').addEventListener('click', function () {
    MK.api('POST', '/api/market/staff/logout', {}).then(function () { showLogin(''); });
  });

  // ---------------------------------------------------------------- 시작
  function boot() {
    MK.api('GET', '/api/market/staff/config').then(function (d) {
      if (!d.ok) {
        if (d.staff_login) { showLogin(''); return; }
        if (d.mode_off) { location.reload(); return; }
        MK.toast(d.error || '⚠️'); return;
      }
      S.cfg = d;
      $('sm-title').textContent = d.name;
      $('login-title').textContent = d.name;
      document.title = d.name + ' 관리 화면';
      $('closed-banner').hidden = d.open !== false;
      $('closed-banner').textContent = d.open === false ? '⏸ ' + (d.closed_reason || '지금은 마켓이 닫혀 있어요.') : '';
      $('sm-status').textContent = '로그인 유지 ' + keepText(d.expires_at - d.server_now);
      view('main');
      $('sm-admin').hidden = !d.admin;   // v4.9.0 관리자로 들어온 기기에서만
      paintBands();
      paintQuick();
      loadMenu();
      loadRecent();
      resetAll();
    }).catch(function () { MK.toast('📶 서버에 연결할 수 없어요.'); });
  }
  function keepText(sec) { var m = Math.max(0, Math.round(sec / 60)); return m >= 180 ? Math.round(m / 60) + '시간' : m + '분'; }
  function resetAll() {
    S.stu = null; S.auth = ''; S.amount = ''; S.picked = {}; S.memoTouched = false; S.rid = '';
    $('q').value = ''; S.q = ''; $('memo').value = '';
    $('results').textContent = '';
    step(1);
    paintAmount();
    try { $('q').focus({ preventScroll: true }); } catch (e) { /* 무시 */ }
  }

  // ---------------------------------------------------------------- ① 이름 조회
  function paintBands() {
    var box = $('bands');
    box.textContent = '';
    var all = btn(S.band === '' ? 'on' : '', '전체', function () { S.band = ''; paintBands(); search(); });
    all.setAttribute('data-band', '');
    box.appendChild(all);
    (S.cfg.bands || []).forEach(function (label, i) {
      var b = btn(String(S.band) === String(i) ? 'on' : '', label, function () { S.band = i; paintBands(); search(); });
      b.setAttribute('data-band', String(i));
      box.appendChild(b);
    });
  }
  function onType() {
    // 한글 입력 중(조합 중)에도 지금 보이는 글자로 바로 찾는다
    S.q = $('q').value.trim();
    clearTimeout(S.searchT);
    S.searchT = setTimeout(search, 120);
  }
  ['input', 'compositionupdate', 'compositionend', 'keyup'].forEach(function (ev) { $('q').addEventListener(ev, onType); });
  function search() {
    var q = $('q').value.trim();
    S.q = q;
    var my = ++S.seq;
    if (!q && S.band === '') { $('results').textContent = ''; return; }
    MK.api('GET', '/api/market/staff/students?q=' + encodeURIComponent(q) + '&band=' + encodeURIComponent(S.band)).then(function (d) {
      if (my !== S.seq || !common(d)) return;
      var box = $('results');
      box.textContent = '';
      var list = d.students || [];
      if (!list.length) { box.appendChild(el('p', 'sm-empty', '찾는 학생이 없어요.')); return; }
      list.forEach(function (s) {
        var b = btn('sm-stu', null, function () { pickStudent(s); });
        b.setAttribute('data-sid', String(s.id));
        var l = el('span');
        l.appendChild(el('span', 'nm', s.name + ' '));
        l.appendChild(el('span', 'gr', '(' + s.grade + ')'));
        b.appendChild(l);
        b.appendChild(el('span', 'co', '🪙 ' + s.coins));
        box.appendChild(b);
      });
    }).catch(function () { /* 다음 입력 때 다시 */ });
  }
  function whoText() { return S.stu.name + ' (' + S.stu.grade + ') · 🪙 ' + S.stu.coins; }
  function pickStudent(s) {
    S.stu = { id: s.id, name: s.name, grade: s.grade, coins: s.coins };
    S.amount = ''; S.picked = {}; S.memoTouched = false; S.rid = ''; $('memo').value = '';
    if (S.cfg.student_pin) {
      $('pin-who').textContent = whoText();
      var box = $('stu-pad');
      box.textContent = '';
      MK.numpad(box, { min: 4, max: 8, mask: true, okText: '확인', onDone: function (pin, say) {
        MK.api('POST', '/api/market/staff/verify', { student_id: S.stu.id, pin: pin }).then(function (d) {
          if (!common(d)) return;
          if (d.ok) { S.auth = d.auth; S.stu.coins = d.coins; goAmount(); return; }
          say(d.error || '비밀번호가 맞지 않아요.');
        }).catch(function () { say('📶 다시 눌러 주세요.'); });
      } });
      step('pin');
      return;
    }
    goAmount();
  }
  $('pin-cancel').addEventListener('click', resetAll);
  function goAmount() {
    $('who').textContent = whoText();
    step(2);
    paintAmount();
    paintMenuBtns();
  }
  $('back-1').addEventListener('click', resetAll);

  // ---------------------------------------------------------------- ② 가격 입력
  var pad = MK.numpad($('amount-pad'), { min: 1, max: 4, okText: '결제하기', clearText: '⌫', onChange: function (v) {
    if (v === S.amount) return;
    S.amount = v; S.picked = {}; S.rid = '';
    paintAmount(); paintMenuBtns();
  }, onDone: function () { askPay(); } });
  function paintQuick() {
    var box = $('quick');
    box.textContent = '';
    (S.cfg.quick_amounts || []).forEach(function (n) {
      var b = btn('', String(n), function () { setAmount(String(n)); });
      b.setAttribute('data-quick', String(n));
      box.appendChild(b);
    });
    (S.cfg.plus_amounts || []).forEach(function (n) {
      var b = btn('plus', '+' + n, function () { setAmount(String((+S.amount || 0) + n)); });
      b.setAttribute('data-plus', String(n));
      box.appendChild(b);
    });
  }
  function setAmount(v) {
    S.picked = {}; S.rid = '';
    S.amount = v;
    pad.set(v);
    paintAmount(); paintMenuBtns();
  }
  function amountNum() { return +S.amount || 0; }
  function paintAmount() {
    var a = amountNum();
    $('amount').textContent = String(a);
    var pv = $('preview');
    pv.className = 'sm-preview';
    if (!S.stu || !a) { pv.textContent = ''; return; }
    var left = S.stu.coins - a;
    if (left >= 0) { pv.textContent = '결제 후 남는 코인 ' + left; pv.classList.add('ok'); }
    else { pv.textContent = '코인이 ' + (-left) + '개 부족해요'; pv.classList.add('bad'); }
  }
  function loadMenu() {
    return MK.api('GET', '/api/market/staff/menu').then(function (d) {
      if (!common(d) || !d.ok) return;
      S.menu = d;
      paintMenuBtns();
      paintSoldOut();
    });
  }
  function pickedLines() {
    return Object.keys(S.picked).map(function (id) {
      var it = (S.menu.items || []).filter(function (x) { return x.id === +id; })[0];
      return it ? { id: it.id, qty: S.picked[id], name: it.name, read_name: it.read_name, price: it.price } : null;
    }).filter(Boolean);
  }
  function paintMenuBtns() {
    var box = $('menu-btns');
    box.textContent = '';
    if (!S.menu || !S.stu) return;
    (S.menu.items || []).forEach(function (it) {
      var q = S.picked[it.id] || 0;
      var left = it.stock === null || it.stock === undefined ? null : it.stock - q;
      var b = btn(q ? 'picked' : '', null, function () {
        if (it.sold_out || (left !== null && left <= 0)) { MK.toast('품절이에요.'); return; }
        S.picked[it.id] = q + 1;
        S.rid = '';
        var lines = pickedLines();
        S.amount = String(lines.reduce(function (t, x) { return t + x.price * x.qty; }, 0));
        pad.set(S.amount);
        S.picked = lines.reduce(function (o, x) { o[x.id] = x.qty; return o; }, {});
        if (!S.memoTouched) $('memo').value = VT.itemsPhrase(lines, true, (S.cfg.voice && S.cfg.voice.words) || {}, false);
        paintAmount(); paintMenuBtns();
      });
      b.setAttribute('data-item', String(it.id));
      b.disabled = !!it.sold_out;
      b.appendChild(el('span', 'n', it.name + (q ? ' ×' + q : '')));
      b.appendChild(el('span', 'p', '🪙 ' + it.price + (left !== null ? ' · 남은 ' + left : '') + (it.sold_out ? ' · 품절' : '')));
      box.appendChild(b);
    });
  }
  $('memo').addEventListener('input', function () { S.memoTouched = true; S.rid = ''; });

  // ---------------------------------------------------------------- ③ 결제
  $('pay').addEventListener('click', askPay);
  function askPay() {
    if (!S.stu) return;
    var a = amountNum();
    if (a <= 0) { pad.say('금액을 넣어 주세요.'); MK.toast('금액을 넣어 주세요.'); return; }
    if (!S.rid) S.rid = MK.uid();
    $('confirm-text').textContent = S.stu.name + ' · ' + a + '코인 결제할까요?';
    $('o-confirm').hidden = false;
  }
  $('confirm-cancel').addEventListener('click', function () { $('o-confirm').hidden = true; });
  $('confirm-ok').addEventListener('click', function () {
    if (S.busy) return;
    S.busy = true;
    $('confirm-ok').disabled = true;
    var memo = $('memo').value.trim();
    var items = pickedLines().map(function (x) { return { id: x.id, qty: x.qty }; });
    MK.api('POST', '/api/market/staff/pay', { student_id: S.stu.id, amount: amountNum(), memo: memo, items: items, request_id: S.rid, auth: S.auth })
      .then(function (d) {
        S.busy = false; $('confirm-ok').disabled = false;
        $('o-confirm').hidden = true;
        if (!common(d)) return;
        if (d.ok) { paid(d, memo); return; }
        if (d.insufficient) { shortage(d); return; }
        if (d.need_student_pin) { MK.toast(d.error); pickStudent(S.stu); return; }
        S.rid = '';
        MK.toast(d.error || '결제하지 못했어요.');
        if (d.problem) loadMenu();
      }).catch(function () {
        S.busy = false; $('confirm-ok').disabled = false;
        MK.toast('📶 연결이 끊겼어요. 같은 버튼을 다시 누르면 한 번만 결제돼요.');
      });
  });
  function paid(d, memo) {
    $('done-text').textContent = '✅ 결제 완료! 남은 코인 ' + d.coins;
    $('done-sub').textContent = '#' + d.order_no + ' · ' + d.name + ' · ' + d.total + '코인';
    $('o-done').hidden = false;
    var p = prefs();
    if (p.ding) { V.setConfig({ sound: true }); }
    if (p.voice) {
      var v = S.cfg.voice || {};
      V.announce(VT.staffSentence(v.staff_amount, v.staff_memo, d.name, d.total, memo));
    } else if (p.ding) V.ding();
    MK.toast('✅ ' + d.name + ' ' + d.total + '코인 결제 · #' + d.order_no);
    loadRecent(); loadMenu();
    var sec = (S.cfg.timing && +S.cfg.timing.staff_done_sec) || 3;
    clearTimeout(S.doneT);
    S.doneT = setTimeout(function () { $('o-done').hidden = true; resetAll(); }, sec * 1000);
  }
  function shortage(d) {
    S.rid = '';
    if (typeof d.coins === 'number') S.stu.coins = d.coins;
    $('short-title').textContent = '🎮 코인이 ' + d.short + '개 부족해요!';
    var ul = $('short-rec');
    ul.textContent = '';
    (d.recommend || []).forEach(function (g) { ul.appendChild(el('li', '', '추천 게임: ' + g)); });
    $('o-short').hidden = false;
    $('who').textContent = whoText();
    paintAmount();
  }
  $('short-again').addEventListener('click', function () { $('o-short').hidden = true; setAmount(''); });
  $('short-home').addEventListener('click', function () { $('o-short').hidden = true; resetAll(); });

  // ---------------------------------------------------------------- 최근 결제 · 환불
  function loadRecent() {
    MK.api('GET', '/api/market/staff/recent').then(function (d) {
      if (!common(d) || !d.ok) return;
      $('refund-hint').textContent = '결제 후 ' + d.refund_min + '분 안에는 여기서 환불할 수 있어요. 그 뒤에는 관리자 PC 에서만 돼요.';
      var box = $('recent');
      box.textContent = '';
      if (!d.payments.length) { box.appendChild(el('p', 'sm-empty', '아직 결제가 없어요.')); return; }
      d.payments.forEach(function (o) {
        var row = el('div', 'sm-o');
        row.setAttribute('data-order', String(o.id));
        row.appendChild(el('span', 'src ' + o.source, '[' + o.source_label + ']'));
        row.appendChild(el('span', 'no', '#' + o.order_no));
        row.appendChild(el('span', 'nm', o.name + ' (' + o.grade + ')'));
        row.appendChild(el('span', 'tt', '🪙 ' + o.total));
        row.appendChild(el('span', 'stt ' + o.status, o.status_label));
        if (o.status === 'done' && o.refundable_here) {
          var b = btn('', '환불', function () { askRefund(o); });
          b.setAttribute('data-refund', String(o.id));
          row.appendChild(b);
        }
        var it = o.memo || o.items_text;
        if (it) row.appendChild(el('span', 'it', it));
        box.appendChild(row);
      });
    });
  }
  function askRefund(o) {
    S.refundId = o.id;
    $('refund-text').textContent = '#' + o.order_no + ' ' + o.name + ' · ' + o.total + '코인 환불할까요?';
    $('refund-msg').hidden = true;
    $('refund-ok').disabled = false;
    $('o-refund').hidden = false;
  }
  function refundSay(t) { $('refund-msg').textContent = t; $('refund-msg').hidden = false; }
  // v4.10.9 비밀번호 없이 [네, 환불해요] 한 번 — 이미 선생님으로 로그인한 화면이다
  $('refund-ok').addEventListener('click', function () {
    var b = $('refund-ok');
    if (b.disabled) return;
    b.disabled = true;
    MK.api('POST', '/api/market/staff/refund', { order_id: S.refundId }).then(function (d) {
      b.disabled = false;
      if (!common(d)) return;
      if (d.ok) {
        $('o-refund').hidden = true;
        MK.toast('↩️ #' + d.order_no + ' ' + d.total + '코인 환불 · 남은 코인 ' + d.coins);
        loadRecent(); loadMenu();
        return;
      }
      refundSay(d.error || '환불하지 못했어요.');
      if (d.admin_only || d.already) loadRecent();
    }).catch(function () { b.disabled = false; refundSay('📶 다시 눌러 주세요.'); });
  });
  $('refund-cancel').addEventListener('click', function () { $('o-refund').hidden = true; });

  // ---------------------------------------------------------------- 품절 / 다시 판매
  function paintSoldOut() {
    var box = $('soldout');
    box.textContent = '';
    var items = (S.menu && S.menu.items) || [];
    if (!items.length) { box.appendChild(el('p', 'sm-empty', '판매 중인 메뉴가 없어요. 메뉴는 관리자 PC 에서 등록해요.')); return; }
    items.forEach(function (it) {
      var row = el('div', 'sm-so');
      row.appendChild(el('span', 'nm', it.name));
      var noStock = it.stock !== null && it.stock !== undefined && it.stock <= 0;
      row.appendChild(el('span', 'st', it.stock === null || it.stock === undefined ? '재고 무제한' : '재고 ' + it.stock));
      var b = btn(it.sold_out ? 'out' : '', it.sold_out ? '다시 판매' : '품절', function () {
        MK.api('POST', '/api/market/staff/items/' + it.id + '/sold_out', { sold_out: !it.sold_out }).then(function (d) {
          if (!common(d) || !d.ok) { MK.toast(d.error || '바꾸지 못했어요.'); return; }
          S.menu = d; paintSoldOut(); paintMenuBtns();
        });
      });
      b.setAttribute('data-soldout', String(it.id));
      if (noStock) { b.disabled = true; b.textContent = '재고 없음'; }
      row.appendChild(b);
      box.appendChild(row);
    });
  }

  // ---------------------------------------------------------------- 음성(이 기기 설정, 기본 꺼짐)
  function prefs() {
    var p = { voice: false, ding: true };
    try { var o = JSON.parse(localStorage.getItem(PREF_KEY) || '{}'); if (typeof o.voice === 'boolean') p.voice = o.voice; if (typeof o.ding === 'boolean') p.ding = o.ding; } catch (e) { /* 저장소 없음 */ }
    return p;
  }
  function savePrefs(p) { try { localStorage.setItem(PREF_KEY, JSON.stringify(p)); } catch (e) { /* 저장소 없음 */ } applyPrefs(p); }
  function applyPrefs(p) {
    V.setConfig({ enabled: !!p.voice, sound: p.ding !== false, lang: 'ko-KR' });
    $('voice-on').checked = !!p.voice;
    $('ding-on').checked = p.ding !== false;
  }
  $('voice-on').addEventListener('change', function () { var p = prefs(); p.voice = this.checked; V.unlock(); savePrefs(p); checkVoices(); });
  $('ding-on').addEventListener('change', function () { var p = prefs(); p.ding = this.checked; V.unlock(); savePrefs(p); });
  $('voice-test').addEventListener('click', function () {
    var v = (S.cfg && S.cfg.voice) || {};
    V.unlock();
    var was = V.cfg.enabled;
    V.setConfig({ enabled: true });
    V.announce(VT.staffSentence(v.staff_amount, v.staff_memo, v.test_name || '', 10, v.test_item || '')).then(function () { V.setConfig({ enabled: was }); });
    checkVoices();
  });
  function checkVoices() { V.waitVoices(1500).then(function (vs) { $('voice-warn').hidden = !!(vs.length && window.speechSynthesis); }); }
  V.onStatus(function (s) { if (s === 'none') $('voice-warn').hidden = false; });
  document.addEventListener('pointerdown', function () { V.unlock(); }, { once: true });

  applyPrefs(prefs());
  boot();
})();
