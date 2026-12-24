/* v4.10.8 선생님이 확인하는 미션(코스튬 등) — 학생을 누르면 정해진 코인을 바로 준다. 쉬운 모드·전문가 모드 공용.
 * XMissionPanel.build({api(method,url,body)→Promise, fail(응답)}) → 붙일 요소. 취소는 기존 선생님 지급 취소를 쓴다.
 * 미션 이름·코인은 서버 데이터. 출력은 textContent 만. */
(function () {
  'use strict';
  function el(tag, cls, text) { var e = document.createElement(tag); if (cls) e.className = cls; if (text !== undefined) e.textContent = text; return e; }
  function btn(cls, text, fn) { var b = el('button', 'eb ' + cls, text); b.type = 'button'; b.addEventListener('click', fn); return b; }
  function build(o) {
    var root = el('div', 'mp'), data = null, q = '', only = false;
    function load() {
      return o.api('GET', '/api/admin/teacher_missions').then(function (d) {
        if (!d.ok) { o.fail(d); return; }
        data = d; draw();
      }).catch(function () { o.fail({}); });
    }
    function draw() {
      root.textContent = '';
      data.missions.forEach(function (m) { root.appendChild(card(m)); });
    }
    function card(m) {
      var box = el('section', 'panel mp-card'); box.setAttribute('data-mission', m.id);
      box.appendChild(el('h3', '', m.emoji + ' ' + m.name + ' · ' + m.coins + ' ' + data.word));
      if (m.description) box.appendChild(el('p', '', m.description));
      if (!m.active) box.appendChild(el('p', 'mp-off', '지금은 꺼져 있어요. 학생 지도에 보이지 않고 줄 수도 없어요.'));
      var info = el('p', 'mp-info'), list = el('div', 'mp-list'), msg = el('p', 'mp-msg');
      msg.setAttribute('role', 'status');
      var search = el('input', 'big-in mp-q'); search.type = 'search'; search.placeholder = '학생 이름 찾기'; search.value = q;
      search.setAttribute('aria-label', '학생 이름 찾기');
      search.addEventListener('input', function () { q = search.value; rows(); });
      var filter = btn('mp-filter', '안 받은 학생만 보기', function () { only = !only; rows(); });
      function rows() {
        var v = q.trim(), n = Object.keys(m.given).length;
        info.textContent = '받은 학생 ' + n + '명 / 전체 ' + data.students.length + '명 · 한 학생에게 한 번만 줄 수 있어요.';
        filter.setAttribute('aria-pressed', only ? 'true' : 'false');
        list.textContent = '';
        var hit = data.students.filter(function (s) { return (!v || s.name.indexOf(v) >= 0 || (window.XHangul && XHangul.matches(s.name, v))) && !(only && m.given[s.id]); });
        hit.forEach(function (s) { list.appendChild(row(s)); });
        if (!hit.length) list.appendChild(el('p', '', data.students.length ? '해당하는 학생이 없어요.' : '아직 가입한 학생이 없어요.'));
      }
      function send(b, url, body) {
        b.disabled = true;
        o.api('POST', url, body).then(function (d) {
          if (!d.ok) { b.disabled = false; o.fail(d); return; }
          return o.api('GET', '/api/admin/teacher_missions').then(function (x) {
            if (!x.ok) { o.fail(x); return; }
            data = x; m = x.missions.filter(function (y) { return y.id === m.id; })[0];
            msg.textContent = '✅ ' + d.message; rows();
          });
        }).catch(function () { b.disabled = false; o.fail({}); });
      }
      function row(s) {
        var g = m.given[s.id], r = el('div', 'mp-row' + (g ? ' done' : '')); r.setAttribute('data-sid', s.id);
        var who = el('div', 'mp-who'); who.appendChild(el('b', '', s.name)); who.appendChild(el('span', '', s.grade));
        r.appendChild(who);
        if (g) {
          r.appendChild(el('span', 'mp-ok', '✅ +' + g.coins));
          r.appendChild(btn('mp-undo', '취소', function (e) {
            if (confirm(s.name + ' 학생에게 준 +' + g.coins + ' 지급을 취소할까요?')) send(e.target, '/api/admin/awards/' + g.ledger_id + '/cancel', {});
          }));
        } else {
          var b = btn('main primary mp-give', '+' + m.coins + ' 주기', function () { send(b, '/api/admin/teacher_missions/' + encodeURIComponent(m.id) + '/give', { student_id: s.id }); });
          b.disabled = !m.active; r.appendChild(b);
        }
        return r;
      }
      [info, search, filter, msg, list, edit(m)].forEach(function (x) { box.appendChild(x); });
      rows();
      return box;
    }
    function edit(m) {
      var d = el('details', 'mp-edit'); d.appendChild(el('summary', '', '⚙️ 미션 이름·' + data.word + ' 바꾸기'));
      function field(label, key, type) {
        var l = el('label', '', label), i = el('input', 'big-in'); i.type = type; i.value = m[key];
        if (type === 'number') { i.min = 1; i.max = data.max_coins; } else i.maxLength = data.limits[key];
        l.appendChild(i); d.appendChild(l); return i;
      }
      var name = field('미션 이름', 'name', 'text'), emoji = field('그림(이모지)', 'emoji', 'text'),
        desc = field('학생에게 보이는 안내', 'description', 'text'), coins = field('줄 ' + data.word, 'coins', 'number');
      var on = el('input'), l = el('label', 'mp-check'); on.type = 'checkbox'; on.checked = m.active;
      l.appendChild(on); l.appendChild(document.createTextNode(' 학생 미션 지도에 보이기')); d.appendChild(l);
      d.appendChild(btn('main primary', '저장', function (e) {
        e.target.disabled = true;
        o.api('POST', '/api/admin/teacher_missions/' + encodeURIComponent(m.id), { name: name.value, emoji: emoji.value, description: desc.value, coins: coins.value, active: on.checked })
          .then(function (r) { e.target.disabled = false; if (r.ok) load(); else o.fail(r); }).catch(function () { e.target.disabled = false; o.fail({}); });
      }));
      return d;
    }
    load();
    return root;
  }
  window.XMissionPanel = { build: build };
})();
