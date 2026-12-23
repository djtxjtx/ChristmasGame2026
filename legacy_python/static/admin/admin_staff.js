/* v4.6.0~v4.6.3 관리자(전문가 모드) [👩‍🏫 담당 선생님] 탭
   - 담당자: 이름, 역할, 4자리 비밀번호(해시만 저장 — 화면에 다시 보이지 않음), 담당 업무(산타 마켓 / 현장 게임 여러 개)
   - 담당 업무·비밀번호를 바꾸면 그 사람 로그인은 바로 끊긴다(서버).
   - 설정: 현장 게임 기본 보상·승리 배수, 학생 휴대폰 [선생님 결과 입력], 포인트 이름, 로그인 유지 시간, 산타 마켓 한 번 최대·이유 목록·되돌리기 시간
   - 산타 마켓 기록(포인트 주기·빼기): 학생·날짜·담당자 검색, 엑셀 내보내기, 되돌리기(관리자는 시간 제한 없음)
   - 인쇄: 담당자 카드(A6, QR = 바로 로그인, 비밀번호 없음), 역할별 한 장 안내
   글자는 textContent 로만 넣는다. */
(function () {
  'use strict';
  function X() { return window.XAdmin; }
  function fmt(t) { if (!t) return '-'; return new Date(t * 1000).toLocaleString('ko-KR', { month: 'numeric', day: 'numeric', hour: '2-digit', minute: '2-digit' }); }

  function tab(main) {
    var h = X().h;
    main.appendChild(h('h2', {}, '👩‍🏫 담당 선생님'));
    main.appendChild(h('div', { cls: 'note' }, '담당 선생님이 휴대폰 카메라로 자기 QR 을 찍으면 비밀번호 없이 바로 들어갑니다. QR 이 없으면 /staff 에서 4자리 비밀번호로 들어갑니다. 이름은 비워 두어도 됩니다(역할로 보임). 예전 공통 비밀번호·테이블 비밀번호·산타 마켓 직원 PIN 은 지우지 않고 "이전 방식"으로 남겨 둡니다.'));
    var listBox = h('div', { cls: 'panel', id: 'staff-list' });
    var setBox = h('div', { cls: 'panel', id: 'staff-settings' });
    var recBox = h('div', { cls: 'panel', id: 'staff-points' });
    main.appendChild(listBox);
    main.appendChild(h('h3', {}, '설정'));
    main.appendChild(setBox);
    main.appendChild(h('h3', {}, '🎅 산타 마켓 기록 (포인트 주기·빼기)'));
    main.appendChild(recBox);
    load();
    function load() {
      X().api('GET', '/api/admin/staff').then(function (d) {
        if (!d.ok) { listBox.textContent = d.error || '불러오지 못했습니다.'; return; }
        drawList(d);
        drawSettings(d.settings);
      });
      records(recBox);
    }

    function drawList(d) {
      var add = X().add;
      listBox.textContent = '';
      add(listBox, h('p', { id: 'staff-mode' }, d.staff_mode ? '✅ 담당 선생님 비밀번호로 운영 중' : 'ℹ️ 호출판·산타 마켓 관리 화면은 아직 이전 방식 비밀번호를 씁니다. 담당 선생님이 자기 비밀번호를 정하면 담당 선생님 비밀번호로 바뀝니다.'));
      var firsts = d.staff.filter(function (r) { return r.pin_initial; });
      if (firsts.length) add(listBox, h('div', { cls: 'note', id: 'staff-initial' }, '🔑 ' + firsts.length + '명이 처음 비밀번호(' + d.initial_pin + ')를 쓰고 있어요. 학생이 알면 선생님 화면에 들어올 수 있으니 행사 전에 [비밀번호] 칸에 다른 4자리를 넣고 저장해 주세요. QR 로그인은 그대로 됩니다.'));
      var nostaff = d.stations.filter(function (s) { return s.active && !s.staff.length; });
      nostaff.forEach(function (s) { add(listBox, h('div', { cls: 'note red' }, '⚠️ 👩‍🏫 ' + s.emoji + ' ' + s.name + ' 담당자 없음')); });
      var tb = h('tbody');
      d.staff.forEach(function (r) { tb.appendChild(row(r, d.stations, d.initial_pin)); });
      add(listBox, h('div', { cls: 'tbl-wrap' }, h('table', { cls: 'tbl', id: 'staff-table' },
        h('thead', {}, h('tr', {}, ['번호', '바로 로그인 QR', '역할', '이름', '비밀번호', '산타 마켓', '📡 NFC 등록', '현장 게임', '로그인', ''].map(function (x) { return h('th', {}, x); }))), tb)));
      add(listBox, h('div', { cls: 'row' },
        h('button', { id: 'staff-add', onclick: function () { X().api('POST', '/api/admin/staff', { role: '', name: '' }).then(function (r) { if (X().result(r, '추가했습니다.')) load(); }); } }, '+ 담당 선생님 추가'),
        h('a', { cls: 'btn', href: '/admin/print/staff', target: '_blank', id: 'staff-print' }, '🖨 담당자 카드 인쇄(A6)'),
        h('a', { cls: 'btn', href: '/admin/print/staff_guide', target: '_blank', id: 'staff-guide' }, '🖨 역할별 한 장 안내 인쇄')));
    }
    function qrImg(r, size) {
      return h('img', { src: '/api/admin/staff/' + r.id + '/qr.png?t=' + Date.now(), alt: r.shown_name + ' 선생님 바로 로그인 QR', width: size, height: size, style: 'image-rendering:pixelated;display:block;background:#fff' });
    }
    function showQr(r) {
      X().modal([h('h3', {}, r.shown_name + ' 선생님 바로 로그인 QR'),
        h('p', {}, '담당 선생님 휴대폰 카메라로 찍으면 비밀번호 없이 바로 들어갑니다. 학생에게 보이지 않게 해 주세요.'),
        h('div', { id: 'staff-qr-big' }, qrImg(r, 320)),
        h('div', { cls: 'row', style: 'margin-top:12px' },
          h('a', { cls: 'btn', href: '/admin/print/staff?ids=' + r.id, target: '_blank' }, '🖨 카드 인쇄'),
          h('button', { id: 'staff-qr-new', onclick: function () {
            if (!confirm('새 QR 을 만들까요? 예전 QR 은 바로 못 쓰게 되고, 이 선생님은 다시 로그인해야 합니다.')) return;
            X().api('POST', '/api/admin/staff/' + r.id + '/qr_new', {}).then(function (d) { if (X().result(d, '새 QR 을 만들었습니다.')) { showQr(r); load(); } });
          } }, '새 QR 만들기'),
          h('button', { onclick: function () { X().closeModal(); } }, '닫기'))]);
    }
    function row(r, sts, first) {
      var name = h('input', { type: 'text', value: r.name, maxlength: 20, 'aria-label': '이름', placeholder: '이름', style: 'width:8em' });
      var role = h('input', { type: 'text', value: r.role, maxlength: 20, 'aria-label': '역할', style: 'width:10em' });
      var pin = h('input', { type: 'password', inputmode: 'numeric', maxlength: 4, autocomplete: 'new-password', 'aria-label': '새 비밀번호 4자리', style: 'width:10.5em',
        placeholder: r.pin_initial ? '처음 비밀번호 ' + first : r.has_pin ? '●●●● (바꿀 때만)' : '4자리' });
      var mk = h('input', { type: 'checkbox', checked: r.market, 'aria-label': '산타 마켓 담당' });
      var nf = h('input', { type: 'checkbox', checked: r.nfc, 'aria-label': 'NFC 등록 담당', 'data-nfc': r.id });   // v4.6.4
      var boxes = sts.map(function (s) {
        var cb = h('input', { type: 'checkbox', value: s.id, checked: r.stations.indexOf(s.id) >= 0 });
        return h('label', { cls: 'chk', style: 'display:inline-block;margin-right:8px' }, cb, ' ' + s.emoji + ' ' + s.name);
      });
      var save = h('button', { onclick: function () {
        var body = { name: name.value, role: role.value, market: mk.checked, nfc: nf.checked,
          stations: boxes.map(function (l) { return l.firstChild; }).filter(function (c) { return c.checked; }).map(function (c) { return c.value; }) };
        if (pin.value) body.pin = pin.value;
        X().api('POST', '/api/admin/staff/' + r.id, body).then(function (d) { if (X().result(d, '저장했습니다. 담당 업무·비밀번호가 바뀌면 그 선생님은 다시 로그인해요.')) load(); });
      } }, '저장');
      var del = h('button', { onclick: function () {
        if (!confirm(r.shown_name + ' 을(를) 지울까요? (그 선생님 로그인은 끊깁니다. 학생 기록은 그대로)')) return;
        X().api('POST', '/api/admin/staff/' + r.id + '/delete', {}).then(function (d) { if (X().result(d, '지웠습니다.')) load(); });
      } }, '삭제');
      var clr = r.has_pin && !r.pin_initial ? h('button', { onclick: function () {
        if (!confirm(first ? '처음 비밀번호(' + first + ')로 되돌릴까요? 이 선생님은 다시 로그인해야 합니다.' : '비밀번호를 지울까요? 이 선생님은 로그인할 수 없게 됩니다.')) return;
        X().api('POST', '/api/admin/staff/' + r.id, { clear_pin: true }).then(function (d) { if (X().result(d)) load(); });
      } }, first ? '처음 비밀번호로' : '비밀번호 지우기') : null;
      return h('tr', { 'data-staff': r.id }, h('td', {}, String(r.no)),
        h('td', {}, h('button', { 'data-qr': r.id, title: '크게 보기', style: 'padding:4px', onclick: function () { showQr(r); } }, qrImg(r, 132), '크게 보기')), h('td', {}, role), h('td', {}, name), h('td', {}, pin, clr),
        h('td', {}, mk), h('td', {}, nf), h('td', { style: 'min-width:17em' }, boxes), h('td', {}, r.sessions ? r.sessions + '대' : '-'),
        h('td', {}, save, ' ', del, ' ', h('a', { href: '/admin/print/staff?ids=' + r.id, target: '_blank' }, '카드')));
    }

    function drawSettings(s) {
      var add = X().add;
      setBox.textContent = '';
      function num(k, label, step) { return h('label', {}, label + ' ', h('input', { type: 'number', id: 'set-' + k, value: s[k], step: step || 1, min: 0, style: 'width:6em' })); }
      var phone = h('input', { type: 'checkbox', id: 'set-station_phone_result', checked: !!s.station_phone_result });
      var pn = h('input', { type: 'text', id: 'set-point_name', value: s.point_name, maxlength: 8, style: 'width:7em' });
      var rg = h('textarea', { id: 'set-market_reasons_give', rows: 3, style: 'width:14em' });
      rg.value = (s.market_reasons_give || []).join('\n');
      var rt = h('textarea', { id: 'set-market_reasons_take', rows: 3, style: 'width:14em' });
      rt.value = (s.market_reasons_take || []).join('\n');
      add(setBox, h('div', { cls: 'row' }, num('station_reward_base', '현장 게임 기본 보상(패배)'), num('station_win_mult', '승리 배수', 0.1),
        h('span', { cls: 'muted' }, '승리 = 기본 × 배수(올림). 게임마다 [현장 게임 관리]에서 기본 보상을 따로 정할 수 있어요.')));
      add(setBox, h('div', { cls: 'row' }, h('label', {}, phone, ' 학생 휴대폰에 [선생님 결과 입력] 버튼 보이기(기본 끔 — 켜면 담당 선생님 비밀번호를 학생 휴대폰에 넣어 결과 입력)')));
      add(setBox, h('div', { cls: 'row' }, h('label', {}, '포인트 이름 ', pn), h('span', { cls: 'muted' }, '학생·산타 마켓·담당 선생님·랭킹 화면에 보이는 "코인" 글자 대신 씁니다(기록·계산은 그대로).')));
      add(setBox, h('div', { cls: 'row' }, num('staff_session_hours', '담당 화면 로그인 유지(시간)'), num('staff_undo_min', '담당 화면 되돌리기(분)')));
      add(setBox, h('div', { cls: 'row' }, num('tag_stale_min', '행사 중 태그 미사용 경고(분)'),
        h('span', { cls: 'muted' }, '이 시간 동안 아무도 NFC 로 찍지 않은 게임 태그를 NFC 등록 담당에게 알려요(고장 가능성). 설치 장소 목록은 [NFC 태그 관리 → 자주 쓰는 설치 장소]에서 정해요.')));
      var lockC = h('input', { type: 'checkbox', id: 'set-nfc_lock_enabled', checked: !!s.nfc_lock_enabled });
      add(setBox, h('div', { cls: 'row' }, h('label', {}, lockC, ' NFC 등록 담당 화면에 [🔒 태그 잠그기] 보이기(기본 끔)'),
        h('span', { cls: 'muted' }, '잠근 태그는 영원히 다시 쓸 수 없어요. 주소(IP)가 바뀌면 새 태그를 사야 해요. 확인 완료된 태그만, 두 번 확인 뒤 잠가요.')));
      add(setBox, h('div', { cls: 'row' }, num('market_give_max', '산타 마켓 한 번에 줄 수 있는 최대'),
        h('label', {}, '주기 이유(한 줄에 하나) ', rg), h('label', {}, '빼기 이유 ', rt)));
      add(setBox, h('button', { id: 'staff-settings-save', onclick: function () {
        var b = { station_phone_result: phone.checked, nfc_lock_enabled: lockC.checked, point_name: pn.value, market_reasons_give: rg.value, market_reasons_take: rt.value };
        ['station_reward_base', 'station_win_mult', 'staff_session_hours', 'staff_undo_min', 'market_give_max', 'tag_stale_min'].forEach(function (k) { b[k] = document.getElementById('set-' + k).value; });
        X().api('POST', '/api/admin/staff/settings', b).then(function (d) { X().result(d); });
      } }, '설정 저장'));
    }
  }

  function records(box) {
    var h = X().h, add = X().add, api = X().api;
    box.textContent = '';
    var q = h('input', { type: 'search', placeholder: '학생 이름', id: 'pt-q' });
    var from = h('input', { type: 'date', 'aria-label': '시작 날짜', id: 'pt-from' }), to = h('input', { type: 'date', 'aria-label': '끝 날짜', id: 'pt-to' });
    var staff = h('input', { type: 'search', placeholder: '담당자 이름', id: 'pt-staff' });
    var kind = h('select', { 'aria-label': '종류', id: 'pt-kind' }, [['', '전체'], ['give', '주기'], ['take', '빼기']].map(function (k) { return h('option', { value: k[0] }, k[1]); }));
    var xl = h('a', { cls: 'btn', href: '#', id: 'pt-xlsx' }, '엑셀로 내보내기');
    var today = h('p', { cls: 'kpi-line', id: 'pt-today' });
    var tbl = h('div', { cls: 'tbl-wrap' });
    add(box, h('div', { cls: 'row' }, q, from, ' ~ ', to, staff, kind, h('button', { onclick: load, id: 'pt-find' }, '찾기'), xl));
    add(box, today);
    add(box, tbl);
    function qs() {
      var p = [];
      if (q.value.trim()) p.push('q=' + encodeURIComponent(q.value.trim()));
      if (from.value) p.push('from=' + from.value);
      if (to.value) p.push('to=' + to.value);
      if (staff.value.trim()) p.push('staff=' + encodeURIComponent(staff.value.trim()));
      if (kind.value) p.push('kind=' + kind.value);
      return p.length ? '?' + p.join('&') : '';
    }
    function load() {
      xl.href = '/api/admin/market/points.xlsx' + qs();
      api('GET', '/api/admin/market/points' + qs()).then(function (d) {
        tbl.textContent = '';
        if (!d.ok) { add(tbl, h('p', {}, d.error || '불러오지 못했습니다.')); return; }
        today.textContent = d.today.text;
        var tb = h('tbody');
        if (!d.records.length) tb.appendChild(h('tr', {}, h('td', { colspan: 8, cls: 'muted' }, '기록이 없습니다.')));
        d.records.forEach(function (r) {
          var undo = r.undone ? h('span', { cls: 'muted' }, '되돌림 ' + fmt(r.undone_at) + ' (' + r.undone_by + ')')
            : h('button', { onclick: function () {
              if (!confirm(r.name + ' ' + r.kind_label + ' ' + r.amount + ' 기록을 되돌릴까요? (반대 기록을 한 줄 더합니다)')) return;
              api('POST', '/api/admin/market/points/' + r.id + '/undo', {}).then(function (x) { if (X().result(x, '되돌렸습니다.')) load(); });
            } }, '되돌리기');
          tb.appendChild(h('tr', { 'data-pid': r.id, style: r.undone ? 'color:#555' : '' }, h('td', {}, fmt(r.created_at)), h('td', {}, r.name + ' (' + r.grade + ')'),
            h('td', {}, r.kind_label), h('td', {}, (r.kind === 'give' ? '+' : '-') + r.amount), h('td', {}, r.reason || '-'),
            h('td', {}, r.staff_name || '-'), h('td', {}, r.before + ' → ' + r.after), h('td', {}, undo)));
        });
        add(tbl, h('table', { cls: 'tbl', id: 'pt-table' }, h('thead', {}, h('tr', {}, ['시각', '학생', '종류', '포인트', '이유', '담당자', '전 → 후', ''].map(function (x) { return h('th', {}, x); }))), tb));
      });
    }
    load();
  }

  window.XStaff = { tab: tab, records: records };
})();
