/* v4.1.9 학생 알림 상자(공통 컴포넌트 — 모든 학생 화면이 이 파일 하나를 쓴다).
 * - 화면 위(노치·상태 표시줄 아래)에서 내려와 기본 10초(관리자 설정 3~30초) 뒤 올라가며 사라진다. 내용은 밀지 않는다(position: fixed).
 * - 얇은 진행 막대 · 손가락으로 누르고 있으면 멈춤 · ✕ / 위로 밀기 / 본문 누르기(관련 화면으로 이동 후 닫힘).
 * - 한 번에 2개까지, 나머지는 차례대로(+N 표시).
 * - 소리: 알림이 처음 나타날 때 짧은 "띵" 한 번(묶음당 한 번), 다시 그리기·주기 조회로는 울리지 않는다. 진동 200ms.
 *   첫 터치 때 소리 허용(Web Audio). 막혀 있으면 [🔔 알림 소리 켜기] 를 한 번 보여 준다.
 *   학생 [내 정보]의 알림 소리 켜기/끄기(이 휴대폰만) + 관리자 전체 설정(notice_sound).
 * - 같은 알림은 서버 알림 번호로 한 번만: 보이는 순간 /api/notices/seen (새로고침·다시 로그인해도 다시 안 뜸).
 * - 🔔 알림함: 지난 알림 전체(최신 순) + 읽지 않은 수 빨간 배지.
 * - 여기에 없는 것(사라지면 안 되는 알림): 🔔 차례예요 호출, 경기 타이머, 오류·네트워크 안내, 고정 공지 띠.
 * - 게임 조작 중(#screen-stage)에는 띄우지 않고 기다렸다가 일시정지·결과 화면에서 보여 준다.
 * - 글은 textContent 로만 넣는다. 게임 이름·개수·상점 문구는 서버 데이터에서 온다.
 * 테스트용: window.__xtSoundLog (소리 신호 기록), window.XNotify. */
