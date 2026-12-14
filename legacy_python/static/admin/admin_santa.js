/* v4.5.0 전문가 모드 대시보드 [🎅 산타 출동 타임] 패널 — 시작(바로·예약), 진행 중 연장·지금 끝내기, 예약 취소,
 * 출동 기록(보너스 합계·참여 학생 수), 설정(배수 목록·시간 버튼·기본 대상·현황판 표시). 화면 출력은 textContent 만 쓴다. */
(function () {
  'use strict';
  function A() { return window.XAdmin; }
  function h() { return A().h.apply(null, arguments); }
  function hm(t) { var d = new Date(t * 1000); var hh = d.getHours(); return (hh < 12 ? '오전 ' : '오후 ') + ((hh % 12) || 12) + '시 ' + d.getMinutes() + '분'; }
  function mmss(sec) { sec = Math.max(0, Math.ceil(sec)); var m = Math.floor(sec / 60), s = sec % 60; return m + ':' + (s < 10 ? '0' : '') + s; }
  function fail(d) { alert((d && d.error) || '실패했습니다.'); }

  function dashboardPanel(main, every) {
    var box = h('div', { cls: 'panel', id: 'santa-panel' });
    main.appendChild(box);
    var head = h('div', { id: 'santa-live' });
    var form = h('div', { id: 'santa-form' });
    var lists = h('div', { id: 'santa-lists' });
    var setBox = h('details', { id: 'santa-settings' });
    box.appendChild(h('h3', {}, '🎅 산타 출동 타임'));
    [head, form, lists, setBox].forEach(function (x) { box.appendChild(x); });
    var S = { d: null, off: 0 };
    function left() { var r = S.d && S.d.current; return r ? r.end_at - (Date.now() / 1000 + S.off) : 0; }
    function load(full) {
      A().api('GET', '/api/admin/santa').then(function (d) {
        if (!d.ok) return;
        var had = S.d;
        S.d = d; S.off = (+d.state.server_now) - Date.now() / 1000;
        drawHead(); drawLists();
        if (full || !had) { drawForm(); drawSettings(); }
      });
    }
    function drawHead() {
      var d = S.d, r = d.current;
      head.textContent = '';
      head.appendChild(h('p', { id: 'santa-today' }, h('b', {}, '오늘 산타 출동 ' + d.today.count + '번 · 보너스 ' + d.today.bonus + '코인')));
      if (d.rehearsal) head.appendChild(h('p', { cls: 'small' }, '🧪 리허설 중: 출동과 보너스는 연습 기록으로 남습니다.'));
      if (!r) { head.appendChild(h('p', { cls: 'small muted', id: 'santa-idle' }, '지금은 출동 중이 아닙니다.')); return; }
      var cd = h('b', { id: 'santa-count' }, mmss(left()));
      head.appendChild(h('div', { cls: 'note red row', id: 'santa-running', style: 'gap:8px;flex-wrap:wrap;align-items:center' },
        h('span', {}, '🎅 출동 중 · 코인 ' + r.mult_text + '배 · '), cd, h('span', {}, ' 남음 (' + hm(r.end_at) + '까지)'),
        h('button', { id: 'santa-extend', onclick: function () {
          A().api('POST', '/api/admin/santa/extend', { id: r.id }).then(function (x) { if (A().result(x, d.settings.extend_min + '분 연장했습니다.')) load(); });
        } }, '+' + d.settings.extend_min + '분 연장'),
        h('button', { id: 'santa-end', cls: 'danger', onclick: function () {
          if (!confirm('산타 출동을 지금 끝낼까요?')) return;
          A().api('POST', '/api/admin/santa/end', { id: r.id }).then(function (x) { if (A().result(x, '산타 출동을 끝냈습니다.')) load(); });
        } }, '지금 끝내기')));
    }
    function drawForm() {
      var s = S.d.settings;
      form.textContent = '';
      var min = h('select', { id: 'sf-min' });
      s.durations.forEach(function (m) { min.appendChild(h('option', { value: m, selected: m === s.default_min ? true : null }, m + '분')); });
      min.appendChild(h('option', { value: 'custom' }, '직접 입력'));
      var cmin = h('input', { type: 'number', min: 1, max: 60, id: 'sf-cmin', style: 'width:70px', hidden: true });
      min.onchange = function () { cmin.hidden = min.value !== 'custom'; };
      var mult = h('select', { id: 'sf-mult' });
      s.multipliers.forEach(function (m) { mult.appendChild(h('option', { value: m, selected: m === s.default_mult ? true : null }, (Math.round(m * 10) / 10) + '배')); });
      var tg = h('span', { id: 'sf-targets' });
      Object.keys(s.targets).forEach(function (k) {
        tg.appendChild(h('label', { style: 'margin-right:8px' }, h('input', { type: 'checkbox', value: k, checked: s.targets[k] }), ' ' + s.target_labels[k]));
      });
      var at = h('input', { type: 'time', id: 'sf-at' });
      form.appendChild(h('div', { cls: 'row', style: 'gap:8px;flex-wrap:wrap;align-items:center' }, '시간 ', min, cmin, ' 배수 ', mult, ' 대상 ', tg,
        ' 예약(비우면 바로) ', at,
        h('button', { id: 'sf-go', cls: 'primary', onclick: function () {
          var m = min.value === 'custom' ? +cmin.value : +min.value;
          var targets = {};
          Array.prototype.forEach.call(tg.querySelectorAll('input'), function (c) { targets[c.value] = c.checked; });
          var when = null, sentence;
          var mt = (Math.round(+mult.value * 10) / 10);
          if (at.value) {
            var p = at.value.split(':'), d = new Date(Date.now() + S.off * 1000);
            d.setHours(+p[0], +p[1], 0, 0);
            when = d.getTime() / 1000;
            if (when < Date.now() / 1000 + S.off) { alert('이미 지난 시각입니다.'); return; }
            sentence = hm(when) + '에 시작: ' + m + '분 동안 게임 코인 ' + mt + '배! 예약할까요?';
          } else {
            sentence = '지금부터 ' + m + '분 동안 게임 코인 ' + mt + '배! 시작할까요?';
          }
          if (!confirm(sentence)) return;
          A().api('POST', '/api/admin/santa/start', { minutes: m, mult: +mult.value, targets: targets, at: when }).then(function (x) {
            if (A().result(x, when ? '예약했습니다.' : '🎅 산타가 출동했습니다!')) { at.value = ''; load(); }
          });
        } }, '🎅 산타 출동')));
      form.appendChild(h('p', { cls: 'small muted' }, '보너스는 기본 코인에만 붙습니다(올림). 별·보상 횟수 제한은 그대로이고, 선생님 지급·산타 마켓·코인 차감에는 붙지 않습니다. 한 번에 하나만, 행사 종료 뒤에는 시작할 수 없습니다.'));
    }
    function drawLists() {
      var d = S.d;
      lists.textContent = '';
      if (d.scheduled.length) {
        var ul = h('ul', { id: 'santa-scheduled' });
        d.scheduled.forEach(function (r) {
          ul.appendChild(h('li', {}, '⏰ ' + hm(r.start_at) + '에 시작 · ' + r.minutes + '분 · ' + r.mult_text + '배 ',
            h('button', { cls: 'ghost', onclick: function () {
              if (!confirm('이 예약을 취소할까요?')) return;
              A().api('POST', '/api/admin/santa/cancel', { id: r.id }).then(function (x) { if (A().result(x, '예약을 취소했습니다.')) load(); });
            } }, '예약 취소')));
        });
        lists.appendChild(h('div', {}, h('b', {}, '예약'), ul));
      }
      var hist = d.history.filter(function (r) { return r.state === 'done' || r.state === 'running'; });
      if (hist.length) {
        var tb = h('tbody');
        hist.slice(0, 10).forEach(function (r) {
          var tl = Object.keys(r.targets).filter(function (k) { return r.targets[k]; }).map(function (k) { return d.settings.target_labels[k]; }).join(', ');
          tb.appendChild(h('tr', {}, h('td', {}, hm(r.start_at) + ' ~ ' + hm(r.end_at) + (r.ended_early_at ? ' (일찍 끝냄)' : '')),
            h('td', {}, r.mult_text + '배'), h('td', {}, tl), h('td', {}, r.started_by || ''), h('td', {}, String(r.bonus_total)), h('td', {}, String(r.participants))));
        });
        lists.appendChild(h('table', { cls: 'small', id: 'santa-history' }, h('thead', {}, h('tr', {}, h('th', {}, '시간'), h('th', {}, '배수'), h('th', {}, '대상'),
          h('th', {}, '시작한 사람'), h('th', {}, '보너스 합계'), h('th', {}, '참여 학생'))), tb));
      }
    }
    function drawSettings() {
      var s = S.d.settings;
      setBox.textContent = '';
      setBox.appendChild(h('summary', {}, '⚙️ 산타 출동 설정'));
      var ms = h('input', { type: 'text', id: 'ss-mults', value: s.multipliers.join(', '), style: 'width:140px' });
      var dm = h('input', { type: 'number', step: '0.5', id: 'ss-dmult', value: s.default_mult, style: 'width:70px' });
      var ds = h('input', { type: 'text', id: 'ss-durs', value: s.durations.join(', '), style: 'width:120px' });
      var dmin = h('input', { type: 'number', min: 1, max: 60, id: 'ss-dmin', value: s.default_min, style: 'width:70px' });
      var tg = h('span', {});
      Object.keys(s.targets).forEach(function (k) { tg.appendChild(h('label', { style: 'margin-right:8px' }, h('input', { type: 'checkbox', value: k, checked: s.targets[k] }), ' ' + s.target_labels[k])); });
      var bs = h('input', { type: 'checkbox', id: 'ss-board', checked: s.board_show });
      setBox.appendChild(h('div', { cls: 'row', style: 'gap:8px;flex-wrap:wrap' }, '배수 목록 ', ms, ' 기본 배수 ', dm, ' 시간 버튼(분) ', ds, ' 기본 시간 ', dmin));
      setBox.appendChild(h('div', { cls: 'row', style: 'gap:8px;flex-wrap:wrap' }, '기본 대상 ', tg));
      setBox.appendChild(h('label', {}, bs, ' 큰 화면 랭킹판(/board)에 산타 출동 표시 (공지 끄기와 별개)'));
      setBox.appendChild(h('p', {}, h('button', { id: 'ss-save', onclick: function () {
        var targets = {};
        Array.prototype.forEach.call(tg.querySelectorAll('input'), function (c) { targets[c.value] = c.checked; });
        var nums = function (v) { return v.split(',').map(function (x) { return x.trim(); }).filter(Boolean).map(Number); };
        A().api('POST', '/api/admin/santa/settings', { multipliers: nums(ms.value), default_mult: +dm.value, durations: nums(ds.value),
          default_min: +dmin.value, targets: targets, board_show: bs.checked }).then(function (x) { if (A().result(x, '저장했습니다.')) load(true); });
      } }, '설정 저장')));
    }
    load(true);
    every(5, function () { load(false); });
    every(1, function () { var c = document.getElementById('santa-count'); if (c) { var l = left(); c.textContent = mmss(l); if (l <= 0) load(false); } });
  }

  window.XSanta = { dashboardPanel: dashboardPanel };
})();
