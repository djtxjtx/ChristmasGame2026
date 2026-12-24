/* 모든 학생 + 학년대별 랭킹(/board/all). 순위는 서버가 매긴다.
 * 두 랭킹 모두 별 많은 순, 별이 같으면 포인트(누적 획득 코인) 순.
 * 모든 학생(v4.10.5): 큰 화면은 여러 줄로 나눠 보이고, 넘치면 10초마다 다음 쪽.
 * 학년대별(v4.10.7): 상위 몇 명. 큰 화면은 4칸까지 한 번에 보이고, 학년대가 더 많으면 같은 10초마다 다음 4칸.
 * 출력은 textContent 로만. */
(function () {
  'use strict';
  var $ = function (id) { return document.getElementById(id); };
  var PAGE_SEC = 10, ROW_MAX = 76, COL_GAP = 28;
  var BAND_CELLS = 4;
  var data = null, page = 0, pages = 1, bandPage = 0, bandPages = 1, timer = null, lastSize = '';
  var wide = window.matchMedia('(min-width: 1100px)'), big = window.matchMedia('(min-width: 1700px)');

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

  function shrinkLong(box) {   // 긴 이름은 작은 글씨로
    var range = document.createRange();   // scrollWidth 는 1px 미만 넘침을 놓쳐 이름이 '…'로 잘린다
    Array.prototype.forEach.call(box.querySelectorAll('.n'), function (n) {
      range.selectNodeContents(n);
      if (range.getBoundingClientRect().width > n.getBoundingClientRect().width) n.classList.add('long');
    });
  }

  function renderBands() {
    var box = $('bands'), groups = data.groups;
    $('side').hidden = !groups.length;
    bandPages = wide.matches ? Math.max(1, Math.ceil(groups.length / BAND_CELLS)) : 1;
    bandPage = bandPage % bandPages;
    box.textContent = '';
    (wide.matches ? groups.slice(bandPage * BAND_CELLS, (bandPage + 1) * BAND_CELLS) : groups).forEach(function (g) {
      var cell = XC.el('div', 'ba-band'), h = XC.el('h3', '', g.name + ' ');
      cell.setAttribute('data-band', g.key);
      h.appendChild(XC.el('small', '', g.count + '명'));
      cell.appendChild(h);
      if (!g.rows.length) cell.appendChild(XC.el('p', '', '아직 기록이 없어요'));
      else {
        var ol = XC.el('ol');
        g.rows.forEach(function (r) {
          var li = XC.el('li');
          li.appendChild(XC.el('span', 'r', medal(r.rank)));
          li.appendChild(XC.el('span', 'n', r.name));
          li.appendChild(XC.el('span', 'c', '⭐' + r.stars + ' 🪙' + r.coins));
          ol.appendChild(li);
        });
        cell.appendChild(ol);
      }
      box.appendChild(cell);
    });
    shrinkLong(box);
  }

  function render() {
    if (!data) return;
    renderBands();   // 오른쪽 칸이 있는지에 따라 목록 너비가 달라지므로 먼저 그린다
    var list = $('list'), rows = data.rows;
    $('title').textContent = '🏆 ' + (data.event_name ? data.event_name + ' ' : '') + (data.final ? '최종 순위' : '랭킹');
    $('sub').textContent = '참가 ' + data.total + '명 · ⭐ 별이 많은 순, 별이 같으면 🪙 코인이 많은 순';
    $('empty').hidden = rows.length > 0;
    list.hidden = !rows.length;
    pages = 1;
    var shown = rows, rowH = 0, perCol = 0, cols = 1;
    if (wide.matches && rows.length) {
      $('pager').hidden = false;   // 쪽 번호 자리를 먼저 잡아야 높이가 흔들리지 않는다
      var w = list.clientWidth, h = list.clientHeight;
      var colMin = big.matches ? 500 : 320, rowMin = big.matches ? 46 : 38;   // 작은 TV 는 글씨와 줄을 조금 줄여 쪽 수를 줄인다
      cols = Math.max(1, Math.floor((w + COL_GAP) / (colMin + COL_GAP)));
      var maxRows = Math.max(1, Math.floor(h / rowMin));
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
    shrinkLong(list);
  }

  function turn(step) { page = (page + step + pages) % pages; render(); }
  function restart() {
    clearInterval(timer);
    timer = setInterval(function () { if (document.hidden || pages < 2 && bandPages < 2) return;
      bandPage++; turn(1); }, PAGE_SEC * 1000);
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
