/* 선생님 휴대폰 화면: 코인·별 지급 / 현실 게임 타이머(NFC 태그로 시작) / 두 학생 코인 대결 / 기록.
   관리자 세션(관리자 비밀번호)으로 동작하며, 모든 변경 요청에 X-CG 헤더와 중복 방지 키를 보낸다. */
(function () {
  'use strict';
  var $ = function (id) { return document.getElementById(id); };
  var el = XC.el;
  var S = { students: [], acts: [], tags: [], duelCfg: { max_bet: 50, tap_seconds: 10, enabled: true }, sel: {}, act: null, coins: 10, stars: 0 };

  function api(method, url, body) {
    var init = { method: method, credentials: 'same-origin', headers: { 'X-CG': '1' } };
    if (body !== undefined) { init.headers['Content-Type'] = 'application/json'; init.body = JSON.stringify(body); }
    return fetch(url, init).then(function (r) { return r.json().catch(function () { return { ok: false, error: '응답 오류' }; }); })
      .then(function (d) { if (d.admin_login) showLogin(); return d; });
  }
  function key() { return 'k' + Date.now().toString(36) + Math.random().toString(36).slice(2, 10); }
  function btn(text, cls, fn) { var b = el('button', 'btn ' + (cls || ''), text); b.type = 'button'; if (fn) b.onclick = fn; return b; }
  function fmtT(t) { var d = new Date(t * 1000); return d.toLocaleTimeString('ko-KR', { hour: '2-digit', minute: '2-digit' }); }

  /* ---------------- 소리·진동 ---------------- */
  var actx = null;
  function audio() {
    try { if (!actx) actx = new (window.AudioContext || window.webkitAudioContext)(); if (actx.state === 'suspended') actx.resume(); } catch (e) { actx = null; }
    return actx;
  }
  function beep(freq, ms) {
    var a = actx; if (!a || a.state !== 'running') return;
    try {
      var o = a.createOscillator(), g = a.createGain(); o.frequency.value = freq; o.type = 'square';
      g.gain.setValueAtTime(0.18, a.currentTime); g.gain.exponentialRampToValueAtTime(0.001, a.currentTime + ms / 1000);
      o.connect(g); g.connect(a.destination); o.start(); o.stop(a.currentTime + ms / 1000);
    } catch (e) { }
  }
  function buzz(ms) { try { navigator.vibrate && navigator.vibrate(ms); } catch (e) { } }
  var wakeLock = null;
  function keepAwake(on) {   // 화면 꺼짐 방지(HTTPS 에서만 동작하는 브라우저가 많음 — 실패해도 무시)
    try {
      if (on && navigator.wakeLock && !wakeLock) navigator.wakeLock.request('screen').then(function (w) { wakeLock = w; }).catch(function () { });
      if (!on && wakeLock) { wakeLock.release(); wakeLock = null; }
    } catch (e) { }
  }

  /* ---------------- 로그인 ---------------- */
  function showLogin() { $('app').hidden = true; $('login').hidden = false; }
  $('login-go').onclick = function () {
    api('POST', '/api/admin/login', { password: $('pw').value }).then(function (d) {
      if (d.ok) { $('login').hidden = true; boot(); } else $('login-err').textContent = d.error || '로그인 실패';
    });
  };
  $('pw').addEventListener('keydown', function (e) { if (e.key === 'Enter') $('login-go').click(); });

  /* ---------------- 탭 ---------------- */
  var titles = { give: '코인·별 지급', real: '현실 게임', duel: '두 학생 코인 대결', cards: 'NFC 카드 등록', log: '기록' };
  var current = 'give';
  function tab(name) {
    current = name;
    Array.prototype.forEach.call(document.querySelectorAll('.t-nav button'), function (b) { b.classList.toggle('on', b.getAttribute('data-tab') === name); });
    ['give', 'real', 'duel', 'cards', 'log'].forEach(function (t) { $('tab-' + t).hidden = t !== name; });
    $('t-title').textContent = titles[name];
    ({ give: renderGive, real: renderReal, duel: renderDuel, cards: renderCards, log: renderLog })[name]();
    window.scrollTo(0, 0);
  }
  Array.prototype.forEach.call(document.querySelectorAll('.t-nav button'), function (b) { b.onclick = function () { tab(b.getAttribute('data-tab')); }; });
  $('refresh').onclick = function () { load().then(function () { tab(current); XC.toast('새로고침했어요'); }); };

  function load() {
    return Promise.all([api('GET', '/api/admin/students'), api('GET', '/api/admin/activities'), api('GET', '/api/admin/tags'), api('GET', '/api/admin/duels')]).then(function (r) {
      if (!r[0].ok) return false;
      S.students = r[0].students.filter(function (s) { return !s.disabled; });
      S.acts = r[1].activities || [];
      S.allTags = r[2].tags || [];
      S.tags = S.allTags.filter(function (t) { return t.kind === 'REAL'; });
      S.duelCfg = r[3].settings || S.duelCfg;
      S.duels = r[3].duels || [];
      return true;
    });
  }

  /* 학생 고르기 목록 (검색 + 터치) */
  function studentPicker(onTap, clsOf) {
    var wrap = el('div');
    var q = el('input', 'inp'); q.type = 'search'; q.placeholder = '🔍 이름 검색';
    var list = el('div', 'slist');
    function draw() {
      list.textContent = '';
      S.students.filter(function (s) { return !q.value || s.name.indexOf(q.value.trim()) >= 0; }).forEach(function (s) {
        var b = el('button', 'sbtn ' + (clsOf(s) || '')); b.type = 'button';
        b.appendChild(el('b', '', s.name));
        b.appendChild(el('small', '', s.grade + ' · 🪙' + s.coins_balance + ' · ⭐' + s.stars));
        b.onclick = function () { onTap(s); draw(); };
        list.appendChild(b);
      });
      if (!list.childNodes.length) list.appendChild(el('p', 'muted', S.students.length ? '검색 결과가 없어요.' : '가입한 학생이 없어요.'));
    }
    q.oninput = draw;
    wrap.appendChild(q); wrap.appendChild(list); draw();
    wrap.redraw = draw;
    return wrap;
  }
  function stepper(label, value, min, max, onChange) {
    var row = el('div', 'stepper');
    var inp = el('input'); inp.type = 'number'; inp.inputMode = 'numeric'; inp.value = value;
    function set(v) { v = Math.max(min, Math.min(max, v | 0)); inp.value = v; onChange(v); }
    var minus = el('button', '', '−'); minus.type = 'button'; minus.onclick = function () { set((+inp.value || 0) - 5); };
    var plus = el('button', '', '+'); plus.type = 'button'; plus.onclick = function () { set((+inp.value || 0) + 5); };
    inp.onchange = function () { set(+inp.value || 0); };
    var lab = el('label', '', label);
    var w = el('div', 'step-row'); w.appendChild(lab); row.appendChild(minus); row.appendChild(inp); row.appendChild(plus); w.appendChild(row);
    return w;
  }

  /* ================= 지급 ================= */
  function renderGive() {
    var box = $('tab-give'); box.textContent = '';
    var c1 = el('div', 'card');
    c1.appendChild(el('h2', '', '① 무엇을 줄까요?'));
    var chips = el('div', 'chips');
    S.acts.forEach(function (a) {
      var b = el('button', 'chip-btn' + (S.act === a.name ? ' on' : ''), a.name); b.type = 'button';
      b.onclick = function () { S.act = a.name; S.coins = a.coins; S.stars = a.stars; renderGive(); };
      chips.appendChild(b);
    });
    var other = el('input', 'inp'); other.placeholder = '직접 입력 (예: 퀴즈 1등)'; other.maxLength = 30;
    if (S.act && !S.acts.some(function (a) { return a.name === S.act; })) other.value = S.act;
    other.oninput = function () { S.act = other.value.trim() || null; Array.prototype.forEach.call(chips.children, function (x) { x.classList.remove('on'); }); upd(); };
    c1.appendChild(chips); c1.appendChild(other);
    c1.appendChild(stepper('코인', S.coins, -10000, 10000, function (v) { S.coins = v; upd(); }));
    c1.appendChild(stepper('별', S.stars, -100, 100, function (v) { S.stars = v; upd(); }));
    var memo = el('input', 'inp'); memo.placeholder = '메모 (선택, 학생에게 보여요)'; memo.maxLength = 100;
    c1.appendChild(memo);
    box.appendChild(c1);
    var c2 = el('div', 'card');
    c2.appendChild(el('h2', '', '② 누구에게? (여러 명 = 팀)'));
    var picker = studentPicker(function (s) { S.sel[s.id] = !S.sel[s.id]; upd(); }, function (s) { return S.sel[s.id] ? 'on' : ''; });
    c2.appendChild(picker);
    var clr = btn('선택 해제', 'btn-ghost', function () { S.sel = {}; picker.redraw(); upd(); });
    clr.style.marginTop = '10px';
    c2.appendChild(clr);
    box.appendChild(c2);
    var go = btn('', 'btn-primary btn-block sticky-go');
    box.appendChild(go);
    function chosen() { return S.students.filter(function (s) { return S.sel[s.id]; }); }
    function upd() {
      var n = chosen().length;
      go.disabled = !n || (!S.coins && !S.stars) || !S.act;
      go.textContent = !S.act ? '활동을 고르세요' : !n ? '학생을 고르세요' : (n + '명에게 🪙' + S.coins + ' ⭐' + S.stars + ' 주기');
    }
    go.onclick = function () {
      var who = chosen();
      if (!confirm('[' + S.act + ']\n' + who.map(function (s) { return s.name; }).join(', ') + '\n\n코인 ' + S.coins + ', 별 ' + S.stars + ' 을(를) 줄까요?')) return;
      go.disabled = true; go.textContent = '처리 중…';
      api('POST', '/api/admin/awards', { student_ids: who.map(function (s) { return s.id; }), coins: S.coins, stars: S.stars, activity: S.act, memo: memo.value, request_key: key() })
        .then(function (r) {
          if (r.ok) { buzz(80); XC.toast(r.message); if (r.errors && r.errors.length) alert(r.message); S.sel = {}; load().then(renderGive); }
          else { alert(r.error); upd(); }
        }).catch(function () { alert('서버에 연결할 수 없어요. ' + (document.documentElement.getAttribute('data-cloud') === 'on' ? '인터넷 연결을' : '학원 Wi-Fi를') + ' 확인하세요.'); upd(); });
    };
    upd();
  }

  /* ================= 현실 게임 (NFC 태그로 시작) ================= */
  function renderReal() {
    var box = $('tab-real'); box.textContent = '';
    var info = el('div', 'notice', '📱 현실 게임은 게임 장소에 붙은 NFC 태그(또는 QR)를 이 휴대폰으로 찍으면 바로 시작돼요. 학생 휴대폰으로 찍으면 안내만 나와요.');
    box.appendChild(info);
    var timed = S.acts.filter(function (a) { return a.play_sec > 0; });
    if (!timed.length) box.appendChild(el('div', 'card muted', '타이머가 있는 현실 게임이 없어요. 관리자 컴퓨터 > 코인·별 지급 > 현실 활동 목록에서 게임 시간(초)을 넣어 주세요.'));
    timed.forEach(function (a) {
      var card = el('div', 'card');
      var row = el('div', 'rg');
      var inf = el('div', 'info');
      inf.appendChild(el('b', '', '⏱ ' + a.name));
      inf.appendChild(el('span', 'muted', '준비 ' + a.ready_sec + '초 · 게임 ' + a.play_sec + '초 · 보상 🪙' + a.coins + ' ⭐' + a.stars));
      var tags = S.tags.filter(function (t) { return t.game_id === a.id && t.active; });
      inf.appendChild(el('div', '', tags.length ? '🏷️ 태그: ' + tags.map(function (t) { return t.code + (t.location ? ' (' + t.location + ')' : ''); }).join(', ') : '⚠️ 연결된 NFC 태그가 없어요 — 관리자 컴퓨터 > NFC 태그 관리에서 "현실 게임" 태그를 추가하세요.'));
      row.appendChild(inf);
      card.appendChild(row);
      box.appendChild(card);
    });
  }

  var T = null;   // 타이머 상태
  function startTimer(a) {
    audio();
    T = { a: a, phase: a.ready_sec > 0 ? 'ready' : 'go', left: a.ready_sec > 0 ? a.ready_sec : a.play_sec, end: 0, paused: false, lastShown: null, raf: 0 };
    T.end = performance.now() + T.left * 1000;
    $('tm-name').textContent = a.name;
    $('tm-after').hidden = true; $('tm-pause').hidden = false; $('tm-stop').hidden = false; $('tm-pause').textContent = '일시정지';
    $('timer').hidden = false;
    if (!actx || actx.state !== 'running') {   // NFC 로 열린 경우 브라우저가 소리를 막을 수 있음 → 화면을 한 번 누르면 소리 켜짐
      $('tm-phase').textContent = '준비 (화면을 누르면 소리가 켜져요)';
    }
    keepAwake(true);
    tick();
  }
  function tick() {
    if (!T) return;
    var a = T.a;
    if (!T.paused) {
      var leftMs = T.end - performance.now();
      if (leftMs <= 0) {
        if (T.phase === 'ready') {
          T.phase = 'go'; T.end = performance.now() + a.play_sec * 1000; beep(1200, 600); buzz(400); leftMs = a.play_sec * 1000;
        } else { return finishTimer(); }
      }
      var sec = Math.ceil(leftMs / 1000);
      var total = T.phase === 'ready' ? a.ready_sec : a.play_sec;
      if (sec !== T.lastShown) {
        T.lastShown = sec;
        if (T.phase === 'ready') beep(660, 150);
        else if (sec <= 5) { beep(880, 150); buzz(60); }
      }
      $('tm-num').textContent = sec;
      $('tm-bar').style.width = Math.max(0, Math.min(100, leftMs / (total * 1000) * 100)) + '%';
      var full = $('timer');
      full.className = 't-full ' + (T.phase === 'ready' ? 'ready' : sec <= 10 ? 'hurry' : 'go');
      if (T.phase === 'ready') { if ($('tm-phase').textContent.indexOf('소리') < 0) $('tm-phase').textContent = '준비!'; }
      else $('tm-phase').textContent = '게임 중!';
    }
    T.raf = requestAnimationFrame(tick);
  }
  function finishTimer() {
    beep(440, 900); buzz([300, 100, 300]);
    $('tm-num').textContent = '끝!';
    $('tm-phase').textContent = '게임 끝';
    $('tm-bar').style.width = '0%';
    $('timer').className = 't-full done';
    $('tm-pause').hidden = true; $('tm-stop').hidden = true; $('tm-after').hidden = false;
    keepAwake(false);
    if (T) cancelAnimationFrame(T.raf);
  }
  $('timer').addEventListener('click', function () { audio(); if ($('tm-phase').textContent.indexOf('소리') >= 0) $('tm-phase').textContent = '준비!'; });
  $('tm-pause').onclick = function (e) {
    e.stopPropagation();
    if (!T) return;
    if (!T.paused) { T.paused = true; T.remain = T.end - performance.now(); $('tm-pause').textContent = '계속'; $('tm-phase').textContent = '일시정지'; }
    else { T.paused = false; T.end = performance.now() + T.remain; $('tm-pause').textContent = '일시정지'; }
  };
  $('tm-stop').onclick = function (e) { e.stopPropagation(); if (confirm('타이머를 멈출까요?')) closeTimer(); };
  $('tm-close').onclick = function (e) { e.stopPropagation(); closeTimer(); };
  $('tm-again').onclick = function (e) { e.stopPropagation(); var a = T && T.a; closeTimer(); if (a) startTimer(a); };
  $('tm-give').onclick = function (e) {
    e.stopPropagation(); var a = T && T.a; closeTimer();
    if (a) { S.act = a.name; S.coins = a.coins; S.stars = a.stars; S.sel = {}; }
    tab('give'); XC.toast('이긴 학생(팀)을 골라 지급하세요');
  };
  function closeTimer() { if (T) cancelAnimationFrame(T.raf); T = null; $('timer').hidden = true; keepAwake(false); }
  document.addEventListener('visibilitychange', function () { if (!document.hidden && T && !T.paused) { cancelAnimationFrame(T.raf); tick(); } });

  /* ================= 두 학생 코인 대결 ================= */
  var D = { a: null, b: null, bet: 10, mode: 'tap' };
  function renderDuel() {
    var box = $('tab-duel'); box.textContent = '';
    if (!S.duelCfg.enabled) { box.appendChild(el('div', 'card muted', '코인 대결이 꺼져 있어요(관리자 설정).')); return; }
    var c = el('div', 'card');
    c.appendChild(el('p', 'muted', '두 학생이 같은 코인을 걸고 대결해요. 이긴 학생이 건 코인을 가져가요(최대 ' + S.duelCfg.max_bet + '코인). 대결 중에는 건 코인이 예약돼요.'));
    var vs = el('div', 'vs');
    vs.appendChild(el('span', 'pa', D.a ? '🔵 ' + D.a.name : '🔵 (선수 1)'));
    vs.appendChild(el('span', '', 'VS'));
    vs.appendChild(el('span', 'pb', D.b ? '🔴 ' + D.b.name : '🔴 (선수 2)'));
    c.appendChild(vs);
    D.bet = Math.min(D.bet, S.duelCfg.max_bet);
    c.appendChild(stepper('코인', D.bet, 1, S.duelCfg.max_bet, function (v) { D.bet = v; upd(); }));
    var seg = el('div', 'seg');
    [['tap', '📱 폰 연타 대결 (' + S.duelCfg.tap_seconds + '초)'], ['real', '🧑‍🏫 현실 대결 (선생님 판정)']].forEach(function (m) {
      var b = el('button', D.mode === m[0] ? 'on' : '', m[1]); b.type = 'button';
      b.onclick = function () { D.mode = m[0]; renderDuel(); };
      seg.appendChild(b);
    });
    c.appendChild(seg);
    box.appendChild(c);
    var c2 = el('div', 'card');
    c2.appendChild(el('h2', '', '선수 고르기 (먼저 누른 학생 = 🔵, 다음 = 🔴)'));
    c2.appendChild(studentPicker(function (s) {
      if (D.a && D.a.id === s.id) D.a = null; else if (D.b && D.b.id === s.id) D.b = null;
      else if (!D.a) D.a = s; else if (!D.b) D.b = s; else { D.b = s; }
      renderDuel();
    }, function (s) { return D.a && D.a.id === s.id ? 'pa' : D.b && D.b.id === s.id ? 'pb' : ''; }));
    box.appendChild(c2);
    var go = btn('', 'btn-primary btn-block sticky-go');
    function upd() {
      var ok = D.a && D.b && D.a.coins_available !== undefined;
      go.disabled = !(D.a && D.b);
      go.textContent = !(D.a && D.b) ? '두 학생을 고르세요' : '⚔️ ' + D.bet + '코인 걸고 대결 시작';
    }
    go.onclick = function () {
      if (!confirm(D.a.name + ' vs ' + D.b.name + '\n각각 ' + D.bet + '코인을 걸고 대결할까요?\n이긴 학생이 ' + D.bet + '코인을 가져가요.')) return;
      go.disabled = true;
      api('POST', '/api/admin/duels', { a_id: D.a.id, b_id: D.b.id, bet: D.bet, mode: D.mode, request_key: key() }).then(function (r) {
        if (!r.ok) { alert(r.error); upd(); return; }
        if (D.mode === 'tap') tapDuel(r.duel); else realDuel(r.duel);
      }).catch(function () { alert('서버에 연결할 수 없어요.'); upd(); });
    };
    box.appendChild(go);
    upd();
  }

  function duelScreen() { var f = $('duel'); f.textContent = ''; f.hidden = false; keepAwake(true); return f; }
  function closeDuel() { $('duel').hidden = true; keepAwake(false); D.a = D.b = null; load().then(function () { tab('duel'); }); }

  function settleUI(d, winner, scores) {
    return api('POST', '/api/admin/duels/' + d.id + '/settle', { winner: winner, a_score: scores ? scores[0] : null, b_score: scores ? scores[1] : null }).then(function (r) {
      if (!r.ok) { alert(r.error); return false; }
      buzz(200);
      XC.toast(winner === 'draw' ? '무승부! 코인 변화 없음' : ((winner === 'a' ? d.a_name : d.b_name) + ' 승리! +' + d.bet + '코인'), 3500);
      return true;
    });
  }
  function cancelDuel(d) { return api('POST', '/api/admin/duels/' + d.id + '/cancel', {}).then(function (r) { XC.toast(r.ok ? r.message : r.error); }); }

  function realDuel(d) {
    var f = duelScreen();
    var box = el('div', 'wrap'); box.style.cssText = 'display:flex;flex-direction:column;gap:14px;justify-content:center;min-height:100%';
    box.appendChild(el('h1', '', '🧑‍🏫 현실 대결'));
    box.appendChild(el('p', '', '각자 🪙' + d.bet + ' 걸었어요. 누가 이겼나요?'));
    box.appendChild(btn('🔵 ' + d.a_name + ' 승리', 'btn-primary', function () { if (confirm(d.a_name + ' 승리로 확정할까요?')) settleUI(d, 'a').then(function (ok) { if (ok) closeDuel(); }); }));
    box.lastChild.style.cssText = 'background:#1565c0;box-shadow:none;min-height:72px;font-size:1.3rem';
    box.appendChild(btn('🔴 ' + d.b_name + ' 승리', 'btn-primary', function () { if (confirm(d.b_name + ' 승리로 확정할까요?')) settleUI(d, 'b').then(function (ok) { if (ok) closeDuel(); }); }));
    box.lastChild.style.cssText = 'min-height:72px;font-size:1.3rem';
    box.appendChild(btn('🤝 무승부 (코인 변화 없음)', 'btn-ghost', function () { settleUI(d, 'draw').then(function (ok) { if (ok) closeDuel(); }); }));
    box.appendChild(btn('대결 취소', 'btn-ghost', function () { if (confirm('대결을 취소할까요? 건 코인은 돌려줘요.')) cancelDuel(d).then(closeDuel); }));
    f.appendChild(box);
  }

  function tapDuel(d) {
    audio();
    var f = duelScreen();
    var secs = S.duelCfg.tap_seconds;
    var score = [0, 0], state = 'ready', end = 0, raf = 0;
    function half(cls, name) {
      var h = el('div', 'duel-half ' + cls);
      h.appendChild(el('div', 'nm', name));
      var cnt = el('div', 'cnt', '0'); h.appendChild(cnt);
      var hint = el('div', 'hint', '준비하세요! 신호가 나면 내 화면을 마구 눌러요'); h.appendChild(hint);
      h.cnt = cnt; h.hint = hint;
      return h;
    }
    var A = half('a', '🔵 ' + d.a_name), B = half('b', '🔴 ' + d.b_name);
    var mid = el('div', 'duel-mid', '3');
    f.appendChild(A); f.appendChild(mid); f.appendChild(B);
    function tapOn(h, i) {
      h.addEventListener('pointerdown', function (e) {
        e.preventDefault(); audio();
        if (state !== 'go') return;
        score[i]++; h.cnt.textContent = score[i];
      });
      h.addEventListener('contextmenu', function (e) { e.preventDefault(); });
    }
    tapOn(A, 0); tapOn(B, 1);
    f.addEventListener('touchmove', function (e) { e.preventDefault(); }, { passive: false });
    var t0 = performance.now(), last = null;
    function loop() {
      var now = performance.now();
      if (state === 'ready') {
        var left = 3 - Math.floor((now - t0) / 1000);
        if (left !== last) { last = left; if (left > 0) beep(660, 150); }
        if (left <= 0) { state = 'go'; end = now + secs * 1000; beep(1200, 500); buzz(300); A.hint.textContent = B.hint.textContent = '마구 눌러요!'; }
        else mid.textContent = '준비 ' + left;
      } else if (state === 'go') {
        var l = Math.ceil((end - now) / 1000);
        mid.textContent = '⏱ ' + l + '초 · 🪙' + d.bet;
        if (now >= end) return done();
      }
      raf = requestAnimationFrame(loop);
    }
    function done() {
      state = 'done'; beep(440, 900); buzz([300, 100, 300]);
      var w = score[0] > score[1] ? 'a' : score[1] > score[0] ? 'b' : 'draw';
      A.hint.textContent = B.hint.textContent = '끝!';
      mid.textContent = '';
      var msg = w === 'draw' ? '🤝 무승부! (' + score[0] + ' : ' + score[1] + ')' : (w === 'a' ? '🔵 ' + d.a_name : '🔴 ' + d.b_name) + ' 승리! (' + score[0] + ' : ' + score[1] + ')';
      mid.appendChild(el('span', '', msg));
      var ok = btn('결과 확정', 'btn-green', function () { ok.disabled = true; settleUI(d, w, score).then(function (r) { if (r) closeDuel(); else ok.disabled = false; }); });
      ok.style.minHeight = '48px';
      var cx = btn('무효(취소)', 'btn-ghost', function () { if (confirm('이 대결을 무효로 할까요? 건 코인은 돌려줘요.')) cancelDuel(d).then(closeDuel); });
      cx.style.minHeight = '48px';
      mid.appendChild(ok); mid.appendChild(cx);
      keepAwake(false);
    }
    raf = requestAnimationFrame(loop);
  }

  /* ================= NFC 카드 등록 ================= */
  var newCards = [];
  function copyText(text, inp) {
    if (navigator.clipboard && window.isSecureContext) { navigator.clipboard.writeText(text).then(function () { XC.toast('복사했어요'); }); return; }
    try { inp.focus(); inp.select(); inp.setSelectionRange(0, 999); if (document.execCommand('copy')) { XC.toast('복사했어요'); return; } } catch (e) { }
    XC.toast('주소를 길게 눌러 복사해 주세요');
  }
  function renderCards() {
    var box = $('tab-cards'); box.textContent = '';
    var c = el('div', 'card');
    c.appendChild(el('h2', '', '새 NFC 카드 등록'));
    var ol = el('ol', 'steps');
    ['아래 "새 카드 만들기"를 눌러요.', '주소를 복사해서 NFC Tools 같은 NFC 기록 앱 → 쓰기 → URL 에 붙여 넣고, 빈 카드에 휴대폰을 대서 써요.',
     '다 쓴 카드를 이 휴대폰으로 찍어요 → "✅ 카드 등록 확인"이 뜨면 성공!', '관리자 컴퓨터 > NFC 태그 관리에서 이 카드에 게임을 지정해요. (카드는 다시 쓸 필요 없어요)'].forEach(function (t) { ol.appendChild(el('li', '', t)); });
    c.appendChild(ol);
    c.appendChild(el('p', 'muted', '※ 빈 카드는 휴대폰 브라우저가 직접 읽을 수 없어서 주소를 한 번 써 넣어야 해요. 이 프로그램이 카드에 직접 쓰지는 않아요.'));
    var row = el('div', 'btn-row');
    [1, 5, 10].forEach(function (n) {
      row.appendChild(btn(n === 1 ? '🏷️ 새 카드 만들기' : n + '장 한꺼번에', n === 1 ? 'btn-primary' : 'btn-ghost', function () {
        api('POST', '/api/admin/tags/new', { count: n }).then(function (r) {
          if (!r.ok) { alert(r.error); return; }
          newCards = r.cards.concat(newCards); buzz(60); load().then(renderCards);
        });
      }));
    });
    c.appendChild(row);
    box.appendChild(c);
    // 아직 게임이 지정되지 않은 카드(서버 기준) — 새로 만든 카드가 맨 위
    var fresh = newCards.map(function (n) { return n.code; });
    var pending = (S.allTags || []).filter(function (t) { return t.kind === 'NEW'; })
      .sort(function (a, b) { return (fresh.indexOf(b.code) >= 0) - (fresh.indexOf(a.code) >= 0) || (a.code < b.code ? -1 : 1); });
    pending.forEach(function (t) {
      var nc = { code: t.code, url: t.url };
      var k = el('div', 'card');
      var head = el('div', 'rg');
      head.appendChild(el('b', '', '🏷️ ' + nc.code));
      head.appendChild(el('span', t.verified_at ? 'ok-tag' : 'wait-tag', t.verified_at ? '✅ 확인됨' : '⏳ 카드에 쓰고 이 폰으로 찍어 주세요'));
      k.appendChild(head);
      var inp = el('input', 'card-url'); inp.readOnly = true; inp.value = nc.url;
      k.appendChild(inp);
      k.appendChild(btn('📋 주소 복사', 'btn-green btn-block', function () { copyText(nc.url, inp); }));
      box.appendChild(k);
    });
    var c2 = el('div', 'card');
    c2.appendChild(el('h2', '', '등록된 카드 현황'));
    var kinds = { NEW: '미지정', GAME: '미니게임', REAL: '현실 게임', JOIN: '회원가입', SHOP: '상점' };
    var ul = el('ul', 'log');
    (S.allTags || []).forEach(function (t) {
      var li = el('li');
      li.appendChild(el('b', '', t.code));
      li.appendChild(el('span', t.kind === 'NEW' ? 'wait-tag' : '', kinds[t.kind] + (t.shop_off ? ' (꺼짐 — 상점 사용 꺼짐)' : '') + (t.game_name ? ' · ' + t.game_name : '') + (t.kind === 'NEW' ? ' (컴퓨터에서 지정 필요)' : '')));
      li.appendChild(el('span', t.verified_at ? 'ok-tag' : 'muted', t.verified_at ? '✅ ' + fmtT(t.verified_at) : '폰 확인 전'));
      ul.appendChild(li);
    });
    c2.appendChild(ul);
    c2.appendChild(el('p', 'muted', '이미 쓴 카드를 이 휴대폰으로 찍으면 어떤 게임에 연결됐는지 보여 주고 "확인됨"으로 기록해요. 행사 전 카드 점검에 쓰세요.'));
    box.appendChild(c2);
  }

  /* ================= 기록 ================= */
  function renderLog() {
    var box = $('tab-log'); box.textContent = '';
    var c = el('div', 'card'); c.appendChild(el('h2', '', '최근 코인·별 지급'));
    var ul = el('ul', 'log'); c.appendChild(ul); box.appendChild(c);
    api('GET', '/api/admin/awards').then(function (d) {
      if (!d.history || !d.history.length) ul.appendChild(el('li', 'muted', '아직 기록이 없어요.'));
      (d.history || []).slice(0, 40).forEach(function (x) {
        var li = el('li', x.cancelled || x.is_cancel ? 'cx' : '');
        li.appendChild(el('span', 'muted', fmtT(x.at)));
        li.appendChild(el('b', '', x.name));
        li.appendChild(el('span', '', x.activity + ' 🪙' + x.coins + (x.stars ? ' ⭐' + x.stars : '')));
        if (!x.cancelled && !x.is_cancel) {
          var b = btn('취소', 'btn-ghost', function () {
            if (!confirm(x.name + ' 학생의 [' + x.activity + '] 지급을 취소할까요?')) return;
            api('POST', '/api/admin/awards/' + x.id + '/cancel', {}).then(function (r) { XC.toast(r.ok ? r.message : r.error); renderLog(); });
          });
          b.style.minHeight = '40px'; li.appendChild(b);
        }
        ul.appendChild(li);
      });
    });
    var c2 = el('div', 'card'); c2.appendChild(el('h2', '', '최근 코인 대결'));
    var ul2 = el('ul', 'log'); c2.appendChild(ul2); box.appendChild(c2);
    var st = { open: '진행 중', settled: '완료', cancelled: '취소' };
    (S.duels || []).forEach(function (x) {
      var li = el('li');
      li.appendChild(el('span', 'muted', fmtT(x.created_at)));
      li.appendChild(el('b', '', x.a_name + ' vs ' + x.b_name));
      li.appendChild(el('span', '', '🪙' + x.bet + ' · ' + st[x.status] + (x.status === 'settled' ? (x.winner_name ? ' · 승자 ' + x.winner_name : ' · 무승부') : '')));
      if (x.status === 'open') {
        var b = btn('정리(취소)', 'btn-ghost', function () { cancelDuel(x).then(function () { load().then(renderLog); }); });
        b.style.minHeight = '40px'; li.appendChild(b);
      }
      ul2.appendChild(li);
    });
    if (!(S.duels || []).length) ul2.appendChild(el('li', 'muted', '아직 대결이 없어요.'));
  }

  /* ---------------- Wi-Fi QR 보여주기 (데이터 쓰는 학생용) ---------------- */
  if (document.documentElement.getAttribute('data-cloud') === 'on') $('wifi-btn').style.display = 'none';   // v4.8.3 인터넷 사이트 방식: 학원 Wi-Fi 필요 없음
  $('wifi-btn').onclick = function () {
    api('GET', '/api/admin/wifi_info').then(function (d) {
      if (!d.ok) return;
      if (!d.has_qr) { alert('관리자 컴퓨터 > 네트워크·설정에서 학원 Wi-Fi 이름·비밀번호를 먼저 저장해 주세요.'); return; }
      $('wifi-qr').src = '/api/admin/wifi_qr.png?t=' + Date.now();
      $('wifi-text').textContent = d.ssid + (d.security !== 'nopass' && d.password ? ' / ' + d.password : '');
      $('wifi').hidden = false; keepAwake(true);
    });
  };
  $('wifi-close').onclick = function () { $('wifi').hidden = true; keepAwake(false); };

  /* ---------------- 시작 ---------------- */
  function boot() {
    load().then(function (ok) {
      if (!ok) { showLogin(); return; }
      $('app').hidden = false;
      var real = XC.qs('real'), auto = XC.qs('auto') === '1';
      if (real) {
        history.replaceState(null, '', '/teacher');   // 새로고침해도 다시 시작되지 않도록
        var a = S.acts.filter(function (x) { return x.id === real; })[0];
        tab('real');
        if (a && a.play_sec > 0 && auto) startTimer(a);
        else if (a) XC.toast('이 현실 게임은 타이머가 없어요');
      } else tab(XC.qs('tab') === 'cards' ? 'cards' : 'give');
    });
  }
  api('GET', '/api/admin/activities').then(function (d) { if (d.ok) boot(); else showLogin(); }).catch(function () { showLogin(); });
})();
