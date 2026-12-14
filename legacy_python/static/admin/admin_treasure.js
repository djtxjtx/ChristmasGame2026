/* v3.7 숨은 보물 태그 — 관리자 화면 패널 (admin.js 보다 먼저 불러오고, 호출 시점에 window.XAdmin 도우미를 쓴다).
   - NFC 태그 관리: 보물 태그 만들기·수정(이름·이모지·발견 문구·보너스 코인·선착순·사용·힌트·지도 힌트·인쇄 QR), 랭킹 포함 설정
   - 대시보드: 보물별 발견 인원·남은 선착순
   보물은 미션이 아니므로 미션 수·완료율·전체 완료에 들어가지 않는다. 글자는 textContent 로만 넣는다. */
(function () {
  'use strict';
  function A() { return window.XAdmin; }

  function counted(input, max) {
    var h = A().h;
    var cnt = h('span', { cls: 'counter' });
    function upd() { var n = max - input.value.length; cnt.textContent = n + '/' + max; cnt.classList.toggle('over', n < 0); }
    input.addEventListener('input', upd); upd();
    return cnt;
  }

  function tagsPanel(main) {
    var h = A().h, add = A().add, api = A().api, result = A().result;
    var panel = h('div', { cls: 'panel', id: 'treasure-panel' });
    main.appendChild(panel);

    function load() { api('GET', '/api/admin/treasures').then(render); }

    function render(d) {
      panel.textContent = '';
      if (!d || !d.ok) return;
      var lim = d.limits || { found_msg: 40, hint: 60, name: 30, max_bonus: 500 };
      add(panel, h('h3', {}, '🎁 숨은 보물 태그'));
      add(panel, h('p', { cls: 'small muted' },
        '학원 곳곳에 숨겨 두는 보너스 태그입니다. 미션 수·완료율·전체 완료에는 들어가지 않습니다. 한 학생은 보물마다 한 번만 받을 수 있습니다. ' +
        '보너스 코인 0 이면 코인 없이 "찾음"만 기록됩니다. 태그 주소 형식은 같습니다(/t/태그코드).'));
      // 랭킹 포함 설정
      var rk = h('input', { type: 'checkbox', id: 'tr-in-ranking', checked: d.in_ranking });
      rk.onchange = function () {
        api('POST', '/api/admin/treasures/settings', { in_ranking: rk.checked }).then(function (r) { result(r); load(); });
      };
      add(panel, h('div', { cls: 'row' }, h('label', {}, rk, ' 보물 코인을 랭킹 점수에 포함'),
        h('span', { cls: 'small muted' }, '끄면 보물 코인은 상점에서는 쓸 수 있지만 랭킹 점수(누적 획득 코인)에서는 빠집니다. 이미 받은 보물 코인에도 바로 적용됩니다. 확정된 최종 순위는 [최종 순위 다시 계산] 때만 바뀝니다.')));
      add(panel, h('div', { cls: 'note' },
        '⚠️ 태그 주소는 복사·공유될 수 있어 학생이 실제로 보물을 찾았는지 증명할 수 없습니다. 보너스 코인은 작게(예: 5~20) 정하세요. ',
        '주소 추측을 어렵게 하려면 설정 > "태그 URL에 관리용 토큰 포함"을 켜고 아래 표의 NFC 태그 관리에서 "토큰 필수"를 켠 뒤 태그를 다시 기록하세요(물리 인증은 아님).',
        d.token_in_url ? h('b', {}, ' (현재 토큰 포함 켜짐)') : null));

      // 만들기
      var code = h('input', { type: 'text', placeholder: '코드 예: GIFT01', maxlength: 24, style: 'width:120px', id: 'tr-new-code' });
      var fromNew = h('select', {}, h('option', { value: '' }, '(새 코드로 만들기)'),
        (d.new_cards || []).map(function (c) { return h('option', { value: c }, '미지정 카드 ' + c + ' → 보물'); }));
      fromNew.onchange = function () { if (fromNew.value) code.value = fromNew.value; };
      var nm = h('input', { type: 'text', placeholder: '보물 이름', maxlength: lim.name, id: 'tr-new-name' });
      var em = h('input', { type: 'text', placeholder: '🎁', maxlength: 8, style: 'width:60px', id: 'tr-new-emoji' });
      var bonus = h('input', { type: 'number', min: 0, max: lim.max_bonus, value: 0, style: 'width:80px', id: 'tr-new-bonus' });
      var fc = h('input', { type: 'number', min: 0, max: 10000, value: 0, style: 'width:80px', id: 'tr-new-first' });
      var msg = h('input', { type: 'text', placeholder: '발견 문구(선택)', maxlength: lim.found_msg, style: 'width:240px', id: 'tr-new-msg' });
      add(panel, h('div', { cls: 'row' }, h('b', {}, '보물 추가: '), fromNew, code, nm, em,
        h('label', {}, '보너스 코인 ', bonus), h('label', {}, '선착순(0=제한 없음) ', fc), msg, counted(msg, lim.found_msg),
        h('button', { cls: 'primary', id: 'tr-create', onclick: function () {
          api('POST', '/api/admin/treasures', { code: code.value, name: nm.value, emoji: em.value || '🎁', bonus_coins: +bonus.value,
            first_come: +fc.value, found_msg: msg.value }).then(function (r) { if (result(r)) load(); });
        } }, '추가')));

      add(panel, h('div', { cls: 'row' },
        h('a', { cls: 'btn', href: '/admin/print/tags?kind=treasure', target: '_blank' }, '보물 안내 카드 인쇄 (기본 NFC 전용)'),
        h('a', { cls: 'btn', href: '/api/admin/tags/urls.csv' }, 'URL 목록 CSV (보물 열 표시)')));

      var tb = h('tbody');
      (d.treasures || []).forEach(function (t) {
        var iNm = h('input', { type: 'text', value: t.name, maxlength: lim.name, style: 'width:120px' });
        var iEm = h('input', { type: 'text', value: t.emoji, maxlength: 8, style: 'width:50px' });
        var iMsg = h('input', { type: 'text', value: t.found_msg, maxlength: lim.found_msg, style: 'width:200px' });
        var iBonus = h('input', { type: 'number', min: 0, max: lim.max_bonus, value: t.bonus_coins, style: 'width:70px' });
        var iFc = h('input', { type: 'number', min: 0, max: 10000, value: t.first_come, style: 'width:70px' });
        var iHint = h('input', { type: 'text', value: t.hint, maxlength: lim.hint, style: 'width:200px', placeholder: '힌트(선택)' });
        var iShow = h('input', { type: 'checkbox', checked: t.show_hint });
        var iQr = h('input', { type: 'checkbox', checked: t.print_qr });
        var iAct = h('input', { type: 'checkbox', checked: t.active });
        tb.appendChild(h('tr', { 'data-code': t.code },
          h('td', {}, h('b', {}, t.code)),
          h('td', {}, iEm, ' ', iNm),
          h('td', {}, iMsg, h('div', {}, counted(iMsg, lim.found_msg))),
          h('td', {}, iBonus),
          h('td', {}, iFc),
          h('td', {}, h('label', {}, iAct, ' 사용')),
          h('td', {}, iHint, h('div', {}, h('label', { cls: 'small' }, iShow, ' 지도에 힌트 표시'))),
          h('td', {}, h('label', { cls: 'small' }, iQr, ' 인쇄 카드에 QR 포함')),
          h('td', { cls: 'num' }, String(t.found) + (t.first_come ? ' / ' + t.first_come : ''),
            h('div', { cls: 'small muted' }, t.remaining === null ? '선착순 없음' : '남은 자리 ' + t.remaining)),
          h('td', {}, h('button', { cls: 'primary', onclick: function () {
            api('POST', '/api/admin/treasures/' + t.code, { name: iNm.value, emoji: iEm.value, found_msg: iMsg.value,
              bonus_coins: +iBonus.value, first_come: +iFc.value, hint: iHint.value, show_hint: iShow.checked,
              print_qr: iQr.checked, active: iAct.checked }).then(function (r) { if (result(r)) load(); });
          } }, '저장'))));
      });
      add(panel, h('div', { cls: 'tbl-wrap' }, h('table', { id: 'treasure-table' },
        h('thead', {}, h('tr', {}, ['코드', '이름', '발견 문구(40자)', '보너스 코인', '선착순', '사용', '힌트', '인쇄', '발견', ''].map(function (x) { return h('th', {}, x); }))), tb)));
      if (!(d.treasures || []).length) add(panel, h('p', { cls: 'muted small' }, '아직 보물 태그가 없습니다.'));
    }
    load();
  }

  function dashPanel(box, d) {
    var h = A().h, add = A().add;
    var rows = d.treasures || [];
    if (!rows.length) return;
    var tb = h('tbody');
    rows.forEach(function (t) {
      tb.appendChild(h('tr', { 'data-code': t.code },
        h('td', {}, t.emoji + ' ' + t.name, ' ', t.active ? null : h('span', { cls: 'tag off' }, '사용 안 함')),
        h('td', { cls: 'num' }, String(t.found)),
        h('td', { cls: 'num' }, t.first_come ? String(t.first_come) : '제한 없음'),
        h('td', { cls: 'num' }, t.remaining === null ? '-' : String(t.remaining)),
        h('td', { cls: 'num' }, String(t.bonus_coins))));
    });
    add(box, h('div', { cls: 'panel tbl-wrap', id: 'treasure-dash' }, h('h3', {}, '🎁 숨은 보물 발견 현황'),
      h('p', { cls: 'small muted' }, '보물은 미션 수·완료율에 들어가지 않습니다. 보물 코인 랭킹 포함: ' + (d.treasure_in_ranking ? '켜짐' : '꺼짐')),
      h('table', {}, h('thead', {}, h('tr', {}, ['보물', '발견 인원', '선착순', '남은 자리', '보너스 코인'].map(function (x) { return h('th', {}, x); }))), tb)));
  }

  window.XTreasure = { tagsPanel: tagsPanel, dashPanel: dashPanel };
})();
