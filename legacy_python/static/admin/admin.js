/* 교사용 관리자 화면. 모든 데이터는 서버 API 에서 오며, 게임 목록·협찬 정보를 코드에 두지 않는다.
   사용자 입력 텍스트는 textContent 로만 출력한다(HTML 해석 금지). */
(function () {
  'use strict';
  var main = document.getElementById('main');
  var nav = document.getElementById('nav');
  var timers = [];
  var current = null;

  /* ---------------- 공통 도우미 ---------------- */
  function h(tag, attrs) {
    var e = document.createElement(tag);
    attrs = attrs || {};
    Object.keys(attrs).forEach(function (k) {
      var v = attrs[k];
      if (v === null || v === undefined || v === false) return;
      if (k === 'text') e.textContent = v;
      else if (k === 'cls') e.className = v;
      else if (k.slice(0, 2) === 'on') e.addEventListener(k.slice(2), v);
      else if (k === 'style') e.setAttribute('style', v);
      else if (k === 'value') e.value = v;
      else if (k === 'checked') e.checked = !!v;
      else e.setAttribute(k, v === true ? '' : v);
    });
    for (var i = 2; i < arguments.length; i++) add(e, arguments[i]);
    return e;
  }
  function add(e, c) {
    if (c === null || c === undefined || c === false) return;
    if (Array.isArray(c)) { c.forEach(function (x) { add(e, x); }); return; }
    e.appendChild(typeof c === 'string' || typeof c === 'number' ? document.createTextNode(String(c)) : c);
  }
  function api(method, url, body, isForm) {
    var init = { method: method, credentials: 'same-origin', headers: { 'X-CG': '1' } };
    if (body !== undefined) {
      if (isForm) init.body = body;
      else { init.headers['Content-Type'] = 'application/json'; init.body = JSON.stringify(body); }
    }
    return fetch(url, init).then(function (r) {
      return r.json().catch(function () { return { ok: false, error: '잠시 문제가 생겼어요. 다시 해 주세요.' }; });   // v4.8.1 쉬운 말(자세한 내용은 [오류 기록])
    }).then(function (d) {
      if (d.admin_login) location.reload();
      return d;
    });
  }
  /* 학생 기록에 영향이 있는 변경: 서버가 need_confirm 을 주면 확인 창 → confirm:true 로 다시 보냄 */
  function apiConfirm(url, body) {
    return api('POST', url, body).then(function (d) {
      if (d.need_confirm) {
        if (!confirm('⚠️ ' + d.message)) return { ok: false, cancelled: true };
        body.confirm = true;
        return api('POST', url, body);
      }
      return d;
    });
  }
  function toast(msg) {
    var t = document.getElementById('toast'); t.textContent = msg; t.classList.add('show');
    clearTimeout(t._h); t._h = setTimeout(function () { t.classList.remove('show'); }, 3200);
  }
  function result(d, okMsg) {
    if (d.cancelled) return false;
    if (d.ok) { toast(d.message || okMsg || '저장했습니다.'); return true; }
    alert(d.error || '실패했습니다.'); return false;
  }
  // 별도 파일 패널(admin_rank.js 등)이 같은 도우미를 쓰도록 공개
  window.XAdmin = { h: h, add: add, api: api, result: result, toast: toast, modal: modal, closeModal: closeModal };
  function fmtT(t) { if (!t) return '-'; var d = new Date(t * 1000); return d.toLocaleString('ko-KR', { month: 'numeric', day: 'numeric', hour: '2-digit', minute: '2-digit' }); }
  function toLocalInput(t) { if (!t) return ''; var d = new Date(t * 1000); d.setMinutes(d.getMinutes() - d.getTimezoneOffset()); return d.toISOString().slice(0, 16); }
  function fromLocalInput(v) { return v ? new Date(v).getTime() / 1000 : null; }
  function modal(content) {
    var m = document.getElementById('modal'), b = document.getElementById('modal-body');
    b.textContent = ''; add(b, content); m.hidden = false; m.scrollTop = 0;
  }
  function closeModal() { document.getElementById('modal').hidden = true; }
  document.getElementById('modal').addEventListener('click', function (e) { if (e.target.id === 'modal') closeModal(); });
  /* 글자 수 제한 입력 + 남은 글자 수 표시 */
  function limited(label, value, max, multi) {
    var inp = multi ? h('textarea', { maxlength: max }) : h('input', { type: 'text', maxlength: max });
    inp.value = value || '';
    var cnt = h('span', { cls: 'counter' });
    function upd() { var n = max - inp.value.length; cnt.textContent = '남은 글자 ' + n + ' / ' + max; cnt.classList.toggle('over', n < 0); }
    inp.addEventListener('input', upd); upd();
    return { el: h('label', {}, label, inp, cnt), input: inp };
  }
  function copy(text) {
    if (navigator.clipboard && window.isSecureContext) { navigator.clipboard.writeText(text).then(function () { toast('복사했습니다: ' + text); }); return; }
    var ta = h('textarea', { style: 'position:fixed;left:-9999px' }); ta.value = text; document.body.appendChild(ta); ta.select();
    try { document.execCommand('copy'); toast('복사했습니다: ' + text); } catch (e) { prompt('아래 주소를 복사하세요', text); }
    ta.remove();
  }
  /* 표 행 드래그로 순서 변경 */
  function draggableRows(tbody, onDone) {
    var dragging = null;
    Array.prototype.forEach.call(tbody.children, function (tr) {
      tr.draggable = true;
      tr.addEventListener('dragstart', function () { dragging = tr; tr.classList.add('dragging'); });
      tr.addEventListener('dragend', function () { tr.classList.remove('dragging'); dragging = null; onDone(Array.prototype.map.call(tbody.children, function (r) { return r.getAttribute('data-id'); })); });
      tr.addEventListener('dragover', function (e) {
        e.preventDefault(); if (!dragging || dragging === tr) return;
        var r = tr.getBoundingClientRect(); tbody.insertBefore(dragging, (e.clientY - r.top) > r.height / 2 ? tr.nextSibling : tr);
      });
    });
  }
  function upload(url, file, extra) {
    var fd = new FormData(); if (file) fd.append('file', file);
    Object.keys(extra || {}).forEach(function (k) { fd.append(k, extra[k]); });
    return api('POST', url, fd, true);
  }
  function fileBtn(label, accept, onFile) {
    var inp = h('input', { type: 'file', accept: accept, style: 'display:none', onchange: function () { if (inp.files[0]) onFile(inp.files[0]); inp.value = ''; } });
    return h('span', {}, inp, h('button', { type: 'button', onclick: function () { inp.click(); } }, label));
  }
  var IMG_ACCEPT = 'image/png,image/jpeg,image/webp';

  /* ---------------- 메뉴 ---------------- */
  var TABS = [
    ['dash', '대시보드', dashboard], ['orders', '교환 승인', orders], ['students', '학생', students], ['awards', '코인·별 지급', awardsTab],
    ['games', '미니게임 관리', games], ['tags', 'NFC 태그 관리', tags], ['products', '상품', products],
    ['promo', '협찬·홍보 관리', promoTab], ['settings', '네트워크·설정', settings]
  ];
  if (window.XStations) TABS.splice(5, 0, ['stations', '현장 게임 관리', function () { XStations.tab(main, every); }]);   // v4.1 현장 보드게임 (admin_stations.js)
  if (window.XMissionPanel) TABS.splice(4, 0, ['missions', '🎖️ 미션 포인트 주기', function () {   // v4.10.8 선생님이 확인하는 미션 (mission_panel.js)
    main.appendChild(h('h2', {}, '🎖️ 미션 포인트 주기'));
    main.appendChild(XMissionPanel.build({ api: api, fail: function (d) { alert(d.error || '서버에 연결할 수 없습니다.'); } }));
  }]);
  if (window.XCoins) TABS.splice(4, 0, ['coinlog', '코인 조정 기록', function () { XCoins.tab(main); }]);   // v4.3.1 (admin_coins.js)
  if (window.XMarket) TABS.splice(TABS.length - 2, 0, ['market', '🎅 산타 마켓', function () { XMarket.tab(main, every); }]);   // v4.2 산타 마켓 (admin_market.js)
  if (window.XPractice) TABS.splice(1, 0, ['prep', '🧪 행사 준비', function () { XPractice.tab(main); }]);   // v4.5.0 리허설·연습 기록 (admin_practice.js)
  if (window.XStaff) TABS.splice(TABS.length - 1, 0, ['staff', '👩‍🏫 담당 선생님', function () { XStaff.tab(main, every); }]);   // v4.6.0 담당 선생님·포인트 이름·산타 마켓 기록 (admin_staff.js)
  if (window.XEasySettings) TABS.splice(TABS.length - 1, 0, ['easy', '🙂 쉬운 관리 모드', function () { XEasySettings.tab(main); }]);   // v4.4.0 (admin_easy_settings.js)
  if (window.XErrors) TABS.splice(TABS.length - 1, 0, ['errors', '🧯 오류 기록', function () { XErrors.tab(main); }]);   // v4.8.1 오류 기록 (admin_errors.js)
  if (window.XItemsAdmin) {   // v4.8.0 협찬 아이템 (admin_items.js) — [협찬·홍보 관리] 바로 뒤
    var pi = TABS.map(function (t) { return t[0]; }).indexOf('promo');
    TABS.splice(pi < 0 ? TABS.length - 1 : pi + 1, 0, ['items', '🎁 협찬 아이템', function () { XItemsAdmin.tab(main); }]);
  }
  // v4.1.10 선물 상점 끔(서버가 <html data-shop> 하나로 알려 줌): [상품]·[교환 승인] 메뉴를 숨긴다.
  // 화면 자체는 남겨 [설정]의 '상점 데이터 보기(읽기 전용)'로 열 수 있다(쓰기는 서버가 403).
  var SHOP_ON = document.documentElement.getAttribute('data-shop') !== 'off';
  var SHOP_TABS = { orders: 1, products: 1 };
  window.XAdmin.shopOn = SHOP_ON;
  var navBtns = {};
  TABS.forEach(function (t) {
    var b = h('button', { onclick: function () { go(t[0]); } }, t[1]);
    navBtns[t[0]] = b;
    if (SHOP_ON || !SHOP_TABS[t[0]]) nav.appendChild(b);
  });
  window.XAdmin.navBtns = navBtns; window.XAdmin.go = function (k) { go(k); };   // v3.7 도움 요청 배지·학생 관리 바로 가기 (admin_notice.js)
  function go(key) {
    timers.forEach(clearInterval); timers = [];
    current = key;
    Object.keys(navBtns).forEach(function (k) { navBtns[k].classList.toggle('on', k === key); });
    try { localStorage.setItem('xmas_admin_tab', key); } catch (e) { }
    main.textContent = '';
    if (!SHOP_ON && SHOP_TABS[key]) main.appendChild(h('div', { cls: 'note red', id: 'shop-readonly' }, '🔒 선물 상점 사용이 꺼져 있어 읽기 전용입니다. 지난 기록 보기와 CSV 내보내기만 할 수 있습니다. ',
      h('a', { href: '/api/admin/shop/orders.csv' }, '교환 기록 CSV 내보내기'), ' · [네트워크·설정]에서 "상점 사용"을 켜면 원래대로 돌아옵니다.'));
    TABS.filter(function (t) { return t[0] === key; })[0][2]();
  }
  function every(sec, fn) { timers.push(setInterval(function () { if (!document.hidden) fn(); }, sec * 1000)); }
  document.getElementById('logout').onclick = function () { api('POST', '/api/admin/logout', {}).then(function () { location.reload(); }); };
  // 승인 대기 건수 배지 (모든 화면에서 갱신)
  function pendingBadge() {
    if (!SHOP_ON) return;   // v4.1.10 상점 끔: 교환 대기 배지 없음
    api('GET', '/api/admin/orders?status=pending').then(function (d) {
      var b = navBtns.orders; var n = (d.orders || []).length;
      b.textContent = '교환 승인'; if (n) b.appendChild(h('span', { cls: 'badge' }, String(n)));
    });
  }
  setInterval(function () { if (!document.hidden) pendingBadge(); }, 8000); pendingBadge();

  /* ================= 대시보드 ================= */
  function dashboard() {
    var box = h('div');
    if (window.XNotice) XNotice.helpPanel(main, every);       // v3.7 🙋 도움 요청 (맨 위, admin_notice.js)
    main.appendChild(h('h2', {}, 'NFC 행사 대시보드'));
    main.appendChild(h('div', { cls: 'panel row', id: 'board-links' }, h('b', {}, '🏆 큰 화면 랭킹'),   // v4.10.5 맨 위로
      h('a', { cls: 'btn', href: '/board', target: '_blank' }, '학년대별 랭킹만 열기'),
      h('a', { cls: 'btn', href: '/board/all', target: '_blank' }, '모든 학생 + 학년대별 랭킹 열기')));
    if (window.XNotice) XNotice.announcePanel(main, every);   // v3.7 📢 전체 공지 (입력칸은 5초 새로고침 상자 밖)
    main.appendChild(box);
    if (window.XSanta) XSanta.dashboardPanel(main, every);   // v4.5.0 🎅 산타 출동 타임 (admin_santa.js)
    if (window.XRank) XRank.dashboardPanel(main, every);   // 학년대별 현황 (admin_rank.js)
    if (window.XEvent) XEvent.staticPanel(main);           // 보상 유예·인증서 (admin_event.js)
    function load() {
      api('GET', '/api/admin/dashboard').then(function (d) {
        box.textContent = '';
        (d.notices || []).forEach(function (n) {
          add(box, h('div', { cls: 'note red row' }, h('b', {}, '⚠️ '), h('span', { style: 'flex:1' }, n.text),
            h('button', { onclick: function () { api('POST', '/api/admin/notices/dismiss', { id: n.id }).then(load); } }, '확인함')));
        });
        (d.crowd_warnings || []).forEach(function (w) { add(box, h('div', { cls: 'note red' }, h('b', {}, '🔴 '), w.text)); });   // 5분 넘게 붐빔
        (d.staff_warnings || []).forEach(function (w) { add(box, h('div', { cls: 'note red staff-warn' }, '⚠️ ' + w.text)); });   // v4.6.0 담당자 없음
        if (d.market_points_today && (d.market_points_today.give.count || d.market_points_today.take.count)) add(box, h('div', { cls: 'note', id: 'dash-market-points' }, '🎅 ' + d.market_points_today.text));   // v4.6.3
        if (window.XTagSetup) XTagSetup.dashWarn(box, d);   // v3.8 "태그 n개 재기록 필요" (admin_tagsetup.js)
        add(box, h('div', { cls: 'kpis' },
          kpi(d.online, '현재 스마트폰 접속(2분 내)'), kpi(d.total_students, '전체 가입 학생'),
          kpi(d.mission_total, '활성 미션 수'), kpi(d.completion_rate + '%', '전체 미션 완료율'),
          kpi(d.all_complete_students, '전체 완료 학생'), d.shop_enabled === false ? null : kpi(d.pending_orders, '승인 대기 교환'),
          d.unpicked_orders === undefined || (d.shop_enabled === false && !d.unpicked_orders) ? null : h('div', { cls: 'kpi' + (d.unpicked_alert ? ' kpi-alert' : ''), id: 'kpi-unpicked' }, h('b', {}, String(d.unpicked_orders)), h('span', {}, d.unpicked_alert ? '⚠️ 미수령 선물(행사 종료됨)' : '미수령 선물')),   // v3.6
          kpi(d.mode_label, '운영 모드'),
          d.deduct_today ? h('div', { cls: 'kpi', id: 'kpi-deduct' }, h('b', {}, d.deduct_today.count + '건'), h('span', {}, '오늘 관리자 차감 ' + d.deduct_today.count + '건 · 합계 ' + d.deduct_today.sum + '코인')) : null));
        if (d.shop_enabled === false && d.unpicked_orders) {   // v4.1.10 상점 끔: 승인됐지만 아직 안 받은 선물은 선생님이 직접 처리
          add(box, h('div', { cls: 'note row', id: 'shop-off-unpicked' }, h('span', { style: 'flex:1' }, '🎁 선물 상점은 꺼져 있습니다. 승인됐지만 아직 받지 않은 선물 ' + d.unpicked_orders + '건이 남아 있습니다.'),
            h('button', { onclick: function () { try { sessionStorage.setItem('xmas_ord_sub', 'unpicked'); } catch (e) { } go('orders'); } }, '미수령 목록')));
        }
        if (window.XEvent) XEvent.panel(box, d, load);   // 행사 상태·[행사 종료]·시상 (admin_event.js)
        if (window.XTreasure) XTreasure.dashPanel(box, d);   // v3.7 숨은 보물 발견 현황 (admin_treasure.js)
        if (window.XStations) XStations.dashPanel(box, d);   // v4.1 현장 보드게임 요약 (admin_stations.js)
        if (window.XMarket) XMarket.dashPanel(box, d);   // v4.2 산타 마켓 오늘 결제·재고 (admin_market.js)
        add(box, h('div', { cls: 'panel row' }, h('img', { src: '/api/admin/teacher_qr.png', alt: 'QR', style: 'width:120px;height:120px' }),
          h('div', {}, h('b', {}, '📱 선생님 휴대폰 화면'), h('p', { cls: 'small', style: 'margin:4px 0' }, '이 QR을 선생님 휴대폰으로 찍고 관리자 비밀번호로 로그인하세요. 휴대폰에서 코인·별 지급, 두 학생 코인 대결을 할 수 있고, 현실 게임은 그 휴대폰으로 현실 게임 NFC 태그를 찍으면 바로 시작됩니다.'),
            h('a', { href: '/teacher', target: '_blank' }, '/teacher 열기'))));
        var tb = h('tbody');
        d.games.forEach(function (g) {
          var lim = h('input', { type: 'number', min: 0, max: 500, value: g.max_concurrent, style: 'width:70px' });
          tb.appendChild(h('tr', {},
            h('td', {}, g.name, ' ', g.active ? null : h('span', { cls: 'tag off' }, '비활성')),
            h('td', { style: 'white-space:nowrap' }, g.crowd ? g.crowd.emoji + ' ' + g.crowd.label + ' · ' + g.crowd.count + '명' + (g.crowd.limit ? ' / 제한 ' + g.crowd.limit : '') +
              (g.crowd.busy_sec >= 60 ? ' (' + Math.floor(g.crowd.busy_sec / 60) + '분째)' : '') : '-'),
            h('td', { cls: 'num' }, g.tag_access), h('td', { cls: 'num' }, g.visitors), h('td', { cls: 'num' }, g.playing),
            h('td', { cls: 'num' }, g.completed), h('td', { cls: 'num' }, g.avg_sec ? g.avg_sec + '초' : '-'),
            h('td', {}, h('button', { cls: g.paused ? 'danger' : '', onclick: function () { api('POST', '/api/admin/games/' + g.id, { paused: !g.paused }).then(function (r) { result(r); load(); }); } }, g.paused ? '일시 중지됨 → 재개' : '일시 중지')),
            h('td', {}, lim, h('button', { onclick: function () { api('POST', '/api/admin/games/' + g.id, { max_concurrent: +lim.value }).then(function (r) { result(r, '동시 접속 제한을 저장했습니다.'); }); } }, '저장'))));
        });
        add(box, h('div', { cls: 'panel tbl-wrap' }, h('h3', {}, '게임별 현황'),
          h('table', {}, h('thead', {}, h('tr', {}, ['게임', '혼잡도(3분 내)', '태그 접속', '방문 인원', '진행 중', '완료 인원', '평균 소요', '일시 중지', '동시 접속 제한(0=없음)'].map(function (x) { return h('th', {}, x); }))), tb)));
        var tt = h('tbody');
        d.tags.forEach(function (t) { tt.appendChild(h('tr', {}, h('td', {}, t.code), h('td', {}, t.name), h('td', { cls: 'num' }, t.access), h('td', {}, fmtT(t.last)), h('td', {}, t.shop_off ? h('span', { cls: 'tag off' }, '꺼짐 (상점 사용 꺼짐)') : h('span', { cls: 'tag ' + (t.active ? 'on' : 'off') }, t.active ? '활성' : '비활성')))); });
        add(box, h('div', { cls: 'panel tbl-wrap' }, h('h3', {}, 'NFC 태그별 접속 횟수'), h('p', { cls: 'muted small' }, '※ 접속 횟수는 태그 URL 접속 수입니다. URL은 복사·공유될 수 있어 실제 NFC 태그를 대었는지는 증명하지 못합니다(QR 접속과도 구분 불가).'),
          h('table', {}, h('thead', {}, h('tr', {}, ['코드', '이름', '접속', '마지막 접속', '상태'].map(function (x) { return h('th', {}, x); }))), tt)));
        var ps = h('ul');
        d.promo.slots.forEach(function (s) { ps.appendChild(h('li', {}, s.label + ' — ' + (s.shop_hidden ? '선물 상점 꺼짐 — 표시 안 함(설정은 그대로)' : (s.enabled ? '켜짐' : '꺼짐')) + ', 노출 협찬사 ' + s.sponsors + '곳')); });
        add(box, h('div', { cls: 'panel' }, h('h3', {}, '협찬·홍보 요약'),
          h('p', {}, '현재 노출 중인 협찬사 ', h('b', {}, String(d.promo.active_sponsors)), '곳 · 협찬사 없을 때 기본 표시: ', d.promo.default_mode, d.promo.global_off ? h('span', { cls: 'tag off' }, ' 전체 홍보 꺼짐') : null), ps));
      });
    }
    function kpi(v, label) { return h('div', { cls: 'kpi' }, h('b', {}, String(v)), h('span', {}, label)); }
    load(); every(5, load);
  }

  /* ================= 교환 승인 ================= */
  function orders() {
    if (window.XAdminOrders) return XAdminOrders.render({ main: main, every: every, modal: modal, closeModal: closeModal, fmtT: fmtT, pendingBadge: pendingBadge });   // v3.6 일괄 승인·수령 (admin_orders.js)
    var filter = h('select', {}, [['', '전체'], ['pending', '승인 대기'], ['approved', '승인됨(미수령)'], ['delivered', '수령 완료'], ['rejected', '거절'], ['cancelled', '학생 취소']].map(function (o) { return h('option', { value: o[0] }, o[1]); }));
    filter.value = 'pending';
    var box = h('div');
    main.appendChild(h('h2', {}, '상품 교환 승인'));
    main.appendChild(h('div', { cls: 'note' }, '학생이 신청하면 코인과 재고는 "예약"만 됩니다. 여기서 승인할 때 실제 코인·재고가 차감되며, 거절하면 차감되지 않습니다. 수령 완료 처리 시 추가 차감은 없습니다. 랭킹(누적 획득 코인)은 교환으로 줄지 않습니다.'));
    main.appendChild(h('div', { cls: 'row panel' }, '보기: ', filter));
    main.appendChild(box);
    filter.onchange = load;
    var labels = { pending: '승인 대기', approved: '승인됨', delivered: '수령 완료', rejected: '거절', cancelled: '학생 취소' };
    function load() {
      api('GET', '/api/admin/orders' + (filter.value ? '?status=' + filter.value : '')).then(function (d) {
        box.textContent = '';
        var tb = h('tbody');
        if (!d.orders.length) tb.appendChild(h('tr', {}, h('td', { colspan: 7, cls: 'muted' }, '해당하는 신청이 없습니다.')));
        d.orders.forEach(function (o) {
          var act = h('td');
          if (o.status === 'pending') {
            add(act, [h('button', { cls: 'primary', onclick: function () { api('POST', '/api/admin/orders/' + o.id + '/approve', {}).then(function (r) { result(r); load(); pendingBadge(); }); } }, '승인'), ' ',
              h('button', { onclick: function () { var reason = prompt('거절 사유(선택, 학생에게 보입니다)', ''); if (reason === null) return; api('POST', '/api/admin/orders/' + o.id + '/reject', { reason: reason }).then(function (r) { result(r); load(); pendingBadge(); }); } }, '거절')]);
          } else if (o.status === 'approved') {
            add(act, h('button', { onclick: function () { api('POST', '/api/admin/orders/' + o.id + '/deliver', {}).then(function (r) { result(r); load(); }); } }, '수령 완료'));
          }
          tb.appendChild(h('tr', {}, h('td', {}, '#' + o.id), h('td', {}, fmtT(o.created_at)), h('td', {}, o.student + ' (' + o.grade + ')'),
            h('td', {}, o.product + ' × ' + o.qty), h('td', { cls: 'num' }, String(o.qty * o.price_each)),
            h('td', {}, h('span', { cls: 'tag ' + (o.status === 'pending' ? 'warn' : o.status === 'approved' || o.status === 'delivered' ? 'on' : 'off') }, labels[o.status] || o.status),
              o.status === 'pending' ? h('div', { cls: 'small muted' }, '보유 ' + (o.coins_earned - o.coins_spent) + ' · 재고 ' + o.stock) : null),
            act));
        });
        add(box, h('div', { cls: 'panel tbl-wrap' }, h('table', {}, h('thead', {}, h('tr', {}, ['번호', '신청 시각', '학생', '상품', '코인', '상태', '처리'].map(function (x) { return h('th', {}, x); }))), tb)));
      });
    }
    load(); every(5, load);
  }

  /* ================= 학생 ================= */
  function students() {
    var q = h('input', { type: 'search', placeholder: '이름 검색' });
    var box = h('div');
    var bandF = window.XRank ? XRank.bandFilter(function () { render(); }) : null;   // 학년대 필터 (admin_rank.js)
    main.appendChild(h('h2', {}, '학생 관리'));
    main.appendChild(h('div', { cls: 'row panel' }, q, bandF ? bandF.el : null, h('span', { cls: 'muted small' }, '잠시 막으려면 "사용 중지", 완전히 지우려면 "삭제"(이름 확인 + 자동 백업)를 쓰세요. 스마트폰을 바꿔도 같은 이름·비밀번호로 로그인하면 기록이 유지됩니다.')));
    main.appendChild(h('div', { id: 'roster-slot' }));   // v3.5 명단 등록·로그인 카드 (admin_roster.js 가 채움)
    main.appendChild(box);
    var data = null, picked = {};
    q.oninput = render;
    // 학년 바꾸기(초1~고3). '학년 확인 필요' 학생은 여기서 고1~고3 등으로 바꾸면 표시가 사라진다.
    function gradeCell(s) {
      var sel = h('select', { 'aria-label': s.name + ' 학년' }, data.grades.map(function (g) { return h('option', { value: g }, g); }));
      if (data.grades.indexOf(s.grade) < 0) sel.insertBefore(h('option', { value: s.grade }, s.grade + ' (확인 필요)'), sel.firstChild);
      sel.value = s.grade;
      sel.onchange = function () {
        if (!confirm(s.name + ' 학생의 학년을 ' + sel.value + '(으)로 바꿀까요? 다음 게임부터 그 학년 단계가 적용되고, 이미 받은 별·코인은 그대로입니다.')) { sel.value = s.grade; return; }
        api('POST', '/api/admin/students/' + s.id, { grade: sel.value }).then(function (r) { result(r, '학년을 바꿨습니다.'); load(); });
      };
      return sel;
    }
    function render() {
      box.textContent = '';
      if (!data) return;
      if (!data.can_view_pin) add(box, h('div', { cls: 'note' }, '학생 비밀번호 "확인"은 보안을 위해 서버 컴퓨터(localhost)에서 접속했을 때만 가능합니다. 재설정은 어디서나 가능합니다. (학원 Wi-Fi의 HTTP 통신은 암호화되지 않습니다)'));
      var tb = h('tbody');
      // v4.3.1 여러 명 체크 → [선택 학생 코인 차감]
      var bulkBtn = h('button', { cls: 'dd-bulk', id: 'dd-bulk', disabled: true, onclick: function () {
        var list = data.students.filter(function (s) { return picked[s.id]; });
        if (list.length && window.XCoins) XCoins.open(list, function () { load(); });
      } }, '🪙 선택 학생 코인 차감');
      function updBulk() { var n = Object.keys(picked).filter(function (k) { return picked[k]; }).length; bulkBtn.disabled = !n; bulkBtn.textContent = '🪙 선택 학생 코인 차감' + (n ? ' (' + n + '명)' : ''); }
      add(box, h('div', { cls: 'row panel' }, bulkBtn, h('span', { cls: 'small muted' }, '왼쪽 칸을 체크한 학생들의 코인을 한 번에 차감합니다(미리보기 후 처리).')));
      data.students.filter(function (s) { return (!q.value || s.name.indexOf(q.value) >= 0) && (!bandF || bandF.match(s)); }).forEach(function (s) {
        var pinCell = h('span', { cls: 'muted' }, '••••');
        var pick = h('input', { type: 'checkbox', cls: 'dd-pick', 'data-sid': s.id, 'aria-label': s.name + ' 선택', checked: !!picked[s.id], onchange: function () { picked[s.id] = pick.checked; updBulk(); } });
        tb.appendChild(h('tr', { 'data-sid': s.id },
          h('td', {}, pick),
          h('td', {}, s.name, s.disabled ? h('span', { cls: 'tag off' }, '사용 중지') : null, s.locked ? h('span', { cls: 'tag warn' }, '잠김') : null),
          h('td', {}, gradeCell(s), s.grade_check ? h('div', { cls: 'tag warn' }, '학년 확인 필요') : null, h('div', { cls: 'small muted' }, (s.level || '').toUpperCase() + ' ' + (s.level_name || ''))),
          h('td', { cls: 'num' }, String(s.coins_earned)), h('td', { cls: 'num' }, String(s.coins_balance)),
          h('td', { cls: 'num' }, String(s.coins_reserved)), h('td', { cls: 'num' }, String(s.stars)),
          h('td', { cls: 'num' }, s.done + ' / ' + s.total), h('td', {}, fmtT(s.last_seen)),
          h('td', {}, pinCell, ' ',
            data.can_view_pin ? h('button', { onclick: function () { api('GET', '/api/admin/students/' + s.id + '/pin').then(function (r) { if (r.ok) pinCell.textContent = r.pin; else alert(r.error); }); } }, '확인') : null, ' ',
            h('button', { onclick: function () { var p = prompt(s.name + ' 학생의 새 비밀번호 (숫자 4~8자리)'); if (!p) return; api('POST', '/api/admin/students/' + s.id, { pin: p }).then(function (r) { result(r, '재설정했습니다. 학생에게 새 비밀번호를 알려 주세요.'); load(); }); } }, '재설정'),
            s.locked ? h('button', { onclick: function () { api('POST', '/api/admin/students/' + s.id, { unlock: true }).then(function (r) { result(r); load(); }); } }, '잠금 해제') : null,
            ' ', h('span', { cls: 'roster-row', 'data-sid': s.id, 'data-name': s.name })),
          h('td', {}, h('button', { onclick: function () { api('POST', '/api/admin/students/' + s.id, { disabled: !s.disabled }).then(function (r) { result(r); load(); }); } }, s.disabled ? '사용 재개' : '사용 중지'), ' ',
            h('button', { onclick: function () { showLedger(s); } }, '내역·지급'), ' ',
            h('button', { cls: 'dd-open', onclick: function () { if (window.XCoins) XCoins.open([s], function () { load(); }); } }, '🪙 코인 차감'), ' ',
            h('button', { cls: 'danger', onclick: function () {
              var typed = prompt('⚠️ [' + s.name + '] 학생 계정을 삭제합니다.\n이 학생의 게임 기록·별·코인·교환 신청이 모두 삭제되고 랭킹에서도 빠집니다.\n(삭제 직전 자동 백업됩니다)\n\n계속하려면 학생 이름을 그대로 입력하세요:');
              if (typed === null) return;
              if (typed.trim() !== s.name) { alert('이름이 일치하지 않아 삭제하지 않았습니다.'); return; }
              api('POST', '/api/admin/students/' + s.id + '/delete', { confirm_name: typed.trim() }).then(function (r) { result(r); load(); });
            } }, '삭제'))));
      });
      add(box, h('div', { cls: 'panel tbl-wrap' }, h('p', { cls: 'muted small' }, '총 ' + data.students.length + '명 · "완료"는 현재 활성 미션 기준'),
        h('table', {}, h('thead', {}, h('tr', {}, ['', '이름(아이디)', '학년 · 단계', '누적 획득', '보유', '예약', '별', '미션 완료', '최근 접속', '비밀번호', '상태'].map(function (x) { return h('th', {}, x); }))), tb)));
    }
    function load() { api('GET', '/api/admin/students').then(function (d) { data = d; render(); }); }
    load();
  }

  /* ================= 코인·별 지급 (현실 게임·활동) ================= */
  var awardPreselect = [];
  function awardsTab() {
    main.appendChild(h('h2', {}, '코인·별 직접 지급 (현실 게임·활동)'));
    main.appendChild(h('div', { cls: 'note' }, '교실·운동장에서 한 현실 게임 결과를 선생님이 직접 코인·별로 줍니다. 코인은 누적 획득 코인에 더해져 랭킹에도 반영됩니다. 잘못 준 경우 아래 기록에서 "취소"하거나, 음수(예: -10)로 회수하세요. 학생 화면에는 "선생님이 코인을 줬어요" 알림이 뜹니다.'));
    var box = h('div'); main.appendChild(box);
    var students = [], acts = [], selected = {};
    awardPreselect.forEach(function (id) { selected[id] = true; }); awardPreselect = [];
    function load() {
      Promise.all([api('GET', '/api/admin/students'), api('GET', '/api/admin/activities')]).then(function (r) {
        students = r[0].students.filter(function (s) { return !s.disabled; }); acts = r[1].activities; render();
      });
    }
    function render() {
      box.textContent = '';
      /* 지급 양식 */
      var actSel = h('select', {}, h('option', { value: '' }, '— 활동 선택 —'), acts.map(function (a, i) { return h('option', { value: i }, a.name + ' (코인 ' + a.coins + ', 별 ' + a.stars + ')'); }));
      var actName = h('input', { type: 'text', maxlength: 30, placeholder: '활동 이름 (예: 눈싸움 1등팀)', style: 'width:220px' });
      var coins = h('input', { type: 'number', value: 10, min: -10000, max: 10000, style: 'width:90px' });
      var stars = h('input', { type: 'number', value: 0, min: -100, max: 100, style: 'width:70px' });
      var memo = h('input', { type: 'text', maxlength: 100, placeholder: '메모(선택, 학생에게 보임)', style: 'width:220px' });
      actSel.onchange = function () { var a = acts[+actSel.value]; if (actSel.value === '' || !a) return; actName.value = a.name; coins.value = a.coins; stars.value = a.stars; };
      var q = h('input', { type: 'search', placeholder: '이름 검색', style: 'width:150px' });
      var grade = h('select', {}, h('option', { value: '' }, '전체 학년'), Array.from(new Set(students.map(function (s) { return s.grade; }))).map(function (g) { return h('option', { value: g }, g); }));
      var grid = h('div', { style: 'display:grid;grid-template-columns:repeat(auto-fill,minmax(150px,1fr));gap:6px;margin:10px 0;max-height:360px;overflow:auto' });
      var count = h('b'), giveBtn = h('button', { cls: 'primary big-switch' });
      function visible() { return students.filter(function (s) { return (!q.value || s.name.indexOf(q.value) >= 0) && (!grade.value || s.grade === grade.value); }); }
      function drawGrid() {
        grid.textContent = '';
        visible().forEach(function (s) {
          var cb = h('input', { type: 'checkbox', checked: !!selected[s.id], style: 'width:20px;height:20px', onchange: function () { selected[s.id] = cb.checked; upd(); } });
          grid.appendChild(h('label', { style: 'display:flex;gap:6px;align-items:center;padding:8px;border:1px solid #e3e7ee;border-radius:8px;cursor:pointer;background:' + (selected[s.id] ? '#e3f5ea' : '#fff') },
            cb, h('span', {}, h('b', {}, s.name), h('div', { cls: 'small muted' }, s.grade + ' · 🪙' + s.coins_balance + ' · ⭐' + s.stars))));
        });
        if (!students.length) grid.appendChild(h('span', { cls: 'muted' }, '가입한 학생이 없습니다.'));
      }
      function upd() {
        var n = Object.keys(selected).filter(function (k) { return selected[k]; }).length;
        count.textContent = n + '명 선택';
        var c = +coins.value || 0, st = +stars.value || 0;
        giveBtn.textContent = n ? ('선택한 ' + n + '명에게 ' + (c < 0 || st < 0 ? '회수/지급' : '지급') + ' (코인 ' + c + ', 별 ' + st + ')') : '학생을 선택하세요';
        giveBtn.disabled = !n || (!c && !st);
        drawGrid();
      }
      q.oninput = drawGrid; grade.onchange = drawGrid; coins.oninput = upd; stars.oninput = upd;
      giveBtn.onclick = function () {
        var ids = Object.keys(selected).filter(function (k) { return selected[k]; }).map(Number);
        var names = students.filter(function (s) { return selected[s.id]; }).map(function (s) { return s.name; });
        var c = +coins.value || 0, st = +stars.value || 0;
        if (!actName.value.trim()) { alert('활동 이름을 입력하거나 목록에서 선택해 주세요.'); return; }
        if (!confirm('[' + actName.value + ']\n' + names.join(', ') + '\n\n위 ' + ids.length + '명에게 코인 ' + c + ', 별 ' + st + '을(를) ' + (c < 0 || st < 0 ? '회수/지급' : '지급') + '할까요?')) return;
        giveBtn.disabled = true; giveBtn.textContent = '처리 중…';
        var key = 'k' + Date.now().toString(36) + Math.random().toString(36).slice(2, 10);   // 더블클릭·재전송 중복 방지
        api('POST', '/api/admin/awards', { student_ids: ids, coins: c, stars: st, activity: actName.value, memo: memo.value, request_key: key }).then(function (r) {
          if (r.ok) { toast(r.message); if (r.errors && r.errors.length) alert(r.message); selected = {}; load(); }
          else { alert(r.error); upd(); }
        }).catch(function () { alert('서버에 연결할 수 없습니다.'); upd(); });
      };
      add(box, h('div', { cls: 'panel' }, h('h3', {}, '① 무엇을 줄까요?'),
        h('div', { cls: 'row' }, '활동 ', actSel, ' 또는 ', actName, ' 코인 ', coins, ' 별 ', stars, memo),
        h('h3', {}, '② 누구에게 줄까요? (여러 명 = 팀 지급)'),
        h('div', { cls: 'row' }, q, grade,
          h('button', { onclick: function () { visible().forEach(function (s) { selected[s.id] = true; }); upd(); } }, '보이는 학생 모두 선택'),
          h('button', { onclick: function () { selected = {}; upd(); } }, '선택 해제'), count),
        grid, giveBtn));
      upd();
      /* 활동 목록 편집 */
      var rows = h('tbody');
      function actRow(a) {
        var n = h('input', { type: 'text', value: a.name, maxlength: 30 }), c = h('input', { type: 'number', value: a.coins, style: 'width:90px' }), s = h('input', { type: 'number', value: a.stars, style: 'width:70px' });
        var rd = h('input', { type: 'number', min: 0, max: 60, value: a.ready_sec || 0, style: 'width:70px' }), pl = h('input', { type: 'number', min: 0, max: 3600, value: a.play_sec || 0, style: 'width:80px' });
        var tr = h('tr', {}, h('td', {}, n), h('td', {}, c), h('td', {}, s), h('td', {}, rd), h('td', {}, pl), h('td', {}, h('button', { onclick: function () {
          if (a.id && !confirm('이 활동에 연결된 NFC 태그가 있으면 태그가 동작하지 않게 됩니다. 삭제할까요?')) return; tr.remove(); } }, '삭제')));
        tr._get = function () { return { id: a.id, name: n.value, coins: +c.value || 0, stars: +s.value || 0, ready_sec: +rd.value || 0, play_sec: +pl.value || 0 }; };
        return tr;
      }
      acts.forEach(function (a) { rows.appendChild(actRow(a)); });
      add(box, h('details', { cls: 'panel', open: !acts.length }, h('summary', {}, '현실 활동 목록 관리 (' + acts.length + '개) — 자주 쓰는 활동과 기본 코인·별을 미리 등록'),
        h('p', { cls: 'small muted' }, '게임 시간(초)을 넣으면 현실 게임 타이머가 생깁니다. NFC 태그 관리에서 "현실 게임" 태그를 이 활동에 연결하고, 선생님 휴대폰으로 태그를 찍으면 시작됩니다.'),
        h('table', {}, h('thead', {}, h('tr', {}, ['활동 이름', '기본 코인', '기본 별', '준비(초)', '게임(초)', ''].map(function (x) { return h('th', {}, x); }))), rows),
        h('div', { cls: 'row', style: 'margin-top:8px' }, h('button', { onclick: function () { rows.appendChild(actRow({ name: '', coins: 10, stars: 1, ready_sec: 5, play_sec: 60 })); } }, '+ 활동 추가'),
          h('button', { cls: 'primary', onclick: function () {
            api('POST', '/api/admin/activities', { activities: Array.prototype.map.call(rows.children, function (tr) { return tr._get(); }) }).then(function (r) { if (result(r)) load(); });
          } }, '목록 저장'))));
      /* 최근 지급 기록 */
      var hb = h('tbody');
      add(box, h('div', { cls: 'panel tbl-wrap' }, h('h3', {}, '최근 지급 기록'), h('table', {}, h('thead', {}, h('tr', {}, ['시각', '학생', '활동', '코인', '별', '메모', ''].map(function (x) { return h('th', {}, x); }))), hb)));
      api('GET', '/api/admin/awards').then(function (d) {
        if (!d.history.length) hb.appendChild(h('tr', {}, h('td', { colspan: 7, cls: 'muted' }, '아직 지급 기록이 없습니다.')));
        d.history.forEach(function (x) {
          hb.appendChild(h('tr', { style: x.cancelled || x.is_cancel ? 'color:#999' : '' }, h('td', {}, fmtT(x.at)), h('td', {}, x.name), h('td', {}, x.activity),
            h('td', { cls: 'num' }, (x.coins > 0 ? '+' : '') + x.coins), h('td', { cls: 'num' }, (x.stars > 0 ? '+' : '') + x.stars), h('td', { cls: 'small' }, x.memo),
            h('td', {}, x.is_cancel ? h('span', { cls: 'tag' }, '취소 기록') : x.cancelled ? h('span', { cls: 'tag off' }, '취소됨') :
              h('button', { onclick: function () { if (confirm(x.name + ' 학생의 [' + x.activity + '] 지급(코인 ' + x.coins + ', 별 ' + x.stars + ')을 취소할까요?')) api('POST', '/api/admin/awards/' + x.id + '/cancel', {}).then(function (r) { if (result(r)) load(); }); } }, '취소'))));
        });
      });
    }
    load();
  }

  function showLedger(s) {
    api('GET', '/api/admin/students/' + s.id + '/ledger').then(function (d) {
      var tb = h('tbody');
      if (!d.ledger.length) tb.appendChild(h('tr', {}, h('td', { colspan: 4, cls: 'muted' }, '기록이 없습니다.')));
      d.ledger.forEach(function (x) {
        tb.appendChild(h('tr', { style: x.cancelled ? 'color:#999' : '' }, h('td', {}, fmtT(x.at)), h('td', {}, x.what + (x.cancelled ? (x.deduct_kind ? ' (되돌림)' : ' (취소됨)') : '')),
          h('td', { cls: 'num' }, (x.coins > 0 ? '+' : '') + x.coins), h('td', { cls: 'num' }, x.stars ? ((x.stars > 0 ? '+' : '') + x.stars) : ''),
          h('td', {}, x.can_undo ? h('button', { cls: 'dd-undo', onclick: function () {   // v4.3.1 30분 안 차감 되돌리기
            if (!confirm(s.name + ' 학생의 차감 ' + (-x.coins) + '코인을 되돌릴까요?')) return;
            api('POST', '/api/admin/coins/deduct/' + x.id + '/undo', {}).then(function (r) { result(r); showLedger(s); });
          } }, '되돌리기') : '')));
      });
      modal([h('h3', {}, s.name + ' 학생의 코인·별 내역'), h('p', { cls: 'small muted' }, '게임 별은 게임별 최고 기록으로 계산되어 여기에는 선생님 지급 별만 표시됩니다.'),
        h('div', { cls: 'tbl-wrap' }, h('table', {}, h('thead', {}, h('tr', {}, ['시각', '내용', '코인', '별', ''].map(function (x) { return h('th', {}, x); }))), tb)),
        h('p', {}, h('button', { cls: 'primary', onclick: function () { closeModal(); awardPreselect = [s.id]; go('awards'); } }, '이 학생에게 코인·별 지급'), ' ',
          h('button', { cls: 'dd-open', onclick: function () { closeModal(); if (window.XCoins) XCoins.open([s]); } }, '🪙 코인 차감'), ' ', h('button', { onclick: closeModal }, '닫기'))]);
    });
  }

  /* ================= 미니게임 관리 ================= */
  function games() {
    var box = h('div');
    main.appendChild(h('h2', {}, '미니게임 관리'));
    main.appendChild(h('div', { cls: 'note' }, '게임은 서로 독립된 모듈입니다. 게임 목록·이름·설명·보상·난이도 값·태그 연결은 여기서 바꾸며 코드 수정이나 NFC 태그 재기록이 필요 없습니다. 기록·별·코인은 게임 고유 ID 로 저장되므로 이름을 바꿔도 이어집니다. 비활성화·보관해도 이미 지급된 별·코인·랭킹은 회수하지 않습니다. 결과 검증 규칙이 없는 모듈은 활성화할 수 없습니다.'));
    main.appendChild(box);
    var mods = [], data = null;
    function load() {
      Promise.all([api('GET', '/api/admin/games'), api('GET', '/api/admin/modules')]).then(function (r) { data = r[0]; mods = r[1].modules; render(); });
    }
    function render() {
      box.textContent = '';
      var modSel = h('select', {}, mods.map(function (m) { return h('option', { value: m.module }, m.title + ' [' + m.module + ']' + (m.valid ? '' : ' (사용 불가)')); }));
      var nm = h('input', { type: 'text', placeholder: '표시 이름(비우면 모듈 기본 이름)', maxlength: 30 });
      add(box, h('div', { cls: 'panel row' }, h('b', {}, '게임 추가: '), modSel, nm,
        h('button', { cls: 'primary', onclick: function () { api('POST', '/api/admin/games', { module: modSel.value, name: nm.value }).then(function (r) { if (result(r)) load(); }); } }, '추가(비활성 상태로)'),
        h('span', { cls: 'sp' }),
        h('button', { onclick: function () {
          if (!confirm('모든 게임에 새 기본 난이도를 적용할까요?\n관리자가 바꿔 둔 난이도 값은 지워지고, 이미 받은 별·코인·랭킹은 그대로입니다.')) return;
          apiConfirm('/api/admin/games/reset_all_settings', {}).then(function (r) { if (result(r)) load(); });
        } }, '모든 게임 새 기본값 적용')));
      var tb = h('tbody');
      var activeList = data.games.filter(function (g) { return !g.archived; });
      activeList.forEach(function (g) { tb.appendChild(gameRow(g)); });
      add(box, h('div', { cls: 'panel tbl-wrap' }, h('p', { cls: 'muted small' }, '⠿ 를 끌어 미션 지도 표시 순서(지정 순서 모드의 순서)를 바꿉니다.'),
        h('table', {}, h('thead', {}, h('tr', {}, ['', '게임 ID', '이름', '모듈', '상태', '연결 태그', '보상(별1/2/3)', '기록 수', '관리'].map(function (x) { return h('th', {}, x); }))), tb)));
      draggableRows(tb, function (ids) { api('POST', '/api/admin/games/order', { ids: ids }).then(function (r) { result(r, '순서를 저장했습니다.'); }); });
      var arch = data.games.filter(function (g) { return g.archived; });
      if (arch.length) {
        var at = h('tbody'); arch.forEach(function (g) { at.appendChild(gameRow(g)); });
        add(box, h('details', { cls: 'panel' }, h('summary', {}, '보관된 게임 (' + arch.length + ') — 기록은 학생 기록에 남고 진행률 계산에서는 제외'), h('table', {}, at)));
      }
      var mt = h('tbody');
      mods.forEach(function (m) {
        mt.appendChild(h('tr', {}, h('td', {}, m.module), h('td', {}, m.title), h('td', {}, m.orientation === 'landscape' ? '가로' : '세로'),
          h('td', {}, m.valid ? h('span', { cls: 'tag on' }, '사용 가능') : h('span', { cls: 'tag off' }, '사용 불가')),
          h('td', { cls: 'small' }, m.errors.join(' / ') || (m.validation ? '검증: 최대 ' + JSON.stringify(m.validation.max_score) + '점, 최소 ' + JSON.stringify(m.validation.min_duration_sec) + '초' : ''))));
      });
      add(box, h('details', { cls: 'panel' }, h('summary', {}, '설치된 게임 모듈 (' + mods.length + ') — games 폴더에 모듈 폴더를 넣으면 자동으로 나타납니다'),
        h('table', {}, h('thead', {}, h('tr', {}, ['모듈', '기본 이름', '방향', '상태', '검증 규칙/오류'].map(function (x) { return h('th', {}, x); }))), mt)));
    }
    function gameRow(g) {
      return h('tr', { 'data-id': g.id },
        h('td', { cls: 'drag', title: '끌어서 순서 변경' }, '⠿'),
        h('td', { cls: 'small' }, g.id),
        h('td', {}, (g.icon_emoji || '') + ' ' + g.name),
        h('td', { cls: 'small' }, g.module, g.module_valid ? null : h('div', { cls: 'tag off' }, '모듈 오류')),
        h('td', {}, g.archived ? h('span', { cls: 'tag' }, '보관') : h('span', { cls: 'tag ' + (g.active ? 'on' : 'off') }, g.active ? '활성' : '비활성'), g.paused ? h('span', { cls: 'tag warn' }, '일시 중지') : null),
        h('td', {}, g.tags.join(', ') || h('span', { cls: 'muted' }, '없음')),
        h('td', { cls: 'small' }, g.coins_by_stars.slice(1).join(' / ') + ' 코인, ' + (g.reward_limit ? g.reward_limit + '회' : '무제한')),
        h('td', { cls: 'num' }, String(g.records)),
        h('td', {},
          g.archived ? h('button', { onclick: function () { apiConfirm('/api/admin/games/' + g.id + '/state', { archived: false }).then(function (r) { if (result(r)) load(); }); } }, '보관 해제') :
            [h('button', { cls: g.active ? '' : 'primary', onclick: function () { apiConfirm('/api/admin/games/' + g.id + '/state', { active: !g.active }).then(function (r) { if (result(r)) load(); }); } }, g.active ? '끄기' : '켜기'), ' ',
            h('button', { onclick: function () { editGame(g); } }, '수정'), ' ',
            h('button', { onclick: function () { previewGame(g); } }, '테스트 플레이'), ' ',
            h('button', { title: '관리자가 바꿔 둔 난이도 값을 지우고 게임의 새 기본 난이도를 씁니다', onclick: function () {
              if (!confirm('[' + g.name + '] 에 새 기본 난이도를 적용할까요?' + (g.has_custom_settings ? '\n(관리자가 바꿔 둔 난이도 값은 지워집니다)' : ''))) return;
              apiConfirm('/api/admin/games/' + g.id + '/reset_settings', {}).then(function (r) { if (result(r)) load(); });
            } }, '난이도 기본값 적용'), g.has_custom_settings ? h('span', { cls: 'tag warn' }, '난이도 수정됨') : null, ' ',
            h('button', { onclick: function () { if (confirm('보관하면 학생 화면에서 사라집니다. 이미 받은 별·코인·기록은 유지됩니다. 보관할까요?')) apiConfirm('/api/admin/games/' + g.id + '/state', { archived: true }).then(function (r) { if (result(r)) load(); }); } }, '보관')]));
    }
    function previewGame(g) {
      modal([h('h3', {}, '테스트 플레이: ' + g.name), h('p', { cls: 'muted' }, '관리자 테스트 플레이 결과는 기록·랭킹·코인에 반영되지 않습니다. 스마트폰 화면 크기로 보려면 새 창 크기를 줄이거나 휴대폰에서 관리자 로그인 후 여세요.'),
        h('div', { cls: 'row' }, data.difficulties.map(function (d) { return h('a', { cls: 'btn primary', href: '/play/' + g.id + '?preview=1&difficulty=' + d.key, target: '_blank' }, d.label); })),
        h('p', {}, h('button', { onclick: closeModal }, '닫기'))]);
    }
    function editGame(g) {
      var mod = mods.filter(function (m) { return m.module === g.module; })[0];
      var f = {
        name: limited('표시 이름', g.name, 30), description: limited('게임 설명', g.description, 300, true),
        howto: limited('조작 방법 안내 (터치 기준)', g.howto, 300, true), hint: limited('설치 장소 힌트(지도에 표시)', g.hint, 60),
        icon: limited('대표 아이콘(이모지)', g.icon_emoji, 8)
      };
      var modSel = h('select', {}, mods.map(function (m) { return h('option', { value: m.module }, m.title + ' [' + m.module + ']' + (m.valid ? '' : ' (사용 불가)')); }));
      modSel.value = g.module;
      var coins = g.coins_by_stars.slice(1).map(function (c) { return h('input', { type: 'number', min: 0, value: c, style: 'width:80px' }); });
      var rl = h('input', { type: 'number', min: 0, value: g.reward_limit, style: 'width:80px' });
      var sl = h('input', { type: 'checkbox', checked: !!g.stop_at_limit });
      var ms = h('select', {}, [0, 1, 2, 3].map(function (x) { return h('option', { value: x }, x === 0 ? '결과 제출만 하면 완료' : '별 ' + x + '개 이상'); })); ms.value = g.min_stars_complete;
      var mc = h('input', { type: 'number', min: 0, value: g.max_concurrent, style: 'width:80px' });
      var mx = h('input', { type: 'number', min: 0, max: 100, step: 1, value: g.map_x === null ? '' : g.map_x, style: 'width:70px', placeholder: '자동' });
      var my = h('input', { type: 'number', min: 0, max: 100, step: 1, value: g.map_y === null ? '' : g.map_y, style: 'width:70px', placeholder: '자동' });
      // 난이도별 설정값 표(모듈 manifest 의 settings_schema 로 자동 생성)
      var setInputs = {};
      var schema = mod ? mod.settings_schema : {};
      var st = h('tbody');
      Object.keys(schema).forEach(function (key) {
        var spec = schema[key];
        var tr = h('tr', {}, h('td', {}, spec.label || key, h('div', { cls: 'small muted' }, key + ' (' + (spec.min !== undefined ? spec.min : '') + '~' + (spec.max !== undefined ? spec.max : '') + ')')));
        data.difficulties.forEach(function (d) {
          var cur = (g.settings[d.key] || {})[key];
          var eff = (g.effective_settings[d.key] || {})[key];
          var inp = h('input', { type: 'number', step: spec.type === 'float' ? '0.1' : '1', min: spec.min, max: spec.max, value: cur !== undefined ? cur : '', placeholder: eff !== undefined ? String(eff) : '', style: 'width:90px' });
          setInputs[d.key + '|' + key] = inp;
          tr.appendChild(h('td', {}, inp));
        });
        st.appendChild(tr);
      });
      // 그림 설명 카드 편집 (2~4장, 그림·동작·문구 14자·피할 것)
      var GEST = [['', '(손가락 없음)'], ['tap', '콕 누르기'], ['drag-x', '좌우로 밀기'], ['swipe', '쓸어 넘기기(상하좌우)'], ['swipe-left', '왼쪽으로 쓸기'], ['swipe-right', '오른쪽으로 쓸기'],
        ['swipe-up', '위로 쓸기'], ['swipe-down', '아래로 쓸기'], ['drag', '끌어다 놓기'], ['type', '키보드 입력']];
      var cardBody = h('tbody');
      function cardRow(c) {
        var ic = h('input', { type: 'text', value: c.icon || '', maxlength: 8, style: 'width:60px;font-size:20px;text-align:center' });
        var gs = h('select', {}, GEST.map(function (x) { return h('option', { value: x[0] }, x[1]); })); gs.value = c.gesture || '';
        var tx = limited('', c.text || '', 14);
        var txRu = limited('Русский ', c.text_ru || '', 30), txZh = limited('中文 ', c.text_zh || '', 30);   // v3.4 도움말 번역(선택)
        txRu.el.className = txZh.el.className = 'card-trans';
        var bd = h('input', { type: 'checkbox', checked: !!c.bad });
        var tr = h('tr', {}, h('td', {}, ic), h('td', {}, gs), h('td', {}, tx.el, txRu.el, txZh.el), h('td', {}, h('label', {}, bd, ' 피할 것')),
          h('td', {}, h('button', { onclick: function () { if (cardBody.children.length <= 2) { alert('카드는 2장 이상이어야 합니다.'); return; } tr.remove(); } }, '삭제')));
        tr._get = function () { var o = { icon: ic.value.trim(), text: tx.input.value.trim() }; if (gs.value) o.gesture = gs.value; if (bd.checked) o.bad = true;
          if (txRu.input.value.trim()) o.text_ru = txRu.input.value.trim(); if (txZh.input.value.trim()) o.text_zh = txZh.input.value.trim(); return o; };
        return tr;
      }
      (g.howto_cards || []).forEach(function (c) { cardBody.appendChild(cardRow(c)); });
      function cardsNow() { return Array.prototype.map.call(cardBody.children, function (tr) { return tr._get(); }); }
      var cardsOrig = JSON.stringify(g.howto_cards || []);
      function save() {
        var settingsData = {};
        data.difficulties.forEach(function (d) {
          settingsData[d.key] = {};
          Object.keys(schema).forEach(function (key) { var v = setInputs[d.key + '|' + key].value; if (v !== '') settingsData[d.key][key] = +v; });
        });
        var bodyData = {
          name: f.name.input.value, description: f.description.input.value, howto: f.howto.input.value, hint: f.hint.input.value,
          icon_emoji: f.icon.input.value, coins_by_stars: [0].concat(coins.map(function (c) { return +c.value; })),
          reward_limit: +rl.value, stop_at_limit: sl.checked, min_stars_complete: +ms.value, max_concurrent: +mc.value, map_x: mx.value, map_y: my.value
        };
        if (modSel.value !== g.module) {
          if (!confirm('게임 모듈을 교체하면 이 게임(ID ' + g.id + ')에 연결된 NFC 태그는 그대로 두고 새 모듈이 실행됩니다. 난이도 값은 새 모듈 기본값으로 바뀝니다. 계속할까요?')) return;
          bodyData.module = modSel.value;
        } else {
          var origSet = {};
          data.difficulties.forEach(function (d) { origSet[d.key] = {}; Object.keys(schema).forEach(function (k) { var v = (g.settings[d.key] || {})[k]; if (v !== undefined) origSet[d.key][k] = +v; }); });
          if (JSON.stringify(origSet) !== JSON.stringify(settingsData)) bodyData.settings = settingsData;   // 바뀐 경우에만(불필요한 확인 창 방지)
        }
        if (JSON.stringify(cardsNow()) !== cardsOrig) bodyData.howto_cards = cardsNow();
        apiConfirm('/api/admin/games/' + g.id, bodyData).then(function (r) { if (result(r)) { closeModal(); load(); } });
      }
      modal([
        h('h3', {}, '게임 수정 — ID: ' + g.id + ' (고유 ID 는 바꿀 수 없습니다)'),
        h('div', { cls: 'form-grid' }, f.name.el, f.icon.el, f.hint.el, h('label', {}, '사용할 게임 모듈 (교체 가능)', modSel)),
        h('div', { cls: 'form-grid' }, f.description.el, f.howto.el),
        h('div', { cls: 'row' }, h('b', {}, '아이콘 이미지: '), g.icon_url ? h('img', { src: g.icon_url, cls: 'logo-thumb' }) : h('span', { cls: 'muted' }, '없음(이모지 사용)'),
          fileBtn('업로드', IMG_ACCEPT, function (file) { upload('/api/admin/games/' + g.id + '/image/icon', file).then(function (r) { if (result(r)) { closeModal(); load(); } }); }),
          g.icon_url ? h('button', { onclick: function () { upload('/api/admin/games/' + g.id + '/image/icon', null, { remove: '1' }).then(function (r) { if (result(r)) { closeModal(); load(); } }); } }, '삭제') : null),
        h('h3', {}, '그림 설명 카드 (학생 소개 화면) ' + (g.howto_cards_custom ? '— 관리자 수정값 사용 중' : '— 게임 기본값')),
        h('p', { cls: 'small muted' }, '카드 2~4장. 그림은 이모지 1개, 문구는 14자 이내. 동작을 고르면 카드에 손가락 시범이 반복되고, 첫 번째 동작 카드는 게임 시작 직후 2.5초 동안 화면 위에 보입니다.'),
        h('p', { cls: 'small muted' }, '🌐 도움말 번역(선택, 각 30자 이내): 학생이 도움말 언어를 Русский·中文 으로 고르면 한국어 아래에 작은 글씨로 보입니다. 비우면 한국어만 보입니다. ⚠️ 원어민 교사 검수 필요.'),
        h('table', {}, h('thead', {}, h('tr', {}, ['그림', '손가락 동작', '문구(14자) · Русский/中文(30자)', '', ''].map(function (x) { return h('th', {}, x); }))), cardBody),
        h('div', { cls: 'row' }, h('button', { onclick: function () { if (cardBody.children.length >= 4) { alert('카드는 4장까지입니다.'); return; } cardBody.appendChild(cardRow({ icon: '⭐', text: '' })); } }, '+ 카드 추가'),
          h('button', { onclick: function () {
            if (!confirm('그림 설명 카드를 게임 기본값으로 되돌릴까요?')) return;
            api('POST', '/api/admin/games/' + g.id, { howto_cards: null }).then(function (r) { if (result(r, '카드를 기본값으로 되돌렸습니다.')) { closeModal(); load(); } });
          } }, '기본값으로')),
        h('h3', {}, '보상'),
        h('div', { cls: 'row' }, '별 1개 ', coins[0], ' 별 2개 ', coins[1], ' 별 3개 ', coins[2], ' 코인 · 보상 가능 횟수(학생당, 0=무제한) ', rl, h('label', {}, sl, ' 횟수를 다 쓰면 더 못 하게'), ' · 완료 기준 ', ms),
        h('h3', {}, '운영'),
        h('div', { cls: 'row' }, '동시 접속 제한(0=없음) ', mc, ' · 지도 위치 X% ', mx, ' Y% ', my, h('span', { cls: 'small muted' }, '(모든 게임에 위치를 넣으면 그 위치에, 아니면 자동 배치)')),
        h('h3', {}, '난이도별 설정 (빈칸 = 모듈 기본값, 회색 글자)'),
        h('div', { cls: 'tbl-wrap' }, h('table', {}, h('thead', {}, h('tr', {}, h('th', {}, '항목'), data.difficulties.map(function (d) { return h('th', {}, d.label); }))), st)),
        h('p', { cls: 'small muted' }, '별 기준(star1~3)은 점수 기준입니다. 결과 검증 규칙(최대 점수·최소 시간)은 모듈이 정합니다.'),
        h('div', { cls: 'row' }, h('button', { cls: 'primary', onclick: save }, '저장'), h('button', { onclick: closeModal }, '취소'))
      ]);
    }
    load();
  }

  /* ================= NFC 태그 관리 ================= */
  function tags() {
    var box = h('div');
    main.appendChild(h('h2', {}, 'NFC 태그 관리'));
    main.appendChild(h('div', { cls: 'note' },
      'NFC 태그에는 "서버 주소/t/태그코드" 형태의 URL만 기록합니다(NDEF URI 레코드, NTAG215 권장). 게임 이름·협찬 정보는 넣지 않으므로 게임 교체·협찬 변경 시 태그를 다시 기록할 필요가 없습니다. ',
      h('b', {}, '서버 주소(IP·포트)가 바뀌면 태그를 다시 기록해야 합니다. '),
      '이 프로그램은 태그에 직접 기록하지 않습니다 — URL을 복사해 NFC 기록 앱(예: 스마트폰의 NFC Tools 등)으로 기록하세요. 자세한 방법은 docs/NFC_태그_기록_방법_설명서.md 를 보세요.'));
    if (window.XTagSetup) XTagSetup.tagsPanel(main, every);   // v3.8 📱 휴대폰으로 태그 등록하기 (admin_tagsetup.js)
    main.appendChild(box);
    if (window.XTreasure) XTreasure.tagsPanel(main);   // v3.7 숨은 보물 태그 설정 (admin_treasure.js)
    var data = null, gamesList = [];
    function load() {
      Promise.all([api('GET', '/api/admin/tags'), api('GET', '/api/admin/games')]).then(function (r) { data = r[0]; gamesList = r[1].games.filter(function (g) { return !g.archived; }); render(); });
    }
    function render() {
      box.textContent = '';
      add(box, h('div', { cls: 'panel row' }, '현재 기준 주소: ', h('code', {}, data.base_url),
        h('a', { cls: 'btn', href: '/admin/print/tags', target: '_blank' }, '태그 안내 카드·QR 인쇄'),
        h('a', { cls: 'btn', href: '/api/admin/tags/urls.csv' }, 'URL 목록 CSV'),
        h('button', { onclick: function () { copy(data.tags.map(function (t) { return t.code + '\t' + t.url; }).join('\n')); } }, '전체 URL 복사'),
        data.qr_enabled ? null : h('span', { cls: 'tag warn' }, 'QR 대체 접속 꺼짐(설정에서 변경)')));
      if (document.documentElement.getAttribute('data-cloud') === 'on') add(box, h('div', { cls: 'note', id: 'cloud-tag-note' }, h('b', {}, '🌐 태그에 이 사이트 주소(' + data.base_url + ')를 써야 어느 Wi-Fi·모바일 데이터에서나 열립니다. '),
        '예전에 학원 컴퓨터 주소(http://192.168… 처럼 숫자로 된 주소)를 쓴 태그는 그 Wi-Fi 에서만 열리니 한 번 다시 써 주세요.'));
      var newCnt = data.tags.filter(function (t) { return t.kind === 'NEW'; }).length;
      if (newCnt) add(box, h('div', { cls: 'note red' }, '📱 관리자 휴대폰에서 등록한 미지정 카드가 ' + newCnt + '장 있습니다. 아래 표에서 종류와 게임을 고르고 "저장"하세요. (카드를 다시 쓸 필요 없음)'));
      add(box, h('div', { cls: 'note' }, '새 카드는 관리자 휴대폰(/teacher) > 카드 등록 에서 만들 수 있습니다. "기록 확인됨(시각)"은 등록 도우미 휴대폰 또는 관리자 휴대폰으로 태그를 실제로 찍어 정상적으로 읽힌 시각입니다.'));
      var code = h('input', { type: 'text', placeholder: '예: GAME11', maxlength: 24, style: 'width:110px' });
      var nm = h('input', { type: 'text', placeholder: '태그 이름', maxlength: 30 });
      var kind = h('select', {}, h('option', { value: 'GAME' }, '게임'), h('option', { value: 'REAL' }, '현실 게임'), h('option', { value: 'JOIN' }, '회원가입'), h('option', { value: 'SHOP' }, '상점'));
      var gsel = gameSelect(null);
      var gslot = h('span', {}, gsel);
      kind.onchange = function () { gsel = kind.value === 'REAL' ? realSelect(null) : gameSelect(null); gslot.textContent = ''; gslot.appendChild(gsel); };
      add(box, h('div', { cls: 'panel row' }, h('b', {}, '태그 추가: '), code, nm, kind, gslot,
        h('button', { cls: 'primary', onclick: function () { api('POST', '/api/admin/tags', { code: code.value, name: nm.value, kind: kind.value, game_id: gsel.value || null }).then(function (r) { if (result(r)) load(); }); } }, '추가')));
      var tb = h('tbody');
      data.tags.forEach(function (t) {
        var loc = h('input', { type: 'text', value: t.location, maxlength: 60, style: 'width:130px', placeholder: '설치 장소' });
        var plan = h('input', { type: 'text', value: t.planned_location || '', maxlength: 60, style: 'width:130px', placeholder: '놓을 장소(미리)', cls: 'tag-plan', title: 'NFC 등록 담당 [📍 여기서 쓰기]에서 이 장소의 태그로 보여요' });   // v4.6.5
        var nmI = h('input', { type: 'text', value: t.name, maxlength: 30, style: 'width:130px' });
        var gs, ks = null;
        if (t.kind === 'NEW') {   // 미지정 카드: 종류 + 연결 대상 지정
          ks = h('select', {}, h('option', { value: 'GAME' }, '미니게임'), h('option', { value: 'REAL' }, '현실 게임'), h('option', { value: 'JOIN' }, '회원가입'), h('option', { value: 'SHOP' }, '선물 상점'));
          gs = gameSelect(null);
          var slot = h('span', {}, gs);
          ks.onchange = function () { gs = ks.value === 'GAME' ? gameSelect(null) : ks.value === 'REAL' ? realSelect(null) : h('span', { cls: 'muted' }, ''); slot.textContent = ''; slot.appendChild(gs); };
          gs = { _slot: slot, get value() { return slot.firstChild && slot.firstChild.value; } };
        } else gs = t.kind === 'GAME' ? gameSelect(t.game_id) : t.kind === 'REAL' ? realSelect(t.game_id) : h('span', { cls: 'muted' }, t.kind === 'JOIN' ? '회원가입 페이지' : t.kind === 'STATION' ? '🎲 현장 게임: ' + (t.game_name || '연결 안 됨') + ' (현장 게임 관리에서 변경)' : t.kind === 'TREASURE' ? '🎁 숨은 보물 (아래 "숨은 보물 태그"에서 설정)' : '선물 상점');
        tb.appendChild(h('tr', {},
          h('td', {}, h('b', {}, t.code), h('div', { cls: 'small muted' }, t.kind)),
          h('td', {}, nmI), h('td', {}, t.kind === 'NEW' ? [h('div', { cls: 'tag warn' }, '미지정 카드 — 지정하세요'), ks, ' ', gs._slot] : gs, t.kind === 'GAME' && t.game_id && !t.game_active ? h('div', { cls: 'tag warn' }, '연결 게임 비활성') : null,
            t.kind === 'REAL' ? h('div', { cls: 'small muted' }, '선생님 휴대폰으로 찍으면 타이머 시작' + (t.game_active ? '' : ' (타이머 없음)')) : null),
          h('td', {}, loc, h('div', { cls: 'small muted' }, '놓을 장소'), plan, t.locked ? h('div', { cls: 'tag warn' }, '🔒 잠긴 태그') : null),
          h('td', {}, t.shop_off ? h('span', { cls: 'tag off' }, '꺼짐 (상점 사용 꺼짐)') : h('span', { cls: 'tag ' + (t.active ? 'on' : 'off') }, t.active ? '활성' : '비활성'),
            h('div', {}, h('button', { onclick: function () { api('POST', '/api/admin/tags/' + t.code, { active: !t.active }).then(function (r) { result(r); load(); }); } }, t.active ? '비활성화' : '활성화'))),
          h('td', { cls: 'small', style: 'max-width:260px;word-break:break-all' }, t.url, h('div', {}, h('button', { onclick: function () { copy(t.url); } }, 'URL 복사'))),
          h('td', {}, data.qr_enabled ? [h('img', { cls: 'qr-img', src: '/api/admin/tags/' + t.code + '/qr.png?t=' + Date.now(), alt: 'QR' }), h('div', {}, h('a', { href: '/api/admin/tags/' + t.code + '/qr.png?download=1' }, 'QR 저장'))] : h('span', { cls: 'muted small' }, 'QR 꺼짐')),
          h('td', { cls: 'small ts-verified' }, t.setup_status === 'rewrite' ? h('div', { cls: 'tag warn' }, '⚠️ 주소 변경으로 재기록 필요') : t.verified_at ? h('div', { cls: 'tag on' }, '✅ 기록 확인됨') : h('div', { cls: 'tag' }, '미확인'),
            t.verified_at ? h('div', {}, '(' + fmtT(t.verified_at) + ')') : null, t.verified_at && t.verified_host ? h('div', { cls: 'muted' }, t.verified_host) : null,   // v3.8 기록 확인(시각)
            t.nfc_state_label ? h('div', { cls: 'nfc-state', 'data-nfc-state': t.nfc_state }, '📡 ' + t.nfc_state_label + (t.nfc_off ? ' · 잠시 꺼짐' : '')) : null,   // v4.6.4 NFC 등록 담당
            t.verified_staff ? h('div', { cls: 'nfc-staff' }, '확인: ' + t.verified_staff) : null,
            t.broken_note ? h('div', { cls: 'muted' }, '고장: ' + t.broken_note) : null,
            t.photo ? h('a', { href: t.photo, target: '_blank' }, h('img', { src: t.photo, alt: '설치 사진', style: 'width:64px;height:64px;object-fit:cover;border-radius:6px;display:block' })) : null),
          h('td', { cls: 'small' }, '접속 ' + t.access_count + '회', h('br'), '마지막 ' + fmtT(t.last_access_at), h('br'), '마지막 NFC ' + fmtT(t.last_nfc_at), h('br'), '방문 ' + t.visitors + '명', t.completed !== null ? [h('br'), '완료 ' + t.completed + '명'] : null),
          h('td', {}, h('button', { cls: 'primary', onclick: function () {
            var b = { name: nmI.value, location: loc.value, planned_location: plan.value };
            if (t.kind === 'GAME') b.game_id = gs.value || null;
            if (t.kind === 'REAL') b.game_id = gs.value;
            if (t.kind === 'NEW') { b.kind = ks.value; b.game_id = gs.value || null; if (nmI.value.indexOf('새 카드') === 0) b.name = ''; }
            apiConfirm('/api/admin/tags/' + t.code, b).then(function (r) { if (result(r, '저장했습니다. (태그 재기록 필요 없음)')) load(); });
          } }, '저장'),
            h('div', { cls: 'small' }, h('label', {}, h('input', { type: 'checkbox', checked: t.require_token, onchange: function (e) {
              if (e.target.checked && !data.token_in_url && !confirm('토큰 필수를 켜면 URL에 토큰(?k=)이 포함되어야 합니다. 설정 > "태그 URL에 관리용 토큰 포함"도 켜고 태그를 다시 기록해야 합니다. 계속할까요?')) { e.target.checked = false; return; }
              api('POST', '/api/admin/tags/' + t.code, { require_token: e.target.checked }).then(function (r) { result(r); });
            } }), '토큰 필수')))));
      });
      add(box, h('div', { cls: 'panel tbl-wrap' }, h('table', {}, h('thead', {}, h('tr', {}, ['코드', '이름', '연결된 게임', '설치 장소', '상태', 'NFC 기록용 URL', 'QR코드', '기록 확인됨(시각)', '통계', ''].map(function (x) { return h('th', {}, x); }))), tb)));
      add(box, h('div', { cls: 'note' }, '※ 태그 URL 의 토큰은 추측을 어렵게 할 뿐 물리적 NFC 인증이 아닙니다. URL 은 복사·공유될 수 있어 실제로 태그를 대었는지(또는 QR 로 접속했는지) 서버는 구분할 수 없습니다. 위치 방문을 엄격히 확인하려면 교사 확인 등 별도 절차가 필요합니다.'));
    }
    function realSelect(val) {
      var s = h('select', {}, (data.activities || []).map(function (a) { return h('option', { value: a.id }, '⏱ ' + a.name + (a.timer ? '' : ' (타이머 없음)')); }));
      if (val) s.value = val; return s;
    }
    function gameSelect(val) {
      var s = h('select', {}, h('option', { value: '' }, '(연결 없음)'), gamesList.map(function (g) { return h('option', { value: g.id }, g.name + (g.active ? '' : ' (비활성)')); }));
      s.value = val || ''; return s;
    }
    load();
  }

  /* ================= 상품 ================= */
  function products() {
    var box = h('div');
    main.appendChild(h('h2', {}, '선물 상품 관리'));
    main.appendChild(box);
    var data = null;
    function load() { api('GET', '/api/admin/products').then(function (d) { data = d; render(); }); }
    function render() {
      box.textContent = '';
      add(box, h('div', { cls: 'panel row' }, h('button', { cls: 'primary', onclick: function () { editProduct(null); } }, '+ 상품 등록')));
      var tb = h('tbody');
      data.products.forEach(function (p) {
        tb.appendChild(h('tr', {},
          h('td', {}, p.image ? h('img', { src: p.image, cls: 'logo-thumb' }) : '🎁'),
          h('td', {}, h('b', {}, p.name), p.active ? null : h('span', { cls: 'tag off' }, '비활성')),
          h('td', { cls: 'num' }, String(p.price)), h('td', { cls: 'num' }, String(p.stock)), h('td', { cls: 'num' }, String(p.reserved)),
          h('td', { cls: 'num' }, String(p.stock - p.reserved)), h('td', { cls: 'num' }, String(p.approved)),
          h('td', { cls: 'num' }, p.per_student_limit ? String(p.per_student_limit) : '무제한'),
          h('td', {}, p.sponsor_name ? [p.sponsor_name, p.show_sponsor ? h('span', { cls: 'tag on' }, '표시') : h('span', { cls: 'tag' }, '숨김'), p.sponsor_visible ? null : h('span', { cls: 'tag warn' }, '협찬사 비활성')] : h('span', { cls: 'muted' }, '-')),
          h('td', {}, h('button', { onclick: function () { editProduct(p); } }, '수정'), ' ',
            h('button', { onclick: function () { api('POST', '/api/admin/products/' + p.id, { active: !p.active }).then(function (r) { result(r); load(); }); } }, p.active ? '비활성화' : '활성화'))));
      });
      add(box, h('div', { cls: 'panel tbl-wrap' }, h('table', {}, h('thead', {}, h('tr', {}, ['사진', '상품명', '교환 가격', '실제 재고', '예약 재고', '신청 가능', '승인 누계', '1인 제한', '협찬', ''].map(function (x) { return h('th', {}, x); }))), tb)));
    }
    function editProduct(p) {
      p = p || { name: '', description: '', price: 50, stock: 10, per_student_limit: 1, active: true, sponsor_id: null, show_sponsor: false, sort_order: 0 };
      var name = limited('상품명', p.name, 30), desc = limited('설명(선택)', p.description, 200, true);
      var price = h('input', { type: 'number', min: 0, value: p.price }), stock = h('input', { type: 'number', min: 0, value: p.stock });
      var lim = h('input', { type: 'number', min: 0, value: p.per_student_limit }), order = h('input', { type: 'number', value: p.sort_order });
      var sp = h('select', {}, h('option', { value: '' }, '(협찬 연결 없음)'), data.sponsors.filter(function (s) { return !s.archived || s.id === p.sponsor_id; }).map(function (s) { return h('option', { value: s.id }, s.name + (s.active ? '' : ' (비활성)')); }));
      sp.value = p.sponsor_id || '';
      var show = h('input', { type: 'checkbox', checked: p.show_sponsor });
      var file = h('input', { type: 'file', accept: IMG_ACCEPT });
      modal([h('h3', {}, p.id ? '상품 수정' : '상품 등록'),
        h('div', { cls: 'form-grid' }, name.el, h('label', {}, '교환 가격(코인)', price), h('label', {}, '재고', stock), h('label', {}, '학생별 교환 수량 제한 (0=무제한)', lim),
          h('label', {}, '표시 순서', order), h('label', {}, '상품 사진 (PNG·JPG·WebP, 5MB 이하)', file), h('label', {}, '협찬사 연결(선택)', sp),
          h('label', {}, h('span', {}, show, ' 상품 카드에 "OO 협찬" 표시'))),
        desc.el,
        h('p', { cls: 'small muted' }, '협찬 연결은 교환 가격·재고·교사 승인 정책에 영향을 주지 않습니다.'),
        h('div', { cls: 'row' }, h('button', { cls: 'primary', onclick: function () {
          var fd = new FormData();
          fd.append('name', name.input.value); fd.append('description', desc.input.value); fd.append('price', price.value); fd.append('stock', stock.value);
          fd.append('per_student_limit', lim.value); fd.append('sort_order', order.value); fd.append('sponsor_id', sp.value); fd.append('show_sponsor', show.checked ? '1' : '0');
          if (file.files[0]) fd.append('file', file.files[0]);
          api('POST', p.id ? '/api/admin/products/' + p.id : '/api/admin/products', fd, true).then(function (r) { if (result(r)) { closeModal(); load(); } });
        } }, '저장'), h('button', { onclick: closeModal }, '취소'))]);
    }
    load();
  }

  /* ================= 협찬·홍보 관리 ================= */
  function promoTab() {
    var box = h('div');
    main.appendChild(h('h2', {}, '협찬·홍보 관리'));
    main.appendChild(h('div', { cls: 'note' }, '협찬사가 0곳인 상태가 정상 기본 상태입니다. 여기서 저장하면 코드 수정·재빌드·서버 재시작 없이 학생 화면(새로고침·다음 화면 이동 시)과 인쇄물에 반영됩니다. 협찬 내용이 바뀌어도 NFC 태그는 다시 기록할 필요가 없고, 인쇄물만 다시 출력하면 됩니다. 게임 플레이 화면에는 홍보가 표시되지 않습니다.'));
    main.appendChild(box);
    var data = null;
    function load() { api('GET', '/api/admin/promo').then(function (d) { data = d; render(); }); }
    function render() {
      box.textContent = '';
      var st = data.settings;
      /* 전체 홍보 일괄 끄기 */
      add(box, h('div', { cls: 'panel row' },
        h('button', { cls: 'big-switch ' + (st.promo_global_off ? 'primary' : 'danger'), onclick: function () {
          if (!st.promo_global_off && !confirm('모든 학생 화면과 인쇄물의 홍보를 즉시 숨길까요?')) return;
          api('POST', '/api/admin/promo/settings', { promo_global_off: !st.promo_global_off }).then(function (r) { result(r); load(); });
        } }, st.promo_global_off ? '▶ 전체 홍보 다시 켜기' : '■ 전체 홍보 일괄 끄기'),
        st.promo_global_off ? h('span', { cls: 'tag off' }, '현재 모든 홍보가 숨겨져 있습니다') : h('span', { cls: 'tag on' }, '홍보 표시 중'),
        h('span', { cls: 'sp' }),
        h('a', { cls: 'btn', href: '/api/admin/promo/export.zip' }, '설정 전체 내보내기(zip)'),
        fileBtn('설정 가져오기(zip)', '.zip,application/zip', function (file) {
          if (!confirm('가져오면 현재 협찬사는 삭제하지 않고 "보관" 처리되며, 파일의 협찬사·문구·로고·슬롯 설정이 적용됩니다. 계속할까요?')) return;
          upload('/api/admin/promo/import', file).then(function (r) { if (result(r)) load(); });
        })));
      /* 기본 표시 방식 + 행사 기본 정보 */
      var modeSel = h('select', {}, Object.keys(data.default_modes).map(function (k) { return h('option', { value: k }, data.default_modes[k]); }));
      modeSel.value = st.promo_default_mode;
      var L = data.limits;
      var fEv = limited('행사명', st.event_name, L.event_name), fHost = limited('주최 표시 문구', st.host_text, L.host_text),
        fOrg = limited('주관·후원 표시 문구', st.organizer_text, L.organizer_text), fAcN = limited('학원 이름', st.academy_name, L.academy_name),
        fAcT = limited('학원 소개 문구', st.academy_text, L.academy_text), fRec = limited('협찬사 모집 안내 문구', st.recruit_text, L.recruit_text),
        fCel = limited('행사 축하 문구', st.celebrate_text, L.celebrate_text);
      var statsOn = h('input', { type: 'checkbox', checked: st.promo_stats_enabled });
      function logoCtl(which, url, label) {
        return h('div', { cls: 'row' }, h('b', {}, label + ': '), url ? h('img', { src: url, cls: 'logo-thumb' }) : h('span', { cls: 'muted' }, '없음'),
          fileBtn('업로드', IMG_ACCEPT, function (file) { upload('/api/admin/promo/settings/logo/' + which, file).then(function (r) { if (result(r)) load(); }); }),
          url ? h('button', { onclick: function () { upload('/api/admin/promo/settings/logo/' + which, null, { remove: '1' }).then(function (r) { if (result(r)) load(); }); } }, '삭제') : null);
      }
      add(box, h('div', { cls: 'panel' }, h('h3', {}, '협찬사가 없을 때 기본 표시 방식 · 행사 기본 정보'),
        h('div', { cls: 'row' }, '활성 협찬사가 없는 홍보 위치에는: ', modeSel, h('span', { cls: 'small muted' }, '(내용이 비어 있으면 자동으로 숨김 — 빈 상자나 깨진 이미지는 나오지 않습니다)')),
        h('div', { cls: 'form-grid' }, fEv.el, fHost.el, fOrg.el, fAcN.el, fAcT.el, fRec.el, fCel.el),
        logoCtl('host', st.host_logo_url, '주최 로고'), logoCtl('organizer', st.organizer_logo_url, '주관·후원 로고'), logoCtl('academy', st.academy_logo_url, '학원 로고'),
        h('p', {}, h('label', {}, statsOn, ' 노출 통계 집계(학생 개인별 기록 없이 슬롯·협찬사별 횟수만)')),
        h('button', { cls: 'primary', onclick: function () {
          api('POST', '/api/admin/promo/settings', { promo_default_mode: modeSel.value, event_name: fEv.input.value, host_text: fHost.input.value, organizer_text: fOrg.input.value,
            academy_name: fAcN.input.value, academy_text: fAcT.input.value, recruit_text: fRec.input.value, celebrate_text: fCel.input.value, promo_stats_enabled: statsOn.checked })
            .then(function (r) { if (result(r)) load(); });
        } }, '저장')));
      /* 협찬사 목록 */
      var tb = h('tbody');
      var tierName = {}; data.tiers.forEach(function (t) { tierName[t.id] = t.name; });
      var slotLabel = {}; data.slots.forEach(function (s) { slotLabel[s.key] = s.label; });
      var live = data.sponsors.filter(function (s) { return !s.archived; });
      if (!live.length) tb.appendChild(h('tr', {}, h('td', { colspan: 8, cls: 'muted' }, '등록된 협찬사가 없습니다. (정상 기본 상태)')));
      live.forEach(function (s) { tb.appendChild(sponsorRow(s, tierName, slotLabel)); });
      add(box, h('div', { cls: 'panel tbl-wrap' }, h('div', { cls: 'row' }, h('h3', {}, '협찬사'), h('button', { cls: 'primary', onclick: function () { editSponsor(null); } }, '+ 협찬사 추가'),
        h('span', { cls: 'small muted' }, '⠿ 를 끌어 노출 순서 변경. 삭제 대신 보관합니다.')),
        h('table', {}, h('thead', {}, h('tr', {}, ['', '로고(밝은/어두운 배경)', '이름', '등급', '노출 위치', '기간', '상태', '관리'].map(function (x) { return h('th', {}, x); }))), tb)));
      draggableRows(tb, function (ids) { api('POST', '/api/admin/promo/sponsors/order', { ids: ids.filter(Boolean) }).then(function (r) { result(r, '노출 순서를 저장했습니다.'); }); });
      var arch = data.sponsors.filter(function (s) { return s.archived; });
      if (arch.length) {
        var at = h('tbody'); arch.forEach(function (s) { at.appendChild(sponsorRow(s, tierName, slotLabel)); });
        add(box, h('details', { cls: 'panel' }, h('summary', {}, '보관된 협찬사 (' + arch.length + ')'), h('table', {}, at)));
      }
      /* 등급 */
      var tierBox = h('div', { cls: 'row' });
      var tierInputs = data.tiers.map(function (t) {
        var i = h('input', { type: 'text', value: t.name, maxlength: 20, style: 'width:120px' }); var a = h('input', { type: 'checkbox', checked: !!t.archived });
        tierBox.appendChild(h('span', { cls: 'tag' }, i, h('label', { cls: 'small' }, a, '숨김')));
        return { id: t.id, i: i, a: a };
      });
      var newTier = h('input', { type: 'text', placeholder: '새 등급 이름', maxlength: 20, style: 'width:120px' });
      add(box, h('div', { cls: 'panel' }, h('h3', {}, '협찬 등급 (명칭·개수 수정 가능)'), tierBox, h('div', { cls: 'row' }, newTier,
        h('button', { cls: 'primary', onclick: function () {
          var list = tierInputs.map(function (t) { return { id: t.id, name: t.i.value, archived: t.a.checked }; });
          if (newTier.value) list.push({ name: newTier.value });
          api('POST', '/api/admin/promo/tiers', { tiers: list }).then(function (r) { if (result(r)) load(); });
        } }, '등급 저장'))));
      /* 슬롯 */
      var sb = h('tbody');
      data.slots.forEach(function (s) {
        var en = h('input', { type: 'checkbox', checked: !!s.enabled }), mx = h('input', { type: 'number', min: 1, max: 20, value: s.max_items, style: 'width:60px' });
        var pp = h('input', { type: 'number', min: 1, max: 6, value: s.per_page, style: 'width:60px' }), rs = h('input', { type: 'number', min: 0, max: 120, value: s.rotate_sec, style: 'width:60px' });
        sb.appendChild(h('tr', {}, h('td', {}, s.label, h('div', { cls: 'small muted' }, s.key)), h('td', {}, en), h('td', {}, mx), h('td', {}, pp), h('td', {}, rs),
          h('td', {}, h('button', { onclick: function () { api('POST', '/api/admin/promo/slots/' + s.key, { enabled: en.checked, max_items: +mx.value, per_page: +pp.value, rotate_sec: +rs.value }).then(function (r) { result(r); }); } }, '저장'))));
      });
      add(box, h('div', { cls: 'panel tbl-wrap' }, h('h3', {}, '홍보 노출 위치(슬롯)'), h('p', { cls: 'small muted' }, '슬롯은 고정 크기 상자이며 게임 버튼을 가리지 않습니다. 전면 팝업·자동 소리·외부 링크 이동은 사용하지 않습니다.'),
        h('table', {}, h('thead', {}, h('tr', {}, ['위치', '표시', '최대 표시 개수', '한 번에 보일 개수', '순환 간격(초, 0=순환 안 함)', ''].map(function (x) { return h('th', {}, x); }))), sb)));
      /* 미리보기 */
      var pvWrap = h('div', { cls: 'pv-wrap' });
      [320, 375, 430].forEach(function (w) {
        pvWrap.appendChild(h('div', {}, h('div', { cls: 'small muted' }, w + 'px 화면'), h('div', { cls: 'pv-phone' }, h('iframe', { src: '/static/admin/promo_preview.html?w=' + w, width: w, height: 640, title: w + 'px 미리보기' }))));
      });
      add(box, h('div', { cls: 'panel' }, h('h3', {}, '스마트폰 화면 폭별 미리보기 (저장된 설정 기준, 통계에 집계되지 않음)'),
        h('div', { cls: 'row' }, h('button', { onclick: function () { pvWrap.querySelectorAll('iframe').forEach(function (f) { f.src = f.src; }); } }, '미리보기 새로고침'),
          h('a', { cls: 'btn', href: '/admin/print/tags', target: '_blank' }, '인쇄물 미리보기')), pvWrap));
      /* 변경 이력 / 통계 */
      var hist = h('tbody'), stats = h('tbody');
      add(box, h('div', { cls: 'panel tbl-wrap' }, h('h3', {}, '변경 이력 · 되돌리기'), h('table', {}, hist)));
      add(box, h('div', { cls: 'panel tbl-wrap' }, h('div', { cls: 'row' }, h('h3', {}, '노출 통계(집계)'), h('a', { cls: 'btn', href: '/api/admin/promo/stats.csv' }, 'CSV(Excel) 내보내기')),
        h('p', { cls: 'small muted' }, '학생 화면에 홍보가 제공된 횟수를 슬롯·협찬사별로만 집계합니다. 어떤 학생이 보았는지는 기록하지 않습니다.'), h('table', {}, stats)));
      api('GET', '/api/admin/promo/history').then(function (d) {
        if (!d.history.length) hist.appendChild(h('tr', {}, h('td', { cls: 'muted' }, '이력이 없습니다.')));
        d.history.slice(0, 40).forEach(function (x) {
          hist.appendChild(h('tr', {}, h('td', {}, fmtT(x.at)), h('td', {}, x.summary), h('td', {}, h('button', { onclick: function () {
            if (confirm('"' + x.summary + '" 직후 상태로 되돌릴까요? 그 뒤에 추가된 협찬사는 삭제되지 않고 보관 처리됩니다.')) api('POST', '/api/admin/promo/history/' + x.id + '/restore', {}).then(function (r) { if (result(r)) load(); });
          } }, '이 시점으로 되돌리기'))));
        });
      });
      api('GET', '/api/admin/promo/stats').then(function (d) {
        if (!d.stats.length) stats.appendChild(h('tr', {}, h('td', { cls: 'muted' }, '아직 집계가 없습니다.')));
        d.stats.forEach(function (x) { stats.appendChild(h('tr', {}, h('td', {}, x.slot), h('td', {}, x.sponsor), h('td', { cls: 'num' }, String(x.count)))); });
      });
    }
    function sponsorRow(s, tierName, slotLabel) {
      var period = (s.start_at ? fmtT(s.start_at) : '') + (s.start_at || s.end_at ? ' ~ ' : '항상') + (s.end_at ? fmtT(s.end_at) : '');
      return h('tr', { 'data-id': s.archived ? '' : s.id },
        h('td', { cls: 'drag' }, s.archived ? '' : '⠿'),
        h('td', {}, s.logo_s ? h('div', { cls: 'row' }, h('span', { cls: 'pv-light' }, h('img', { src: s.logo_s, cls: 'logo-thumb', alt: s.alt_text })), h('span', { cls: 'pv-dark' }, h('img', { src: s.logo_s, cls: 'logo-thumb', alt: s.alt_text, style: 'background:none;border:0' }))) : h('span', { cls: 'muted small' }, '로고 없음(이름으로 표시)')),
        h('td', {}, h('b', {}, s.name), s.is_sample ? h('span', { cls: 'tag warn' }, '샘플') : null, h('div', { cls: 'small muted' }, s.short_text)),
        h('td', {}, tierName[s.tier_id] || '-'),
        h('td', { cls: 'small' }, s.slots.map(function (k) { return slotLabel[k] || k; }).join(', ') || h('span', { cls: 'muted' }, '없음')),
        h('td', { cls: 'small' }, period),
        h('td', {}, s.archived ? h('span', { cls: 'tag' }, '보관') : h('span', { cls: 'tag ' + (s.active ? 'on' : 'off') }, s.active ? '활성' : '비활성'), s.active && !s.visible_now && !s.archived ? h('span', { cls: 'tag warn' }, '기간 외') : null),
        h('td', {}, s.archived ? h('button', { onclick: function () { api('POST', '/api/admin/promo/sponsors/' + s.id, { archived: false }).then(function (r) { if (result(r)) load(); }); } }, '보관 해제') :
          [h('button', { cls: s.active ? '' : 'primary', onclick: function () { api('POST', '/api/admin/promo/sponsors/' + s.id, { active: !s.active }).then(function (r) { if (result(r)) load(); }); } }, s.active ? '끄기' : '켜기'), ' ',
          h('button', { onclick: function () { editSponsor(s); } }, '수정'), ' ',
          h('button', { onclick: function () { api('POST', '/api/admin/promo/sponsors/' + s.id + '/duplicate', {}).then(function (r) { if (result(r, '복제했습니다(비활성).')) load(); }); } }, '복제'), ' ',
          h('button', { onclick: function () { if (confirm('보관하면 화면에서 사라집니다. 연결된 상품·재고·교환 기록은 그대로 유지됩니다.')) api('POST', '/api/admin/promo/sponsors/' + s.id, { archived: true }).then(function (r) { if (result(r)) load(); }); } }, '보관')]));
    }
    function editSponsor(s) {
      var L = data.limits;
      s = s || { name: '', memo: '', alt_text: '', short_text: '', long_text: '', show_name: true, tier_id: null, slots: [], active: false, start_at: null, end_at: null, website: '', products: [] };
      var f = { name: limited('협찬사 이름 (화면 표시용)', s.name, L.name), alt: limited('로고 대체 텍스트 (이미지를 못 불러올 때)', s.alt_text, L.alt_text),
        short: limited('짧은 홍보 문구 (한 줄)', s.short_text, L.short_text), long: limited('긴 홍보 문구 (상세용)', s.long_text, L.long_text, true),
        memo: limited('내부 메모 (학생 화면에 표시 안 됨)', s.memo, L.memo, true), web: limited('웹사이트 (선택, 학생 화면에서는 기본 링크 비활성)', s.website, L.website) };
      var tier = h('select', {}, h('option', { value: '' }, '(등급 없음)'), data.tiers.filter(function (t) { return !t.archived || t.id === s.tier_id; }).map(function (t) { return h('option', { value: t.id }, t.name); }));
      tier.value = s.tier_id || '';
      var showName = h('input', { type: 'checkbox', checked: s.show_name });
      var active = h('input', { type: 'checkbox', checked: s.active });
      var start = h('input', { type: 'datetime-local', value: toLocalInput(s.start_at) }), end = h('input', { type: 'datetime-local', value: toLocalInput(s.end_at) });
      var slotChecks = data.slots.map(function (sl) { var c = h('input', { type: 'checkbox', checked: s.slots.indexOf(sl.key) >= 0 }); return { key: sl.key, c: c, el: h('label', { style: 'display:inline-flex;gap:4px;margin:3px 10px 3px 0;font-weight:normal' }, c, sl.label + (sl.enabled ? '' : ' (슬롯 꺼짐)')) }; });
      var linked = (s.products || []).map(function (p) { return p.id; });
      var prodChecks = data.products.map(function (p) { var c = h('input', { type: 'checkbox', checked: linked.indexOf(p.id) >= 0 }); return { id: p.id, c: c, el: h('label', { style: 'display:inline-flex;gap:4px;margin:3px 10px 3px 0;font-weight:normal' }, c, p.name) }; });
      var logoBox = h('div', { cls: 'row' });
      function drawLogo(url) {
        logoBox.textContent = '';
        if (url) add(logoBox, [h('span', { cls: 'pv-light' }, h('img', { src: url, style: 'max-height:56px;max-width:220px;object-fit:contain' })), h('span', { cls: 'pv-dark' }, h('img', { src: url, style: 'max-height:56px;max-width:220px;object-fit:contain' }))]);
        else add(logoBox, h('span', { cls: 'muted' }, '로고 없음 — 이름이 글자로 표시됩니다.'));
      }
      drawLogo(s.logo_s);
      function payload() {
        return { name: f.name.input.value, alt_text: f.alt.input.value, short_text: f.short.input.value, long_text: f.long.input.value, memo: f.memo.input.value,
          website: f.web.input.value, tier_id: tier.value || null, show_name: showName.checked, active: active.checked,
          start_at: fromLocalInput(start.value), end_at: fromLocalInput(end.value),
          slots: slotChecks.filter(function (x) { return x.c.checked; }).map(function (x) { return x.key; }),
          product_ids: prodChecks.filter(function (x) { return x.c.checked; }).map(function (x) { return x.id; }) };
      }
      var logoInput = h('input', { type: 'file', accept: IMG_ACCEPT });
      modal([h('h3', {}, s.id ? '협찬사 수정' : '협찬사 추가'),
        h('div', { cls: 'form-grid' }, f.name.el, f.alt.el, f.short.el, h('label', {}, '협찬 등급', tier), f.web.el),
        h('div', { cls: 'form-grid' }, f.long.el, f.memo.el),
        h('h3', {}, '로고 (PNG·JPG·WebP, 5MB 이하, SVG 불가, 투명 배경 권장)'), logoBox, h('div', { cls: 'row' }, logoInput, s.id ? h('button', { onclick: function () { if (confirm('로고를 삭제할까요?')) api('POST', '/api/admin/promo/sponsors/' + s.id, { remove_logo: true }).then(function (r) { if (result(r)) { drawLogo(null); load(); } }); } }, '로고 삭제') : null),
        h('p', {}, h('label', {}, showName, ' 로고 옆에 이름도 표시'), '　', h('label', {}, active, ' 활성화')),
        h('h3', {}, '노출 위치 (복수 선택)'), h('div', {}, slotChecks.map(function (x) { return x.el; })),
        h('h3', {}, '노출 기간 (선택, 비우면 항상)'), h('div', { cls: 'row' }, '시작 ', start, ' 종료 ', end),
        h('h3', {}, '연결된 상점 상품 (선택)'), h('div', {}, prodChecks.length ? prodChecks.map(function (x) { return x.el; }) : h('span', { cls: 'muted' }, '등록된 상품이 없습니다.')),
        h('div', { cls: 'row', style: 'margin-top:14px' }, h('button', { cls: 'primary', onclick: function () {
          var p = payload();
          var url = s.id ? '/api/admin/promo/sponsors/' + s.id : '/api/admin/promo/sponsors';
          api('POST', url, p).then(function (r) {
            if (!r.ok) { alert(r.error); return; }
            var sid = s.id || r.id;
            if (logoInput.files[0]) upload('/api/admin/promo/sponsors/' + sid + '/logo', logoInput.files[0]).then(function (r2) { if (result(r2)) { closeModal(); load(); } });
            else { toast('저장했습니다.'); closeModal(); load(); }
          });
        } }, '저장'), h('button', { onclick: closeModal }, '취소'))]);
    }
    load();
  }

  /* 학년 → 단계(lv1~lv6) 구성, 한 단계 쉽게/어렵게 코인 보정 */
  function levelsPanel(box) {
    var panel = h('div', { cls: 'panel' }, h('h3', {}, '학년 · 단계 구성 (초1 ~ 고3, 6단계)'));
    add(box, panel);
    Promise.all([api('GET', '/api/admin/levels'), api('GET', '/api/admin/settings')]).then(function (r) {
      var lv = r[0].levels, groups = r[0].grade_groups, st = r[1].settings;
      var allGrades = [].concat.apply([], groups.map(function (g) { return g.grades; }));
      var rows = h('tbody'), inputs = [];
      lv.forEach(function (x) {
        var nm = h('input', { type: 'text', value: x.name, maxlength: 20, style: 'width:150px' });
        var checks = {};
        var gcell = h('td', {}, allGrades.map(function (g) {
          var c = h('input', { type: 'checkbox', checked: x.grades.indexOf(g) >= 0 }); checks[g] = c;
          return h('label', { style: 'display:inline-flex;gap:2px;margin-right:8px;font-weight:normal' }, c, g);
        }));
        inputs.push({ key: x.key, nm: nm, checks: checks });
        rows.appendChild(h('tr', {}, h('td', {}, h('b', {}, x.key.toUpperCase())), h('td', {}, nm), gcell));
      });
      var down = h('input', { type: 'number', min: 0, max: 200, value: st.level_down_coin_pct, style: 'width:70px' });
      var up = h('input', { type: 'number', min: 0, max: 300, value: st.level_up_coin_pct, style: 'width:70px' });
      var allow = h('input', { type: 'checkbox', checked: st.allow_level_shift !== false });
      var mig = r[0].migration;
      add(panel, [
        h('p', { cls: 'small muted' }, '학생은 가입한 학년의 단계로 게임을 합니다. 단계 이름과 학년 연결을 바꿀 수 있습니다(각 학년은 한 단계에만). 게임별 단계 값은 [미니게임 관리] > 수정에서 바꿉니다.'),
        h('table', {}, h('thead', {}, h('tr', {}, ['단계', '이름', '연결 학년'].map(function (t) { return h('th', {}, t); }))), rows),
        h('p', {}, h('label', {}, allow, ' 학생이 게임마다 "한 단계 쉽게 / 한 단계 어렵게"를 고를 수 있음'),
          ' · 쉽게(lv1 은 보조 모드) 코인 ', down, '% · 어렵게(lv6 은 도전 모드) 코인 ', up, '%'),
        h('p', { cls: 'small muted' }, 'lv1 보조 모드: 제한 시간 +30%, 손가락 시범 다시 표시, 힌트·반짝임 켬. lv6 도전 모드: 제한 시간 −20%, 속도 +15%.'),
        mig ? h('p', { cls: 'small muted' }, '6단계 데이터 옮기기 완료: 게임 설정 ' + mig.games + '개, 학년 확인 필요 학생 ' + mig.flagged_students + '명' + (mig.backup ? ' (백업: ' + mig.backup.split(/[\\/]/).pop() + ')' : '')) : null,
        h('button', { cls: 'primary', onclick: function () {
          var body = inputs.map(function (x) { return { key: x.key, name: x.nm.value, grades: allGrades.filter(function (g) { return x.checks[g].checked; }) }; });
          api('POST', '/api/admin/levels', { levels: body }).then(function (x) {
            if (!result(x)) return;
            api('POST', '/api/admin/settings', { level_down_coin_pct: +down.value, level_up_coin_pct: +up.value, allow_level_shift: allow.checked }).then(function (y) { result(y); });
          });
        } }, '단계 구성 저장')]);
    });
  }

  /* ================= 네트워크·설정 ================= */
  function settings() {
    var box = h('div');
    main.appendChild(h('h2', {}, '네트워크 · 운영 설정'));
    main.appendChild(box);
    Promise.all([api('GET', '/api/admin/settings'), api('GET', '/api/admin/network')]).then(function (r) {
      var s = r[0].settings, n = r[1];
      var mode = h('select', {}, h('option', { value: 'tour' }, 'NFC 미션 투어 모드 (기본: 태그를 찾은 미션만 시작 가능)'), h('option', { value: 'free' }, '자유 게임 모드 (지도에서 바로 시작)'), h('option', { value: 'ordered' }, '지정 순서 미션 모드 (게임 관리의 순서대로)'));
      mode.value = s.mode;
      var qr = h('input', { type: 'checkbox', checked: s.qr_enabled }), tok = h('input', { type: 'checkbox', checked: s.tag_token_in_url });
      var bonus = h('input', { type: 'number', min: 0, value: s.all_complete_bonus });
      var mp = h('input', { type: 'number', min: 30, value: s.max_pause_sec }), su = h('input', { type: 'checkbox', checked: s.allow_signup });
      var rk = h('input', { type: 'checkbox', checked: s.show_ranking_to_students }), rsz = h('input', { type: 'number', min: 5, max: 100, value: s.ranking_size });
      var de = h('input', { type: 'checkbox', checked: s.duel_enabled !== false }), dmb = h('input', { type: 'number', min: 1, max: 1000, value: s.duel_max_bet || 50, style: 'width:80px' }), dts = h('input', { type: 'number', min: 3, max: 60, value: s.duel_tap_seconds || 10, style: 'width:70px' });
      var pnote = h('textarea', { id: 'set-privacy_notice', rows: 2, maxlength: 300, style: 'width:min(560px,100%)', placeholder: '예: 이름·학년은 행사 진행과 순위 표시에만 쓰고 행사가 끝나면 지웁니다.' });   // v4.7.0
      pnote.value = s.privacy_notice || '';
      levelsPanel(box);
      add(box, h('div', { id: 'roster-settings-slot' }));   // v3.5 로그인 QR·현장 회원가입 (admin_roster.js)
      if (window.XRank) XRank.settingsPanel(box);   // 랭킹 학년대 편집 (admin_rank.js)
      if (window.XAdminHelp) XAdminHelp.settingsPanel(box);   // v3.4 도움말 번역 ru·zh (admin_help.js)
      // 붐비지 않는 미션 안내: 혼잡도 색 기준 (app/crowd.py)
      var cfm = h('input', { type: 'number', min: 0, max: 100, value: s.crowd_free_max === null || s.crowd_free_max === undefined ? 2 : s.crowd_free_max, style: 'width:70px' });
      var cbm = h('input', { type: 'number', min: 1, max: 100, value: s.crowd_busy_min || 6, style: 'width:70px' });
      add(box, h('div', { cls: 'panel' }, h('h3', {}, '👥 미션 혼잡도 기준 (붐비지 않는 미션 안내)'),
        h('p', { cls: 'small muted' }, '미션별 인원 = 지금 플레이 중인 학생 + 최근 3분 안에 그 미션 NFC 태그를 찍은 학생(한 학생은 한 미션에만 셈). 동시 접속 제한이 있는 미션은 "인원 ÷ 제한 × 붐빔 기준"으로 바꿔 같은 기준을 씁니다(제한에 꽉 차면 붐빔). 학생 화면에는 색과 글자만 보이고 인원 수·이름은 보이지 않습니다.'),
        h('p', {}, '🟢 여유: ', cfm, ' 명 이하 · 🔴 붐빔: ', cbm, ' 명 이상 · 🟡 보통: 그 사이 ',
          h('button', { cls: 'primary', onclick: function () {
            var a = Math.max(0, +cfm.value || 0), b = Math.max(1, +cbm.value || 0);
            if (b <= a) { toast('붐빔 기준은 여유 기준보다 커야 합니다.'); return; }
            api('POST', '/api/admin/settings', { crowd_free_max: a, crowd_busy_min: b }).then(function (x) { result(x); });
          } }, '저장'))));
      // v4.1.10 선물 상점 사용 (app/shopflag.py) — 끄면 대기 신청은 '운영 종료로 취소'(코인 변화 없음), 승인·미수령은 그대로
      var shopCb = h('input', { type: 'checkbox', id: 'set-shop-enabled', checked: SHOP_ON });
      var shopInfo = h('span', { cls: 'small muted', id: 'shop-counts' });
      api('GET', '/api/admin/shop').then(function (x) { if (x.ok) shopInfo.textContent = '대기 신청 ' + x.pending + '건 · 미수령 ' + x.unpicked + '건 · 전체 교환 기록 ' + x.orders_total + '건'; });
      add(box, h('div', { cls: 'panel', id: 'shop-settings' }, h('h3', {}, '🎁 선물 상점'),
        h('p', { cls: 'small muted' }, '끄면 학생 화면의 상점 버튼·상점 화면·교환 신청·영수증 QR·상점 안내 문구가 모두 사라지고, 코인은 "랭킹 점수"로만 보입니다. 상품·교환·코인·랭킹 기록은 지우지 않으며 다시 켜면 원래대로 돌아옵니다. 끌 때 승인 대기 신청은 "운영 종료로 취소"(승인 전이라 코인 변화 없음)되고, 승인됐지만 아직 받지 않은 선물은 그대로 남아 미수령 목록에서 직접 처리합니다. 바꾸기 직전에 DB를 자동 백업합니다.'),
        h('p', {}, h('label', {}, shopCb, ' 상점 사용'), ' ',
          h('button', { cls: 'primary', id: 'shop-save', onclick: function () {
            var on = shopCb.checked;
            if (on === SHOP_ON) { toast('바뀐 것이 없습니다.'); return; }
            if (!on && !confirm('선물 상점을 끌까요? 승인 대기 중인 교환 신청은 모두 "운영 종료로 취소"됩니다(코인 변화 없음). 승인됐지만 받지 않은 선물은 남습니다.')) { shopCb.checked = SHOP_ON; return; }
            api('POST', '/api/admin/shop', { enabled: on }).then(function (x) {
              if (!x.ok) { result(x); return; }
              alert(x.message);
              location.reload();
            });
          } }, '저장'), ' ', shopInfo),
        SHOP_ON ? null : h('p', {}, h('a', { href: '#', id: 'shop-data-link', onclick: function (e) { e.preventDefault(); try { sessionStorage.setItem('xmas_ord_sub', 'approve'); } catch (er) { } go('orders'); } }, '상점 데이터 보기(읽기 전용)'),
          ' · ', h('a', { href: '/api/admin/shop/orders.csv' }, '교환 기록 CSV'),
          ' · ', h('a', { href: '#', onclick: function (e) { e.preventDefault(); try { sessionStorage.setItem('xmas_ord_sub', 'unpicked'); } catch (er) { } go('orders'); } }, '미수령 목록'))));
      // v4.1.9 학생 알림 상자(위에서 내려오는 알림): 표시 시간·알림 소리 (app/student_notices.py)
      var nts = h('input', { type: 'number', min: 3, max: 30, value: s.notice_toast_sec || 10, style: 'width:70px', id: 'set-notice-sec' });
      var nsd = h('input', { type: 'checkbox', checked: s.notice_sound !== false, id: 'set-notice-sound' });
      add(box, h('div', { cls: 'panel', id: 'notice-settings' }, h('h3', {}, '🔔 학생 알림 상자'),
        h('p', { cls: 'small muted' }, '선물·교환 결과·공지·보물·현장 게임 결과·곧 차례예요 알림이 학생 화면 위에서 잠깐 내려왔다가 사라집니다. 사라진 알림은 학생 화면의 🔔 알림함에 남습니다. "차례예요" 호출·경기 타이머·오류 안내·고정 공지는 사라지지 않습니다.'),
        h('p', {}, '표시 시간 ', nts, ' 초 (3~30) · ', h('label', {}, nsd, ' 알림 소리 "띵"(한 번) 켜기'), ' ',
          h('button', { cls: 'primary', onclick: function () {
            var v = Math.max(3, Math.min(30, Math.round(+nts.value || 10)));
            nts.value = v;
            api('POST', '/api/admin/settings', { notice_toast_sec: v, notice_sound: nsd.checked }).then(function (x) { result(x); });
          } }, '저장'))));
      add(box, h('div', { cls: 'panel' }, h('h3', {}, '운영 모드·보상'),
        h('div', { cls: 'form-grid' }, h('label', {}, '운영 모드', mode),
          h('label', {}, '전체 미션 완료 보너스 코인 (0 = 지급 안 함)', bonus), h('label', {}, '한 판 최대 일시정지 허용(초)', mp),
          h('label', {}, '랭킹 표시 인원', rsz)),
        h('p', {}, h('label', {}, qr, ' QR코드 대체 접속 제공 (NFC 미지원 폰용, 같은 URL·같은 보상 정책)')),
        h('p', {}, h('label', {}, tok, ' 태그 URL 에 관리용 토큰 포함 (추측 방지용, 물리적 NFC 인증 아님 · 켜고 끄면 태그 재기록 필요)')),
        h('p', {}, h('label', {}, su, ' 현장 회원가입 허용 (끄면 회원가입 카드에 "선생님께 로그인 카드를 받으세요")')), h('p', {}, h('label', {}, rk, ' 학생 화면에 랭킹 공개')),
        h('p', {}, h('label', {}, de, ' 두 학생 코인 대결 사용'), ' · 1회 최대 베팅 ', dmb, ' 코인 · 폰 연타 대결 시간 ', dts, ' 초'),
        h('p', {}, h('label', {}, '학생 시작 화면 개인정보 안내(300자, 비우면 안 보임) ', pnote)),
        h('button', { cls: 'primary', onclick: function () {
          api('POST', '/api/admin/settings', { mode: mode.value, qr_enabled: qr.checked, tag_token_in_url: tok.checked, all_complete_bonus: +bonus.value,
            max_pause_sec: +mp.value, allow_signup: su.checked, show_ranking_to_students: rk.checked, ranking_size: +rsz.value,
            privacy_notice: pnote.value, duel_enabled: de.checked, duel_max_bet: Math.max(1, +dmb.value || 50), duel_tap_seconds: Math.max(3, Math.min(60, +dts.value || 10)) }).then(function (x) { result(x); });
        } }, '저장')));
      var ipSel = h('select', {}, h('option', { value: '' }, '자동 (' + (n.candidates[0] || '검색 실패') + ')'), n.candidates.map(function (ip) { return h('option', { value: ip }, ip); }));
      ipSel.value = n.override && n.candidates.indexOf(n.override) >= 0 ? n.override : '';
      var ipManual = h('input', { type: 'text', value: n.override && n.candidates.indexOf(n.override) < 0 ? n.override : '', placeholder: '직접 입력(선택)' });
      var port = h('input', { type: 'number', min: 1, max: 65535, value: n.port });
      var cloudOn = document.documentElement.getAttribute('data-cloud') === 'on';   // v4.8.3 인터넷 사이트 방식: IP·학원 Wi-Fi 설정이 필요 없다
      if (cloudOn) add(box, h('div', { cls: 'panel', id: 'cloud-net' }, h('h3', {}, '🌐 사이트 주소'),
        h('p', {}, 'NFC 태그·QR 에 들어가는 주소: ', h('b', {}, n.base_url), ' ', h('button', { onclick: function () { copy(n.base_url); } }, '복사')),
        h('p', {}, '학생·선생님 휴대폰은 아무 Wi-Fi 나 모바일 데이터로 접속할 수 있습니다. 학원 Wi-Fi 를 따로 정하지 않아도 됩니다.')));
      else add(box, h('div', { cls: 'panel' }, h('h3', {}, '서버 주소 · 학생 접속 URL'),
        h('p', {}, '현재 학생 접속 기준 주소: ', h('b', {}, n.base_url), ' ', h('button', { onclick: function () { copy(n.base_url); } }, '복사'),
          ' · 연결 테스트: ', h('code', {}, n.base_url + '/net-test')),
        h('p', {}, '검색된 이 컴퓨터의 LAN IPv4: ', n.candidates.join(', ') || '없음'),
        h('div', { cls: 'form-grid' }, h('label', {}, '사용할 IP', ipSel), h('label', {}, '또는 직접 입력', ipManual), h('label', {}, '포트 (변경 시 서버 재시작 필요)', port)),
        h('button', { cls: 'primary', onclick: function () {
          if (!confirm('서버 주소·포트가 바뀌면 NFC 태그에 기록된 URL 과 QR코드도 바뀝니다. 태그를 다시 기록하고 QR을 다시 인쇄해야 합니다. 저장할까요?')) return;
          api('POST', '/api/admin/settings', { host_ip_override: ipManual.value || ipSel.value, port: +port.value }).then(function (x) { result(x); });
        } }, '저장'),
        h('div', { cls: 'note' }, h('b', {}, '학원 Wi-Fi 체크리스트'), h('ul', {},
          h('li', {}, '서버 컴퓨터와 학생 스마트폰이 같은 공유기(Wi-Fi)에 연결되어야 합니다.'),
          h('li', {}, '공유기의 AP 격리(AP Isolation)·클라이언트 격리·게스트 네트워크 격리가 켜져 있으면 폰이 서버에 접속하지 못합니다. 끄거나 격리되지 않는 SSID를 쓰세요.'),
          h('li', {}, '서버 컴퓨터 IP가 바뀌지 않도록 공유기에서 DHCP 예약(고정 IP)을 설정하세요. IP가 바뀌면 태그를 다시 기록해야 합니다.'),
          h('li', {}, 'Windows 방화벽: 처음 실행 시 "개인 네트워크 허용". 안 되면 Windows Defender 방화벽 > 고급 설정 > 인바운드 규칙에서 TCP ' + n.port + ' 포트 허용.'),
          h('li', {}, '인터넷이 없는 Wi-Fi에서는 스마트폰이 자동으로 모바일 데이터로 바꿀 수 있습니다. 모바일 데이터를 끄거나 "인터넷 없이 연결 유지"를 선택하도록 안내하세요. 실제 기기별로 꼭 사전 테스트하세요.'),
          h('li', {}, '외부 인터넷 공개·공유기 포트포워딩은 하지 마세요(이 프로그램도 자동으로 하지 않습니다).'),
          h('li', {}, '학원 Wi-Fi의 HTTP 통신은 암호화되지 않습니다. 학생에게는 행사 전용 숫자 비밀번호만 쓰도록 안내하세요.')))));
      var ws = h('input', { type: 'text', value: s.wifi_ssid || '', maxlength: 63, placeholder: '예: Academy_2F' });
      var wp = h('input', { type: 'text', value: s.wifi_password || '', maxlength: 63, placeholder: 'Wi-Fi 비밀번호' });
      var wsec = h('select', {}, h('option', { value: 'WPA' }, 'WPA/WPA2/WPA3 (대부분)'), h('option', { value: 'WEP' }, 'WEP'), h('option', { value: 'nopass' }, '비밀번호 없음'));
      wsec.value = s.wifi_security || 'WPA';
      var whid = h('input', { type: 'checkbox', checked: !!s.wifi_hidden });
      if (!cloudOn) add(box, h('div', { cls: 'panel' }, h('h3', {}, '📶 학원 Wi-Fi 연결 QR (모바일 데이터 쓰는 학생용)'),
        h('p', { cls: 'small muted' }, '모바일 데이터(LTE·5G)로는 학원 서버에 접속할 수 없습니다. 여기에 학생이 쓸 Wi-Fi 를 넣으면 카메라로 찍기만 하면 연결되는 QR 이 만들어집니다(삼성·아이폰 기본 카메라 지원). 1·2층 Wi-Fi 가 다르면 서버에 접속되는 쪽(또는 행사용 Wi-Fi)을 넣으세요.'),
        h('div', { cls: 'form-grid' }, h('label', {}, 'Wi-Fi 이름(SSID)', ws), h('label', {}, '비밀번호', wp), h('label', {}, '보안 방식', wsec)),
        h('p', {}, h('label', {}, whid, ' 숨김 Wi-Fi')),
        h('div', { cls: 'row' }, h('button', { cls: 'primary', onclick: function () {
          api('POST', '/api/admin/settings', { wifi_ssid: ws.value, wifi_password: wp.value, wifi_security: wsec.value, wifi_hidden: whid.checked }).then(function (x) { if (result(x)) go('settings'); });
        } }, '저장'), s.wifi_ssid ? h('img', { src: '/api/admin/wifi_qr.png?t=' + Date.now(), style: 'width:110px;height:110px', alt: 'Wi-Fi QR' }) : null,
          h('a', { cls: 'btn', href: '/admin/print/wifi', target: '_blank' }, 'Wi-Fi 안내 포스터 인쇄'),
          h('span', { cls: 'small muted' }, '저장하면 NFC 카드 안내 인쇄물에도 "먼저 학원 Wi-Fi「이름」에 연결하세요"가 들어갑니다. 선생님 휴대폰 화면의 📶 버튼으로도 QR 을 보여 줄 수 있습니다.'))));
      var oldPw = h('input', { type: 'password', placeholder: '현재 비밀번호' }), newPw = h('input', { type: 'password', placeholder: '새 비밀번호(6자 이상)' });
      add(box, h('div', { cls: 'panel' }, h('h3', {}, '관리자 비밀번호 · 백업'),
        h('div', { cls: 'row' }, oldPw, newPw, h('button', { onclick: function () { api('POST', '/api/admin/password', { old: oldPw.value, new: newPw.value }).then(function (x) { result(x); }); } }, '비밀번호 변경')),
        h('div', { cls: 'row', style: 'margin-top:10px' }, h('button', { onclick: function () { api('POST', '/api/admin/backup', {}).then(function (x) { result(x); }); } }, '지금 DB 백업'),
          h('span', { cls: 'small muted' }, '데이터 폴더: ' + r[0].data_dir + ' (프로그램 업데이트·재설치 시에도 유지) · 버전 ' + r[0].version))));
    });
  }

  var saved = null; try { saved = localStorage.getItem('xmas_admin_tab'); } catch (e) { }
  go(TABS.some(function (t) { return t[0] === saved; }) ? saved : 'dash');
})();
