/* v4.6.0~v4.6.3 담당 선생님 휴대폰 화면(/staff)
 * 원칙(v4.6.1): 한 화면에 할 일 하나 — 아래 큰 [지금 할 일] 버튼. 큰 글자·큰 버튼, 스와이프·길게 누르기·두 번 누르기·작은 X 없음.
 * - 로그인: QR(/staff?n=번호) → "○○○ 선생님, 비밀번호 4자리를 눌러 주세요" → 화면 숫자판, 4자리면 자동 확인. 로그인 유지 8시간(서버 설정).
 * - 3초마다 새로 고침(화면 틀은 그대로, 글자만 바뀜). 누르는 중·누른 뒤 2초는 카드 순서를 바꾸지 않는다.
 * - 결과는 두 단계: ① 이긴(진) 사람 누르기 → [다음] ② [✅ 맞아요, 저장]. 저장 실패해도 고른 것은 그대로 → [다시 저장].
 * - 호출: 전체 화면 알림 + 소리·진동, [확인]까지 30초마다 최대 3번.
 * - 산타 마켓(v4.6.2·v4.6.3): 큰 이름 입력칸(초성·조합 중 검색) → 학생 → [➕ 포인트 주기]/[➖ 포인트 빼기] → 숫자판 → 확인 → 완료.
 * 글자는 모두 textContent 로만 넣는다(innerHTML 없음). 외부 파일·소리 파일 없음(Web Audio 합성음). */
