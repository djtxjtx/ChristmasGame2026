/* v4.10.0 현장 게임 관리자 화면 — 진행 중인 팀(학생)의 승·패 고르기, 최근 5경기 고치기.
 * /manage/<현장 게임 id>(관리자)와 담당 선생님 화면(/staff)이 같은 부품(XManage.mount)을 쓴다.
 * 학생이 태그를 찍으면 3초 안에 저절로 나온다. 고르던 것은 새로 고쳐도 남는다. 글자는 모두 textContent 로만. */
(function () {
  'use strict';
  var NO_NET = '연결이 끊겼어요. 인터넷을 확인해 주세요.';

  var TIMER = { none: '⏱ 학생 휴대폰에서 [게임 시작하기]를 누르면 시간을 재요', running: '⏱ 시간을 재고 있어요', ended: '⏱ 시간이 끝났어요. 결과를 골라 주세요' };

  function el(tag, cls, text, kids) {
    var e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text !== undefined && text !== null) e.textContent = text;
    (kids || []).forEach(function (k) { if (k) e.appendChild(k); });
    return e;
  }
  function btn(text, cls, fn) {
    var b = el('button', 'btn ' + (cls || ''), text);
    b.type = 'button';
    b.addEventListener('click', fn);
    return b;
  }
  function api(path, body) {
    var o = { method: body ? 'POST' : 'GET', credentials: 'same-origin', headers: { 'X-CG': '1' } };
    if (body) { o.headers['Content-Type'] = 'application/json'; o.body = JSON.stringify(body); }
    return fetch(path, o).then(function (r) { return r.json(); }).catch(function () { return { ok: false, net: true, error: NO_NET }; });
  }

  function mount(root, sid, opts) {
    opts = opts || {};
    var url = '/api/manage/' + encodeURIComponent(sid);
    var data = null, key = '', busy = false, message = null;
    var picks = {};      // 경기 id → {학생 id: 'win'|'lose'}
    var points = {};     // 경기 id → {학생 id: 선생님이 넣은 승리 포인트(글자)}. 포인트를 직접 넣는 게임만
    var editing = null;  // 고치는 중인 최근 경기 id
    var asking = null;   // 취소할지 묻는 중인 경기 id
    var box = el('div', 'mg');
    root.appendChild(box);

    function accept(d) {
      if (d.manage_login) { stop(); if (opts.onLogin) opts.onLogin(); else location.href = '/manage'; return false; }
      if (!d.ok) { message = { bad: true, text: d.error || '안 됐어요. 다시 해 주세요.' }; key = ''; return false; }
      if (message && message.net) message = null;
      data = d;
      return true;
    }
    function load() {
      if (busy) return Promise.resolve();
      return api(url).then(function (d) {
        if (busy) return;   // 저장하는 사이에 온 예전 목록은 버린다
        var had = !!message;
        if (!accept(d)) { if (message && d.net) message.net = true; draw(); return; }
        var k = JSON.stringify([d.station, d.playing, d.waiting, d.queue, d.recent]);
        if (k !== key || had !== !!message) { key = k; draw(); }
      });
    }
    function send(action, body, done) {
      if (busy) return;
      busy = true; message = null; draw();
      api(url + '/' + action, body).then(function (d) {
        busy = false;
        if (accept(d)) { message = done ? { text: done } : null; if (body.match_id) { delete picks[body.match_id]; delete points[body.match_id]; } editing = null; asking = null; }
        else if (!d.net) load();
        draw();
      });
    }

    function person(match, p, versus) {
      var mine = picks[match.match_id] || {};
      var row = el('div', 'mg-pick');
      [['win', '🏆 승리'], ['lose', versus ? '패배' : '실패']].forEach(function (o) {
        var b = btn(o[1], o[0], function () {
          var m = picks[match.match_id] = picks[match.match_id] || {};
          m[p.student_id] = o[0];
          if (match.people.length === 2) match.people.forEach(function (q) {   // 두 명이면 상대는 저절로 반대
            if (q.student_id !== p.student_id) m[q.student_id] = o[0] === 'win' ? 'lose' : 'win';
          });
          draw();
        });
        b.disabled = busy;
        b.setAttribute('aria-pressed', mine[p.student_id] === o[0] ? 'true' : 'false');
        b.setAttribute('aria-label', p.name + ' ' + o[1]);
        row.appendChild(b);
      });
      return el('div', 'mg-person', null, [el('div', 'mg-name', p.name + ' ', [el('small', '', p.grade || '')]), row,
        asksPoints(match, p) ? pointBox(match, p) : null]);
    }
    // v4.10.10 승리 포인트 직접 넣기: 한 판 한도까지만(서버도 다시 확인)
    function asksPoints(match, p) { return data.station.win_points_max > 0 && (picks[match.match_id] || {})[p.student_id] === 'win'; }
    function pointText(match, p) {
      var v = (points[match.match_id] || {})[p.student_id];
      return v === undefined ? String(Math.min(data.station.coins_win, data.station.win_points_max)) : v;
    }
    function pointOk(match, p) { var v = pointText(match, p); return /^[0-9]{1,6}$/.test(v) && Number(v) <= data.station.win_points_max; }
    function pointBox(match, p) {
      var max = data.station.win_points_max, name = data.point_name;
      var inp = el('input', 'mg-points'), hint = el('p', 'say');
      inp.type = 'text'; inp.inputMode = 'numeric'; inp.maxLength = 6; inp.autocomplete = 'off';
      inp.value = pointText(match, p); inp.disabled = busy;
      inp.setAttribute('aria-label', p.name + ' 승리 ' + name);
      inp.setAttribute('data-points', match.match_id + ':' + p.student_id);
      function check() {
        var ok = pointOk(match, p);
        hint.textContent = ok ? '한 판에 ' + max + '까지 줄 수 있어요' : '⚠️ 0부터 ' + max + '까지 숫자로 넣어 주세요';
        inp.setAttribute('aria-invalid', ok ? 'false' : 'true');
        var save = box.querySelector('[data-save="' + match.match_id + '"]');
        if (save) save.disabled = busy || !picked(match);
      }
      inp.addEventListener('focus', function () { inp.select(); });
      inp.addEventListener('input', function () {
        (points[match.match_id] = points[match.match_id] || {})[p.student_id] = inp.value.trim();
        check();
      });
      check();
      return el('label', 'mg-give', null, [el('span', '', '줄 ' + name), inp, hint]);
    }
    function sentPoints(match) {
      var out = {};
      match.people.forEach(function (p) { if (asksPoints(match, p)) out[p.student_id] = Number(pointText(match, p)); });
      return out;
    }
    function picked(match) {
      var mine = picks[match.match_id] || {};
      return match.people.every(function (p) { return p.outcome === 'excluded' || (mine[p.student_id] && (!asksPoints(match, p) || pointOk(match, p))); });
    }
    function saveBtn(match, text, action, done) {
      var b = btn(text, 'go', function () { send(action, { match_id: match.match_id, outcomes: picks[match.match_id], points: sentPoints(match) }, done); });
      b.disabled = busy || !picked(match);
      b.setAttribute('data-save', match.match_id);
      return b;
    }
    function cancelPart(m) {
      if (asking !== m.match_id) return btn('취소', '', function () { asking = m.match_id; draw(); });
      return el('div', 'mg-person', null, [el('p', 'say', '이 경기를 취소할까요? 기록과 ' + data.point_name + ' 없이 끝나요.'),
        el('div', 'mg-pick', null, [btn('네, 취소', 'stop', function () { send('cancel', { match_id: m.match_id }, '취소했어요'); }),
          btn('아니요', 'primary', function () { asking = null; draw(); })])]);
    }

    function draw() {
      if (!data) { if (message) { box.textContent = ''; box.appendChild(el('p', 'box warn', message.text)); } return; }
      var s = data.station, versus = s.versus;
      var typing = box.contains(document.activeElement) && document.activeElement.getAttribute('data-points');
      box.textContent = '';
      box.appendChild(el('h1', '', s.emoji + ' ' + s.name));
      if (s.subtitle) box.appendChild(el('p', 'sub', s.subtitle));
      if (data.rehearsal) box.appendChild(el('p', 'sub', '🧪 연습 중이에요. 실제 기록이 남지 않아요.'));
      if (message) {
        var note = el('p', 'box' + (message.bad ? ' warn' : ' soft'), (message.bad ? '⚠️ ' : '✅ ') + message.text);
        note.setAttribute('role', 'status');
        box.appendChild(note);
      }
      if (s.paused) box.appendChild(el('p', 'box warn', '⏸ 잠시 멈췄어요. 학생이 참가할 수 없어요.'));

      box.appendChild(el('h2', '', versus ? '지금 하고 있는 팀' : '지금 하고 있는 학생'));
      if (!data.playing.length) box.appendChild(el('p', 'box soft', versus ? '아직 없어요. 두 명이 태그를 찍으면 여기에 나와요.' : '아직 없어요. 학생이 태그를 찍으면 여기에 나와요.'));
      var grid = el('div', 'mg-grid'); grid.id = 'mg-playing';
      data.playing.forEach(function (m) {
        var card = el('section', 'mg-card' + (m.called ? ' called' : ''), null, [el('div', 'mg-head', null, [
          el('span', '', versus ? m.set_no + '번 팀' : '도전 중'), el('span', '', (m.called ? '🔔 불렀어요 · ' : '') + m.minutes + '분')])]);
        card.setAttribute('data-match', m.match_id);
        if (m.timer) card.appendChild(el('p', 'say', TIMER[m.timer]));
        m.people.forEach(function (p) { card.appendChild(person(m, p, versus)); });
        if (m.can_save) card.appendChild(saveBtn(m, '결과 저장', 'result', '저장했어요'));
        else card.appendChild(el('p', 'say', '한 명이 나갔어요. 취소를 눌러 주세요.'));
        card.appendChild(cancelPart(m));
        grid.appendChild(card);
      });
      box.appendChild(grid);

      data.waiting.forEach(function (m) {
        var names = m.people.map(function (p) { return p.name; });
        var text = (names.length ? names.join(', ') + (versus ? ' · 짝을 기다려요' : '') : '') +
          (m.coming.length ? (names.length ? ' / ' : '') + m.coming.join(', ') + ' · 오는 중' : '');
        var w = el('section', 'mg-card', null, [el('p', 'say', '⏳ ' + text), cancelPart(m)]);
        w.setAttribute('data-waiting', m.match_id);
        box.appendChild(w);
      });
      if (data.queue.length) box.appendChild(el('p', 'box soft', '🕒 줄 ' + data.queue.length + '명: ' + data.queue.join(', ')));

      box.appendChild(el('h2', '', versus ? '최근 5팀 기록' : '최근 5명 기록'));
      if (!data.recent.length) box.appendChild(el('p', 'box soft', '아직 기록이 없어요.'));
      var rec = el('div', 'mg-grid'); rec.id = 'mg-recent';
      data.recent.forEach(function (m) {
        var card = el('section', 'mg-card');
        card.setAttribute('data-recent', m.match_id);
        if (editing === m.match_id) {
          m.people.forEach(function (p) { if (p.outcome !== 'excluded') card.appendChild(person(m, p, versus)); });
          card.appendChild(saveBtn(m, '이대로 고치기', 'change', '고쳤어요. ' + data.point_name + '도 맞게 바꿨어요'));
          card.appendChild(btn('그만두기', '', function () { delete picks[m.match_id]; delete points[m.match_id]; editing = null; draw(); }));
        } else {
          m.people.forEach(function (p) {
            var label = p.outcome === 'win' ? '🏆 승리' : p.outcome === 'excluded' ? '빠짐' : (versus ? '패배' : '실패');
            card.appendChild(el('div', 'mg-line', null, [el('span', '', p.name), el('span', p.outcome === 'win' ? 'win' : '', label + ' +' + p.coins)]));
          });
          var b = btn('고치기', '', function () {
            var now = picks[m.match_id] = {}, had = points[m.match_id] = {};
            m.people.forEach(function (p) { if (p.outcome === 'win') had[p.student_id] = String(p.coins); });
            m.people.forEach(function (p) { if (p.outcome !== 'excluded') now[p.student_id] = p.outcome; });
            editing = m.match_id; draw();
          });
          b.disabled = busy;
          card.appendChild(b);
        }
        rec.appendChild(card);
      });
      box.appendChild(rec);
      var pause = btn(s.paused ? '▶ 다시 열기' : '⏸ 잠시 멈춤', s.paused ? 'primary' : '', function () { send(s.paused ? 'reopen' : 'pause', {}); });
      pause.disabled = busy;
      box.appendChild(pause);
      if (typing) {   // 포인트를 넣는 중에 화면이 새로 그려져도 이어서 쓸 수 있게
        var again = box.querySelector('[data-points="' + typing + '"]');
        if (again && !again.disabled) { again.focus(); again.setSelectionRange(again.value.length, again.value.length); }
      }
    }

    var timer = setInterval(function () {
      if (!document.contains(box)) { stop(); return; }
      if (!document.hidden) load();
    }, 3000);
    function stop() { clearInterval(timer); }
    load();
  }

  function page() {
    var app = document.getElementById('app'), sid = document.body.getAttribute('data-station-id');
    api('/api/manage').then(function (d) {
      var boards = d.boards || [];
      var back = document.getElementById('mg-back');
      if (!sid || boards.length < 2) { back.href = '/admin'; back.textContent = '← 관리자'; }
      if (sid) return;
      app.appendChild(el('h1', '', '어느 게임을 볼까요?'));
      if (!boards.length) app.appendChild(el('p', 'box soft', d.ok ? '켜져 있는 게임이 없어요.' : d.error));
      boards.forEach(function (b) {
        var a = el('a', 'btn', b.emoji + ' ' + b.name);
        a.href = '/manage/' + encodeURIComponent(b.id);
        app.appendChild(a);
      });
    });
    if (sid) mount(app, sid);
  }

  window.XManage = { mount: mount, page: page };
})();
