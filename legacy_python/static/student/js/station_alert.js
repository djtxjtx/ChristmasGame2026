/* v4.1 현장 보드게임 — 지도·게임·상점 화면 공통: 줄 서기 띠, "내 차례예요" 전체 화면 알림(소리·진동), 미리 알림, 결과 팝업.
 * 지도 화면에는 "🎲 보드게임 존"(#board-zone)과 "지금 바로 할 수 있는 보드게임" 안내를 그린다.
 * 게임 중이면 공통 프레임워크(XmasGame.pauseFromOutside)로 미니게임을 잠시 멈춘다. 게임 이름·개수는 서버 데이터. */
(function () {
  'use strict';
  if (!window.XS) return;
  var el = XS.el, btn = XS.btn;
  var bar = null, space = null, over = null, lastCalled = null, lastPre = null, shownResult = {}, shownNotice = {};
  var page = document.body.classList.contains('play-page') ? 'play' : (document.getElementById('board-zone') ? 'map' : 'other');

  function ensureBar() {
    if (bar) return bar;
    bar = el('div', 'sa-bar'); bar.setAttribute('role', 'status'); bar.hidden = true;
    space = el('div', 'sa-space'); space.hidden = true;
    document.body.appendChild(space); document.body.appendChild(bar);
    return bar;
  }
  function leave(e) {
    if (!confirm(e.kind === 'queue' ? e.emoji + ' ' + e.name + ' 줄에서 나갈까요?' : '이번 차례를 나갈까요?')) return;
    XS.api('POST', '/api/stations/' + encodeURIComponent(e.station_id) + '/leave', {}).then(function (d) {
      if (!d.ok && d.error) XS.toast(d.error);
      closeOver(); poll();
    });
  }
  function renderBar(e) {
    ensureBar();
    if (!e || e.status === 'called' || page === 'play') { bar.hidden = true; space.hidden = true; return; }
    bar.hidden = false; space.hidden = false; bar.textContent = '';
    bar.classList.toggle('pre', !!e.pre_text);
    var t = el('div', 'sa-t');
    if (e.status === 'queue') {
      t.appendChild(document.createTextNode(e.emoji + ' ' + e.name + ' 줄 ' + e.pos + '번째 · ' + e.est_text));
      if (e.pre_text) t.appendChild(el('small', '', e.pre_text));
      else if (e.paused) t.appendChild(el('small', '', '⏸ 잠시 멈춤 — 줄은 그대로예요'));
    } else {
      t.appendChild(document.createTextNode(e.emoji + ' ' + e.name + ' ' + (e.status === 'gather' ? '모이는 중' : e.status === 'result_wait' ? '결과 입력 대기' : '경기 중')));
    }
    bar.appendChild(t);
    var go = el('a', 'btn btn-ghost', '보기'); go.href = '/station/' + encodeURIComponent(e.station_id); bar.appendChild(go);
    if (e.status === 'queue') bar.appendChild(btn('btn-ghost', '줄 나가기', function () { leave(e); }));
  }

  function closeOver() { if (over) { clearInterval(over._iv); over.remove(); over = null; } }
  function alertCalled(e) {
    if (over && over._key === 'c' + e.match_id) return;
    closeOver();
    if (page === 'play' && window.XmasGame && XmasGame.pauseFromOutside) XmasGame.pauseFromOutside('🔔 ' + e.name + ' 차례예요!');
    over = el('div', 'sa-over'); over._key = 'c' + e.match_id;
    over.setAttribute('role', 'alertdialog'); over.setAttribute('aria-live', 'assertive');
    var box = el('div', 'sa-box');
    box.appendChild(el('div', 'sa-big', '🔔 ' + e.emoji + ' ' + e.name + ' 차례예요!'));
    box.appendChild(el('p', '', '테이블로 가서 태그를 찍어 주세요'));
    var cnt = el('div', 'sa-cnt'); box.appendChild(cnt);
    var go = el('a', 'btn btn-primary', '지금 갈게요'); go.href = '/station/' + encodeURIComponent(e.station_id); box.appendChild(go);
    box.appendChild(btn('btn-ghost', '이번 차례 나가기', function () { leave(e); }));
    box.appendChild(btn('btn-ghost', '닫기', closeOver));
    over.appendChild(box);
    document.body.appendChild(over);
    function tick() { cnt.textContent = XS.mmss(Math.max(0, (e.deadline || 0) - XS.now())); }
    tick(); over._iv = setInterval(tick, 500);
    XS.vibrate([400, 150, 400, 150, 400]);
    XS.sound.play('alert', 'turn', !!e.alert_sound);   // 소리는 브라우저가 허용한 경우에만(이 화면에서 한 번이라도 누른 뒤)
  }
  function showResult(r) {
    if (shownResult[r.match_id]) return;
    shownResult[r.match_id] = 1;
    closeOver();
    over = el('div', 'sa-over'); over._key = 'r' + r.match_id;
    var box = el('div', 'sa-box');
    var card = el('div', 'st-result');
    card.appendChild(el('div', 'muted', r.emoji + ' ' + r.station_name));
    card.appendChild(el('div', 't', r.title));
    if (r.coin_line) card.appendChild(el('div', 'c', '🪙 ' + r.coin_line + (r.stars ? ' · ' + '★★★'.slice(0, r.stars) : '')));
    if (r.note) card.appendChild(el('p', 'muted', r.note));
    if (r.rank_band && r.rank_band.rank) card.appendChild(el('p', 'muted', (r.rank_band.group_name || '') + ' ' + r.rank_band.rank + '위'));
    box.appendChild(card);
    box.appendChild(btn('btn-green', '확인', function () {
      XS.api('POST', '/api/stations/me/seen', { result_match: r.match_id });
      closeOver();
    }));
    over.appendChild(box);
    document.body.appendChild(over);
  }
  function notices(list) {
    var ids = [];
    (list || []).forEach(function (n) {
      if (shownNotice[n.id]) return;
      shownNotice[n.id] = 1; ids.push(n.id);
      XS.toast(n.text, 5000);
    });
    if (ids.length) XS.api('POST', '/api/stations/me/seen', { notice_ids: ids });
  }

  function poll() {
    if (document.hidden) return;
    XS.api('GET', '/api/stations/me').then(function (d) {
      if (!d.ok) return;
      var e = d.entry;
      renderBar(e);
      if (e && e.status === 'called') { alertCalled(e); lastCalled = e.match_id; }
      else if (over && over._key && over._key.charAt(0) === 'c') closeOver();
      if (e && e.pre_text && e.pre_text !== lastPre) { lastPre = e.pre_text; XS.vibrate(200); XS.toast(e.emoji + ' ' + e.name + ': ' + e.pre_text, 4000); }
      if (!e || !e.pre_text) lastPre = null;
      if (d.result && page !== 'play') showResult(d.result);
      notices(d.notices);
    }).catch(function () {});
  }

  /* ---------------- 지도: 🎲 보드게임 존 ---------------- */
  function zone() {
    var z = document.getElementById('board-zone');
    if (!z || document.hidden) return;
    XS.api('GET', '/api/stations/zone').then(function (d) {
      if (!d.ok) return;
      z.textContent = '';
      z.hidden = !d.stations.length;
      if (!d.stations.length) return;
      z.appendChild(el('h2', '', '🎲 보드게임 존'));
      var list = el('div', 'bz-list');
      d.stations.forEach(function (s) {
        var a = el('a', 'bz-item'); a.href = '/station/' + encodeURIComponent(s.id);
        a.appendChild(el('span', 'e', s.emoji));
        var n = el('span', 'n', s.name);
        n.appendChild(el('span', 's', s.state_text));
        a.appendChild(n);
        list.appendChild(a);
      });
      z.appendChild(list);
      if (d.free && d.free.length) z.appendChild(el('p', 'bz-rec', '✨ 지금 바로 할 수 있는 보드게임: ' + d.free.slice(0, 3).join(', ')));
    }).catch(function () {});
  }

  // 사용자가 화면을 한 번이라도 누르면 소리 허용(차례 알림 소리용)
  document.addEventListener('pointerdown', function once() { XS.sound.unlock(); document.removeEventListener('pointerdown', once); }, { passive: true });
  XS.startSync();
  poll(); zone();
  setInterval(poll, 4000);
  setInterval(zone, 10000);
  document.addEventListener('visibilitychange', function () { if (!document.hidden) { poll(); zone(); } });
})();
