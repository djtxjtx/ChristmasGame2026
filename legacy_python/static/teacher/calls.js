/* v4.1.2 선생님 호출판 (/teacher/calls) — 담당 선생님 휴대폰.
 * 할 수 있는 일: 호출 목록 보기·[확인(가는 중)]·[결과 입력]·도움 [해결]·[타이머 강제 종료]·나가기. 그 밖의 관리자 기능은 서버가 막는다(403).
 * 로그인은 4자리 숫자판(키보드 없음). 세션은 HttpOnly 쿠키라 이 화면 스크립트도 토큰을 읽지 못한다. */
(function () {
  'use strict';
  var $ = function (id) { return document.getElementById(id); };
  var el = XS.el, btn = XS.btn;
  var known = {}, first = true, timers = {}, working = false, soundWanted = false;

  function showLogin(msg) {
    $('app').hidden = true; $('work').hidden = true; $('login').hidden = false;
    var box = $('pin'); box.textContent = '';
    XS.pinPad(box, function (pin, say) {
      XS.api('POST', '/api/teacher/login', { pin: pin }).then(function (d) {
        if (!d.ok) { say(d.error || '비밀번호가 맞지 않아요'); return; }
        $('login').hidden = true; first = true; known = {};
        load();
      }).catch(function () { say('서버에 연결할 수 없어요.'); });
    }, '🔒 선생님 비밀번호 4자리');
    if (msg) XS.toast(msg);
  }

  function action(id, act) {
    return XS.api('POST', '/api/teacher/calls/' + encodeURIComponent(id) + '/' + act, {}).then(function (d) {
      if (!d.ok) XS.toast(d.error || '처리하지 못했어요.');
      load();
    });
  }
  function stopTimer(mid) {
    if (!confirm('이 경기의 타이머를 지금 멈출까요?')) return;
    XS.api('POST', '/api/teacher/match/' + mid + '/timer_stop', {}).then(function (d) {
      XS.toast(d.ok ? '타이머를 멈췄어요.' : (d.error || '멈추지 못했어요.'));
      load();
    });
  }
  function openResult(c) {
    working = true;
    $('app').hidden = true; $('work').hidden = false;
    var box = $('work-box'); box.textContent = '';
    box.appendChild(el('p', 'muted', c.emoji + ' ' + c.station_name + ' · ' + (c.participants || []).join(', ')));
    var holder = el('div'); box.appendChild(holder);
    XS.result(holder, {
      mid: c.match_id,
      onSaved: function () { setTimeout(back, 1200); },
      onExpired: function () { showLogin('다시 들어와 주세요.'); },
      onClose: back
    });
  }
  function back() { working = false; $('work').hidden = true; $('app').hidden = false; load(); }

  function timerBox(parent, key, ti) {
    var t = timers[key];
    if (!t) t = timers[key] = XS.timer(parent, { compact: true });
    else parent.appendChild(t.el);
    t.update(ti, { mine: false, soundOn: false });
    t._seen = true;
  }

  function render(d) {
    $('scope').textContent = d.scope_label || '';
    var list = $('list'); list.textContent = '';
    Object.keys(timers).forEach(function (k) { timers[k]._seen = false; });
    var fresh = 0;
    (d.calls || []).forEach(function (c) {
      var isNew = !known[c.id] && c.status === 'open';
      if (isNew && !first) fresh++;
      known[c.id] = 1;
      var it = el('div', 'c-item' + (c.red ? ' red' : '') + (c.status === 'acked' ? ' acked' : ''));
      var h = el('div', 'h');
      h.appendChild(el('b', '', (c.emoji || '🙋') + ' ' + (c.station_name || '')));
      h.appendChild(el('span', 'k', c.kind_label + (c.status === 'acked' ? ' · 가는 중(' + (c.acked_by || '') + ')' : '')));
      h.appendChild(el('span', 'w', Math.floor(c.elapsed_sec / 60) + '분 ' + (c.elapsed_sec % 60) + '초 전'));
      it.appendChild(h);
      if (c.caller) it.appendChild(el('div', 'p', '부른 학생: ' + c.caller));
      if (c.participants && c.participants.length) it.appendChild(el('div', 'p', '참가: ' + c.participants.join(', ')));
      if (c.location) it.appendChild(el('div', 'p', '📍 ' + c.location));
      (c.safety_notes || []).slice(0, 3).forEach(function (n) { it.appendChild(el('div', 'c-safe', '⚠️ ' + n)); });
      if (c.timer) timerBox(it, 'c' + c.id, c.timer);
      var row = el('div', 'btn-row');
      if (c.status === 'open') row.appendChild(btn('btn-ghost', '✅ 확인(가는 중)', function () { action(c.id, 'ack'); }));
      if (c.can_result) row.appendChild(btn('btn-primary', '📝 결과 입력', function () { openResult(c); }));
      if (c.can_resolve) row.appendChild(btn('btn-green', '✔ 해결', function () { action(c.id, 'resolve'); }));
      if (c.timer && c.timer.state === 'running') row.appendChild(btn('btn-ghost', '⏹ 타이머 강제 종료', function () { stopTimer(c.match_id); }));
      it.appendChild(row);
      list.appendChild(it);
    });
    var tb = $('timers'); tb.textContent = '';
    var callMatches = {}; (d.calls || []).forEach(function (c) { if (c.match_id) callMatches[c.match_id] = 1; });
    (d.timers || []).forEach(function (m) {
      if (callMatches[m.match_id]) return;
      var it = el('div', 'c-item acked');
      it.appendChild(el('div', 'h', m.emoji + ' ' + m.station_name + ' · 타이머 진행 중'));
      it.appendChild(el('div', 'p', m.participants.join(', ')));
      timerBox(it, 'm' + m.match_id, m.timer);
      it.appendChild(btn('btn-ghost btn-block', '⏹ 타이머 강제 종료', function () { stopTimer(m.match_id); }));
      tb.appendChild(it);
    });
    Object.keys(timers).forEach(function (k) { if (!timers[k]._seen) { timers[k].destroy(); delete timers[k]; } });
    $('empty').hidden = !!((d.calls || []).length || (d.timers || []).length);
    if (fresh) {
      XS.vibrate([300, 100, 300]);
      XS.sound.play('call', 'call', soundWanted);
      XS.toast('🔔 새 호출 ' + fresh + '건');
    }
    $('sound-off').hidden = !(soundWanted && !XS.sound.ok());
    first = false;
  }

  function load() {
    if (working) return Promise.resolve();
    return XS.api('GET', '/api/teacher/calls').then(function (d) {
      if (d._status === 401) { showLogin(); return; }
      if (!d.ok) { XS.toast(d.error || '불러오지 못했어요.'); return; }
      $('login').hidden = true; $('app').hidden = false;
      render(d);
    }).catch(function () { XS.toast('서버에 연결할 수 없어요. Wi-Fi를 확인해 주세요.'); });
  }

  $('sound').onclick = function () {
    soundWanted = XS.sound.unlock();
    this.classList.toggle('on', soundWanted);
    this.textContent = soundWanted ? '🔊 소리 켜짐' : '🔇 소리 안 됨';
    $('sound-off').hidden = soundWanted;
  };
  $('logout').onclick = function () {
    if (!confirm('호출판에서 나갈까요?')) return;
    XS.api('POST', '/api/teacher/logout', {}).then(function () { showLogin(); });
  };
  XS.startSync();
  load();
  setInterval(function () { if (!document.hidden) load(); }, 3000);
  document.addEventListener('visibilitychange', function () { if (!document.hidden) load(); });
})();
