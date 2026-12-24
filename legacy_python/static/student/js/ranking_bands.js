/* v3.4 학년대별 실시간 랭킹 (별 많은 순, 별이 같으면 누적 획득 코인 순 — 상품 교환으로 줄지 않음, 둘 다 같으면 같은 순위).
   학생 화면: [내 학년대] [학년대마다 탭…] [전체] — 탭은 서버의 학년대 구성(settings.rank_groups)으로 만든다.
   교실 화면(/board): 관리자 설정 rank_board_mode = bands(학년대 나란히, 각 5위) | rotate(10초마다 한 학년대, 10위) | all(전체).
   이 파일이 있으면 ranking.js 는 아무것도 하지 않는다. 출력은 textContent 로만. */
(function () {
  'use strict';
  window.XRankBands = true;
  var board = document.body.getAttribute('data-board') === '1';
  var $ = function (id) { return document.getElementById(id); };
  var ORDER = ' · ⭐ 별이 많은 순, 같으면 🪙 코인 순';
  var EMPTY_BAND = '아직 기록이 없어요';
  var emptyDefault = '';
  var data = null, tab = null, tabSig = '', rotIdx = 0, rotTimer = null, rotSec = 10;
  var card, tabs, grid, bandTitle;

  function setup() {
    emptyDefault = $('empty').textContent;
    card = $('rows').closest('.card');
    bandTitle = XC.el('h2', 'rank-band-title'); bandTitle.id = 'band-title'; bandTitle.hidden = true;
    card.insertBefore(bandTitle, card.firstChild);
    if (board) {
      document.body.classList.add('board'); $('back').hidden = true;
      grid = XC.el('div', 'band-grid'); grid.id = 'band-grid'; grid.hidden = true;
      card.parentNode.insertBefore(grid, card.nextSibling);
    } else {
      tabs = XC.el('div', 'rank-tabs'); tabs.id = 'rank-tabs'; tabs.setAttribute('role', 'tablist');
      card.parentNode.insertBefore(tabs, card);
    }
  }

  function medal(r) { return r <= 3 ? ['🥇', '🥈', '🥉'][r - 1] : String(r); }

  function fillTable(rows, emptyText) {
    var tb = $('rows'); tb.textContent = '';
    $('empty').textContent = emptyText;
    $('empty').hidden = rows.length > 0;
    rows.forEach(function (r) {
      var tr = XC.el('tr', r.me ? 'me' : '');
      tr.appendChild(XC.el('td', 'r', medal(r.rank)));
      var n = XC.el('td'); n.appendChild(XC.el('b', '', r.name)); n.appendChild(XC.el('span', 'muted', ' ' + r.grade)); tr.appendChild(n);
      tr.appendChild(XC.el('td', 'c', '⭐' + r.stars + ' 🪙' + r.coins));
      tb.appendChild(tr);
    });
  }

  function groupByKey(k) { return (data.groups || []).filter(function (g) { return g.key === k; })[0] || null; }

  /* ---------------- 학생 화면 ---------------- */
  function tabList() {
    var list = [];
    if (data.me && data.me.group_key) list.push({ key: 'mine', label: '내 학년대' });
    data.groups.forEach(function (g) { list.push({ key: g.key, label: g.name }); });
    list.push({ key: 'all', label: '전체' });
    return list;
  }
  function renderTabs() {
    var list = tabList();
    if (!tab || !list.some(function (t) { return t.key === tab; })) tab = list[0].key;
    var sig = JSON.stringify(list) + '|' + tab;
    if (sig === tabSig) return;
    tabSig = sig;
    tabs.textContent = '';
    list.forEach(function (t) {
      var b = XC.el('button', 'rank-tab', t.label);
      b.type = 'button'; b.setAttribute('role', 'tab'); b.setAttribute('data-tab', t.key);
      b.setAttribute('aria-selected', t.key === tab ? 'true' : 'false');
      b.addEventListener('click', function () { tab = t.key; renderTabs(); renderStudent(); });
      tabs.appendChild(b);
      if (t.key === tab) setTimeout(function () { try { b.scrollIntoView({ block: 'nearest', inline: 'nearest' }); } catch (e) { } }, 0);
    });
  }
  function renderStudent() {
    renderTabs();
    var key = tab === 'mine' ? data.me.group_key : tab;
    var g = key === 'all' ? null : groupByKey(key);
    var rows = g ? g.rows : data.all.rows;
    var count = g ? g.count : data.all.count;
    bandTitle.hidden = false;
    bandTitle.textContent = (g ? g.name + ' (' + g.grades.join('·') + ')' : '전체') + ' · ' + count + '명';
    fillTable(rows, g && !g.count ? EMPTY_BAND : emptyDefault);
    var sub = '참가 ' + data.total + '명';
    if (data.me) {
      sub += data.me.group_key ? ' · 내 순위 ' + data.me.group_name + ' ' + data.me.rank + '위 · 전체 ' + data.me.overall_rank + '위'
        : ' · 내 순위 전체 ' + data.me.overall_rank + '위';
      sub += ' (⭐' + data.me.stars + ' 🪙' + data.me.coins + ')';
    }
    $('sub').textContent = sub + ORDER;
  }

  /* ---------------- 교실 화면 ---------------- */
  function renderBoard() {
    ['bands', 'rotate', 'all'].forEach(function (m) { document.body.classList.toggle('mode-' + m, data.mode === m); });
    document.body.setAttribute('data-mode', data.mode);
    $('sub').textContent = '참가 ' + data.total + '명' + ORDER;
    if (data.mode === 'bands' && data.groups.length) {
      card.hidden = true; grid.hidden = false;
      grid.textContent = '';
      data.groups.forEach(function (g) {
        var cell = XC.el('section', 'band-cell'); cell.setAttribute('data-band', g.key);
        cell.appendChild(XC.el('h2', '', g.name));
        cell.appendChild(XC.el('div', 'band-count', g.grades.join('·') + ' · ' + g.count + '명'));
        if (!g.count) cell.appendChild(XC.el('div', 'band-empty', EMPTY_BAND));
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
        grid.appendChild(cell);
      });
      return;
    }
    grid.hidden = true; card.hidden = false;
    if (data.mode === 'rotate' && data.groups.length) {
      rotIdx = rotIdx % data.groups.length;
      var g = data.groups[rotIdx];
      bandTitle.hidden = false;
      bandTitle.textContent = g.name + ' (' + g.grades.join('·') + ') · ' + g.count + '명  ' + (rotIdx + 1) + '/' + data.groups.length;
      card.setAttribute('data-band', g.key);
      fillTable(g.rows, g.count ? emptyDefault : EMPTY_BAND);
      return;
    }
    card.removeAttribute('data-band');
    bandTitle.hidden = data.mode !== 'all';
    bandTitle.textContent = '전체';
    fillTable(data.all.rows, emptyDefault);
  }

  function render() {
    if (data.event_name) $('title').textContent = '🏆 ' + data.event_name + ' 랭킹';
    if (board && data.final) { $('title').textContent = '🏆 ' + (data.event_name ? data.event_name + ' ' : '') + '최종 순위'; finalFx(); }
    if (board) renderBoard(); else renderStudent();
  }

  // v3.6 행사 종료 후 대형 화면: "최종 순위" 제목 + 축하 효과(색종이, 30초마다 한 번)
  var fxCanvas = null, fxParts = [], fxRaf = 0, fxLast = 0;
  function finalFx() {
    document.body.classList.add('final-ranking');
    if (!fxCanvas) {
      fxCanvas = document.createElement('canvas'); fxCanvas.className = 'final-fx'; fxCanvas.setAttribute('aria-hidden', 'true');
      fxCanvas.style.cssText = 'position:fixed;inset:0;width:100%;height:100%;pointer-events:none;z-index:5';
      document.body.appendChild(fxCanvas);
    }
    if (Date.now() - fxLast < 30000 || !fxCanvas.getContext) return;
    fxLast = Date.now();
    var cx = fxCanvas.getContext('2d'); fxCanvas.width = innerWidth; fxCanvas.height = innerHeight;
    var colors = ['#ffd54f', '#ef5350', '#66bb6a', '#42a5f5', '#ffffff'];
    for (var i = 0; i < 160; i++) fxParts.push({ x: Math.random() * fxCanvas.width, y: -20 - Math.random() * fxCanvas.height * .4, vx: (Math.random() - .5) * 3,
      vy: 2 + Math.random() * 4, s: 6 + Math.random() * 8, r: Math.random() * 6, c: colors[i % 5], life: 240 });
    function step() {
      cx.clearRect(0, 0, fxCanvas.width, fxCanvas.height);
      fxParts = fxParts.filter(function (p) { return p.life-- > 0 && p.y < fxCanvas.height + 20; });
      fxParts.forEach(function (p) { p.x += p.vx; p.y += p.vy; p.r += .1; cx.save(); cx.translate(p.x, p.y); cx.rotate(p.r); cx.fillStyle = p.c; cx.fillRect(-p.s / 2, -p.s / 4, p.s, p.s / 2); cx.restore(); });
      fxRaf = fxParts.length ? requestAnimationFrame(step) : 0;
    }
    if (!fxRaf) fxRaf = requestAnimationFrame(step);
  }

  function load() {
    return XC.api('GET', '/api/ranking/bands' + (board ? '?board=1' : '')).then(function (d) {
      if (!d.ok) { $('sub').textContent = d.error || ''; return; }
      data = d; rotSec = d.rotate_sec || 10;
      render();
      if (board) {
        if (d.mode === 'rotate' && !rotTimer) rotTimer = setInterval(function () { if (data && data.mode === 'rotate') { rotIdx++; render(); } }, rotSec * 1000);
        if (d.mode !== 'rotate' && rotTimer) { clearInterval(rotTimer); rotTimer = null; }
      }
    }).catch(function () { });
  }

  function start() {
    setup();
    load(); XC.loadPromo();
    setInterval(function () { if (!document.hidden) load(); }, board ? 5000 : 10000);
    if (board) setInterval(function () { XC.loadPromo(); }, 60000);   // 대형 화면은 홍보 설정 변경도 1분마다 반영
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', start); else start();
})();
