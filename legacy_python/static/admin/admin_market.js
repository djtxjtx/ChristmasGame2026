/* v4.2.0~v4.2.2 관리자 [🎅 산타 마켓] 탭 + 대시보드 카드.
 * 설정(운영 방식·이름·금액 버튼·학생 PIN·직원 PIN·환불 시간·음성 문장·열기/닫기·태그) / 메뉴(카테고리·사진·가격·재고·제한) /
 * 키오스크 기기(연결 코드·QR·연결 끊기) / 기록(검색·환불·CSV) / 통계. 메뉴 이름·가격·문구는 모두 서버 데이터. 출력은 textContent 만. */
(function () {
  'use strict';
  var A = function () { return window.XAdmin; };
  function h() { return A().h.apply(null, arguments); }
  function api(m, u, b, f) { return A().api(m, u, b, f); }
  function fmtT(t) { if (!t) return '-'; var d = new Date(t * 1000); return d.toLocaleString('ko-KR', { month: 'numeric', day: 'numeric', hour: '2-digit', minute: '2-digit' }); }
  var MODE_LABEL = { staff: '관리 화면만 (직원이 결제)', kiosk: '키오스크만 (학생이 직접 주문)', both: '둘 다' };
  var sub = 'settings';
  try { sub = sessionStorage.getItem('xmas_mk_sub') || 'settings'; } catch (e) { /* 무시 */ }

  function tab(main, every) {
    main.appendChild(h('h2', {}, '🎅 산타 마켓'));
    main.appendChild(window.XKioskPanel.build({ api: api,   // v4.9.0
      ask: function (text, _yes, fn) { if (confirm(text)) fn(); },
      fail: function (d) { alert(d.error || '키오스크를 열지 못했습니다. 다시 눌러 주세요.'); } }));
    var bar = h('div', { cls: 'row', id: 'mk-subnav' });
    var body = h('div', { id: 'mk-body' });
    main.appendChild(bar); main.appendChild(body);
    var SUBS = [['settings', '⚙️ 설정'], ['menu', '🍪 메뉴'], ['devices', '📟 키오스크 기기'], ['orders', '🧾 기록·환불'], ['stats', '📊 통계']];
    function go(k) {
      sub = k;
      try { sessionStorage.setItem('xmas_mk_sub', k); } catch (e) { /* 무시 */ }
      bar.textContent = '';
      SUBS.forEach(function (s) { bar.appendChild(h('button', { cls: s[0] === k ? 'on' : '', 'data-sub': s[0], onclick: function () { go(s[0]); } }, s[1])); });
      body.textContent = '';
      ({ settings: settingsView, menu: menuView, devices: devicesView, orders: ordersView, stats: statsView })[k](body, every);
    }
    go(SUBS.some(function (s) { return s[0] === sub; }) ? sub : 'settings');
  }

  /* ---------------- 설정 ---------------- */
  function settingsView(box) {
    api('GET', '/api/admin/market').then(function (d) {
      if (!d.ok) { box.appendChild(h('p', { cls: 'err' }, d.error || '불러오지 못했습니다.')); return; }
      var s = d.settings, v = s.market_voice || {}, tm = s.market_timing || {};
      var f = {};
      function chk(key, label, val) { var c = h('input', { type: 'checkbox', id: 'mk-' + key }); c.checked = !!val; f[key] = c; return h('label', { style: 'flex-direction:row;align-items:center;gap:8px' }, c, label); }
      function txt(key, label, val, max, id) { var i = h('input', { type: 'text', maxlength: max || 60, id: id || ('mk-' + key) }); i.value = val == null ? '' : val; f[key] = i; return h('label', {}, label, i); }
      function num(key, label, val, id) { var i = h('input', { type: 'number', min: 0, max: 3600, id: id || ('mk-' + key), style: 'width:120px' }); i.value = val; f[key] = i; return h('label', {}, label, i); }
      var mode = h('select', { id: 'mk-market_mode' }, Object.keys(MODE_LABEL).map(function (k) { var o = h('option', { value: k }, MODE_LABEL[k]); if (k === s.market_mode) o.selected = true; return o; }));
      box.appendChild(h('div', { cls: 'panel' },
        h('h3', {}, '기본'),
        h('div', { cls: 'form-grid' },
          chk('market_enabled', '마켓 사용 (끄면 학생 화면에 마켓 안내가 사라지고 v4.1.10 문구로 돌아갑니다)', s.market_enabled),
          txt('market_name', '마켓 이름 (모든 화면·안내에 쓰임)', s.market_name, 20),
          h('label', {}, '운영 방식', mode),
          chk('market_open', '지금 열기 (끄면 결제가 멈춥니다)', s.market_open),
          chk('market_after_event', '행사 종료 뒤에도 열기', s.market_after_event),
          chk('market_tag_enabled', 'SHOP 태그를 찍으면 마켓 안내 열기', s.market_tag_enabled),
          txt('market_quick_amounts', '빠른 금액 버튼 (쉼표로)', (s.market_quick_amounts || []).join(', '), 60),
          txt('market_plus_amounts', '더하기 버튼 (예: 5 → [+5], 비우면 없음)', (s.market_plus_amounts || []).join(', '), 60),
          chk('market_student_pin', '관리 화면에서 결제 전 학생 PIN 확인', s.market_student_pin),
          num('market_refund_min', '관리 화면 환불 가능 시간(분, 이후는 관리자 PC 만)', s.market_refund_min)
        )));
      var vf = {};
      function vtxt(key, label, max) { var i = h('input', { type: 'text', maxlength: max || 120, id: 'mk-voice-' + key }); i.value = v[key] || ''; vf[key] = i; return h('label', {}, label, i); }
      var omit = h('input', { type: 'checkbox', id: 'mk-voice-omit_one' }); omit.checked = v.omit_one !== false;
      box.appendChild(h('div', { cls: 'panel' },
        h('h3', {}, '🔊 음성 안내 문장'),
        h('p', { cls: 'small muted' }, '{이름} {품목} {금액} {메모} 자리에 실제 값이 들어갑니다. 조사(이/가, 을/를, 와/과)는 받침에 맞게 자동으로 바뀝니다. 음성은 한국어로만 읽습니다.'),
        h('div', { cls: 'form-grid' },
          vtxt('kiosk_template', '키오스크 주문 안내'), vtxt('staff_amount', '관리 화면 결제 안내(메모 없음)'), vtxt('staff_memo', '관리 화면 결제 안내(메모 있음)'),
          vtxt('test_name', '시험 듣기 이름', 20), vtxt('test_item', '시험 듣기 품목', 30),
          h('label', { style: 'flex-direction:row;align-items:center;gap:8px' }, omit, '1개는 개수를 읽지 않기'))));
      var tf = {};
      function tnum(key, label) { var i = h('input', { type: 'number', min: 1, max: 3600, id: 'mk-timing-' + key, style: 'width:120px' }); i.value = tm[key]; tf[key] = i; return h('label', {}, label, i); }
      box.appendChild(h('div', { cls: 'panel' },
        h('h3', {}, '⏱ 키오스크 시간'),
        h('div', { cls: 'form-grid' },
          tnum('idle_sec', '누르지 않으면 "계속할까요?"(초)'), tnum('countdown_sec', '"계속할까요?" 카운트다운(초)'),
          tnum('done_after_voice_sec', '안내 끝나고 처음 화면까지(초)'), tnum('done_max_sec', '완료 화면 최대(초)'),
          tnum('staff_done_sec', '관리 화면 결제 완료 표시(초)'))));
      box.appendChild(h('div', { cls: 'row' }, h('button', { id: 'mk-save', onclick: function () {
        var b = {
          market_enabled: f.market_enabled.checked, market_name: f.market_name.value, market_mode: mode.value, market_open: f.market_open.checked,
          market_after_event: f.market_after_event.checked, market_tag_enabled: f.market_tag_enabled.checked,
          market_quick_amounts: f.market_quick_amounts.value, market_plus_amounts: f.market_plus_amounts.value,
          market_student_pin: f.market_student_pin.checked, market_refund_min: f.market_refund_min.value,
          market_voice: { omit_one: omit.checked }, market_timing: {}
        };
        Object.keys(vf).forEach(function (k) { b.market_voice[k] = vf[k].value; });
        Object.keys(tf).forEach(function (k) { b.market_timing[k] = tf[k].value; });
        api('POST', '/api/admin/market/settings', b).then(function (r) { if (A().result(r, '저장했습니다.')) { box.textContent = ''; settingsView(box); } });
      } }, '💾 설정 저장')));
      // v4.8.1 담당 선생님 비밀번호로 운영 중이면(v4.6.0) 직원 PIN 은 쓰지 않는다 → 칸을 숨기고 안내만(저장된 값은 그대로)
      if (s.staff_mode) box.appendChild(h('div', { cls: 'panel', id: 'mk-staff-pin-off' }, h('h3', {}, '🔑 비밀번호'),
        h('p', { cls: 'small muted' }, '담당 선생님 비밀번호로 운영 중이에요. 산타 마켓 관리 화면·키오스크 직원 메뉴도 [👩‍🏫 담당 선생님]의 산타 마켓 담당자 비밀번호로 들어가요.')));
      else {
      var pin = h('input', { type: 'password', inputmode: 'numeric', maxlength: 4, id: 'mk-staff-pin', autocomplete: 'new-password', style: 'width:120px' });
      box.appendChild(h('div', { cls: 'panel' },
        h('h3', {}, '🔑 직원 PIN (관리 화면·키오스크 직원 메뉴)'),
        h('p', { cls: 'small muted' }, s.staff_pin_set ? '직원 PIN 이 설정되어 있습니다. 바꾸면 관리 화면에 로그인한 기기가 모두 로그아웃됩니다. 직원이 바뀌거나 PIN 이 알려졌으면 바꾸세요.' : '⚠️ 아직 직원 PIN 이 없습니다. 4자리 숫자로 정해 주세요.'),
        h('div', { cls: 'row' }, pin, h('button', { id: 'mk-staff-pin-save', onclick: function () {
          api('POST', '/api/admin/market/staff_pin', { pin: pin.value }).then(function (r) { if (A().result(r)) { pin.value = ''; box.textContent = ''; settingsView(box); } });
        } }, 'PIN 바꾸기'))));
      }
      box.appendChild(h('div', { cls: 'panel row' },
        h('span', { style: 'flex:1' }, '관리 화면: ', h('b', {}, location.origin + '/santa-market'), ' · 키오스크: ', h('b', {}, location.origin + '/kiosk')),
        h('a', { cls: 'btn', href: '/santa-market', target: '_blank' }, '관리 화면 열기')));
    });
  }

  /* ---------------- 메뉴 ---------------- */
  function menuView(box) {
    api('GET', '/api/admin/market').then(function (d) {
      if (!d.ok) return;
      var cats = d.categories || [];
      function catName(id) { var c = cats.filter(function (x) { return x.id === id; })[0]; return c ? c.name : '-'; }
      var cp = h('div', { cls: 'panel' }, h('h3', {}, '카테고리'));
      var cname = h('input', { type: 'text', maxlength: 20, id: 'mk-cat-name', placeholder: '예: 과자' });
      cp.appendChild(h('div', { cls: 'row' }, cname, h('button', { id: 'mk-cat-add', onclick: function () {
        api('POST', '/api/admin/market/categories', { name: cname.value }).then(function (r) { if (A().result(r, '추가했습니다.')) refresh(); });
      } }, '+ 카테고리 추가')));
      var ctb = h('tbody');
      cats.forEach(function (c) {
        var n = h('input', { type: 'text', maxlength: 20 }); n.value = c.name;
        var ru = h('input', { type: 'text', maxlength: 20, placeholder: '러시아어' }); ru.value = c.name_ru || '';
        var zh = h('input', { type: 'text', maxlength: 20, placeholder: '중국어' }); zh.value = c.name_zh || '';
        function save(extra) { var b = extra || { name: n.value, name_ru: ru.value, name_zh: zh.value }; api('POST', '/api/admin/market/categories/' + c.id, b).then(function (r) { if (A().result(r)) refresh(); }); }
        ctb.appendChild(h('tr', { 'data-cat': c.id }, h('td', {}, n), h('td', {}, ru), h('td', {}, zh),
          h('td', {}, c.archived ? h('span', { cls: 'tag off' }, '보관') : '사용'),
          h('td', {}, h('button', { onclick: function () { save(); } }, '저장'), ' ',
            h('button', { onclick: function () { save({ move: 'up' }); } }, '▲'), h('button', { onclick: function () { save({ move: 'down' }); } }, '▼'), ' ',
            h('button', { onclick: function () { save({ archived: !c.archived }); } }, c.archived ? '다시 사용' : '보관'))));
      });
      cp.appendChild(h('div', { cls: 'tbl-wrap' }, h('table', {}, h('thead', {}, h('tr', {}, ['이름', '러시아어', '중국어', '상태', ''].map(function (x) { return h('th', {}, x); }))), ctb)));
      box.appendChild(cp);

      var ip = h('div', { cls: 'panel' }, h('h3', {}, '메뉴'),
        h('div', { cls: 'row' }, h('button', { id: 'mk-item-new', onclick: function () { itemModal(null, cats, refresh); } }, '+ 메뉴 추가'),
          h('span', { cls: 'small muted' }, '메뉴를 지우지 않고 "보관"합니다(지난 주문 기록은 그대로).')));
      var tb = h('tbody');
      (d.items || []).forEach(function (it) {
        var st = it.archived ? '보관' : !it.on_sale ? '판매 안 함' : it.sold_out ? '품절' : '판매 중';
        tb.appendChild(h('tr', { 'data-item': it.id, cls: it.archived ? 'muted' : null },
          h('td', {}, it.image ? h('img', { src: it.image, alt: '', style: 'width:48px;height:48px;object-fit:cover;border-radius:8px' }) : '🍪'),
          h('td', {}, it.name, it.allergy ? h('div', { cls: 'small muted' }, '알레르기: ' + it.allergy) : null),
          h('td', {}, catName(it.category_id)), h('td', { cls: 'num' }, it.price),
          h('td', { cls: 'num' }, it.stock == null ? '무제한' : String(it.stock), it.low_stock ? ' ⚠️' : ''),
          h('td', { cls: 'num' }, it.per_limit || '-'), h('td', { cls: 'num' }, it.sold), h('td', {}, st),
          h('td', { style: 'white-space:nowrap' },
            h('button', { onclick: function () { itemModal(it, cats, refresh); } }, '수정'), ' ',
            h('button', { onclick: function () { post(it.id, { move: 'up' }); } }, '▲'), h('button', { onclick: function () { post(it.id, { move: 'down' }); } }, '▼'), ' ',
            it.archived ? null : h('button', { 'data-soldout': it.id, onclick: function () { post(it.id, { sold_out: !it.manual_sold_out }); } }, it.manual_sold_out ? '다시 판매' : '품절'), ' ',
            h('button', { onclick: function () { post(it.id, { archived: !it.archived }); } }, it.archived ? '다시 사용' : '보관'))));
      });
      ip.appendChild(h('div', { cls: 'tbl-wrap' }, h('table', { id: 'mk-items' }, h('thead', {}, h('tr', {}, ['사진', '이름', '카테고리', '가격', '재고', '1인 제한', '팔린 수', '상태', ''].map(function (x) { return h('th', {}, x); }))), tb)));
      box.appendChild(ip);
      function post(id, b) { api('POST', '/api/admin/market/items/' + id, b).then(function (r) { if (A().result(r)) refresh(); }); }
      function refresh() { box.textContent = ''; menuView(box); }
    });
  }
  function itemModal(it, cats, after) {
    it = it || { name: '', price: '', stock: null, per_limit: 0, allergy: '', on_sale: true, category_id: null, name_ru: '', name_zh: '', read_name: '' };
    var fs = {};
    function t(key, label, max, type) { var i = h('input', { type: type || 'text', maxlength: max || 30, id: 'mk-f-' + key }); i.value = it[key] == null ? '' : it[key]; fs[key] = i; return h('label', {}, label, i); }
    var cat = h('select', { id: 'mk-f-category_id' }, h('option', { value: '' }, '(없음)'), cats.filter(function (c) { return !c.archived; }).map(function (c) { var o = h('option', { value: c.id }, c.name); if (c.id === it.category_id) o.selected = true; return o; }));
    var onSale = h('input', { type: 'checkbox', id: 'mk-f-on_sale' }); onSale.checked = it.on_sale !== false;
    var file = h('input', { type: 'file', accept: 'image/png,image/jpeg,image/webp', id: 'mk-f-file' });
    var form = h('div', {},
      h('h3', {}, it.id ? '메뉴 수정' : '메뉴 추가'),
      h('div', { cls: 'form-grid' },
        t('name', '이름'), t('price', '가격(코인)', 6, 'number'), h('label', {}, '카테고리', cat),
        t('stock', '재고 (비우면 무제한)', 6, 'number'), t('per_limit', '1인 구매 제한 (0 = 없음)', 4, 'number'),
        t('allergy', '알레르기 표시', 60), t('read_name', '읽는 이름 (음성용, 예: 킷캣)'),
        t('name_ru', '러시아어 이름'), t('name_zh', '중국어 이름'),
        h('label', { style: 'flex-direction:row;align-items:center;gap:8px' }, onSale, '판매하기'),
        h('label', {}, '사진 (PNG·JPG·WebP, 5MB 이하)', file)),
      h('div', { cls: 'row' }, h('button', { id: 'mk-f-save', onclick: function () {
        var fd = new FormData();
        Object.keys(fs).forEach(function (k) { fd.append(k, fs[k].value); });
        fd.append('category_id', cat.value);
        fd.append('on_sale', onSale.checked ? '1' : '0');
        if (file.files[0]) fd.append('file', file.files[0]);
        api('POST', '/api/admin/market/items' + (it.id ? '/' + it.id : ''), fd, true).then(function (r) {
          if (A().result(r, '저장했습니다.')) { document.getElementById('modal').hidden = true; after(); }
        });
      } }, '💾 저장'), h('button', { cls: 'ghost', onclick: function () { document.getElementById('modal').hidden = true; } }, '닫기')));
    var b = document.getElementById('modal-body');
    b.textContent = ''; b.appendChild(form);
    document.getElementById('modal').hidden = false;
  }

  /* ---------------- 키오스크 기기 ---------------- */
  function devicesView(box, every) {
    var name = h('input', { type: 'text', maxlength: 30, id: 'mk-dev-name', placeholder: '예: 1층 키오스크' });
    var codeBox = h('div', { id: 'mk-pair-box' });
    box.appendChild(h('div', { cls: 'panel' },
      h('h3', {}, '새 키오스크 연결'),
      h('p', { cls: 'small muted' }, '관리자로 로그인하지 않은 태블릿을 연결할 때 씁니다. 태블릿에서 /kiosk 를 열고 아래 6자리 코드를 누르거나, QR 을 찍으세요. 코드는 5분 동안 한 번만 쓸 수 있습니다. 키오스크로 연결된 기기는 키오스크 기능만 쓸 수 있습니다(관리자 화면 불가).'),
      h('div', { cls: 'row' }, name, h('button', { id: 'mk-pair', onclick: function () {
        api('POST', '/api/admin/market/pair', { name: name.value }).then(function (r) {
          if (!r.ok) { alert(r.error || '실패했습니다.'); return; }
          codeBox.textContent = '';
          codeBox.appendChild(h('div', { cls: 'row' },
            h('img', { src: '/api/admin/market/pair_qr.png?code=' + r.code, alt: 'QR', style: 'width:160px;height:160px' }),
            h('div', {}, h('div', { id: 'mk-pair-code', style: 'font-size:44px;font-weight:900;letter-spacing:6px' }, r.code),
              h('div', { cls: 'small' }, r.name + ' · 5분 안에 입력'), h('div', { cls: 'small muted' }, r.url))));
          loadList();
        });
      } }, '연결 코드 만들기')), codeBox));
    var list = h('div', { cls: 'panel' });
    box.appendChild(list);
    function loadList() {
      api('GET', '/api/admin/market').then(function (d) {
        if (!d.ok) return;
        list.textContent = '';
        list.appendChild(h('h3', {}, '연결된 키오스크'));
        var tb = h('tbody');
        (d.devices || []).forEach(function (x) {
          tb.appendChild(h('tr', { 'data-device': x.id },
            h('td', {}, x.name), h('td', {}, x.revoked ? h('span', { cls: 'tag off' }, '연결 끊김') : x.online ? '🟢 사용 중' : '⚪ 쉬는 중'),
            h('td', {}, fmtT(x.created_at)), h('td', {}, fmtT(x.last_seen)),
            h('td', {}, x.revoked ? null : h('button', { onclick: function () {
              if (!confirm(x.name + ' 의 연결을 끊을까요? 그 기기는 바로 키오스크를 쓸 수 없게 됩니다.')) return;
              api('POST', '/api/admin/market/devices/' + x.id + '/revoke', {}).then(function (r) { if (A().result(r, '연결을 끊었습니다.')) loadList(); });
            } }, '연결 끊기'))));
        });
        if (!(d.devices || []).length) list.appendChild(h('p', { cls: 'muted' }, '아직 연결된 키오스크가 없습니다.'));
        else list.appendChild(h('div', { cls: 'tbl-wrap' }, h('table', {}, h('thead', {}, h('tr', {}, ['이름', '상태', '연결한 때', '마지막 사용', ''].map(function (t) { return h('th', {}, t); }))), tb)));
      });
    }
    loadList();
    if (every) every(15, loadList);
  }

  /* ---------------- 기록·환불 ---------------- */
  function ordersView(box) {
    var q = h('input', { type: 'text', maxlength: 20, id: 'mk-o-q', placeholder: '이름·번호·메모' });
    var day = h('input', { type: 'date', id: 'mk-o-day' });
    var src = h('select', { id: 'mk-o-src' }, h('option', { value: '' }, '전체'), h('option', { value: 'kiosk' }, '키오스크'), h('option', { value: 'staff' }, '직원'));
    var stt = h('select', { id: 'mk-o-status' }, h('option', { value: '' }, '전체'), h('option', { value: 'done' }, '완료'), h('option', { value: 'refunded' }, '환불'));
    var list = h('div');
    box.appendChild(h('div', { cls: 'panel' }, h('div', { cls: 'row' }, q, day, src, stt, h('button', { onclick: load }, '🔍 찾기'),
      h('span', { cls: 'sp' }), h('a', { cls: 'btn', href: '/api/admin/market/orders.csv' }, 'CSV 내보내기')), list));
    function load() {
      var u = '/api/admin/market/orders?q=' + encodeURIComponent(q.value) + '&day=' + encodeURIComponent(day.value) + '&source=' + src.value + '&status=' + stt.value;
      api('GET', u).then(function (d) {
        list.textContent = '';
        if (!d.ok) return;
        var tb = h('tbody');
        d.orders.forEach(function (o) {
          tb.appendChild(h('tr', { 'data-order': o.id },
            h('td', {}, fmtT(o.created_at)), h('td', {}, '[' + o.source_label + ']'), h('td', {}, '#' + o.order_no),
            h('td', {}, o.name + ' (' + o.grade + ')'), h('td', {}, o.memo || o.items_text || ''), h('td', { cls: 'num' }, o.total),
            h('td', {}, o.status_label, o.refunded_at ? h('div', { cls: 'small muted' }, fmtT(o.refunded_at) + ' ' + o.refund_by) : null),
            h('td', {}, o.status === 'done' ? h('button', { 'data-refund': o.id, onclick: function () {
              if (!confirm('#' + o.order_no + ' ' + o.name + ' ' + o.total + '코인을 환불할까요? 코인과 재고가 돌아갑니다.')) return;
              api('POST', '/api/admin/market/orders/' + o.id + '/refund', {}).then(function (r) { if (A().result(r, '환불했습니다.')) load(); });
            } }, '환불') : null)));
        });
        if (!d.orders.length) list.appendChild(h('p', { cls: 'muted' }, '기록이 없습니다.'));
        else list.appendChild(h('div', { cls: 'tbl-wrap' }, h('table', { id: 'mk-orders' }, h('thead', {}, h('tr', {}, ['시간', '어디서', '번호', '학생', '품목·메모', '코인', '상태', ''].map(function (t) { return h('th', {}, t); }))), tb)));
      });
    }
    load();
  }

  /* ---------------- 통계 ---------------- */
  function statsView(box) {
    api('GET', '/api/admin/market/stats').then(function (d) {
      if (!d.ok) return;
      function kpi(v, l) { return h('div', { cls: 'kpi' }, h('b', {}, String(v)), h('span', {}, l)); }
      var bs = d.by_source || {};
      box.appendChild(h('div', { cls: 'kpis' }, kpi(d.payments, '결제(완료)'), kpi(d.coins_used, '사용 코인'),
        kpi((bs.kiosk || {}).payments || 0, '키오스크 결제'), kpi((bs.staff || {}).payments || 0, '직원 결제'),
        kpi(d.refunds, '환불'), kpi(d.shortages, '코인 부족 기록')));
      var mt = h('tbody');
      d.per_menu.forEach(function (m) { mt.appendChild(h('tr', {}, h('td', {}, m.name), h('td', { cls: 'num' }, m.sold), h('td', { cls: 'num' }, m.coins), h('td', { cls: 'num' }, m.stock == null ? '무제한' : m.stock))); });
      box.appendChild(h('div', { cls: 'panel' }, h('h3', {}, '메뉴별'), h('div', { cls: 'tbl-wrap' }, h('table', {}, h('thead', {}, h('tr', {}, ['메뉴', '팔린 수', '코인', '남은 재고'].map(function (t) { return h('th', {}, t); }))), mt))));
      var st = h('tbody');
      d.per_student.forEach(function (s) { st.appendChild(h('tr', {}, h('td', {}, s.name + ' (' + s.grade + ')'), h('td', { cls: 'num' }, s.payments), h('td', { cls: 'num' }, s.coins))); });
      box.appendChild(h('div', { cls: 'panel' }, h('h3', {}, '학생별'), h('div', { cls: 'tbl-wrap' }, h('table', {}, h('thead', {}, h('tr', {}, ['학생', '결제 수', '사용 코인'].map(function (t) { return h('th', {}, t); }))), st))));
    });
  }

  /* ---------------- 대시보드 카드 ---------------- */
  function dashPanel(box) {
    var p = h('div', { cls: 'panel', id: 'mk-dash' });
    box.appendChild(p);
    api('GET', '/api/admin/market/dashboard').then(function (d) {
      if (!d.ok || !d.enabled) { p.remove(); return; }
      p.appendChild(h('h3', {}, d.name + (d.open ? '' : ' (닫힘)')));
      function kpi(v, l, id) { return h('div', { cls: 'kpi', id: id }, h('b', {}, String(v)), h('span', {}, l)); }
      p.appendChild(h('div', { cls: 'kpis' }, kpi(d.today_payments, '오늘 결제', 'mk-k-pay'), kpi(d.today_coins, '오늘 사용 코인', 'mk-k-coins'),
        kpi(d.today_shortages, '오늘 코인 부족', 'mk-k-short'), kpi(d.low_stock.length, '재고 5개 이하', 'mk-k-low'), kpi(d.devices_online, '사용 중 키오스크')));
      if (d.low_stock.length) p.appendChild(h('div', { cls: 'note' }, '📦 재고가 적어요: ' + d.low_stock.map(function (x) { return x.name + ' ' + x.stock + '개'; }).join(', ')));
      if (!d.staff_pin_set && !d.staff_mode) p.appendChild(h('div', { cls: 'note red' }, '⚠️ 직원 PIN 이 없어 관리 화면·키오스크 직원 메뉴를 쓸 수 없습니다. [🎅 산타 마켓 → 설정]에서 정해 주세요.'));
    });
  }

  window.XMarket = { tab: tab, dashPanel: dashPanel };
})();