(function () {
  'use strict';
  var app = document.getElementById('app');
  var bottom = document.getElementById('bottom');
  var layer = document.getElementById('layer');
  var netBar = document.getElementById('net');
  var NET = document.documentElement.getAttribute('data-cloud') === 'on' ? '인터넷 연결을' : '학원 Wi-Fi 를';   // v4.8.3 인터넷 사이트 방식은 아무 인터넷이나 됨
  netBar.textContent = '연결이 끊겼어요. ' + NET + ' 확인해 주세요';
  var who = document.getElementById('who');
  var btnHome = document.getElementById('btn-home');
  var cueLog = window.__staffCue = [];

  var S = {
    screen: 'boot', me: null, home: null, pn: '포인트', sid: null, detail: null,
    form: null, picks: {}, out: {}, excludeMode: false, step: 1, saving: false, saveErr: '',
    acked: {}, alert: null, alertTimer: null, alertCount: 0,
    touching: false, touchEnd: 0, pendingRender: false,
    m: { q: '', seq: 0, results: [], recent: [], st: null, kind: null, amount: '', reason: '', rid: null, cfg: null, busy: false, err: '' },
    noWake: false, wake: null
  };

  /* ---------------- 작은 도우미 ---------------- */
  function el(tag, attrs, kids) {
    var e = document.createElement(tag);
    if (attrs) Object.keys(attrs).forEach(function (k) {
      var v = attrs[k];
      if (v === null || v === undefined || v === false) return;
      if (k === 'text') e.textContent = v;
      else if (k === 'cls') e.className = v;
      else if (k === 'on') Object.keys(v).forEach(function (ev) { e.addEventListener(ev, v[ev]); });
      else if (k === 'disabled') e.disabled = !!v;
      else e.setAttribute(k, v === true ? '' : v);
    });
    (kids || []).forEach(function (c) { if (c) e.appendChild(typeof c === 'string' ? document.createTextNode(c) : c); });
    return e;
  }
  function btn(text, cls, fn, opts) {
    opts = opts || {};
    var b = el('button', { type: 'button', cls: 'btn ' + (cls || ''), text: text, disabled: opts.disabled, id: opts.id || null });
    b.addEventListener('pointerdown', function () { b.classList.add('pressed'); });
    ['pointerup', 'pointercancel', 'pointerleave'].forEach(function (ev) { b.addEventListener(ev, function () { b.classList.remove('pressed'); }); });
    b.addEventListener('click', function () {
      if (b.disabled || b.dataset.busy === '1') return;
      vibrate(30);
      unlockSound();
      fn && fn(b);
    });
    return b;
  }
  function clear(node) { while (node.firstChild) node.removeChild(node.firstChild); }
  function vibrate(p) { try { if (navigator.vibrate) navigator.vibrate(p); } catch (e) { /* 지원 안 함 */ } }
  function hasBatchim(w) {
    w = String(w || '');
    var ch = w.charCodeAt(w.length - 1);
    if (ch >= 0xAC00 && ch <= 0xD7A3) return (ch - 0xAC00) % 28 !== 0;
    if (/[0-9]$/.test(w)) return /[013678]$/.test(w);   // 영·일·삼·육·칠·팔 (10·100… 도 받침)
    return false;
  }
  function josa(w, a, b) { return String(w) + (hasBatchim(w) ? a : b); }   // josa('포인트','이','가')
  function rid() {
    var s = '';
    var a = new Uint8Array(12);
    (window.crypto || window.msCrypto).getRandomValues(a);
    for (var i = 0; i < a.length; i++) s += ('0' + a[i].toString(16)).slice(-2);
    return 'st' + s;
  }

  /* ---------------- 서버 ---------------- */
  function api(path, body) {
    var o = { method: body ? 'POST' : 'GET', credentials: 'same-origin', headers: { 'X-CG': '1' } };
    if (body) { o.headers['Content-Type'] = 'application/json'; o.body = JSON.stringify(body); }
    return fetch(path, o).then(function (r) {
      netBar.hidden = true;
      return r.json().catch(function () { return { ok: false, error: '잠시 뒤 다시 해 주세요.' }; }).then(function (d) {
        d = d || {};
        d._status = r.status;
        if (r.status === 401 && d.staff_login) { showLogin(); }
        return d;
      });
    }, function () {
      netBar.hidden = false;
      return { ok: false, net: true, error: '연결이 끊겼어요. ' + NET + ' 확인해 주세요' };
    });
  }
  window.addEventListener('offline', function () { netBar.hidden = false; });
  window.addEventListener('online', function () { netBar.hidden = true; });

  /* ---------------- 소리 ---------------- */
  var snd = { ctx: null };
  function unlockSound() {
    try {
      var AC = window.AudioContext || window.webkitAudioContext;
      if (!AC) return;
      if (!snd.ctx) snd.ctx = new AC();
      if (snd.ctx.state === 'suspended' && snd.ctx.resume) snd.ctx.resume();
    } catch (e) { /* 소리 없음 */ }
    setTimeout(updateSoundBtn, 300);
  }
  function soundOk() { return !!(snd.ctx && snd.ctx.state === 'running'); }
  function tone(f, d, w) {
    var c = snd.ctx, t = c.currentTime + (w || 0), o = c.createOscillator(), g = c.createGain();
    o.type = 'triangle'; o.frequency.value = f;
    g.gain.setValueAtTime(0.0001, t); g.gain.exponentialRampToValueAtTime(0.4, t + 0.02); g.gain.exponentialRampToValueAtTime(0.0001, t + d);
    o.connect(g); g.connect(c.destination); o.start(t); o.stop(t + d + 0.02);
  }
  function play(kind) {
    var ok = false;
    if (soundOk()) {
      try {
        if (kind === 'call') { tone(880, 0.2); tone(1175, 0.2, 0.25); tone(1568, 0.4, 0.5); }
        else { tone(784, 0.15); tone(1047, 0.3, 0.16); }
        ok = true;
      } catch (e) { ok = false; }
    }
    cueLog.push({ cue: kind, played: ok, t: Date.now() });
    return ok;
  }
  var soundBtnBox = null;
  function updateSoundBtn() {
    if (!soundBtnBox) return;
    soundBtnBox.hidden = soundOk();
  }

  /* ---------------- 화면 켜짐 유지 ---------------- */
  function keepAwake() {
    if (!('wakeLock' in navigator)) { S.noWake = true; return; }
    if (S.wake || document.visibilityState !== 'visible') return;
    navigator.wakeLock.request('screen').then(function (w) {
      S.wake = w; S.noWake = false;
      w.addEventListener('release', function () { S.wake = null; });
    }, function () { S.noWake = true; });
  }
  document.addEventListener('visibilitychange', function () { if (document.visibilityState === 'visible' && S.me) { keepAwake(); poll(); } });

  /* ---------------- 글자 크기 ---------------- */
  function fsGet() { try { return localStorage.getItem('staff_fs') || 'normal'; } catch (e) { return 'normal'; } }
  function fsSet(v) {
    try { localStorage.setItem('staff_fs', v); } catch (e) { /* 저장 안 됨 */ }
    document.documentElement.setAttribute('data-fs', v);
  }
  fsSet(fsGet());

  /* ---------------- 터치 중 카드 순서 고정 ---------------- */
  document.addEventListener('pointerdown', function () { S.touching = true; }, true);
  ['pointerup', 'pointercancel'].forEach(function (ev) {
    document.addEventListener(ev, function () { S.touching = false; S.touchEnd = Date.now(); }, true);
  });
  function touchHold() { return S.touching || Date.now() - S.touchEnd < 2000; }

  /* ---------------- 뒤로 가기 ---------------- */
  function push(screen) {
    try { history.pushState({ staff: screen }, '', location.pathname + location.search); } catch (e) { /* 무시 */ }
  }
  window.addEventListener('popstate', function () {
    if (!S.me) return;
    if (layer && !layer.hidden && !S.alert) { closeLayer(); push('again'); return; }
    leaveTo(goHome, true);
  });
  btnHome.addEventListener('click', function () { vibrate(30); leaveTo(goHome); });
  function dirty() { return S.screen === 'result' && (Object.keys(S.picks).length || Object.keys(S.out).length); }
  function leaveTo(fn, fromBack) {
    if (dirty()) {
      if (fromBack) push('again');
      sheet([
        el('p', { cls: 'say', text: '고르던 결과가 지워져요. 나갈까요?' }),
        btn('나가기', 'stop', function () { closeLayer(); S.picks = {}; S.out = {}; fn(); }),
        btn('계속 고르기', 'primary', closeLayer)
      ]);
      return;
    }
    fn();
  }

  /* ---------------- 덮는 화면 ---------------- */
  function sheet(kids, full) {
    clear(layer);
    layer.className = 'layer' + (full ? ' full' : '');
    layer.appendChild(el('div', { cls: 'sheet', role: 'dialog', 'aria-modal': 'true' }, kids));
    layer.hidden = false;
  }
  function closeLayer() {
    layer.hidden = true; clear(layer);
    if (S.screen === 'market') setTimeout(focusSearch, 0);   // 덮는 화면을 닫으면 이름 입력칸으로 다시
  }

  function setBottom(text, button) {
    clear(bottom);
    if (!text && !button) { bottom.hidden = true; return; }
    if (text) bottom.appendChild(el('p', { cls: 'what', text: text }));
    if (button) bottom.appendChild(button);
    bottom.hidden = false;
  }

  /* ================================================================ 로그인 */
  var pinBuf = '';
  function staffNo() {
    var m = /[?&]n=(\d{1,4})/.exec(location.search);
    if (m) { try { localStorage.setItem('staff_no', m[1]); } catch (e) { /* 무시 */ } return m[1]; }
    try { return localStorage.getItem('staff_no') || ''; } catch (e) { return ''; }
  }
  function showLogin(msg) {
    S.me = null; S.screen = 'login';
    btnHome.hidden = true; who.textContent = '';
    closeLayer(); setBottom();
    pinBuf = '';
    var no = staffNo();
    var other = btn('다른 담당이에요', '', function () {
      try { localStorage.removeItem('staff_no'); history.replaceState(null, '', '/staff'); } catch (e) { /* 무시 */ }
      showLogin();
    }, { id: 'login-other' });
    other.hidden = true;
    clear(app);
    var title = el('h1', { id: 'login-title', text: '비밀번호 4자리를 눌러 주세요' });
    var dots = el('div', { cls: 'dots', 'aria-hidden': 'true' });
    var note = el('p', { cls: 'msg-bad', id: 'login-msg', role: 'alert', text: msg || '' });
    for (var i = 0; i < 4; i++) dots.appendChild(el('span', { cls: 'dot' }));
    app.appendChild(title);
    app.appendChild(dots);
    app.appendChild(note);
    app.appendChild(numpad(function (k) {
      if (k === 'del') pinBuf = pinBuf.slice(0, -1);
      else if (k === 'clr') pinBuf = '';
      else if (pinBuf.length < 4) pinBuf += k;
      Array.prototype.forEach.call(dots.children, function (d, j) { d.classList.toggle('on', j < pinBuf.length); });
      note.textContent = '';
      if (pinBuf.length === 4) submitPin(no, note, dots);
    }, true));
    app.appendChild(other);
    api('/api/staff/hint' + (no ? '?n=' + encodeURIComponent(no) : '')).then(function (d) {
      if (d.ok && no && !d.staff) no = '';   // 지워진 담당 번호
      if (d.ok && d.staff) other.hidden = false;
      if (d.ok && d.staff && d.staff.name) title.textContent = d.staff.name + ' 선생님, 비밀번호 4자리를 눌러 주세요';
      if (d.ok && d.point_name) S.pn = d.point_name;
    });
  }
  function numpad(onKey, login) {
    var pad = el('div', { cls: 'pad', id: login ? 'login-pad' : 'num-pad' });
    ['1', '2', '3', '4', '5', '6', '7', '8', '9'].forEach(function (k) {
      pad.appendChild(btn(k, '', function () { onKey(k); }));
    });
    pad.appendChild(btn('0', '', function () { onKey('0'); }));
    pad.appendChild(btn('지우기', 'word', function () { onKey('del'); }, { id: login ? 'pin-del' : 'num-del' }));
    return pad;
  }
  function submitPin(no, note, dots) {
    var pin = pinBuf;
    note.textContent = '확인하는 중…';
    api('/api/staff/login', { pin: pin, no: no || null }).then(function (d) {
      pinBuf = '';
      Array.prototype.forEach.call(dots.children, function (x) { x.classList.remove('on'); });
      if (d.choose) { chooseDuty(pin, d.choose); return; }
      if (!d.ok) {
        note.textContent = d.locked ? '비밀번호를 여러 번 틀려 5분 동안 잠겼어요. 관리자 선생님께 알려 주세요.'
          : (d.net ? d.error : '비밀번호가 맞지 않아요. 다시 눌러 주세요.');
        vibrate([80, 60, 80]);
        return;
      }
      loggedIn(d);
    });
  }
  function loggedIn(d) {
    try { localStorage.setItem('staff_no', String(d.no)); } catch (e) { /* 무시 */ }
    start(d.first);
  }
  /* v4.10.3 처음 비밀번호는 여러 선생님이 같아서, 맡은 일을 한 번 고른다(다음부터는 이 휴대폰이 기억) */
  function chooseDuty(pin, list) {
    clear(app);
    var note = el('p', { cls: 'msg-bad', id: 'login-msg', role: 'alert' });
    app.appendChild(el('h1', { id: 'login-title', text: '어느 담당 선생님이세요?' }));
    app.appendChild(note);
    list.forEach(function (x) {
      var one = btn(x.name + (x.duty ? ' (' + x.duty + ')' : ''), 'primary', function (b) {
        busy(b, '들어가는 중…');
        api('/api/staff/login', { pin: pin, no: x.no }).then(function (d) {
          unbusy(b);
          if (!d.ok) { note.textContent = d.error || '안 됐어요. 다시 눌러 주세요.'; return; }
          loggedIn(d);
        });
      });
      one.setAttribute('data-no', x.no);
      app.appendChild(one);
    });
    app.appendChild(btn('← 비밀번호 다시 누르기', '', function () { showLogin(); }));
  }
  /* v4.10.3 바로 로그인 QR: /staff?n=번호#k=키 ('#' 뒤는 서버로 가지 않아 직접 보낸다) */
  function qrKey() {
    var m = /[#&]k=([\w-]+)/.exec(location.hash);
    return m ? m[1] : '';
  }
  function qrLogin(key) {
    clear(app);
    app.appendChild(el('h1', { id: 'login-title', text: '들어가는 중이에요…' }));
    api('/api/staff/login', { key: key }).then(function (d) {
      if (d.net) {
        clear(app);
        app.appendChild(el('p', { cls: 'box warn', role: 'alert', text: d.error }));
        app.appendChild(btn('다시 해 보기', 'primary', function () { qrLogin(key); }));
        return;
      }
      try { history.replaceState(null, '', location.pathname + location.search); } catch (e) { /* 무시 */ }   // 주소창·즐겨찾기에 키를 남기지 않음
      if (!d.ok) { showLogin(d.error); return; }
      loggedIn(d);
    });
  }

  /* ================================================================ 시작·첫 화면 */
  function start(first) {
    return api('/api/staff/home').then(function (d) {
      if (!d.ok) { if (d._status !== 401) showLogin(d.error); return; }
      S.home = d; S.me = d.me; S.pn = d.point_name || '포인트';
      who.textContent = d.me.name + ' 선생님';
      btnHome.hidden = false;
      document.getElementById('rh-line').hidden = !d.rehearsal;
      keepAwake();
      goHome();
      if (first) firstGuide();
      if (!S.pollTimer) S.pollTimer = setInterval(poll, 3000);
    });
  }
  function kind() {
    var me = S.me || {};
    var n = (me.stations || []).length;
    if (me.nfc && !n && !me.market) return 'nfc';   // v4.6.4 NFC 등록 담당(staff_nfc.js)
    if (me.market && !n) return 'market';
    if (!me.market && n === 1) return 'one';
    return 'many';
  }
  function goHome() {
    closeLayerIfNotAlert();
    S.picks = {}; S.out = {}; S.form = null; S.saveErr = '';
    var k = kind();
    if (k === 'nfc') { if (window.XNfc) window.XNfc.show(); return; }
    if (k === 'market') { showMarket(); return; }
    if (k === 'one') { showGame(S.me.stations[0]); return; }
    showCards();
  }
  function closeLayerIfNotAlert() { if (!S.alert) closeLayer(); }

  function firstGuide() {
    var ios = /iPhone|iPad|iPod/.test(navigator.userAgent);
    sheet([
      el('h1', { text: '📲 첫 화면에 추가해 두세요' }),
      el('p', { text: '다음부터는 휴대폰 첫 화면의 아이콘만 누르면 바로 열려요.' }),
      el('div', { cls: 'pics' }, ios ? [
        pic(['s', '', ''], '① 아래 가운데 [공유] 버튼을 눌러요'),
        pic(['', 's', ''], '② [홈 화면에 추가]를 눌러요'),
        pic(['', '', 'g'], '③ 오른쪽 위 [추가]를 눌러요')
      ] : [
        pic(['s', '', ''], '① 오른쪽 위 점 세 개(⋮)를 눌러요'),
        pic(['', 's', ''], '② [홈 화면에 추가]를 눌러요'),
        pic(['', '', 'g'], '③ [추가]를 눌러요')
      ]),
      btn('다 했어요', 'go', closeLayer),
      btn('다음에 할게요', '', closeLayer)
    ], true);
  }
  function pic(bars, cap) {
    var ph = el('div', { cls: 'phone', 'aria-hidden': 'true' });
    bars.forEach(function (b) { ph.appendChild(el('i', { cls: b })); });
    return el('div', { cls: 'pic' }, [ph, el('p', { cls: 'cap', text: cap })]);
  }

  /* ================================================================ 여러 게임: 카드(급한 순서) */
  function cardOrder(cards) {
    var calls = {};
    (S.home.calls || []).forEach(function (c) { calls[c.station_id] = 1; });
    return cards.slice().sort(function (a, b) {
      var ca = calls[a.id] ? 0 : 1, cb = calls[b.id] ? 0 : 1;
      return (ca - cb) || (a.urgency - b.urgency) || (a.name < b.name ? -1 : 1);
    });
  }
  function showCards() {
    S.screen = 'home'; S.sid = null;
    setBottom();
    renderCards();
    push('home');
  }
  function renderCards() {
    var d = S.home;
    clear(app);
    app.appendChild(el('h1', { text: '내가 맡은 일' }));
    soundBtnBox = el('div', { hidden: soundOk() }, [btn('🔔 알림 소리 켜기', 'primary', function () { unlockSound(); play('ok'); })]);
    app.appendChild(soundBtnBox);
    if (S.noWake) app.appendChild(el('p', { cls: 'box soft', text: '휴대폰 화면 자동 꺼짐 시간을 10분으로 바꿔 주세요' }));
    if (S.me.market) {
      app.appendChild(el('section', { cls: 'card', 'data-card': 'market' }, [
        el('div', { cls: 'head' }, [el('span', { cls: 'emo', text: '🎅' }), el('span', { cls: 'nm', text: '산타 마켓' })]),
        el('p', { text: S.pn + ' 주기·빼기' }),
        btn('🎅 산타 마켓 열기', 'primary', function () { showMarket(); })
      ]));
    }
    if (S.me.nfc) {   // v4.6.4
      app.appendChild(el('section', { cls: 'card', 'data-card': 'nfc' }, [
        el('div', { cls: 'head' }, [el('span', { cls: 'emo', text: '📡' }), el('span', { cls: 'nm', text: 'NFC 태그' })]),
        el('p', { text: (d.nfc && d.nfc.problem_count) ? '문제 있는 태그 ' + d.nfc.problem_count + '개' : '태그 등록·확인' }),
        btn('📡 NFC 태그 열기', 'primary', function () { if (window.XNfc) window.XNfc.show(); })
      ]));
    }
    S.order = cardOrder(d.cards || []).map(function (c) { return c.id; });
    S.order.forEach(function (id) {
      var c = (d.cards || []).filter(function (x) { return x.id === id; })[0];
      app.appendChild(stationCard(c));
    });
    if (!(d.cards || []).length && !S.me.market && !S.me.nfc) app.appendChild(el('p', { cls: 'box', text: '맡은 게임이 없어요. 관리자 선생님께 알려 주세요.' }));
    app.appendChild(btn('기타 ▾', '', otherSheet, { id: 'btn-other' }));
  }
  function stationCard(c) {
    var t = c.task || {};
    var wait = t.state === 'result_wait';
    var kids = [
      el('div', { cls: 'head' }, [el('span', { cls: 'emo', text: c.emoji }), el('span', { cls: 'nm', text: c.name })]),
      el('p', { cls: 'st', text: t.label || '' }),
      el('p', { text: t.text || '' })
    ];
    if (wait) kids.push(el('p', { cls: 'alert', text: '학생들이 기다려요' }));
    if (c.calls) kids.push(el('p', { cls: 'alert', text: '🔔 학생이 불렀어요 · ' + (c.call_kinds || []).join(', ') }));
    if (t.button) kids.push(btn(t.button, t.state === 'result_wait' || t.state === 'playing' ? 'go' : 'primary', function (b) { doTask(c.id, t, b); }));
    kids.push(btn('이 게임 화면 열기', '', function () { showGame(c.id); }));
    return el('section', { cls: 'card' + (wait ? ' wait' : ''), 'data-card': c.id, 'data-state': t.state }, kids);
  }

  /* ================================================================ 한 게임 화면 */
  function isBoard(sid) { return ((S.home && S.home.cards) || []).some(function (c) { return c.id === sid && c.auto_match; }); }
  function showGame(sid) {
    if (isBoard(sid) && window.XManage) {   // v4.10.0 자동 매칭 게임: 승·패 고르기 + 최근 기록 고치기(manage.js, 스스로 새로 고침)
      S.screen = 'board'; S.sid = sid;
      clear(app); setBottom();
      push('board');
      soundBtnBox = el('div', { hidden: soundOk() }, [btn('🔔 알림 소리 켜기', 'primary', function () { unlockSound(); play('ok'); })]);
      var box = el('div', { cls: 'row' });
      app.appendChild(soundBtnBox);
      app.appendChild(box);
      app.appendChild(btn('기타 ▾', '', otherSheet, { id: 'btn-other' }));
      window.XManage.mount(box, sid, { onLogin: function () { showLogin(); } });
      return Promise.resolve();
    }
    S.screen = 'game'; S.sid = sid;
    clear(app); setBottom('불러오는 중…');
    push('game');
    return loadGame();
  }
  function loadGame() {
    var sid = S.sid;
    return api('/api/staff/station/' + encodeURIComponent(sid)).then(function (d) {
      if (S.screen !== 'game' || S.sid !== sid) return;
      if (!d.ok) { if (!d.net) { clear(app); app.appendChild(el('p', { cls: 'box warn', text: d.error || '열 수 없어요.' })); setBottom(); } return; }
      var key = JSON.stringify([d.card, d.matches, d.queue.length, d.undo && d.undo.match_id, d.calls, d.station.paused]);
      if (key === S.gameKey && app.firstChild) return;   // 바뀐 것이 없으면 그대로(화면 흔들림 없음)
      S.gameKey = key;
      S.detail = d;
      renderGame(d);
    });
  }
  function renderGame(d) {
    var s = d.station, t = d.card.task || {};
    clear(app);
    soundBtnBox = el('div', { hidden: soundOk() }, [btn('🔔 알림 소리 켜기', 'primary', function () { unlockSound(); play('ok'); })]);
    app.appendChild(soundBtnBox);
    app.appendChild(el('h1', { id: 'game-title', text: s.emoji + ' ' + s.name }));
    app.appendChild(el('div', { cls: 'box' + (t.state === 'result_wait' ? ' warn' : ''), id: 'game-state', 'data-state': t.state }, [
      el('p', { cls: 'say', text: t.label || '' }),
      t.state === 'result_wait' ? el('p', { cls: 'alert', text: '학생들이 기다려요' }) : null
    ]));
    (d.calls || []).forEach(function (c) {
      if (c.status === 'open') app.appendChild(el('p', { cls: 'box warn', text: '🔔 학생이 불렀어요 · ' + c.kind_label }));
    });
    d.matches.forEach(function (m) {
      var box = el('div', { cls: 'box soft' }, [el('h2', { text: m.status === 'gather' ? '오는 학생' : '경기하는 학생' })]);
      m.participants.forEach(function (p) {
        box.appendChild(el('p', { cls: 'big-name', text: p.name + (m.status === 'gather' ? (p.arrived ? ' ✅ 왔어요' : ' ⏳ 오는 중') : '') }));
      });
      app.appendChild(box);
    });
    app.appendChild(el('p', { cls: 'say', id: 'queue-line', text: d.queue.length ? '줄 선 학생 ' + d.queue.length + '명' : '줄 선 학생이 없어요' }));
    if (d.undo) {
      app.appendChild(btn('↩ 방금 결과 되돌리기', 'stop', function (b) { undoResult(d.undo, b); }, { id: 'btn-undo' }));
    }
    app.appendChild(btn('기타 ▾', '', otherSheet, { id: 'btn-other' }));
    renderGameBottom(t);
    updateSoundBtn();
  }
  function renderGameBottom(t) {
    if (!t || !t.button) { setBottom(t ? t.text : ''); return; }
    var b = btn(t.button, t.state === 'result_wait' || t.state === 'playing' ? 'go' : 'primary', function (x) { doTask(S.sid, t, x); }, { id: 'btn-now' });
    if (t.blink) b.classList.add('blink');
    setBottom(t.text, b);
  }
  function busy(b, text) { if (b) { b.dataset.busy = '1'; b.dataset.label = b.textContent; b.textContent = text || '저장하는 중…'; } }
  function unbusy(b) { if (b && b.dataset.busy === '1') { b.dataset.busy = ''; b.textContent = b.dataset.label; } }
  function doTask(sid, t, b) {
    if (t.action === 'result') { showResult(sid, t.match_id); return; }
    var body = { match_id: t.match_id || null };
    busy(b, '하는 중…');
    api('/api/staff/station/' + encodeURIComponent(sid) + '/' + t.action, body).then(function (d) {
      unbusy(b);
      if (!d.ok) { say(d.error || '안 됐어요. 다시 눌러 주세요.'); return; }
      S.gameKey = null;
      refreshNow();
    });
  }
  function say(text) {
    sheet([el('p', { cls: 'say', role: 'alert', text: text }), btn('확인', 'primary', closeLayer)]);
  }
  function refreshNow() {
    return api('/api/staff/home').then(function (d) {
      if (d.ok) S.home = d;
      if (S.screen === 'game') return loadGame();
      if (S.screen === 'home') renderCards();
    });
  }
  function undoResult(u, b) {
    sheet([
      el('p', { cls: 'say', text: '방금 넣은 결과를 지울까요? 준 ' + S.pn + '도 돌려받아요.' }),
      el('p', { text: u.summary || '' }),
      btn('↩ 네, 되돌려요', 'stop', function (x) {
        busy(x, '되돌리는 중…');
        api('/api/staff/station/' + encodeURIComponent(S.sid) + '/undo_result', { match_id: u.match_id }).then(function (d) {
          closeLayer();
          if (!d.ok) { say(d.error || '되돌리지 못했어요.'); return; }
          S.gameKey = null; refreshNow();
        });
      }),
      btn('그대로 둘게요', 'primary', closeLayer)
    ]);
  }

  /* ---------------- [기타 ▾] ---------------- */
  function otherSheet() {
    var kids = [el('h1', { text: '기타' })];
    var d = S.screen === 'game' ? S.detail : null;
    if (S.screen === 'result' && S.step === 1) {
      kids.push(btn(S.excludeMode ? '빼기 그만하기' : '참가 안 한 학생 빼기', '', function () {
        S.excludeMode = !S.excludeMode; closeLayer(); renderResult();
      }, { id: 'btn-exclude' }));
    }
    if (d) {
      kids.push(btn('줄 보기', '', function () { queueSheet(d); }));
      kids.push(btn(d.station.paused ? '▶ 다시 열기' : '⏸ 잠시 멈춤', '', function (b) {
        busy(b, '하는 중…');
        api('/api/staff/station/' + encodeURIComponent(S.sid) + '/' + (d.station.paused ? 'reopen' : 'pause'), {}).then(function () {
          closeLayer(); S.gameKey = null; refreshNow();
        });
      }));
      var open = d.matches.filter(function (m) { return m.status !== 'done'; })[0];
      if (open) kids.push(btn('경기 취소', 'stop', function () {
        sheet([el('p', { cls: 'say', text: '이 경기를 취소할까요? ' + S.pn + '는 주지 않아요.' }),
          btn('네, 취소해요', 'stop', function (b) {
            busy(b, '하는 중…');
            api('/api/staff/station/' + encodeURIComponent(S.sid) + '/cancel_match', { match_id: open.id }).then(function (r) {
              closeLayer(); if (!r.ok) say(r.error || '안 됐어요.'); S.gameKey = null; refreshNow();
            });
          }),
          btn('아니요', 'primary', closeLayer)]);
      }));
    }
    if (S.me && S.me.market && kind() !== 'market' && S.screen !== 'market') kids.push(btn('🎅 산타 마켓', '', function () { closeLayer(); showMarket(); }));
    if (S.screen === 'market') kids.push(btn('최근 기록 보기', '', function () { closeLayer(); showRecent(); }));
    if (S.me && S.me.nfc && window.XNfc) window.XNfc.otherItems(kids);   // v4.6.4
    kids.push(btn('도움말', '', helpSheet));
    var fs = fsGet();
    kids.push(el('h2', { text: '글자 크기' }));
    kids.push(el('div', { cls: 'fs-row' }, [['normal', '보통'], ['large', '크게'], ['xlarge', '아주 크게']].map(function (x) {
      return btn(x[1], fs === x[0] ? 'on' : '', function () { fsSet(x[0]); otherSheet(); }, { id: 'fs-' + x[0] });
    })));
    kids.push(btn('나가기(로그아웃)', 'stop', function () {
      api('/api/staff/logout', {}).then(function () { showLogin(); });
    }));
    kids.push(btn('닫기', 'primary', closeLayer));
    sheet(kids);
  }
  function queueSheet(d) {
    var kids = [el('h1', { text: '줄 선 학생' })];
    if (!d.queue.length) kids.push(el('p', { cls: 'say', text: '기다리는 학생이 없어요' }));
    d.queue.forEach(function (q) { kids.push(el('p', { cls: 'list-line big-name', text: q.pos + '. ' + q.name })); });
    kids.push(btn('닫기', 'primary', closeLayer));
    sheet(kids);
  }
  var HELP = {
    board: ['학생이 태그를 찍으면 이 화면에 저절로 나와요.',
      '이긴 학생은 승리, 진 학생은 패배나 실패를 누르고 결과 저장을 눌러요.',
      '잘못 넣었으면 아래 최근 기록에서 고치기를 눌러요.'],
    game: ['화면 아래 큰 버튼 하나만 누르면 돼요. 버튼 글자가 지금 할 일이에요.',
      '결과는 두 번만 눌러요. 이긴 학생 이름을 누르고 다음, 그리고 맞아요 저장.',
      '잘못 넣었으면 5분 안에 방금 결과 되돌리기를 눌러요.'],
    market: ['학생 이름을 두세 글자만 입력하고, 나온 이름을 눌러요.',
      '포인트 주기나 포인트 빼기를 누르고, 숫자판으로 숫자를 넣어요.',
      '확인 화면에서 바뀌는 값을 보고 맞아요를 눌러요.']
  };
  function helpSheet() {
    var m = S.screen.indexOf('market') === 0 || kind() === 'market';
    var lines = HELP[m ? 'market' : S.screen === 'board' ? 'board' : 'game'];
    if (S.screen.indexOf('nfc') === 0 && window.XNfc) lines = window.XNfc.help();   // v4.6.4
    var kids = [el('h1', { text: '도움말' }), el('div', { cls: 'pics' }, [
      pic(['', '', 'g'], '① ' + lines[0]), pic(['', 'g', 's'], '② ' + lines[1]), pic(['g', 's', ''], '③ ' + lines[2])
    ])];
    if (S.detail && S.screen === 'game' && (S.detail.station.safety_notes || []).length) {
      kids.push(el('h2', { text: '⚠️ 안전 안내' }));
      S.detail.station.safety_notes.forEach(function (x) { kids.push(el('p', { text: '• ' + x })); });
    }
    if (window.speechSynthesis) kids.push(btn('🔊 읽어 주기', '', function () {
      try {
        speechSynthesis.cancel();
        var u = new SpeechSynthesisUtterance(lines.join(' ').replace(/포인트/g, S.pn));
        u.lang = 'ko-KR'; u.rate = 0.9; speechSynthesis.speak(u);
      } catch (e) { /* 읽기 안 됨 */ }
    }, { id: 'btn-read' }));
    if (S.noWake) kids.push(el('p', { cls: 'box soft', text: '휴대폰 화면 자동 꺼짐 시간을 10분으로 바꿔 주세요' }));
    kids.push(btn('닫기', 'primary', closeLayer));
    sheet(kids);
  }

  /* ================================================================ 결과 입력(두 단계) */
  function showResult(sid, mid) {
    S.screen = 'result'; S.sid = sid; S.mid = mid; S.step = 1; S.picks = {}; S.out = {}; S.excludeMode = false; S.saveErr = '';
    clear(app); setBottom('불러오는 중…');
    push('result');
    api('/api/stations/match/' + mid + '/form').then(function (d) {
      if (S.screen !== 'result') return;
      if (!d.ok) { clear(app); app.appendChild(el('p', { cls: 'box warn', text: d.error || '열 수 없어요.' })); setBottom('', btn('← 돌아가기', 'primary', function () { showGame(sid); })); return; }
      S.form = d;
      renderResult();
    });
  }
  function loserMode() { return S.form && S.form.station.result_mode === 'pick_loser'; }
  function outcomeOf(id) {
    if (S.out[id]) return 'excluded';
    var any = Object.keys(S.picks).length > 0;
    if (!any) return null;
    var picked = !!S.picks[id];
    if (loserMode()) return picked ? 'lose' : 'win';
    return picked ? 'win' : 'lose';
  }
  function renderResult() {
    var f = S.form, st = f.station;
    clear(app);
    if (S.step === 1) {
      app.appendChild(el('h1', { id: 'result-q', text: S.excludeMode ? '참가 안 한 학생을 눌러 주세요' : (loserMode() ? '진 사람을 눌러 주세요' : '이긴 사람을 눌러 주세요') }));
      if (st.result_question && !S.excludeMode) app.appendChild(el('p', { cls: 'sub', text: st.result_question }));
      var box = el('div', { cls: 'names', id: 'pick-list' });
      f.participants.forEach(function (p) {
        var id = String(p.student_id), o = outcomeOf(id);
        var cls = 'name-card' + (o === 'win' ? ' win' : o === 'lose' ? ' lose' : o === 'excluded' ? ' out' : '');
        var tag = o === 'win' ? '🏆 승리' : o === 'lose' ? '패배' : o === 'excluded' ? '빠짐(참가 안 함)' : '';
        var b = el('button', { type: 'button', cls: cls, 'data-sid': id, 'aria-pressed': S.picks[id] ? 'true' : 'false' }, [
          el('span', { cls: 'n', text: p.name }), el('span', { cls: 'g', text: p.grade || '' }), el('span', { cls: 'tagline', text: tag })
        ]);
        b.addEventListener('click', function () {
          vibrate(20);
          if (S.excludeMode) { if (S.out[id]) delete S.out[id]; else { S.out[id] = 1; delete S.picks[id]; } }
          else if (!S.out[id]) { if (S.picks[id]) delete S.picks[id]; else S.picks[id] = 1; }
          renderResult();
        });
        box.appendChild(b);
      });
      app.appendChild(box);
      if (S.excludeMode) app.appendChild(btn('빼기 끝', 'primary', function () { S.excludeMode = false; renderResult(); }));
      app.appendChild(btn('기타 ▾', '', otherSheet, { id: 'btn-other' }));
      var n = Object.keys(S.picks).length;
      var left = f.participants.filter(function (p) { return !S.out[String(p.student_id)]; }).length;
      setBottom(n ? '' : (loserMode() ? '진 사람을 한 명 이상 눌러 주세요' : '이긴 사람을 한 명 이상 눌러 주세요'),
        btn('다음 ▶', 'go', function () { S.step = 2; renderResult(); }, { id: 'btn-next', disabled: !n || !left }));
      return;
    }
    // 2단계: 확인
    var groups = { win: [], lose: [], excluded: [] };
    f.participants.forEach(function (p) { groups[outcomeOf(String(p.student_id))].push(p.name); });
    app.appendChild(el('h1', { text: '이대로 저장할까요?' }));
    var sum = el('div', { cls: 'box', id: 'result-sum' });
    if (groups.win.length) sum.appendChild(el('p', { cls: 'big-name', text: '🏆 승리: ' + groups.win.join(', ') + ' (+' + st.coins_win_now + ')' }));
    if (groups.lose.length) sum.appendChild(el('p', { cls: 'big-name', text: '패배: ' + groups.lose.join(', ') + ' (+' + st.coins_lose_now + ')' }));
    if (groups.excluded.length) sum.appendChild(el('p', { cls: 'say', text: '빠짐: ' + groups.excluded.join(', ') + ' (+0)' }));
    app.appendChild(sum);
    if (S.saveErr) app.appendChild(el('p', { cls: 'msg-bad', role: 'alert', id: 'save-err', text: S.saveErr }));
    app.appendChild(el('div', { cls: 'row' }, [
      btn(S.saveErr ? '다시 저장' : '✅ 맞아요, 저장', 'go huge', saveResult, { id: 'btn-save' }),
      btn('↩ 다시 고르기', '', function () { S.step = 1; S.saveErr = ''; renderResult(); }, { id: 'btn-repick' })
    ]));
    setBottom();
  }
  function saveResult(b) {
    if (S.saving) return;
    S.saving = true;
    busy(b, '저장하는 중…');
    var outs = {};
    S.form.participants.forEach(function (p) { outs[String(p.student_id)] = outcomeOf(String(p.student_id)); });
    api('/api/stations/match/' + S.mid + '/result', { outcomes: outs, confirmed: true }).then(function (d) {
      S.saving = false;
      if (!d.ok) {
        S.saveErr = '저장이 안 됐어요.' + (d.net ? ' ' + NET + ' 확인해 주세요.' : (d.error ? ' ' + d.error : ''));
        renderResult();
        return;
      }
      S.picks = {}; S.out = {};
      play('ok'); vibrate(60);
      S.screen = 'saved';
      clear(app); setBottom();
      app.appendChild(el('p', { cls: 'done', role: 'status', id: 'saved', text: '저장했어요!' }));
      var sid = S.sid;
      setTimeout(function () { if (S.screen === 'saved') { S.gameKey = null; if (kind() === 'many') showCards(); else showGame(sid); } }, 2000);
    });
  }

  /* ================================================================ 호출 알림 */
  function checkCalls() {
    var calls = (S.home && S.home.calls) || [];
    if (S.alert && S.alert.nfc_key) {   // v4.6.4 문제 태그 알림: 문제가 없어지면 닫는다
      var live = ((S.home.nfc && S.home.nfc.problems) || []).some(function (p) { return p.key === S.alert.nfc_key; });
      if (!live) stopAlert();
      return;
    }
    if (S.alert) {
      var still = calls.some(function (c) { return c.call_id === S.alert.call_id; });
      if (!still) stopAlert();
      return;
    }
    var c = calls.filter(function (x) { return !S.acked[x.call_id]; })[0];
    if (c) { showAlert(c); return; }
    var p = ((S.home && S.home.nfc && S.home.nfc.problems) || []).filter(function (x) { return !nfcAcked(x.key); })[0];
    if (p) showNfcAlert(p);
  }
  /* v4.6.4 새 문제 태그 → 호출 알림과 같은 전체 화면 알림 + 소리 + 진동(30초마다 최대 3번). 확인한 것은 이 휴대폰에 기억 */
  function nfcAcked(k) {
    if (S.acked['n:' + k]) return true;
    try { return (JSON.parse(localStorage.getItem('staff_nfc_acked') || '[]')).indexOf(k) >= 0; } catch (e) { return false; }
  }
  function nfcAck(k) {
    S.acked['n:' + k] = 1;
    try {
      var a = JSON.parse(localStorage.getItem('staff_nfc_acked') || '[]');
      a.push(k); localStorage.setItem('staff_nfc_acked', JSON.stringify(a.slice(-200)));
    } catch (e) { /* 저장 안 됨 */ }
  }
  function showNfcAlert(p) {
    S.alert = { nfc_key: p.key }; S.alertCount = 0;
    sheet([
      el('p', { cls: 'call-emo', text: '🔔' }),
      el('p', { cls: 'call-big', id: 'call-text', text: p.text.replace(/^🔔\s*/, '') }),
      el('p', { cls: 'say', text: p.sub || '' }),
      btn('확인', 'go huge', function () {
        nfcAck(p.key); stopAlert();
        if (window.XNfc) window.XNfc.openProblem(p);
      }, { id: 'btn-call-ok' })
    ], true);
    ring();
    S.alertTimer = setInterval(function () { if (S.alertCount >= 3) { clearInterval(S.alertTimer); return; } ring(); }, 30000);
  }
  function showAlert(c) {
    S.alert = c; S.alertCount = 0;
    sheet([
      el('p', { cls: 'call-emo', text: '🔔' }),
      el('p', { cls: 'call-big', id: 'call-text', text: c.emoji + ' ' + c.station_name + '에서 불렀어요' }),
      el('p', { cls: 'say', text: c.kind_label }),
      btn('확인', 'go huge', function (b) {
        busy(b, '확인하는 중…');
        var sid = c.station_id;
        S.acked[c.call_id] = 1;
        api('/api/staff/station/' + encodeURIComponent(sid) + '/ack', { call_id: 'c' + c.call_id }).then(function () {
          stopAlert(); showGame(sid);
        });
      }, { id: 'btn-call-ok' })
    ], true);
    ring();
    S.alertTimer = setInterval(function () { if (S.alertCount >= 3) { clearInterval(S.alertTimer); return; } ring(); }, 30000);
  }
  function ring() { S.alertCount++; play('call'); vibrate([300, 150, 300, 150, 300]); }
  function stopAlert() { if (S.alertTimer) clearInterval(S.alertTimer); S.alertTimer = null; S.alert = null; closeLayer(); }

  /* ================================================================ 3초마다 */
  function poll() {
    if (!S.me || document.visibilityState === 'hidden') return;
    api('/api/staff/home').then(function (d) {
      if (!d.ok) return;
      S.home = d;
      document.getElementById('rh-line').hidden = !d.rehearsal;
      checkCalls();
      if (S.screen === 'home') {
        if (!layer.hidden || touchHold()) { S.pendingRender = true; return; }
        var order = cardOrder(d.cards || []).map(function (c) { return c.id; });
        var key = JSON.stringify([order, d.cards.map(function (c) { return [c.task, c.calls]; })]);
        if (key !== S.cardsKey) { S.cardsKey = key; renderCards(); }
      } else if (S.screen === 'game' && layer.hidden) {
        loadGame();
      } else if (S.screen.indexOf('nfc') === 0 && window.XNfc && layer.hidden && !touchHold()) {
        window.XNfc.poll();
      }
    });
  }
  setInterval(function () {   // 누르기를 멈추고 2초 지나면 미뤄 둔 순서 바꾸기
    if (S.pendingRender && S.screen === 'home' && layer.hidden && !touchHold()) { S.pendingRender = false; S.cardsKey = null; renderCards(); }
  }, 500);

  /* ================================================================ 산타 마켓 (v4.6.2 검색 · v4.6.3 주기·빼기) */
  function showMarket(keepQuery) {
    S.screen = 'market'; S.sid = null;
    var M = S.m;
    if (!keepQuery) { M.q = ''; M.results = []; }
    M.st = null; M.kind = null; M.amount = ''; M.reason = ''; M.rid = null; M.err = '';
    setBottom();
    clear(app);
    push('market');
    var cfgP = M.cfg ? Promise.resolve() : api('/api/staff/market/config').then(function (d) { if (d.ok) M.cfg = d; });
    app.appendChild(el('h1', { text: '🎅 학생 찾기' }));
    var input = el('input', { cls: 'search', id: 'm-search', type: 'search', placeholder: '학생 이름을 입력하세요', autocomplete: 'off',
      autocapitalize: 'off', spellcheck: 'false', enterkeyhint: 'search', 'aria-label': '학생 이름', lang: 'ko' });
    input.value = M.q;
    var clr = btn('지우기', '', function () { input.value = ''; M.q = ''; search(''); focusSearch(); }, { id: 'm-clear' });
    app.appendChild(el('div', { cls: 'search-wrap' }, [input, clr]));
    var res = el('div', { cls: 'results', id: 'm-results', 'aria-live': 'polite' });
    app.appendChild(res);
    app.appendChild(btn('기타 ▾', '', otherSheet, { id: 'btn-other' }));
    var timer = null;
    function kick() {
      if (timer) clearTimeout(timer);
      timer = setTimeout(function () { search(input.value); }, 200);
    }
    input.addEventListener('input', kick);
    input.addEventListener('compositionupdate', kick);   // 한글 조합 중에도("김ㅎ") 바로 찾기
    input.addEventListener('compositionend', kick);
    input.addEventListener('keydown', function (e) {
      if (e.key === 'Enter') {
        e.preventDefault();
        if (M.results.length === 1) pickStudent(M.results[0]);
      }
    });
    fitList();
    cfgP.then(function () { search(M.q); });
    focusSearch();
  }
  function focusSearch() {
    var i = document.getElementById('m-search');
    if (!i) return;
    try { i.focus({ preventScroll: true }); } catch (e) { i.focus(); }
    if (document.activeElement !== i || /iPhone|iPad|iPod/.test(navigator.userAgent)) {   // iOS 는 키보드를 스스로 올리지 않을 수 있음 → 크게 표시
      i.classList.remove('nudge'); void i.offsetWidth; i.classList.add('nudge');
    }
  }
  function fitList() {
    var res = document.getElementById('m-results');
    if (!res) return;
    var vv = window.visualViewport;
    var h = vv ? vv.height : window.innerHeight;
    var top = res.getBoundingClientRect().top;
    res.style.maxHeight = Math.max(160, h - Math.max(0, top) - 16) + 'px';
  }
  if (window.visualViewport) window.visualViewport.addEventListener('resize', fitList);
  window.addEventListener('resize', fitList);

  function search(q) {
    var M = S.m;
    M.q = q;
    var seq = ++M.seq;
    api('/api/staff/market/search?q=' + encodeURIComponent(q || '')).then(function (d) {
      if (seq !== M.seq || S.screen !== 'market') return;
      var res = document.getElementById('m-results');
      if (!res) return;
      clear(res);
      if (!d.ok) { M.results = []; if (!d.net) res.appendChild(el('p', { cls: 'empty', text: d.error || '' })); return; }
      if (!(q || '').trim()) {
        M.results = [];
        if ((d.recent || []).length) {
          res.appendChild(el('h2', { text: '최근에 본 학생' }));
          d.recent.forEach(function (s) { res.appendChild(studentCard(s)); });
        }
        fitList();
        return;
      }
      M.results = d.students || [];
      if (!M.results.length) res.appendChild(el('p', { cls: 'empty', id: 'm-none', text: '찾는 학생이 없어요. 이름을 다시 확인해 주세요' }));
      M.results.forEach(function (s) { res.appendChild(studentCard(s)); });
      fitList();
    });
  }
  function studentCard(s) {
    var b = el('button', { type: 'button', cls: 'name-card', 'data-sid': String(s.id) }, [
      el('span', { cls: 'n', text: s.label || s.name }), el('span', { cls: 'g', text: (s.grade || '') + ' · 지금 ' + S.pn + ' ' + s.coins })
    ]);
    b.addEventListener('click', function () { vibrate(20); pickStudent(s); });
    return b;
  }
  function pickStudent(s) {
    var M = S.m;
    M.st = { id: s.id, name: s.name, grade: s.grade, coins: s.coins };
    S.screen = 'm-student';
    push('m-student');
    if (document.activeElement && document.activeElement.blur) document.activeElement.blur();
    renderStudent();
    api('/api/staff/market/student/' + s.id).then(function (d) {   // 최신 포인트
      if (d.ok && M.st && M.st.id === s.id && S.screen === 'm-student') { M.st.coins = d.student.coins; renderStudent(); }
    });
  }
  function renderStudent() {
    var M = S.m, st = M.st;
    clear(app); setBottom();
    app.appendChild(el('h1', { cls: 'big-name', id: 'm-name', text: st.name }));
    app.appendChild(el('p', { cls: 'sub', text: st.grade || '' }));
    app.appendChild(el('p', { cls: 'amount', id: 'm-now', text: '지금 ' + S.pn + ' ' + st.coins }));
    var give = btn('➕ ' + S.pn + ' 주기', 'go huge', function () { startAmount('give'); }, { id: 'm-give' });
    var take = btn('➖ ' + S.pn + ' 빼기', 'stop huge', function () { startAmount('take'); }, { id: 'm-take' });
    app.appendChild(el('div', { cls: 'row' }, [give, take]));
    app.appendChild(btn('← 다른 학생 찾기', '', function () { showMarket(); }));
  }
  function startAmount(k) {
    var M = S.m;
    M.kind = k; M.amount = ''; M.reason = ''; M.rid = null; M.err = '';
    S.screen = 'm-amount';
    push('m-amount');
    renderAmount();
  }
  function amountCheck() {
    var M = S.m, n = parseInt(M.amount || '0', 10), now = M.st.coins;
    var mx = (M.cfg && M.cfg.give_max) || 50;
    if (!M.amount || !(n > 0)) return { ok: false, msg: '' };
    if (M.kind === 'give' && n > mx) return { ok: false, msg: '한 번에 ' + mx + '까지 줄 수 있어요' };
    if (M.kind === 'take' && n > now) return { ok: false, msg: josa(S.pn, '이', '가') + ' ' + (n - now) + ' 부족해요', short: true };
    return { ok: true, n: n, after: M.kind === 'give' ? now + n : now - n };
  }
  function renderAmount() {
    var M = S.m, st = M.st;
    clear(app);
    app.appendChild(el('h1', { text: (M.kind === 'give' ? '➕ ' + S.pn + ' 주기' : '➖ ' + S.pn + ' 빼기') + ' · ' + st.name }));
    var amt = el('p', { cls: 'amount', id: 'm-amount', text: M.amount ? M.amount : '숫자를 눌러 주세요' });
    var chk = amountCheck();
    var arrow = el('p', { cls: 'arrow', id: 'm-arrow', text: chk.ok ? st.coins + ' → ' + chk.after : '지금 ' + st.coins });
    var msg = el('p', { cls: 'msg-bad', id: 'm-msg', role: 'alert', text: chk.msg || M.err || '' });
    app.appendChild(amt); app.appendChild(arrow); app.appendChild(msg);
    if (chk.short) {
      app.appendChild(btn('🎮 학생에게 "게임 하고 오세요" 알림 보내기', '', function (b) {
        busy(b, '보내는 중…');
        api('/api/staff/market/nudge', { student_id: st.id }).then(function (d) {
          unbusy(b);
          say(d.ok ? '알림을 보냈어요.' + ((d.recommend || []).length ? ' 추천 게임: ' + d.recommend.join(', ') : '') : (d.error || '보내지 못했어요.'));
        });
      }, { id: 'm-nudge' }));
    }
    app.appendChild(numpad(function (k) {
      if (k === 'del') M.amount = M.amount.slice(0, -1);
      else if (k === 'clr') M.amount = '';
      else if (M.amount.length < 5) M.amount = (M.amount === '0' ? '' : M.amount) + k;
      if (M.amount === '0') M.amount = '';
      M.err = '';
      renderAmount();
    }));
    var rs = ((M.cfg && M.cfg.reasons) || {})[M.kind] || [];
    if (rs.length) {
      app.appendChild(el('h2', { text: '이유(안 골라도 돼요)' }));
      app.appendChild(el('div', { cls: 'chips' }, rs.map(function (r) {
        var c = el('button', { type: 'button', cls: 'chip' + (M.reason === r ? ' on' : ''), text: r, 'aria-pressed': M.reason === r ? 'true' : 'false' });
        c.addEventListener('click', function () { vibrate(20); M.reason = M.reason === r ? '' : r; renderAmount(); });
        return c;
      })));
    }
    setBottom('', btn('다음 ▶', 'go', function () { M.rid = rid(); S.screen = 'm-confirm'; push('m-confirm'); renderConfirm(); }, { id: 'm-next', disabled: !chk.ok }));
  }
  function renderConfirm() {
    var M = S.m, st = M.st, chk = amountCheck();
    clear(app); setBottom();
    if (!chk.ok) { S.screen = 'm-amount'; renderAmount(); return; }
    var text = M.kind === 'give'
      ? st.name + ' 학생에게 ' + S.pn + ' ' + josa(chk.n, '을', '를') + ' 줍니다.'
      : st.name + ' 학생의 ' + S.pn + ' ' + josa(chk.n, '을', '를') + ' 뺍니다.';
    app.appendChild(el('h1', { id: 'm-confirm-text', text: text }));
    app.appendChild(el('p', { cls: 'arrow', id: 'm-confirm-arrow', text: st.coins + ' → ' + chk.after }));
    if (M.reason) app.appendChild(el('p', { cls: 'say', text: '이유: ' + M.reason }));
    if (M.err) app.appendChild(el('p', { cls: 'msg-bad', role: 'alert', id: 'm-err', text: M.err }));
    app.appendChild(el('div', { cls: 'row' }, [
      btn('✅ 맞아요', 'go huge', saveAdjust, { id: 'm-ok' }),
      btn('↩ 다시', '', function () { M.err = ''; S.screen = 'm-amount'; renderAmount(); }, { id: 'm-redo' })
    ]));
  }
  function saveAdjust(b) {
    var M = S.m;
    if (M.busy) return;
    M.busy = true;
    busy(b, '저장하는 중…');
    api('/api/staff/market/adjust', { kind: M.kind, student_id: M.st.id, amount: parseInt(M.amount, 10), reason: M.reason, request_id: M.rid }).then(function (d) {
      M.busy = false;
      if (!d.ok) {
        if (d.insufficient) { M.st.coins = d.coins; M.err = d.error; S.screen = 'm-amount'; renderAmount(); return; }
        M.err = '저장이 안 됐어요. ' + (d.net ? NET + ' 확인하고 다시 눌러 주세요.' : (d.error || ''));
        renderConfirm();
        return;
      }
      play('ok'); vibrate(60);
      S.screen = 'm-done';
      clear(app);
      app.appendChild(el('p', { cls: 'done', role: 'status', id: 'm-done', text: '완료! 지금 ' + S.pn + ' ' + d.coins }));
      if (M.cfg) M.cfg = null;   // 오늘 합계 새로
      setTimeout(function () { if (S.screen === 'm-done') showMarket(); }, 3000);
    });
  }
  function showRecent() {
    S.screen = 'm-recent';
    push('m-recent');
    clear(app); setBottom();
    app.appendChild(el('h1', { text: '최근 기록' }));
    var box = el('div', { id: 'm-recent' });
    app.appendChild(box);
    app.appendChild(btn('← 학생 찾기', 'primary', function () { showMarket(); }));
    api('/api/staff/market/recent').then(function (d) {
      if (!d.ok) { box.appendChild(el('p', { cls: 'empty', text: d.error || '' })); return; }
      if (!d.records.length) box.appendChild(el('p', { cls: 'empty', text: '아직 기록이 없어요' }));
      d.records.forEach(function (r) {
        var line = el('div', { cls: 'list-line', 'data-pid': String(r.id) }, [
          el('p', { cls: 'big-name', text: r.name }),
          el('p', { cls: 'say', text: (r.kind === 'give' ? '주기 +' : '빼기 -') + r.amount + (r.reason ? ' · ' + r.reason : '') + ' · ' + r.before + ' → ' + r.after }),
          el('p', { cls: 'small-note', text: r.staff_name + (r.undone ? ' · 되돌림' : '') })
        ]);
        if (r.can_undo_here) {
          line.appendChild(btn('↩ 되돌리기', 'stop', function () {
            sheet([el('p', { cls: 'say', text: r.name + ' ' + (r.kind === 'give' ? '주기 +' : '빼기 -') + r.amount + ' 기록을 되돌릴까요?' }),
              btn('네, 되돌려요', 'stop', function (x) {
                busy(x, '되돌리는 중…');
                api('/api/staff/market/undo', { id: r.id }).then(function (u) {
                  closeLayer();
                  if (!u.ok) say(u.error || '되돌리지 못했어요.');
                  showRecent();
                });
              }),
              btn('아니요', 'primary', closeLayer)]);
          }));
        } else if (!r.undone) {
          line.appendChild(el('p', { cls: 'small-note', text: '되돌리기는 관리자 PC 에서 해요' }));
        }
        box.appendChild(line);
      });
    });
  }

  /* ================================================================ 처음 */
  window.addEventListener('pointerdown', unlockSound, { once: true });
  window.__staffState = S;   // 자동 테스트용(읽기만)
  // v4.6.4 NFC 등록 담당 화면(staff_nfc.js)이 같은 틀(큰 버튼·덮는 화면·소리)을 쓰도록 도구를 넘긴다
  window.__staffKit = { S: S, el: el, btn: btn, api: api, sheet: sheet, closeLayer: closeLayer, setBottom: setBottom, clear: clear,
    play: play, vibrate: vibrate, push: push, pic: pic, otherSheet: otherSheet, busy: busy, unbusy: unbusy, say: say, goHome: goHome,
    soundOk: soundOk, unlockSound: unlockSound, kind: kind, app: app };
  window.addEventListener('hashchange', function () { if (qrKey()) qrLogin(qrKey()); });
  if (qrKey()) qrLogin(qrKey());
  else api('/api/staff/home').then(function (d) {
    if (d.ok) { start(false); return; }
    if (d._status === 401) return;   // api() 가 로그인 화면을 이미 띄움
    showLogin(d.error);
  });
})();
