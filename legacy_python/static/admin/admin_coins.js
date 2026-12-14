/* v4.3.1~v4.3.2 관리자 코인 차감 · 되돌리기 · [코인 조정 기록].
   기존 코인 조정(코인 내역 coin_ledger)을 확장한다. 서버가 다시 검사하므로 화면 검사는 편의용이다.
   글자는 모두 textContent 로만 넣는다. 사유 빠른 목록은 서버 설정(/api/admin/coins/deduct/config). */
(function () {
  'use strict';
  function X() { return window.XAdmin; }
  var KIND_HELP = {
    deduct: ['잔액만 차감', '쓸 수 있는 코인만 줄여요. 랭킹 점수는 그대로예요. 예: 규칙 위반, 직접 간식 지급'],
    recover: ['잘못 지급 회수', '잔액과 랭킹 점수를 함께 줄여요. 예: 실수로 많이 준 코인, 부정 플레이']
  };
  var cfg = null;
  function loadCfg() {
    return X().api('GET', '/api/admin/coins/deduct/config').then(function (d) { if (d.ok) cfg = d; return cfg || { reasons: ['기타'], undo_sec: 1800 }; });
  }
  function newKey() { return 'dd' + Date.now().toString(36) + Math.random().toString(36).slice(2, 10); }
  /* 숫자만 남긴다: "1,000원" → "1000", 앞의 0 제거. 소수점·문자·공백·음수 기호는 지워진다. */
  function digits(v) { var s = String(v || '').replace(/[^0-9]/g, '').replace(/^0+/, ''); return s.slice(0, 6); }
  function numField(cls) {
    var inp = X().h('input', { type: 'text', inputmode: 'numeric', pattern: '[0-9]*', autocomplete: 'off', cls: cls || '' });
    inp.addEventListener('beforeinput', function (e) {
      if (e.data && /[^0-9]/.test(e.data) && e.inputType && e.inputType.indexOf('insertFromPaste') < 0) e.preventDefault();
    });
    inp.addEventListener('input', function () { var c = digits(inp.value); if (c !== inp.value) inp.value = c; });
    inp.addEventListener('paste', function (e) {
      var t = (e.clipboardData || window.clipboardData);
      if (!t) return;
      e.preventDefault();
      inp.value = digits(t.getData('text'));
      inp.dispatchEvent(new Event('input'));
    });
    return inp;
  }
  var overlay = null;
  function close() { if (overlay && overlay.parentNode) overlay.parentNode.removeChild(overlay); overlay = null; }
  function show(content) {
    close();
    var h = X().h;
    overlay = h('div', { cls: 'modal dd-modal', id: 'dd-modal' }, h('div', { cls: 'modal-box dd-box' }, content));
    overlay.addEventListener('keydown', function (e) { if (e.key === 'Escape') close(); });
    document.body.appendChild(overlay);
    return overlay;
  }

  /* students: [{id,name,grade,coins_balance,coins_reserved,coins_earned}] — 1명 = 학생 상세, 여러 명 = 선택 학생 차감 */
  function open(students, done) {
    loadCfg().then(function (c) { draw(students, c, done); });
  }
  function avail(s) { return (s.coins_balance || 0) - (s.coins_reserved || 0); }

  function draw(students, c, done) {
    var h = X().h, add = X().add, api = X().api;
    var multi = students.length > 1;
    var key = newKey();
    var st = { kind: 'deduct', reason: '', notify: true, showReason: true, shortage: 'partial', per: {} };
    var head = multi ? h('h2', { cls: 'dd-head' }, '🪙 선택 학생 코인 차감 (' + students.length + '명)')
      : h('h2', { cls: 'dd-head' }, students[0].name + ' (' + students[0].grade + ') · 현재 🪙 ' + avail(students[0]));
    var amount = numField('dd-amount');
    amount.id = 'dd-amount';
    amount.setAttribute('aria-label', '차감할 코인');
    amount.placeholder = '0';
    var prev = h('p', { cls: 'dd-preview', id: 'dd-preview', 'aria-live': 'polite' });
    var warn = h('p', { cls: 'dd-warn', id: 'dd-warn', hidden: true });
    var quick = h('div', { cls: 'row dd-quick' }, [5, 10, 20, 50].map(function (n) {
      return h('button', { type: 'button', cls: 'small-btn', onclick: function () { amount.value = String(n); onAmount(true); amount.focus(); } }, String(n));
    }), h('button', { type: 'button', cls: 'small-btn', onclick: function () {
      if (multi) { students.forEach(function (s) { st.per[s.id] = String(Math.max(0, avail(s))); }); amount.value = ''; onAmount(false); drawTable(); }
      else { amount.value = String(Math.max(0, avail(students[0]))); onAmount(true); }
      amount.focus();
    } }, '전부'));
    var kindBox = h('div', { cls: 'dd-kinds' });
    function drawKinds() {
      kindBox.textContent = '';
      Object.keys(KIND_HELP).forEach(function (k) {
        add(kindBox, h('button', { type: 'button', cls: 'dd-kind' + (st.kind === k ? ' on' : ''), 'aria-pressed': st.kind === k ? 'true' : 'false', 'data-kind': k,
          onclick: function () { st.kind = k; drawKinds(); onAmount(false); } },
          h('b', {}, (st.kind === k ? '● ' : '○ ') + KIND_HELP[k][0] + (k === 'deduct' ? ' (기본)' : '')), h('span', { cls: 'small' }, KIND_HELP[k][1])));
      });
    }
    var reasonInp = h('input', { type: 'text', maxlength: 60, id: 'dd-reason', placeholder: '사유를 고르거나 직접 입력', cls: 'dd-reason-inp' });
    var reasonBox = h('div', { cls: 'row dd-reasons' });
    function drawReasons() {
      reasonBox.textContent = '';
      (c.reasons || []).forEach(function (r) {
        add(reasonBox, h('button', { type: 'button', cls: 'dd-reason' + (st.reasonPick === r ? ' on' : ''), onclick: function () {
          st.reasonPick = r;
          if (r === '기타') { reasonInp.value = ''; reasonInp.focus(); } else { reasonInp.value = r; }
          drawReasons(); onAmount(false);
        } }, r));
      });
    }
    reasonInp.oninput = function () { onAmount(false); };
    var notify = h('input', { type: 'checkbox', checked: true, id: 'dd-notify', onchange: function () { st.notify = notify.checked; showR.disabled = !notify.checked; } });
    var showR = h('input', { type: 'checkbox', checked: true, id: 'dd-show-reason', onchange: function () { st.showReason = showR.checked; } });
    var go = h('button', { type: 'button', cls: 'primary dd-go', id: 'dd-go' }, '차감하기');
    var table = h('div', { cls: 'dd-table' });
    var shortBox = h('div', { cls: 'dd-short', hidden: true });

    function amt() { return amount.value ? parseInt(amount.value, 10) : 0; }
    function rowAmt(s) { var v = st.per[s.id]; if (v === undefined) v = amount.value; return v ? parseInt(v, 10) : 0; }
    function reason() { return reasonInp.value.trim(); }
    function valid() {
      if (!reason()) return false;
      if (!multi) { var a = amt(); return a >= 1 && a <= avail(students[0]); }
      var any = false, bad = false;
      students.forEach(function (s) { var a = rowAmt(s); if (a >= 1) any = true; if (!a) bad = true; });
      return any && !bad;
    }
    function onAmount(fromQuick) {
      if (multi) {
        if (fromQuick) st.per = {};
        drawTable();
      } else {
        var s = students[0], a = amt(), b = avail(s);
        if (!a) { prev.textContent = '차감할 코인을 입력하세요'; warn.hidden = true; }
        else if (a > b) { prev.textContent = b + ' → ?'; warn.hidden = false; warn.textContent = '현재 ' + Math.max(0, b) + '코인까지 차감할 수 있어요'; }
        else {
          warn.hidden = true;
          prev.textContent = b + ' → ' + (b - a) + ' (' + a + '코인 차감)' + (st.kind === 'recover' ? ' · 랭킹 점수 ' + s.coins_earned + ' → ' + (s.coins_earned - a) : ' · 랭킹 점수 그대로');
        }
      }
      go.disabled = !(multi ? (amt() || Object.keys(st.per).length) : amt() >= 1 && amt() <= avail(students[0]));
    }
    function drawTable() {
      if (!multi) return;
      table.textContent = '';
      var tb = h('tbody'), anyShort = false;
      students.forEach(function (s) {
        var b = avail(s);
        var inp = numField('dd-row-amt');
        inp.setAttribute('data-sid', s.id);
        inp.setAttribute('aria-label', s.name + ' 차감 코인');
        inp.value = st.per[s.id] !== undefined ? st.per[s.id] : amount.value;
        var cell = h('td', { cls: 'dd-row-after' });
        function upd() {
          var a = inp.value ? parseInt(inp.value, 10) : 0;
          cell.textContent = '';
          if (!a) add(cell, h('span', { cls: 'muted' }, '-'));
          else if (a > b) { add(cell, h('span', { cls: 'dd-warn-inline' }, '⚠️ 잔액 부족 — 현재 ' + Math.max(0, b) + '코인까지')); }
          else add(cell, b + ' → ' + (b - a));
          return a > b;
        }
        inp.addEventListener('input', function () { st.per[s.id] = inp.value; upd(); refreshShort(); onAmountGo(); });
        if (upd()) anyShort = true;
        tb.appendChild(h('tr', { 'data-sid': s.id }, h('td', {}, s.name + ' (' + s.grade + ')'), h('td', { cls: 'num' }, String(b)), h('td', {}, inp), cell));
      });
      add(table, h('table', {}, h('thead', {}, h('tr', {}, ['학생', '현재', '차감할 코인', '차감 후'].map(function (x) { return h('th', {}, x); }))), tb));
      shortBox.hidden = !anyShort;
    }
    function refreshShort() {
      shortBox.hidden = !students.some(function (s) { return rowAmt(s) > avail(s); });
    }
    function onAmountGo() { go.disabled = !students.some(function (s) { return rowAmt(s) >= 1; }); }
    shortBox.appendChild(h('p', { cls: 'dd-warn' }, '잔액이 부족한 학생이 있어요. 어떻게 할까요?'));
    var sp = h('label', { cls: 'dd-radio' }, h('input', { type: 'radio', name: 'dd-short', value: 'partial', checked: true, onchange: function () { st.shortage = 'partial'; } }), ' 가능한 만큼만 차감');
    var ss = h('label', { cls: 'dd-radio' }, h('input', { type: 'radio', name: 'dd-short', value: 'skip', onchange: function () { st.shortage = 'skip'; } }), ' 그 학생은 건너뛰기');
    add(shortBox, h('div', { cls: 'row' }, sp, ss));

    amount.addEventListener('input', function () { onAmount(false); });
    amount.addEventListener('keydown', function (e) {
      if (e.key !== 'Enter') return;
      e.preventDefault();
      if (!reason()) { reasonInp.focus(); reasonBox.classList.add('need'); return; }
      if (!go.disabled) confirmStep();
    });
    reasonInp.addEventListener('keydown', function (e) { if (e.key === 'Enter') { e.preventDefault(); if (!go.disabled) confirmStep(); } });
    go.onclick = function () {
      if (!reason()) { reasonInp.focus(); reasonBox.classList.add('need'); return; }
      confirmStep();
    };

    function confirmStep() {
      if (!valid()) {
        if (!reason()) { reasonInp.focus(); return; }
        alert(multi ? '학생별 차감 코인을 1 이상으로 넣어 주세요.' : '차감할 코인을 확인해 주세요.');
        return;
      }
      var kindLabel = KIND_HELP[st.kind][0];
      var text;
      if (!multi) {
        var s = students[0], a = amt(), b = avail(s);
        text = s.name + ' 학생 코인 ' + a + '개를 차감할까요? (' + kindLabel + ' · 사유: ' + reason() + ') ' + b + ' → ' + (b - a);
      } else {
        var tot = students.reduce(function (n, s) { return n + Math.min(rowAmt(s), Math.max(0, avail(s))); }, 0);
        text = students.length + '명의 코인을 차감할까요? (' + kindLabel + ' · 사유: ' + reason() + ') 최대 합계 ' + tot + '코인' +
          (students.some(function (s) { return rowAmt(s) > avail(s); }) ? ' · 잔액 부족 학생: ' + (st.shortage === 'skip' ? '건너뛰기' : '가능한 만큼만') : '');
      }
      var yes = h('button', { type: 'button', cls: 'danger dd-yes', id: 'dd-yes' }, '네, 차감합니다');
      var no = h('button', { type: 'button', id: 'dd-no' }, '다시 고치기');
      var box = h('div', { cls: 'dd-confirm', id: 'dd-confirm' }, h('p', { cls: 'dd-confirm-text' }, text), h('div', { cls: 'row' }, yes, no));
      form.hidden = true;
      overlay.firstChild.appendChild(box);
      yes.focus();
      no.onclick = function () { box.remove(); form.hidden = false; amount.focus(); };
      yes.onclick = function () {
        yes.disabled = true; yes.textContent = '처리 중…';
        var items = students.map(function (s) { return { student_id: s.id, amount: multi ? rowAmt(s) : amt() }; });
        var body = { items: items, kind: st.kind, reason: reason(), request_id: key, notify: st.notify, show_reason: st.showReason };
        if (multi) body.shortage = st.shortage;
        api('POST', '/api/admin/coins/deduct', body).then(function (r) {
          box.remove();
          if (!r.ok) { form.hidden = false; warn.hidden = false; warn.textContent = r.error || '차감하지 못했어요.'; return; }
          resultView(r);
          if (done) done(r);
        }).catch(function () { yes.disabled = false; yes.textContent = '네, 차감합니다'; alert('서버에 연결할 수 없습니다.'); });
      };
    }
    function resultView(r) {
      var lines = h('ul', { cls: 'dd-result-list' });
      (r.done || []).forEach(function (x) {
        var li = h('li', {}, x.name + ' −' + x.amount + (x.partial ? ' (가능한 만큼만)' : '') + (x.after !== undefined ? ' · 남은 코인 ' + x.after : '') + (x.duplicate ? ' (이미 처리됨)' : ''), ' ');
        if (!x.duplicate && x.ledger_id) {
          li.appendChild(h('button', { type: 'button', cls: 'dd-undo', onclick: function (e) {
            var b = e.target; b.disabled = true;
            api('POST', '/api/admin/coins/deduct/' + x.ledger_id + '/undo', {}).then(function (u) { b.textContent = u.ok ? '되돌림 완료' : (u.error || '실패'); if (done) done(u); });
          } }, '되돌리기'));
        }
        lines.appendChild(li);
      });
      (r.skipped || []).forEach(function (x) { lines.appendChild(h('li', { cls: 'muted' }, x.name + ' 건너뜀 (' + x.why + ')')); });
      overlay.firstChild.appendChild(h('div', { cls: 'dd-done', id: 'dd-done' }, h('h3', {}, '✅ ' + r.message), lines,
        h('p', { cls: 'small muted' }, '30분 안에는 [되돌리기] 를 할 수 있어요(학생 코인 내역·[코인 조정 기록]에서도 가능).'),
        h('button', { type: 'button', cls: 'primary', onclick: close }, '닫기')));
    }

    var form = h('div', { cls: 'dd-form', id: 'dd-form' },
      head,
      h('label', { cls: 'dd-amount-label', 'for': 'dd-amount' }, multi ? '차감할 코인 (모든 학생 기본값)' : '차감할 코인'),
      amount, quick, prev, warn, table, shortBox,
      h('h3', {}, '차감 종류'), kindBox,
      h('h3', {}, '사유 (필수)'), reasonBox, reasonInp,
      h('div', { cls: 'row dd-opts' }, h('label', {}, notify, ' 학생에게 알림 보내기'), h('label', {}, showR, ' 학생에게 사유 보여주기')),
      h('div', { cls: 'row dd-actions' }, go, h('button', { type: 'button', onclick: close }, '취소')));
    show(form);
    drawKinds(); drawReasons(); drawTable(); onAmount(false);
    setTimeout(function () { amount.focus(); }, 0);
    amount.focus();
  }

  /* ================= [코인 조정 기록] 탭 ================= */
  function fmt(t) { var d = new Date(t * 1000); return d.toLocaleString('ko-KR', { month: 'numeric', day: 'numeric', hour: '2-digit', minute: '2-digit' }); }
  function tab(main) {
    var h = X().h, add = X().add, api = X().api;
    main.appendChild(h('h2', {}, '코인 조정 기록'));
    main.appendChild(h('div', { cls: 'note' }, '관리자 차감·되돌리기와 선생님 직접 지급·회수를 모았습니다. 차감 후 30분 안에는 [되돌리기] 를 할 수 있어요.'));
    var from = h('input', { type: 'date', 'aria-label': '시작 날짜' }), to = h('input', { type: 'date', 'aria-label': '끝 날짜' });
    var q = h('input', { type: 'search', placeholder: '학생 이름' });
    var kind = h('select', { 'aria-label': '종류' }, [['', '전체 종류'], ['deduct', '잔액만 차감'], ['recover', '잘못 지급 회수'], ['undo', '관리자 차감 취소'], ['teacher', '선생님 지급·회수']].map(function (k) { return h('option', { value: k[0] }, k[1]); }));
    var csv = h('a', { cls: 'btn', href: '#' }, 'CSV 내보내기');
    var box = h('div', { cls: 'panel tbl-wrap' });
    var reasonsBox = h('div', { cls: 'panel' });
    main.appendChild(h('div', { cls: 'panel row' }, '날짜 ', from, ' ~ ', to, q, kind, h('button', { onclick: load }, '찾기'), csv));
    main.appendChild(box);
    main.appendChild(reasonsBox);
    function qs() {
      var p = [];
      if (from.value) p.push('from=' + (new Date(from.value + 'T00:00').getTime() / 1000));
      if (to.value) p.push('to=' + (new Date(to.value + 'T00:00').getTime() / 1000 + 86400));
      if (q.value.trim()) p.push('q=' + encodeURIComponent(q.value.trim()));
      if (kind.value) p.push('kind=' + kind.value);
      return p.length ? '?' + p.join('&') : '';
    }
    function load() {
      csv.href = '/api/admin/coins/adjustments.csv' + qs();
      api('GET', '/api/admin/coins/adjustments' + qs()).then(function (d) {
        box.textContent = '';
        if (!d.ok) { add(box, h('p', {}, d.error || '불러오지 못했습니다.')); return; }
        add(box, h('p', { cls: 'kpi-line', id: 'dd-today' }, '오늘 관리자 차감 ' + d.today.count + '건 · 합계 ' + d.today.sum + '코인'));
        var tb = h('tbody');
        if (!d.rows.length) tb.appendChild(h('tr', {}, h('td', { colspan: 6, cls: 'muted' }, '기록이 없습니다.')));
        d.rows.forEach(function (r) {
          tb.appendChild(h('tr', { style: r.cancelled ? 'color:#777' : '' }, h('td', {}, fmt(r.at)), h('td', {}, r.name + ' (' + r.grade + ')'),
            h('td', {}, r.kind_label + (r.cancelled ? ' (되돌림)' : '')), h('td', { cls: 'num' }, (r.coins > 0 ? '+' : '') + r.coins),
            h('td', {}, r.reason || r.memo),
            h('td', {}, r.can_undo ? h('button', { onclick: function () {
              if (!confirm(r.name + ' 학생의 차감 ' + (-r.coins) + '코인을 되돌릴까요? (관리자 차감 취소 기록이 남아요)')) return;
              api('POST', '/api/admin/coins/deduct/' + r.id + '/undo', {}).then(function (u) { X().result(u); load(); });
            } }, '되돌리기') : '')));
        });
        add(box, h('table', {}, h('thead', {}, h('tr', {}, ['시각', '학생', '종류', '코인', '사유', ''].map(function (x) { return h('th', {}, x); }))), tb));
      });
    }
    /* 빠른 사유 목록(설정) */
    loadCfg().then(function (c) {
      var ta = h('textarea', { rows: 4, 'aria-label': '빠른 사유 목록' });
      ta.value = (c.reasons || []).join('\n');
      add(reasonsBox, h('h3', {}, '차감 빠른 사유 목록 (한 줄에 하나, 최대 12개)'), ta,
        h('button', { cls: 'primary', onclick: function () {
          api('POST', '/api/admin/coins/deduct/reasons', { reasons: ta.value.split('\n') }).then(function (r) { X().result(r); });
        } }, '저장'));
    });
    load();
  }

  window.XCoins = { open: open, tab: tab, digits: digits, close: close };
})();
