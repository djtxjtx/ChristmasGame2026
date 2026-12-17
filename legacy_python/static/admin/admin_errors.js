/* v4.8.1 관리자 전문가 모드 [🧯 오류 기록] — 학생·선생님 화면과 서버에서 난 오류를 본다.
   최근 오류 목록 · 같은 오류 묶어 보기 · 엑셀로 저장. 학생은 이름 대신 학생 번호만 보인다(서버가 그렇게 저장).
   글자는 모두 textContent 로만 넣는다(admin.js 의 h()). */
(function () {
  'use strict';
  function X() { return window.XAdmin; }
  function fmt(t) {
    var d = new Date(t * 1000), p = function (n) { return (n < 10 ? '0' : '') + n; };
    return (d.getMonth() + 1) + '/' + p(d.getDate()) + ' ' + p(d.getHours()) + ':' + p(d.getMinutes()) + ':' + p(d.getSeconds());
  }
  function tab(main) {
    var h = X().h, add = X().add, api = X().api;
    var view = 'groups';
    main.appendChild(h('h2', {}, '🧯 오류 기록'));
    main.appendChild(h('div', { cls: 'note' }, '학생·선생님 화면에서 난 오류와 서버 오류를 모았습니다. 학생·선생님 화면에는 "잠시 문제가 생겼어요. 다시 해 주세요" 만 보이고, 실제 내용은 여기에 남습니다. 학생은 이름 대신 학생 번호로 보입니다.'));
    var bGroups = h('button', { id: 'err-view-groups', onclick: function () { view = 'groups'; load(); } }, '같은 오류 묶어 보기');
    var bRecent = h('button', { id: 'err-view-recent', onclick: function () { view = 'recent'; load(); } }, '최근 오류 목록');
    var xls = h('a', { cls: 'btn', id: 'err-xlsx', href: '/api/admin/errors.xlsx' }, '엑셀로 저장');
    var info = h('span', { cls: 'muted', id: 'err-total' });
    main.appendChild(h('div', { cls: 'panel row' }, bGroups, bRecent, h('button', { onclick: load }, '↻ 새로 보기'), xls, info));
    var box = h('div', { cls: 'panel tbl-wrap', id: 'err-box' });
    main.appendChild(box);
    function table(head, rows) {
      var tb = h('tbody');
      if (!rows.length) tb.appendChild(h('tr', {}, h('td', { colspan: head.length, cls: 'muted' }, '오류가 없습니다. 👍')));
      rows.forEach(function (r) { tb.appendChild(h('tr', {}, r.map(function (c) { return h('td', {}, c); }))); });
      return h('table', {}, h('thead', {}, h('tr', {}, head.map(function (x) { return h('th', {}, x); }))), tb);
    }
    function kindText(k) { return k === 'server' ? '서버' : k === 'input' ? '잘못된 입력' : '화면'; }
    function load() {
      bGroups.classList.toggle('primary', view === 'groups');
      bRecent.classList.toggle('primary', view === 'recent');
      api('GET', '/api/admin/errors').then(function (d) {
        box.textContent = '';
        if (!d.ok) { add(box, h('p', {}, d.error || '불러오지 못했습니다.')); return; }
        info.textContent = '모두 ' + d.total + '건';
        if (view === 'groups') {
          add(box, table(['횟수', '종류', '화면 주소', '오류 내용', '마지막', '기기·브라우저'], d.groups.map(function (g) {
            return [String(g.count), kindText(g.kind), g.page, g.message, fmt(g.last), g.devices.join(', ')];
          })));
        } else {
          add(box, table(['시각', '종류', '화면 주소', '기기', '브라우저', '누구', '오류 내용', '자세히'], d.recent.map(function (r) {
            return [fmt(r.at), kindText(r.kind), r.page, r.device, r.browser, r.who || '-', r.message, r.detail];
          })));
        }
      });
    }
    load();
  }
  window.XErrors = { tab: tab };
})();
