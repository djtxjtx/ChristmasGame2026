/* v4.3.3 키오스크·산타 마켓 관리 화면 공지 띠. 표시 위치 설정(notice_places.market, 기본 끔)이 꺼져 있으면
   서버가 '모든 화면에 강제 표시' 공지만 보낸다. 글자는 textContent 로만. */
(function () {
  'use strict';
  var place = document.body.getAttribute('data-place') || 'market';
  var bar = document.createElement('div');
  bar.className = 'mk-notice-strip';
  bar.id = 'mk-notice-strip';
  bar.setAttribute('role', 'status');
  bar.hidden = true;
  bar.style.cssText = 'background:#fff3c4;color:#3d2600;font-weight:800;font-size:20px;padding:8px 16px;border-bottom:3px solid #f2b632;overflow-wrap:anywhere';
  document.body.insertBefore(bar, document.body.firstChild);
  var timer = 0;
  function load() {
    fetch('/api/notice/strip?place=' + encodeURIComponent(place), { credentials: 'same-origin' }).then(function (r) { return r.json(); }).then(function (d) {
      var list = (d && d.board) || [];
      bar.textContent = list.length ? '📢 ' + list.map(function (a) { return a.text; }).join('  ·  ') : '';
      bar.hidden = !list.length;
      schedule(d && d.on ? 15000 : 60000);
    }).catch(function () { schedule(60000); });
  }
  function schedule(ms) { clearTimeout(timer); timer = setTimeout(function () { if (document.hidden) schedule(ms); else load(); }, ms); }
  load();
})();
