/* v3.4 학년대별 랭킹 — 관리자 화면 패널. admin.js 보다 먼저 불러오고, 실제 호출 시점에 window.XAdmin 도우미를 쓴다.
   - 대시보드: 학년대별 참가 인원 · 평균 완료 미션 · 1위, 최종 순위 내보내기(CSV·엑셀)
   - 학생 관리: 학년대 필터
   - 네트워크·설정: 랭킹 학년대 편집(이름·개수·학년 연결) + 교실 화면 표시 방식
   사용자 입력 텍스트는 textContent 로만 출력한다. */
(function () {
  'use strict';
  function A() { return window.XAdmin; }
  var cache = null;   // 최근 학년대 구성
  function loadGroups() {
    return A().api('GET', '/api/admin/rank_groups').then(function (d) { if (d.ok) cache = d; return d; });
  }

  function exportLinks() {
    var h = A().h;
    return h('div', { cls: 'row' },
      h('a', { cls: 'btn', href: '/api/admin/rank_groups/export.csv', download: 'rank_by_band.csv', 'data-rank-export': 'csv' }, '학년대별 최종 순위 CSV'),
      h('a', { cls: 'btn', href: '/api/admin/rank_groups/export.xlsx', download: 'rank_by_band.xlsx', 'data-rank-export': 'xlsx' }, '학년대별 최종 순위 엑셀(.xlsx)'),
      h('span', { cls: 'small muted' }, '열: 학년대, 순위, 이름, 학년, 랭킹 점수(누적 획득 코인), 별, 완료 미션 수'));
  }

  function dashboardPanel(main, every) {
    var h = A().h, add = A().add;
    var panel = h('div', { cls: 'panel', id: 'rank-band-panel' });
    main.appendChild(panel);
    function load() {
      A().api('GET', '/api/admin/rank_groups/stats').then(function (d) {
        if (!d.ok) return;
        panel.textContent = '';
        var tb = h('tbody');
        d.bands.forEach(function (b) {
          var first = b.first ? b.first + (b.first_ties ? ' 외 ' + b.first_ties + '명(공동)' : '') + ' · ⭐' + b.first_stars + ' 🪙' + b.first_coins : '아직 기록이 없어요';
          tb.appendChild(h('tr', { 'data-band': b.key || 'all' },
            h('td', {}, h('b', {}, b.name)), h('td', { cls: 'small muted' }, b.grades ? (b.grades.join(', ') || '연결된 학년 없음') : '모든 학년'),
            h('td', { cls: 'num' }, String(b.count)), h('td', { cls: 'num' }, b.avg_done + ' / ' + b.mission_total), h('td', {}, first)));
        });
        add(panel, [h('h3', {}, '🏆 학년대별 랭킹 현황'),
          h('p', { cls: 'small muted' }, '순위는 별이 많은 순, 별이 같으면 코인이 많은 순입니다. 교실 화면(/board) 표시 방식: ' + d.board_mode_label + ' · 학년대 구성은 [네트워크·설정] > 랭킹 학년대에서 바꿉니다.'),
          h('div', { cls: 'tbl-wrap' }, h('table', {}, h('thead', {}, h('tr', {}, ['학년대', '학년', '참가 인원', '평균 완료 미션', '1위'].map(function (x) { return h('th', {}, x); }))), tb)),
          exportLinks()]);
      });
    }
    load(); every(10, load);
  }

  function bandFilter(onChange) {
    var h = A().h;
    var sel = h('select', { 'aria-label': '학년대 필터', id: 'band-filter' }, h('option', { value: '' }, '모든 학년대'));
    var groups = [];
    loadGroups().then(function (d) {
      if (!d.ok) return;
      groups = d.groups;
      groups.forEach(function (g) { sel.appendChild(h('option', { value: g.key }, g.name + ' (' + g.grades.join('·') + ')')); });
      sel.appendChild(h('option', { value: '_none' }, '학년대 없음(전체에만)'));
      onChange();
    });
    sel.onchange = onChange;
    return {
      el: sel,
      match: function (s) {
        if (!sel.value) return true;
        if (sel.value === '_none') return !groups.some(function (g) { return g.grades.indexOf(s.grade) >= 0; });
        var g = groups.filter(function (x) { return x.key === sel.value; })[0];
        return !!g && g.grades.indexOf(s.grade) >= 0;
      }
    };
  }

  function settingsPanel(box) {
    var h = A().h, add = A().add, api = A().api, result = A().result;
    var panel = h('div', { cls: 'panel', id: 'rank-groups-panel' }, h('h3', {}, '🏆 랭킹 학년대'));
    add(box, panel);
    loadGroups().then(function (d) {
      if (!d.ok) return;
      var allGrades = d.grades, rows = h('tbody'), items = [];
      var report = h('p', { cls: 'small', id: 'rank-unassigned' });
      function updReport() {
        var used = {};
        items.forEach(function (it) { allGrades.forEach(function (g) { if (it.checks[g].checked) used[g] = true; }); });
        var left = allGrades.filter(function (g) { return !used[g]; });
        report.textContent = left.length ? '어느 학년대에도 없는 학년(전체 순위에만 표시): ' + left.join(', ') : '모든 학년이 학년대에 연결되어 있습니다.';
      }
      function addRow(g) {
        var it = { key: g.key || '', checks: {} };
        it.nm = h('input', { type: 'text', value: g.name || '', maxlength: 20, placeholder: '학년대 이름', style: 'width:140px' });
        var cell = h('td', {}, allGrades.map(function (gr) {
          var c = h('input', { type: 'checkbox', checked: (g.grades || []).indexOf(gr) >= 0, 'data-grade': gr });
          c.onchange = function () {
            // 한 학년은 한 학년대에만: 여기서 고르면 다른 학년대에서는 빠진다
            if (c.checked) items.forEach(function (o) { if (o !== it && o.checks[gr].checked) o.checks[gr].checked = false; });
            updReport();
          };
          it.checks[gr] = c;
          return h('label', { style: 'display:inline-flex;gap:2px;margin-right:8px;font-weight:normal' }, c, gr);
        }));
        it.tr = h('tr', {}, h('td', {}, it.nm), cell, h('td', {}, h('button', { type: 'button', onclick: function () {
          items = items.filter(function (o) { return o !== it; }); it.tr.remove(); updReport();
        } }, '삭제')));
        items.push(it); rows.appendChild(it.tr);
      }
      d.groups.forEach(addRow);
      var mode = h('select', { id: 'rank-board-mode' }, d.board_modes.map(function (m) { return h('option', { value: m.key }, m.name); }));
      mode.value = d.board_mode;
      updReport();
      add(panel, [
        h('p', { cls: 'small muted' }, '학생 랭킹 화면의 탭과 교실 화면이 이 학년대로 나뉩니다. 난이도 단계(lv1~lv6)와는 별개입니다. 한 학년은 한 학년대에만 넣을 수 있고, 학년대에 없는 학년은 [전체] 순위에만 나옵니다. 학생의 학년대는 현재 학년으로 바로 계산됩니다.'),
        h('div', { cls: 'tbl-wrap' }, h('table', {}, h('thead', {}, h('tr', {}, ['학년대 이름', '연결 학년', ''].map(function (t) { return h('th', {}, t); }))), rows)),
        report,
        h('div', { cls: 'row' }, h('button', { type: 'button', onclick: function () { addRow({ name: '', grades: [] }); updReport(); } }, '+ 학년대 추가'),
          h('label', {}, '교실 화면(/board) 표시 방식 ', mode),
          h('button', { cls: 'primary', id: 'rank-groups-save', onclick: function () {
            var body = { board_mode: mode.value, groups: items.map(function (it) {
              return { key: it.key, name: it.nm.value, grades: allGrades.filter(function (g) { return it.checks[g].checked; }) };
            }) };
            api('POST', '/api/admin/rank_groups', body).then(function (x) {
              if (!result(x)) return;
              items.forEach(function (it, i) { if (x.groups[i]) it.key = x.groups[i].key; });
            });
          } }, '학년대 저장')),
        exportLinks()]);
    });
  }

  window.XRank = { dashboardPanel: dashboardPanel, bandFilter: bandFilter, settingsPanel: settingsPanel };
})();
