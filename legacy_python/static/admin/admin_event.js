/* v3.6 행사 진행 상태 · [행사 종료] · 최종 순위 · 시상 · 결과 내보내기 (대시보드 패널).
   시간 제한 없음: 선생님이 [행사 종료]를 누를 때만 종료된다. 글자는 모두 textContent 로만 넣는다. */
(function () {
  'use strict';
  function X() { return window.XAdmin; }

  function fmtElapsed(sec) {
    if (sec === null || sec === undefined) return '-';
    var h = Math.floor(sec / 3600), m = Math.floor((sec % 3600) / 60);
    return (h ? h + '시간 ' : '') + m + '분';
  }
  function fmtTime(t) {
    if (!t) return '-';
    var d = new Date(t * 1000);
    return ('0' + d.getHours()).slice(-2) + ':' + ('0' + d.getMinutes()).slice(-2);
  }

  function panel(box, d, reload) {
    var h = X().h, add = X().add, api = X().api, result = X().result, toast = X().toast;
    var ev = d.event || {};
    var ended = ev.status === 'ended';
    function act(body, okMsg) {
      return api('POST', '/api/admin/event', body).then(function (r) { result(r, okMsg); reload(); return r; });
    }
    var p = h('div', { cls: 'panel event-panel' + (ended ? ' ended' : '') },
      h('h3', {}, '🎄 행사 진행 상태'),
      h('p', { cls: 'event-state' },
        h('b', { cls: ended ? 'tag off' : 'tag on' }, ended ? '종료됨' : '진행 중'),
        ' · 진행 시간(참고용) ', fmtElapsed(ev.elapsed_sec),
        ended ? ' · 종료 ' + fmtTime(ev.ended_at) + (ev.grace_over ? ' · 보상 유예 끝' : ' · 보상 유예 중') : '',
        d.shop_enabled === false ? null : ' · 교환 신청 ', d.shop_enabled === false ? null : h('b', {}, ev.shop_open ? '받는 중' : '마감됨')),
      h('p', { cls: 'small muted' }, '진행 시간이 길어져도 아무것도 자동으로 멈추지 않습니다. 선생님이 [행사 종료]를 누를 때만 종료됩니다.'),
      h('div', { cls: 'row' },
        !ended ? h('button', { cls: 'danger', onclick: function () {
          if (confirm('행사를 종료할까요? 게임 보상이 멈추고 최종 순위가 확정됩니다')) act({ action: 'end' }, '행사를 종료했습니다.');
        } }, '행사 종료') : h('button', { onclick: function () {
          if (confirm('행사를 다시 진행할까요? 새 게임 시작과 게임 보상이 다시 켜집니다. (확정 순위는 [최종 순위 다시 계산]을 누를 때만 바뀝니다)')) act({ action: 'resume' }, '행사를 다시 진행합니다.');
        } }, '행사 다시 진행'),
        d.shop_enabled === false ? null : ev.shop_open ? h('button', { onclick: function () {
          if (confirm('선물 교환 신청을 마감할까요? 승인·수령 처리는 계속할 수 있습니다.')) act({ action: 'close_shop' }, '교환 신청을 마감했습니다.');
        } }, '교환 신청 마감') : h('button', { onclick: function () { act({ action: 'open_shop' }, '교환 신청을 다시 받습니다.'); } }, '교환 신청 다시 받기')));
    if (d.unpicked_orders !== undefined && ended && (d.shop_enabled !== false || d.unpicked_orders)) {
      add(p, h('p', { cls: 'note' + (d.unpicked_orders ? ' red' : '') }, '🎁 아직 받아 가지 않은 선물: ' + d.unpicked_orders + '건'));
    }
    // 최종 순위·시상·결과
    var fin = d.final || null;
    var finBox = h('div', { cls: 'final-box' });
    if (fin && fin.at) {
      add(finBox, h('p', {}, '🏆 최종 순위 확정됨 (' + fmtTime(fin.at) + (fin.reason === 'recalc' ? ', 다시 계산' : '') + ') — 이후 코인을 조정해도 확정 순위는 바뀌지 않습니다.'));
    } else if (ended) {
      add(finBox, h('p', { cls: 'small muted' }, '보상 유예 시간이 끝나면 최종 순위가 자동으로 확정됩니다.'));
    }
    add(finBox, h('div', { cls: 'row' },
      h('button', { onclick: function () {
        if (!confirm('지금 기록으로 최종 순위를 다시 계산할까요? 변경 이력에 기록됩니다.')) return;
        api('POST', '/api/admin/final/recalc', {}).then(function (r) { result(r, '최종 순위를 다시 계산했습니다.'); reload(); });
      } }, '최종 순위 다시 계산'),
      h('a', { cls: 'btn', href: '/board?mode=awards', target: '_blank' }, '시상 화면 열기'),
      h('button', { onclick: function () { api('POST', '/api/admin/awards/next', {}).then(function (r) { if (r.ok) toast(r.text || '다음 순위를 공개했습니다.'); else result(r); }); } }, '시상: 다음 공개 ▶'),
      h('button', { onclick: function () { if (confirm('시상 공개를 처음부터 다시 할까요?')) api('POST', '/api/admin/awards/reset', {}).then(function (r) { result(r, '시상 공개를 처음으로 되돌렸습니다.'); }); } }, '시상 처음부터'),
      h('a', { cls: 'btn', href: '/admin/print/awards', target: '_blank' }, '시상 명단 인쇄'),
      h('a', { cls: 'btn', href: '/api/admin/final/export.xlsx' }, '최종 결과 Excel'),
      h('a', { cls: 'btn', href: '/api/admin/final/backup.zip' }, '행사 결과 백업 zip')));
    add(p, finBox);
    add(box, p);
  }

  /* 입력칸이 있는 부분은 5초 새로 고침과 분리(입력 중에 지워지지 않도록) — 대시보드에서 한 번만 그린다 */
  function staticPanel(main) {
    var h = X().h, add = X().add, api = X().api, result = X().result;
    var wrap = h('div', { cls: 'panel' }, h('h3', {}, '⚙️ 행사 종료 설정 · 📜 미션 완주 인증서 (A5)'));
    var certBox = h('div');
    add(wrap, certBox);
    add(main, wrap);
    // 미션 완주 인증서 (A5): 문구는 행사 기본 정보 + 아래 설정, 협찬 로고는 인쇄물 슬롯 설정을 따른다
    api('GET', '/api/admin/final').then(function (f) {
      if (!f || !f.ok) return;
      var c = f.certificate || {};
      var grace = h('input', { type: 'number', min: 0, max: 3600, value: (f.event || {}).grace_sec, style: 'width:80px' });
      add(certBox, h('p', {}, '종료 후 보상 유예: [행사 종료] 전에 시작한 게임은 종료 후 ', grace, ' 초 안에 제출하면 보상을 인정합니다. ',
        h('button', { onclick: function () { api('POST', '/api/admin/event', { action: 'grace', grace_sec: +grace.value }).then(function (r) { result(r, '보상 유예 시간을 저장했습니다.'); }); } }, '저장')));
      var sel = h('select', {}, h('option', { value: 'all' }, '전체 학생'), (f.bands || []).map(function (b) { return h('option', { value: b.key }, b.name); }));
      var ids = h('input', { type: 'text', placeholder: '학생 이름(쉼표로 여러 명, 선택)', style: 'width:180px' });
      var onlyDone = h('input', { type: 'checkbox', checked: true });
      var title = h('input', { type: 'text', maxlength: 30, value: c.certificate_title || '' });
      var text = h('input', { type: 'text', maxlength: 120, value: c.certificate_text || '', style: 'width:100%' });
      var date = h('input', { type: 'text', maxlength: 30, value: c.certificate_date || '', placeholder: '비우면 인쇄하는 날짜' });
      add(certBox, h('div', { cls: 'row' }, '대상 ', sel, ' 또는 ', ids, h('label', {}, onlyDone, ' 완료 미션 1개 이상만'),
        h('button', { cls: 'primary', onclick: function () {
          var q = ids.value.trim() ? 'names=' + encodeURIComponent(ids.value.replace(/\s/g, '')) : 'band=' + encodeURIComponent(sel.value);
          window.open('/admin/print/certificates?' + q + (onlyDone.checked ? '&done_only=1' : ''), '_blank');
        } }, '인증서 인쇄')));
      add(certBox, h('div', { cls: 'form-grid' }, h('label', {}, '제목', title), h('label', {}, '날짜 표시', date)));
      add(certBox, h('label', {}, '본문 문구', text));
      add(certBox, h('button', { onclick: function () {
        api('POST', '/api/admin/final/certificate', { certificate_title: title.value, certificate_text: text.value, certificate_date: date.value })
          .then(function (r) { result(r, '인증서 문구를 저장했습니다.'); });
      } }, '문구 저장'));
    });
  }

  window.XEvent = { panel: panel, staticPanel: staticPanel };
})();
