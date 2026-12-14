/* v3.5 학생 관리: 명단으로 한꺼번에 등록(미리보기·검증·인라인 수정) · 로그인 카드 인쇄 · 로그인 카드 다시 발급 ·
   로그인 QR 사용 / 현장 회원가입 허용 스위치.
   admin.js 의 화면에 있는 자리(#roster-slot, #roster-settings-slot, .roster-row)를 찾아 채운다(로드 순서와 무관).
   사용자 입력·서버 값은 모두 textContent 로만 출력한다. */
(function () {
  'use strict';
  var state = { rows: null, summary: null, result: null, open: false, selected: {} };

  function h(tag, attrs) {
    var e = document.createElement(tag);
    attrs = attrs || {};
    Object.keys(attrs).forEach(function (k) {
      var v = attrs[k];
      if (v === null || v === undefined || v === false) return;
      if (k === 'text') e.textContent = v;
      else if (k === 'cls') e.className = v;
      else if (k.slice(0, 2) === 'on') e.addEventListener(k.slice(2), v);
      else if (k === 'value') e.value = v;
      else if (k === 'checked') e.checked = !!v;
      else e.setAttribute(k, v === true ? '' : v);
    });
    for (var i = 2; i < arguments.length; i++) add(e, arguments[i]);
    return e;
  }
  function add(e) {
    for (var i = 1; i < arguments.length; i++) {
      var c = arguments[i];
      if (c === null || c === undefined || c === false) continue;
      if (Array.isArray(c)) { c.forEach(function (x) { add(e, x); }); continue; }
      e.appendChild(typeof c === 'string' || typeof c === 'number' ? document.createTextNode(String(c)) : c);
    }
  }
  function api(method, url, body, isForm) {
    var init = { method: method, credentials: 'same-origin', headers: { 'X-CG': '1' } };
    if (body !== undefined) {
      if (isForm) init.body = body;
      else { init.headers['Content-Type'] = 'application/json'; init.body = JSON.stringify(body); }
    }
    return fetch(url, init).then(function (r) {
      return r.json().catch(function () { return { ok: false, error: '응답 오류 (' + r.status + ')' }; });
    });
  }
  function toast(msg) {
    var t = document.getElementById('toast'); if (!t) return;
    t.textContent = msg; t.classList.add('show');
    clearTimeout(t._h); t._h = setTimeout(function () { t.classList.remove('show'); }, 3200);
  }
  function refreshStudentsTab() {   // admin.js 의 학생 표 다시 그리기(현재 탭 버튼을 다시 누름)
    var b = document.querySelector('#nav button.on'); if (b) b.click();
  }

  var css = document.createElement('style');
  css.textContent = '.rr-table td{padding:3px 5px}.rr-table input{width:100%;box-sizing:border-box;padding:4px}' +
    'tr.rr-err{background:#fdecec}tr.rr-skip{background:#f1f1f1;color:#777}tr.rr-ok{background:#f3fbf5}' +
    'input.rr-bad{border:2px solid #c62828;background:#fff}.rr-msg{font-size:12px}tr.rr-err .rr-msg{color:#c62828;font-weight:bold}' +
    '.rr-sum b{margin-right:10px}.rr-list{max-height:260px;overflow:auto;border:1px solid #e3e6ec;border-radius:8px;padding:6px;display:grid;grid-template-columns:repeat(auto-fill,minmax(150px,1fr));gap:4px}' +
    '.rr-list label{display:flex;gap:6px;align-items:center}.rr-list input{width:18px;height:18px}';
  document.head.appendChild(css);

  /* ---------------- 스위치 (로그인 QR 사용 / 현장 회원가입 허용) ---------------- */
  function switches(st) {
    function sw(key, label, help) {
      var cb = h('input', { type: 'checkbox', checked: !!st[key], id: 'roster-sw-' + key });
      cb.onchange = function () {
        var b = {}; b[key] = cb.checked;
        api('POST', '/api/admin/settings', b).then(function (d) {
          if (d.ok) toast(label + (cb.checked ? ' 켬' : ' 끔')); else { alert(d.error || '실패했습니다.'); cb.checked = !cb.checked; }
        });
      };
      return h('p', {}, h('label', {}, cb, ' ', h('b', {}, label)), h('span', { cls: 'small muted' }, ' — ' + help));
    }
    return h('div', {},
      sw('login_qr_enabled', '로그인 QR 사용', '끄면 로그인 카드의 QR 을 찍어도 로그인되지 않고 이름·비밀번호로 로그인하라고 안내합니다.'),
      sw('allow_signup', '현장 회원가입 허용', '끄면 회원가입 카드(JOIN)·회원가입 화면에 "선생님께 로그인 카드를 받으세요"가 나옵니다.'));
  }

  /* ---------------- 명단 미리보기 표 ---------------- */
  function previewTable(box) {
    box.textContent = '';
    if (!state.rows) return;
    var s = state.summary || { ok: 0, skip: 0, error: 0 };
    add(box, h('p', { cls: 'rr-sum', id: 'roster-summary' }, h('b', {}, '등록 가능 ' + s.ok + '명'), h('b', {}, '건너뜀 ' + s.skip + '명'),
      h('b', { style: s.error ? 'color:#c62828' : '' }, '오류 ' + s.error + '명'),
      h('span', { cls: 'small muted' }, '빨간 줄은 칸을 고친 뒤 [다시 검사]를 누르세요. 오류 줄은 등록하지 않습니다.')));
    var tb = h('tbody');
    state.rows.forEach(function (r, i) {
      function inp(field, ph) {
        var x = h('input', { type: 'text', value: r[field] || '', placeholder: ph, cls: 'rr-' + field + (r.errors && r.errors[field] ? ' rr-bad' : ''), 'aria-label': (i + 1) + '번 ' + ph });
        x.oninput = function () { state.rows[i][field] = x.value; };
        x.onchange = function () { revalidate(box); };
        return x;
      }
      tb.appendChild(h('tr', { cls: 'rr-row rr-' + (r.status === 'error' ? 'err' : r.status), 'data-status': r.status },
        h('td', { cls: 'num' }, String(i + 1)), h('td', {}, inp('name', '이름')), h('td', {}, inp('grade', '학년')),
        h('td', {}, inp('pin', '빈 칸 = 자동')),
        h('td', { cls: 'rr-msg' }, (r.status === 'skip' ? '건너뜀 · ' : r.status === 'error' ? '오류 · ' : '') + (r.message || ''))));
    });
    add(box, h('div', { cls: 'tbl-wrap' }, h('table', { cls: 'rr-table' },
      h('thead', {}, h('tr', {}, ['#', '이름', '학년', '비밀번호(선택)', '검사 결과'].map(function (x) { return h('th', {}, x); }))), tb)));
    add(box, h('div', { cls: 'row', style: 'margin-top:8px' },
      h('button', { id: 'roster-revalidate', onclick: function () { revalidate(box); } }, '다시 검사'),
      h('button', { cls: 'primary', id: 'roster-register', disabled: !s.ok, onclick: function () { register(box); } }, '등록 (' + s.ok + '명)'),
      h('button', { onclick: function () { state.rows = null; state.summary = null; previewTable(box); } }, '취소')));
  }
  function plainRows() { return state.rows.map(function (r) { return { name: r.name, grade: r.grade, pin: r.pin }; }); }
  function revalidate(box) {
    return api('POST', '/api/admin/roster/validate', { rows: plainRows() }).then(function (d) {
      if (!d.ok) { alert(d.error || '검사하지 못했습니다.'); return; }
      state.rows = d.rows; state.summary = d.summary; previewTable(box);
    });
  }
  function register(box) {
    var s = state.summary;
    var msg = s.ok + '명을 등록합니다.' + (s.skip ? '\n이미 등록된 ' + s.skip + '명은 건너뜁니다(기존 학생은 바꾸지 않음).' : '') +
      (s.error ? '\n오류 ' + s.error + '명은 등록하지 않습니다.' : '') + '\n계속할까요?';
    if (!confirm(msg)) return;
    var btn = document.getElementById('roster-register'); if (btn) { btn.disabled = true; btn.textContent = '등록 중… (비밀번호 암호화에 몇 초 걸려요)'; }
    api('POST', '/api/admin/roster/register', { rows: plainRows() }).then(function (d) {
      if (!d.ok) { alert(d.error || '등록하지 못했습니다.'); if (btn) btn.disabled = false; return; }
      state.result = d; state.rows = null; state.summary = null;
      toast(d.message);
      refreshStudentsTab();
    });
  }
  function resultBox() {
    var d = state.result; if (!d) return null;
    var ids = d.rows.filter(function (r) { return r.status === 'registered' && r.id; }).map(function (r) { return r.id; });
    return h('div', { cls: 'note', id: 'roster-result' }, h('b', { id: 'roster-result-msg' }, d.message), h('br'),
      d.can_download ? h('span', {}, '결과 파일(이름·학년·비밀번호·결과): ',
        h('a', { cls: 'btn', href: '/api/admin/roster/result/' + encodeURIComponent(d.result_id) + '.xlsx' }, '엑셀 내려받기'), ' ',
        h('a', { cls: 'btn', href: '/api/admin/roster/result/' + encodeURIComponent(d.result_id) + '.csv' }, 'CSV 내려받기'), ' ')
        : h('span', { cls: 'small' }, '결과 파일·로그인 카드(비밀번호 포함)는 서버 컴퓨터에서만 내려받을 수 있습니다. '),
      ids.length ? h('a', { cls: 'btn primary', target: '_blank', href: '/admin/print/login_cards?ids=' + ids.join(',') }, '새로 등록한 ' + ids.length + '명 로그인 카드 인쇄') : null,
      ' ', h('button', { onclick: function () { state.result = null; mountAll(true); } }, '닫기'));
  }

  /* ---------------- 로그인 카드 인쇄(학생 선택) ---------------- */
  function cardPanel(box, st) {
    var list = h('div', { cls: 'rr-list', id: 'roster-card-list' });
    var q = h('input', { type: 'search', placeholder: '이름 검색' });
    var allCb = h('input', { type: 'checkbox', id: 'roster-card-all' });
    var count = h('span', { cls: 'small muted' });
    var students = [];
    function sel() { return students.filter(function (s) { return state.selected[s.id]; }).map(function (s) { return s.id; }); }
    function upd() { count.textContent = '선택 ' + sel().length + '명 / 전체 ' + students.length + '명'; }
    function draw() {
      list.textContent = '';
      students.filter(function (s) { return !q.value || s.name.indexOf(q.value) >= 0; }).forEach(function (s) {
        var cb = h('input', { type: 'checkbox', checked: !!state.selected[s.id], 'data-sid': s.id });
        cb.onchange = function () { state.selected[s.id] = cb.checked; upd(); };
        list.appendChild(h('label', {}, cb, s.name + ' (' + s.grade + ')'));
      });
      upd();
    }
    q.oninput = draw;
    allCb.onchange = function () { students.forEach(function (s) { state.selected[s.id] = allCb.checked; }); draw(); };
    var printBtn = h('button', { cls: 'primary', id: 'roster-print-selected', onclick: function () {
      var ids = sel(); if (!ids.length) { alert('카드를 인쇄할 학생을 고르세요.'); return; }
      window.open('/admin/print/login_cards?ids=' + ids.join(','), '_blank');
    } }, '선택한 학생 로그인 카드 인쇄');
    add(box, h('h4', {}, '🪪 로그인 카드 인쇄 (A4 한 장에 8명)'),
      st.can_print_cards ? null : h('div', { cls: 'note red' }, '비밀번호·로그인 QR 이 들어간 카드는 보안을 위해 서버 컴퓨터(localhost)에서만 인쇄할 수 있습니다.'),
      h('p', { cls: 'small muted' }, '카드: 이름·학년·비밀번호·바로 로그인 QR' + (st.has_wifi ? '·Wi-Fi QR' : ' (Wi-Fi 를 설정하면 Wi-Fi QR 도 들어갑니다)') +
        '. 카드는 비밀번호와 같으니 학생에게 직접 나눠 주세요. 잃어버리면 학생 표의 [로그인 카드 다시 발급]을 누르세요.'),
      h('div', { cls: 'row' }, h('label', {}, allCb, ' 모두'), q, printBtn, count), list);
    api('GET', '/api/admin/students').then(function (d) {
      if (!d.ok) return;
      students = d.students.filter(function (s) { return !s.disabled; });
      draw();
    });
  }

  /* ---------------- 학생 탭 패널 ---------------- */
  function mountStudents(slot) {
    slot.textContent = '';
    slot.setAttribute('data-mounted', '1');
    var panel = h('div', { cls: 'panel' });
    slot.appendChild(panel);
    api('GET', '/api/admin/roster/status').then(function (st) {
      if (!st.ok) return;
      var importBox = h('div', { id: 'roster-import', hidden: !state.open });
      var prev = h('div', { id: 'roster-preview' });
      var file = h('input', { type: 'file', id: 'roster-file', accept: '.xlsx,.csv,application/vnd.openxmlformats-officedocument.spreadsheetml.sheet,text/csv' });
      file.onchange = function () {
        var f = file.files[0]; if (!f) return;
        var fd = new FormData(); fd.append('file', f);
        api('POST', '/api/admin/roster/preview', fd, true).then(function (d) {
          file.value = '';
          if (!d.ok) { alert(d.error || '파일을 읽지 못했습니다.'); return; }
          state.rows = d.rows; state.summary = d.summary; state.result = null; previewTable(prev);
          var rb = document.getElementById('roster-result'); if (rb) rb.remove();
        });
      };
      add(importBox,
        h('p', {}, '1) 양식 내려받기: ', h('a', { cls: 'btn', href: '/api/admin/roster/template.xlsx' }, '엑셀 양식(.xlsx)'), ' ',
          h('a', { cls: 'btn', href: '/api/admin/roster/template.csv' }, 'CSV 양식'),
          h('span', { cls: 'small muted' }, ' — 열: 이름, 학년(초1~고3), 비밀번호(선택, 숫자 4~8자리 · 빈 칸이면 쉬운 번호를 피해 4자리 자동)')),
        h('p', {}, '2) 채운 파일 올리기 (아직 등록되지 않고 미리보기만 나옵니다): ', file),
        prev);
      var toggle = h('button', { id: 'roster-open', onclick: function () { state.open = !state.open; importBox.hidden = !state.open; } }, '📋 명단으로 한꺼번에 등록');
      add(panel, h('h3', {}, '명단 등록 · 로그인 카드'), switches(st), h('div', { cls: 'row' }, toggle), importBox, resultBox());
      if (state.rows) previewTable(prev);
      var cards = h('div', { style: 'margin-top:12px' });
      add(panel, cards);
      cardPanel(cards, st);
    });
  }

  /* ---------------- 학생 표의 [로그인 카드 다시 발급] ---------------- */
  function decorateRow(span) {
    span.setAttribute('data-mounted', '1');
    var sid = span.getAttribute('data-sid'), name = span.getAttribute('data-name') || '';
    span.appendChild(h('button', { cls: 'roster-reissue', onclick: function () {
      if (!confirm('[' + name + '] 학생의 로그인 카드를 다시 발급할까요?\n예전 카드의 로그인 QR 은 더 이상 쓸 수 없고, 이 학생은 모든 기기에서 로그아웃됩니다.')) return;
      api('POST', '/api/admin/students/' + encodeURIComponent(sid) + '/login_card/reissue', {}).then(function (d) {
        if (!d.ok) { alert(d.error || '실패했습니다.'); return; }
        toast(d.message);
        if (confirm('새 로그인 카드를 지금 인쇄할까요?')) window.open('/admin/print/login_cards?ids=' + encodeURIComponent(sid), '_blank');
      });
    } }, '로그인 카드 다시 발급'));
  }

  /* ---------------- 설정 탭 ---------------- */
  function mountSettings(slot) {
    slot.textContent = '';
    slot.setAttribute('data-mounted', '1');
    api('GET', '/api/admin/roster/status').then(function (st) {
      if (!st.ok) return;
      add(slot, h('div', { cls: 'panel' }, h('h3', {}, '🔑 학생 로그인 · 가입 방식'), switches(st),
        h('p', {}, h('a', { cls: 'btn', href: '/admin/print/wifi', target: '_blank' }, '입장 안내 포스터(A4) 인쇄'),
          h('span', { cls: 'small muted' }, ' ① Wi-Fi QR ② 게임 시작 QR(현장 가입 끄면 로그인 카드 안내) ③ "인터넷 없음" 알림이 나와도 연결 유지'))));
    });
  }

  function mountAll(force) {
    var s = document.getElementById('roster-slot');
    if (s && (force || !s.getAttribute('data-mounted'))) mountStudents(s);
    var t = document.getElementById('roster-settings-slot');
    if (t && (force || !t.getAttribute('data-mounted'))) mountSettings(t);
    Array.prototype.forEach.call(document.querySelectorAll('.roster-row:not([data-mounted])'), decorateRow);
  }
  var main = document.getElementById('main');
  if (main && window.MutationObserver) new MutationObserver(function () { mountAll(false); }).observe(main, { childList: true, subtree: true });
  mountAll(false);
  window.XAdminRoster = { mount: mountAll };
})();
