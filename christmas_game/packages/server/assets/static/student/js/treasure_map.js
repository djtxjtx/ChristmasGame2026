/* v3.7 미션 지도: '찾은 보물 n/m'(운영 중인 보물 기준) + 힌트 표시를 켠 보물의 힌트만.
   보물은 미션 수·완료율에 들어가지 않는다. 글자는 textContent 로만 넣는다. 보물이 없으면 칸을 숨긴다. */
(function () {
  'use strict';
  var box = document.getElementById('treasure-box');
  if (!box || !window.XC) return;
  function render(d) {
    box.textContent = '';
    if (!d || !d.ok || !d.total) { box.hidden = true; return; }
    var h2 = XC.el('h2', '', '🎁 숨은 보물');
    var cnt = XC.el('span', 'tr-count', '찾은 보물 ' + d.found + '/' + d.total);
    cnt.id = 'treasure-count';
    h2.appendChild(cnt);
    box.appendChild(h2);
    if (d.hints && d.hints.length) {
      var ul = XC.el('ul', 'tr-hints');
      d.hints.forEach(function (x) {
        var li = XC.el('li', x.found ? 'found' : '');
        li.appendChild(XC.el('span', 'e', x.found ? '✅' : x.emoji));
        li.appendChild(XC.el('span', 't', (x.found && x.name ? x.name + ' — ' : '힌트: ') + x.hint));
        ul.appendChild(li);
      });
      box.appendChild(ul);
    } else {
      box.appendChild(XC.el('p', 'muted', '학원 곳곳에 숨은 보물 태그를 찾아보세요!'));
    }
    box.hidden = false;
  }
  function load() { XC.api('GET', '/api/treasures/summary').then(render).catch(function () { }); }
  load();
  setInterval(function () { if (!document.hidden) load(); }, 30000);
  document.addEventListener('visibilitychange', function () { if (!document.hidden) load(); });
})();
