/* 내 정보(v3.4): 이름·학년·코인·별 + 도움말 언어 선택 + 로그아웃. */
(function () {
  'use strict';
  var $ = function (id) { return document.getElementById(id); };
  XC.api('GET', '/api/me/status').then(function (d) {
    if (d.login_required) { location.href = '/login?next=/me'; return; }
    if (!d.ok) return;
    $('me-name').textContent = d.me.name;
    $('me-grade').textContent = d.me.grade || '-';
    $('me-coins').textContent = '🪙 ' + XC.coinText(d.me, true);   // v4.1.10 상점 끔: "🪙 60 코인 · 랭킹에 반영돼요"
    $('me-stars').textContent = '⭐ ' + d.me.stars;
  }).catch(function () { XC.toast('서버에 연결할 수 없어요. Wi-Fi를 확인해 주세요.'); });
  $('logout').onclick = function () { if (confirm('로그아웃할까요?')) XC.api('POST', '/api/logout', {}).then(function () { location.href = '/login'; }); };
})();
