/* v4.10.5 모든 학생 랭킹(/board/all) — 별 많은 순, 별이 같으면 포인트(누적 획득 코인) 순. 순위는 서버가 매긴다.
 * 큰 화면은 들어가는 만큼 여러 줄로 나눠 보이고, 넘치면 10초마다 다음 쪽으로 넘어간다. 좁은 화면은 한 줄로 모두 보인다.
 * 출력은 textContent 로만. */
(function () {
  'use strict';
  var $ = function (id) { return document.getElementById(id); };
  var PAGE_SEC = 10, ROW_MIN = 46, ROW_MAX = 76, COL_MIN = 520, COL_GAP = 28;
  var data = null, page = 0, pages = 1, timer = null, lastSize = '';
  var wide = window.matchMedia('(min-width: 700px)');

  function medal(r) { return r <= 3 ? ['🥇', '🥈', '🥉'][r - 1] : String(r); }

  function item(r) {
    var li = XC.el('li', r.rank <= 3 ? 'top' : '');
    li.appendChild(XC.el('span', 'r', medal(r.rank)));
    li.appendChild(XC.el('span', 'n', r.name));
    li.appendChild(XC.el('span', 'g', r.grade));
    li.appendChild(XC.el('span', 's', '⭐' + r.stars));
    li.appendChild(XC.el('span', 'c', '🪙' + r.coins));
    return li;
  }

  function render() {
    if (!data) return;
    var list = $('list'), rows = data.rows;
    $('title').textContent = '🏆 ' + (data.event_name ? data.event_name + ' ' : '') + '모든 학생 ' + (data.final ? '최종 순위' : '랭킹');
    $('sub').textContent = '참가 ' + data.total + '명 · 별이 많은 순, 별이 같으면 코인이 많은 순';
    $('empty').hidden = rows.length > 0;
    list.hidden = !rows.length;
    pages = 1;
    var shown = rows, rowH = 0, perCol = 0, cols = 1;
    if (wide.matches && rows.length) {
      $('pager').hidden = false;   // 쪽 번호 자리를 먼저 잡아야 높이가 흔들리지 않는다
      var w = list.clientWidth, h = list.clientHeight;
      cols = Math.max(1, Math.floor((w + COL_GAP) / (COL_MIN + COL_GAP)));
      var maxRows = Math.max(1, Math.floor(h / ROW_MIN));
      pages = Math.ceil(rows.length / (cols * maxRows));
      perCol = Math.ceil(rows.length / pages / cols);
      rowH = Math.min(ROW_MAX, Math.floor(h / perCol));
      page = page % pages;
      shown = rows.slice(page * cols * perCol, (page + 1) * cols * perCol);
    }
    $('pager').hidden = pages < 2;
    $('page').textContent = (page + 1) + ' / ' + pages;
    list.style.gridTemplateRows = rowH ? 'repeat(' + perCol + ', ' + rowH + 'px)' : '';
    list.style.gridTemplateColumns = rowH ? 'repeat(' + cols + ', minmax(0, 1fr))' : '';
    list.textContent = '';
    shown.forEach(function (r) { list.appendChild(item(r)); });
    Array.prototype.forEach.call(list.querySelectorAll('.n'), function (n) { if (n.scrollWidth > n.clientWidth) n.classList.add('long'); });   // 긴 이름은 작은 글씨로
  }

  function turn(step) { page = (page + step + pages) % pages; render(); }
  function restart() {
    clearInterval(timer);
    timer = setInterval(function () { if (!document.hidden && pages > 1) turn(1); }, PAGE_SEC * 1000);
  }

  function load() {
    return XC.api('GET', '/api/board/everyone').then(function (d) {
      if (!d.ok) return;
      data = d; render();
    }).catch(function () { /* 다음에 다시 */ });
  }

  $('prev').addEventListener('click', function () { turn(-1); restart(); });
  $('next').addEventListener('click', function () { turn(1); restart(); });
  // 창 크기뿐 아니라 공지·산타 출동 띠·홍보 자리가 생겨 목록 자리가 바뀌어도 다시 나눈다
  new ResizeObserver(function () {
    var c = document.querySelector('.ba-card'), s = c.clientWidth + 'x' + (wide.matches ? c.clientHeight : 0);
    if (s !== lastSize) { lastSize = s; render(); }
  }).observe(document.querySelector('.ba-card'));
  if (document.fonts && document.fonts.ready) document.fonts.ready.then(render);
  load(); restart(); XC.loadPromo();
  setInterval(function () { if (!document.hidden) load(); }, 5000);
  setInterval(function () { XC.loadPromo(); }, 60000);
})();
