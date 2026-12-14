/* v3.6 시상 화면: 확정 순위로 학년대마다 3위 → 2위 → 1위 공개.
   다음 공개 = 화면 클릭 · 스페이스 키 · 관리자 화면 [시상: 다음 공개] (관리자 로그인한 브라우저에서 열어야 클릭·키로 넘길 수 있음).
   글자는 모두 textContent 로만 넣는다. */
(function () {
  'use strict';
  var $ = function (id) { return document.getElementById(id); };
  var shown = -1, busy = false, lastData = null;
  var RANK_ICON = { 1: '🥇', 2: '🥈', 3: '🥉' };

  function render(d) {
    lastData = d;
    if (d.event_name) $('title').textContent = '🏆 ' + d.event_name + ' 시상식';
    if (!d.ready) {
      $('sub').textContent = '';
      $('stage').textContent = '';
      $('stage').appendChild(XC.el('p', 'aw-wait', d.message || '최종 순위가 아직 확정되지 않았어요'));
      $('bands').textContent = '';
      return;
    }
    $('sub').textContent = '최종 순위 · ' + d.shown + ' / ' + d.total + ' 공개';
    // 학년대별 칸 (고정 크기)
    var bands = $('bands');
    bands.textContent = '';
    bands.style.setProperty('--cols', Math.max(1, Math.min(6, d.bands.length)));
    d.bands.forEach(function (b) {
      var box = XC.el('div', 'aw-band');
      box.appendChild(XC.el('h2', '', b.name));
      var mine = d.steps.filter(function (s) { return s.band_key === b.key; });
      if (b.empty) box.appendChild(XC.el('p', 'aw-empty', '아직 기록이 없어요'));
      mine.slice().sort(function (a, c) { return a.rank - c.rank; }).forEach(function (s) {
        var row = XC.el('div', 'aw-row');
        row.appendChild(XC.el('b', '', (RANK_ICON[s.rank] || '') + s.rank + '위'));
        row.appendChild(XC.el('span', '', s.names.map(function (n) { return n.name; }).join(', ')));
        box.appendChild(row);
      });
      var next = d.next && d.next.band === b.name;
      if (!b.empty && next) { var r = XC.el('div', 'aw-row hidden'); r.appendChild(XC.el('b', '', '?')); r.appendChild(XC.el('span', '', '다음 공개…')); box.appendChild(r); }
      bands.appendChild(box);
    });
    // 무대: 가장 최근에 공개한 순위
    if (d.shown !== shown) {
      var stage = $('stage');
      stage.textContent = '';
      var last = d.steps[d.steps.length - 1];
      if (!last) {
        stage.appendChild(XC.el('p', 'aw-wait', d.total ? '곧 시상을 시작합니다! 🎄' : '시상할 순위가 없어요'));
      } else {
        stage.appendChild(XC.el('div', 'band', last.band));
        stage.appendChild(XC.el('div', 'rank', (RANK_ICON[last.rank] || '') + ' ' + last.rank + '위' + (last.names.length > 1 ? ' (공동 ' + last.names.length + '명)' : '')));
        var names = XC.el('div', 'names');
        last.names.forEach(function (n, i) {
          if (i) names.appendChild(document.createTextNode(' · '));
          names.appendChild(document.createTextNode(n.name));
          names.appendChild(XC.el('small', '', n.grade));
        });
        stage.appendChild(names);
        stage.classList.remove('pop'); void stage.offsetWidth; stage.classList.add('pop');
        if (shown >= 0) burst(last.rank === 1 ? 220 : 120);
      }
      shown = d.shown;
    }
    $('hint').textContent = d.next ? '화면 클릭 또는 스페이스 키 → 다음: ' + d.next.band + ' ' + d.next.rank + '위' : '모든 순위를 공개했어요! 축하합니다 🎉';
  }

  function load() { return XC.api('GET', '/api/board/awards').then(render).catch(function () { }); }

  function next() {
    if (busy || !lastData || !lastData.ready || !lastData.next) return;
    busy = true;
    fetch('/api/admin/awards/next', { method: 'POST', credentials: 'same-origin', headers: { 'Content-Type': 'application/json', 'X-CG': '1' }, body: '{}' })
      .then(function (r) {
        if (r.status === 401) XC.toast('관리자 로그인한 컴퓨터에서 연 시상 화면만 넘길 수 있어요');
        return load();
      }).then(function () { busy = false; }, function () { busy = false; });
  }
  document.addEventListener('click', next);
  document.addEventListener('keydown', function (e) {
    if (e.code === 'Space' || e.key === ' ' || e.key === 'ArrowRight' || e.key === 'PageDown') { e.preventDefault(); next(); }
  });

  // 축하 효과(가벼운 색종이). 대형 화면용, 3초 정도
  var cv = $('fx'), cx = cv.getContext && cv.getContext('2d'), parts = [], raf = 0;
  function burst(n) {
    if (!cx) return;
    cv.width = innerWidth; cv.height = innerHeight;
    var colors = ['#ffd54f', '#ef5350', '#66bb6a', '#42a5f5', '#fff'];
    for (var i = 0; i < n; i++) parts.push({ x: Math.random() * cv.width, y: -20 - Math.random() * cv.height * .3, vx: (Math.random() - .5) * 3,
      vy: 2 + Math.random() * 4, s: 6 + Math.random() * 8, r: Math.random() * 6, c: colors[i % colors.length], life: 200 });
    if (!raf) raf = requestAnimationFrame(step);
  }
  function step() {
    cx.clearRect(0, 0, cv.width, cv.height);
    parts = parts.filter(function (p) { return p.life-- > 0 && p.y < cv.height + 20; });
    parts.forEach(function (p) { p.x += p.vx; p.y += p.vy; p.r += .1; cx.save(); cx.translate(p.x, p.y); cx.rotate(p.r); cx.fillStyle = p.c; cx.fillRect(-p.s / 2, -p.s / 4, p.s, p.s / 2); cx.restore(); });
    raf = parts.length ? requestAnimationFrame(step) : 0;
  }
  window.XC_AWARDS_BURST = burst;

  load(); setInterval(load, 2000);
  XC.loadPromo();
  setInterval(function () { XC.loadPromo(); }, 60000);
})();
