/* 실시간 랭킹 (별 많은 순, 별이 같으면 누적 획득 코인 순 — 상품 교환으로 줄지 않음). /board 는 교실 대형 화면용 */
(function () {
  'use strict';
  if (window.XRankBands) return;   // v3.4: 학년대별 랭킹(ranking_bands.js)이 화면을 맡는다
  var board = document.body.getAttribute('data-board') === '1';
  var $ = function (id) { return document.getElementById(id); };
  if (board) { document.body.classList.add('board'); $('back').hidden = true; }
  function load() {
    XC.api('GET', '/api/ranking' + (board ? '?board=1' : '')).then(function (d) {
      if (!d.ok) { $('sub').textContent = d.error || ''; return; }
      if (d.event_name) $('title').textContent = '🏆 ' + d.event_name + ' 랭킹';
      var sub = '참가 ' + d.total + '명';
      if (d.me && !board) sub += ' · 내 순위 ' + d.me.rank + '위 (🪙' + d.me.coins + ')';
      $('sub').textContent = sub;
      var tb = $('rows'); tb.textContent = '';
      $('empty').hidden = d.rows.length > 0;
      d.rows.forEach(function (r) {
        var tr = XC.el('tr', d.me && !board && r.name === d.me.name ? 'me' : '');
        tr.appendChild(XC.el('td', 'r', r.rank <= 3 ? ['🥇', '🥈', '🥉'][r.rank - 1] : r.rank));
        var n = XC.el('td'); n.appendChild(XC.el('b', '', r.name)); n.appendChild(XC.el('span', 'muted', ' ' + r.grade)); tr.appendChild(n);
        tr.appendChild(XC.el('td', 'c', '⭐' + r.stars + ' 🪙' + r.coins));
        tb.appendChild(tr);
      });
    }).catch(function () { });
  }
  load(); XC.loadPromo();
  setInterval(function () { if (!document.hidden) load(); }, board ? 5000 : 10000);
  if (board) setInterval(function () { XC.loadPromo(); }, 60000);   // 대형 화면은 홍보 설정 변경도 1분마다 반영
})();