(function () {
  'use strict';
  var XC = window.XC;
  if (!XC || XC._notify) return;
  var body = document.body;
  if (body.getAttribute('data-board') === '1' || body.classList.contains('awards-page')) return;
  if (XC.qs && XC.qs('preview') === '1') return;   // 관리자 테스트 플레이: 학생 세션 없음
  XC._notify = true;
  var PLACE = body.getAttribute('data-place') || '';   // v4.3.3 공지 표시 위치 키(서버 설정 notice_places)

  var SOUND_KEY = 'xt_sound_off', SHOWN_KEY = 'xt_shown', UNLOCK_HINT_KEY = 'xt_unlock_hint';
  var MAX_VISIBLE = 2, POLL_MS = 5000;
  var S = { sec: 10, serverSound: true, items: [], badge: 0, queue: [], visible: [], shown: loadShown(), boxOpen: false, loaded: false };
  window.__xtSoundLog = window.__xtSoundLog || [];

  function ls(k, v) {
    try { if (v === undefined) return localStorage.getItem(k); if (v === null) localStorage.removeItem(k); else localStorage.setItem(k, String(v)); } catch (e) { /* 저장 불가 */ }
    return null;
  }
  function ss(k, v) {
    try { if (v === undefined) return sessionStorage.getItem(k); sessionStorage.setItem(k, String(v)); } catch (e) { /* 저장 불가 */ }
    return null;
  }
  function loadShown() {
    var m = {};
    (String(ls(SHOWN_KEY) || '').split(',')).forEach(function (x) { if (x) m[x] = 1; });
    return m;
  }
  function remember(id) {
    S.shown[id] = 1;
    var keys = Object.keys(S.shown).map(Number).sort(function (a, b) { return b - a; }).slice(0, 200);
    ls(SHOWN_KEY, keys.join(','));
  }
  function el(tag, cls, text) { var e = document.createElement(tag); if (cls) e.className = cls; if (text !== undefined && text !== null) e.textContent = String(text); return e; }
  function playing() {
    var po = document.getElementById('pause-overlay');
    return body.classList.contains('in-game') && (!po || po.hidden);
  }

  /* ---------------- 소리(Web Audio "띵") ---------------- */
  var actx = null, hintShown = false;
  function localSoundOn() { return ls(SOUND_KEY) !== '1'; }
  function soundOn() { return S.serverSound && localSoundOn(); }
  function unlock() {
    try {
      var AC = window.AudioContext || window.webkitAudioContext;
      if (!AC) return;
      if (!actx) actx = new AC();
      if (actx.state === 'suspended' && actx.resume) actx.resume();
      // 아주 작은 무음 한 번(iOS 잠금 해제)
      var g = actx.createGain(); g.gain.value = 0; var o = actx.createOscillator(); o.connect(g); g.connect(actx.destination); o.start(); o.stop(actx.currentTime + 0.01);
    } catch (e) { /* 미지원 */ }
    hideHint();
  }
  document.addEventListener('pointerdown', function once() { unlock(); document.removeEventListener('pointerdown', once, true); }, { capture: true, passive: true });
  function ding(ids) {
    var rec = { t: Date.now(), ids: ids.slice(), played: false, reason: '' };
    try { if (navigator.vibrate) navigator.vibrate(200); } catch (e) { /* 미지원 */ }
    if (!soundOn()) { rec.reason = S.serverSound ? 'off_local' : 'off_admin'; window.__xtSoundLog.push(rec); return; }
    var ok = false;
    try {
      if (actx && actx.state === 'running') {
        var t0 = actx.currentTime, o = actx.createOscillator(), g = actx.createGain();
        o.type = 'sine'; o.frequency.setValueAtTime(1318, t0); o.frequency.exponentialRampToValueAtTime(988, t0 + 0.18);
        g.gain.setValueAtTime(0.0001, t0); g.gain.exponentialRampToValueAtTime(0.35, t0 + 0.015); g.gain.exponentialRampToValueAtTime(0.0001, t0 + 0.35);
        o.connect(g); g.connect(actx.destination); o.start(t0); o.stop(t0 + 0.4);
        ok = true;
      }
    } catch (e) { ok = false; }
    rec.played = ok; rec.reason = ok ? 'ding' : 'blocked';
    window.__xtSoundLog.push(rec);
    if (!ok) showHint();
  }
  var hint = null;
  function showHint() {
    if (hintShown || ss(UNLOCK_HINT_KEY) === '1') return;   // 한 번만(이 브라우저 탭에서)
    hintShown = true; ss(UNLOCK_HINT_KEY, '1');
    hint = el('button', 'xt-unlock', '🔔 알림 소리 켜기');
    hint.type = 'button';
    hint.onclick = function () { unlock(); hideHint(); ding([]); };
    stackEl().appendChild(hint);
  }
  function hideHint() { if (hint && hint.parentNode) hint.parentNode.removeChild(hint); hint = null; }

  /* ---------------- 알림 상자 ---------------- */
  var stack = null, more = null;
  function stackEl() {
    if (stack) return stack;
    stack = el('div', 'xt-stack'); stack.id = 'xt-stack';
    stack.setAttribute('aria-live', 'polite');
    more = el('div', 'xt-more'); more.hidden = true;
    stack.appendChild(more);
    body.appendChild(stack);
    return stack;
  }
  function updateMore() {
    stackEl();
    more.hidden = !S.queue.length;
    more.textContent = S.queue.length ? '+' + S.queue.length : '';
  }
  function pump(withSound) {
    if (playing()) { updateMore(); return; }
    var newIds = [];
    while (S.visible.length < MAX_VISIBLE && S.queue.length) {
      var n = S.queue.shift();
      show(n);
      newIds.push(n.id);
    }
    updateMore();
    if (newIds.length) {
      ack(newIds);
      if (withSound) ding(newIds);   // 묶음당 한 번
    }
  }
  function ack(ids) {
    if (!ids.length) return;
    ids.forEach(remember);
    XC.api('POST', '/api/notices/seen', { ids: ids }).catch(function () { /* 다음 조회 때 다시 */ });
  }
  function show(n) {
    var box = el('div', 'xt-toast xt-k-' + (n.kind || 'x') + (n.kind === 'santa' ? ' xt-santa-full' : ''));
    box.setAttribute('role', 'status');
    box.setAttribute('data-id', n.id);
    box.setAttribute('data-kind', n.kind || '');
    var row = el('div', 'xt-row');
    row.appendChild(el('span', 'xt-ico', n.icon || '🔔'));
    row.appendChild(el('span', 'xt-text', n.text));
    var x = el('button', 'xt-x', '✕'); x.type = 'button'; x.setAttribute('aria-label', '알림 닫기');
    row.appendChild(x);
    box.appendChild(row);
    var bar = el('div', 'xt-bar'); var fill = el('i'); bar.appendChild(fill); box.appendChild(bar);
    stackEl().insertBefore(box, more);
    var rec = { n: n, box: box, left: S.sec * 1000, startedAt: 0, timer: 0, paused: false, gone: false };
    S.visible.push(rec);
    fill.style.animationDuration = (S.sec) + 's';
    requestAnimationFrame(function () { box.classList.add('in'); });
    run(rec);

    // 누르고 있기 = 멈춤, 위로 밀기 = 닫기, 짧게 누르기 = 관련 화면으로
    var sx = 0, sy = 0, st = 0, down = false, moved = false;
    box.addEventListener('pointerdown', function (e) {
      if (e.target === x) return;
      down = true; moved = false; sx = e.clientX; sy = e.clientY; st = Date.now();
      try { box.setPointerCapture(e.pointerId); } catch (er) { /* 무시 */ }
      pause(rec);
    });
    box.addEventListener('pointermove', function (e) {
      if (!down) return;
      var dy = e.clientY - sy;
      if (Math.abs(dy) > 8 || Math.abs(e.clientX - sx) > 8) moved = true;
      if (dy < 0) box.style.transform = 'translateY(' + dy + 'px)';
    });
    function up(e, cancel) {
      if (!down) return;
      down = false;
      var dy = e.clientY - sy;
      box.style.transform = '';
      if (!cancel && dy < -40) { close(rec, 'swipe'); return; }
      if (!cancel && !moved && Date.now() - st < 600) { open(rec); return; }
      resume(rec);
    }
    box.addEventListener('pointerup', function (e) { up(e, false); });
    box.addEventListener('pointercancel', function (e) { up(e, true); });
    x.addEventListener('click', function (e) { e.preventDefault(); e.stopPropagation(); close(rec, 'x'); });
  }
  function run(rec) {
    rec.startedAt = Date.now(); rec.paused = false;
    rec.box.classList.remove('hold');
    clearTimeout(rec.timer);
    rec.timer = setTimeout(function () { close(rec, 'auto'); }, rec.left);
  }
  function pause(rec) {
    if (rec.paused || rec.gone) return;
    clearTimeout(rec.timer);
    rec.left = Math.max(0, rec.left - (Date.now() - rec.startedAt));
    rec.paused = true;
    rec.box.classList.add('hold');
  }
  function resume(rec) { if (rec.paused && !rec.gone) run(rec); }
  function open(rec) {
    var link = rec.n.link || '';
    close(rec, 'tap');
    if (link && link.charAt(0) === '/' && link !== location.pathname) location.href = link;
  }
  function close(rec, why) {
    if (rec.gone) return;
    rec.gone = true;
    clearTimeout(rec.timer);
    rec.box.setAttribute('data-closed', why);
    rec.box.classList.remove('in'); rec.box.classList.add('out');
    var i = S.visible.indexOf(rec); if (i >= 0) S.visible.splice(i, 1);
    setTimeout(function () { if (rec.box.parentNode) rec.box.parentNode.removeChild(rec.box); }, 260);
    pump(false);   // 줄 서 있던 알림은 소리 없이 이어서
  }

  /* ---------------- 서버 조회 ---------------- */
  function take(d) {
    if (!d || !d.ok) return;
    S.sec = Math.max(3, Math.min(30, +d.toast_sec || 10));
    S.serverSound = d.sound !== false;
    S.items = d.items || [];
    S.badge = d.badge || 0;
    santaTake(d.santa);
    drawBell();
    if (S.boxOpen) drawBox();
    var fresh = [];
    var queued = {};
    S.queue.forEach(function (n) { queued[n.id] = 1; });
    S.visible.forEach(function (r) { queued[r.n.id] = 1; });
    S.items.slice().reverse().forEach(function (n) {   // 오래된 것부터 차례대로
      if (n.seen || S.shown[n.id] || queued[n.id]) return;
      // v4.3.3 공지 표시 위치가 꺼진 화면(예: 랭킹): 공지 팝업은 띄우지 않고 알림함에만(다른 화면에서 뜸). 강제 표시 공지는 예외.
      if (n.kind === 'announce' && d.place_on === false && !n.force_all) return;
      fresh.push(n);
    });
    if (!fresh.length) { if (S.queue.length) pump(false); return; }
    S.queue = S.queue.concat(fresh);
    // 이번 묶음에서 처음 나타나는 알림이 있을 때만 "띵" 한 번
    pump(true);
  }
  var busy = false;
  function poll() {
    if (document.hidden || busy) return;
    busy = true;
    XC.api('GET', '/api/notices' + (PLACE ? '?place=' + encodeURIComponent(PLACE) : '')).then(function (d) { S.loaded = true; take(d); }).catch(function () { /* 네트워크 오류 안내는 다른 곳에서 */ })
      .then(function () { busy = false; });
  }

  /* ---------------- v4.5.0 🎅 산타 출동 카운트다운 띠 ----------------
   * 서버 시각(server_now)과 이 휴대폰 시각의 차이를 맞춰서 센다(v4.1.8 방식). 60초 이하면 빨간 띠 + "1분 남았어요!". */
  var SN = { run: null, off: 0, strip: null, timer: 0 };
  function santaTake(st) {
    if (!st) return;
    SN.off = (+st.server_now || Date.now() / 1000) - Date.now() / 1000;
    SN.run = st.active && st.run ? st.run : null;
    santaDraw();
    if (SN.run && !SN.timer) SN.timer = setInterval(santaDraw, 1000);
  }
  function mmss(sec) { sec = Math.max(0, Math.ceil(sec)); var m = Math.floor(sec / 60), s = sec % 60; return m + ':' + (s < 10 ? '0' : '') + s; }
  function santaDraw() {
    var r = SN.run, left = r ? r.end_at - (Date.now() / 1000 + SN.off) : 0;
    if (!r || left <= 0) {
      if (SN.strip && SN.strip.parentNode) SN.strip.parentNode.removeChild(SN.strip);
      SN.strip = null; clearInterval(SN.timer); SN.timer = 0;
      return;
    }
    if (!SN.strip) {
      SN.strip = el('div', 'xt-santa-strip'); SN.strip.id = 'xt-santa-strip';
      SN.strip.setAttribute('role', 'status');
      body.appendChild(SN.strip);
      body.classList.add('xt-has-santa');
    }
    var warn = left <= 60;
    SN.strip.classList.toggle('warn', warn);
    SN.strip.textContent = '🎅 코인 ' + (r.mult_text || r.mult) + '배 · ' + mmss(left) + ' 남음' + (warn ? ' · 1분 남았어요!' : '');
  }

  /* ---------------- 🔔 알림함 ---------------- */
  var bell = null, badge = null, sheet = null;
  function mountBell() {
    if (body.classList.contains('play-page')) return;
    var top = document.querySelector('.wrap > .topbar');
    bell = el('button', 'xt-bell' + (top ? '' : ' xt-bell-float'));
    bell.type = 'button'; bell.id = 'xt-bell'; bell.setAttribute('aria-label', '알림함');
    bell.appendChild(el('span', 'xt-bell-ico', '🔔'));
    badge = el('span', 'xt-badge'); badge.hidden = true; bell.appendChild(badge);
    bell.onclick = openBox;
    if (top) { var q = top.querySelector('.help-q'); top.insertBefore(bell, q || null); }
    else body.appendChild(bell);
  }
  function drawBell() {
    if (!badge) return;
    badge.hidden = !S.badge;
    badge.textContent = S.badge > 99 ? '99+' : String(S.badge || '');
  }
  function fmt(t) {
    var d = new Date(t * 1000);
    return ('0' + d.getHours()).slice(-2) + ':' + ('0' + d.getMinutes()).slice(-2);
  }
  function openBox() {
    closeBox();
    S.boxOpen = true;
    sheet = el('div', 'xt-box-back');
    var panel = el('div', 'xt-box');
    panel.setAttribute('role', 'dialog'); panel.setAttribute('aria-modal', 'true'); panel.setAttribute('aria-label', '알림함');
    sheet.appendChild(panel);
    sheet.addEventListener('click', function (e) { if (e.target === sheet) closeBox(); });
    body.appendChild(sheet);
    drawBox();
    if (S.badge) {
      XC.api('POST', '/api/notices/opened', {}).then(function () { S.badge = 0; drawBell(); }).catch(function () {});
    }
  }
  function drawBox() {
    if (!sheet) return;
    var panel = sheet.firstChild;
    panel.textContent = '';
    var head = el('div', 'xt-box-head');
    head.appendChild(el('h2', '', '🔔 알림함'));
    var x = el('button', 'xt-box-x', '✕'); x.type = 'button'; x.setAttribute('aria-label', '닫기'); x.onclick = closeBox;
    head.appendChild(x);
    panel.appendChild(head);
    var list = el('div', 'xt-list');
    if (!S.items.length) list.appendChild(el('p', 'muted center', '아직 알림이 없어요.'));
    S.items.forEach(function (n) {   // 서버가 최신 순으로 보냄
      var it = el(n.link ? 'a' : 'div', 'xt-item' + (n.opened ? '' : ' unread'));
      it.setAttribute('data-id', n.id);
      if (n.link) it.href = n.link;
      it.appendChild(el('span', 'xt-ico', n.icon || '🔔'));
      var t = el('span', 'xt-item-text', n.text);
      t.appendChild(el('small', 'muted', fmt(n.created_at)));
      it.appendChild(t);
      list.appendChild(it);
    });
    panel.appendChild(list);
    var c = el('button', 'btn btn-ghost btn-block', '닫기'); c.type = 'button'; c.onclick = closeBox;
    panel.appendChild(c);
  }
  function closeBox() { S.boxOpen = false; if (sheet && sheet.parentNode) sheet.parentNode.removeChild(sheet); sheet = null; }

  /* ---------------- 내 정보: 알림 소리 켜기/끄기(이 휴대폰만) ---------------- */
  function mountMeToggle() {
    if (location.pathname !== '/me') return;
    var wrap = document.querySelector('.wrap');
    if (!wrap) return;
    var card = el('div', 'card xt-me');
    card.id = 'xt-me-sound';
    var lab = el('label', 'xt-switch');
    var cb = el('input'); cb.type = 'checkbox'; cb.id = 'xt-sound-toggle'; cb.checked = localSoundOn();
    lab.appendChild(cb);
    lab.appendChild(el('span', '', ' 🔔 알림 소리 "띵" 켜기 (이 휴대폰)'));
    card.appendChild(lab);
    var note = el('p', 'muted small', '소리가 안 나면: 휴대폰 무음·진동 모드를 끄고, 화면을 한 번 눌러 주세요.');
    card.appendChild(note);
    cb.onchange = function () { ls(SOUND_KEY, cb.checked ? null : '1'); if (cb.checked) { unlock(); } };
    var before = wrap.querySelector('.promo-slot') || null;
    wrap.insertBefore(card, before);
  }

  /* ---------------- 기존 화면의 알림 표시 → 이 컴포넌트로 ---------------- */
  XC.showNotices = function () { poll(); };   // 지도·상점이 부르던 예전 함수: 이제 표시는 알림 상자 하나만 한다(두 번 뜨지 않게)

  mountBell();
  mountMeToggle();
  poll();
  setInterval(poll, POLL_MS);
  setInterval(function () { if (S.queue.length && !playing() && S.visible.length < MAX_VISIBLE) pump(true); }, 1000);   // 게임 중 미뤄 둔 알림
  document.addEventListener('visibilitychange', function () { if (!document.hidden) poll(); });
  window.XNotify = { santa: SN, state: S, poll: poll, openBox: openBox, closeBox: closeBox, soundLog: window.__xtSoundLog, unlock: unlock };
})();
