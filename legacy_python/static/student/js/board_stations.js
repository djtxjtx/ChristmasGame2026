/* v4.1 현황판(/board): 현장 보드게임 상태·경기 중·다음 차례·선생님 호출·타이머. /board 에서만 그린다(학생 랭킹 화면 제외).
 * 이름 가리기(설정 board_name_mask)는 서버가 처리한다. 소리는 관리자 설정 board_timer_sound 가 켜져 있고 이 화면에서 [🔊]을 누른 뒤에만. */
(function () {
  'use strict';
  if (document.body.getAttribute('data-board') !== '1' || !window.XS) return;
  var el = XS.el, box = document.getElementById('board-stations');
  if (!box) return;
  var timers = {}, soundOn = false, known = {}, first = true;
  function render(d) {
    box.hidden = !d.stations.length;
    box.textContent = '';
    var head = el('h2', '', '🎲 현장 보드게임');
    if (d.board_sound) {
      var sb = XS.btn('btn-ghost', soundOn ? '🔊 소리 켜짐' : '🔇 소리 켜기', function () { soundOn = XS.sound.unlock(); render(d); });
      sb.style.minHeight = '48px'; sb.style.marginLeft = '8px'; sb.style.fontSize = '.9rem';
      head.appendChild(sb);
    }
    box.appendChild(head);
    if (d.calls.length) {
      var cl = el('div', 'bs-calls');
      d.calls.forEach(function (c) {
        cl.appendChild(el('div', 'bs-call' + (c.red ? ' red' : '') + (c.acked ? ' acked' : ''),
          '🔔 ' + c.emoji + ' ' + c.station_name + ' · ' + c.kind_label + (c.acked ? ' · 선생님 가는 중' : '')));
      });
      box.appendChild(cl);
    }
    var fresh = d.calls.filter(function (c) { var k = c.emoji + c.station_name + c.kind_label; var n = !known[k]; known[k] = 1; return n && !c.acked; }).length;
    if (fresh && !first) XS.sound.play('call', 'board_call', soundOn && d.board_sound);
    first = false;
    var grid = el('div', 'bs-grid'), seen = {};
    d.stations.forEach(function (s) {
      var it = el('div', 'bs-st');
      it.appendChild(el('b', '', s.emoji + ' ' + s.name));
      it.appendChild(el('div', 's', s.state_text + (s.queue ? ' · 대기 ' + s.queue + '명' : '')));
      if (s.playing.length) it.appendChild(el('div', 'p', '경기 중: ' + s.playing.join(', ')));
      if (s.next.length) it.appendChild(el('div', 'p', '다음 차례: ' + s.next.join(', ')));
      (s.timers || []).forEach(function (ti, i) {
        var k = s.id + ':' + i; seen[k] = 1;
        var t = timers[k] || (timers[k] = XS.timer(it, { compact: true }));
        it.appendChild(t.el);
        t.update(ti, { mine: soundOn && d.board_sound, soundOn: false });
      });
      grid.appendChild(it);
    });
    Object.keys(timers).forEach(function (k) { if (!seen[k]) { timers[k].destroy(); delete timers[k]; } });
    box.appendChild(grid);
  }
  function load() {
    if (document.hidden) return;
    XS.api('GET', '/api/board/stations').then(function (d) {
      if (d.ok) render(d);
      if (d && d.xnotice && d.xnotice.board && window.XNoticeBar && XNoticeBar.board) XNoticeBar.board(d.xnotice.board, d.xnotice.zone);   // v4.3.3 현황판 랭킹 외 영역 공지
    }).catch(function () {});
  }
  XS.startSync();
  load();
  setInterval(load, 3000);
})();
