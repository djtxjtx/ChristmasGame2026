/* v3.6 [교환 승인] 탭: 일괄 승인·거절, 수령 처리, 미수령 목록. admin.js 보다 먼저 불러오고 orders() 가 render() 를 부른다.
   - 신청 = 예약만. 승인할 때만 코인·재고 차감. 거절·수령은 추가 차감 없음. 자동 승인 없음.
   - [선택 승인]은 바로 처리하지 않고 확인 창(승인 건수·차감 코인 합계·상품별 차감 수량·남는 재고, 먼저 신청한 순서로 계산)을 먼저 띄운다.
   사용자 입력 텍스트는 textContent 로만 출력한다. */
(function () {
  'use strict';
  function A() { return window.XAdmin; }
  var state = { sub: 'approve', status: 'pending', product: '', band: '', q: '', selected: {}, last: null };
  try { var s0 = sessionStorage.getItem('xmas_ord_sub'); if (s0) state.sub = s0; } catch (e) { }
  var LABELS = { pending: '승인 대기', approved: '승인됨(미수령)', delivered: '수령 완료', rejected: '거절', cancelled: '학생 취소' };

  function render(ctx) {
    var h = A().h, main = ctx.main;
    var pickupCtl = null;
    main.appendChild(h('h2', {}, '상품 교환 승인 · 수령'));
    var subBar = h('div', { cls: 'ord-sub' });
    var body = h('div');
    main.appendChild(subBar); main.appendChild(body);
    var subs = [['approve', '교환 승인'], ['pickup', '수령 처리'], ['unpicked', '미수령 목록']];
    var subBtns = {};
    subs.forEach(function (s) {
      subBtns[s[0]] = h('button', { type: 'button', 'data-sub': s[0], onclick: function () { show(s[0]); } }, s[1]);
      subBar.appendChild(subBtns[s[0]]);
    });
    var unpickedBadge = h('span', { cls: 'badge', hidden: true });
    subBtns.unpicked.appendChild(unpickedBadge);
    function setUnpicked(n) { unpickedBadge.textContent = String(n); unpickedBadge.hidden = !n; }
    function show(key) {
      if (pickupCtl) { pickupCtl.destroy(); pickupCtl = null; }
      state.sub = key;
      try { sessionStorage.setItem('xmas_ord_sub', key); } catch (e) { }
      Object.keys(subBtns).forEach(function (k) { subBtns[k].classList.toggle('on', k === key); });
      body.textContent = '';
      if (key === 'approve') approveView(body, ctx, setUnpicked);
      else if (key === 'pickup') {
        pickupCtl = window.XPickup.mount(body, { onChange: function (d) { if (d.unpicked !== undefined) setUnpicked(d.unpicked); } });
        body.appendChild(h('p', { cls: 'small muted' }, '선생님 휴대폰·다른 컴퓨터에서는 ', h('a', { href: '/admin/pickup', target: '_blank' }, '/admin/pickup'), ' 단독 화면을 쓸 수 있습니다. 웹캠 QR 읽기는 서버 컴퓨터의 http://localhost 주소(또는 HTTPS)에서만 동작합니다.'));
      } else unpickedView(body, setUnpicked);
    }
    show(subs.some(function (s) { return s[0] === state.sub; }) ? state.sub : 'approve');
    ctx.every(5, function () { if (state.sub === 'approve' && state.reload) state.reload(); });
  }

  /* ---------------- 교환 승인(일괄) ---------------- */
  function approveView(box, ctx, setUnpicked) {
    var h = A().h, add = A().add, api = A().api;
    box.appendChild(h('div', { cls: 'note' }, '학생이 신청하면 코인과 재고는 "예약"만 됩니다. 승인할 때만 실제 코인·재고가 차감되고, 거절하면 차감되지 않습니다. 수령 처리 때도 추가 차감은 없습니다. 랭킹(누적 획득 코인)은 교환으로 줄지 않습니다. 자동 승인은 없습니다.'));
    var closedNote = h('div', { cls: 'note red', hidden: true }, '교환 신청이 마감되었습니다. 새 신청은 받지 않지만 승인·거절·수령 처리는 계속할 수 있습니다.');
    box.appendChild(closedNote);
    var fStatus = h('select', { 'aria-label': '상태' }, [['pending', '승인 대기'], ['approved', '승인됨(미수령)'], ['delivered', '수령 완료'], ['rejected', '거절'], ['cancelled', '학생 취소'], ['', '전체']].map(function (o) { return h('option', { value: o[0] }, o[1]); }));
    var fProd = h('select', { id: 'ord-f-product', 'aria-label': '상품' }, h('option', { value: '' }, '모든 상품'));
    var fBand = h('select', { id: 'ord-f-band', 'aria-label': '학년대' }, h('option', { value: '' }, '모든 학년대'));
    var fName = h('input', { type: 'text', id: 'ord-f-name', placeholder: '학생 이름 검색', maxlength: 20 });
    fStatus.value = state.status; fName.value = state.q;
    var qTimer = null;
    fStatus.onchange = function () { state.status = fStatus.value; state.selected = {}; load(); };
    fProd.onchange = function () { state.product = fProd.value; load(); };
    fBand.onchange = function () { state.band = fBand.value; load(); };
    fName.oninput = function () { clearTimeout(qTimer); qTimer = setTimeout(function () { state.q = fName.value.trim(); load(); }, 250); };
    box.appendChild(h('div', { cls: 'panel row ord-filters' }, '보기: ', fStatus, fProd, fBand, fName));
    var selN = h('span', { cls: 'sel-n', id: 'ord-sel-n' }, '선택 0건');
    var btnAll = h('button', { type: 'button', id: 'ord-select-all', onclick: function () { selectAllPending(); } }, '대기 중 전체 선택');
    var btnNone = h('button', { type: 'button', onclick: function () { state.selected = {}; draw(); } }, '선택 해제');
    var btnApprove = h('button', { type: 'button', cls: 'primary', id: 'ord-approve-sel', onclick: function () { confirmApprove(); } }, '선택 승인');
    var btnReject = h('button', { type: 'button', cls: 'danger', id: 'ord-reject-sel', onclick: function () { confirmReject(); } }, '선택 거절');
    box.appendChild(h('div', { cls: 'panel row ord-tool' }, btnAll, btnNone, selN, h('span', { style: 'flex:1' }), btnApprove, btnReject));
    var resultBox = h('div', { id: 'ord-result' });
    box.appendChild(resultBox);
    var tableBox = h('div');
    box.appendChild(tableBox);
    if (state.last) showResult(state.last);

    var rows = [];
    function selectedIds() { return Object.keys(state.selected).filter(function (k) { return state.selected[k]; }).map(Number); }
    function selectAllPending() { rows.forEach(function (o) { if (o.status === 'pending') state.selected[o.id] = true; }); draw(); }
    function fill(sel, items, keep) {
      var first = sel.firstChild; sel.textContent = ''; sel.appendChild(first);
      items.forEach(function (x) { sel.appendChild(h('option', { value: String(x[0]) }, x[1])); });
      sel.value = keep;
      if (sel.value !== keep) sel.value = '';
    }
    function load() {
      var qs = '?status=' + encodeURIComponent(state.status) + '&product_id=' + encodeURIComponent(state.product) +
        '&band=' + encodeURIComponent(state.band) + '&q=' + encodeURIComponent(state.q);
      return api('GET', '/api/admin/order_batch/list' + qs).then(function (d) {
        if (!d.ok) return;
        if (!document.body.contains(tableBox)) return;
        fill(fProd, d.products.map(function (p) { return [p.id, p.name + ' (재고 ' + p.stock + ')']; }), state.product);
        fill(fBand, d.bands.map(function (b) { return [b.key, b.name + ' (' + b.grades.join('·') + ')']; }).concat([['_none', '학년대 없음']]), state.band);
        closedNote.hidden = !!d.shop_open;
        setUnpicked(d.unpicked);
        rows = d.orders;
        state.presets = d.presets; state.reasonMax = d.reason_max;
        var visible = {}; rows.forEach(function (o) { if (o.status === 'pending') visible[o.id] = 1; });
        Object.keys(state.selected).forEach(function (k) { if (!visible[k]) delete state.selected[k]; });   // 처리된 건 선택 해제
        draw();
      });
    }
    state.reload = function () { if (document.getElementById('modal').hidden) load(); };
    function draw() {
      var fmtT = ctx.fmtT;
      tableBox.textContent = '';
      var n = selectedIds().length;
      selN.textContent = '선택 ' + n + '건';
      btnApprove.disabled = btnReject.disabled = !n;
      btnAll.disabled = !rows.some(function (o) { return o.status === 'pending'; });
      var tb = h('tbody');
      if (!rows.length) tb.appendChild(h('tr', {}, h('td', { colspan: 8, cls: 'muted' }, '해당하는 신청이 없습니다.')));
      rows.forEach(function (o) {
        var chk = null;
        if (o.status === 'pending') {
          chk = h('input', { type: 'checkbox', 'data-id': o.id, 'aria-label': '선택 ' + o.student, checked: !!state.selected[o.id] });
          chk.onchange = function () { state.selected[o.id] = chk.checked; draw(); };
        }
        var act = h('td');
        if (o.status === 'pending') {
          add(act, [h('button', { cls: 'primary', onclick: function (e) { e.target.disabled = true; api('POST', '/api/admin/orders/' + o.id + '/approve', {}).then(function (r) { A().result(r); load(); ctx.pendingBadge(); }); } }, '승인'), ' ',
            h('button', { onclick: function () { state.selected = {}; state.selected[o.id] = true; confirmReject(); } }, '거절')]);
        } else if (o.status === 'approved') {
          add(act, h('button', { onclick: function () { api('POST', '/api/admin/orders/' + o.id + '/deliver', {}).then(function (r) { A().result(r); load(); }); } }, '수령 완료'));
        }
        var stCell = h('td', {}, h('span', { cls: 'tag ' + (o.status === 'pending' ? 'warn' : o.status === 'approved' || o.status === 'delivered' ? 'on' : 'off') }, LABELS[o.status] || o.status));
        if (o.status === 'pending') {
          add(stCell, h('div', { cls: 'small muted' }, '보유 ' + (o.coins_earned - o.coins_spent) + ' · 재고 ' + o.stock));
          if (o.fail_label) add(stCell, h('div', { cls: 'ord-fail' }, '지난 승인 실패: ' + o.fail_label));
        }
        if (o.status === 'approved' && o.pickup_code) add(stCell, h('div', { cls: 'small' }, '수령 번호 ', h('span', { cls: 'ord-code' }, o.pickup_code)));
        if (o.status === 'rejected' && o.reject_reason) add(stCell, h('div', { cls: 'small muted' }, '사유: ' + o.reject_reason));
        tb.appendChild(h('tr', { cls: state.selected[o.id] ? 'sel' : '', 'data-id': o.id },
          h('td', { cls: 'chk' }, chk), h('td', {}, '#' + o.id), h('td', {}, fmtT(o.created_at)), h('td', {}, o.student + ' (' + o.grade + ')'),
          h('td', {}, o.product + ' × ' + o.qty), h('td', { cls: 'num' }, String(o.qty * o.price_each)), stCell, act));
      });
      add(tableBox, h('div', { cls: 'panel tbl-wrap' }, h('table', { cls: 'ord-tbl' }, h('thead', {}, h('tr', {}, ['', '번호', '신청 시각', '학생', '상품', '코인', '상태', '처리'].map(function (x, i) { return h('th', { cls: i === 0 ? 'chk' : null }, x); }))), tb)));
    }
    function showResult(r) {
      state.last = r;
      resultBox.textContent = '';
      var p = h('div', { cls: 'panel ' }, h('div', { cls: 'ord-result', id: 'ord-result-text' }, r.message));
      if (r.fails && r.fails.length) {
        var ul = h('ul', { cls: 'small' });
        r.fails.forEach(function (f) { ul.appendChild(h('li', {}, '#' + f.id + ' — ' + f.label + (f.message ? ' (' + f.message + ')' : '') + (f.kind === 'done' ? '' : ' · 승인 대기로 남겨 두었습니다'))); });
        add(p, ul);
      }
      add(p, h('button', { type: 'button', onclick: function () { state.last = null; resultBox.textContent = ''; } }, '닫기'));
      resultBox.appendChild(p);
    }
    function confirmApprove() {
      var ids = selectedIds(); if (!ids.length) return;
      btnApprove.disabled = true;
      api('POST', '/api/admin/order_batch/preview', { ids: ids }).then(function (pv) {
        btnApprove.disabled = false;
        if (!pv.ok) { A().result(pv); return; }
        var ptb = h('tbody');
        pv.products.forEach(function (p) {
          ptb.appendChild(h('tr', {}, h('td', {}, p.name), h('td', { cls: 'num' }, String(p.deduct)), h('td', { cls: 'num' }, String(p.stock_before)), h('td', { cls: 'num' }, String(p.stock_after))));
        });
        var go = h('button', { type: 'button', cls: 'primary', id: 'ord-confirm-approve', disabled: !pv.count }, pv.count + '건 승인하기');
        var fl = null;
        if (pv.fails.length) {
          fl = h('div', { cls: 'note red' }, h('b', {}, '승인되지 않을 신청 ' + pv.fails.length + '건 (먼저 신청한 순서로 재고·코인을 계산)'),
            h('ul', { cls: 'small' }, pv.fails.map(function (f) { return h('li', {}, '#' + f.id + ' ' + f.student + ' · ' + f.product + ' — ' + f.label); })));
        }
        ctx.modal(h('div', { cls: 'ord-preview', id: 'ord-preview' },
          h('h3', {}, '선택 승인 확인'),
          h('p', { cls: 'big' }, '승인할 신청 ', h('b', { id: 'pv-count' }, String(pv.count)), '건 · 차감될 코인 합계 ', h('b', { id: 'pv-coins' }, String(pv.coins))),
          h('table', {}, h('thead', {}, h('tr', {}, ['상품', '차감 수량', '현재 재고', '승인 후 남는 재고'].map(function (x) { return h('th', {}, x); }))), ptb),
          fl,
          h('p', { cls: 'small muted' }, '신청마다 따로 처리합니다. 처리 중 재고·코인이 바뀌면 일부가 실패할 수 있고, 실패한 신청은 승인 대기로 남습니다.'),
          h('div', { cls: 'row' }, go, h('button', { type: 'button', onclick: ctx.closeModal }, '취소'))));
        go.onclick = function () {
          go.disabled = true; go.textContent = '처리 중…';
          api('POST', '/api/admin/order_batch/approve', { ids: ids }).then(function (r) {
            ctx.closeModal();
            if (!r.ok) { A().result(r); return; }
            A().toast(r.message); showResult(r); state.selected = {}; load(); ctx.pendingBadge();
          });
        };
      });
    }
    function confirmReject() {
      var ids = selectedIds(); if (!ids.length) return;
      var max = state.reasonMax || 60;
      var inp = h('input', { type: 'text', id: 'ord-reject-reason', maxlength: max, style: 'width:100%', placeholder: '학생에게 보일 거절 사유(선택, ' + max + '자 이하)' });
      var cnt = h('span', { cls: 'small muted' });
      function upd() { cnt.textContent = '남은 글자 ' + (max - inp.value.length) + ' / ' + max; presetBtns.forEach(function (b) { b.classList.toggle('on', b.textContent === inp.value); }); }
      var presetBtns = (state.presets || []).map(function (p) { return h('button', { type: 'button', onclick: function () { inp.value = p; upd(); } }, p); });
      inp.oninput = upd;
      var go = h('button', { type: 'button', cls: 'danger', id: 'ord-confirm-reject' }, ids.length + '건 거절하기');
      ctx.modal(h('div', { cls: 'ord-preview' }, h('h3', {}, '선택 거절 (' + ids.length + '건)'),
        h('p', {}, '거절하면 코인·재고는 차감되지 않고 예약만 풀립니다. 사유는 학생 알림과 [내 선물]에 보입니다.'),
        h('div', { cls: 'ord-presets' }, presetBtns), inp, cnt,
        h('div', { cls: 'row', style: 'margin-top:10px' }, go, h('button', { type: 'button', onclick: ctx.closeModal }, '취소'))));
      upd(); inp.focus();
      go.onclick = function () {
        go.disabled = true;
        api('POST', '/api/admin/order_batch/reject', { ids: ids, reason: inp.value }).then(function (r) {
          ctx.closeModal();
          if (!r.ok) { A().result(r); return; }
          A().toast(r.message); showResult(r); state.selected = {}; load(); ctx.pendingBadge();
        });
      };
    }
    load();
  }

  /* ---------------- 미수령 목록 ---------------- */
  function unpickedView(box, setUnpicked) {
    var h = A().h;
    box.appendChild(h('div', { cls: 'panel row' }, h('a', { cls: 'btn', href: '/admin/print/unpicked', target: '_blank', id: 'ord-print' }, '🖨️ 인쇄용 페이지(A4)'),
      h('span', { cls: 'small muted' }, '승인됐지만 아직 받지 않은 선물입니다. 학생 이름순. 수령 처리 때 추가 차감은 없습니다.')));
    var tbox = h('div');
    box.appendChild(tbox);
    A().api('GET', '/api/admin/pickup/unpicked').then(function (d) {
      if (!d.ok) return;
      setUnpicked(d.rows.length);
      var tb = h('tbody', { id: 'ord-unpicked' });
      if (!d.rows.length) tb.appendChild(h('tr', {}, h('td', { colspan: 5, cls: 'muted' }, '미수령 선물이 없습니다.')));
      d.rows.forEach(function (r) {
        tb.appendChild(h('tr', {}, h('td', {}, r.student), h('td', {}, r.grade), h('td', {}, r.product), h('td', { cls: 'num' }, String(r.qty)), h('td', { cls: 'ord-code' }, r.code || '-')));
      });
      tbox.appendChild(h('div', { cls: 'panel tbl-wrap' }, h('h3', {}, '미수령 선물 ' + d.rows.length + '건'),
        h('table', {}, h('thead', {}, h('tr', {}, ['학생', '학년', '선물', '수량', '수령 번호'].map(function (x) { return h('th', {}, x); }))), tb)));
    });
  }

  window.XAdminOrders = { render: render };
})();
